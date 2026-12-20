extends VBoxContainer

const Client = preload("res://client.gd")
const Route = preload("res://routing.gd")
const View = preload("res://board_view.gd")
const Outline = preload("res://board_outline.gd")
const Batch = preload("res://mesh_batch.gd")
const CONNECTIONS = ["solid","thermal","none"]
var editor
var view
var worker := Client.new()
var picker := OptionButton.new()
var net := OptionButton.new()
var side := OptionButton.new()
var pads := OptionButton.new()
var gap := LineEdit.new()
var minimum := LineEdit.new()
var priority := SpinBox.new()
var summary := Label.new()
var help := Label.new()
var actions := {}
var meshes := {}
var preview := []
var selected := ""
var pending := ""
var base := -1
var points := []
var cursor := Vector2.ZERO
var handle := -1
var drawing := false
var busy := false
var automatic := CheckBox.new()
var scheduled := {}
var filling_edit := false
var job_revision := -1
var idle_until := 0
var changed := false

# Display settings stay local to this window and never affect connectivity.
var net_controls := VBoxContainer.new()
var show_fill := CheckBox.new()
var opacity := HSlider.new()
var percent := Label.new()
var hidden_nets := {}
var levels := {}
var default_alpha := 56.0

func build_net_controls(box: Control) -> void:
	box.add_child(net_controls)
	net_controls.hide()
	net_controls.add_child(HSeparator.new())
	net_controls.add_child(show_fill)
	show_fill.tooltip_text="Adjust the selected net or choose All nets to reset all overrides."
	show_fill.toggled.connect(func(on):
		if view.active_net=="":
			hidden_nets.clear()
			if not on:
				for z in view.board.zoneItems.values(): hidden_nets[z.net]=true
		elif on: hidden_nets.erase(view.active_net)
		else: hidden_nets[view.active_net]=true
		redraw_styles())
	var row := HBoxContainer.new()
	net_controls.add_child(row)
	row.add_child(opacity)
	opacity.size_flags_horizontal=SIZE_EXPAND_FILL
	opacity.min_value=0
	opacity.max_value=100
	opacity.step=1
	opacity.tooltip_text="Copper zone opacity"
	row.add_child(percent)
	percent.custom_minimum_size.x=45
	opacity.value_changed.connect(func(value):
		if view.active_net=="":
			levels.clear()
			default_alpha=value
		else: levels[view.active_net]=value
		redraw_styles())

func sync_net_controls() -> void:
	var id: String=view.active_net
	net_controls.visible=view.board.get("zones",0)>0 and view.board.get("zonesEnabled",false)
	var present: bool=id=="" or view.board.get("zoneItems",{}).values().any(func(z): return z.net==id)
	show_fill.disabled=not present
	opacity.editable=present
	show_fill.text="Show all zones" if id=="" else "Show net zones" if present else "No zones on this net"
	show_fill.set_pressed_no_signal(hidden_nets.is_empty() if id=="" else not hidden_nets.has(id))
	opacity.set_value_no_signal(levels.get(id,default_alpha))
	percent.text="%d%%" % int(opacity.value)

func redraw_styles() -> void:
	sync_net_controls()
	view.queue_redraw()
	if editor.spatial.assembly!=null:
		editor.spatial.assembly.update_zone_styles()
		editor.spatial.render()

func alpha(id: String) -> float:
	return 0.0 if hidden_nets.has(id) else float(levels.get(id,default_alpha))/100.0

func reveal(id: String) -> void:
	hidden_nets.erase(id)
	if alpha(id)<0.2: levels[id]=56.0
	redraw_styles()

func field(label: String, input: Control) -> void:
	var row := HBoxContainer.new()
	add_child(row)
	editor.label(row,label).custom_minimum_size.x=113
	editor.add(row,input,true)
	if input is OptionButton:
		input.fit_to_longest_item=false
		input.clip_text=true

