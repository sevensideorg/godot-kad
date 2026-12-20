extends Control

signal picked(ids: Array)
signal moved(ids: Array, dx: int, dy: int, base_revision: int)
signal pointer_changed(point: Vector2)
signal notice(text: String)

var drc_points := PackedVector2Array()
var drc_color := Color.WHITE
var drc_caption := ""
var board := {}
var revision := -1
var selected := ""
var selection := {}
var by_id := {}
var movable := false
var marquee := false
var additive := false
var start := Vector2.ZERO
var finish := Vector2.ZERO
var active_net := ""
var show_grid := true
var snap := true
var snap_points := false
var filter_net := false
var measuring := false
var ruler := PackedVector2Array()
var targets := PackedVector2Array()
var grid_mm := 0.25
var copper_layers := []
var colors := {}
var layers := {"Tracks":true, "Vias":true, "Footprints":true, "References":true, "F.SilkS":true, "B.SilkS":true, "Dwgs.User":true, "Zones":true, "Edge.Cuts":true}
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
var routing
var guides
var zones
var edges
var silk
var library
var highlight := ""
var proposed := {}
var overlap := {}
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
		var a := deg_to_rad(float(pad.angle)-float(fp.angle))
		var half := mm(pad.size)*0.5
		var half_box := Vector2(half.x,0).rotated(a).abs()+Vector2(0,half.y).rotated(a).abs()
		extent = extent.max(mm(pad.local).abs()+half_box)
	return extent

func update(data: Dictionary, rev: int, first: bool) -> void:
	board = data
	revision = rev
	bodies.clear()
	by_id.clear()
	var pts := PackedVector2Array()
	for edge in data.preview3D.edges:
		for p in edge.points: pts.append(mm(p))
	for fp in data.footprints:
		by_id[fp.id] = fp
		bodies[fp.id] = body(fp)
	if pts.is_empty():
		for fp in data.footprints:
			pts.append(mm(fp.position))
	if not pts.is_empty():
		bounds = Rect2(pts[0],Vector2.ZERO)
		for pt in pts:
			bounds = bounds.expand(pt)
		if data.preview3D.edges.is_empty():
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

func visible_part(fp: Dictionary) -> bool:
	if not layers.Footprints or not layers.get(fp.layer,true):
		return false
	return not filter_net or active_net=="" or fp.pads.any(func(pad): return pad.net==active_net)

func show_copper(item: Dictionary) -> bool:
	if filter_net and active_net!="" and item.net!=active_net:
		return false
	if item.has("layer"):
		return layers.Tracks and layers.get(item.layer,false)
	return layers.Vias and copper_layers.any(func(key): return layers[key])

func collect_targets() -> void:
	targets.clear()
	if not snap_points:
		return
	for line in board.segments:
		if show_copper(line):
			targets.append(mm(line.start))
			targets.append(mm(line.end))
	for via in board.vias:
		if show_copper(via):
			targets.append(mm(via.position))
	for fp in board.footprints:
		if not visible_part(fp) or (dragging!="" and fp.id in selection):
			continue
		for pad in fp.pads:
			if not filter_net or active_net=="" or pad.net==active_net:
				targets.append(mm(fp.position)+mm(pad.local).rotated(-deg_to_rad(float(fp.angle))))

func snapped_point(point: Vector2) -> Vector2:
	var result := point.snapped(Vector2.ONE*grid_mm) if snap else point
	var radius := 9.0/factor()
	for target in targets:
		var distance := point.distance_to(target)
		if distance<radius:
			radius=distance
			result=target
	return result

func cancel() -> void:
	measuring = false
	ruler.clear()
	targets.clear()
	marquee = false
	dragging = ""
	panning = false
	queue_redraw()

