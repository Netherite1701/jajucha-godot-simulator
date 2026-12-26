class_name MissionCourse
extends Node3D
## Visuals, collision and moving parts for the 2026 prelim/final mission courses.
## Everything here is driven by simulation time through step(delta); no timers or _process.

signal event(kind: String, data: Dictionary)

const FRONT_BUMPER_M := 0.189
const TUNNEL_WALL_HEIGHT_M := 0.22
const TUNNEL_PANEL_THICKNESS_M := 0.005
const TUNNEL_HALF_WIDTH_M := 0.195
const TUNNEL_ROOF_OVERLAP_M := 0.004
const TUNNEL_ROOF_Y := 0.2185
const TUNNEL_FLOOR_Y := 0.0005
const CURVE_OUTER_RADIUS_M := 0.666
const CURVE_INNER_RADIUS_M := 0.251
const CURVE_CHORDS := 4
const TUNNEL_INSIDE := Color("0b0b0d")
const TUNNEL_OUTSIDE := Color("777a80")
const STYROFOAM_WHITE := Color("ece8dc")
const SPEED_TIMEOUT_S := 5.0
const SPEED_LATERAL_M := 0.32
const MARSHAL_ARRIVE_M := 0.40        # bumper this near: the front axle is in the marshal's panel
const MARSHAL_WAIT_M := 1.35          # a car that stops this near also starts the clock
const MARSHAL_WAIT_S := 0.5
const MARSHAL_SLIDE_M := 0.75
const MARSHAL_SLIDE_S := 1.0
const TONE_RATE := 22050
const TONE_FREQ := 1800.0

var light_running: bool = false
var light_count: int = 0

var _layout: Dictionary = {}
var _vehicle: CharacterBody3D
var _time: float = 0.0
var _light_level: float = 1.0
var _tint_entries: Array[Dictionary] = []
var _shader_materials: Array[ShaderMaterial] = []
var _flat_materials: Dictionary = {}

var _matrix_material: ShaderMaterial
var _buzzer: AudioStreamPlayer
var _short_beep: AudioStreamWAV
var _long_beep: AudioStreamWAV
var _light_elapsed: float = 0.0
var _light_go_at: float = -1.0
var _light_rng := RandomNumberGenerator.new()

var _marshal_body: AnimatableBody3D
var _marshal_shape: CollisionShape3D
var _marshal_home: Vector3 = Vector3.ZERO
var _marshal_yaw: float = 0.0
var _marshal_direction: Vector2 = Vector2.RIGHT
var _marshal_exit: Vector2 = Vector2.RIGHT
var _marshal_delay: float = 3.0
var _marshal_state: int = 0
var _marshal_timer: float = 0.0
var _marshal_still: float = 0.0
var _marshal_seen_front: Vector2 = Vector2.INF
var _marshal_slide: float = 0.0
var _marshal_slide_start: Vector3 = Vector3.ZERO

var _meter_enabled: bool = false
var _meter_sensors: Array[Vector2] = []
var _meter_direction: Vector2 = Vector2.RIGHT
var _meter_limit: float = 0.21
var _meter_state: int = 0
var _meter_t0: float = 0.0
var _prev_front: Vector2 = Vector2.ZERO
var _prev_front_valid: bool = false

var _tunnel_wall_index: int = 0


func setup(layout: Dictionary, vehicle: CharacterBody3D) -> void:
	clear()
	_layout = layout
	_vehicle = vehicle
	_build_start_light()
	_build_pit_signs()
	_build_tunnel()
	_build_ramps()
	_build_obstacles()
	_build_flag()
	_build_speed_meter()
	_build_marshal()
	_light_rng.seed = hash([str(_layout.get("course", "")), int(_layout.get("seed", 0))])
	_time = 0.0
	reset_run()


func clear() -> void:
	if _buzzer != null and is_instance_valid(_buzzer):
		_buzzer.stop()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_layout = {}
	_vehicle = null
	_tint_entries.clear()
	_shader_materials.clear()
	_flat_materials.clear()
	_matrix_material = null
	_buzzer = null
	_short_beep = null
	_long_beep = null
	_marshal_body = null
	_marshal_shape = null
	_meter_enabled = false
	_meter_sensors.clear()
	_meter_state = 0
	_prev_front = Vector2.ZERO
	_prev_front_valid = false
	_tunnel_wall_index = 0
	light_running = false
	light_count = 0
	_light_elapsed = 0.0
	_light_go_at = -1.0
	_marshal_state = 0
	_marshal_timer = 0.0
	_marshal_still = 0.0
	_marshal_seen_front = Vector2.INF
	_marshal_slide = 0.0


func reset_run() -> void:
	cancel_light_sequence()
	if _buzzer != null and is_instance_valid(_buzzer):
		_buzzer.stop()
	_time = 0.0
	_reset_marshal()
	_reset_meter()
	_prev_front = _front_bumper()
	_prev_front_valid = true


func start_light_sequence() -> void:
	event.emit("light_start", {})
	light_running = true
	_light_elapsed = 0.0
	_light_go_at = -1.0
	light_count = 0
	_update_matrix()
	if _buzzer != null and is_instance_valid(_buzzer):
		_buzzer.stop()


func cancel_light_sequence() -> void:
	if light_running:
		event.emit("light_cancel", {})
	light_running = false
	_light_elapsed = 0.0
	_light_go_at = -1.0
	light_count = 0
	_update_matrix()
	if _buzzer != null and is_instance_valid(_buzzer):
		_buzzer.stop()


func step(delta: float) -> void:
	if delta <= 0.0:
		return
	var step_start_time: float = _time
	_time += delta
	_step_light(delta)
	_step_marshal(delta)
	_step_meter(step_start_time, delta)
	var current_front: Vector2 = _front_bumper()
	_prev_front = current_front
	_prev_front_valid = true


func set_light(level: float) -> void:
	_light_level = clampf(level, 0.0, 1.0)
	for entry: Dictionary in _tint_entries:
		if bool(entry["shader"]):
			var shader_material: ShaderMaterial = entry["material"] as ShaderMaterial
			if shader_material != null:
				shader_material.set_shader_parameter("brightness", _light_level)
		else:
			var standard: StandardMaterial3D = entry["material"] as StandardMaterial3D
			if standard != null:
				var base_color: Variant = entry["color"]
				if base_color is Color:
					var base: Color = base_color
					standard.albedo_color = _scaled(base, _light_level)
	for material: ShaderMaterial in _shader_materials:
		if material != null:
			material.set_shader_parameter("brightness", _light_level)


