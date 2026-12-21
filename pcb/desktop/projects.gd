extends ColorRect

const LIMIT := 12
var editor
var worker := preload("res://client.gd").new()
var folder := FileDialog.new()
var recovery := FileDialog.new()
var recover: Button
var confirm := ConfirmationDialog.new()
var name_input := LineEdit.new()
var location := LineEdit.new()
var width_mm := LineEdit.new()
var height_mm := LineEdit.new()
var thickness_mm := LineEdit.new()
var layer_count := OptionButton.new()
var preview := Control.new()
var history := Tree.new()
var notice: Label
var path_label: Label
var create: Button
var reopen: Button
var remove: Button
var reveal: Button
var cancel: Button
var recent := []
var sample := ""
var pending := {}
var saving := false
var measure := RegEx.new()

func setup(app) -> void:
	editor=app
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color=Color("07090c99")
	measure.compile("^[0-9]{1,4}([.][0-9]{1,6})?$")
	var base := OS.get_executable_path().get_base_dir()
	if OS.has_feature("editor"):
		base=ProjectSettings.globalize_path("res://../tests/fixtures")
	sample=base.path_join("orbit.kicad_pcb").simplify_path()
	if not OS.has_feature("editor") and not editor.rendering:
		var copy := ProjectSettings.globalize_path("user://orbit.kicad_pcb")
		if not FileAccess.file_exists(copy): DirAccess.copy_absolute(sample,copy)
		sample=copy
	recent=editor.docks.preferences.get_value("projects","recent",[])
	add_child(worker)
	worker.reply.connect(receive)
	worker.unavailable.connect(fail)
	add_child(folder)
	folder.title="Choose a parent folder"
	folder.file_mode=FileDialog.FILE_MODE_OPEN_DIR
	folder.access=FileDialog.ACCESS_FILESYSTEM
	folder.dir_selected.connect(func(path):
		location.text=path
		validate())
	add_child(recovery)
	recovery.title="Recover session to a new board"
	recovery.access=FileDialog.ACCESS_FILESYSTEM
	recovery.file_mode=FileDialog.FILE_MODE_SAVE_FILE
	recovery.filters=PackedStringArray(["*.kicad_pcb ; KiCad board"])
	recovery.add_option("Checkpoint",PackedStringArray(["Latest","Previous"]),0)
	recovery.file_selected.connect(func(path): recover_copy(path,recovery.get_selected_options().get("Checkpoint",0)==1))
	add_child(confirm)
	confirm.title="Unsaved board"
	confirm.ok_button_text="Save and continue"
	confirm.add_button("Keep in session",false,"keep")
	confirm.confirmed.connect(save_first)
	confirm.custom_action.connect(func(_action):
		confirm.hide()
		send_request())
	confirm.canceled.connect(func(): pending={}; validate())

	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.custom_minimum_size=Vector2(888,520)
	var style: StyleBoxFlat=editor.style("343434",16)
	style.shadow_size=18
	style.border_width_top=2
	style.border_color=Color("629fdc")
	panel.add_theme_stylebox_override("panel",style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation",12)
	panel.add_child(box)
	var bar := HBoxContainer.new()
	box.add_child(bar)
	editor.label(bar,"PCB Studio   /   Projects",true).add_theme_font_size_override("font_size",17)
	editor.button(bar,"Open project or board…","Folder",editor.choose)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation",16)
	editor.add(box,columns,true,true)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x=356
	left.add_theme_constant_override("separation",8)
	columns.add_child(left)
	var heading := HBoxContainer.new()
	left.add_child(heading)
	editor.label(heading,"Recent projects",true).add_theme_font_size_override("font_size",14)
	recover=editor.button(heading,"Recover copy…","History",choose_recovery,"Save the latest or previous checkpoint as a new board")
	history.hide_root=true
	history.select_mode=Tree.SELECT_ROW
	history.item_selected.connect(update_recent)
	history.item_activated.connect(open_selected)
	editor.add(left,history,true,true)
	var actions := HBoxContainer.new()
	left.add_child(actions)
	remove=editor.button(actions,"Remove from list","",forget,"Keep the files on disk")
	reveal=editor.button(actions,"Show folder","",func(): OS.shell_show_in_file_manager(selected_path()))
	editor.add(actions,Control.new(),true)
	reopen=editor.button(actions,"Open","Folder",open_selected)
	left.add_child(HSeparator.new())
	var demo := HBoxContainer.new()
	left.add_child(demo)
	editor.label(demo,"Orbit   ·   Sample board",true)
	editor.button(demo,"Open sample","BoxMesh",request_open.bind(sample)).disabled=not FileAccess.file_exists(sample)
	columns.add_child(VSeparator.new())
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation",8)
	editor.add(columns,right,true)
	editor.label(right,"New project").add_theme_font_size_override("font_size",14)
	name_input.placeholder_text="Project name"
	var default_dir := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if not default_dir.is_absolute_path() or not DirAccess.dir_exists_absolute(default_dir):
		default_dir=OS.get_environment("USERPROFILE" if OS.get_name()=="Windows" else "HOME")
	location.text=editor.docks.preferences.get_value("projects","directory",default_dir)
	if not location.text.is_absolute_path() or not DirAccess.dir_exists_absolute(location.text): location.text=default_dir
	for pair in [["Name",name_input],["Location",location]]:
		var row := HBoxContainer.new()
		right.add_child(row)
		editor.label(row,pair[0]).custom_minimum_size.x=72
		editor.add(row,pair[1],true)
		if pair[1]==location: editor.button(row,"","Folder",browse,"Choose parent folder")
	path_label=editor.label(right,"",true)
	path_label.modulate=Color("b4bcc5")
	var inputs := HBoxContainer.new()
	inputs.add_theme_constant_override("separation",10)
	right.add_child(inputs)
	for pair in [["Width",width_mm,"80"],["Height",height_mm,"50"],["Thickness",thickness_mm,"1.6"]]:
		var field := VBoxContainer.new()
		editor.add(inputs,field,true)
		editor.label(field,pair[0]+" (mm)")
		pair[1].text=pair[2]
		field.add_child(pair[1])
	var stack_box := VBoxContainer.new()
	inputs.add_child(stack_box)
	editor.label(stack_box,"Layers")
	for n in editor.stack.COUNTS: layer_count.add_item(str(n),n)
	layer_count.item_selected.connect(func(_i): validate())
	stack_box.add_child(layer_count)
	for input in [name_input,location,width_mm,height_mm,thickness_mm]:
		input.text_changed.connect(func(_s): validate())
	editor.add(right,preview,true,true)
	preview.clip_contents=true
	preview.draw.connect(draw_preview)
	preview.resized.connect(preview.queue_redraw)
	box.add_child(HSeparator.new())
	var footer := HBoxContainer.new()
	box.add_child(footer)
	notice=editor.label(footer,"",true)
	cancel=editor.button(footer,"Cancel","",close)
	create=editor.button(footer,"Create project","",create_project)
	create.add_theme_stylebox_override("normal",editor.style("30679e",7))

func browse() -> void:
	if DirAccess.dir_exists_absolute(location.text): folder.current_dir=location.text
	folder.popup_centered_ratio(0.65)

func available() -> bool:
	if not pending.is_empty(): return false
	if editor.has_preview() or editor.library.visible or editor.layout_waiting or not editor.accept.disabled or editor.zones.busy or not editor.zones.scheduled.is_empty() or editor.exporter.busy or editor.client.pending not in ["","inspect"]:
		editor.report("Finish the current edit or background operation before switching projects.")
		return false
	return true

func open() -> void:
	if not available(): return
	show()
	cancel.visible=editor.revision>=0
	refresh_recent()
	validate()
	name_input.grab_focus()
	name_input.select_all()

func close() -> void:
	if not pending.is_empty() or editor.revision<0: return
	hide()
	editor.view.grab_focus()

func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()

func remember(path: String) -> void:
	if path==sample: return
	recent.erase(path)
	recent.push_front(path)
	if recent.size()>LIMIT: recent.resize(LIMIT)
	persist()

func persist() -> void:
	editor.docks.preferences.set_value("projects","recent",recent)
	editor.docks.preferences.save(editor.docks.settings_path)

func refresh_recent() -> void:
	history.clear()
	var root := history.create_item()
	if recent.is_empty():
		var empty := history.create_item(root)
		empty.set_text(0,"  Open or create a project to list it here.")
		empty.set_selectable(0,false)
		empty.set_custom_color(0,Color("a9afb5"))
	for path in recent:
		var row := history.create_item(root)
		row.set_metadata(0,path)
		var exists := FileAccess.file_exists(path)
		var label: String=path.get_file().get_basename()
		if not exists: label+="    ·    Missing"
		elif path==editor.board_path: label+="    ·    Current"
		row.set_text(0,label+"\n"+path.get_base_dir())
		row.set_icon(0,editor.icon("Folder" if FileAccess.file_exists(path.get_basename()+".kicad_pro") else "GridToggle"))
		row.set_tooltip_text(0,path)
		row.set_custom_minimum_height(44)
		if not exists: row.set_custom_color(0,Color("b29389"))
		if path==recent[0]: row.select(0)
	update_recent()

func selected_path() -> String:
	var item := history.get_selected()
	return item.get_metadata(0) if item!=null else ""

func update_recent() -> void:
	var path := selected_path()
	remove.disabled=path==""
	recover.disabled=path==""
	reopen.disabled=path=="" or not FileAccess.file_exists(path)
	reveal.disabled=reopen.disabled

func choose_recovery() -> void:
	if not available() or selected_path()=="": return
	recovery.current_path=selected_path().get_basename()+"-recovered.kicad_pcb"
	recovery.popup_centered_ratio(0.7)

func recover_copy(path: String,previous: bool) -> void:
	if not available() or selected_path()=="": return
	pending={"command":"recover","path":selected_path(),"output":path,"previous":previous}
	send_request()

func forget() -> void:
	recent.erase(selected_path())
	persist()
	refresh_recent()

func open_selected() -> void:
	if not reopen.disabled: request_open(selected_path())

func message(text: String) -> void:
	notice.text=text
	notice.tooltip_text=text

func validate() -> void:
	preview.queue_redraw()
	create.disabled=true
	if not pending.is_empty(): return
	var title := name_input.text
	var parent := location.text.replace("\\","/")
	path_label.text="A new folder will contain the KiCad project and board."
	if title=="":
		message("Enter a project name to get started.")
		return
	if title!=title.strip_edges() or title.ends_with(".") or title.contains("/") or title.contains("\\"):
		message("Use a project name without paths or trailing spaces and dots.")
		return
	if not parent.is_absolute_path() or not DirAccess.dir_exists_absolute(parent):
		message("Choose an existing parent folder.")
		return
	var path := parent.path_join(title)
	path_label.text=path.path_join(title+".kicad_pcb")
	path_label.tooltip_text=path_label.text
	if DirAccess.dir_exists_absolute(path) or FileAccess.file_exists(path):
		message("This name is taken. Open the existing project or choose another name.")
		return
	for input in [width_mm,height_mm,thickness_mm]:
		if measure.search(input.text)==null or input.text.to_float()<=0 or input.text.to_float()>2147.483647:
			message("Enter positive dimensions in mm with up to six decimal places.")
			return
	create.disabled=false
	message("Creates "+title+".kicad_pro and "+title+".kicad_pcb")

func create_project() -> void:
	validate()
	if create.disabled: return
	request({"command":"new","directory":location.text.replace("\\","/"),"name":name_input.text,
		"width":width_mm.text+"mm","height":height_mm.text+"mm","thickness":thickness_mm.text+"mm","layers":layer_count.get_selected_id()})

func request_open(path: String) -> void:
	request({"command":"openProject","path":path})

func request(data: Dictionary) -> void:
	if not available(): return
	pending=data
	create.disabled=true
	if editor.revision>=0 and editor.dirty:
		confirm.dialog_text="Save changes to %s before switching?\nKeep in session leaves the board file unchanged." % editor.board_path.get_file()
		confirm.popup_centered()
	else:
		send_request()

func save_first() -> void:
	saving=editor.client.send({"command":"save","revision":editor.revision})
	if not saving: fail("Session busy. The board was not switched.")

func saved(ok: bool) -> void:
	if not saving: return
	saving=false
	if ok: send_request()
	else: fail("Could not save the current board. Check the Console before switching.")

func send_request() -> void:
	message({"new":"Creating project…","recover":"Recovering copy…"}.get(pending.command,"Opening board…"))
	worker.open("",false)
	if not pending.is_empty() and not worker.send(pending): fail("Project service is unavailable.")

func fail(reason: String) -> void:
	pending={}
	worker.close()
	if not visible: open()
	validate()
	message(reason)
	editor.report(reason)

func receive(command: String, reply: Dictionary) -> void:
	if not reply.ok:
		fail(str(reply.errors[0].message))
		return
	if command=="new":
		editor.docks.preferences.set_value("projects","directory",location.text)
		name_input.text=""
	worker.close()
	pending={}
	if command=="recover":
		remember(str(reply.data.board).replace("\\","/"))
		refresh_recent()
		validate()
		message("Recovered revision %d as %s" % [reply.revision,reply.data.board.get_file()])
		return
	hide()
	editor.open_board(str(reply.data.board).replace("\\","/"))
	if command=="new":
		editor.net_filter.set_pressed_no_signal(false)
		editor.view.filter_net=false
		for layer in editor.view.copper_layers+["Footprints","References","Edge.Cuts"]:
			if not editor.layer_checks.has(layer): continue
			editor.view.layers[layer]=true
			editor.layer_checks[layer].set_pressed_no_signal(true)
		editor.docks.focus("Scene")
		editor.docks.focus("Project")
		editor.docks.focus("Inspector")

func draw_preview() -> void:
	var area := preview.size
	preview.draw_rect(Rect2(Vector2.ZERO,area),Color("202326"))
	for i in range(1,ceili(area.x/20)):
		preview.draw_line(Vector2(i*20,0),Vector2(i*20,area.y),Color("2d3336"))
	for i in range(1,ceili(area.y/20)):
		preview.draw_line(Vector2(0,i*20),Vector2(area.x,i*20),Color("2d3336"))
	var font := get_theme_default_font()
	var w := width_mm.text.to_float()
	var h := height_mm.text.to_float()
	if w<=0 or h<=0 or not is_finite(w+h) or area.y<90: return
	var scale_mm := minf((area.x-104)/w,(area.y-76)/h)
	var extent := Vector2(w,h)*scale_mm
	var pos := (area-extent)/2+Vector2(-8,5)
	var board := Rect2(pos,extent)
	var ink := Color("aac8db")
	preview.draw_rect(board,Color("165541"))
	preview.draw_rect(board,Color("72c3a2"),false,1.5)
	var top := pos-Vector2(0,9)
	var side := pos+Vector2(extent.x+9,0)
	preview.draw_line(top,top+Vector2(extent.x,0),ink)
	preview.draw_line(side,side+Vector2(0,extent.y),ink)
	for dx in [0.0,extent.x]:
		preview.draw_line(top+Vector2(dx,-3),top+Vector2(dx,3),ink)
	for dy in [0.0,extent.y]:
		preview.draw_line(side+Vector2(-3,dy),side+Vector2(3,dy),ink)
	preview.draw_string(font,top+Vector2(extent.x/2-60,-5),width_mm.text+" mm",HORIZONTAL_ALIGNMENT_CENTER,120,12,ink)
	preview.draw_string(font,side+Vector2(6,extent.y/2+4),height_mm.text+" mm",HORIZONTAL_ALIGNMENT_LEFT,-1,12,ink)
	preview.draw_string(font,Vector2(10,area.y-10),str(layer_count.get_selected_id())+" copper layers    ·    "+thickness_mm.text+" mm thick",HORIZONTAL_ALIGNMENT_LEFT,-1,12,ink)
