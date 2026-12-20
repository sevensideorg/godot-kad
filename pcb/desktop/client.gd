extends Node

signal reply(command: String, result: Dictionary)
signal unavailable(message: String)

var child := {}
var pending := ""
var queued := {}
var buffer := PackedByteArray()
var deadline := 0

func open(board: String) -> void:
	close()
	var base := OS.get_executable_path().get_base_dir()
	if OS.has_feature("editor"):
		base = ProjectSettings.globalize_path("res://../out")
	var exe := base.path_join("pcb.exe" if OS.get_name() == "Windows" else "pcb")
	if not FileAccess.file_exists(exe):
		unavailable.emit("Missing CLI: " + exe)
		return
	child = OS.execute_with_pipe(exe, ["bridge", "--board", board], false)
	if child.is_empty():
		unavailable.emit("Could not start " + exe)
		return
	send({"command":"inspect"})

func send(request: Dictionary) -> bool:
	if pending=="inspect" and request.command!="inspect" and queued.is_empty():
		# Keep the original base revision if a poll is already in flight.
		queued = request
		return true
	if child.is_empty() or not pending.is_empty():
		return false
	var pipe: FileAccess = child.stdio
	if not pipe.store_buffer((JSON.stringify(request) + "\n").to_utf8_buffer()):
		fail("Session write failed. Reopen and check history.")
		return false
	pending = request.command
	deadline = Time.get_ticks_msec() + 25000
	return true

func _process(_delta: float) -> void:
	if child.is_empty() or pending.is_empty():
		return
	if not OS.is_process_running(child.pid) or Time.get_ticks_msec() > deadline:
		fail("Session disconnected. Reopen and check history before retrying.")
		return
	var pipe: FileAccess = child.stdio
	var count := pipe.get_length()
	if count <= 0:
		return
	buffer.append_array(pipe.get_buffer(count))
	if buffer.size() > 64 * 1024 * 1024:
		fail("Response too large")
	elif buffer[-1] == 10:
		var result = JSON.parse_string(buffer.get_string_from_utf8())
		buffer.clear()
		var cmd := pending
		pending = ""
		if result is Dictionary and result.get("apiVersion") == "1":
			reply.emit(cmd,result)
			if not queued.is_empty():
				var next := queued
				queued = {}
				send(next)
		else:
			fail("Invalid session response")

func fail(message: String) -> void:
	close()
	unavailable.emit(message)

func close() -> void:
	if not child.is_empty():
		child.stdio.close()
		child.stderr.close()
		child.clear()
	pending = ""
	queued = {}
	buffer.clear()

func _exit_tree() -> void:
	close()
