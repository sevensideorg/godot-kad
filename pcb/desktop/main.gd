extends Control

const Client = preload("res://client.gd")
const View = preload("res://board_view.gd")
const Docks = preload("res://docks.gd")
const Package = preload("res://package_view.gd")

var client := Client.new()
var view := View.new()
var docks := Docks.new(self)
var picker := FileDialog.new()
var hierarchy := Tree.new()
var search := LineEdit.new()
var nets := ItemList.new()
var cards := HBoxContainer.new()
var console := RichTextLabel.new()
var history := ItemList.new()
var review := RichTextLabel.new()
var accept: Button
var info := {}
var preview := Package.new()
var tools := {}
var status := Label.new()
var coords := Label.new()
var version := Label.new()
var file_label := Label.new()
var current := {}
var board_path := ""
var revision := -1
var pending_plan := {}
var poll := 0.0
var dirty := false
var icons := {}
var shortcuts := {"Move":KEY_W,"Pan":KEY_Q,"Select":KEY_V,"Frame":KEY_F}
var settings := AcceptDialog.new()
var grid := OptionButton.new()

func style(hex: String, margin := 4) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(hex)
	box.set_content_margin_all(margin)
	return box

func studio_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 12
	for type in ["Button","OptionButton","MenuButton"]:
		var colors := {"normal":"414141","hover":"505050","pressed":"315d89","disabled":"323232"}
		for state in colors:
			var box := style(colors[state])
			box.content_margin_left = 8
			box.content_margin_right = 8
			t.set_stylebox(state,type,box)
		t.set_stylebox("focus",type,StyleBoxEmpty.new())
	var selected := style("3d3d3d",6)
	selected.border_width_top = 2
	selected.border_color = Color("62a4e8")
	t.set_stylebox("tab_selected","TabContainer",selected)
	t.set_stylebox("tab_unselected","TabContainer",style("262626",6))
	t.set_stylebox("tab_hovered","TabContainer",style("454545",6))
	t.set_stylebox("panel","TabContainer",style("313131",1))
	t.set_stylebox("normal","LineEdit",style("242424",4))
	t.set_stylebox("read_only","LineEdit",style("303030",4))
	t.set_color("font_uneditable_color","LineEdit",Color("c4c7cb"))
	t.set_stylebox("title_panel","FoldableContainer",style("404040",5))
	t.set_stylebox("title_collapsed_panel","FoldableContainer",style("404040",5))
	t.set_stylebox("panel","PanelContainer",style("383838",4))
	for type in ["Tree","ItemList"]:
		t.set_stylebox("panel",type,style("2b2b2b",2))
		t.set_stylebox("selected",type,style("2c6094",1))
		t.set_stylebox("selected_focus",type,style("2c6094",1))
	for type in ["HSplitContainer","VSplitContainer"]:
		t.set_constant("separation",type,4)
	for type in ["HBoxContainer","VBoxContainer"]:
		t.set_constant("separation",type,2)
	t.set_constant("v_separation","Tree",5)
	return t

func icon(id: String) -> Texture2D:
	if not icons.has(id):
		icons[id] = load("res://icons/"+id+".svg")
	return icons[id]

func add(parent: Node, child: Control, wide := false, tall := false) -> Control:
	if wide:
		child.size_flags_horizontal = SIZE_EXPAND_FILL
	if tall:
		child.size_flags_vertical = SIZE_EXPAND_FILL
	parent.add_child(child)
	return child

func label(parent: Control, text: String, wide := false) -> Label:
	var l := Label.new()
	l.text = text
	l.clip_text = wide
	add(parent,l,wide)
	return l

func button(parent: Control, text: String, glyph: String, action: Callable, hint := "") -> Button:
	var b := Button.new()
	b.text = text
	if glyph:
		b.icon = icon(glyph)
	b.tooltip_text = hint
	b.pressed.connect(action)
	b.focus_mode = FOCUS_NONE
	add(parent,b)
	return b

func menu(parent: Control, title: String, actions: Dictionary) -> void:
	var m := MenuButton.new()
	m.text = title
	m.flat = true
	add(parent,m)
	for action in actions:
		m.get_popup().add_item(action)
	m.get_popup().index_pressed.connect(func(i): actions.values()[i].call())

