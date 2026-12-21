extends Control

const Client = preload("res://client.gd")
const View = preload("res://board_view.gd")
const Docks = preload("res://docks.gd")
const Package = preload("res://package_view.gd")

var client := Client.new()
var drc := preload("res://drc.gd").new()
var exporter := preload("res://export_panel.gd").new()
var layer_checks := {}
var stack := preload("res://stackup.gd").new()
var net_filter := CheckBox.new()
var view := View.new()
var circuit := preload("res://circuit.gd").new()
var rules := preload("res://net_classes.gd").new()
var spatial := preload("res://preview_3d.gd").new()
var library := preload("res://part_library.gd").new()
var part_editor := preload("res://part_editor.gd").new()
var silk := preload("res://silk_editor.gd").new()
var edges := preload("res://edge_editor.gd").new()
var zones := preload("res://zones.gd").new()
var routing_submitted := false
var guides := preload("res://routing_guides.gd").new()
var routing := preload("res://routing.gd").new()
var props := VBoxContainer.new()
var docks := Docks.new(self)
var picker := FileDialog.new()
var projects := preload("res://projects.gd").new()
var hierarchy := Tree.new()
var search := LineEdit.new()
var nets := ItemList.new()
var net_editor := preload("res://net_editor.gd").new()
var cards := Control.new()
var card_ids := []
const CARD_WIDTH := 120
var console := RichTextLabel.new()
var history := ItemList.new()
var review := RichTextLabel.new()
var accept: Button
var info := {}
var preview := Package.new()
var portraits := preload("res://package_renderer.gd").new()
var arrange := preload("res://arrange_panel.gd").new()
var position_row := HBoxContainer.new()
var position_mode := OptionButton.new()
var placement_routing := OptionButton.new()
var layout_plan := {}
var layout_request := ""
var layout_waiting := false
var nudge_nm := Vector2i.ZERO
var nudge_deadline := 0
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
var actions := {}
var all_locked := false
var pivot := OptionButton.new()
var selection_label := Label.new()
var tree_items := {}
var syncing := false
var tree_queued := false
var shortcuts := {"Nets":KEY_N,"Add":KEY_A,"Silk":KEY_S,"Edge":KEY_O,"Zone":KEY_Z,"Route":KEY_X,"Via":KEY_T,"Copper":KEY_C,"Measure":KEY_M,"Rotate":KEY_E,"Flip":KEY_B,"Lock":KEY_L,"Move":KEY_W,"Pan":KEY_Q,"Select":KEY_V,"Frame":KEY_F}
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
	var focus := style("00000000",0)
	focus.set_border_width_all(1)
	focus.border_color=Color("65b4ff")
	for type in ["Button","OptionButton","MenuButton","LineEdit","Tree","ItemList","TabBar"]:
		t.set_stylebox("focus",type,focus)
	for type in ["Button","OptionButton","MenuButton"]:
		var colors := {"normal":"383f49","hover":"475567","pressed":"235f99","disabled":"2a3038"}
		for state in colors:
			var box := style(colors[state])
			box.content_margin_left = 8
			box.content_margin_right = 8
			t.set_stylebox(state,type,box)
	for state in ["normal","pressed","disabled"]:
		t.set_stylebox(state,"CheckBox",style("2a3039",4))
	t.set_stylebox("hover_pressed","CheckBox",style("38485b",4))
	t.set_color("icon_pressed_color","CheckBox",Color("81bdff"))
	var selected := style("353e4b",6)
	selected.border_width_top = 2
	selected.border_color = Color("62a4e8")
	t.set_stylebox("tab_selected","TabContainer",selected)
	t.set_stylebox("tab_unselected","TabContainer",style("20252d",6))
	t.set_stylebox("tab_hovered","TabContainer",style("3b4859",6))
	t.set_stylebox("panel","TabContainer",style("2a3039",1))
	t.set_stylebox("normal","LineEdit",style("1d222a",4))
	t.set_stylebox("read_only","LineEdit",style("242a32",4))
	t.set_color("font_uneditable_color","LineEdit",Color("c4c7cb"))
	t.set_stylebox("title_panel","FoldableContainer",style("353e49",5))
	t.set_stylebox("title_collapsed_panel","FoldableContainer",style("353e49",5))
	t.set_stylebox("panel","PanelContainer",style("303844",4))
	for type in ["Tree","ItemList"]:
		t.set_stylebox("panel",type,style("252b34",2))
		t.set_stylebox("selected",type,style("245b8c",1))
		t.set_stylebox("selected_focus",type,style("245b8c",1))
	for type in ["HSplitContainer","VSplitContainer"]:
		t.set_constant("separation",type,4)
		t.set_constant("minimum_grab_thickness",type,10)
		t.set_icon("grabber",type,ImageTexture.new())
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
	b.tooltip_text = hint if hint else text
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

var rendering := OS.get_cmdline_user_args().has("--pcb-render")

func _ready() -> void:
	if rendering:
		docks.preferences.clear()
		process_mode=Node.PROCESS_MODE_DISABLED
	view.library=library
	view.edges=edges
	view.silk=silk
	view.zones=zones
	view.routing=routing
	view.guides=guides
	routing.view=view
	routing.submit.connect(func(ops,base): submit_batch(ops,base,routing.assist.selected if routing.mode=="route" else 0))
	routing.notice.connect(report)
	view.mouse_exited.connect(func(): routing.hover=false; view.queue_redraw())
	theme = studio_theme()
	get_window().min_size = Vector2i(1000,640)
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
	var left := docks.group(inner,"Navigation")
	var scene := docks.group(inner,"Workspace")
	var lower := docks.group(center,"Library")
	var right := docks.group(outer,"Properties")
	docks.bind_split(inner,left,160,252)
	docks.bind_split(center,lower,80,184)
	docks.bind_split(outer,right,220,312)
	build_navigation(left)
	build_scene(scene)
	add_child(spatial)
	spatial.setup(self,scene)
	build_library(lower)
	build_inspector(right)
	circuit.setup(self,scene,lower)
	add(docks.page(right,"Rules",icon("DRC")),rules,true,true)
	rules.setup(self)
	var bottom := HBoxContainer.new()
	add(root,bottom)
	add(bottom,status,true)
	status.text = "   Ready"
	add(bottom,coords)
	add(bottom,version)
	add_child(drc)
	drc.setup(self,lower,right)
	drc.gap.text_changed.connect(func(_s): view.queue_redraw())
	add(bottom,drc.badge)
	add_child(exporter)
	exporter.setup(self,lower,right)
	add_child(picker)
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.filters = PackedStringArray(["*.kicad_pcb,*.kicad_pro ; KiCad project or board"])
	picker.file_selected.connect(projects.request_open)
	get_window().files_dropped.connect(func(paths):
		if paths.size() == 1 and paths[0].get_extension().to_lower() in ["kicad_pcb","kicad_pro"]:
			projects.request_open(paths[0]))
	build_settings()
	if not rendering: docks.restore()
	add_child(library)
	library.setup(self)
	add_child(part_editor)
	part_editor.setup(self)
	add_child(net_editor)
	net_editor.setup(self)
	add_child(projects)
	projects.setup(self)
	var args := OS.get_cmdline_user_args()
	if rendering:
		root.hide()
		preload("res://render_job.gd").run.call_deferred(self,args[-1])
		return
	if args.size()>0 and not args[0].begins_with("--"):
		projects.request_open(args[0])
	elif args.has("--smoke"):
		open_board(projects.sample)
	else:
		projects.open()
	if args.has("--smoke"):
		smoke()

