extends Control

const Grid = preload("res://board_index.gd")
const Copper = preload("res://copper_batch.gd")
const Batch = preload("res://mesh_batch.gd")
const Geometry = preload("res://footprint_geometry.gd")
var geometry := Geometry.new()
var geometry_batches := {}
const BACKGROUND := Color("0e131c")
const BORE := Color("060b11")
const ACTIVE := Color("fff06e")
var net_names := {}
var batches := {}
var copper_style := []
var max_track := 0.0
var max_body_squared := 0.0
var moving := []
const DETAIL_PX_SQUARED := 32.0
const RASTER_BORDER := 160
const MAX_RASTER_PIXELS := 8*1024*1024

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
var grid_mm := 0.25
var copper_layers := []
var colors := {}
var layers := {"Tracks":true, "Vias":true, "Footprints":true, "References":true, "Net labels":true, "F.SilkS":true, "B.SilkS":true, "F.Fab":false, "B.Fab":false, "F.CrtYd":false, "B.CrtYd":false, "Dwgs.User":true, "Zones":true, "Edge.Cuts":true}
var tool := "move"
var bounds := Rect2(0,0,72,40)
var zoom := 1.0
var base_scale := 0.0
var zoom_box := false
var hover_layer := Control.new()
var base_image: SubViewport
var dense := false
var raster_style := []
var raster_origin := Vector2.ZERO
var draw_bounds := Rect2()
var hovered := {}
var hover_pad := {}
var parts := Grid.new()
var tracks := Grid.new()
var vias := Grid.new()
var pads := Grid.new()
var pan := Vector2.ZERO
var panning := false
var dragging := ""
var grab := Vector2.ZERO
var candidate := Vector2.ZERO
var drag_revision := 0
const HANDLE := 56.0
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
	var shader := ShaderMaterial.new()
	shader.shader=preload("res://copper.gdshader")
	material=shader
	focus_mode = FOCUS_CLICK
	resized.connect(func():
		if base_scale==0 and not board.is_empty(): fit()
		else: clear_hover())
	hover_layer.mouse_filter=MOUSE_FILTER_IGNORE
	add_child(hover_layer)
	hover_layer.draw.connect(draw_hover)
	mouse_exited.connect(clear_hover)

static func mm(pair: Array) -> Vector2:
	return Vector2(float(pair[0]),float(pair[1])) / 1000000.0

static func body(fp: Dictionary) -> Rect2:
	# Connector origins often sit at pin 1; retain the local bounds' offset.
	var box := Rect2(-1.1,-0.8,2.2,1.6)
	var initialized: bool=fp.get("geometryBounds")!=null
	if initialized:
		box=Rect2(mm(fp.geometryBounds[0]),mm(fp.geometryBounds[1])-mm(fp.geometryBounds[0])).abs()
	for pad in fp.pads:
		var a := deg_to_rad(float(pad.angle)-float(fp.angle))
		var half := mm(pad.size)*0.5
		var half_box := Vector2(half.x,0).rotated(a).abs()+Vector2(0,half.y).rotated(a).abs()
		var pad_box := Rect2(mm(pad.local)-half_box,half_box*2)
		box=box.merge(pad_box) if initialized else pad_box
		initialized=true
	return box

func reset_geometry() -> void:
	raster_style.clear()
	dense=false
	if base_image:
		base_image.queue_free()
		base_image=null
	batches.clear()
	geometry_batches.clear()
	copper_style.clear()
	bodies.clear()
	by_id.clear()
	max_track=0
	max_body_squared=0
	parts=Grid.new()
	tracks=Grid.new()
	vias=Grid.new()
	pads=Grid.new()

func update(data: Dictionary, rev: int, first: bool) -> void:
	board = data
	geometry.reset(data)
	net_names.clear()
	for net in data.nets: net_names[net.id]=net.name
	reset_geometry()
	revision = rev
	clear_hover()
	for item in data.segments:
		var a := mm(item.start)
		var width := float(item.width)/1e6
		max_track=maxf(max_track,width)
		tracks.add(item,Rect2(a,mm(item.end)-a).abs().grow(width/2))
	for item in data.vias:
		vias.add(item,Rect2(mm(item.position),Vector2.ZERO).grow(float(item.size)/2e6))
	for pad in data.padCenters:
		pads.add(pad,Rect2(mm(pad.position),Vector2.ZERO))
	dense=pads.items.size()+tracks.items.size()+vias.items.size()>=2000
	var pts := PackedVector2Array()
	for edge in data.preview3D.edges:
		for p in edge.points: pts.append(mm(p))
	for fp in data.footprints:
		if fp.get("visual",{}).has("asset"): fp.mesh=data.assetMeshes[fp.visual.asset]
		by_id[fp.id] = fp
		var local_box := body(fp)
		bodies[fp.id]=local_box
		max_body_squared=maxf(max_body_squared,local_box.size.length_squared()/4)
		var center := mm(fp.position)
		var box: Rect2=Transform2D(-deg_to_rad(float(fp.angle)),center)*local_box
		box=box.grow(0.4)
		if fp.has("reference") and fp.reference.visible:
			box=box.expand(center+mm(fp.reference.local).rotated(-deg_to_rad(float(fp.angle))))
		parts.add(fp,box)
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
	# Only a fit command changes the reference scale. Dock resizing moves the
	# screen origin while preserving the board coordinate at the center.
	base_scale=0.0
	if size.x>118 and size.y>94:
		base_scale=minf((size.x-118)/maxf(bounds.size.x,1),(size.y-94)/maxf(bounds.size.y,1))
	zoom = 1
	pan = Vector2.ZERO
	clear_hover()