func begin_drag(fp: Dictionary, pos: Vector2, constraint := -1) -> void:
	if not movable:
		notice.emit("Selection contains locked or read-only parts. Placement unchanged.")
		return
	start = pos
	axis = constraint
	dragging = fp.id
	collect_targets()
	drag_revision = revision
	candidate = mm(fp.position)
	grab = candidate - world(pos)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		pointer_changed.emit(world(event.position))
		if not panning and not library.draft.is_empty():
			library.pointer(event)
			return
		if not panning and tool in ["zone","edge","silk"] and not board.is_empty():
			if tool=="zone": zones.pointer(event)
			elif tool=="silk": silk.pointer(event)
			else: edges.pointer(event)
			return
		if not panning and tool in routing.MODES and not board.is_empty():
			routing.pointer(event)
			return
		if panning:
			pan += event.relative
		elif measuring:
			ruler[1] = snapped_point(world(event.position))
		elif marquee:
			finish = event.position
		elif dragging != "":
			if event.position.distance_to(start)<3:
				candidate = mm(by_id[dragging].position)
				queue_redraw()
				return
			var pos := snapped_point(world(event.position)+grab)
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
		if tool in ["zone","edge","silk"]:
			if tool=="zone": zones.pointer(event)
			elif tool=="silk": silk.pointer(event)
			else: edges.pointer(event)
			return
		if tool in routing.MODES:
			routing.pointer(event)
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if measuring:
			ruler[1] = snapped_point(world(event.position))
			measuring = false
			queue_redraw()
		elif marquee:
			var box := Rect2(start,event.position-start).abs()
			var ids := selection.duplicate() if additive else {}
			for fp in board.footprints:
				if visible_part(fp) and box.has_point(screen(mm(fp.position))):
					ids[fp.id] = true
			cancel()
			picked.emit(ids.keys())
		elif dragging != "":
			var origin: Array = by_id[dragging].position
			var delta := candidate-mm(origin)
			var dx := roundi(delta.x*1e6)
			var dy := roundi(delta.y*1e6)
			if snap and not snap_points and not delta.is_zero_approx():
				# Recover the exact grid index rather than rounding a float32 difference.
				var step := roundi(grid_mm*1e6)
				if axis!=1:
					dx = roundi(candidate.x/grid_mm)*step-int(origin[0])
				if axis!=0:
					dy = roundi(candidate.y/grid_mm)*step-int(origin[1])
			cancel()
			if dx!=0 or dy!=0:
				moved.emit(selection.keys(),dx,dy,drag_revision)
		return
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		magnify(1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1/1.15,event.position)
		return
	if event.button_index == MOUSE_BUTTON_MIDDLE or tool == "pan":
		panning = true
		return
	if not library.draft.is_empty():
		library.pointer(event)
		return
	if tool in ["zone","edge","silk"]:
		grab_focus()
		if tool=="zone": zones.pointer(event)
		elif tool=="silk": silk.pointer(event)
		else: edges.pointer(event)
		return
	if tool in routing.MODES:
		grab_focus()
		routing.pointer(event)
		return
	if board.is_empty() or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if tool=="measure":
		collect_targets()
		var pt := snapped_point(world(event.position))
		ruler = PackedVector2Array([pt,pt])
		measuring = true
		queue_redraw()
		return
	if not layers.Footprints:
		return
	additive = event.shift_pressed or event.ctrl_pressed or event.meta_pressed
	if tool == "move" and movable and not additive:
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
		if not visible_part(fp):
			continue
		var distance := (world(event.position)-mm(fp.position)).rotated(deg_to_rad(float(fp.angle))).abs()
		var limit: Vector2 = bodies[fp.id]+Vector2.ONE*0.25
		if distance.x<=limit.x and distance.y<=limit.y and distance.length()<nearest:
			nearest = distance.length()
			hit = fp
	if hit == null:
		marquee = true
		start = event.position
		finish = start
	elif additive:
		var ids := selection.keys()
		if hit.id in selection:
			ids.erase(hit.id)
		else:
			ids.append(hit.id)
		picked.emit(ids)
	else:
		if tool != "move" or not hit.id in selection:
			picked.emit([hit.id])
		if tool == "move":
			begin_drag(hit,event.position)

func outline(half_size: Vector2, pos: Vector2, angle: float, color: Color) -> void:
	var extent := half_size*factor()+Vector2.ONE*4
	draw_set_transform(pos,-deg_to_rad(angle))
	draw_rect(Rect2(-extent,extent*2),color,false,2)
	draw_set_transform(Vector2.ZERO)

