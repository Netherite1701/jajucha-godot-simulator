extends SceneTree
## Real-physics laps of the mission courses with a path-following test driver, then crashes, relocation and course switching.
## godot --headless --path . --script res://tests/mission_lap_test.gd [-- --only=final:0 | --only=crashes]

const SPEEDUP := 20
const TICK := 0.025
const FAST := 0.249
const SLOW := 0.198
const STEP := 0.02
const RADIUS := 0.45
const WHEELBASE := 0.144

var sim: Node
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, text: String) -> bool:
	print("%s: %s" % ["PASS" if ok else "FAIL", text])
	if not ok:
		failures += 1
	return ok


func run() -> void:
	sim = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(sim)
	await process_frame
	# Same 25 ms steps as in normal use, only more of them per second.
	Engine.time_scale = SPEEDUP
	Engine.physics_ticks_per_second = 40 * SPEEDUP
	Engine.max_physics_steps_per_frame = 100
	var laps: Array[String] = ["prelim:0", "prelim:1", "prelim:2", "prelim:7", "final:0", "final:1", "final:2", "final:7"]
	var only := ""
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--only="):
			only = argument.get_slice("=", 1)
	if only == "crashes":
		laps = []
	elif not only.is_empty():
		laps = [only]
	var practice := practice_state()
	for i in laps.size():
		print("step %d/%d lap %s" % [i + 1, laps.size() + 1, laps[i]])
		await lap(laps[i].get_slice(":", 0), int(laps[i].get_slice(":", 1)))
	if only.is_empty() or only == "crashes":
		print("step %d/%d crashes and switching" % [laps.size() + 1, laps.size() + 1])
		await crashes()
		await switching(practice)
	print("MISSION_LAP_TEST_OK" if failures == 0 else "MISSION_LAP_TEST_FAILED %d" % failures)
	quit(0 if failures == 0 else 1)


func lap(course: String, layout_seed: int) -> void:
	var name := "%s:%d" % [course, layout_seed]
	sim.set_course(course, layout_seed)
	await physics_frame
	var layout: Dictionary = sim.mission_layout
	var path := lap_path(layout)
	if not check(path.size() > 100, name + " has a drivable path around the cubes"):
		return
	sim.python_override = true
	sim.mission.start_light_sequence()
	var waited := 0.0
	while sim.mission.light_running and waited < 30.0:
		await physics_frame
		waited += TICK
	check(waited > 10.4 and waited < 13.7, "%s GO after %.1f s" % [name, waited])
	var result := await drive(path, layout, 200.0)
	var report: Dictionary = sim.referee.report()
	var full := 119 if course == "prelim" else 123
	var good := check(report["state"] == "finished", "%s finished (%s, %s)" % [name, report["state"], result])
	good = check(int(report["score"]) == full, "%s score %d of %d" % [name, report["score"], full]) and good
	good = check(int(report["departures"]) == 0 and int(report["lane_touches"]) == 0, "%s lane: %d touches, %d departures" % [name, report["lane_touches"], report["departures"]]) and good
	for id: String in report["missions"]:
		# The preliminary course has no zone B, flag or marshal.
		var expected := "none" if course == "prelim" and id in ["zone_b", "flag", "marshal"] else "success"
		if report["missions"][id] != expected:
			good = check(false, "%s mission %s is %s" % [name, id, report["missions"][id]])
	print("  clock %.1f s, last speed %.3f m/s, missions %s" % [report["clock_s"], report["last_speed_mps"], report["missions"]])
	if not good:
		print("  events: ", report["events"])


