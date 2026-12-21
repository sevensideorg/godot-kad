extends RefCounted

# Procedural packages inferred from the actual pad layout. These are visual
# approximations, not mechanical models or courtyard/clearance constraints.
const Studio = preload("res://studio.gd")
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
var markings := 0

func finish() -> void:
	solid.instance(group,Studio.plastic,true)
	metal.instance(group,Studio.plating,true)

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
	solid.pose=Transform3D.IDENTITY
	return {"pose":solid.pose,"box":triangles(model,center),"side":side}

func triangles(model: Dictionary, center: Vector2) -> AABB:
	var material: String=model.get("material","step")
	var batch := metal if material in ["steel","gold"] else solid
	var points := PackedVector3Array()
	var tint: Color={"steel":STEEL,"body":BLACK,"gold":GOLD,"ceramic":WHITE,"lens":Color("f6aa35")}.get(material,Color("97b9cd"))
	if model.get("conflict",false): tint=Color("ff5346")
	var box := AABB()
	for v in model.vertices:
		var p := Vector3(v[0]-center.x,v[2],-v[1]-center.y)
		box=AABB(p,Vector3.ZERO) if points.is_empty() else box.expand(p)
		points.append(p)
	for face in model.faces:
		var a := points[int(face[0])]
		var b := points[int(face[1])]
		var c := points[int(face[2])]
		batch.triangle(a,b,c,tint,(b-a).cross(c-a))
	return box

func add(fp: Dictionary, origin: Vector2, thickness: float,profiles: Dictionary={}) -> Dictionary:
	var at := View.mm(fp.position)-origin
	var basis := Basis(Vector3.UP,deg_to_rad(float(fp.angle)))
	if side<0: basis=basis*Basis(Vector3.RIGHT,PI)
	var frame := Transform3D(basis,Batch.v(at,side*thickness*0.5))
	solid.pose=frame
	metal.pose=frame
	ink.pose=frame
	if fp.has("mesh"):
		var box := AABB()
		for group_mesh in fp.mesh:
			var bounds := triangles(group_mesh,Vector2.ZERO)
			box=box.merge(bounds) if box.has_volume() else bounds
		return {"pose":frame,"box":box,"side":side}
	var dims: Array=fp.get("visual",{}).get("dimensionsMm",[])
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
		pads.append({"at":p,"size":extent,"type":pad.kind,"number":pad.number,"drill":pad.get("drillSize",null)})
		through=through or pad.kind=="thru_hole"
	if pads.is_empty(): return {}
	var center := bounds.get_center()
	var size := bounds.size
	var height := 1.0
	var package: String=fp.package.to_upper()
	var ref: String=fp.ref.to_upper()
	var label_pos := center-Vector2(0,size.y/2+0.86)
	var body := fab_bounds(fp,profiles)
	var family := "estimated"
	if "USB" in package:
		family="usb"
		if not body.has_area(): body=Rect2(center-Vector2(3.4+size.x*0.49,4.47),Vector2(6.8,8.94))
		height=3.16 if "USB4125" in package else 3.26
		usb(body,pads,height)
		bounds=bounds.merge(body)
		label_pos=body.get_center()-Vector2(0,body.size.y/2+0.9)
	elif "QFN" in package or "QFPN" in package or "DFN" in package:
		family="leadless"
		if not body.has_area(): body=Rect2(center-size*0.43,size*0.86)
		height=0.55 if "UFQFPN" in package else 0.9
		leadless(fp,body,pads,height)
		bounds=bounds.merge(body)
	elif through and (ref.begins_with("J") or "HEADER" in package or "CONN" in package):
		family="header"
		height=header(pads,thickness,dims)
		bounds=bounds.grow(0.33)
		# Keep long header legends on the interior side of the footprint.
		label_pos=center+Vector2(0,(-1 if at.y>0 else 1)*(size.y/2+1.15))
	elif ref.begins_with("SW") or "SWITCH" in package:
		height=switch_body(center,size,pads)
	elif ref.begins_with("Y") or "CRYSTAL" in package:
		for p in pads: metal.block(p.at,p.size*0.86,0.04,0.32,STEEL,0.09)
		solid.block(center,size*0.93,0.25,0.47,BLACK,0.3)
		metal.block(center,size*0.93,0.45,0.57,STEEL,0.38,0.05)
		metal.block(center,size*0.86,0.57,1.15,Color("adb6bf"),0.5,0.13)
		solid.block(center-Vector2(size.x*0.28,size.y*0.2),Vector2.ONE*0.28,1.15,1.17,BLACK,0.14)
		mark(fp.value,center,1.15,size.x*0.65,BLACK)
		height=1.17
	elif pads.size()==2 and not through:
		height=passive(fp,center,size,pads,dims)
	elif not through and (ref.begins_with("U") or package.contains("SOIC") or package.contains("QFP") or package.contains("SOT")):
		height=chip(fp,center,size,pads,dims)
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
	var bottom := -thickness-1.15 if family=="header" else -0.9 if family=="usb" else 0.0
	var minimum := Batch.v(bounds.position,bottom)
	return {"pose":frame,"box":AABB(minimum,Batch.v(bounds.size,height-bottom+0.03)),"side":side,"family":family}

