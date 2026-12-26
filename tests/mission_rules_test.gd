extends SceneTree
## Headless checks for MissionLayout and MissionReferee (no scene needed).

var _failures: int = 0


func _initialize() -> void:
	call_deferred("run_checks")


func run_checks() -> void:
	if not _check_layout():
		return
	if not _check_clean_laps():
		return
	if not _check_start_rules():
		return
	if not _check_lane_rules():
		return
	if not _check_collisions():
		return
	if not _check_light_states():
		quit(1)
		return
	if not _check_marshal():
		return
	if not _check_speed():
		return
	if not _check_relocation_clock():
		return
	if not _check_finish_only_after_lap():
		return
	if not _check(MissionReferee.new() != null, "referee can be created"):
		return
	print("MISSION_RULES_TEST_OK")
	quit(0)


func _check(condition: bool, message: String) -> bool:
	if condition:
		print("PASS: %s" % message)
		return true
	_failures += 1
	print("FAIL: %s" % message)
	push_error("MISSION_RULES_TEST_FAILED: %s" % message)
	quit(1)
	return false


# --- layouts, paths and height -------------------------------------------------

func _check_layout() -> bool:
	var a: Dictionary = MissionLayout.build("final", 5)
	var b: Dictionary = MissionLayout.build("final", 5)
	var same: bool = str(a) == str(b)
	if not _check(same, "build(course, seed) is deterministic"):
		return false
	var required: Array[String] = ["course", "seed", "route", "start_light", "pit_signs", "tunnel", "ramps", "obstacles", "flag", "meter", "marshal", "sections"]
	var keys_ok: bool = true
	for key: String in required:
		if not a.has(key):
			keys_ok = false
	if not _check(keys_ok, "layout has every documented key"):
		return false
	var prelim: Dictionary = MissionLayout.build("prelim", 5)
	var flag_d: Dictionary = prelim.get("flag", {}) as Dictionary
	var marshal_d: Dictionary = prelim.get("marshal", {}) as Dictionary
	var meter_d: Dictionary = prelim.get("meter", {}) as Dictionary
	if not _check(flag_d.is_empty() and marshal_d.is_empty() and meter_d.is_empty(), "prelim has no flag, speed meter or marshal"):
		return false
	var route_a: Array = a.get("route", []) as Array
	if not _check(not route_a.is_empty() and route_a.size() >= 20, "route covers a whole lap"):
		return false
	var presets_ok: bool = true
	for course: String in ["prelim", "final"]:
		for preset: int in [0, 1, 2]:
			var layout: Dictionary = MissionLayout.build(course, preset)
			if not MissionLayout.passable(layout):
				presets_ok = false
	if not _check(presets_ok, "preset layouts 0..2 are passable for both courses"):
		return false
	var seeds_ok: bool = true
	var bad_seed: String = ""
	for course: String in ["prelim", "final"]:
		for s: int in range(3, 43):
			var layout2: Dictionary = MissionLayout.build(course, s)
			if not MissionLayout.passable(layout2, 0.10):
				seeds_ok = false
				bad_seed = "%s seed %d" % [course, s]
				break
		if not seeds_ok:
			break
	if not _check(seeds_ok, "40 random seeds passable for both courses%s" % ("" if seeds_ok else " (failed " + bad_seed + ")")):
		return false
	for course: String in ["prelim", "final"]:
		if not _check_height(course):
			return false
	return true