func top(root: Control) -> void:
	var row := HBoxContainer.new()
	add(root,row)
	label(row,"   PCB Studio     ")
	menu(row,"File",{"New Project…    Ctrl+N":projects.open,"Open…    Ctrl+O":choose,"Save    Ctrl+S":save,"Export…    F8":exporter.show_panel,"Exit":get_tree().quit})
	menu(row,"Edit",{"Undo    Ctrl+Z":travel.bind("undo"),"Redo    Ctrl+Y":travel.bind("redo"),"Net Editor…":net_editor.open,"Add footprint…":library.open,"Change footprint…":library.change_package,"Duplicate    Ctrl+D":library.copy_selection,"Delete footprints    Del":library.delete_selection,"Preferences…":preferences})
	menu(row,"View",{"Schematic    F5":toggle_sheet,"Net classes":docks.focus.bind("Rules"),"3D Preview    F6":spatial.toggle,"Frame Selection":frame_active.bind(true),"Frame All    Home":frame_active,"Maximize / Restore    Shift+Space":maximize_view,"Reset Layout":docks.reset})
	var windows := MenuButton.new()
	windows.text = "Window"
	windows.flat = true
	add(row,windows)
	docks.window_menu = windows.get_popup()
	menu(row,"Help",{"About PCB Studio":about})
	add(row,file_label,true)
	file_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	file_label.clip_text = true
	docks.layout_menu(row)
	var toolbar := HBoxContainer.new()
	add(root,toolbar)
	button(toolbar,"Projects","Folder",projects.open,"New and recent projects   Ctrl+N")
	button(toolbar,"","GridToggle",choose,"Open project or board   Ctrl+O")
	button(toolbar,"","Save",save,"Save  Ctrl+S")
	button(toolbar,"","UndoRedo",travel.bind("undo"),"Undo  Ctrl+Z")
	button(toolbar,"","Redo",travel.bind("redo"),"Redo  Ctrl+Y")
	add(toolbar,Control.new(),true)
	button(toolbar,"Add","BoxMesh",library.open,"Add footprint from library")
	button(toolbar,"Nets","ListSelect",net_editor.open,"Edit nets and pad assignments")
	actions.left = button(toolbar,"","RotateLeft",transform_parts.bind("rotate",90),"Rotate +90°")
	actions.right = button(toolbar,"","RotateRight",transform_parts.bind("rotate",-90),"Rotate −90°")
	actions.flip = button(toolbar,"Flip","MirrorX",transform_parts.bind("flip"),"Reflect left/right and swap board sides")
	actions.lock = button(toolbar,"Lock","Lock",toggle_lock,"Lock selection")
	for b in actions.values():
		b.disabled = true
	pivot.add_item("Active pivot")
	pivot.add_item("Individual")
	pivot.tooltip_text = "Rotate or flip around the last selected part or each part’s own origin"
	pivot.disabled = true
	add(toolbar,pivot)
	add(toolbar,VSeparator.new())
	button(toolbar,"Frame","EditPivot",frame_active,"Frame all   Home")
	add(toolbar,Control.new(),true)
	button(toolbar,"Run DRC","DRC",drc.run,"Check copper and connectivity   F7")
	button(toolbar,"Export","Export",exporter.show_panel,"Fabrication output   F8")
	button(toolbar,"Layers","GridToggle",docks.focus.bind("Layers"))
	button(toolbar,"Preferences","Tools",preferences)
	var captions := {}
	for item in toolbar.get_children():
		if item is Button and item.icon and item.text and item!=actions.lock: captions[item]=item.text
	toolbar.resized.connect(func():
		for item in captions: item.text="" if toolbar.size.x<1200 else captions[item])

func build_navigation(tabs: TabContainer) -> void:
	var box := docks.page(tabs,"Hierarchy",icon("FileTree"))
	search.placeholder_text = "Search components"
	search.right_icon = icon("Search")
	search.text_changed.connect(func(_s): rebuild_tree())
	add(box,search)
	add(box,hierarchy,true,true)
	hierarchy.hide_root = true
	hierarchy.allow_search = false
	hierarchy.select_mode = Tree.SELECT_MULTI
	hierarchy.multi_selected.connect(func(_item,_column,_selected):
		if not syncing and not tree_queued:
			tree_queued = true
			sync_from_tree.call_deferred())
	add_child(stack)
	stack.setup(self,docks.page(tabs,"Layers",icon("GridToggle")))
	var net_box := docks.page(tabs,"Nets",icon("ListSelect"))
	button(net_box,"Edit nets and pads…","ListSelect",net_editor.open)
	add(net_box,nets,true,true)
	var filter := net_filter
	filter.text = "Only show selected net"
	add(net_box,filter)
	zones.build_net_controls(net_box)
	filter.toggled.connect(func(v):
		view.filter_net=v
		set_selection(view.selection.keys()))
	nets.item_selected.connect(func(i):
		view.active_net=nets.get_item_metadata(i)
		zones.sync_net_controls()
		set_selection(view.selection.keys()))

func reveal_copper() -> void:
	for key in view.copper_layers+["Vias","Footprints","Tracks","Zones"]:
		view.layers[key]=true
		layer_checks[key].set_pressed_no_signal(true)
	net_filter.set_pressed_no_signal(false)
	view.filter_net=false
	view.queue_redraw()
	spatial.refresh()

func toggle_sheet() -> void:
	if revision<0: return
	docks.focus("Scene" if circuit.active() else "Schematic")

func active_page() -> String:
	# A detached viewer is visible too, but belongs to a different viewport.
	var hovered := get_viewport().gui_get_hovered_control()
	var active := "Scene"
	for id in ["Schematic","3D Preview","Scene"]:
		var page: Control=docks.pages[id]
		if docks.detached.has(id) or not page.is_visible_in_tree(): continue
		if hovered and page.is_ancestor_of(hovered): return id
		active=id
	return active

func maximize_view() -> void:
	if docks.maximized:
		docks.maximize(null)
		return
	var id := active_page()
	docks.focus(id)
	if not docks.detached.has(id): docks.maximize(docks.pages[id].get_parent())

func frame_active(selection_only := false) -> void:
	var id := active_page()
	if id=="Schematic": circuit.fit(selection_only)
	elif id=="3D Preview":
		if selection_only: spatial.focus_selection()
		else: spatial.fit()
	elif selection_only: view.focus_selection()
	else: view.fit()

func build_scene(tabs: TabContainer) -> void:
	var box := docks.page(tabs,"Scene",icon("GridToggle"))
	var bar := HFlowContainer.new()
	add(box,bar)
	bar.add_theme_constant_override("h_separation",2)
	var glyphs := {"select":"ToolSelect","pan":"ToolPan","move":"ToolMove","measure":"Ruler","route":"Route","via":"Via","copper":"Copper","zone":"Zone","edge":"Edge","silk":"Label"}
	for t in glyphs:
		if t=="route":
			add(bar,VSeparator.new())
		var caption: String = "Draw" if t=="silk" else t.capitalize() if t in ["route","zone","edge"] else ""
		var b := button(bar,caption,glyphs[t],set_tool.bind(t))
		b.toggle_mode = true
		tools[t] = b
	set_tool("move")
	add(bar,Control.new(),true)
	add_child(guides)
	guides.setup(self,bar)
	var toggles := {"show_grid":["Grid","Show grid"], "snap":["SnapGrid","Snap to grid"], "snap_points":["Snap","Snap to pads, vias and track endpoints"]}
	for key in toggles:
		var b := button(bar,"",toggles[key][0],func(): view[key]=not view[key]; view.queue_redraw(),toggles[key][1])
		b.toggle_mode = true
		b.button_pressed = view[key]
	for step in ["0.1","0.25","0.5","1.0"]:
		grid.add_item(step+" mm")
	grid.tooltip_text="Grid spacing in millimetres"
	grid.selected = docks.preferences.get_value("editor","grid",1)
	view.grid_mm = grid.get_item_text(grid.selected).to_float()
	grid.item_selected.connect(func(i): view.grid_mm=grid.get_item_text(i).to_float();view.queue_redraw())
	add(bar,grid)
	button(bar,"","ZoomLess",func(): view.magnify(0.8,view.size/2),"Zoom out")
	button(bar,"","ZoomMore",func(): view.magnify(1.25,view.size/2),"Zoom in   ·   Ctrl + right drag to frame an area")
	add(box,view,true,true)
	view.picked.connect(set_selection)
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
	button(dirs,"Footprint Library…","BoxMesh",library.open)
	for category in ["All footprints","Surface mount","Through hole"]:
		button(dirs,category,"Folder",populate_cards.bind(category))
	var scroll := ScrollContainer.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add(row,scroll,true,true)
	add(scroll,cards,false,true)
	scroll.resized.connect(refresh_cards)
	scroll.get_h_scroll_bar().value_changed.connect(func(_value): refresh_cards())
	add(docks.page(tabs,"Console",icon("Terminal")),console,true,true)
	console.scroll_following = true
	add(docks.page(tabs,"History",icon("History")),history,true,true)
	var rv := docks.page(tabs,"AI Review",icon("EditPivot"))
	var actions := HBoxContainer.new()
	add(rv,actions)
	button(actions,"Load plan…","Folder",open_plan)
	button(actions,"Discard","",clear_plan,"Clear the preview without changing the board")
	accept = button(actions,"Apply","Save",apply_review)
	accept.disabled = true
	add(rv,review,true,true)
	review.text = "Open a CLI plan created with pcb plan --output. Nothing is applied automatically."

