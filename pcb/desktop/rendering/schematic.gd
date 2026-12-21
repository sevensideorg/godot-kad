extends Control

const View = preload("res://board_view.gd")
const Layout = preload("res://schematic_layout.gd")
const PITCH := 2.54
const INK := Color("d1e4ef")
const LINE := Color("72dcb5")
const HOT := Color("ffbf65")
var editor
var symbols := {}
var sheets = {"current":""}
var pending := {}
var start := {}
var dragging := ""
var offset := Vector2.ZERO
var cursor := Vector2.ZERO
var scale_mm := 4.0
var center := Vector2(100,60)
var fitted := false
var label_boxes := []
var displayed_nets := {}
var min_pin_font := 10

func load_visible() -> void:
	symbols.clear()
	for s in editor.view.board.circuit.symbols:
		if s.sheet==sheets.current: symbols[s.id]=s
	queue_redraw()

func fit(selection_only := false) -> void:
	if size.x<100 or size.y<100 or editor.revision<0: return
	var bounds := Rect2()
	var ids: Array=symbols.keys().filter(func(id): return editor.view.selection.has(symbols[id].get("footprint",id)) or editor.view.selection.has(id)) if selection_only else []
	for id in (ids if not ids.is_empty() else symbols.keys()):
		var s: Dictionary=symbols[id]
		var box := Layout.bounds(s,1).grow(8 if selection_only else 20)
		box.position+=View.mm(s.position)
		bounds=bounds.merge(box) if bounds.has_area() else box
	if not selection_only:
		for item in editor.view.board.circuit.get("artwork",{}).get(sheets.current,[]):
			var points: Array=item.get("points",[]).duplicate()
			if item.has("position"): points.append(item.position)
			for p in points:
				var box := Rect2(View.mm(p)-Vector2(8,5),Vector2(16,10))
				bounds=bounds.merge(box) if bounds.has_area() else box
	if not bounds.has_area(): bounds=Rect2(0,0,180,110)
	if ids.size()==1:
		var pivot := View.mm(symbols[ids[0]].position)
		var half := (bounds.position-pivot).abs().max((bounds.end-pivot).abs())
		bounds=Rect2(pivot-half,half*2)
	center=bounds.get_center()
	scale_mm=clampf(minf((size.x-64)/bounds.size.x,(size.y-70)/bounds.size.y),0.05,16 if selection_only else 8)
	fitted=true
	queue_redraw()

func screen(p: Vector2) -> Vector2:
	return (p-center)*scale_mm+size/2

func world(p: Vector2) -> Vector2:
	return (p-size/2)/scale_mm+center

func loc(s: Dictionary) -> Vector2:
	return (cursor-offset).snapped(Vector2.ONE*1.27) if dragging==s.id else View.mm(s.position)

func pin_at(s: Dictionary,pin: Dictionary) -> Vector2:
	return loc(s)+View.mm(pin.offset)

func text_at(p: Vector2,value: String,ink: Color,px:=13,canvas: Control=self,owner_id: String="",nudge:=Vector2.ZERO) -> void:
	var font := canvas.get_theme_default_font()
	var span := font.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,px)
	var at := p+Vector2(-span.x/2,px*0.32)
	var box := Rect2(at-Vector2(0,font.get_ascent(px)),span)
	if nudge!=Vector2.ZERO:
		for i in 12:
			if not label_boxes.any(func(entry): return entry[0].grow(1).intersects(box)): break
			at+=nudge*8
			box.position+=nudge*8
	canvas.draw_string(font,at,value,HORIZONTAL_ALIGNMENT_LEFT,-1,px,ink)
	if canvas==self and owner_id!="" and value!="" and box.intersects(Rect2(Vector2.ZERO,size)):
		label_boxes.append([box,owner_id,value])

