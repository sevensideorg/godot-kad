extends Control

signal picked(id: String)
signal moved(id: String, target: Vector2, base_revision: int)
signal pointer_changed(point: Vector2)
signal notice(text: String)

var board := {}
var revision := -1
var selected := ""
var active_net := ""
var show_grid := true
var snap := true
var grid_mm := 0.25
var layers := {"F.Cu":true, "B.Cu":true, "Footprints":true, "References":true, "Edge.Cuts":true}
var tool := "move"
var bounds := Rect2(0,0,72,40)
var zoom := 1.0
var pan := Vector2.ZERO
var panning := false
var dragging := ""
var grab := Vector2.ZERO
var candidate := Vector2.ZERO
var drag_revision := 0
var axis := -1
var proposed := {}
var bodies := {}

func _ready() -> void:
	clip_contents = true
	focus_mode = FOCUS_CLICK
	resized.connect(queue_redraw)

static func mm(pair: Array) -> Vector2:
	return Vector2(float(pair[0]),float(pair[1])) / 1000000.0

static func body(fp: Dictionary) -> Vector2:
	var extent := Vector2(1.1,0.8)
	for pad in fp.pads:
		extent = extent.max(mm(pad.local).abs() + mm(pad.size)*0.5)
	return extent

func update(data: Dictionary, rev: int, first: bool) -> void:
	board = data
	revision = rev
	bodies.clear()
	var pts := PackedVector2Array()
	for line in data.outline:
		pts.append(mm(line.start))
		pts.append(mm(line.end))
	for fp in data.footprints:
		bodies[fp.id] = body(fp)
	if pts.is_empty():
		for fp in data.footprints:
			pts.append(mm(fp.position))
	if not pts.is_empty():
		bounds = Rect2(pts[0],Vector2.ZERO)
		for pt in pts:
			bounds = bounds.expand(pt)
		if data.outline.is_empty():
			bounds = bounds.grow(5)
	if first:
		fit()
	queue_redraw()

func fit() -> void:
	zoom = 1
	pan = Vector2.ZERO
	queue_redraw()

func factor() -> float:
	return maxf(0.01,minf((size.x-118)/maxf(bounds.size.x,1),(size.y-94)/maxf(bounds.size.y,1))) * zoom

func screen(p: Vector2) -> Vector2:
	return size/2 + pan + (p-bounds.get_center())*factor()

func world(p: Vector2) -> Vector2:
	return bounds.get_center() + (p-size/2-pan)/factor()

func magnify(ratio: float, at: Vector2) -> void:
	var fixed := world(at)
	zoom = clampf(zoom*ratio,0.15,80)
	pan += at - screen(fixed)
	queue_redraw()

func cancel() -> void:
	dragging = ""
	panning = false
	queue_redraw()

func begin_drag(fp: Dictionary, pos: Vector2, constraint := -1) -> void:
	if not fp.movable:
		notice.emit("Locked or unsupported footprint. View only.")
		return
	axis = constraint
	dragging = fp.id
	drag_revision = revision
	candidate = mm(fp.position)
	grab = candidate - world(pos)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		pointer_changed.emit(world(event.position))
		if panning:
			pan += event.relative
		elif dragging != "":
			var pos := world(event.position) + grab
			if snap:
				pos = pos.snapped(Vector2.ONE*grid_mm)
			if axis != 1:
				candidate.x = pos.x
			if axis != 0:
				candidate.y = pos.y
		else:
			return
		queue_redraw()
		return
	if not event is InputEventMouseButton:
		return
	if not event.pressed:
		panning = false
		if event.button_index == MOUSE_BUTTON_LEFT and dragging != "":
			var id := dragging
			dragging = ""
			queue_redraw()
			moved.emit(id,candidate,drag_revision)
		return
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		magnify(1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1/1.15,event.position)
		return
	if event.button_index == MOUSE_BUTTON_MIDDLE or tool == "pan":
		panning = true
		return
	if board.is_empty() or not layers.Footprints or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if tool == "move":
		for fp in board.footprints:
			if fp.id == selected:
				var v: Vector2 = event.position - screen(mm(fp.position))
				if absf(v.y)<6 and v.x>8 and v.x<98:
					begin_drag(fp,event.position,0)
					return
				if absf(v.x)<6 and v.y < -8 and v.y > -98:
					begin_drag(fp,event.position,1)
					return
	var hit = null
	var nearest := INF
	for fp in board.footprints:
		var distance := (world(event.position)-mm(fp.position)).rotated(deg_to_rad(float(fp.angle))).abs()
		var limit: Vector2 = bodies[fp.id]+Vector2.ONE*0.25
		if distance.x<=limit.x and distance.y<=limit.y and distance.length()<nearest:
			nearest = distance.length()
			hit = fp
	if hit != null:
		picked.emit(hit.id)
		if tool == "move":
			begin_drag(hit,event.position)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO,size),Color("202326"))
	var k := factor()
	if show_grid:
		var step := k*grid_mm
		while step < 13:
			step *= 2
		var zero := screen(Vector2.ZERO)
		for i in range(ceili(size.x/step)+1):
			var x := fposmod(zero.x,step)+i*step
			draw_line(Vector2(x,0),Vector2(x,size.y),Color("303438"))
		for i in range(ceili(size.y/step)+1):
			var y := fposmod(zero.y,step)+i*step
			draw_line(Vector2(0,y),Vector2(size.x,y),Color("303438"))
	if board.is_empty():
		draw_string(get_theme_default_font(),size/2-Vector2(105,0),"Open a KiCad 9 board   ·   Ctrl+O")
		return
	for edge in board.outline:
		var a := screen(mm(edge.start))
		var b := screen(mm(edge.end))
		if edge.kind == "gr_rect":
			var box := Rect2(a,b-a).abs()
			draw_rect(box,Color("0d4f43"))
			if layers["Edge.Cuts"]:
				draw_rect(box,Color("98b6a4"),false,1.5)
		elif layers["Edge.Cuts"]:
			draw_line(a,b,Color("e8cb74"),2,true)
	for line in board.segments:
		if not layers.get(line.layer,false):
			continue
		var c := Color("49a680") if line.layer == "F.Cu" else Color("558ee6")
		if line.net == active_net and active_net != "":
			c = Color("f9cf58")
		draw_line(screen(mm(line.start)),screen(mm(line.end)),c,maxf(1,float(line.width)*k/1e6),true)
	for via in board.vias:
		var loc := screen(mm(via.position))
		draw_circle(loc,float(via.size)*k/2e6,Color("dfb86a"))
		draw_circle(loc,float(via.size)*k/4e6,Color("172729"))
	if not layers.Footprints:
		return
	var chosen := {}
	for fp in board.footprints:
		var point := mm(fp.position)
		if fp.id == dragging:
			point = candidate
		draw_part(fp,point)
		if fp.id == selected:
			chosen = fp
	if chosen.is_empty():
		return
	var pos := screen(candidate if dragging == selected else mm(chosen.position))
	var extent: Vector2 = bodies[selected]*k+Vector2.ONE*4
	draw_set_transform(pos,-deg_to_rad(float(chosen.angle)))
	draw_rect(Rect2(-extent,extent*2),Color("ff9c37"),false,2)
	draw_set_transform(Vector2.ZERO)
	if proposed.has(selected):
		draw_rect(Rect2(screen(proposed[selected])-extent,extent*2),Color("60e9ff"),false,2)
	if tool == "move" and chosen.movable:
		for direction in [Vector2.RIGHT,Vector2.UP]:
			var c := Color("ff6253") if direction == Vector2.RIGHT else Color("9adb4e")
			draw_line(pos,pos+direction*80,c,3)
			draw_colored_polygon([pos+direction*96,pos+direction*78+direction.orthogonal()*6,pos+direction*78-direction.orthogonal()*6],c)
		draw_rect(Rect2(pos-Vector2(5,5),Vector2(10,10)),Color("70a4ea"))

