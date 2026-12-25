"""Notebook-safe Jajucha API. Calls are authenticated, local RPCs to Godot."""
from __future__ import annotations

import base64
import os
import socket
import struct
import threading
import time as _wall_time
from types import SimpleNamespace

import cv2
import numpy as np


_api_lock = threading.Lock()
_api_connection: socket.socket | None = None


def _read_exact(connection: socket.socket, size: int) -> bytearray:
    data = bytearray(size)
    view, done = memoryview(data), 0
    while done < size:
        got = connection.recv_into(view[done:])
        if not got:
            raise ConnectionError("Jajucha simulator disconnected")
        done += got
    return data


def _recv(connection: socket.socket) -> dict:
    size = struct.unpack("!I", _read_exact(connection, 4))[0]
    if not 0 < size <= 16 * 1024 * 1024:
        raise ValueError("Jajucha response exceeds the size limit")
    import json
    value = json.loads(_read_exact(connection, size).decode("utf-8"))
    if "image_sizes" in value:                    # raw RGB images follow the text, in this order
        images = {name: _read_exact(connection, int(count)) for name, count in value.pop("image_sizes")}
        if "frame" in value:
            value["frame"]["images_raw"] = images
    return value


def _send(connection: socket.socket, value: dict) -> None:
    import json
    body = json.dumps(value, separators=(",", ":")).encode("utf-8")
    connection.sendall(struct.pack("!I", len(body)) + body)


def _rpc(operation: str, **payload) -> dict:
    global _api_connection
    host = os.environ.get("JAJUCHA_NOTEBOOK_HOST", "127.0.0.1")
    port = int(os.environ["JAJUCHA_NOTEBOOK_PORT"])
    token = os.environ["JAJUCHA_NOTEBOOK_TOKEN"]
    with _api_lock:
        for attempt in range(2):
            try:
                if _api_connection is None:
                    _api_connection = socket.create_connection((host, port), timeout=8)
                    _api_connection.settimeout(8)
                    _api_connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    _send(_api_connection, {"type": "hello", "role": "api", "token": token})
                    ready = _recv(_api_connection)
                    if ready.get("type") != "ready":
                        raise ConnectionError("Jajucha notebook session authentication failed")
                _send(_api_connection, {"type": "api_call", "token": token, "operation": operation, **payload})
                result = _recv(_api_connection)
                break
            except (OSError, ConnectionError, ValueError) as error:
                if _api_connection is not None:
                    try:
                        _api_connection.close()
                    except OSError:
                        pass
                    _api_connection = None
                if attempt:
                    raise ConnectionError("Jajucha simulator connection failed after reconnecting") from error
    if not result.get("ok"):
        raise RuntimeError(result.get("error", "Jajucha API request failed"))
    return result


def _pixels(frame: dict, name: str) -> np.ndarray:
    raw = frame.get("images_raw", {}).get(name)
    if raw is None or len(raw) != 400 * 640 * 3:
        raise RuntimeError("simulator camera returned an invalid 640 x 400 image")
    return cv2.cvtColor(np.frombuffer(raw, np.uint8).reshape(400, 640, 3), cv2.COLOR_RGB2BGR)


