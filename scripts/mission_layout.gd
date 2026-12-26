class_name MissionLayout
extends RefCounted
## Mission course layouts for prelim/final on the gym track. Pure data + mask checks.

const COURSES := {
	"practice": {"label": "Practice"},
	"prelim": {"label": "Preliminary"},
	"final": {"label": "Final"},
}

const START_POSE := {
	"position": Vector3(1.8 + 0.189 + 0.02, 0.0, 2.70),
	"yaw": PI / 2.0,
}

const BOARD_X0 := -4.5
const BOARD_Z0 := -2.25
const TILE_SIZE := 0.9
const WHEELBASE_M := 0.144
const TURN_RADIUS_M := 0.45
const CAR_HALF_WIDTH := 0.0888
const OBSTACLE_HALF := 0.075
const OBSTACLE_HEIGHT := 0.075
const RAMP_BASE_HEIGHT := 0.003
const RAMP_HEIGHT := 0.10
const FLAG_OFFSET_M := 0.36
const SENSOR_SPACING_M := 0.30
const SPEED_LIMIT_MPS := 0.21
const LANE_MASK_PATH := "res://assets/missions/lane_mask.png"
const MASK_SCALE := 0.005

const START_LIGHT_POSITION := Vector3(1.33, 0.0, 3.03)
const START_LIGHT_YAW := PI / 2.0
const PIT_SIGN_POSITIONS: Array[Vector3] = [Vector3(2.23, 0.0, 3.13), Vector3(4.93, 0.0, 3.13)]
const PIT_SIGN_YAW := PI

const OBSTACLE_COLORS: Array[Color] = [
	Color(0.24, 0.48, 0.92),
	Color(0.95, 0.42, 0.64),
	Color(0.96, 0.55, 0.14),
	Color(0.28, 0.76, 0.42),
	Color(0.96, 0.84, 0.22),
]

# x,z centres of the 150 mm cubes; seeds 0..2 are the three fixed layouts per course.
const OBSTACLE_PRESETS := {
	"prelim": [
		[
			Vector2(1.70, -1.80), Vector2(2.55, -1.05), Vector2(3.20, -0.95), Vector2(3.90, -1.35),
		],
		[
			Vector2(2.49, -1.80), Vector2(3.90, -1.30), Vector2(1.75, -1.60), Vector2(2.85, -1.35),
		],
		[
			Vector2(2.27, -1.80), Vector2(2.85, -1.00), Vector2(3.35, -1.45), Vector2(2.05, -1.05), Vector2(4.10, -1.40),
		],
	],
	"final": [
		[
			Vector2(1.85, -1.80), Vector2(2.20, -0.95), Vector2(3.61, -1.80), Vector2(4.00, -1.15),
		],
		[
			Vector2(2.23, -1.80), Vector2(2.50, -1.30), Vector2(3.27, -1.80), Vector2(3.70, -1.50),
		],
		[
			Vector2(1.84, -1.80), Vector2(2.05, -1.10), Vector2(3.73, -1.80), Vector2(3.90, -1.30),
		],
	],
}

# Final flag+marshal preset site pairs (different sites), in driving order sites 1..5.
const FINAL_PRESET_SITES := [
	{"flag": 1, "marshal": 2, "delay_s": 3.5},
	{"flag": 3, "marshal": 4, "delay_s": 4.0},
	{"flag": 5, "marshal": 1, "delay_s": 4.5},
]

# Extra-mission candidate sites, cells in driving order.
const EXTRA_SITES := {
	1: [Vector2i(5, 5), Vector2i(4, 5)],
	2: [Vector2i(0, 4), Vector2i(0, 3), Vector2i(0, 2)],
	3: [Vector2i(2, 0), Vector2i(3, 0)],
	4: [Vector2i(10, 3), Vector2i(10, 4)],
	5: [Vector2i(9, 5), Vector2i(8, 5)],
}

const PRELIM_TUNNEL_CELLS: Array[Vector2i] = [Vector2i(1, 4), Vector2i(1, 5), Vector2i(0, 5)]
const FINAL_TUNNEL_CELLS: Array[Vector2i] = [
	Vector2i(3, 5), Vector2i(3, 4), Vector2i(2, 4), Vector2i(2, 3), Vector2i(3, 3), Vector2i(3, 2),
]
const PRELIM_RAMP_CELLS: Array[Vector2i] = [Vector2i(0, 3), Vector2i(0, 2), Vector2i(0, 1)]
const FINAL_RAMP_CELLS: Array[Vector2i] = [Vector2i(0, 1), Vector2i(0, 0), Vector2i(1, 0)]

