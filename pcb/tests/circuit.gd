extends "res://../tests/routing.gd"

func tap_sheet(sheet, pos: Vector2, finish=null) -> void:
	var event := InputEventMouseButton.new()
	event.button_index=MOUSE_BUTTON_LEFT
	event.position=sheet.screen(pos)
	event.pressed=true
	sheet._gui_input(event)
	if finish!=null:
		var motion := InputEventMouseMotion.new()
		motion.position=sheet.screen(finish)
		sheet._gui_input(motion)
		event.position=motion.position
	event.pressed=false
	sheet._gui_input(event)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("circuit-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	var sheet=editor.circuit
	press(KEY_F5)
	await process_frame
	check(sheet.active() and sheet.symbols.size()==15,"schematic tab")
	if failed:
		quit(1)
		return
	var lib=editor.library
	press(KEY_A)
	lib.search.text="Starter R_0805"
	lib.filter(lib.search.text)
	for i in 160:
		if not lib.part.is_empty(): break
		await create_timer(0.04).timeout
	lib.reference.text="R90"
	lib.value.text="1k"
	lib.start()
	check(not sheet.pending.is_empty() and lib.draft.is_empty(),"schematic placement")
	if failed:
		quit(1)
		return
	var id: String=sheet.pending.id
	sheet.center=Vector2(60,16)
	sheet.scale_mm=4
	tap_sheet(sheet,Vector2(60,16))
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	check(sheet.symbols[id].position==["60000000","16000000"] and editor.view.by_id[id].value=="1k","symbol and PCB created")
	check(sheet.issues.item_count==2,"ERC unassigned pins")
	sheet.jump(0)
	check(editor.view.selected==id,"ERC navigation")
	var original: Array=editor.view.by_id[id].position
	tap_sheet(sheet,Vector2(60,16),Vector2(50.8,12.7))
	await wait_for_revision(2)
	check(editor.view.by_id[id].position==original and sheet.symbols[id].position==["50800000","12700000"],"independent placement")
	editor.info.Value.text_submitted.emit("2k2")
	await wait_for_revision(3)
	check(sheet.symbols[id].value=="2k2","value")
	var a: Dictionary=sheet.symbols[id]
	var b: Dictionary=sheet.symbols.values()[0]
	var old_net: String=b.pins[0].net
	tap_sheet(sheet,sheet.pin_at(a,a.pins[0]))
	tap_sheet(sheet,sheet.pin_at(b,b.pins[0]))
	await wait_for_revision(4)
	check(sheet.issues.item_count==1 and editor.view.by_id[id].pads[0].net==old_net,"wire by pin")
	tap_sheet(sheet,sheet.pin_at(a,a.pins[0]))
	press(KEY_DELETE)
	await wait_for_revision(5)
	check(sheet.issues.item_count==2,"disconnect")
	editor.travel("undo")
	await wait_for_revision(6)
	check(sheet.issues.item_count==1,"shared undo")
	var rules=editor.rules
	editor.docks.focus("Rules")
	rules.class_name_input.text="Power"
	rules.members.select(0)
	rules.inputs.width.text="0.48"
	rules.inputs.size.text="0.9"
	rules.inputs.clearance.text="0.32"
	rules.commit(false)
	await wait_for_revision(7)
	if failed:
		quit(1)
		return
	check(editor.view.board.netRules["1"].name=="Power","class alias")
	press(KEY_F5)
	editor.set_tool("route")
	var route=editor.routing
	route.net.select(1)
	route.net.item_selected.emit(1)
	check(route.fields.width.text=="0.48" and route.fields.size.text=="0.9","class defaults")
	route.net.select(2)
	route.net.item_selected.emit(2)
	check(route.fields.width.text=="0.25","restore defaults")
	editor.save()
	for i in 120:
		if not editor.dirty: break
		await create_timer(0.04).timeout
	check(FileAccess.get_file_as_string(board).contains("PCBStudio.Design.v1"),"portable metadata")
	press(KEY_F5)
	await process_frame
	tap_sheet(sheet,sheet.pin_at(b,b.pins[0]))
	press(KEY_DELETE)
	await wait_for_revision(8)
	sheet.label.text="TEST_SIGNAL"
	tap_sheet(sheet,sheet.pin_at(a,a.pins[1]))
	tap_sheet(sheet,sheet.pin_at(b,b.pins[0]))
	await wait_for_revision(9)
	check(sheet.symbols[id].pins[1].name=="TEST_SIGNAL" and sheet.symbols[b.id].pins[0].name=="TEST_SIGNAL","new net and two pins")
	editor.travel("undo")
	await wait_for_revision(10)
	check(sheet.symbols[id].pins[1].net=="" and sheet.symbols[b.id].pins[0].net=="","single undo removes wire")
	var bar=sheet.sheets
	var child: String=sheet.Route.uuid()
	bar.submit(child,"","Analog",10)
	await wait_for_revision(11)
	check(bar.current==child and sheet.symbols.is_empty(),"new sheet")
	editor.select(id)
	check(bar.current=="" and sheet.symbols.has(id),"selection reveals sheet")
	bar.relocate(child)
	await wait_for_revision(12)
	check(bar.current==child and sheet.symbols.size()==1 and sheet.symbols.has(id),"move into child")
	var catalog=sheet.catalog
	catalog.open()
	catalog.read(ProjectSettings.globalize_path("res://../tests/fixtures/sensor.kicad_sym"))
	for i in 150:
		if catalog.models.has("KiCad:Sensor"): break
		await create_timer(0.04).timeout
	check(catalog.chosen=="KiCad:Sensor" and catalog.pins.item_count==2,"KiCad symbol preview "+catalog.summary.text+" "+catalog.chosen+" "+catalog.worker.pending+" "+str(catalog.visible))
	if failed:
		quit(1)
		return
	catalog.commit(false)
	await wait_for_revision(13)
	catalog.open()
	catalog.filter("Sensor")
	catalog.commit(true)
	await wait_for_revision(14)
	check(sheet.symbols[id].pins[0].type=="power_in" and sheet.symbols[id].pins[1].label=="OUT","symbol rebind")
	bar.navigate("")
	for i in sheet.issues.item_count:
		if sheet.issues.get_item_metadata(i)==id:
			sheet.jump(i)
			break
	check(bar.current==child and editor.view.selected==id,"ERC across sheets")
	catalog.open()
	catalog.filter("Resistor")
	catalog.commit(false)
	lib.search.text="Starter R_0805"
	lib.filter(lib.search.text)
	for i in 160:
		if not lib.part.is_empty(): break
		await create_timer(0.04).timeout
	check(lib.visible and lib.model=="Resistor" and not lib.place.disabled,"symbol first placement")
	lib.start()
	tap_sheet(sheet,Vector2(60,40))
	await wait_for_revision(15)
	check(sheet.symbols.size()==2 and sheet.symbols.values().any(func(s): return s.model=="Resistor" and s.sheet==child),"place onto active sheet")
	editor.docks.reset()
	if not failed: print("Schematic, ERC and net classes: PASS")
	quit(int(failed))
