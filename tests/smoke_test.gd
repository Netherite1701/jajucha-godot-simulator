extends SceneTree


func _initialize() -> void:
	call_deferred("run_checks")


func run_checks() -> void:
	var packed := load("res://scenes/main.tscn") as PackedScene
	assert(packed != null, "main scene must load")
	var simulator := packed.instantiate()
	root.add_child(simulator)
	await process_frame
	var course := simulator.get_node("World/Course") as GridMap
	if not _check(course != null, "manual GridMap must be present"):
		return
	var start_cell := course.local_to_map(course.to_local(simulator.vehicle.global_position))
	if not _check(start_cell == Vector3i(4, 0, 5) and course.get_cell_item(start_cell) == CourseData.TILE_NAMES.find("D"), "vehicle must start centered on the lower straight road tile"):
		return
	if not _check(course.get_used_cells().size() == 41, "assembly must occupy 41 cells"):
		return
	var actual_inventory := {}
	for cell: Vector3i in course.get_used_cells():
		var tile_name: String = CourseData.TILE_NAMES[course.get_cell_item(cell)]
		actual_inventory[tile_name] = int(actual_inventory.get(tile_name, 0)) + 1
	if not _check(actual_inventory == CourseData.INVENTORY_TILE_COUNTS, "manual tile locations must match the printed 41-panel inventory"):
		return
	if not _check(course.cell_size.is_equal_approx(Vector3(0.9, 0.003, 0.9)), "panel pitch must be 900 mm with 3 mm substrate"):
		return
	if not _check(course.mesh_library != null and course.mesh_library.get_item_list().size() == 16, "all 16 panel types must be paintable"):
		return
	for item_id: int in course.mesh_library.get_item_list():
		var tile_mesh: Mesh = course.mesh_library.get_item_mesh(item_id)
		var tile_material := tile_mesh.surface_get_material(0) as ShaderMaterial
		if not _check(tile_material != null and tile_material.get_shader_parameter("albedo_tex") != null, "every tile must have its manual artwork"):
			return
	if not _check(is_equal_approx(course.cell_size.x * 11.0, 9.9) and is_equal_approx(course.cell_size.z * 6.0, 5.4), "assembly bounds must be 9.9 x 5.4 m"):
		return
	var cameras: Array[String] = [
		"World/Vehicle/SensorRig/Viewport_Left",
		"World/Vehicle/SensorRig/Viewport_Center",
		"World/Vehicle/SensorRig/Viewport_Right",
	]
	for path in cameras:
		var viewport := simulator.get_node(path) as SubViewport
		if not _check(viewport.size == Vector2i(640, 400), "%s must be 640x400" % path):
			return
	if not _check(is_equal_approx(simulator.camera_mount_transforms[0].origin.x, -0.029) and is_equal_approx(simulator.camera_mount_transforms[2].origin.x, 0.029), "outer cameras must keep the derived 58 mm baseline"):
		return
	if not _check(is_equal_approx(simulator.camera_mount_transforms[1].origin.y, 0.09900903), "center-camera height must use the saved working-run calibration"):
		return
	for mesh: GeometryInstance3D in simulator.vehicle.find_children("*", "GeometryInstance3D", true, false):
		if not _check(mesh.layers == 2, "vehicle geometry must be excluded from its own camera feeds: " + str(mesh.name)):
			return
	for camera: Camera3D in [simulator.camera_left, simulator.camera_center, simulator.camera_right]:
		if not _check(not camera.get_cull_mask_value(2), "sensor cameras must exclude vehicle render layer"):
			return
		if not _check(camera.projection == Camera3D.PROJECTION_FRUSTUM and is_zero_approx(camera.h_offset) and is_zero_approx(camera.v_offset), "principal point must use an off-axis frustum without translating the lens"):
			return
		if not _check(simulator.camera_output_viewports.has(camera.name), "each sensor must have its calibrated lens output"):
			return
	if not _check(is_zero_approx(simulator.track_surface_height(1.2, 2.7)), "the recorded venue has a flat start straight"):
		return
	simulator.hill_enabled = true # ramp kinematics stay covered
	simulator.vehicle.global_position = Vector3(1.35, 0, -1.8)
	if not _check(is_zero_approx(simulator.track_forward_slope(Vector3.RIGHT)), "flat top straight must not inherit the ramp pitch"):
		return
	simulator.vehicle.global_position = Vector3(1.2, 0, 2.7)
	if not _check(simulator.track_forward_slope(Vector3.RIGHT) > 0.05 and simulator.track_forward_slope(Vector3.LEFT) < -0.05, "axle contact pitch must follow the physical ramp in both directions"):
		return
	simulator._sync_sensor_transforms()
	if not _check(simulator.camera_center.global_transform.is_equal_approx(simulator.camera_rig.global_transform * simulator.camera_mount_transforms[1]), "camera transforms must follow vehicle movement between sensor captures"):
		return
	simulator.start_position()
	var vehicle_footprint := simulator.get_node("World/Vehicle/VehicleFootprint") as CollisionShape3D
	if not _check(is_equal_approx((vehicle_footprint.shape as BoxShape3D).size.x, 0.1776), "vehicle outer width must match 177.6 mm"):
		return
	var tunnel: Node3D = simulator.get_node("World/CompetitionTunnel")
	var walls := tunnel.find_children("Wall_*", "StaticBody3D", false, false)
	var wall_shape: CollisionShape3D = _first_collision_shape(walls[0]) if not walls.is_empty() else null
	if not _check(wall_shape != null and is_equal_approx((wall_shape.shape as BoxShape3D).size.y, 0.30), "tunnel walls must be 300 mm solid boards"):
		return
	# The lane through the U-turn must stay clear for the 177.6 mm car.
	var space: PhysicsDirectSpaceState3D = simulator.get_world_3d().direct_space_state
	await physics_frame
	var probe := PhysicsShapeQueryParameters3D.new()
	var footprint := BoxShape3D.new()
	footprint.size = Vector3(0.19, 0.06, 0.02)
	probe.shape = footprint
	probe.collision_mask = 4
	var gym := preload("res://scripts/gym_world.gd")
	for i in 13:
		var angle := PI * i / 12.0
		var at := gym.TUNNEL_CENTER + Vector2(cos(angle), sin(angle)) * gym.TUNNEL_RADIUS_M
		probe.transform = Transform3D(Basis(Vector3.UP, -angle), Vector3(at.x, 0.075, at.y))
		if not _check(space.intersect_shape(probe).is_empty() and gym.in_tunnel(Vector3(at.x, 0, at.y)), "tunnel lane must be open at %d degrees" % (i * 15)):
			return
	for wall_name: String in ["WallNorth", "WallWest", "WallEast"]:
		if not _check(simulator.get_node_or_null("World/Gym/" + wall_name) != null, "gym walls must exist"):
			return
	if not _check(simulator.mirror_cameras.size() == 3, "each sensor camera must have a floor-reflection twin"):
		return
	var cube_shape := _first_collision_shape(simulator.get_node("World/Obstacles/ObstacleCube_150mm"))
	if not _check(cube_shape != null and (cube_shape.shape as BoxShape3D).size.is_equal_approx(Vector3(0.15, 0.15, 0.15)), "obstacle cube must be 150 mm per side"):
		return
	if not _check(simulator.get_node("World/Obstacles/StartingLightBody_80x160mm") != null, "starting light must be present"):
		return
	if not _check(simulator.get_node("World/Obstacles/StartingLightBody_80x160mm/LightShield_70x130x40mm") != null, "light shield must match the manual"):
		return
	var start_body_shape := _first_collision_shape(simulator.get_node("World/Obstacles/StartingLightBody_80x160mm"))
	if not _check(start_body_shape != null and (start_body_shape.shape as BoxShape3D).size.is_equal_approx(Vector3(0.08, 0.16, 0.04)), "starting-light body must be 80 x 160 mm"):
		return
	var sign_shape := _first_collision_shape(simulator.get_node("World/Obstacles/PitSign_320x130mm"))
	if not _check(sign_shape != null and is_equal_approx((sign_shape.shape as BoxShape3D).size.x, 0.32) and is_equal_approx((sign_shape.shape as BoxShape3D).size.y, 0.13), "pit sign must be 320 x 130 mm"):
		return
	if not _check(simulator.lidar_ray_count == 507, "LiDAR must cast 0.71 degree steps"):
		return
	simulator.cast_lidar_rays()
	var samples: int = simulator.lidar_ranges_mm.size()
	if not _check(samples > 0 and samples <= 507 and simulator.lidar_angles_deg.size() == samples, "LiDAR arrays must hold only returns, with matching lengths"):
		return
	if not _check(simulator.lidar_angles_deg[0] >= 0.0 and simulator.lidar_angles_deg[samples - 1] < 360.0 and simulator.lidar_angles_deg[samples - 1] > simulator.lidar_angles_deg[0], "LiDAR angles must ascend within one circle"):
		return
	if not _check(simulator.calibration_label.text.contains("TRACK") and simulator.calibration_label.text.contains("TUNNEL") and simulator.calibration_label.text.contains("SENSORS"), "track, tunnel, and sensor dimension summaries must be displayed"):
		return
	if not await _check_type1(simulator):
		return
	print("SMOKE_TEST_OK cells=41 tile=900x900mm library=16 cameras=3x640x400 lidar=507")
	simulator.queue_free()
	await process_frame
	quit(0)


