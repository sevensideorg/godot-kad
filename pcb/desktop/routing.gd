extends VBoxContainer

signal submit(ops: Array, base: int)
signal notice(message: String)

const MODES = ["route","via","copper"]

var view
var mode := ""
var net := OptionButton.new()
var layer := OptionButton.new()
var destination := OptionButton.new()
var assist := OptionButton.new()
var bend := OptionButton.new()
var fields := {}
var rows := {}
var buttons := {}
var title := Label.new()
var help := Label.new()
var summary := Label.new()
var net_ids := []
var previous_sizes := {}
var chosen := {}
var steps := []
var cursor := Vector2i.ZERO
var hover := false
var hit_net := ""
var start_layer := 0
var base := -1
var preview := []
var enabled := false
var editing_via := false
var drag_handle := ""
var drag_start := Vector2.ZERO
var connected := []
var follow := CheckBox.new()
var auto_net := false
var guide := Label.new()
var details := Label.new()

func row(key: String, label: String, control: Control) -> void:
	var bar := HBoxContainer.new()
	var caption := Label.new()
	caption.text = "  "+label
	caption.custom_minimum_size.x = 112
	control.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.add_child(caption)
	bar.add_child(control)
	add_child(bar)
	rows[key]=bar

func field(key: String, caption: String, initial: String) -> void:
	var edit := LineEdit.new()
	edit.text = initial
	edit.text_changed.connect(func(_text): view.queue_redraw())
	fields[key]=edit
	row(key,caption,edit)

func action(bar: Control, key: String, caption: String, callback: Callable) -> void:
	var b := Button.new()
	b.text=caption
	b.pressed.connect(callback)
	b.focus_mode=FOCUS_NONE
	b.size_flags_horizontal=SIZE_EXPAND_FILL
	bar.add_child(b)
	buttons[key]=b

func _ready() -> void:
	title.custom_minimum_size.y=30
	title.add_theme_color_override("font_color",Color("a4cdfc"))
	add_child(title)
	for box in [net,layer,destination,bend]:
		box.fit_to_longest_item=false
		box.clip_text=true
		box.item_selected.connect(func(_index): view.queue_redraw())
	net.item_selected.connect(func(_i): auto_net=false; apply_class())
	row("net","Net",net)
	row("layer","Layer",layer)
	row("destination","Via to",destination)
	layer.item_selected.connect(func(_i): update_controls())
	for name in ["45° first","45° last","Straight"]:
		bend.add_item(name)
	row("bend","Path",bend)
	for option in ["Manual","Walk around","Shove"]:
		assist.add_item(option)
	assist.tooltip_text="Preview local detours at Finish using the DRC gap. Shove can move unlocked tracks while preserving endpoints."
	row("assist","Routing",assist)
	field("width","Width (mm)","0.25")
	field("size","Via Ø (mm)","0.65")
	field("drill","Drill (mm)","0.30")
	for key in ["x","y","end_x","end_y"]:
		field(key,key.capitalize()+" (mm)","0")
	follow.tooltip_text="Move only same-net segment endpoints exactly coincident with the via center. Includes hidden layers."
	follow.toggled.connect(func(_on): view.queue_redraw())
	add_child(follow)
	add_child(HSeparator.new())
	summary.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	add_child(summary)
	var bar := HBoxContainer.new()
	add_child(bar)
	action(bar,"via","Via + switch",insert_via)
	action(bar,"finish","Finish",finish)
	action(bar,"back","Back",back)
	action(bar,"apply","Apply",edit_item)
	action(bar,"delete","Delete",delete_item)
	action(bar,"cancel","Cancel",cancel)
	help.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	help.add_theme_color_override("font_color",Color("bdc5cb"))
	add_child(help)
	add_child(HSeparator.new())
	guide.text="  Routing guide"
	guide.add_theme_color_override("font_color",Color("a4cdfc"))
	add_child(guide)
	var keys := [["Route","Start manual route"],["Via","Place via / change side"],["Copper","Edit track or via"],["J","Focus next gap warning"],["Space","Swap 45° bend"],["Enter","Finish route"],["Backspace","Remove last step"],["Esc","Cancel"]]
	for pair in keys:
		var value := Label.new()
		value.text=pair[1]
		row(pair[0],pair[0],value)
	details.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	details.add_theme_color_override("font_color",Color("a0a8b0"))
	details.text="  Live gap warnings use the internal DRC minimum. Run KiCad DRC before fabrication."
	add_child(details)
	visible=false

