class_name MissionReferee
extends RefCounted
## Competition mission rules and score. Pure: no nodes, no physics.

signal changed

const FINISH_X: float = 1.8
const FRONT_BUMPER_M: float = 0.189
const WHEELBASE_M: float = 0.144
const VEHICLE_HALF_WIDTH_M: float = 0.0888
const TIRE_WIDTH_M: float = 0.027
const TIRE_HALF_LENGTH_M: float = 0.025
const MOVE_EPS: float = 0.004
const STOP_EPS: float = 0.004
const MARSHAL_STOP_SPEED: float = 0.01
const MARSHAL_STOP_TIME: float = 0.5
const START_DEADLINE_S: float = 5.0
const MAX_EVENTS: int = 30
const SPEED_LIMIT_DEFAULT: float = 0.21
const CELL_SIZE: float = 0.9
const BOARD_X0: float = -4.5
const BOARD_Z0: float = -2.25

var _layout: Dictionary = {}
var _course: String = ""
var _seed: int = 0
var _route: Array[Vector2i] = []
var _cell_indices: Dictionary = {}
var _sections: Array[Dictionary] = []
var _tunnel_cells: Dictionary = {}
var _marshal_cell: Vector2i = Vector2i(-1, -1)
var _has_marshal_cell: bool = false
var _speed_limit: float = SPEED_LIMIT_DEFAULT

## A collision or departure stops the clock until restart_pose() has put the car back.
var relocation_needed: bool = false
var _state: String = "waiting"
var _clock_s: float = 0.0
var _score: int = 100
var _missions: Dictionary = {}
var _lane_touches: int = 0
var _lane_touch_seconds: float = 0.0
var _departures: int = 0
var _last_speed_mps: float = 0.0
var _events: Array[Dictionary] = []

var _light_started: bool = false
var _go_received: bool = false
var _false_started: bool = false
var _has_moved: bool = false
var _progress: int = -1
var _pending_progress_jump: int = -1
var _touching: bool = false
var _touch_run_s: float = 0.0
var _next_touch_second: int = 1
var _in_departure: bool = false
var _marshal_stop_s: float = 0.0
var _marshal_left: bool = false

var _initialized_pose: bool = false
var _prev_position: Vector3 = Vector3.ZERO
var _move_anchor: Vector3 = Vector3.ZERO
var _prev_front: Vector2 = Vector2.ZERO
var _last_position: Vector3 = Vector3.ZERO
var _last_yaw: float = 0.0
var _last_speed: float = 0.0
var _stopped_anchor: Vector3 = Vector3.ZERO
var _stopped_anchor_valid: bool = false
var _last_failed_section: String = ""


func setup(layout: Dictionary) -> void:
	_layout = layout.duplicate(true)
	_course = str(_layout.get("course", ""))
	_seed = int(_layout.get("seed", 0))
	_parse_layout()
	reset()


func reset() -> void:
	_state = "waiting"
	_clock_s = 0.0
	_score = 100
	_lane_touches = 0
	_lane_touch_seconds = 0.0
	_departures = 0
	_last_speed_mps = 0.0
	_events.clear()
	_light_started = false
	_go_received = false
	_false_started = false
	_has_moved = false
	_progress = -1
	_pending_progress_jump = -1
	_touching = false
	_touch_run_s = 0.0
	_next_touch_second = 1
	_in_departure = false
	_marshal_stop_s = 0.0
	_marshal_left = false
	_initialized_pose = false
	_prev_position = Vector3.ZERO
	_prev_front = Vector2.ZERO
	_last_position = Vector3.ZERO
	_last_yaw = 0.0
	_last_speed = 0.0
	_stopped_anchor = Vector3.ZERO
	_stopped_anchor_valid = false
	_last_failed_section = ""
	relocation_needed = false
	_move_anchor = Vector3.ZERO
	_init_missions()
	changed.emit()


