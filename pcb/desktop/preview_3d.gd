extends Node

const Assembly = preload("res://board_assembly.gd")
const Outline = preload("res://board_outline.gd")
const Batch = preload("res://mesh_batch.gd")
const ISO := Vector2(-22,53)
const TITLE := "3D Preview"

var editor
var worker := preload("res://review_worker.gd").new()
var file := FileDialog.new()
var meshes := {}
var checked := -1
var results := AcceptDialog.new()
var details := RichTextLabel.new()
var target_id := ""
var model_revision := -1
var checks: Button
var page: VBoxContainer
var viewport := SubViewport.new()
var stage := Node3D.new()
var camera := Camera3D.new()
var overlay := Control.new()
var assembly: Assembly
var flags := {}
var lift := HSlider.new()
var amount: Label
var info: Label
var warning: Label
var angles := ISO
var target := Vector3.ZERO
var drag := 0
var start := Vector2.ZERO
var moved := false
var needs_fit := true
var auto_fit := true
var cached := []
var rebuild_count := 0
var radius := 60.0

func setup(app, tabs: TabContainer) -> void:
	editor=app
	page=app.docks.page(tabs,TITLE,app.icon("BoxMesh"))
	var bar := HFlowContainer.new()
	app.add(page,bar)
	for option in [["Iso",ISO],["Front",Vector2(0,90)],["Back",Vector2(180,-90)]]:
		app.button(bar,option[0],"",preset.bind(option[1]))
	app.button(bar,"Fit","EditPivot",fit,"Frame the whole board   F")
	app.button(bar,"Focus","Search",focus_selection,"Frame selected components")
	app.add(bar,VSeparator.new())
	add_child(worker)
	worker.ready_data.connect(show_checks)
	worker.rejected.connect(check_failed)
	add_child(file)
	file.access=FileDialog.ACCESS_FILESYSTEM
	file.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	file.filters=PackedStringArray(["*.step,*.stp ; STEP model"])
	file.file_selected.connect(assign)
	add_child(results)
	results.title="STEP   /   Interference"
	results.add_child(details)
	details.selection_enabled=true
	app.button(bar,"STEP…","",choose_model.bind(false),"Assign a STEP model to the selected component")
	app.button(bar,"Clear STEP","",choose_model.bind(true),"Remove the selected component’s model assignment")
	app.button(bar,"Check 3D","",check_models,"Load local STEP solids and check part-to-part interference")
	checks=app.button(bar,"Report","",show_report)
	checks.hide()
	for key in ["Parts","Copper","Refs","Core"]:
		var b := CheckBox.new()
		b.text=key
		b.button_pressed=true
		b.focus_mode=Control.FOCUS_NONE
		b.toggled.connect(func(_value): configure())
		app.add(bar,b)
		flags[key]=b
	app.add(bar,VSeparator.new())
	app.label(bar,"  Lift ")
	lift.custom_minimum_size.x=78
	lift.max_value=12
	lift.step=0.5
	lift.tooltip_text="Separate packages from the board for inspection"
	lift.value_changed.connect(func(_value): configure())
	app.add(bar,lift)
	amount=app.label(bar,"0.0 mm")
	var canvas := Control.new()
	canvas.clip_contents=true
	app.add(page,canvas,true,true)
	canvas.draw.connect(func(): backdrop(canvas))
	canvas.resized.connect(canvas.queue_redraw)
	var container := SubViewportContainer.new()
	container.stretch=true
	container.mouse_filter=Control.MOUSE_FILTER_IGNORE
	app.add(canvas,container)
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	viewport.own_world_3d=true
	viewport.transparent_bg=true
	viewport.msaa_3d=Viewport.MSAA_4X
	container.add_child(viewport)
	viewport.add_child(stage)
	stage.add_child(camera)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.current=true
	var env := Environment.new()
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("e7f0ff")
	env.ambient_light_energy=0.32
	camera.environment=env
	light(Vector3(-0.55,1.0,0.45),Color("fff6e7"),0.61,true)
	light(Vector3(0.65,-1.0,0.3),Color("e1ecff"),0.57,false)
	light(Vector3(0.9,0.45,-1.0),Color("d9ebff"),0.3,false)
	app.add(canvas,overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.focus_mode=Control.FOCUS_CLICK
	overlay.mouse_default_cursor_shape=Control.CURSOR_DRAG
	overlay.gui_input.connect(pointer)
	overlay.draw.connect(draw_overlay)
	overlay.resized.connect(resize)
	var foot := HBoxContainer.new()
	app.add(page,foot)
	info=app.label(foot,"  Simplified parts",true)
	info.add_theme_color_override("font_color",Color("91c5fc"))
	warning=app.label(foot,"",true)
	warning.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	warning.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	warning.add_theme_color_override("font_color",Color("f6bf76"))
	page.visibility_changed.connect(visibility)

func light(direction: Vector3, color: Color, energy: float, shadows: bool) -> void:
	var lamp := DirectionalLight3D.new()
	stage.add_child(lamp)
	lamp.look_at(-direction,Vector3.UP)
	lamp.light_color=color
	lamp.light_energy=energy
	lamp.shadow_enabled=shadows
	lamp.shadow_bias=0.12
	lamp.shadow_normal_bias=0.28
	lamp.shadow_opacity=0.65
	lamp.directional_shadow_max_distance=600
	lamp.directional_shadow_mode=DirectionalLight3D.SHADOW_ORTHOGONAL

func backdrop(canvas: Control) -> void:
	var size := canvas.size
	canvas.draw_rect(Rect2(Vector2.ZERO,size),Color("252a31"))
	var ink := Color("31363d")
	for i in range(0,ceili(size.x),32):
		for j in range(0,ceili(size.y),32):
			canvas.draw_circle(Vector2(i,j),0.95,ink)

func active() -> bool:
	return page!=null and page.is_visible_in_tree()

func toggle() -> void:
	editor.docks.focus("Scene" if active() else TITLE)

func visibility() -> void:
	drag=0
	if active():
		editor.coords.text=""
		if editor.has_preview(): editor.report("3D shows confirmed edits. Finish or cancel the draft in Scene.")
		refresh.call_deferred()
	else:
		viewport.render_target_update_mode=SubViewport.UPDATE_DISABLED

func choose_model(remove: bool) -> void:
	if editor.view.selection.size()!=1:
		editor.report("Select one unlocked part to edit its STEP assignment.")
		return
	target_id=editor.view.selection.keys()[0]
	model_revision=editor.revision
	if remove:
		assign("")
	else:
		file.current_dir=editor.board_path.get_base_dir()
		file.popup_centered_ratio(0.7)

func assign(path: String) -> void:
	var root: String=editor.board_path.get_base_dir()+"/"
	if path.begins_with(root): path=path.trim_prefix(root)
	editor.submit_batch([{"op":"setModel","id":target_id,"path":path}],model_revision)

func check_models() -> void:
	if editor.revision<0: return
	reset_models()
	refresh()
	editor.report("Reading STEP solids and checking intersections…")
	worker.run(editor,"models")

func check_failed(reason: String) -> void:
	details.text=reason
	show_report()

func show_report() -> void:
	details.scroll_to_line(0)
	results.popup_centered_clamped(Vector2i(580,340),0.8)

func show_checks(data: Dictionary) -> void:
	checked=editor.revision
	meshes=data.meshes
	var lines := PackedStringArray()
	lines.append("STEP parts %d   ·   Collisions %d   ·   Issues %d" % [meshes.size(),data.collisions.size(),data.issues.size()])
	lines.append("Part pairs only. DNP and simplified bodies excluded.\n")
	for pair in data.collisions:
		lines.append("%s    %.5f mm³" % ["  ×  ".join(pair.refs),pair.volume])
	lines.append_array(PackedStringArray(data.issues))
	details.text="\n".join(lines)
	checks.show()
	cached.clear()
	refresh()
	editor.report(lines[0])
	show_report()

func reset_models() -> void:
	worker.close()
	checked=-1
	checks.hide()
	results.hide()
	details.clear()
	meshes={}
	cached.clear()

func clear() -> void:
	reset_models()
	cached=[]
	if assembly!=null:
		assembly.main.queue_free()
		assembly=null
	needs_fit=true
	auto_fit=true
	angles=ISO
	target=Vector3.ZERO
	drag=0
	lift.value=0
	info.text="  Simplified parts"
	warning.text=""
	warning.hide()
	render()

func refresh() -> void:
	if not active(): return
	var view=editor.view
	if view.board.is_empty(): return
	if checked>=0 and checked!=view.revision: reset_models()
	var signature := [view.revision,view.layers.duplicate(),view.colors.duplicate(),view.filter_net,view.active_net]
	if cached!=signature:
		cached=signature
		if assembly!=null:
			stage.remove_child(assembly.main)
			assembly.main.queue_free()
		assembly=Assembly.new()
		stage.add_child(assembly.main)
		assembly.build(view,meshes)
		rebuild_count+=1
		radius=maxf(15,assembly.bounds.size.length()+assembly.thickness)
		info.text="  Simplified parts   ·   %.2f × %.2f × %.2f mm   ·   rev %d" % [assembly.bounds.size.x,assembly.bounds.size.y,assembly.thickness,view.revision]
		if checked>=0: info.text=info.text.replace("Simplified parts","%d STEP parts" % meshes.size())
		var notes := []
		if assembly.fallback: notes.append("Estimated outline")
		if view.board.preview3D.thickness==null: notes.append("Default thickness")
		if view.copper_layers.size()>2: notes.append("%d layers   ·   Hide Core to see inner copper" % view.copper_layers.size())
		if assembly.approximation: notes.append("Approx. pads / vias")
		if view.board.zoneFillRequired: notes.append("Refill zones")
		elif view.board.zones>0 and not view.board.zonesEnabled: notes.append("Complex zones omitted")
		warning.text="  ·  ".join(notes)+"   " if not notes.is_empty() else ""
		warning.tooltip_text=warning.text
		warning.visible=not notes.is_empty()
		info.tooltip_text="Check 3D loads assigned local STEP models. Other parts are simplified. Red solids indicate collisions."
		configure()
	if needs_fit: fit()
	render()

func configure() -> void:
	amount.text="%.1f mm" % lift.value
	if assembly==null: return
	if assembly.core_mesh!=null: assembly.core_mesh.visible=flags.Core.button_pressed
	assembly.configure(flags.Parts.button_pressed,flags.Copper.button_pressed,flags.Refs.button_pressed,lift.value)
	lift.editable=assembly.top.group.visible
	render()

func resize() -> void:
	if not active(): return
	if auto_fit: fit.call_deferred()
	else: render()

func render() -> void:
	if not active(): return
	viewport.render_target_update_mode=SubViewport.UPDATE_ONCE
	overlay.queue_redraw()
	# Camera transforms and Label3D uploads may arrive after this frame.
	if not RenderingServer.frame_post_draw.is_connected(settle):
		RenderingServer.frame_post_draw.connect(settle,CONNECT_ONE_SHOT)

func settle() -> void:
	if active(): viewport.render_target_update_mode=SubViewport.UPDATE_ONCE

func preset(value: Vector2) -> void:
	angles=value
	fit()

func axes() -> Basis:
	return Basis(Vector3.UP,deg_to_rad(angles.x))*Basis(Vector3.RIGHT,-deg_to_rad(angles.y))

func update_camera() -> void:
	var basis := axes()
	camera.transform=Transform3D(basis,target+basis.z*radius*2.0)
	camera.far=radius*5.0
	render()

func frame(points: PackedVector3Array) -> void:
	if points.is_empty() or overlay.size.x<2 or overlay.size.y<2: return
	var basis := axes()
	var inverse := basis.inverse()
	var box := AABB(inverse*points[0],Vector3.ZERO)
	for p in points: box=box.expand(inverse*p)
	target=basis*box.get_center()
	var aspect := overlay.size.y/overlay.size.x
	camera.size=maxf(4.0,maxf(box.size.x*aspect,box.size.y)*1.115)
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

func focus_selection() -> void:
	if assembly==null: return
	var points := PackedVector3Array()
	for id in editor.view.selection:
		if assembly.packages.has(id): points.append_array(corners(assembly.packages[id]))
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

func pick(screen: Vector2) -> String:
	if assembly==null or not flags.Parts.button_pressed: return ""
	var origin := camera.project_ray_origin(screen)
	var ray := camera.project_ray_normal(screen)
	var best := INF
	var id := ""
	# Reject objects occluded by the substrate, including reverse-side parts.
	if absf(ray.y)>0.0001:
		var depth := (-signf(ray.y)*assembly.thickness/2-origin.y)/ray.y
		var p := origin+ray*depth
		if Outline.contains(Vector2(p.x,p.z),assembly.contours): best=depth+0.001
	for key in assembly.packages:
		var part: Dictionary=assembly.packages[key]
		var inverse := pose(part).affine_inverse()
		var hit=part.box.intersects_ray(inverse*origin,inverse.basis*ray)
		if hit==null: continue
		var dist := (inverse*origin).distance_to(hit)
		if dist<best:
			id=key
			best=dist
	return id

func pointer(event: InputEvent) -> void:
	if assembly==null: return
	if event is InputEventMouseButton:
		if event.pressed:
			overlay.grab_focus()
			if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
				auto_fit=false
				var before := camera.project_position(event.position,radius*2.0)
				camera.size=clampf(camera.size*(0.84 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.0/0.84),0.35,radius*5)
				target+=before-camera.project_position(event.position,radius*2.0)
				update_camera()
			else:
				start=event.position
				drag=event.button_index
				moved=false
		elif event.button_index==drag:
			if drag==MOUSE_BUTTON_LEFT and not moved:
				select_at(event.position,event.shift_pressed or event.ctrl_pressed)
			drag=0
	elif event is InputEventMouseMotion and drag!=0:
		if not moved and start.distance_to(event.position)<3: return
		moved=true
		auto_fit=false
		if drag==MOUSE_BUTTON_LEFT and not event.shift_pressed:
			angles.x=wrapf(angles.x-event.relative.x*0.42,-180,180)
			angles.y=clampf(angles.y+event.relative.y*0.42,-90,90)
		else:
			target+=camera.basis*Vector3(-event.relative.x,event.relative.y,0)*(camera.size/maxf(1,overlay.size.y))
		update_camera()

func select_at(pos: Vector2, additive: bool) -> void:
	if editor.has_preview():
		editor.report("Finish or cancel the 2D preview before selecting in 3D.")
		return
	var id := pick(pos)
	var ids: Array=editor.view.selection.keys() if additive else []
	if id!="":
		if id in ids: ids.erase(id)
		else: ids.append(id)
	editor.set_selection(ids)
	editor.docks.focus("Inspector")

func draw_overlay() -> void:
	if assembly==null: return
	var font := overlay.get_theme_default_font()
	var size := overlay.size
	var ink := Color("bbc6d2")
	overlay.draw_string(font,Vector2(14,size.y-12),"Drag  Orbit     Right drag  Pan     Wheel  Zoom     Click  Select",HORIZONTAL_ALIGNMENT_LEFT,-1,12,ink)
	var compass := Vector2(size.x-48,48)
	var inverse := camera.basis.inverse()
	for axis in [[Vector3.RIGHT,"X","f07b73"],[Vector3.BACK,"Y","85da9d"],[Vector3.UP,"Z","68b4fa"]]:
		var d: Vector3=inverse*axis[0]
		var dir := Vector2(d.x,-d.y)
		if dir.length()<0.1: continue
		var pos := compass+dir*27
		overlay.draw_line(compass,pos,Color(axis[2]),2,true)
		overlay.draw_circle(pos,8,Color(axis[2]))
		overlay.draw_string(font,pos+Vector2(-4,4),axis[1],HORIZONTAL_ALIGNMENT_LEFT,-1,11,Color("19202a"))
	overlay.draw_circle(compass,3,Color("eeeeee"))
	if not flags.Parts.button_pressed: return
	for id in editor.view.selection:
		if not assembly.packages.has(id): continue
		var part: Dictionary=assembly.packages[id]
		if camera.basis.z.y*part.side<0: continue
		var pixels := PackedVector2Array()
		for pt in corners(part): pixels.append(camera.unproject_position(pt))
		var color := Color("ffa74e") if id==editor.view.selected else Color("71bcff")
		overlay.draw_polyline(Geometry2D.convex_hull(pixels),color,1.8,true)
