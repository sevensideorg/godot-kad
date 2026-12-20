extends "res://../tests/routing.gd"

func settle() -> void:
	await process_frame
	await process_frame

func mouse(pos: Vector2, down: bool, twice := false) -> void:
	var event := InputEventMouseButton.new()
	event.position=pos
	event.button_index=MOUSE_BUTTON_LEFT
	event.pressed=down
	event.double_click=twice
	root.push_input(event)

func drag(a: Vector2,b: Vector2) -> void:
	mouse(a,true)
	var move := InputEventMouseMotion.new()
	move.button_mask=MOUSE_BUTTON_MASK_LEFT
	move.relative=b-a
	move.position=b
	root.push_input(move)
	mouse(b,false)
	await settle()

func twice_at(p: Vector2) -> void:
	mouse(p,true,true)
	mouse(p,false)
	await settle()

func check_split(tabs: TabContainer, initial: int, minimum: int, delta: Vector2) -> void:
	var host := tabs.get_parent() as Control
	var split := host.get_parent() as SplitContainer
	var handle := split.get_drag_area_controls()[0]
	var axis := int(split.vertical)
	check(tabs.size[axis]==initial and handle.size[axis]>=10,"split default "+tabs.name)
	var start := handle.get_global_rect().get_center()
	await drag(start,start+delta)
	check(tabs.size[axis]==initial+40,"drag "+tabs.name+" "+str(tabs.size))
	editor.docks.collapse(tabs,true)
	await settle()
	check(host.size[axis]==28 and not tabs.is_visible_in_tree(),"collapse "+tabs.name)
	host.get_child(1).pressed.emit()
	await settle()
	check(tabs.size[axis]==initial+40,"expand "+tabs.name)
	await twice_at(handle.get_global_rect().get_center())
	check(tabs.size[axis]==initial,"reset "+tabs.name)
	await drag(start,start-delta*4)
	check(tabs.size[axis]==minimum,"minimum "+tabs.name+" "+str(tabs.size))
	await twice_at(handle.get_global_rect().get_center())

func check_index() -> void:
	var grid := preload("res://board_index.gd").new()
	grid.add({"id":1},Rect2(-20,-10,40,20))
	grid.add({"id":2},Rect2(-500,-500,1000,1000))
	grid.add({"id":3},Rect2(10,0,0,0))
	grid.add({"id":4},Rect2(90,90,1,1))
	check(grid.query(Rect2(9,-1,2,2))==[{"id":1},{"id":2},{"id":3}],"grid edges, large items, order and deduplication")
	check(grid.query(Rect2(-15,-5,1,1)).size()==2,"negative coordinates")