func refresh(first: bool) -> void:
	if first:
		net.clear()
		net_ids.clear()
		net.add_item("From pad / endpoint")
		net_ids.append("")
		for n in view.board.nets:
			if n.id!="0" and n.name!="":
				net.add_item(n.name)
				net_ids.append(n.id)
		layer.select(0)
		auto_net=false
	enabled=view.board.routingEnabled
	if view.board.zoneFillRequired:
		details.text="  Refill needed. Guides exclude unfilled zones."
	elif view.board.zones>0:
		details.text="  Checks current fills and zone gaps. Copper can change on refill. Run KiCad DRC after routing."
	else:
		details.text="  Live gap warnings use the internal DRC minimum. Run KiCad DRC before fabrication."
	if first or base!=view.revision:
		cancel()
		apply_class()

func apply_class() -> void:
	if mode=="copper": return
	var rule: Dictionary=view.board.get("netRules",{}).get(net_id(),{})
	for k in ["width","size","drill"]:
		if not rule.is_empty():
			if not previous_sizes.has(k): previous_sizes[k]=fields[k].text
			fields[k].text=str(float(rule[k])/1e6)
		elif previous_sizes.has(k):
			fields[k].text=previous_sizes[k]
	if rule.is_empty(): previous_sizes.clear()
	net.tooltip_text="" if rule.is_empty() else "%s   ·   %s mm minimum gap" % [rule.name,float(rule.clearance)/1e6]

func enter(tool: String) -> void:
	cancel()
	mode=tool if tool in MODES else ""
	visible=mode!=""
	if visible:
		if net_ids.has(view.active_net) and view.active_net!="":
			net.select(net_ids.find(view.active_net))
		apply_class()
		update_controls()

func update_controls() -> void:
	var editing := mode=="copper"
	var via := mode=="via" or (editing and editing_via)
	var picked := not chosen.is_empty()
	var drawing := not steps.is_empty()
	var editable: bool = enabled and (not editing or (picked and chosen.editable))
	title.text = "  Manual routing" if mode=="route" else "  Place through via" if mode=="via" else "  Edit copper"
	rows.assist.visible=mode=="route"
	rows.bend.visible=mode=="route"
	rows.destination.visible=mode=="route" and layer.item_count>2
	if layer.item_count and layer.selected==destination.selected:
		destination.select(layer.item_count-1 if layer.selected==0 else 0)
	rows.layer.visible=not via and (not editing or picked)
	rows.net.visible=not editing or picked
	rows.width.visible=rows.layer.visible
	follow.visible=editing and picked and via and not connected.is_empty()
	follow.disabled=not editable
	follow.text="Move connected ends (%d)" % connected.size()
	rows.size.visible=via or mode=="route"
	rows.drill.visible=rows.size.visible
	for key in ["x","y","end_x","end_y"]:
		rows[key].visible=editing and picked and (not via or not key.begins_with("end"))
	for edit in fields.values():
		edit.editable=editable
	net.disabled=not editable or drawing
	layer.disabled=not editable or drawing
	bend.disabled=not enabled
	buttons.via.visible=mode=="route" and drawing
	buttons.finish.visible=buttons.via.visible
	buttons.back.visible=buttons.via.visible
	buttons.cancel.visible=editing and picked
	buttons.apply.visible=editing and picked
	buttons.delete.visible=editing and picked
	buttons.apply.disabled=not editable
	buttons.delete.disabled=not editable
	buttons.finish.disabled=steps.size()<2
	summary.remove_theme_color_override("font_color")
	summary.text=""
	if not enabled:
		help.text="Read only. Routing needs a supported board with through vias and simple copper geometry."
	elif editing:
		help.text="Click a track or via. Drag a via or track end, or enter values in mm. Apply commits changes. Delete removes only the selected item."
		if picked:
			summary.text=("Through via" if via else "Track")+"   ·   "+("Editable" if editable else "Read only")+"\n"+chosen.id
	elif mode=="via":
		help.text="Select a net or snap to a pad or track endpoint. Click to place a through via between F.Cu and B.Cu."
	else:
		help.text="Start on a pad or choose a net. Click to place corners. Right-click finishes at the last placed point."
		if drawing:
			var distance := 0.0
			var count := 0
			var vias := 0
			var prev: Vector2i=steps[0].at
			for step in steps:
				vias+=int(step.via)
				for p in step.path:
					distance+=Vector2(prev).distance_to(Vector2(p))/1e6
					count+=1
					prev=p
			summary.add_theme_color_override("font_color",ink(layer.selected))
			summary.text="  %s    ·    %s    ·    %.3f mm\n  %d segment%s    ·    %d via%s" % [net.get_item_text(net.selected),layer.get_item_text(layer.selected),distance,count,"" if count==1 else "s",vias,"" if vias==1 else "s"]
	summary.visible=not summary.text.is_empty()
	view.queue_redraw()