func draw_symbol(canvas: Control,s: Dictionary,c: Vector2,k: float,ink: Color) -> void:
	var owner_id: String=s.get("id","")
	var extent := Layout.bounds(s,k)
	var body := Layout.body(s,k)
	if canvas==self and not Rect2(Vector2.ZERO,size).intersects(Rect2(c+extent.position,extent.size).grow(120)): return
	var h := float(s.halfHeight)*k/1e6
	var w := 7.62*k
	var box := Rect2(c-Vector2(w,h),Vector2(w,h)*2)
	if s.has("drawings"):
		for drawing in s.drawings:
			var points := PackedVector2Array()
			for p in drawing.points: points.append(c+View.mm(p)*k)
			if points.size()>1: canvas.draw_polyline(points,ink,1.5,true)
			if drawing.has("text"): text_at(c+View.mm(drawing.position)*k,drawing.text,ink,11,canvas)
	elif not s.strokes.is_empty():
		for stroke in s.strokes:
			var line := PackedVector2Array()
			for p in stroke: line.append(c+Vector2(float(p[0]),float(p[1]))*k*1.27)
			canvas.draw_polyline(line,ink,2,true)
	else:
		canvas.draw_rect(box,Color("293742"))
		canvas.draw_rect(box,ink,false,1.5)
	var pins := Layout.pins(s)
	for pin in pins:
		var p := c+View.mm(pin.offset)*k
		var q := c+Layout.tip(s,pin)*k
		var out := Layout.outward(s,pin)
		canvas.draw_line(p,q,ink,1.5,true)
		canvas.draw_circle(p,clampf(k*0.7,2,4),LINE if pin.get("net","")!="" else HOT)
		if k>3:
			var px := Layout.font_size(s,pin,k,canvas.get_theme_default_font())
			min_pin_font=mini(min_pin_font,px)
			text_at((p+q)/2+out.orthogonal()*8,pin.number,Color("a6b9c9"),px,canvas,owner_id)
			if pin.label!="" and s.strokes.is_empty():
				var span := canvas.get_theme_default_font().get_string_size(pin.label,HORIZONTAL_ALIGNMENT_LEFT,-1,px)
				var gap := span.x/2+5 if out.x!=0 else span.y/2+1
				var name_at := q-out*gap
				if out.x!=0:
					if name_at.y+span.y/2>=c.y+body.end.y-1: name_at.y=c.y+body.end.y+span.y/2+2
					elif name_at.y-span.y/2<=c.y+body.position.y+1: name_at.y=c.y+body.position.y-span.y/2-2
				text_at(name_at,pin.label,ink,px,canvas,owner_id)
	if not s.has("ref"): return
	text_at(c+Vector2(extent.get_center().x,extent.position.y-44),s.ref+(" · "+str(int(s.unit)) if int(s.get("unit",1))>1 else ""),ink,13,canvas,owner_id)
	if k>1.7: text_at(c+Vector2(extent.get_center().x,extent.end.y+44),s.value,Color("a6bfd5"),12,canvas,owner_id)

func draw_nets() -> void:
	displayed_nets.clear()
	if scale_mm<1.5: return
	var visible := Rect2(Vector2.ZERO,size).grow(120)
	var nets := {}
	var bodies := []
	for s in symbols.values():
		var box := Layout.body(s,scale_mm)
		box.position+=screen(loc(s))
		if not visible.intersects(box): continue
		bodies.append(box)
		for pin in Layout.pins(s):
			if pin.net=="": continue
			if not nets.has(pin.net): nets[pin.net]=[]
			nets[pin.net].append({"at":screen(pin_at(s,pin)),"dir":Layout.outward(s,pin),"name":pin.name,"id":s.id,"px":Layout.font_size(s,pin,scale_mm,get_theme_default_font())})
	for entry in label_boxes: bodies.append(entry[0])
	displayed_nets=Layout.routes(nets,bodies,scale_mm) if symbols.size()<30 else {}
	for net in nets:
		var pins: Array=nets[net]
		if displayed_nets.has(net):
			var path: Array=displayed_nets[net]
			draw_polyline(PackedVector2Array(path),LINE,2,true)
			text_at((path[path.size()/2-1]+path[path.size()/2])/2-Vector2(0,12),pins[0].name,LINE,11,self,pins[0].id,Vector2.UP)
		else:
			for pin in pins:
				var span := get_theme_default_font().get_string_size(pin.name,HORIZONTAL_ALIGNMENT_LEFT,-1,pin.px)
				var gap := span.x/2+12 if pin.dir.x!=0 else span.y/2+8
				text_at(pin.at+pin.dir*gap,pin.name,LINE,pin.px,self,pin.id,pin.dir)

func _draw() -> void:
	label_boxes.clear()
	min_pin_font=10
	draw_rect(Rect2(Vector2.ZERO,size),Color("20252c"))
	var step := PITCH*scale_mm
	while step<12: step*=2
	var zero := screen(Vector2.ZERO)
	for i in ceili(size.x/step):
		for j in ceili(size.y/step):
			draw_circle(Vector2(fposmod(zero.x,step)+step*i,fposmod(zero.y,step)+step*j),1,Color("3c444f"))
	if editor.revision<0: return
	var retained: bool=editor.view.board.circuit.get("project")!=null
	if retained:
		for item in editor.view.board.circuit.get("artwork",{}).get(sheets.current,[]):
			if item.has("points"):
				var points := PackedVector2Array()
				for p in item.points: points.append(screen(View.mm(p)))
				if points.size()>1: draw_polyline(points,LINE,2,true)
			if item.has("position"):
				var at := screen(View.mm(item.position))
				if item.kind=="junction": draw_circle(at,3,LINE)
				elif item.has("text"): text_at(at-Vector2(0,8),item.text,LINE,12)
	if symbols.is_empty() and pending.is_empty() and not retained:
		var children := []
		for child in editor.view.board.circuit.sheets.values():
			if child.parent==sheets.current: children.append(child.name)
		children.sort()
		text_at(size/2-Vector2(0,children.size()*16),"Child sheets" if children else "Add a symbol to start a circuit",INK,16)
		for i in children.size(): text_at(size/2+Vector2(0,32*i+40-children.size()*16),children[i],LINE,14)
	for s in symbols.values(): draw_symbol(self,s,screen(loc(s)),scale_mm,HOT if editor.view.selection.has(s.get("footprint",s.id)) else INK)
	if not retained: draw_nets()
	if not start.is_empty(): draw_line(screen(start.at),screen(cursor),HOT,2,true)
	if not pending.is_empty():
		draw_rect(Rect2(screen(cursor)-Vector2(34,22),Vector2(68,44)),HOT,false,2)
		text_at(screen(cursor),pending.ref,HOT)
