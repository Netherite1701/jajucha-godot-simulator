import time

import cv2
import jchm
import numpy as np

SPEED = 3
STEER = 8                        # while backing up
STEER_MAX = 10
USUAL_TURN = 1                   # line straight across and nothing else to go by: +1 right, -1 left
STEER_STEP = 1.0                 # most the steering may change per image (about 20 per second)
LINE_AHEAD = 70                  # V[3] below this: a line is right in front, so back up
SLOW_MM, STOP_MM = 700, 350      # something ahead: slow to 2 / stop
HALF_WIDTH_MM = 170              # half the width of the path checked for obstacles
REAR_MM = 350                    # needs this much room to back up
BACK_S, BACK_MAX, BACK_WINDOW_S = 0.8, 7, 20
FORWARD_AFTER_BACK_S = 1.0
SCAN_AGE_S = 0.4
GIVE_UP_S = 6
IN_SIMULATOR = hasattr(jchm, "sim_time")      # its TYPE-1 mat has nothing around for the LiDAR to see
LOST_S = 3                       # keep rolling straight this long when the tape goes out of view


def tape_only(image):
    """White tape on black. Averages out camera grain and drops wide bright patches such as window glare."""
    gray = cv2.resize(cv2.cvtColor(image, cv2.COLOR_BGR2GRAY), (320, 200), interpolation=cv2.INTER_AREA)
    gray = cv2.GaussianBlur(gray.astype(np.float32), (0, 0), 1.5)
    around = cv2.blur(gray, (41, 41))
    mask = ((gray > 1.2 * around) & (gray - around > 8)).astype(np.uint8)
    mask[:105] = 0
    mask[cv2.dilate((gray > 200).astype(np.uint8), np.ones((11, 11), np.uint8)) > 0] = 0      # glare
    wide = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((13, 13), np.uint8))
    mask[cv2.dilate(wide, np.ones((9, 9), np.uint8)) > 0] = 0
    count, labels, stats, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    keep = np.zeros(count, np.uint8)
    for i in range(1, count):
        if stats[i, cv2.CC_STAT_AREA] >= 40 and stats[i, cv2.CC_STAT_WIDTH] >= 25:
            part = (labels == i).astype(np.uint8)
            tall, broad = stats[i, cv2.CC_STAT_HEIGHT], stats[i, cv2.CC_STAT_WIDTH]
            thick = 2 * cv2.distanceTransform(part, cv2.DIST_L2, 3).max()
            blob = tall > broad and thick > 0.2 * tall      # an upright fat patch is a window reflection
            if not blob and (gray[part > 0] > 235).mean() < 0.3:      # so is mostly pure white
                keep[i] = 255
    return cv2.cvtColor(cv2.resize(keep[labels], (640, 400), interpolation=cv2.INTER_NEAREST), cv2.COLOR_GRAY2BGR)


def lane_in_view(V, L, R):
    """Only tape near the car counts; marks far away on a plain floor do not."""
    return min(V) < 115 or min(L[1], L[2], R[1], R[2]) < 315


def lane_choice(V, L, R, turn, usual=USUAL_TURN):
    """(steer, direction, turn). direction is +1 forward or -1 back; steer is a smooth value.

    turn is the way out when a line crosses in front: +1 right, -1 left, 0 not known. It is remembered
    between images, so glare hiding part of the line cannot flip it.
    """
    V = np.asarray(V, dtype=float)
    raw = V
    if (V < 35).sum() < 4:
        V = np.where(V < 35, 201, V)                  # a real line is seen further away first; this is a floor patch
    beside = [V[j] - V[3] for j in (2, 4) if V[j] < 190] or [(V[j] - V[3]) / 2 for j in (1, 5) if V[j] < 190]
    if V[3] < 190 and (not beside or min(beside) > 45):
        V = np.where(np.arange(7) == 3, 201, V)       # nearer than the line beside it, or alone: a spot on the floor
    column = np.flatnonzero(V < 190)              # gridFront gives about 200 where it sees no line
    slopes = [(V[j] - V[i]) / (j - i) for i in column for j in column if j > i]
    ahead = V[3]                                  # only a line crossing the middle counts as ahead
    if ahead >= 190:                              # glare may hide the middle: carry the line on from either side
        for a, b in ((V[2], V[1]), (V[4], V[5])):
            if max(a, b) < 190 and -25 <= a - b <= 45 and abs(a - b) >= 8:      # flat: the island, not the lane
                ahead = min(ahead, max(LINE_AHEAD + 1, 2 * a - b))
    near = lambda value, start, span: min(1.0, max(0.0, (start - value) / span))
    bend = near(ahead, 140, 45)
    if bend == 0:
        turn = 0
    elif len(slopes) >= 3 and abs(np.median(slopes)) > (6 if turn == 0 else 12):
        turn = 1 if np.median(slopes) > 0 else -1  # the line is nearer on the left: go right
    elif turn == 0:
        turn = usual
    if V[3] < LINE_AHEAD:
        return -STEER * turn, -1, turn             # backing up turns the nose the other way

    def drift(row, columns):                      # how close a side line is; columns run from the middle outwards
        out = [v for k, v in enumerate(columns, 1) if 80 * k > row[2]]
        beside_car = near(row[2], 230, 130) if out and max(out) < 55 else 0        # a real line gets nearer outwards
        return max(6 * near(row[1], 180, 120), 8 * beside_car)

    side = drift(L, raw[2::-1]) - drift(R, raw[4:])                 # drifting towards a side line
    if turn:
        side = bend * STEER_MAX * turn + (1 - bend) * side
    return min(STEER_MAX, max(-STEER_MAX, side)), 1, turn