func _check_height(course: String) -> bool:
	var layout: Dictionary = MissionLayout.build(course, 0)
	var path: Dictionary = _make_path(layout)
	var total: float = float(path.get("total", 0.0))
	var flat_found: bool = false
	var flat_ok: bool = true
	var ramps: Array = layout.get("ramps", []) as Array
	for rv: Variant in ramps:
		if not rv is Dictionary:
			continue
		var ramp: Dictionary = rv as Dictionary
		var dir_v: Variant = ramp.get("direction", Vector2.ZERO)
		if dir_v is Vector2:
			var dir: Vector2 = dir_v
			if dir.length() < 0.001:
				flat_found = true
				var cv: Variant = ramp.get("cell", Vector2i.ZERO)
				if cv is Vector2i:
					var cell_flat: Vector2i = cv
					var c: Vector3 = MissionLayout.cell_center(cell_flat)
					var h: float = MissionLayout.height_at(layout, c.x, c.z)
					if absf(h - 0.103) > 0.0005:
						flat_ok = false
	if not _check(flat_found and flat_ok, "%s flat ramp height is 0.103" % course):
		return false
	var step: float = 0.01
	var max_diff: float = 0.0
	var max_h: float = 0.0
	var prev_sample: Dictionary = _sample_path(path, 0.0)
	var prev_p: Vector2 = prev_sample.get("position", Vector2.ZERO)
	var prev_h: float = MissionLayout.height_at(layout, prev_p.x, prev_p.y)
	if prev_h > max_h:
		max_h = prev_h
	var count: int = int(ceil(total / step))
	for i: int in range(1, count + 1):
		var s: float = minf(total, float(i) * step)
		var sample: Dictionary = _sample_path(path, s)
		var p: Vector2 = sample.get("position", Vector2.ZERO)
		var h2: float = MissionLayout.height_at(layout, p.x, p.y)
		var diff: float = absf(h2 - prev_h)
		if diff > max_diff:
			max_diff = diff
		if h2 > max_h:
			max_h = h2
		prev_h = h2
	if not _check(max_diff < 0.006, "%s height_at steps < 6 mm per 10 mm along route (max %.4f)" % [course, max_diff]):
		return false
	if not _check(max_h >= 0.102, "%s route crosses a ramp (max height %.3f)" % [course, max_h]):
		return false
	return true


# --- scripted smooth path ------------------------------------------------------

func _make_path(layout: Dictionary) -> Dictionary:
	var way: Array[Vector2] = []
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	way.append(Vector2(sp.x, sp.z))
	var route: Array = layout.get("route", []) as Array
	for rv: Variant in route:
		if rv is Vector2i:
			var cell: Vector2i = rv
			var c: Vector3 = MissionLayout.cell_center(cell)
			way.append(Vector2(c.x, c.z))
	var count: int = way.size()
	if count >= 2:
		var dir: Vector2 = (way[count - 1] - way[count - 2]).normalized()
		way.append(way[count - 1] + dir * 0.9)
	var pts: PackedVector2Array = _rounded_polyline(way)
	var cum: PackedFloat32Array = PackedFloat32Array()
	cum.append(0.0)
	var total: float = 0.0
	for i: int in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
		cum.append(total)
	return {"points": pts, "cum": cum, "total": total}


func _rounded_polyline(waypoints: Array[Vector2], radius: float = 0.45) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	if waypoints.is_empty():
		return pts
	pts.append(waypoints[0])
	var n: int = waypoints.size()
	for i: int in range(1, n - 1):
		var a: Vector2 = waypoints[i - 1]
		var b: Vector2 = waypoints[i]
		var c: Vector2 = waypoints[i + 1]
		var in_v: Vector2 = b - a
		var out_v: Vector2 = c - b
		if in_v.length() < 0.00001 or out_v.length() < 0.00001:
			continue
		var in_dir: Vector2 = in_v.normalized()
		var out_dir: Vector2 = out_v.normalized()
		if in_dir.dot(out_dir) > 0.999:
			continue
		var r: float = minf(radius, minf(in_v.length(), out_v.length()) * 0.5)
		var entry: Vector2 = b - in_dir * r
		var exit_pt: Vector2 = b + out_dir * r
		var center: Vector2 = b + (out_dir - in_dir) * r
		if pts[pts.size() - 1].distance_to(entry) > 0.00001:
			pts.append(entry)
		var a0: float = atan2(entry.y - center.y, entry.x - center.x)
		var a1: float = atan2(exit_pt.y - center.y, exit_pt.x - center.x)
		var diff: float = wrapf(a1 - a0, -PI, PI)
		var steps: int = maxi(4, int(ceil(absf(diff) / (PI / 24.0))))
		for k: int in range(1, steps + 1):
			var ang: float = a0 + diff * float(k) / float(steps)
			var p: Vector2 = center + Vector2(cos(ang), sin(ang)) * r
			if pts[pts.size() - 1].distance_to(p) > 0.00001:
				pts.append(p)
	var last: Vector2 = waypoints[waypoints.size() - 1]
	if pts[pts.size() - 1].distance_to(last) > 0.00001:
		pts.append(last)
	return pts