func build_inspector(tabs: TabContainer) -> void:
	var tab := docks.page(tabs,"Inspector",icon("EditorInspector"))
	var scroll := ScrollContainer.new()
	add(tab,scroll,true,true)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var panels := VBoxContainer.new()
	add(scroll,panels,true,true)
	add(panels,routing,true,true)
	add(panels,zones,true,true)
	zones.setup(self)
	add(panels,edges,true,true)
	edges.setup(self)
	add(panels,silk,true,true)
	silk.setup(self)
	add(panels,props,true,true)
	add(props,selection_label,true)
	selection_label.clip_text = true
	selection_label.text = "  No selection"
	selection_label.custom_minimum_size.y = 25
	var fields := {"Transform":["X (mm)","Y (mm)","Rotation","Layer","Placement"],
		"Footprint":["Reference","Value","Package","UUID","Geometry"],"Electrical":["Pads","Nets","Checks"]}
	for heading in fields:
		var fold := FoldableContainer.new()
		fold.title = heading
		add(props,fold)
		var content := VBoxContainer.new()
		add(fold,content)
		if heading=="Transform":
			add(content,position_row)
			label(position_row,"  Coordinates").custom_minimum_size.x = 104
			position_mode.add_item("Active position")
			position_mode.add_item("Move by")
			position_mode.item_selected.connect(func(_i): refresh_coordinates())
			add(position_row,position_mode,true)
			var policy := HBoxContainer.new()
			add(content,policy)
			label(policy,"  Routing").custom_minimum_size.x=104
			placement_routing.add_item("Fixed")
			placement_routing.add_item("Reconnect")
			placement_routing.tooltip_text="Keep existing tracks and branches fixed. Reconnect adds verified local tracks as part of the same Undo step; unavailable paths leave the placement unchanged."
			add(policy,placement_routing,true)
		for key in fields[heading]:
			var row := HBoxContainer.new()
			add(content,row)
			label(row,"  "+key).custom_minimum_size.x = 104
			var input := LineEdit.new()
			input.editable = false
			if key in ["X (mm)","Y (mm)"]:
				input.text_submitted.connect(func(_s): submit_position())
			if key=="Rotation":
				input.text_submitted.connect(submit_angle)
			if key=="Value":
				input.text_submitted.connect(func(value):
					if view.movable and view.selection.size()==1 and value!=current.value:
						submit_batch([{"op":"setValue","id":current.id,"value":value}],revision))
			add(row,input,true)
			info[key]=input
		if heading=="Footprint":
			button(content,"Change footprint…","BoxMesh",library.change_package)
		if heading=="Electrical":
			button(content,"Assign pad nets…","ListSelect",net_editor.open)
		if heading=="Transform":
			add(props,arrange)
			arrange.anchor_changed.connect(change_anchor)
			arrange.preview_requested.connect(request_layout)
			arrange.apply_requested.connect(apply_layout)
			arrange.dismiss_requested.connect(dismiss_layout)
	label(props,"   Package Preview    ·    Simplified")
	preview.custom_minimum_size.y = 115
	preview.caption = false
	preview.renderer=portraits
	add_child(portraits)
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
	update_tool_keys()
	settings.confirmed.connect(func():
		var keys := {}
		for action in choices:
			var key: int = choices[action].get_selected_id()
			if key in keys.values():
				report("Duplicate shortcut. Preferences not changed.")
				return
			keys[action]=key
		shortcuts=keys
		update_tool_keys()
		save_settings())

func update_tool_keys() -> void:
	for tool in tools:
		var action: String=tool.capitalize()
		var key := OS.get_keycode_string(shortcuts[action])
		tools[tool].tooltip_text=("Edit tracks and vias" if tool=="copper" else action)+"   "+key
		if tool in routing.MODES: routing.rows[action].get_child(0).text="  "+key

func preferences() -> void:
	settings.popup_centered(Vector2i(390,330))

func save_settings() -> void:
	for action in shortcuts:
		docks.preferences.set_value("keys",action,shortcuts[action])
	docks.preferences.set_value("editor","grid",grid.selected)
	docks.save()

func about() -> void:
	var box := AcceptDialog.new()
	add_child(box)
	box.title="PCB Studio "+ProjectSettings.get_setting("application/config/version")
	box.dialog_text="KiCad 9 (20241229) • placement, routing, DRC, export and 3D preview.\nInternal DRC is partial. Use KiCad 9 for project rules.\nBuilt with Godot Engine 4.8 • see bundled licenses."
	box.popup_centered()
	box.visibility_changed.connect(func():
		if not box.visible: box.queue_free())

