extends RefCounted

# This one-shot player receives only an inspect result. It never opens a bridge.
static func run(app, dir: String) -> void:
	var job=JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("input.json")))
	if not job is Dictionary or DisplayServer.get_name()=="headless":
		app.get_tree().quit(1)
		return
	var result: Dictionary=await capture(app,job,dir)
	var out := FileAccess.open(dir.path_join("result.json"),FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify(result))
		out.close()
	app.get_tree().quit(0 if out else 1)

static func capture(app, job: Dictionary, dir: String) -> Dictionary:
	var v=app.view
	var c=app.circuit
	var p=app.spatial
	if job.view=="part":
		var fp: Dictionary=job.part
		if not fp.has("mesh") and fp.visual.has("asset"): fp.mesh=job.board.assetMeshes[fp.visual.asset]
		var overlay: bool=job.angle=="top" and not fp.pads.is_empty()
		var camera=app.portraits
		camera.geometry.reset(job.board)
		camera.size=Vector2i(1024,768)
		var texture=await camera.portrait(fp,angles(job.angle),overlay,false)
		if texture==null or texture.get_image().save_png(dir.path_join("image.png"))!=OK:
			return {"error":"Cannot render part"}
		var warnings: Array=job.get("warnings",[])
		if not fp.visual.solid: warnings.append("Visual only. No interference claim.")
		return {"model":fp.visual,"angle":job.angle,"padOverlay":overlay,"pixelsPerMm":camera.size.y/camera.camera.size,
				"warnings":warnings}
	app.revision=int(job.revision)
	v.update(job.board,app.revision,true)
	app.stack.refresh()
	app.edges.refresh(true)
	app.silk.refresh(true)
	var meta := {"warnings":[],"targets":[]}
	meta.geometry={"version":job.board.get("geometryVersion",0),"toleranceNm":"250","strokeToleranceNm":"250","meshBoundaryToleranceNm":"500","incomplete":[]}
	for fp in job.board.footprints:
		if not fp.get("geometryIssues",[]).is_empty():
			meta.geometry.incomplete.append({"id":fp.id,"ref":fp.ref,"issues":fp.geometryIssues})
	if not meta.geometry.incomplete.is_empty(): meta.warnings.append("Incomplete footprint geometry; inspect geometry.incomplete before judging this image")
	if job.board.zoneFillRequired: meta.warnings.append("Zone refill required")
	if job.focus!="":
		v.selection[job.focus]=true
		v.selected=job.focus
	var canvas: Control=v
	if job.view=="schematic":
		canvas=c
		c.sheets.current=job.sheet
		c.load_visible()
		meta.sheet=c.sheets.current
		meta.schematic={"retainedSource":job.board.circuit.get("project")!=null,"scope":"symbol strokes, pins, wires, junctions and labels; other source artwork is preserved","incompleteSymbols":[]}
		for symbol in c.symbols.values():
			if not symbol.get("geometryComplete",true): meta.schematic.incompleteSymbols.append(symbol.id)
		if not meta.schematic.incompleteSymbols.is_empty(): meta.warnings.append("Some symbol drawings are not rendered; inspect source and schematic.incompleteSymbols")
	elif job.view=="3d":
		canvas=p.page
		for child in canvas.get_children(): child.visible=child==p.overlay.get_parent()
		p.overlay.hide()
		meta.angle=job.angle
		p.angles=angles(job.angle)
	canvas.reparent(app,false)
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.show()
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	match job.view:
		"schematic": c.fit(job.focus!="")
		"pcb":
			v.fit()
			if job.focus!="": v.focus_selection()
		"3d":
			p.refresh()
			if job.focus!="" and not p.assembly.packages.has(job.focus): return {"error":"No 3D geometry for focus"}
			p.focus_selection()
			meta.counts=job.counts
			meta.simplified=job.board.footprints.any(func(fp): return not fp.has("mesh"))
			meta.warnings.append_array(job.warnings)
			if meta.simplified: meta.warnings.append("Includes simplified packages. Use pcb models for STEP interference.")
			if p.warning.visible: meta.warnings.append(p.warning.text.strip_edges())
			meta.camera={"projection":"orthographic","heightMm":p.camera.size,"position":xyz(p.camera.position),
					"target":xyz(p.target),"up":xyz(p.camera.basis.y),"boardCenterMm":pair(p.assembly.center)}
	# Wait for font/mesh uploads and the final viewport render, never for a UI click.
	for i in 3: await RenderingServer.frame_post_draw
	if job.view!="3d":
		meta.originPx=pair(canvas.screen(Vector2.ZERO))
		meta.pixelsPerMm=c.scale_mm if canvas==c else v.factor()
		if canvas==c:
			meta.textOverlaps=overlaps(c.label_boxes)
			meta.schematic.minPinFontPx=c.min_pin_font
			if c.min_pin_font<8: meta.warnings.append("Dense pin text at this scale; use --focus UUID or zoom in to read terminal names")
	# Screen-space centers are lookup hints. A 3D component may be occluded.
	for part in (c.symbols.values() if canvas==c else job.board.footprints):
		var point: Vector2
		if job.view=="3d":
			if not p.assembly.packages.has(part.id): continue
			point=p.camera.unproject_position(p.pose(p.assembly.packages[part.id]).origin)
		else:
			point=canvas.screen(v.mm(part.position))
		if not Rect2(Vector2.ZERO,canvas.size).has_point(point): continue
		if meta.targets.size()==100:
			meta.warnings.append("Only the first 100 component centers are listed")
			break
		var target := {"id":part.id,"ref":part.ref,"centerPx":pair(point)}
		if canvas==c:
			target.unit=part.get("unit",1)
			target.footprint=part.get("footprint",part.id)
		meta.targets.append(target)
	var image: Image=app.get_viewport().get_texture().get_image()
	if image==null or image.save_png(dir.path_join("image.png"))!=OK: return {"error":"Cannot write PNG"}
	return meta

static func angles(name: String) -> Vector2:
	return preload("res://view_cube.gd").VIEWS["Isometric" if name=="iso" else name.capitalize()]

static func pair(v: Vector2) -> Array:
	return [v.x,v.y]

static func xyz(v: Vector3) -> Array:
	return [v.x,v.y,v.z]

# Visible symbol, pin and net labels. This is not an electrical check.
static func overlaps(boxes: Array) -> Array:
	boxes.sort_custom(func(a,b): return a[0].position.x<b[0].position.x)
	var hits := []
	for i in boxes.size():
		var a: Array=boxes[i]
		for j in range(i+1,boxes.size()):
			var b: Array=boxes[j]
			if b[0].position.x>=a[0].end.x: break
			if a[0].intersects(b[0]):
				hits.append({"ids":[a[1],b[1]],"labels":[a[2],b[2]]})
				if hits.size()==100: return hits
	return hits