func _sample_path(path: Dictionary, s: float) -> Dictionary:
	var pts: PackedVector2Array = path["points"] as PackedVector2Array
	var cum: PackedFloat32Array = path["cum"] as PackedFloat32Array
	var total: float = float(path["total"])
	var d: float = clampf(s, 0.0, total)
	var lo: int = 0
	var hi: int = cum.size() - 1
	while lo + 1 < hi:
		var mid: int = (lo + hi) >> 1
		if cum[mid] <= d:
			lo = mid
		else:
			hi = mid
	var span: float = cum[hi] - cum[lo]
	var t: float = 0.0
	if span > 0.0000001:
		t = (d - cum[lo]) / span
	var p: Vector2 = pts[lo].lerp(pts[hi], t)
	var dir: Vector2 = pts[hi] - pts[lo]
	if dir.length() < 0.0000001:
		if lo > 0:
			dir = pts[lo] - pts[lo - 1]
		elif hi + 1 < pts.size():
			dir = pts[hi + 1] - pts[hi]
		else:
			dir = Vector2(-1.0, 0.0)
	dir = dir.normalized()
	var yaw: float = atan2(-dir.x, -dir.y)
	return {"position": p, "yaw": yaw, "dir": dir}


func _nearest_path_s(path: Dictionary, target: Vector2) -> float:
	var total: float = float(path["total"])
	var best_s: float = 0.0
	var best_d: float = INF
	var s: float = 0.0
	while s <= total:
		var sample: Dictionary = _sample_path(path, s)
		var p: Vector2 = sample["position"]
		var d: float = p.distance_to(target)
		if d < best_d:
			best_d = d
			best_s = s
		s += 0.01
	return best_s


func _cell_center2(cell: Vector2i) -> Vector2:
	var c: Vector3 = MissionLayout.cell_center(cell)
	return Vector2(c.x, c.z)


func _marshal_target_s(layout: Dictionary, path: Dictionary) -> float:
	var marshal_d: Dictionary = layout.get("marshal", {}) as Dictionary
	if marshal_d.is_empty():
		return -1.0
	var cv: Variant = marshal_d.get("cell", null)
	if not cv is Vector2i:
		return -1.0
	var cell_m: Vector2i = cv
	return _nearest_path_s(path, _cell_center2(cell_m))


func _drive(referee: MissionReferee, layout: Dictionary, path: Dictionary, end_s: float, opts: Dictionary) -> Dictionary:
	var speed_mps: float = float(opts.get("speed", 0.18))
	var delta: float = float(opts.get("delta", 0.05))
	var auto_start: bool = bool(opts.get("auto", true))
	var emit_speed: bool = bool(opts.get("emit_speed", true))
	var speed_pass: bool = bool(opts.get("speed_pass", true))
	var stop_marshal: bool = bool(opts.get("stop_marshal", false))
	var info: Dictionary = {"score_before_hold": -1, "score_after_hold": -1, "status_before_event": "", "speed_sent": false, "stopped_at": -1.0}
	var start_pose: Dictionary = MissionLayout.START_POSE
	var start_pos: Vector3 = start_pose["position"]
	var start_yaw: float = float(start_pose["yaw"])
	referee.step(delta, start_pos, start_yaw, 0.0)
	if auto_start:
		for i: int in range(4):
			referee.on_event("light_block", {"count": i + 1})
		referee.on_event("go", {})
	var total: float = float(path.get("total", 0.0))
	var limit_s: float = clampf(end_s, 0.0, total)
	var stop_s: float = -1.0
	if stop_marshal:
		if opts.has("stop_s"):
			stop_s = float(opts["stop_s"])
		else:
			stop_s = _marshal_target_s(layout, path)
	var s: float = 0.0
	var marshal_done: bool = false
	var speed_sent: bool = false
	var steps: int = 0
	while s < limit_s and steps < 200000:
		steps += 1
		s = minf(limit_s, s + speed_mps * delta)
		if stop_marshal and stop_s > 0.0 and not marshal_done and s >= stop_s:
			s = stop_s
			var sp: Dictionary = _sample_path(path, s)
			var sp2: Vector2 = sp["position"]
			var sp_yaw: float = float(sp["yaw"])
			var sp_pos: Vector3 = Vector3(sp2.x, 0.0, sp2.y)
			var hold: float = float(opts.get("marshal_hold", 0.65))
			var hold_steps: int = maxi(1, int(round(hold / delta)))
			referee.step(delta, sp_pos, sp_yaw, 0.0)
			var rep0: Dictionary = referee.report()
			var score_before: int = int(rep0["score"])
			for k: int in range(1, hold_steps):
				referee.step(delta, sp_pos, sp_yaw, 0.0)
			var rep1: Dictionary = referee.report()
			var missions1: Dictionary = rep1["missions"] as Dictionary
			info["score_before_hold"] = score_before
			info["score_after_hold"] = int(rep1["score"])
			info["status_before_event"] = str(missions1.get("marshal", "none"))
			info["stopped_at"] = s
			var ev: String = str(opts.get("after_hold_event", ""))
			if ev != "":
				referee.on_event(ev, {})
			marshal_done = true
			if limit_s <= stop_s:
				break
			continue
		var sample: Dictionary = _sample_path(path, s)
		var p2: Vector2 = sample["position"]
		var yaw_s: float = float(sample["yaw"])
		var pos3: Vector3 = Vector3(p2.x, 0.0, p2.y)
		referee.step(delta, pos3, yaw_s, speed_mps)
		if emit_speed and not speed_sent:
			var meter_d: Dictionary = layout.get("meter", {}) as Dictionary
			if not meter_d.is_empty():
				var mcv: Variant = meter_d.get("cell", null)
				if mcv is Vector2i:
					var mcell: Vector2i = mcv
					if MissionLayout.cell_of(pos3.x, pos3.z) == mcell:
						var smps: float = speed_mps
						if not speed_pass:
							smps = float(opts.get("fail_speed", 0.25))
						referee.on_event("speed", {"mps": smps, "passed": speed_pass})
						speed_sent = true
		info["speed_sent"] = speed_sent
	return info