func factor() -> float:
	return maxf(0.01,base_scale) * zoom

func screen(p: Vector2) -> Vector2:
	return size/2 + pan + (p-bounds.get_center())*factor()

func world(p: Vector2) -> Vector2:
	return bounds.get_center() + (p-size/2-pan)/factor()

func magnify(ratio: float, at: Vector2) -> void:
	var fixed := world(at)
	zoom = clampf(zoom*ratio,0.15,80)
	pan += at - screen(fixed)
	clear_hover()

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

func snapped_point(point: Vector2) -> Vector2:
	var result := point.snapped(Vector2.ONE*grid_mm) if snap else point
	if not snap_points or tool not in ["move","measure"]: return result
	var radius := 9.0/factor()
	var area := Rect2(point,Vector2.ZERO).grow(radius)
	var targets := PackedVector2Array()
	for line in tracks.query(area):
		if show_copper(line):
			targets.append(mm(line.start))
			targets.append(mm(line.end))
	for via in vias.query(area):
		if show_copper(via): targets.append(mm(via.position))
	for pad in pads.query(area):
		if dragging!="" and pad.footprint in selection: continue
		if filter_net and active_net!="" and pad.net!=active_net: continue
		if visible_part(by_id[pad.footprint]): targets.append(mm(pad.position))
	for target in targets:
		var distance := point.distance_to(target)
		if distance<radius:
			radius=distance
			result=target
	return result

func part_at(point: Vector2) -> Dictionary:
	var nearest := INF
	var hit := {}
	for fp in parts.query(Rect2(point,Vector2.ZERO)):
		if not visible_part(fp): continue
		var local := (point-mm(fp.position)).rotated(deg_to_rad(float(fp.angle)))
		var box: Rect2=bodies[fp.id]
		var distance := local.distance_squared_to(box.get_center())
		if box.grow(0.25).has_point(local) and distance<nearest:
			nearest=distance
			hit=fp
	return hit

func clear_hover() -> void:
	hovered={}
	hover_pad={}
	queue_redraw()

func group_selection(ids: Array) -> Array:
	var result := ids.duplicate()
	var index := 0
	while index<result.size():
		var fp: Dictionary=by_id.get(result[index],{})
		for group_id in fp.get("groups",[]):
			var group: Dictionary=board.get("groups",{}).get(group_id,{})
			if not group.get("supported",false): continue
			for member in group.members:
				if not member in result: result.append(member)
		index+=1
	return result

func hover_at(pos: Vector2) -> void:
	var point := world(pos)
	var hit := part_at(point) if tool!="copper" else {}
	var pad := {}
	if hit.is_empty():
		if not tracks.items.is_empty() or not vias.items.is_empty(): hit=routing.copper_at(pos)
	else:
		var origin := mm(hit.position)
		for item in hit.pads:
			var diff := point-origin-mm(item.local).rotated(-deg_to_rad(float(hit.angle)))
			var local := diff.rotated(deg_to_rad(float(item.angle)))
			if item.has("geometryRef"):
				if geometry.contains(item,local): pad=item; break
				continue
			local=local.abs()
			var half := mm(item.size)*0.5
			var radius := Batch.pad_radius(item,half*2)
			if (local-half+Vector2.ONE*radius).max(Vector2.ZERO).length_squared()<=radius*radius:
				pad=item
				break
	if hovered.get("id")==hit.get("id") and hover_pad.get("id")==pad.get("id"): return
	hovered=hit
	hover_pad=pad
	hover_layer.queue_redraw()

func cancel() -> void:
	zoom_box = false
	measuring = false
	ruler.clear()
	marquee = false
	dragging = ""
	panning = false
	clear_hover()

