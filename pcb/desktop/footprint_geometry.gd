extends RefCounted

# Shared core profiles, in pad/footprint-local coordinates. These are display
# meshes only; saving, transforms and operation capabilities remain in the core.
const Batch = preload("res://mesh_batch.gd")
var profiles := {}
var solids := {}
var meshes := {}

static func mm(p: Array) -> Vector2:
	return Vector2(float(p[0]),float(p[1]))/1e6

func reset(data: Dictionary) -> void:
	profiles=data.get("geometryProfiles",{})
	solids.clear()
	meshes.clear()

func profile(pad: Dictionary) -> Dictionary:
	return profiles.get(pad.get("geometryRef",""),{})

static func path(element: Dictionary) -> PackedVector2Array:
	var points := PackedVector2Array()
	for p in element.points: points.append(mm(p))
	return points

static func mirrored(points: PackedVector2Array, flip: bool) -> PackedVector2Array:
	if not flip: return points
	var result := points.duplicate()
	for i in result.size(): result[i].y=-result[i].y
	return result

static func capsule(a: Vector2,b: Vector2,width: float) -> PackedVector2Array:
	var r := width/2
	var count := maxi(1,ceili((PI/2)/(2*acos(clampf(1-0.00025/maxf(r,0.00025),-1,1)))))
	return Batch.rounded((a+b)/2,Vector2(a.distance_to(b)+width,width),r,(b-a).angle(),count)

func polygons(ref: String) -> Array:
	if solids.has(ref): return solids[ref]
	var result := []
	var source: Dictionary=profiles.get(ref,{})
	var holes := []
	for e in source.get("holes",[]): holes.append(path(e))
	for e in source.get("copper",source.get("elements",[])):
		var points := path(e)
		var polygons_to_cut := []
		if e.filled and points.size()>=3: polygons_to_cut.append(points)
		var width := float(e.width)/1e6
		if width>0:
			for i in range(points.size() if e.closed else points.size()-1):
				polygons_to_cut.append(capsule(points[i],points[(i+1)%points.size()],width))
		for outer in polygons_to_cut:
			var loops := [outer]
			# Clip before triangulation; a drill can intersect the copper boundary.
			for hole in holes:
				var next := []
				for loop in loops: next.append_array(Geometry2D.clip_polygons(loop,hole))
				loops=next
			if not loops.is_empty(): result.append(loops)
	solids[ref]=result
	return result

func mesh(ref: String) -> ArrayMesh:
	if meshes.has(ref): return meshes[ref]
	var batch := Batch.new()
	for loops in polygons(ref): batch.sheet(loops,0,Color.WHITE)
	var vertices := PackedVector2Array()
	for p in batch.vertices: vertices.append(Vector2(p.x,p.z))
	var result := ArrayMesh.new()
	if not vertices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=vertices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	meshes[ref]=result
	return result

func contains(pad: Dictionary, local: Vector2) -> bool:
	var data := profile(pad)
	if data.is_empty(): return false
	if pad.get("geometryMirrored",false): local.y=-local.y
	for e in data.holes:
		if Geometry2D.is_point_in_polygon(local,path(e)): return false
	for e in data.copper:
		var points := path(e)
		if e.filled and Geometry2D.is_point_in_polygon(local,points): return true
		var r := float(e.width)/2e6
		if r>0:
			for i in range(points.size() if e.closed else points.size()-1):
				if local.distance_squared_to(Geometry2D.get_closest_point_to_segment(local,points[i],points[(i+1)%points.size()]))<=r*r: return true
	return false

func transformed_polygons(fp: Dictionary,pad: Dictionary,offset: Vector2) -> Array:
	var center := mm(fp.position)+mm(pad.local).rotated(-deg_to_rad(float(fp.angle)))-offset
	var angle := -deg_to_rad(float(pad.angle))
	var result := []
	for loops in polygons(pad.geometryRef):
		var transformed := []
		for loop in loops:
			var points := mirrored(loop,pad.get("geometryMirrored",false)).duplicate()
			for i in points.size(): points[i]=center+points[i].rotated(angle)
			transformed.append(points)
		result.append(transformed)
	return result

func hole(fp: Dictionary,pad: Dictionary,offset: Vector2) -> PackedVector2Array:
	var data := profile(pad)
	if data.get("holes",[]).is_empty(): return PackedVector2Array()
	var points := mirrored(path(data.holes[0]),pad.get("geometryMirrored",false)).duplicate()
	var center := mm(fp.position)+mm(pad.local).rotated(-deg_to_rad(float(fp.angle)))-offset
	for i in points.size(): points[i]=center+points[i].rotated(-deg_to_rad(float(pad.angle)))
	return points

static func issues(fp: Dictionary) -> String:
	var reasons := PackedStringArray()
	for item in fp.get("geometryIssues",[]):
		if not item.reason in reasons: reasons.append(item.reason)
	return "; ".join(reasons)
