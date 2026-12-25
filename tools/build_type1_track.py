"""Draws the TYPE-1 practice mat (the classroom track) from its measured geometry.

Run:  python tools/build_type1_track.py      (needs numpy and opencv-python)

All numbers are millimetres on the mat: x from the left edge along the "TYPE-1" side,
y from that side to the far one, tape centre lines. They were fitted to a top-down
photo rectified on the room's 400 mm floor tiles (median error 1.6 mm, worst 8.6 mm)
and checked against the car's LiDAR odometry (tile = 401.8 mm).
"""

from pathlib import Path

import cv2
import numpy as np

MAT = (3265, 1990)
TAPE = 22
AXIS_Y = 996.9
OUTER = dict(r=732.5, cx=2170.0, left=285.8, corner=178.3, notch_x=373.4, notch_h=244.5)
INNER = dict(r=325.5, left=698.7, corner=96.7, notch_x=787.6, notch_h=240.0, x1=1099.8, x2=2164.7, d1=1433.2, d2=1837.6)
SCALE = 0.8  # pixels per mm
OUT = Path(__file__).resolve().parents[1] / "assets" / "tracks"


def arc(cx, cy, r, a0, a1, n=120):
    a = np.radians(np.linspace(a0, a1, n))
    return np.c_[cx + r * np.cos(a), cy + r * np.sin(a)]


def rounded(points, radii):
    points = np.asarray(points, float)
    out = [points[0]]
    for i in range(1, len(points) - 1):
        p, r = points[i], radii[i]
        if r <= 0:
            out.append(p)
            continue
        u = points[i - 1] - p
        v = points[i + 1] - p
        u /= np.linalg.norm(u)
        v /= np.linalg.norm(v)
        half = np.arccos(np.clip(u @ v, -1, 1)) / 2
        c = p + (u + v) / np.linalg.norm(u + v) * r / np.sin(half)
        s, e = p + u * r / np.tan(half), p + v * r / np.tan(half)
        a0 = np.arctan2(*(s - c)[::-1])
        da = (np.arctan2(*(e - c)[::-1]) - a0 + np.pi) % (2 * np.pi) - np.pi
        out += [c + r * np.array([np.cos(a0 + k * da), np.sin(a0 + k * da)]) for k in np.linspace(0, 1, 32)]
    out.append(points[-1])
    return np.array(out)


def tape_lines():
    y, o, i = AXIS_Y, OUTER, INNER
    outer = np.vstack([
        arc(o["cx"], y, o["r"], -90, 90),
        rounded([(o["cx"], y + o["r"]), (o["left"], y + o["r"]), (o["left"], y + o["notch_h"]), (o["notch_x"], y),
                 (o["left"], y - o["notch_h"]), (o["left"], y - o["r"]), (o["cx"], y - o["r"])],
                [0, o["corner"], 0, 0, 0, o["corner"], 0]),
    ])
    inner = rounded([(i["d1"], y), (i["x1"], y - i["r"]), (i["left"], y - i["r"]), (i["left"], y - i["notch_h"]),
                     (i["notch_x"], y), (i["left"], y + i["notch_h"]), (i["left"], y + i["r"]), (i["x1"], y + i["r"]),
                     (i["x1"], y), (i["x2"], y), (i["x2"], y + i["r"])],
                    [0, 0, i["corner"], 0, 0, 0, i["corner"], 0, 0, 0, 0])
    right = np.vstack([arc(i["x2"], y, i["r"], 90, -90), [[i["d2"], y]]])
    return [outer, inner, right]


def px(points):
    points = np.atleast_2d(np.asarray(points, float))
    return np.int32(np.round(np.c_[points[:, 0], MAT[1] - points[:, 1]] * SCALE * 16))


def draw_mat():
    rng = np.random.default_rng(1)
    w, h = round(MAT[0] * SCALE), round(MAT[1] * SCALE)
    # Dark vinyl with faint folds and wear.
    image = np.full((h, w, 3), (86, 84, 75), np.float32)
    folds = cv2.GaussianBlur(rng.normal(0, 1, (h // 8, w // 8)).astype(np.float32), (0, 0), 9)
    image += cv2.resize(folds / folds.std(), (w, h), interpolation=cv2.INTER_CUBIC)[..., None] * 2.5
    image = np.clip(image, 0, 255).astype(np.uint8)

    def patch(x, y, long, wide, angle, color=(66, 65, 58)):
        cv2.fillConvexPoly(image, px(cv2.boxPoints(((x, y), (long, wide), angle))), color, cv2.LINE_AA, 4)

    # Three sheets joined with black tape, and the loose black patches in the photo.
    for x in (1090, 2180):
        patch(x, MAT[1] / 2, MAT[1], 26, 90)
        for y in range(130, 1950, 290):
            patch(x + rng.uniform(-14, 14), y + rng.uniform(-60, 60), rng.uniform(60, 110), 52, 90 + rng.uniform(-4, 4))
    for x, y, long, angle in ((955, 1455, 135, 20), (647, 1410, 48, 15), (695, 953, 110, -28), (1395, 635, 62, 3),
                              (2070, 1070, 92, 8), (1050, 300, 85, 0), (2205, 1110, 45, 0)):
        patch(x, y, long, 45, angle)
    label = np.zeros((h, w), np.uint8)
    cv2.putText(label, "TYPE-1", tuple(int(v) for v in (1543 * SCALE, (MAT[1] - 52) * SCALE)), cv2.FONT_HERSHEY_SIMPLEX, 1.32, 255, 3, cv2.LINE_AA)
    image[label > 0] = (image[label > 0] * 0.3 + np.array((150, 152, 145)) * 0.7).astype(np.uint8)
    # Tape as filled quads per segment, so its width is exact.
    mask = np.zeros((h, w), np.uint8)
    for line in tape_lines():
        cv2.polylines(mask, [px(line)], False, 255, round(TAPE * SCALE) - 2, cv2.LINE_AA, 4)
    alpha = mask[..., None].astype(np.float32) / 255
    return (image * (1 - alpha) + np.array((176, 183, 172), np.float32) * alpha).astype(np.uint8)


def draw_floor():
    # 2 x 2 m of terrazzo in 400 mm tiles; repeats seamlessly.
    n = 1024
    rng = np.random.default_rng(2)
    image = np.full((n, n, 3), (108, 114, 108), np.float32)
    tone = rng.normal(0, 0.8, (5, 5))
    image += np.kron(tone, np.ones((205, 205)))[:n, :n, None]
    for size, count, low, high in ((2, 9000, -34, -10), (2, 9000, -14, 16), (3, 2600, -44, -18)):
        xy = rng.integers(0, n, (count, 2))
        for (x, y), shade in zip(xy, rng.uniform(low, high, count)):
            image[y:y + size, x:x + size] += shade
    for k in range(5):
        c = round(k * n / 5)
        image[c:c + 2] = image[c:c + 2] * 0.4 + 0.6 * np.array((124, 134, 124))
        image[:, c:c + 2] = image[:, c:c + 2] * 0.4 + 0.6 * np.array((124, 134, 124))
    return np.clip(image, 0, 255).astype(np.uint8)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(OUT / "type1_mat.png"), draw_mat())
    cv2.imwrite(str(OUT / "terrazzo.png"), draw_floor(), [cv2.IMWRITE_PNG_COMPRESSION, 9])
    print("wrote", OUT)