func begin_drag(fp: Dictionary, pos: Vector2, constraint := -1) -> void:
	if not movable:
		notice.emit("Selection contains locked or read-only parts. Placement unchanged.")
		return
	start = pos
	axis = constraint
	dragging = fp.id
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
		elif marquee or zoom_box:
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
			if not board.is_empty() and tool in ["select","move"]: hover_at(event.position)
			return
		queue_redraw()
		return
	if not event is InputEventMouseButton:
		return
	if not event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]: return
		panning = false
		if zoom_box and event.button_index==MOUSE_BUTTON_RIGHT:
			zoom_box=false
			var rect := Rect2(start,event.position-start).abs()
			if minf(rect.size.x,rect.size.y)>5:
				frame_rect(Rect2(world(rect.position),rect.size/factor()),16)
			queue_redraw()
			return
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
	clear_hover()
	if zoom_box: return
	if event.button_index==MOUSE_BUTTON_RIGHT and event.ctrl_pressed and tool in ["move","select"] and library.draft.is_empty() and dragging=="" and not marquee and not board.is_empty():
		zoom_box=true
		start=event.position
		finish=start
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
		var pt := snapped_point(world(event.position))
		ruler = PackedVector2Array([pt,pt])
		measuring = true
		queue_redraw()
		return
	if not layers.Footprints:
		return
	additive = event.shift_pressed or event.ctrl_pressed or event.meta_pressed
	if tool == "move" and movable and not additive and by_id.has(selected):
		var fp: Dictionary=by_id[selected]
		var v: Vector2=event.position-screen(mm(fp.position))
		if absf(v.y)<6 and v.x>8 and v.x<HANDLE+2:
			begin_drag(fp,event.position,0)
			return
		if absf(v.x)<6 and v.y < -8 and v.y > -HANDLE-2:
			begin_drag(fp,event.position,1)
			return
	var hit := part_at(world(event.position))
	if hit.is_empty():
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

func outline(box: Rect2, pos: Vector2, angle: float, color: Color, canvas: Control=self) -> void:
	canvas.draw_set_transform(pos,-deg_to_rad(angle))
	canvas.draw_rect(Rect2(box.position*factor(),box.size*factor()).grow(4),color,false,2)
	canvas.draw_set_transform(Vector2.ZERO)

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

# Hover and drafts are transient screen-space shapes.
static func trace(canvas: Control, a: Vector2, b: Vector2, width: float, ink: Color) -> void:
	var diameter := maxf(1,width)
	if a!=b: canvas.draw_line(a,b,ink,diameter,true)
	canvas.draw_circle(a,diameter*0.5,ink,true,-1,true)
	if a!=b: canvas.draw_circle(b,diameter*0.5,ink,true,-1,true)

func via_ring(loc: Vector2, diameter: float, drill: float, ink: Color) -> void:
	draw_circle(loc,maxf(1,diameter*factor()/2),ink,true,-1,true)
	draw_circle(loc,drill*factor()/2,BORE,true,-1,true)

func copper_color(layer: String, net: String) -> Color:
	return net_color(colors.get(layer,Color("a0afc0")),net)

func net_color(ink: Color, net: String) -> Color:
	if highlight=="": return ink
	return ACTIVE if net==highlight else ink.darkened(0.48)

func draw_grid(canvas: CanvasItem) -> void:
	var step := factor()*grid_mm
	if step<=0: return
	while step<13: step*=2
	var origin := draw_bounds.position+(screen(Vector2.ZERO)-draw_bounds.position).posmod(step)
	var dots := PackedVector2Array()
	for i in range(ceili(draw_bounds.size.x/step)):
		var x := origin.x+i*step
		for j in range(ceili(draw_bounds.size.y/step)):
			var y := origin.y+j*step
			dots.append(Vector2(x,y))
			dots.append(Vector2(x+1.4,y))
	if not dots.is_empty(): canvas.draw_multiline(dots,Color("42536a"),1.4)

func build_copper() -> void:
	batches.clear()
	for key in copper_layers: batches[key]=Copper.new()
	for item in board.segments:
		if show_copper(item):
			batches[item.layer].track(mm(item.start),mm(item.end),float(item.width)/1e6,copper_color(item.layer,item.net))
	for arc in board.preview3D.arcs:
		if not show_copper(arc): continue
		var path := Batch.arc(mm(arc.points[0]),mm(arc.points[1]),mm(arc.points[2]))
		for i in range(1,path.size()):
			batches[arc.layer].track(path[i-1],path[i],float(arc.width)/1e6,copper_color(arc.layer,arc.net))
	var rings := Copper.new()
	batches.Vias=rings
	for via in board.vias:
		if not show_copper(via): continue
		var p := mm(via.position)
		var outer := float(via.size)/1e6
		var bore := float(via.drill)/1e6
		rings.shape(p,Vector2.ONE*outer,0,net_color(Color("e9b767"),via.net),outer/2,2)
		rings.shape(p,Vector2.ONE*bore,0,BORE,bore/2)
	for batch in batches.values(): batch.upload()

