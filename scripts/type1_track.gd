extends RefCounted
## The TYPE-1 practice mat the 2026-12-24 light data was recorded on: tape on the floor,
## nothing around it, so the LiDAR gets no returns here.
## Positions are metres on the mat: x from its left edge, y from the "TYPE-1" side to the
## far one. The lines were measured from a top-down photo (tools/build_type1_track.py).

const GymWorld := preload("res://scripts/gym_world.gd")

const MAT_SIZE := Vector2(3.265, 1.990)
const LANE_WIDTH_M := 0.407 # between tape centre lines
const START := Vector2(1.373, 1.490) # rear axle, on the upper straight as in the recordings
const TILE_YAW := deg_to_rad(-42.57) # the 400 mm floor tiles against the mat
const TILE_CORNER := Vector2(1.257, -0.105)
const FLOOR_M := 24.0
# The real camera ran at a gain near 1.5 here (road at 85-100 of 255, visible grain).
# The surfaces are drawn as photographed and darkened by this for the car cameras.
const SENSOR_SCALE := 0.68
const SURROUNDINGS := Color8(72, 78, 74) # the room's median, before that gain


static func at(x: float, y: float, height := 0.0) -> Vector3:
	return Vector3(x - MAT_SIZE.x * 0.5, height, MAT_SIZE.y * 0.5 - y)


static func build(world: Node3D, origin: Vector3) -> void:
	var track := Node3D.new()
	track.name = "Type1Track"
	track.position = origin
	world.add_child(track)
	var tiles := _plane("TileFloor", Vector2(FLOOR_M, FLOOR_M))
	tiles.position = at(TILE_CORNER.x, TILE_CORNER.y, -0.0012)
	tiles.rotation.y = TILE_YAW
	track.add_child(tiles)
	track.add_child(_plane("Mat", MAT_SIZE))
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.collision_layer = 1
	ground.collision_mask = 0
	ground.position.y = -0.13
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(FLOOR_M, 0.10, FLOOR_M)
	collision.shape = shape
	ground.add_child(collision)
	track.add_child(ground)


static func _plane(label: String, size: Vector2) -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = size
	var visual := MeshInstance3D.new()
	visual.name = label
	visual.mesh = mesh
	visual.layers = GymWorld.FLOOR_LAYER
	return visual