func draw_ruler() -> void:
	if ruler.size()!=2:
		return
	var a := screen(ruler[0])
	var b := screen(ruler[1])
	var distance := ruler[1]-ruler[0]
	var ink := Color("85efff")
	draw_line(a,b,ink,1.5,true)
	draw_circle(a,3,ink)
	draw_circle(b,3,ink)
	var text := "%.3f mm    ΔX %.3f    ΔY %.3f" % [distance.length(),distance.x,distance.y]
	var font := get_theme_default_font()
	var width := font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,12).x+16
	var origin := ((a+b)*0.5-Vector2(width/2,32)).clamp(Vector2.ZERO,(size-Vector2(width,24)).max(Vector2.ZERO))
	draw_rect(Rect2(origin,Vector2(width,24)),Color("15232a"))
	draw_string(font,origin+Vector2(8,16),text,HORIZONTAL_ALIGNMENT_LEFT,-1,12,ink)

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
	highlight=guides.highlighted_net()
	edges.draw_board()
	zones.draw_fills()
	for line in board.segments:
		if not show_copper(line):
			continue
		var c: Color = colors[line.layer]
		if line.net == highlight and highlight != "":
			c = Color("f9cf58")
		draw_line(screen(mm(line.start)),screen(mm(line.end)),c,maxf(1,float(line.width)*k/1e6),true)
	for via in board.vias:
		if not show_copper(via):
			continue
		var loc := screen(mm(via.position))
		draw_circle(loc,float(via.size)*k/2e6,Color("ff933b") if highlight!="" and via.net==highlight else Color("dfb86a"))
		draw_circle(loc,float(via.drill)*k/2e6,Color("172729"))
	if not layers.Footprints:
		guides.draw_links(Vector2.ZERO)
		draw_ruler()
		routing.draw_overlay()
		guides.draw_clearance()
		edges.overlay()
		silk.overlay()
		library.overlay()
		zones.draw_outline()
		draw_drc()
		return
	var delta := Vector2.ZERO
	if dragging != "":
		delta = candidate-mm(by_id[dragging].position)
	for fp in board.footprints:
		if visible_part(fp):
			draw_part(fp,mm(fp.position)+(delta if fp.id in selection else Vector2.ZERO))
	for id in selection:
		var fp: Dictionary = by_id[id]
		var ink := Color("ffa646") if id==selected else Color("7cbcff")
		outline(bodies[id],screen(mm(fp.position)+delta),float(fp.angle),ink)
	for id in proposed:
		var after: Dictionary = proposed[id]
		var dest := screen(mm(after.position))
		var from := screen(mm(by_id[id].position))
		if dest.distance_to(from)>3:
			draw_dashed_line(from,dest,Color("83f1ff"),1.5,5)
			draw_circle(dest,3,Color("7cecff"))
		outline(bodies[id],dest,float(after.angle),Color("ff875d") if id in overlap else Color("60e9ff"))
	if marquee:
		var box := Rect2(start,finish-start).abs()
		draw_rect(box,Color("559de83b"))
		draw_rect(box,Color("73baff"),false,1)
	elif tool == "move" and movable and proposed.is_empty():
		var pos := screen(mm(by_id[selected].position)+delta)
		for direction in [Vector2.RIGHT,Vector2.UP]:
			var c := Color("ff6253") if direction == Vector2.RIGHT else Color("9adb4e")
			draw_line(pos,pos+direction*80,c,3)
			draw_colored_polygon([pos+direction*96,pos+direction*78+direction.orthogonal()*6,pos+direction*78-direction.orthogonal()*6],c)
		draw_rect(Rect2(pos-Vector2(5,5),Vector2(10,10)),Color("70a4ea"))
	guides.draw_links(delta)
	draw_ruler()
	routing.draw_overlay()
	guides.draw_clearance()
	edges.overlay()
	silk.overlay()
	library.overlay()
	zones.draw_outline()
	draw_drc()

func locate(points: PackedVector2Array, color: Color, caption: String) -> void:
	drc_points=points
	drc_color=color
	drc_caption=caption
	frame_points(points,caption=="Clearance")

