"""Turn the gym track picture into the referee's lane mask, 5 mm per pixel.

    python tools/build_lane_mask.py gym_map.png assets/missions/lane_mask.png

gym_map.png is the whole board with unbroken lines (400 pixels per metre, 9.9 x 5.4 m, column 0 / row 0 top left).
Mask values: 255 = lane between the lines, 128 = painted line, 0 = outside. The pit lanes open into the lane at the
M panels, so they count as lane up to 3 cm from the edge of the board.
"""
import sys

import cv2
import numpy as np

SCALE, OUT_SCALE = 400, 200
SEED_M = (6.0, 4.95)            # middle of the bottom straight
LINE_REACH_M = 0.03             # a line belongs to the lane when it starts this close to it

picture = cv2.imread(sys.argv[1])
white = (picture.min(2) > 110).astype(np.uint8)
free = 1 - white
free[picture.max(2) == 0] = 0   # empty cells are plain black; the road is not
free[-int(0.03 * SCALE):] = 0     # close the pit mouths, or the lane runs out round the board edge
kernel = np.ones((9, 9), np.uint8)   # a line may have pinholes: shrink before filling, grow back after
_, labels = cv2.connectedComponents(cv2.erode(free, kernel), connectivity=4)
lane = (labels == labels[int(SEED_M[1] * SCALE), int(SEED_M[0] * SCALE)]).astype(np.uint8)
lane = cv2.dilate(lane, kernel) & free
lane = cv2.morphologyEx(lane, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))     # hairline seams between panels
near = cv2.dilate(lane, np.ones((3, 3), np.uint8), iterations=int(LINE_REACH_M * SCALE))
mask = np.where(lane > 0, 255, np.where((near & white) > 0, 128, 0)).astype(np.uint8)
size = (picture.shape[1] * OUT_SCALE // SCALE, picture.shape[0] * OUT_SCALE // SCALE)
cv2.imwrite(sys.argv[2], cv2.resize(mask, size, interpolation=cv2.INTER_NEAREST))
print("lane %.2f m2" % (lane.sum() / SCALE ** 2), size)
