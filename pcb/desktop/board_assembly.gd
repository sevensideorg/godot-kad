extends RefCounted

const Studio = preload("res://studio.gd")
const View = preload("res://board_view.gd")
const Outline = preload("res://board_outline.gd")
const Batch = preload("res://mesh_batch.gd")
const Parts = preload("res://preview_parts.gd")
const GOLD := Color("f9c46b")
const MASK := Color("085341")
const CORE := Color("b69b65")
const HIGHLIGHT := Color("ffb432")

var substrate := Batch.new()
var core_mesh: MeshInstance3D
var heights := {}
var pads := Batch.new()
var traces := Batch.new()
var zone_meshes := {}
var barrels := Batch.new()
var main := Node3D.new()
var copper := Node3D.new()
var markings := Node3D.new()
var top := Parts.new()
var bottom := Parts.new()
var packages := {}
var contours := []
var holes := {}
var center := Vector2.ZERO
var bounds := Rect2()
var thickness := 1.6
var fallback := false
var approximation := false
var view
var board: Dictionary
var surface := StandardMaterial3D.new()


var masked := false

func copper_color(layer: String, net: String) -> Color:
	if net!="" and net==view.active_net: return HIGHLIGHT
	if masked and layer in ["F.Cu","B.Cu"]: return Color("218463")
	return view.colors[layer]

func build(source, meshes := {}, use_mask := false) -> void:
	masked=use_mask
	view=source
	board=view.board
	var data: Dictionary=board.preview3D
	if data.thickness!=null: thickness=float(data.thickness)/1e6
	var stack: Dictionary=board.stackup
	var depth := 0.0
	for i in stack.layers.size():
		var y := thickness*(0.5-float(i)/maxi(1,stack.layers.size()-1))
		if stack.has("foils"):
			if i>0: depth+=float(stack.gaps[i-1])/1e6
			if i>0 and i<stack.layers.size()-1: y=thickness/2-depth-float(stack.foils[i])/2e6
			depth+=float(stack.foils[i])/1e6
		heights[stack.layers[i]]=y
	center=view.bounds.get_center()
	contours=Outline.loops(data,center)
	if contours.is_empty():
		fallback=true
		var extent: Rect2=view.bounds
		for line in board.segments:
			extent=extent.expand(View.mm(line.start)).expand(View.mm(line.end))
		for via in board.vias: extent=extent.expand(View.mm(via.position))
		center=extent.get_center()
		contours=[Batch.rounded(Vector2.ZERO,extent.size.max(Vector2.ONE*2),0)]
	bounds=Rect2(contours[0][0],Vector2.ZERO)
	for loop in contours:
		for p in loop: bounds=bounds.expand(p)
	var offset := bounds.get_center()
	center+=offset
	bounds.position-=offset
	for loop in contours:
		for i in loop.size(): loop[i]-=offset

	surface.vertex_color_use_as_albedo=true
	surface.vertex_color_is_srgb=true
	surface.roughness=0.66
	surface.cull_mode=BaseMaterial3D.CULL_DISABLED
	main.add_child(copper)
	main.add_child(markings)
	build_markings()
	bottom.side=-1
	for side in [top,bottom]:
		main.add_child(side.group)
		main.add_child(side.legends)
	for obj in board.mechanical.values():
		if obj.kind=="hole":
			hole(View.mm(obj.position)-center,Vector2.ONE*float(obj.diameter)/1e6,0,false)
	for fp in board.footprints:
		for pad in fp.pads: add_pad(fp,pad)
		add_graphics(fp)
		if view.visible_part(fp):
			var side := top if fp.layer=="F.Cu" else bottom
			var part: Dictionary=side.step_mesh(meshes[fp.id],center) if meshes.has(fp.id) else side.add(fp,center,thickness,board.geometryProfiles)
			if not part.is_empty(): packages[fp.id]=part
	for via in board.vias:
		var loc := View.mm(via.position)-center
		var radius := float(via.size)/2e6
		var ring := Batch.rounded(loc,Vector2.ONE*radius*2,radius)
		var bore := PackedVector2Array()
		if "F.Cu" in via.layers and "B.Cu" in via.layers:
			bore=hole(loc,Vector2.ONE*float(via.drill)/1e6,0,true)
		else:
			approximation=true
		if view.show_copper(via):
			for layer in heights:
				if view.layers[layer] and (not bore.is_empty() or layer in via.layers):
					land(ring,bore,layer,via.net)
	for item in board.segments:
		if view.show_copper(item): trace(item,View.mm(item.start)-center,View.mm(item.end)-center)
	for item in data.arcs:
		if not view.show_copper(item): continue
		var path := Batch.arc(View.mm(item.points[0])-center,View.mm(item.points[1])-center,View.mm(item.points[2])-center)
		for i in range(1,path.size()): trace(item,path[i-1],path[i])
	for z in board.zoneItems.values():
		if not z.editable or not view.zones.matches_filters(z) or z.fills.is_empty(): continue
		var batch := Batch.new()
		var s := 1.0 if z.layer=="F.Cu" else -1.0
		var color: Color=copper_color(z.layer,z.net)
		for f in z.fills:
			var ring := PackedVector2Array()
			for p in f.points: ring.append(View.mm(p)-center)
			var cutouts := [ring]
			for loc in holes:
				if Geometry2D.is_point_in_polygon(loc,ring): cutouts.append(holes[loc].loop)
			batch.sheet(cutouts,height(z.layer,0.009),color,s)
		var mesh := batch.instance(copper,surface.duplicate())
		if mesh!=null: zone_meshes[mesh]=z.net
	update_zone_styles()
	var loops := contours.duplicate()
	for loop in contours:
		var inner := false
		for other in contours:
			if other!=loop and Geometry2D.is_point_in_polygon(loop[0],other): inner=not inner
		substrate.side(loop,loop,-thickness/2,thickness/2,CORE,inner)
	for cut in holes.values(): loops.append(cut.loop)
	for sign_y in [-1.0,1.0]:
		substrate.sheet(loops,sign_y*thickness/2,MASK,sign_y)
	core_mesh=substrate.instance(main,Studio.mask)
	barrels.instance(main,Studio.plating)
	pads.instance(copper,Studio.plating)
	traces.instance(copper,Studio.mask)
	for side in [top,bottom]:
		side.finish()
		side.ink.instance(side.legends,surface)

