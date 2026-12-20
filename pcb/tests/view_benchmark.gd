extends SceneTree

# Compare the same disposable board, window size and renderer across runs.
const SAMPLES := 24

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if DisplayServer.get_name()=="headless" or OS.get_cmdline_user_args().is_empty():
		push_error("Run with a display and pass a board copy after --")
		quit(1)
		return
	var editor=load("res://main.tscn").instantiate()
	editor.docks.settings_path="user://render-test.cfg"
	editor.docks.preferences.clear()
	root.add_child(editor)
	root.size=Vector2i(1440,900)
	editor.docks.reset()
	var deadline := Time.get_ticks_msec()+45000
	while editor.revision<0:
		if Time.get_ticks_msec()>deadline:
			push_error(editor.status.text)
			quit(1)
			return
		await process_frame
	var v=editor.view
	var split: SplitContainer=editor.docks.groups.Navigation.get_parent().get_parent()
	var lower: SplitContainer=editor.docks.groups.Library.get_parent().get_parent()
	print("Board: %d parts, %d segments, %d vias" % [v.board.footprints.size(),v.board.segments.size(),v.board.vias.size()])
	await create_timer(0.4).timeout
	for zoom in [1,10]:
		v.fit()
		v.magnify(zoom,v.size/2)
		var actions := ["hover","resize","pan"]
		# Exercise the input handler and actual pad changes even when the
		# centre sweep crosses empty space between rows of footprints.
		if zoom==1 and v.board.padCenters.size()>=200: actions.push_front("pads")
		# Longer gestures cross the raster border and include refill frames.
		if zoom==10: actions.append_array(["expand","bottom","sweep"])
		for action in actions:
			var times := []
			var hits := 0
			var motion := InputEventMouseMotion.new()
			var count := SAMPLES if action in ["hover","resize","pan"] else 96
			for i in count+4:
				var start := Time.get_ticks_usec()
				match action:
					"pads":
						var pad: Dictionary=v.board.padCenters[i*2]
						motion.position=v.screen(v.mm(pad.position))
						v._gui_input(motion)
						if not v.hover_pad.is_empty(): hits+=1
					"hover": v.hover_at(v.size/2+Vector2(i*4-50,2))
					"resize": split.split_offsets=PackedInt32Array([252+i*3])
					"expand": split.split_offsets=PackedInt32Array([460-i*3])
					"bottom": lower.split_offsets=PackedInt32Array([-100-i*2])
					"pan","sweep":
						v.pan=Vector2(i*2,i)*(6 if action=="sweep" else 1)
						v.queue_redraw()
				await RenderingServer.frame_post_draw
				if i>=4: times.append((Time.get_ticks_usec()-start)/1000.0)
			times.sort()
			if action=="pads": print("Pad hits: %d/%d" % [hits,count+4])
			var mid := count/2
			var median: float=(times[mid-1]+times[mid])*0.5
			print("%s x%d median %.2f ms p95 %.2f ms calls %d primitives %d" % [
				action,zoom,median,times[ceili(count*0.95)-1],
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
			split.split_offsets=PackedInt32Array([252])
			if action=="bottom": lower.split_offsets=PackedInt32Array([-184])
			await process_frame
	quit()
