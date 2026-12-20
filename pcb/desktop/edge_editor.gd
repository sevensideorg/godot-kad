extends VBoxContainer

const Route = preload("res://routing.gd")
const Batch = preload("res://mesh_batch.gd")
const Outline = preload("res://board_outline.gd")
const UNIT := 1000000
var editor
var view
var picker := OptionButton.new()
var corner_pick := OptionButton.new()
var inputs := {}
var rows := {}
var actions := {}
var summary := Label.new()
var help := Label.new()
var selected := "outline"
var kind := "outline"
var mode := ""
var points := []
var radii := []
var changed := false
var base := -1
var pending := ""
var handle := -1
var cursor := Vector2i.ZERO
var preview := []
var loops := []

func field(key: String, caption: String, value: String) -> void:
	var row := HBoxContainer.new()
	rows[key]=row
	add_child(row)
	editor.label(row,"  "+caption).custom_minimum_size.x=112
	var input := LineEdit.new()
	editor.add(row,input,true)
	input.text=value
	inputs[key]=input
	input.text_changed.connect(func(_text): typed(key))
	input.text_submitted.connect(func(_text): apply())

func setup(app) -> void:
	editor=app
	view=app.view
	var title: Label=editor.label(self,"  Board outline     /     mm")
	title.custom_minimum_size.y=28
	title.add_theme_color_override("font_color",Color("f1bf76"))
	picker.fit_to_longest_item=false
	picker.clip_text=true
	add_child(picker)
	picker.item_selected.connect(func(i): select_item(picker.get_item_metadata(i)))
	var bar := HBoxContainer.new()
	add_child(bar)
	actions.box=editor.button(bar,"Box","",box,"Replace the outline with a rectangle")
	actions.draw=editor.button(bar,"Draw","",begin,"Draw a closed outline")
	actions.notch=editor.button(bar,"Notch","",notch,"Insert a rectangular notch in a straight edge")
	bar=HBoxContainer.new()
	add_child(bar)
	actions.hole=editor.button(bar,"Hole","",opening.bind("hole"),"Non-plated mounting drill")
	actions.cutout=editor.button(bar,"Cutout","",opening.bind("cutout"),"Rectangular internal opening")
	actions.remove=editor.button(bar,"Delete","",remove)
	add_child(HSeparator.new())
	field("x","X","0")
	field("y","Y","0")
	field("w","Width","72")
	field("h","Height","40")
	field("d","Drill Ø","3.2")
	corner_pick.fit_to_longest_item=false
	corner_pick.clip_text=true
	add_child(corner_pick)
	corner_pick.item_selected.connect(func(_i): show_radius())
	field("r","Radius","0")
	field("nw","Notch width","8")
	field("nd","Depth","4")
	add_child(HSeparator.new())
	bar=HBoxContainer.new()
	add_child(bar)
	actions.apply=editor.button(bar,"Apply","",apply)
	actions.cancel=editor.button(bar,"Cancel","",cancel)
	for label in [summary,help]:
		label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		add_child(label)
	summary.add_theme_color_override("font_color",Color("edbe78"))
	help.add_theme_color_override("font_color",Color("b9c5d1"))
	visible=false

func reset() -> void:
	base=-1
	changed=false
	pending=""
	mode=""
	selected="outline"
	preview.clear()
	loops.clear()
	points.clear()
	radii.clear()
	picker.clear()

func enter(on: bool) -> void:
	visible=on
	if view.board.is_empty(): return
	if not on:
		if changed or mode!="": cancel()
		return
	if not view.layers["Edge.Cuts"]: editor.layer_checks["Edge.Cuts"].button_pressed=true
	controls()

func refresh(first: bool) -> void:
	if not first and base==view.revision: return
	if not first and changed and pending=="": editor.report("Board changed. Outline draft discarded.")
	base=view.revision
	loops=Outline.loops(view.board.preview3D,Vector2.ZERO)
	picker.clear()
	picker.add_item("Outer contour")
	picker.set_item_metadata(0,"outline")
	for obj in view.board.mechanical.values():
		if obj.kind=="outline": continue
		var p := Route.point(obj.position)
		var desc := "NPTH   Ø "+fmt(int(obj.diameter)) if obj.kind=="hole" else "Cutout"
		picker.add_item("%s    (%s, %s)" % [desc,fmt(p.x),fmt(p.y)])
		picker.set_item_metadata(picker.item_count-1,obj.id)
	var id := pending if pending!="" else selected
	pending=""
	select_item(id if view.board.mechanical.has(id) else "outline")

