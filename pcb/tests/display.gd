extends SceneTree

const Parts = preload("res://preview_parts.gd")
const Layout = preload("res://schematic_layout.gd")
const View = preload("res://board_view.gd")
var failed := false

func check(ok: bool,message: String) -> void:
	if not ok: push_error(message); failed=true

func pad(number: String,at: Vector2,size: Vector2,kind: String="smd") -> Dictionary:
	return {"number":number,"local":[str(at.x*1e6),str(at.y*1e6)],"size":[str(size.x*1e6),str(size.y*1e6)],"kind":kind,"angle":"0"}

func package_test() -> void:
	var fp := {"id":"part","ref":"J1","value":"USB-C","package":"Connector_USB:USB4125","position":["0","0"],"angle":"0","pads":[],"graphicsRef":"body"}
	for x in [-2.75,-1.52,-0.5,0.5,1.52,2.75]: fp.pads.append(pad(str(x),Vector2(x,-3.08),Vector2(0.7,1.2)))
	for x in [-4.32,4.32]:
		for y in [-3.0,0.8]: fp.pads.append(pad("S1",Vector2(x,y),Vector2(1.1,1.7),"thru_hole"))
	var profiles := {"body":{"elements":[{"layer":"F.Fab","closed":true,"points":[["-4470000","-3400000"],["4470000","-3400000"],["4470000","3400000"],["-4470000","3400000"]]}]}}
	for bottom in [false,true]:
		var parts := Parts.new()
		parts.side=-1 if bottom else 1
		fp.angle="90"
		var p := parts.add(fp,Vector2.ZERO,1.6,profiles)
		check(p.family=="usb","shield stakes must not classify USB as a header")
		var max_height := -INF
		for v in parts.metal.vertices:
			var local: Vector3=p.pose.affine_inverse()*v
			max_height=maxf(max_height,local.y)
		check(max_height<=3.17 and max_height>3.0,"USB shell height follows package, without header pins")
		# A front face must remain open; no triangle covers the middle of the mouth.
		for i in range(0,parts.metal.vertices.size(),3):
			var a: Vector3=p.pose.affine_inverse()*parts.metal.vertices[i]
			var b: Vector3=p.pose.affine_inverse()*parts.metal.vertices[i+1]
			var c: Vector3=p.pose.affine_inverse()*parts.metal.vertices[i+2]
			if minf(a.z*parts.side,minf(b.z*parts.side,c.z*parts.side))>3.39 and maxf(a.z*parts.side,maxf(b.z*parts.side,c.z*parts.side))<3.41:
				check(not Geometry2D.point_is_inside_triangle(Vector2(0,2.4),Vector2(a.x,a.y),Vector2(b.x,b.y),Vector2(c.x,c.y)),"USB mouth capped or facing away from board edge")
		parts.group.free(); parts.legends.free()
	fp.ref="U1"; fp.package="UFQFPN-32-1EP_5x5mm"; fp.angle="0"
	fp.pads=[pad("1",Vector2(-2.4375,-1.75),Vector2(0.875,0.25)),pad("2",Vector2(2.4375,0),Vector2(0.875,0.25)),pad("33",Vector2.ZERO,Vector2(3.5,3.5)),pad("",Vector2(0.875,0.875),Vector2(1.41,1.41))]
	profiles.body.elements[0].points=[["-2500000","-2500000"],["2500000","-2500000"],["2500000","2500000"],["-2500000","2500000"]]
	var parts := Parts.new()
	var model := parts.add(fp,Vector2.ZERO,1.6,profiles)
	check(model.family=="leadless","QFN family")
	var flat := true
	for v in parts.metal.vertices:
		var p: Vector3=model.pose.affine_inverse()*v
		flat=flat and p.y<=0.091 and absf(p.x)<=2.501 and absf(p.z)<=2.501
	check(flat,"QFN terminals must stay low and inside the body perimeter")
	check(absf(model.box.end.y-0.58)<0.001,"UFQFPN nominal profile height")
	parts.group.free(); parts.legends.free()
	# Assigned meshes must take precedence over procedural package families.
	fp.mesh=[{"material":"body","vertices":[[0,0,0],[1,0,0],[0,1,1]],"faces":[[0,1,2]]}]
	parts=Parts.new()
	parts.add(fp,Vector2.ZERO,1.6,profiles)
	check(parts.solid.vertices.size()==3 and parts.metal.vertices.is_empty(),"assigned model overrides inferred QFN geometry")
	parts.group.free(); parts.legends.free()

