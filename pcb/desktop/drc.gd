extends Node

# DRC owns a separate read-only CLI connection. It is safe to close the
# connection to cancel even when an edit or a revision poll is in flight.
const Client = preload("res://client.gd")
const View = preload("res://board_view.gd")
const NAMES := {"all":"All","clearance":"Clearance","unconnected":"Unconnected","dangling":"Dangling","other":"Other"}
const COLORS := {"clearance":"ff867c","unconnected":"67cff8","dangling":"edbf69","other":"c2b2f7"}
var editor
var worker := Client.new()
var engine := OptionButton.new()
var gap := LineEdit.new()
var run_button: Button
var status: Label
var search := LineEdit.new()
var filters := {}
var kind := "all"
var tree := Tree.new()
var detail: VBoxContainer
var title: Label
var explanation: Label
var endpoints := []
var note: Label
var rows := []
var results := {}
var checked := -1
var busy := false
var stale := false
var baseline := {}
var spec := ""
var new_only := CheckBox.new()
var badge := Label.new()
var selected := {}
var job_revision := -1

func setup(app, lower: TabContainer, right: TabContainer) -> void:
	editor=app
	add_child(worker)
	worker.reply.connect(receive)
	worker.unavailable.connect(fail)
	var page: VBoxContainer=editor.docks.page(lower,"DRC",editor.icon("DRC"))
	page.visibility_changed.connect(func():
		lower.custom_minimum_size.y=clampf(editor.size.y*0.28,184,274) if page.is_visible_in_tree() and page.get_parent()==lower else 184.0)
	var bar := HFlowContainer.new()
	editor.add(page,bar)
	run_button=editor.button(bar,"Run DRC","DRC",run,"Run on the current revision   F7")
	engine.add_item("Internal")
	engine.add_item("KiCad 9")
	engine.tooltip_text="Internal checks simple two-layer copper. KiCad 9 uses kicad-cli and project rules."
	editor.add(bar,engine)
	var caption: Label=editor.label(bar,"  Min gap")
	gap.text="0.20"
	gap.custom_minimum_size.x=65
	gap.tooltip_text="Minimum copper clearance in mm"
	gap.text_submitted.connect(func(_s): run())
	editor.add(bar,gap)
	var unit: Label=editor.label(bar,"mm  ")
	engine.item_selected.connect(func(index):
		for field in [caption,gap,unit]: field.visible=index==0
		options_changed())
	gap.text_changed.connect(func(_s): options_changed())
	for key in NAMES:
		var b: Button=editor.button(bar,NAMES[key],"",filter_by.bind(key))
		b.toggle_mode=true
		b.button_pressed=key=="all"
		if key!="all": b.add_theme_color_override("font_color",Color(COLORS[key]))
		filters[key]=b
	new_only.text="New"
	new_only.tooltip_text="Compare to the last run with the same rules and engine"
	new_only.toggled.connect(func(_on): rebuild())
	new_only.disabled=true
	editor.add(bar,new_only)
	search.placeholder_text="Filter findings"
	search.right_icon=editor.icon("Search")
	search.custom_minimum_size.x=145
	search.text_changed.connect(func(_s): rebuild())
	editor.add(bar,search)
	tree.columns=5
	tree.hide_root=true
	tree.select_mode=Tree.SELECT_ROW
	tree.allow_reselect=true
	tree.column_titles_visible=true
	tree.allow_search=false
	for i in 5:
		tree.set_column_title(i,["Check","Item A","Item B","Finding","X / Y  (mm)"][i])
		tree.set_column_title_alignment(i,HORIZONTAL_ALIGNMENT_LEFT)
		tree.set_column_expand_ratio(i,[15,22,22,25,16][i])
		tree.set_column_clip_content(i,true)
	tree.item_selected.connect(func():
		var item := tree.get_selected()
		if item!=null: show_result(item.get_metadata(0)))
	tree.item_activated.connect(func():
		if tree.get_selected(): show_result(tree.get_selected().get_metadata(0)))
	editor.add(page,tree,true,true)
	var footer := HBoxContainer.new()
	editor.add(page,footer)
	status=editor.label(footer,"  Internal checks copper clearance and connectivity. Use KiCad 9 for project rules.",true)
	editor.button(footer,"‹  Prev","",step.bind(-1))
	editor.button(footer,"Next  ›","",step.bind(1))
	editor.button(footer,"Clear marker","",clear_marker)
	var panel: VBoxContainer=editor.docks.page(right,"Finding",editor.icon("DRC"))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	editor.add(panel,scroll,true,true)
	detail=VBoxContainer.new()
	detail.add_theme_constant_override("separation",8)
	editor.add(scroll,detail,true)
	title=paragraph("  Choose a DRC result")
	explanation=paragraph("")
	for i in 2:
		var b: Button=editor.button(detail,"","EditPivot",focus.bind(i))
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text=true
		b.visible=false
		endpoints.append(b)
	editor.button(detail,"Frame finding","Search",focus)
	editor.add(detail,HSeparator.new())
	note=paragraph("Select a row to see the location and rule details.")
	note.add_theme_color_override("font_color",Color("a9b6c5"))
	set_badge("not run")