static func fmt(n: int) -> String:
	return ("%.6f" % (float(n)/UNIT)).rstrip("0").rstrip(".")

func value(key: String) -> int:
	var text: String=inputs[key].text.strip_edges()
	if not text.is_valid_float() or "e" in text.to_lower() or text.get_slice(".",1).length()>6: return -4294967296
	var n := text.to_float()*UNIT
	return roundi(n) if absf(n)<=2147483647 else -4294967296

func select_item(id: String) -> void:
	mode=""
	changed=false
	handle=-1
	selected=id
	points=[]
	radii=[]
	kind="outline"
	if view.board.mechanical.has(id):
		var obj: Dictionary=view.board.mechanical[id]
		kind=obj.kind
		if kind=="outline":
			for p in obj.points: points.append(Route.point(p))
			for r in obj.radii: radii.append(int(r))
		else:
			points=[Route.point(obj.position)]
			if kind=="hole": inputs.d.text=fmt(int(obj.diameter))
			else:
				inputs.w.text=fmt(int(obj.size[0]))
				inputs.h.text=fmt(int(obj.size[1]))
	for i in picker.item_count:
		if picker.get_item_metadata(i)==id: picker.select(i)
	sync()

func bounds() -> Rect2i:
	if points.is_empty(): return Rect2i(0,0,72*UNIT,40*UNIT)
	var rect := Rect2i(points[0],Vector2i.ZERO)
	for p in points: rect=rect.expand(p)
	return rect

func rectangular() -> bool:
	if points.size()!=4: return false
	for i in 4:
		if points[i].x!=points[i-1].x and points[i].y!=points[i-1].y: return false
	return true

func sync(index := 0) -> void:
	var rect := bounds()
	inputs.x.text=fmt(rect.position.x)
	inputs.y.text=fmt(rect.position.y)
	if kind=="outline":
		inputs.w.text=fmt(rect.size.x)
		inputs.h.text=fmt(rect.size.y)
	corner_pick.clear()
	corner_pick.add_item("All corners")
	for i in radii.size(): corner_pick.add_item("Corner %d" % (i+1))
	corner_pick.select(clampi(index,0,radii.size()))
	show_radius()
	controls()

func show_radius() -> void:
	var i := corner_pick.selected
	inputs.r.placeholder_text="Mixed"
	if i>0: inputs.r.text=fmt(radii[i-1])
	elif radii.is_empty(): inputs.r.text="0"
	elif radii.all(func(r):return r==radii[0]): inputs.r.text=fmt(radii[0])
	else: inputs.r.text=""
	view.queue_redraw()

func valid_fields() -> bool:
	for k in inputs:
		if not rows[k].visible: continue
		if k=="r" and inputs.r.text=="" and corner_pick.selected==0 and radii.size()>0 and not radii.all(func(r):return r==radii[0]): continue
		if value(k)<(-2147483647 if k in ["x","y"] else 0 if k=="r" else 1): return false
	return true

