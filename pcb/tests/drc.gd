extends "res://../tests/shared.gd"

func wait_for_drc() -> void:
	for i in 450:
		if not editor.drc.busy: return
		await create_timer(0.03).timeout
	check(false,"DRC timeout")

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("drc-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in drc-test.kicad_pcb")
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	var bytes := FileAccess.get_file_as_bytes(board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	var drc=editor.drc
	var view=editor.view
	drc.gap.text="0.25"
	var event := InputEventKey.new()
	event.pressed=true
	event.keycode=KEY_F7
	editor._unhandled_key_input(event)
	check(drc.busy,"F7 starts worker")
	await wait_for_drc()
	if drc.checked!=0:
		push_error(drc.status.text)
		quit(1)
		return
	check(drc.results.counts.clearance==15 and drc.results.counts.unconnected==147,"report counts")
	drc.filters.clearance.pressed.emit()
	check(drc.rows.size()==15,"clearance filter")
	editor.layer_checks["F.Cu"].button_pressed=false
	editor.net_filter.button_pressed=true
	drc.step(1)
	await process_frame
	check(view.drc_points.size()==2 and view.zoom>1 and view.layers["F.Cu"] and not view.filter_net,"marker and layer visibility")
	check(view.world(view.size/2).distance_to(Vector2(9.7,16.5))<0.0001,"jump to clearance gap")
	drc.endpoints[1].pressed.emit()
	check(view.world(view.size/2).distance_to(Vector2(9.7,16.6))<0.0001,"center second item")
	drc.step(1)
	check(drc.tree.get_selected()==drc.rows[1],"next issue")
	drc.filter_by("unconnected")
	drc.search.text="J1.1  [GND]"
	drc.rebuild()
	check(drc.rows.size()>0 and drc.rows.size()<147,"search")
	drc.step(-1)
	check(view.drc_points.size()==2 and view.drc_caption=="Unconnected","unconnected endpoints")
	drc.search.clear()
	editor.submit_batch([{"op":"addVia","net":"2","id":editor.routing.uuid(),"position":["12mm","7mm"],"size":"0.7mm","drill":"0.3mm"}],0)
	await wait_for_revision(1)
	check(drc.stale and view.drc_points.is_empty(),"outdated results cannot navigate")
	drc.run()
	await wait_for_drc()
	check(drc.checked==1 and drc.results.dirty and drc.results.counts.unconnected==148,"unsaved snapshot")
	drc.new_only.button_pressed=true
	check(drc.rows.size()>=2 and drc.rows.size()<10,"new findings")
	drc.run()
	drc.run()
	check(not drc.busy and drc.results.is_empty(),"cancel job")
	drc.gap.text="0"
	drc.run()
	await wait_for_drc()
	check(drc.checked<0 and not drc.busy and drc.rows.is_empty(),"invalid minimum")
	if call_cli(["doctor"]).data.fullDrc:
		drc.engine.select(1)
		drc.engine.item_selected.emit(1)
		drc.run()
		await wait_for_drc()
		check(drc.checked==1 and drc.results.fullDrc and drc.results.counts.unconnected==148,"KiCad on dirty revision")
		drc.filter_by("unconnected")
		drc.step(1)
		check(view.drc_points.size()==2,"KiCad navigation")
	check(bytes==FileAccess.get_file_as_bytes(board),"no implicit save")
	editor.open_board(board)
	await wait_for_revision(1)
	check(drc.checked==-1 and drc.results.is_empty() and view.drc_points.is_empty(),"clear when reopening")
	print("DRC reports and navigation: ","FAIL" if failed else "PASS")
	quit(int(failed))
