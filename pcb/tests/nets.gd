extends "res://../tests/routing.gd"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("nets-test.kicad_pcb") or FileAccess.file_exists(board):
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
	var tool=editor.net_editor
	var view=editor.view
	press(KEY_N)
	check(tool.visible and tool.scope.selected==1 and tool.matrix.get_root().get_child_count()==48,"open on U1")
	check(tool.remove.disabled,"protect in-use net")
	tool.name_input.text="LED_CTRL"
	tool.save_name(true)
	check(tool.active=="5" and tool.names["5"]=="LED_CTRL","new target")
	var row=tool.matrix.get_root().get_first_child()
	row.select(0)
	row.get_next().select(0)
	check(tool.selected_pads().size()==2,"select multiple pads")
	tool.set_pads("5")
	check(tool.operations().size()==3 and tool.remove.disabled and editor.revision==0,"stage assignments")
	tool.close()
	press(KEY_N)
	check(tool.assignments.is_empty() and not tool.names.has("5"),"cancel pending changes")
	tool.name_input.text="LED_CTRL"
	tool.save_name(true)
	tool.search.text="U1.1"
	tool.refresh_pads()
	tool.matrix.get_root().get_first_child().select(0)
	tool.set_pads("5")
	tool.commit()
	await wait_for_revision(1)
	check(view.board.footprints[0].pads[0].net=="5" and view.board.padCenters[0].net=="5","pad and snap target")
	check(editor.routing.net_ids.has("5") and editor.zones.net_name("5")=="LED_CTRL","routing and zone choices")
	if failed:
		quit(1)
		return
	editor.nets.select(5)
	editor.nets.item_selected.emit(5)
	press(KEY_N)
	check(tool.active=="5","open on highlighted net")
	tool.name_input.text="GND"
	tool.save_name(false)
	check(tool.names["5"]=="LED_CTRL","reject duplicate")
	tool.name_input.text="LED_PWM"
	tool.save_name(false)
	tool.commit()
	await wait_for_revision(2)
	check(view.active_net=="5" and editor.nets.get_item_text(5)=="LED_PWM" and editor.routing.net.get_item_text(5)=="LED_PWM","rename keeps active code")
	press(KEY_N)
	tool.scope.select(3)
	tool.refresh_pads()
	check(tool.matrix.get_root().get_child_count()==1,"show only target net")
	tool.matrix.get_root().get_first_child().select(0)
	tool.set_pads("")
	check(not tool.remove.disabled,"last pad detached")
	tool.delete_net()
	tool.commit()
	await wait_for_revision(3)
	check(view.active_net=="" and not editor.routing.net_ids.has("5") and editor.current.pads[0].net=="","remove and clear highlight")
	editor.travel("undo")
	await wait_for_revision(4)
	check(editor.current.pads[0].net=="5" and editor.zones.net_name("5")=="LED_PWM","undo both operations")
	editor.travel("redo")
	await wait_for_revision(5)
	check(editor.current.pads[0].net=="" and editor.nets.item_count==5,"redo")
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	var path := board+".json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify({"baseRevision":5,"operations":[
		{"op":"addNet","id":"6","name":"CLK_TEST"},
		{"op":"assignPadNet","id":editor.current.pads[0].id,"net":"6"}]}))
	file.close()
	call_cli(["plan","--input",path,"--output",path+".plan"])
	editor.load_plan(path+".plan")
	for i in 100:
		if not editor.accept.disabled: break
		await create_timer(0.04).timeout
	check(editor.review.get_parsed_text().contains("CLK_TEST") and editor.review.get_parsed_text().contains("U1.1") and editor.revision==5,"review before applying")
	editor.apply_review()
	await wait_for_revision(6)
	check(editor.routing.net_ids.has("6") and view.board.footprints[0].pads[0].net=="6","CLI plan applied")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit write")
	if not failed: print("Net and pad editing: PASS")
	quit(int(failed))
