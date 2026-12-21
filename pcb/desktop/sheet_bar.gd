extends HBoxContainer

const Route = preload("res://routing.gd")
var editor
var picker := OptionButton.new()
var actions := MenuButton.new()
var move := MenuButton.new()
var sheets := {}
var ids := []
var current := ""
var target = null
var create_button: Button

func setup(app) -> void:
	editor=app
	editor.label(self,"  Sheet")
	picker.fit_to_longest_item=false
	picker.item_selected.connect(func(i): navigate(ids[i]))
	editor.add(self,picker,true)
	create_button=editor.button(self,"+ Child","",edit.bind(true),"Create a sheet below this one")
	actions.text="Edit sheet"
	add_child(actions)
	var menu := actions.get_popup()
	menu.add_item("Rename…")
	menu.add_item("Delete empty sheet")
	menu.index_pressed.connect(func(i):
		if i==0: edit(false)
		else: editor.submit_batch([{"op":"deleteSheet","id":current}],editor.revision))
	move.text="Move selection to…"
	move.get_popup().index_pressed.connect(func(i): relocate(ids[i]))
	add_child(move)

func path_for(id: String) -> String:
	var result := ""
	while id!="":
		result=" / "+sheets[id].name+result
		id=sheets[id].parent
	return "Root"+result

func refresh(data: Dictionary,first: bool) -> void:
	sheets=data
	var paths := {"Root":""}
	for id in sheets: paths[path_for(id)]=id
	var names := paths.keys()
	names.sort()
	picker.clear()
	move.get_popup().clear()
	ids.clear()
	for title in names:
		ids.append(paths[title])
		picker.add_item(title)
		move.get_popup().add_item(title)
	var retained: bool=editor.view.board.circuit.get("project")!=null
	create_button.disabled=retained
	create_button.tooltip_text="Edit source hierarchy, then Sync" if retained else "Create a child sheet"
	move.disabled=sheets.is_empty() or retained
	if first: current=""
	elif target=="" or sheets.has(target): current=target
	elif not sheets.has(current): current=""
	target=null
	show_current()

func show_current() -> void:
	picker.select(ids.find(current))
	picker.tooltip_text=path_for(current)
	actions.disabled=current=="" or editor.view.board.circuit.get("project")!=null

func navigate(id: String) -> void:
	if id!=current:
		current=id
		show_current()
		editor.circuit.switch_sheet()

func edit(creating: bool) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title="New child sheet" if creating else "Rename sheet"
	var input := LineEdit.new()
	input.placeholder_text="Sheet name"
	input.custom_minimum_size.x=320
	if not creating: input.text=sheets[current].name
	dialog.add_child(input)
	add_child(dialog)
	var rev: int=editor.revision
	var id: String=Route.uuid() if creating else current
	var parent: String=current if creating else sheets[current].parent
	dialog.confirmed.connect(func(): submit(id,parent,input.text,rev))
	dialog.visibility_changed.connect(func():
		if not dialog.visible: dialog.queue_free())
	dialog.popup_centered()
	input.grab_focus()
	input.select_all()

func submit(id: String,parent: String,title: String,rev: int) -> void:
	var op := {"op":"setSheet","id":id,"name":title.strip_edges(),"parent":parent}
	if editor.submit_batch([op],rev): target=id

func relocate(id: String) -> void:
	var ops := []
	for key in editor.view.selection:
		var binding: Dictionary=editor.view.board.design.get("bindings",{}).get(key,{})
		if binding.get("sheet","")!=id: ops.append({"op":"setSymbol","id":key,"sheet":id})
	if ops.is_empty():
		editor.report("Select parts on another sheet first.")
	elif editor.submit_batch(ops,editor.revision):
		target=id