func cancel() -> void:
	if not steps.is_empty():
		layer.select(start_layer)
	steps.clear()
	if auto_net and net.item_count>0:
		net.select(0)
		apply_class()
	auto_net=false
	connected.clear()
	drag_handle=""
	chosen={}
	hover=false
	base=view.revision
	if visible:
		update_controls()
	view.queue_redraw()

func back() -> void:
	if steps.is_empty(): return
	steps.pop_back()
	if steps.is_empty():
		cancel()
	else:
		layer.select(steps.back().layer)
		update_controls()

static func uuid() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	bytes[6]=(bytes[6]&15)|64
	bytes[8]=(bytes[8]&63)|128
	var hex := bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [hex.left(8),hex.substr(8,4),hex.substr(12,4),hex.substr(16,4),hex.right(12)]

static func coords(p: Vector2i) -> Array:
	return [str(p.x)+"nm",str(p.y)+"nm"]

static func point(pair: Array) -> Vector2i:
	return Vector2i(int(pair[0]),int(pair[1]))

func screen(p: Vector2i) -> Vector2:
	return view.screen(Vector2(p)/1e6)

func length_text(key: String) -> String:
	return fields[key].text.strip_edges()+"mm"

func net_id() -> String:
	return net_ids[net.selected] if net.selected>=0 else ""

func pick_net() -> bool:
	if hit_net!="" and net_ids.has(hit_net):
		if not steps.is_empty() and hit_net!=net_id():
			notice.emit("Target belongs to another net.")
			return false
		if net_id()=="":
			auto_net=true
			net.select(net_ids.find(hit_net))
			apply_class()
		elif net_id()!=hit_net:
			notice.emit("Select the matching net or choose From pad / endpoint.")
			return false
	if net_id()=="":
		notice.emit("Choose a net or start on a connected pad or endpoint.")
		return false
	return true

func nearest(pos: Vector2) -> void:
	hover=true
	hit_net=""
	var p: Vector2=view.world(pos)
	var unit := roundi(view.grid_mm*1e6) if view.snap else 1
	cursor=Vector2i(roundi(p.x*1e6/unit)*unit,roundi(p.y*1e6/unit)*unit)
	var best := 8.0
	var side := layer.get_item_text(layer.selected)
	var area := Rect2(p,Vector2.ZERO).grow(best/view.factor())
	for pad in view.pads.query(area):
		if not view.layers.Footprints or (mode!="via" and side not in pad.layers and "*.Cu" not in pad.layers and not (side in ["F.Cu","B.Cu"] and "F&B.Cu" in pad.layers)):
			continue
		if view.filter_net and view.active_net!="" and pad.net!=view.active_net: continue
		var loc := point(pad.position)
		var d := screen(loc).distance_to(pos)
		if d<best:
			best=d
			cursor=loc
			hit_net=pad.net
	for via in view.vias.query(area):
		if not view.show_copper(via): continue
		var loc := point(via.position)
		var d := screen(loc).distance_to(pos)
		if d<best:
			best=d
			cursor=loc
			hit_net=via.net
	for segment in view.tracks.query(area):
		if (mode!="via" and segment.layer!=side) or not view.show_copper(segment): continue
		for pair in [segment.start,segment.end]:
			var loc := point(pair)
			var d := screen(loc).distance_to(pos)
			if d<best:
				best=d
				cursor=loc
				hit_net=segment.net
	view.queue_redraw()