func _parse_layout() -> void:
	_route.clear()
	_cell_indices.clear()
	_sections.clear()
	_tunnel_cells.clear()
	_has_marshal_cell = false
	_marshal_cell = Vector2i(-1, -1)
	var route_raw: Array = _layout.get("route", []) as Array
	for rv: Variant in route_raw:
		if rv is Vector2i:
			var cell: Vector2i = rv
			_route.append(cell)
	for i: int in range(_route.size()):
		var c: Vector2i = _route[i]
		if not _cell_indices.has(c):
			_cell_indices[c] = []
		var indices: Array = _cell_indices[c] as Array
		indices.append(i)
	var tunnel_raw: Array = _layout.get("tunnel", []) as Array
	for tv: Variant in tunnel_raw:
		if tv is Dictionary:
			var td: Dictionary = tv as Dictionary
			var cv: Variant = td.get("cell", null)
			if cv is Vector2i:
				_tunnel_cells[cv] = true
	var marshal_d: Dictionary = _layout.get("marshal", {}) as Dictionary
	if not marshal_d.is_empty():
		var mcv: Variant = marshal_d.get("cell", null)
		if mcv is Vector2i:
			_marshal_cell = mcv
			_has_marshal_cell = true
	var meter_d: Dictionary = _layout.get("meter", {}) as Dictionary
	if not meter_d.is_empty():
		_speed_limit = float(meter_d.get("limit_mps", SPEED_LIMIT_DEFAULT))
	var sections_raw: Array = _layout.get("sections", []) as Array
	for sv: Variant in sections_raw:
		if not sv is Dictionary:
			continue
		var sec: Dictionary = sv as Dictionary
		var sid: String = str(sec.get("id", ""))
		var cells_raw: Array = sec.get("cells", []) as Array
		var first: int = -1
		var last: int = -1
		for cv2: Variant in cells_raw:
			if cv2 is Vector2i:
				var cell2: Vector2i = cv2
				var idxs_v: Variant = _cell_indices.get(cell2, null)
				if idxs_v is Array:
					var idxs: Array = idxs_v as Array
					for iv: Variant in idxs:
						var idx: int = int(iv)
						if first < 0 or idx < first:
							first = idx
						if idx > last:
							last = idx
		if sid == "flag" and not meter_d.is_empty():
			var fmcv: Variant = meter_d.get("cell", null)
			if fmcv is Vector2i and _cell_indices.has(fmcv):
				var midxs: Array = _cell_indices[fmcv] as Array
				for miv: Variant in midxs:
					var midx: int = int(miv)
					if first < 0 or midx < first:
						first = midx
					if midx > last:
						last = midx
		if sid == "marshal" and _has_marshal_cell and _cell_indices.has(_marshal_cell):
			var mmidxs: Array = _cell_indices[_marshal_cell] as Array
			for mmiv: Variant in mmidxs:
				var mmidx: int = int(mmiv)
				if first < 0 or mmidx < first:
					first = mmidx
				if mmidx > last:
					last = mmidx
		if (sid == "zone_a" or sid == "zone_b") and last < 0:
			for ri: int in range(_route.size()):
				var rc: Vector2i = _route[ri]
				if not _is_zone_cell(rc):
					continue
				var in_group: bool = false
				if sid == "zone_a":
					in_group = _course != "final" or rc.x <= 7
				else:
					in_group = _course == "final" and rc.x >= 8
				if in_group:
					if first < 0 or ri < first:
						first = ri
					if ri > last:
						last = ri
		var restart: Dictionary = {}
		var rv: Variant = sec.get("restart", null)
		if rv is Dictionary:
			restart = rv as Dictionary
		_sections.append({"id": sid, "cells": cells_raw, "restart": restart, "first": first, "last": last})


func _has_section(section_id: String) -> bool:
	for sec: Dictionary in _sections:
		if str(sec.get("id", "")) == section_id:
			return true
	return false


func _init_missions() -> void:
	_missions = {}
	var start_light: Dictionary = _layout.get("start_light", {}) as Dictionary
	var tunnels: Array = _layout.get("tunnel", []) as Array
	var ramps: Array = _layout.get("ramps", []) as Array
	var obstacles: Array = _layout.get("obstacles", []) as Array
	var flag_d: Dictionary = _layout.get("flag", {}) as Dictionary
	var meter_d: Dictionary = _layout.get("meter", {}) as Dictionary
	var marshal_d: Dictionary = _layout.get("marshal", {}) as Dictionary
	var pits: Array = _layout.get("pit_signs", []) as Array
	_missions["start"] = "pending" if not start_light.is_empty() else "none"
	_missions["tunnel"] = "pending" if not tunnels.is_empty() else "none"
	_missions["ramp"] = "pending" if not ramps.is_empty() else "none"
	var has_zone_a: bool = _has_section("zone_a")
	var has_zone_b: bool = _has_section("zone_b") and _course == "final"
	for ov: Variant in obstacles:
		if ov is Dictionary:
			var od: Dictionary = ov as Dictionary
			var zs: String = str(od.get("zone", ""))
			if zs == "A":
				has_zone_a = true
			elif zs == "B" and _course == "final":
				has_zone_b = true
	if _course == "prelim":
		has_zone_b = false
	_missions["zone_a"] = "pending" if has_zone_a else "none"
	_missions["zone_b"] = "pending" if has_zone_b else "none"
	var has_flag: bool = not flag_d.is_empty() or not meter_d.is_empty()
	if _course == "prelim":
		has_flag = false
	_missions["flag"] = "pending" if has_flag else "none"
	_missions["marshal"] = "pending" if not marshal_d.is_empty() else "none"
	_missions["pit_sign"] = "pending" if not pits.is_empty() else "none"
	_missions["finish"] = "pending" if _course != "practice" else "none"