# --- clean lap and start rules -------------------------------------------------

func _check_clean_laps() -> bool:
	var cases: Array[Dictionary] = [
		{"course": "prelim", "score": 119},
		{"course": "final", "score": 123},
	]
	for c: Dictionary in cases:
		var course: String = str(c["course"])
		var expected: int = int(c["score"])
		var layout: Dictionary = MissionLayout.build(course, 0)
		var referee: MissionReferee = MissionReferee.new()
		referee.setup(layout)
		var path: Dictionary = _make_path(layout)
		var total: float = float(path["total"])
		var info: Dictionary = _drive(referee, layout, path, total, {
			"auto": true,
			"speed": 0.18,
			"stop_marshal": true,
			"marshal_hold": 0.65,
			"emit_speed": true,
			"speed_pass": true,
			"after_hold_event": "marshal_gone",
			"delta": 0.05,
		})
		var rep: Dictionary = referee.report()
		var missions: Dictionary = rep["missions"] as Dictionary
		var state_ok: bool = str(rep["state"]) == "finished"
		var score_ok: bool = int(rep["score"]) == expected
		var start_ok: bool = str(missions.get("start", "")) == "success"
		var tunnel_ok: bool = str(missions.get("tunnel", "")) == "success"
		var zones_ok: bool = str(missions.get("zone_a", "")) == "success"
		if course == "final":
			zones_ok = zones_ok and str(missions.get("zone_b", "")) == "success"
			zones_ok = zones_ok and str(missions.get("flag", "")) == "success"
			zones_ok = zones_ok and str(missions.get("marshal", "")) == "success"
			zones_ok = zones_ok and bool(info.get("speed_sent", false))
		if not _check(state_ok, "%s clean lap finishes (state %s)" % [course, str(rep["state"])]):
			return false
		if not _check(score_ok, "%s clean lap score = %d (got %d)" % [course, expected, int(rep["score"])]):
			return false
		if not _check(start_ok and tunnel_ok and zones_ok, "%s clean lap resolves all scored missions" % course):
			return false
		if not _check(str(missions.get("finish", "")) == "success" and str(missions.get("pit_sign", "")) == "success", "%s finish and pit sign success" % course):
			return false
		if not _check(int(rep["departures"]) == 0 and int(rep["lane_touches"]) == 0, "%s clean lap has no lane penalties" % course):
			return false
	return true