func set_tool(t: String) -> void:
	if not library.draft.is_empty(): library.cancel()
	if t=="via" and not routing.steps.is_empty():
		routing.insert_via()
		tools.via.button_pressed=false
		return
	cancel_placement_preview()
	view.cancel()
	view.tool=t
	if routing.is_inside_tree():
		routing.enter(t)
		zones.enter(t=="zone")
		edges.enter(t=="edge")
		silk.enter(t=="silk")
		props.visible=not routing.visible and not zones.visible and not edges.visible and not silk.visible
		if routing.visible or zones.visible or edges.visible or silk.visible:
			set_selection([])
			docks.focus("Inspector")
			view.grab_focus()
	for id in tools:
		tools[id].button_pressed = t==id

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if projects.visible or not projects.pending.is_empty():
		if event.ctrl_pressed and event.keycode==KEY_O and projects.pending.is_empty(): choose()
		return
	if library.visible or net_editor.visible: return
	if not library.draft.is_empty():
		if event.keycode==KEY_ESCAPE: library.cancel()
		return
	if not (event.ctrl_pressed or event.meta_pressed or event.alt_pressed or get_viewport().gui_get_focus_owner() is LineEdit):
		if event.keycode==KEY_HOME or event.keycode==shortcuts.Frame:
			frame_active(event.keycode==shortcuts.Frame)
			return
	if event.keycode==KEY_F5:
		toggle_sheet()
		return
	var page := active_page()
	if page=="Schematic" and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if circuit.key(event.keycode): return
		if not view.is_visible_in_tree() and event.keycode not in [KEY_F6,KEY_F7,KEY_F8]: return
	if event.keycode==KEY_F6:
		spatial.toggle()
		return
	if event.keycode==KEY_F8:
		exporter.show_panel()
		return
	if event.keycode==KEY_F7:
		drc.run()
		return
	if page=="3D Preview" and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if not view.is_visible_in_tree() and event.keycode!=KEY_ESCAPE: return
	if silk.visible and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if silk.key(event.keycode): return
	if edges.visible and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if edges.key(event.keycode): return
	if zones.visible and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if zones.key(event.keycode): return
	if routing.visible and not event.ctrl_pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		match event.keycode:
			KEY_ESCAPE:
				routing.cancel()
				return
			KEY_ENTER,KEY_KP_ENTER:
				if view.tool=="copper": routing.edit_item()
				else: routing.finish()
				return
			KEY_J:
				guides.focus_next()
				return
			KEY_SPACE:
				if view.tool=="route" and routing.bend.selected!=2:
					routing.bend.select(1-routing.bend.selected)
					view.queue_redraw()
				return
			KEY_DELETE:
				routing.delete_item()
				return
			KEY_BACKSPACE:
				routing.back()
				return
		if event.keycode==shortcuts.Via and not routing.steps.is_empty():
			routing.insert_via()
			return
	if event.keycode==KEY_ESCAPE:
		if not layout_request.is_empty() or not layout_plan.is_empty() or nudge_nm!=Vector2i.ZERO:
			cancel_placement_preview()
			report("Placement preview cancelled.")
			return
		if view.dragging.is_empty() and not view.zoom_box and not view.panning and not view.marquee and view.ruler.is_empty() and not get_viewport().gui_get_focus_owner() is LineEdit:
			set_selection([])
		view.cancel()
		get_viewport().gui_release_focus()
	elif event.ctrl_pressed:
		match event.keycode:
			KEY_A:
				if not get_viewport().gui_get_focus_owner() is LineEdit:
					set_selection(tree_items.keys())
			KEY_D:
				if not get_viewport().gui_get_focus_owner() is LineEdit: library.copy_selection()
			KEY_S: save()
			KEY_N: projects.open()
			KEY_O: choose()
			KEY_Z: travel("undo")
			KEY_Y: travel("redo")
	elif not get_viewport().gui_get_focus_owner() is LineEdit:
		if event.keycode==KEY_DELETE:
			library.delete_selection()
			return
		for action in shortcuts:
			if event.keycode==shortcuts[action]:
				match action:
					"Add": library.open()
					"Nets": net_editor.open()
					"Rotate": transform_parts("rotate",-90 if event.shift_pressed else 90)
					"Flip": transform_parts("flip")
					"Lock": toggle_lock()
					_: set_tool(action.to_lower())

func choose() -> void:
	picker.popup_centered_ratio(0.75)

func has_preview() -> bool:
	return circuit.busy() or net_editor.visible or not library.draft.is_empty() or not library.preview.is_empty() or silk.changed or not silk.preview.is_empty() or edges.changed or not edges.preview.is_empty() or zones.changed or not zones.preview.is_empty() or not routing.steps.is_empty() or not view.proposed.is_empty() or not routing.preview.is_empty() or not routing.chosen.is_empty() or not view.dragging.is_empty()