func _ready() -> void:
	theme = studio_theme()
	get_window().min_size = Vector2i(1050,670)
	add_child(client)
	client.reply.connect(on_reply)
	client.unavailable.connect(report)
	var root := VBoxContainer.new()
	add_child(root)
	root.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	top(root)
	var outer := HSplitContainer.new()
	add(root,outer,true,true)
	var center := VSplitContainer.new()
	add(outer,center,true,true)
	var inner := HSplitContainer.new()
	add(center,inner,true,true)
	docks.splits = {"outer":outer,"inner":inner,"middle":center}
	var left := docks.group(inner,"Navigation")
	left.custom_minimum_size.x = 252
	var scene := docks.group(inner,"Workspace")
	scene.size_flags_horizontal = SIZE_EXPAND_FILL
	var lower := docks.group(center,"Library")
	lower.custom_minimum_size.y = 184
	var right := docks.group(outer,"Properties")
	right.custom_minimum_size.x = 312
	build_navigation(left)
	build_scene(scene)
	build_library(lower)
	build_inspector(right)
	var bottom := HBoxContainer.new()
	add(root,bottom)
	add(bottom,status,true)
	status.text = "   Ready"
	add(bottom,coords)
	add(bottom,version)
	add_child(picker)
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.filters = PackedStringArray(["*.kicad_pcb ; KiCad board"])
	picker.file_selected.connect(open_board)
	get_window().files_dropped.connect(func(paths):
		if paths.size() == 1 and paths[0].ends_with(".kicad_pcb"):
			open_board(paths[0]))
	build_settings()
	docks.restore()
	var args := OS.get_cmdline_user_args()
	if args.size()>0 and not args[0].begins_with("--"):
		open_board(args[0])
	else:
		var base := OS.get_executable_path().get_base_dir()
		if OS.has_feature("editor"):
			base = ProjectSettings.globalize_path("res://../tests/fixtures")
		var demo := base.path_join("orbit.kicad_pcb")
		if FileAccess.file_exists(demo):
			open_board(demo)
	if args.has("--smoke"):
		smoke()

func top(root: Control) -> void:
	var row := HBoxContainer.new()
	add(root,row)
	label(row,"   PCB Studio     ")
	menu(row,"File",{"Open…    Ctrl+O":choose,"Save    Ctrl+S":save,"Exit":get_tree().quit})
	menu(row,"Edit",{"Undo    Ctrl+Z":travel.bind("undo"),"Redo    Ctrl+Y":travel.bind("redo"),"Preferences…":preferences})
	menu(row,"View",{"Frame Board":view.fit,"Reset Layout":docks.reset})
	menu(row,"Window",{"Hierarchy":docks.focus.bind("Hierarchy"),"Layers":docks.focus.bind("Layers"),"Inspector":docks.focus.bind("Inspector"),"History":docks.focus.bind("History"),"Console":docks.focus.bind("Console"),"Review":docks.focus.bind("AI Review")})
	menu(row,"Help",{"About PCB Studio":about})
	add(row,file_label,true)
	file_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	file_label.clip_text = true
	button(row,"Default Layout","Panels3",docks.reset)
	var toolbar := HBoxContainer.new()
	add(root,toolbar)
	button(toolbar,"Open","Folder",choose)
	button(toolbar,"","Save",save,"Save  Ctrl+S")
	button(toolbar,"","UndoRedo",travel.bind("undo"),"Undo  Ctrl+Z")
	button(toolbar,"","Redo",travel.bind("redo"),"Redo  Ctrl+Y")
	add(toolbar,Control.new(),true)
	button(toolbar,"2D Board","Grid",docks.focus.bind("Scene"))
	button(toolbar,"Frame","EditPivot",view.fit)
	add(toolbar,Control.new(),true)
	button(toolbar,"Layers","GridToggle",docks.focus.bind("Layers"))
	button(toolbar,"Preferences","Tools",preferences)