func drive(path: PackedVector2Array, layout: Dictionary, limit_s: float) -> String:
	var at := 0
	var time := 0.0
	var marshal: Dictionary = layout["marshal"]
	var meter: Dictionary = layout["meter"]
	var stop_at := INF
	if not marshal.is_empty():
		var c: Vector3 = marshal["position"]
		stop_at = nearest(path, Vector2(c.x, c.z), 0, path.size()) * STEP - 0.30 - WHEELBASE - 0.04
	var meter_at := INF
	if not meter.is_empty():
		meter_at = nearest(path, meter["sensors"][0], 0, path.size()) * STEP
	var gone := [false]
	var on_event := func(kind: String, _data: Dictionary) -> void:
		if kind == "marshal_gone":
			gone[0] = true
	sim.mission.event.connect(on_event)
	var steer := 0.0
	var outcome := "time limit"
	while time < limit_s:
		await physics_frame
		time += TICK
		sim.python_override = true
		if sim.emergency_stopped:
			outcome = "stopped: " + sim.stop_reason
			break
		if sim.referee.report()["state"] in ["finished", "disqualified"]:
			outcome = "done"
			break
		# Where the car will be when the command takes effect.
		var speed: float = sim.commanded_speed_mps
		var yaw: float = sim.vehicle.rotation.y
		var here := Vector2(sim.vehicle.global_position.x, sim.vehicle.global_position.z)
		for i in 6:
			yaw += speed / WHEELBASE * tan(deg_to_rad(sim.target_steering * 20.0)) * TICK
			here += Vector2(-sin(yaw), -cos(yaw)) * speed * TICK
		at = nearest(path, here, at, mini(at + 30, path.size()))
		var s := at * STEP
		var wanted := FAST
		if s > meter_at - 1.3 and s < meter_at + 0.5:
			wanted = SLOW
		if s > stop_at - 0.5 and not gone[0]:
			wanted = SLOW if s < stop_at else 0.0
		var aim := path[mini(at + 9, path.size() - 1)] - here
		var ahead := aim.dot(Vector2(-sin(yaw), -cos(yaw)))
		var left := aim.dot(Vector2(-cos(yaw), sin(yaw)))
		steer = clampf(rad_to_deg(atan(2.0 * left * WHEELBASE / maxf(ahead * ahead + left * left, 0.001))) / 20.0, -1.0, 1.0)
		sim.queue_drive_command(steer, wanted)
	sim.mission.event.disconnect(on_event)
	return "%s at %.1f m after %.0f s" % [outcome, at * STEP, time]


func nearest(path: PackedVector2Array, p: Vector2, from: int, to: int) -> int:
	var best := from
	for i in range(from, to):
		if path[i].distance_squared_to(p) < path[best].distance_squared_to(p):
			best = i
	return best


# ---- path: lane centre outside the obstacle zone, searched inside it ----

func lap_path(layout: Dictionary) -> PackedVector2Array:
	var raw := PackedVector2Array([Vector2(2.009, 2.70)])
	var before: Array[Vector2i] = [Vector2i(7, 5), Vector2i(6, 5), Vector2i(5, 5), Vector2i(4, 5), Vector2i(3, 5), Vector2i(3, 4), Vector2i(2, 4), Vector2i(2, 3), Vector2i(3, 3),
		Vector2i(3, 2), Vector2i(2, 2), Vector2i(1, 2), Vector2i(1, 3), Vector2i(1, 4), Vector2i(1, 5), Vector2i(0, 5), Vector2i(0, 4), Vector2i(0, 3), Vector2i(0, 2), Vector2i(0, 1),
		Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(5, 0), Vector2i(6, 0)]
	var after: Array[Vector2i] = [Vector2i(9, 1), Vector2i(9, 2), Vector2i(10, 2), Vector2i(10, 3), Vector2i(10, 4), Vector2i(10, 5), Vector2i(9, 5), Vector2i(8, 5), Vector2i(7, 5), Vector2i(6, 5), Vector2i(5, 5)]
	centre_line(before, raw)
	var zone := zone_path(layout, Vector2(0.9, -1.80), Vector2(4.05, -0.45))
	if zone.is_empty():
		return zone
	raw.append_array(zone)
	centre_line(after, raw)
	var path := PackedVector2Array([raw[0]])
	for p: Vector2 in raw:
		while path[-1].distance_to(p) >= STEP:
			path.append(path[-1].move_toward(p, STEP))
	return path