func controls() -> void:
	var can: bool=view.board.get("mechanicalEnabled",false) and pending==""
	var outer := kind=="outline"
	var exists: bool=view.board.get("mechanical",{}).has("outline")
	var drawing := mode=="draw"
	for button in actions.values(): button.disabled=not can
	for input in inputs.values(): input.editable=can
	for k in ["hole","cutout"]: actions[k].disabled=not can or not exists
	actions.notch.disabled=not can or not outer or points.size()<3 or drawing
	actions.remove.disabled=not can or outer or selected=="" or changed
	actions.cancel.disabled=not changed and mode==""
	rows.x.visible=not drawing
	rows.y.visible=not drawing
	rows.w.visible=kind=="cutout" or (outer and not drawing and rectangular())
	rows.h.visible=rows.w.visible
	rows.r.visible=outer and not drawing and not points.is_empty()
	corner_pick.visible=rows.r.visible
	rows.d.visible=kind=="hole"
	rows.nw.visible=mode=="notch"
	rows.nd.visible=mode=="notch"
	actions.apply.disabled=not can or not changed or not valid_fields() or points.size()<(3 if outer else 1) or mode=="notch"
	summary.text="  %d corners   ·   %d openings" % [points.size() if outer else view.board.mechanical.outline.points.size() if exists else 0,picker.item_count-1]
	if outer and points.size()>=3:
		var extent := bounds().size
		summary.text+="\n  "+fmt(extent.x)+" × "+fmt(extent.y)+" mm"
	if not view.board.mechanicalEnabled: help.text="Read only. Use one unlocked outer contour with straight edges or supported quarter arcs."
	elif not valid_fields(): help.text="Enter valid millimetres with at most six decimal places."
	elif drawing: help.text="Click corners. Enter or right-click to close and apply. Backspace removes the last point."
	elif mode=="notch": help.text="Click a horizontal or vertical edge to cut inward. Esc cancels."
	elif kind=="hole": help.text="Non-plated drill. Click or drag the center, then Apply. Check the NPTH drill file."
	elif kind=="cutout": help.text="Internal cutout. Click or drag the top-left corner, then Apply."
	elif not exists and points.is_empty(): help.text="Start with Box or Draw to create the outer contour."
	else: help.text="Drag corners to resize. Shift-drag frees a box corner. Double-click an edge to insert a vertex. Right-click a vertex to remove it."
	view.queue_redraw()

func typed(key: String) -> void:
	if key in ["nw","nd"]:
		controls()
		return
	changed=true
	if valid_fields() and not points.is_empty():
		if key=="r":
			if corner_pick.selected==0: radii.fill(value("r"))
			else: radii[corner_pick.selected-1]=value("r")
		elif kind!="outline": points[0]=Vector2i(value("x"),value("y"))
		elif rows.w.visible:
			var pos := Vector2i(value("x"),value("y"))
			var extent := Vector2i(value("w"),value("h"))
			var old := bounds()
			for i in points.size():
				points[i]=pos+Vector2i(extent.x if points[i].x==old.end.x else 0,extent.y if points[i].y==old.end.y else 0)
		else:
			var delta := Vector2i(value("x"),value("y"))-bounds().position
			for i in points.size(): points[i]+=delta
	controls()

func box() -> void:
	select_item("outline")
	var rect := bounds()
	points=[rect.position,Vector2i(rect.end.x,rect.position.y),rect.end,Vector2i(rect.position.x,rect.end.y)]
	radii=[0,0,0,0]
	changed=true
	sync()

func begin() -> void:
	select_item("outline")
	mode="draw"
	points=[]
	radii=[]
	changed=true
	sync()

func opening(type: String) -> void:
	select_item("outline")
	selected=""
	kind=type
	mode="place"
	points=[bounds().get_center()]
	radii=[]
	if type=="cutout":
		inputs.w.text="6"
		inputs.h.text="4"
	changed=true
	sync()
	picker.select(-1)

func notch() -> void:
	mode="notch"
	controls()

func cut(index: int) -> void:
	if not valid_fields(): return
	var a: Vector2i=points[index-1]
	var b: Vector2i=points[index]
	var d := (b-a).sign()
	if d.x*d.y!=0: return
	var normal := Vector2i(-d.y,d.x)
	var polygon := PackedVector2Array()
	for p in points: polygon.append(Vector2(p)/UNIT)
	if Geometry2D.is_polygon_clockwise(polygon): normal=-normal
	var width := value("nw")
	var shift := normal*value("nd")
	var left := Vector2i(cursor.x if d.x else a.x,cursor.y if d.y else a.y)-d*(width>>1)
	var right := left+d*width
	if (left-a).sign()!=d or (b-right).sign()!=d:
		help.text="Notch must fit inside the selected edge."
		return
	for p in [right,right+shift,left+shift,left]:
		points.insert(index,p)
		radii.insert(index,0)
	mode=""
	changed=true
	sync()

func cancel() -> void:
	select_item(selected if selected!="" else "outline")

