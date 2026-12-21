extends "res://rendering/schematic.gd"

const Route = preload("res://routing.gd")
var page: Control
var catalog := preload("res://symbol_library.gd").new()
var issues := ItemList.new()
var check: Button
var caption: Label
var label := LineEdit.new()
var panning := false
var base := -1

func _init() -> void:
	sheets=preload("res://sheet_bar.gd").new()

func setup(app,tabs: TabContainer,lower: TabContainer) -> void:
	editor=app
	page=editor.docks.page(tabs,"Schematic",editor.icon("ListSelect"))
	var bar := HBoxContainer.new()
	page.add_child(bar)
	page.add_child(sheets)
	sheets.setup(editor)
	add_child(catalog)
	catalog.setup(editor)
	editor.button(bar,"Symbol","BoxMesh",catalog.open,"Choose a symbol or import KiCad symbols and units")
	editor.button(bar,"Nets","",func(): editor.net_editor.open())
	editor.button(bar,"Sync","",sync_sheet,"Preview parts and connections from a KiCad schematic")
	editor.button(bar,"Rules","",editor.docks.focus.bind("Rules"))
	label.placeholder_text="New wire name (optional)"
	label.clear_button_enabled=true
	editor.add(bar,label,true)
	check=editor.button(bar,"ERC","DRC",editor.docks.focus.bind("ERC"))
	editor.button(bar,"Fit","",fit)
	editor.button(bar,"PCB","",editor.docks.focus.bind("Scene"))
	editor.add(page,self,true,true)
	clip_contents=true
	focus_mode=FOCUS_CLICK
	caption=editor.label(page,"",true)
	caption.add_theme_color_override("font_color",LINE)
	editor.add(editor.docks.page(lower,"ERC",editor.icon("DRC")),issues,true,true)
	issues.item_selected.connect(jump)
	page.visibility_changed.connect(func():
		if not active(): cancel()
		elif not fitted: fit.call_deferred())
	resized.connect(func():
		if active() and not fitted: fit.call_deferred())

func sync_sheet() -> void:
	if editor.revision<0 or editor.has_preview(): return
	var dialog := FileDialog.new()
	add_child(dialog)
	dialog.access=FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters=PackedStringArray(["*.kicad_sch ; KiCad schematic"])
	dialog.current_dir=editor.board_path.get_base_dir()
	const KEEP := "Keep board parts missing from the schematic"
	dialog.add_option(KEEP,PackedStringArray(),0)
	dialog.file_selected.connect(func(path):
		editor.clear_plan()
		editor.docks.focus("AI Review")
		editor.review.text="Reading schematic…"
		if not editor.client.send({"command":"sync","input":path,"revision":base,"directory":editor.library.directory,"keepExtra":dialog.get_selected_options().get(KEEP,false)}):
			editor.review.text="Session busy. Try again.")
	dialog.visibility_changed.connect(func():
		if not dialog.visible: dialog.queue_free())
	dialog.popup_centered_ratio(0.7)

func active() -> bool:
	return page!=null and page.is_visible_in_tree()

func busy() -> bool:
	return not pending.is_empty() or not start.is_empty() or dragging!=""

func cancel() -> void:
	start={}
	pending={}
	dragging=""
	panning=false
	hint()
	queue_redraw()

func hint() -> void:
	if caption==null: return
	if not pending.is_empty(): caption.text="  Click to place "+pending.ref+". The PCB footprint can be moved in Scene."
	elif not start.is_empty(): caption.text="  Choose a second pin    ·    Delete disconnects the first pin    ·    Esc cancels"
	elif editor.view.board.get("circuit",{}).get("project")!=null: caption.text="  Retained source wiring · Drag a unit · Edit source and Sync for graph or hierarchy changes"
	else: caption.text="  Click two pins to wire    ·    Drag symbols    ·    Wheel to zoom    ·    Middle drag to pan"

func refresh(first: bool) -> void:
	if not first and base==editor.revision: return
	base=editor.revision
	cancel()
	issues.clear()
	var sheet: Dictionary=editor.view.board.circuit
	var previous: String=sheets.current
	sheets.refresh(sheet.sheets,first)
	if previous!=sheets.current: fitted=false
	load_visible()
	for f in sheet.findings:
		var i := issues.add_item("  "+f.ref+("."+f.pin if f.pin!="" else "")+"    ·    "+f.message)
		issues.set_item_metadata(i,f.id)
	check.text="ERC   "+str(issues.item_count)
	if not issues.item_count: issues.add_item("  No basic connection issues. Check electrical requirements before fabrication.")
	if first:
		label.clear()
		fitted=false
	if active() and not fitted: fit.call_deferred()

func switch_sheet() -> void:
	cancel()
	editor.set_selection([])
	load_visible()
	fitted=false
	fit()

func reveal(id: String) -> void:
	var binding: Dictionary=editor.view.board.design.get("bindings",{}).get(id,{})
	if not symbols.has(id):
		for s in editor.view.board.circuit.symbols:
			if s.get("footprint",s.id)==id:
				sheets.navigate(s.sheet)
				return
		sheets.navigate(binding.get("sheet",""))