# Zone mask search grid: 10 mm nodes over x 0.90..4.50, z -2.25..0.45 (2 mask px per node).
const GRID_NX := 361
const GRID_NZ := 271
const GRID_STEP := 0.01
const GRID_PX0 := 1080
const GRID_PY0 := 0
const GRID_X0 := 0.90
const GRID_Z0 := -2.25
const NEIGHBOR_DI: Array[int] = [1, -1, 0, 0]
const NEIGHBOR_DJ: Array[int] = [0, 0, 1, -1]

const DIST_X0 := 0.85
const DIST_X1 := 5.40
const DIST_Z0 := -2.25
const DIST_Z1 := 0.55

static var _mask_width := 0
static var _mask_height := 0
static var _mask_bytes: PackedByteArray = PackedByteArray()
static var _dist_w := 0
static var _dist_h := 0
static var _dist_px0 := 0
static var _dist_py0 := 0
static var _dist_roi: PackedInt32Array = PackedInt32Array()
static var _lane_ok_cache: Dictionary = {}


static func build(course: String, layout_seed: int) -> Dictionary:
	var c: String = course if COURSES.has(course) else "practice"
	var route: Array[Vector2i] = _build_route()
	if c == "practice":
		return {
			"course": c, "seed": layout_seed, "route": route,
			"start_light": {}, "pit_signs": [], "tunnel": [], "ramps": [],
			"obstacles": [], "flag": {}, "meter": {}, "marshal": {}, "sections": [],
		}
	var is_final: bool = c == "final"
	var flag_site: int = 0
	var marshal_site: int = 0
	var delay_s: float = 0.0
	var obstacles: Array = []
	var use_preset: bool = layout_seed >= 0 and layout_seed <= 2
	if use_preset:
		obstacles = _obstacles_from_preset(c, layout_seed)
		if is_final:
			var site_conf: Dictionary = FINAL_PRESET_SITES[layout_seed]
			flag_site = int(site_conf["flag"])
			marshal_site = int(site_conf["marshal"])
			delay_s = float(site_conf["delay_s"])
	else:
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = layout_seed
		if is_final:
			flag_site = rng.randi_range(1, 5)
			marshal_site = rng.randi_range(1, 4)
			if marshal_site >= flag_site:
				marshal_site += 1
			delay_s = rng.randf_range(3.0, 5.0)
		var accepted: bool = false
		for _attempt in 64:
			obstacles = _random_obstacles(c, rng)
			var probe: Dictionary = {"obstacles": obstacles}
			if passable(probe) and not drive_path(probe, [0.02]).is_empty():
				accepted = true
				break
		if not accepted:
			obstacles = _obstacles_from_preset(c, posmod(layout_seed, 3))
	if is_final:
		return _assemble_layout(c, layout_seed, route, obstacles, flag_site, marshal_site, delay_s)
	return _assemble_layout(c, layout_seed, route, obstacles, 0, 0, 0.0)


static func height_at(layout: Dictionary, x: float, z: float) -> float:
	var raw: Variant = layout.get("ramps", [])
	if not (raw is Array):
		return 0.0
	var ramps: Array = raw as Array
	var cell: Vector2i = cell_of(x, z)
	for item in ramps:
		if not (item is Dictionary):
			continue
		var ramp: Dictionary = item as Dictionary
		var rc: Vector2i = ramp["cell"]
		if rc != cell:
			continue
		var h0: float = float(ramp["h0"])
		var h1: float = float(ramp["h1"])
		var d: Vector2 = ramp["direction"]
		if d.length_squared() < 0.000001:
			return h0 + RAMP_BASE_HEIGHT
		var center: Vector3 = cell_center(cell)
		var along: float = ((x - center.x) * d.x + (z - center.z) * d.y) / TILE_SIZE
		var t: float = clampf(0.5 + along, 0.0, 1.0)
		return lerpf(h0, h1, t) + RAMP_BASE_HEIGHT
	return 0.0