func _check_start_rules() -> bool:
	var layout: Dictionary = MissionLayout.build("prelim", 0)
	# false start
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	var sy: float = float(MissionLayout.START_POSE["yaw"])
	ref.step(0.05, sp, sy, 0.0)
	ref.on_event("light_block", {"count": 1})
	ref.step(0.05, sp + Vector3(-0.05, 0.0, 0.0), sy, 0.1)
	var rep: Dictionary = ref.report()
	var missions: Dictionary = rep["missions"] as Dictionary
	if not _check(int(rep["score"]) == 96 and str(missions.get("start", "")) == "fail", "false start costs 4 and fails start"):
		return false
	if not _check(str(rep["state"]) == "waiting" and is_zero_approx(float(rep["clock_s"])), "false start before GO keeps clock stopped"):
		return false
	ref.on_event("go", {})
	ref.step(0.05, sp + Vector3(-0.06, 0.0, 0.0), sy, 0.1)
	rep = ref.report()
	if not _check(int(rep["score"]) == 96 and str((rep["missions"] as Dictionary).get("start", "")) == "fail", "false start gets no start bonus after GO"):
		return false
	# late start
	ref = MissionReferee.new()
	ref.setup(layout)
	ref.step(0.05, sp, sy, 0.0)
	for i: int in range(4):
		ref.on_event("light_block", {"count": i + 1})
	ref.on_event("go", {})
	for i: int in range(55):
		ref.step(0.1, sp, sy, 0.0)
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	if not _check(str(missions.get("start", "")) == "fail" and int(rep["score"]) == 100, "late start after 5 s fails with no bonus or penalty"):
		return false
	ref.step(0.05, sp + Vector3(-0.03, 0.0, 0.0), sy, 0.1)
	rep = ref.report()
	if not _check(int(rep["score"]) == 100 and str((rep["missions"] as Dictionary).get("start", "")) == "fail", "moving after a late start gives no bonus"):
		return false
	# manual start
	ref = MissionReferee.new()
	ref.setup(layout)
	ref.step(0.05, sp, sy, 0.0)
	var waiting: Dictionary = ref.report()
	if not _check(str(waiting["state"]) == "waiting" and is_zero_approx(float(waiting["clock_s"])), "manual run waits for first movement"):
		return false
	ref.step(0.05, sp + Vector3(-0.03, 0.0, 0.0), sy, 0.1)
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	var clock1: float = float(rep["clock_s"])
	if not _check(str(rep["state"]) == "running" and str(missions.get("start", "")) == "none" and int(rep["score"]) == 100, "manual start is none with no false start penalty"):
		return false
	ref.step(0.1, sp + Vector3(-0.06, 0.0, 0.0), sy, 0.1)
	rep = ref.report()
	if not _check(str((rep["missions"] as Dictionary).get("start", "")) == "none" and float(rep["clock_s"]) > clock1, "manual start runs the clock on movement"):
		return false
	return true


# --- lane rules ----------------------------------------------------------------

func _start_manual(referee: MissionReferee) -> Dictionary:
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	var sy: float = float(MissionLayout.START_POSE["yaw"])
	referee.step(0.05, sp, sy, 0.0)
	var moved: Vector3 = sp + Vector3(-0.03, 0.0, 0.0)
	referee.step(0.05, moved, sy, 0.1)
	return {"position": moved, "yaw": sy}


func _start_auto(referee: MissionReferee) -> Dictionary:
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	var sy: float = float(MissionLayout.START_POSE["yaw"])
	referee.step(0.05, sp, sy, 0.0)
	referee.on_event("light_block", {"count": 1})
	referee.on_event("go", {})
	var moved: Vector3 = sp + Vector3(-0.03, 0.0, 0.0)
	referee.step(0.05, moved, sy, 0.1)
	return {"position": moved, "yaw": sy}


func _check_lane_rules() -> bool:
	var layout: Dictionary = MissionLayout.build("prelim", 0)
	# lane touch and seconds
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	_start_manual(ref)
	var x: float = 1.95
	for i: int in range(50):
		x -= 0.01
		ref.step(0.05, Vector3(x, 0.0, 2.85), PI * 0.5, 0.2)
	var rep: Dictionary = ref.report()
	var secs: float = float(rep["lane_touch_seconds"])
	var ok_touch: bool = int(rep["lane_touches"]) == 1 and secs >= 2.35 and secs <= 2.65 and int(rep["departures"]) == 0
	if not _check(ok_touch, "lane touch counted once over %.2f s" % secs):
		return false
	var expected_score: int = 100 - 1 - int(floor(secs + 0.0001))
	if not _check(int(rep["score"]) == expected_score, "lane touch costs 1 + 1 per full touch second (score %d, expected %d)" % [int(rep["score"]), expected_score]):
		return false
	if not _check(str(rep["state"]) == "running", "touching the line keeps the car running"):
		return false
	# departure
	ref = MissionReferee.new()
	ref.setup(layout)
	_start_manual(ref)
	ref.step(0.05, Vector3(1.5, 0.0, 2.2), PI * 0.5, 0.1)
	rep = ref.report()
	if not _check(int(rep["departures"]) == 1 and str(rep["state"]) == "stopped", "3+ wheels outside is a departure and stops the run"):
		return false
	if not _check(int(rep["score"]) == 89, "departure costs 10 plus the lane touch (score %d)" % int(rep["score"])):
		return false
	# three departures disqualify
	ref = MissionReferee.new()
	ref.setup(layout)
	var pose: Dictionary = _start_manual(ref)
	for k: int in range(3):
		ref.step(0.05, Vector3(1.5, 0.0, 2.2), PI * 0.5, 0.1)
		if k < 2:
			var restart: Dictionary = ref.restart_pose()
			var rp: Vector3 = restart["position"]
			var ry: float = float(restart["yaw"])
			ref.step(0.05, rp, ry, 0.0)
			var fwd: Vector2 = Vector2(-sin(ry), -cos(ry))
			var nxt: Vector3 = rp + Vector3(fwd.x * 0.03, 0.0, fwd.y * 0.03)
			ref.step(0.05, nxt, ry, 0.1)
			pose = {"position": nxt, "yaw": ry}
	rep = ref.report()
	if not _check(int(rep["departures"]) == 3 and str(rep["state"]) == "disqualified", "3 departures disqualify"):
		return false
	if not _check(int(rep["score"]) == 67, "3 departures score is base minus 3 x (10+1) (got %d)" % int(rep["score"])):
		return false
	return true