func build_navigation(tabs: TabContainer) -> void:
	var box := docks.page(tabs,"Hierarchy",icon("FileTree"))
	search.placeholder_text = "Search components"
	search.right_icon = icon("Search")
	search.text_changed.connect(func(_s): rebuild_tree())
	add(box,search)
	add(box,hierarchy,true,true)
	hierarchy.hide_root = true
	hierarchy.item_selected.connect(func():
		var item := hierarchy.get_selected()
		if item and item.get_metadata(0) is String:
			select(item.get_metadata(0)))
	var layer_box := docks.page(tabs,"Layers",icon("GridToggle"))
	for key in view.layers:
		var check := CheckBox.new()
		check.text = key
		check.button_pressed = true
		check.toggled.connect(func(v): view.layers[key]=v; view.queue_redraw())
		add(layer_box,check)
	var net_box := docks.page(tabs,"Nets",icon("ListSelect"))
	add(net_box,nets,true,true)
	nets.item_selected.connect(func(i): view.active_net=nets.get_item_metadata(i); view.queue_redraw())

func build_scene(tabs: TabContainer) -> void:
	var box := docks.page(tabs,"Scene",icon("BoxMesh"))
	var bar := HBoxContainer.new()
	add(box,bar)
	var glyphs := {"select":"ToolSelect","pan":"ToolPan","move":"ToolMove"}
	for t in glyphs:
		var b := button(bar,t.capitalize(),glyphs[t],set_tool.bind(t))
		b.toggle_mode = true
		tools[t] = b
	set_tool("move")
	add(bar,Control.new(),true)
	for key in ["show_grid","snap"]:
		var b := button(bar,"","Snap" if key=="snap" else "Grid",func(): view[key]=not view[key]; view.queue_redraw(),key)
		b.toggle_mode = true
		b.button_pressed = true
	for step in ["0.1","0.25","0.5","1.0"]:
		grid.add_item(step+" mm")
	grid.selected = docks.preferences.get_value("editor","grid",1)
	view.grid_mm = grid.get_item_text(grid.selected).to_float()
	grid.item_selected.connect(func(i): view.grid_mm=grid.get_item_text(i).to_float();view.queue_redraw())
	add(bar,grid)
	button(bar,"","ZoomLess",func(): view.magnify(0.8,view.size/2))
	button(bar,"","ZoomMore",func(): view.magnify(1.25,view.size/2))
	add(box,view,true,true)
	view.picked.connect(select)
	view.moved.connect(move)
	view.pointer_changed.connect(func(p): coords.text="X  %.3f    Y  %.3f mm      " % [p.x,p.y])
	view.notice.connect(report)

func build_library(tabs: TabContainer) -> void:
	var project := docks.page(tabs,"Project",icon("Folder"))
	var row := HBoxContainer.new()
	add(project,row,true,true)
	var dirs := VBoxContainer.new()
	dirs.custom_minimum_size.x = 185
	add(row,dirs)
	for category in ["All footprints","Surface mount","Through hole"]:
		button(dirs,category,"Folder",populate_cards.bind(category))
	var scroll := ScrollContainer.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add(row,scroll,true,true)
	add(scroll,cards,false,true)
	add(docks.page(tabs,"Console",icon("Terminal")),console,true,true)
	console.scroll_following = true
	add(docks.page(tabs,"History",icon("History")),history,true,true)
	var rv := docks.page(tabs,"AI Review",icon("EditPivot"))
	var actions := HBoxContainer.new()
	add(rv,actions)
	button(actions,"Load plan…","Folder",open_plan)
	accept = button(actions,"Apply","Save",apply_review)
	accept.disabled = true
	add(rv,review,true,true)
	review.text = "Open a CLI plan created with pcb plan --output. Nothing is applied automatically."