func _bonus(mission_id: String) -> int:
	match mission_id:
		"start":
			return 4
		"tunnel":
			return 5
		"zone_a":
			return 10 if _course == "prelim" else 5
		"zone_b":
			return 5
		"marshal":
			return 4
		_:
			return 0


func _success_text(mission_id: String) -> String:
	match mission_id:
		"start":
			return "Start success"
		"tunnel":
			return "Tunnel passed"
		"ramp":
			return "Ramp passed"
		"zone_a":
			return "Obstacle zone cleared" if _course == "prelim" else "Obstacle zone A cleared"
		"zone_b":
			return "Obstacle zone B cleared"
		"marshal":
			return "Marshal stop"
		"finish":
			return "Finished"
		_:
			return ""


## `key` is English and a translation key; the dashboard translates it, the agent API reads `text`.
func _add_event(key: String, args: Array = []) -> void:
	_events.append({"t": _clock_s, "text": key if args.is_empty() else key % args, "key": key, "args": args})
	while _events.size() > MAX_EVENTS:
		_events.remove_at(0)


func _award_mission(mission_id: String) -> void:
	if not _missions.has(mission_id):
		return
	if str(_missions[mission_id]) != "pending":
		return
	_missions[mission_id] = "success"
	var bonus: int = _bonus(mission_id)
	if bonus > 0:
		_score += bonus
	var text: String = _success_text(mission_id)
	if text != "":
		_add_event(text)
	changed.emit()


func _fail_mission(mission_id: String, penalty: int, log_text: String = "") -> void:
	if not _missions.has(mission_id):
		return
	var cur: String = str(_missions[mission_id])
	if cur == "fail" or cur == "none":
		return
	if cur == "success":
		_score -= _bonus(mission_id)
	_missions[mission_id] = "fail"
	if penalty > 0:
		_score -= penalty
	if log_text != "":
		_add_event(log_text)
	changed.emit()


func on_event(kind: String, data: Dictionary) -> void:
	if _state == "finished" or _state == "disqualified":
		return
	match kind:
		"light_start":
			if not _go_received:
				_light_started = true
		"light_cancel":
			if not _go_received:
				_light_started = false
				_false_started = false
				_move_anchor = _last_position
		"light_block":
			if str(_missions.get("start", "none")) != "none":
				_light_started = true
		"go":
			_light_started = true
			if not _go_received:
				_go_received = true
				_move_anchor = _last_position
				if _state == "waiting":
					_state = "running"
				_add_event("GO")
				changed.emit()
		"speed":
			_handle_speed(data)
		"marshal_arrived":
			pass
		"marshal_leaving":
			_marshal_left = true
			if str(_missions.get("marshal", "none")) == "pending":
				_fail_mission("marshal", 0, "Marshal left before the car stopped")
		"marshal_gone":
			_marshal_left = true
			if str(_missions.get("marshal", "none")) == "pending":
				_fail_mission("marshal", 0, "Marshal missed")
		_:
			pass


func _handle_speed(data: Dictionary) -> void:
	var mps: float = float(data.get("mps", 0.0))
	_last_speed_mps = mps
	var passed: bool = false
	if data.has("passed"):
		passed = bool(data["passed"])
	else:
		passed = mps <= _speed_limit + 0.000001
	if str(_missions.get("flag", "none")) == "pending":
		if passed:
			_missions["flag"] = "success"
			_add_event("Speed pass %.2f m/s", [mps])
		else:
			_missions["flag"] = "fail"
			_add_event("Speed too fast %.2f m/s", [mps])
		changed.emit()


