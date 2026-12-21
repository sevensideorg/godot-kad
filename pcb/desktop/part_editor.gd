extends Window

const Preview = preload("res://land_preview.gd")
const TYPES := ["passive","input","output","bidirectional","power_in","power_out","no_connect","unspecified","free","tri_state","open_collector","open_emitter"]
const KINDS := ["smd","thru_hole","np_thru_hole"]
const SHAPES := ["rect","roundrect","circle","oval"]
const HEADERS := ["Pin","Name","Electrical","X","Y","W","H","Drill X","Drill Y","Angle","Shape","Mask Δ","Paste Δ","Paste ratio","Mask","Paste","Kind","Unit"]
var editor
var worker := preload("res://client.gd").new()
var fields := {}
var pads := Tree.new()
var drawing := Control.new()
var note := Label.new()
var save_button: Button
var spec := {}
var part := {}
var pending := ""
var using_saved := false
var base := ""
var directory := ""
var source_kind := OptionButton.new()
var mounting := OptionButton.new()
var count := SpinBox.new()
var pitch := SpinBox.new()
var hole := SpinBox.new()
var file := FileDialog.new()

func setup(app) -> void:
	editor=app
	title="Part editor · versioned symbol and land pattern"
	min_size=Vector2i(880,600)
	size=Vector2i(1100,760)
	transient=true
	visible=false
	close_requested.connect(close)
	add_child(worker)
	worker.reply.connect(receive)
	worker.unavailable.connect(func(message): pending=""; using_saved=false; note.text=message; save_button.disabled=false)
	var box := VBoxContainer.new()
	add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bar := HBoxContainer.new()
	box.add_child(bar)
	editor.button(bar,"New","",fresh)
	editor.button(bar,"Open cad.json…","Folder",choose)
	var heading: Label=editor.label(bar,"Canonical front coordinates in mm · Mounting is applied on placement",true)
	heading.clip_text=true
	var identity := GridContainer.new()
	identity.columns=8
	box.add_child(identity)
	for key in ["ID","Version","Manufacturer","MPN","Prefix","Pin 1","Body W","Body H"]:
		editor.label(identity,key)
		var input := LineEdit.new()
		input.custom_minimum_size.x=125
		fields[key]=input
		identity.add_child(input)
	var evidence := GridContainer.new()
	evidence.columns=4
	box.add_child(evidence)
	for key in ["Citation","License","Confirmed","Estimated","Evidence file","3D part.json"]:
		editor.label(evidence,key)
		var input := LineEdit.new()
		input.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		input.custom_minimum_size.x=230
		fields[key]=input
		evidence.add_child(input)
	var options := HFlowContainer.new()
	box.add_child(options)
	for key in ["drawing","measurement","photo","name","cad"]: source_kind.add_item(key)
	options.add_child(source_kind)
	mounting.add_item("Front · F.Cu")
	mounting.add_item("Back · B.Cu")
	options.add_child(mounting)
	editor.label(options,"Row count")
	count.min_value=1;count.max_value=64;count.value=2
	options.add_child(count)
	editor.label(options,"Pitch")
	pitch.min_value=0.05;pitch.max_value=50;pitch.step=0.01;pitch.value=2.54
	options.add_child(pitch)
	editor.label(options,"Drill (0=SMD)")
	hole.max_value=10;hole.step=0.01;hole.value=0.92
	options.add_child(hole)
	editor.button(options,"Generate row","",generate)
	editor.button(options,"Add hole","",add_hole)
	editor.button(options,"Remove row","",remove_row)
	pads.columns=HEADERS.size()
	pads.hide_root=true
	pads.column_titles_visible=true
	pads.select_mode=Tree.SELECT_SINGLE
	pads.custom_minimum_size.y=200
	for i in HEADERS.size():
		pads.set_column_title(i,HEADERS[i])
		pads.set_column_custom_minimum_width(i,90 if i in [1,2,10,16] else 62)
		pads.set_column_clip_content(i,true)
	box.add_child(pads)
	pads.size_flags_vertical=Control.SIZE_EXPAND_FILL
	drawing.custom_minimum_size.y=180
	drawing.size_flags_vertical=Control.SIZE_EXPAND_FILL
	drawing.draw.connect(func(): Preview.draw(drawing,part))
	box.add_child(drawing)
	note.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note)
	var footer := HBoxContainer.new()
	box.add_child(footer)
	editor.button(footer,"Preview / validate","",preview)
	save_button=editor.button(footer,"Save fresh version","",publish)
	editor.button(footer,"Use saved library","",use_library)
	editor.button(footer,"Close","",close)
	add_child(file)
	file.access=FileDialog.ACCESS_FILESYSTEM
	file.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	file.filters=PackedStringArray(["cad.json ; Authored CAD part"])
	file.file_selected.connect(read)

