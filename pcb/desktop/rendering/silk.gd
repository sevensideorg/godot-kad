extends VBoxContainer

const UNIT := 1000000
const ACCENT := Color("ffbd67")
var view
var items := {}

static func point(pair: Array) -> Vector2i:
	return Vector2i(int(pair[0]),int(pair[1]))

static func pair(p: Vector2i) -> Array:
	return [str(p.x),str(p.y)]

static func rotate_nm(p: Vector2i, angle: float) -> Vector2i:
	# Keep local coordinates in double precision until the final nm rounding.
	var a := deg_to_rad(angle)
	return Vector2i(roundi(p.x*cos(a)-p.y*sin(a)),roundi(p.x*sin(a)+p.y*cos(a)))

static func reference(fp: Dictionary, local: Array) -> Dictionary:
	var item: Dictionary=fp.reference.duplicate()
	var offset := rotate_nm(point(local),-float(fp.angle))
	item.position=pair(point(fp.position)+offset)
	item.kind="reference"
	item.text=fp.ref
	item.id=fp.id
	item.editable=fp.movable
	return item

static func vertices(item: Dictionary) -> Array:
	if item.kind=="poly": return item.points.map(point)
	var result := [point(item.position)]
	if item.has("end"): result.append(point(item.end))
	return result

static func path(kind: String, pts: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	if pts.is_empty(): return result
	var a := Vector2(pts[0])/UNIT
	if pts.size()==2 and kind in ["rect","circle"]:
		var b := Vector2(pts[1])/UNIT
		if kind=="rect": return PackedVector2Array([a,Vector2(b.x,a.y),b,Vector2(a.x,b.y)])
		var radius := a.distance_to(b)
		for i in 64: result.append(a+Vector2.from_angle(TAU*i/64)*radius)
	else:
		for p in pts: result.append(Vector2(p)/UNIT)
	return result

func pixels(item: Dictionary, pts: Array) -> PackedVector2Array:
	var shape := path(item.kind,pts)
	for i in shape.size(): shape[i]=view.screen(shape[i])
	if item.kind=="dimension" and shape.size()==2:
		var delta: Vector2 = (shape[1]-shape[0]).normalized().rotated(PI/2)*float(item.offset)*view.factor()/UNIT
		return PackedVector2Array([shape[0],shape[0]+delta,shape[1]+delta,shape[1]])
	return shape

func shown(item: Dictionary) -> bool:
	if not view.layers[item.layer]: return false
	return item.kind!="reference" or (view.layers.References and view.visible_part(view.by_id[item.id]))

func paint_text(canvas: CanvasItem, item: Dictionary, at: Vector2, ink: Color) -> void:
	var font: Font=view.get_theme_default_font()
	var size := clampi(roundi(float(item.height)*view.factor()*1.3/UNIT),10,512)
	var scale := Vector2(-1,1) if item.layer=="B.SilkS" else Vector2.ONE
	canvas.draw_set_transform(at,-deg_to_rad(float(item.angle)),scale)
	var span := font.get_string_size(item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size)
	var pos := Vector2(-span.x/2,(font.get_ascent(size)-font.get_descent(size))/2)
	if ink==ACCENT:
		canvas.draw_rect(Rect2(-span/2,span).grow(3),Color(ACCENT,0.7),false,1)
	canvas.draw_string_outline(font,pos,item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,2,Color("18362e"))
	canvas.draw_string(font,pos,item.text,HORIZONTAL_ALIGNMENT_LEFT,-1,size,ink)
	canvas.draw_set_transform(Vector2.ZERO)

func paint(item: Dictionary, pts: Array, ink: Color) -> void:
	var shape := pixels(item,pts)
	if shape.is_empty(): return
	if item.has("text"):
		paint_text(view,item,shape[0],ink)
	elif shape.size()>1:
		if item.get("filled",false) and shape.size()>=3 and not Geometry2D.triangulate_polygon(shape).is_empty():
			view.draw_colored_polygon(shape,ink)
		if item.kind not in ["line","dimension"]: shape.append(shape[0])
		if item.kind=="dimension" and shape.size()==4:
			var axis := (shape[2]-shape[1]).normalized()
			for i in [1,2]:
				var v := axis*(8 if i==1 else -8)
				for angle in [-0.4,0.4]:
					view.draw_line(shape[i],shape[i]+v.rotated(angle),ink,1.5,true)
			var label := "%.3f mm" % (Vector2(pts[0]).distance_to(Vector2(pts[1]))/UNIT)
			var center := (shape[1]+shape[2])*0.5
			var font: Font=view.get_theme_default_font()
			var pos := center-Vector2(font.get_string_size(label,0,-1,14).x*0.5,5)
			view.draw_string_outline(font,pos,label,0,-1,14,4,Color("17212f"))
			view.draw_string(font,pos,label,0,-1,14,ink)
		view.draw_polyline(shape,ink,maxf(1,float(item.width)*view.factor()/UNIT),true)