func on_collision(collider_name: String) -> void:
	if _state == "finished" or _state == "disqualified":
		return
	var lower: String = collider_name.to_lower()
	var mission_id: String = ""
	var penalty: int = 0
	var text: String = "Collision with %s"
	if lower.contains("pitsign") or lower.contains("pit_sign") or lower.contains("pit sign"):
		mission_id = "pit_sign"
		penalty = 3
		text = "Pit sign hit"
	elif lower.contains("tunnel"):
		mission_id = "tunnel"
		text = "Tunnel wall hit"
	elif lower.contains("marshal"):
		mission_id = "marshal"
		penalty = 4
		text = "Marshal hit"
	elif lower.contains("obstacle"):
		mission_id = _zone_of_collision(lower)
		text = "Obstacle hit"
	elif lower.contains("yellowflag") or lower.contains("yellow_flag") or lower.contains("flag"):
		mission_id = "flag"
		text = "Yellow flag hit"
	elif lower.contains("speedmeter") or lower.contains("speed_meter") or lower.contains("meter"):
		mission_id = "flag"
		text = "Speed meter hit"
	elif lower.contains("startlight") or lower.contains("startinglight") or lower.contains("start_light") or lower.contains("start"):
		mission_id = "start"
		text = "Starting light hit"
	elif lower.contains("ramp"):
		mission_id = "ramp"
		text = "Ramp hit"
	if mission_id != "":
		_last_failed_section = mission_id
		var cur: String = str(_missions.get(mission_id, "none"))
		if cur == "pending" or cur == "success":
			if mission_id == "start":
				_fail_mission("start", penalty, text)
			else:
				_fail_mission(mission_id, penalty, text)
		elif cur == "none":
			if mission_id == "start" or mission_id == "pit_sign" or mission_id == "ramp":
				_missions[mission_id] = "fail"
			_add_event(text)
	else:
		_add_event(text, [collider_name])
	if _state == "waiting" or _state == "running":
		_state = "stopped"
	relocation_needed = true
	_stopped_anchor = _last_position
	_stopped_anchor_valid = true
	_touching = false
	_touch_run_s = 0.0
	_next_touch_second = 1
	_in_departure = false
	changed.emit()


func _zone_of_collision(lower: String) -> String:
	if _course != "final":
		return "zone_a"
	# The cubes are named Obstacle_A_00, Obstacle_B_01 ...
	if lower.contains("obstacle_b"):
		return "zone_b"
	if lower.contains("obstacle_a"):
		return "zone_a"
	var cell: Vector2i = _cell_of_point(_last_position.x, _last_position.z)
	if _is_zone_cell(cell):
		return "zone_b" if cell.x >= 8 else "zone_a"
	var best_zone: String = "zone_a"
	var best_d: float = INF
	var obstacles: Array = _layout.get("obstacles", []) as Array
	for ov: Variant in obstacles:
		if ov is Dictionary:
			var od: Dictionary = ov as Dictionary
			var pv: Variant = od.get("position", null)
			if pv is Vector3:
				var op: Vector3 = pv
				var d: float = Vector2(op.x - _last_position.x, op.z - _last_position.z).length()
				if d < best_d:
					best_d = d
					var zs: String = str(od.get("zone", "A"))
					best_zone = "zone_b" if zs == "B" else "zone_a"
	if str(_missions.get(best_zone, "none")) == "none":
		if str(_missions.get("zone_a", "none")) != "none":
			return "zone_a"
		if str(_missions.get("zone_b", "none")) != "none":
			return "zone_b"
	return best_zone