# Return exact integer waypoints. The shorter axis fixes the diagonal length.
static func path(a: Vector2i, b: Vector2i, style: int) -> Array:
	if a==b: return []
	var dx := b.x-a.x
	var dy := b.y-a.y
	if style==2 or dx==0 or dy==0 or absi(dx)==absi(dy):
		return [b]
	var n := mini(absi(dx),absi(dy))
	var vx := signi(dx)*n
	var vy := signi(dy)*n
	var corner := Vector2i(a.x+vx,a.y+vy) if style==0 else Vector2i(b.x-vx,b.y-vy)
	return [corner,b]

func extend_route(with_via: bool) -> void:
	if not enabled or not hover: return
	if not view.layers.Tracks or not view.layers[layer.get_item_text(layer.selected)]:
		notice.emit("Show the active layer and tracks before routing.")
		return
	if not pick_net(): return
	if steps.is_empty():
		base=view.revision
		start_layer=layer.selected
		steps.append({"at":cursor,"layer":layer.selected,"path":[],"via":false})
		update_controls()
		return
	var last: Dictionary=steps.back()
	var points := path(last.at,cursor,bend.selected)
	if points.is_empty() and not with_via: return
	if with_via:
		if destination.selected==layer.selected or not view.layers.Vias or not view.layers[destination.get_item_text(destination.selected)]:
			notice.emit("Choose a different visible layer and show vias.")
			return
		var previous := layer.selected
		layer.select(destination.selected)
		destination.select(previous)
	steps.append({"at":cursor,"layer":layer.selected,"path":points,"via":with_via})
	update_controls()

func insert_via() -> void:
	if mode!="route" or steps.is_empty(): return
	if not hover:
		cursor=steps.back().at
		hit_net=""
		hover=true
	extend_route(true)

func via_op(at: Vector2i) -> Dictionary:
	return {"op":"addVia","id":uuid(),"net":net_id(),"position":coords(at),"size":length_text("size"),"drill":length_text("drill")}

# Share the exact snapped path and active side between preview and commit.
func draft_legs(include_cursor: bool) -> Array:
	var legs := []
	var width := length_text("width")
	for i in range(1,steps.size()+int(include_cursor and hover and not steps.is_empty())):
		var prev: Dictionary=steps[i-1]
		var a: Vector2i=prev.at
		var points: Array=steps[i].path if i<steps.size() else path(a,cursor,bend.selected)
		for b in points:
			legs.append({"layer":layer.get_item_text(prev.layer),"start":coords(a),"end":coords(b),"width":width})
			a=b
		if i<steps.size() and steps[i].via:
			legs.append({"layer":"via","start":coords(steps[i].at),"width":length_text("size")})
	if include_cursor and mode=="via" and hover:
		legs.append({"layer":"via","start":coords(cursor),"width":length_text("size")})
	return legs

func finish() -> void:
	if steps.size()<2: return
	var ops := []
	for leg in draft_legs(false):
		if leg.layer=="via":
			ops.append(via_op(point(leg.start)))
		else:
			leg.merge({"op":"addTrack","id":uuid(),"net":net_id()})
			ops.append(leg)
	if not ops.is_empty():
		submit.emit(ops,base)

