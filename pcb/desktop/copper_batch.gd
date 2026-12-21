extends MultiMesh

# Board-space rectangles, capsules and circles share one quad. Keep the
# instance buffer on the renderer across pans, zooms and dock resizes.
var data := PackedFloat32Array()

func _init() -> void:
	transform_format=MultiMesh.TRANSFORM_2D
	use_colors=true
	use_custom_data=true
	mesh=QuadMesh.new()

func shape(center: Vector2, span: Vector2, angle: float, ink: Color, radius := 0.0, minimum := 0.0) -> void:
	var short := minf(span.x,span.y)
	if short<=0: return
	var x := Vector2.from_angle(angle)
	var y := -x.orthogonal()*span.y
	x*=span.x
	# Godot 2D buffer layout: two transform rows, color, instance custom data.
	data.append_array(PackedFloat32Array([
		x.x,y.x,0,center.x, x.y,y.y,0,center.y,
		ink.r,ink.g,ink.b,ink.a, radius/short,minimum,0,1]))

func track(a: Vector2, b: Vector2, width: float, ink: Color) -> void:
	shape((a+b)/2,Vector2(a.distance_to(b)+width,width),(b-a).angle(),ink,width/2,1)

func place(center: Vector2, angle: float, ink: Color, mirror := false) -> void:
	var x := Vector2.from_angle(angle)
	var y := x.orthogonal()*(1.0 if mirror else -1.0)
	data.append_array(PackedFloat32Array([x.x,y.x,0,center.x,x.y,y.y,0,center.y,ink.r,ink.g,ink.b,ink.a,0,0,0,0]))

func upload() -> void:
	instance_count=data.size()/16
	if instance_count: buffer=data
	data=PackedFloat32Array()