func build_pads() -> void:
	var lands := Copper.new()
	var bores := Copper.new()
	batches.Pads=lands
	batches.Bores=bores
	geometry_batches.clear()
	if not layers.Footprints: return
	for fp in board.footprints:
		if not moving.is_empty() and fp.id in selection: continue
		var center := mm(fp.position)
		var angle := -deg_to_rad(float(fp.angle))
		for pad in fp.pads:
			if not show_pad(pad,layers.get(fp.layer,true)): continue
			var loc := center+mm(pad.local).rotated(angle)
			var rotation := -deg_to_rad(float(pad.angle))
			var span := mm(pad.size)
			var profile: Dictionary=geometry.profile(pad)
			if pad.kind!="np_thru_hole":
				if not profile.is_empty() and not profile.fast:
					geometry_instance("Pads",pad.geometryRef,loc,rotation,pad_color(fp,pad),pad.get("geometryMirrored",false))
				else: lands.shape(loc,span,rotation,pad_color(fp,pad),Batch.pad_radius(pad,span))
			if not profile.is_empty() and not profile.fast:
				for e in profile.holes:
					var hole_mesh := geometry.mesh(pad.geometryRef+"/holes")
					if hole_mesh.get_surface_count()==0:
						geometry.profiles[pad.geometryRef+"/holes"]={"copper":profile.holes,"holes":[]}
						geometry.meshes.erase(pad.geometryRef+"/holes")
					geometry_instance("Holes",pad.geometryRef+"/holes",loc,rotation,BORE,pad.get("geometryMirrored",false))
					break
			elif pad.drillSize!=null:
				var drill := mm(pad.drillSize)
				bores.shape(loc,drill,rotation,BORE,minf(drill.x,drill.y)/2)
		build_footprint_graphics(fp)
	lands.upload()
	bores.upload()
	for group in geometry_batches.values():
		for batch in group.values(): batch.upload()

func geometry_instance(layer: String, ref: String, loc: Vector2, angle: float, ink: Color, mirror := false) -> void:
	var group: Dictionary=geometry_batches.get_or_add(layer,{})
	if not group.has(ref):
		var batch := Copper.new()
		batch.mesh=geometry.mesh(ref)
		group[ref]=batch
	group[ref].place(loc,angle,ink,mirror)

func build_footprint_graphics(fp: Dictionary) -> void:
	if not visible_part(fp) or not fp.has("graphicsRef"): return
	var ref: String=fp.graphicsRef
	var profile: Dictionary=geometry.profiles.get(ref,{})
	var flip: bool=fp.get("geometryMirrored",false)
	var layer_items := {}
	for e in profile.get("elements",[]):
		var layer: String=e.layer
		if flip: layer=("B."+layer.substr(2)) if layer.begins_with("F.") else (("F."+layer.substr(2)) if layer.begins_with("B.") else layer)
		if layer=="Edge.Cuts":
			if not layers.get("Edge.Cuts",true): continue
			layer="Footprint edges"
		if not layers.get(layer,layer in ["F.SilkS","B.SilkS","Dwgs.User","Footprint edges"]): continue
		layer_items.get_or_add(layer,[]).append(e)
	for layer in layer_items:
		var key := ref+"/"+str(layer)
		if not geometry.profiles.has(key): geometry.profiles[key]={"elements":layer_items[layer]}
		var ink: Color=colors.get(layer,Color("dce7e4"))
		geometry_instance(layer,key,mm(fp.position),-deg_to_rad(float(fp.angle)),ink,flip)

func prepare_copper(delta: Vector2) -> void:
	var style := [colors,highlight,active_net if filter_net else "",layers.Tracks,layers.Vias,layers.Footprints]
	for key in copper_layers: style.append(layers[key])
	if copper_style!=style:
		copper_style=style.duplicate(true)
		build_copper()
	# Exclude moving pads once per drag, then only redraw the moving selection.
	var ids := [] if delta==Vector2.ZERO else selection.keys()
	if not batches.has("Pads") or moving!=ids:
		moving=ids
		build_pads()

