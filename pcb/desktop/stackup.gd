extends ConfirmationDialog

const COUNTS := [2,4,6,8]
const COLORS := ["49a680","deac54","bf83da","54bed0","dc7763","97ba64","d785ad","558ee6"]

var editor
var rows := VBoxContainer.new()
var table := GridContainer.new()
var section := Control.new()
var count := OptionButton.new()
var thickness := LineEdit.new()
var foils := []
var gaps := []
var message: Label
var base := -1

func setup(app, tab: Control) -> void:
	editor=app
	app.button(tab,"Layer stack…","GridToggle",open)
	var scroll := ScrollContainer.new()
	app.add(tab,scroll,true,true)
	app.add(scroll,rows,true)
	title="Layer stack"
	get_ok_button().text="Apply stack"
	var panel := VBoxContainer.new()
	panel.add_theme_constant_override("separation",10)
	add_child(panel)
	var bar := HBoxContainer.new()
	panel.add_child(bar)
	app.label(bar,"Copper layers")
	for n in COUNTS: count.add_item(str(n),n)
	bar.add_child(count)
	app.label(bar,"    Board (mm)")
	app.add(bar,thickness,true)
	app.button(bar,"Balance FR4","",balance,"Distribute the remaining thickness across the dielectric gaps")
	table.columns=4
	table.add_theme_constant_override("h_separation",18)
	var body := ScrollContainer.new()
	body.custom_minimum_size=Vector2(485,170)
	section.custom_minimum_size.y=76
	section.tooltip_text="Cross-section preview. Copper thickness is exaggerated for visibility."
	section.clip_contents=true
	section.draw.connect(draw_section)
	panel.add_child(section)
	app.add(panel,body,true,true)
	app.add(body,table,true)
	message=app.label(panel,"")
	message.custom_minimum_size=Vector2(485,40)
	count.item_selected.connect(func(_i): populate({}))
	thickness.text_changed.connect(validate)
	confirmed.connect(apply)

func color_for(key: String) -> Color:
	var index := 0 if key=="F.Cu" else -1 if key=="B.Cu" else clampi(key.to_int(),1,6)
	return editor.docks.preferences.get_value("copper_colors",key,Color(COLORS[index]))

func refresh() -> void:
	if visible and base!=editor.revision: hide()
	var view=editor.view
	var layers: Array=view.board.stackup.layers
	if layers==view.copper_layers: return
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	for key in view.copper_layers:
		if key not in layers: view.layers.erase(key)
	view.copper_layers=layers
	editor.layer_checks.clear()
	for key in layers+view.layers.keys().filter(func(k): return not k.ends_with(".Cu")):
		var row := HBoxContainer.new()
		rows.add_child(row)
		var check := CheckBox.new()
		editor.layer_checks[key]=check
		check.text=key
		view.layers[key]=view.layers.get(key,true)
		check.button_pressed=view.layers[key]
		check.toggled.connect(func(v):
			view.layers[key]=v
			editor.set_selection(view.selection.keys()))
		editor.add(row,check,true)
		if key in layers:
			var swatch := ColorPickerButton.new()
			swatch.custom_minimum_size.x=46
			swatch.edit_alpha=false
			swatch.color=color_for(key)
			view.colors[key]=swatch.color
			swatch.color_changed.connect(func(c):
				view.colors[key]=c
				editor.docks.preferences.set_value("copper_colors",key,c)
				view.queue_redraw()
				editor.spatial.refresh())
			row.add_child(swatch)
	for option in [editor.routing.layer,editor.routing.destination,editor.zones.side]:
		option.clear()
		for key in layers: option.add_item(key)

func open() -> void:
	if editor.revision<0 or editor.has_preview() or not editor.accept.disabled:
		editor.report("Finish the current edit before changing the stack.")
		return
	var stack: Dictionary=editor.view.board.stackup
	if not stack.editable or not editor.view.board.routingEnabled:
		editor.report("Read only. Change custom stackups or unsupported copper geometry in KiCad.")
		return
	base=editor.revision
	count.select(COUNTS.find(stack.layers.size()))
	thickness.text=str(float(stack.total)/1e6)
	populate(stack)
	popup_centered(Vector2i(566,460))

func populate(stack: Dictionary) -> void:
	for child in table.get_children():
		table.remove_child(child)
		child.queue_free()
	foils.clear()
	gaps.clear()
	var n := count.get_selected_id()
	for key in ["Layer","Copper (mm)","Insulation","Gap (mm)"]: editor.label(table,key,true)
	for i in n:
		var key := layer_name(i)
		editor.label(table,key).modulate=color_for(key).lightened(0.25)
		field(foils,35000 if stack.is_empty() else stack.foils[i])
		if i==n-1: break
		editor.label(table,"Core" if is_core(i) else "Prepreg")
		field(gaps,0 if stack.is_empty() else stack.gaps[i])
	if stack.is_empty(): balance()
	else: validate()

func field(group: Array,value: int) -> void:
	var box := LineEdit.new()
	box.text=str(value/1e6)
	box.text_changed.connect(validate)
	editor.add(table,box,true)
	group.append(box)

func nm(input: LineEdit) -> int:
	var v := input.text.to_float()
	return roundi(v*1e6) if editor.projects.measure.search(input.text)!=null and v>0 and v<=2147.483647 else 0

func balance() -> void:
	var free := nm(thickness)
	for f in foils: free-=nm(f)
	for i in gaps.size():
		var value := floori(float(free)/(gaps.size()-i))
		gaps[i].text=str(value/1e6)
		free-=value
	validate()

func validate(_s := "") -> void:
	var total := 0
	section.queue_redraw()
	get_ok_button().disabled=true
	for box in foils+gaps:
		var value := nm(box)
		if not value:
			message.text="Enter positive thicknesses in mm, up to six decimal places."
			return
		total+=value
	get_ok_button().disabled=total!=nm(thickness)
	message.text="Total   %.6f mm\n"%(total/1e6)+("Match the board thickness or balance FR4." if get_ok_button().disabled else "Verify the stack with your fabricator. Layers in use cannot be removed.")

func layer_name(i: int) -> String:
	return "F.Cu" if i==0 else "B.Cu" if i==count.get_selected_id()-1 else "In%d.Cu"%i

func is_core(i: int) -> bool:
	return count.get_selected_id()==2 or i%2==1

func draw_section() -> void:
	var total := nm(thickness)
	if total==0: return
	var y := 0.0
	var width := section.size.x
	var scale_y := maxf(0,section.size.y-foils.size()*3)/total
	for i in foils.size():
		var h := 3+scale_y*nm(foils[i])
		var key := layer_name(i)
		section.draw_rect(Rect2(0,y,width,h),color_for(key))
		y+=h
		if i<gaps.size():
			h=scale_y*nm(gaps[i])
			section.draw_rect(Rect2(0,y,width,h),Color("795f40") if is_core(i) else Color("506066"))
			y+=h

func apply() -> void:
	if get_ok_button().disabled or base!=editor.revision: return
	var length := func(box): return str(nm(box))+"nm"
	editor.submit_batch([{"op":"setStackup","count":count.get_selected_id(),"thickness":length.call(thickness),"foils":foils.map(length),"gaps":gaps.map(length)}],base)