func build_markings() -> void:
	var batch := Batch.new()
	var ink := Parts.WHITE
	for item in view.silk.items.values():
		if item.layer=="Dwgs.User" or not view.silk.shown(item): continue
		var s := 1.0 if item.layer=="F.SilkS" else -1.0
		var h := s*(thickness/2+0.07)
		if item.has("text"):
			var basis := Basis(Vector3.UP,deg_to_rad(float(item.angle)))
			if s<0: basis=basis*Basis(Vector3.BACK,PI)
			var pose := Transform3D(basis,Batch.v(View.mm(item.position)-center,h))
			var parent := markings
			if item.kind=="reference": parent=top.legends if s>0 else bottom.legends
			Parts.print_on(parent,pose,item.text,float(item.height)/1e6,ink)
			continue
		var loop: PackedVector2Array=view.silk.path(item.kind,view.silk.vertices(item))
		for i in loop.size(): loop[i]-=center
		if item.get("filled",false): batch.sheet([loop],h,ink,s)
		if item.kind!="line": loop.append(loop[0])
		for i in range(1,loop.size()):
			batch.stroke(loop[i-1],loop[i],float(item.width)/1e6,h,ink,s)
	batch.instance(markings,surface)

func add_graphics(fp: Dictionary) -> void:
	if not fp.has("graphicsRef"): return
	var profile: Dictionary=view.geometry.profiles.get(fp.graphicsRef,{})
	for index in profile.get("elements",[]).size():
		var e: Dictionary=profile.elements[index]
		var layer: String=e.layer
		if fp.get("geometryMirrored",false): layer=("B."+layer.substr(2)) if layer.begins_with("F.") else (("F."+layer.substr(2)) if layer.begins_with("B.") else layer)
		if not layer in heights and layer not in ["F.SilkS","B.SilkS"]: continue
		if not view.layers.get(layer,false): continue
		var ref := str(fp.graphicsRef)+"/element/"+str(index)
		if not view.geometry.profiles.has(ref): view.geometry.profiles[ref]={"elements":[e]}
		var proxy := {"geometryRef":ref,"local":["0","0"],"angle":fp.angle,"geometryMirrored":fp.get("geometryMirrored",false)}
		for loops in view.geometry.transformed_polygons(fp,proxy,center):
			if layer in heights: land_loops(loops,layer,e.get("net",""))
			else:
				var sign_y := 1.0 if layer=="F.SilkS" else -1.0
				traces.sheet(loops,sign_y*(thickness/2+0.065),Parts.WHITE,sign_y)

func update_zone_styles() -> void:
	for mesh in zone_meshes:
		var alpha: float=view.zones.alpha(zone_meshes[mesh])
		mesh.visible=alpha>0
		var material: StandardMaterial3D=mesh.get_active_material(0)
		material.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA if alpha<1 else BaseMaterial3D.TRANSPARENCY_DISABLED
		material.albedo_color=Color(1,1,1,alpha)

func hole(loc: Vector2,size: Vector2,angle: float,plated: bool) -> PackedVector2Array:
	if holes.has(loc): return holes[loc].loop
	var r := minf(size.x,size.y)*0.5
	if r<=0 or not Outline.contains(loc,contours): return PackedVector2Array()
	var loop := Batch.rounded(loc,size,r,angle)
	holes[loc]={"loop":loop,"radius":r}
	barrels.side(loop,loop,-thickness/2-0.04,thickness/2+0.04,Color("bb8647") if plated else CORE,true)
	return loop

