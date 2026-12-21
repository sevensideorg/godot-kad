extends Node

const Studio = preload("res://studio.gd")
const Assembly = preload("res://board_assembly.gd")
const Outline = preload("res://board_outline.gd")
const Batch = preload("res://mesh_batch.gd")
const Cube = preload("res://view_cube.gd")
const ISO := Cube.ISO
const FOV := 35.0
const TITLE := "3D Preview"
var editor
var page: VBoxContainer
var assembly: Assembly
var amount: Label
var info: Label
var warning: Label
var meshes := {}
var checked := -1
var viewport := SubViewport.new()
var stage := Node3D.new()
var camera := Camera3D.new()
var overlay := Control.new()
var cube := Cube.new()
var last_height := 0.0
var flags := {}
var lift := HSlider.new()
var angles := ISO
var target := Vector3.ZERO
var drag := 0
var needs_fit := true
var auto_fit := true
var cached := []
var rebuild_count := 0
var radius := 60.0

func setup_view(canvas: Control) -> void:
	canvas.draw.connect(func(): backdrop(canvas))
	canvas.resized.connect(canvas.queue_redraw)
	var container := SubViewportContainer.new()
	container.stretch=true
	container.mouse_filter=Control.MOUSE_FILTER_IGNORE
	canvas.add_child(container)
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	viewport.own_world_3d=true
	viewport.transparent_bg=true
	viewport.msaa_3d=Viewport.MSAA_4X
	container.add_child(viewport)
	viewport.add_child(stage)
	stage.add_child(camera)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.fov=FOV
	camera.current=true
	Studio.illuminate(stage,camera)
	canvas.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.focus_mode=Control.FOCUS_CLICK
	overlay.mouse_default_cursor_shape=Control.CURSOR_DRAG
	overlay.resized.connect(resize)
	overlay.add_child(cube)

func reset_models() -> void:
	checked=-1
	meshes={}
	cached.clear()

func backdrop(canvas: Control) -> void:
	var size := canvas.size
	canvas.draw_rect(Rect2(Vector2.ZERO,size),Color("252a31"))
	var ink := Color("31363d")
	for i in range(0,ceili(size.x),32):
		for j in range(0,ceili(size.y),32):
			canvas.draw_circle(Vector2(i,j),0.95,ink)

func active() -> bool:
	return page!=null and page.is_visible_in_tree()

func refresh() -> void:
	if not active(): return
	var view=editor.view
	if view.board.is_empty(): return
	if checked>=0 and checked!=view.revision: reset_models()
	var layers: Dictionary=view.layers.duplicate()
	layers.erase("Net labels")
	var signature := [view.revision,layers,view.colors.duplicate(),view.filter_net,view.active_net,flags.Mask.button_pressed]
	if cached!=signature:
		cached=signature
		if assembly!=null:
			stage.remove_child(assembly.main)
			assembly.main.queue_free()
		assembly=Assembly.new()
		stage.add_child(assembly.main)
		assembly.build(view,meshes,flags.Mask.button_pressed)
		rebuild_count+=1
		radius=maxf(15,assembly.bounds.size.length()+assembly.thickness)
		var detailed: int=view.board.footprints.reduce(func(n,fp): return n+int(fp.has("mesh") or meshes.has(fp.id)),0)
		var title := "%d loaded models" % detailed if detailed else "Simplified parts"
		info.text="  %s   ·   %.2f × %.2f × %.2f mm   ·   rev %d" % [title,assembly.bounds.size.x,assembly.bounds.size.y,assembly.thickness,view.revision]
		var notes: Array=view.board.get("assetWarnings",[]).duplicate()
		if assembly.fallback: notes.append("Estimated outline")
		if view.board.preview3D.thickness==null: notes.append("Default thickness")
		if view.copper_layers.size()>2: notes.append("%d layers   ·   Hide Core to see inner copper" % view.copper_layers.size())
		if assembly.approximation: notes.append("Approx. pads / vias")
		if view.board.footprints.any(func(fp): return not fp.get("geometryIssues",[]).is_empty()): notes.append("Incomplete footprint geometry")
		if view.board.zoneFillRequired: notes.append("Refill zones")
		elif view.board.zones>0 and not view.board.zonesEnabled: notes.append("Complex zones omitted")
		warning.text="  ·  ".join(notes)+"   " if not notes.is_empty() else ""
		warning.tooltip_text=warning.text
		warning.visible=not notes.is_empty()
		info.tooltip_text="Check 3D loads assigned local STEP models. Other parts are simplified. Red solids indicate collisions."
		configure()
	if needs_fit: fit()
	else: overlay.queue_redraw()