func header(pads: Array, thickness: float,dims: Array) -> float:
	var height := 0.0
	for p in pads:
		if p.type!="thru_hole": continue
		var width: float=dims[0] if dims else clampf(minf(p.size.x,p.size.y)*1.46,1.0,2.48)
		var pin: float=dims[1] if dims else width*0.235
		var tip: float=dims[2] if dims else width*2.92
		height=maxf(height,tip)
		solid.block(p.at,Vector2.ONE*width,0.06,width*0.89,BLACK,width*0.14,0.14)
		solid.block(p.at,Vector2.ONE*pin*1.65,width*0.88,width*0.92,Color("12161b"),0.09)
		metal.block(p.at,Vector2.ONE*pin*1.26,width*0.92,width*0.97,Color("c99a55"),0.04,0.05)
		metal.block(p.at,Vector2.ONE*pin,-thickness-1.15,tip,GOLD,0.0,pin*0.33)
	return height

# F.Fab supplies the body in footprint-local coordinates, shared by board and
# portrait rendering. Heights remain nominal visual approximations.
func fab_bounds(fp: Dictionary,profiles: Dictionary) -> Rect2:
	var bounds := Rect2()
	for element in profiles.get(fp.get("graphicsRef",""),{}).get("elements",[]):
		if element.layer!="F.Fab" or not element.closed: continue
		for point in element.points:
			var p := View.mm(point)*Vector2(1,side)
			bounds=Rect2(p,Vector2(0.000001,0.000001)) if not bounds.has_area() else bounds.expand(p)
	return bounds

func leadless(fp: Dictionary,body: Rect2,pads: Array,h: float) -> void:
	for p in pads:
		# Paste apertures are not terminals. Exposed pads stay under the body.
		if p.number=="" or p.type!="smd": continue
		# Solder lands extend beyond a leadless body; the actual terminals do not.
		var terminal := Rect2(p.at-p.size/2,p.size).intersection(body)
		if terminal.has_area(): metal.block(terminal.get_center(),terminal.size,0.01,0.09,STEEL,0.035)
	var c := body.get_center()
	solid.block(c,body.size,0.07,h,BLACK,0.09,0.06)
	var first: Vector2= pads.filter(func(p): return p.number=="1")[0].at if pads.any(func(p): return p.number=="1") else body.position
	var r := clampf(minf(body.size.x,body.size.y)*0.04,0.08,0.18)
	solid.block(c+(body.size/2-Vector2.ONE*(r+0.15))*(first-c).sign(),Vector2.ONE*r*2,h,h+0.012,Color("10141c"),r)
	mark(fp.value,c,h,body.size.x*0.85,Color("acb2b8"))

