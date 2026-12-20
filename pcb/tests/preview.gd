extends "res://../tests/shared.gd"

const Outline = preload("res://board_outline.gd")
const Batch = preload("res://mesh_batch.gd")

func outlines() -> void:
	var a := ["0","0"]
	var b := ["0","2000000"]
	var edges := [{"kind":"gr_line","points":[a,b]},
		{"kind":"gr_arc","points":[a,["1000000","1000000"],b]},
		{"kind":"gr_circle","points":[["500000","1000000"],["700000","1000000"]]}]
	var loops := Outline.loops({"edges":edges,"incomplete":false},Vector2.ZERO)
	check(loops.size()==2 and Outline.contains(Vector2(0.82,1),loops),"reverse edge + semicircle")
	check(not Outline.contains(Vector2(0.5,1),loops),"internal cutout")
	check(Outline.loops({"edges":[edges[0]],"incomplete":false},Vector2.ZERO).is_empty(),"open contour")
	var mesh := Batch.new()
	mesh.sheet(loops,0,Color.WHITE)
	var area := 0.0
	for i in range(0,mesh.vertices.size(),3):
		var p := mesh.vertices[i]
		var q := mesh.vertices[i+1]
		var r := mesh.vertices[i+2]
		area+=(q-p).cross(r-p).length()*0.5
		check(not Geometry2D.point_is_inside_triangle(Vector2(0.5,1),Vector2(p.x,p.z),Vector2(q.x,q.z),Vector2(r.x,r.z)),"hole filled")
	check(absf(area-PI*(0.5-0.04))<0.04,"triangulated area")

