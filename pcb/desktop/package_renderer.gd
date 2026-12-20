extends SubViewport

# One offscreen camera shared by recycled library cards and the inspector.
const Parts = preload("res://preview_parts.gd")
const Studio = preload("res://studio.gd")
const View = preload("res://board_view.gd")
const LIMIT := 64

var camera := Camera3D.new()
var stage := Node3D.new()
var images := {}
var waiting := {}
var busy := false

func _ready() -> void:
	own_world_3d=true
	transparent_bg=true
	size=Vector2i(384,288)
	msaa_3d=Viewport.MSAA_4X
	render_target_update_mode=UPDATE_DISABLED
	add_child(stage)
	stage.add_child(camera)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	Studio.illuminate(stage,camera,false)

static func key(fp: Dictionary) -> int:
	var shape := [fp.package,fp.ref.rstrip("0123456789"),fp.value]
	for pad in fp.pads:
		shape.append([pad.local,pad.size,pad.kind,float(pad.angle)-float(fp.angle)])
	return hash(shape)

func request(card: Control, id: int) -> Texture2D:
	if images.has(id):
		waiting.erase(card)
		return images[id]
	if DisplayServer.get_name()=="headless": return null
	waiting[card]=id
	if not busy:
		busy=true
		render_next.call_deferred()
	return null

func render_next() -> void:
	while not waiting.is_empty():
		var card=waiting.keys()[0]
		var id: int=waiting[card]
		waiting.erase(card)
		if not is_instance_valid(card) or not card.is_visible_in_tree(): continue
		if card.part.is_empty() or key(card.part)!=id: continue
		if not images.has(id):
			var texture := await portrait(card.part)
			if images.size()>=LIMIT: images.erase(images.keys()[0])
			images[id]=texture
		if is_instance_valid(card): card.queue_redraw()
	busy=false

func portrait(fp: Dictionary) -> Texture2D:
	var parts := Parts.new()
	var model := parts.add(fp,View.mm(fp.position),1.6)
	parts.legends.free()
	if parts.solid.vertices.is_empty() and parts.metal.vertices.is_empty():
		parts.group.free()
		return null
	parts.finish()
	stage.add_child(parts.group)
	parts.group.transform=model.pose.affine_inverse()
	frame(model.box)
	render_target_update_mode=UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var image := get_texture().get_image()
	parts.group.free()
	var rect := image.get_used_rect()
	if not rect.has_area(): return null
	image=image.get_region(rect)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func frame(box: AABB) -> void:
	var axes := Basis(Vector3.UP,-0.72)*Basis(Vector3.RIGHT,-0.55)
	var bounds := Transform3D(axes.transposed(),Vector3.ZERO)*box
	camera.size=maxf(0.1,maxf(bounds.size.y,bounds.size.x*size.y/size.x)*1.12)
	camera.transform=Transform3D(axes,box.get_center()+axes.z*(bounds.size.z+10))