func build_inspector(tabs: TabContainer) -> void:
	var tab := docks.page(tabs,"Inspector",icon("EditorInspector"))
	var scroll := ScrollContainer.new()
	add(tab,scroll,true,true)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var props := VBoxContainer.new()
	add(scroll,props,true,true)
	var fields := {"Transform":["X (mm)","Y (mm)","Rotation","Layer","Placement"],
		"Footprint":["Reference","Value","Package","UUID"],"Electrical":["Pads","Nets"]}
	for heading in fields:
		var fold := FoldableContainer.new()
		fold.title = heading
		add(props,fold)
		var content := VBoxContainer.new()
		add(fold,content)
		for key in fields[heading]:
			var row := HBoxContainer.new()
			add(content,row)
			label(row,"  "+key).custom_minimum_size.x = 104
			var input := LineEdit.new()
			input.editable = false
			if key in ["X (mm)","Y (mm)"]:
				input.text_submitted.connect(func(_s): submit_position())
			add(row,input,true)
			info[key]=input
	label(props,"   Package Preview    ·    Simplified")
	preview.custom_minimum_size.y = 115
	preview.caption = false
	add(props,preview,true,true)
	button(props,"Review Changes","EditPivot",docks.focus.bind("AI Review"))

func build_settings() -> void:
	add_child(settings)
	settings.title = "Editor Preferences"
	var form := VBoxContainer.new()
	add(settings,form)
	label(form,"  Shortcuts   ·   Choose a key for each tool")
	var choices := {}
	for action in shortcuts:
		shortcuts[action] = docks.preferences.get_value("keys",action,shortcuts[action])
		var row := HBoxContainer.new()
		add(form,row)
		label(row,action,true)
		var option := OptionButton.new()
		for key in range(KEY_A,KEY_Z+1):
			option.add_item(OS.get_keycode_string(key),key)
		option.select(option.get_item_index(shortcuts[action]))
		choices[action]=option
		add(row,option)
	settings.confirmed.connect(func():
		var keys := {}
		for action in choices:
			var key: int = choices[action].get_selected_id()
			if key in keys.values():
				report("Duplicate shortcut. Preferences not changed.")
				return
			keys[action]=key
		shortcuts=keys
		save_settings())

func preferences() -> void:
	settings.popup_centered(Vector2i(390,230))

func save_settings() -> void:
	for action in shortcuts:
		docks.preferences.set_value("keys",action,shortcuts[action])
	docks.preferences.set_value("editor","grid",grid.selected)
	docks.save()

func about() -> void:
	var box := AcceptDialog.new()
	add_child(box)
	box.title="PCB Studio 0.1.0"
	box.dialog_text="KiCad 9 (20241229) • limited footprint translation.\nTracks are not rerouted. Run external DRC after editing.\nBuilt with Godot Engine 4.8 • see bundled licenses."
	box.popup_centered()
	box.visibility_changed.connect(func():
		if not box.visible: box.queue_free())

func set_tool(t: String) -> void:
	view.cancel()
	view.tool=t
	for id in tools:
		tools[id].button_pressed = t==id

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode==KEY_ESCAPE:
		view.cancel()
		get_viewport().gui_release_focus()
	elif event.ctrl_pressed:
		match event.keycode:
			KEY_S: save()
			KEY_O: choose()
			KEY_Z: travel("undo")
			KEY_Y: travel("redo")
	elif not get_viewport().gui_get_focus_owner() is LineEdit:
		for action in shortcuts:
			if event.keycode==shortcuts[action]:
				if action=="Frame": view.fit()
				else: set_tool(action.to_lower())

func choose() -> void:
	picker.popup_centered_ratio(0.75)

func open_board(path: String) -> void:
	if not client.pending.is_empty() and client.pending!="inspect":
		report("Finish the current operation first.")
		return
	board_path = path
	current={}
	revision = -1
	view.board = {}
	view.cancel()
	view.selected = ""
	view.active_net = ""
	for input in info.values():
		input.text = ""
		input.editable = false
	hierarchy.clear()
	nets.clear()
	history.clear()
	preview.part = {}
	preview.queue_redraw()
	for card in cards.get_children():
		card.queue_free()
	clear_plan()
	file_label.text = path.get_file()
	version.text = ""
	status.text = "   Opening…"
	client.open(path)

func report(message: String) -> void:
	status.text="   "+message
	status.clip_text=true
	console.add_text(message+"\n")

