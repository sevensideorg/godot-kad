extends ColorRect

const Route = preload("res://routing.gd")
const View = preload("res://board_view.gd")
const PAGE = 100

var editor
var view
var worker := preload("res://client.gd").new()
var folder := FileDialog.new()
var directory := ""
var search := LineEdit.new()
var group := OptionButton.new()
var results := ItemList.new()
var count: Label
var previous: Button
var next: Button
var heading: Label
var drawing := Control.new()
var description: Label
var reference := LineEdit.new()
var value := LineEdit.new()
var place: Button
var replacing := {}
var model := ""
var footer_hint: Label
var confirm := ConfirmationDialog.new()
var catalog := []
var matches := []
var offset := 0
var requested := ""
var sent := ""
var part := {}
var module := ""
var draft := []
var preview := []
var incoming := []
var removals := []
var base := -1
var cursor := Vector2.ZERO
var valid_ref := RegEx.new()

func setup(app) -> void:
	editor=app
	view=app.view
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color=Color("07090c88")
	valid_ref.compile("^[A-Za-z][A-Za-z0-9_.-]{0,63}$")
	add_child(worker)
	worker.reply.connect(receive)
	worker.unavailable.connect(error)
	add_child(folder)
	folder.file_mode=FileDialog.FILE_MODE_OPEN_DIR
	folder.access=FileDialog.ACCESS_FILESYSTEM
	folder.title="Select a .pretty library or a directory of libraries"
	folder.dir_selected.connect(scan)
	add_child(confirm)
	confirm.title="Delete footprints"
	confirm.ok_button_text="Delete"
	confirm.confirmed.connect(func(): editor.submit_batch(removals,base))
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.custom_minimum_size=Vector2(848,510)
	var style: StyleBoxFlat=editor.style("353535",14)
	style.shadow_size=18
	style.border_width_top=2
	style.border_color=Color("629fdc")
	panel.add_theme_stylebox_override("panel",style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation",10)
	panel.add_child(box)
	var bar := HBoxContainer.new()
	box.add_child(bar)
	var title: Label=editor.label(bar,"Footprint Library",true)
	title.add_theme_font_size_override("font_size",16)
	editor.button(bar,"Default libraries","",scan.bind(""))
	editor.button(bar,"Open folder…","Folder",func(): folder.popup_centered_ratio(0.65))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation",14)
	editor.add(box,cols,true,true)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation",6)
	editor.add(cols,left,true)
	var filters := HBoxContainer.new()
	left.add_child(filters)
	search.placeholder_text="Search footprints"
	search.clear_button_enabled=true
	search.right_icon=editor.icon("Search")
	search.text_changed.connect(filter)
	editor.add(filters,search,true)
	group.custom_minimum_size.x=166
	group.fit_to_longest_item=false
	group.clip_text=true
	group.item_selected.connect(func(_i): filter(search.text))
	filters.add_child(group)
	results.item_selected.connect(choose)
	results.add_theme_constant_override("v_separation",6)
	editor.add(left,results,true,true)
	var pages := HBoxContainer.new()
	left.add_child(pages)
	count=editor.label(pages,"",true)
	previous=editor.button(pages,"Previous","",page.bind(-PAGE))
	next=editor.button(pages,"Next","",page.bind(PAGE))
	var right := VBoxContainer.new()
	right.custom_minimum_size.x=334
	right.add_theme_constant_override("separation",7)
	cols.add_child(right)
	heading=editor.label(right,"",true)
	heading.add_theme_font_size_override("font_size",14)
	editor.add(right,drawing,true,true)
	drawing.draw.connect(draw_pads)
	description=editor.label(right,"",true)
	description.custom_minimum_size.y=32
	description.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	for pair in [["Reference",reference],["Value",value]]:
		var row := HBoxContainer.new()
		right.add_child(row)
		editor.label(row,pair[0]).custom_minimum_size.x=84
		editor.add(row,pair[1],true)
	reference.max_length=64
	value.max_length=512
	reference.text_changed.connect(validate)
	box.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	box.add_child(footer)
	footer_hint=editor.label(footer,"",true)
	editor.button(footer,"Cancel","",close)
	place=editor.button(footer,"Place footprint","BoxMesh",start)
	place.add_theme_stylebox_override("normal",editor.style("30679e",7))

func available() -> bool:
	if editor.revision<0 or editor.has_preview() or editor.layout_waiting or editor.zones.busy:
		editor.report("Open a board and finish the current operation first.")
		return false
	if not view.board.partsEnabled:
		editor.report("Cannot add or remove parts on grouped boards or boards with unsupported zones.")
		return false
	return true

func change_package() -> void:
	if view.selection.size()!=1 or not view.movable:
		editor.report("Select a single unlocked footprint.")
		return
	open(editor.current)

func open(target: Dictionary={},symbol_model: String="") -> void:
	if not available(): return
	replacing=target
	model=symbol_model
	base=editor.revision
	reference.editable=replacing.is_empty()
	value.editable=reference.editable
	footer_hint.text="New pads have no net assignment." if reference.editable else "Matches by pad number. Review routing after replacement."
	place.text="Place symbol" if editor.circuit.active() else "Place footprint"
	if not replacing.is_empty(): place.text="Review replacement"
	if model!="":
		place.text="Place "+model
		search.clear()
	show()
	search.grab_focus()
	search.select_all()
	scan(directory)

func close() -> void:
	hide()
	worker.close()
	view.grab_focus()

func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()

func error(message: String) -> void:
	description.text=message
	description.tooltip_text=message
	place.disabled=true

func scan(path: String) -> void:
	directory=path
	catalog.clear()
	group.clear()
	group.add_item("All libraries")
	filter(search.text)
	count.text="Loading libraries…"
	worker.open(editor.board_path,false)
	sent=""
	worker.send({"command":"library","directory":directory})

func receive(_command: String, reply: Dictionary) -> void:
	if sent!=requested:
		fetch()
		return
	if not reply.ok:
		if sent=="": count.text="Cannot open library"
		error(str(reply.errors[0].message))
		return
	if sent=="":
		var libraries := {}
		for key in reply.data.items:
			var lib: String=key.get_slice(":",0)
			libraries[lib]=true
			if lib=="Starter": catalog.push_front(key)
			else: catalog.append(key)
		for lib in libraries: group.add_item(lib)
		filter(search.text)
		return
	part=reply.data.footprint
	module=reply.data.module
	var name_only := requested.get_slice(":",1)
	var prefix := name_only.get_slice("_",0).to_upper()
	if prefix not in ["C","R","J","D","L","Q","SW","Y","F","LED","TP"]:
		prefix="J" if requested.begins_with("Connector") else "U"
	if model!="": prefix=view.board.symbolLibrary[model].prefix
	reference.text=unique(prefix,used_refs()) if replacing.is_empty() else replacing.ref
	value.text=part.value if replacing.is_empty() else replacing.value
	if model!="": value.text=model.trim_prefix("KiCad:")
	description.text="%s   ·   %d pads   ·   Front" % [requested.get_slice(":",0),part.pads.size()]
	description.tooltip_text=requested
	validate(reference.text)
	drawing.queue_redraw()

func filter(query: String) -> void:
	var words := query.to_lower().split(" ",false)
	var prefix := group.get_item_text(group.selected)+":" if group.selected>0 else ""
	matches.clear()
	for key in catalog:
		if not key.begins_with(prefix): continue
		var found := true
		for word in words:
			if key.findn(word)<0:
				found=false
				break
		if found: matches.append(key)
	offset=0
	page(0)

func page(delta: int) -> void:
	offset+=delta
	results.clear()
	var end := mini(offset+PAGE,matches.size())
	for i in range(offset,end):
		results.add_item(matches[i],editor.icon("BoxMesh"))
	previous.disabled=offset==0
	next.disabled=end==matches.size()
	count.text="%d – %d of %d footprints" % [offset+1,end,matches.size()] if end else "No matching footprints"
	if end: results.select(0)
	choose(0 if end else -1)

func choose(index: int) -> void:
	requested=results.get_item_text(index) if index>=0 else ""
	part={}
	module=""
	place.disabled=true
	reference.text=""
	value.text=""
	heading.text=requested.get_slice(":",1)
	heading.tooltip_text=requested
	description.text="Loading…" if index>=0 else ""
	drawing.queue_redraw()
	fetch()

func fetch() -> void:
	if requested!="" and worker.pending=="":
		sent=requested
		worker.send({"command":"library","package":sent,"directory":directory})

func used_refs() -> Dictionary:
	var used := {}
	for fp in view.board.footprints: used[fp.ref.to_upper()]=true
	return used

func unique(prefix: String, used: Dictionary) -> String:
	var i := 1
	while used.has(prefix+str(i)): i+=1
	used[prefix+str(i)]=true
	return prefix+str(i)

func validate(text: String) -> void:
	var valid := not replacing.is_empty() or (valid_ref.search(text)!=null and not used_refs().has(text.to_upper()))
	reference.modulate=Color.WHITE if valid else Color("ff967c")
	reference.tooltip_text="" if valid else "Enter an unused reference, for example R12."
	place.disabled=part.is_empty() or not valid
	if model!="" and not part.is_empty():
		var required: Array=view.board.symbolLibrary[model].pins
		var numbers := {}
		for pad in part.pads:
			if pad.number!="" and pad.kind!="np_thru_hole": numbers[pad.number]=true
		var compatible := numbers.size()==required.size() and required.all(func(pin): return numbers.has(pin.number))
		place.disabled=place.disabled or not compatible
		footer_hint.text="Matching pin numbers" if compatible else "Choose a package with the same pin numbers."

func draw_pads() -> void:
	var area := drawing.size
	drawing.draw_rect(Rect2(Vector2.ZERO,area),Color("202326"))
	if part.is_empty() or area.x<=60 or area.y<=60: return
	var bounds := Rect2(View.mm(part.pads[0].local),Vector2.ZERO)
	for pad in part.pads:
		var pos := View.mm(pad.local)
		var half := View.mm(pad.size)/2
		var angle := deg_to_rad(float(pad.angle))
		var radius := Vector2(half.x,0).rotated(angle).abs()+Vector2(0,half.y).rotated(angle).abs()
		bounds=bounds.expand(pos-radius).expand(pos+radius)
	if bounds.size.x<=0 or bounds.size.y<=0: return
	var k := minf((area.x-60)/bounds.size.x,(area.y-60)/bounds.size.y)
	var origin := area/2-bounds.get_center()*k
	var step := k
	if not is_finite(step) or step<=0: return
	while step<16: step*=2
	while step>34: step/=2
	for i in range(ceili(area.x/step)):
		var x := fposmod(origin.x,step)+i*step
		drawing.draw_line(Vector2(x,0),Vector2(x,area.y),Color("303438"))
	for i in range(ceili(area.y/step)):
		var y := fposmod(origin.y,step)+i*step
		drawing.draw_line(Vector2(0,y),Vector2(area.x,y),Color("303438"))
	for pad in part.pads:
		var pos := origin+View.mm(pad.local)*k
		var wh := View.mm(pad.size)*k
		drawing.draw_set_transform(pos,-deg_to_rad(float(pad.angle)))
		var ink := Color("f0c879") if pad.number=="1" else Color("d8b782")
		var ratio := float(pad.roundRatio) if pad.shape=="roundrect" else (0.0 if pad.shape=="rect" else 0.5)
		pad_shape(wh,ink,ratio)
		if pad.drillSize!=null:
			pad_shape(View.mm(pad.drillSize)*k,Color("202326"),0.5)
		drawing.draw_set_transform(Vector2.ZERO)
		if minf(wh.x,wh.y)>14:
			drawing.draw_string(get_theme_default_font(),pos+Vector2(-22,4),pad.number,HORIZONTAL_ALIGNMENT_CENTER,44,12,Color.WHITE if pad.drillSize!=null else Color("202326"))
	drawing.draw_string(get_theme_default_font(),Vector2(8,area.y-9),"Pad span    %.2f × %.2f mm" % [bounds.size.x,bounds.size.y],HORIZONTAL_ALIGNMENT_LEFT,-1,11,Color("bdc5cc"))

func pad_shape(wh: Vector2, ink: Color, ratio: float) -> void:
	var rect := Rect2(-wh/2,wh)
	if ratio<=0 or minf(wh.x,wh.y)<3:
		drawing.draw_rect(rect,ink)
		return
	var shape := StyleBoxFlat.new()
	shape.bg_color=ink
	shape.set_corner_radius_all(roundi(minf(wh.x,wh.y)*minf(ratio,0.5)))
	drawing.draw_style_box(shape,rect)

func start() -> void:
	validate(reference.text)
	if not visible or place.disabled or not available(): return
	if not replacing.is_empty():
		var change := {"op":"replaceFootprint","id":replacing.id,"package":requested,"module":module}
		var review := {"transaction":Route.uuid(),"baseRevision":base,"operations":[change]}
		if editor.client.send({"command":"diff","plan":review}):
			close()
			editor.docks.focus("AI Review")
		return
	var op := {"op":"addFootprint","id":Route.uuid(),"package":requested,"module":module,"ref":reference.text,"value":value.text}
	if model!="": op.model=model
	part.ref=op.ref
	part.value=op.value
	close()
	if editor.circuit.active():
		editor.circuit.begin(op)
		return
	begin([{"op":op,"fp":part,"offset":Vector2i.ZERO}],view.world(view.size/2))

func copy_selection() -> void:
	if not available() or view.selection.is_empty(): return
	var anchor := Route.point(editor.current.position)
	var used := used_refs()
	var items := []
	for id in view.selection:
		var fp: Dictionary=view.by_id[id].duplicate(true)
		if not fp.editable:
			editor.report("Selection contains an unsupported footprint.")
			return
		var prefix: String=fp.ref.to_upper()
		while prefix.length() and prefix[-1].is_valid_int(): prefix=prefix.left(-1)
		fp.ref=unique(prefix if valid_ref.search(prefix) else "U",used)
		fp.locked=false
		for pad in fp.pads: pad.net=""
		var op := {"op":"duplicateFootprint","id":Route.uuid(),"source":id,"ref":fp.ref}
		items.append({"op":op,"fp":fp,"offset":Route.point(fp.position)-anchor})
	begin(items,View.mm(editor.current.position)+Vector2(2.5,2.5))

func begin(items: Array, at: Vector2) -> void:
	editor.docks.focus("Scene")
	editor.set_tool("move")
	editor.set_selection([])
	view.grab_focus()
	view.collect_targets()
	base=editor.revision
	cursor=view.snapped_point(at)
	draft=items
	view.queue_redraw()
	editor.report("Place %d footprint(s)   ·   Click to place   ·   Esc to cancel   ·   Pads have no nets" % items.size())

func cancel() -> void:
	draft=[]
	view.queue_redraw()

func pointer(event: InputEvent) -> void:
	cursor=view.snapped_point(view.world(event.position))
	view.queue_redraw()
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_RIGHT:
			cancel()
		elif event.button_index==MOUSE_BUTTON_LEFT:
			var ops := []
			var point := Vector2i((cursor*1e6).round())
			if view.snap and not view.snap_points:
				point=Vector2i((cursor/view.grid_mm).round())*roundi(view.grid_mm*1e6)
			for item in draft:
				item.op.position=Route.coords(point+item.offset)
				ops.append(item.op)
			if editor.submit_batch(ops,base): cancel()

func delete_selection() -> void:
	if not available() or view.selection.is_empty(): return
	removals=[]
	for id in view.selection:
		if not view.by_id[id].movable:
			editor.report("Cannot delete a locked or unsupported footprint.")
			return
		removals.append({"op":"deleteFootprint","id":id})
	base=editor.revision
	confirm.dialog_text="Delete %d selected footprint(s)? Tracks and vias will remain." % removals.size()
	confirm.popup_centered()

func overlay() -> void:
	for item in draft:
		var pos := cursor+Vector2(item.offset)/1e6
		view.draw_part(item.fp,pos)
		var extent: Vector2 = View.body(item.fp)*view.factor()+Vector2.ONE*4
		view.draw_set_transform(view.screen(pos),-deg_to_rad(float(item.fp.angle)))
		view.draw_rect(Rect2(-extent,extent*2),Color("71c1ff"),false,1.5)
		view.draw_set_transform(Vector2.ZERO)
	for change in preview:
		if change.afterFootprint==null:
			var fp: Dictionary=change.beforeFootprint
			view.outline(fp.id,view.screen(View.mm(fp.position)),float(fp.angle),Color("ff745e"))
		else:
			view.draw_part(change.afterFootprint,View.mm(change.afterFootprint.position))
