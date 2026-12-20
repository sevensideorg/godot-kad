extends Node

# A separate read-only bridge keeps cursor requests out of the edit queue.
# Keep at most one request in flight and coalesce intermediate pointer moves.
const Client = preload("res://client.gd")
const Route = preload("res://routing.gd")
const View = preload("res://board_view.gd")
var client := Client.new()
var editor
var view
var route
var toggle: Button
var links := []
var hits := []
var sent := {}
var completed_links := {}
var completed_check := {}
var last_move := {}
var last_delta := Vector2.ZERO
var error := ""
var check_error := ""
var minimum := 0.0
var elapsed := 0.0
var focused := -1

func setup(app, bar: Control) -> void:
	editor=app
	view=app.view
	route=app.routing
	add_child(client)
	client.reply.connect(receive)
	client.unavailable.connect(disconnected)
	toggle=app.button(bar,"Ratsnest","",func(): view.queue_redraw(),"Show missing connections on supported boards")
	toggle.toggle_mode=true
	toggle.button_pressed=true
	toggle.disabled=true

func reset() -> void:
	client.close()
	sent={}
	completed_links={}
	completed_check={}
	links=[]
	hits=[]
	last_move={}
	last_delta=Vector2.ZERO
	error=""
	check_error=""
	toggle.disabled=true
	toggle.text="Ratsnest"

func refresh() -> void:
	if completed_links.get("revision")==view.revision: return
	links=[]
	hits=[]
	completed_check={}
	error=""
	check_error=""
	last_move={}
	last_delta=Vector2.ZERO
	toggle.disabled=not view.board.routingEnabled
	toggle.text="Ratsnest"
	toggle.tooltip_text="Show missing connections" if not toggle.disabled else "Use KiCad DRC for unsupported zones, groups or arcs"
	if client.child.is_empty() and not toggle.disabled:
		client.open(editor.board_path,false)

func disconnected(message: String) -> void:
	error=message
	links=[]
	hits=[]
	toggle.disabled=true
	toggle.tooltip_text=message
	view.queue_redraw()

func drag_delta() -> Vector2:
	if view.dragging=="": return Vector2.ZERO
	return view.candidate-View.mm(view.by_id[view.dragging].position)

func link_request() -> Dictionary:
	var req := {"command":"guides","revision":view.revision}
	if view.dragging!="":
		req.moving=view.selection.keys()
		req.delta=Route.coords(Vector2i((drag_delta()*1e6).round()))
	return req

func probe() -> Dictionary:
	if not route.visible or not route.enabled: return {}
	var net: String=route.net_id()
	if net=="" and route.mode=="via": net=route.hit_net
	if net=="": return {}
	var draft: Array=route.draft_legs(true)
	if draft.is_empty(): return {}
	return {"command":"guides","revision":view.revision,"net":net,"draft":draft,
		"clearance":editor.drc.gap.text.strip_edges()+"mm"}

func _process(delta: float) -> void:
	elapsed+=delta
	if elapsed<0.025 or view.board.is_empty() or not view.is_visible_in_tree() or toggle.disabled: return
	elapsed=0
	var request := probe()
	if request!=completed_check and (not hits.is_empty() or check_error!=""):
		hits=[]
		focused=-1
		check_error=""
		view.queue_redraw()
	if not sent.is_empty(): return
	if request.is_empty():
		completed_check={}
	if request.is_empty() or request==completed_check:
		if not toggle.button_pressed: return
		request=link_request()
		if request==completed_links: return
	if client.send(request): sent=request

func receive(_command: String, reply: Dictionary) -> void:
	var req := sent
	sent={}
	if req.get("revision")!=view.revision or view.board.is_empty(): return
	var reason := "" if reply.ok else str(reply.errors[0].message)
	if req.has("draft"):
		if req!=probe(): return
		focused=-1
		completed_check=req
		check_error=reason
		hits=reply.data.hits if reply.ok else []
		minimum=float(reply.data.minimum)/1e6 if reply.ok else 0.0
	else:
		if req.get("moving",[])!=link_request().get("moving",[]): return
		completed_links=req
		last_delta=Vector2(Route.point(req.delta))/1e6 if req.has("delta") else Vector2.ZERO
		last_move.clear()
		for id in req.get("moving",[]): last_move[id]=true
		error=reason
		links=reply.data.links if reply.ok else []
		toggle.text="Ratsnest  %d" % links.size() if reply.ok else "Ratsnest  —"
		toggle.tooltip_text="Missing connections across all nets" if reply.ok else reason
		if reply.ok and view.board.zoneFillRequired:
			toggle.text+=" *"
			toggle.tooltip_text="Provisional count. Unfilled zones are excluded."
	view.queue_redraw()

