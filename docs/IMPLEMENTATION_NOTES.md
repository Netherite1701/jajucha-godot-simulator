# Implementation notes and dimension register

## Directly documented dimensions

| Item | Value | Source |
|---|---:|---|
| Track panel | 900 × 900 × 3 mm | 2026 track-construction manual, p. 1 (900 mm sides; 3T foamboard) |
| Assembled footprint | 9.9 × 5.4 m | same, p. 1 |
| Panel inventory | 41 panels | same, p. 1 |
| Raised block | 900 × 900 × 100 mm | same, p. 3 |
| Tunnel upper sheet | 260 mm long sides; 98 mm short side | same, p. 6 |
| Tunnel portal | 390 mm wide × 220 mm high | same, p. 6 |
| Pit sign | 320 × 130 mm | competition manual, p. 19 |
| Starting-light sign/body | 80 × 160 mm | track manual, p. 4 |
| Light shield | 70 × 130 × 40 mm | same, p. 4 |
| Obstacle cube | 150 mm per side | competition manual, p. 19 |

The competition track diagram is an illustration rather than a surveyed set of
world coordinates. The construction manual's assembled drawing is laid on an
11-column by 6-row grid of 900 mm cells, leaving empty cells. Its visible board
art is used as the cell textures, with the editorial panel-ID letters removed
from the road surfaces. The UI preserves the 9.9 × 5.4 m documented
footprint and calls out that the full route geometry is reconstructed. The car
spawns at the center of the lower straight's D panel (GridMap cell 4, 0, 5),
pointed along the road.

Repeated panel types use one canonical artwork texture and per-cell quarter
turns recovered from their orientations in the p. 2 assembly drawing. This
keeps the lane markings aligned where adjacent road pieces meet.

The two 900 × 900 × 100 mm slope blocks are modeled with a 900 mm run and a
100 mm rise, derived from the square block cut into a triangular slope. The
tunnel is modeled with the documented 390 × 220 mm portal and 5 mm material.
Its 260 × 98 mm upper-sheet shape is represented as four adjacent roof strips;
the 260 mm dimension along the passage is an orientation reconstruction.

## Panel-count check

The manual's inventory (p. 1) and assembly drawing (p. 2) both show I=1 and
J=5, totaling 41 panels (see `docs/manual/track-build-manual.md`).
`INVENTORY_TILE_COUNTS` in `scripts/course_data.gd` matches. An earlier note
claimed the inventory and assembly disagreed (I=1/J=5 versus I=2/J=4); that was
a misreading and there is no conflict.

## Vehicle and sensors

| Parameter | Project value | Evidence/status |
|---|---:|---|
| Camera resolution | 640 × 400 pixels | archived Jajucha manual and project calibration |
| Center camera K | fx=310.70, fy=309.58, cx=309.52, cy=222.31 px | saved calibration in `jajucha_code/config/bev_center.json` |
| Center distortion | `[0.084568, -0.072728, -0.000606, 0.004212, 0.0]` | same calibration file |
| Outer cameras | copies of center K/distortion | provisional; no independent calibration supplied |
| Optical height | 99.009 mm | archived working-run calibration |
| Camera bar, lower edge | 75 mm | dimension sketch; this is the bar, not the lens. Frames on the TYPE-1 mat put the lens at 97-98 mm |
| Outer-camera baseline | 58 mm | twice the 29.0 mm lens spacing the owner measured on the camera bar |
| Vehicle width | 177.6 mm | measured from supplied photo |
| Tire width | 27 mm | measured from supplied photo |
| Camera front setback | 53 mm | annotated photo measurement |
| LiDAR front setback | 117 mm | 64 mm behind the camera, fitted to two runs on the TYPE-1 mat; was 150 mm |
| LiDAR minimum range | 50 mm | archived manual/interface notes |
| LiDAR maximum range | 12 m | archived manual/interface notes |
| LiDAR rays per turn | 507 (0.71 deg), no-return rays omitted | step measured from real run logs |
| LiDAR height | 75 mm | provisional photo estimate |

