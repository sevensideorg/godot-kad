extends "res://../tests/routing.gd"

func opened(path: String, rev: int) -> void:
	for i in 180:
		if editor.board_path==path and editor.revision==rev and editor.client.pending=="": return
		await create_timer(0.03).timeout
	check(false,"Expected "+path+" · "+editor.status.text+" · "+editor.projects.notice.text)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=2 or args[0]!="--projects-test" or not args[1].ends_with("-projects-test.kicad_pcb"):
		quit(1)
		return
	var base := args[1].replace("\\","/").get_basename()
	if DirAccess.dir_exists_absolute(base):
		quit(1)
		return
	var name := base.get_file()
	board=base.path_join(name+".kicad_pcb")
	var pro := base.path_join(name+".kicad_pro")
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	var manager=editor.projects
	check(manager.visible and editor.revision==-1,"project manager on startup")
	manager.location.text=base.get_base_dir()
	manager.name_input.text=name
	manager.width_mm.text="0"
	manager.validate()
	check(manager.create.disabled,"invalid dimensions")
	manager.width_mm.text="64.5"
	manager.height_mm.text="36"
	manager.thickness_mm.text="1.2"
	manager.layer_count.select(1)
	manager.create_project()
	await opened(board,0)
	if failed:
		quit(1)
		return
	var view=editor.view
	check(FileAccess.file_exists(pro) and not editor.dirty and editor.current.is_empty(),"paired project and clean board")
	check(view.board.footprints.is_empty() and view.board.nets.size()==1 and view.bounds.size.is_equal_approx(Vector2(64.5,36)),"blank board and outline")
	check(view.board.preview3D.thickness=="1200000" and view.board.mechanicalEnabled and view.board.routingEnabled,"editable geometry")
	check(view.copper_layers==["F.Cu","In1.Cu","In2.Cu","B.Cu"],"four layer project")
	check(manager.recent[0]==board and not manager.visible,"remember opened project")
	editor.docks.focus("3D Preview")
	await process_frame
	await process_frame
	check(editor.spatial.assembly.packages.is_empty() and editor.spatial.assembly.contours.size()==1,"blank board in 3D")
	editor.docks.focus("Scene")
	await process_frame
	var lib=editor.library
	lib.search.text="Starter R_0603"
	press(KEY_A)
	for i in 150:
		if not lib.part.is_empty(): break
		await create_timer(0.04).timeout
	lib.start()
	tap(Vector2(14,10))
	await wait_for_revision(1)
	check(editor.current.get("ref")=="R1" and editor.dirty,"place first part")
	if failed:
		quit(1)
		return
	var net=editor.net_editor
	press(KEY_N)
	net.name_input.text="GND"
	net.save_name(true)
	net.matrix.get_root().get_first_child().select(0)
	net.set_pads(net.active)
	net.commit()
	await wait_for_revision(2)
	check(editor.current.pads[0].net=="1","first net assignment")
	manager.open()
	manager.name_input.text=name
	manager.validate()
	check(manager.create.disabled,"prevent overwrite")
	manager.request_open(manager.sample)
	check(manager.confirm.visible,"unsaved switch confirmation")
	manager.confirm.hide()
	manager.confirm.canceled.emit()
	check(editor.board_path==board and editor.dirty,"cancel switch")
	manager.request_open(manager.sample)
	manager.confirm.hide()
	manager.confirm.confirmed.emit()
	await opened(manager.sample,0)
	check(FileAccess.get_file_as_string(board).contains('(net 1 "GND")'),"save before switching")
	manager.open()
	manager.request_open(pro)
	await opened(board,2)
	check(view.by_id.size()==1 and editor.current.pads[0].net=="1" and not editor.dirty,"open project and restore pad")
	var disk := FileAccess.get_sha256(board)
	press(KEY_E)
	await wait_for_revision(3)
	manager.open()
	manager.request_open(manager.sample)
	manager.confirm.custom_action.emit("keep")
	await opened(manager.sample,0)
	manager.open()
	manager.open_selected()
	await opened(board,3)
	check(editor.dirty and editor.current.angle=="90" and FileAccess.get_sha256(board)==disk,"retain unsaved session without writing")
	manager.open()
	check(manager.selected_path()==board and manager.recent.count(board)==1,"recent project deduplication")
	var copy := base.path_join("recovered.kicad_pcb")
	manager.recover_copy(copy,false)
	for i in 150:
		if manager.pending.is_empty(): break
		await create_timer(0.03).timeout
	check(manager.selected_path()==copy and FileAccess.file_exists(copy) and FileAccess.get_sha256(copy)!=disk,"recover unsaved copy")
	check(editor.board_path==board and editor.dirty and FileAccess.get_sha256(board)==disk,"recovery keeps original session")
	manager.forget()
	manager.forget()
	check(not manager.recent.has(board) and FileAccess.file_exists(board) and FileAccess.file_exists(pro),"remove history only")
	if not failed: print("Project creation, editing and reopening: PASS")
	quit(int(failed))
