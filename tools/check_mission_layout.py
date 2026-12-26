#!/usr/bin/env python3
"""Independent re-check of MissionLayout presets and fixed mission positions.

Parses presets/constants straight out of scripts/mission_layout.gd and checks
them against assets/missions/lane_mask.png with numpy + OpenCV.

    python tools/check_mission_layout.py
"""
from __future__ import annotations

import math
import re
import sys
from collections import deque
from pathlib import Path

import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
GD_PATH = ROOT / "scripts" / "mission_layout.gd"
MASK_PATH = ROOT / "assets" / "missions" / "lane_mask.png"

BOARD_X0 = -4.5
BOARD_Z0 = -2.25
TILE = 0.9
SCALE = 0.005
CAR_HALF_WIDTH = 0.1776 * 0.5
CLEARANCE_M = 0.10
CUBE_HALF = 0.15 * 0.5
FLAG_OFFSET = 0.36
SENSOR_HALF_GAP = 0.30 * 0.5
START_Z = 2.70
ENTRY_Z = -1.80
GRID_NX = 361
GRID_NZ = 271
GRID_STEP = 0.01
GRID_X0 = 0.90
GRID_Z0 = -2.25

NUM = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"


def fail(msg: str) -> None:
    raise AssertionError(msg)


def extract_block(src: str, name: str) -> str:
    m = re.search(rf"const\s+{name}\b[^\n=]*=", src)
    if not m:
        fail(f"constant {name} not found in {GD_PATH.name}")
    i = m.end()
    while i < len(src) and src[i].isspace():
        i += 1
    if i >= len(src) or src[i] not in "[{":
        fail(f"constant {name} is not a bracketed block")
    open_c = src[i]
    close_c = "]" if open_c == "[" else "}"
    depth = 0
    in_str = False
    esc = False
    for j in range(i, len(src)):
        ch = src[j]
        if in_str:
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == '"':
                in_str = False
            continue
        if ch == '"':
            in_str = True
            continue
        if ch == open_c:
            depth += 1
        elif ch == close_c:
            depth -= 1
            if depth == 0:
                return src[i : j + 1]
    fail(f"unterminated block for {name}")


def parse_vec2_list(text: str) -> list[tuple[float, float]]:
    return [
        (float(a), float(b))
        for a, b in re.findall(rf"Vector2\(\s*({NUM})\s*,\s*({NUM})\s*\)", text)
    ]


def parse_vec3_list(text: str) -> list[tuple[float, float, float]]:
    return [
        (float(a), float(b), float(c))
        for a, b, c in re.findall(
            rf"Vector3\(\s*({NUM})\s*,\s*({NUM})\s*,\s*({NUM})\s*\)", text
        )
    ]


def parse_presets(src: str) -> dict[str, list[list[tuple[float, float]]]]:
    block = extract_block(src, "OBSTACLE_PRESETS")
    out: dict[str, list[list[tuple[float, float]]]] = {}
    for course in ("prelim", "final"):
        m = re.search(rf'"{course}"\s*:\s*', block)
        if not m:
            fail(f"OBSTACLE_PRESETS missing {course}")
        start = m.end()
        rest = block[start:]
        nxt = re.search(r'"(?:prelim|final)"\s*:', rest)
        seg = rest[: nxt.start()] if nxt else rest
        presets: list[list[tuple[float, float]]] = []
        for inner in re.finditer(r"\[([^\[\]]*)\]", seg, re.S):
            body = inner.group(1)
            if "Vector2" not in body:
                continue
            pts = parse_vec2_list(body)
            if pts:
                presets.append(pts)
        if len(presets) != 3:
            fail(f"{course}: expected 3 obstacle presets, parsed {len(presets)}")
        out[course] = presets
    return out


def parse_extra_sites(src: str) -> dict[int, list[tuple[int, int]]]:
    block = extract_block(src, "EXTRA_SITES")
    sites: dict[int, list[tuple[int, int]]] = {}
    for key, body in re.findall(r"(\d+)\s*:\s*\[([^\]]*)\]", block):
        cells = [
            (int(c), int(r))
            for c, r in re.findall(r"Vector2i\(\s*(-?\d+)\s*,\s*(-?\d+)\s*\)", body)
        ]
        if cells:
            sites[int(key)] = cells
    if sorted(sites) != [1, 2, 3, 4, 5]:
        fail(f"EXTRA_SITES keys parsed as {sorted(sites)}, expected 1..5")
    return sites