func step(delta: float, position: Vector3, yaw: float, speed_mps: float) -> void:
	_last_position = position
	_last_yaw = yaw
	_last_speed = speed_mps
	var front_now: Vector2 = _front_point(position, yaw)
	var had_prev: bool = _initialized_pose
	# Moved since the run was armed or GO, however slowly; a commanded speed alone does not count.
	if not had_prev:
		_move_anchor = position
	var moved: bool = _flat_distance(position, _move_anchor) > MOVE_EPS
	if _state == "finished" or _state == "disqualified":
		_prev_position = position
		_prev_front = front_now
		_initialized_pose = true
		return
	if _state == "stopped":
		var resumed: bool = false
		if not relocation_needed and _stopped_anchor_valid and _flat_distance(position, _stopped_anchor) > STOP_EPS:
			_state = "running"
			_stopped_anchor_valid = false
			if _pending_progress_jump > _progress:
				_progress = _pending_progress_jump
			_pending_progress_jump = -1
			_touching = false
			_touch_run_s = 0.0
			_next_touch_second = 1
			_in_departure = false
			if speed_mps >= MARSHAL_STOP_SPEED:
				_marshal_stop_s = 0.0
			_add_event("Clock resumed")
			changed.emit()
			resumed = true
		if not resumed:
			_prev_position = position
			_prev_front = front_now
			_initialized_pose = true
			return
	if _state == "waiting":
		if _light_started and not _go_received:
			if not _false_started and had_prev:
				if _prev_front.x > FINISH_X and front_now.x <= FINISH_X:
					_trigger_false_start()
		if not _light_started and not _go_received and moved:
			_state = "running"
			_clock_s = 0.0
			_has_moved = true
			if str(_missions.get("start", "none")) == "pending":
				_missions["start"] = "none"
			_add_event("Manual start")
			changed.emit()
	if _state == "running":
		_clock_s += delta
		if moved:
			_has_moved = true
		if _go_received and str(_missions.get("start", "none")) == "pending":
			if moved:
				_award_mission("start")
			elif _clock_s >= START_DEADLINE_S:
				_fail_mission("start", 0, "Start failed: no movement within 5 s")
		_update_marshal_stop(delta, position, yaw, speed_mps)
		_update_progress(position)
		_update_sections()
		if had_prev:
			if _prev_front.x > FINISH_X and front_now.x <= FINISH_X:
				if _progress >= _route.size() - 1 and _all_sections_visited():
					_finish_run()
		if _state == "running":
			_judge_lane(delta, position, yaw)
	_prev_position = position
	_prev_front = front_now
	_initialized_pose = true


func _trigger_false_start() -> void:
	if _false_started:
		return
	_false_started = true
	if str(_missions.get("start", "none")) == "pending":
		_missions["start"] = "fail"
		_score -= 4
	elif str(_missions.get("start", "none")) == "success":
		_score -= 4
		_missions["start"] = "fail"
	_add_event("False start")
	changed.emit()


func _update_marshal_stop(delta: float, position: Vector3, yaw: float, speed_mps: float) -> void:
	if str(_missions.get("marshal", "none")) != "pending":
		return
	if _marshal_left or not _has_marshal_cell:
		return
	if speed_mps >= MARSHAL_STOP_SPEED:
		_marshal_stop_s = 0.0
		return
	if not _front_wheel_in_cell(_marshal_cell, position, yaw):
		_marshal_stop_s = 0.0
		return
	_marshal_stop_s += delta
	if _marshal_stop_s >= MARSHAL_STOP_TIME - 0.000001:
		_award_mission("marshal")


func _front_wheel_in_cell(cell: Vector2i, position: Vector3, yaw: float) -> bool:
	var f: Vector2 = Vector2(-sin(yaw), -cos(yaw))
	var r: Vector2 = Vector2(cos(yaw), -sin(yaw))
	var base: Vector2 = Vector2(position.x, position.z)
	var half_track: float = VEHICLE_HALF_WIDTH_M - TIRE_WIDTH_M * 0.5
	for side: float in [-1.0, 1.0]:
		var wp: Vector2 = base + f * WHEELBASE_M + r * side * half_track
		if _cell_of_point(wp.x, wp.y) == cell:
			return true
	return false


func _update_progress(position: Vector3) -> void:
	if _route.is_empty():
		return
	var cur_cell: Vector2i = _cell_of_point(position.x, position.z)
	if not _cell_indices.has(cur_cell):
		return
	var indices: Array = _cell_indices[cur_cell] as Array
	var target: int = _progress
	for iv: Variant in indices:
		var idx: int = int(iv)
		if idx > target:
			target = idx
	if target <= _progress:
		return
	var allowed: bool = true
	for k: int in range(_progress + 1, target):
		if k < 0 or k >= _route.size():
			continue
		if not _is_zone_cell(_route[k]):
			allowed = false
			break
	if allowed:
		_progress = target


