extends VBoxContainer

const Route = preload("res://routing.gd")
const UNIT := 1000000
const SIDES := ["F.SilkS","B.SilkS","Dwgs.User"]
const ACCENT := Color("ffbd67")
var editor
var view
var picker := OptionButton.new()
var side := OptionButton.new()
var fill := CheckBox.new()
var help := Label.new()
var fields := {}
var actions := {}
var tools := []
var items := {}
var draft := {}
var selected := ""
var base := -1
var pending := ""
var changed := false
var drawing := false
var points := []
var handle := -1
var cursor := Vector2i.ZERO
var previous := Vector2i.ZERO
var preview := []

func setup(app) -> void:
	editor=app
	view=app.view
	var title: Label=editor.label(self,"  Drawing & silk     /     mm")
	title.custom_minimum_size.y=28
	title.add_theme_color_override("font_color",ACCENT)
	picker.fit_to_longest_item=false
	picker.clip_text=true
	add_child(picker)
	picker.item_selected.connect(func(i): select_item(picker.get_item_metadata(i)))
	for group in [{"text":"Text","line":"Line","rect":"Box"},{"circle":"Circle","poly":"Polygon","dimension":"Dim"}]:
		var row := HBoxContainer.new()
		add_child(row)
		for kind in group:
			var b: Button=editor.button(row,group[kind],"",begin.bind(kind))
			b.size_flags_horizontal=SIZE_EXPAND_FILL
			tools.append(b)
	add_child(HSeparator.new())
	side.add_item("Front     /     F.SilkS")
	side.add_item("Back     /     B.SilkS")
	side.add_item("Drawing   /   Dwgs.User")
	add_child(side)
	side.item_selected.connect(func(i):
		if not draft.is_empty():
			draft.layer=SIDES[i]
			editor.layer_checks[draft.layer].button_pressed=true
			modified())
	for key in ["Text","Height","Angle °","Stroke","Offset","X","Y","End X","End Y"]:
		var row := HBoxContainer.new()
		add_child(row)
		editor.label(row,"  "+key).custom_minimum_size.x=82
		var input := LineEdit.new()
		fields[key]=input
		editor.add(row,input,true)
		input.text_changed.connect(func(_s): typed(key))
		input.text_submitted.connect(func(_s): apply())
	fill.text="Solid fill"
	add_child(fill)
	fill.toggled.connect(func(on):
		draft.filled=on
		modified())
	var bar := HBoxContainer.new()
	add_child(bar)
	actions.apply=editor.button(bar,"Apply","",apply)
	actions.cancel=editor.button(bar,"Cancel","",cancel)
	actions.remove=editor.button(bar,"Delete","",remove)
	help.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	help.add_theme_color_override("font_color",Color("bcc9d5"))
	add_child(help)
	visible=false
	controls()

func reset() -> void:
	items.clear()
	preview.clear()
	base=-1
	pending=""
	select_item("")

func enter(on: bool) -> void:
	if visible and not on: cancel()
	visible=on
	view.queue_redraw()

static func pair(p: Vector2i) -> Array:
	return [str(p.x),str(p.y)]

static func rotate_nm(p: Vector2i, angle: float) -> Vector2i:
	# Keep local coordinates in double precision until the final nm rounding.
	var a := deg_to_rad(angle)
	return Vector2i(roundi(p.x*cos(a)-p.y*sin(a)),roundi(p.x*sin(a)+p.y*cos(a)))

static func reference(fp: Dictionary, local: Array) -> Dictionary:
	var item: Dictionary=fp.reference.duplicate()
	var offset := rotate_nm(Route.point(local),-float(fp.angle))
	item.position=pair(Route.point(fp.position)+offset)
	item.kind="reference"
	item.text=fp.ref
	item.id=fp.id
	item.editable=fp.movable
	return item

func refresh(first: bool) -> void:
	if not first and base==view.revision: return
	if not first and changed and pending=="": editor.report("Board changed. Silk draft discarded.")
	base=view.revision
	items=view.board.silk.duplicate()
	for fp in view.board.footprints:
		if fp.has("reference") and fp.reference.visible:
			items[fp.id]=reference(fp,fp.reference.local)
	picker.clear()
	picker.add_item("Select a marking…")
	picker.set_item_metadata(0,"")
	for item in items.values():
		var title: String=item.get("text",item.kind.capitalize())
		picker.add_item(("%s    ·    %s" % [title,item.layer])+("" if item.editable else "   🔒"))
		picker.set_item_metadata(picker.item_count-1,item.id)
	var target := pending if pending!="" else selected
	pending=""
	select_item(target if items.has(target) else "")