def cell_center(c: int, r: int) -> tuple[float, float]:
    return (
        BOARD_X0 + (c + 0.5) * TILE,
        BOARD_Z0 + (r + 0.5) * TILE,
    )


def cell_of(x: float, z: float) -> tuple[int, int]:
    return (
        int(math.floor((x - BOARD_X0) / TILE)),
        int(math.floor((z - BOARD_Z0) / TILE)),
    )


def mask_value(mask: np.ndarray, x: float, z: float) -> int:
    px = int(math.floor((x - BOARD_X0) / SCALE))
    py = int(math.floor((z - BOARD_Z0) / SCALE))
    if px < 0 or py < 0 or px >= mask.shape[1] or py >= mask.shape[0]:
        return 0
    return int(mask[py, px])


def footprint_values(mask: np.ndarray, x: float, z: float) -> np.ndarray:
    px0 = int(math.floor((x - CUBE_HALF - BOARD_X0) / SCALE))
    px1 = int(math.floor((x + CUBE_HALF - BOARD_X0) / SCALE))
    py0 = int(math.floor((z - CUBE_HALF - BOARD_Z0) / SCALE))
    py1 = int(math.floor((z + CUBE_HALF - BOARD_Z0) / SCALE))
    if px0 < 0 or py0 < 0 or px1 >= mask.shape[1] or py1 >= mask.shape[0]:
        return np.array([0], dtype=np.uint8)
    return mask[py0 : py1 + 1, px0 : px1 + 1]


def build_lane_grid(dist_m: np.ndarray, radius: float) -> np.ndarray:
    xs = GRID_X0 + np.arange(GRID_NX) * GRID_STEP
    zs = GRID_Z0 + np.arange(GRID_NZ) * GRID_STEP
    pxs = np.floor((xs - BOARD_X0) / SCALE + 1e-6).astype(int)
    pys = np.floor((zs - BOARD_Z0) / SCALE + 1e-6).astype(int)
    pxs = np.clip(pxs, 0, dist_m.shape[1] - 1)
    pys = np.clip(pys, 0, dist_m.shape[0] - 1)
    sampled = dist_m[np.ix_(pys, pxs)]
    return sampled >= radius


def blocked_grid(cubes: list[tuple[float, float]], radius: float) -> np.ndarray:
    xs = GRID_X0 + np.arange(GRID_NX) * GRID_STEP
    zs = GRID_Z0 + np.arange(GRID_NZ) * GRID_STEP
    blocked = np.zeros((GRID_NZ, GRID_NX), dtype=bool)
    for x, z in cubes:
        dx = np.maximum(np.abs(xs - x) - CUBE_HALF, 0.0)
        dz = np.maximum(np.abs(zs - z) - CUBE_HALF, 0.0)
        # (Nx, 1) + (1, Nz) -> transpose to (Nz, Nx)
        dist2 = dx[:, None] ** 2 + dz[None, :] ** 2
        blocked |= dist2.T <= radius * radius
    return blocked


def passable_grid(
    lane_ok: np.ndarray, cubes: list[tuple[float, float]], radius: float
) -> bool:
    walk = lane_ok & ~blocked_grid(cubes, radius)
    si, sj = 45, 45  # cell (6,0) centre (1.35, -1.80) on the 10 mm grid
    if not walk[sj, si]:
        return False
    visited = np.zeros_like(walk, dtype=bool)
    visited[sj, si] = True
    queue: deque[tuple[int, int]] = deque([(si, sj)])
    while queue:
        i, j = queue.popleft()
        if 270 <= i < 360 and 180 <= j < 270:  # reach cell (9,2)
            return True
        for ni, nj in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
            if ni < 0 or ni >= GRID_NX or nj < 0 or nj >= GRID_NZ:
                continue
            if visited[nj, ni] or not walk[nj, ni]:
                continue
            visited[nj, ni] = True
            queue.append((ni, nj))
    return False


def entry_line_blocks(cubes: list[tuple[float, float]]) -> bool:
    """True if a car driving straight along z = -1.80 would hit a cube."""
    reach = CUBE_HALF + CAR_HALF_WIDTH
    for x, z in cubes:
        if abs(z - ENTRY_Z) <= reach + 1e-9 and GRID_X0 <= x <= 4.5:
            return True
    return False


