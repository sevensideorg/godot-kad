extends ColorRect

var editor
var base := -1
var original := {}
var names := {}
var pads := []
var assignments := {}
var counts := {}
var active := ""
var next_code := 1
var list := Tree.new()
var matrix := Tree.new()
var search := LineEdit.new()
var find_net := LineEdit.new()
var name_input := LineEdit.new()
var scope := OptionButton.new()
var usage: Label
var notice: Label
var selection: Label
var create: Button
var rename: Button
var remove: Button
var assign: Button
var clear_net: Button
var apply: Button
var syncing := false

func setup(app) -> void:
	editor=app
	hide()
	color=Color("07090c88")
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.custom_minimum_size=Vector2(920,544)
	var style: StyleBoxFlat=editor.style("353535",14)
	style.shadow_size=18
	style.border_width_top=2
	style.border_color=Color("629fdc")
	panel.add_theme_stylebox_override("panel",style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation",10)
	panel.add_child(box)
	var header := HBoxContainer.new()
	box.add_child(header)
	editor.label(header,"Net Editor",true).add_theme_font_size_override("font_size",16)
	editor.label(header,"Pad changes leave existing tracks and vias in place.").modulate=Color("c6cbd2")
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation",14)
	editor.add(box,columns,true,true)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x=312
	left.add_theme_constant_override("separation",6)
	editor.add(columns,left)
	add_search(left,find_net,"Find a net")
	find_net.text_changed.connect(func(_s): refresh_nets())
	make_tree(left,list,["Net","Pads","Tracks","Vias"],[137,44,55,44])
	list.item_selected.connect(func():
		if syncing or list.get_selected()==null: return
		choose(list.get_selected().get_metadata(0)))
	usage=editor.label(left,"",true)
	usage.custom_minimum_size.y=24
	name_input.placeholder_text="New or updated net name"
	name_input.max_length=255
	name_input.text_changed.connect(func(_s): controls())
	left.add_child(name_input)
	var actions := HBoxContainer.new()
	left.add_child(actions)
	create=editor.button(actions,"Create","",save_name.bind(true),"Create a new net with this name")
	rename=editor.button(actions,"Rename","",save_name.bind(false),"Rename the selected net")
	editor.add(actions,Control.new(),true)
	remove=editor.button(actions,"Delete","",delete_net)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation",6)
	editor.add(columns,right,true)
	var filters := HBoxContainer.new()
	right.add_child(filters)
	add_search(filters,search,"Find a component, pad or net")
	search.text_changed.connect(func(_s): refresh_pads())
	for label in ["All pads","Selected parts","Unassigned","On target net","Changed pads"]:
		scope.add_item(label)
	scope.item_selected.connect(func(_i): refresh_pads())
	filters.add_child(scope)
	make_tree(right,matrix,["Component","Pad","Current net","Proposed net"],[129,58,135,135])
	matrix.set_column_expand(0,false)
	matrix.set_column_expand(2,true)
	matrix.set_column_expand(3,true)
	matrix.select_mode=Tree.SELECT_MULTI
	matrix.multi_selected.connect(func(_item,_column,_on):
		if not syncing: controls())
	matrix.item_activated.connect(func():
		if not assign.disabled: set_pads(active))
	selection=editor.label(right,"",true)
	selection.custom_minimum_size.y=24
	var edit := HBoxContainer.new()
	right.add_child(edit)
	clear_net=editor.button(edit,"Unassign","",func(): set_pads(""))
	editor.add(edit,Control.new(),true)
	assign=editor.button(edit,"Assign","ListSelect",func(): set_pads(active))
	assign.clip_text=true
	assign.custom_minimum_size.x=218
	box.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	box.add_child(footer)
	notice=editor.label(footer,"",true)
	editor.button(footer,"Cancel","",close)
	apply=editor.button(footer,"Apply changes","",commit)
	apply.add_theme_stylebox_override("normal",editor.style("30679e",7))

func add_search(parent: Control, input: LineEdit, hint: String) -> void:
	input.placeholder_text=hint
	input.clear_button_enabled=true
	input.right_icon=editor.icon("Search")
	editor.add(parent,input,true)

func make_tree(parent: Control, tree: Tree, titles: Array, widths: Array) -> void:
	tree.hide_root=true
	tree.columns=titles.size()
	tree.column_titles_visible=true
	tree.select_mode=Tree.SELECT_ROW
	tree.allow_search=false
	for i in titles.size():
		tree.set_column_title(i,titles[i])
		tree.set_column_custom_minimum_width(i,widths[i])
		tree.set_column_expand(i,i==0)
		tree.set_column_title_alignment(i,HORIZONTAL_ALIGNMENT_LEFT)
	editor.add(parent,tree,true,true)

func open() -> void:
	if editor.revision<0 or editor.has_preview() or editor.layout_waiting or editor.zones.busy or not editor.accept.disabled:
		editor.report("Open a board and finish the current operation before editing nets.")
		return
	var data: Dictionary=editor.view.board
	if not data.netEditingEnabled:
		editor.report("Net editing is unavailable for grouped boards, unsupported zones or invalid net tables.")
		return
	base=editor.revision
	original.clear()
	pads.clear()
	assignments.clear()
	next_code=1
	for n in data.nets:
		if n.id=="0": continue
		original[n.id]=n.name
		next_code=maxi(next_code,int(n.id)+1)
	names=original.duplicate()
	for fp in data.footprints:
		for p in fp.pads:
			pads.append({"id":p.id,"ref":fp.ref,"number":p.number,"package":fp.package,
				"net":"" if p.net=="0" else p.net,"selected":editor.view.selection.has(fp.id),"editable":p.netEditable})
	active=editor.view.active_net
	if not names.has(active): active="" if names.is_empty() else names.keys()[0]
	find_net.text=""
	search.text=""
	scope.select(3 if editor.view.active_net!="" else (0 if editor.view.selection.is_empty() else 1))
	show()
	refresh_nets()
	refresh_pads()
	find_net.grab_focus()

func close() -> void:
	hide()
	editor.view.grab_focus()

func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()

func refresh_nets() -> void:
	syncing=true
	list.clear()
	var root := list.create_item()
	counts.clear()
	for pad in pads:
		var code: String=assignments.get(pad.id,pad.net)
		counts[code]=counts.get(code,0)+1
	var chosen: TreeItem
	for id in names:
		if find_net.text!="" and names[id].findn(find_net.text)<0: continue
		var item := list.create_item(root)
		item.set_metadata(0,id)
		item.set_text(0,names[id])
		item.set_tooltip_text(0,"Net %s   ·   %s" % [id,names[id]])
		if names[id]!=original.get(id): item.set_custom_color(0,Color("88cbff"))
		var used: Dictionary=editor.view.board.netUsage.get(id,{})
		item.set_text(1,str(counts.get(id,0)))
		item.set_text(2,str(int(used.get("tracks",0))))
		item.set_text(3,str(int(used.get("vias",0))))
		if id==active: chosen=item
	if chosen==null: chosen=root.get_first_child()
	if chosen!=null:
		chosen.select(0)
		list.scroll_to_item(chosen)
	syncing=false
	choose(chosen.get_metadata(0) if chosen!=null else "")

func choose(id: String) -> void:
	active=id
	name_input.text=names.get(id,"")
	var used: Dictionary=editor.view.board.netUsage.get(id,{})
	var busy: bool=counts.get(id,0)>0 or used.get("tracks",0)+used.get("vias",0)+used.get("zones",0)+used.get("other",0)>0
	remove.disabled=id=="" or busy
	remove.tooltip_text="Reassign pads and remove copper references first." if busy else "Remove this unused net"
	usage.text="Select a net or create one below." if id=="" else "Net %s    ·    %d zones    ·    %s" % [id,used.get("zones",0),"In use" if busy else "Unused"]
	if scope.selected==3: refresh_pads()
	else: controls()

func save_name(add: bool) -> void:
	var text := name_input.text.strip_edges()
	if text=="" or text in names.values() or text.to_utf8_buffer().size()>255: return
	if add:
		active=str(next_code)
		next_code+=1
	elif active=="": return
	names[active]=text
	find_net.text=""
	refresh_nets()
	refresh_pads()

func delete_net() -> void:
	if remove.disabled: return
	names.erase(active)
	refresh_nets()
	refresh_pads()

func refresh_pads() -> void:
	syncing=true
	matrix.clear()
	var root := matrix.create_item()
	for pad in pads:
		var target: String=assignments.get(pad.id,pad.net)
		if scope.selected==1 and not pad.selected: continue
		if scope.selected==2 and target!="": continue
		if scope.selected==3 and (active=="" or target!=active): continue
		if scope.selected==4 and target==pad.net: continue
		var before: String=original.get(pad.net,"—")
		var after: String=names.get(target,"—")
		var text := "%s.%s %s %s %s" % [pad.ref,pad.number,pad.package,before,after]
		if search.text!="" and text.findn(search.text)<0: continue
		var item := matrix.create_item(root)
		item.set_metadata(0,pad)
		item.set_text(0,pad.ref)
		item.set_icon(0,editor.icon("BoxMesh"))
		item.set_tooltip_text(0,pad.package)
		item.set_text(1,pad.number)
		item.set_text(2,before)
		item.set_text(3,after)
		if target!=pad.net or before!=after:
			item.set_custom_color(3,Color("88cbff"))
			item.set_custom_bg_color(3,Color("273e53"))
		if not pad.editable:
			for i in matrix.columns:
				item.set_selectable(i,false)
				item.set_custom_color(i,Color("888888"))
				item.set_tooltip_text(i,"Needs a numbered copper pad with a unique UUID.")
	syncing=false
	controls()

func selected_pads() -> Array:
	var result := []
	var row := matrix.get_next_selected(null)
	while row!=null:
		result.append(row.get_metadata(0))
		row=matrix.get_next_selected(row)
	return result

func set_pads(code: String) -> void:
	if code!="" and not names.has(code): return
	for pad in selected_pads():
		if not pad.editable: continue
		if pad.net==code: assignments.erase(pad.id)
		else: assignments[pad.id]=code
	refresh_nets()
	refresh_pads()

func operations() -> Array:
	var ops := []
	for id in names:
		if names[id]!=original.get(id):
			ops.append({"op":"renameNet" if original.has(id) else "addNet","id":id,"name":names[id]})
	for id in assignments:
		ops.append({"op":"assignPadNet","id":id,"net":assignments[id]})
	for id in original:
		if not names.has(id): ops.append({"op":"deleteNet","id":id})
	return ops

func controls() -> void:
	var text := name_input.text.strip_edges()
	create.disabled=text=="" or text in names.values() or text.to_utf8_buffer().size()>255
	rename.disabled=create.disabled or active==""
	var selected := selected_pads()
	assign.text="Assign to "+names.get(active,"…")
	assign.tooltip_text=assign.text
	assign.disabled=active=="" or not selected.any(func(p): return assignments.get(p.id,p.net)!=active)
	clear_net.disabled=not selected.any(func(p): return assignments.get(p.id,p.net)!="")
	selection.text="%d selected    ·    Ctrl or Shift to select multiple pads" % selected.size()
	var n := operations().size()
	apply.disabled=n==0 or n>1000
	notice.text="Select a target net and one or more pads." if n==0 else "%d pending changes    ·    Apply as one undo step" % n
	if n>1000: notice.text="Select at most 1,000 changes per edit."
	if text!="" and text!=names.get(active):
		notice.text="This net name is already in use." if text in names.values() else "Click Create or Rename to include the typed name."
		apply.disabled=true
	if text.to_utf8_buffer().size()>255: notice.text="Net names can contain at most 255 UTF-8 bytes."

func commit() -> void:
	if apply.disabled: return
	if editor.submit_batch(operations(),base): close()