static func passable(layout: Dictionary, clearance_m: float = 0.10) -> bool:
	var raw: Variant = layout.get("obstacles", [])
	if not (raw is Array):
		return false
	var obstacles: Array = raw as Array
	var radius: float = CAR_HALF_WIDTH + clearance_m
	var lane_ok: PackedByteArray = _lane_grid(radius)
	if lane_ok.size() == 0:
		return false
	var count: int = obstacles.size()
	var ox: PackedFloat32Array = PackedFloat32Array()
	var oz: PackedFloat32Array = PackedFloat32Array()
	var ocos: PackedFloat32Array = PackedFloat32Array()
	var osin: PackedFloat32Array = PackedFloat32Array()
	ox.resize(count)
	oz.resize(count)
	ocos.resize(count)
	osin.resize(count)
	for k in count:
		var entry: Dictionary = obstacles[k]
		var pos: Vector3 = entry["position"]
		var yaw: float = float(entry.get("yaw", 0.0))
		ox[k] = pos.x
		oz[k] = pos.z
		ocos[k] = cos(yaw)
		osin[k] = sin(yaw)
	var nx: int = GRID_NX
	var nz: int = GRID_NZ
	var start_i: int = 45
	var start_j: int = 45
	var start_idx: int = start_j * nx + start_i
	if lane_ok[start_idx] == 0:
		return false
	if _circle_hits_obstacles(GRID_X0 + float(start_i) * GRID_STEP, GRID_Z0 + float(start_j) * GRID_STEP, ox, oz, ocos, osin, radius):
		return false
	var total: int = nx * nz
	var visited: PackedByteArray = PackedByteArray()
	visited.resize(total)
	var queue: PackedInt32Array = PackedInt32Array()
	queue.resize(total)
	var head: int = 0
	var tail: int = 0
	visited[start_idx] = 1
	queue[tail] = start_idx
	tail += 1
	while head < tail:
		var idx: int = queue[head]
		head += 1
		var i: int = idx % nx
		var j: int = int(floor(float(idx) / float(nx)))
		if i >= 270 and i < 360 and j >= 180 and j < 270:
			return true
		for n in 4:
			var ni: int = i + NEIGHBOR_DI[n]
			var nj: int = j + NEIGHBOR_DJ[n]
			if ni < 0 or ni >= nx or nj < 0 or nj >= nz:
				continue
			var nidx: int = nj * nx + ni
			if visited[nidx] != 0 or lane_ok[nidx] == 0:
				continue
			var wx: float = GRID_X0 + float(ni) * GRID_STEP
			var wz: float = GRID_Z0 + float(nj) * GRID_STEP
			if _circle_hits_obstacles(wx, wz, ox, oz, ocos, osin, radius):
				continue
			visited[nidx] = 1
			queue[tail] = nidx
			tail += 1
	return false


## The way through the obstacle zone for a real car, or empty. Hybrid A*: every step is an arc the car can steer, every pose keeps the wheels in the lane and the body off the cubes.
static func drive_path(layout: Dictionary, margins: Array[float] = [0.05, 0.035, 0.02]) -> PackedVector2Array:
	var from := Vector2(0.9, -1.80)
	var to := Vector2(4.05, -0.45)
	var cubes: Array[Vector2] = []
	for cube: Dictionary in layout["obstacles"]:
		cubes.append(Vector2(cube["position"].x, cube["position"].z))
	for margin: float in margins:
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
					next.z += bend * 0.02 / TURN_RADIUS_M
					next.x -= sin(next.z) * 0.02
					next.y -= cos(next.z) * 0.02
				if next.y > to.y + 0.06 or not _pose_free(next, cubes, margin):
					continue
				states.append(next)
				parent.append(id)
				cost.append(cost[id] + 0.06 + absf(bend) * 0.01)
				var rank := maxi(level, int((cost[-1] + Vector2(next.x, next.y).distance_to(to)) * 50))
				if not buckets.has(rank):
					buckets[rank] = []
				(buckets[rank] as Array).append(states.size() - 1)
	return PackedVector2Array()


static func _pose_free(pose: Vector3, cubes: Array[Vector2], margin: float) -> bool:
	var ahead := Vector2(-sin(pose.z), -cos(pose.z))
	var side := Vector2(-ahead.y, ahead.x)
	var here := Vector2(pose.x, pose.y)
	for along: float in [0.0, WHEELBASE_M]:
		for across: float in [-1.0, 1.0]:
			var wheel := here + ahead * along + side * across * (0.089 + margin * 0.6)
			if lane_value(wheel.x, wheel.y) != 255:
				return false
	for cube: Vector2 in cubes:
		var local := cube - here
		var x := absf(local.dot(ahead) - 0.063) - 0.126      # body from 63 mm behind the rear axle to the bumper
		var y := absf(local.dot(side)) - 0.089
		if Vector2(maxf(x, 0.0), maxf(y, 0.0)).length() < 0.106 + margin:
			return false
	return true


