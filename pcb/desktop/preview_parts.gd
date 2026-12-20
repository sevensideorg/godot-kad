extends RefCounted

# Procedural packages inferred from the actual pad layout. These are visual
# approximations, not mechanical models or courtyard/clearance constraints.
const Batch = preload("res://mesh_batch.gd")
const View = preload("res://board_view.gd")
const BLACK := Color("292d35")
const STEEL := Color("ccd3d8")
const GOLD := Color("f6c165")
const WHITE := Color("eff2df")
var solid := Batch.new()
var metal := Batch.new()
var ink := Batch.new()
var group := Node3D.new()
var legends := Node3D.new()
var side := 1.0
var labels := 0

static func print_on(parent: Node3D, pose: Transform3D, value: String, scale: float, tint: Color) -> void:
	var label := Label3D.new()
	label.text=value
	label.font_size=48
	label.pixel_size=scale/38.0
	label.outline_size=0
	label.modulate=tint
	label.shaded=false
	label.double_sided=false
	label.transform=pose*Transform3D(Basis(Vector3.RIGHT,-PI/2),Vector3.ZERO)
	parent.add_child(label)

func step_mesh(model: Dictionary, center: Vector2) -> Dictionary:
	var points := PackedVector3Array()
	var tint := Color("ff5346") if model.conflict else Color("97b9cd")
	var box := AABB()
	for v in model.vertices:
		var p := Vector3(v[0]-center.x,v[2],-v[1]-center.y)
		box=AABB(p,Vector3.ZERO) if points.is_empty() else box.expand(p)
		points.append(p)
	solid.pose=Transform3D.IDENTITY
	for face in model.faces:
		var a := points[int(face[0])]
		var b := points[int(face[1])]
		var c := points[int(face[2])]
		solid.triangle(a,b,c,tint,(b-a).cross(c-a))
	return {"pose":Transform3D.IDENTITY,"box":box,"side":side}

func add(fp: Dictionary, origin: Vector2, thickness: float) -> Dictionary:
	var at := View.mm(fp.position)-origin
	var basis := Basis(Vector3.UP,deg_to_rad(float(fp.angle)))
	if side<0: basis=basis*Basis(Vector3.RIGHT,PI)
	var frame := Transform3D(basis,Batch.v(at,side*thickness*0.5))
	solid.pose=frame
	metal.pose=frame
	ink.pose=frame
	var pads := []
	var bounds := Rect2()
	var through := false
	for pad in fp.pads:
		var p := View.mm(pad.local)*Vector2(1,side)
		var span := View.mm(pad.size)
		var a := deg_to_rad(float(fp.angle)-float(pad.angle))
		var extent := Vector2(span.x,0).rotated(a).abs()+Vector2(0,span.y).rotated(a).abs()
		var rect := Rect2(p-extent/2,extent)
		bounds=rect if pads.is_empty() else bounds.merge(rect)
		pads.append({"at":p,"size":extent,"type":pad.kind})
		through=through or pad.kind=="thru_hole"
	if pads.is_empty(): return {}
	var center := bounds.get_center()
	var size := bounds.size
	var height := 1.0
	var package: String=fp.package.to_upper()
	var ref: String=fp.ref.to_upper()
	var label_pos := center-Vector2(0,size.y/2+0.86)
	if through and (ref.begins_with("J") or "HEADER" in package or "CONN" in package):
		height=header(pads,thickness)
		bounds=bounds.grow(0.33)
		# Keep long header legends on the interior side of the footprint.
		label_pos=center+Vector2(0,(-1 if at.y>0 else 1)*(size.y/2+1.15))
	elif "USB" in package:
		bounds=usb(center,size,pads)
		height=3.18
		label_pos=bounds.get_center()-Vector2(0,bounds.size.y/2+0.9)
	elif ref.begins_with("SW") or "SWITCH" in package:
		height=switch_body(center,size,pads)
	elif ref.begins_with("Y") or "CRYSTAL" in package:
		for p in pads: metal.block(p.at,p.size*0.86,0.04,0.32,STEEL,0.09)
		solid.block(center,size*0.93,0.25,0.47,BLACK,0.3)
		metal.block(center,size*0.88,0.44,1.15,STEEL,0.5,0.12)
		solid.block(center-Vector2(size.x*0.28,size.y*0.2),Vector2.ONE*0.28,1.15,1.17,BLACK,0.14)
		height=1.17
	elif pads.size()==2 and not through:
		height=passive(ref,center,size,pads)
	elif not through and (ref.begins_with("U") or package.contains("SOIC") or package.contains("QFP") or package.contains("SOT")):
		height=chip(fp,center,size,pads)
	elif ref.begins_with("H") or package.contains("MOUNTINGHOLE") or ref.begins_with("TP"):
		height=0.08
	else:
		height=clampf(size.y*0.45,0.65,4.0)
		solid.block(center,size*0.78,0.1,height,BLACK,0.12,0.08)
	if labels<350 and not fp.has("reference"):
		print_on(legends,frame.translated_local(Batch.v(label_pos,0.06)),fp.ref,0.97,WHITE)
		labels+=1
	if size.x>2.0 and size.y>1.5 and not through:
		var half := bounds.size*0.5+Vector2.ONE*0.15
		for s in [Vector2(-1,-1),Vector2(-1,1),Vector2(1,1),Vector2(1,-1)]:
			var p: Vector2= bounds.get_center()+s*half
			ink.stroke(p,p-Vector2(s.x*0.55,0),0.09,0.055,WHITE)
			ink.stroke(p,p-Vector2(0,s.y*0.55),0.09,0.055,WHITE)
	var minimum := Batch.v(bounds.position,0)
	return {"pose":frame,"box":AABB(minimum,Batch.v(bounds.size,height)),"side":side}

