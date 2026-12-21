extends "res://../tests/shared.gd"

const ID := "f3000000-0000-4000-8000-000000000002"
const TRACK := "f3000000-0000-4000-8000-000000000006"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-connectivity-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/Connectivity.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	var original := FileAccess.get_file_as_bytes(board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	editor.select(ID)
	check(editor.placement_routing.selected==0,"fixed tracks is the default")
	editor.info["X (mm)"].text="10"
	editor.info["Y (mm)"].text="11"
	editor.submit_position()
	await wait_for_revision(1)
	check(editor.view.board.segments.size()==1,"fixed mode keeps original copper")
	check(editor.console.get_parsed_text().contains("endpoint contacts opened"),"opened contact warning")
	editor.travel("undo")
	await wait_for_revision(2)
	editor.placement_routing.select(1)
	editor.info["X (mm)"].text="10"
	editor.info["Y (mm)"].text="11"
	editor.submit_position()
	await wait_for_revision(3)
	check(editor.view.board.segments.size()>=2,"reconnect adds tracks")
	var history: Array=editor.view.board.history.transactions
	check(history.size()==1 and history[0].changes.size()>=2,"placement and reconnect share one Undo step")
	var fixed: Dictionary=editor.view.board.segments.filter(func(item):return item.id==TRACK)[0]
	check(fixed.locked and fixed.start==["10000000","10000000"] and fixed.end==["20000000","10000000"],"locked original track stays fixed")
	var checked: Dictionary=call_cli(["drc","--revision","3"]).data
	check(checked.counts.unconnected==0 and checked.coverage.complete,"reconnected net and explicit scope")
	editor.travel("undo")
	await wait_for_revision(4)
	editor.save()
	for i in 100:
		await process_frame
		if editor.client.pending=="": break
	check(FileAccess.get_file_as_bytes(board)==original,"Undo restores exact source")
	if not failed: print("Placement connectivity and local reconnect: PASS")
	quit(int(failed))
