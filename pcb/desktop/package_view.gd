extends Control

signal chosen(id: String)

var renderer
var part := {}
var selected := false
var caption := true

static func description(fp: Dictionary) -> String:
	var v: Dictionary=fp.get("visual",{})
	var supplier: Dictionary=v.get("supplier",{})
	var source: String=supplier.get("provider","")+"  "+supplier.get("sku","")
	return (fp.get("package","")+"\n"+v.get("status","")+"  "+v.get("asset",v.get("reason",""))+"\n"+source).strip_edges()

func _ready() -> void:
	texture_filter=TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_default_cursor_shape=CURSOR_POINTING_HAND if caption else CURSOR_ARROW

func _gui_input(event: InputEvent) -> void:
	if caption and event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT and not part.is_empty():
		chosen.emit(part.id)

func _draw() -> void:
	if part.is_empty(): return
	draw_rect(Rect2(Vector2.ZERO,size),Color("293e54") if selected else Color("1f2630"))
	var area := (size-Vector2(14,40 if caption else 26)).max(Vector2.ONE)
	var id: int=renderer.key(part)
	var texture: Texture2D=renderer.request(self,id)
	if texture:
		var span := texture.get_size()
		span*=minf(area.x/span.x,area.y/span.y)
		var origin := (size-span)*0.5-Vector2(0,11 if caption else 2)
		draw_texture_rect(texture,Rect2(origin+Vector2(1,4),span),false,Color(0,0,0,0.34))
		draw_texture_rect(texture,Rect2(origin,span),false)
	elif renderer.images.has(id):
		draw_string(get_theme_default_font(),Vector2(0,size.y/2),"No 3D body",HORIZONTAL_ALIGNMENT_CENTER,size.x,11,Color("a2b3c6"))
	if caption:
		if selected: draw_rect(Rect2(0,0,size.x,2),Color("68b6ff"))
		var title: String=part.ref+"   "+part.package.get_slice(":",part.package.count(":"))
		draw_string(get_theme_default_font(),Vector2(3,size.y-8),title,HORIZONTAL_ALIGNMENT_CENTER,size.x-6,11,Color("e1ebf7"))