static func cell_center(cell: Vector2i) -> Vector3:
	return Vector3(BOARD_X0 + (float(cell.x) + 0.5) * TILE_SIZE, 0.0, BOARD_Z0 + (float(cell.y) + 0.5) * TILE_SIZE)


static func cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori((x - BOARD_X0) / TILE_SIZE), floori((z - BOARD_Z0) / TILE_SIZE))


static func lane_value(x: float, z: float) -> int:
	_ensure_mask()
	if _mask_width == 0:
		return 0
	var px: int = floori((x - BOARD_X0) / MASK_SCALE)
	var py: int = floori((z - BOARD_Z0) / MASK_SCALE)
	if px < 0 or py < 0 or px >= _mask_width or py >= _mask_height:
		return 0
	return int(_mask_bytes[py * _mask_width + px])


static func _build_route() -> Array[Vector2i]:
	var route: Array[Vector2i] = [
		Vector2i(6, 5), Vector2i(5, 5), Vector2i(4, 5), Vector2i(3, 5),
		Vector2i(3, 4), Vector2i(2, 4), Vector2i(2, 3), Vector2i(3, 3), Vector2i(3, 2),
		Vector2i(2, 2), Vector2i(1, 2), Vector2i(1, 3), Vector2i(1, 4), Vector2i(1, 5),
		Vector2i(0, 5), Vector2i(0, 4), Vector2i(0, 3), Vector2i(0, 2), Vector2i(0, 1), Vector2i(0, 0),
		Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(5, 0),
		Vector2i(6, 0), Vector2i(7, 0), Vector2i(7, 1), Vector2i(8, 1), Vector2i(9, 1),
		Vector2i(9, 2), Vector2i(10, 2), Vector2i(10, 3), Vector2i(10, 4), Vector2i(10, 5),
		Vector2i(9, 5), Vector2i(8, 5), Vector2i(7, 5),
	]
	return route


static func _assemble_layout(course: String, layout_seed: int, route: Array[Vector2i], obstacles: Array, flag_site: int, marshal_site: int, delay_s: float) -> Dictionary:
	var flag: Dictionary = {}
	var meter: Dictionary = {}
	var marshal: Dictionary = {}
	var flag_cell: Vector2i = Vector2i(-1, -1)
	var meter_cell: Vector2i = Vector2i(-1, -1)
	var marshal_cell: Vector2i = Vector2i(-1, -1)
	if course == "final":
		var flag_cells: Array = EXTRA_SITES[flag_site]
		flag_cell = flag_cells[0]
		meter_cell = flag_cells[1]
		var flag_dir: Vector2 = _route_direction(route, flag_cell)
		var meter_dir: Vector2 = _route_direction(route, meter_cell)
		flag = {
			"site": flag_site,
			"cell": flag_cell,
			"position": _offset_position(flag_cell, flag_dir, FLAG_OFFSET_M),
			"yaw": _yaw_facing(flag_dir),
			"direction": flag_dir,
		}
		var mcenter: Vector3 = cell_center(meter_cell)
		var sensors: Array[Vector2] = [
			Vector2(mcenter.x, mcenter.z) - meter_dir * (SENSOR_SPACING_M * 0.5),
			Vector2(mcenter.x, mcenter.z) + meter_dir * (SENSOR_SPACING_M * 0.5),
		]
		meter = {
			"cell": meter_cell,
			"position": _offset_position(meter_cell, meter_dir, FLAG_OFFSET_M),
			"yaw": atan2(-meter_dir.y, meter_dir.x),
			"direction": meter_dir,
			"sensors": sensors,
			"limit_mps": SPEED_LIMIT_MPS,
		}
		var marshal_cells: Array = EXTRA_SITES[marshal_site]
		marshal_cell = marshal_cells[1]
		var marshal_dir: Vector2 = _route_direction(route, marshal_cell)
		marshal = {
			"site": marshal_site,
			"cell": marshal_cell,
			"position": cell_center(marshal_cell),
			"yaw": _yaw_facing(marshal_dir),
			"direction": marshal_dir,
			"exit": _left_of(marshal_dir),
			"delay_s": delay_s,
		}
	return {
		"course": course,
		"seed": layout_seed,
		"route": route,
		"start_light": {"position": START_LIGHT_POSITION, "yaw": START_LIGHT_YAW},
		"pit_signs": _pit_signs(),
		"tunnel": _tunnel_entries(course),
		"ramps": _ramp_entries(course),
		"obstacles": obstacles,
		"flag": flag,
		"meter": meter,
		"marshal": marshal,
		"sections": _build_sections(course, route, flag_cell, meter_cell, marshal_cell),
	}


