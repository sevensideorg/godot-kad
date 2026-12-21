extends VBoxContainer

const View = preload("res://board_view.gd")
const Batch = preload("res://mesh_batch.gd")
var view
var meshes := {}
var hidden_nets := {}
var levels := {}
var default_alpha := 56.0
var selected := ""
var changed := false

func editable() -> bool:
	return false

func alpha(id: String) -> float:
	return 0.0 if hidden_nets.has(id) else float(levels.get(id,default_alpha))/100.0

func shown(z: Dictionary) -> bool:
	return alpha(z.net)>0 and matches_filters(z)

func matches_filters(z: Dictionary) -> bool:
	return view.layers.Zones and view.layers.get(z.layer,false) and (not view.filter_net or view.active_net=="" or z.net==view.active_net)

static func loop_mm(pairs: Array) -> PackedVector2Array:
	var loop := PackedVector2Array()
	for p in pairs: loop.append(View.mm(p))
	return loop

# KiCad represents holes with a retraced bridge in the polygon. Even-odd
# tessellation preserves these voids. Cache the result for panning and zoom.

func mesh(z: Dictionary) -> ArrayMesh:
	if meshes.has(z.id): return meshes[z.id]
	var batch := Batch.new()
	for f in z.fills: batch.sheet([loop_mm(f.points)],0,Color.WHITE)
	var xy := PackedVector2Array()
	for v in batch.vertices: xy.append(Vector2(v.x,v.z))
	var result := ArrayMesh.new()
	if not xy.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=xy
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	meshes[z.id]=result
	return result

func draw_fills(canvas: CanvasItem) -> void:
	for z in view.board.zoneItems.values():
		if not shown(z) or not z.editable: continue
		var tint: Color=view.colors.get(z.layer,Color.GRAY)
		if z.net==view.highlight: tint=Color("d7af58")
		tint.a=alpha(z.net)
		if not z.fills.is_empty() and not (visible and selected==z.id and changed):
			var m := mesh(z)
			if m.get_surface_count()>0:
				canvas.draw_mesh(m,null,Transform2D(0,Vector2.ONE*view.factor(),0,view.screen(Vector2.ZERO)),tint)
		if visible and selected==z.id and editable(): continue
		var line := PackedVector2Array()
		for pt in loop_mm(z.points): line.append(view.screen(pt))
		if line.size()<3: continue
		line.append(line[0])
		canvas.draw_polyline(line,Color("72ddca") if z.filled else Color("ffc16c"),1.2,true)
