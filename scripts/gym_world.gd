extends RefCounted
## The gym the real runs were recorded in, rebuilt from their LiDAR logs and camera frames.
## Hall walls and the tunnel were placed by matching the logged trajectory to the course map.
## Colours are sampled from the photos; surfaces are unshaded (the light is "baked" into them).

const FLOOR_LAYER := 1 << 4 # visual layer 5: reflective floors, hidden from the mirror cameras
const CEILING_LAYER := 1 << 5 # visual layer 6: hidden from the overhead app views
const X_MIN := -14.5
const X_MAX := 15.1
const Z_MIN := -10.7
const Z_MAX := 8.5
const CEILING_M := 9.8
const ORANGE_TOP_M := 2.0
const BALCONY_BOTTOM_M := 5.4
const BALCONY_TOP_M := 6.7
const STAGE_HALF_W := 5.5
const STAGE_HEIGHT_M := 1.0
const STAGE_OPENING_M := 5.6
const STAGE_DEPTH_M := 4.0

const TUNNEL_CENTER := Vector2(-3.6, 2.25) # x, z of the bottom-left U-turn
const TUNNEL_RADIUS_M := 0.45
const TUNNEL_HALF_WIDTH_M := 0.21
const TUNNEL_HEIGHT_M := 0.30
const TUNNEL_PANEL_M := 0.005
const TUNNEL_ENTRY_LEG_M := 0.65
const TUNNEL_EXIT_LEG_M := 0.15
const TUNNEL_ARC_SEGMENTS := 9

const ORANGE := Color8(190, 92, 72)
const CREAM := Color8(210, 209, 209)
const CREAM_SIDE := Color8(196, 192, 190)
const WHITE := Color8(230, 234, 241)
const BEIGE := Color8(196, 176, 158)
const STAGE_WOOD := Color8(188, 156, 112)
const DARK := Color8(58, 58, 64)

static var _materials := {}


