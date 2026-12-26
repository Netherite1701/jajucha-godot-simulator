## Local control port for coding agents and scripts. See docs/AGENT_API.md.
##
## Loopback only. One JSON object per line in both directions; every request carries the token
## written to <data dir>/agent.json. It drives the car the same way a notebook does, so physics,
## latency and the emergency stop behave the same.
extends Node

const DEFAULT_PORT := 8766
const PORT_TRIES := 10
const MAX_LINE := 1_000_000
const MAX_DRIVE_S := 60.0
const CAMERAS := ["left", "center", "right", "depth"]

var sim: Node
var server := TCPServer.new()
var port := 0
var token := ""
var info_path := ""
var clients: Array[Dictionary] = []
var drive := {} # the running "drive" request, answered when it ends
var holder := 0 # id of the client that set a motor with "control"; it stops when that client leaves
var next_client_id := 1


func start_for(simulator: Node, wanted_port: int, data_dir: String) -> void:
	sim = simulator
	var first := wanted_port if wanted_port > 0 else DEFAULT_PORT
	for candidate in range(first, first + PORT_TRIES):
		if server.listen(candidate, "127.0.0.1") == OK:
			port = candidate
			break
	if port == 0:
		sim.log_event("Agent API unavailable: ports %d-%d are busy." % [first, first + PORT_TRIES - 1])
		return
	token = Crypto.new().generate_random_bytes(24).hex_encode()
	DirAccess.make_dir_recursive_absolute(data_dir)
	info_path = data_dir.path_join("agent.json")
	var file := FileAccess.open(info_path, FileAccess.WRITE)
	if file == null:
		sim.log_event("Agent API unavailable: cannot write %s." % info_path)
		server.stop()
		return
	file.store_string(JSON.stringify({"port": port, "token": token, "pid": OS.get_process_id(), "version": sim.APP_VERSION}))
	file.close()
	sim.log_event(tr("Agent API on 127.0.0.1:%d.") % port)


func _exit_tree() -> void:
	server.stop()
	# Another simulator may have replaced the file since; only remove our own.
	if not info_path.is_empty() and FileAccess.file_exists(info_path):
		var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(info_path))
		if document is Dictionary and document.get("token", "") == token:
			DirAccess.remove_absolute(info_path)


func _process(_delta: float) -> void:
	if not server.is_listening():
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		peer.set_no_delay(true)
		clients.append({"id": next_client_id, "peer": peer, "buffer": PackedByteArray(), "busy": false})
		next_client_id += 1
	for client: Dictionary in clients.duplicate():
		_read(client)


func _physics_process(_delta: float) -> void:
	if drive.is_empty():
		return
	if sim.emergency_stopped:
		_finish_drive("Emergency stop: %s" % sim.stop_reason)
	elif not sim.python_override:
		_finish_drive("The drive was taken over (keyboard, button or notebook).")
	elif not drive["stopping"]:
		if sim.sim_time_s >= drive["until"]:
			drive["stopping"] = true
			sim.queue_drive_command(0.0, 0.0)
	elif sim.commanded_speed_mps == 0.0 and sim.command_queue.is_empty():
		# Wait for a picture taken after the car came to rest.
		if drive["rest_frame"] < 0:
			drive["rest_frame"] = sim.frame_id
		elif sim.frame_id > drive["rest_frame"] + 1:
			_finish_drive("")


func _read(client: Dictionary) -> void:
	var peer: StreamPeerTCP = client["peer"]
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_drop(client)
		return
	var available := peer.get_available_bytes()
	if available > 0:
		var grown: PackedByteArray = client["buffer"] # a copy: packed arrays are not shared
		grown.append_array(peer.get_data(available)[1])
		client["buffer"] = grown
	if client["buffer"].size() > MAX_LINE:
		_drop(client)
		return
	while not client["busy"] and client in clients:
		var end: int = client["buffer"].find(10)
		if end < 0:
			return
		var line: PackedByteArray = client["buffer"].slice(0, end)
		client["buffer"] = client["buffer"].slice(end + 1)
		var json := JSON.new()
		var parsed: Variant = json.data if json.parse(line.get_string_from_utf8()) == OK else null
		if not parsed is Dictionary or str(parsed.get("token", "")) != token:
			_send(client, {"ok": false, "error": "bad request or token"})
			_drop(client)
			return
		_handle(client, parsed)


func _drop(client: Dictionary) -> void:
	clients.erase(client)
	(client["peer"] as StreamPeerTCP).disconnect_from_host()
	if holder == client["id"]:
		holder = 0
		sim.queue_drive_command(0.0, 0.0)
		_release()
	if not drive.is_empty() and drive["client"]["id"] == client["id"]:
		drive = {}
		sim.queue_drive_command(0.0, 0.0)
		_release()


func _send(client: Dictionary, reply: Dictionary) -> void:
	var peer: StreamPeerTCP = client["peer"]
	peer.put_data((JSON.stringify(reply) + "\n").to_utf8_buffer())