func usb(body: Rect2,pads: Array,h: float) -> void:
	var center := body.get_center()
	var contacts := Vector2.ZERO
	var count := 0
	for p in pads:
		if p.type=="np_thru_hole": continue
		var span: Vector2=View.mm(p.drill)*0.92 if p.drill!=null else p.size*0.86
		metal.block(p.at,span,-0.9 if p.type=="thru_hole" else 0.02,0.18,STEEL,0.08)
		if p.type=="smd": contacts+=p.at; count+=1
	# The contact row is behind the mouth. Keep this direction local so rotation
	# and bottom-side transforms use the same frame as the footprint and picking.
	var behind := contacts/maxi(1,count)-center
	var front := Vector2(-signf(behind.x),0) if absf(behind.x)>absf(behind.y) else Vector2(0,-signf(behind.y))
	if front==Vector2.ZERO: front=Vector2.DOWN
	var turn := Vector2.DOWN.angle_to(front)
	var length := body.size.y if front.x==0 else body.size.x
	var width := body.size.x if front.x==0 else body.size.y
	var pose := metal.pose
	var local := pose*Transform3D(Basis(Vector3.UP,-turn),Batch.v(center,0))
	metal.pose=local*Transform3D(Basis(Vector3.RIGHT,Vector3.FORWARD,Vector3.UP),Vector3(0,h/2,0))
	var outer := Batch.rounded(Vector2.ZERO,Vector2(width,h-0.06),(h-0.06)/2,0,7)
	var inner := Batch.rounded(Vector2.ZERO,Vector2(width-0.48,h-0.54),(h-0.54)/2,0,7)
	var lip := Batch.rounded(Vector2.ZERO,Vector2(width-0.15,h-0.21),(h-0.21)/2,0,7)
	var x := length/2
	metal.side(outer,outer,-x+0.08,x,STEEL)
	metal.side(lip,outer,-x,-x+0.08,STEEL)
	metal.side(lip,inner,-x,-x+0.2,STEEL,true)
	metal.side(inner,inner,-x+0.2,x,Color("616974"),true)
	metal.cap(outer,x,STEEL)
	metal.cap(inner,length*0.16,BLACK,-1)
	metal.pose=local
	solid.pose=local
	solid.block(Vector2.ZERO,Vector2(width-2.2,length-1.3),h*0.43,h*0.57,Color("192537"),0.25,0.06)
	for i in 12:
		metal.block(Vector2((i-5.5)*0.5,length*0.21),Vector2(0.23,2.1),h*0.57,h*0.59,GOLD,0.07,0.02)
	for s in [-1,1]:
		metal.block(Vector2(s*1.82,-0.55),Vector2(0.35,1.38),h-0.06,h,Color("616974"),0.06,0.025)
	solid.pose=pose
	metal.pose=pose

func switch_body(c: Vector2,size: Vector2,pads: Array) -> float:
	for p in pads: metal.block(p.at,p.size*0.88,0.04,0.38,STEEL,0.08)
	var span := size*Vector2(0.75,0.99)
	solid.block(c,span,0.16,1.85,BLACK,0.28,0.12)
	metal.block(c,span*0.96,1.84,2.08,STEEL,0.38,0.09)
	for sign_x in [-1,1]:
		for sign_y in [-1,1]:
			solid.block(c+Vector2(sign_x,sign_y)*span*0.37,Vector2.ONE*0.45,2.08,2.22,BLACK,0.22,0.04)
	var r := minf(span.x,span.y)*0.31
	solid.block(c,Vector2.ONE*r*2.36,2.08,2.13,Color("13171f"),r*1.18)
	solid.block(c,Vector2.ONE*r*2,2.13,3.45,Color("292e39"),r,0.2)
	return 3.45

