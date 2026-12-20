extends "res://../tests/routing.gd"

func change(field: String, text: String) -> void:
	var input: LineEdit=editor.edges.inputs[field]
	input.text=text
	input.text_changed.emit(text)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("edges-test.kicad_pcb") or FileAccess.file_exists(board):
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
	var tool=editor.edges
	var view=editor.view
	press(KEY_O)
	check(tool.visible and view.tool=="edge" and tool.points.size()==4,"edge shortcut and rectangle")
	tool.begin()
	for p in [Vector2(3,3),Vector2(68,3),Vector2(68,38),Vector2(3,38)]: tap(p)
	check(tool.points.size()==4 and not tool.actions.apply.disabled,"draw corners")
	press(KEY_ESCAPE)
	check(not tool.changed and tool.points[0]==Vector2i.ZERO,"cancel shape")
	tool.box()
	change("w","76")
	change("r","3")
	tool.notch()
	tap(Vector2(0,10))
	check(tool.points.size()==8 and tool.points[1].x==4000000,"notch cuts inward")
	tool.apply()
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	check(view.board.preview3D.edges.size()==12 and tool.loops.size()==1,"true arcs and closed contour")
	tool.opening("cutout")
	tap(Vector2(54,7))
	change("w","5")
	tool.apply()
	await wait_for_revision(2)
	check(tool.loops.size()==2,"inner opening")
	tool.opening("hole")
	tap(Vector2(71,34))
	change("d","3.2")
	tool.apply()
	await wait_for_revision(3)
	var id: String=tool.selected
	check(view.board.mechanical[id].diameter=="3200000" and view.board.footprints.size()==15,"mechanical drill")
	editor.docks.focus("3D Preview")
	await process_frame
	await process_frame
	check(editor.spatial.assembly.holes.size()==71 and editor.spatial.assembly.contours.size()==2,"3D holes and cutouts")
	editor.docks.focus("Scene")
	await process_frame
	var move := InputEventMouseMotion.new()
	move.position=view.screen(Vector2(72,35))
	click(view.screen(Vector2(71,34)),true)
	view._gui_input(move)
	click(move.position,false)
	tool.apply()
	await wait_for_revision(4)
	check(view.board.mechanical[id].position==["72000000","35000000"],"drag drill")
	press(KEY_DELETE)
	await wait_for_revision(5)
	check(not view.board.mechanical.has(id),"remove drill")
	editor.travel("undo")
	await wait_for_revision(6)
	check(view.board.mechanical.has(id),"restore drill")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit write")
	editor.save()
	for i in 120:
		if not editor.dirty: break
		await create_timer(0.04).timeout
	check(FileAccess.get_file_as_string(board).contains("np_thru_hole"),"save hole")
	if not failed: print("Board edges and drills: PASS")
	quit(int(failed))
