extends RefCounted

const View = preload("res://board_view.gd")
const Batch = preload("res://mesh_batch.gd")

static func loops(data: Dictionary, offset: Vector2) -> Array:
	if data.incomplete: return []
	var result := []
	var paths := []
	for edge in data.edges:
		var points := PackedVector2Array()
		for p in edge.points: points.append(View.mm(p)-offset)
		if points.size()<2: return []
		var a := points[0]
		var b := points[-1]
		match edge.kind:
			"gr_rect":
				result.append(Batch.rounded((a+b)/2,(a-b).abs(),0))
			"gr_circle":
				var r := a.distance_to(b)
				result.append(Batch.rounded(a,Vector2.ONE*r*2,r,0,24))
			"gr_poly": result.append(points)
			"gr_arc": paths.append(Batch.arc(a,points[1],b))
			"gr_line": paths.append(points)
	# KiCad edge segments may be unordered or point in opposite directions.
	while not paths.is_empty():
		var chain: PackedVector2Array=paths.pop_back()
		while chain[-1].distance_to(chain[0])>0.001:
			var found := false
			for i in paths.size():
				var candidate: PackedVector2Array=paths[i]
				if candidate[-1].distance_to(chain[-1])<=0.001: candidate.reverse()
				if candidate[0].distance_to(chain[-1])>0.001: continue
				chain.append_array(candidate.slice(1))
				paths.remove_at(i)
				found=true
				break
			if not found: return []
		chain.resize(chain.size()-1)
		result.append(chain)
	for loop in result:
		if loop.size()<3: return []
		if Geometry2D.is_polygon_clockwise(loop): loop.reverse()
	return result

static func contains(point: Vector2, contours: Array) -> bool:
	var inside := false
	for loop in contours:
		if Geometry2D.is_point_in_polygon(point,loop): inside=not inside
	return inside
