extends "res://../tests/routing.gd"

func drag(a: Vector2, b: Vector2) -> void:
	var view=editor.view
	click(view.screen(a),true)
	var event := InputEventMouseMotion.new()
	event.position=view.screen(b)
	view._gui_input(event)
	click(event.position,false)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("silk-test.kicad_pcb") or FileAccess.file_exists(board):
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
	var tool=editor.silk
	var view=editor.view
	press(KEY_S)
	check(tool.visible and view.tool=="silk","silk shortcut")
	tool.begin("text")
	tap(Vector2(9,7))
	tool.fields.Text.text="REV B"
	tool.fields.Text.text_changed.emit("REV B")
	tool.side.select(1)
	tool.side.item_selected.emit(1)
	press(KEY_ENTER)
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	var id: String=tool.selected
	check(view.board.silk[id].text=="REV B" and view.board.silk[id].layer=="B.SilkS","back text")
	drag(Vector2(9,7),Vector2(12,8))
	tool.apply()
	await wait_for_revision(2)
	check(view.board.silk[id].position==["12000000","8000000"],"drag marking")
	tool.begin("circle")
	tap(Vector2(29,14))
	tap(Vector2(29.5,14))
	tool.fill.button_pressed=true
	tool.apply()
	await wait_for_revision(3)
	check(view.board.silk[tool.selected].filled,"polarity mark")
	tool.begin("poly")
	for p in [Vector2(1,1),Vector2(1,4),Vector2(4,4)]: tap(p)
	press(KEY_BACKSPACE)
	check(tool.actions.apply.disabled,"incomplete polygon")
	tap(Vector2(5,4))
	press(KEY_ENTER)
	await wait_for_revision(4)
	check(view.board.silk[tool.selected].points.size()==3,"polygon")
	press(KEY_DELETE)
	await wait_for_revision(5)
	check(view.board.silk.size()==2,"delete polygon")
	editor.travel("undo")
	await wait_for_revision(6)
	check(view.board.silk.size()==3,"restore polygon")
	drag(Vector2(36,18),Vector2(36,13))
	check(tool.selected==view.board.footprints[0].id,"pick U1 reference")
	tool.apply()
	await wait_for_revision(7)
	check(view.board.footprints[0].reference.local==["0","-7000000"],"local reference position")
	editor.docks.focus("3D Preview")
	await process_frame
	await process_frame
	var marks=editor.spatial.assembly.markings
	check(marks.get_child_count()==2,"silk text and mesh")
	editor.docks.focus("Scene")
	await process_frame
	tool.begin("line")
	tap(Vector2(8,5))
	press(KEY_ESCAPE)
	check(not tool.changed and not editor.has_preview(),"cancel line")
	tool.begin("dimension")
	tap(Vector2(6,5))
	tap(Vector2(12,5))
	tool.fields.Offset.text="-2"
	tool.fields.Offset.text_changed.emit("-2")
	press(KEY_ENTER)
	await wait_for_revision(8)
	check(view.board.silk.get(tool.selected,{}).get("offset")=="-2000000","signed dimension height")
	check("Dwgs.User" not in view.board.gerberLayers,"dimensions kept off production layers")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit save")
	editor.save()
	for i in 120:
		if not editor.dirty: break
		await create_timer(0.04).timeout
	var content := FileAccess.get_file_as_string(board)
	check(content.contains("(type aligned)") and content.contains("REV B") and content.contains("(justify mirror)") and content.contains("(at 0 -7)"),"save markings")
	if not failed: print("Silkscreen and references: PASS")
	quit(int(failed))