func jump(index: int) -> void:
	var id=issues.get_item_metadata(index)
	if id==null: return
	editor.docks.focus("Schematic")
	reveal(id)
	if not symbols.has(id):
		for s in symbols.values():
			if s.get("footprint",s.id)==id:
				id=s.id
				break
	if not symbols.has(id): return
	editor.select(symbols[id].get("footprint",id))
	center=View.mm(symbols[id].position)
	scale_mm=maxf(scale_mm,4)
	fitted=true
	queue_redraw()

func begin(op: Dictionary) -> void:
	cancel()
	pending=op
	cursor=world(get_local_mouse_position())
	hint()
	grab_focus()

func place() -> void:
	var board: Rect2=editor.view.bounds
	var cols := maxi(1,floori(board.size.x/8))
	var i: int=editor.view.by_id.size()
	var candidate := board.position+Vector2(4+8*(i%cols),4+8*floori(float(i)/cols))
	pending.position=Route.coords(Vector2i((candidate.clamp(board.position,board.end)*1e6).round()))
	if sheets.current!="": pending.sheet=sheets.current
	pending.symbol=Route.coords(Vector2i((cursor*1e6).round()))
	if editor.submit_batch([pending],base): cancel()

func commands(pin: Dictionary,code: String) -> Array:
	var ops := []
	for id in pin.pads:
		ops.append({"op":"assignPadNet","id":id,"net":code})
	return ops

func wire(pin: Dictionary,at: Vector2) -> void:
	if editor.view.board.circuit.get("project")!=null:
		editor.report("This sheet retains source wiring. Edit its source, then Sync to preview connection changes.")
		return
	if not pin.editable or not editor.view.board.netEditingEnabled:
		editor.report("This pin cannot be reassigned.")
		return
	if start.is_empty():
		start={"pin":pin,"at":at}
		hint()
		return
	var a: Dictionary=start.pin
	if a.pads==pin.pads or (a.net!="" and a.net==pin.net):
		cancel()
		return
	if a.net!="" and pin.net!="":
		editor.report("Different nets. Reassign the pin explicitly in Nets.")
		cancel()
		return
	var code: String=a.net if a.net!="" else pin.net
	var ops := []
	if code=="":
		var next := 1
		var name := label.text.strip_edges()
		var used := {}
		for n in editor.view.board.nets:
			used[n.name]=true
			next=maxi(next,int(n.id)+1)
			if name!="" and name==n.name: code=n.id
		if code=="":
			code=str(next)
			if name=="":
				while used.has("N"+str(next)): next+=1
				name="N"+str(next)
			ops.append({"op":"addNet","name":name,"id":code})
	for p in [a,pin]:
		if p.net=="": ops.append_array(commands(p,code))
	if editor.submit_batch(ops,base):
		label.clear()
		cancel()

func key(code: Key) -> bool:
	match code:
		KEY_ESCAPE: cancel()
		KEY_DELETE:
			if not start.is_empty():
				if start.pin.net!="": editor.submit_batch(commands(start.pin,"0"),base)
				cancel()
			elif not busy(): editor.library.delete_selection()
		KEY_A: editor.library.open()
		KEY_N: editor.net_editor.open()
		_: return false
	return true

func _gui_input(event: InputEvent) -> void:
	if editor.revision<0: return
	if event is InputEventMouseMotion:
		if panning: center-=event.relative/scale_mm
		cursor=world(event.position)
		if dragging!="" or panning or busy(): queue_redraw()
		return
	if not event is InputEventMouseButton: return
	grab_focus()
	cursor=world(event.position)
	if event.button_index==MOUSE_BUTTON_MIDDLE:
		panning=event.pressed
		return
	if not event.pressed:
		if event.button_index==MOUSE_BUTTON_LEFT and dragging!="":
			var s: Dictionary=symbols[dragging]
			var p := loc(s)
			if p.distance_to(View.mm(s.position))>0.01 and event.position.distance_to(screen(View.mm(s.position)+offset))>3:
				editor.submit_batch([{"op":"moveSymbol","id":dragging,"position":Route.coords(Vector2i((p*1e6).round()))}],base)
			cancel()
		return
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		scale_mm=clampf(scale_mm*(1.2 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.2),0.05,30)
		center+=cursor-world(event.position)
	elif event.button_index==MOUSE_BUTTON_RIGHT: cancel()
	elif event.button_index==MOUSE_BUTTON_LEFT:
		if not pending.is_empty():
			place()
			return
		for s in symbols.values():
			for pin in s.pins:
				var at := pin_at(s,pin)
				if screen(at).distance_to(event.position)<minf(10,scale_mm*1.24):
					wire(pin,at)
					queue_redraw()
					return
		cancel()
		for s in symbols.values():
			var d := cursor-loc(s)
			if absf(d.x)<10 and absf(d.y)<float(s.halfHeight)/1e6+3:
				var physical: String=s.get("footprint",s.id)
				if physical=="": return
				editor.select(physical)
				offset=d
				dragging=s.id
				return
		editor.set_selection([])
	queue_redraw()
