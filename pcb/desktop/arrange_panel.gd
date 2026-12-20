extends FoldableContainer

signal anchor_changed(id: String)
signal preview_requested(operation: Dictionary)
signal apply_requested
signal dismiss_requested

var anchor := OptionButton.new()
var pitch := LineEdit.new()
var selection := []
var controls := {}
var result := HBoxContainer.new()
var summary := Label.new()
var warning := Label.new()
var can_edit := false

func row(parent: Control, caption: String) -> HBoxContainer:
	var bar := HBoxContainer.new()
	parent.add_child(bar)
	var title := Label.new()
	title.text = "  "+caption
	title.custom_minimum_size.x = 90
	bar.add_child(title)
	return bar

func action(parent: Control, caption: String, hint: String, callback: Callable, glyph := "") -> Button:
	var button := Button.new()
	button.text = caption
	button.tooltip_text = hint
	button.pressed.connect(callback)
	button.focus_mode = FOCUS_NONE
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	if glyph:
		button.icon = load("res://icons/"+glyph+".svg")
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(button)
	return button

func _ready() -> void:
	title = "Arrange"
	visible = false
	var content := VBoxContainer.new()
	add_child(content)
	anchor.clip_text = true
	anchor.fit_to_longest_item = false
	anchor.size_flags_horizontal = SIZE_EXPAND_FILL
	anchor.tooltip_text = "Choose the fixed part for alignment, fixed pitch and group transforms."
	anchor.item_selected.connect(func(i): anchor_changed.emit(selection[i]))
	row(content,"Active part").add_child(anchor)
	for axis in ["x","y"]:
		var bar := row(content,"Align "+axis.to_upper())
		var descriptions := ["Left edges","X origins","Right edges"] if axis=="x" else ["Top edges","Y origins","Bottom edges"]
		for edge in ["min","origin","max"]:
			var key: String = axis+"_"+edge
			var hint: String = descriptions[bar.get_child_count()-1]
			if edge!="origin":
				hint += " of pad bounding boxes"
			controls[key] = action(bar,"",hint,align_selection.bind(axis,edge),"align_"+key)
	pitch.placeholder_text = "Auto · keep ends"
	pitch.tooltip_text = "Leave blank for even spacing between the two ends. Enter a positive origin pitch in mm to keep the active part fixed."
	pitch.size_flags_horizontal = SIZE_EXPAND_FILL
	pitch.text_changed.connect(func(_text):
		dismiss_requested.emit()
		refresh())
	row(content,"Pitch (mm)").add_child(pitch)
	var spacing := row(content,"Distribute")
	for axis in ["x","y"]:
		controls[axis] = action(spacing,"Along "+axis.to_upper(),"Space origins in coordinate order",distribute.bind(axis))
	content.add_child(warning)
	warning.clip_text = true
	warning.add_theme_color_override("font_color",Color("ffb071"))
	warning.visible = false
	content.add_child(result)
	result.add_child(summary)
	summary.size_flags_horizontal = SIZE_EXPAND_FILL
	summary.clip_text = true
	summary.add_theme_color_override("font_color",Color("80e3f4"))
	action(result,"Apply","Commit as one edit",func(): apply_requested.emit())
	action(result,"Cancel","Discard preview   Esc",func(): dismiss_requested.emit())
	result.visible = false

func update_selection(ids: Array, by_id: Dictionary, editable: bool) -> void:
	if selection.size()!=ids.size() or ids.any(func(id): return not id in selection):
		pitch.clear()
	selection = ids.duplicate()
	visible = ids.size()>1
	anchor.clear()
	if not visible:
		return
	for id in ids:
		anchor.add_item(by_id[id].ref)
	anchor.select(ids.size()-1)
	can_edit = editable
	refresh()

func refresh() -> void:
	pitch.editable = can_edit
	for key in controls:
		var automatic: bool = key in ["x","y"] and pitch.text.strip_edges().is_empty()
		controls[key].disabled = not can_edit or (automatic and selection.size()<3)

func align_selection(axis: String, edge: String) -> void:
	if can_edit and visible:
		preview_requested.emit({"op":"align","ids":selection,"pivotId":selection.back(),"axis":axis,"edge":edge})

func distribute(axis: String) -> void:
	if not can_edit or not visible:
		return
	var op := {"op":"distribute","ids":selection,"axis":axis}
	if not pitch.text.strip_edges().is_empty():
		op.pitch = pitch.text.strip_edges()+"mm"
		op.pivotId = selection.back()
	preview_requested.emit(op)

func show_preview(count: int, warnings := []) -> void:
	warning.visible = not warnings.is_empty()
	if warning.visible:
		var pairs := PackedStringArray()
		for item in warnings:
			pairs.append(item.ref+" / "+item.otherRef)
		var more := "  +%d" % (pairs.size()-1) if pairs.size()>1 else ""
		warning.text="  Check overlap    "+pairs[0]+more
		warning.tooltip_text="Same-side pad bounds overlap (up to 100 pairs)\n"+"\n".join(pairs)
	result.visible = count>0
	summary.text = "  %d moving" % count
