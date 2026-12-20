extends "res://../tests/shared.gd"

func tap(pos: Vector2) -> void:
	var loc: Vector2 = editor.view.screen(pos)
	click(loc,true)
	click(loc,false)

func press(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode=code
	event.pressed=true
	editor._unhandled_key_input(event)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("routing-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in routing-test.kicad_pcb")
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var route=editor.routing
	var view=editor.view
	var n: int=view.board.segments.size()
	var v: int=view.board.vias.size()
	press(KEY_X)
	check(route.visible and view.tool=="route","route shortcut")
	tap(Vector2(16.5,11))
	check(route.net_id()=="1" and route.steps.size()==1,"automatic pad net")
	press(KEY_ESCAPE)
	check(route.steps.is_empty(),"cancel")
	route.net.select(2)
	tap(Vector2(6,7))
	tap(Vector2(11,9))
	check(route.steps[1].path==[Vector2i(8000000,9000000),Vector2i(11000000,9000000)],"45 first")
	press(KEY_BACKSPACE)
	route.bend.select(1)
	tap(Vector2(11,9))
	check(route.steps[1].path==[Vector2i(9000000,7000000),Vector2i(11000000,9000000)],"45 last")
	press(KEY_BACKSPACE)
	route.bend.select(2)
	tap(Vector2(12,7))
	press(KEY_T)
	check(route.layer.selected==1 and route.steps.size()==3,"via changes layer")
	tap(Vector2(15,10))
	check(editor.revision==0 and route.steps[3].path.size()==1,"draft only")
	press(KEY_ENTER)
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	check(view.board.segments.size()==n+2 and view.board.vias.size()==v+1,"commit tracks and via")
	var changes: Array=view.board.history.transactions[0].changes
	check(changes.size()==3 and changes[2].afterCopper.layer=="B.Cu","one history entry, both layers")
	editor.travel("undo")
	await wait_for_revision(2)
	check(view.board.segments.size()==n and view.board.vias.size()==v,"undo route")
	editor.travel("redo")
	await wait_for_revision(3)
	press(KEY_C)
	tap(Vector2(8,7))
	check(route.chosen.id==changes[0].id,"track picking")
	route.fields.width.text="0.38"
	route.fields.x.text="5.25"
	route.buttons.apply.pressed.emit()
	await wait_for_revision(4)
	var line: Dictionary=call_cli(["query","--type","segments","--filter",changes[0].id]).data.items[0]
	check(line.width=="380000" and line.start[0]=="5250000","track update")
	tap(Vector2(12,7))
	check(route.chosen.id==changes[1].id,"via picking priority")
	click(view.screen(Vector2(12,7)),true)
	var motion := InputEventMouseMotion.new()
	motion.position=view.screen(Vector2(12,8))
	view._gui_input(motion)
	click(motion.position,false)
	check(route.connected.size()==2 and route.follow.button_pressed,"both ends selected")
	route.fields.size.text="0.8"
	route.fields.drill.text="0.4"
	route.edit_item()
	await wait_for_revision(5)
	var via: Dictionary=call_cli(["query","--type","vias","--filter",changes[1].id]).data.items[0]
	check(via.size=="800000" and via.drill=="400000","via update")
	check(via.position==["12000000","8000000"],"drag via")
	line=call_cli(["query","--type","segments","--filter",changes[0].id]).data.items[0]
	var back: Dictionary=call_cli(["query","--type","segments","--filter",changes[2].id]).data.items[0]
	check(line.end==via.position and back.start==via.position,"both copper layers follow the via")
	editor.save()
	await create_timer(0.4).timeout
	check(FileAccess.get_file_as_string(board).contains("(drill 0.4)"),"save edited via")
	tap(Vector2(12,8))
	press(KEY_DELETE)
	await wait_for_revision(6)
	tap(Vector2(8.625,7.5))
	route.delete_item()
	await wait_for_revision(7)
	check(view.board.segments.size()==n+1 and view.board.vias.size()==v,"delete copper")
	press(KEY_T)
	tap(Vector2(9,8))
	await wait_for_revision(8)
	check(view.board.vias.size()==v+1,"standalone via")
	press(KEY_X)
	tap(Vector2(8,5))
	var payload := {"baseRevision":8,"operations":[{"op":"addVia","net":"1","position":["6mm","8mm"],"drill":"0.3mm","size":"0.6mm"}]}
	var input := board+".json"
	var file := FileAccess.open(input,FileAccess.WRITE)
	file.store_string(JSON.stringify(payload))
	file.close()
	call_cli(["plan","--input",input,"--output",input+".plan"])
	call_cli(["apply","--input",input+".plan"])
	await wait_for_revision(9)
	check(route.steps.is_empty(),"stale route cancelled")
	payload.baseRevision=9
	payload.operations[0].position=["5mm","9mm"]
	file=FileAccess.open(input,FileAccess.WRITE)
	file.store_string(JSON.stringify(payload))
	file.close()
	call_cli(["plan","--input",input,"--output",input+".review"])
	editor.load_plan(input+".review")
	await create_timer(0.4).timeout
	check(route.preview.size()==1 and editor.revision==9 and not editor.accept.disabled,"copper diff")
	editor.apply_review()
	await wait_for_revision(10)
	check(route.preview.is_empty() and view.board.vias.size()==v+3,"apply CLI copper plan")
	print("Manual routing and via editing: ","FAIL" if failed else "PASS")
	quit(int(failed))
