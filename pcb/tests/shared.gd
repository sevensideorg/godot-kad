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
	await create_timer(0.3).timeout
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
	editor.docks.float_page(editor.docks.pages["History"])
	await process_frame
	check(editor.docks.detached.has("History"),"floating panel")
	editor.docks.reset()
	await process_frame
	check(editor.docks.detached.is_empty(),"redocking")
	print("Shared CLI and GUI: ","FAIL" if failed else "PASS")
	quit(int(failed))
