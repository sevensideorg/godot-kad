extends SceneTree

# Run against a disposable copy passed after --, with the built CLI in pcb/out.
var editor
var board: String
var cli: String
var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failed = true

func call_cli(args: Array) -> Dictionary:
	var output := []
	var code := OS.execute(cli, args + ["--json","--board",board], output, true)
	check(code == 0,"CLI failure "+str(output))
	return JSON.parse_string(output[0])

func wait_for_revision(number: int) -> void:
	for i in 180:
		if editor.revision==number and editor.client.pending=="":
			return
		await create_timer(0.03).timeout
	check(false,"Expected revision %d: %s" % [number,editor.status.text])

func wait_for_preview() -> void:
	for i in 100:
		if not editor.layout_plan.is_empty() and editor.client.pending=="":
			return
		await create_timer(0.03).timeout
	check(false,"Expected preview: "+editor.status.text)

func wait_for_review() -> void:
	for i in 180:
		if not editor.accept.disabled and editor.client.pending=="": return
		await create_timer(0.03).timeout
	check(false,"Expected plan review: "+editor.status.text)

func click(pos: Vector2, pressed: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.shift_pressed = shift
	event.position = pos
	editor.view._gui_input(event)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("shared-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in shared-test.kicad_pcb")
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	check(editor.current.ref=="U1","initial selection")
	var id: String=editor.current.id
	var payload := {"baseRevision":0,"operations":[{"op":"move","id":id,"x":"37mm","y":"20mm"}]}
	var path := board+".json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify(payload))
	file.close()
	var plan := call_cli(["plan","--input",path,"--output",path+".plan"])
	editor.load_plan(path+".plan")
	await wait_for_review()
	check(not editor.accept.disabled and editor.revision==0,"plan review")
	call_cli(["apply","--input",path+".plan"])
	await wait_for_revision(1)
	check(editor.current.position[0]=="37000000","observe CLI edit")
	check(editor.accept.disabled,"stale review disabled")
	editor.travel("undo")
	await wait_for_revision(2)
	check(editor.current.position[0]=="36000000","GUI undo")
	var tx: String=plan.data.plan.transaction
	call_cli(["redo","--transaction",tx,"--revision","2"])
	await wait_for_revision(3)
	editor.info["X (mm)"].text="37.000001"
	editor.submit_position()
	await wait_for_revision(4)
	check(call_cli(["inspect"]).data.footprints[0].position[0]=="37000001","GUI exact placement visible to CLI")
	editor.save()
	await create_timer(0.4).timeout
	check(FileAccess.get_file_as_string(board).contains("(at 37.000001 20)"),"GUI save")
	var view = editor.view
	var second: String = view.board.footprints[1].id
	var third: String = view.board.footprints[2].id
	var a: Vector2 = view.screen(Vector2(18,12))
	var b: Vector2 = view.screen(Vector2(53,16))
	click(a,true)
	click(a,false)
	click(b,true,true)
	click(b,false,true)
	check(view.selection.keys()==[second,third] and view.selected==third,"additive pick")
	check(editor.tree_items[second].is_selected(0) and editor.tree_items[third].is_selected(0),"tree sync")
	click(b,true,true)
	click(b,false,true)
	check(view.selection.keys()==[second],"toggle")
	click(view.screen(Vector2(15,10)),true)
	click(view.screen(Vector2(55,17)),false)
	check(view.selection.keys()==[second,third],"box selection")
	click(a,true)
	var motion := InputEventMouseMotion.new()
	motion.position=view.screen(Vector2(19,13))
	view._gui_input(motion)
	click(motion.position,false)
	await wait_for_revision(5)
	check(view.by_id[second].position==["19000000","13000000"] and view.by_id[third].position==["54000000","17000000"],"group drag")
	editor.actions.left.pressed.emit()
	await wait_for_revision(6)
	check(view.by_id[second].position==["50000000","52000000"] and view.by_id[third].angle=="90","active pivot rotation")
	editor.travel("undo")
	await wait_for_revision(7)
	check(view.by_id[second].angle=="0" and view.by_id[third].angle=="0","group undo")
	editor.pivot.selected=1
	editor.actions.flip.pressed.emit()
	await wait_for_revision(8)
	check(view.by_id[second].layer=="B.Cu" and view.by_id[third].position==["54000000","17000000"],"individual flip")
	check(view.by_id[second].pads[0].local[1]=="1000000","mirrored pad")
	editor.actions.lock.pressed.emit()
	await wait_for_revision(9)
	check(editor.actions.lock.text=="Unlock" and editor.actions.flip.disabled and editor.actions.left.disabled,"lock UI")
	editor.transform_parts("rotate",90)
	check(editor.revision==9 and view.by_id[third].locked,"locked group")
	editor.toggle_lock()
	await wait_for_revision(10)
	editor.select(second)
	editor.info["Rotation"].text_submitted.emit("12.375°")
	await wait_for_revision(11)
	check(editor.current.angle=="12.375" and editor.current.movable,"absolute rotation")
	editor.save()
	await create_timer(0.45).timeout
	check(FileAccess.get_file_as_string(board).contains("(at 19 13 12.375)"),"serialized rotation")
	editor.tree_items[third].select(0)
	editor.sync_from_tree()
	check(view.selection.size()==2 and not editor.info["Rotation"].editable,"multi inspector")
	editor.set_tool("measure")
	view.snap_points=true
	var pad_at: Vector2 = view.mm(view.by_id[third].position)+view.mm(view.by_id[third].pads[0].local).rotated(-deg_to_rad(float(view.by_id[third].angle)))
	click(view.screen(pad_at)+Vector2(0.2,0.2),true)
	var endpoint: Vector2=view.mm(view.board.segments[0].start)
	click(view.screen(endpoint)+Vector2(0.2,0.2),false)
	check(view.ruler.size()==2 and view.ruler[0].is_equal_approx(pad_at) and view.ruler[1].is_equal_approx(endpoint),"measure pad to endpoint")
	view.cancel()
	check(view.ruler.is_empty(),"cancel ruler")
	editor.set_tool("move")
	editor.view.layers["B.Cu"]=false
	editor.set_selection(view.selection.keys())
	check(view.selection.is_empty(),"hidden parts deselected")
	editor.view.layers["B.Cu"]=true
	editor.set_selection([second,third,id])
	var panel = editor.arrange
	check(panel.visible and panel.anchor.get_item_text(2)=="U1","active part")
	panel.controls.y_origin.pressed.emit()
	await wait_for_preview()
	check(view.proposed.size()==2 and editor.revision==11,"preview without mutation")
	check(not panel.warning.visible,"opposite side ignored in bounds check")
	editor.dismiss_layout()
	check(view.proposed.is_empty() and editor.revision==11,"dismiss preview")
	panel.controls.y_origin.pressed.emit()
	await wait_for_preview()
	editor.apply_layout()
	await wait_for_revision(12)
	check(view.by_id[second].position[1]=="20000000" and view.by_id[third].position[1]=="20000000","align origins")
	panel.controls.x.pressed.emit()
	await wait_for_preview()
	editor.apply_layout()
	await wait_for_revision(13)
	check(view.by_id[id].position[0]=="36500000","auto distribution")
	panel.pitch.text="10.000001"
	panel.controls.x.pressed.emit()
	await wait_for_preview()
	editor.apply_layout()
	await wait_for_revision(14)
	check(view.by_id[second].position[0]=="26499999" and view.by_id[third].position[0]=="46500001","fixed pitch")
	editor.info["X (mm)"].text="36.500001"
	editor.submit_position()
	await wait_for_revision(15)
	check(view.by_id[second].position[0]=="26500000","absolute group position")
	editor.position_mode.select(1)
	editor.refresh_coordinates()
	editor.info["Y (mm)"].text="-0.000001"
	editor.submit_position()
	await wait_for_revision(16)
	check(view.by_id[second].position[1]=="19999999" and editor.info["Y (mm)"].text=="0","relative group position")
	view.grab_focus()
	var key := InputEventKey.new()
	key.keycode=KEY_RIGHT
	key.pressed=true
	root.push_input(key)
	key.keycode=KEY_UP
	key.shift_pressed=true
	root.push_input(key)
	await wait_for_revision(17)
	check(view.by_id[second].position==["26750000","19989999"],"grid and fine arrow keys")
	editor.travel("undo")
	await wait_for_revision(18)
	check(view.by_id[second].position==["26500000","19999999"],"single undo per burst")
	panel.anchor.item_selected.emit(0)
	check(view.selected==second and view.selection.size()==3,"switch active part")
	panel.controls.y_min.pressed.emit()
	await wait_for_preview()
	var target: String=editor.view.board.history.undo
	call_cli(["undo","--transaction",target,"--revision","18"])
	await wait_for_revision(19)
	check(editor.layout_plan.is_empty() and view.proposed.is_empty() and not panel.result.visible,"discard stale preview")
	editor.set_selection([second,view.board.footprints[4].id])
	check(panel.controls.y_min.disabled and not editor.info["X (mm)"].editable,"lock blocks layout")

	editor.select(id)
	view.snap_points=false
	var original: Vector2 = view.mm(editor.current.position)
	click(view.screen(original),true)
	motion.position=view.screen(Vector2(38,20))
	view._gui_input(motion)
	click(motion.position,false)
	await wait_for_revision(20)
	check(editor.current.position==["38000000","20000000"],"grid placement from an off-grid origin")
	editor.docks.float_page(editor.docks.pages["History"])
	await process_frame
	check(editor.docks.detached.has("History"),"floating panel")
	editor.docks.reset()
	await process_frame
	check(editor.docks.detached.is_empty(),"redocking")
	print("Shared CLI and GUI: ","FAIL" if failed else "PASS")
	quit(int(failed))
