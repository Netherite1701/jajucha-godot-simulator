"""3초 동안 전진한 뒤 카메라와 LiDAR를 확인합니다. 실행: jajucha run first_drive.py"""
import time  # 노트북과 같은 시뮬레이션 시간

import jchm

jchm.control.set_motor(0, 0, 3)
time.sleep(3)
jchm.control.set_motor(0, 0, 0)
V, L, R = jchm.camera.gridFront(jchm.camera.get_image("center"))[0]
angles, ranges = jchm.lidar.get_lidar()
print("V", V)
print("L", L, "R", R)
print("lidar points", len(ranges))
