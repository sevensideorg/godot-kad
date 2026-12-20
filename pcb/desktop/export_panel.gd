extends Node

const Client = preload("res://client.gd")
const FORMATS := {"gerber":"Gerber X2","drill":"Excellon drill","step":"STEP","bom":"Bill of materials  ·  CSV","pos":"Pick and place  ·  mm CSV","schematic":"KiCad schematic"}
const KINDS := {"gerber":"Gerber X2","drill":"Excellon","step":"STEP body","bom":"BOM","pos":"Pick and place","schematic":"Schematic","job":"Gerber job","drc":"KiCad DRC","manifest":"Manifest","project":"Project","footprint":"Footprint","symbols":"Symbols","library":"Library table","erc":"KiCad ERC"}
var editor
var plots := preload("res://plot_viewer.gd").new()
var worker := Client.new()
var chooser := FileDialog.new()
var folder := LineEdit.new()
var browse: Button
var make: Button
var reveal: Button
var review: Button
var choices := {}
var with_drc := CheckBox.new()
var layers: Label
var header: Label
var message: Label
var progress := ProgressBar.new()
var tree := Tree.new()
var summary: Label
var busy := false
var result := {}
var suggestion := ""

func text(box: Control, value: String, color := "b9c4ce") -> Label:
	var l: Label=editor.label(box,value)
	l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color",Color(color))
	return l

func setup(app, lower: TabContainer, right: TabContainer) -> void:
	editor=app
	add_child(worker)
	add_child(plots)
	plots.setup(app)
	worker.reply.connect(receive)
	worker.unavailable.connect(fail)
	add_child(chooser)
	chooser.access=FileDialog.ACCESS_FILESYSTEM
	chooser.file_mode=FileDialog.FILE_MODE_OPEN_DIR
	chooser.title="Choose parent directory"
	chooser.dir_selected.connect(func(dir): suggest(dir))
	var page: VBoxContainer=editor.docks.page(right,"Export",editor.icon("Export"))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	editor.add(page,scroll,true,true)
	var margin := MarginContainer.new()
	for side in ["top","left","right","bottom"]: margin.add_theme_constant_override("margin_"+side,10)
	editor.add(scroll,margin,true)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation",6)
	editor.add(margin,box,true)
	header=text(box,"Fabrication output","a4cdfc")
	text(box,"Requires KiCad 9 CLI. Uses the current revision, including unsaved edits.")
	editor.add(box,HSeparator.new())
	for key in FORMATS:
		var check := CheckBox.new()
		check.text=FORMATS[key]
		check.add_theme_stylebox_override("pressed",editor.style("354353"))
		check.button_pressed=key in ["gerber","drill","step"]
		choices[key]=check
		editor.add(box,check)
		if key=="gerber":
			layers=text(box,"")
			check.toggled.connect(func(on): layers.visible=on)
		if key=="drill": text(box,"Metric  ·  PTH and NPTH separately")
		if key=="step": text(box,"Board body with holes  ·  No components")
	editor.add(box,HSeparator.new())
	with_drc.add_theme_stylebox_override("pressed",editor.style("354353"))
	with_drc.text="Include KiCad DRC / sheet ERC"
	with_drc.button_pressed=true
	editor.add(box,with_drc)
	text(box,"Findings do not block export. Review before fabrication.")
	editor.add(box,HSeparator.new())
	text(box,"New output folder","dfdfdf")
	var row := HBoxContainer.new()
	editor.add(box,row)
	editor.add(row,folder,true)
	browse=editor.button(row,"","Folder",choose,"Choose parent directory")
	folder.text_changed.connect(func(value): folder.tooltip_text=value)
	make=editor.button(box,"Generate files","Export",run)
	make.custom_minimum_size.y=31
	make.add_theme_stylebox_override("normal",editor.style("315d89",6))
	editor.add(box,progress)
	progress.custom_minimum_size.y=5
	progress.show_percentage=false
	progress.hide()
	message=text(box,"","efbc78")
	var outputs: VBoxContainer=editor.docks.page(lower,"Outputs",editor.icon("Export"))
	outputs.visibility_changed.connect(func():
		lower.custom_minimum_size.y=clampf(editor.size.y*0.29,190,290) if outputs.is_visible_in_tree() and outputs.get_parent()==lower else 184.0)
	var bar := HBoxContainer.new()
	editor.add(outputs,bar)
	summary=editor.label(bar,"  No export yet",true)
	editor.button(bar,"Gerbers","",func(): plots.open_folder(result.get("output","")),"Open plots and check the fabrication folder")
	review=editor.button(bar,"Review DRC","DRC",review_drc)
	reveal=editor.button(bar,"Open folder","Folder",open_output)
	tree.columns=4
	tree.hide_root=true
	tree.select_mode=Tree.SELECT_ROW
	tree.column_titles_visible=true
	for i in 4:
		tree.set_column_title(i,["File","Format","Size","SHA-256"][i])
		tree.set_column_title_alignment(i,HORIZONTAL_ALIGNMENT_LEFT)
		tree.set_column_expand_ratio(i,[32,18,12,38][i])
		tree.set_column_clip_content(i,true)
	editor.add(outputs,tree,true,true)
	clear()

func show_panel() -> void:
	editor.docks.focus("Export")
	editor.docks.focus("Outputs")

