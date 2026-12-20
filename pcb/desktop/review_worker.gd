extends "res://client.gd"

signal ready_data(data: Dictionary)
signal rejected(message: String)

var editor

func _ready() -> void:
	unavailable.connect(rejected.emit)
	reply.connect(func(_command,result):
		close()
		if not result.ok:
			rejected.emit(result.errors[0].message)
		elif int(result.revision)!=editor.revision:
			rejected.emit("Board changed. Run the check again.")
		else:
			ready_data.emit(result.data))

func run(app,command: String,directory := "") -> void:
	editor=app
	open(app.board_path,false)
	if not child.is_empty() and not send({"command":command,"directory":directory,"revision":app.revision}):
		fail("Could not start review.")