static func _pit_signs() -> Array:
	var signs: Array = []
	for p in PIT_SIGN_POSITIONS:
		signs.append({"position": p, "yaw": PIT_SIGN_YAW})
	return signs


static func _tunnel_entries(course: String) -> Array:
	var entries: Array = []
	if course == "prelim":
		entries.append({"cell": Vector2i(1, 4), "kind": "straight", "axis": "z"})
		entries.append({"cell": Vector2i(1, 5), "kind": "curve", "corner": Vector2(-3.6, 2.25)})
		entries.append({"cell": Vector2i(0, 5), "kind": "curve", "corner": Vector2(-3.6, 2.25)})
	elif course == "final":
		entries.append({"cell": Vector2i(3, 5), "kind": "curve", "corner": Vector2(-0.9, 2.25)})
		entries.append({"cell": Vector2i(3, 4), "kind": "curve", "corner": Vector2(-1.8, 2.25)})
		entries.append({"cell": Vector2i(2, 4), "kind": "curve", "corner": Vector2(-1.8, 1.35)})
		entries.append({"cell": Vector2i(2, 3), "kind": "curve", "corner": Vector2(-1.8, 1.35)})
		entries.append({"cell": Vector2i(3, 3), "kind": "curve", "corner": Vector2(-1.8, 0.45)})
		entries.append({"cell": Vector2i(3, 2), "kind": "curve", "corner": Vector2(-1.8, 0.45)})
	return entries


static func _ramp_entries(course: String) -> Array:
	if course == "prelim":
		return [
			{"cell": Vector2i(0, 3), "direction": Vector2(0, -1), "h0": 0.0, "h1": RAMP_HEIGHT},
			{"cell": Vector2i(0, 2), "direction": Vector2.ZERO, "h0": RAMP_HEIGHT, "h1": RAMP_HEIGHT},
			{"cell": Vector2i(0, 1), "direction": Vector2(0, -1), "h0": RAMP_HEIGHT, "h1": 0.0},
		]
	if course == "final":
		return [
			{"cell": Vector2i(0, 1), "direction": Vector2(0, -1), "h0": 0.0, "h1": RAMP_HEIGHT},
			{"cell": Vector2i(0, 0), "direction": Vector2.ZERO, "h0": RAMP_HEIGHT, "h1": RAMP_HEIGHT},
			{"cell": Vector2i(1, 0), "direction": Vector2(1, 0), "h0": RAMP_HEIGHT, "h1": 0.0},
		]
	return []