func centre_line(cells: Array[Vector2i], raw: PackedVector2Array) -> void:
	for i in range(1, cells.size() - 1):
		var c3 := MissionLayout.cell_center(cells[i])
		var c := Vector2(c3.x, c3.z)
		var a := Vector2(cells[i - 1] - cells[i]) * 0.45
		var b := Vector2(cells[i + 1] - cells[i]) * 0.45
		for k in 25:
			var t := k / 24.0
			if absf(a.dot(b)) > 0.01:
				raw.append(c + a.lerp(b, t))
			else:
				raw.append(c + a + b - b * cos(t * PI / 2) - a * sin(t * PI / 2))


## Hybrid A*: every step is an arc the car can steer, every pose keeps the wheels in the lane and the body off the cubes.
func zone_path(layout: Dictionary, from: Vector2, to: Vector2) -> PackedVector2Array:
	var cubes: Array[Vector2] = []
	for cube: Dictionary in layout["obstacles"]:
		cubes.append(Vector2(cube["position"].x, cube["position"].z))
	for margin: float in [0.05, 0.035, 0.02]:
		var states: Array[Vector3] = [Vector3(from.x, from.y, -PI / 2)]
		var parent: Array[int] = [-1]
		var cost: Array[float] = [0.0]
		var closed := {}
		var buckets := {}
		buckets[int(from.distance_to(to) * 50)] = [0]
		var level := 0
		while level < 600:
			if not buckets.has(level) or (buckets[level] as Array).is_empty():
				level += 1
				continue
			var id: int = (buckets[level] as Array).pop_back()
			var state := states[id]
			var key := Vector3i(roundi(state.x / 0.03), roundi(state.y / 0.03), roundi(wrapf(state.z, -PI, PI) / 0.13))
			if closed.has(key):
				continue
			closed[key] = true
			if absf(state.x - to.x) < 0.02 and absf(state.y - to.y) < 0.06 and absf(angle_difference(state.z, PI)) < 0.12:
				var out := PackedVector2Array()
				while id >= 0:
					out.append(Vector2(states[id].x, states[id].y))
					id = parent[id]
				out.reverse()
				return out
			for bend: float in [0.0, -0.5, 0.5, -1.0, 1.0]:
				var next := state
				for i in 3:
					next.z += bend * 0.02 / RADIUS
					next.x -= sin(next.z) * 0.02
					next.y -= cos(next.z) * 0.02
				if next.y > to.y + 0.06 or not is_free(next, cubes, margin):
					continue
				states.append(next)
				parent.append(id)
				cost.append(cost[id] + 0.06 + absf(bend) * 0.01)
				var rank := maxi(level, int((cost[-1] + Vector2(next.x, next.y).distance_to(to)) * 50))
				if not buckets.has(rank):
					buckets[rank] = []
				(buckets[rank] as Array).append(states.size() - 1)
	return PackedVector2Array()


func is_free(pose: Vector3, cubes: Array[Vector2], margin: float) -> bool:
	var ahead := Vector2(-sin(pose.z), -cos(pose.z))
	var side := Vector2(-ahead.y, ahead.x)
	var here := Vector2(pose.x, pose.y)
	for along: float in [0.0, WHEELBASE]:
		for across: float in [-1.0, 1.0]:
			var wheel := here + ahead * along + side * across * (0.089 + margin * 0.6)
			if MissionLayout.lane_value(wheel.x, wheel.y) != 255:
				return false
	for cube: Vector2 in cubes:
		var local := cube - here
		var x := absf(local.dot(ahead) - 0.063) - 0.126      # body from 63 mm behind the rear axle to the bumper
		var y := absf(local.dot(side)) - 0.089
		if Vector2(maxf(x, 0.0), maxf(y, 0.0)).length() < 0.106 + margin:
			return false
	return true


# ---- crashes, LiDAR, switching ----

func place(p: Vector2, direction: Vector2) -> void:
	sim.vehicle.global_position = Vector3(p.x, sim.track_surface_height(p.x, p.y), p.y)
	sim.vehicle.rotation = Vector3(0.0, atan2(-direction.x, -direction.y), 0.0)
	sim._sync_sensor_transforms()