func apply() -> void:
	if actions.apply.disabled: return
	var id := Route.uuid() if selected in ["","outline"] else selected
	var op := {"id":id}
	if kind=="outline":
		op.op="setOutline"
		op.points=points.map(func(p):return Route.coords(p))
		op.radii=radii.map(func(r):return str(r)+"nm")
	else:
		op.op=("add" if selected=="" else "update")+kind.capitalize()
		op.position=Route.coords(points[0])
		if kind=="hole": op.diameter=str(value("d"))+"nm"
		else: op.size=Route.coords(Vector2i(value("w"),value("h")))
	if editor.submit_batch([op],base):
		pending="outline" if kind=="outline" else id
		controls()

func remove() -> void:
	if actions.remove.disabled: return
	if editor.submit_batch([{"id":selected,"op":"delete"+kind.capitalize()}],base):
		pending="outline"
		controls()

func key(code: Key) -> bool:
	match code:
		KEY_ESCAPE: cancel()
		KEY_ENTER,KEY_KP_ENTER: apply()
		KEY_DELETE: remove()
		KEY_BACKSPACE:
			if mode=="draw" and not points.is_empty():
				points.pop_back()
				radii.pop_back()
				sync()
		_: return false
	return true

func screen(p: Vector2i) -> Vector2:
	return view.screen(Vector2(p)/UNIT)

func pointer(event: InputEvent) -> void:
	if not view.board.mechanicalEnabled or pending!="": return
	var world: Vector2=view.snapped_point(view.world(event.position))
	var step := roundi(view.grid_mm*UNIT) if view.snap and not view.snap_points else 1
	cursor=Vector2i(roundi(world.x*UNIT/step)*step,roundi(world.y*UNIT/step)*step)
	if event is InputEventMouseMotion:
		if handle>=0 and points[handle]!=cursor:
			if kind=="outline" and rectangular() and not event.shift_pressed:
				# Keep a box square while resizing. Shift frees just one vertex.
				for i in [handle-1,(handle+1)%4]:
					if points[i].x==points[handle].x: points[i].x=cursor.x
					else: points[i].y=cursor.y
			points[handle]=cursor
			changed=true
			sync(handle+1)
		elif mode=="draw": view.queue_redraw()
		return
	if not event.pressed:
		handle=-1
		return
	if event.button_index==MOUSE_BUTTON_RIGHT and mode=="draw":
		apply()
		return
	if mode=="draw":
		if event.button_index!=MOUSE_BUTTON_LEFT: return
		if points.size()>=3 and (event.double_click or screen(points[0]).distance_to(event.position)<8): apply()
		elif points.is_empty() or points[-1]!=cursor:
			points.append(cursor)
			radii.append(0)
			sync()
		return
	if mode=="place" and event.button_index==MOUSE_BUTTON_LEFT:
		points[0]=cursor
		mode=""
		handle=0
		sync()
		return
	if mode!="notch":
		for i in points.size():
			if screen(points[i]).distance_to(event.position)>9: continue
			if event.button_index==MOUSE_BUTTON_LEFT:
				handle=i
				if kind=="outline":
					corner_pick.select(i+1)
					show_radius()
			elif event.button_index==MOUSE_BUTTON_RIGHT and points.size()>3:
				points.remove_at(i)
				radii.remove_at(i)
				changed=true
				sync()
			return
	if event.button_index!=MOUSE_BUTTON_LEFT: return
	if mode=="notch" or (event.double_click and kind=="outline"):
		for i in points.size():
			var near := Geometry2D.get_closest_point_to_segment(event.position,screen(points[i-1]),screen(points[i]))
			if near.distance_to(event.position)>10: continue
			if mode=="notch": cut(i)
			else:
				points.insert(i,cursor)
				radii.insert(i,0)
				changed=true
				sync(i+1)
			return
	if not changed and mode=="":
		for obj in view.board.mechanical.values():
			if obj.kind=="outline": continue
			var loc := Route.point(obj.position)
			if screen(loc).distance_to(event.position)<10 or (obj.kind=="cutout" and Rect2(screen(loc),screen(loc+Route.point(obj.size))-screen(loc)).has_point(event.position)):
				select_item(obj.id)
				handle=0
				return
		select_item("outline")

