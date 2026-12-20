extends ConfirmationDialog

var editor
var search := LineEdit.new()
var results := ItemList.new()
var pins := ItemList.new()
var preview := Control.new()
var summary: Label
var assign: Button
var file := FileDialog.new()
var worker := preload("res://client.gd").new()
var models := {}
var importing := false
var chosen := ""
var base := -1

func setup(app) -> void:
	editor=app
	title="Symbol Library"
	var box := VBoxContainer.new()
	add_child(box)
	var bar := HBoxContainer.new()
	box.add_child(bar)
	search.placeholder_text="Filter symbols"
	search.clear_button_enabled=true
	search.text_changed.connect(filter)
	editor.add(bar,search,true)
	editor.button(bar,"Project","",open)
	editor.button(bar,"Open .kicad_sym…","Folder",func(): file.popup_centered_ratio(0.75))
	var body := HBoxContainer.new()
	editor.add(box,body,true,true)
	results.custom_minimum_size=Vector2(255,265)
	results.add_theme_constant_override("v_separation",6)
	editor.add(body,results,true,true)
	var detail := VBoxContainer.new()
	detail.custom_minimum_size.x=305
	editor.add(body,detail,true,true)
	preview.custom_minimum_size.y=152
	preview.draw.connect(draw_preview)
	detail.add_child(preview)
	editor.label(detail,"  Pin     Name     ·     Electrical type")
	editor.add(detail,pins,true,true)
	results.item_selected.connect(choose)
	results.item_activated.connect(func(i): choose(i); commit(false))
	summary=editor.label(box,"",true)
	assign=add_button("Assign to selection",true,"assign")
	custom_action.connect(func(_action): commit(true))
	confirmed.connect(commit.bind(false))
	add_child(file)
	file.access=FileDialog.ACCESS_FILESYSTEM
	file.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	file.filters=PackedStringArray(["*.kicad_sym ; KiCad symbols"])
	file.file_selected.connect(read)
	add_child(worker)
	worker.reply.connect(receive)
	worker.unavailable.connect(func(message): summary.text=message)
	visibility_changed.connect(func():
		if not visible: worker.close())

func open() -> void:
	if editor.revision<0 or editor.has_preview(): return
	worker.close()
	base=editor.revision
	load_models(editor.view.board.symbolLibrary,false)
	if not visible: popup_centered(Vector2i(700,430))
	search.grab_focus()

func read(path: String) -> void:
	worker.open("",false)
	load_models({},true)
	summary.text="Reading symbols…"
	worker.send({"command":"symbols","input":path})

func receive(_command: String,result: Dictionary) -> void:
	worker.close()
	if not result.ok:
		summary.text=result.errors[0].message
		return
	load_models(result.data.models,true)
	summary.text="%d single-unit symbols   ·   %d unsupported   ·   Import pin names and types" % [models.size(),result.data.skipped]

func load_models(data: Dictionary,external: bool) -> void:
	models=data
	importing=external
	ok_button_text="Add to project" if external else "Choose footprint…"
	assign.visible=not external
	search.clear()
	filter("")

func filter(text: String) -> void:
	results.clear()
	for key in models:
		if text.is_empty() or key.findn(text)>=0: results.add_item(key)
	if results.item_count: results.select(0)
	choose(0 if results.item_count else -1)

func draw_preview() -> void:
	if chosen=="" or importing: return
	var s: Dictionary=models[chosen]
	var k := minf(9.0,(preview.size.y-28)*0.5e6/float(s.halfHeight))
	preview.draw_rect(Rect2(Vector2.ZERO,preview.size),Color("20252c"))
	editor.circuit.draw_symbol(preview,s,preview.size/2,k,Color("d1e4ef"))

func choose(i: int) -> void:
	preview.visible=not importing
	preview.queue_redraw()
	pins.clear()
	chosen=results.get_item_text(i) if i>=0 else ""
	var exists: bool=importing and editor.view.board.symbolLibrary.has(chosen)
	get_ok_button().disabled=chosen=="" or exists
	assign.disabled=chosen=="" or editor.view.selection.size()!=1
	summary.text="Already in this project" if exists else "Select a symbol, then a footprint with matching pad numbers."
	if chosen=="": return
	var data=models[chosen].pins
	for key in data:
		var pin: Dictionary=data[key] if importing else key
		pins.add_item("  %s      %s    ·    %s" % [key if importing else pin.number,pin.label,pin.type])

func commit(reassign: bool) -> void:
	if get_ok_button().disabled or (reassign and assign.disabled): return
	hide()
	if base!=editor.revision:
		editor.report("The design changed. Open the library again.")
		return
	if importing:
		editor.submit_batch([{"op":"defineSymbol","id":chosen,"definition":models[chosen]}],base)
	elif reassign:
		editor.submit_batch([{"op":"setSymbol","id":editor.view.selected,"model":chosen}],base)
	else:
		editor.library.open({},chosen)
