extends "res://../tests/shared.gd"

# Run with a real rendering driver (Xvfb + Mesa also works). Headless Godot
# cannot detect missing copper pixels at a segment joint.
func run() -> void:
	board=OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else ""
	if DisplayServer.get_name()=="headless" or not board.ends_with("-render-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	editor=load("res://main.tscn").instantiate()
	editor.docks.settings_path="user://render-test.cfg"
	editor.docks.preferences.clear()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var v=editor.view
	var portraits=editor.portraits
	for i in 40:
		await process_frame
		if not portraits.busy and portraits.images.size()>=2: break
	var fps: Array=v.board.footprints
	var chip: int=portraits.key(fps[0])
	check(portraits.images.get(chip)!=null and portraits.images[chip].get_width()>100,"rendered IC thumbnail")
	check(portraits.key(fps[5])!=portraits.key(fps[6]) and portraits.key(fps[6])==portraits.key(fps[7]),"header geometry reuse")
	editor.maximize_view()
	editor.guides.toggle.button_pressed=false
	v.colors["F.Cu"]=Color.RED
	for i in 3: await process_frame
	var batch=v.batches["F.Cu"]
	v.frame_rect(Rect2(25,5,10,9))
	await RenderingServer.frame_post_draw
	check(v.batches["F.Cu"]==batch,"camera changes reuse copper")
	# Exercise the dense-board path on this small fixture with known pixels.
	var direct := root.get_texture().get_image()
	v.dense=true
	v.queue_redraw()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var probe := Vector2i(v.global_position+v.screen(Vector2(31.6,12.7)))
	check(image.get_pixelv(probe).is_equal_approx(direct.get_pixelv(probe)),"cached copper matches direct drawing")
	for i in 3:
		v.hover_at(v.screen(Vector2(31.6+i,12.7)))
		await RenderingServer.frame_post_draw
		var mode := RenderingServer.viewport_get_update_mode(v.base_image.get_viewport_rid())
		check(mode==RenderingServer.VIEWPORT_UPDATE_DISABLED,"hover retains raster")
	v.clear_hover()
	# Orbit has two bends on its first 0.22 mm track and a 0.65/0.30 mm via.
	var radius: float=v.factor()*0.11-1.5
	check(radius>4,"sufficient magnification")
	for p in [Vector2(31.6,12.7),Vector2(27.64,8.74)]:
		var center: Vector2=v.global_position+v.screen(p)
		var holes := 0
		for x in range(floori(center.x-radius),ceili(center.x+radius)):
			for y in range(floori(center.y-radius),ceili(center.y+radius)):
				if center.distance_to(Vector2(x+0.5,y+0.5))<radius and image.get_pixel(x,y).r<0.85:
					holes+=1
		check(holes==0,"copper missing at "+str(p))
	var via: Vector2=v.global_position+v.screen(Vector2(27.64,6.24))
	for offset in [0.10,0.22,0.38]:
		var pixel := image.get_pixelv(Vector2i(via+Vector2.RIGHT*offset*v.factor()))
		check((pixel.r>0.7)==(offset==0.22),"via drill and annulus")
	# The corner must react to visibility, color and net changes without a revision.
	var joint := Vector2(31.6,12.7)
	var initial: Vector2=v.pan
	var cached: Vector2=v.raster_origin
	v.pan+=Vector2(-28,-24)
	check((await sample(joint)).r>0.9 and v.raster_origin==cached,"pan reuses translated copper")
	var window := root.size
	root.size-=Vector2i(64,40)
	for i in 3: await process_frame
	check((await sample(joint)).r>0.9 and v.raster_origin==cached,"resize retains copper")
	v.pan+=Vector2(-200,0)
	check((await sample(joint)).r>0.9 and v.raster_origin!=cached,"refill outside cache")
	v.pan=initial
	root.size=window
	for i in 3: await process_frame
	v.layers["F.Cu"]=false
	check((await sample(joint)).r<0.5,"hidden layer")
	v.layers["F.Cu"]=true
	v.colors["F.Cu"]=Color.BLUE
	check((await sample(joint)).b>0.9,"cached layer color")
	v.active_net="1"
	v.filter_net=true
	check((await sample(joint)).b<0.5,"net filter")
	v.active_net=""
	v.filter_net=false
	# Drag U1 away from an unconnected edge of its first pad, then cancel.
	v.layers["Net labels"]=false
	v.layers.Tracks=false
	v.frame_rect(Rect2(28,12,8,8))
	var pad := Vector2(30.2,15.6)
	check((await sample(pad)).b>0.9,"stationary pad")
	v.dragging=v.selected
	v.candidate=v.mm(v.by_id[v.selected].position)+Vector2(2,0)
	check((await sample(pad)).b<0.5,"no ghost pad")
	var stationary=v.batches.Pads
	v.candidate.x+=0.5
	check((await sample(pad+Vector2(2.5,0))).b>0.9 and stationary==v.batches.Pads,"moving pad reuses static batch")
	v.cancel()
	check((await sample(pad)).b>0.9,"cancel restores pad")
	if not failed: print("Copper rendering: PASS")
	quit(int(failed))

func sample(point: Vector2) -> Color:
	var v=editor.view
	v.queue_redraw()
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().get_pixelv(Vector2i(v.global_position+v.screen(point)))