func _check_type1(simulator: Node) -> bool:
	var ui: SimulatorDashboard = simulator.dashboard
	if not _check(simulator.track_name == "gym" and ui.track_select.item_count == 2 and ui.light_select.item_count == 2, "the gym must stay the default of two tracks and two light levels"):
		return false
	var gym_start: Vector3 = simulator.vehicle.global_position
	var type1 := preload("res://scripts/type1_track.gd")
	ui.track_select.item_selected.emit(1)
	await physics_frame
	await physics_frame
	var on_mat: Vector3 = simulator.vehicle.global_position - simulator.TYPE1_ORIGIN
	if not _check(simulator.track_name == "type1" and absf(on_mat.x) < type1.MAT_SIZE.x * 0.5 and absf(on_mat.z) < type1.MAT_SIZE.y * 0.5, "choosing the TYPE-1 mat must put the car on it"):
		return false
	if not _check(simulator.get_node("World/Type1Track").visible and not simulator.get_node("World/Gym").visible and not simulator.course.visible, "only the chosen track may be drawn"):
		return false
	simulator.cast_lidar_rays()
	if not _check(simulator.lidar_ranges_mm.is_empty(), "the TYPE-1 mat has only floor tape, so the LiDAR must see nothing"):
		return false
	if not _check(simulator.calibration_label.text.contains("TYPE-1") and ui.lights_button.disabled, "the setup tab must describe the chosen track"):
		return false
	var floor_material: ShaderMaterial = (simulator.get_node("World/Type1Track/Mat") as MeshInstance3D).material_override
	if not _check(is_equal_approx(simulator.motor_speed_mps(3.0), 0.198) and is_equal_approx(simulator.motor_speed_mps(-6.0), -0.325) and is_equal_approx(simulator.motor_speed_mps(10.0), 0.513), "motor values must give the measured speeds"):
		return false
	ui.light_select.item_selected.emit(1)
	if not _check(simulator.light_name == "weak" and floor_material.get_shader_parameter("light") < 1.0, "weak light must darken the track"):
		return false
	ui.light_select.item_selected.emit(0)
	ui.track_select.item_selected.emit(0)
	if not _check(floor_material.get_shader_parameter("light") == 1.0 and simulator.vehicle.global_position.is_equal_approx(gym_start) and simulator.course.visible and not ui.lights_button.disabled, "the gym must come back unchanged"):
		return false
	return true


func _check(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("SMOKE_TEST_FAILED: %s" % message)
	quit(1)
	return false


func _first_collision_shape(node: Node) -> CollisionShape3D:
	for child: Node in node.get_children():
		if child is CollisionShape3D:
			return child as CollisionShape3D
	return null
