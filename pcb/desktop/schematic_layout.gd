extends RefCounted

# Display geometry only: never move electrical terminals to make text fit.
static func body(s: Dictionary,k: float) -> Rect2:
	var points := PackedVector2Array()
	for drawing in s.get("drawings",[]):
		for p in drawing.points: points.append(Vector2(float(p[0]),float(p[1]))*k/1e6)
	for stroke in s.strokes:
		for p in stroke: points.append(Vector2(float(p[0]),float(p[1]))*k*1.27)
	if points.is_empty(): return Rect2(Vector2(-7.62,-float(s.halfHeight)/1e6)*k,Vector2(15.24,2*float(s.halfHeight)/1e6)*k)
	var box := Rect2(points[0],Vector2.ZERO)
	for p in points: box=box.expand(p)
	return box

static func mm(p: Array) -> Vector2:
	return Vector2(float(p[0]),float(p[1]))/1e6

static func tip(s: Dictionary,pin: Dictionary) -> Vector2:
	return mm(pin.tip) if pin.has("tip") else Vector2(signf(float(pin.offset[0]))*7.62,float(pin.offset[1])/1e6)

static func outward(s: Dictionary,pin: Dictionary) -> Vector2:
	var d := mm(pin.offset)-tip(s,pin)
	return d.normalized() if d.length_squared()>0 else mm(pin.offset).normalized()

static func pins(s: Dictionary) -> Array:
	var groups := {}
	for pin in s.pins:
		var key := [pin.offset,pin.get("tip",[]),pin.get("net",""),pin.label]
		if not groups.has(key): groups[key]=pin.duplicate(true)
		else: groups[key].number+=","+pin.number
	return groups.values()

static func font_size(s: Dictionary,pin: Dictionary,k: float,font: Font) -> int:
	var spacing := 24.0
	var out := outward(s,pin)
	for other in s.pins:
		var distance := mm(pin.offset).distance_to(mm(other.offset))*k
		if distance>0.01 and outward(s,other)==out: spacing=minf(spacing,distance)
	var px := 10
	while px>3 and font.get_height(px)+1>spacing: px-=1
	return px

static func bounds(s: Dictionary,k: float) -> Rect2:
	var box := body(s,k)
	for p in s.pins: box=box.expand(mm(p.offset)*k)
	return box

# A wire is useful only when it cannot be mistaken for another net or pass
# through a body. Ambiguous candidates use the same named terminal labels.
static func routes(nets: Dictionary,bodies: Array,k: float) -> Dictionary:
	# Named labels bound the work for dense designs instead of routing every pair.
	if nets.size()>64: return {}
	var paths := {}
	var blocked := {}
	var lane := 0
	for net in nets:
		var pins: Array=nets[net]
		if pins.size()!=2: continue
		var a: Vector2=pins[0].at
		var b: Vector2=pins[1].at
		var da: Vector2=pins[0].dir
		var db: Vector2=pins[1].dir
		var mid := (a+b)/2
		if da.y==0 and db==-da and (b.x-a.x)*da.x>0:
			paths[net]=[a,Vector2(mid.x,a.y),Vector2(mid.x,b.y),b]
		else:
			mid.y=maxf(a.y,b.y)+maxf(64,k*14)+lane*24
			lane+=1
			var u := a+da*k*5
			var v := b+db*k*5
			paths[net]=[a,u,Vector2(u.x,mid.y),Vector2(v.x,mid.y),v,b]
		for i in range(1,paths[net].size()):
			for box in bodies:
				if through_box(paths[net][i-1],paths[net][i],box.grow(-0.5)): blocked[net]=true
	var keys := paths.keys()
	for i in keys.size():
		for j in range(i+1,keys.size()):
			var a: Array=paths[keys[i]]
			var b: Array=paths[keys[j]]
			for u in range(1,a.size()):
				for v in range(1,b.size()):
					if intersects(a[u-1],a[u],b[v-1],b[v]): blocked[keys[i]]=true; blocked[keys[j]]=true
	for net in blocked: paths.erase(net)
	return paths

static func intersects(a: Vector2,b: Vector2,c: Vector2,d: Vector2) -> bool:
	if a.is_equal_approx(b) or c.is_equal_approx(d): return false
	if Geometry2D.segment_intersects_segment(a,b,c,d)!=null: return true
	if absf((b-a).cross(c-a))>0.01 or absf((b-a).cross(d-a))>0.01: return false
	var axis := (b-a).normalized()
	var x := (c-a).dot(axis)
	var y := (d-a).dot(axis)
	return maxf(0,minf(x,y))<=minf(a.distance_to(b),maxf(x,y))

static func through_box(a: Vector2,b: Vector2,box: Rect2) -> bool:
	if not box.has_area(): return false
	if box.has_point(a) or box.has_point(b): return true
	var p := [box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)]
	for i in 4:
		if intersects(a,b,p[i],p[(i+1)%4]): return true
	return false