func _reply(client: Dictionary, request: Dictionary, values: Dictionary = {}) -> void:
	var reply := {"id": request.get("id"), "ok": true}
	reply.merge(values, true)
	_send(client, reply)


func _fail(client: Dictionary, request: Dictionary, message: String) -> void:
	_send(client, {"id": request.get("id"), "ok": false, "error": message})


func _status() -> Dictionary:
	var vehicle: Node3D = sim.vehicle
	var state := {
		"version": sim.APP_VERSION,
		"track": sim.track_name,
		"light": sim.light_name,
		"course": sim.course_name,
		"course_seed": sim.course_seed,
		"time_s": snappedf(sim.sim_time_s, 0.001),
		"frame": sim.frame_id,
		"paused": sim.sim_paused,
		"emergency_stopped": sim.emergency_stopped,
		"stop_reason": sim.stop_reason if sim.emergency_stopped else "",
		"speed_mps": snappedf(sim.commanded_speed_mps, 0.001),
		"steering_deg": snappedf(sim.target_steering * sim.steering_limit_deg, 0.1),
		"driver": _driver(),
		# Ground truth for debugging. The real car cannot measure it.
		"pose": {"x_m": snappedf(vehicle.position.x - sim.TRACKS[sim.track_name]["origin"].x, 0.001), "z_m": snappedf(vehicle.position.z, 0.001), "heading_deg": snappedf(rad_to_deg(vehicle.rotation.y), 0.1)},
	}
	if sim.course_name != "practice" and sim.referee != null:
		state["mission"] = sim.referee.report()
	return state


func _driver() -> String:
	if sim.emergency_stopped:
		return "stopped"
	if not drive.is_empty() or holder != 0:
		return "agent"
	if sim.python_running:
		return "controller"
	if sim.notebook_active_cell_id >= 0:
		return "notebook"
	return "keyboard"


## Why the agent may not move the car now, or "".
func _cannot_drive() -> String:
	if sim.emergency_stopped:
		return "Emergency stop (%s). Send reset first." % sim.stop_reason
	if sim.python_running:
		return "The built-in controller is driving. Send reset or manual first."
	if sim.notebook_active_cell_id >= 0:
		return "A notebook cell is running. Send stop_notebook or wait."
	if not drive.is_empty():
		return "Another drive is still running. Send stop to end it."
	return ""


func _take_wheel() -> void:
	sim.python_override = true
	sim.manual_mode = false


func _release() -> void:
	if not sim.emergency_stopped and not sim.python_running and sim.notebook_active_cell_id < 0:
		sim.python_override = false
		sim.manual_mode = true


func _command_from(request: Dictionary) -> Array:
	var left := clampf(float(request.get("left", 0.0)), -10.0, 10.0)
	var right := clampf(float(request.get("right", left)), -10.0, 10.0)
	var motor := clampf(float(request.get("speed", 0.0)), -30.0, 30.0)
	return [clampf(-(left + right) / 20.0, -1.0, 1.0), clampf(sim.motor_speed_mps(motor), -sim.speed_cap_mps, sim.speed_cap_mps)]


func _finish_drive(error: String) -> void:
	var done := drive
	drive = {}
	if error.is_empty():
		_release()
	if done["pause_after"]:
		sim.sim_paused = true
	var reply := _status()
	if not error.is_empty():
		reply["interrupted"] = error
	_reply(done["client"], done["request"], reply)
	done["client"]["busy"] = false


