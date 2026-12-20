extends RefCounted

const View = preload("res://board_view.gd")
const Batch = preload("res://mesh_batch.gd")

static func arc(a: Vector2, mid: Vector2, b: Vector2) -> PackedVector2Array:
	var u := mid-a
	var w := b-a
	var det := 2*u.cross(w)
	if absf(det)<0.0000001: return PackedVector2Array([a,b])
	var origin := a+(w.orthogonal()*u.length_squared()-u.orthogonal()*w.length_squared())/det
	var radius := a.distance_to(origin)
	var theta := (a-origin).angle()
	var sweep := fposmod((b-origin).angle()-theta,TAU)
	if det<0: sweep-=TAU
	var steps := clampi(ceili(absf(sweep)*sqrt(radius/0.08)),4,256)
	var path := PackedVector2Array([a])
	for i in range(1,steps):
		path.append(origin+Vector2.from_angle(theta+sweep*i/steps)*radius)
	path.append(b)
	return path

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
			"gr_arc": paths.append(arc(a,points[1],b))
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