func paragraph(text: String) -> Label:
	var l: Label=editor.label(detail,text)
	l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	return l

func set_badge(text: String) -> void:
	badge.text="  |   DRC "+text+"    "
	badge.add_theme_color_override("font_color",Color("efb666") if stale else Color("b8c7d4"))

func clear_marker() -> void:
	editor.view.drc_points.clear()
	editor.view.queue_redraw()

func reset_details() -> void:
	clear_marker()
	selected={}
	title.text="  Choose a DRC result"
	explanation.text=""
	for b in endpoints: b.hide()
	note.text="Select a result to inspect its location."

func reset_view() -> void:
	results={}
	checked=-1
	stale=false
	new_only.disabled=true
	new_only.set_pressed_no_signal(false)
	reset_details()
	filter_by("all")
	for k in filters: filters[k].text=NAMES[k]

func close() -> void:
	worker.close()
	set_busy(false)
	reset_view()
	baseline.clear()
	spec=""
	search.clear()
	status.text="  Internal checks copper clearance and connectivity. Use KiCad 9 for project rules."
	set_badge("not run")

func options_changed() -> void:
	if checked<0: return
	reset_view()
	status.text="  Rule settings changed. Run again."
	set_badge("not run")

func invalidate(rev: int) -> void:
	if checked>=0 and checked!=rev:
		stale=true
		reset_details()
		set_badge("outdated")
		status.text="  Outdated results for revision %d. Run again to navigate." % checked

func set_busy(on: bool) -> void:
	busy=on
	run_button.text="Cancel" if on else "Run DRC"
	engine.disabled=on
	gap.editable=not on

func run() -> void:
	editor.docks.focus("DRC")
	if busy:
		fail("DRC cancelled.")
		return
	if editor.revision<0:
		fail("Open a board before running DRC.")
		return
	if editor.has_preview():
		editor.report("Apply or cancel the preview before running DRC.")
		return
	if editor.view.board.zoneFillRequired:
		fail("Use Zone → Refill all before running DRC.")
		return
	if engine.selected==0 and (editor.view.board.zones>0 or editor.edges.visible or editor.view.board.mechanical.size()>1):
		engine.select(1)
		engine.item_selected.emit(1)
	reset_view()
	job_revision=editor.revision
	var req := {"command":"drc","engine":"internal" if engine.selected==0 else "kicad","revision":job_revision}
	if engine.selected==0: req.clearance=gap.text.strip_edges()+"mm"
	set_busy(true)
	set_badge("running…")
	status.text="  Checking revision %d in the background…" % job_revision
	worker.open(editor.board_path,false)
	if busy and not worker.send(req): fail("Could not start DRC.")

func fail(reason: String) -> void:
	worker.close()
	set_busy(false)
	reset_view()
	set_badge("not run")
	status.text="  "+reason
	status.tooltip_text=reason
	editor.report(reason)

func load_export(data: Dictionary, show_report := true) -> void:
	if show_report: editor.docks.focus("DRC")
	if results==data.review and checked==int(data.revision): return
	reset_view()
	search.clear()
	engine.select(1)
	engine.item_selected.emit(1)
	job_revision=int(data.revision)
	receive("export",{"ok":true,"revision":job_revision,"data":data.review})