func draw_part(fp: Dictionary, point: Vector2) -> void:
	var k := factor()
	var pt := screen(point)
	var angle := -deg_to_rad(float(fp.angle))
	var extent: Vector2 = bodies[fp.id]*k
	var header: bool = not fp.pads.is_empty() and fp.pads[0].kind == "thru_hole"
	draw_set_transform(pt,angle)
	if not header:
		var package_size := extent*0.79
		var color := Color("282c30")
		if fp.ref.begins_with("C"):
			color = Color("b19268")
		if fp.ref.begins_with("Y") or fp.ref.begins_with("J"):
			color = Color("adb6ba")
		draw_rect(Rect2(-package_size+Vector2(2,3),package_size*2),Color("00000044"))
		draw_rect(Rect2(-package_size,package_size*2),color)
		if fp.ref.begins_with("U"):
			draw_circle(-package_size*0.73,minf(3,k*0.2),Color("131519"))
		if fp.ref.begins_with("J"):
			for s in [-1,1]:
				var slot := Vector2(0,s*package_size.y*0.6)
				draw_rect(Rect2(slot-package_size*Vector2(0.57,0.1),package_size*Vector2(1.14,0.2)),Color("636f72"))
		if fp.ref.begins_with("D"):
			draw_rect(Rect2(-package_size*0.8,package_size*1.6),Color("b2f77b"))
		draw_rect(Rect2(-package_size,package_size*2),Color("687075"),false,1)
		if fp.ref.begins_with("SW"):
			draw_circle(Vector2.ZERO,package_size.y*0.85,Color("101214"))
		if package_size.x>42 and package_size.y>24:
			draw_string(get_theme_default_font(),Vector2(-package_size.x+4,17),fp.value,HORIZONTAL_ALIGNMENT_CENTER,package_size.x*2-8,10,Color("aab1b6"))
	for pad in fp.pads:
		var loc := pt+mm(pad.local).rotated(angle)*k
		var wh := mm(pad.size)*k
		draw_set_transform(loc,-deg_to_rad(float(pad.angle)))
		var ink := Color("f3cd7c") if header else Color("dec896")
		if active_net != "" and pad.net == active_net:
			ink = Color("ff743b")
		if pad.shape=="circle":
			draw_circle(Vector2.ZERO,wh.x/2,ink,true,-1,true)
		else:
			draw_rect(Rect2(-wh/2,wh),ink)
			if fp.pads.size()>4 and pad.net!=active_net:
				draw_rect(Rect2(-wh*0.4,wh*0.8),Color("e8e6d9"))
		if pad.kind == "thru_hole":
			draw_circle(Vector2.ZERO,wh.x*0.28,Color("202326"))
	draw_set_transform(Vector2.ZERO)
	if layers.References:
		var caption: String = fp.ref + ("  [L]" if fp.locked else "")
		draw_string(get_theme_default_font(),pt+Vector2(-30,-extent.y-6),caption,HORIZONTAL_ALIGNMENT_CENTER,60,11,Color("edf1e7"))