# --- State helpers -----------------------------------------------------------

func _scaled(color: Color, level: float) -> Color:
	return Color(color.r * level, color.g * level, color.b * level, color.a)


func _cell_center(cell: Vector2i) -> Vector3:
	return Vector3(-4.5 + 0.9 * float(cell.x) + 0.45, 0.0, -2.25 + 0.9 * float(cell.y) + 0.45)


func _as_vector2(value: Variant) -> Vector2:
	if value is Vector2:
		var v: Vector2 = value
		return v
	if value is Vector3:
		var v3: Vector3 = value
		return Vector2(v3.x, v3.z)
	return Vector2.ZERO


func _as_vector3(value: Variant) -> Vector3:
	if value is Vector3:
		var v: Vector3 = value
		return v
	if value is Vector2:
		var q: Vector2 = value
		return Vector3(q.x, 0.0, q.y)
	return Vector3.ZERO


func _floor_position(value: Variant) -> Vector3:
	var p: Vector3 = _as_vector3(value)
	return Vector3(p.x, 0.0, p.z)


func _front_bumper() -> Vector2:
	if _vehicle == null or not is_instance_valid(_vehicle):
		return Vector2.ZERO
	var forward: Vector3 = -_vehicle.global_basis.z.normalized()
	var front: Vector3 = _vehicle.global_position + forward * FRONT_BUMPER_M
	return Vector2(front.x, front.z)


