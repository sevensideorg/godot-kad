extends "res://../tests/shared.gd"

func wait_for_export() -> void:
	for i in 800:
		if not editor.exporter.busy: return
		await create_timer(0.04).timeout
	check(false,"Export timed out")

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("export-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in export-test.kicad_pcb")
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	var original := FileAccess.get_file_as_bytes(board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	var panel=editor.exporter
	var event := InputEventKey.new()
	event.keycode=KEY_F8
	event.pressed=true
	editor._unhandled_key_input(event)
	check(editor.docks.pages.Export.is_visible_in_tree() and editor.docks.pages.Outputs.is_visible_in_tree(),"F8 opens output tools")
	check(panel.layers.text.contains("F.Cu") and panel.layers.text.contains("Disabled: F.Mask"),"available layers")
	for b in panel.choices.values(): b.button_pressed=false
	panel.run()
	check(not panel.busy and panel.message.text.contains("at least one"),"empty selection")
	panel.choices.drill.button_pressed=true
	panel.folder.text=board.get_base_dir()
	panel.run()
	check(not panel.busy and panel.message.text.contains("exists"),"destination conflict")
	var destination := board.get_basename()+"-files"
	panel.folder.text=destination
	panel.run()
	check(panel.busy,"export in background")
	panel.run()
	check(not panel.busy and not DirAccess.dir_exists_absolute(destination),"cancel export")
	var info: Dictionary=call_cli(["doctor"]).data.kicadCli
	panel.make.pressed.emit()
	await wait_for_export()
	if info.drc and info.exports.drill:
		check(not panel.result.is_empty(),"export failed "+panel.message.text)
		if panel.result.is_empty():
			quit(1)
			return
		check(panel.result.files.size()==3 and panel.result.formats==["drill"],"drill files with report")
		check(FileAccess.file_exists(destination.path_join("manifest.json")) and panel.folder.text!=destination,"output and fresh next name")
		check(not panel.reveal.disabled and not panel.review.disabled,"review actions")
		if OS.get_environment("PCB_TEST_REVIEW")=="1":
			var plots=panel.plots
			plots.open_folder(destination)
			for i in 500:
				if plots.worker.pending=="": break
				await create_timer(0.04).timeout
			check(plots.checked==0 and plots.list.get_child_count()==2 and plots.notes.text.contains("Missing plot"),"inspect an incomplete fabrication set")
			plots.reset()
		panel.review.pressed.emit()
		check(editor.docks.pages.DRC.is_visible_in_tree() and editor.drc.checked==0,"review same revision")
		editor.drc.filter_by("unconnected")
		editor.drc.step(1)
		check(editor.view.drc_points.size()==2,"jump from exported DRC")
		panel.show_panel()
		panel.with_drc.button_pressed=false
		panel.run()
		editor.submit_batch([{"op":"addVia","net":"2","id":editor.routing.uuid(),"position":["12mm","7mm"],"size":"0.7mm","drill":"0.3mm"}],0)
		await wait_for_revision(1)
		await wait_for_export()
		check(panel.review.disabled,"old export cannot navigate")
		check((panel.result.is_empty() and panel.message.text.contains("stale")) or (not panel.result.is_empty() and panel.result.stale),"concurrent edit must flag or reject old snapshot")
	else:
		check(panel.result.is_empty() and not panel.busy and not DirAccess.dir_exists_absolute(destination),"missing dependency")
	check(FileAccess.get_file_as_bytes(board)==original,"export preserves source")
	print("Manufacturing export: ","FAIL" if failed else "PASS")
	quit(int(failed))