func _update_sections() -> void:
	for sec: Dictionary in _sections:
		var sid: String = str(sec.get("id", ""))
		if sid == "start" or sid == "finish":
			continue
		var last: int = int(sec.get("last", -1))
		if last < 0 or _progress <= last:
			continue
		if str(_missions.get(sid, "none")) != "pending":
			continue
		match sid:
			"flag":
				_fail_mission("flag", 0, "Speed not measured")
			"marshal":
				_fail_mission("marshal", 0, "Marshal missed")
			"tunnel", "ramp", "zone_a", "zone_b":
				_award_mission(sid)
			_:
				pass


func _all_sections_visited() -> bool:
	if _route.is_empty():
		return false
	if _progress < _route.size() - 1:
		return false
	for sec: Dictionary in _sections:
		var sid: String = str(sec.get("id", ""))
		if sid == "finish":
			continue
		var last: int = int(sec.get("last", -1))
		if last >= 0 and _progress < last:
			return false
	return true


func _finish_run() -> void:
	_state = "finished"
	_award_mission("finish")
	if str(_missions.get("pit_sign", "none")) == "pending":
		_missions["pit_sign"] = "success"
	for id_v: Variant in _missions.keys():
		var mid: String = str(id_v)
		if str(_missions[mid]) == "pending" and mid != "finish":
			_missions[mid] = "fail"
	changed.emit()


func _judge_lane(delta: float, position: Vector3, yaw: float) -> void:
	if not _has_moved:
		return
	if _in_tunnel(position) or _in_pit_mouth(position):
		_touching = false
		_touch_run_s = 0.0
		_next_touch_second = 1
		return
	var f: Vector2 = Vector2(-sin(yaw), -cos(yaw))
	var r: Vector2 = Vector2(cos(yaw), -sin(yaw))
	var base: Vector2 = Vector2(position.x, position.z)
	var half_track: float = VEHICLE_HALF_WIDTH_M - TIRE_WIDTH_M * 0.5
	var axles: Array[float] = [0.0, WHEELBASE_M]
	var sides: Array[float] = [-1.0, 1.0]
	var dl_values: Array[float] = [-TIRE_HALF_LENGTH_M, 0.0, TIRE_HALF_LENGTH_M]
	var dw_values: Array[float] = [-TIRE_WIDTH_M * 0.5, 0.0, TIRE_WIDTH_M * 0.5]
	var touching: bool = false
	var outside: int = 0
	for axle: float in axles:
		for side: float in sides:
			var wc: Vector2 = base + f * axle + r * side * half_track
			if MissionLayout.lane_value(wc.x, wc.y) == 0:
				outside += 1
			var wheel_touches: bool = false
			for dl: float in dl_values:
				for dw: float in dw_values:
					var sample: Vector2 = wc + f * dl + r * dw
					if MissionLayout.lane_value(sample.x, sample.y) != 255:
						wheel_touches = true
						break
				if wheel_touches:
					break
			if wheel_touches:
				touching = true
	if touching:
		if not _touching:
			_touching = true
			_touch_run_s = 0.0
			_next_touch_second = 1
			_lane_touches += 1
			_score -= 1
			_add_event("Lane touch")
			changed.emit()
		_touch_run_s += delta
		_lane_touch_seconds += delta
		while _touch_run_s >= float(_next_touch_second) - 0.000001:
			_score -= 1
			_add_event("Lane touch held %d s", [_next_touch_second])
			changed.emit()
			_next_touch_second += 1
	else:
		_touching = false
		_touch_run_s = 0.0
		_next_touch_second = 1
	if outside >= 3 and not _in_departure:
		_in_departure = true
		_departures += 1
		_score -= 10
		_add_event("Lane departure")
		changed.emit()
		if _departures >= 3:
			_state = "disqualified"
			_add_event("Disqualified after 3 departures")
			changed.emit()
		else:
			_state = "stopped"
			relocation_needed = true
			_stopped_anchor = position
			_stopped_anchor_valid = true
			_last_failed_section = ""
			_touching = false
			_touch_run_s = 0.0
			_next_touch_second = 1


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _front_point(position: Vector3, yaw: float) -> Vector2:
	var f: Vector2 = Vector2(-sin(yaw), -cos(yaw))
	return Vector2(position.x, position.z) + f * FRONT_BUMPER_M


func _in_tunnel(position: Vector3) -> bool:
	if _tunnel_cells.is_empty():
		return false
	return _tunnel_cells.has(_cell_of_point(position.x, position.z))


func _in_pit_mouth(position: Vector3) -> bool:
	if position.z > 2.88:
		if absf(position.x - 2.25) < 0.30 or absf(position.x - 4.95) < 0.30:
			return true
	return false


