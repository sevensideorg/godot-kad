extends "res://../tests/routing.gd"

func wait_guides() -> void:
	var g=editor.guides
	for i in 180:
		await create_timer(0.03).timeout
		if g.sent.is_empty() and g.completed_links==g.link_request() and g.completed_check==g.probe(): return
	check(false,"Guide timeout: "+g.error+g.check_error)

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
	await wait_guides()
	var before: int=editor.guides.links.size()
	check(panel.automatic.button_pressed,"auto refill available")
	panel.automatic.button_pressed=false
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
	await wait_guides()
	check(editor.guides.links.is_empty() and editor.guides.error.contains("Refill zones") and editor.guides.toggle.tooltip_text==editor.guides.error,"pending fill leaves connectivity unverified")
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
		await wait_guides()
		check(editor.guides.links.size()<before and editor.guides.error=="","GND connects through fill")
		editor.nets.select(1)
		editor.nets.item_selected.emit(1)
		panel.opacity.value=28
		check(is_equal_approx(panel.alpha("1"),0.28) and is_equal_approx(panel.alpha("2"),0.56),"per-net opacity")
		panel.show_fill.button_pressed=false
		check(not panel.shown(zone),"per-net hide")
		editor.docks.focus("3D Preview")
		await process_frame
		await process_frame
		var meshes: Dictionary=editor.spatial.assembly.zone_meshes
		check(meshes.size()==1 and not meshes.keys()[0].visible,"3D respects visibility")
		panel.show_fill.button_pressed=true
		check(meshes.keys()[0].visible and is_equal_approx(meshes.keys()[0].material_override.albedo_color.a,0.28),"3D opacity")
		panel.show_fill.button_pressed=false
		editor.docks.focus("Scene")
		await process_frame
		editor.set_tool("route")
		var route=editor.routing
		route.net.select(2)
		route.nearest(view.screen(Vector2(6,7)))
		route.extend_route(false)
		route.nearest(view.screen(Vector2(12,7)))
		await wait_guides()
		var g=editor.guides
		check(g.hits.size()==1 and g.hits[0].zone,"hidden fill still checks clearance")
		var steps: Array=route.steps.duplicate(true)
		press(KEY_J)
		check(g.focused==0 and panel.shown(zone) and view.zoom>1 and route.steps==steps,"frame live gap without editing")
		route.cancel()
		editor.set_tool("zone")
		view.fit()
		panel.automatic.button_pressed=true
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
	if OS.get_environment("PCB_TEST_REFILL")=="1":
		for i in 500:
			if editor.revision>rev: break
			await create_timer(0.04).timeout
		rev+=1
		await wait_for_revision(rev)
		check(not view.board.zoneFillRequired and not panel.busy,"background refill")
		check(view.board.history.transactions.size()==3,"fill shares reshape transaction")
	editor.travel("undo")
	rev+=1
	await wait_for_revision(rev)
	check(view.board.zoneFillRequired==(OS.get_environment("PCB_TEST_REFILL")!="1"),"restore previous fill")
	check(Vector2(panel.points[0])/1e6==first,"one undo restores geometry")
	if OS.get_environment("PCB_TEST_REFILL")=="1":
		editor.travel("redo")
		rev+=1
		await wait_for_revision(rev)
		check(Vector2(panel.points[0])/1e6!=first and not view.board.zoneFillRequired,"redo restores new copper")
		var via := {"op":"addVia","id":panel.Route.uuid(),"net":"2","position":["12mm","7mm"],"size":"0.7mm","drill":"0.3mm"}
		check(editor.submit_batch([via],rev),"submit via on filled board")
		rev+=1
		await wait_for_revision(rev)
		check(view.board.zoneFillRequired and not panel.scheduled.is_empty(),"via schedules refill")
		for i in 500:
			if editor.revision>rev: break
			await create_timer(0.04).timeout
		rev+=1
		await wait_for_revision(rev)
		check(not view.board.zoneFillRequired and view.board.history.transactions.size()==4,"via plus fill is a single edit")
		editor.travel("undo")
		rev+=1
		await wait_for_revision(rev)
		check(not view.board.zoneFillRequired and not view.board.vias.any(func(v): return v.id==via.id),"undo via and fill")
	press(KEY_DELETE)
	rev+=1
	await wait_for_revision(rev)
	check(view.board.zoneItems.is_empty(),"delete zone")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit save")
	if not failed: print("Copper zones: PASS")
	quit(1 if failed else 0)