static func vertices(item: Dictionary) -> Array:
	if item.kind=="poly": return item.points.map(Route.point)
	var result := [Route.point(item.position)]
	if item.has("end"): result.append(Route.point(item.end))
	return result

func select_item(id: String) -> void:
	selected=id
	changed=false
	drawing=false
	handle=-1
	draft=items[id].duplicate(true) if items.has(id) else {}
	points=vertices(draft) if not draft.is_empty() else []
	for i in picker.item_count:
		if picker.get_item_metadata(i)==id: picker.select(i)
	populate()

func begin(kind: String) -> void:
	if pending!="" or not view.board.get("silkEnabled",false): return
	select_item("")
	draft={"kind":kind,"layer":SIDES[side.selected],"width":"150000","editable":true}
	if kind=="dimension":
		draft.layer="Dwgs.User"
		draft.offset="3000000"
	editor.layer_checks[draft.layer].button_pressed=true
	if kind=="text":
		draft.merge({"text":"PCB","height":"1200000","angle":"0"})
	elif kind not in ["line","dimension"]: draft.filled=kind=="poly"
	drawing=true
	changed=true
	populate()
	view.grab_focus()

func populate() -> void:
	if not draft.is_empty():
		side.select(SIDES.find(draft.layer))
		fields.Text.text=draft.get("text","")
		fields.Height.text=fmt(int(draft.get("height",0)))
		fields["Angle °"].text=draft.get("angle","0")
		fields.Offset.text=fmt(int(draft.get("offset",0)))
		fields.Stroke.text=fmt(int(draft.get("width",0)))
		fill.set_pressed_no_signal(draft.get("filled",false))
	update_coords()
	controls()

static func fmt(n: int) -> String:
	return ("%.6f" % (float(n)/UNIT)).rstrip("0").rstrip(".")

func update_coords() -> void:
	for i in mini(points.size(),2):
		var prefix := "" if i==0 else "End "
		fields[prefix+"X"].text=fmt(points[i].x)
		fields[prefix+"Y"].text=fmt(points[i].y)

func typed(key: String) -> void:
	if draft.is_empty(): return
	var s: String=fields[key].text
	var value := roundi(clampf(s.to_float()*UNIT,-2147483647,2147483647))
	match key:
		"Text": draft.text=s
		"Offset": draft.offset=str(value)
		"Stroke": draft.width=str(value)
		"Height": draft.height=str(value)
		"Angle °": draft.angle=s
		_:
			var i := 1 if key.begins_with("End") else 0
			if key.ends_with("X"): points[i].x=value
			else: points[i].y=value
	modified()

func modified() -> void:
	changed=true
	controls()

func controls() -> void:
	var kind: String=draft.get("kind","")
	var ready: bool=draft.get("editable",false) and pending==""
	var valid := true
	var enabled: bool=view.board.get("silkEnabled",false)
	for b in tools: b.disabled=not enabled or pending!=""
	picker.disabled=pending!=""
	side.disabled=not enabled or pending!="" or kind in ["reference","dimension"] or (kind!="" and not ready)
	fill.visible=kind in ["circle","rect","poly"]
	fill.disabled=not ready
	for key in fields:
		var show_field := false
		match key:
			"Text","Height","Angle °": show_field=kind=="text"
			"Offset": show_field=kind=="dimension"
			"Stroke": show_field=kind!="" and kind!="reference"
			"X","Y": show_field=not points.is_empty() and kind!="poly"
			_: show_field=points.size()==2 and kind!="poly"
		fields[key].get_parent().visible=show_field
		fields[key].editable=ready
		if show_field:
			var s: String=fields[key].text
			if key=="Text": valid=valid and not s.strip_edges().is_empty()
			else:
				valid=valid and s.is_valid_float() and "e" not in s.to_lower() and s.get_slice(".",1).length()<=6 and absf(s.to_float())<=2147.483647
				if key in ["Stroke","Height"]: valid=valid and s.to_float()>0
	actions.remove.disabled=not ready or selected=="" or kind=="reference"
	actions.cancel.disabled=pending!="" or (not changed and selected=="")
	actions.apply.disabled=not ready or not valid or not changed or (drawing and (kind!="poly" or points.size()<3))
	if not enabled: help.text="Silk editing is unavailable on grouped boards."
	elif not valid: help.text="Check the text and dimensions."
	elif kind=="": help.text="Pick a reference or marking on the board, or choose a tool above."
	elif pending!="": help.text="Applying…"
	elif not ready: help.text="Read only   ·   Locked or unsupported."
	elif drawing and kind=="poly": help.text="Click corners. Backspace removes the last point. Enter closes and applies."
	elif drawing: help.text="Click to place text." if kind=="text" else "Click two points to set the shape."
	elif kind in ["text","reference"]: help.text="Drag to move. Enter applies. Esc cancels."
	else: help.text="Drag to move or adjust handles. Enter applies. Esc cancels."
	view.queue_redraw()