func choose() -> void:
	chooser.current_dir=folder.text.get_base_dir()
	chooser.popup_centered_ratio(0.7)

func suggest(dir: String) -> void:
	var base: String=editor.board_path.get_file().get_basename()+"-r"+str(editor.revision)
	suggestion=dir.path_join(base)
	var seq := 1
	while DirAccess.dir_exists_absolute(suggestion) or FileAccess.file_exists(suggestion):
		seq+=1
		suggestion=dir.path_join(base+"-"+str(seq))
	folder.text=suggestion
	folder.tooltip_text=suggestion
	folder.caret_column=suggestion.length()

func clear() -> void:
	plots.reset()
	worker.close()
	set_busy(false)
	result={}
	tree.clear()
	layers.text=""
	folder.clear()
	suggestion=""
	message.text=""
	summary.text="  No export yet"
	summary.tooltip_text=""
	review.disabled=true
	reveal.disabled=true

func refresh(first: bool) -> void:
	header.text="Fabrication output   ·   rev %d%s" % [editor.revision,"  *" if editor.dirty else ""]
	if plots.checked>=0 and plots.checked!=editor.revision:
		plots.failed("Board changed. Reload the plots to compare against the new revision.")
		plots.checked=-1
	var enabled: Array=editor.view.board.gerberLayers
	layers.text="  ·  ".join(enabled)
	var missing := []
	for l in ["F.Mask","B.Mask"]:
		if l not in enabled: missing.append(l)
	if not missing.is_empty(): layers.text+="\nDisabled: "+", ".join(missing)
	if first:
		suggest(editor.board_path.get_base_dir())
	elif not busy and folder.text==suggestion:
		suggest(suggestion.get_base_dir())
	if not result.is_empty() and int(result.revision)!=editor.revision:
		review.disabled=true
		summary.text="  Earlier export   ·   rev %d   ·   %s" % [int(result.revision),result.output.get_file()]
		message.text="Board changed. Generate files again for this revision."

func set_busy(on: bool) -> void:
	busy=on
	for check in choices.values(): check.disabled=on
	with_drc.disabled=on
	folder.editable=not on
	browse.disabled=on
	progress.visible=on
	progress.indeterminate=on
	make.text="Cancel" if on else "Generate files"

func run() -> void:
	show_panel()
	if busy:
		fail("Export cancelled. Check the destination before retrying.")
		return
	if editor.revision<0:
		message.text="Open a board first."
		return
	if editor.has_preview():
		message.text="Apply or cancel the preview before exporting."
		return
	var formats := []
	for key in choices:
		if choices[key].button_pressed: formats.append(key)
	if formats.is_empty():
		message.text="Choose at least one output format."
		return
	var target := folder.text.strip_edges()
	if not target.is_absolute_path() or not DirAccess.dir_exists_absolute(target.get_base_dir()):
		message.text="Choose an existing parent and a new folder name."
		return
	if FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
		message.text="Destination exists. Choose a new folder."
		return
	set_busy(true)
	result={}
	reveal.disabled=true
	review.disabled=true
	tree.clear()
	message.text="Generating files with KiCad 9…"
	summary.text="  Exporting revision %d   ·   %s" % [editor.revision,target]
	worker.open(editor.board_path,false)
	var req := {"command":"export","output":target,"format":",".join(formats),"drc":with_drc.button_pressed,"review":true,"revision":editor.revision}
	if busy and not worker.send(req): fail("Could not start export.")

func fail(reason: String) -> void:
	worker.close()
	set_busy(false)
	message.text=reason
	summary.text="  "+reason
	summary.tooltip_text=reason
	editor.report(reason)

func receive(_cmd: String, reply: Dictionary) -> void:
	worker.close()
	set_busy(false)
	if not reply.ok:
		fail(reply.errors[0].message)
		return
	result=reply.data
	var root := tree.create_item()
	var files: Array=result.files.duplicate()
	files.append({"name":"manifest.json","kind":"manifest"})
	for file in files:
		var item := tree.create_item(root)
		item.set_text(0,file.name)
		item.set_tooltip_text(0,result.output.path_join(file.name))
		item.set_text(1,KINDS[file.kind])
		item.set_custom_color(1,Color("edbc76") if file.kind=="drc" else Color("9bcdf6"))
		if file.has("bytes"):
			item.set_text(2,String.humanize_size(int(file.bytes)))
			item.set_text(3,file.sha256.left(16)+"…"+file.sha256.right(8))
			item.set_tooltip_text(3,file.sha256)
	summary.text="  %s   ·   %d files   ·   rev %d   ·   KiCad %s" % [result.output.get_file(),files.size(),int(result.revision),result.kicadVersion]
	summary.tooltip_text=result.output
	reveal.disabled=false
	review.disabled=not result.has("review") or result.stale
	if not review.disabled and int(result.revision)==editor.revision and not editor.drc.busy and editor.drc.checked<0:
		editor.drc.load_export(result,false)
	message.text="\n".join(result.warnings)
	editor.report("Exported %d files to %s" % [files.size(),result.output])
	suggest(result.output.get_base_dir())
	refresh(false)

func open_output() -> void:
	if not result.is_empty(): OS.shell_open(result.output)

func review_drc() -> void:
	if editor.drc.busy or review.disabled or int(result.revision)!=editor.revision: return
	editor.drc.load_export(result)