Steering follows the car manual (2 degrees per unit, +/-20 degrees). Two real
runs with LiDAR (2026-12-24, scan-matching odometry) fit an effective wheelbase
of 0.144 m, a turning radius of about 0.37 m at full lock. Commands take effect
after 0.15 s. Lane-line geometry in the same runs puts the camera horizon at row
218 and its height near 0.105 m, which supports the 0.099 m calibration.
Wheel diameter is 65 mm in the manual (p. 284); the 80 mm mesh is visual only.
The lap controller was rewritten and retuned for this steering and the new
visuals (2026-12-24). Full camera laps in this scene take 75-90 s; three of four
completed attempts finished and one stalled in the last S-bends.
Those stalls came from the simulator: it gave controllers only about 5 images per
simulated second. Since that was fixed (see Motion and protocol), all five gym laps
finished, in 53-57 s.

Wheelbase (initially 183 mm), chassis length (initially 252 mm), exact body
depth, tire diameter (initially 80 mm visually), front-edge-to-rear-axle
translation, steering limit, dynamic response, left/right image calibration,
and the 75/99 mm camera height disagreement remain unconfirmed. Edit the
simulator's `calibration.json` where a parameter is explicitly represented;
edit `scripts/main.gd` for procedural mesh sizes and control limits.

The center camera uses an off-axis frustum to place its principal point
without translating the optical center in world space. The sensor-output
shader applies the saved Brown-Conrady radial and tangential lens model and
the small fx/fy difference. The supplied controller then performs its own
OpenCV undistortion on this simulated raw image. Vehicle meshes render on a
separate layer excluded from all three sensor cameras, and camera transforms
follow vehicle motion every physics tick. Outer stereo images
are synchronized but are not rectified against an independently measured
extrinsic pair. The block matcher returns approximate gray range and an
explicit validity mask; its brightness transfer is not an empirical device
calibration.

## Motion and protocol

The vehicle uses a controlled bicycle model. Wheels are visual, tire dynamics
are not simulated, and ramp contact follows a simple grade model. Requested
speed follows the real car where it was measured (LiDAR odometry of four runs, 2026-12-24):
0.198 m/s at motor 3, 0.249 at 4 and 0.325 at 6. Above 7 it is the supplied controller's
0.0513 m/s per unit, capped at 0.6156 m/s; the few samples at motor 10 suggest the car is
faster there.

Godot advances motion at 40 Hz and sends sensor bundles at 20 Hz
over `127.0.0.1:8765`. Messages have a four-byte network-order length followed
by UTF-8 JSON. Images are raw RGB in base64, and only
those the controller asks for are sent (stereo depth is computed on request as well).
Packing all of them as PNG had cut the real rate to about 5 images per simulated second,
against a control loop of about 25 per second on the car. LiDAR angles and ranges are
plain arrays. The driving controller uses rendered sensor inputs and static
calibration. Diagnostic packets also carry vehicle pose for recording and
verification; the controller does not read that pose, course coordinates,
or obstacle locations. The
controller's `time.sleep`, `time.perf_counter`, and `time.monotonic` are tied
to simulation time. Invalid packets and a controller disconnect stop output.

The user-supplied controller calls `camera.get_image("center")`,
`camera.show_image(...)`, and `control.set_motor(left, right, speed)`. The
bridge also exposes depth and LiDAR for other compatible controllers. The
lap monitor records an entire attempt and requires ordered checkpoints
around the course before accepting a return to the starting pose. It writes
the measured result in each run's `result.json`; a partial drive is not a lap.
Hidden-tunnel planning, competition scoring, physical speed matching, and
actual stereo calibration are not validated by a circuit in this scene.

## Camera pipeline investigation (2026-10-25)

Local-only evidence, not in the public repo: archived under
`release/evidence-archive/from-cleanup-2026-11-13/`
(`camera-reconciliation-2026-10-25/RECONCILIATION.md`,
`camera-diagnosis-2026-10-25/`, `fullcamera-run-20261025T231211/`).