static func _zone_cells(c0: int, c1: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for r in 2:
		for c in range(c0, c1 + 1):
			cells.append(Vector2i(c, r))
	return cells


static func _copy_cells(source: Array[Vector2i]) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for cell in source:
		cells.append(cell)
	return cells


static func _build_sections(course: String, route: Array[Vector2i], flag_cell: Vector2i, meter_cell: Vector2i, marshal_cell: Vector2i) -> Array:
	var defs: Array = []
	var start_cells: Array[Vector2i] = [Vector2i(6, 5)]
	var finish_cells: Array[Vector2i] = [Vector2i(7, 5)]
	defs.append({"id": "start", "cells": start_cells})
	if course == "prelim":
		defs.append({"id": "tunnel", "cells": _copy_cells(PRELIM_TUNNEL_CELLS)})
		defs.append({"id": "ramp", "cells": _copy_cells(PRELIM_RAMP_CELLS)})
		defs.append({"id": "zone_a", "cells": _zone_cells(6, 9)})
	else:
		defs.append({"id": "tunnel", "cells": _copy_cells(FINAL_TUNNEL_CELLS)})
		defs.append({"id": "ramp", "cells": _copy_cells(FINAL_RAMP_CELLS)})
		defs.append({"id": "zone_a", "cells": _zone_cells(6, 7)})
		defs.append({"id": "zone_b", "cells": _zone_cells(8, 9)})
		var flag_cells: Array[Vector2i] = [flag_cell, meter_cell]
		var marshal_cells: Array[Vector2i] = [marshal_cell]
		defs.append({"id": "flag", "cells": flag_cells})
		defs.append({"id": "marshal", "cells": marshal_cells})
	defs.append({"id": "finish", "cells": finish_cells})
	var ordered: Array = []
	for item in defs:
		var def: Dictionary = item as Dictionary
		var key: int = _section_order_key(route, def)
		var at: int = ordered.size()
		for i in ordered.size():
			var other: Dictionary = ordered[i] as Dictionary
			if key < _section_order_key(route, other):
				at = i
				break
		ordered.insert(at, def)
	var sections: Array = []
	for item in ordered:
		var def: Dictionary = item as Dictionary
		var raw_cells: Array = def["cells"] as Array
		var cells: Array[Vector2i] = []
		var last_idx: int = -1
		for item_cell in raw_cells:
			var cell: Vector2i = item_cell
			cells.append(cell)
			var idx: int = _route_index(route, cell)
			if idx > last_idx:
				last_idx = idx
		var next_idx: int = 0 if last_idx < 0 else (last_idx + 1) % route.size()
		var pose: Dictionary = _lane_pose(route, next_idx)
		sections.append({
			"id": def["id"],
			"cells": cells,
			"restart": {"position": pose["position"], "yaw": pose["yaw"]},
		})
	return sections


static func _section_order_key(route: Array[Vector2i], def: Dictionary) -> int:
	var raw_cells: Array = def["cells"] as Array
	var best: int = 999999
	for item in raw_cells:
		var cell: Vector2i = item
		var idx: int = _route_index(route, cell)
		if idx >= 0 and idx < best:
			best = idx
	return best


static func _route_index(route: Array[Vector2i], cell: Vector2i) -> int:
	for i in route.size():
		if route[i] == cell:
			return i
	return -1


static func _lane_pose(route: Array[Vector2i], idx: int) -> Dictionary:
	var n: int = route.size()
	var cell: Vector2i = route[idx]
	var prev: Vector2i = route[(idx - 1 + n) % n]
	var next: Vector2i = route[(idx + 1) % n]
	var center: Vector3 = cell_center(cell)
	var c2: Vector2 = Vector2(center.x, center.z)
	var ep: Vector2 = Vector2(float(prev.x - cell.x), float(prev.y - cell.y))
	var en: Vector2 = Vector2(float(next.x - cell.x), float(next.y - cell.y))
	var entry_mid: Vector2 = c2 + ep * 0.45
	var exit_mid: Vector2 = c2 + en * 0.45
	var pos: Vector2
	if ep == -en:
		pos = (entry_mid + exit_mid) * 0.5
	else:
		var corner_x: float = c2.x + (signf(ep.x) if absf(ep.x) > 0.5 else signf(en.x)) * 0.45
		var corner_z: float = c2.y + (signf(ep.y) if absf(ep.y) > 0.5 else signf(en.y)) * 0.45
		var corner: Vector2 = Vector2(corner_x, corner_z)
		var v: Vector2 = (entry_mid - corner) + (exit_mid - corner)
		pos = corner + v.normalized() * 0.45
	var direction: Vector2 = (exit_mid - entry_mid).normalized()
	return {
		"position": Vector3(pos.x, 0.0, pos.y),
		"yaw": _yaw_facing(direction),
		"direction": direction,
	}


static func _route_direction(route: Array[Vector2i], cell: Vector2i) -> Vector2:
	var idx: int = _route_index(route, cell)
	if idx < 0:
		return Vector2.RIGHT
	var pose: Dictionary = _lane_pose(route, idx)
	var d: Vector2 = pose["direction"]
	return d


static func _yaw_facing(d: Vector2) -> float:
	return atan2(-d.x, -d.y)


static func _left_of(d: Vector2) -> Vector2:
	return Vector2(d.y, -d.x)


static func _offset_position(cell: Vector2i, direction: Vector2, offset: float) -> Vector3:
	var center: Vector3 = cell_center(cell)
	var left: Vector2 = _left_of(direction)
	return Vector3(center.x + left.x * offset, 0.0, center.z + left.y * offset)


static func _make_obstacle(x: float, z: float, yaw: float, color_index: int, zone: String) -> Dictionary:
	var color: Color = OBSTACLE_COLORS[posmod(color_index, OBSTACLE_COLORS.size())]
	return {
		"position": Vector3(x, OBSTACLE_HEIGHT, z),
		"yaw": yaw,
		"color": color,
		"zone": zone,
	}


static func _obstacles_from_preset(course: String, preset_index: int) -> Array:
	var obstacles: Array = []
	var lists: Array = OBSTACLE_PRESETS.get(course, []) as Array
	if lists.is_empty():
		return obstacles
	var index: int = posmod(preset_index, lists.size())
	var points: Array = lists[index] as Array
	for i in points.size():
		var p: Vector2 = points[i]
		var zone: String = "A"
		if course == "final" and p.x >= 2.7:
			zone = "B"
		obstacles.append(_make_obstacle(p.x, p.y, 0.0, i, zone))
	return obstacles


static func _random_obstacles(course: String, rng: RandomNumberGenerator) -> Array:
	var obstacles: Array = []
	var colors: int = OBSTACLE_COLORS.size()
	if course == "prelim":
		var count: int = rng.randi_range(3, 5)
		var bx: float = rng.randf_range(1.55, 3.75)
		obstacles.append(_make_obstacle(bx, -1.80, rng.randf() * TAU, rng.randi_range(0, colors - 1), "A"))
		var tries: int = 0
		while obstacles.size() < count and tries < 400:
			tries += 1
			var x: float = rng.randf_range(1.40, 4.12)
			var z: float = rng.randf_range(-1.88, -0.78)
			if not _cube_spot_ok(x, z, obstacles):
				continue
			obstacles.append(_make_obstacle(x, z, rng.randf() * TAU, rng.randi_range(0, colors - 1), "A"))
	else:
		var count_a: int = rng.randi_range(2, 3)
		var count_b: int = rng.randi_range(2, 3)
		var ax: float = rng.randf_range(1.55, 2.50)
		obstacles.append(_make_obstacle(ax, -1.80, rng.randf() * TAU, rng.randi_range(0, colors - 1), "A"))
		var bx2: float = rng.randf_range(2.95, 3.80)
		obstacles.append(_make_obstacle(bx2, -1.80, rng.randf() * TAU, rng.randi_range(0, colors - 1), "B"))
		var tries_a: int = 0
		while _zone_count(obstacles, "A") < count_a and tries_a < 300:
			tries_a += 1
			var xa: float = rng.randf_range(1.40, 2.55)
			var za: float = rng.randf_range(-1.88, -0.80)
			if not _cube_spot_ok(xa, za, obstacles):
				continue
			obstacles.append(_make_obstacle(xa, za, rng.randf() * TAU, rng.randi_range(0, colors - 1), "A"))
		var tries_b: int = 0
		while _zone_count(obstacles, "B") < count_b and tries_b < 300:
			tries_b += 1
			var xb: float = rng.randf_range(2.85, 4.12)
			var zb: float = rng.randf_range(-1.88, -0.80)
			if not _cube_spot_ok(xb, zb, obstacles):
				continue
			obstacles.append(_make_obstacle(xb, zb, rng.randf() * TAU, rng.randi_range(0, colors - 1), "B"))
	return obstacles


static func _zone_count(obstacles: Array, zone: String) -> int:
	var count: int = 0
	for item in obstacles:
		var obstacle: Dictionary = item as Dictionary
		if String(obstacle.get("zone", "")) == zone:
			count += 1
	return count


static func _cube_spot_ok(x: float, z: float, obstacles: Array) -> bool:
	var safe_radius: float = OBSTACLE_HALF * sqrt(2.0) + 0.004
	if _lane_distance_m(x, z) < safe_radius:
		return false
	var rdx: float = x - 3.15
	var rdz: float = z + 0.9
	if rdx * rdx + rdz * rdz < 0.42 * 0.42:
		return false
	for item in obstacles:
		var obstacle: Dictionary = item as Dictionary
		var pos: Vector3 = obstacle["position"]
		var dx: float = x - pos.x
		var dz: float = z - pos.z
		if dx * dx + dz * dz < 0.28 * 0.28:
			return false
	return true


static func _ensure_mask() -> void:
	if _mask_width > 0:
		return
	var image: Image = null
	if ResourceLoader.exists(LANE_MASK_PATH):
		var texture: Texture2D = load(LANE_MASK_PATH) as Texture2D
		if texture != null:
			image = texture.get_image()
	if image == null:
		image = Image.load_from_file(ProjectSettings.globalize_path(LANE_MASK_PATH))
	if image == null:
		push_error("MissionLayout: cannot load " + LANE_MASK_PATH)
		return
	if image.is_compressed():
		image.decompress()
	image.convert(Image.FORMAT_L8)
	_mask_width = image.get_width()
	_mask_height = image.get_height()
	_mask_bytes = image.get_data()


static func _ensure_distance_field() -> void:
	if _dist_w > 0:
		return
	_ensure_mask()
	if _mask_width == 0:
		return
	var px0: int = clampi(floori((DIST_X0 - BOARD_X0) / MASK_SCALE), 0, _mask_width - 1)
	var py0: int = clampi(floori((DIST_Z0 - BOARD_Z0) / MASK_SCALE), 0, _mask_height - 1)
	var px1: int = clampi(floori((DIST_X1 - BOARD_X0) / MASK_SCALE), 0, _mask_width - 1)
	var py1: int = clampi(floori((DIST_Z1 - BOARD_Z0) / MASK_SCALE), 0, _mask_height - 1)
	var w: int = px1 - px0 + 1
	var h: int = py1 - py0 + 1
	_dist_px0 = px0
	_dist_py0 = py0
	_dist_w = w
	_dist_h = h
	var d: PackedInt32Array = PackedInt32Array()
	d.resize(w * h)
	var big: int = 100000
	for y in h:
		var py: int = py0 + y
		var src: int = py * _mask_width + px0
		var dst: int = y * w
		for x in w:
			d[dst + x] = big if int(_mask_bytes[src + x]) == 255 else 0
	for y in h:
		var row: int = y * w
		for x in w:
			var idx: int = row + x
			var v: int = d[idx]
			if v == 0:
				continue
			if x > 0:
				var a: int = d[idx - 1] + 10
				if a < v:
					v = a
			if y > 0:
				var up: int = idx - w
				var a2: int = d[up] + 10
				if a2 < v:
					v = a2
				if x > 0:
					var a3: int = d[up - 1] + 14
					if a3 < v:
						v = a3
				if x < w - 1:
					var a4: int = d[up + 1] + 14
					if a4 < v:
						v = a4
			d[idx] = v
	for y in range(h - 1, -1, -1):
		var row: int = y * w
		for x in range(w - 1, -1, -1):
			var idx: int = row + x
			var v: int = d[idx]
			if v == 0:
				continue
			if x < w - 1:
				var a: int = d[idx + 1] + 10
				if a < v:
					v = a
			if y < h - 1:
				var dn: int = idx + w
				var a2: int = d[dn] + 10
				if a2 < v:
					v = a2
				if x > 0:
					var a3: int = d[dn - 1] + 14
					if a3 < v:
						v = a3
				if x < w - 1:
					var a4: int = d[dn + 1] + 14
					if a4 < v:
						v = a4
			d[idx] = v
	_dist_roi = d


static func _lane_distance_m(x: float, z: float) -> float:
	_ensure_distance_field()
	if _dist_w <= 0:
		return 0.0
	var px: int = floori((x - BOARD_X0) / MASK_SCALE)
	var py: int = floori((z - BOARD_Z0) / MASK_SCALE)
	var rx: int = px - _dist_px0
	var ry: int = py - _dist_py0
	if rx < 0 or ry < 0 or rx >= _dist_w or ry >= _dist_h:
		return 0.0
	return float(_dist_roi[ry * _dist_w + rx]) * (MASK_SCALE / 10.0)


static func _lane_grid(radius: float) -> PackedByteArray:
	var key: int = roundi(radius * 10000.0)
	if _lane_ok_cache.has(key):
		var cached: PackedByteArray = _lane_ok_cache[key]
		return cached
	_ensure_distance_field()
	var nx: int = GRID_NX
	var nz: int = GRID_NZ
	var ok: PackedByteArray = PackedByteArray()
	ok.resize(nx * nz)
	if _dist_w > 0:
		for j in nz:
			var py: int = GRID_PY0 + j * 2
			var ry: int = py - _dist_py0
			var row: int = j * nx
			for i in nx:
				var px: int = GRID_PX0 + i * 2
				var rx: int = px - _dist_px0
				if rx < 0 or ry < 0 or rx >= _dist_w or ry >= _dist_h:
					ok[row + i] = 0
				else:
					var dist_m: float = float(_dist_roi[ry * _dist_w + rx]) * (MASK_SCALE / 10.0)
					ok[row + i] = 1 if dist_m >= radius else 0
	_lane_ok_cache[key] = ok
	return ok


static func _circle_hits_obstacles(x: float, z: float, ox: PackedFloat32Array, oz: PackedFloat32Array, ocos: PackedFloat32Array, osin: PackedFloat32Array, radius: float) -> bool:
	var r2: float = radius * radius
	for k in ox.size():
		var dx: float = x - ox[k]
		var dz: float = z - oz[k]
		var lx: float = dx * ocos[k] - dz * osin[k]
		var lz: float = dx * osin[k] + dz * ocos[k]
		var cx: float = clampf(lx, -OBSTACLE_HALF, OBSTACLE_HALF)
		var cz: float = clampf(lz, -OBSTACLE_HALF, OBSTACLE_HALF)
		var ddx: float = lx - cx
		var ddz: float = lz - cz
		if ddx * ddx + ddz * ddz <= r2:
			return true
	return false