func configure() -> void:
	amount.text="%.1f mm" % lift.value
	if assembly==null: return
	if assembly.core_mesh!=null: assembly.core_mesh.visible=flags.Core.button_pressed
	assembly.configure(flags.Parts.button_pressed,flags.Copper.button_pressed,flags.Refs.button_pressed,lift.value)
	lift.editable=assembly.top.group.visible
	render()

func resize() -> void:
	if not active(): return
	if overlay.size.y<2: return
	if auto_fit: fit.call_deferred()
	elif last_height>0:
		camera.size*=overlay.size.y/last_height
		update_camera()
	last_height=overlay.size.y

func render() -> void:
	if not active(): return
	viewport.render_target_update_mode=SubViewport.UPDATE_ONCE
	overlay.queue_redraw()
	# Camera transforms and Label3D uploads may arrive after this frame.
	if not drag and not RenderingServer.frame_post_draw.is_connected(settle):
		RenderingServer.frame_post_draw.connect(settle,CONNECT_ONE_SHOT)

func settle() -> void:
	if active() and not drag: viewport.render_target_update_mode=SubViewport.UPDATE_ONCE

func preset(value: Vector2) -> void:
	angles=value
	fit()

func axes() -> Basis:
	return Basis(Vector3.UP,deg_to_rad(angles.x))*Basis(Vector3.RIGHT,-deg_to_rad(angles.y))

func slope() -> float:
	return tan(deg_to_rad(FOV)*0.5) if camera.projection==Camera3D.PROJECTION_PERSPECTIVE else 0.0

func update_camera() -> void:
	var basis := axes()
	# camera.size always denotes the visible height at the target plane.
	var distance := radius*2.0
	if slope()>0:
		# Shorten the field of view for macro inspection before the camera
		# passes through a package or the board surface.
		distance=maxf(camera.size/(2*slope()),12.0+lift.value)
		camera.fov=rad_to_deg(2*atan(camera.size/(2*distance)))
	camera.transform=Transform3D(basis,target+basis.z*distance)
	camera.far=distance+radius*3.0
	cube.orientation=basis
	cube.queue_redraw()
	render()

static func extents(points: PackedVector3Array, transform: Basis) -> AABB:
	var box := AABB(transform*points[0],Vector3.ZERO)
	for p in points: box=box.expand(transform*p)
	return box

func frame(points: PackedVector3Array) -> void:
	if points.is_empty() or overlay.size.x<2 or overlay.size.y<2: return
	var basis := axes()
	var box := extents(points,basis.transposed())
	target=basis*box.get_center()
	var aspect := overlay.size.y/overlay.size.x
	camera.size=maxf(4.0,maxf(box.size.x*aspect,box.size.y)*1.115+box.size.z*slope())
	last_height=overlay.size.y
	needs_fit=false
	update_camera()

func fit() -> void:
	if assembly==null or not active(): return
	auto_fit=true
	var points := PackedVector3Array()
	for loop in assembly.contours:
		for pt in loop:
			for s in [-1,1]:
				points.append(Batch.v(pt,s*assembly.thickness*0.5))
	if flags.Parts.button_pressed:
		for part in assembly.packages.values():
			points.append_array(corners(part))
	frame(points)

func selected_corners() -> PackedVector3Array:
	var points := PackedVector3Array()
	for id in editor.view.selection:
		if assembly.packages.has(id): points.append_array(corners(assembly.packages[id]))
	return points

func focus_selection() -> void:
	if assembly==null: return
	var points := selected_corners()
	if points.is_empty() or not flags.Parts.button_pressed: fit()
	else:
		auto_fit=false
		frame(points)

func pose(part: Dictionary) -> Transform3D:
	var t: Transform3D=part.pose
	t.origin.y+=part.side*lift.value
	return t

func corners(part: Dictionary) -> PackedVector3Array:
	var points := PackedVector3Array()
	var t := pose(part)
	for i in 8: points.append(t*part.box.get_endpoint(i))
	return points
