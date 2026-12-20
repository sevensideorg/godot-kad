extends "res://../tests/routing.gd"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-stackup-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../tests/fixtures/orbit.kicad_pcb"),board)
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	editor.docks.reset()
	await wait_for_revision(0)
	var view=editor.view
	var stack=editor.stack
	editor.docks.focus("Layers")
	stack.open()
	stack.count.select(1)
	stack.count.item_selected.emit(1)
	stack.foils[0].text="0.07"
	stack.validate()
	check(stack.get_ok_button().disabled,"reject unbalanced thickness")
	stack.balance()
	await process_frame
	check(stack.size.y<=root.size.y,"stack dialog fits the screen")
	check(not stack.get_ok_button().disabled and stack.gaps.size()==3,"FR4 balance")
	stack.confirmed.emit()
	stack.hide()
	await wait_for_revision(1)
	if failed:
		quit(1)
		return
	check(view.board.stackup.foils[0]==70000 and editor.zones.side.item_count==4,"custom foil and zone layers")
	var swatch=editor.layer_checks["In2.Cu"].get_parent().get_child(1)
	var prior: Color=swatch.color
	swatch.color_changed.emit(Color.CORAL)
	check(view.colors["In2.Cu"]==Color.CORAL,"layer color")
	swatch.color_changed.emit(prior)
	var route=editor.routing
	press(KEY_X)
	route.layer.select(1)
	route.destination.select(2)
	route.net.select(2)
	tap(Vector2(6,7))
	tap(Vector2(12,7))
	press(KEY_T)
	check(route.layer.selected==2,"via to In2")
	tap(Vector2(14,9))
	press(KEY_ENTER)
	await wait_for_revision(2)
	var changes: Array=view.board.history.transactions.back().changes
	check(changes.front().afterCopper.layer=="In1.Cu" and changes.back().afterCopper.layer=="In2.Cu","inner tracks")
	editor.layer_checks["In1.Cu"].button_pressed=false
	check(not view.show_copper(changes.front().afterCopper) and view.show_copper(changes.back().afterCopper),"inner layer visibility")
	editor.layer_checks["In1.Cu"].button_pressed=true
	editor.docks.focus("3D Preview")
	await process_frame
	await process_frame
	var preview=editor.spatial
	preview.flags.Core.button_pressed=false
	var model=preview.assembly
	check(not model.core_mesh.visible and model.heights["In1.Cu"]>model.heights["In2.Cu"],"inner copper depth")
	editor.docks.focus("Scene")
	editor.travel("undo")
	await wait_for_revision(3)
	editor.travel("undo")
	await wait_for_revision(4)
	check(view.copper_layers.size()==2 and not editor.layer_checks.has("In1.Cu") and not editor.dirty,"restore two layers")
	editor.travel("redo")
	await wait_for_revision(5)
	check(editor.zones.side.item_count==4 and view.colors.has("In2.Cu"),"redo layer stack")
	editor.docks.focus("Scene")
	press(KEY_X)
	route.layer.select(1)
	route.net.select(2)
	tap(Vector2(6,7))
	tap(Vector2(14,7))
	press(KEY_ENTER)
	await wait_for_revision(6)
	route.layer.select(1)
	route.net.select(3)
	route.assist.select(2)
	tap(Vector2(10,6))
	tap(Vector2(10,8))
	press(KEY_ENTER)
	for i in 100:
		if not editor.pending_plan.is_empty(): break
		await create_timer(0.03).timeout
	check(route.preview.size()==4 and editor.revision==6,"review inner-layer shove before apply")
	editor.apply_review()
	await wait_for_revision(7)
	editor.docks.reset()
	print("Layer stack and inner routing: ","FAIL" if failed else "PASS")
	quit(int(failed))