func on_reply(command: String, response: Dictionary) -> void:
	if not response.ok:
		report(str(response.errors[0].message))
		if command=="inspect":
			client.close()
		elif command=="diff":
			review.text=str(response.errors[0].message)
		else:
			client.send({"command":"inspect"})
		return
	var data: Dictionary = response.data
	match command:
		"inspect":
			if data.get("unchanged",false):
				return
			var first := revision<0
			revision=int(response.revision)
			dirty=data.dirty
			view.update(data,revision,first)
			if first:
				rebuild_tree()
				populate_cards()
				nets.add_item("All nets")
				nets.set_item_metadata(0,"")
				for net in data.nets:
					if net.name!="":
						nets.add_item(net.name)
						nets.set_item_metadata(nets.item_count-1,net.id)
				if not data.footprints.is_empty():
					select(data.footprints[0].id)
			elif view.selected!="":
				select(view.selected)
			file_label.text=board_path.get_file()+("  *" if dirty else "")
			get_window().title=file_label.text+"   —   PCB Studio"
			version.text="rev %d   |   %d components   |   DRC not run    " % [revision,data.footprints.size()]
			history.clear()
			for entry in data.history.transactions:
				var detail: String = str(entry.changes[0].ref)+"    "+entry.transaction
				history.add_item(("Move   " if history.item_count<int(data.history.cursor) else "Undone   ")+detail)
			if not pending_plan.is_empty() and int(pending_plan.baseRevision)!=revision:
				accept.disabled=true
				review.text="Revision conflict. Inspect and replan before applying."
				view.proposed.clear()
			if first:
				report("Connected   ·   "+board_path.get_file()+"   ·   Limited preview. Tracks stay fixed during moves.")
		"plan","diff":
			if command=="plan":
				client.send({"command":"apply","plan":data.plan})
				return
			pending_plan=data.plan
			accept.disabled=false
			review.text="Revision %d   ·   Placement checks only. Tracks stay fixed.\n" % revision
			view.proposed.clear()
			for change in data.changes:
				review.add_text("%s   %s → %s mm\n" % [change.ref,View.mm(change.before),View.mm(change.after)])
				view.proposed[change.id]=View.mm(change.after)
			select(data.changes[0].id)
		_:
			clear_plan()
			report(command.capitalize()+"   ·   revision "+str(int(response.revision))+"   ·   Tracks fixed. Recheck DRC before use.")
			client.send({"command":"inspect"})

func _process(delta: float) -> void:
	poll+=delta
	if poll>0.45 and revision>=0 and client.pending=="":
		poll=0
		client.send({"command":"inspect","since":revision,"dirty":dirty})

func rebuild_tree() -> void:
	hierarchy.clear()
	var root := hierarchy.create_item()
	if view.board.is_empty():
		return
	var groups := {}
	for fp in view.board.footprints:
		if not search.text.is_empty() and (fp.ref+" "+fp.value).findn(search.text)<0:
			continue
		var category := "Components"
		if fp.ref.begins_with("J"):
			category="Connectors"
		elif fp.ref.begins_with("C") or fp.ref.begins_with("R"):
			category="Passives"
		if not groups.has(category):
			var group := hierarchy.create_item(root)
			group.set_text(0,category)
			group.set_icon(0,icon("Folder"))
			group.set_selectable(0,false)
			groups[category]=group
		var item := hierarchy.create_item(groups[category])
		item.set_metadata(0,fp.id)
		item.set_text(0,fp.ref+"    "+fp.value)
		item.set_icon(0,icon("Lock" if fp.locked else "BoxMesh"))
		if fp.id==view.selected:
			item.select(0)

func populate_cards(category := "All footprints") -> void:
	for card in cards.get_children():
		card.queue_free()
	if view.board.is_empty():
		return
	for fp in view.board.footprints:
		var holes: bool=not fp.pads.is_empty() and fp.pads[0].kind=="thru_hole"
		if (category=="Through hole" and not holes) or (category=="Surface mount" and holes):
			continue
		var card := Package.new()
		card.custom_minimum_size.x=118
		card.part=fp
		card.selected=fp.id==view.selected
		card.chosen.connect(select)
		card.tooltip_text=fp.package
		add(cards,card,false,true)

