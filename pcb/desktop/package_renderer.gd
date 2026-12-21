extends SubViewport

# One offscreen camera shared by recycled library cards and the inspector.
const Parts = preload("res://preview_parts.gd")
const Studio = preload("res://studio.gd")
const View = preload("res://board_view.gd")
const LIMIT := 64

var geometry := preload("res://footprint_geometry.gd").new()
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

func key(fp: Dictionary) -> int:
	var shape := [fp.package,fp.ref.rstrip("0123456789"),fp.value,fp.get("visual",{}).get("asset",""),fp.get("models",[]),fp.has("mesh"),fp.layer,fp.get("visual",{}).get("dimensionsMm",[]),geometry.profiles.get(fp.get("graphicsRef",""),{})]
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

func portrait(fp: Dictionary,angles:=Vector2(-41,31.5),overlay:=false,trim:=true) -> Texture2D:
	var parts := Parts.new()
	var model := parts.add(fp,View.mm(fp.position),1.6,geometry.profiles)
	parts.legends.free()
	if parts.solid.vertices.is_empty() and parts.metal.vertices.is_empty():
		parts.group.free()
		return null
	if overlay: model.box=pad_overlay(fp,parts,model.box)
	parts.finish()
	stage.add_child(parts.group)
	parts.group.transform=model.pose.affine_inverse()
	frame(model.box,angles)
	render_target_update_mode=UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var image := get_texture().get_image()
	parts.group.free()
	var rect := image.get_used_rect()
	if not rect.has_area(): return null
	if trim: image=image.get_region(rect)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func frame(box: AABB,angles: Vector2) -> void:
	var axes := Basis(Vector3.UP,deg_to_rad(angles.x))*Basis(Vector3.RIGHT,-deg_to_rad(angles.y))
	var bounds := Transform3D(axes.transposed(),Vector3.ZERO)*box
	camera.size=maxf(0.1,maxf(bounds.size.y,bounds.size.x*size.y/size.x)*1.12)
	camera.transform=Transform3D(axes,box.get_center()+axes.z*(bounds.size.z+10))


# Draw projected pad outlines above the part for the top inspection view.
func pad_overlay(fp: Dictionary,parts: Parts,box: AABB) -> AABB:
	var top := box.end.y+0.05
	for pad in fp.pads:
		var center := View.mm(pad.local)
		var angle := deg_to_rad(float(fp.angle)-float(pad.angle))
		if fp.layer=="B.Cu": center.y*=-1; angle*=-1
		var span := View.mm(pad.size)
		var loops := []
		if pad.has("geometryRef") and not geometry.profile(pad).is_empty():
			var groups: Array=geometry.polygons(pad.geometryRef)
			if pad.kind=="np_thru_hole":
				groups=[]
				for element in geometry.profile(pad).holes: groups.append([geometry.path(element)])
			for group in groups:
				for contour in group:
					var loop := geometry.mirrored(contour,pad.get("geometryMirrored",false)).duplicate()
					for i in loop.size():
						loop[i]=View.mm(pad.local)+loop[i].rotated(deg_to_rad(float(fp.angle)-float(pad.angle)))
						if fp.layer=="B.Cu": loop[i].y*=-1
					loops.append(loop)
		else: loops.append(Parts.Batch.rounded(center,span,Parts.Batch.pad_radius(pad,span),angle))
		for loop in loops:
			for i in loop.size():
				parts.solid.stroke(loop[i-1],loop[i],0.045,top,Color("24ffe5"))
				box=box.expand(Parts.Batch.v(loop[i],top))
	return box