func add_pad(fp: Dictionary, pad: Dictionary) -> void:
	var loc := View.mm(fp.position)-center+View.mm(pad.local).rotated(-deg_to_rad(float(fp.angle)))
	var angle := -deg_to_rad(float(pad.angle))
	var bore := PackedVector2Array()
	if pad.has("geometryRef"):
		bore=view.geometry.hole(fp,pad,center)
		if not bore.is_empty():
			var box := Rect2(bore[0],Vector2.ZERO)
			for p in bore: box=box.expand(p)
			var hole_center := box.get_center()
			if not holes.has(hole_center):
				holes[hole_center]={"loop":bore,"radius":minf(float(pad.drillSize[0]),float(pad.drillSize[1]))/2e6}
				barrels.side(bore,bore,-thickness/2-0.04,thickness/2+0.04,Color("bb8647") if pad.kind!="np_thru_hole" else CORE,true)
		if pad.kind=="np_thru_hole" or not view.layers.Footprints: return
		if view.filter_net and view.active_net!="" and pad.net!=view.active_net: return
		if not view.geometry.profile(pad).get("complete",false): approximation=true
		for layer in heights:
			if view.layers[layer] and (layer in pad.layers or "*.Cu" in pad.layers or ("F&B.Cu" in pad.layers and layer in ["F.Cu","B.Cu"])):
				for loops in view.geometry.transformed_polygons(fp,pad,center): land_loops(loops,layer,pad.net)
		return
	if pad.drillSize!=null:
		bore=hole(loc,View.mm(pad.drillSize),angle,pad.kind!="np_thru_hole")
	if pad.kind=="np_thru_hole" or not view.layers.Footprints: return
	if view.filter_net and view.active_net!="" and pad.net!=view.active_net: return
	var span := View.mm(pad.size)
	var radius := Batch.pad_radius(pad,span)
	if not pad.simpleCopper: approximation=true
	var rim := Batch.rounded(loc,span,radius,angle)
	for layer in heights:
		if view.layers[layer] and (layer in pad.layers or "*.Cu" in pad.layers or ("F&B.Cu" in pad.layers and layer in ["F.Cu","B.Cu"])):
			land(rim,bore,layer,pad.net)

func land_loops(loops: Array,layer: String,net: String) -> void:
	var s := 1.0 if layer=="F.Cu" else -1.0
	var h := height(layer,0.04)
	var color := HIGHLIGHT if view.active_net!="" and view.active_net==net else GOLD
	pads.sheet(loops,h,color,s)
	if layer not in ["F.Cu","B.Cu"]: return
	for loop in loops:
		var rim: PackedVector2Array=loop.duplicate()
		if Geometry2D.is_polygon_clockwise(rim): rim.reverse()
		var inner := false
		for other in loops:
			if other!=loop and Geometry2D.is_point_in_polygon(loop[0],other): inner=not inner
		pads.side(rim,rim,minf(h,s*thickness/2),maxf(h,s*thickness/2),color,inner)

func height(layer: String,offset: float) -> float:
	if layer=="F.Cu": return thickness/2+offset
	if layer=="B.Cu": return -thickness/2-offset
	return heights[layer]

func land(rim: PackedVector2Array,bore: PackedVector2Array,layer: String,net: String) -> void:
	var s := 1.0 if layer=="F.Cu" else -1.0
	var h := height(layer,0.04)
	var color := HIGHLIGHT if view.active_net!="" and view.active_net==net else GOLD
	if layer in ["F.Cu","B.Cu"]: pads.side(rim,rim,minf(h,s*thickness/2),maxf(h,s*thickness/2),color)
	if bore.is_empty(): pads.cap(rim,h,color,s)
	else: pads.sheet([rim,bore],h,color,s)

func trace(item: Dictionary,a: Vector2,b: Vector2) -> void:
	var s := 1.0 if item.layer=="F.Cu" else -1.0
	var h := height(item.layer,0.018)
	var width := float(item.width)/1e6
	var tint: Color=copper_color(item.layer,item.net)
	var dir := a.direction_to(b)
	var start_trim: float=holes[a].radius if holes.has(a) else 0.0
	var end_trim: float=holes[b].radius if holes.has(b) else 0.0
	if start_trim+end_trim>=a.distance_to(b): return
	traces.stroke(a+dir*start_trim,b-dir*end_trim,width,h,tint,s)
	if start_trim==0: traces.cap(Batch.rounded(a,Vector2.ONE*width,width/2),h,tint,s)
	if end_trim==0: traces.cap(Batch.rounded(b,Vector2.ONE*width,width/2),h,tint,s)

func configure(parts_on: bool, copper_on: bool, legends_on: bool, lift: float) -> void:
	copper.visible=copper_on
	markings.visible=legends_on
	for side in [top,bottom]:
		side.group.visible=parts_on
		side.group.position.y=side.side*lift
		side.legends.visible=legends_on and view.layers.References