static func flat(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if not _materials.has(key):
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = color
		_materials[key] = material
	return _materials[key]


## Dims the whole hall; 1.0 is the light it was recorded in.
static func set_light(level: float) -> void:
	for key: String in _materials:
		var color := Color.html(key)
		_materials[key].albedo_color = Color(color.r * level, color.g * level, color.b * level, color.a)


## Box with a flat colour; solid boxes also stop LiDAR rays and the car (layer 4).
static func box(parent: Node3D, label: String, pos: Vector3, size: Vector3, color: Color, solid := false, yaw := 0.0) -> Node3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var visual := MeshInstance3D.new()
	visual.name = label
	visual.mesh = mesh
	visual.material_override = flat(color)
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not solid:
		visual.position = pos
		visual.rotation.y = yaw
		parent.add_child(visual)
		return visual
	var body := StaticBody3D.new()
	body.name = label
	body.position = pos
	body.rotation.y = yaw
	body.collision_layer = 4
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(visual)
	body.add_child(collision)
	parent.add_child(body)
	return body


static func build(world: Node3D) -> Node3D:
	var gym := Node3D.new()
	gym.name = "Gym"
	world.add_child(gym)
	_build_court_lines(gym)
	_build_walls(gym)
	_build_stage(gym)
	_build_balcony(gym)
	_build_ceiling(gym)
	_build_fixtures(gym)
	return gym


static func floor_texture() -> ImageTexture:
	# 4 x 4 m of pale maple strips, 100 mm wide, with staggered end joints.
	var image := Image.create(1024, 1024, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var strip := 1024 / 40
	for row in 40:
		var x := -rng.randi_range(0, 300)
		while x < 1024:
			var length := rng.randi_range(160, 420)
			var tone := rng.randf_range(-0.035, 0.035)
			var color := Color(0.665 + tone, 0.615 + tone, 0.565 + tone * 0.8)
			image.fill_rect(Rect2i(x, row * strip, length, strip + 2), color)
			image.fill_rect(Rect2i(x, row * strip, 2, strip), color.darkened(0.09))
			x += length
		image.fill_rect(Rect2i(0, row * strip, 1024, 1), Color(0.60, 0.55, 0.50))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


static func _line(parent: Node3D, from: Vector2, to: Vector2, width: float, color: Color) -> void:
	var delta := to - from
	var node := box(parent, "CourtLine", Vector3((from.x + to.x) * 0.5, -0.0029, (from.y + to.y) * 0.5),
			Vector3(delta.length() + width, 0.0004, width), color, false, -delta.angle())
	(node as MeshInstance3D).layers = FLOOR_LAYER


static func _arc(parent: Node3D, center: Vector2, radius: float, from_deg: float, to_deg: float, color: Color) -> void:
	var steps := int(absf(to_deg - from_deg) / 6.0) + 1
	for i in steps:
		var a := deg_to_rad(lerpf(from_deg, to_deg, float(i) / steps))
		var b := deg_to_rad(lerpf(from_deg, to_deg, float(i + 1) / steps))
		_line(parent, center + Vector2(cos(a), sin(a)) * radius, center + Vector2(cos(b), sin(b)) * radius, 0.05, color)


static func _build_court_lines(gym: Node3D) -> void:
	var cx := (X_MIN + X_MAX) * 0.5
	var cz := (Z_MIN + Z_MAX) * 0.5
	var blue := Color8(60, 90, 160)
	var green := Color8(70, 115, 90)
	var red := Color8(160, 80, 75)
	for side: float in [-1.0, 1.0]:
		_line(gym, Vector2(cx - 14.0, cz + side * 7.5), Vector2(cx + 14.0, cz + side * 7.5), 0.05, blue)
		_line(gym, Vector2(cx + side * 14.0, cz - 7.5), Vector2(cx + side * 14.0, cz + 7.5), 0.05, blue)
		_line(gym, Vector2(cx - 9.0, cz + side * 4.6), Vector2(cx + 9.0, cz + side * 4.6), 0.05, green)
		_line(gym, Vector2(cx + side * 9.0, cz - 8.5), Vector2(cx + side * 9.0, cz + 8.5), 0.05, green)
		_line(gym, Vector2(cx + side * 8.2, cz - 2.45), Vector2(cx + side * 14.0, cz - 2.45), 0.05, red)
		_line(gym, Vector2(cx + side * 8.2, cz + 2.45), Vector2(cx + side * 14.0, cz + 2.45), 0.05, red)
		_arc(gym, Vector2(cx + side * 12.8, cz), 6.6, 90.0 if side > 0 else -90.0, 270.0 if side > 0 else 90.0, blue)
	_line(gym, Vector2(cx, cz - 7.5), Vector2(cx, cz + 7.5), 0.05, blue)
	_arc(gym, Vector2(cx, cz), 1.8, 0.0, 360.0, blue)


static func _build_walls(gym: Node3D) -> void:
	var width := X_MAX - X_MIN
	var depth := Z_MAX - Z_MIN
	var cx := (X_MIN + X_MAX) * 0.5
	var cz := (Z_MIN + Z_MAX) * 0.5
	# [name, centre on the floor, length, yaw (local +z faces into the hall), upper colour]
	var sides := [
		["WallNorth", Vector3(cx, 0, Z_MIN), width, 0.0, CREAM],
		["WallWest", Vector3(X_MIN, 0, cz), depth, PI * 0.5, CREAM_SIDE],
		["WallEast", Vector3(X_MAX, 0, cz), depth, -PI * 0.5, CREAM_SIDE],
	]
	for side: Array in sides:
		var wall := Node3D.new()
		wall.name = side[0]
		wall.position = side[1]
		wall.rotation.y = side[3]
		gym.add_child(wall)
		var length: float = side[2]
		box(wall, "Orange", Vector3(0, ORANGE_TOP_M * 0.5, -0.1), Vector3(length, ORANGE_TOP_M, 0.2), ORANGE, true)
		box(wall, "Upper", Vector3(0, (ORANGE_TOP_M + CEILING_M) * 0.5, -0.1), Vector3(length, CEILING_M - ORANGE_TOP_M, 0.2), side[4])
		box(wall, "Skirting", Vector3(0, 0.05, 0.005), Vector3(length, 0.1, 0.01), Color8(120, 70, 55))
		box(wall, "Ledge", Vector3(0, ORANGE_TOP_M + 0.04, 0.02), Vector3(length, 0.08, 0.04), WHITE)
		var count := int(length / 3.6)
		for i in count + 1:
			var x := -length * 0.5 + 0.2 + i * (length - 0.4) / count
			# Pilasters show as regular steps in the LiDAR outline.
			box(wall, "PilasterBase_%d" % i, Vector3(x, ORANGE_TOP_M * 0.5, 0.06), Vector3(0.4, ORANGE_TOP_M, 0.12), ORANGE.darkened(0.08), true)
			box(wall, "Pilaster_%d" % i, Vector3(x, (ORANGE_TOP_M + BALCONY_BOTTOM_M) * 0.5, 0.06), Vector3(0.4, BALCONY_BOTTOM_M - ORANGE_TOP_M, 0.12), WHITE.darkened(0.06))


static func _door(gym: Node3D, pos: Vector3, width: float, color: Color) -> void:
	box(gym, "DoorFrame", pos + Vector3(0, 1.15, 0), Vector3(width + 0.16, 2.3, 0.04), WHITE.darkened(0.2))
	box(gym, "Door", pos + Vector3(0, 1.1, 0), Vector3(width, 2.2, 0.06), color, true)
	box(gym, "DoorSplit", pos + Vector3(0, 1.1, 0), Vector3(0.03, 2.2, 0.075), DARK)
	box(gym, "ExitSign", pos + Vector3(0, 2.55, 0), Vector3(0.4, 0.16, 0.08), Color8(90, 200, 120))


static func _build_stage(gym: Node3D) -> void:
	var cx := (X_MIN + X_MAX) * 0.5
	var z := Z_MAX
	# Side parts of the stage wall: beige, with the orange band.
	for side: float in [-1.0, 1.0]:
		var inner := cx + side * STAGE_HALF_W
		var outer := X_MAX if side > 0 else X_MIN
		var mid := (inner + outer) * 0.5
		var length := absf(outer - inner)
		box(gym, "StageSideOrange", Vector3(mid, ORANGE_TOP_M * 0.5, z + 0.1), Vector3(length, ORANGE_TOP_M, 0.2), ORANGE, true)
		box(gym, "StageSideUpper", Vector3(mid, (ORANGE_TOP_M + CEILING_M) * 0.5, z + 0.1), Vector3(length, CEILING_M - ORANGE_TOP_M, 0.2), BEIGE)
		box(gym, "StagePilaster", Vector3(inner + side * 0.6, CEILING_M * 0.5, z - 0.1), Vector3(1.2, CEILING_M, 0.2), BEIGE.lightened(0.05), false)
		box(gym, "StageCorner", Vector3(inner + side * 0.6, STAGE_HEIGHT_M, z - 0.15), Vector3(1.2, STAGE_HEIGHT_M * 2.0, 0.3), BEIGE, true)
		_door(gym, Vector3(inner + side * 2.2, 0, z - 0.02), 1.0, Color8(105, 108, 118))
		box(gym, "Vent", Vector3(inner + side * 2.0, 5.3, z - 0.03), Vector3(1.5, 2.0, 0.05), Color8(96, 96, 104))
		for i in 9:
			box(gym, "VentSlat", Vector3(inner + side * 2.0, 4.45 + i * 0.2, z - 0.06), Vector3(1.4, 0.05, 0.02), Color8(160, 160, 166))
		# Stage side walls.
		box(gym, "StageInnerSide", Vector3(inner + side * 0.05, STAGE_OPENING_M * 0.5, z + STAGE_DEPTH_M * 0.5), Vector3(0.1, STAGE_OPENING_M, STAGE_DEPTH_M), BEIGE.darkened(0.1))
		# Steps up to the platform.
		for i in 5:
			box(gym, "Step", Vector3(inner - side * 0.5, 0.1 * (i + 1), z - 0.75 + i * 0.16), Vector3(0.9, 0.2 * (i + 1), 0.16), STAGE_WOOD.darkened(0.15), true)
	box(gym, "StageFront", Vector3(cx, STAGE_HEIGHT_M * 0.5, z + 0.05), Vector3(STAGE_HALF_W * 2.0, STAGE_HEIGHT_M, 0.1), STAGE_WOOD, true)
	for i in 14:
		box(gym, "StageFrontSeam", Vector3(cx - STAGE_HALF_W + 0.4 + i * 0.78, STAGE_HEIGHT_M * 0.5, z - 0.005), Vector3(0.02, STAGE_HEIGHT_M, 0.012), STAGE_WOOD.darkened(0.3))
	box(gym, "StageFloor", Vector3(cx, STAGE_HEIGHT_M, z + STAGE_DEPTH_M * 0.5), Vector3(STAGE_HALF_W * 2.0, 0.04, STAGE_DEPTH_M), STAGE_WOOD.lightened(0.08))
	box(gym, "StageBack", Vector3(cx, STAGE_OPENING_M * 0.5, z + STAGE_DEPTH_M), Vector3(STAGE_HALF_W * 2.0, STAGE_OPENING_M, 0.1), BEIGE.darkened(0.05))
	box(gym, "StageHeader", Vector3(cx, (STAGE_OPENING_M + CEILING_M) * 0.5, z + 0.1), Vector3(STAGE_HALF_W * 2.0, CEILING_M - STAGE_OPENING_M, 0.2), BEIGE)
	box(gym, "StageCeiling", Vector3(cx, STAGE_OPENING_M + 0.02, z + STAGE_DEPTH_M * 0.5), Vector3(STAGE_HALF_W * 2.0, 0.04, STAGE_DEPTH_M), DARK.darkened(0.15))
	for i in 5:
		box(gym, "StageBeam", Vector3(cx - 4.4 + i * 2.2, STAGE_OPENING_M - 0.08, z + STAGE_DEPTH_M * 0.5), Vector3(0.12, 0.16, STAGE_DEPTH_M), Color8(44, 42, 44))
		box(gym, "StageTube", Vector3(cx - 3.6 + i * 1.8, STAGE_OPENING_M - 0.05, z + 1.4), Vector3(0.9, 0.03, 0.18), Color8(255, 255, 250))
	# A few crates and a table on the platform.
	for spec: Array in [[-3.5, 1.3, 1.0, 0.45], [-1.8, 2.0, 0.5, 0.7], [1.2, 1.2, 1.6, 0.35], [3.8, 2.4, 0.8, 0.9]]:
		box(gym, "StageClutter", Vector3(cx + spec[0], STAGE_HEIGHT_M + spec[3] * 0.5, z + spec[1]), Vector3(spec[2], spec[3], 0.5), Color8(70, 62, 66))


static func _build_balcony(gym: Node3D) -> void:
	for wall_name: String in ["WallNorth", "WallWest", "WallEast"]:
		var wall: Node3D = gym.get_node(wall_name)
		var length := (X_MAX - X_MIN) if wall_name == "WallNorth" else (Z_MAX - Z_MIN)
		var height := BALCONY_TOP_M - BALCONY_BOTTOM_M
		box(wall, "BalconySlab", Vector3(0, BALCONY_BOTTOM_M + height * 0.5, 0.45), Vector3(length, height, 0.9), WHITE)
		box(wall, "BalconyShadow", Vector3(0, BALCONY_BOTTOM_M - 0.06, 0.45), Vector3(length, 0.12, 0.9), Color8(150, 144, 140))
		for level: float in [0.45, 0.75, 1.1]:
			box(wall, "Rail", Vector3(0, BALCONY_TOP_M + level, 0.86), Vector3(length, 0.055, 0.04), Color8(120, 120, 126))
		var posts := int(length / 0.9)
		for i in posts + 1:
			box(wall, "RailPost", Vector3(-length * 0.5 + i * length / posts, BALCONY_TOP_M + 0.55, 0.86), Vector3(0.04, 1.1, 0.04), Color8(128, 128, 134))
		var windows := int(length / 3.6)
		for i in windows:
			var x := -length * 0.5 + (i + 0.5) * length / windows
			box(wall, "UpperWindow", Vector3(x, 8.25, 0.0), Vector3(2.6, 1.7, 0.04), Color8(150, 146, 142))
			for slat in 8:
				box(wall, "UpperLouvre", Vector3(x, 7.5 + slat * 0.21, 0.03), Vector3(2.6, 0.06, 0.02), Color8(104, 102, 106))
			box(wall, "UpperMullion", Vector3(x, 8.25, 0.04), Vector3(0.08, 1.7, 0.02), WHITE)
		if wall_name != "WallNorth":
			for i in 8:
				box(wall, "SmallWindow", Vector3(-5.6 + i * 1.6 + (0.8 if i > 3 else 0.0), 4.85, 0.01), Vector3(0.45, 0.45, 0.03), Color8(74, 74, 80))


static func _build_ceiling(gym: Node3D) -> void:
	var cx := (X_MIN + X_MAX) * 0.5
	var cz := (Z_MIN + Z_MAX) * 0.5
	(box(gym, "Ceiling", Vector3(cx, CEILING_M + 0.05, cz), Vector3(X_MAX - X_MIN, 0.1, Z_MAX - Z_MIN), Color8(172, 170, 172)) as MeshInstance3D).layers = CEILING_LAYER
	for i in 7:
		(box(gym, "CeilingBeam", Vector3(X_MIN + 2.0 + i * 4.3, CEILING_M - 0.15, cz), Vector3(0.25, 0.3, Z_MAX - Z_MIN), Color8(140, 136, 136)) as MeshInstance3D).layers = CEILING_LAYER
	var lamp_mesh := CylinderMesh.new()
	lamp_mesh.top_radius = 0.24
	lamp_mesh.bottom_radius = 0.24
	lamp_mesh.height = 0.06
	lamp_mesh.radial_segments = 16
	for ix in 8:
		for iz in 5:
			var lamp := MeshInstance3D.new()
			lamp.name = "Lamp_%d_%d" % [ix, iz]
			lamp.mesh = lamp_mesh
			lamp.position = Vector3(X_MIN + 2.2 + ix * 3.6, CEILING_M - 0.04, Z_MIN + 2.2 + iz * 3.7)
			lamp.material_override = flat(Color.WHITE)
			lamp.layers = CEILING_LAYER
			gym.add_child(lamp)


static func _hoop(gym: Node3D, x: float, z: float, facing: float, truss: bool) -> void:
	var bx := x + facing * (1.2 if truss else 0.35)
	box(gym, "Backboard", Vector3(bx, 3.5, z), Vector3(0.05, 1.05, 1.8), Color8(216, 224, 232))
	for edge: Array in [[3.0, 0.0, 0.05, 1.8], [4.0, 0.0, 0.05, 1.8], [3.5, -0.88, 1.05, 0.05], [3.5, 0.88, 1.05, 0.05], [3.45, 0.0, 0.05, 0.6]]:
		box(gym, "BoardEdge", Vector3(bx + facing * 0.035, edge[0], z + edge[1]), Vector3(0.02, edge[2], edge[3]), Color8(80, 90, 130))
	box(gym, "Rim", Vector3(bx + facing * 0.25, 3.05, z), Vector3(0.45, 0.03, 0.45), Color8(210, 100, 60))
	box(gym, "Net", Vector3(bx + facing * 0.25, 2.88, z), Vector3(0.3, 0.28, 0.3), Color8(205, 205, 205))
	if not truss:
		box(gym, "HoopArm", Vector3(x + facing * 0.18, 3.6, z), Vector3(0.36, 0.08, 0.08), DARK)
		return
	for dz: float in [-0.3, 0.3]:
		box(gym, "Truss", Vector3(bx - facing * 0.15, (3.8 + CEILING_M) * 0.5, z + dz), Vector3(0.07, CEILING_M - 3.8, 0.07), Color8(226, 226, 230))
	for i in 18:
		var y := 4.1 + i * 0.4
		box(gym, "TrussRung", Vector3(bx - facing * 0.15, y, z), Vector3(0.05, 0.05, 0.6), Color8(214, 214, 220))
		var brace := box(gym, "TrussBrace", Vector3(bx - facing * 0.15, y + 0.2, z), Vector3(0.03, 0.03, 0.72), Color8(200, 200, 208)) as MeshInstance3D
		brace.rotation.x = 0.6 if i % 2 == 0 else -0.6


static func _build_fixtures(gym: Node3D) -> void:
	var cz := (Z_MIN + Z_MAX) * 0.5
	_hoop(gym, X_MIN, cz, 1.0, true)
	_hoop(gym, X_MIN, cz + 4.6, 1.0, false)
	_hoop(gym, X_MIN, cz - 4.6, 1.0, false)
	_hoop(gym, X_MAX, cz, -1.0, true)
	# Two grey curtains on the east wall, in vertical folds.
	for span: Array in [[-9.2, -4.6], [1.8, 6.6]]:
		var z: float = span[0]
		var i := 0
		while z < span[1]:
			var tone := Color8(106, 108, 120) if i % 2 == 0 else Color8(86, 88, 100)
			box(gym, "Curtain", Vector3(X_MAX - 0.16 - (0.03 if i % 2 == 0 else 0.0), 2.65, z), Vector3(0.04, 3.3, 0.23), tone)
			z += 0.23
			i += 1
		box(gym, "CurtainRail", Vector3(X_MAX - 0.18, 4.34, (span[0] + span[1]) * 0.5), Vector3(0.08, 0.08, span[1] - span[0] + 0.3), DARK)
	# Banner hung in front of the north balcony: pale sky blue with rows of dark lettering blocks.
	var banner_z := Z_MIN + 0.93
	box(gym, "Banner", Vector3(-7.2, 5.15, banner_z), Vector3(12.6, 2.3, 0.02), Color8(198, 230, 242))
	box(gym, "BannerSweep", Vector3(-7.2, 4.22, banner_z + 0.012), Vector3(12.6, 0.45, 0.005), Color8(132, 198, 228))
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for row: Array in [[5.85, 0.4, -12.0, -2.6], [5.25, 0.3, -12.8, -1.8], [4.75, 0.18, -10.6, -4.0]]:
		var x: float = row[2]
		while x < row[3]:
			var w := rng.randf_range(0.14, 0.3)
			box(gym, "BannerGlyph", Vector3(x, row[0], banner_z + 0.014), Vector3(w * 0.8, row[1] * rng.randf_range(0.6, 0.9), 0.004), Color8(72, 96, 146))
			x += w + rng.randf_range(0.03, 0.12)
	# A second, white board to its right.
	box(gym, "Signboard", Vector3(0.6, 5.5, banner_z), Vector3(2.2, 1.0, 0.02), Color8(236, 238, 240))
	for i in 3:
		box(gym, "SignboardMark", Vector3(-0.1 + i * 0.7, 5.45, banner_z + 0.014), Vector3(0.5, 0.45, 0.004), Color8(90, 120, 190))
	for x: float in [-9.0, 2.0, 10.0]:
		_door(gym, Vector3(x, 0, Z_MIN + 0.03), 2.0, Color8(122, 124, 128))
	# Blue crash mats leaning on the walls; these are in the LiDAR scan plane.
	for spec: Array in [[-13.0, Z_MIN + 0.3, 2.4, 0.0], [-10.9, Z_MIN + 0.3, 1.2, 0.0], [-6.4, Z_MIN + 0.3, 1.1, 0.0], [-2.6, Z_MIN + 0.3, 1.1, 0.0], [6.2, Z_MIN + 0.3, 2.0, 0.0], [X_MIN + 0.3, -8.4, 2.2, PI * 0.5]]:
		box(gym, "Mat", Vector3(spec[0], 0.6, spec[1]), Vector3(spec[2], 1.2, 0.25), Color8(62, 62, 104), true, spec[3])
	# A blue-topped post stand straight ahead of the start straight.
	box(gym, "StandPole", Vector3(-6.0, 0.8, 2.8), Vector3(0.09, 1.6, 0.09), Color8(150, 152, 158), true)
	box(gym, "StandFoot", Vector3(-6.0, 0.04, 2.8), Vector3(0.45, 0.08, 0.4), Color8(150, 152, 158), true)
	box(gym, "StandTop", Vector3(-6.0, 1.68, 2.8), Vector3(0.4, 0.18, 0.6), Color8(70, 130, 170))


# --- Tunnel ------------------------------------------------------------------

## Points along the lane centre of the tunnel, entry mouth first: [position, outward normal].
static func _tunnel_path(offset: float, segments: int, entry_leg: float, exit_leg: float) -> Array[Vector2]:
	var r := TUNNEL_RADIUS_M + offset
	var points: Array[Vector2] = [TUNNEL_CENTER + Vector2(r, -entry_leg)]
	for i in segments + 1:
		var a := PI * float(i) / segments
		points.append(TUNNEL_CENTER + Vector2(cos(a), sin(a)) * r)
	points.append(TUNNEL_CENTER + Vector2(-r, -exit_leg))
	return points


## Upright panel between two floor points. The face toward the lane and the outer face differ.
static func _panel(tunnel: Node3D, label: String, a: Vector2, b: Vector2, inner: Color, outer: Color, lane_side: float) -> void:
	var delta := b - a
	var mid := (a + b) * 0.5
	var yaw := -delta.angle()
	box(tunnel, label, Vector3(mid.x, TUNNEL_HEIGHT_M * 0.5, mid.y), Vector3(delta.length() + 0.004, TUNNEL_HEIGHT_M, TUNNEL_PANEL_M), outer, true, yaw)
	var normal := Vector2(-delta.y, delta.x).normalized() * lane_side
	var face := mid + normal * (TUNNEL_PANEL_M * 0.5 + 0.0008)
	box(tunnel, label + "_Face", Vector3(face.x, TUNNEL_HEIGHT_M * 0.5, face.y), Vector3(delta.length(), TUNNEL_HEIGHT_M, 0.0012), inner, false, yaw)


static func _glow(tunnel: Node3D, a: Vector2, b: Vector2, y: float, height: float, lane_side: float, color: Color) -> void:
	var delta := b - a
	var normal := Vector2(-delta.y, delta.x).normalized() * lane_side
	var mid := (a + b) * 0.5 + normal * (TUNNEL_PANEL_M * 0.5 + 0.0018)
	box(tunnel, "LightLeak", Vector3(mid.x, y, mid.y), Vector3(delta.length(), height, 0.001), color, false, -delta.angle())


static func _quad(tool: SurfaceTool, a: Vector2, b: Vector2, c: Vector2, d: Vector2, y: float) -> void:
	for p: Vector2 in [a, b, c, a, c, d]:
		tool.add_vertex(Vector3(p.x, y, p.y))


static func build_tunnel(world: Node3D) -> Node3D:
	var tunnel := Node3D.new()
	tunnel.name = "CompetitionTunnel"
	world.add_child(tunnel)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for wall: float in [-1.0, 1.0]: # inner wall, outer wall
		var path := _tunnel_path(wall * TUNNEL_HALF_WIDTH_M, TUNNEL_ARC_SEGMENTS, TUNNEL_ENTRY_LEG_M, TUNNEL_EXIT_LEG_M)
		# The lane lies on this side of the panel's a->b direction.
		var lane_side := wall
		var fold := 0
		for i in path.size() - 1:
			var pieces := maxi(1, roundi(path[i].distance_to(path[i + 1]) / 0.11))
			for j in pieces:
				var a := path[i].lerp(path[i + 1], float(j) / pieces)
				var b := path[i].lerp(path[i + 1], float(j + 1) / pieces)
				# Alternate the facet tone, like the creased boards in the frames.
				var from_mouth := minf(a.distance_to(path[0]), a.distance_to(path[path.size() - 1]))
				var tone := 24 + (4 if fold % 2 == 0 else 0) + rng.randi_range(-1, 2) + int(34.0 * exp(-from_mouth / 0.25))
				_panel(tunnel, "Wall_%s_%02d" % ["Outer" if wall > 0 else "Inner", fold], a, b,
						Color8(tone + 2, tone + 1, tone), Color8(68, 72, 82), lane_side)
				fold += 1
				# Daylight under and over the boards.
				if wall > 0.0:
					_glow(tunnel, a, b, TUNNEL_HEIGHT_M - 0.006, 0.011, lane_side, Color8(214, 190, 164) if fold % 7 != 3 else Color8(84, 70, 62))
					if fold % 5 < 3:
						_glow(tunnel, a, b, 0.0028, 0.0028, lane_side, Color8(196, 170, 140))
		# Flared boards at both mouths.
		var spread := 0.36 if wall > 0.0 else 0.24
		_panel(tunnel, "EntryFlare_%d" % int(wall), path[0] + Vector2(wall * spread, -0.03), path[0], Color8(70, 76, 88), Color8(78, 84, 96), -wall)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var inner := _tunnel_path(-TUNNEL_HALF_WIDTH_M, TUNNEL_ARC_SEGMENTS, TUNNEL_ENTRY_LEG_M, TUNNEL_EXIT_LEG_M)
	var outer := _tunnel_path(TUNNEL_HALF_WIDTH_M, TUNNEL_ARC_SEGMENTS, TUNNEL_ENTRY_LEG_M, TUNNEL_EXIT_LEG_M)
	for i in inner.size() - 1:
		_quad(tool, inner[i], outer[i], outer[i + 1], inner[i + 1], 0.0)
	var roof_mesh := tool.commit()
	var roof_material := StandardMaterial3D.new()
	roof_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	roof_material.albedo_color = Color8(17, 16, 17)
	roof_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var roof := MeshInstance3D.new()
	roof.name = "Roof"
	roof.mesh = roof_mesh
	roof.material_override = roof_material
	roof.position.y = TUNNEL_HEIGHT_M + 0.003
	tunnel.add_child(roof)
	# The floor inside shows no lane lines.
	var liner_material := ShaderMaterial.new()
	liner_material.shader = load("res://assets/shaders/reflective_floor.gdshader") as Shader
	liner_material.set_shader_parameter("tint", Color8(15, 16, 20))
	liner_material.set_shader_parameter("reflect_near", 0.02)
	liner_material.set_shader_parameter("reflect_graze", 0.14)
	var liner := MeshInstance3D.new()
	liner.name = "BlackLiner"
	liner.mesh = roof_mesh
	liner.material_override = liner_material
	liner.position.y = 0.0008
	liner.layers = FLOOR_LAYER
	tunnel.add_child(liner)
	return tunnel


## True inside the tunnel's footprint (used by the camera's exposure model and tests).
static func in_tunnel(position: Vector3) -> bool:
	var p := Vector2(position.x, position.z) - TUNNEL_CENTER
	if p.y >= 0.0:
		return absf(p.length() - TUNNEL_RADIUS_M) < TUNNEL_HALF_WIDTH_M
	var leg := TUNNEL_ENTRY_LEG_M if p.x > 0.0 else TUNNEL_EXIT_LEG_M
	return absf(absf(p.x) - TUNNEL_RADIUS_M) < TUNNEL_HALF_WIDTH_M and p.y > -leg