func setup(app) -> void:
	editor=app
	view=app.view
	add_child(worker)
	worker.reply.connect(filled)
	worker.unavailable.connect(fail)
	var title: Label=editor.label(self,"  Copper zones")
	title.custom_minimum_size.y=28
	title.add_theme_color_override("font_color",Color("99dccc"))
	field("  Zone",picker)
	picker.item_selected.connect(func(i): select_zone(picker.get_item_metadata(i)))
	var bar := HBoxContainer.new()
	add_child(bar)
	actions.new_zone=editor.button(bar,"Draw","",begin)
	actions.board=editor.button(bar,"Board outline","",board_outline,"Cover the board bounds. KiCad clips the fill to Edge.Cuts.")
	actions.remove=editor.button(bar,"Delete","",remove)
	add_child(HSeparator.new())
	field("  Net",net)
	for value in ["F.Cu","B.Cu"]: side.add_item(value)
	field("  Layer",side)
	for value in ["Solid","Thermal relief","No connection"]: pads.add_item(value)
	field("  Pads",pads)
	gap.text="0.20"
	minimum.text="0.20"
	field("  Gap (mm)",gap)
	field("  Min width (mm)",minimum)
	priority.max_value=1000
	priority.step=1
	field("  Priority",priority)
	for option in [side,net,pads]:
		option.item_selected.connect(func(_i): edited())
	for input in [gap,minimum]:
		input.text_changed.connect(func(_s): edited())
	priority.value_changed.connect(func(_n): edited())
	bar=HBoxContainer.new()
	add_child(bar)
	actions.apply=editor.button(bar,"Apply","",apply)
	actions.cancel=editor.button(bar,"Cancel","",cancel)
	actions.refill=editor.button(bar,"Refill all","",refill)
	automatic.text="Auto refill after edits"
	automatic.tooltip_text="Refill after a desktop edit pauses. Undo restores the edit and copper together."
	automatic.button_pressed=true
	add_child(automatic)
	add_child(HSeparator.new())
	for label in [summary,help]:
		label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		add_child(label)
	help.add_theme_color_override("font_color",Color("b9c5d1"))
	visible=false

func reset() -> void:
	net_controls.hide()
	hidden_nets.clear()
	levels.clear()
	default_alpha=56
	scheduled.clear()
	filling_edit=false
	worker.close()
	base=-1
	busy=false
	selected=""
	pending=""
	points=[]
	preview=[]
	handle=-1
	drawing=false
	changed=false
	meshes.clear()
	picker.clear()
	net.clear()

func enter(on: bool) -> void:
	visible=on
	if view.board.is_empty(): return
	if not on:
		if changed: cancel()
		return
	if not view.layers.Zones:
		editor.layer_checks.Zones.button_pressed=true
	if selected=="" and view.active_net!="":
		for i in net.item_count:
			if net.get_item_metadata(i)==view.active_net: net.select(i)
	update_controls()

func refresh(first: bool, nets_changed := false) -> void:
	if not first and view.revision==base: return
	if not first and changed and pending=="": editor.report("Board changed. Zone draft discarded.")
	if first or nets_changed:
		net.clear()
		for n in view.board.nets:
			if n.id=="0" or n.name=="": continue
			net.add_item(n.name)
			net.set_item_metadata(net.item_count-1,n.id)
			if n.name.to_upper() in ["GND","/GND"]: net.select(net.item_count-1)
	if scheduled.get("revision")!=view.revision or not view.board.zoneFillRequired:
		scheduled.clear()
	base=view.revision
	sync_net_controls()
	meshes.clear()
	picker.clear()
	picker.add_item("New zone")
	picker.set_item_metadata(0,"")
	for z in view.board.zoneItems.values():
		var label := "Read only" if not z.editable else "Outline" if not z.filled else "Empty" if z.fills.is_empty() else "Filled"
		picker.add_item("%s  ·  %s  ·  %s" % [net_name(z.net),z.layer,label])
		picker.set_item_metadata(picker.item_count-1,z.id)
	var id := pending if pending!="" else selected
	pending=""
	if first and picker.item_count>1: id=picker.get_item_metadata(1)
	select_zone(id if view.board.zoneItems.has(id) else "")