Dark frames in the full-camera run were first attributed to the road leaving
the field of view. A controlled reproduction contradicted that. At the saved
checkpoint-07 pose (x=3.738 m, z=2.76651 m, yaw=-89.63914 deg) a stationary
capture showed clear road; moving the vehicle 55 mm forward without updating the
sensor camera reproduced the dark rectangle, and hiding the vehicle removed it
(`camera-diagnosis-2026-10-25/lagging_camera.png` and
`lagging_camera_no_vehicle.png`).

Causes and fixes:

- Chassis meshes used render layer 1 while the sensor cameras excluded layer 2;
  physics collision layers do not set mesh render layers. Vehicle geometry now
  uses layer 2, excluded from the sensor cameras.
- Cameras below SubViewport nodes need explicit world transforms. They were
  updated only at sensor capture, so the vehicle moved ahead between captures
  (as of 2026-10-25: 10 Hz capture, 40 Hz motion; later work used a 20 Hz
  sensor cadence). Transforms are now synchronized after every physics move.
- Camera `h_offset`/`v_offset` translate the camera in space, so they were wrong
  for principal-point shifts. An off-axis frustum now supplies the shift, and a
  sensor-output shader applies the radial/tangential lens model so the user's
  OpenCV undistortion receives a simulated raw image.
- Ramp lane panels are lifted by their 3 mm thickness above the wedge to avoid
  depth-buffer z-fighting.

Per-attempt `run_<timestamp>/` folders hold captures, commands, and trajectory
data; the lap runner reports the outcome in `result.json` and requires the whole
ordered circuit before reporting success.

## Gym world, reflections and camera effects

- `scripts/gym_world.gd` rebuilds the practice gym of the recorded runs: hall walls from LiDAR, heights from camera frames, colours sampled from the frames. Fixtures are approximations.
- The tunnel is the U-turn at the bottom-left of the course (0.42 m wide, 0.30 m walls, dark, no lane lines inside). The track-build manual's drawing differs (220 mm high).
- The hill is off (`calibration.json` `track.hill_enabled`), because the recorded venue had a flat start straight.
- Floor reflections are planar: each sensor camera has a half-size mirrored twin (`_build_reflections`, `assets/shaders/reflective_floor.gdshader`).
- Auto exposure, noise and motion blur are applied by the lens shader (`calibration.json` `camera_effects`).

## TYPE-1 mat

The practice mat of the 2026-12-24 strong/weak light recordings. Choose it above the track
view, or start with `-- --track=type1 --light=weak`. The gym stays the default.

- Only the floor and its tape are modelled. The room's walls and furniture are left out on
  purpose, so the LiDAR returns nothing there.
- The lines come from one top-down photo, rectified on the 400 mm floor tiles. Against the
  photo they are off by 1.6 mm (median) and 8.6 mm at worst. Size check: LiDAR odometry of
  the same runs gives 401.8 mm per tile, so the scale is good to about 1-2 %.
- `tools/build_type1_track.py` holds every line in millimetres and draws
  `assets/tracks/type1_mat.png`.
- Mat 3.27 x 1.99 m, tape 22 mm, lane 407 mm between tape centres, outer loop
  2.62 x 1.47 m, big curve radius 732.5 mm outside and 325.5 mm inside.
- Light: "weak" is 0.88 of "strong". In the recordings the road was about 0.94 times as
  bright and the grain 1.28 times as strong, because daylight reached the room in both.
  The same factor is applied to the gym, where it was not measured.
- The real frames also show glare from windows on the mat. The simulator does not, because
  there is no room to reflect.
- **Run controller** starts `python_bridge/jepa_driver.py` here, the driver from the real
  car; `notebooks/TYPE-1_Tape_Driver.ipynb` holds the same code. The only change is
  `IN_SIMULATOR`: an empty LiDAR scan is accepted in the simulator, never on the car.
- `jchm.camera.gridFront` follows the car manual, pp. 303-324. Its source was not available.
- Driver check: nine runs of 45-75 s (both lights, both directions, four start places)
  stayed inside the lane with all wheels. A lap takes about 33 s.
- The gym's lap controller is not tuned for this mat.