func _flat_material(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html(true)
	if _flat_materials.has(key):
		var cached: StandardMaterial3D = _flat_materials[key]
		return cached
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = _scaled(color, _light_level)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flat_materials[key] = material
	_tint_entries.append({"material": material, "color": color, "shader": false})
	return material


func _textured_material(texture: Texture2D, transparent: bool = false) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = texture
	material.albedo_color = _scaled(Color.WHITE, _light_level)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if transparent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_tint_entries.append({"material": material, "color": Color.WHITE, "shader": false})
	return material


func _vertex_color_material() -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.albedo_color = _scaled(Color.WHITE, _light_level)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_tint_entries.append({"material": material, "color": Color.WHITE, "shader": false})
	return material


func _mesh_node(parent: Node3D, node_name: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.layers = 1
	parent.add_child(instance)
	return instance


func _box_visual(parent: Node3D, node_name: String, pos: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var instance: MeshInstance3D = _mesh_node(parent, node_name, mesh, _flat_material(color))
	instance.position = pos
	instance.rotation.y = yaw
	return instance


func _body(parent: Node3D, node_name: String, pos: Vector3, yaw: float = 0.0) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = node_name
	body.position = pos
	body.rotation.y = yaw
	body.collision_layer = 4
	body.collision_mask = 0
	parent.add_child(body)
	return body


func _add_box_shape(parent: Node3D, size: Vector3, pos: Vector3 = Vector3.ZERO) -> CollisionShape3D:
	var shape_node: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	shape_node.shape = shape
	shape_node.position = pos
	parent.add_child(shape_node)
	return shape_node


# --- Start light -------------------------------------------------------------

func _build_start_light() -> void:
	_short_beep = _make_tone(TONE_FREQ, 0.09)
	_long_beep = _make_tone(TONE_FREQ, 0.65)
	_buzzer = AudioStreamPlayer.new()
	_buzzer.name = "StartLightBuzzer"
	_buzzer.volume_db = -6.0
	add_child(_buzzer)
	var raw: Variant = _layout.get("start_light", {})
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	if data.is_empty():
		return
	var pos: Vector3 = _floor_position(data.get("position", Vector3.ZERO))
	var yaw: float = float(data.get("yaw", 0.0))
	var body: StaticBody3D = _body(self, "StartLight", pos, yaw)
	_add_box_shape(body, Vector3(0.08, 0.16, 0.04), Vector3(0.0, 0.08, 0.0))
	_box_visual(body, "Base", Vector3(0.0, 0.0175, 0.0), Vector3(0.08, 0.035, 0.04), Color("14161a"))
	var sign_texture: Texture2D = load("res://assets/missions/starting_sign.png") as Texture2D
	if sign_texture != null:
		var sign_mesh: QuadMesh = QuadMesh.new()
		sign_mesh.size = Vector2(0.03, 0.13)
		var sign_visual: MeshInstance3D = _mesh_node(body, "Sign", sign_mesh, _textured_material(sign_texture))
		sign_visual.position = Vector3(-0.0185, 0.095, 0.0205)
	_matrix_material = _make_matrix_material()
	var matrix_mesh: QuadMesh = QuadMesh.new()
	matrix_mesh.size = Vector2(0.032, 0.128)
	var matrix_visual: MeshInstance3D = _mesh_node(body, "DotMatrix", matrix_mesh, _matrix_material)
	matrix_visual.position = Vector3(0.0185, 0.093, 0.0207)
	_build_light_hood(body)
	_update_matrix()


func _build_light_hood(parent: Node3D) -> void:
	var verts: Array[Vector3] = []
	for side: float in [-1.0, 1.0]:
		var x: float = side * 0.041
		var a: Vector3 = Vector3(x, 0.03, -0.02)
		var b: Vector3 = Vector3(x, 0.03, 0.02)
		var c: Vector3 = Vector3(x, 0.16, 0.05)
		var d: Vector3 = Vector3(x, 0.16, -0.02)
		verts.append_array([a, b, c, a, c, d])
	# Top shade joining the two side panels.
	var t0: Vector3 = Vector3(-0.041, 0.16, -0.02)
	var t1: Vector3 = Vector3(-0.041, 0.16, 0.05)
	var t2: Vector3 = Vector3(0.041, 0.16, 0.05)
	var t3: Vector3 = Vector3(0.041, 0.16, -0.02)
	verts.append_array([t0, t1, t2, t0, t2, t3])
	var normals: Array[Vector3] = []
	for i in range(verts.size()):
		normals.append(Vector3.UP)
	var mesh: ArrayMesh = _make_mesh(verts, normals)
	var hood: MeshInstance3D = _mesh_node(parent, "LightHood", mesh, _flat_material(Color("111318")))
	hood.position = Vector3.ZERO


func _make_tone(frequency: float, seconds: float) -> AudioStreamWAV:
	var count: int = maxi(1, int(float(TONE_RATE) * seconds))
	var data: PackedByteArray = PackedByteArray()
	data.resize(count * 2)
	for i in range(count):
		var t: float = float(i) / float(TONE_RATE)
		var env: float = 1.0
		var edge: float = float(TONE_RATE) * 0.004
		if float(i) < edge:
			env = float(i) / edge
		elif float(count - 1 - i) < edge:
			env = float(count - 1 - i) / edge
		var sample: float = sin(2.0 * PI * frequency * t) * 0.42 * env
		var value: int = int(clampf(sample, -1.0, 1.0) * 32767.0)
		data[i * 2] = value & 0xFF
		data[i * 2 + 1] = (value >> 8) & 0xFF
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = TONE_RATE
	stream.stereo = false
	stream.data = data
	return stream


func _make_matrix_material() -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = """shader_type spatial;
render_mode unshaded, cull_disabled;
uniform float blocks = 0.0;
uniform float brightness = 1.0;
void fragment() {
	vec2 grid = vec2(UV.x, 1.0 - UV.y) * vec2(8.0, 32.0);
	vec2 cell = floor(grid);
	vec2 f = fract(grid) - vec2(0.5);
	float r = length(f);
	float dot_mask = 1.0 - smoothstep(0.26, 0.36, r);
	bool lit = cell.y < blocks * 8.0;
	vec3 dot_col = lit ? vec3(1.0, 0.12, 0.06) : vec3(0.20, 0.21, 0.24);
	vec3 bg = vec3(0.008, 0.008, 0.01);
	ALBEDO = mix(bg, dot_col, dot_mask) * brightness;
}
"""
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("blocks", float(light_count))
	material.set_shader_parameter("brightness", _light_level)
	_shader_materials.append(material)
	return material


func _update_matrix() -> void:
	if _matrix_material != null:
		_matrix_material.set_shader_parameter("blocks", float(light_count))


func _play_beep(stream: AudioStreamWAV) -> void:
	if _buzzer == null or not is_instance_valid(_buzzer):
		return
	_buzzer.stop()
	_buzzer.stream = stream
	if _buzzer.is_inside_tree():
		_buzzer.play()


func _step_light(delta: float) -> void:
	if not light_running:
		return
	_light_elapsed += delta
	var new_count: int = 0
	if _light_elapsed >= 3.0:
		new_count = mini(4, 1 + int(floor((_light_elapsed - 3.0) / 1.5 + 0.000001)))
	if new_count > light_count:
		for block: int in range(light_count + 1, new_count + 1):
			light_count = block
			_update_matrix()
			_play_beep(_short_beep)
			event.emit("light_block", {"count": block})
		if light_count == 4 and _light_go_at < 0.0:
			_light_go_at = _light_elapsed + _light_rng.randf_range(3.0, 6.0)
	if _light_go_at >= 0.0 and _light_elapsed >= _light_go_at:
		light_running = false
		light_count = 0
		_light_elapsed = 0.0
		_light_go_at = -1.0
		_update_matrix()
		_play_beep(_long_beep)
		event.emit("go", {})


# --- Pit signs ---------------------------------------------------------------

func _build_pit_signs() -> void:
	var raw: Variant = _layout.get("pit_signs", [])
	if not (raw is Array):
		return
	var signs: Array = raw
	var texture: Texture2D = load("res://assets/missions/pit_sign.png") as Texture2D
	for index in range(signs.size()):
		var item: Variant = signs[index]
		if not (item is Dictionary):
			continue
		var data: Dictionary = item
		var pos: Vector3 = _floor_position(data.get("position", Vector3.ZERO))
		var yaw: float = float(data.get("yaw", 0.0))
		var body: StaticBody3D = _body(self, "PitSign_%02d" % index, pos, yaw)
		_add_box_shape(body, Vector3(0.32, 0.13, 0.008), Vector3(0.0, 0.065, 0.0))
		_box_visual(body, "Board", Vector3(0.0, 0.065, 0.0), Vector3(0.32, 0.13, 0.008), Color("d9dfe6"))
		if texture != null:
			var face_mesh: QuadMesh = QuadMesh.new()
			face_mesh.size = Vector2(0.32, 0.13)
			var face: MeshInstance3D = _mesh_node(body, "Face", face_mesh, _textured_material(texture))
			face.position = Vector3(0.0, 0.065, 0.0046)


# --- Tunnel ------------------------------------------------------------------

func _append_quad(verts: Array[Vector3], p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3) -> void:
	verts.append(p0)
	verts.append(p1)
	verts.append(p2)
	verts.append(p0)
	verts.append(p2)
	verts.append(p3)


func _make_mesh(verts: Array[Vector3], normals: Array[Vector3], colors: Array = []) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(verts)
	if normals.size() > 0:
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(normals)
	if colors.size() > 0:
		arrays[Mesh.ARRAY_COLOR] = PackedColorArray(colors)
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _add_colored_face(verts: Array[Vector3], normals: Array[Vector3], colors: Array[Color], corners: Array, normal: Vector3, color: Color) -> void:
	var order: Array[int] = [0, 1, 2, 0, 2, 3]
	for index: int in order:
		var corner: Vector3 = corners[index]
		verts.append(corner)
		normals.append(normal)
		colors.append(color)


func _colored_box_mesh(size: Vector3, lane_on_plus_z: bool) -> ArrayMesh:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var verts: Array[Vector3] = []
	var normals: Array[Vector3] = []
	var colors: Array[Color] = []
	var plus_color: Color = TUNNEL_INSIDE if lane_on_plus_z else TUNNEL_OUTSIDE
	var minus_color: Color = TUNNEL_OUTSIDE if lane_on_plus_z else TUNNEL_INSIDE
	_add_colored_face(verts, normals, colors, [Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)], Vector3(0, 0, 1), plus_color)
	_add_colored_face(verts, normals, colors, [Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz)], Vector3(0, 0, -1), minus_color)
	_add_colored_face(verts, normals, colors, [Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz)], Vector3(1, 0, 0), TUNNEL_INSIDE)
	_add_colored_face(verts, normals, colors, [Vector3(-hx, -hy, -hz), Vector3(-hx, -hy, hz), Vector3(-hx, hy, hz), Vector3(-hx, hy, -hz)], Vector3(-1, 0, 0), TUNNEL_INSIDE)
	_add_colored_face(verts, normals, colors, [Vector3(-hx, hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(-hx, hy, -hz)], Vector3(0, 1, 0), TUNNEL_OUTSIDE)
	_add_colored_face(verts, normals, colors, [Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, -hy, hz), Vector3(-hx, -hy, hz)], Vector3(0, -1, 0), TUNNEL_OUTSIDE)
	return _make_mesh(verts, normals, colors)


