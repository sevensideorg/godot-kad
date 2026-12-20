extends RefCounted

var owner: Control
var groups := {}
var pages := {}
var detached := {}
var origins := {}
var splits := {}
var preferences := ConfigFile.new()
# Headless interaction tests open disposable boards. Keep them out of Recent projects.
var settings_path := "user://headless-layout.cfg" if DisplayServer.get_name()=="headless" else "user://layout.cfg"

func _init(root: Control) -> void:
	owner = root
	preferences.load(settings_path)

func group(parent: Control, key: String) -> TabContainer:
	var tabs := TabContainer.new()
	tabs.name = key
	tabs.drag_to_rearrange_enabled = true
	tabs.tabs_rearrange_group = 1
	tabs.use_hidden_tabs_for_min_size = false
	parent.add_child(tabs)
	groups[key] = tabs
	var popup := PopupMenu.new()
	tabs.add_child(popup)
	popup.add_item("Float current tab",0)
	popup.add_item("Reset layout",1)
	popup.id_pressed.connect(func(id):
		if id == 0 and tabs.get_current_tab_control():
			float_page(tabs.get_current_tab_control())
		elif id == 1:
			reset())
	tabs.set_popup(popup)
	return tabs

func page(tabs: TabContainer, title: String, icon: Texture2D) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = title
	box.set_meta("icon",icon)
	tabs.add_child(box)
	tabs.set_tab_icon(tabs.get_tab_count()-1,icon)
	pages[title] = box
	origins[title] = String(tabs.name)
	return box

func dock(box: Control, tabs: TabContainer) -> void:
	var id := String(box.name)
	if box.get_parent() != tabs:
		box.reparent(tabs)
	if detached.has(id):
		detached[id].queue_free()
		detached.erase(id)
	tabs.set_tab_icon(tabs.get_tab_idx_from_control(box),box.get_meta("icon"))
	tabs.current_tab = tabs.get_tab_idx_from_control(box)

func float_page(box: Control) -> void:
	var id := String(box.name)
	if detached.has(id):
		return
	var parent := box.get_parent()
	var window := Window.new()
	window.title = "PCB Studio  ·  " + id
	window.size = Vector2i(500,420)
	window.min_size = Vector2i(260,160)
	window.theme = owner.theme
	owner.add_child(window)
	window.close_requested.connect(dock.bind(box,parent))
	detached[id] = window
	box.reparent(window)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.show()
	window.show()

func focus(id: String) -> void:
	if detached.has(id):
		detached[id].grab_focus()
	else:
		var tabs: TabContainer = pages[id].get_parent()
		tabs.current_tab = tabs.get_tab_idx_from_control(pages[id])

func save() -> void:
	for key in splits:
		preferences.set_value("split",key,splits[key].split_offsets)
	for key in groups:
		var titles := []
		var tabs: TabContainer = groups[key]
		for i in tabs.get_tab_count():
			titles.append(String(tabs.get_tab_control(i).name))
		preferences.set_value("tabs",key,titles)
		preferences.set_value("active",key,tabs.current_tab)
	preferences.set_value("tabs","floating",detached.keys())
	preferences.save(settings_path)

func restore() -> void:
	for key in groups:
		var i := 0
		for title in preferences.get_value("tabs",key,[]):
			if pages.has(title):
				dock(pages[title],groups[key])
				groups[key].move_child(pages[title],i)
				i += 1
	for title in preferences.get_value("tabs","floating",[]):
		if pages.has(title):
			float_page(pages[title])
	for key in groups:
		var tabs: TabContainer = groups[key]
		if tabs.get_tab_count()>0:
			tabs.current_tab = clampi(preferences.get_value("active",key,0),0,tabs.get_tab_count()-1)
	for key in splits:
		splits[key].split_offsets = preferences.get_value("split",key,PackedInt32Array([0]))

func reset() -> void:
	for title in pages:
		var original: TabContainer = groups[origins[title]]
		dock(pages[title],original)
		original.move_child(pages[title],-1)
	for tabs in groups.values():
		tabs.current_tab = 0
	for split in splits.values():
		split.split_offsets = PackedInt32Array([0])