func cancel() -> void:
	if pending=="": select_item(selected if changed else "")

func apply() -> void:
	if actions.apply.disabled: return
	var id := Route.uuid() if selected=="" else selected
	var op := {"op":"addSilk" if selected=="" else "updateSilk","id":id}
	if draft.kind=="reference":
		var fp: Dictionary=view.by_id[id]
		var local := rotate_nm(points[0]-Route.point(fp.position),float(fp.angle))
		op.op="moveReference"
		op.local=Route.coords(local)
	else:
		if selected=="": op.kind=draft.kind
		op.layer=draft.layer
		if draft.kind=="dimension": op.offset=draft.offset+"nm"
		op.width=draft.width+"nm"
		if draft.kind=="poly": op.points=points.map(Route.coords)
		else: op.position=Route.coords(points[0])
		if draft.kind=="text":
			op.merge({"text":draft.text,"height":draft.height+"nm","angle":draft.angle})
		elif draft.kind!="poly": op.end=Route.coords(points[1])
		if draft.has("filled"): op.filled=draft.filled
	if editor.submit_batch([op],base):
		pending=id
		controls()

func remove() -> void:
	if not actions.remove.disabled and editor.submit_batch([{"op":"deleteSilk","id":selected}],base):
		pending=selected
		controls()

func key(code: Key) -> bool:
	match code:
		KEY_ESCAPE: cancel()
		KEY_ENTER,KEY_KP_ENTER: apply()
		KEY_DELETE: remove()
		KEY_BACKSPACE:
			if drawing and not points.is_empty():
				points.pop_back()
				controls()
		_: return false
	return true