func passive(fp: Dictionary,c: Vector2,size: Vector2,pads: Array,dims: Array) -> float:
	var along_x := absf(pads[0].at.x-pads[1].at.x)>=absf(pads[0].at.y-pads[1].at.y)
	var h := minf(size.x,size.y)*0.53
	var resistor: bool=fp.ref.begins_with("R")
	var led: bool=fp.ref.begins_with("D") or "LED" in fp.package.to_upper()
	if resistor or led: h*=0.56
	var span := size*(Vector2(0.72,0.85) if along_x else Vector2(0.85,0.72))
	if dims:
		span=Vector2(dims[0],dims[1]) if along_x else Vector2(dims[1],dims[0])
		h=dims[2]-0.14
	solid.block(c,span,0.09,0.09+h,WHITE if resistor or led else Color("ad7853"),0.07,0.06)
	for p in pads:
		var end: Vector2=p.size*(Vector2(0.52,0.84) if along_x else Vector2(0.84,0.52))
		metal.block(c.lerp(p.at,0.95),end,0.04,0.14+h,STEEL,0.07,0.06)
	if led:
		var lens := span*(Vector2(0.59,0.88) if along_x else Vector2(0.88,0.59))
		solid.block(c,lens,h+0.09,h+0.39,Color("e7eca7"),0.12,0.12)
		solid.block(c,lens*0.54,h+0.39,h+0.40,Color("ffc745"),0.06)
		return h+0.40
	if resistor:
		solid.block(c,span*0.98,h+0.09,h+0.13,BLACK,0.04,0.015)
		mark(fp.value,c,h+0.13,span.x*0.5,WHITE)
	return 0.14+h

func mark(value: String,c: Vector2,h: float,width: float,tint: Color) -> void:
	if markings>=350 or value.is_empty(): return
	print_on(group,solid.pose.translated_local(Batch.v(c,h+0.012)),value,minf(width/value.length(),0.95),tint)
	markings+=1

# Stamp each gull-wing lead from one continuous section in the radial plane.
func lead(at: Vector2,axis: Vector2,reach: float,width: float,foot: float,h: float) -> void:
	var profile := PackedVector2Array([
		Vector2(-reach-0.05,h-0.12),Vector2(-reach*0.72,h-0.12),
		Vector2(-reach*0.36,0.14),Vector2(-reach*0.19,0.055),Vector2(foot,0.055),
		Vector2(foot,0.175),Vector2(-reach*0.16,0.175),Vector2(-reach*0.24,0.23),
		Vector2(-reach*0.58,h-0.06),Vector2(-reach*0.71,h),Vector2(-reach-0.05,h)])
	var pose := metal.pose
	metal.pose=pose*Transform3D(Basis(Batch.v(axis,0),Batch.v(axis.orthogonal(),0),Vector3.UP),Batch.v(at,0))
	metal.side(profile,profile,-width/2,width/2,STEEL)
	for sign_y in [-1,1]: metal.sheet([profile],sign_y*width/2,STEEL,sign_y)
	metal.pose=pose

func chip(fp: Dictionary,c: Vector2,size: Vector2,pads: Array,dims: Array) -> float:
	var span := size
	for p in pads:
		if p.size.x>p.size.y*1.3: span.x=minf(span.x,size.x-p.size.x*2.25)
		if p.size.y>p.size.x*1.3: span.y=minf(span.y,size.y-p.size.y*2.25)
	span=span.max(size*0.47).min(size*0.96)
	var h := clampf(minf(size.x,size.y)*0.28,0.97,1.72)
	if dims:
		span=Vector2(dims[0],dims[1])
		h=dims[2]
	for p in pads:
		var d: Vector2=p.at-c
		var along_x: bool=absf(d.x/span.x)>absf(d.y/span.y)
		var width := minf(p.size.x,p.size.y)*0.67
		var reach := absf(d.x)-span.x/2 if along_x else absf(d.y)-span.y/2
		if reach<=0: continue
		var axis := Vector2(signf(d.x),0) if along_x else Vector2(0,signf(d.y))
		lead(p.at,axis,reach,width,maxf(p.size.x,p.size.y)*0.28,h*0.6)
	solid.block(c,span,0.22,h*0.56,Color("1d2028"),0.12,0.05)
	solid.block(c,span*0.992,h*0.56,h,BLACK,0.14,0.15)
	var pin: Vector2=pads[0].at-c
	var r := clampf(minf(span.x,span.y)*0.045,0.11,0.31)
	solid.block(c+(span*0.5-Vector2.ONE*(r+0.23))*pin.sign(),Vector2.ONE*r*2,h,h+0.018,Color("10141c"),r)
	mark(fp.value,c,h,span.x,Color("acb2b8"))
	return h
