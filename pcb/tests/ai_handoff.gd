extends "res://../tests/shared.gd"

# Native handoff regression: PNG UUID -> editor selection -> edit -> Undo.
# This exercises the editor API, not desktop input or an AI model trial.
func run() -> void:
	var args := OS.get_cmdline_user_args()
	board=args[0]
	if not board.ends_with("-handoff-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	check(DirAccess.copy_absolute(args[1],board)==OK,"copy handoff design")
	var record: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(args[2]))
	var image: Dictionary=record.get("response",record)
	check(image.ok and image.data.view=="pcb","native PCB image report")
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	for target in image.data.targets:
		check(editor.view.by_id.has(target.id),"PNG UUID resolves after reopen")
		if editor.view.by_id.has(target.id):
			check(editor.view.by_id[target.id].ref==target.ref,"PNG reference matches physical UUID")
	var chosen: Dictionary=image.data.targets.filter(func(t): return t.ref=="R1")[0]
	editor.select(chosen.id)
	var original: Array=editor.current.position.duplicate()
	check(editor.current.ref=="R1","select image object")
	editor.info["X (mm)"].text=str(float(original[0])/1000000.0+1.0)
	editor.submit_position()
	await wait_for_revision(1)
	check(editor.current.position[0]==str(int(original[0])+1000000),"editor changes same object")
	check(call_cli(["inspect"]).data.footprints.filter(func(p): return p.id==chosen.id)[0].position[0]==str(int(original[0])+1000000),"CLI observes editor change")
	editor.travel("undo")
	await wait_for_revision(2)
	check(editor.view.by_id[chosen.id].position==original,"Undo restores image object")
	print("PNG UUID handoff, native editor edit and Undo: "+("FAIL" if failed else "PASS"))
	quit(1 if failed else 0)
