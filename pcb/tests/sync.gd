extends "res://../tests/shared.gd"

func preview(path: String) -> void:
	editor.circuit.sync_sheet()
	for child in editor.circuit.get_children():
		if child is FileDialog and child.visible:
			child.file_selected.emit(path)
			child.hide()
	for i in 200:
		await create_timer(0.03).timeout
		if editor.client.pending=="": return
	check(false,"Sync timed out")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	board=args[0]
	if not board.ends_with("-sync-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var original := FileAccess.get_file_as_string(args[1]).replace('"D1"','"D9"').replace('"LED_A"','"OLD_LED"')
	var file := FileAccess.open(board,FileAccess.WRITE)
	file.store_string(original)
	file.close()
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	editor.toggle_sheet()
	await process_frame
	var view=editor.view
	var tracks: Array=view.board.segments
	var old_id: String=view.board.footprints.filter(func(fp): return fp.ref=="D9")[0].id
	await preview(args[2])
	check(not editor.accept.disabled and editor.accept.text=="Apply and remove 1",editor.review.get_parsed_text())
	check(editor.view.is_visible_in_tree() and editor.library.preview.size()==2,"part overlays")
	check(editor.revision==0 and not editor.dirty,"preview only")
	if failed:
		quit(1)
		return
	editor.clear_plan()
	check(editor.accept.disabled and editor.library.preview.is_empty(),"discard")
	await preview(args[2])
	check(editor.pending_plan.operations.size()==6,"reuse the existing child sheet")
	editor.apply_review()
	await wait_for_revision(1)
	check(not view.by_id.has(old_id) and editor.current.ref=="D1","replace old part and select new one")
	check(view.board.segments==tracks and view.board.circuit.sheets.size()==2,"preserve tracks and sheets")
	await preview(args[2])
	check(editor.accept.disabled and editor.review.get_parsed_text().contains("No part"),"repeat sync")
	editor.travel("undo")
	await wait_for_revision(2)
	check(view.by_id.has(old_id) and not editor.dirty,"undo entire sync")
	editor.travel("redo")
	await wait_for_revision(3)
	check(not view.by_id.has(old_id) and view.board.segments==tracks,"redo entire sync")
	print("Schematic membership review: ","FAIL" if failed else "PASS")
	quit(int(failed))
