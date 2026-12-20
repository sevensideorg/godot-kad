extends RefCounted

# Each profile selects its visible pages and folds the other peripheral docks.
const PROFILES := {
	"Default":[],
	"PCB Design":["Hierarchy","Scene","Inspector"],
	"Schematic":["Hierarchy","Schematic","ERC","Inspector"],
	"Routing":["Layers","Scene","Rules"],
	"Review":["Nets","Scene","DRC","Finding"],
	"3D Review":["3D Preview","Inspector"]
}

var owner: Control
var groups := {}
var pages := {}
var origins := {}
var detached := {}
var away := {}
var defaults := {}
var maximized: TabContainer
var window_menu: PopupMenu
var preferences := ConfigFile.new()
var settings_path := "user://headless-layout.cfg" if DisplayServer.get_name()=="headless" else "user://layout.cfg"

func _init(root: Control) -> void:
	owner = root
	preferences.load(settings_path)

func group(parent: SplitContainer, key: String) -> TabContainer:
	var host := MarginContainer.new()
	parent.add_child(host)
	if key=="Workspace":
		host.custom_minimum_size=Vector2(480,300)
		host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var tabs := TabContainer.new()
	tabs.name = key
	tabs.drag_to_rearrange_enabled = true
	tabs.tabs_rearrange_group = 1
	tabs.add_theme_color_override("drop_mark_color",Color("62a4e8"))
	host.add_child(tabs)
	groups[key] = tabs
	var bar := tabs.get_tab_bar()
	# Keep the overflow arrows and menu accessible in a 160 px dock.
	tabs.add_theme_constant_override("side_margin",0)
	tabs.add_theme_constant_override("icon_separation",3)
	var header := Theme.new()
	header.set_stylebox("normal","Button",StyleBoxEmpty.new())
	bar.get_parent().theme=header
	bar.gui_input.connect(func(event):
		if double_click(event) and bar.get_tab_idx_at_point(event.position)>=0:
			maximize(tabs))
	bar.tab_close_pressed.connect(func(i): close(tabs.get_tab_control(i)))
	var popup := PopupMenu.new()
	tabs.add_child(popup)
	popup.add_item("Maximize / Restore",0)
	if key!="Workspace": popup.add_item("Collapse panel",1)
	popup.add_item("Float current tab",2)
	popup.add_item("Close current tab",3)
	popup.add_separator()
	popup.add_item("Reset layout",4)
	popup.id_pressed.connect(func(id):
		var box := tabs.get_current_tab_control()
		match id:
			0: maximize(tabs)
			1: collapse(tabs,true)
			2: if box: float_page(box)
			3: if box: close(box)
			4: reset()
	)
	tabs.set_popup(popup)
	return tabs

static func double_click(event: InputEvent) -> bool:
	return event is InputEventMouseButton and event.pressed and event.double_click and event.button_index==MOUSE_BUTTON_LEFT

func bind_split(split: SplitContainer, tabs: TabContainer, minimum: int, initial: int) -> void:
	var host := tabs.get_parent() as MarginContainer
	var first := host==split.get_child(0)
	var offset := initial*(1 if first else -1)
	defaults[tabs.name]=Vector2i(minimum,offset)
	var reopen := Button.new()
	reopen.text="▴   Expand" if split.vertical else ("›" if first else "‹")
	if not split.vertical: reopen.add_theme_font_size_override("font_size",18)
	reopen.tooltip_text="Expand " + tabs.name
	reopen.focus_mode=Control.FOCUS_NONE
	reopen.pressed.connect(collapse.bind(tabs,false))
	host.add_child(reopen)
	var handle := split.get_drag_area_controls()[0] as Control
	handle.tooltip_text="Drag to resize · Double-click to reset"
	var stripe := ColorRect.new()
	stripe.color=Color("62a4e8")
	stripe.mouse_filter=Control.MOUSE_FILTER_IGNORE
	handle.add_child(stripe)
	stripe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stripe.set_offset(SIDE_TOP if split.vertical else SIDE_LEFT,3)
	stripe.set_offset(SIDE_BOTTOM if split.vertical else SIDE_RIGHT,-3)
	stripe.hide()
	handle.mouse_entered.connect(stripe.show)
	handle.mouse_exited.connect(stripe.hide)
	handle.gui_input.connect(func(event):
		if double_click(event): split.split_offsets=PackedInt32Array([offset]))