func select(id: String) -> void:
	for fp in view.board.footprints:
		if fp.id!=id:
			continue
		view.selected=id
		view.queue_redraw()
		current=fp
		var net_ids := {}
		for pad in fp.pads:
			if pad.net!="":
				net_ids[pad.net]=true
		var values := {"Reference":fp.ref,"Value":fp.value,"Package":fp.package,"UUID":id,
			"Layer":fp.layer,"Rotation":fp.angle+"°","Pads":str(fp.pads.size()),"Nets":str(net_ids.size()),
			"Placement":"Editable" if fp.movable else "Locked" if fp.locked else "Read only",
			"X (mm)":"%.6f" % (float(fp.position[0])/1e6),"Y (mm)":"%.6f" % (float(fp.position[1])/1e6)}
		for key in values:
			info[key].text=values[key]
			info[key].tooltip_text=values[key]
		for key in ["X (mm)","Y (mm)"]:
			info[key].editable=fp.movable
		preview.part=fp
		preview.queue_redraw()
		for card in cards.get_children():
			card.selected=card.part.id==id
			card.queue_redraw()
		var item := hierarchy.get_root()
		while item:
			if item.get_metadata(0)==id:
				if not item.is_selected(0):
					item.select(0)
				break
			item=item.get_next_in_tree()
		break

func submit_position() -> void:
	if current.is_empty():
		return
	request_move(current.id,info["X (mm)"].text+"mm",info["Y (mm)"].text+"mm",revision)

func move(id: String, target: Vector2, base: int) -> void:
	if id==current.id and target==View.mm(current.position):
		return
	request_move(id,str(roundi(target.x*1e6))+"nm",str(roundi(target.y*1e6))+"nm",base)

func request_move(id: String, x: String, y: String, base: int) -> void:
	var transaction := Crypto.new().generate_random_bytes(16).hex_encode()
	var plan := {"transaction":transaction,"baseRevision":base,
		"operations":[{"op":"move","id":id,"x":x,"y":y}]}
	if not client.send({"command":"plan","plan":plan}):
		report("Session busy. Edit was not submitted.")

func travel(action: String) -> void:
	if revision<0:
		return
	var transaction = view.board.history[action]
	if transaction==null:
		report("Nothing to "+action)
	elif not client.send({"command":action,"transaction":transaction,"revision":revision}):
		report("Session busy. History was not changed.")

func save() -> void:
	if revision>=0 and not client.send({"command":"save","revision":revision}):
		report("Session busy. Save was not submitted.")

func clear_plan() -> void:
	pending_plan={}
	view.proposed.clear()
	accept.disabled=true
	review.text="Load a CLI plan to review before applying."

func open_plan() -> void:
	if revision<0:
		return
	var dialog := FileDialog.new()
	add_child(dialog)
	dialog.access=FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters=PackedStringArray(["*.json ; PCB plan"])
	dialog.file_selected.connect(load_plan)
	dialog.visibility_changed.connect(func():
		if not dialog.visible: dialog.queue_free())
	dialog.popup_centered_ratio(0.7)

func load_plan(path: String) -> void:
	var plan = JSON.parse_string(FileAccess.get_file_as_string(path))
	clear_plan()
	if not plan is Dictionary or plan.get("boardId")!=view.board.boardId:
		report("This plan is not for the current board.")
		return
	if not client.send({"command":"diff","plan":plan}):
		report("Session busy. No plan loaded.")

func apply_review() -> void:
	if not pending_plan.is_empty() and not accept.disabled:
		if client.send({"command":"apply","plan":pending_plan}):
			accept.disabled=true

func _exit_tree() -> void:
	save_settings()

func smoke() -> void:
	for i in 500:
		await get_tree().create_timer(0.05).timeout
		if revision>=0:
			break
	if revision<0 or current.is_empty():
		push_error(status.text)
		get_tree().quit(1)
		return
	await get_tree().create_timer(0.5).timeout
	if DisplayServer.get_name()!="headless":
		get_viewport().get_texture().get_image().save_png(OS.get_environment("PCB_SCREENSHOT"))
	print("Connected: ",view.board.footprints.size()," footprints, revision ",revision)
	docks.float_page(docks.pages["History"])
	await get_tree().process_frame
	docks.reset()
	get_tree().quit()
