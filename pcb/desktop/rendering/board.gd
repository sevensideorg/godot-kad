extends "res://board_view.gd"

# The same GPU geometry and painters as the editor, without editing overlays.
func _draw() -> void:
	if board.is_empty(): return
	prepare_copper(Vector2.ZERO)
	backdrop()
	for item in board.mechanical.values():
		if item.kind=="hole": edges.draw_opening("hole",Vector2i(int(item.position[0]),int(item.position[1])),Vector2i(int(item.diameter),0),Color("d4c9b0"),false)
	for item in board.silk.values():
		if silk.shown(item): silk.paint(item,silk.vertices(item),Color("edf1e7") if item.layer=="F.SilkS" else Color("95c9ff"))
	for id in selection:
		var fp: Dictionary=by_id[id]
		draw_part(fp,mm(fp.position),false)
		outline(bodies[id],screen(mm(fp.position)),float(fp.angle),Color("ffa646"))