func routing_test() -> void:
	var nets := {"a":[{"at":Vector2(0,0),"dir":Vector2.LEFT},{"at":Vector2(100,40),"dir":Vector2.LEFT}],"b":[{"at":Vector2(0,20),"dir":Vector2.LEFT},{"at":Vector2(100,80),"dir":Vector2.LEFT}]}
	check(Layout.routes(nets,[],4).is_empty(),"overlapping different-net lanes must use labels")
	var direct := {"a":[{"at":Vector2(0,0),"dir":Vector2.RIGHT},{"at":Vector2(100,0),"dir":Vector2.LEFT}]}
	check(Layout.routes(direct,[],4).has("a"),"unambiguous wire remains visible")
	check(Layout.routes(direct,[Rect2(40,-10,20,20)],4).is_empty(),"wire must not traverse another symbol")
	var pin := {"offset":["0","25400000"],"tip":["0","22860000"],"net":"gnd","name":"GND","label":"VSS","number":"5"}
	var duplicate := pin.duplicate(true); duplicate.number="33"
	var s := {"pins":[pin,duplicate],"strokes":[],"halfHeight":"5080000","drawings":[{"points":[["-15240000","-25400000"],["15240000","22860000"]]}]}
	check(Layout.pins(s).size()==1 and Layout.pins(s)[0].number=="5,33","stacked pins need one label with both terminal numbers")
	check(Layout.outward(s,pin)==Vector2.DOWN,"vertical pin direction")
	check(is_equal_approx(Layout.bounds(s,1).position.y,-25.4) and is_equal_approx(Layout.bounds(s,1).end.y,25.4),"real body and pins determine label extent")

func bounds_test() -> void:
	# Header origin is pin 1, not the centre of its 25 mm body.
	var fp := {"id":"header","layer":"F.Cu","angle":"0","position":["75000000","10000000"],
		"geometryBounds":[["-1795000","-1795000"],["1795000","24655000"]],
		"pads":[pad("1",Vector2.ZERO,Vector2(1.7,1.7),"thru_hole"),pad("10",Vector2(0,22.86),Vector2(1.7,1.7),"thru_hole")]}
	var v := View.new()
	v.layers["F.Cu"]=true
	v.layers["B.Cu"]=true
	for flipped in [false,true]:
		fp.layer="B.Cu" if flipped else "F.Cu"
		fp.geometryBounds=[["-1795000","-24655000"],["1795000","1795000"]] if flipped else [["-1795000","-1795000"],["1795000","24655000"]]
		fp.pads[1].local=["0","-22860000" if flipped else "22860000"]
		var box := View.body(fp)
		check(box.size.is_equal_approx(Vector2(3.59,26.45)),"header must retain offset bounds on either side")
		for degrees in [0,90,180,270,37]:
			fp.angle=str(degrees)
			var pose := Transform2D(-deg_to_rad(degrees),View.mm(fp.position))
			v.parts=View.Grid.new()
			v.parts.add(fp,(pose*box).grow(0.4))
			v.bodies[fp.id]=box
			check(v.part_at(pose*box.get_center()).get("id")==fp.id,"rotated/flipped header centre selectable")
			check(v.part_at(pose*Vector2(0,10 if flipped else -10)).is_empty(),"phantom opposite half must not be selectable")
			v.selection={fp.id:true}; v.selected=fp.id; v.by_id[fp.id]=fp
			v.routing={"chosen":{}}
			v.size=Vector2(1000,700); v.base_scale=10
			v.focus_selection()
			check(v.screen(pose*box.get_center()).is_equal_approx(v.size/2),"Frame must centre the actual offset body")
	var rotated := {"angle":"0","pads":[pad("1",Vector2(4,6),Vector2(2,4))]}
	rotated.pads[0].angle="90"
	check(View.body(rotated).is_equal_approx(Rect2(2,5,4,2)),"pad-only bounds include rotated pad size without forcing the origin inside")
	check(View.body({"angle":"0","pads":[]}).is_equal_approx(Rect2(-1.1,-0.8,2.2,1.6)),"empty geometry keeps the small fallback envelope")
	v.hover_layer.free()
	v.free()

func _initialize() -> void:
	var host := preload("res://rendering/host.gd").new()
	check(host.read_only_tree(),"empty snapshot host is read-only")
	host.add_child(Window.new())
	check(not host.read_only_tree(),"snapshot host rejects editor dialogs")
	host.free()
	bounds_test()
	package_test()
	routing_test()
	print("Footprint bounds, package geometry and schematic display: "+("FAIL" if failed else "PASS"))
	quit(1 if failed else 0)
