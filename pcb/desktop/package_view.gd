extends Control

signal chosen(id: String)

var part := {}
var selected := false
var caption := true

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and not part.is_empty():
		chosen.emit(part.id)

func _draw() -> void:
	if part.is_empty():
		return
	if selected:
		draw_rect(Rect2(Vector2.ZERO,size),Color("405269"))
	var k := minf(size.x*0.35,size.y*0.40)
	var origin := size*0.5-Vector2(0,5)
	var a := Vector2(k,-k*0.48)
	var b := Vector2(k,k*0.48)
	var holes: bool = not part.pads.is_empty() and part.pads[0].kind=="thru_hole"
	if holes:
		b *= 0.32
		origin += Vector2(k*0.34,k*0.163)
	var d := Vector2(0,k*0.33)
	var t := origin-Vector2(k,0)-d*0.5
	var surface := Color("343638")
	if holes:
		surface = Color("272930")
	elif part.ref.begins_with("SW"):
		surface = Color("a6afb4")
	elif part.ref.begins_with("D"):
		surface = Color("9add7b")
	elif part.ref.begins_with("C"):
		surface = Color("caa978")
	elif part.ref.begins_with("J") or part.ref.begins_with("Y"):
		surface = Color("aab4b6")
	draw_colored_polygon([t,t+b,t+b+d,t+d],surface.darkened(0.5))
	draw_colored_polygon([t+b,t+b+a,t+b+a+d,t+b+d],surface.darkened(0.32))
	draw_colored_polygon([t,t+a,t+a+b,t+b],surface)
	var count := maxi(1,mini(part.pads.size()/2,12))
	if holes:
		for i in 7:
			draw_circle(t+a*(i+0.5)/7.0+b/2,k*0.06,Color("e2c479"))
	elif part.ref.begins_with("SW"):
		draw_circle(t+(a+b)/2,k*0.26,Color("1f1f22"))
	elif part.ref.begins_with("J"):
		draw_colored_polygon([t+d*0.25,t+b+d*0.25,t+b+d*0.8,t+d*0.8],Color("252626"))
	else:
		for i in count:
			var f := (i+0.5)/count
			for v in [t+b*f,t+a*f+b]:
				var dir := -a if v.x<origin.x else b
				draw_line(v,v+d*0.85+dir*0.13,Color("c5c5bc"),clampf(k*0.7/count,1.5,8),true)
		draw_circle(t+Vector2(k*0.28,0),k*0.05,Color("151818"))
	if caption:
		draw_string(get_theme_default_font(),Vector2(0,size.y-5),part.ref+"  "+part.package.get_slice(":",1),HORIZONTAL_ALIGNMENT_CENTER,size.x,11,Color("d7d7d7"))