func _add_tunnel_floor(cell: Vector2i, center: Vector2, verts: Array[Vector3]) -> void:
	var normals: Array[Vector3] = []
	for i in range(verts.size()):
		normals.append(Vector3.UP)
	var mesh: ArrayMesh = _make_mesh(verts, normals)
	var instance: MeshInstance3D = _mesh_node(self, "TunnelFloor_%02d_%02d" % [cell.x, cell.y], mesh, _flat_material(Color("050506")))
	instance.position = Vector3(center.x, TUNNEL_FLOOR_Y, center.y)


func _add_tunnel_wall_segment(a: Vector2, b: Vector2, lane_pt: Vector2, wall_material: StandardMaterial3D) -> void:
	var delta: Vector2 = b - a
	var length: float = delta.length()
	if length < 0.0004:
		return
	var mid: Vector2 = (a + b) * 0.5
	var yaw: float = atan2(-delta.y, delta.x)
	var extended: float = length + 0.004
	var body: StaticBody3D = _body(self, "TunnelWall_%03d" % _tunnel_wall_index, Vector3(mid.x, TUNNEL_WALL_HEIGHT_M * 0.5, mid.y), yaw)
	_tunnel_wall_index += 1
	_add_box_shape(body, Vector3(extended, TUNNEL_WALL_HEIGHT_M, TUNNEL_PANEL_THICKNESS_M), Vector3.ZERO)
	var lane_dir: Vector2 = lane_pt - mid
	if lane_dir.length() < 0.0001:
		lane_dir = Vector2(-delta.y, delta.x)
	var plus_normal: Vector2 = Vector2(-delta.y, delta.x).normalized()
	var lane_on_plus: bool = plus_normal.dot(lane_dir) >= 0.0
	var mesh: ArrayMesh = _colored_box_mesh(Vector3(extended, TUNNEL_WALL_HEIGHT_M, TUNNEL_PANEL_THICKNESS_M), lane_on_plus)
	_mesh_node(body, "Panel", mesh, wall_material)


func _tunnel_corner_base(center: Vector2, corner: Vector2) -> float:
	var sx: float = center.x - corner.x
	var sz: float = center.y - corner.y
	if sx >= 0.0 and sz >= 0.0:
		return 0.0
	if sx < 0.0 and sz >= 0.0:
		return 90.0
	if sx < 0.0 and sz < 0.0:
		return 180.0
	return 270.0