func _handle(client: Dictionary, request: Dictionary) -> void:
	match str(request.get("cmd", "")):
		"status":
			_reply(client, request, _status())
		"sensors":
			client["busy"] = true
			await _sensors(client, request)
			client["busy"] = false
		"drive":
			var problem := _cannot_drive()
			var seconds := float(request.get("seconds", 1.0))
			if not problem.is_empty():
				_fail(client, request, problem)
			elif not (seconds > 0.0 and seconds <= MAX_DRIVE_S):
				_fail(client, request, "seconds must be above 0 and at most %d" % MAX_DRIVE_S)
			else:
				var command := _command_from(request)
				holder = 0
				_take_wheel()
				sim.queue_drive_command(command[0], command[1])
				drive = {"client": client, "request": request, "until": sim.sim_time_s + seconds, "stopping": false, "rest_frame": -1, "pause_after": sim.sim_paused}
				sim.sim_paused = false
				client["busy"] = true
		"control":
			var problem := _cannot_drive()
			if not problem.is_empty():
				_fail(client, request, problem)
			else:
				var command := _command_from(request)
				holder = client["id"]
				_take_wheel()
				sim.queue_drive_command(command[0], command[1])
				_reply(client, request)
		"stop":
			if not drive.is_empty():
				_finish_drive("stop requested")
			holder = 0
			sim._notebook_interrupt()
			sim._stop_python_process()
			sim.command_queue.clear()
			sim.queue_drive_command(0.0, 0.0)
			_release()
			_reply(client, request, _status())
		"reset", "manual":
			if not drive.is_empty():
				_finish_drive(str(request["cmd"]) + " requested")
			holder = 0
			sim._notebook_interrupt()
			sim._stop_python_process()
			if request["cmd"] == "reset":
				sim.restart_run()
				sim._render_sensor_bundle()
			else:
				sim.set_control_mode(true)
			_reply(client, request, _status())
		"track":
			var track := str(request.get("name", ""))
			if not sim.TRACKS.has(track):
				_fail(client, request, "track must be one of: " + ", ".join(sim.TRACKS.keys()))
			else:
				if not drive.is_empty():
					_finish_drive("track changed")
				holder = 0
				sim.select_track(track)
				sim._render_sensor_bundle()
				_reply(client, request, _status())
		"light":
			var light := str(request.get("name", ""))
			if not sim.LIGHTS.has(light):
				_fail(client, request, "light must be one of: " + ", ".join(sim.LIGHTS.keys()))
			else:
				sim.set_light(light)
				_reply(client, request, _status())
		"course":
			var course := str(request.get("name", ""))
			if not MissionLayout.COURSES.has(course):
				_fail(client, request, "course must be one of: " + ", ".join(MissionLayout.COURSES.keys()))
			elif not (request.get("seed", 0) is float or request.get("seed", 0) is int):
				_fail(client, request, "seed must be a whole number.")
			else:
				if not drive.is_empty():
					_finish_drive("course changed")
				holder = 0
				sim.set_course(course, int(request.get("seed", 0)))
				sim._render_sensor_bundle()
				_reply(client, request, _status())
		"relocate" when sim.course_name == "practice":
			_fail(client, request, "Relocating needs a competition course; choose prelim or final first, or use reset.")
		"relocate":
			if not drive.is_empty():
				_finish_drive("relocate requested")
			holder = 0
			sim.relocate_car()
			sim._render_sensor_bundle()
			_reply(client, request, _status())
		"start_light":
			if sim.track_name != "gym":
				_fail(client, request, "The starting light runs on the gym track.")
			else:
				sim.start_starting_light()
				sim.update_hud()
				_reply(client, request, _status())
		"pause", "resume":
			if not drive.is_empty():
				_fail(client, request, "A drive is running. Send stop first.")
			else:
				sim.sim_paused = request["cmd"] == "pause"
				sim.update_hud()
				_reply(client, request, _status())
		"controller":
			if not drive.is_empty() or holder != 0:
				_fail(client, request, "Send stop first.")
			else:
				sim.sim_paused = false
				sim.start_python_bridge()
				_reply(client, request, _status())
		"stop_notebook":
			sim._notebook_interrupt()
			_reply(client, request, _status())
		"display":
			var png := Marshalls.base64_to_raw(str(request.get("display_png_b64", "")))
			var image := Image.new()
			if png.is_empty() or image.load_png_from_buffer(png) != OK:
				_fail(client, request, "display_png_b64 is not a PNG")
			else:
				sim.dashboard.python_output.texture = ImageTexture.create_from_image(image)
				_reply(client, request)
		"screenshot":
			await RenderingServer.frame_post_draw
			var window := get_viewport().get_texture().get_image()
			_reply(client, request, {"png_b64": Marshalls.raw_to_base64(window.save_png_to_buffer())})
		"quit":
			_reply(client, request)
			sim.get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
		_:
			_fail(client, request, "unknown cmd; see docs/AGENT_API.md")


## images: any of left, center, right, depth. format: "png" (default) or "rgb8" (raw 640x400).
## after_frame: wait for a newer frame than this one.
func _sensors(client: Dictionary, request: Dictionary) -> void:
	var images: Variant = request.get("images", [])
	if not images is Array or images.any(func(n: Variant) -> bool: return not str(n) in CAMERAS):
		_fail(client, request, "images must be a list from: " + ", ".join(CAMERAS))
		return
	var after := int(request.get("after_frame", -1))
	var deadline := Time.get_ticks_msec() + 4000
	if sim.sim_paused:
		await sim._render_sensor_bundle()
	while (sim.frame_id <= after or sim.camera_images.size() < 3) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if sim.camera_images.size() < 3:
		_fail(client, request, "No camera frames. The simulator cannot run headless.")
		return
	if "depth" in images:
		sim.compute_stereo_depth(sim.camera_images["left_rgb"], sim.camera_images["right_rgb"])
	if sim.sim_paused or sim.lidar_angles_deg.is_empty():
		sim.cast_lidar_rays()
	var raw := str(request.get("format", "png")) == "rgb8"
	var encoded := {}
	for name: Variant in images:
		var image: Image = sim.depth_image if str(name) == "depth" else sim.camera_images[str(name) + "_rgb"]
		if image.get_format() != Image.FORMAT_RGB8:
			image = image.duplicate()
			image.convert(Image.FORMAT_RGB8)
		encoded[str(name)] = Marshalls.raw_to_base64(image.get_data() if raw else image.save_png_to_buffer())
	if not client in clients:
		return
	_reply(client, request, {
		"frame": sim.frame_id,
		"time_s": sim.sim_time_s,
		"images": encoded,
		"lidar_angles_deg": Array(sim.lidar_angles_deg),
		"lidar_ranges_mm": Array(sim.lidar_ranges_mm),
	})
