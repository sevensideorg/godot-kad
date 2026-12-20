extends "res://../tests/routing.gd"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("zones-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in zones-test.kicad_pcb")
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var panel=editor.zones
	var view=editor.view
	press(KEY_Z)
	check(panel.visible and view.tool=="zone","zone shortcut")
	panel.begin()
	for p in [Vector2(1,1),Vector2(10,1),Vector2(10,8)]: tap(p)
	check(panel.points.size()==3 and not panel.actions.apply.disabled,"custom polygon")
	press(KEY_BACKSPACE)
	check(panel.actions.apply.disabled,"no two-point zones")
	press(KEY_ESCAPE)
	check(not panel.changed and panel.points.is_empty(),"discard draft")
	panel.board_outline()
	check(panel.changed and panel.points.size()==4 and panel.net.get_item_metadata(panel.net.selected)=="1","board GND preset")
	panel.apply()
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	var id: String=panel.selected
	check(view.board.zoneFillRequired and view.board.zoneItems.has(id),"new zone needs refill")
	var rev := 1
	if OS.get_environment("PCB_TEST_REFILL")=="1":
		panel.refill()
		for i in 500:
			if not panel.busy: break
			await create_timer(0.04).timeout
		rev+=1
		await wait_for_revision(rev)
		var zone: Dictionary=view.board.zoneItems[id]
		check(not view.board.zoneFillRequired and not zone.fills.is_empty(),"KiCad fill")
		check(panel.mesh(zone).get_surface_count()>0,"2D copper mesh")
		view.layers.Zones=false
		check(not panel.shown(zone),"hide copper zones")
		view.layers.Zones=true
		view.active_net="2"
		view.filter_net=true
		check(not panel.shown(zone),"filter other nets")
		view.filter_net=false
		view.active_net=""
	var first: Vector2=Vector2(panel.points[0])/1e6
	click(view.screen(first),true)
	var event := InputEventMouseMotion.new()
	event.position=view.screen(first.move_toward(Vector2(36,20),3))
	view._gui_input(event)
	click(event.position,false)
	check(panel.changed and panel.actions.remove.disabled,"drag corner")
	panel.apply()
	rev+=1
	await wait_for_revision(rev)
	check(view.board.zoneFillRequired,"reshape invalidates copper")
	editor.travel("undo")
	rev+=1
	await wait_for_revision(rev)
	check(view.board.zoneFillRequired==(OS.get_environment("PCB_TEST_REFILL")!="1"),"restore previous fill")
	press(KEY_DELETE)
	rev+=1
	await wait_for_revision(rev)
	check(view.board.zoneItems.is_empty(),"delete zone")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit save")
	if not failed: print("Copper zones: PASS")
	quit(1 if failed else 0)