func _build_tunnel() -> void:
	var raw: Variant = _layout.get("tunnel", [])
	if not (raw is Array):
		return
	var entries: Array = raw
	if entries.is_empty():
		return
	var wall_material: StandardMaterial3D = _vertex_color_material()
	var roof_verts: Array[Vector3] = []
	var runs: Array[Dictionary] = []
	for item: Variant in entries:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var cell: Vector2i = entry["cell"]
		var center3: Vector3 = _cell_center(cell)
		var center: Vector2 = Vector2(center3.x, center3.z)
		var floor_verts: Array[Vector3] = []
		var kind: String = str(entry.get("kind", "straight"))
		if kind == "curve":
			var corner: Vector2 = _as_vector2(entry.get("corner", Vector2.ZERO))
			var base_deg: float = _tunnel_corner_base(center, corner)
			var outer_points: Array[Vector2] = []
			var inner_points: Array[Vector2] = []
			var roof_outer_points: Array[Vector2] = []
			var roof_inner_points: Array[Vector2] = []
			for chord: int in range(CURVE_CHORDS + 1):
				var angle_deg: float = base_deg + float(chord) * (90.0 / float(CURVE_CHORDS))
				var angle: float = deg_to_rad(angle_deg)
				var direction: Vector2 = Vector2(cos(angle), sin(angle))
				outer_points.append(corner + direction * CURVE_OUTER_RADIUS_M)
				inner_points.append(corner + direction * CURVE_INNER_RADIUS_M)
				roof_outer_points.append(corner + direction * (CURVE_OUTER_RADIUS_M + TUNNEL_ROOF_OVERLAP_M))
				roof_inner_points.append(corner + direction * (CURVE_INNER_RADIUS_M - TUNNEL_ROOF_OVERLAP_M))
			for wall_index in range(2):
				var points: Array[Vector2] = outer_points
				if wall_index == 1:
					points = inner_points
				for chord: int in range(CURVE_CHORDS):
					var a: Vector2 = points[chord]
					var b: Vector2 = points[chord + 1]
					var mid_angle: float = deg_to_rad(base_deg + (float(chord) + 0.5) * (90.0 / float(CURVE_CHORDS)))
					var lane_pt: Vector2 = corner + Vector2(cos(mid_angle), sin(mid_angle)) * 0.45
					_add_tunnel_wall_segment(a, b, lane_pt, wall_material)
				runs.append({"cell": cell, "start": points[0], "end": points[CURVE_CHORDS], "lane": center})
			for chord: int in range(CURVE_CHORDS):
				var f0: Vector2 = inner_points[chord]
				var f1: Vector2 = outer_points[chord]
				var f2: Vector2 = outer_points[chord + 1]
				var f3: Vector2 = inner_points[chord + 1]
				_append_quad(floor_verts,
						Vector3(f0.x - center.x, 0.0, f0.y - center.y),
						Vector3(f1.x - center.x, 0.0, f1.y - center.y),
						Vector3(f2.x - center.x, 0.0, f2.y - center.y),
						Vector3(f3.x - center.x, 0.0, f3.y - center.y))
				var p0: Vector3 = Vector3(roof_inner_points[chord].x, TUNNEL_ROOF_Y, roof_inner_points[chord].y)
				var p1: Vector3 = Vector3(roof_outer_points[chord].x, TUNNEL_ROOF_Y, roof_outer_points[chord].y)
				var p2: Vector3 = Vector3(roof_outer_points[chord + 1].x, TUNNEL_ROOF_Y, roof_outer_points[chord + 1].y)
				var p3: Vector3 = Vector3(roof_inner_points[chord + 1].x, TUNNEL_ROOF_Y, roof_inner_points[chord + 1].y)
				_append_quad(roof_verts, p0, p1, p2, p3)
		else:
			var axis: String = str(entry.get("axis", "z"))
			var dir_vec: Vector2 = Vector2(1, 0) if axis == "x" else Vector2(0, 1)
			var normal_vec: Vector2 = Vector2(0, 1) if axis == "x" else Vector2(1, 0)
			for side_sign: float in [-1.0, 1.0]:
				var offset: Vector2 = normal_vec * (TUNNEL_HALF_WIDTH_M * side_sign)
				var a: Vector2 = center - dir_vec * 0.45 + offset
				var b: Vector2 = center + dir_vec * 0.45 + offset
				_add_tunnel_wall_segment(a, b, center, wall_material)
				runs.append({"cell": cell, "start": a, "end": b, "lane": center})
			var f0: Vector2 = -dir_vec * 0.45 - normal_vec * TUNNEL_HALF_WIDTH_M
			var f1: Vector2 = dir_vec * 0.45 - normal_vec * TUNNEL_HALF_WIDTH_M
			var f2: Vector2 = dir_vec * 0.45 + normal_vec * TUNNEL_HALF_WIDTH_M
			var f3: Vector2 = -dir_vec * 0.45 + normal_vec * TUNNEL_HALF_WIDTH_M
			_append_quad(floor_verts,
					Vector3(f0.x, 0.0, f0.y),
					Vector3(f1.x, 0.0, f1.y),
					Vector3(f2.x, 0.0, f2.y),
					Vector3(f3.x, 0.0, f3.y))
			var roof_half: float = TUNNEL_HALF_WIDTH_M + TUNNEL_ROOF_OVERLAP_M
			var c0: Vector2 = center - dir_vec * 0.45 - normal_vec * roof_half
			var c1: Vector2 = center + dir_vec * 0.45 - normal_vec * roof_half
			var c2: Vector2 = center + dir_vec * 0.45 + normal_vec * roof_half
			var c3: Vector2 = center - dir_vec * 0.45 + normal_vec * roof_half
			_append_quad(roof_verts,
					Vector3(c0.x, TUNNEL_ROOF_Y, c0.y),
					Vector3(c1.x, TUNNEL_ROOF_Y, c1.y),
					Vector3(c2.x, TUNNEL_ROOF_Y, c2.y),
					Vector3(c3.x, TUNNEL_ROOF_Y, c3.y))
		_add_tunnel_floor(cell, center, floor_verts)
	# Close the small steps at cell joints (straight mouth 390 mm vs curved vertex radii).
	for i in range(runs.size()):
		var run_i: Dictionary = runs[i]
		var cell_i: Vector2i = run_i["cell"]
		for j in range(i + 1, runs.size()):
			var run_j: Dictionary = runs[j]
			var cell_j: Vector2i = run_j["cell"]
			if cell_i == cell_j:
				continue
			for endpoint_i in range(2):
				var pi: Vector2 = run_i["start"]
				if endpoint_i == 1:
					pi = run_i["end"]
				for endpoint_j in range(2):
					var pj: Vector2 = run_j["start"]
					if endpoint_j == 1:
						pj = run_j["end"]
					var gap: float = pi.distance_to(pj)
					if gap > 0.0005 and gap < 0.045:
						var lane_i: Vector2 = run_i["lane"]
						var lane_j: Vector2 = run_j["lane"]
						var lane_mid: Vector2 = (lane_i + lane_j) * 0.5
						_add_tunnel_wall_segment(pi, pj, lane_mid, wall_material)
	var roof_normals: Array[Vector3] = []
	for i in range(roof_verts.size()):
		roof_normals.append(Vector3.UP)
	var roof_mesh: ArrayMesh = _make_mesh(roof_verts, roof_normals)
	var roof: MeshInstance3D = _mesh_node(self, "TunnelRoof", roof_mesh, _flat_material(Color("101113")))
	roof.position = Vector3.ZERO


# --- Ramps -------------------------------------------------------------------

func _ramp_height_at(local_xz: Vector2, direction: Vector2, h0: float, h1: float) -> float:
	if direction.length() < 0.0001:
		return h0
	var u: float = local_xz.dot(direction)
	var fraction: float = clampf((u + 0.45) / 0.9, 0.0, 1.0)
	return lerpf(h0, h1, fraction)


func _build_ramps() -> void:
	var raw: Variant = _layout.get("ramps", [])
	if not (raw is Array):
		return
	var ramps: Array = raw
	for item: Variant in ramps:
		if not (item is Dictionary):
			continue
		var data: Dictionary = item
		var cell: Vector2i = data["cell"]
		var direction: Vector2 = _as_vector2(data.get("direction", Vector2.ZERO))
		if direction.length() > 0.0001:
			direction = direction.normalized()
		var h0: float = float(data.get("h0", 0.0)) + CourseData.PANEL_THICKNESS
		var h1: float = float(data.get("h1", 0.0)) + CourseData.PANEL_THICKNESS
		_build_ramp(cell, direction, h0, h1)


