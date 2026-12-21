extends RefCounted

const View = preload("res://board_view.gd")

static func draw(canvas: Control,part: Dictionary) -> void:
	var area := canvas.size
	canvas.draw_rect(Rect2(Vector2.ZERO,area),Color("202326"))
	if part.is_empty() or area.x<=60 or area.y<=60: return
	var bounds := Rect2(View.mm(part.pads[0].local),Vector2.ZERO)
	for pad in part.pads:
		var pos := View.mm(pad.local)
		var half := View.mm(pad.size)/2
		var angle := deg_to_rad(float(pad.angle))
		var radius := Vector2(half.x,0).rotated(angle).abs()+Vector2(0,half.y).rotated(angle).abs()
		bounds=bounds.expand(pos-radius).expand(pos+radius)
	if bounds.size.x<=0 or bounds.size.y<=0: return
	var k := minf((area.x-60)/bounds.size.x,(area.y-60)/bounds.size.y)
	var origin := area/2-bounds.get_center()*k
	var step := k
	if not is_finite(step) or step<=0: return
	while step<16: step*=2
	while step>34: step/=2
	for i in range(ceili(area.x/step)):
		var x := fposmod(origin.x,step)+i*step
		canvas.draw_line(Vector2(x,0),Vector2(x,area.y),Color("303438"))
	for i in range(ceili(area.y/step)):
		var y := fposmod(origin.y,step)+i*step
		canvas.draw_line(Vector2(0,y),Vector2(area.x,y),Color("303438"))
	for pad in part.pads:
		var pos := origin+View.mm(pad.local)*k
		var wh := View.mm(pad.size)*k
		canvas.draw_set_transform(pos,-deg_to_rad(float(pad.angle)))
		var ink := Color("f0c879") if pad.number=="1" else Color("d8b782")
		View.paint_pad(canvas,pad,wh,k,ink)
		canvas.draw_set_transform(Vector2.ZERO)
		if minf(wh.x,wh.y)>14:
			canvas.draw_string(canvas.get_theme_default_font(),pos+Vector2(-22,4),pad.number,HORIZONTAL_ALIGNMENT_CENTER,44,12,Color.WHITE if pad.drillSize!=null else Color("202326"))
	canvas.draw_string(canvas.get_theme_default_font(),Vector2(8,area.y-9),"Pad span    %.2f × %.2f mm" % [bounds.size.x,bounds.size.y],HORIZONTAL_ALIGNMENT_LEFT,-1,11,Color("bdc5cc"))