func open() -> void:
	directory=editor.board_path.get_base_dir()
	if spec.is_empty(): fresh()
	show()
	grab_focus()

func close() -> void:
	using_saved=false
	hide()
	worker.close()
	pending=""

func fresh() -> void:
	if pending!="": return
	using_saved=false
	base=""
	part={}
	load_spec({"id":"custom-part","version":"1","manufacturer":"Custom","mpn":"Custom-2","units":"mm","mounting":"F.Cu","pin1":"1","body":[6.4,4.4],"source":{"kind":"measurement","reference":""},"license":"","confirmed":["pads","body","pinout"],"estimated":[],"pads":[],"symbol":{"prefix":"J","pins":[]}})
	note.text="Enter source and license. Generated numbering is provisional until checked against your drawing."

func choose() -> void:
	if pending!="": return
	file.current_dir=directory
	file.popup_centered_ratio(0.75)

func read(path: String) -> void:
	if pending!="": return
	base=path.get_base_dir()
	send("partShow",{"input":path})

func load_spec(value: Dictionary) -> void:
	spec=value.duplicate(true)
	for pair in [["ID","id"],["Version","version"],["Manufacturer","manufacturer"],["MPN","mpn"],["Pin 1","pin1"],["License","license"]]: fields[pair[0]].text=str(value[pair[1]])
	fields["Prefix"].text=value.symbol.prefix
	fields["Body W"].text=str(value.body[0]);fields["Body H"].text=str(value.body[1])
	fields["Citation"].text=value.source.reference
	fields["Evidence file"].text=value.source.get("file","")
	fields["3D part.json"].text=value.get("model","")
	fields["Confirmed"].text=", ".join(value.confirmed)
	fields["Estimated"].text=", ".join(value.estimated)
	source_kind.select(["drawing","measurement","photo","name","cad"].find(value.source.kind))
	mounting.select(int(value.mounting=="B.Cu"))
	pads.clear()
	var root := pads.create_item()
	var pins := {}
	for pin in value.symbol.pins: pins[pin.number]=pin
	for pad in value.pads: row(root,pad,pins.get(pad.number,{}))
	drawing.queue_redraw()

func row(root: TreeItem,pad: Dictionary,pin: Dictionary) -> void:
	var item := pads.create_item(root)
	item.set_metadata(0,{"pad":pad.duplicate(true),"pin":pin.duplicate(true)})
	var drill: Array=pad.get("drill",[0,0])
	var values := [pad.number,pin.get("label",""),TYPES.find(pin.get("type","passive")),pad.position[0],pad.position[1],pad.size[0],pad.size[1],drill[0],drill[1],pad.get("angle",0),SHAPES.find(pad.shape),pad.get("maskMargin",0),pad.get("pasteMargin",0),pad.get("pasteRatio",0),pad.get("mask",true),pad.get("paste",pad.kind=="smd"),KINDS.find(pad.kind),pin.get("unit",1)]
	for i in values.size():
		item.set_editable(i,true)
		if i in [2,10,16]:
			var choices: Array=TYPES if i==2 else SHAPES if i==10 else KINDS
			item.set_cell_mode(i,TreeItem.CELL_MODE_RANGE)
			item.set_text(i,",".join(choices))
			item.set_range(i,int(values[i]))
		elif i in [14,15]:
			item.set_cell_mode(i,TreeItem.CELL_MODE_CHECK)
			item.set_checked(i,bool(values[i]))
		else: item.set_text(i,str(values[i]))