# --- collisions ----------------------------------------------------------------

func _check_collisions() -> bool:
	var cases: Array[Dictionary] = [
		{"name": "StartLight_80x160mm", "start": "manual", "mission": "start", "penalty": 0},
		{"name": "PitSign_320x130mm", "start": "manual", "mission": "pit_sign", "penalty": 3},
		{"name": "TunnelWall_01", "start": "manual", "mission": "tunnel", "penalty": 0},
		{"name": "Ramp_0", "start": "manual", "mission": "ramp", "penalty": 0},
		{"name": "Obstacle_A_00", "start": "manual", "mission": "zone_a", "penalty": 0},
		{"name": "Obstacle_B_02", "start": "manual", "mission": "zone_b", "penalty": 0},
		{"name": "YellowFlag", "start": "manual", "mission": "flag", "penalty": 0},
		{"name": "SpeedMeter", "start": "manual", "mission": "flag", "penalty": 0},
		{"name": "Marshal", "start": "manual", "mission": "marshal", "penalty": 4},
	]
	var layout: Dictionary = MissionLayout.build("final", 0)
	for c: Dictionary in cases:
		var ref: MissionReferee = MissionReferee.new()
		ref.setup(layout)
		var pose: Dictionary = {}
		if str(c["start"]) == "auto":
			pose = _start_auto(ref)
		else:
			pose = _start_manual(ref)
		var pos: Vector3 = pose["position"]
		var yaw: float = float(pose["yaw"])
		var name_s: String = str(c["name"])
		if name_s.begins_with("Obstacle"):
			var zc: Vector3 = MissionLayout.cell_center(Vector2i(8, 0))
			pos = Vector3(zc.x, 0.0, zc.z)
			yaw = 0.0
			ref.step(0.05, pos, yaw, 0.0)
		var before: Dictionary = ref.report()
		ref.on_collision(name_s)
		var rep: Dictionary = ref.report()
		var missions: Dictionary = rep["missions"] as Dictionary
		var mid: String = str(c["mission"])
		var penalty: int = int(c["penalty"])
		var expected_score: int = int(before["score"]) - penalty
		if not _check(str(rep["state"]) == "stopped", "collision with %s stops the run" % name_s):
			return false
		if not _check(str(missions.get(mid, "")) == "fail", "collision with %s fails mission %s" % [name_s, mid]):
			return false
		if not _check(int(rep["score"]) == expected_score, "collision with %s applies penalty %d (score %d)" % [name_s, penalty, int(rep["score"])]):
			return false
		var clock0: float = float(rep["clock_s"])
		for k: int in range(10):
			ref.step(0.1, pos + Vector3(-0.005 * k, 0.0, 0.0), yaw, 0.2)
		rep = ref.report()
		if not _check(is_equal_approx(float(rep["clock_s"]), clock0), "collision with %s pauses the clock until relocation" % name_s):
			return false
	return true