func open_board(path: String) -> void:
	if not client.pending.is_empty() and client.pending!="inspect":
		report("Finish the current operation first.")
		return
	if zones.busy:
		report("Wait for the current zone refill before switching boards.")
		return
	if exporter.busy:
		report("Finish or cancel the export before switching boards.")
		return
	if library.visible: library.close()
	if net_editor.visible: net_editor.close()
	library.confirm.hide()
	library.incoming.clear()
	exporter.clear()
	drc.close()
	spatial.clear()
	circuit.cancel()
	guides.reset()
	layout_waiting = false
	set_tool("move")
	zones.reset()
	edges.reset()
	silk.reset()
	board_path = path
	dirty = false
	current={}
	revision = -1
	view.board = {}
	view.cancel()
	view.reset_geometry()
	populate_cards()
	tree_items.clear()
	set_selection([])
	view.active_net = ""
	for input in info.values():
		input.text = ""
		input.editable = false
	hierarchy.clear()
	nets.clear()
	history.clear()
	preview.part = {}
	preview.queue_redraw()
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
	if command=="diff" and layout_waiting:
		layout_waiting = false
		if layout_request.is_empty():
			return
		if not response.ok:
			dismiss_layout()
			var reason := str(response.errors[0].message)
			report("Parts already in position." if reason=="empty transaction" else reason)
			return
		var resolved: Dictionary = response.data.plan
		if resolved.transaction!=layout_request or int(resolved.baseRevision)!=revision:
			dismiss_layout()
			report("Board changed. Preview the arrangement again.")
			return
		layout_request = ""
		layout_plan = resolved
		for change in response.data.changes:
			if change.has("afterZone") or change.has("afterMechanical"): continue
			view.proposed[change.id]=change.afterPose
		arrange.show_preview(view.proposed.size(),response.data.warnings)
		for warning in response.data.warnings:
			view.overlap[warning.id]=true
			view.overlap[warning.otherId]=true
		view.queue_redraw()
		report("Preview   ·   Apply to commit or Esc to cancel. Check clearances before saving.")
		return
	if not response.ok:
		if command in ["plan","apply"]:
			zones.pending=""
			if silk.pending!="":
				silk.pending=""
				silk.controls()
				silk.help.text=str(response.errors[0].message)
			if edges.pending!="":
				edges.pending=""
				edges.controls()
				edges.help.text=str(response.errors[0].message)
		report(str(response.errors[0].message))
		if command=="save": projects.saved(false)
		if command=="inspect":
			client.close()
			if revision<0: projects.fail(str(response.errors[0].message))
		elif command in ["diff","sync"]:
			review.text=str(response.errors[0].message)
		else:
			set_selection(view.selection.keys())
			client.send({"command":"inspect"})
		return
	var data: Dictionary = response.data
	match command:
		"inspect":
			if data.get("unchanged",false):
				return
			var first := revision<0
			if revision!=int(response.revision) and not layout_plan.is_empty():
				report("Board changed. Arrangement preview discarded.")
			revision=int(response.revision)
			dirty=data.dirty
			drc.invalidate(revision)
			if not routing.steps.is_empty() and routing.base!=revision and not routing_submitted:
				report("Board changed. Route draft cleared.")
			if not library.draft.is_empty() and library.base!=revision:
				library.cancel()
				report("Board changed. Placement cancelled.")
			var changed: bool=data.footprints.size()!=view.by_id.size() or data.footprints.any(func(fp): return not view.by_id.has(fp.id) or view.by_id[fp.id].package!=fp.package or view.by_id[fp.id].value!=fp.value)
			if net_editor.visible and net_editor.base!=revision:
				net_editor.close()
				report("Board changed. Net draft discarded. Reopen Net Editor to review the new revision.")
			var nets_changed: bool=first or view.board.nets!=data.nets
			if nets_changed:
				nets.clear()
				nets.add_item("All nets")
				nets.set_item_metadata(0,"")
				nets.select(0)
				for net in data.nets:
					if net.name!="" and net.id!="0":
						nets.add_item(net.name)
						nets.set_item_metadata(nets.item_count-1,net.id)
						if net.id==view.active_net: nets.select(nets.item_count-1)
				view.active_net=nets.get_item_metadata(nets.get_selected_items()[0])
			view.update(data,revision,first)
			portraits.geometry.reset(data)
			stack.refresh()
			circuit.refresh(first)
			rules.refresh(first)
			if changed or first:
				rebuild_tree()
				populate_cards()
			exporter.refresh(first)
			routing.refresh(nets_changed)
			guides.refresh()
			zones.refresh(first,nets_changed)
			edges.refresh(first)
			silk.refresh(first)
			routing_submitted=false
			if first:
				projects.remember(board_path)
				if not data.footprints.is_empty():
					select(data.footprints[0].id)
			else:
				set_selection(library.incoming if not library.incoming.is_empty() else view.selection.keys())
			library.incoming.clear()
			spatial.refresh()
			file_label.text=board_path.get_file()+("  *" if dirty else "")
			get_window().title=file_label.text+"   —   PCB Studio"
			version.text="rev %d   |   %d parts   ·   %d tracks   ·   %d vias" % [revision,data.footprints.size(),data.segments.size(),data.vias.size()]
			if data.zoneFillRequired: version.text+="   ·   Refill needed"
			history.clear()
			for entry in data.history.transactions:
				var change: Dictionary = entry.changes[0]
				var desc: String = change.op.capitalize()
				if entry.changes.any(func(c): return c.op!=change.op):
					desc = "Batch"
				var detail: String = change.ref if entry.changes.size()==1 else "%d changes" % entry.changes.size()
				var prefix := "" if history.item_count<int(data.history.cursor) else "Undone   "
				history.add_item(prefix+desc+"    "+detail+"    "+entry.transaction)
			if not pending_plan.is_empty() and int(pending_plan.baseRevision)!=revision:
				clear_plan()
				review.text="Revision conflict. Inspect and replan before applying."
			if first:
				report("PCB Studio %s   ·   F6   2D / 3D      %s   Route      %s   Via      %s   Copper      %s   Zone      %s   Edge      %s   Silk" % [ProjectSettings.get_setting("application/config/version"),OS.get_keycode_string(shortcuts.Route),OS.get_keycode_string(shortcuts.Via),OS.get_keycode_string(shortcuts.Copper),OS.get_keycode_string(shortcuts.Zone),OS.get_keycode_string(shortcuts.Edge),OS.get_keycode_string(shortcuts.Silk)])
				if dirty: report("Unsaved session restored. Use Projects → Recover copy to save a separate board.")
		"plan","diff","sync":
			if command=="sync" and data.get("unchanged",false):
				review.text="No part or connection changes to apply."
				return
			if command=="plan":
				client.send({"command":"apply","plan":data.plan})
				return
			pending_plan=data.plan
			accept.disabled=false
			review.text="Revision %d   ·   Limited checks only. Run DRC before use.\n" % revision
			var removals := PackedStringArray()
			var added := 0
			var pads := 0
			for change in data.changes:
				match change.op:
					"deleteFootprint": removals.append(change.ref)
					"addFootprint": added+=1
					"assignPadNet": pads+=1
			if not removals.is_empty():
				accept.text="Apply and remove %d" % removals.size()
				review.push_color(Color("ffac84"))
				review.add_text("Remove   "+", ".join(removals)+"\n")
				review.pop()
			if command=="sync":
				if added or not removals.is_empty(): docks.focus("Scene")
				review.add_text("Add %d   ·   Remove %d   ·   Assign %d pads   ·   Tracks, vias and zones keep their nets. Check placement and routing.\n" % [added,removals.size(),pads])
			var connections: Dictionary=data.get("connections",{}) if data.get("connections")!=null else {}
			if not connections.is_empty():
				review.add_text("Endpoint contacts: %d lost, %d gained, %d retained. Routing: %s.\n" % [connections.lost,connections.gained,connections.retained,connections.get("mode","fixed")])
				if not connections.complete: review.add_text("Connectivity impact is incomplete: "+connections.get("reason","unverified geometry")+"\n")
			view.proposed.clear()
			for warning in data.get("warnings",[]):
				review.add_text("Check pad bounds overlap   %s / %s\n" % [warning.ref,warning.otherRef])
			for change in data.changes:
				if change.has("afterNet"):
					var before=change.get("beforeName",change.beforeNet)
					var after=change.get("afterName",change.afterNet)
					var target: String=change.ref if change.op=="assignPadNet" else "Net "+change.id
					review.add_text("%s    %s    %s → %s\n" % [change.op.capitalize(),target,before if before else "—",after if after else "—"])
					continue
				if change.has("afterFootprint"):
					library.preview.append(change)
					if change.op=="replaceFootprint": review.add_text("Replace "+change.beforeFootprint.package+". Tracks stay in place. Recheck routing.\n")
					var fp=change.afterFootprint if change.afterFootprint!=null else change.beforeFootprint
					review.add_text("%s   %s   %s   %s   %s\n" % [change.op.capitalize(),fp.ref,fp.package,fp.value,describe(fp)])
					view.queue_redraw()
					continue
				if change.op=="setStackup":
					review.add_text("Layer stack    %d layers    %.6f mm\n" % [change.afterStack.layers.size(),float(change.afterStack.total)/1e6])
					continue
				if change.op=="setSheet":
					review.add_text("Sheet    "+change.afterRecord.name+"\n")
					continue
				if change.has("collection"):
					review.add_text("%s    %s    %s\n" % [change.op.capitalize(),change.ref,JSON.stringify(change.afterRecord)])
					continue
				if change.op=="setValue":
					var original: String=view.by_id[change.id].value
					review.add_text("%s    %s → %s\n" % [change.ref,original,change.afterPose.get("value",original)])
					continue
				if change.has("afterClasses") or change.op=="moveSymbol":
					var detail: String=str(View.mm(change.afterSymbol))+" mm" if change.op=="moveSymbol" else JSON.stringify(change.afterClasses.get(change.id,{}))
					review.add_text("%s    %s   %s\n" % [change.op,change.ref,detail])
					continue
				if change.has("afterSilk") or change.op=="moveReference":
					silk.preview.append(change)
					var detail := ""
					if change.op=="moveReference": detail="local mm  %s → %s" % [View.mm(change.beforeLocal),View.mm(change.afterLocal)]
					else:
						var item=change.afterSilk if change.afterSilk!=null else change.beforeSilk
						detail="%s   %s" % [item.layer,item.get("text",item.id)]
					review.add_text("%s   %s   %s\n" % [change.op,change.ref,detail])
					view.queue_redraw()
					continue
				if change.has("afterMechanical"):
					edges.preview.append(change)
					review.add_text("%s   %s   %s\n" % [change.op,change.ref,change.id])
					view.queue_redraw()
					continue
				if change.has("afterZone"):
					zones.preview.append(change)
					var z=change.beforeZone if change.afterZone==null else change.afterZone
					review.add_text("%s   %s   %s  %s  ·  %d corners  ·  %s mm gap\n" % [change.op,change.id,zones.net_name(z.net),z.layer,z.points.size(),float(z.clearance)/1e6])
					continue
				if change.has("afterCopper"):
					routing.preview.append(change)
					review.add_text("%s   %s   %s → %s\n" % [change.op,change.id,describe_copper(change.beforeCopper),describe_copper(change.afterCopper)])
					continue
				review.add_text("%s %s    %s → %s\n" % [change.op.capitalize(),change.ref,describe(change.beforePose),describe(change.afterPose)])
				view.proposed[change.id]=change.afterPose
			if not routing.preview.is_empty() and not routing.steps.is_empty():
				routing.cancel()
				docks.focus("AI Review")
				report("Review the route and displaced tracks. Apply or Discard.")
			set_selection(view.proposed.keys())
		_:
			if command=="save": projects.saved(true)
			if command=="apply":
				zones.after_apply(response)
				for change in data.get("changes",[]):
					if change.get("afterFootprint")!=null: library.incoming.append(change.id)
			routing_submitted=command=="apply" and not routing.steps.is_empty()
			clear_plan()
			var impact: Dictionary=data.get("connections",{}) if data.get("connections")!=null else {}
			if not impact.is_empty() and int(impact.lost)>0:
				console.append_text("Placement: %d direct endpoint contacts opened. %s; recheck DRC.\n" % [impact.lost,"Local reconnect tracks added" if impact.get("mode")=="repair" else "Existing tracks kept fixed"])
			report(command.capitalize()+"   ·   revision "+str(int(response.revision))+"   ·   Recheck DRC before use.")
			if not data.get("warnings",[]).is_empty():
				var warning: Dictionary=data.warnings[0]
				report("Check pad bounds overlap   %s / %s   ·   Run DRC before use." % [warning.ref,warning.otherRef])
			client.send({"command":"inspect"})