def grid_front(image, cols=7, rows=3, y_max=200, ths1=100, ths2=300,
              v_line_color=(39, 157, 47), h_line_color=(0, 0, 255),
              v_point_color=(18, 246, 255), u_point_color=(221, 0, 255)):
    """((V, L, R), grid image), as the car manual describes it on pp. 303-324.

    The lower y_max rows are blurred (3 x 3) and run through Canny. V holds, per vertical
    line from left to right, the pixels from the bottom up to the first edge (y_max where
    there is none). L and R hold, per horizontal line from the top down, the pixels from
    the middle to the first edge on that side (half the width where there is none).
    """
    image = np.asarray(image)
    height, width = image.shape[:2]
    y_max = int(min(y_max, height - 1))
    area = np.ascontiguousarray(image[height - 1 - y_max:height - 1])
    edges = cv2.Canny(cv2.GaussianBlur(area, (3, 3), 0), ths1, ths2)
    grid = cv2.cvtColor(edges, cv2.COLOR_GRAY2BGR)
    middle = width // 2
    columns = [width * (i + 1) // (cols + 1) for i in range(cols)]
    lines = [y_max * (i + 1) // (rows + 1) for i in range(rows)]
    for x in columns:
        cv2.line(grid, (x, 0), (x, y_max - 1), v_line_color, 2)
    for y in lines:
        cv2.line(grid, (0, y), (width - 1, y), h_line_color, 2)

    def first(pixels, missing):
        hits = np.flatnonzero(pixels)
        return int(hits[0]) if hits.size else missing

    V = [first(edges[::-1, x], y_max) for x in columns]
    L = [first(edges[y, middle::-1], middle) for y in lines]
    R = [first(edges[y, middle:], width - middle) for y in lines]
    for x, up in zip(columns, V):
        if up < y_max:
            cv2.circle(grid, (x, y_max - 1 - up), 5, v_point_color, -1)
    for y, left, right in zip(lines, L, R):
        if left < middle:
            cv2.circle(grid, (middle - left, y), 5, u_point_color, -1)
        if right < width - middle:
            cv2.circle(grid, (middle + right, y), 5, u_point_color, -1)
    return (V, L, R), grid


class _Camera:
    def __init__(self):
        self._last_frame = {}

    def _frame(self, image: str = "") -> dict:
        """The newest sensor frame. With an image name: one that is newer than the last of that name."""
        if not image:
            return _rpc("sensor", images=[])["frame"]
        frame = _rpc("sensor", after_frame=self._last_frame.get(image, -1), images=[image])["frame"]
        self._last_frame[image] = int(frame.get("frame_id", -1))
        return frame

    def get_image(self, source: str = "center") -> np.ndarray:
        key = str(source).lower()
        if key == "depth":
            return self.get_depth()
        if key == "lidar":
            return lidar.render()
        if key not in ("left", "center", "right"):
            raise ValueError("camera source must be left, center, right, depth, or lidar")
        return _pixels(self._frame(key + "_rgb"), key + "_rgb")

    def get_depth(self) -> np.ndarray:
        return _pixels(self._frame("depth"), "depth")

    def gridFront(self, image, *args, **options):
        return grid_front(image, *args, **options)

    def show_image(self, image, source="center", quality=80) -> None:
        array = np.asarray(image)
        if array.ndim == 2:
            array = cv2.cvtColor(array.astype(np.uint8), cv2.COLOR_GRAY2BGR)
        if array.ndim != 3 or array.shape[2] < 3:
            raise ValueError("show_image expects grayscale or BGR pixels")
        ok, encoded = cv2.imencode(".png", np.ascontiguousarray(np.clip(array[..., :3], 0, 255).astype(np.uint8)))
        if not ok:
            raise RuntimeError("Could not encode image")
        _rpc("display", display={"display_source": str(source).lower(), "display_png_b64": base64.b64encode(encoded).decode("ascii")})


class _Lidar:
    def get_lidar(self):
        frame = camera._frame()
        return np.asarray(frame.get("lidar_angles_deg", []), np.float32), np.asarray(frame.get("lidar_ranges_mm", []), np.float32)

    def render(self, theta_array=None, dist_array=None, max_dist=12000):
        if theta_array is None or dist_array is None:
            theta_array, dist_array = self.get_lidar()
        image = np.zeros((400, 640, 3), np.uint8)
        center, radius = (320, 200), 175
        for angle, distance in zip(theta_array, dist_array):
            if not np.isfinite(distance) or distance < 50 or distance >= 12000 or distance > max_dist:
                continue
            r = min(float(distance) / max(1.0, float(max_dist)), 1.0) * radius
            theta = np.deg2rad(float(angle))
            cv2.circle(image, (round(center[0] + r * np.sin(theta)), round(center[1] - r * np.cos(theta))), 2, (40, 170, 245), -1)
        return image

    def show_lidar(self, theta_array=None, dist_array=None, max_dist=12000):
        camera.show_image(self.render(theta_array, dist_array, max_dist), "lidar")


class _Control:
    def set_motor(self, left, right=None, speed=None):
        if speed is None:
            speed, right = right, left
        _rpc("control", command={"left_servo": float(left), "right_servo": float(right), "motor": float(speed)})


class _SimulationTime:
    def __init__(self):
        self._origin = 0.0

    def _now(self):
        frame = camera._frame()
        return float(frame.get("timestamp_s", 0.0))

    def perf_counter(self):
        return self._now()

    monotonic = perf_counter

    def sleep(self, seconds):
        deadline = self._now() + max(0.0, float(seconds))
        while self._now() < deadline:
            _wall_time.sleep(0.01)


camera = _Camera()
lidar = _Lidar()
control = _Control()
sim_time = _SimulationTime()
time = SimpleNamespace(sleep=sim_time.sleep, perf_counter=sim_time.perf_counter, monotonic=sim_time.monotonic)