func _check_light_states() -> bool:
	var layout: Dictionary = MissionLayout.build("prelim", 0)
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	var sy: float = float(MissionLayout.START_POSE["yaw"])
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	ref.step(0.05, sp, sy, 0.0)
	ref.on_event("light_start", {})
	for k: int in range(1, 30):
		ref.step(0.05, sp + Vector3(-0.01 * k, 0.0, 0.0), sy, 0.2)
	var rep: Dictionary = ref.report()
	if not _check(str(rep["state"]) == "waiting" and str((rep["missions"] as Dictionary)["start"]) == "fail" and int(rep["score"]) == 96, "driving off before the first lamp is a false start"):
		return false
	ref = MissionReferee.new()
	ref.setup(layout)
	ref.step(0.05, sp, sy, 0.0)
	ref.on_event("light_start", {})
	ref.on_event("light_cancel", {})
	ref.step(0.05, sp, sy, 0.2)
	if not _check(str(ref.report()["state"]) == "waiting", "a commanded speed without movement starts nothing"):
		return false
	for k: int in range(1, 10):
		ref.step(0.05, sp + Vector3(-0.002 * k, 0.0, 0.0), sy, 0.04)
	if not _check(str(ref.report()["state"]) == "running", "a cancelled light still allows a manual start"):
		return false
	var route: Array[Vector2i] = []
	route.assign(layout["route"] as Array)
	for i: int in range(route.size()):
		var lane: Vector3 = MissionLayout._lane_pose(route, i)["position"]
		if MissionLayout.lane_value(lane.x, lane.z) != 255:
			return _check(false, "relocation point of cell %s is on the lane" % route[i])
	return _check(true, "every relocation point is on the lane")


# --- marshal -------------------------------------------------------------------

func _check_marshal() -> bool:
	var layout: Dictionary = MissionLayout.build("final", 0)
	var path: Dictionary = _make_path(layout)
	var target: float = _marshal_target_s(layout, path)
	if not _check(target > 0.5, "marshal cell lies on the route"):
		return false
	# success
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	var info: Dictionary = _drive(ref, layout, path, target, {
		"auto": true,
		"speed": 0.18,
		"stop_marshal": true,
		"marshal_hold": 0.65,
		"emit_speed": false,
		"after_hold_event": "",
		"delta": 0.05,
	})
	var rep: Dictionary = ref.report()
	var missions: Dictionary = rep["missions"] as Dictionary
	if not _check(str(missions.get("marshal", "")) == "success", "marshal stop in its cell succeeds"):
		return false
	if not _check(int(info["score_after_hold"]) == int(info["score_before_hold"]) + 4, "marshal stop awards +4 (before %d after %d)" % [int(info["score_before_hold"]), int(info["score_after_hold"])]):
		return false
	# too far away
	ref = MissionReferee.new()
	ref.setup(layout)
	var far_s: float = maxf(0.5, target - 0.8)
	info = _drive(ref, layout, path, far_s, {
		"auto": true,
		"speed": 0.18,
		"stop_marshal": true,
		"stop_s": far_s,
		"marshal_hold": 0.65,
		"emit_speed": false,
		"after_hold_event": "",
		"delta": 0.05,
	})
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	if not _check(str(missions.get("marshal", "")) == "pending", "stopping 0.8 m away does not count as marshal success"):
		return false
	var score_before_event: int = int(rep["score"])
	ref.on_event("marshal_gone", {})
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	if not _check(str(missions.get("marshal", "")) == "fail" and int(rep["score"]) == score_before_event, "marshal leaving after a distant stop fails with 0 points"):
		return false
	if not _check(str(rep["state"]) == "running", "marshal failure does not stop the clock"):
		return false
	# hit
	ref = MissionReferee.new()
	ref.setup(layout)
	_start_manual(ref)
	ref.on_collision("Marshal")
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	if not _check(str(missions.get("marshal", "")) == "fail" and int(rep["score"]) == 96, "hitting marshal costs 4 and fails"):
		return false
	if not _check(str(rep["state"]) == "stopped", "hitting marshal stops the run"):
		return false
	return true


# --- speed ---------------------------------------------------------------------

func _check_speed() -> bool:
	var layout: Dictionary = MissionLayout.build("final", 0)
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	_start_manual(ref)
	ref.on_event("speed", {"mps": 0.18, "passed": true})
	var rep: Dictionary = ref.report()
	var missions: Dictionary = rep["missions"] as Dictionary
	if not _check(str(missions.get("flag", "")) == "success" and int(rep["score"]) == 100, "speed pass succeeds with 0 points"):
		return false
	if not _check(is_equal_approx(float(rep["last_speed_mps"]), 0.18) and str(rep["state"]) == "running", "speed pass records speed and keeps running"):
		return false
	ref = MissionReferee.new()
	ref.setup(layout)
	_start_manual(ref)
	ref.on_event("speed", {"mps": 0.25, "passed": false})
	rep = ref.report()
	missions = rep["missions"] as Dictionary
	if not _check(str(missions.get("flag", "")) == "fail" and int(rep["score"]) == 100, "speed fail fails the mission with 0 points"):
		return false
	if not _check(is_equal_approx(float(rep["last_speed_mps"]), 0.25) and str(rep["state"]) == "running", "speed fail records speed and keeps running"):
		return false
	return true


# --- relocation and clock pause ------------------------------------------------