func _process(delta: float) -> void:
	if nudge_nm!=Vector2i.ZERO and Time.get_ticks_msec()>=nudge_deadline:
		commit_nudge()
	poll+=delta
	if poll>0.45 and revision>=0 and client.pending=="":
		poll=0
		client.send({"command":"inspect","since":revision,"dirty":dirty})

func describe_copper(item) -> String:
	if item==null: return "—"
	if item.kind=="via":
		return "via %s mm   Ø %.6f / %.6f mm   net %s" % [View.mm(item.position),float(item.size)/1e6,float(item.drill)/1e6,item.net]
	return "%s   %s to %s mm   %.6f mm   net %s" % [item.layer,View.mm(item.start),View.mm(item.end),float(item.width)/1e6,item.net]

func describe(pose: Dictionary) -> String:
	return "%s mm  %s°  %s  %s" % [View.mm(pose.position),pose.angle,pose.layer,"Locked" if pose.locked else "Unlocked"]

func sync_from_tree() -> void:
	tree_queued = false
	var ids := view.selection.duplicate()
	for id in tree_items:
		if tree_items[id].is_selected(0):
			ids[id] = true
		else:
			ids.erase(id)
	if circuit.active() and ids.size()==1: circuit.reveal(ids.keys()[0])
	set_selection(ids.keys())

func rebuild_tree() -> void:
	tree_items.clear()
	hierarchy.clear()
	var root := hierarchy.create_item()
	if view.board.is_empty():
		return
	var groups := {}
	for fp in view.board.footprints:
		if not search.text.is_empty() and (fp.ref+" "+fp.value+" "+fp.package).findn(search.text)<0:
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
		tree_items[fp.id]=item
	if not search.text.is_empty():
		set_selection(view.selection.keys().filter(func(id): return tree_items.has(id)))
	else:
		sync_tree()

func sync_tree() -> void:
	syncing = true
	for id in tree_items:
		var item: TreeItem = tree_items[id]
		var fp: Dictionary = view.by_id[id]
		item.set_icon(0,icon("Lock" if fp.locked else "BoxMesh"))
		item.set_text(0,fp.ref+"    "+fp.value+("   [B]" if fp.layer=="B.Cu" else ""))
		if id in view.selection and not item.is_selected(0):
			item.select(0)
		elif not id in view.selection and item.is_selected(0):
			item.deselect(0)
		item.set_selectable(0,view.visible_part(fp))
	syncing = false

func populate_cards(category := "All footprints") -> void:
	card_ids.clear()
	for fp in view.board.get("footprints",[]):
		var holes: bool=not fp.pads.is_empty() and fp.pads[0].kind=="thru_hole"
		if (category=="Through hole" and not holes) or (category=="Surface mount" and holes): continue
		card_ids.append(fp.id)
	cards.custom_minimum_size.x=card_ids.size()*CARD_WIDTH
	cards.get_parent().scroll_horizontal=0
	refresh_cards()

# Recycle the visible thumbnails instead of resizing thousands of controls per drag.
func refresh_cards() -> void:
	var scroll := cards.get_parent() as ScrollContainer
	var first := floori(float(scroll.scroll_horizontal)/CARD_WIDTH)
	var count := mini(card_ids.size()-first,ceili(scroll.size.x/CARD_WIDTH)+1)
	while cards.get_child_count()<count:
		var card := Package.new()
		card.renderer=portraits
		card.chosen.connect(select)
		cards.add_child(card)
		card.set_anchors_and_offsets_preset(PRESET_LEFT_WIDE)
		card.offset_right=CARD_WIDTH-2
	for i in cards.get_child_count():
		var card := cards.get_child(i) as Package
		card.visible=i<count
		if not card.visible: continue
		var id: String=card_ids[first+i]
		card.position.x=(first+i)*CARD_WIDTH
		card.part=view.by_id[id]
		card.selected=id in view.selection
		card.tooltip_text=Package.description(card.part)
		card.queue_redraw()

func select(id: String) -> void:
	if circuit.active() and view.by_id.has(id): circuit.reveal(id)
	if view.by_id.has(id) and not view.visible_part(view.by_id[id]):
		report("Part hidden by layer or net filter.")
		return
	set_selection([id])

func set_selection(ids: Array) -> void:
	ids=view.group_selection(ids)
	if (routing.visible or zones.visible or edges.visible or silk.visible) and not ids.is_empty():
		set_tool("move")
	cancel_placement_preview()
	view.cancel()
	view.selection.clear()
	view.selected = ""
	current = {}
	var locked := 0
	var can_edit := true
	var can_flip := true
	var can_lock := true
	var pads := 0
	var net_ids := {}
	var layers := {}
	var angles := {}
	var can_rotate := true
	var geometry_issues := PackedStringArray()
	var check_reasons := PackedStringArray()
	for id in ids:
		if not view.by_id.has(id) or not view.visible_part(view.by_id[id]):
			continue
		var fp: Dictionary = view.by_id[id]
		view.selection[id] = true
		view.selected = id
		current = fp
		locked += int(fp.locked)
		can_edit = can_edit and fp.movable
		can_rotate = can_rotate and fp.get("rotatable",fp.movable)
		var issue := view.Geometry.issues(fp)
		if issue!="": geometry_issues.append(fp.ref+": "+issue)
		if not fp.get("capabilities",{}).get("internalDrc",{}).get("supported",true): check_reasons.append(fp.ref+": requires KiCad DRC")
		can_flip = can_flip and fp.flippable
		can_lock = can_lock and fp.lockable
		layers[fp.layer] = true
		angles[fp.angle] = true
		pads += fp.pads.size()
		for pad in fp.pads:
			if pad.net!="" and pad.net!="0":
				net_ids[pad.net]=true
	var count := view.selection.size()
	var multi := count>1
	view.movable = can_edit and count>0
	for id in view.selection:
		for group_id in view.by_id[id].get("groups",[]):
			var group: Dictionary=view.board.get("groups",{}).get(group_id,{})
			if group.get("supported",false) and not group.members.all(func(member): return member in view.selection): view.movable=false
	pivot.disabled = not multi
	position_row.visible = multi
	arrange.update_selection(view.selection.keys(),view.by_id,view.movable)
	actions.left.disabled = not view.movable or not can_rotate
	actions.right.disabled = not view.movable or not can_rotate
	actions.flip.disabled = not view.movable or not can_flip
	actions.lock.disabled = count==0 or not can_lock
	all_locked = count>0 and locked==count
	actions.lock.text = "Unlock" if all_locked else "Lock"
	actions.lock.icon = icon(actions.lock.text)
	actions.lock.tooltip_text = actions.lock.text+" all selected parts   "+OS.get_keycode_string(shortcuts.Lock)
	actions.flip.tooltip_text = "Flip left/right and swap sides   "+OS.get_keycode_string(shortcuts.Flip)
	actions.left.tooltip_text = "Rotate +90°   "+OS.get_keycode_string(shortcuts.Rotate)
	actions.right.tooltip_text = "Rotate −90°   Shift+"+OS.get_keycode_string(shortcuts.Rotate)
	selection_label.text = "  No selection"
	var values := {}
	if count:
		selection_label.text = "  %d selected    ·    Active  %s" % [count,current.ref] if multi else "  "+current.ref+"    "+current.value
		values = {"Reference":current.ref,"Value":current.value,"Package":current.package,"UUID":current.id,
			"Layer":current.layer if layers.size()==1 else "Mixed","Rotation":current.angle+"°" if angles.size()==1 else "Mixed",
			"Pads":str(pads),"Nets":str(net_ids.size()),"Placement":"Editable" if can_edit else "Read only",
			"X (mm)":"","Y (mm)":""}
		values.Geometry="Complete" if geometry_issues.is_empty() else "Incomplete · inspect reasons"
		values.Checks="Internal subset + KiCad" if check_reasons.is_empty() else "KiCad required"
		if locked:
			values.Placement = "Locked" if all_locked else "%d of %d locked" % [locked,count]
		if multi:
			for key in ["Value","Package","UUID"]:
				values[key]="—"
			values.Reference=", ".join(view.selection.keys().map(func(id): return view.by_id[id].ref))
	for key in info:
		info[key].text=values.get(key,"")
		info[key].tooltip_text=info[key].text
		info[key].editable=view.movable and (key in ["X (mm)","Y (mm)"] or (key=="Rotation" and can_rotate and not multi) or (key=="Value" and not multi))
	info.Geometry.tooltip_text="Curves tessellated within 250 nm plus rounding" if geometry_issues.is_empty() else "\n".join(geometry_issues)
	info.Checks.tooltip_text="\n".join(check_reasons)
	refresh_coordinates()
	circuit.queue_redraw()
	preview.tooltip_text=Package.description(current)
	preview.part=current
	preview.queue_redraw()
	refresh_cards()
	sync_tree()
	view.queue_redraw()
	spatial.refresh()

