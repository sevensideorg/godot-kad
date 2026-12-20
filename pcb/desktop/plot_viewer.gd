extends Window

const PALETTE := ["ff7165","6dbaff","66dfac","ebb564","c38af8","90c7cc","fb91bc","9fb35e"]
var worker := preload("res://review_worker.gd").new()
var editor
var canvas := Control.new()
var list := VBoxContainer.new()
var status: Label
var notes := RichTextLabel.new()
var directory := FileDialog.new()
var layers := []
var zoom := 1.0
var pan := Vector2.ZERO
var checked := -1
var folder := ""

func setup(app) -> void:
	editor=app
	title="Gerber viewer   /   Fabrication review"
	visible=false
	transient=true
	min_size=Vector2i(680,410)
	close_requested.connect(reset)
	add_child(worker)
	worker.ready_data.connect(display)
	worker.rejected.connect(failed)
	add_child(directory)
	directory.access=FileDialog.ACCESS_FILESYSTEM
	directory.file_mode=FileDialog.FILE_MODE_OPEN_DIR
	directory.dir_selected.connect(open_folder)
	var box := VBoxContainer.new()
	add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bar := HBoxContainer.new()
	box.add_child(bar)
	app.button(bar,"Folder…","Folder",func(): directory.popup_centered_ratio(0.7))
	app.button(bar,"Reload","",func(): open_folder(folder))
	app.button(bar,"Fit","EditPivot",fit)
	status=app.label(bar,"",true)
	status.clip_text=true
	var body := HBoxContainer.new()
	app.add(box,body,true,true)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x=215
	app.add(body,scroll,false,true)
	app.add(scroll,list,true)
	canvas.clip_contents=true
	canvas.mouse_filter=Control.MOUSE_FILTER_STOP
	canvas.gui_input.connect(pointer)
	canvas.draw.connect(paint)
	canvas.resized.connect(canvas.queue_redraw)
	app.add(body,canvas,true,true)
	notes.custom_minimum_size.y=82
	app.add(box,notes,true)

func reset() -> void:
	hide()
	worker.close()
	checked=-1
	clear_layers()

func clear_layers() -> void:
	for node in list.get_children():
		list.remove_child(node)
		node.queue_free()
	layers.clear()
	fit()

func open_folder(path: String) -> void:
	if editor.revision<0: return
	if not visible: popup_centered_ratio(0.84)
	if path=="":
		directory.current_dir=editor.board_path.get_base_dir()
		directory.popup_centered_ratio(0.7)
		return
	folder=path
	checked=-1
	clear_layers()
	status.text="Reading "+path
	notes.modulate=Color.WHITE
	notes.text="Checking the board revision, project rules, output files and DRC…"
	worker.run(editor,"plots",path)

func failed(message: String) -> void:
	status.text="Review incomplete"
	notes.text=message
	notes.modulate=Color("ffaf7b")

func display(data: Dictionary) -> void:
	checked=editor.revision
	var colors: Dictionary=editor.view.colors
	for entry in data.layers:
		var toggle := CheckBox.new()
		var key: String=entry.name
		var tint: Color=colors.get(key,Color(PALETTE[layers.size()%PALETTE.size()]))
		if key=="Edge.Cuts": tint=Color("e9eef7")
		if entry.file.ends_with(".drl"): tint=Color("ffc744")
		toggle.text="%s   ·   %d" % [key,entry.count]
		toggle.tooltip_text=entry.file
		toggle.add_theme_color_override("font_color",tint)
		toggle.add_theme_color_override("font_pressed_color",tint)
		toggle.disabled=not entry.has("png")
		toggle.button_pressed=not toggle.disabled and key in ["F.Cu","Edge.Cuts","F.Silkscreen","PTH","NPTH"]
		list.add_child(toggle)
		if toggle.disabled: continue
		var img := Image.new()
		if img.load_png_from_buffer(Marshalls.base64_to_raw(entry.png))!=OK:
			data.issues.append("Cannot display "+key)
			continue
		toggle.toggled.connect(func(_on): canvas.queue_redraw())
		layers.append({"toggle":toggle,"ink":tint,"texture":ImageTexture.create_from_image(img)})
	if not layers.is_empty() and not layers.any(func(l): return l.toggle.button_pressed):
		layers[0].toggle.button_pressed=true
	status.text="%s   ·   %d files   ·   rev %d   ·   Wheel to zoom, drag to pan" % [folder.get_file(),data.layers.size(),checked]
	var clean: bool=data.issues.is_empty()
	notes.modulate=Color("80d7b0" if clean else "ffc179")
	notes.text="Export and DRC checks passed. Compare each layer and drill with your fabricator’s viewer." if clean else "\n".join(data.issues)
	fit()

func fit() -> void:
	zoom=1
	pan=Vector2.ZERO
	canvas.queue_redraw()

func pointer(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE):
		pan+=event.relative
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		var p: Vector2=event.position-canvas.size*0.5
		var old := zoom
		zoom=clampf(zoom*(1.2 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1/1.2),0.5,24)
		pan=p-(p-pan)*zoom/old
	canvas.queue_redraw()

func paint() -> void:
	canvas.draw_rect(Rect2(Vector2.ZERO,canvas.size),Color("141a21"))
	for layer in layers:
		if not layer.toggle.button_pressed: continue
		var extent: Vector2=layer.texture.get_size()
		extent*=minf(canvas.size.x/extent.x,canvas.size.y/extent.y)*zoom
		canvas.draw_texture_rect(layer.texture,Rect2((canvas.size-extent)/2+pan,extent),false,Color(layer.ink,0.84))
