extends Control

var revision := -1
var view
var circuit
var spatial
var portraits

func read_only_tree() -> bool:
	var nodes := [self]
	while not nodes.is_empty():
		var node: Node=nodes.pop_back()
		if node is Window or node is TabContainer: return false
		var script=node.get_script()
		if script!=null and script.resource_path in ["res://main.gd","res://client.gd"]: return false
		nodes.append_array(node.get_children())
	return true

func _ready() -> void:
	process_mode=Node.PROCESS_MODE_DISABLED
	var job_dir: String=OS.get_cmdline_user_args()[-1]
	var job=JSON.parse_string(FileAccess.get_file_as_string(job_dir.path_join("input.json")))
	if not job is Dictionary or DisplayServer.get_name()=="headless": get_tree().quit(1); return
	var theme := Theme.new()
	theme.default_font_size=12
	self.theme=theme
	if job.view=="part":
		portraits=preload("res://package_renderer.gd").new()
		add_child(portraits)
	else:
		view=preload("res://rendering/board.gd").new()
		add_child(view)
		view.hide()
		view.routing={"visible":false,"chosen":{}}
		view.edges=preload("res://rendering/board_outline.gd").new()
		view.zones=preload("res://rendering/zones.gd").new()
		view.silk=preload("res://rendering/silk.gd").new()
		for painter in [view.edges,view.zones,view.silk]:
			painter.view=view
			add_child(painter)
			painter.hide()
		view.copper_layers=job.board.stackup.layers
		var colors=preload("res://rendering/layer_style.gd").COLORS
		for i in view.copper_layers.size():
			var key: String=view.copper_layers[i]
			view.layers[key]=true
			view.colors[key]=Color(colors[-1 if key=="B.Cu" else i])
		revision=int(job.revision)
		view.update(job.board,revision,true)
		view.edges.loops=preload("res://board_outline.gd").loops(job.board.preview3D,Vector2.ZERO)
		for fp in job.board.footprints:
			if fp.has("reference") and fp.reference.visible: view.silk.items[fp.id]=view.silk.reference(fp,fp.reference.local)
		if job.view=="schematic":
			circuit=preload("res://rendering/schematic.gd").new()
			circuit.editor=self
			add_child(circuit)
			circuit.hide()
		elif job.view=="3d":
			spatial=preload("res://rendering/assembly_view.gd").new()
			spatial.editor=self
			add_child(spatial)
			spatial.page=VBoxContainer.new()
			add_child(spatial.page)
			spatial.page.hide()
			var canvas := Control.new()
			canvas.size_flags_vertical=Control.SIZE_EXPAND_FILL
			spatial.page.add_child(canvas)
			spatial.setup_view(canvas)
			for key in ["Parts","Copper","Refs","Core","Mask"]: spatial.flags[key]={"button_pressed":true}
			spatial.amount=Label.new(); spatial.info=Label.new(); spatial.warning=Label.new()
			var metadata := Control.new()
			add_child(metadata); metadata.hide()
			for node in [spatial.lift,spatial.amount,spatial.info,spatial.warning]:
				metadata.add_child(node)
	# No bridge, settings, toolbars, project opening or editing commands.
	preload("res://render_job.gd").run.call_deferred(self,job_dir,job)