func net_name(id: String) -> String:
	for i in net.item_count:
		if net.get_item_metadata(i)==id: return net.get_item_text(i)
	return "No net"

func select_zone(id: String) -> void:
	selected=id
	points=[]
	drawing=false
	handle=-1
	if id!="":
		var z: Dictionary=view.board.zoneItems[id]
		for p in z.points: points.append(Route.point(p))
		for i in net.item_count:
			if net.get_item_metadata(i)==z.net: net.select(i)
		side.select(1 if z.layer=="B.Cu" else 0)
		pads.select(CONNECTIONS.find(z.connection))
		gap.text=str(float(z.clearance)/1e6)
		minimum.text=str(float(z.minThickness)/1e6)
		priority.set_value_no_signal(z.priority)
	else:
		priority.set_value_no_signal(0)
	for i in picker.item_count:
		if picker.get_item_metadata(i)==id: picker.select(i)
	changed=false
	update_controls()

func edited() -> void:
	changed=selected!="" or drawing or not points.is_empty()
	update_controls()

func editable() -> bool:
	return not view.board.is_empty() and view.board.zonesEnabled and net.selected>=0 and not busy

func update_controls() -> void:
	automatic.disabled=busy
	var can := editable()
	var count: int=view.board.get("zones",0)
	for key in ["new_zone","board","remove","apply","refill"]: actions[key].disabled=not can
	actions.remove.disabled=not can or selected=="" or changed
	actions.apply.disabled=not can or not changed or points.size()<3
	actions.cancel.disabled=not changed
	actions.refill.disabled=not can or changed or count==0
	actions.apply.text="Create" if selected=="" else "Apply"
	actions.refill.text="Filling…" if busy else "Refill all"
	for opt in [side,net,pads]: opt.disabled=not can
	for input in [gap,minimum,priority]: input.editable=can
	var stale: bool=view.board.get("zoneFillRequired",false)
	summary.text="  %d zone%s   ·   %d corners" % [count,"" if count==1 else "s",points.size()]
	if stale: summary.text+="   ·   Refill needed"
	summary.add_theme_color_override("font_color",Color("ffbf71") if stale else Color("94dbcb"))
	if busy: help.text="Filling the current revision with KiCad 9…"
	elif not scheduled.is_empty() and not changed: help.text="Auto refill queued. Finish the active edit to start."
	elif not can: help.text="Requires a named net and a two-layer board with supported, unlocked zones. Complex outlines and keepouts are read only."
	elif drawing: help.text="Click corners. Enter or right-click to create. Backspace removes the last corner. Esc cancels."
	elif changed: help.text="Apply the outline, then refill copper. Esc discards this draft."
	else: help.text="Draw a polygon or cover the board. Drag corners to reshape. Double-click an edge to insert a corner. Right-click a corner to remove it. Refill all uses KiCad 9 pcbnew."
	view.queue_redraw()

func begin() -> void:
	if not editable(): return
	select_zone("")
	drawing=true
	edited()

func board_outline() -> void:
	if not editable(): return
	var loops := Outline.loops(view.board.preview3D,Vector2.ZERO)
	if loops.is_empty():
		editor.report("A closed Edge.Cuts outline is required.")
		return
	var bounds := Rect2(loops[0][0],Vector2.ZERO)
	for loop in loops:
		for p in loop: bounds=bounds.expand(p)
	begin()
	for p in [bounds.position,Vector2(bounds.end.x,bounds.position.y),bounds.end,Vector2(bounds.position.x,bounds.end.y)]:
		points.append(Vector2i((p*1e6).round()))
	drawing=false
	changed=true
	update_controls()

func cancel() -> void:
	select_zone(selected)

func apply() -> void:
	if actions.apply.disabled: return
	if pending!="": return
	var id := selected if selected!="" else Route.uuid()
	var op := {"op":"addZone" if selected=="" else "updateZone","id":id,
		"net":net.get_item_metadata(net.selected),"layer":side.get_item_text(side.selected),
		"connection":CONNECTIONS[pads.selected],"priority":int(priority.value),
		"clearance":gap.text.strip_edges()+"mm","minThickness":minimum.text.strip_edges()+"mm",
		"points":points.map(func(p): return Route.coords(p))}
	if editor.submit_batch([op],base): pending=id