func submit_angle(text: String) -> void:
	if view.movable and current.get("rotatable",true) and view.selection.size()==1:
		submit_batch([{"op":"rotate","id":current.id,"angle":text.strip_edges().trim_suffix("°")}],revision)

func change_anchor(id: String) -> void:
	var ids := view.selection.keys()
	if id in ids:
		ids.erase(id)
		ids.append(id)
		set_selection(ids)

func refresh_coordinates() -> void:
	if current.is_empty():
		return
	var relative := position_row.visible and position_mode.selected==1
	for i in 2:
		var field: LineEdit = info[["X (mm)","Y (mm)"][i]]
		field.text = "0" if relative else "%.6f" % (float(current.position[i])/1e6)
		field.tooltip_text = "Offset for the whole selection in mm" if relative else "Position of "+current.ref+" in mm"

func submit_position() -> void:
	if not view.movable:
		return
	var x: String = info["X (mm)"].text.strip_edges()+"mm"
	var y: String = info["Y (mm)"].text.strip_edges()+"mm"
	var ids := view.selection.keys()
	if ids.size()==1:
		submit_batch([{"op":"move","id":current.id,"x":x,"y":y}],revision)
	elif position_mode.selected==1:
		submit_batch([{"op":"translate","ids":ids,"dx":x,"dy":y}],revision)
	else:
		submit_batch([{"op":"translate","ids":ids,"pivotId":current.id,"x":x,"y":y}],revision)

func dismiss_layout() -> void:
	if not layout_plan.is_empty() or not layout_request.is_empty():
		layout_plan = {}
		layout_request = ""
		view.proposed.clear()
		view.overlap.clear()
		arrange.show_preview(0)
		view.queue_redraw()

func cancel_placement_preview() -> void:
	dismiss_layout()
	if nudge_nm!=Vector2i.ZERO:
		nudge_nm=Vector2i.ZERO
		view.proposed.clear()
		view.queue_redraw()

func request_layout(op: Dictionary) -> void:
	if not view.movable or layout_waiting:
		return
	get_viewport().gui_release_focus()
	clear_plan()
	var tx := Crypto.new().generate_random_bytes(16).hex_encode()
	var plan := {"transaction":tx,"baseRevision":revision,"boardId":view.board.boardId,"operations":[op]}
	add_placement_policy(plan)
	if client.send({"command":"diff","plan":plan}):
		layout_request = tx
		layout_waiting = true
	else:
		report("Session busy. Could not preview arrangement.")

func apply_layout() -> void:
	if layout_plan.is_empty():
		return
	if client.send({"command":"apply","plan":layout_plan}):
		dismiss_layout()
	else:
		report("Session busy. Arrangement was not submitted.")

# Capture arrows only over the board. A short burst is a single undo step.
func _input(event: InputEvent) -> void:
	if projects.visible or not projects.pending.is_empty() or library.visible or net_editor.visible or not library.draft.is_empty(): return
	if not event is InputEventKey or not event.pressed or event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if event.shift_pressed and event.keycode==KEY_SPACE and not (focus is LineEdit or focus is TextEdit):
		get_viewport().set_input_as_handled()
		if not event.echo: maximize_view()
		return
	if event.keycode not in [KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN]:
		return
	if (focus!=null and focus!=view) or not view.is_visible_in_tree() or view.tool not in ["move","select"]:
		return
	if not view.dragging.is_empty() or view.marquee or view.zoom_box or view.panning or view.selection.is_empty():
		return
	get_viewport().set_input_as_handled()
	if not view.movable:
		report("Selection contains locked or unsupported parts. Placement unchanged.")
		return
	if not layout_plan.is_empty() or layout_waiting or not accept.disabled or client.pending not in ["","inspect"]:
		report("Finish the current operation before nudging.")
		return
	var direction: Vector2i = {KEY_LEFT:Vector2i.LEFT,KEY_RIGHT:Vector2i.RIGHT,KEY_UP:Vector2i.UP,KEY_DOWN:Vector2i.DOWN}[event.keycode]
	var step := 10000 if event.shift_pressed else roundi(view.grid_mm*1e6)
	nudge_nm += direction*step
	nudge_deadline = Time.get_ticks_msec()+160
	view.proposed.clear()
	if nudge_nm!=Vector2i.ZERO:
		for id in view.selection:
			var part: Dictionary = view.by_id[id]
			view.proposed[id] = {"position":[str(int(part.position[0])+nudge_nm.x),str(int(part.position[1])+nudge_nm.y)],"angle":part.angle}
	view.queue_redraw()

func commit_nudge() -> void:
	move(view.selection.keys(),nudge_nm.x,nudge_nm.y,revision)

func move(ids: Array, dx: int, dy: int, base: int) -> void:
	var op := {"dx":str(dx)+"nm","dy":str(dy)+"nm"}
	if ids.size()==1:
		op.op="move"
		op.id=ids[0]
	else:
		op.op="translate"
		op.ids=ids
	submit_batch([op],base)

func toggle_lock() -> void:
	if not actions.lock.disabled:
		transform_parts("unlock" if all_locked else "lock")

func transform_parts(kind: String, degrees := 0) -> void:
	if current.is_empty():
		return
	if kind in ["rotate","flip"] and (not view.movable or ((kind=="flip" and actions.flip.disabled) or (kind=="rotate" and actions.left.disabled))):
		report("Selection contains locked or unsupported parts. Placement unchanged.")
		return
	view.cancel()
	var ops := []
	for id in view.selection:
		var op := {"op":kind,"id":id}
		if kind=="rotate":
			op.degrees=str(degrees)
		if kind in ["rotate","flip"] and view.selection.size()>1 and pivot.selected==0:
			op.pivotId=view.selected
		ops.append(op)
	submit_batch(ops,revision)

func add_placement_policy(plan: Dictionary) -> void:
	if plan.operations.any(func(op): return op.op in ["move","rotate","flip","translate","align","distribute","replaceFootprint"]):
		plan.placementRouting="repair" if placement_routing.selected==1 else "fixed"
		plan.repairClearance=drc.gap.text.strip_edges()+"mm"