def nearest(x, y, forward):
    """Distance (mm) to the nearest thing in the car's path; needs 3 points so noise is ignored."""
    ahead = y if forward else -y
    hits = np.sort(ahead[(ahead > 0) & (np.abs(x) < HALF_WIDTH_MM)])
    return float(hits[2]) if hits.size >= 3 else float("inf")


def careful_drive():
    (V, L, R), _ = jchm.camera.gridFront(np.zeros((400, 640, 3), np.uint8))
    if min(min(V), min(L), min(R)) < 100:
        return "gridFront reads an empty image as a close line: V %s L %s R %s" % (list(V), list(L), list(R))
    recent, last_scan, scan_at = [], None, 0.0
    now = time.monotonic()
    moved_at, back_until, forward_until, back_times, why = now, 0.0, 0.0, [], None
    lane_at = now                      # when lane tape was last in view
    turn, wheel, sent = 0, 0.0, 0      # smoothed steering, and the whole number last sent
    heading, votes, looks, before = 0.0, 0, 0, now      # which way round the track: see usual below
    while True:
        image = jchm.camera.get_image('center')
        theta, dist = (np.asarray(v, dtype=float).ravel() for v in jchm.lidar.get_lidar())
        now = time.monotonic()
        steer, speed, reason = 0, 0, None
        passed, before = min(0.2, now - before), now

        good = np.isfinite(theta) & np.isfinite(dist) & (dist > 60)
        if last_scan is None or not np.array_equal(dist, last_scan):
            last_scan, scan_at = dist, now
        rad = np.radians(theta[good])
        x, y = dist[good] * np.sin(rad), dist[good] * np.cos(rad)
        front, rear = nearest(x, y, True), nearest(x, y, False)

        if image is None:
            reason = "no camera image"
        elif (good.sum() < 30 or now - scan_at > SCAN_AGE_S) and not (IN_SIMULATOR and not good.any()):
            reason = "no fresh LiDAR scan"
        else:
            mask = tape_only(image)
            if mask.any():
                (V, L, R), _ = jchm.camera.gridFront(mask)
                recent.append([float(v) for v in list(V) + list(L) + list(R)])
            else:
                recent.append(None)
            recent = recent[-3:]
            seen = [r for r in recent if r is not None]
            m = np.median(seen, axis=0) if len(seen) >= 2 else None
            in_view = m is not None and lane_in_view(m[:7], m[7:10], m[10:13])
            if in_view:
                lane_at = now
            if now - lane_at > LOST_S:
                reason = "no lane tape near the car"
                heading, votes, looks = 0.0, 0, 0      # it may be put back facing the other way
            else:
                steer, way = 6 * (turn or (np.sign(wheel) if abs(wheel) >= 4 else 0)), 1      # out of view: keep turning
                if in_view:
                    if looks < 40:             # at the start: the outer line is on the left when the turns go right
                        looks += 1
                        votes += int(min(m[8], m[9]) < 300) - int(min(m[11], m[12]) < 300)
                    usual = np.sign(heading) if abs(heading) > 1.5 else np.sign(votes) or USUAL_TURN
                    steer, way, turn = lane_choice(m[:7], m[7:10], m[10:13], turn, int(usual))
                if now < back_until:
                    way = -1
                elif way < 0 and now < forward_until:
                    way, steer = 1, -steer        # just backed up: turn the nose the same way, going forward
                elif way < 0:
                    back_times = [t for t in back_times if now - t < BACK_WINDOW_S] + [now]
                    if len(back_times) > BACK_MAX:
                        why = "stuck: backed up %d times in %d s" % (BACK_MAX, BACK_WINDOW_S)
                        break
                    back_until, forward_until = now + BACK_S, now + BACK_S + FORWARD_AFTER_BACK_S
                if way > 0:
                    if front < STOP_MM:
                        reason = "something %.0f mm ahead" % front
                    else:
                        speed = 2 if front < SLOW_MM else SPEED
                elif rear < REAR_MM:
                    reason = "something %.0f mm behind" % rear
                else:
                    speed = -SPEED
        if reason:
            steer, speed = wheel, 0            # stop, but leave the wheels where they are
        wheel += min(STEER_STEP, max(-STEER_STEP, steer - wheel))
        if abs(wheel - sent) > 0.7:            # ignore changes too small to matter
            sent = int(round(wheel))
        jchm.control.set_motor(sent, sent, speed)
        # turned so far (radians, + is right), slowly forgotten: 5.13 cm/s per speed unit, 2 degrees per steering unit
        heading += passed * (speed * 0.0513 * np.tan(np.radians(2 * sent)) / 0.183 - heading / 60)
        if speed:
            moved_at = now
        elif now - moved_at > GIVE_UP_S:
            why = reason
            break
    return why


try:
    DRIVER_ENDED = careful_drive()
finally:
    jchm.control.set_motor(0, 0, 0)