func remove() -> void:
	if actions.remove.disabled: return
	editor.submit_batch([{"op":"deleteZone","id":selected}],base)

func after_apply(reply: Dictionary) -> void:
	scheduled.clear()
	if not automatic.button_pressed or reply.data.get("duplicate",false): return
	if not view.board.get("zoneFillRequired",false) and not reply.data.changes.any(func(c): return c.has("afterZone")): return
	scheduled={"revision":int(reply.revision),"autoTransaction":reply.data.plan.transaction}
	idle_until=Time.get_ticks_msec()+850

func _process(_delta: float) -> void:
	if scheduled.is_empty(): return
	if not automatic.button_pressed:
		scheduled.clear()
		update_controls()
		return
	if editor.has_preview() or not editor.layout_request.is_empty() or not editor.pending_plan.is_empty():
		idle_until=Time.get_ticks_msec()+850
		if filling_edit:
			worker.close()
			busy=false
			filling_edit=false
			update_controls()
		return
	if busy or Time.get_ticks_msec()<idle_until or editor.client.pending!="": return
	if base!=scheduled.revision or not view.board.zoneFillRequired:
		scheduled.clear()
		return
	refill(true)

func refill(background := false) -> void:
	if actions.refill.disabled or editor.has_preview(): return
	var request := {"command":"refill","revision":base}
	filling_edit=background
	job_revision=base
	if background:
		request.autoTransaction=scheduled.autoTransaction
	else:
		scheduled.clear()
	busy=true
	update_controls()
	worker.open(editor.board_path,false)
	if busy and not worker.send(request): fail("Could not start refill.")

func finish_job() -> void:
	worker.close()
	if scheduled.get("revision")==job_revision and filling_edit: scheduled.clear()
	filling_edit=false
	busy=false

func fail(reason: String) -> void:
	finish_job()
	update_controls()
	help.text=reason
	editor.report(reason)

func filled(_command: String,reply: Dictionary) -> void:
	if not reply.ok:
		fail(str(reply.errors[0].message))
		return
	finish_job()
	update_controls()
	var msg := "KiCad refill   ·   Zones %d   ·   Copper polygons %d" % [reply.data.zones,reply.data.polygons]
	if int(reply.data.polygons)==0: msg+="   ·   No copper retained. Check net and island settings."
	editor.report(msg)
	editor.client.send({"command":"inspect"})

func corner(pos: Vector2) -> int:
	for i in points.size():
		if view.screen(Vector2(points[i])/1e6).distance_to(pos)<9: return i
	return -1

func pointer(event: InputEvent) -> void:
	if not editable(): return
	cursor=view.snapped_point(view.world(event.position))
	var exact := Vector2i((cursor*1e6).round())
	if view.snap and not view.snap_points:
		exact=Vector2i((cursor/view.grid_mm).round())*roundi(view.grid_mm*1e6)
	if event is InputEventMouseMotion:
		if handle>=0:
			points[handle]=exact
			edited()
		if drawing: view.queue_redraw()
		return
	if not event.pressed:
		handle=-1
		return
	var concealed: bool=not changed and selected!="" and not shown(view.board.zoneItems[selected])
	var i := -1 if concealed else corner(event.position)
	if event.button_index==MOUSE_BUTTON_RIGHT:
		if drawing: apply()
		elif i>=0 and points.size()>3:
			points.remove_at(i)
			edited()
		return
	if event.button_index!=MOUSE_BUTTON_LEFT: return
	if drawing:
		if points.size()>=3 and (i==0 or event.double_click):
			apply()
		elif points.is_empty() or points[-1]!=exact:
			points.append(exact)
			edited()
	elif i>=0:
		handle=i
	elif event.double_click and not concealed and not points.is_empty():
		for j in points.size():
			var a: Vector2=view.screen(Vector2(points[j-1])/1e6)
			var b: Vector2=view.screen(Vector2(points[j])/1e6)
			if Geometry2D.get_closest_point_to_segment(event.position,a,b).distance_to(event.position)<8:
				points.insert(j,exact)
				edited()
				return
	else:
		for z in view.board.zoneItems.values():
			if shown(z) and Geometry2D.is_point_in_polygon(cursor,loop_mm(z.points)):
				select_zone(z.id)
				return