func header(pads: Array, thickness: float) -> float:
	var height := 0.0
	for p in pads:
		if p.type!="thru_hole": continue
		var width := clampf(minf(p.size.x,p.size.y)*1.46,1.0,2.48)
		var pin := width*0.235
		height=maxf(height,width*2.92)
		solid.block(p.at,Vector2.ONE*width,0.06,width*0.89,BLACK,width*0.14,0.14)
		solid.block(p.at,Vector2.ONE*pin*1.65,width*0.88,width*0.92,Color("12161b"),0.09)
		metal.block(p.at,Vector2.ONE*pin,-thickness-1.15,width*2.92,GOLD,0.0,0.19)
	return height

func usb(center: Vector2,size: Vector2,pads: Array) -> Rect2:
	var length := maxf(6.8,size.x)
	var width := maxf(8.8,size.y+0.8)
	var c := center-Vector2(length*0.49,0)
	for p in pads: metal.block(p.at,p.size*0.88,0.05,0.3,STEEL)
	metal.block(c,Vector2(length,width),0.05,0.32,STEEL,0.24)
	metal.block(c,Vector2(length,width),2.9,3.18,STEEL,0.26,0.1)
	for s in [-1,1]:
		metal.block(c+Vector2(0,s*(width/2-0.2)),Vector2(length,0.4),0.2,3.02,STEEL,0.15)
		solid.block(c+Vector2(0.6,s*2.5),Vector2(1.1,0.6),3.18,3.2,Color("656971"),0.1)
	solid.block(c+Vector2(length*0.27,0),Vector2(length*0.43,width-0.6),0.29,2.92,BLACK,0.1)
	solid.block(c,Vector2(length-0.38,width*0.75),1.38,1.81,Color("202938"),0.2)
	for i in 12:
		metal.block(c+Vector2(-length*0.25,(i-5.5)*0.45),Vector2(2.2,0.21),1.81,1.84,GOLD)
	return Rect2(c-Vector2(length,width)/2,Vector2(length,width))