func draw_base(canvas: CanvasItem) -> void:
	canvas.draw_rect(draw_bounds,BACKGROUND)
	edges.draw_board(canvas)
	if show_grid: draw_grid(canvas)
	zones.draw_fills(canvas)
	var order := copper_layers.duplicate()
	order.reverse()
	if routing.visible and routing.layer.selected>=0:
		var active: String=routing.layer.get_item_text(routing.layer.selected)
		order.erase(active)
		order.append(active)
	var k := factor()
	var labels := {}
	if layers.Tracks and layers["Net labels"] and max_track*k>=12:
		for item in tracks.query(visible_area(100)):
			if float(item.width)*k/1e6>=12 and show_copper(item):
				labels.get_or_add(item.layer,[]).append(item)
	for key in order+["Vias","Pads"]:
		var batch: Copper=batches[key]
		if not batch.instance_count: continue
		canvas.draw_set_transform(screen(Vector2.ZERO),0,Vector2.ONE*k)
		canvas.draw_multimesh(batch,null)
		canvas.draw_set_transform(Vector2.ZERO)
		for item in labels.get(key,[]):
			var a := screen(mm(item.start))
			var b := screen(mm(item.end))
			var mid := (a+b)/2
			if not draw_bounds.grow(100).has_point(mid) or not part_at(world(mid)).is_empty(): continue
			var width := float(item.width)*k/1e6
			var span := Vector2(a.distance_to(b)-maxf(width*2,k*1.6),width)
			copper_label(net_names.get(item.net,""),mid,(b-a).angle(),span,copper_color(key,item.net),canvas)
	var geometry_order := geometry_batches.keys()
	geometry_order.erase("Holes")
	if geometry_batches.has("Holes"): geometry_order.append("Holes")
	for layer in geometry_order:
		canvas.draw_set_transform(screen(Vector2.ZERO),0,Vector2.ONE*k)
		for batch in geometry_batches[layer].values():
			if batch.instance_count and batch.mesh.get_surface_count(): canvas.draw_multimesh(batch,null)
		canvas.draw_set_transform(Vector2.ZERO)
	if batches.Bores.instance_count:
		canvas.draw_set_transform(screen(Vector2.ZERO),0,Vector2.ONE*k)
		canvas.draw_multimesh(batches.Bores,null)
		canvas.draw_set_transform(Vector2.ZERO)

	if layers.Footprints: draw_bodies(canvas)
	for fp in board.footprints:
		if not visible_part(fp): continue
		for text in fp.get("texts",[]):
			if not text.visible or not layers.get(text.layer,false): continue
			var label: Dictionary=text.duplicate()
			label.position=fp.position
			label.kind="text"
			silk.paint_text(canvas,label,screen(mm(fp.position)+mm(text.local).rotated(-deg_to_rad(float(fp.angle)))),Color("edf1e7"))

# Keep a border of board pixels around the view. Only a change of content,
# scale or coverage needs another render. Selection and tools stay live.
func backdrop() -> void:
	var scale_px := get_screen_transform().get_scale()
	var pixels := (size*scale_px).ceil()
	var editing: bool=zones.visible or silk.visible or routing.visible or dragging!=""
	if not dense or editing or pixels.x*pixels.y>MAX_RASTER_PIXELS or DisplayServer.get_name()=="headless":
		raster_style.clear()
		draw_bounds=Rect2(Vector2.ZERO,size)
		draw_base(self)
		return
	if not base_image:
		base_image=SubViewport.new()
		base_image.disable_3d=true
		add_child(base_image)
		var canvas := Node2D.new()
		canvas.material=material
		base_image.add_child(canvas)
		canvas.draw.connect(draw_base.bind(canvas))
	# The pad batch changes with the copper colors, highlight and net filter.
	var style := [factor(),scale_px,batches.Pads,layers,selection,show_grid,grid_mm,
			zones.hidden_nets,zones.levels,zones.default_alpha]
	var center := size/2+pan
	var offset := ((center-raster_origin)*scale_px).round()
	var cached := Rect2(offset,Vector2(base_image.size))
	var same := raster_style==style
	if not same or not cached.encloses(Rect2(Vector2.ZERO,pixels)):
		var border := Vector2.ONE*RASTER_BORDER
		var target := pixels+border*2
		if target.x*target.y>MAX_RASTER_PIXELS:
			border=Vector2.ZERO
			target=pixels
		# Bias the next image along a continuous pan, keeping room to reverse.
		var travel := cached.get_center()-pixels/2 if same else Vector2.ZERO
		offset=-border-travel.clamp(-border*0.75,border*0.75).round()
		raster_style=style.duplicate(true)
		base_image.size=Vector2i(target).max(Vector2i(2,2))
		raster_origin=center-offset/scale_px
		draw_bounds=Rect2(offset/scale_px,target/scale_px)
		base_image.canvas_transform=Transform2D(0,scale_px,0,-offset)
		base_image.get_child(0).queue_redraw()
		base_image.render_target_update_mode=SubViewport.UPDATE_ONCE
	draw_texture_rect(base_image.get_texture(),Rect2(offset/scale_px,Vector2(base_image.size)/scale_px),false)

func _draw() -> void:
	if board.is_empty():
		draw_rect(Rect2(Vector2.ZERO,size),BACKGROUND)
		draw_string(get_theme_default_font(),size/2-Vector2(105,0),"Open a KiCad 9 board   ·   Ctrl+O")
		return
	highlight=guides.highlighted_net()
	var delta := candidate-mm(by_id[dragging].position) if dragging!="" else Vector2.ZERO
	prepare_copper(delta)
	backdrop()
	if layers.Footprints: draw_selection(delta)
	if marquee or zoom_box:
		var box := Rect2(start,finish-start).abs()
		draw_rect(box,Color("559de83b"))
		draw_rect(box,Color("73baff"),false,1)
	guides.draw_links(delta)
	draw_ruler()
	routing.draw_overlay()
	guides.draw_clearance()
	edges.overlay()
	silk.overlay()
	library.overlay()
	zones.draw_outline()
	draw_drc()
	draw_hud()