def main() -> int:
    src_raw = GD_PATH.read_text(encoding="utf-8")
    src = re.sub(r"#.*", "", src_raw)
    mask = cv2.imread(str(MASK_PATH), cv2.IMREAD_GRAYSCALE)
    if mask is None:
        print(f"FAIL: cannot read {MASK_PATH}", file=sys.stderr)
        return 1
    if mask.shape != (1080, 1980):
        print(f"FAIL: unexpected mask shape {mask.shape}", file=sys.stderr)
        return 1
    if not set(np.unique(mask)).issubset({0, 128, 255}):
        print("FAIL: mask has values outside {0,128,255}", file=sys.stderr)
        return 1
    dist_m = cv2.distanceTransform((mask == 255).astype(np.uint8), cv2.DIST_L2, 5) * SCALE
    radius = CAR_HALF_WIDTH + CLEARANCE_M
    lane_ok = build_lane_grid(dist_m, radius)
    checks = 0

    try:
        # ---- obstacle presets -------------------------------------------------
        presets = parse_presets(src)
        for course in ("prelim", "final"):
            for pi, pts in enumerate(presets[course]):
                if len(pts) < 2:
                    fail(f"{course}[{pi}]: too few cubes ({len(pts)})")
                if len({(round(x, 3), round(z, 3)) for x, z in pts}) != len(pts):
                    fail(f"{course}[{pi}]: duplicate cube positions")
                groups: dict[str, list[tuple[float, float]]] = {"A": [], "B": []}
                for ci, (x, z) in enumerate(pts):
                    vals = footprint_values(mask, x, z)
                    if np.any(vals == 128):
                        fail(f"{course}[{pi}] cube {ci} at ({x:.2f},{z:.2f}) touches painted line")
                    if np.any(vals != 255):
                        fail(f"{course}[{pi}] cube {ci} at ({x:.2f},{z:.2f}) leaves lane interior")
                    checks += 1
                    c, r = cell_of(x, z)
                    if not (0 <= r <= 1 and 6 <= c <= 9):
                        fail(f"{course}[{pi}] cube {ci} outside obstacle zone cell ({c},{r})")
                    if course == "prelim":
                        zone = "A"
                    else:
                        zone = "A" if c <= 7 else "B"
                    groups[zone].append((x, z))
                # No cube overlaps another cube.
                for a in range(len(pts)):
                    for b in range(a):
                        if math.hypot(pts[a][0] - pts[b][0], pts[a][1] - pts[b][1]) < 0.15:
                            fail(f"{course}[{pi}]: cubes {a} and {b} overlap")
                for zone, required in (("A", True), ("B", course == "final")):
                    if not required:
                        continue
                    if not groups[zone]:
                        fail(f"{course}[{pi}] zone {zone} has no cubes")
                    if not entry_line_blocks(groups[zone]):
                        fail(
                            f"{course}[{pi}] zone {zone}: a car can avoid every cube straight along the entry line"
                        )
                    checks += 1
                if not passable_grid(lane_ok, pts, radius):
                    fail(
                        f"{course}[{pi}] is NOT passable with {CLEARANCE_M:.2f} m clearance"
                    )
                checks += 1
                print(
                    f"PASS {course} preset {pi}: {len(pts)} cubes, clearance {CLEARANCE_M:.2f} m, entry line blocked"
                )

        # ---- fixed positions and candidate extra sites ------------------------
        m_start = re.search(
            rf"const\s+START_LIGHT_POSITION\b[^\n=]*=\s*Vector3\(\s*({NUM})\s*,\s*({NUM})\s*,\s*({NUM})\s*\)",
            src,
        )
        if not m_start:
            fail("START_LIGHT_POSITION Vector3 not parsed")
        sx, sy, sz = (float(v) for v in m_start.groups())
        if mask_value(mask, sx, sz) != 0:
            fail(f"start light at ({sx:.2f},{sz:.2f}) is not outside the lane on the left/grass side")
        if not (1.0 < sx < 1.8 and sz > START_Z + 0.19 and abs(sy) < 1e-6):
            fail(f"start light at ({sx:.2f},{sz:.2f}) is not just left past the start line")
        checks += 1
        print(f"PASS start light ({sx:.2f}, {sz:.2f}) on the left grass side just past the line")

        pit_block = extract_block(src, "PIT_SIGN_POSITIONS")
        pit_pts = parse_vec3_list(pit_block)
        if len(pit_pts) != 2:
            fail(f"expected 2 pit signs, parsed {len(pit_pts)}")
        expected_pit_x = (2.25, 4.95)
        for i, ((px, py, pz), ex) in enumerate(zip(pit_pts, expected_pit_x)):
            if mask_value(mask, px, pz) != 0:
                fail(f"pit sign {i} at ({px:.2f},{pz:.2f}) is not outside the lane")
            if not (pz > START_Z + 0.19 and pz <= 3.15 and abs(px - ex) < 0.08 and abs(py) < 1e-6):
                fail(f"pit sign {i} at ({px:.2f},{pz:.2f}) is not at the expected bottom pit mouth")
            checks += 1
        print("PASS pit signs at both M-panel mouths on the lane side")

        sites = parse_extra_sites(src)
        expected_counts = {1: 2, 2: 3, 3: 2, 4: 2, 5: 2}
        for site, cells in sites.items():
            if len(cells) != expected_counts[site]:
                fail(f"site {site}: expected {expected_counts[site]} cells, got {len(cells)}")
            c0, r0 = cells[0]
            c1, r1 = cells[1]
            cx0, cz0 = cell_center(c0, r0)
            cx1, cz1 = cell_center(c1, r1)
            dx = cx1 - cx0
            dz = cz1 - cz0
            ln = math.hypot(dx, dz)
            if ln < 1e-9:
                fail(f"site {site}: first two cells don't give a travel direction")
            dx, dz = dx / ln, dz / ln
            left = (dz, -dx)
            for idx, (c, r) in enumerate(cells):
                cx, cz = cell_center(c, r)
                if mask_value(mask, cx, cz) != 255:
                    fail(f"site {site} cell {(c, r)} centre is not on the lane")
                fx = cx + left[0] * FLAG_OFFSET
                fz = cz + left[1] * FLAG_OFFSET
                if not (BOARD_X0 <= fx <= 5.4 and BOARD_Z0 <= fz <= 3.15):
                    fail(f"site {site} cell {(c, r)} left placement is off the board")
                if mask_value(mask, fx, fz) != 0:
                    fail(
                        f"site {site} cell {(c, r)} flag/meter position ({fx:.2f},{fz:.2f}) is not on the left grass"
                    )
                off_x, off_z = fx - cx, fz - cz
                if abs(off_x * left[0] + off_z * left[1] - FLAG_OFFSET) > 1e-6:
                    fail(f"site {site} cell {(c, r)} offset is not 0.36 m left of the centre line")
                if abs(off_x * dx + off_z * dz) > 1e-6:
                    fail(f"site {site} cell {(c, r)} offset has an along-lane component")
                checks += 1
            # Speed-meter sensor pair in the second cell, both on the lane centre line.
            s1 = (cx1 - dx * SENSOR_HALF_GAP, cz1 - dz * SENSOR_HALF_GAP)
            s2 = (cx1 + dx * SENSOR_HALF_GAP, cz1 + dz * SENSOR_HALF_GAP)
            if mask_value(mask, s1[0], s1[1]) != 255 or mask_value(mask, s2[0], s2[1]) != 255:
                fail(f"site {site}: speed-meter sensors are not on the lane centre line")
            if abs(math.hypot(s2[0] - s1[0], s2[1] - s1[1]) - 0.30) > 1e-6:
                fail(f"site {site}: speed-meter sensor gap is not 0.30 m")
            if ((s1[0] - cx1) * dx + (s1[1] - cz1) * dz) >= 0.0:
                fail(f"site {site}: first speed sensor is not the one hit first")
            if mask_value(mask, cx1, cz1) != 255:
                fail(f"site {site}: marshal centre is not on the lane")
            # Marshal slides sideways away from the board inside (= left side here).
            if left[0] * (cx1 - 0.45) + left[1] * (cz1 - 0.45) <= 0.0:
                fail(f"site {site}: marshal exit vector does not point away from the board inside")
            checks += 1
            print(
                f"PASS site {site}: flag/meter left of lane, sensors on centre line, marshal centred at {(c1, r1)}"
            )

        final_sites_block = None
        try:
            final_sites_block = extract_block(src, "FINAL_PRESET_SITES")
        except AssertionError:
            final_sites_block = None
        if final_sites_block is not None:
            pairs = [
                (int(a), int(b))
                for a, b in re.findall(
                    r'"flag"\s*:\s*(\d+)\s*,\s*"marshal"\s*:\s*(\d+)', final_sites_block
                )
            ]
            if len(pairs) != 3:
                fail(f"FINAL_PRESET_SITES: expected 3 entries, parsed {len(pairs)}")
            for idx, (fs, ms) in enumerate(pairs):
                if fs not in sites or ms not in sites or fs == ms:
                    fail(f"FINAL_PRESET_SITES[{idx}]: bad or equal sites flag={fs} marshal={ms}")
            checks += 1
            print("PASS final preset flag/marshal sites are valid and distinct")

    except AssertionError as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    print(f"OK: {checks} checks passed (6 presets, positions, zones, clearance)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
