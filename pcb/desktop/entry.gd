extends Control

func _ready() -> void:
	var scene: Control
	if OS.get_cmdline_user_args().has("--pcb-render"):
		scene=load("res://rendering/host.gd").new()
	else:
		scene=load("res://main.tscn").instantiate()
	add_child(scene)
	scene.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