func collapse(tabs: TabContainer, folded: bool) -> void:
	if not defaults.has(tabs.name): return
	if maximized: maximize(null)
	var host := tabs.get_parent() as MarginContainer
	var split := host.get_parent() as SplitContainer
	split.collapsed=folded
	tabs.visible=not folded
	host.get_child(1).visible=folded
	host.custom_minimum_size[int(split.vertical)]=28 if folded else defaults[tabs.name].x

func maximize(tabs: TabContainer) -> void:
	maximized=null if maximized==tabs else tabs
	# Hide siblings along the path without moving pages or changing split offsets.
	for group_tabs in groups.values():
		var node: Node=group_tabs.get_parent()
		while node.get_parent() is SplitContainer:
			node.visible=not maximized or node.is_ancestor_of(maximized)
			node=node.get_parent()

func page(tabs: TabContainer, title: String, icon: Texture2D) -> VBoxContainer:
	# Keep wide controls accessible without changing the split when switching tabs.
	var scroll := ScrollContainer.new()
	scroll.name=title
	scroll.set_meta("icon",icon)
	tabs.add_child(scroll)
	tabs.set_tab_icon(tabs.get_tab_count()-1,icon)
	pages[title]=scroll
	origins[title]=String(tabs.name)
	window_menu.add_item(title)
	var box := VBoxContainer.new()
	box.name=title
	owner.add(scroll,box,true,true)
	return box

func dock(box: Control, tabs: TabContainer) -> void:
	var id := String(box.name)
	if box.get_parent()!=tabs: box.reparent(tabs)
	if detached.has(id):
		detached[id].queue_free()
		detached.erase(id)
	away.erase(id)
	var index := tabs.get_tab_idx_from_control(box)
	tabs.set_tab_icon(index,box.get_meta("icon"))
	tabs.current_tab=index
	box.show()

func close(box: Control) -> void:
	if maximized: maximize(null)
	away[String(box.name)]=String(box.get_parent().name)
	box.hide()
	box.reparent(owner)

func float_page(content: Control) -> void:
	var id := String(content.name)
	if detached.has(id): return
	if maximized: maximize(null)
	var box: Control=pages[id]
	away[id]=String(box.get_parent().name)
	var window := Window.new()
	window.title = "PCB Studio  ·  " + id
	window.size = Vector2i(500,420)
	window.min_size = Vector2i(260,160)
	window.theme = owner.theme
	owner.add_child(window)
	window.close_requested.connect(func():
		dock(box,groups[away[id]])
		focus(id))
	detached[id] = window
	box.reparent(window)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.show()
	window.show()

func focus(id: String) -> void:
	if detached.has(id):
		detached[id].grab_focus()
		return
	if away.has(id): dock(pages[id],groups[away[id]])
	var tabs: TabContainer = pages[id].get_parent()
	if maximized and maximized!=tabs: maximize(null)
	if not tabs.visible: collapse(tabs,false)
	tabs.current_tab = tabs.get_tab_idx_from_control(pages[id])

func save() -> void:
	capture(preferences)
	preferences.save(settings_path)

func capture(state: ConfigFile) -> void:
	for key in groups:
		var titles := []
		var tabs: TabContainer = groups[key]
		for i in tabs.get_tab_count():
			titles.append(String(tabs.get_tab_control(i).name))
		state.set_value("tabs",key,titles)
		state.set_value("active",key,tabs.current_tab)
		if defaults.has(key):
			var split := tabs.get_parent().get_parent() as SplitContainer
			state.set_value("split",key,split.split_offsets[0])
			state.set_value("folded",key,split.collapsed)
	state.set_value("tabs","floating",detached.keys())
	state.set_value("tabs","away",away)
	var windows := {}
	for title in detached:
		var win: Window=detached[title]
		windows[title]=Rect2i(win.position,win.size)
	state.set_value("tabs","windows",windows)

func restore() -> void:
	window_menu.index_pressed.connect(func(i): focus(window_menu.get_item_text(i)))
	apply_layout(preferences)

