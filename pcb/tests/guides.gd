extends "res://../tests/shared.gd"

const SAMPLE := """(kicad_pcb (version 20241229) (generator "pcb_studio_fixture")
 (layers (0 "F.Cu" signal) (2 "B.Cu" signal) (25 "Edge.Cuts" user))
 (net 0 "") (net 1 "SIG") (net 2 "GND")
 (gr_rect (start 0 0) (end 20 20) (layer "Edge.Cuts"))
 (footprint "Test:A" (layer "F.Cu") (uuid "8ecd9272-7abb-4c9c-8cf5-2243be733242") (at 5 10)
   (pad "1" smd circle (at 0 0) (size 1 1) (layers "F.Cu") (net 1 "SIG")))
 (footprint "Test:B" (layer "F.Cu") (uuid "2899deb3-6bab-473a-aa83-30d360a539be") (at 15 10)
   (pad "1" smd circle (at 0 0) (size 1 1) (layers "F.Cu") (net 1 "SIG")))
 (footprint "Test:C" (layer "F.Cu") (uuid "84291bc2-c458-4b22-bf58-45baf048ecad") (at 10 10.75)
   (pad "1" smd rect (at 0 0) (size 1 1) (layers "F.Cu") (net 2 "GND"))))
"""

func settle() -> void:
	var g=editor.guides
	for i in 150:
		await create_timer(0.03).timeout
		if g.sent.is_empty() and g.completed_links==g.link_request() and g.completed_check==g.probe():
			return
	check(false,"Guides did not settle: "+g.error+" "+g.check_error)

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("guides-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var file := FileAccess.open(board,FileAccess.WRITE)
	file.store_string(SAMPLE)
	file.close()
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var g=editor.guides
	var route=editor.routing
	var view=editor.view
	await settle()
	check(g.links.size()==1 and g.links[0].net=="1","two islands")
	view.begin_drag(editor.current,view.screen(Vector2(5,10)))
	view.candidate=Vector2(15,10)
	await settle()
	check(g.links.is_empty() and editor.revision==0,"drag merges islands without commit")
	view.cancel()
	await settle()
	check(g.links.size()==1,"cancel restores link")
	editor.set_tool("route")
	route.nearest(view.screen(Vector2(5,10)))
	route.extend_route(false)
	route.nearest(view.screen(Vector2(15,10)))
	await settle()
	check(g.highlighted_net()=="1","route highlights chosen net")
	check(g.hits.size()==1 and g.hits[0].actual=="125000","different net below minimum")
	editor.drc.gap.text="0.125"
	await settle()
	check(g.hits.is_empty(),"equality is allowed")
	editor.drc.gap.text="0.20"
	route.nearest(view.screen(Vector2(10,10.75)))
	route.nearest(view.screen(Vector2(8,10)))
	await settle()
	check(g.hits.is_empty(),"stale result discarded")
	route.nearest(view.screen(Vector2(15,10)))
	route.extend_route(false)
	route.finish()
	await wait_for_revision(1)
	await settle()
	check(g.links.is_empty(),"committed same-net track connects pads")
	editor.travel("undo")
	await wait_for_revision(2)
	await settle()
	check(g.links.size()==1,"undo restores missing connection")
	editor.set_tool("route")
	route.layer.select(1)
	route.net.select(1)
	route.nearest(view.screen(Vector2(5,10)))
	route.extend_route(false)
	route.nearest(view.screen(Vector2(15,10)))
	await settle()
	check(g.hits.is_empty(),"opposite-side track is clear")
	editor.set_tool("via")
	route.net.select(1)
	route.nearest(view.screen(Vector2(10,10.75)))
	await settle()
	check(g.hits.size()==1 and g.hits[0].actual=="0","via checks both layers")
	editor.set_tool("select")
	for side in ["GND","SIG"]:
		editor.submit_batch([{"op":"setNetClass","id":"Wide","nets":[side],"clearance":"0.5mm","width":"0.25mm","drill":"0.3mm","size":"0.6mm"}],editor.revision)
		await wait_for_revision(3 if side=="GND" else 4)
		editor.drc.gap.text="0.1"
		editor.set_tool("route")
		route.layer.select(0)
		route.nearest(view.screen(Vector2(5,10)))
		route.extend_route(false)
		route.nearest(view.screen(Vector2(15,10)))
		await settle()
		check(g.hits.size()==1 and g.hits[0].required=="500000","class clearance on "+side)
		editor.set_tool("select")
	check(FileAccess.get_file_as_string(board)==SAMPLE,"no writes")
	print("Routing guides: ","FAIL" if failed else "PASS")
	quit(int(failed))