func draw_board(canvas: CanvasItem) -> void:
	# Closed loops are shared with the 3D preview, including arcs and cutouts.
	for pass_index in 2:
		for loop in loops:
			var inner := false
			for other in loops:
				if other!=loop and Geometry2D.is_point_in_polygon(loop[0],other): inner=not inner
			if inner!=(pass_index==1): continue
			var path := PackedVector2Array()
			for p in loop: path.append(view.screen(p))
			if Geometry2D.triangulate_polygon(path).size()>0:
				canvas.draw_colored_polygon(path,view.BACKGROUND if inner else Color("141c28"))
			if view.layers["Edge.Cuts"]:
				path.append(path[0])
				canvas.draw_polyline(path,Color("e8cb74"),1.6,true)
	if loops.is_empty() and view.layers["Edge.Cuts"]:
		for edge in view.board.outline:
			var a: Vector2=screen(Route.point(edge.start))
			var b: Vector2=screen(Route.point(edge.end))
			if edge.kind=="gr_rect": canvas.draw_rect(Rect2(a,b-a).abs(),Color("e8cb74"),false,1.5)
			else: canvas.draw_line(a,b,Color("e8cb74"),1.5,true)

func draw_path(pts: Array, rs: Array, ink: Color, draft: bool, open: bool) -> void:
	if pts.is_empty(): return
	var path := PackedVector2Array()
	for i in pts.size():
		var p := screen(pts[i])
		var a := screen(pts[i-1])
		var b := screen(pts[(i+1)%pts.size()])
		var r: float=rs[i]*view.factor()/UNIT
		if not open and r>0 and (a-p).normalized().dot((b-p).normalized())==0 and r<minf(a.distance_to(p),b.distance_to(p)):
			var u := (a-p).normalized()*r
			var v := (b-p).normalized()*r
			for q in Batch.arc(p+u,p+(u+v)*0.29289322,p+v): path.append(q)
		else: path.append(p)
		if draft:
			view.draw_rect(Rect2(p-Vector2(4,4),Vector2(8,8)),Color("202326"))
			view.draw_rect(Rect2(p-Vector2(3,3),Vector2(6,6)),Color.WHITE if i==corner_pick.selected-1 else ink)
	if open: path.append(screen(cursor))
	else: path.append(path[0])
	view.draw_polyline(path,ink,2,true)

func draw_opening(type: String, p: Vector2i, extent: Vector2i, ink: Color, draft: bool) -> void:
	var center := screen(p)
	if type=="hole":
		var radius: float=extent.x*0.5/UNIT*view.factor()
		if radius<=0: return
		if not draft: view.draw_circle(center,radius,Color("171a1d"))
		view.draw_circle(center,radius,ink,false,2 if draft else 1.2,true)
		if visible:
			view.draw_line(center-Vector2(5,0),center+Vector2(5,0),ink)
			view.draw_line(center-Vector2(0,5),center+Vector2(0,5),ink)
	else: view.draw_rect(Rect2(center,Vector2(extent)/UNIT*view.factor()),ink,false,2)
	if draft: view.draw_rect(Rect2(center-Vector2(3,3),Vector2(6,6)),ink)

func overlay() -> void:
	for obj in view.board.mechanical.values():
		if obj.kind=="hole": draw_opening("hole",Route.point(obj.position),Vector2i(int(obj.diameter),0),Color("d4c9b0"),false)
	for change in preview:
		var obj=change.beforeMechanical if change.afterMechanical==null else change.afterMechanical
		var ink := Color("ff7970") if change.afterMechanical==null else Color("70e7ff")
		if obj.kind=="outline": draw_path(obj.points.map(Route.point),obj.radii.map(func(r):return int(r)),ink,false,false)
		else: draw_opening(obj.kind,Route.point(obj.position),Vector2i(int(obj.diameter),0) if obj.kind=="hole" else Route.point(obj.size),ink,true)
	if not visible or points.is_empty() or not view.board.mechanicalEnabled: return
	var tint := Color("ffb950") if changed else Color("8ee5ff")
	if kind=="outline": draw_path(points,radii,tint,true,mode=="draw")
	elif valid_fields(): draw_opening(kind,points[0],Vector2i(value("d"),0) if kind=="hole" else Vector2i(value("w"),value("h")),tint,true)