func collect() -> Dictionary:
	var value: Dictionary=spec.duplicate(true)
	for pair in [["ID","id"],["Version","version"],["Manufacturer","manufacturer"],["MPN","mpn"],["Pin 1","pin1"],["License","license"]]: value[pair[1]]=fields[pair[0]].text.strip_edges()
	if not fields["Body W"].text.is_valid_float() or not fields["Body H"].text.is_valid_float():
		note.text="Body dimensions must be numbers."
		return {}
	value.body=[float(fields["Body W"].text),float(fields["Body H"].text)]
	value.source={"kind":source_kind.get_item_text(source_kind.selected),"reference":fields["Citation"].text}
	if fields["Evidence file"].text!="": value.source.file=fields["Evidence file"].text
	value.model=fields["3D part.json"].text
	value.confirmed=Array(fields["Confirmed"].text.split(",",false)).map(func(s): return s.strip_edges())
	value.estimated=Array(fields["Estimated"].text.split(",",false)).map(func(s): return s.strip_edges())
	value.mounting="B.Cu" if mounting.selected==1 else "F.Cu"
	value.pads=[]
	value.erase("arrays")
	var pins := {}
	var item := pads.get_root().get_first_child()
	while item:
		for i in [3,4,5,6,7,8,9,11,12,13,17]:
			if not item.get_text(i).is_valid_float():
				note.text="Invalid number in "+HEADERS[i]
				return {}
		var pad: Dictionary=item.get_metadata(0).pad.duplicate(true)
		pad.number=item.get_text(0)
		pad.position=[float(item.get_text(3)),float(item.get_text(4))]
		pad.size=[float(item.get_text(5)),float(item.get_text(6))]
		pad.angle=float(item.get_text(9))
		pad.shape=SHAPES[int(item.get_range(10))]
		pad.kind=KINDS[int(item.get_range(16))]
		pad.maskMargin=float(item.get_text(11));pad.pasteMargin=float(item.get_text(12));pad.pasteRatio=float(item.get_text(13))
		pad.mask=item.is_checked(14);pad.paste=item.is_checked(15)
		if pad.kind=="smd": pad.erase("drill")
		else: pad.drill=[float(item.get_text(7)),float(item.get_text(8))]
		value.pads.append(pad)
		if pad.kind!="np_thru_hole":
			var pin: Dictionary=item.get_metadata(0).pin.duplicate(true)
			pin.number=pad.number;pin.label=item.get_text(1);pin.type=TYPES[int(item.get_range(2))];pin.unit=int(item.get_text(17))
			if pins.has(pin.number) and pins[pin.number]!=pin:
				note.text="Conflicting definitions for repeated pin "+pin.number
				return {}
			pins[pin.number]=pin
		item=item.get_next()
	value.symbol={"prefix":fields["Prefix"].text,"pins":pins.values()}
	return value

func send(command: String,request: Dictionary) -> void:
	if pending!="": return
	if worker.child.is_empty(): worker.open(editor.board_path,false)
	request.command=command
	if worker.send(request):
		pending=command
		save_button.disabled=true

func generate() -> void:
	var value := collect()
	if value.is_empty(): return
	value.pads=[]
	value.arrays=[{"count":int(count.value),"start":1,"step":1,"at":[-(count.value-1)*pitch.value/2,0],"pitch":[pitch.value,0],"pad":{"kind":"thru_hole" if hole.value>0 else "smd","shape":"oval" if hole.value>0 else "roundrect","size":[1.8,2.4] if hole.value>0 else [1.2,1.8],"roundness":0.0 if hole.value>0 else 0.25,"drill":[hole.value,hole.value] if hole.value>0 else []}}]
	value.symbol.pins=[]
	for n in int(count.value): value.symbol.pins.append({"number":str(n+1),"label":"","type":"passive"})
	send("partPreview",{"spec":value})

func add_hole() -> void:
	row(pads.get_root(),{"number":"","kind":"np_thru_hole","shape":"circle","position":[0,3],"size":[1,1],"drill":[1,1]}, {})

func remove_row() -> void:
	var item := pads.get_selected()
	if item: item.free()

func preview() -> void:
	var value := collect()
	if not value.is_empty(): send("partPreview",{"spec":value})

func publish() -> void:
	var value := collect()
	if not value.is_empty(): send("partCreate",{"spec":value,"directory":directory,"base":base if base!="" else directory})

func receive(command: String,result: Dictionary) -> void:
	pending=""
	save_button.disabled=false
	if not result.ok:
		using_saved=false
		note.text=result.errors[0].message
		return
	if command=="partShow":
		load_spec(result.data.spec)
		note.text="Loaded immutable version. Change Version before saving a revision."
		if using_saved:
			var target := directory.path_join("assets/cad/"+spec.id+"/"+spec.version)
			if target.simplify_path()!=base.simplify_path():
				if FileAccess.file_exists(target.path_join("cad.json")) and FileAccess.get_file_as_bytes(target.path_join("cad.json"))==FileAccess.get_file_as_bytes(base.path_join("cad.json")): read(target.path_join("cad.json"))
				else: send("partInstall",{"input":base.path_join("cad.json"),"directory":directory})
			else: send("partPreview",{"spec":result.data.spec})
	elif command=="partPreview":
		load_spec(result.data.spec)
		part=result.data.footprint
		drawing.queue_redraw()
		note.text="Geometry and pin mapping validated. Source declarations are user supplied. Save to a new version."
		if using_saved:
			using_saved=false
			close()
			editor.library.directory=base.path_join(spec.id+".pretty")
			editor.library.open({},result.data.modelName,result.data.definition)
			editor.library.search.text=spec.id+":"+spec.id
			editor.library.back.button_pressed=mounting.selected==1
	elif command=="partInstall":
		read(result.data.path.path_join("cad.json"))
	else:
		base=result.data.path
		load_spec(result.data.spec)
		note.text="Saved "+result.data.path+" · "+result.data.manifest.qualification+" · 3D: "+result.data.manifest.model.status

func use_library() -> void:
	if pending!="": return
	if base=="" or not FileAccess.file_exists(base.path_join("cad.json")): return
	using_saved=true
	read(base.path_join("cad.json"))