func visible_area(margin: float) -> Rect2:
	return Rect2(world(draw_bounds.position),draw_bounds.size/factor()).grow(margin/factor())

func draw_bodies(canvas: CanvasItem) -> void:
	var area := visible_area(50)
	# Below the detail threshold the pad batch is the entire footprint.
	var minimum := 0.0 if silk.visible else DETAIL_PX_SQUARED/(factor()*factor())
	var visible_bodies := parts.query(area) if max_body_squared>=minimum else []
	for fp in visible_bodies:
		var box: Rect2=bodies[fp.id]
		if box.size.length_squared()/4<minimum or fp.id in selection: continue
		var center := mm(fp.position)
		draw_part(fp,center,false,canvas)

func draw_selection(delta: Vector2) -> void:
	for id in selection:
		var fp: Dictionary = by_id[id]
		draw_part(fp,mm(fp.position)+delta,not moving.is_empty())
		var ink := Color("ffa646") if id==selected else Color("7cbcff")
		outline(bodies[id],screen(mm(fp.position)+delta),float(fp.angle),ink)
	for id in proposed:
		var after: Dictionary = proposed[id]
		var dest := screen(mm(after.position))
		var from := screen(mm(by_id[id].position))
		if dest.distance_to(from)>3:
			draw_dashed_line(from,dest,Color("83f1ff"),1.5,5)
			draw_circle(dest,3,Color("7cecff"))
		var box: Rect2=bodies[id]
		if after.get("layer",by_id[id].layer)!=by_id[id].layer: box.position.y=-box.end.y
		outline(box,dest,float(after.angle),Color("ff875d") if id in overlap else Color("60e9ff"))
	if not marquee and not zoom_box and tool == "move" and movable and proposed.is_empty():
		var pos := screen(mm(by_id[selected].position)+delta)
		for direction in [Vector2.RIGHT,Vector2.UP]:
			var c := Color("ff846d") if direction==Vector2.RIGHT else Color("9adb4e")
			var base: Vector2=pos+direction*(HANDLE-12)
			draw_line(pos,base,BACKGROUND,4,true)
			draw_line(pos,base,c,2,true)
			draw_colored_polygon([pos+direction*HANDLE,base+direction.orthogonal()*4,base-direction.orthogonal()*4],c)
		draw_rect(Rect2(pos-Vector2(5,5),Vector2(10,10)),Color("70a4ea"))

func draw_hud() -> void:
	var ink := Color("83e4fa")
	var font := get_theme_default_font()
	# Use a readable 1, 2, 5 sequence without covering more than 110 px.
	var span := 110.0/factor()
	var unit := pow(10.0,floor(log(span)/log(10.0)))
	var length := unit*(5 if span>=unit*5 else 2 if span>=unit*2 else 1)
	var p := Vector2(14,size.y-14)
	var end := p+Vector2(length*factor(),0)
	draw_line(p,end,ink,2)
	for tick in [p,end]: draw_line(tick,tick-Vector2(0,5),ink,2)
	var caption := "%s mm   ·   %d%%" % [str(length),roundi(zoom*100)]
	draw_string_outline(font,p-Vector2(0,9),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,12,4,Color("15232a"))
	draw_string(font,p-Vector2(0,9),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,12,ink)
	var x := size.x-12
	for i in range(copper_layers.size()-1,-1,-1):
		var key: String=copper_layers[i]
		if not layers[key] or x<180: continue
		x-=62
		draw_rect(Rect2(x,size.y-33,60,22),Color("10161ff2"))
		draw_rect(Rect2(x+5,size.y-27,10,10),colors[key])
		draw_string(font,Vector2(x+19,size.y-18),key,HORIZONTAL_ALIGNMENT_LEFT,41,11,Color("d4dfed"))
	hover_layer.queue_redraw()