func _check_relocation_clock() -> bool:
	var layout: Dictionary = MissionLayout.build("prelim", 0)
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	var pose: Dictionary = _start_manual(ref)
	var pos: Vector3 = pose["position"]
	var yaw: float = float(pose["yaw"])
	var x: float = pos.x
	for i: int in range(20):
		x -= 0.009
		ref.step(0.05, Vector3(x, 0.0, 2.70), yaw, 0.18)
	var rep: Dictionary = ref.report()
	var clock_before: float = float(rep["clock_s"])
	if not _check(str(rep["state"]) == "running" and clock_before > 0.9, "running clock accumulates before relocation"):
		return false
	var off_pos: Vector3 = Vector3(1.5, 0.0, 2.2)
	ref.step(0.05, off_pos, yaw, 0.1)
	rep = ref.report()
	if not _check(int(rep["departures"]) == 1 and str(rep["state"]) == "stopped", "departure stops for relocation"):
		return false
	var c1: float = float(rep["clock_s"])
	for k: int in range(10):
		ref.step(0.1, off_pos + Vector3(-0.005 * k, 0.0, 0.0), yaw, 0.2)
	rep = ref.report()
	if not _check(is_equal_approx(float(rep["clock_s"]), c1), "clock is paused while stopped"):
		return false
	var restart: Dictionary = ref.restart_pose()
	var rp: Vector3 = restart["position"]
	var ry: float = float(restart["yaw"])
	var rcell: Vector2i = MissionLayout.cell_of(rp.x, rp.z)
	var centers_ok: bool = false
	var route: Array = layout.get("route", []) as Array
	for rv: Variant in route:
		if rv is Vector2i:
			var rcell_i: Vector2i = rv
			var rc: Vector3 = MissionLayout.cell_center(rcell_i)
			if absf(rc.x - rp.x) < 0.02 and absf(rc.z - rp.z) < 0.02:
				centers_ok = true
				break
	if not _check(centers_ok and MissionLayout.lane_value(rp.x, rp.z) == 255, "departure restart_pose is a route cell centre on the lane"):
		return false
	if not _check(MissionLayout.cell_of(rp.x, rp.z) == rcell, "restart cell lookup is consistent"):
		return false
	ref.step(0.5, rp, ry, 0.0)
	rep = ref.report()
	if not _check(str(rep["state"]) == "stopped" and is_equal_approx(float(rep["clock_s"]), c1), "clock stays paused at the restart pose until the car moves"):
		return false
	var fwd: Vector2 = Vector2(-sin(ry), -cos(ry))
	var moved: Vector3 = rp + Vector3(fwd.x * 0.03, 0.0, fwd.y * 0.03)
	ref.step(0.05, moved, ry, 0.15)
	rep = ref.report()
	if not _check(str(rep["state"]) == "running" and float(rep["clock_s"]) > c1, "clock resumes once the car moves after relocation"):
		return false
	var c2: float = float(rep["clock_s"])
	var moved2: Vector3 = rp + Vector3(fwd.x * 0.12, 0.0, fwd.y * 0.12)
	ref.step(0.5, moved2, ry, 0.15)
	rep = ref.report()
	if not _check(float(rep["clock_s"]) > c2 + 0.4, "clock continues running after relocation"):
		return false
	return true


# --- finish only after a full lap ----------------------------------------------

func _check_finish_only_after_lap() -> bool:
	var layout: Dictionary = MissionLayout.build("prelim", 0)
	var ref: MissionReferee = MissionReferee.new()
	ref.setup(layout)
	var sp: Vector3 = MissionLayout.START_POSE["position"]
	var sy: float = float(MissionLayout.START_POSE["yaw"])
	ref.step(0.05, sp, sy, 0.0)
	# move west across the start line (manual start, no false start)
	ref.step(0.05, Vector3(1.72, 0.0, 2.70), sy, 0.15)
	var rep: Dictionary = ref.report()
	if not _check(str(rep["state"]) == "running" and str((rep["missions"] as Dictionary).get("finish", "")) == "pending", "crossing the start line does not finish"):
		return false
	# reverse east across x=1.8, then west across it again without visiting the lap
	ref.step(0.05, Vector3(2.05, 0.0, 2.70), -sy, 0.15)
	ref.step(0.05, Vector3(1.72, 0.0, 2.70), sy, 0.15)
	rep = ref.report()
	if not _check(str(rep["state"]) == "running" and str((rep["missions"] as Dictionary).get("finish", "")) == "pending", "re-crossing the finish line early does not finish"):
		return false
	return true