func highlighted_net() -> String:
	if route.visible and route.net_id()!="": return route.net_id()
	return view.active_net

func endpoint(item: Dictionary,delta: Vector2) -> Vector2:
	var p := View.mm(item.position)
	if item.footprint in last_move: p-=last_delta
	if item.footprint in view.selection: p+=delta
	return view.screen(p)

func draw_links(delta: Vector2) -> void:
	if toggle.disabled or not toggle.button_pressed: return
	var active := highlighted_net()
	var mask := 0
	for i in view.copper_layers.size():
		if view.layers[view.copper_layers[i]]: mask|=1<<i
	for link in links:
		if view.filter_net and view.active_net!="" and link.net!=view.active_net: continue
		if not (int(link.a.layers)&mask) or not (int(link.b.layers)&mask): continue
		var chosen: bool=link.net==active
		var ink := Color("ffdf78") if chosen else Color("95c9ef70" if active=="" else "87b3d434")
		var a := endpoint(link.a,delta)
		var b := endpoint(link.b,delta)
		if a.distance_to(b)<3:
			view.draw_circle(a,3.2,ink,false,1.2,true)
		else:
			view.draw_line(a,b,ink,1.45 if chosen else 1.0,true)

func focus_next() -> void:
	if hits.is_empty() or completed_check!=probe() or toggle.disabled:
		editor.report("No current clearance warning to frame.")
		return
	focused=(focused+1)%hits.size()
	var hit: Dictionary=hits[focused]
	editor.reveal_copper()
	if hit.zone:
		var z: Dictionary=view.board.zoneItems[hit.item.id]
		editor.zones.reveal(z.net)
	view.frame_points(PackedVector2Array([View.mm(hit.position),View.mm(hit.item.position)]),true)
	view.queue_redraw()

func draw_clearance() -> void:
	if not route.visible or (hits.is_empty() and check_error==""): return
	if completed_check!=probe(): return
	var text := check_error
	var ink := Color("ff776c")
	var closest := INF
	var index := 0
	for hit in hits:
		var leg: Dictionary=completed_check.draft[int(hit.leg)]
		var a: Vector2=route.screen(Route.point(leg.start))
		var r := maxf(2.0,leg.width.to_float()*view.factor()/2)
		if leg.layer=="via":
			view.draw_circle(a,r+2,ink,false,2.5,true)
		else:
			view.draw_line(a,route.screen(Route.point(leg.end)),ink,r*2+1,true)
		view.draw_circle(view.screen(View.mm(hit.item.position)),6,ink,false,2,true)
		var distance := float(hit.actual)/1e6
		if focused==index:
			var p: Vector2=view.screen(View.mm(hit.position))
			var q: Vector2=view.screen(View.mm(hit.item.position))
			view.draw_line(p,q,Color.WHITE,2,true)
			view.draw_circle(p,10,Color.WHITE,false,2,true)
			view.draw_circle(q,10,Color.WHITE,false,2,true)
		if (focused<0 and distance<closest) or focused==index:
			closest=distance
			text="Gap %.4f < %.4f mm   ·   %s" % [distance,float(hit.required)/1e6,hit.item.description]
			text+="   ·   J  "+("Next %d/%d" % [index+1,hits.size()] if focused>=0 else "Focus")
		index+=1
	var font: Font=view.get_theme_default_font()
	var width := minf(view.size.x-24,font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x+24)
	view.draw_rect(Rect2(12,12,width,28),Color("401f23f0"))
	view.draw_rect(Rect2(12,12,3,28),ink)
	view.draw_string(font,Vector2(24,31),text,HORIZONTAL_ALIGNMENT_LEFT,width-20,13,Color("ffb0a6"))
