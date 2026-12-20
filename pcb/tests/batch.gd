extends SceneTree

# Exercise a plan larger than the stdio pipe buffer.
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var p=OS.get_cmdline_user_args()[0]
	if not p.ends_with("batch-test.kicad_pcb") or FileAccess.file_exists(p):
		push_error("Pass a new path ending in batch-test.kicad_pcb")
		quit(1)
		return
	var file=FileAccess.open(p,FileAccess.WRITE)
	file.store_line('(kicad_pcb (version 20241229) (generator "pcb_studio_fixture") (layers (0 "F.Cu" signal) (2 "B.Cu" signal))')
	for i in 1000:
		file.store_line('(footprint "Test:Pad" (layer "F.Cu") (uuid "00000000-0000-4000-8000-%012d") (at %d %d) (property "Reference" "U%d" (at 0 -1) (layer "F.SilkS") (effects (font (size 1 1)))) (pad "1" smd rect (at 0 0) (size 1 1) (layers "F.Cu" "F.Mask")))' % [i+1,(i%40)*4,(i/40)*4,i+1])
	file.store_line(")")
	file.close()
	var e=load("res://main.tscn").instantiate()
	root.add_child(e)
	for i in 600:
		await create_timer(0.02).timeout
		if e.revision==0 and e.client.pending=="":
			break
	if e.revision!=0:
		print(e.status.text)
		quit(1)
		return
	e.set_selection(e.view.by_id.keys())
	var start=Time.get_ticks_msec()
	e.transform_parts("rotate",90)
	for i in 900:
		await create_timer(0.02).timeout
		if e.revision==1 and e.client.pending=="":
			break
	var count: int = e.view.board.footprints.filter(func(x): return x.angle=="90").size()
	print("Batch rotation: ",count," parts, revision ",e.revision,", ",Time.get_ticks_msec()-start," ms")
	quit(int(e.revision!=1 or count!=1000 or e.view.board.history.transactions.size()!=1))