static func path(kind: String, pts: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	if pts.is_empty(): return result
	var a := Vector2(pts[0])/UNIT
	if pts.size()==2 and kind in ["rect","circle"]:
		var b := Vector2(pts[1])/UNIT
		if kind=="rect": return PackedVector2Array([a,Vector2(b.x,a.y),b,Vector2(a.x,b.y)])
		var radius := a.distance_to(b)
		for i in 64: result.append(a+Vector2.from_angle(TAU*i/64)*radius)
	else:
		for p in pts: result.append(Vector2(p)/UNIT)
	return result

func pixels(item: Dictionary, pts: Array) -> PackedVector2Array:
	var shape := path(item.kind,pts)
	for i in shape.size(): shape[i]=view.screen(shape[i])
	if item.kind=="dimension" and shape.size()==2:
		var delta: Vector2 = (shape[1]-shape[0]).normalized().rotated(PI/2)*float(item.offset)*view.factor()/UNIT
		return PackedVector2Array([shape[0],shape[0]+delta,shape[1]+delta,shape[1]])
	return shape

func shown(item: Dictionary) -> bool:
	if not view.layers[item.layer]: return false
	return item.kind!="reference" or (view.layers.References and view.visible_part(view.by_id[item.id]))

func pick(at: Vector2) -> String:
	var best := 8.0
	var id := ""
	for item in items.values():
		if not shown(item): continue
		var shape := pixels(item,vertices(item))
		if shape.size()==1:
			var pos := (at-shape[0]).rotated(deg_to_rad(float(item.angle))).abs()
			var h := maxf(10,float(item.height)*view.factor()/UNIT)
			var d := (pos-Vector2(h*item.text.length()*0.38,h*0.5)).max(Vector2.ZERO).length()
			if d<best:
				best=d
				id=item.id
			continue
		if item.get("filled",false) and Geometry2D.is_point_in_polygon(at,shape) and best>1:
			id=item.id
			best=1
		if item.kind not in ["line","dimension"]: shape.append(shape[0])
		for i in range(1,shape.size()):
			var d := at.distance_to(Geometry2D.get_closest_point_to_segment(at,shape[i-1],shape[i]))
			if d<best:
				best=d
				id=item.id
	return id

func pointer(event: InputEvent) -> void:
	if pending!="": return
	var world: Vector2=view.snapped_point(view.world(event.position))
	var step := roundi(view.grid_mm*UNIT) if view.snap and not view.snap_points else 1
	cursor=Vector2i(roundi(world.x*UNIT/step)*step,roundi(world.y*UNIT/step)*step)
	if event is InputEventMouseMotion:
		if handle!=-1 and previous!=cursor:
			if handle==-2:
				for i in points.size(): points[i]+=cursor-previous
			else: points[handle]=cursor
			previous=cursor
			update_coords()
			modified()
		elif drawing: view.queue_redraw()
		return
	if event.button_index==MOUSE_BUTTON_RIGHT and event.pressed: cancel()
	if event.button_index!=MOUSE_BUTTON_LEFT: return
	if not event.pressed:
		handle=-1
		return
	if drawing:
		if points.is_empty() or points.back()!=cursor: points.append(cursor)
		drawing=draft.kind=="poly" or (draft.kind!="text" and points.size()<2)
		update_coords()
		controls()
		return
	previous=cursor
	if draft.get("editable",false) and shown(draft):
		for i in points.size():
			if view.screen(Vector2(points[i])/UNIT).distance_to(event.position)<8:
				handle=-2 if draft.kind=="circle" and i==0 else i
				return
	var id := pick(event.position)
	if id!=selected: select_item(id)
	if id!="" and draft.editable: handle=-2

func paint_text(canvas: CanvasItem, item: Dictionary, at: Vector2, ink: Color) -> void:
	var font: Font=view.get_theme_default_font()
	var size := clampi(roundi(float(item.height)*view.factor()*1.3/UNIT),10,512)
	var scale := Vector2(-1,1) if item.layer=="B.SilkS" else Vector2.ONE
	canvas.draw_set_transform(at,-deg_to_rad(float(item.angle)),scale)
	var span := font.get_string_size(item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size)
	var pos := Vector2(-span.x/2,(font.get_ascent(size)-font.get_descent(size))/2)
	if ink==ACCENT:
		canvas.draw_rect(Rect2(-span/2,span).grow(3),Color(ACCENT,0.7),false,1)
	canvas.draw_string_outline(font,pos,item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,2,Color("18362e"))
	canvas.draw_string(font,pos,item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,ink)
	canvas.draw_set_transform(Vector2.ZERO)

func paint(item: Dictionary, pts: Array, ink: Color) -> void:
	var shape := pixels(item,pts)
	if shape.is_empty(): return
	if item.has("text"):
		paint_text(view,item,shape[0],ink)
	elif shape.size()>1:
		if item.get("filled",false) and shape.size()>=3 and not Geometry2D.triangulate_polygon(shape).is_empty():
			view.draw_colored_polygon(shape,ink)
		if item.kind not in ["line","dimension"]: shape.append(shape[0])
		if item.kind=="dimension" and shape.size()==4:
			var axis := (shape[2]-shape[1]).normalized()
			for i in [1,2]:
				var v := axis*(8 if i==1 else -8)
				for angle in [-0.4,0.4]:
					view.draw_line(shape[i],shape[i]+v.rotated(angle),ink,1.5,true)
			var label := "%.3f mm" % (Vector2(pts[0]).distance_to(Vector2(pts[1]))/UNIT)
			var center := (shape[1]+shape[2])*0.5
			var font: Font=view.get_theme_default_font()
			var pos := center-Vector2(font.get_string_size(label,0,-1,14).x*0.5,5)
			view.draw_string_outline(font,pos,label,0,-1,14,4,Color("17212f"))
			view.draw_string(font,pos,label,0,-1,14,ink)
		view.draw_polyline(shape,ink,maxf(1,float(item.width)*view.factor()/UNIT),true)

func overlay() -> void:
	for item in view.board.silk.values():
		if shown(item) and (not visible or item.id!=selected):
			paint(item,vertices(item),Color("edf1e7") if item.layer=="F.SilkS" else Color("95c9ff"))
	if visible and not draft.is_empty() and shown(draft):
		var pts := points.duplicate()
		if drawing and (pts.is_empty() or pts.back()!=cursor): pts.append(cursor)
		paint(draft,pts,ACCENT)
		for p in ([] if draft.has("text") else points):
			var at: Vector2=view.screen(Vector2(p)/UNIT)
			view.draw_rect(Rect2(at-Vector2.ONE*4,Vector2.ONE*8),ACCENT,false,1.5)
	for change in preview:
		if change.op=="moveReference":
			var fp: Dictionary=view.by_id[change.id]
			var ref := reference(fp,change.afterLocal)
			paint(ref,vertices(ref),ACCENT)
		else:
			var deleted: bool=change.afterSilk==null
			var item: Dictionary=change.beforeSilk if deleted else change.afterSilk
			paint(item,vertices(item),Color("ff6d68") if deleted else ACCENT)