func draw_hover() -> void:
	if hovered.is_empty(): return
	var ink := Color("83e4fa")
	var font := get_theme_default_font()
	var caption := ""
	var item := hovered
	if item.has("pads"):
		if not visible_part(item): return
		caption=item.ref+"  ·  "+item.value+"  ·  "+item.layer
		if hover_pad.is_empty():
			outline(bodies[item.id],screen(mm(item.position)),float(item.angle),ink,hover_layer)
		else:
			var loc := mm(item.position)+mm(hover_pad.local).rotated(-deg_to_rad(float(item.angle)))
			item=hover_pad
			if item.has("geometryRef"):
				for loops in geometry.polygons(item.geometryRef):
					for loop in loops:
						var rim := Geometry.mirrored(loop,item.get("geometryMirrored",false)).duplicate()
						for i in rim.size(): rim[i]=screen(loc+rim[i].rotated(-deg_to_rad(float(item.angle))))
						rim.append(rim[0])
						hover_layer.draw_polyline(rim,ink,2,true)
			else:
				var span := mm(item.size)*factor()
				var rim := Batch.rounded(screen(loc),span+Vector2(5,5),Batch.pad_radius(item,span)+2.5,-deg_to_rad(float(item.angle)),10)
				rim.append(rim[0])
				hover_layer.draw_polyline(rim,ink,2,true)
			caption+="  ·  Pad "+item.number
	elif not show_copper(item): return
	elif item.kind=="via":
		hover_layer.draw_circle(screen(mm(item.position)),float(item.size)*factor()/2e6+3,ink,false,2,true)
		caption="Via  ·  %s mm" % str(float(item.size)/1e6)
	else:
		trace(hover_layer,screen(mm(item.start)),screen(mm(item.end)),float(item.width)*factor()/1e6+2,ink)
		caption="Track  ·  %s  ·  %s mm" % [item.layer,str(float(item.width)/1e6)]
	if item.has("net"):
		caption+="  ·  "+(net_names.get(item.net,"") if item.net not in ["0",""] else "No net")
	var w := minf(size.x-16,font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,12).x+16)
	hover_layer.draw_rect(Rect2(8,8,w,23),Color("16252fee"))
	hover_layer.draw_string(font,Vector2(16,24),caption,HORIZONTAL_ALIGNMENT_LEFT,w-12,12,ink)

func locate(points: PackedVector2Array, color: Color, caption: String) -> void:
	drc_points=points
	drc_color=color
	drc_caption=caption
	frame_points(points,caption=="Clearance")

func frame_points(points: PackedVector2Array, detail: bool) -> void:
	var box := Rect2(points[0],Vector2.ZERO)
	for p in points: box=box.expand(p)
	var close_up := detail and box.size.length()<1.0
	frame_rect(box,64,Vector2(7,4) if close_up else Vector2(25,15))

func focus_selection() -> void:
	var item: Dictionary=routing.chosen
	if not item.is_empty():
		if item.kind=="via": frame_points([mm(item.position)],true)
		else: frame_rect(Rect2(mm(item.start),mm(item.end)-mm(item.start)).abs())
		return
	if selection.is_empty():
		fit()
		return
	var box := Rect2()
	var first := true
	for id in selection:
		var fp: Dictionary=by_id[id]
		var world_box: Rect2=Transform2D(-deg_to_rad(float(fp.angle)),mm(fp.position))*bodies[id]
		box=world_box if first else box.merge(world_box)
		first=false
	frame_rect(box)

func frame_rect(box: Rect2, margin := 48, minimum := Vector2(2,2)) -> void:
	var ratio := (size-Vector2.ONE*margin*2)/box.size.max(minimum)
	zoom=clampf(minf(ratio.x,ratio.y)/(factor()/zoom),0.15,80)
	pan=(bounds.get_center()-box.get_center())*factor()
	clear_hover()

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


func copper_label(text: String, at: Vector2, angle: float, span: Vector2, ink: Color, canvas: CanvasItem=self) -> void:
	if text.is_empty(): return
	var font := get_theme_default_font()
	var px := clampi(int(span.y*0.65),10,14)
	var width := font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x
	if width+5>span.x: return
	canvas.draw_set_transform(at,wrapf(angle,-PI/2,PI/2))
	var fg := Color("14151b") if ink.get_luminance()>0.29 else Color.WHITE
	canvas.draw_string(font,Vector2(-width/2,(font.get_ascent(px)-font.get_descent(px))/2),text,HORIZONTAL_ALIGNMENT_LEFT,-1,px,fg)
	canvas.draw_set_transform(Vector2.ZERO)

static func pad_shape(canvas: Control, span: Vector2, radius: float, ink: Color) -> void:
	if radius<=0: canvas.draw_rect(Rect2(-span/2,span),ink)
	elif is_equal_approx(span.x,span.y) and is_equal_approx(radius,span.x/2):
		canvas.draw_circle(Vector2.ZERO,radius,ink,true,-1,true)
	else:
		var rim := Batch.rounded(Vector2.ZERO,span,radius,0,clampi(ceili(sqrt(radius)*1.6),3,32))
		canvas.draw_colored_polygon(rim,ink)
		rim.append(rim[0])
		canvas.draw_polyline(rim,ink,1,true)

static func paint_pad(canvas: Control, pad: Dictionary, span: Vector2, k: float, ink: Color) -> void:
	if pad.kind!="np_thru_hole":
		pad_shape(canvas,span,Batch.pad_radius(pad,span),ink)
	if pad.drillSize!=null:
		var drill := mm(pad.drillSize)*k
		pad_shape(canvas,drill,minf(drill.x,drill.y)/2,BORE)