func run() -> void:
	outlines()
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("preview-test.kicad_pcb") or FileAccess.file_exists(board):
		push_error("Pass a new path ending in preview-test.kicad_pcb")
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	var original := FileAccess.get_file_as_bytes(board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var preview=editor.spatial
	var id: String=editor.current.id
	var event := InputEventKey.new()
	event.keycode=KEY_F6
	event.pressed=true
	check(preview.assembly==null,"lazy preview")
	editor._unhandled_key_input(event)
	await process_frame
	await process_frame
	check(preview.active() and preview.rebuild_count==1,"F6 creates mesh")
	var model=preview.assembly
	check(model.packages.size()==15 and model.holes.size()==70,"packages and through holes")
	check(not model.fallback and model.bounds.size==Vector2(72,40) and model.thickness==1.6,"dimensions")
	# Use the same face hit test as a click on the projected cube.
	preview.preset(preview.Cube.ISO)
	var face := InputEventMouseButton.new()
	face.button_index=MOUSE_BUTTON_LEFT
	face.pressed=true
	face.position=preview.cube.project(Vector3.UP)
	preview.cube._gui_input(face)
	check(preview.angles==Vector2(0,90),"cube top view")
	var center: Vector2=preview.overlay.size/2
	check(preview.pick(center)==id,"front selection")
	editor.set_selection([])
	preview.select_at(center,false)
	check(editor.view.selected==id and editor.current.ref=="U1","selection sync")
	var second=model.packages[editor.view.board.footprints[1].id]
	preview.select_at(preview.camera.unproject_position(second.pose.origin),true)
	check(editor.view.selection.size()==2,"additive picking")
	editor.set_selection([id])
	var old_size: float=preview.camera.size
	preview.focus_selection()
	check(preview.camera.size<old_size,"focus zoom")
	preview.fit()
	var mouse := InputEventMouseButton.new()
	mouse.position=center+Vector2(28,10)
	mouse.pressed=true
	mouse.button_index=MOUSE_BUTTON_WHEEL_UP
	var before: Vector3=preview.camera.project_position(mouse.position,preview.radius*2)
	preview.pointer(mouse)
	check(preview.camera.size<old_size and before.is_equal_approx(preview.camera.project_position(mouse.position,preview.radius*2)),"zoom at pointer")
	preview.toggle_projection()
	check(preview.camera.projection==Camera3D.PROJECTION_PERSPECTIVE and preview.pick(center)==id,"perspective picking")
	var anchor: Vector3=preview.camera.project_position(mouse.position,preview.camera.position.distance_to(preview.target))
	preview.pointer(mouse)
	check(preview.camera.unproject_position(anchor).distance_to(mouse.position)<0.01,"perspective cursor zoom")
	var selected: Vector3=model.packages[id].pose*model.packages[id].box.get_center()
	var projected: Vector2=preview.camera.unproject_position(selected)
	for btn in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
		var last: Vector3=preview.target
		mouse.button_index=btn
		mouse.pressed=true
		preview.pointer(mouse)
		var motion := InputEventMouseMotion.new()
		motion.relative=Vector2(10,-25)
		motion.position=mouse.position+motion.relative
		preview.pointer(motion)
		mouse.pressed=false
		preview.pointer(mouse)
		check(preview.angles.y<90 if btn==MOUSE_BUTTON_LEFT else preview.target!=last,"orbit and pan")
		if btn==MOUSE_BUTTON_LEFT:
			check(preview.camera.unproject_position(selected).distance_to(projected)<0.01,"orbit around selection")
	var saved: Vector3=preview.target
	var ratio: float=preview.camera.size/preview.overlay.size.y
	editor.docks.maximize(editor.docks.groups.Workspace)
	await process_frame
	await process_frame
	check(saved==preview.target and is_equal_approx(ratio,preview.camera.size/preview.overlay.size.y),"preserve zoom and pan on resize")
	editor.docks.maximize(null)
	await process_frame
	await process_frame
	preview.toggle_projection()
	preview.lift.value=5.5
	check(model.top.group.position.y==5.5 and model.bottom.group.position.y==-5.5,"lift both sides")
	preview.flags.Parts.button_pressed=false
	preview.flags.Refs.button_pressed=false
	preview.flags.Copper.button_pressed=false
	check(not model.top.group.visible and not model.copper.visible and not model.top.legends.visible and preview.pick(center)=="","toggles")
	check(preview.rebuild_count==1,"reuse mesh during navigation")
	for flag in preview.flags.values(): flag.button_pressed=true
	preview.lift.value=0
	editor.layer_checks["Net labels"].button_pressed=false
	check(preview.rebuild_count==1,"2D labels do not rebuild the 3D assembly")
	preview.flags.Mask.button_pressed=false
	check(preview.assembly.copper_color("F.Cu","2")==editor.view.colors["F.Cu"],"unmasked layer color")
	preview.flags.Mask.button_pressed=true
	preview.preset(Vector2(180,-90))
	check(preview.pick(center)=="","substrate occludes top")
	editor.submit_batch([{"op":"flip","id":id}],0)
	await wait_for_revision(1)
	check(preview.assembly.packages[id].side==-1 and preview.pick(center)==id,"back side after flip")
	editor.travel("undo")
	await wait_for_revision(2)
	check(preview.assembly.packages[id].side==1 and preview.pick(center)=="","undo restores side")
	editor._unhandled_key_input(event)
	var count: int=preview.rebuild_count
	editor.submit_batch([{"op":"addVia","id":editor.routing.uuid(),"net":"2","position":["12mm","7mm"],"size":"0.7mm","drill":"0.3mm"}],2)
	await wait_for_revision(3)
	check(not preview.active() and preview.rebuild_count==count,"defer while hidden")
	editor._unhandled_key_input(event)
	await process_frame
	check(preview.assembly.holes.size()==71,"unsaved via")
	editor.layer_checks["F.Cu"].button_pressed=false
	check(not preview.assembly.packages.has(id),"layer sync")
	editor.layer_checks["F.Cu"].button_pressed=true
	check(FileAccess.get_file_as_bytes(board)==original,"unchanged board file")
	# Open a different file with the same starting revision and no usable outline.
	var other := board+".other.kicad_pcb"
	var source := original.get_string_from_utf8().replace("(thickness 1.6)","").replace("(gr_rect ", "(gr_line ")
	var file := FileAccess.open(other,FileAccess.WRITE)
	file.store_string(source)
	file.close()
	editor.open_board(other)
	check(preview.assembly==null,"previous board cleared")
	await wait_for_revision(0)
	check(preview.assembly.fallback and preview.assembly.holes.size()==70 and preview.warning.text.contains("Default thickness"),"new board with estimated outline and thickness")
	editor.docks.float_page(preview.page)
	await process_frame
	check(preview.active() and preview.assembly!=null,"detached preview")
	editor.docks.reset()
	if not failed: print("3D preview passed")
	quit(1 if failed else 0)