func receive(_command: String, reply: Dictionary) -> void:
	worker.close()
	set_busy(false)
	if not reply.ok:
		fail(reply.errors[0].message)
		return
	results=reply.data
	checked=int(reply.revision)
	if results.stale or checked!=editor.revision or checked!=job_revision:
		invalidate(-1)
		return
	var config: String=results.engine+str(results.get("clearance",""))+str(results.get("ruleDigest",""))+str(results.get("version",""))
	var compare := spec==config
	var added := 0
	var retained := 0
	var keys := {}
	for f in results.findings:
		keys[f.key]=true
		f.fresh=compare and not baseline.has(f.key)
		if f.fresh: added+=1
		elif compare: retained+=1
	var delta: String="   ·   %d new   %d existing   %d resolved" % [added,retained,baseline.size()-retained] if compare else ""
	new_only.disabled=not compare
	spec=config
	baseline=keys
	var mode: String="Internal · partial" if results.engine=="internal" else "KiCad "+results.version+(" · defaults" if results.ruleFiles.is_empty() else " · project")
	status.text="  %s   ·   rev %d%s%s   ·   Select a row to locate" % [mode,checked," (unsaved)" if results.dirty else "",delta]
	status.tooltip_text=status.text+"\n"+str(results.get("log",""))
	for k in filters:
		var total: int=results.findings.size() if k=="all" else int(results.counts[k])
		filters[k].text="%s  %d" % [NAMES[k],total]
	set_badge("%d  ·  %s" % [results.findings.size(),results.engine])
	rebuild()

func filter_by(key: String) -> void:
	kind=key
	for k in filters: filters[k].button_pressed=k==key
	rebuild()

func xy(p: Array) -> String:
	var v := View.mm(p)
	return "%.4f / %.4f" % [v.x,v.y]

func rebuild() -> void:
	tree.clear()
	rows.clear()
	reset_details()
	if results.is_empty() or stale: return
	var root := tree.create_item()
	var query := search.text.strip_edges().to_lower()
	for f in results.findings:
		if kind!="all" and f.type!=kind: continue
		if new_only.button_pressed and not f.fresh: continue
		var items: Array=f.items
		var pos: String=xy(items[0].position) if not items.is_empty() and items[0].has("position") else "—"
		var cols := [("＋ " if f.fresh else "")+NAMES[f.type],items[0].description if items.size()>0 else "—",items[1].description if items.size()>1 else "—",f.description,pos]
		if query!="" and not (str(cols)+str(f.get("rule",""))+str(items)).to_lower().contains(query): continue
		var row := tree.create_item(root)
		for i in cols.size():
			row.set_text(i,cols[i])
			row.set_tooltip_text(i,cols[i])
		row.set_custom_color(0,Color(COLORS[f.type]))
		row.set_metadata(0,f)
		rows.append(row)
	if rows.is_empty():
		var empty := tree.create_item(root)
		empty.set_text(0,"No findings" if results.findings.is_empty() else "No matches")
		for column in 5: empty.set_selectable(column,false)

func step(direction: int) -> void:
	if rows.is_empty() or stale: return
	var i := rows.find(tree.get_selected())
	var next: TreeItem=rows[posmod(i+direction,rows.size()) if i>=0 else (0 if direction==1 else -1)]
	next.select(0)
	tree.scroll_to_item(next)

func show_result(f: Dictionary) -> void:
	if stale or checked!=editor.revision: return
	selected=f
	editor.docks.focus("Finding")
	title.add_theme_color_override("font_color",Color(COLORS[f.type]))
	title.text="  %s    ·    %s" % [NAMES[f.type],f.severity.to_upper()]
	explanation.text=f.description
	for i in 2:
		var b: Button=endpoints[i]
		b.visible=i<f.items.size() and f.items[i].has("position")
		if b.visible:
			var item: Dictionary=f.items[i]
			b.text="%s   %s\n      %s mm" % ["AB"[i],item.description,xy(item.position)]
			b.tooltip_text=item.description+"\n"+item.id
	var label: String=selected.get("rule",selected.type)
	note.text="Rule    "+label+"\nRevision    "+str(checked)+"\n\n"
	if results.engine=="internal":
		note.text+="Internal check · %.6f mm minimum gap.\nUse KiCad DRC for project rules." % (float(results.clearance)/1e6)
	else:
		note.text+="KiCad "+results.version+"\n"+("\n".join(results.ruleFiles) if not results.ruleFiles.is_empty() else "No project rules found. KiCad defaults used.")
	for item in f.items: note.text+="\n\n"+item.description
	focus()

func focus(index := -1) -> void:
	if stale or checked!=editor.revision or selected.is_empty(): return
	var points := PackedVector2Array()
	for i in selected.items.size():
		if (index==-1 or i==index) and selected.items[i].has("position"):
			points.append(View.mm(selected.items[i].position))
	if points.is_empty():
		clear_marker()
		editor.report("This rule has no reported position.")
		return
	editor.docks.focus("Scene")
	editor.reveal_copper()
	editor.view.locate(points,Color(COLORS[selected.type]),NAMES[selected.type])