func copper_at(pos: Vector2) -> Dictionary:
	var hit := {}
	var area := Rect2(view.world(pos),Vector2.ZERO).grow(5/view.factor())
	var best := INF
	for item in view.vias.query(area):
		if not view.show_copper(item): continue
		var d := screen(point(item.position)).distance_to(pos)
		if d<=maxf(5,float(item.size)*view.factor()/2e6+2) and d<best:
			best=d
			hit=item
	if hit.is_empty():
		for item in view.tracks.query(area):
			if not view.show_copper(item): continue
			var close := Geometry2D.get_closest_point_to_segment(pos,screen(point(item.start)),screen(point(item.end)))
			var d := pos.distance_to(close)
			if d<=maxf(4,float(item.width)*view.factor()/2e6+2) and d<best:
				best=d
				hit=item
	return hit

func select_at(pos: Vector2) -> void:
	drag_handle=""
	drag_start=pos
	connected.clear()
	base=view.revision
	chosen=copper_at(pos)
	if not chosen.is_empty():
		editing_via=chosen.kind=="via"
		net.select(maxi(net_ids.find(chosen.net),0))
		var start: Array=chosen.position if editing_via else chosen.start
		fields.x.text="%.6f" % (float(start[0])/1e6)
		fields.y.text="%.6f" % (float(start[1])/1e6)
		if editing_via:
			for line in view.board.segments:
				if line.net==chosen.net and (line.start==chosen.position or line.end==chosen.position):
					connected.append(line)
			follow.button_pressed=true
			if chosen.editable: drag_handle="start"
			fields.size.text="%.6f" % (float(chosen.size)/1e6)
			fields.drill.text="%.6f" % (float(chosen.drill)/1e6)
		else:
			if chosen.editable:
				var a := screen(point(chosen.start)).distance_to(pos)
				var b := screen(point(chosen.end)).distance_to(pos)
				if minf(a,b)<=7:
					drag_handle="start" if a<=b else "end"
			layer.select(view.copper_layers.find(chosen.layer))
			fields.width.text="%.6f" % (float(chosen.width)/1e6)
			fields.end_x.text="%.6f" % (float(chosen.end[0])/1e6)
			fields.end_y.text="%.6f" % (float(chosen.end[1])/1e6)
	update_controls()

func edit_item() -> void:
	if chosen.is_empty() or not chosen.editable: return
	if net_id()=="":
		notice.emit("Select a net before applying.")
		return
	var op := {"id":chosen.id,"net":net_id()}
	var start := [length_text("x"),length_text("y")]
	if editing_via:
		op.merge({"op":"updateVia","position":start,"size":length_text("size"),"drill":length_text("drill")})
	else:
		op.merge({"op":"updateTrack","start":start,"end":[length_text("end_x"),length_text("end_y")],"width":length_text("width"),"layer":layer.get_item_text(layer.selected)})
	var ops := [op]
	if editing_via and follow.button_pressed and edit_point("")!=point(chosen.position):
		for line in connected:
			var update: Dictionary={"op":"updateTrack","id":line.id}
			update["start" if line.start==chosen.position else "end"]=start
			ops.append(update)
	submit.emit(ops,base)

func delete_item() -> void:
	if not chosen.is_empty() and chosen.editable:
		submit.emit([{"op":"deleteVia" if editing_via else "deleteTrack","id":chosen.id}],base)

func edit_point(prefix: String) -> Vector2i:
	return Vector2i(roundi(fields[prefix+"x"].text.to_float()*1e6),roundi(fields[prefix+"y"].text.to_float()*1e6))

func drag_end(pos: Vector2) -> void:
	if drag_handle.is_empty() or pos.distance_to(drag_start)<3: return
	var p: Vector2=view.world(pos)
	var unit := roundi(view.grid_mm*1e6) if view.snap else 1
	var prefix := "end_" if drag_handle=="end" else ""
	for i in 2:
		fields[prefix+["x","y"][i]].text="%.6f" % (roundi(p[i]*1e6/unit)*unit/1e6)
	view.queue_redraw()