func _build_ramp(cell: Vector2i, direction: Vector2, h0: float, h1: float) -> void:
	var center: Vector3 = _cell_center(cell)
	var body: StaticBody3D = _body(self, "Ramp_%02d_%02d" % [cell.x, cell.y], center)
	var corners: Array[Vector2] = [Vector2(-0.45, -0.45), Vector2(0.45, -0.45), Vector2(0.45, 0.45), Vector2(-0.45, 0.45)]
	var heights: Array[float] = []
	for corner: Vector2 in corners:
		heights.append(_ramp_height_at(corner, direction, h0, h1))
	var top_points: Array[Vector3] = []
	for index in range(4):
		top_points.append(Vector3(corners[index].x, heights[index], corners[index].y))
	var wedge_points: PackedVector3Array = PackedVector3Array()
	for point: Vector3 in top_points:
		wedge_points.append(point)
	for corner: Vector2 in corners:
		wedge_points.append(Vector3(corner.x, 0.0, corner.y))
	var collision_shape: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
	collision_shape.points = wedge_points
	var shape_node: CollisionShape3D = CollisionShape3D.new()
	shape_node.shape = collision_shape
	body.add_child(shape_node)
	if _vehicle != null and is_instance_valid(_vehicle):
		_vehicle.add_collision_exception_with(body)
	# Closed white foam sides.
	var side_verts: Array[Vector3] = []
	for index in range(4):
		var next: int = (index + 1) % 4
		var a: Vector2 = corners[index]
		var b: Vector2 = corners[next]
		var top_a: Vector3 = Vector3(a.x, heights[index], a.y)
		var top_b: Vector3 = Vector3(b.x, heights[next], b.y)
		var bottom_b: Vector3 = Vector3(b.x, 0.0, b.y)
		var bottom_a: Vector3 = Vector3(a.x, 0.0, a.y)
		_append_quad(side_verts, top_a, top_b, bottom_b, bottom_a)
	# Bottom face also closed.
	_append_quad(side_verts,
			Vector3(-0.45, 0.0, -0.45), Vector3(0.45, 0.0, -0.45),
			Vector3(0.45, 0.0, 0.45), Vector3(-0.45, 0.0, 0.45))
	var side_normals: Array[Vector3] = []
	for i in range(side_verts.size()):
		side_normals.append(Vector3.UP)
	var sides_mesh: ArrayMesh = _make_mesh(side_verts, side_normals)
	var sides: MeshInstance3D = _mesh_node(body, "FoamSides", sides_mesh, _flat_material(STYROFOAM_WHITE))
	sides.position = Vector3.ZERO
	# Real panel art on the sloped top, rotated like the GridMap panel.
	var letter: String = ""
	var turns: int = 0
	if cell.y >= 0 and cell.y < CourseData.ROWS_FROM_TOP.size() and cell.x >= 0 and cell.x < CourseData.BOARD_COLUMNS:
		letter = CourseData.ROWS_FROM_TOP[cell.y].substr(cell.x, 1)
		turns = int(CourseData.ROTATIONS_FROM_TOP[cell.y].substr(cell.x, 1))
	var panel_mesh: PlaneMesh = PlaneMesh.new()
	panel_mesh.size = Vector2(0.9, 0.9)
	panel_mesh.orientation = PlaneMesh.FACE_Y
	var panel_arrays: Array = panel_mesh.get_mesh_arrays()
	var source_vertices: PackedVector3Array = panel_arrays[Mesh.ARRAY_VERTEX]
	var rotation: Basis = Basis(Vector3.UP, float(turns) * PI * 0.5)
	var new_vertices: PackedVector3Array = PackedVector3Array()
	for vertex: Vector3 in source_vertices:
		var rotated: Vector3 = rotation * vertex
		var y: float = _ramp_height_at(Vector2(rotated.x, rotated.z), direction, h0, h1)
		new_vertices.append(Vector3(rotated.x, y, rotated.z))
	panel_arrays[Mesh.ARRAY_VERTEX] = new_vertices
	if panel_arrays.size() > Mesh.ARRAY_NORMAL and panel_arrays[Mesh.ARRAY_NORMAL] != null:
		var source_normals: PackedVector3Array = panel_arrays[Mesh.ARRAY_NORMAL]
		var rotated_normals: PackedVector3Array = PackedVector3Array()
		for normal: Vector3 in source_normals:
			rotated_normals.append(rotation * normal)
		panel_arrays[Mesh.ARRAY_NORMAL] = rotated_normals
	var panel_mesh_3d: ArrayMesh = ArrayMesh.new()
	panel_mesh_3d.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, panel_arrays)
	var panel_material: Material
	var texture_path: String = "res://assets/panels/%s.png" % letter
	if not letter.is_empty() and ResourceLoader.exists(texture_path):
		var panel_texture: Texture2D = load(texture_path) as Texture2D
		panel_material = _ramp_panel_material(panel_texture)
	else:
		panel_material = _flat_material(Color("4c5055"))
	var panel: MeshInstance3D = _mesh_node(body, "Panel", panel_mesh_3d, panel_material)
	panel.position = Vector3.ZERO


func _ramp_panel_material(texture: Texture2D) -> ShaderMaterial:
	# Same colour mapping as a flat gym panel far from the mirror image, without the
	# planar reflection (which is only valid in the y = 0 floor plane).
	var shader: Shader = Shader.new()
	shader.code = """shader_type spatial;
render_mode unshaded;
uniform sampler2D albedo_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_texture = true;
uniform bool panel_art = true;
uniform vec2 uv_scale = vec2(1.0);
uniform vec3 tint : source_color = vec3(1.0);
uniform float brightness = 1.0;

vec3 to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, vec3(lessThan(c, vec3(0.04045))));
}

vec3 photographed(vec3 c) {
	float red = smoothstep(0.08, 0.2, c.r - c.g);
	float green = smoothstep(0.04, 0.11, c.g - c.r) * smoothstep(0.02, 0.08, c.g - c.b);
	float bright = smoothstep(0.12, 0.55, dot(c, vec3(0.3, 0.59, 0.11)));
	vec3 grey = mix(vec3(0.355, 0.378, 0.42), vec3(0.93, 0.94, 0.97), bright);
	vec3 result = mix(grey, vec3(0.55, 0.30, 0.30), red * (1.0 - smoothstep(0.35, 0.55, c.g)));
	return mix(result, vec3(0.41, 0.53, 0.43), green);
}

void fragment() {
	vec3 base = tint;
	if (use_texture) {
		vec3 texel = texture(albedo_tex, UV * uv_scale).rgb;
		base = panel_art ? photographed(texel) : texel;
		if (!OUTPUT_IS_SRGB) {
			base = to_linear(base);
		}
	}
	base *= brightness;
	ALBEDO = base;
}
"""
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("use_texture", texture != null)
	material.set_shader_parameter("albedo_tex", texture)
	material.set_shader_parameter("panel_art", true)
	material.set_shader_parameter("uv_scale", Vector2.ONE)
	material.set_shader_parameter("tint", Color.WHITE)
	material.set_shader_parameter("brightness", _light_level)
	_shader_materials.append(material)
	return material


# --- Obstacles ---------------------------------------------------------------

