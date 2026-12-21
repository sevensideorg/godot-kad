extends VBoxContainer

const View = preload("res://board_view.gd")
const UNIT := 1000000
var view
var loops := []

func draw_board(canvas: CanvasItem) -> void:
	# Closed loops are shared with the 3D preview, including arcs and cutouts.
	for pass_index in 2:
		for loop in loops:
			var inner := false
			for other in loops:
				if other!=loop and Geometry2D.is_point_in_polygon(loop[0],other): inner=not inner
			if inner!=(pass_index==1): continue
			var path := PackedVector2Array()
			for p in loop: path.append(view.screen(p))
			if Geometry2D.triangulate_polygon(path).size()>0:
				canvas.draw_colored_polygon(path,view.BACKGROUND if inner else Color("141c28"))
			if view.layers["Edge.Cuts"]:
				path.append(path[0])
				canvas.draw_polyline(path,Color("e8cb74"),1.6,true)
	if loops.is_empty() and view.layers["Edge.Cuts"]:
		for edge in view.board.outline:
			var a: Vector2=view.screen(View.mm(edge.start))
			var b: Vector2=view.screen(View.mm(edge.end))
			if edge.kind=="gr_rect": canvas.draw_rect(Rect2(a,b-a).abs(),Color("e8cb74"),false,1.5)
			else: canvas.draw_line(a,b,Color("e8cb74"),1.5,true)

func screen(p: Vector2i) -> Vector2:
	return view.screen(Vector2(p)/UNIT)

func draw_opening(type: String, p: Vector2i, extent: Vector2i, ink: Color, draft: bool) -> void:
	var center := screen(p)
	if type=="hole":
		var radius: float=extent.x*0.5/UNIT*view.factor()
		if radius<=0: return
		if not draft: view.draw_circle(center,radius,Color("171a1d"))
		view.draw_circle(center,radius,ink,false,2 if draft else 1.2,true)
		if visible:
			view.draw_line(center-Vector2(5,0),center+Vector2(5,0),ink)
			view.draw_line(center-Vector2(0,5),center+Vector2(0,5),ink)
	else: view.draw_rect(Rect2(center,Vector2(extent)/UNIT*view.factor()),ink,false,2)
	if draft: view.draw_rect(Rect2(center-Vector2(3,3),Vector2(6,6)),ink)
