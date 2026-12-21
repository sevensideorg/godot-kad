extends "res://../tests/shared.gd"

func wait_editor() -> void:
	for i in 200:
		await create_timer(0.03).timeout
		if editor.part_editor.pending=="": return
	check(false,"Part operation timeout")

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-authoring-test.kicad_pcb") or FileAccess.file_exists(board):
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
	var panel=editor.part_editor
	panel.open()
	panel.directory=board.get_basename()+"-library"
	panel.fields["Citation"].text="Owned synthetic connector measurements, revision A"
	panel.fields["License"].text="CC0-1.0 original test"
	panel.generate()
	await wait_editor()
	check(panel.part.get("pads",[]).size()==2,"row generated with shared validation")
	var first: TreeItem=panel.pads.get_root().get_first_child()
	first.set_text(1,"SIGNAL")
	first.set_text(5,"2.0")
	first.set_text(11,"0.07")
	panel.preview()
	await wait_editor()
	check(panel.spec.pads[0].size[0]==2.0 and panel.spec.symbol.pins[0].label=="SIGNAL","editable pads and electrical pins")
	panel.publish()
	await wait_editor()
	var saved: String=panel.base
	check(FileAccess.file_exists(saved.path_join("cad.json")),"version published")
	var original := FileAccess.get_file_as_bytes(saved.path_join("cad.json"))
	panel.fields["Version"].text="2"
	panel.mounting.select(1)
	first=panel.pads.get_root().get_first_child()
	first.set_text(5,"0.1")
	panel.publish()
	await wait_editor()
	check(not FileAccess.file_exists(panel.directory.path_join("assets/cad/custom-part/2/cad.json")),"invalid hole fit is atomic")
	first.set_text(5,"2.2")
	panel.publish()
	await wait_editor()
	check(panel.base.ends_with("/2") and original==FileAccess.get_file_as_bytes(saved.path_join("cad.json")),"new version preserves old version")
	panel.directory=board.get_basename()+"-reused"
	panel.use_library()
	await wait_editor()
	for i in 150:
		if not editor.library.part.is_empty() and editor.library.requested=="custom-part:custom-part": break
		await create_timer(0.03).timeout
	check(editor.library.requested=="custom-part:custom-part" and not editor.library.part.is_empty() and editor.library.visible and editor.library.back.button_pressed and not editor.library.definition.is_empty(),"saved symbol and mounting loaded together")
	check(FileAccess.file_exists(panel.directory.path_join("assets/cad/custom-part/2/cad.json")),"GUI installs a complete version for reuse")
	editor.docks.focus("Scene")
	await process_frame
	editor.library.reference.text="J99"
	editor.library.start()
	check(editor.library.draft.size()==1,"placement draft: "+editor.status.text+" disabled="+str(editor.library.place.disabled)+" "+editor.library.footer_hint.text)
	if editor.library.draft.size()==1:
		var op: Dictionary=editor.library.draft[0].op.duplicate(true)
		op.position=["5mm","5mm"]
		editor.library.cancel()
		check(editor.submit_batch([op],0),"atomic symbol and footprint installation")
		await wait_for_revision(1)
		var added: Dictionary=editor.view.board.footprints.filter(func(fp):return fp.ref=="J99")[0]
		check(added.layer=="B.Cu" and added.get("authoredPart")=="custom-part/2","version and back mounting retained")
		var symbol: Dictionary=editor.view.board.circuit.symbols.filter(func(s):return s.ref=="J99")[0]
		check(symbol.pins.any(func(p):return p.label=="SIGNAL"),"electrical definition installed")
		editor.travel("undo")
		await wait_for_revision(2)
		check(not editor.view.by_id.has(added.id) and not editor.view.board.symbolLibrary.has(op.model),"one Undo removes the part and symbol")
	panel.close()
	if not failed: print("Versioned part authoring and reuse: PASS")
	quit(int(failed))
