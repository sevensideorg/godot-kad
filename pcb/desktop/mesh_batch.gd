extends RefCounted

# Millimetres, with board X/Y on Godot X/Z. Batch opaque solids by material.
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var pose := Transform3D.IDENTITY

static func v(p: Vector2, h: float) -> Vector3:
	return Vector3(p.x,h,p.y)

static func pad_radius(pad: Dictionary, span: Vector2) -> float:
	var short := minf(span.x,span.y)
	match pad.shape:
		"oval","circle": return short*0.5
		"roundrect": return short*float(pad.roundRatio)
	return 0.0

static func rounded(center: Vector2, span: Vector2, radius: float, angle := 0.0, steps := 4) -> PackedVector2Array:
	var half := span*0.5
	var r := clampf(radius,0,minf(half.x,half.y))
	var inset := half-Vector2.ONE*r
	var result := PackedVector2Array()
	for k in 4:
		var corner := inset*Vector2(1 if k==0 or k==3 else -1,1 if k<2 else -1)
		for j in (steps+1 if r>0 else 1):
			var p := corner+Vector2.from_angle((k+float(j)/steps)*PI/2)*r
			p=center+p.rotated(angle)
			if result.is_empty() or result[-1].distance_squared_to(p)>1e-10: result.append(p)
	if result.size()>1 and result[-1].distance_squared_to(result[0])<1e-10: result.resize(result.size()-1)
	return result

func triangle(a: Vector3, b: Vector3, c: Vector3, ink: Color, normal: Vector3) -> void:
	var n := (c-a).cross(b-a)
	if n.length_squared()<1e-16: return
	vertices.append(pose*a)
	if n.dot(normal)<0:
		vertices.append(pose*c)
		vertices.append(pose*b)
		n = -n
	else:
		vertices.append(pose*b)
		vertices.append(pose*c)
	n=pose.basis*n.normalized()
	for i in 3:
		normals.append(n)
		colors.append(ink)

func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ink: Color, normal: Vector3) -> void:
	triangle(a,b,c,ink,normal)
	triangle(a,c,d,ink,normal)

func side(a: PackedVector2Array, b: PackedVector2Array, bottom: float, top: float, ink: Color, inward := false) -> void:
	for i in a.size():
		var e := a[i]-a[i-1]
		var facing := Vector3(e.y,0,-e.x)
		quad(v(a[i-1],bottom),v(a[i],bottom),v(b[i],top),v(b[i-1],top),ink,-facing if inward else facing)

func cap(loop: PackedVector2Array, height: float, ink: Color, sign_y := 1.0) -> void:
	for i in range(2,loop.size()):
		triangle(v(loop[0],height),v(loop[i-1],height),v(loop[i],height),ink,Vector3.UP*sign_y)

# Convex packages have a narrow sloping bevel around their top edges.
func block(center: Vector2, span: Vector2, bottom: float, top: float, ink: Color, radius := 0.0, bevel := 0.0) -> void:
	var rim := rounded(center,span,radius,0,3)
	var bevel_size := minf(bevel,minf(top-bottom, minf(span.x,span.y))*0.45)
	cap(rim,bottom,ink,-1.0)
	side(rim,rim,bottom,top-bevel_size,ink)
	if bevel_size>0:
		var inner := PackedVector2Array()
		for p in rim: inner.append(center+(p-center)*(Vector2.ONE-2.0*Vector2.ONE*bevel_size/span))
		side(rim,inner,top-bevel_size,top,ink)
		rim=inner
	cap(rim,top,ink)

func stroke(a: Vector2,b: Vector2,width: float,height: float,ink: Color,sign_y := 1.0) -> void:
	var d := (b-a).orthogonal().normalized()*width/2
	quad(v(a+d,height),v(b+d,height),v(b-d,height),v(a-d,height),ink,Vector3.UP*sign_y)

# Even-odd fill between successive vertex levels. Each active edge is linear
# within the slab. Nested loops therefore cut real openings in both faces.
func sheet(loops: Array, height: float, ink: Color, sign_y := 1.0) -> void:
	var starts := {}
	for loop in loops:
		for i in loop.size():
			var a: Vector2=loop[i-1]
			var b: Vector2=loop[i]
			if a.y==b.y: continue
			if a.y>b.y:
				var swap := a
				a=b
				b=swap
			if not starts.has(a.y): starts[a.y]=[]
			if not starts.has(b.y): starts[b.y]=[]
			starts[a.y].append(Vector4(a.x,a.y,b.x,b.y))
	var levels := starts.keys()
	levels.sort()
	var active := []
	for k in range(1,levels.size()):
		var lo: float=levels[k-1]
		var hi: float=levels[k]
		active.append_array(starts[lo])
		var xs := []
		for i in range(active.size()-1,-1,-1):
			var e: Vector4=active[i]
			if e.w<=lo:
				active.remove_at(i)
				continue
			var slope := (e.z-e.x)/(e.w-e.y)
			xs.append(Vector2(e.x+(lo-e.y)*slope,e.x+(hi-e.y)*slope))
		xs.sort_custom(func(a,b): return a.x+a.y<b.x+b.y)
		for i in range(1,xs.size(),2):
			var l: Vector2=xs[i-1]
			var r: Vector2=xs[i]
			quad(Vector3(l.x,height,lo),Vector3(r.x,height,lo),Vector3(r.y,height,hi),Vector3(l.y,height,hi),ink,Vector3.UP*sign_y)

func instance(parent: Node3D, material: Material, shadows := false) -> MeshInstance3D:
	if vertices.is_empty(): return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_COLOR]=colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	vertices=PackedVector3Array()
	normals=PackedVector3Array()
	colors=PackedColorArray()
	var obj := MeshInstance3D.new()
	obj.mesh=mesh
	obj.material_override=material
	if not shadows: obj.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(obj)
	return obj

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