func _is_zone_cell(cell: Vector2i) -> bool:
	return cell.x >= 6 and cell.x <= 9 and cell.y >= 0 and cell.y <= 1


func _cell_of_point(x: float, z: float) -> Vector2i:
	return Vector2i(floori((x - BOARD_X0) / CELL_SIZE), floori((z - BOARD_Z0) / CELL_SIZE))


func _cell_center_xz(cell: Vector2i) -> Vector2:
	return Vector2(BOARD_X0 + CELL_SIZE * float(cell.x) + CELL_SIZE * 0.5, BOARD_Z0 + CELL_SIZE * float(cell.y) + CELL_SIZE * 0.5)


func restart_pose() -> Dictionary:
	var pos: Vector3 = _last_position
	var yaw: float = _last_yaw
	var found_section: bool = false
	if _last_failed_section != "":
		for sec: Dictionary in _sections:
			if str(sec.get("id", "")) == _last_failed_section:
				var restart: Dictionary = sec.get("restart", {}) as Dictionary
				if not restart.is_empty() and restart.has("position"):
					var pv: Variant = restart.get("position")
					if pv is Vector3:
						pos = pv
						yaw = float(restart.get("yaw", yaw))
						found_section = true
				break
	if not found_section:
		var behind: Dictionary = _nearest_route_cell_behind()
		if not behind.is_empty():
			var bp: Variant = behind.get("position")
			if bp is Vector3:
				pos = bp
			yaw = float(behind.get("yaw", yaw))
	if _state == "finished" or _state == "disqualified":
		return {"position": pos, "yaw": yaw}
	if _state == "running" or _state == "waiting":
		_state = "stopped"
	relocation_needed = false
	_stopped_anchor = pos
	_stopped_anchor_valid = true
	if found_section:
		var cell: Vector2i = _cell_of_point(pos.x, pos.z)
		if _cell_indices.has(cell):
			var indices: Array = _cell_indices[cell] as Array
			var target: int = _progress
			for iv: Variant in indices:
				var idx: int = int(iv)
				if idx > target:
					target = idx
			if target > _progress:
				_pending_progress_jump = target
	_touching = false
	_touch_run_s = 0.0
	_next_touch_second = 1
	_in_departure = false
	changed.emit()
	return {"position": pos, "yaw": yaw}


func _nearest_route_cell_behind() -> Dictionary:
	if _route.is_empty():
		return {}
	var n: int = _route.size()
	var p: Vector2 = Vector2(_last_position.x, _last_position.z)
	var centers: Array[Vector2] = []
	for i: int in range(n):
		var lane: Vector3 = MissionLayout._lane_pose(_route, i)["position"]
		centers.append(Vector2(lane.x, lane.z))
	var best_i: int = clampi(_progress, 0, n - 1)
	var best_d: float = INF
	var found: bool = false
	for i: int in range(n):
		var c: Vector2 = centers[i]
		var dir: Vector2 = Vector2(-1.0, 0.0)
		if i + 1 < n:
			dir = (centers[i + 1] - c).normalized()
		elif n > 1:
			dir = (c - centers[i - 1]).normalized()
		if dir.length() < 0.001:
			dir = Vector2(-1.0, 0.0)
		var behind: float = (p - c).dot(dir)
		if behind < -0.02:
			continue
		var d: float = p.distance_to(c)
		if d < best_d:
			best_d = d
			best_i = i
			found = true
	if not found:
		best_d = INF
		for i: int in range(n):
			var d2: float = p.distance_to(centers[i])
			if d2 < best_d:
				best_d = d2
				best_i = i
	var pos3: Vector3 = Vector3(centers[best_i].x, 0.0, centers[best_i].y)
	var out_yaw: float = float(MissionLayout._lane_pose(_route, best_i)["yaw"]) if n > 1 else _last_yaw
	return {"position": pos3, "yaw": out_yaw}


func report() -> Dictionary:
	return {
		"course": _course,
		"seed": _seed,
		"state": _state,
		"clock_s": _clock_s,
		"score": _score,
		"missions": _missions.duplicate(true),
		"lane_touches": _lane_touches,
		"lane_touch_seconds": _lane_touch_seconds,
		"departures": _departures,
		"last_speed_mps": _last_speed_mps,
		"events": _events.duplicate(true),
	}
