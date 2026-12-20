extends "res://../tests/routing.gd"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("parts-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.focus("Scene")
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var lib=editor.library
	var view=editor.view
	var original: String=editor.current.id
	press(KEY_A)
	check(lib.visible,"library shortcut")
	lib.search.text="starter r_0603"
	lib.filter(lib.search.text)
	for i in 160:
		if not lib.part.is_empty(): break
		await create_timer(0.04).timeout
	check(lib.matches==["Starter:R_0603"] and not lib.place.disabled,"filter and preview "+lib.description.text)
	if failed:
		quit(1)
		return
	lib.reference.text="r1"
	lib.start()
	check(lib.place.disabled and lib.visible,"reject duplicate reference")
	lib.reference.text="R40"
	lib.value.text="47k"
	lib.start()
	check(editor.has_preview() and not lib.visible,"placement preview")
	press(KEY_ESCAPE)
	check(not editor.has_preview() and editor.revision==0,"cancel placement")
	press(KEY_A)
	for i in 160:
		if not lib.part.is_empty(): break
		await create_timer(0.04).timeout
	lib.reference.text="R40"
	lib.value.text="47k"
	lib.start()
	await process_frame
	tap(Vector2(10.03,5))
	await wait_for_revision(1)
	check(editor.current.get("ref")=="R40" and editor.current.value=="47k" and editor.current.position==["10000000","5000000"],"snapped part and selection")
	if failed:
		quit(1)
		return
	var added: String=editor.current.id
	check(editor.tree_items.has(added) and view.by_id.size()==16,"refresh hierarchy")
	editor.set_selection([original,added])
	var key := InputEventKey.new()
	key.keycode=KEY_D
	key.ctrl_pressed=true
	key.pressed=true
	editor._unhandled_key_input(key)
	check(lib.draft.size()==2,"duplicate selection")
	tap(Vector2(14,10))
	await wait_for_revision(2)
	check(view.selection.size()==2 and view.by_id.size()==18,"two copies selected")
	if failed:
		quit(1)
		return
	for id in view.selection:
		var fp: Dictionary=view.by_id[id]
		check(fp.pads.all(func(p): return p.net==""),"no inherited nets")
		check(fp.position==(["40000000","25000000"] if fp.ref.begins_with("U") else ["14000000","10000000"]),"relative pose")
	press(KEY_DELETE)
	check(lib.confirm.visible and editor.revision==2,"confirm before deleting")
	lib.confirm.hide()
	lib.confirm.confirmed.emit()
	await wait_for_revision(3)
	check(view.by_id.size()==16 and view.selection.is_empty() and editor.tree_items.size()==16,"delete batch and clear selection")
	editor.travel("undo")
	await wait_for_revision(4)
	check(view.by_id.size()==18 and view.board.segments.size()==144,"restore both parts, preserve tracks")
	editor.docks.focus("3D Preview")
	await process_frame
	await process_frame
	check(editor.spatial.assembly.packages.size()==18,"3D reflects membership after undo")
	editor.docks.focus("Scene")
	await process_frame
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	var path := board+".json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify({"baseRevision":4,"operations":[
		{"op":"deleteFootprint","id":added},
		{"op":"addFootprint","package":"Starter:J_PinHeader_1x02","ref":"J40","position":["10mm","7mm"]}]}))
	file.close()
	call_cli(["plan","--input",path,"--output",path+".plan"])
	editor.load_plan(path+".plan")
	for i in 100:
		if not editor.accept.disabled: break
		await create_timer(0.04).timeout
	check(lib.preview.size()==2 and editor.revision==4 and view.by_id.has(added),"review membership diff without applying")
	await process_frame
	editor.apply_review()
	await wait_for_revision(5)
	check(lib.preview.is_empty() and editor.current.get("ref")=="J40" and not view.by_id.has(added) and not editor.tree_items.has(added),"same-count replacement refreshes hierarchy")
	check(FileAccess.get_sha256(board)==FileAccess.get_sha256(sample),"no implicit write")
	if not failed: print("Footprint library and placement: PASS")
	quit(int(failed))