func pointer(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if mode=="copper":
			if drag_handle.is_empty(): view.hover_at(event.position)
			else: drag_end(event.position)
		else: nearest(event.position)
		return
	if not event is InputEventMouseButton: return
	if not event.pressed:
		if event.button_index==MOUSE_BUTTON_LEFT: drag_handle=""
		return
	if event.button_index==MOUSE_BUTTON_RIGHT:
		if steps.size()>1: finish()
		else: cancel()
		return
	if event.button_index!=MOUSE_BUTTON_LEFT or view.board.is_empty(): return
	if mode=="copper":
		select_at(event.position)
		return
	if not enabled: return
	nearest(event.position)
	if mode=="via":
		if not view.layers.Vias:
			notice.emit("Show vias before placing one.")
		elif pick_net(): submit.emit([via_op(cursor)],view.revision)
	elif event.double_click:
		if steps.size()>1 and steps.back().at==cursor and pick_net(): finish()
	else:
		extend_route(false)

func draw_line_preview(a: Vector2, b: Vector2, width: float, ink: Color) -> void:
	view.trace(view,a,b,width*view.factor(),ink)

func ink(index: int) -> Color:
	return view.colors[layer.get_item_text(index)].lightened(0.2)

func draw_overlay() -> void:
	for change in preview:
		var item: Dictionary=change.afterCopper if change.afterCopper!=null else change.beforeCopper
		var ink := Color("ff7265") if change.afterCopper==null else Color("62e5ff")
		if item.kind=="via":
			view.via_ring(screen(point(item.position)),float(item.size)/1e6,float(item.drill)/1e6,ink)
		else:
			draw_line_preview(screen(point(item.start)),screen(point(item.end)),float(item.width)/1e6,ink)
	if not visible or view.board.is_empty(): return
	if not chosen.is_empty() and view.show_copper(chosen):
		var a := screen(edit_point(""))
		if editing_via:
			if follow.button_pressed:
				for line in connected:
					if view.show_copper(line):
						var fixed: Array=line.end if line.start==chosen.position else line.start
						draw_line_preview(screen(point(fixed)),a,float(line.width)/1e6,view.colors[line.layer])
			view.via_ring(a,clampf(fields.size.text.to_float(),0.01,20),clampf(fields.drill.text.to_float(),0.01,20),Color("ffc865"))
			view.draw_circle(screen(point(chosen.position)),float(chosen.size)*view.factor()/2e6+4,Color("ffb242"),false,2,true)
		else:
			var b := screen(edit_point("end_"))
			draw_line_preview(a,b,clampf(fields.width.text.to_float(),0.01,20),Color("ffb242"))
			for p in [a,b]:
				view.draw_circle(p,4,Color("ffe9ad"))
	if mode=="copper" or not enabled: return
	var width := clampf(fields.width.text.to_float(),0.01,20)
	var diameter := clampf(fields.size.text.to_float(),0.01,20)
	var drill := clampf(fields.drill.text.to_float(),0.01,diameter)
	for i in range(1,steps.size()):
		var previous: Dictionary=steps[i-1]
		var start := screen(previous.at)
		for p in steps[i].path:
			draw_line_preview(start,screen(p),width,ink(previous.layer))
			start=screen(p)
		if steps[i].via:
			view.via_ring(start,diameter,drill,Color("ffd06e"))
	if not hover: return
	var loc := screen(cursor)
	if not steps.is_empty():
		var start := screen(steps.back().at)
		for p in path(steps.back().at,cursor,bend.selected):
			draw_line_preview(start,screen(p),width,ink(layer.selected).lightened(0.3))
			start=screen(p)
	if mode=="via": view.via_ring(loc,diameter,drill,Color("ffd06e"))
	view.draw_circle(loc,7,Color("ff8369") if hit_net!="" and net_id()!="" and net_id()!=hit_net else Color("fff5c5"),false,1.5,true)
	view.draw_line(loc-Vector2(11,0),loc+Vector2(11,0),Color.WHITE)
	view.draw_line(loc-Vector2(0,11),loc+Vector2(0,11),Color.WHITE)