func key(code: Key) -> bool:
	match code:
		KEY_ENTER,KEY_KP_ENTER: apply()
		KEY_ESCAPE: cancel()
		KEY_DELETE: remove()
		KEY_BACKSPACE:
			if drawing and not points.is_empty():
				points.pop_back()
				edited()
		_: return false
	return true

func shown(z: Dictionary) -> bool:
	return alpha(z.net)>0 and matches_filters(z)

func matches_filters(z: Dictionary) -> bool:
	return view.layers.Zones and view.layers.get(z.layer,false) and (not view.filter_net or view.active_net=="" or z.net==view.active_net)

static func loop_mm(pairs: Array) -> PackedVector2Array:
	var loop := PackedVector2Array()
	for p in pairs: loop.append(View.mm(p))
	return loop

# KiCad represents holes with a retraced bridge in the polygon. Even-odd
# tessellation preserves these voids. Cache the result for panning and zoom.
func mesh(z: Dictionary) -> ArrayMesh:
	if meshes.has(z.id): return meshes[z.id]
	var batch := Batch.new()
	for f in z.fills: batch.sheet([loop_mm(f.points)],0,Color.WHITE)
	var xy := PackedVector2Array()
	for v in batch.vertices: xy.append(Vector2(v.x,v.z))
	var result := ArrayMesh.new()
	if not xy.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=xy
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	meshes[z.id]=result
	return result

func draw_fills() -> void:
	for z in view.board.zoneItems.values():
		if not shown(z) or not z.editable: continue
		var tint := Color("299c8790") if z.layer=="F.Cu" else Color("467edf99")
		if z.net==view.highlight: tint=Color("d7af58")
		tint.a=alpha(z.net)
		if not z.fills.is_empty() and not (visible and selected==z.id and changed):
			var m := mesh(z)
			if m.get_surface_count()>0:
				view.draw_mesh(m,null,Transform2D(0,Vector2.ONE*view.factor(),0,view.screen(Vector2.ZERO)),tint)
		if visible and selected==z.id and editable(): continue
		var line := PackedVector2Array()
		for pt in loop_mm(z.points): line.append(view.screen(pt))
		if line.size()<3: continue
		line.append(line[0])
		view.draw_polyline(line,Color("72ddca") if z.filled else Color("ffc16c"),1.2,true)

func draw_outline() -> void:
	for change in preview:
		var z=change.beforeZone if change.afterZone==null else change.afterZone
		var line := PackedVector2Array()
		for p in loop_mm(z.points): line.append(view.screen(p))
		if line.size()>=3:
			line.append(line[0])
			view.draw_polyline(line,Color("ff796e") if change.afterZone==null else Color("7feaff"),2,true)
	if not visible or points.is_empty() or not editable(): return
	if not changed and selected!="" and not shown(view.board.zoneItems[selected]): return
	var line := PackedVector2Array()
	for p in points: line.append(view.screen(Vector2(p)/1e6))
	var tint := Color("ffbd62") if changed else Color("8ceaff")
	if line.size()>=2:
		if not drawing: line.append(line[0])
		view.draw_polyline(line,tint,2,true)
	if drawing:
		view.draw_dashed_line(line[-1],view.screen(cursor),tint,1.3,5)
		if points.size()>=2: view.draw_dashed_line(view.screen(cursor),line[0],tint,1.3,5)
	for p in line:
		view.draw_rect(Rect2(p-Vector2.ONE*4,Vector2.ONE*8),Color("202b31"))
		view.draw_rect(Rect2(p-Vector2.ONE*3,Vector2.ONE*6),tint)