func frame_points(points: PackedVector2Array, detail: bool) -> void:
	var box := Rect2(points[0],Vector2.ZERO)
	for p in points: box=box.expand(p)
	var close_up := detail and box.size.length()<1.0
	var scale := minf((size.x-128)/maxf(7 if close_up else 25,box.size.x),(size.y-128)/maxf(4 if close_up else 15,box.size.y))
	zoom=clampf(scale/(factor()/zoom),0.15,80)
	pan=(bounds.get_center()-box.get_center())*factor()
	queue_redraw()

func draw_drc() -> void:
	if drc_points.is_empty(): return
	var font := get_theme_default_font()
	var a := screen(drc_points[0])
	var b := screen(drc_points[-1])
	if a.distance_to(b)>1:
		draw_line(a,b,Color("102331"),4,true)
		draw_dashed_line(a,b,drc_color,2.5,7,true,true)
	var radius := clampf(a.distance_to(b)/2.5,4,11) if drc_points.size()>1 else 11.0
	for i in drc_points.size():
		var p := screen(drc_points[i])
		draw_circle(p,radius,Color("15232d"),false,5,true)
		draw_circle(p,radius,drc_color,false,2.5,true)
		draw_circle(p,2.5,drc_color)
		if drc_points.size()==2:
			var side := -1 if (i==0)==(a.x<=b.x) else 1
			var tag := p+Vector2(side*23,0)
			draw_circle(tag,9,drc_color)
			draw_string(font,tag+Vector2(-4,4),"AB"[i],HORIZONTAL_ALIGNMENT_LEFT,-1,12,Color("12212a"))
	var label := drc_caption
	var w := font.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x+16
	var pos := Vector2((a.x+b.x-w)/2,minf(a.y,b.y)-50)
	draw_rect(Rect2(pos,Vector2(w,23)),Color("19232b"))
	draw_rect(Rect2(pos,Vector2(w,23)),drc_color,false,1)
	draw_string(font,pos+Vector2(8,16),label,HORIZONTAL_ALIGNMENT_LEFT,-1,13,drc_color)


func draw_part(fp: Dictionary, point: Vector2) -> void:
	var k := factor()
	var pt := screen(point)
	var angle := -deg_to_rad(float(fp.angle))
	var extent: Vector2 = (bodies[fp.id] if bodies.has(fp.id) else body(fp))*k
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
			draw_circle(-package_size*Vector2(0.73,-0.73 if fp.layer=="B.Cu" else 0.73),minf(3,k*0.2),Color("131519"))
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
		if fp.layer=="B.Cu" and not header:
			ink = Color("74b0ff")
		if highlight != "" and pad.net == highlight:
			ink = Color("ff743b")
		if pad.shape=="circle":
			draw_circle(Vector2.ZERO,wh.x/2,ink,true,-1,true)
		else:
			draw_rect(Rect2(-wh/2,wh),ink)
			if fp.pads.size()>4 and pad.net!=highlight:
				draw_rect(Rect2(-wh*0.4,wh*0.8),Color("b6d4ff") if fp.layer=="B.Cu" else Color("e8e6d9"))
		if pad.kind == "thru_hole":
			draw_circle(Vector2.ZERO,wh.x*0.28,Color("202326"))
	draw_set_transform(Vector2.ZERO)
	if layers.References and fp.has("reference") and silk.items.has(fp.id):
		if layers[fp.reference.layer] and (not silk.visible or fp.id!=silk.selected):
			var label: Dictionary=silk.items[fp.id]
			var shift := Vector2i(((point-mm(fp.position))*1e6).round())
			silk.paint(label,[Vector2i(int(label.position[0]),int(label.position[1]))+shift],Color("edf1e7") if label.layer=="F.SilkS" else Color("95c9ff"))
	elif layers.References:
		var caption: String = fp.ref + (" [B]" if fp.layer=="B.Cu" else "") + (" [L]" if fp.locked else "")
		var label_pos := pt+Vector2(-40,-absf(sin(angle))*extent.x-absf(cos(angle))*extent.y-7)
		if fp.id==selected and movable and tool=="move":
			label_pos.x+=20
		draw_string_outline(get_theme_default_font(),label_pos,caption,HORIZONTAL_ALIGNMENT_CENTER,80,11,3,Color("143931"))
		draw_string(get_theme_default_font(),label_pos,caption,HORIZONTAL_ALIGNMENT_CENTER,80,11,Color("edf1e7"))