func show_pad(pad: Dictionary, visible_side: bool) -> bool:
	if filter_net and active_net!="" and pad.net!=active_net: return false
	return visible_side or (pad.drillSize!=null and copper_layers.any(func(key): return layers[key]))

func pad_color(fp: Dictionary, pad: Dictionary) -> Color:
	var ink := net_color(Color("f3c66f"),pad.net) if pad.kind=="thru_hole" else copper_color(fp.layer,pad.net)
	return ink.lightened(0.12)

func draw_part(fp: Dictionary, point: Vector2, draft := true, canvas: CanvasItem=self) -> void:
	var visible_side: bool=layers.get(fp.layer,true)
	if not draft and not visible_part(fp): return
	var k := factor()
	var pt := screen(point)
	if not fp.get("geometryIssues",[]).is_empty():
		canvas.draw_circle(pt+Vector2(7,-7),4,Color("ffb84f"))
	var angle := -deg_to_rad(float(fp.angle))
	var box: Rect2 = bodies[fp.id] if bodies.has(fp.id) else body(fp)
	var tiny: bool = draft and box.size.length_squared()*k*k/4<DETAIL_PX_SQUARED and fp.id not in selection and not silk.visible
	# A light placement envelope leaves routes under the package visible.
	if visible_side and not tiny and not fp.pads.is_empty():
		canvas.draw_set_transform(pt,angle)
		canvas.draw_rect(Rect2(box.position*k,box.size*k).grow(2),Color("75c5c891" if fp.layer=="F.Cu" else "ac98db91"),false,1,true)
		canvas.draw_set_transform(Vector2.ZERO)
	var clip := Rect2(Vector2.ZERO,size) if canvas==self else draw_bounds
	for pad in fp.pads:
		var span := mm(pad.size)*k
		var show_label: bool=pad.drillSize==null and minf(span.x,span.y)>=12
		if not draft and not show_label: continue
		if not show_pad(pad,visible_side): continue
		var loc := pt+mm(pad.local).rotated(angle)*k
		if not clip.grow(span.length()/2+2).has_point(loc): continue
		var rotation := -deg_to_rad(float(pad.angle))
		var ink := pad_color(fp,pad)
		if draft:
			draw_set_transform(loc,rotation)
			var profile: Dictionary=geometry.profile(pad)
			if not profile.is_empty() and not profile.fast:
				var scale := Vector2(k,-k if pad.get("geometryMirrored",false) else k)
				draw_set_transform(loc,rotation,scale)
				if pad.kind!="np_thru_hole" and geometry.mesh(pad.geometryRef).get_surface_count(): draw_mesh(geometry.mesh(pad.geometryRef),null,Transform2D.IDENTITY,ink)
				var hole_ref: String=pad.geometryRef+"/holes"
				if geometry.profiles.has(hole_ref) and geometry.mesh(hole_ref).get_surface_count(): draw_mesh(geometry.mesh(hole_ref),null,Transform2D.IDENTITY,BORE)
			else: paint_pad(self,pad,span,k,ink)
			draw_set_transform(Vector2.ZERO)
		if show_label:
			if span.y>span.x:
				span=Vector2(span.y,span.x)
				rotation+=PI/2
			var text: String=pad.number
			var net: String=net_names.get(pad.net,"")
			if layers["Net labels"] and net!="" and span.x>=(text.length()+net.length()+2)*10: text+="  "+net
			copper_label(text,loc,rotation,span,ink,canvas)
	if tiny or not visible_side: return
	if layers.References and fp.has("reference") and silk.items.has(fp.id):
		if layers[fp.reference.layer] and (not silk.visible or fp.id!=silk.selected):
			var label: Dictionary=silk.items[fp.id]
			var at := screen(mm(label.position)+(point-mm(fp.position)))
			silk.paint_text(canvas,label,at,Color("edf1e7") if label.layer=="F.SilkS" else Color("95c9ff"))
	elif layers.References:
		var caption: String = fp.ref + (" [B]" if fp.layer=="B.Cu" else "") + (" [L]" if fp.locked else "")
		var label_box: Rect2=Transform2D(angle,Vector2.ZERO)*box
		var label_pos := pt+Vector2(label_box.get_center().x*k-40,label_box.position.y*k-7)
		if fp.id==selected and movable and tool=="move":
			label_pos.x+=20
		canvas.draw_string_outline(get_theme_default_font(),label_pos,caption,HORIZONTAL_ALIGNMENT_CENTER,80,11,3,BACKGROUND)
		canvas.draw_string(get_theme_default_font(),label_pos,caption,HORIZONTAL_ALIGNMENT_CENTER,80,11,Color("edf1e7"))
