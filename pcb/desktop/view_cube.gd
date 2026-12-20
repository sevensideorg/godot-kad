extends Control

signal chosen(angles: Vector2)

const ISO := Vector2(-45,35.264)
const VIEWS := {"Isometric":ISO,"Top":Vector2(0,90),"Bottom":Vector2(180,-90),
	"Front":Vector2.ZERO,"Back":Vector2(180,0),"Right":Vector2(90,0),"Left":Vector2(-90,0)}
const FACES := {"Top":Vector3.UP,"Bottom":Vector3.DOWN,"Front":Vector3.BACK,
	"Back":Vector3.FORWARD,"Right":Vector3.RIGHT,"Left":Vector3.LEFT}

var orientation := Basis.IDENTITY
var faces := {}
var hover := ""

func _ready() -> void:
	set_anchors_preset(PRESET_TOP_RIGHT)
	offset_left=-108
	offset_right=-4
	offset_top=4
	offset_bottom=108
	mouse_filter=MOUSE_FILTER_PASS
	mouse_exited.connect(highlight.bind(""))

func highlight(face: String) -> void:
	if hover==face: return
	hover=face
	mouse_default_cursor_shape=CURSOR_POINTING_HAND if face else CURSOR_ARROW
	tooltip_text=face+" view" if face else ""
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	var hit := ""
	for face in faces:
		if Geometry2D.is_point_in_polygon(event.position,faces[face]):
			hit=face
			break
	highlight(hit)
	if hit and event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		accept_event()
		if event.pressed: chosen.emit(VIEWS[hit])

func project(p: Vector3) -> Vector2:
	var d := orientation.transposed()*p
	return size/2+Vector2(d.x,-d.y)*27

func _draw() -> void:
	faces.clear()
	var font := get_theme_default_font()
	for face in FACES:
		var n: Vector3=FACES[face]
		var dot := n.dot(orientation.z)
		if dot<0.015: continue
		var u := Vector3.RIGHT if n.x==0 else Vector3.BACK
		var v := n.cross(u)
		var poly := PackedVector2Array([project(n-u-v),project(n+u-v),project(n+u+v),project(n-u+v)])
		faces[face]=poly
		var ink := Color("526980") if n.y else (Color("35475b") if n.x else Color("42576b"))
		draw_colored_polygon(poly,Color("2779bb") if hover==face else ink)
		poly.append(poly[0])
		draw_polyline(poly,Color("a2bad2"),1,true)
		if dot>0.35:
			var text: String=face if dot>0.88 else face.left(1)
			draw_string(font,project(n)+Vector2(-25,4),text,HORIZONTAL_ALIGNMENT_CENTER,50,11,Color.WHITE)