func ram(p: Vector2, direction: Vector2, body: String, mission_id: String) -> void:
	sim.restart_run()
	place(p, direction)
	sim.python_override = true
	await physics_frame
	await physics_frame
	sim.cast_lidar_rays()
	var nearest_ahead := INF
	for i in sim.lidar_angles_deg.size():
		if absf(wrapf(sim.lidar_angles_deg[i], -180.0, 180.0)) < 8.0:
			nearest_ahead = minf(nearest_ahead, sim.lidar_ranges_mm[i])
	check(nearest_ahead < 900.0, "LiDAR sees the %s ahead (%.0f mm)" % [body, nearest_ahead])
	for i in 400:
		sim.queue_drive_command(0.0, SLOW)
		await physics_frame
		sim.python_override = true
		if sim.emergency_stopped:
			break
	var report: Dictionary = sim.referee.report()
	check(sim.emergency_stopped and body in sim.stop_reason, "the %s stops the car (%s)" % [body, sim.stop_reason.left(80)])
	check(report["state"] == "stopped" and (mission_id.is_empty() or report["missions"].get(mission_id, "") == "fail"), "%s crash is booked under %s (%s %s)" % [body, mission_id, report["state"], report["missions"]])
	sim.relocate_car()
	var clock: float = sim.referee.report()["clock_s"]
	for i in 20:
		await physics_frame
	check(is_equal_approx(clock, sim.referee.report()["clock_s"]), "clock waits after the %s relocation" % body)
	var start: Vector3 = sim.vehicle.global_position
	for i in 60:
		sim.python_override = true
		sim.queue_drive_command(0.0, SLOW)
		await physics_frame
	check(not sim.emergency_stopped and start.distance_to(sim.vehicle.global_position) > 0.15 and sim.referee.report()["clock_s"] > clock, "the car drives on after the %s relocation" % body)


func crashes() -> void:
	sim.set_course("final", 0)
	await physics_frame
	var layout: Dictionary = sim.mission_layout
	var cube: Vector3 = layout["obstacles"][0]["position"]
	await ram(Vector2(cube.x - 0.6, cube.z), Vector2.RIGHT, "Obstacle", "zone_a")
	await ram(Vector2(-1.0, 2.70), Vector2.LEFT, "TunnelWall", "tunnel")
	var sign_position: Vector3 = layout["pit_signs"][0]["position"]
	await ram(Vector2(sign_position.x, sign_position.z - 0.65), Vector2.DOWN, "PitSign", "")
	check(int(sim.referee.report()["score"]) <= 97, "a pit sign costs 3 points")
	var marshal: Dictionary = layout["marshal"]
	var m: Vector3 = marshal["position"]
	var d: Vector2 = marshal["direction"]
	await ram(Vector2(m.x, m.z) - d * 0.55, d, "Marshal", "marshal")


## Everything of the practice world that a course hides, to compare before and after.
func practice_state() -> Array:
	var out := []
	for top: Node in [sim.get_node("World/Obstacles"), sim.get_node("World/CompetitionTunnel")]:
		for node: Node in [top] + top.find_children("*", "", true, false):
			var row := [str(node.get_path())]
			if node is Node3D:
				row.append_array([node.visible, node.global_transform])
			if node is CollisionObject3D:
				row.append_array([node.collision_layer, node.collision_mask])
			if node is Area3D:
				row.append_array([node.monitoring, node.monitorable])
			out.append(row)
	return out


func switching(practice: Array) -> void:
	sim.select_track("type1")
	await physics_frame
	check(sim.course_name == "practice" and not sim.mission.visible, "TYPE-1 runs without missions")
	sim.set_course("prelim", 1)
	await physics_frame
	check(sim.track_name == "gym" and sim.mission.visible and sim.mission.get_child_count() > 0, "choosing a course returns to the gym")
	check(practice_state() != practice, "a course hides the practice props")
	sim.set_course("practice")
	for i in 3:
		await process_frame
	check(practice_state() == practice, "practice props are back exactly")
	check(sim.mission.get_child_count() == 0 and sim.track_surface_height(-4.05, 0.0) == 0.0, "nothing of the mission course is left")
	check(sim.vehicle.global_position.is_equal_approx(sim.course.to_global(sim.course.map_to_local(Vector3i(4, 0, 5)))) and is_equal_approx(sim.vehicle.rotation.y, -PI / 2), "practice starts where it always did")