func apply_layout(state: ConfigFile) -> void:
	for key in groups:
		var i := 0
		for title in state.get_value("tabs",key,[]):
			if pages.has(title):
				dock(pages[title],groups[key])
				groups[key].move_child(pages[title],i)
				i += 1
	var floating: Array=state.get_value("tabs","floating",[])
	var saved: Dictionary=state.get_value("tabs","away",{}).duplicate()
	for title in floating:
		if pages.has(title): saved.get_or_add(title,origins[title])
	for title in saved:
		if pages.has(title) and groups.has(saved[title]):
			dock(pages[title],groups[saved[title]])
			if title in floating:
				float_page(pages[title])
				var rect: Rect2i=state.get_value("tabs","windows",{}).get(title,Rect2i())
				if rect.has_area(): place_window(detached[title],rect)
			else: close(pages[title])
	for key in groups:
		var tabs: TabContainer = groups[key]
		if tabs.get_tab_count()>0:
			tabs.current_tab = clampi(state.get_value("active",key,0),0,tabs.get_tab_count()-1)
		if defaults.has(key):
			var legacy: String={"Navigation":"inner","Properties":"outer","Library":"middle"}[key]
			var old: PackedInt32Array=state.get_value("split",legacy,PackedInt32Array([0]))
			var offset: int=state.get_value("split",key,old[0] if old.size() and old[0]!=0 else defaults[key].y)
			tabs.get_parent().get_parent().split_offsets=PackedInt32Array([offset])
			collapse(tabs,state.get_value("folded",key,false))

func reset() -> void:
	maximize(null)
	for title in pages:
		var original: TabContainer = groups[origins[title]]
		dock(pages[title],original)
		original.move_child(pages[title],-1)
	for tabs in groups.values():
		tabs.current_tab = 0
		if defaults.has(tabs.name):
			collapse(tabs,false)
			tabs.get_parent().get_parent().split_offsets=PackedInt32Array([defaults[tabs.name].y])

# A layout may have been saved with a different monitor attached.
static func place_window(win: Window, rect: Rect2i) -> void:
	for i in DisplayServer.get_screen_count():
		var screen := DisplayServer.screen_get_usable_rect(i)
		if screen.has_point(rect.get_center()):
			win.size=rect.size.min(screen.size)
			win.position=rect.position.clamp(screen.position,screen.end-win.size)
			return
	win.move_to_center()

func save_named(title: String) -> void:
	var state := ConfigFile.new()
	capture(state)
	preferences.set_value("layouts",title.uri_encode(),state.encode_to_text())
	preferences.save(settings_path)

func choose(title: String) -> void:
	if PROFILES.has(title):
		reset()
		var visible: Array=PROFILES[title]
		if visible.is_empty(): return
		for key in defaults:
			collapse(groups[key],not visible.any(func(id): return origins[id]==key))
		for id in visible: focus(id)
	else:
		var state := ConfigFile.new()
		if state.parse(preferences.get_value("layouts",title.uri_encode(),""))==OK:
			maximize(null)
			apply_layout(state)

func layout_menu(row: Control) -> void:
	var menu := MenuButton.new()
	menu.text="Layout ▾"
	menu.icon=owner.icon("Panels3")
	menu.tooltip_text="Switch workspace or save the current dock layout"
	row.add_child(menu)
	var popup := menu.get_popup()
	var dialog := ConfirmationDialog.new()
	dialog.title="Save custom layout"
	owner.add_child(dialog)
	var name := LineEdit.new()
	name.placeholder_text="Layout name"
	name.max_length=40
	name.custom_minimum_size.x=280
	dialog.add_child(name)
	name.text_changed.connect(func(value):
		var title: String=value.strip_edges()
		dialog.get_ok_button().disabled=title.is_empty() or PROFILES.has(title)
		dialog.get_ok_button().text="Overwrite" if preferences.has_section_key("layouts",title.uri_encode()) else "Save")
	dialog.confirmed.connect(func(): save_named(name.text.strip_edges()))
	menu.about_to_popup.connect(func():
		popup.clear()
		for title in PROFILES: popup.add_item(title)
		if preferences.has_section("layouts"):
			popup.add_separator("Custom")
			for title in preferences.get_section_keys("layouts"): popup.add_item(title.uri_decode())
		popup.add_separator()
		popup.add_item("Save Layout As…"))
	popup.index_pressed.connect(func(i):
		if i==popup.item_count-1:
			name.clear()
			name.text_changed.emit("")
			dialog.popup_centered()
			name.grab_focus()
		else: choose(popup.get_item_text(i)))
