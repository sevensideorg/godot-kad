extends "res://../tests/shared.gd"

func run() -> void:
	board=OS.get_cmdline_user_args()[0]
	if not board.ends_with("-hierarchy-test.kicad_pcb") or FileAccess.file_exists(board):
		quit(1)
		return
	var sample := ProjectSettings.globalize_path("res://../tests/fixtures/Hierarchy.kicad_pcb")
	DirAccess.copy_absolute(sample,board)
	var original := FileAccess.get_file_as_bytes(board)
	cli=ProjectSettings.globalize_path("res://../out/pcb"+(".exe" if OS.get_name()=="Windows" else ""))
	editor=load("res://main.tscn").instantiate()
	root.add_child(editor)
	await wait_for_revision(0)
	if failed:
		quit(1)
		return
	var c=editor.circuit
	editor.docks.focus("Schematic")
	await process_frame
	check(editor.view.by_id.size()==3 and c.symbols.size()==3,"three units share one physical part")
	check(c.symbols.values().all(func(s): return int(s.unit) in [1,2,3] and s.ref=="U1" and s.drawings.size()>0),"unit artwork")
	var second: Dictionary=c.symbols.values().filter(func(s): return s.unit==2)[0]
	check(second.pins[0].offset[0]!= "-5080000","pin orientation follows unit rotation")
	var board_position: Array=editor.view.by_id[second.footprint].position.duplicate()
	editor.select(second.footprint)
	check(editor.submit_batch([{"op":"moveSymbol","id":second.id,"position":["85mm","45mm"]}],0),"move one unit")
	await wait_for_revision(1)
	check(c.symbols[second.id].position==["85000000","45000000"],"independent unit position")
	check(editor.view.by_id[second.footprint].position==board_position,"PCB pose preserved")
	var scopes: Array=editor.view.board.circuit.netScopes
	check(scopes.any(func(n): return n.name=="/Left/SIG" and n.kind=="local") and scopes.any(func(n): return n.name=="/Right/SIG" and n.kind=="local"),"local nets stay distinct")
	var left: String=editor.view.board.circuit.sheets.keys().filter(func(id): return editor.view.board.circuit.sheets[id].name=="Left")[0]
	c.sheets.navigate(left)
	await process_frame
	check(c.symbols.size()==1 and c.symbols.values()[0].ref=="R1","sheet navigation")
	check(editor.view.board.circuit.artwork[left].any(func(item): return item.get("text")=="KEEP SOURCE ARTWORK"),"source artwork retained")
	editor.travel("undo")
	await wait_for_revision(2)
	editor.save()
	for i in 100:
		await process_frame
		if editor.client.pending=="": break
	check(FileAccess.get_file_as_bytes(board)==original,"unit Undo restores original source bytes")
	if not failed: print("Hierarchical multi-unit schematic: PASS")
	quit(int(failed))
