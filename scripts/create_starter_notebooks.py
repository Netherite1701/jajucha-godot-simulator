"""Create checked-in starter notebooks from the authoritative controller source."""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "notebooks"


def markdown(text: str) -> dict:
    return {"cell_type": "markdown", "metadata": {}, "source": text.splitlines(keepends=True)}


def code(text: str) -> dict:
    return {"cell_type": "code", "execution_count": None, "metadata": {}, "outputs": [], "source": text.splitlines(keepends=True)}


def save(name: str, cells: list[dict]) -> None:
    document = {
        "cells": cells,
        "metadata": {
            "kernelspec": {"display_name": "Python 3 (Jajucha Simulator)", "language": "python", "name": "python3"},
            "language_info": {"name": "python", "version": "3.12.15"},
        },
        "nbformat": 4,
        "nbformat_minor": 5,
    }
    (OUT / name).write_text(json.dumps(document, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    save("Getting_Started.ipynb", [
        markdown("# Jajucha Simulator API\n\n이 로컬 노트북은 시뮬레이터만 제어합니다. 실제 차량에는 연결되지 않습니다. 셀은 **셀 실행** 또는 **전체 실행**을 선택할 때만 실행됩니다.\n"),
        markdown("## 카메라 이미지 읽기\n\n각 카메라 이미지는 640 × 400 BGR NumPy 배열입니다. 이 첫 호출은 새로운 시뮬레이터 프레임을 기다립니다.\n"),
        code("from jchm import camera\nimport cv2\n\nimage = camera.get_image('center')\nprint(image.shape, image.dtype)\ncamera.show_image(image)\n"),
        markdown("## LiDAR 및 모터 단위\n\nLiDAR 각도는 도(degree)이고 거리는 밀리미터입니다. 모터 API는 제공된 Jajucha 스크립트와 동일한 컨트롤러 규약을 사용합니다. 낮은 속도로 시작하고 비상 정지(F8)를 사용할 수 있게 유지하세요.\n"),
        code("from jchm import lidar, control\n\nangles_deg, ranges_mm = lidar.get_lidar()\nprint(len(angles_deg), 'rays')\nlidar.show_lidar(angles_deg, ranges_mm)\n\n# Example low-speed command: left servo, right servo, motor\n# control.set_motor(0, 0, 2)\n"),
    ])
    controller_path = ROOT / "python_bridge" / "user_supplied_controller.py"
    controller = controller_path.read_text(encoding="utf-8")
    verified_controller_path = ROOT / "python_bridge" / "verified_lap_controller.py"
    verified_controller = verified_controller_path.read_text(encoding="utf-8")
    save("User_Supplied_Controller.ipynb", [
        markdown("# 사용자 제공 컨트롤러\n\n이 노트북에는 수정 없이 제공된 컨트롤러가 포함되어 있습니다. 연속 주행 루프이며 시뮬레이터의 전체 트랙을 완주하지 못할 수 있습니다. 준비되었을 때만 실행하고 **중지** 또는 **F8 비상 정지**로 정지하세요.\n"),
        code(controller),
    ])
    save("Verified_Lap_Controller.ipynb", [
        markdown("# 제공된 랩 컨트롤러 샘플\n\n이 노트북은 사용자 제공 컨트롤러의 별도 복사본입니다. 시뮬레이터는 준비되어 있지만, 이 컨트롤러는 전체 트랙 완주가 인증되지 않았습니다. 편집 가능한 예시로만 실행하고 **중지** 또는 전역 **F8 비상 정지**로 정지하세요.\n"),
        code(verified_controller),
    ])


if __name__ == "__main__":
    main()