func _build_obstacles() -> void:
	var raw: Variant = _layout.get("obstacles", [])
	if not (raw is Array):
		return
	var obstacles: Array = raw
	for index in range(obstacles.size()):
		var item: Variant = obstacles[index]
		if not (item is Dictionary):
			continue
		var data: Dictionary = item
		var pos: Vector3 = _as_vector3(data.get("position", Vector3(0.0, 0.075, 0.0)))
		var yaw: float = float(data.get("yaw", 0.0))
		var raw_color: Variant = data.get("color", Color("d27135"))
		var color: Color = Color("d27135")
		if raw_color is Color:
			color = raw_color
		elif raw_color is String:
			color = Color(str(raw_color))
		var body: StaticBody3D = _body(self, "Obstacle_%s_%02d" % [str(data.get("zone", "A")), index], pos, yaw)
		_add_box_shape(body, Vector3(0.15, 0.15, 0.15), Vector3.ZERO)
		var mesh: BoxMesh = BoxMesh.new()
		mesh.size = Vector3(0.15, 0.15, 0.15)
		_mesh_node(body, "Cube", mesh, _flat_material(color))


# --- Yellow flag -------------------------------------------------------------

func _build_flag() -> void:
	var raw: Variant = _layout.get("flag", {})
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	if data.is_empty():
		return
	var pos: Vector3 = _floor_position(data.get("position", Vector3.ZERO))
	var yaw: float = float(data.get("yaw", 0.0))
	var body: StaticBody3D = _body(self, "YellowFlag", pos, yaw)
	_add_box_shape(body, Vector3(0.15, 0.18, 0.006), Vector3(0.0, 0.09, 0.0))
	_box_visual(body, "Board", Vector3(0.0, 0.09, 0.0), Vector3(0.15, 0.18, 0.006), Color("d9c84a"))
	var texture: Texture2D = load("res://assets/missions/yellow_flag.png") as Texture2D
	if texture != null:
		var face_mesh: QuadMesh = QuadMesh.new()
		face_mesh.size = Vector2(0.15, 0.18)
		var face: MeshInstance3D = _mesh_node(body, "Face", face_mesh, _textured_material(texture))
		face.position = Vector3(0.0, 0.09, 0.0036)


# --- Speed meter -------------------------------------------------------------

func _build_speed_meter() -> void:
	var raw: Variant = _layout.get("meter", {})
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	if data.is_empty():
		return
	_meter_sensors.clear()
	var raw_sensors: Variant = data.get("sensors", [])
	if raw_sensors is Array:
		var sensors_array: Array = raw_sensors
		for item: Variant in sensors_array:
			_meter_sensors.append(_as_vector2(item))
	_meter_limit = float(data.get("limit_mps", 0.21))
	var direction: Vector2 = _as_vector2(data.get("direction", Vector2.ZERO))
	if direction.length() < 0.0001 and _meter_sensors.size() >= 2:
		direction = (_meter_sensors[1] - _meter_sensors[0]).normalized()
	if direction.length() < 0.0001:
		direction = Vector2.RIGHT
	_meter_direction = direction.normalized()
	_meter_enabled = _meter_sensors.size() >= 2
	_meter_state = 0
	var meter_pos: Vector3 = _floor_position(data.get("position", Vector3.ZERO))
	var yaw: float = atan2(-_meter_direction.y, _meter_direction.x)
	var body: StaticBody3D = _body(self, "SpeedMeter", meter_pos, yaw)
	_add_box_shape(body, Vector3(0.30, 0.10, 0.04), Vector3(0.0, 0.05, 0.0))
	_box_visual(body, "Box", Vector3(0.0, 0.05, 0.0), Vector3(0.30, 0.10, 0.04), Color("17191e"))
	if _meter_sensors.size() >= 2:
		var mid: Vector2 = (_meter_sensors[0] + _meter_sensors[1]) * 0.5
		var perpendicular: Vector2 = Vector2(-_meter_direction.y, _meter_direction.x)
		var meter_xz: Vector2 = Vector2(meter_pos.x, meter_pos.z)
		var side: Vector2 = meter_xz - mid
		var lateral: float = side.dot(perpendicular)
		var offset: Vector2 = Vector2.ZERO
		if absf(lateral) >= 0.02:
			offset = perpendicular * lateral
		elif side.length() >= 0.02:
			offset = side
		else:
			offset = perpendicular * 0.36
		var inverse_rotation: Basis = Basis(Vector3.UP, -yaw)
		for index in range(2):
			var sensor: Vector2 = _meter_sensors[index] + offset
			var rel: Vector3 = Vector3(sensor.x, 0.0, sensor.y) - meter_pos
			var local: Vector3 = inverse_rotation * rel
			_box_visual(body, "Post_%d" % index, Vector3(local.x, 0.075, local.z), Vector3(0.025, 0.15, 0.025), Color("14161a"))
			_box_visual(body, "Lens_%d" % index, Vector3(local.x, 0.12, local.z), Vector3(0.032, 0.03, 0.032), Color("5a1c1c"))


func _reset_meter() -> void:
	_meter_state = 0
	_meter_t0 = 0.0


func _sensor_crossing(prev: Vector2, cur: Vector2, sensor: Vector2, direction: Vector2, start_time: float, delta: float) -> float:
	var prev_rel: Vector2 = prev - sensor
	var cur_rel: Vector2 = cur - sensor
	var prev_s: float = prev_rel.dot(direction)
	var cur_s: float = cur_rel.dot(direction)
	if not (prev_s <= 0.0 and cur_s > 0.0):
		return -1.0
	var denominator: float = cur_s - prev_s
	if denominator <= 0.0000001:
		return -1.0
	var fraction: float = clampf(-prev_s / denominator, 0.0, 1.0)
	var cross_pos: Vector2 = prev.lerp(cur, fraction)
	var lateral_axis: Vector2 = Vector2(-direction.y, direction.x)
	var lateral: float = absf((cross_pos - sensor).dot(lateral_axis))
	if lateral > SPEED_LATERAL_M:
		return -1.0
	return start_time + fraction * delta


func _meter_gap() -> float:
	if _meter_sensors.size() < 2:
		return 0.0
	var diff: Vector2 = _meter_sensors[1] - _meter_sensors[0]
	var gap: float = absf(diff.dot(_meter_direction))
	if gap < 0.001:
		gap = diff.length()
	return gap