func submit_batch(ops: Array, base: int, assist := 0) -> bool:
	cancel_placement_preview()
	var transaction := Crypto.new().generate_random_bytes(16).hex_encode()
	var plan := {"transaction":transaction,"baseRevision":base,"operations":ops}
	add_placement_policy(plan)
	if assist:
		plan.routing="shove" if assist==2 else "avoid"
		plan.clearance=drc.gap.text.strip_edges()+"mm"
	if not client.send({"command":"diff" if assist else "plan","plan":plan}):
		report("Session busy. Edit was not submitted.")
		return false
	return true

func travel(action: String) -> void:
	cancel_placement_preview()
	if revision<0:
		return
	var transaction = view.board.history[action]
	if transaction==null:
		report("Nothing to "+action)
	elif not client.send({"command":action,"transaction":transaction,"revision":revision}):
		report("Session busy. History was not changed.")

func save() -> void:
	if projects.saving: return
	if circuit.busy():
		report("Finish or cancel the schematic edit first.")
		return
	if not library.draft.is_empty():
		report("Finish or cancel placement first.")
		return
	if silk.changed:
		report("Apply or cancel the silk draft before saving.")
		return
	if edges.changed:
		report("Finish the outline draft before saving.")
		return
	if zones.changed or zones.busy or not zones.scheduled.is_empty():
		report("Finish the zone draft or wait for refill before saving.")
		return
	if not routing.steps.is_empty():
		report("Finish or cancel the current route before saving.")
		return
	if not layout_request.is_empty() or not layout_plan.is_empty() or nudge_nm!=Vector2i.ZERO:
		report("Finish the placement preview before saving.")
		return
	if revision>=0 and not client.send({"command":"save","revision":revision}):
		report("Session busy. Save was not submitted.")

func clear_plan() -> void:
	library.preview.clear()
	edges.preview.clear()
	silk.preview.clear()
	zones.preview.clear()
	routing.preview.clear()
	view.queue_redraw()
	cancel_placement_preview()
	pending_plan={}
	accept.text="Apply"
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
	if not rendering: save_settings()

func smoke() -> void:
	for i in 500:
		await get_tree().create_timer(0.05).timeout
		if revision>=0:
			break
	if revision<0:
		push_error(status.text)
		get_tree().quit(1)
		return
	if view.board.footprints.size()>=3:
		set_selection([view.board.footprints[1].id,view.board.footprints[2].id,view.board.footprints[0].id])
		if OS.get_cmdline_user_args().has("--arrange-preview"):
			arrange.align_selection("y","origin")
	if OS.get_cmdline_user_args().has("--route-preview") and routing.net.item_count>1:
		set_tool("route")
		routing.net.select(1)
		for pos in [Vector2(16.5,11),Vector2(12,8),Vector2(8,8),Vector2(8,14)]:
			routing.nearest(view.screen(pos))
			routing.extend_route(pos==Vector2(8,8))
		routing.nearest(view.screen(Vector2(18,22)))
	if OS.get_cmdline_user_args().has("--export-preview"):
		set_selection([])
		set_tool("select")
		exporter.show_panel()
		var folder := OS.get_environment("PCB_EXPORT_PREVIEW")
		if not folder.is_empty():
			exporter.folder.text=folder
			exporter.run()
			for i in 1000:
				await get_tree().create_timer(0.05).timeout
				if not exporter.busy: break
			if exporter.result.is_empty():
				push_error(exporter.message.text)
				get_tree().quit(1)
				return
	if OS.get_cmdline_user_args().has("--drc-preview"):
		set_tool("select")
		set_selection([])
		drc.gap.text="0.25"
		drc.run()
		for i in 160:
			await get_tree().create_timer(0.05).timeout
			if not drc.busy: break
		if drc.rows.is_empty():
			push_error(drc.status.text)
			get_tree().quit(1)
			return
		for row in drc.rows:
			if row.get_text(1).begins_with("U1.1 "):
				row.select(0)
				drc.tree.scroll_to_item(row,true)
				break
	if OS.get_cmdline_user_args().has("--projects-preview"):
		docks.focus("Inspector")
		docks.focus("Project")
		projects.open()
		projects.location.text=board_path.get_base_dir()
		projects.name_input.text="Sensor Hub"
		projects.validate()
	if OS.get_cmdline_user_args().has("--nets-preview"):
		docks.focus("Scene")
		docks.focus("Project")
		docks.focus("Inspector")
		set_selection([view.board.footprints[0].id])
		net_editor.open()
		net_editor.name_input.text="LED_CTRL"
		net_editor.save_name(true)
		var row := net_editor.matrix.get_root().get_first_child()
		row.select(0)
		row.get_next().select(0)
		net_editor.set_pads(net_editor.active)
	if OS.get_cmdline_user_args().has("--library-preview"):
		docks.focus("Scene")
		docks.focus("Project")
		docks.focus("Inspector")
		await get_tree().process_frame
		view.fit()
		library.search.text="SOIC-8_"
		library.open()
		for i in 300:
			if not library.part.is_empty(): break
			await get_tree().create_timer(0.02).timeout
	if OS.get_cmdline_user_args().has("--silk-preview"):
		docks.focus("Scene")
		docks.focus("Project")
		set_tool("silk")
		guides.toggle.button_pressed=false
		for item in view.board.silk.values():
			if item.kind=="text" and item.layer=="F.SilkS" and item.text.begins_with("ORBIT"):
				silk.select_item(item.id)
				break
	if OS.get_cmdline_user_args().has("--edge-preview"):
		docks.focus("Scene")
		docks.focus("Project")
		set_tool("edge")
		guides.toggle.button_pressed=false
	if OS.get_cmdline_user_args().has("--zones-preview"):
		docks.focus("Scene")
		docks.focus("Project")
		set_tool("zone")
	if OS.get_cmdline_user_args().has("--guides-preview"):
		set_selection([])
		docks.focus("Nets")
		docks.focus("Project")
		var preview_net := 0 if view.board.zones>0 else 2
		nets.select(preview_net)
		nets.item_selected.emit(preview_net)
		set_tool("route")
		routing.net.select(2)
		routing.bend.select(2)
		routing.nearest(view.screen(Vector2(6,7)))
		routing.extend_route(false)
		routing.nearest(view.screen(Vector2(12,7)))
		routing.extend_route(false)
		routing.nearest(view.screen(Vector2(19,13.25)))
		for i in 120:
			if not guides.links.is_empty() and not guides.hits.is_empty(): break
			await get_tree().process_frame
		print("Ratsnest ",guides.links.size()," clearance hits ",guides.hits.size())
	if OS.get_cmdline_user_args().has("--circuit-preview"):
		docks.focus("Schematic")
		docks.focus("Rules")
		docks.focus("Project")
		set_selection([])
		if rules.picker.item_count>1:
			rules.picker.select(1)
			rules.choose(1)
		circuit.fit.call_deferred()
	if OS.get_cmdline_user_args().has("--3d-preview"):
		docks.focus("Inspector")
		docks.focus("Project")
		set_selection([view.board.footprints[0].id])
		docks.focus("3D Preview")
		await get_tree().process_frame
		await get_tree().process_frame
		if spatial.assembly==null or spatial.assembly.packages.is_empty():
			push_error("3D assembly missing")
			get_tree().quit(1)
			return
		if OS.get_cmdline_user_args().has("--bare-preview"): spatial.flags.Parts.button_pressed=false
		if OS.get_cmdline_user_args().has("--back-preview"): spatial.preset(Vector2(180,-90))
	await get_tree().create_timer(0.5).timeout
	if DisplayServer.get_name()!="headless":
		get_viewport().get_texture().get_image().save_png(OS.get_environment("PCB_SCREENSHOT"))
	print("Connected: ",view.board.footprints.size()," footprints, revision ",revision)
	docks.float_page(docks.pages["History"])
	await get_tree().process_frame
	docks.reset()
	get_tree().quit()
