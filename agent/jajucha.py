"""Command line and MCP server for a running Jajucha simulator. Standard library only,
except `run`, which needs the simulator's own Python (numpy, OpenCV). See AGENTS.md.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import runpy
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

KIT = Path(__file__).resolve().parent
ROOT = KIT.parent
APP_EXE = ROOT / "JajuchaGodotSimulatorApp.exe"
CAMERAS = ("left", "center", "right", "depth")


class SimError(RuntimeError):
    pass


def data_dir() -> Path:
    custom = os.environ.get("JAJUCHA_DATA_DIR")
    if custom:
        return Path(custom)
    return Path(os.environ.get("LOCALAPPDATA", Path.home() / "AppData" / "Local")) / "JajuchaGodotSimulatorData"


class Sim:
    """One connection. Closing it stops a motor left on by `control`."""

    def __init__(self) -> None:
        try:
            info = json.loads((data_dir() / "agent.json").read_text(encoding="utf-8"))
            self.socket = socket.create_connection(("127.0.0.1", int(info["port"])), timeout=5)
        except (OSError, ValueError, KeyError) as error:
            raise SimError("The simulator is not running. Start it with: jajucha start") from error
        self.token = info["token"]
        self.socket.settimeout(90)
        self.reader = self.socket.makefile("rb")

    def call(self, cmd: str, **values) -> dict:
        try:
            self.socket.sendall((json.dumps({"token": self.token, "cmd": cmd, **values}) + "\n").encode())
            line = self.reader.readline()
        except TimeoutError as error:
            raise SimError("The simulator did not answer in 90 s.") from error
        except OSError as error:
            raise SimError("Lost the connection to the simulator.") from error
        if not line:
            raise SimError("The simulator closed the connection.")
        reply = json.loads(line)
        if not reply.pop("ok", False):
            raise SimError(reply.get("error", "request failed"))
        reply.pop("id", None)
        return reply

    def close(self) -> None:
        self.reader.close()
        self.socket.close()


def call(cmd: str, **values) -> dict:
    sim = Sim()
    try:
        return sim.call(cmd, **values)
    finally:
        sim.close()


def start(track: str = "", light: str = "", paused: bool = False, port: int = 0,
          course: str = "", seed: int = 0) -> dict:
    try:
        status = call("status")
        status["already_running"] = True
        return status
    except SimError:
        pass
    env = dict(os.environ)
    if APP_EXE.is_file():
        command = [str(APP_EXE)]
        env.setdefault("JAJUCHA_PYTHON", str(ROOT / "python" / "python.exe"))
        env.setdefault("JAJUCHA_LAUNCHER", str(ROOT / "JajuchaGodotSimulator.exe"))
    else:
        godot = os.environ.get("JAJUCHA_GODOT") or shutil.which("godot")
        if not godot or not (ROOT / "project.godot").is_file():
            raise SimError("No simulator found. Install it, or set JAJUCHA_GODOT to Godot 4.7.2 in a source checkout.")
        command = [godot, "--path", str(ROOT)]
        env.setdefault("JAJUCHA_PYTHON", sys.executable)
    env["JAJUCHA_DATA_DIR"] = str(data_dir())
    options = [f"--track={track}" if track else "", f"--light={light}" if light else "",
               f"--course={course}" if course else "",
               f"--course-seed={seed}" if course else "",
               "--paused" if paused else "", f"--agent-port={port}" if port else ""]
    command += ["--"] + [option for option in options if option]
    flags = 0
    if os.name == "nt":  # survive the shell that started it
        flags = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
    process = subprocess.Popen(command, env=env, creationflags=flags, stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        time.sleep(0.5)
        try:
            status = call("status")
            if status["frame"] >= 1:  # the first pictures are drawn
                return status
        except SimError:
            if process.poll() is not None:
                raise SimError(f"The simulator exited at once (code {process.returncode}).")
    raise SimError("The simulator started but did not answer within 90 s.")


def lidar_summary(angles: list, ranges: list) -> dict:
    """Nearest hit in mm per sector. 0 deg is straight ahead, positive is to the right."""
    sectors = {"front": (-20, 20), "front_right": (20, 70), "right": (70, 110),
               "left": (-110, -70), "front_left": (-70, -20)}
    result: dict = {name: None for name in (*sectors, "rear")}
    for angle, distance in zip(angles, ranges):
        if not 50 <= distance < 12000:
            continue
        turned = (angle + 180) % 360 - 180
        name = next((n for n, (low, high) in sectors.items() if low <= turned < high),
                    "rear" if abs(turned) >= 110 else None)
        if name and (result[name] is None or distance < result[name]):
            result[name] = round(distance)
    return result


def see(cameras: list, out: str = "") -> dict:
    """Save the camera pictures as PNG files and return their paths with the LiDAR scan."""
    reply = call("sensors", images=cameras)
    folder = Path(out) if out else Path(tempfile.gettempdir()) / "jajucha"
    folder.mkdir(parents=True, exist_ok=True)
    files = {}
    for name, encoded in reply.pop("images").items():
        path = folder / f"{name}.png"
        path.write_bytes(base64.b64decode(encoded))
        files[name] = str(path)
    angles, ranges = reply.pop("lidar_angles_deg"), reply.pop("lidar_ranges_mm")
    scan = folder / "lidar.json"
    scan.write_text(json.dumps({"angles_deg": angles, "ranges_mm": ranges}), encoding="utf-8")
    return {**reply, "files": files, "lidar_nearest_mm": lidar_summary(angles, ranges), "lidar_file": str(scan)}


def screenshot(out: str = "") -> str:
    path = Path(out) if out else Path(tempfile.gettempdir()) / "jajucha" / "window.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(base64.b64decode(call("screenshot")["png_b64"]))
    return str(path)


def halt(sim: Sim) -> dict:
    """Stop, and wait until the car has rolled to rest (time must be running)."""
    state = sim.call("stop")
    deadline = time.monotonic() + 10
    while state["speed_mps"] and not state["paused"] and time.monotonic() < deadline:
        time.sleep(0.05)
        state = sim.call("status")
    return state


def run_script(script: str, arguments: list) -> None:
    """Run a notebook-style controller (`import jchm`) against the running simulator."""
    bridge = ROOT / "python_bridge"
    sys.path[:0] = [str(bridge), str(Path(script).resolve().parent)]
    import jchm

    sim = Sim()

    def rpc(operation: str, **payload) -> dict:
        if operation == "control":
            command = payload["command"]
            sim.call("control", left=command["left_servo"], right=command["right_servo"], speed=command["motor"])
        elif operation == "display":
            sim.call("display", **payload["display"])
        elif operation == "sensor":
            names = [name.removesuffix("_rgb") for name in payload.get("images", [])]
            reply = sim.call("sensors", images=names, format="rgb8", after_frame=payload.get("after_frame", -1))
            raw = {name + "_rgb" if name != "depth" else name: base64.b64decode(data)
                   for name, data in reply["images"].items()}
            return {"frame": {"frame_id": reply["frame"], "timestamp_s": reply["time_s"],
                              "lidar_angles_deg": reply["lidar_angles_deg"],
                              "lidar_ranges_mm": reply["lidar_ranges_mm"], "images_raw": raw}}
        return {}

    jchm._rpc = rpc
    # As in notebooks: `import time` inside the script follows simulation time.
    sim_time = type(sys)("time")
    sim_time.__dict__.update(vars(time))
    for name in ("sleep", "perf_counter", "monotonic"):
        setattr(sim_time, name, getattr(jchm.time, name))
    builtins = dict(__import__("builtins").__dict__)
    real_import = builtins["__import__"]
    builtins["__import__"] = lambda name, g=None, l=None, fromlist=(), level=0: (
        sim_time if name == "time" and level == 0 else real_import(name, g, l, fromlist, level))
    was_paused = sim.call("status")["paused"]
    sim.call("resume")
    sys.argv = [script, *arguments]
    try:
        runpy.run_path(script, init_globals={"__builtins__": builtins}, run_name="__main__")
    except KeyboardInterrupt:
        pass
    finally:
        try:
            halt(sim)
            if was_paused:
                sim.call("pause")
        except SimError:
            pass
        sim.close()


# ---------------------------------------------------------------- MCP (stdio, JSON-RPC 2.0)

def _tool(name: str, description: str, properties: dict | None = None, required: tuple = ()) -> dict:
    return {"name": name, "description": description,
            "inputSchema": {"type": "object", "properties": properties or {}, "required": list(required)}}


NUMBER, TEXT, BOOL = {"type": "number"}, {"type": "string"}, {"type": "boolean"}
TOOLS = [
    _tool("start", "Start the simulator (does nothing if it runs). paused=true freezes simulation time between drives, "
          "which is best for an agent that thinks between moves.",
          {"track": {"type": "string", "enum": ["gym", "type1"]}, "light": {"type": "string", "enum": ["strong", "weak"]},
           "course": {"type": "string", "enum": ["practice", "prelim", "final"]}, "seed": NUMBER, "paused": BOOL}),
    _tool("status", "Car and simulator state. Includes the mission report on mission courses."),
    _tool("see", "Camera pictures (640x400) and the nearest LiDAR hit per direction.",
          {"cameras": {"type": "array", "items": {"type": "string", "enum": list(CAMERAS)}}}),
    _tool("drive", "Drive for some seconds of simulation time, stop, and return the new state. steer -10..10, negative = left "
          "(2 degrees per unit). speed -30..30, negative = backwards; 3 is about 0.2 m/s.",
          {"speed": NUMBER, "steer": NUMBER, "seconds": NUMBER}, ("speed", "seconds")),
    _tool("stop", "Stop the car and any running controller."),
    _tool("reset", "Put the car back at the start and clear an emergency stop."),
    _tool("set_track", "Choose the track.", {"name": {"type": "string", "enum": ["gym", "type1"]}}, ("name",)),
    _tool("set_light", "Choose the lighting.", {"name": {"type": "string", "enum": ["strong", "weak"]}}, ("name",)),
    _tool("course", "Choose the competition course on the gym track (practice, prelim, final) and layout seed "
          "0, 1, 2 = presets, others = seeded random.", {"name": {"type": "string", "enum": ["practice", "prelim", "final"]}, "seed": NUMBER}, ("name",)),
    _tool("relocate", "Put the car at the restart pose of the last failed section and clear the emergency stop."),
    _tool("start_light", "Start the starting-light sequence on the gym track."),
    _tool("set_paused", "Freeze or release simulation time.", {"paused": BOOL}, ("paused",)),
    _tool("screenshot", "Picture of the whole simulator window."),
]


def _picture(path: str) -> dict:
    return {"type": "image", "data": base64.b64encode(Path(path).read_bytes()).decode(), "mimeType": "image/png"}


def _use_tool(name: str, args: dict) -> list:
    pictures: list = []
    if name == "start":
        result = start(args.get("track", ""), args.get("light", ""), bool(args.get("paused")),
                       course=args.get("course", ""), seed=int(args.get("seed", 0)))
    elif name == "see":
        result = see(args.get("cameras") or ["center"])
        pictures = [_picture(path) for path in result["files"].values()]
    elif name == "screenshot":
        result = {"file": screenshot()}
        pictures = [_picture(result["file"])]
    elif name == "drive":
        steer = args.get("steer", 0)
        result = call("drive", left=steer, right=steer, speed=args["speed"], seconds=args["seconds"])
    elif name in ("set_track", "set_light"):
        result = call(name.removeprefix("set_"), name=args["name"])
    elif name == "course":
        result = call("course", name=args["name"], seed=int(args.get("seed", 0)))
    elif name == "relocate":
        result = call("relocate")
    elif name == "start_light":
        result = call("start_light")
    elif name == "set_paused":
        result = call("pause" if args["paused"] else "resume")
    elif name in ("status", "stop", "reset"):
        result = call(name)
    else:
        raise SimError(f"unknown tool {name}")
    return [{"type": "text", "text": json.dumps(result)}, *pictures]


def serve_mcp() -> None:
    for line in sys.stdin.buffer:
        try:
            request = json.loads(line)
            method, params = request.get("method"), request.get("params") or {}
        except (ValueError, AttributeError):
            continue
        if "id" not in request:
            continue  # notification
        reply: dict = {"jsonrpc": "2.0", "id": request["id"]}
        if method == "initialize":
            reply["result"] = {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                               "capabilities": {"tools": {}}, "serverInfo": {"name": "jajucha", "version": "0.3.0"}}
        elif method == "tools/list":
            reply["result"] = {"tools": TOOLS}
        elif method == "ping":
            reply["result"] = {}
        elif method == "tools/call":
            try:
                reply["result"] = {"content": _use_tool(params.get("name", ""), params.get("arguments") or {})}
            except (SimError, KeyError, TypeError, ValueError, OSError) as error:
                reply["result"] = {"content": [{"type": "text", "text": f"{type(error).__name__}: {error}"}], "isError": True}
        else:
            reply["error"] = {"code": -32601, "message": f"unknown method {method}"}
        print(json.dumps(reply), flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(prog="jajucha", description="Control the Jajucha simulator. Output is JSON.")
    commands = parser.add_subparsers(dest="command", required=True)
    add = commands.add_parser
    p = add("start", help="start the simulator")
    p.add_argument("--track", choices=["gym", "type1"], default="")
    p.add_argument("--light", choices=["strong", "weak"], default="")
    p.add_argument("--course", choices=["practice", "prelim", "final"], default="")
    p.add_argument("--seed", type=int, default=0, help="mission layout seed")
    p.add_argument("--paused", action="store_true", help="time runs only during `drive`")
    p.add_argument("--port", type=int, default=0)
    add("status", help="car and simulator state")
    p = add("see", help="save camera pictures, read the LiDAR")
    p.add_argument("--cameras", default="center", help="comma list: left,center,right,depth")
    p.add_argument("--out", default="", help="folder for the files")
    for name, text in (("drive", "drive for --seconds, then stop"), ("control", "set the motor; stops when this command ends")):
        p = add(name, help=text)
        p.add_argument("--speed", type=float, required=True, help="-30..30")
        p.add_argument("--steer", type=float, default=0.0, help="-10..10, negative = left")
        p.add_argument("--left", type=float, help="left servo, instead of --steer")
        p.add_argument("--right", type=float, help="right servo, instead of --steer")
        p.add_argument("--seconds", type=float, default=1.0)
    for name, text in (("stop", "stop the car"), ("reset", "car back to the start"), ("manual", "give the car to the keyboard"),
                       ("pause", "freeze time"), ("resume", "release time"), ("controller", "run the built-in driver"),
                       ("relocate", "restart pose of the last failed mission section"),
                       ("light-go", "start the starting-light signal"),
                       ("quit", "close the simulator"), ("mcp", "serve MCP on stdin/stdout")):
        add(name, help=text)
    for name, choices in (("track", ["gym", "type1"]), ("light", ["strong", "weak"])):
        add(name, help=f"choose the {name}").add_argument("name", choices=choices)
    p = add("course", help="choose the competition course on the gym track")
    p.add_argument("name", choices=["practice", "prelim", "final"])
    p.add_argument("--seed", type=int, default=0, help="0, 1, 2 = presets, others = seeded random")
    add("screenshot", help="picture of the window").add_argument("--out", default="")
    p = add("run", help="run a Python controller that uses `import jchm`")
    p.add_argument("script")
    p.add_argument("args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    try:
        if args.command == "mcp":
            serve_mcp()
            return 0
        if args.command == "run":
            run_script(args.script, args.args)
            return 0
        if args.command == "start":
            result = start(args.track, args.light, args.paused, args.port, args.course, args.seed)
        elif args.command == "see":
            result = see([c.strip() for c in args.cameras.split(",") if c.strip()], args.out)
        elif args.command in ("drive", "control"):
            left = args.steer if args.left is None else args.left
            right = args.steer if args.right is None else args.right
            if args.command == "drive":
                result = call("drive", left=left, right=right, speed=args.speed, seconds=args.seconds)
            else:  # hold the connection, or the car would stop at once
                sim = Sim()
                sim.call("control", left=left, right=right, speed=args.speed)
                time.sleep(args.seconds)
                result = halt(sim)
                sim.close()
        elif args.command in ("track", "light"):
            result = call(args.command, name=args.name)
        elif args.command == "course":
            result = call("course", name=args.name, seed=args.seed)
        elif args.command == "light-go":
            result = call("start_light")
        elif args.command == "screenshot":
            result = {"file": screenshot(args.out)}
        else:
            result = call(args.command)
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except SimError as error:
        print(f"jajucha: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
