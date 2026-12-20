extends VBoxContainer

const DIMENSIONS := {"width":"Trace width","clearance":"Min. gap","size":"Via diameter","drill":"Via drill"}
const DEFAULTS := {"width":"250000","clearance":"200000","size":"600000","drill":"300000"}
var editor
var picker := OptionButton.new()
var class_name_input := LineEdit.new()
var inputs := {}
var members := ItemList.new()
var remove: Button
var status := Label.new()
var base := -1
var target := ""

func setup(app) -> void:
	editor=app
	var heading: Label=editor.label(self,"  Net classes     /     mm")
	heading.custom_minimum_size.y=28
	heading.add_theme_color_override("font_color",Color("8dc6ff"))
	picker.fit_to_longest_item=false
	picker.item_selected.connect(choose)
	add_child(picker)
	class_name_input.placeholder_text="New class name"
	add_child(class_name_input)
	for key in DIMENSIONS:
		var row := HBoxContainer.new()
		add_child(row)
		editor.label(row,"  "+DIMENSIONS[key]).custom_minimum_size.x=120
		inputs[key]=editor.add(row,LineEdit.new(),true)
	editor.label(self,"  Member nets    ·    Ctrl / Shift")
	members.select_mode=ItemList.SELECT_MULTI
	members.custom_minimum_size.y=88
	editor.add(self,members,true,true)
	var bar := HBoxContainer.new()
	add_child(bar)
	editor.button(bar,"Apply","",commit.bind(false))
	remove=editor.button(bar,"Delete class","",commit.bind(true))
	status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_color_override("font_color",Color("b2c2ce"))
	add_child(status)

func refresh(first: bool) -> void:
	if not first and base==editor.revision: return
	var selected := target if not first else ""
	if selected=="" and picker.selected>0 and not first: selected=picker.get_item_text(picker.selected)
	base=editor.revision
	target=""
	picker.clear()
	picker.add_item("+ New class")
	var index := 0
	for key in editor.view.board.design.classes:
		picker.add_item(key)
		if selected==key: index=picker.item_count-1
	picker.select(index)
	choose(index)

func choose(index: int) -> void:
	var data: Dictionary=editor.view.board
	var key := picker.get_item_text(index) if index>0 else ""
	var rule: Dictionary=data.design.classes.get(key,DEFAULTS)
	class_name_input.text=key
	class_name_input.editable=index==0
	remove.disabled=index==0
	for field in inputs: inputs[field].text=str(float(rule[field])/1e6)
	members.clear()
	for n in data.nets:
		if n.id=="0": continue
		var active: String=data.netRules.get(n.id,{}).get("name","")
		var row := members.add_item(n.name+("   ·   "+active if active!="" else ""))
		members.set_item_metadata(row,n.name)
		if active!="" and active!=key: members.set_item_disabled(row,true)
		elif active!="": members.select(row,false)
	status.text="Routing uses these sizes for new copper. The larger gap applies in PCB Studio DRC."

func commit(deleting: bool) -> void:
	var key := class_name_input.text.strip_edges()
	if key=="" or (picker.selected==0 and editor.view.board.design.classes.has(key)):
		status.text="Enter an unused class name."
		return
	var op := {"id":key,"op":"deleteNetClass" if deleting else "setNetClass"}
	if not deleting:
		op.nets=[]
		for i in members.get_selected_items(): op.nets.append(members.get_item_metadata(i))
		for k in inputs: op[k]=inputs[k].text.strip_edges()+"mm"
	if editor.submit_batch([op],base): target=key