func _step_meter(step_start_time: float, delta: float) -> void:
	if not _meter_enabled or _vehicle == null or not is_instance_valid(_vehicle):
		return
	var current: Vector2 = _front_bumper()
	if not _prev_front_valid or _prev_front.distance_to(current) > 0.5:
		_prev_front = current
		_prev_front_valid = true
		return
	var prev: Vector2 = _prev_front
	if _meter_state == 2:
		var behind_sensor: Vector2 = current - _meter_sensors[0]
		if behind_sensor.dot(_meter_direction) < -0.03:
			_meter_state = 0
		return
	var cross0: float = _sensor_crossing(prev, current, _meter_sensors[0], _meter_direction, step_start_time, delta)
	var cross1: float = _sensor_crossing(prev, current, _meter_sensors[1], _meter_direction, step_start_time, delta)
	if _meter_state == 0:
		if cross0 >= 0.0:
			_meter_state = 1
			_meter_t0 = cross0
			if cross1 >= 0.0 and cross1 >= cross0:
				var same_dt: float = cross1 - cross0
				if same_dt > 0.0:
					var same_mps: float = _meter_gap() / same_dt
					event.emit("speed", {"mps": same_mps, "passed": same_mps <= _meter_limit + 0.000001})
				_meter_state = 2
		elif cross1 >= 0.0:
			# Rear sensor triggered first: void this pass.
			_meter_state = 2
	elif _meter_state == 1:
		if cross1 >= 0.0 and cross1 >= _meter_t0:
			var dt: float = cross1 - _meter_t0
			if dt > 0.000001:
				var mps: float = _meter_gap() / dt
				var passed: bool = mps <= _meter_limit + 0.000001
				event.emit("speed", {"mps": mps, "passed": passed})
			_meter_state = 2
		elif _time - _meter_t0 > SPEED_TIMEOUT_S:
			# Second sensor not reached within 5 s: measurement is void.
			_meter_state = 2


# --- Marshal -----------------------------------------------------------------

func _build_marshal() -> void:
	var raw: Variant = _layout.get("marshal", {})
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	if data.is_empty():
		return
	_marshal_home = _floor_position(data.get("position", Vector3.ZERO))
	_marshal_yaw = float(data.get("yaw", 0.0))
	_marshal_direction = _as_vector2(data.get("direction", Vector2.RIGHT))
	if _marshal_direction.length() > 0.0001:
		_marshal_direction = _marshal_direction.normalized()
	else:
		_marshal_direction = Vector2.RIGHT
	_marshal_exit = _as_vector2(data.get("exit", Vector2.RIGHT))
	if _marshal_exit.length() > 0.0001:
		_marshal_exit = _marshal_exit.normalized()
	else:
		_marshal_exit = Vector2.RIGHT
	_marshal_delay = float(data.get("delay_s", 3.0))
	var body: AnimatableBody3D = AnimatableBody3D.new()
	body.name = "Marshal"
	body.position = _marshal_home
	body.rotation.y = _marshal_yaw
	body.collision_layer = 4
	body.collision_mask = 0
	add_child(body)
	_marshal_body = body
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(0.24, 0.24, 0.01)
	var shape_node: CollisionShape3D = CollisionShape3D.new()
	shape_node.name = "MarshalShape"
	shape_node.shape = shape
	shape_node.position = Vector3(0.0, 0.12, 0.0)
	body.add_child(shape_node)
	_marshal_shape = shape_node
	_box_visual(body, "BoardBack", Vector3(0.0, 0.12, -0.004), Vector3(0.24, 0.24, 0.004), Color("cfd4da"))
	var texture: Texture2D = load("res://assets/missions/marshal.png") as Texture2D
	if texture != null:
		var cutout_mesh: QuadMesh = QuadMesh.new()
		cutout_mesh.size = Vector2(0.24, 0.24)
		var cutout: MeshInstance3D = _mesh_node(body, "Cutout", cutout_mesh, _textured_material(texture, true))
		cutout.position = Vector3(0.0, 0.12, 0.0054)


func _reset_marshal() -> void:
	_marshal_state = 0
	_marshal_timer = 0.0
	_marshal_slide = 0.0
	_marshal_slide_start = _marshal_home
	_marshal_still = 0.0
	_marshal_seen_front = Vector2.INF
	if _marshal_body == null or not is_instance_valid(_marshal_body):
		return
	_marshal_body.position = _marshal_home
	_marshal_body.rotation.y = _marshal_yaw
	_marshal_body.collision_layer = 4
	_marshal_body.collision_mask = 0
	if _marshal_shape != null and is_instance_valid(_marshal_shape):
		_marshal_shape.disabled = false


func _step_marshal(delta: float) -> void:
	if _marshal_body == null or not is_instance_valid(_marshal_body):
		return
	if _marshal_state == 0:
		if _vehicle == null or not is_instance_valid(_vehicle):
			return
		var front: Vector2 = _front_bumper()
		var marshal_xz: Vector2 = Vector2(_marshal_body.position.x, _marshal_body.position.z)
		var rel: Vector2 = front - marshal_xz
		var along: float = rel.dot(_marshal_direction)
		var perpendicular: Vector2 = Vector2(-_marshal_direction.y, _marshal_direction.x)
		var lateral: float = absf(rel.dot(perpendicular))
		if front.distance_to(_marshal_seen_front) < 0.0005 and absf(along) <= MARSHAL_WAIT_M and lateral <= 0.55:
			_marshal_still += delta
		else:
			_marshal_still = 0.0
		_marshal_seen_front = front
		if (absf(along) <= MARSHAL_ARRIVE_M and lateral <= 0.55) or _marshal_still >= MARSHAL_WAIT_S:
			_marshal_state = 1
			_marshal_timer = 0.0
			event.emit("marshal_arrived", {})
	elif _marshal_state == 1:
		_marshal_timer += delta
		if _marshal_timer >= _marshal_delay:
			_marshal_state = 2
			_marshal_slide = 0.0
			_marshal_slide_start = _marshal_body.position
			event.emit("marshal_leaving", {})
	elif _marshal_state == 2:
		_marshal_slide += delta
		var fraction: float = clampf(_marshal_slide / MARSHAL_SLIDE_S, 0.0, 1.0)
		var target: Vector3 = _marshal_slide_start + Vector3(_marshal_exit.x, 0.0, _marshal_exit.y) * MARSHAL_SLIDE_M
		_marshal_body.position = _marshal_slide_start.lerp(target, fraction)
		if fraction >= 1.0:
			_marshal_state = 3
			_marshal_body.collision_layer = 0
			_marshal_body.collision_mask = 0
			if _marshal_shape != null and is_instance_valid(_marshal_shape):
				_marshal_shape.disabled = true
			event.emit("marshal_gone", {})
