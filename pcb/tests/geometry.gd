extends "res://../tests/copper_render.gd"

const ID := "a1000000-0000-4000-8000-000000000000"

func mesh_contains(mesh: ArrayMesh, point: Vector2) -> bool:
	var vertices: PackedVector2Array=mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for i in range(0,vertices.size(),3):
		if Geometry2D.point_is_inside_triangle(point,vertices[i],vertices[i+1],vertices[i+2]): return true
	return false

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-geometry-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var base := FileAccess.get_file_as_string("res://../tests/fixtures/orbit.kicad_pcb")
	var module := FileAccess.get_file_as_string("res://../tests/fixtures/Geometry.kicad_mod")
	module=module.insert(module.find('(layer "F.Cu")')+14,' (at 12 14 30) (uuid "'+ID+'")')
	var original := base.left(base.rfind(")"))+module+")\n"
	var file := FileAccess.open(board,FileAccess.WRITE)
	file.store_string(original)
	file.close()
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	editor.docks.focus("Scene")
	root.size=Vector2i(1440,900)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	editor.select(ID)
	var v=editor.view
	var fp: Dictionary=v.by_id[ID]
	var custom: Dictionary=fp.pads[0]
	var offset_hole: Dictionary=fp.pads[1]
	check(v.movable and not editor.actions.left.disabled and not editor.actions.flip.disabled,"custom pad rigid placement available")
	var probes := [Vector2(-0.7,0.7),Vector2(0.7,0.7),Vector2(1.6,0.3),Vector2(2.2,0)]
	var expected := [true,false,false,true]
	var mesh: ArrayMesh=v.geometry.mesh(custom.geometryRef)
	for i in probes.size():
		check(v.geometry.contains(custom,probes[i])==expected[i],"pad hit shape "+str(probes[i]))
		check(mesh_contains(mesh,probes[i])==expected[i],"pad mesh shape "+str(probes[i]))
	check(not v.geometry.contains(offset_hole,Vector2.ZERO) and v.geometry.contains(offset_hole,Vector2(0.9,0.6)),"offset drill subtracts copper")
	var center: Vector2=v.mm(fp.position)+v.mm(custom.local).rotated(-deg_to_rad(float(fp.angle)))
	v.hover_at(v.screen(center+Vector2(-0.7,0.7).rotated(-deg_to_rad(float(custom.angle)))))
	check(v.hover_pad.get("id")==custom.id,"custom copper selectable beyond anchor")
	v.clear_hover()
	if DisplayServer.get_name()!="headless":
		editor.maximize_view()
		editor.set_selection([])
		editor.guides.toggle.button_pressed=false
		v.layers.Tracks=false
		v.layers["Net labels"]=false
		v.colors["F.Cu"]=Color.RED
		v.frame_rect(Rect2(center-Vector2(2.5,2.5),Vector2(5,5)))
		for i in 3: await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(board+".png")
		for i in probes.size():
			var color: Color=await sample(center+probes[i].rotated(-deg_to_rad(float(custom.angle))))
			check((color.r>0.85 and color.g<0.2)==expected[i],"GPU custom copper pixel "+str(probes[i])+" "+str(color))
		editor.select(ID)
	var cut: Vector2= v.mm(fp.position)+Vector2(8,0).rotated(-deg_to_rad(float(fp.angle)))
	var outline := preload("res://board_outline.gd").loops(v.board.preview3D,Vector2.ZERO)
	check(not preload("res://board_outline.gd").contains(cut,outline),"footprint cutout follows local rotation")
	editor.docks.focus(editor.spatial.TITLE)
	editor.spatial.refresh()
	await process_frame
	check(editor.spatial.assembly!=null and editor.spatial.assembly.holes.size()>=72,"3D shared drills: "+str(editor.spatial.assembly.holes.size() if editor.spatial.assembly!=null else -1))
	editor.docks.focus("Scene")
	editor.info["X (mm)"].text="13"
	editor.info["Y (mm)"].text="14"
	editor.submit_position()
	await wait_for_revision(1)
	check(v.by_id[ID].position==["13000000","14000000"],"GUI 1mm custom move")
	for rev in range(2,6):
		editor.transform_parts("rotate",90)
		await wait_for_revision(rev)
	for rev in range(6,8):
		editor.transform_parts("flip")
		await wait_for_revision(rev)
	check(v.by_id[ID].angle==fp.angle and v.by_id[ID].layer==fp.layer,"four rotations and two flips")
	editor.save()
	for i in 100:
		await process_frame
		if editor.client.pending=="": break
	var saved := FileAccess.get_file_as_string(board)
	check(saved!=original,"saved transformed geometry")
	for rev in range(8,15):
		editor.travel("undo")
		await wait_for_revision(rev)
	editor.save()
	for i in 100:
		await process_frame
		if editor.client.pending=="": break
	check(FileAccess.get_file_as_string(board)==original,"GUI undo byte-exact source")
	editor.docks.focus("Scene")
	if not failed: print("Shared footprint geometry: PASS")
	quit(int(failed))