func switch_body(c: Vector2,size: Vector2,pads: Array) -> float:
	for p in pads: metal.block(p.at,p.size*0.88,0.04,0.38,STEEL,0.08)
	var span := size*Vector2(0.75,0.99)
	solid.block(c,span,0.16,1.85,BLACK,0.28,0.12)
	metal.block(c,span*0.96,1.84,2.08,STEEL,0.38,0.09)
	for sign_x in [-1,1]:
		for sign_y in [-1,1]:
			solid.block(c+Vector2(sign_x,sign_y)*span*0.37,Vector2.ONE*0.45,2.08,2.22,BLACK,0.22,0.04)
	var r := minf(span.x,span.y)*0.31
	solid.block(c,Vector2.ONE*r*2,2.08,3.45,Color("242832"),r,0.15)
	return 3.45

func passive(ref: String,c: Vector2,size: Vector2,pads: Array) -> float:
	var along_x := absf(pads[0].at.x-pads[1].at.x)>=absf(pads[0].at.y-pads[1].at.y)
	var h := minf(size.x,size.y)*0.53
	var tint := Color("b58b60") if ref.begins_with("C") else Color("292d35")
	if ref.begins_with("D"): tint=Color("a7ef75")
	var span := size*(Vector2(0.72,0.85) if along_x else Vector2(0.85,0.72))
	solid.block(c,span,0.09,0.09+h,tint,0.06,0.05)
	for p in pads:
		var end: Vector2= p.size*(Vector2(0.52,0.84) if along_x else Vector2(0.84,0.52))
		metal.block(c.lerp(p.at,0.95),end,0.04,0.1+h,STEEL,0.05,0.06)
	if ref.begins_with("D"):
		solid.block(c,span*Vector2(0.42,0.75),h+0.09,h+0.26,Color("e5fa96"),0.08)
	return 0.11+h

func chip(fp: Dictionary,c: Vector2,size: Vector2,pads: Array) -> float:
	var span := size
	for p in pads:
		if p.size.x>p.size.y*1.3: span.x=minf(span.x,size.x-p.size.x*2.25)
		if p.size.y>p.size.x*1.3: span.y=minf(span.y,size.y-p.size.y*2.25)
	span=span.max(size*0.47).min(size*0.96)
	var h := clampf(minf(size.x,size.y)*0.28,0.97,1.72)
	for p in pads:
		var d: Vector2=p.at-c
		var along_x: bool=absf(d.x/span.x)>absf(d.y/span.y)
		var width := minf(p.size.x,p.size.y)*0.67
		var reach := absf(d.x)-span.x/2 if along_x else absf(d.y)-span.y/2
		if reach<=0: continue
		var axis := Vector2(signf(d.x),0) if along_x else Vector2(0,signf(d.y))
		var foot: Vector2=p.at+axis*maxf(p.size.x,p.size.y)*0.28
		var leg := c+Vector2(d.x,d.y)-axis*reach*0.48
		var tip: Vector2= p.at-axis*(reach+0.06)
		metal.block((leg+foot)/2,(foot-leg).abs()+Vector2.ONE*width*0.85,0.055,0.23,STEEL,0.04)
		metal.block(leg,Vector2.ONE*width,0.12,h*0.56,STEEL,0.045,0.04)
		metal.block((leg+tip)/2,(leg-tip).abs()+Vector2.ONE*width,h*0.49,h*0.6,STEEL,0.035,0.035)
	solid.block(c,span,0.25,h,BLACK,0.14,0.12)
	var pin: Vector2=pads[0].at-c
	var r := clampf(minf(span.x,span.y)*0.045,0.11,0.31)
	solid.block(c+(span*0.5-Vector2.ONE*(r+0.23))*pin.sign(),Vector2.ONE*r*2,h,h+0.018,Color("10141c"),r)
	if labels<350 and not fp.value.is_empty():
		var font_size := minf(span.x/maxi(fp.value.length(),1)*1.10,0.95)
		print_on(group,solid.pose.translated_local(Batch.v(c,h+0.035)),fp.value,font_size,Color("acb2b8"))
	return h
