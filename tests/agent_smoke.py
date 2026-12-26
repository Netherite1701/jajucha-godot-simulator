"""Every agent command against a real simulator window (not headless).

    python tests/agent_smoke.py                      # source checkout, JAJUCHA_GODOT set
    "<app>\\python\\python.exe" tests\\agent_smoke.py "<app>\\agent"
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

KIT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "agent").resolve()
CLI = [sys.executable, str(KIT / "jajucha.py")]


def cli(*args: str, fails: bool = False):
    done = subprocess.run([*CLI, *args], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=180)
    print("$ jajucha", *args, "->", done.returncode, (done.stdout or done.stderr).strip()[:300], flush=True)
    assert (done.returncode != 0) == fails, done.stderr
    if fails:
        return done.stderr
    lines = done.stdout.strip().splitlines()
    return lines if args[0] == "run" else json.loads(lines[-1])


def moved(a: dict, b: dict) -> float:
    return ((a["pose"]["x_m"] - b["pose"]["x_m"]) ** 2 + (a["pose"]["z_m"] - b["pose"]["z_m"]) ** 2) ** 0.5


def main() -> None:
    cli("status", fails=True)
    first = cli("start", "--paused", "--track", "gym")
    assert first["paused"] and first["track"] == "gym"
    try:
        assert cli("start")["already_running"]
        shots = tempfile.mkdtemp()
        seen = cli("see", "--cameras", "left,center,right,depth", "--out", shots)
        assert all(Path(path).stat().st_size > 2000 for path in seen["files"].values()) and len(seen["files"]) == 4
        assert any(seen["lidar_nearest_mm"].values())
        time.sleep(1)
        assert cli("status")["time_s"] == first["time_s"], "time ran while paused"

        ahead = cli("drive", "--speed", "3", "--seconds", "2")
        assert 0.25 < moved(first, ahead) < 0.55 and ahead["speed_mps"] == 0 and ahead["paused"]
        turned = cli("drive", "--speed", "-3", "--steer", "-8", "--seconds", "1")
        assert turned["pose"]["heading_deg"] != ahead["pose"]["heading_deg"]
        cli("drive", "--speed", "3", "--seconds", "500", fails=True)
        cli("see", "--cameras", "roof", fails=True)

        assert cli("reset")["pose"] == first["pose"]
        assert cli("light", "weak")["light"] == "weak"
        final = cli("course", "final", "--seed", "3")
        assert final["course"] == "final" and final["course_seed"] == 3
        assert final["mission"]["course"] == "final" and final["mission"]["state"] == "waiting"
        assert "start" in final["mission"]["missions"] and "marshal" in final["mission"]["missions"]
        assert cli("relocate")["mission"]["course"] == "final"
        assert cli("light-go")["mission"]["course"] == "final"
        assert cli("course", "prelim", "--seed", "0")["mission"]["course"] == "prelim"
        cli("course", "semifinal", fails=True)
        practice = cli("course", "practice")
        cli("relocate", fails=True)
        assert practice["course"] == "practice" and "mission" not in practice
        assert cli("track", "type1")["track"] == "type1"
        assert "mission" not in cli("status")
        assert not any(cli("see", "--out", shots)["lidar_nearest_mm"].values()), "the mat has only tape"
        back = cli("course", "prelim", "--seed", "1")
        assert back["track"] == "gym" and back["mission"]["course"] == "prelim"
        assert cli("course", "practice")["track"] == "gym"
        assert cli("track", "type1")["track"] == "type1"
        start = cli("status")
        output = cli("run", str(KIT / "examples" / "first_drive.py"))
        assert any(line.startswith("lidar points") for line in output)
        after = cli("status")
        assert moved(start, after) > 0.3 and after["paused"] and after["speed_mps"] == 0

        cli("track", "gym")
        assert cli("resume")["paused"] is False
        at = cli("status")
        cli("control", "--speed", "3", "--seconds", "2")
        time.sleep(1)
        rest = cli("status")
        assert moved(at, rest) > 0.2 and rest["speed_mps"] == 0 and rest["driver"] == "keyboard"

        cli("reset")
        at = cli("status")
        assert cli("controller")["track"] == "gym"
        time.sleep(8)
        driving = cli("status")
        assert driving["driver"] == "controller" and moved(at, driving) > 0.1, "built-in controller did not move"
        assert "controller" in cli("drive", "--speed", "3", fails=True)
        cli("stop")
        cli("track", "type1")
        at = cli("status")
        cli("controller")
        time.sleep(8)
        assert moved(at, cli("status")) > 0.1, "TYPE-1 built-in driver did not move"
        cli("stop")
        assert Path(cli("screenshot", "--out", str(Path(shots) / "window.png"))["file"]).stat().st_size > 10000

        requests = [
            {"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}},
            {"method": "notifications/initialized"},
            {"id": 2, "method": "tools/list"},
            {"id": 3, "method": "tools/call", "params": {"name": "drive", "arguments": {"speed": 3, "seconds": 1}}},
            {"id": 4, "method": "tools/call", "params": {"name": "see", "arguments": {}}},
            {"id": 5, "method": "tools/call", "params": {"name": "drive", "arguments": {}}},
            {"id": 6, "method": "tools/call", "params": {"name": "course", "arguments": {"name": "final", "seed": 3}}},
            {"id": 7, "method": "tools/call", "params": {"name": "relocate", "arguments": {}}},
            {"id": 8, "method": "tools/call", "params": {"name": "course", "arguments": {"name": "practice"}}},
        ]
        done = subprocess.run([*CLI, "mcp"], input="".join(json.dumps({"jsonrpc": "2.0", **r}) + "\n" for r in requests),
                              capture_output=True, text=True, encoding="utf-8", timeout=120)
        replies = {r["id"]: r["result"] for r in map(json.loads, done.stdout.splitlines())}
        assert len(replies) == 8 and len(replies[2]["tools"]) == 13
        assert not replies[3].get("isError") and replies[4]["content"][1]["type"] == "image" and replies[5]["isError"]
        assert not replies[6].get("isError") and "mission" in json.loads(replies[6]["content"][0]["text"])
        assert not replies[7].get("isError") and not replies[8].get("isError")
        assert {t["name"] for t in replies[2]["tools"]} >= {"course", "relocate", "start_light"}
        print("MCP ok")
    finally:
        cli("quit")
    time.sleep(3)
    cli("status", fails=True)
    print("AGENT_SMOKE_OK")


if __name__ == "__main__":
    main()