func run() -> void:
	check_index()
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-workspace-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	root.size=Vector2i(1440,900)
	var d=editor.docks
	d.reset()
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var view=editor.view
	var groups=d.groups
	view.magnify(2,Vector2(115,100))
	var cards: Control=editor.cards
	var scroll := cards.get_parent() as ScrollContainer
	scroll.scroll_horizontal=480
	await settle()
	check(cards.get_child(0).part.id==view.board.footprints[4].id,"virtualized thumbnails")
	editor.populate_cards("Through hole")
	check(cards.get_child(0).part.pads[0].kind=="thru_hole","filtered thumbnails")
	editor.populate_cards()
	var center: Vector2=view.world(view.size/2)
	var scale: float=view.factor()
	await check_split(groups.Navigation,252,160,Vector2(40,0))
	await check_split(groups.Properties,312,220,Vector2(-40,0))
	await check_split(groups.Library,184,80,Vector2(0,-40))
	var lower: SplitContainer=groups.Library.get_parent().get_parent()
	lower.split_offsets=PackedInt32Array([-117])
	for id in ["DRC","Outputs","Project"]:
		d.focus(id)
		await settle()
		check(groups.Library.size.y==117,"stable height for "+id)
	for res in [Vector2i(1000,640),Vector2i(1280,720),Vector2i(1440,900),Vector2i(1920,1080),Vector2i(3840,2160)]:
		root.size=res
		await settle()
		check(editor.size==Vector2(res) and groups.Properties.get_global_rect().end.x==res.x,"resize "+str(res))
		check(view.factor()==scale and view.world(view.size/2).is_equal_approx(center),"steady camera")
	root.size=Vector2i(1440,900)
	await settle()
	var bar: TabBar=groups.Workspace.get_tab_bar()
	var at := bar.global_position+bar.get_tab_rect(0).get_center()
	await twice_at(at)
	check(d.maximized==groups.Workspace and groups.Workspace.size.x==editor.size.x,"maximize")
	var key := InputEventKey.new()
	key.pressed=true
	key.keycode=KEY_SPACE
	key.shift_pressed=true
	root.push_input(key)
	await settle()
	check(not d.maximized and groups.Library.size.y==117,"restore split layout")
	d.float_page(editor.spatial.page)
	d.focus("Scene")
	await settle()
	press(KEY_HOME)
	check(view.zoom==1,"detached preview must not capture Scene shortcuts")
	d.detached["3D Preview"].close_requested.emit()
	d.focus("Scene")
	await settle()
	var lower_bar: TabBar=groups.Library.get_tab_bar()
	var side: TabBar=groups.Navigation.get_tab_bar()
	await drag(lower_bar.global_position+lower_bar.get_tab_rect(1).get_center(),side.global_position+side.get_tab_rect(0).get_center())
	check(d.pages.Console.get_parent()==groups.Navigation,"drag tab across docks")
	d.close(d.pages.Console)
	d.collapse(groups.Navigation,true)
	d.float_page(d.pages.History)
	d.save_named("確認 / PCB")
	editor.queue_free()
	await settle()
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	root.size=Vector2i(1440,900)
	await wait_for_revision(0)
	await settle()
	d=editor.docks
	groups=d.groups
	view=editor.view
	check(d.detached.has("History") and d.away.has("Console"),"restore closed and floating tabs")
	check(not groups.Navigation.visible and groups.Library.size.y==117,"restore collapsed and resized panels")
	d.detached.History.close_requested.emit()
	d.window_menu.index_pressed.emit(d.pages.keys().find("Console"))
	await settle()
	check(d.pages.Console.is_visible_in_tree() and d.pages.Console.get_parent()==groups.Navigation,"reopen and expand")
	for title in d.PROFILES:
		d.choose(title)
		await settle()
		for page in d.PROFILES[title]:
			check(d.pages[page].is_visible_in_tree(),title+" shows "+page)
	check(not groups.Navigation.visible and not groups.Library.visible,"3D review expands the viewer")
	d.choose("確認 / PCB")
	await settle()
	check(d.detached.has("History") and d.away.get("Console")=="Navigation","custom layout restores floating and closed tabs")
	check(not groups.Navigation.visible and groups.Library.size.y==117,"named layout restores panel sizes")
	d.reset()
	await settle()
	check(d.away.is_empty() and d.pages.Scene.is_visible_in_tree(),"default clears detached state")
	press(KEY_HOME)
	check(view.zoom==1 and view.pan==Vector2.ZERO,"frame all")
	var fp: Dictionary=editor.current
	var origin: Vector2=view.mm(fp.position)
	press(KEY_F)
	check(view.world(view.size/2).is_equal_approx(origin) and view.zoom>1,"frame selection")
	view.hover_at(view.screen(origin))
	check(view.hovered.get("id")==fp.id,"hover part")
	var pad: Dictionary=fp.pads[0]
	view.hover_at(view.screen(origin+view.mm(pad.local).rotated(-deg_to_rad(float(fp.angle)))))
	check(view.hover_pad.get("id")==pad.id,"hover pad")
	editor.set_selection([fp.id,view.board.footprints[1].id])
	press(KEY_F)
	for id in view.selection:
		check(Rect2(Vector2.ZERO,view.size).has_point(view.screen(view.mm(view.by_id[id].position))),"frame multiple parts")
	press(KEY_C)
	var line: Dictionary=view.board.segments[0]
	view.hover_at(view.screen((view.mm(line.start)+view.mm(line.end))/2))
	check(view.hovered.get("id")==line.id and editor.routing.chosen.is_empty(),"track hover without selecting")
	press(KEY_W)
	press(KEY_HOME)
	var p := Vector2(175,130)
	var anchor: Vector2=view.world(p)
	view.magnify(1.5,p)
	check(view.world(p).is_equal_approx(anchor),"cursor zoom")
	var box := InputEventMouseButton.new()
	box.button_index=MOUSE_BUTTON_RIGHT
	box.ctrl_pressed=true
	box.pressed=true
	box.position=p
	view._gui_input(box)
	box.position+=Vector2(120,80)
	center=view.world((p+box.position)*0.5)
	box.pressed=false
	view._gui_input(box)
	check(view.world(view.size/2).is_equal_approx(center) and view.zoom>1.5,"frame rectangle")
	box.pressed=true
	view._gui_input(box)
	press(KEY_ESCAPE)
	check(not view.zoom_box and view.world(view.size/2).is_equal_approx(center),"Escape cancels framing")
	press(KEY_X)
	var bend: int=editor.routing.bend.selected
	root.push_input(key)
	await settle()
	check(d.maximized==groups.Workspace and editor.routing.bend.selected==bend,"maximize while routing")
	root.push_input(key)
	await settle()
	press(KEY_SPACE)
	check(editor.routing.bend.selected!=bend,"plain Space still toggles bend")
	check(editor.revision==0 and not editor.dirty,"layout never modifies the board")
	if not failed: print("Workspace and viewer: PASS")
	quit(int(failed))
