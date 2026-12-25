# ==========================================================================
# 중앙 카메라 + LiDAR 랩 주행 (터널은 LiDAR 만): BEV -> 막힌 곳 마스크 -> 지역 점유맵(추측항법 기억)
# -> 2구간 원호 궤적 평가 -> 서보/속도 명령 (지연 보상, 후진 복구)
# 셀 하나에 넣고 실행. 멈출 때는 실행 중지 버튼.
# 좌표계: 원점 = 뒷바퀴 축 중심 바닥, x = 전방, y = 왼쪽 (단위 m)
# 지도/위치 정보는 쓰지 않는다. 카메라, LiDAR, 자기가 보낸 명령만 사용.
# ==========================================================================
import math
import cv2
import numpy as np
import jchm
import time

# ---------- 튜닝 값 (리플리카 탐색 + 시뮬레이터 주행으로 맞춤) ----------
#__PARAMS__
P = dict(
    WARM=43,             # 붉은 기(R-B)가 이보다 크면 도로 아님 (나무 바닥, 연석)
    GREEN=12,            # 초록 기(G-B)가 이보다 크면 도로 아님 (잔디)
    SAT_MAX=55,          # 이보다 채도가 높으면 도로 아님 (잔디, 연석, 바닥, 장애물)
    SAT_V_MIN=100,        # 채도 판단을 적용할 최소 밝기
    GRAY_MAX=130,        # 이보다 밝으면 도로 아님 (차선, 흰 연석, 밝은 바닥)
    TOPHAT=34,           # 주변보다 이만큼 밝은 가는 선 = 차선 (넓은 반사광은 무시)
    TOPHAT_K=17,         # 탑햇 커널 (BEV 5mm px)
    MIN_BLOB=3,          # 이보다 작은 점 노이즈 제거 (1cm 칸)
    HALF_W=0.085,        # 차 반폭 + 여유 (m)
    SOFT=0.0977,          # 이 정도까지의 추가 여유는 점수에 반영 (m)
    L1=0.2464,             # 첫 번째 원호 길이 (m)
    L2=0.2891,             # 두 번째 원호 길이 (m)
    W_LEN=4.3938,           # 갈 수 있는 거리 가중치
    W_CLR=0.3,           # 여유 폭 가중치
    W_LEFT=0.0,         # 갈림길에서 왼쪽 선호
    W_SMOOTH=0.0,       # 조향 변화 벌점
    W_STEER=0.1283,        # 조향 크기 벌점
    V_MAX=0.615,          # 직선 속도 (m/s)
    V_MIN=0.3326,          # 코너 속도 (m/s)
    V_CURVE=0.0,         # 조향이 클수록 감속하는 정도
    V_POW=1.9714,           # 남은 거리에 따른 감속 지수
    LAT=0.3835,            # 명령 지연 추정 (s)
    MEM=0,               # 지나온 곳 기억 사용
    MEM_AGE=1.5338,         # 기억 유지 시간 (s)
    MEM_X=0.5577,          # 이보다 가까이에서 본 점만 기억 (m)
    LIDAR=1,             # LiDAR 점을 장애물로 추가
    LIDAR_MAX=0.6391,       # 이 거리(m) 안의 LiDAR 점만 사용 (멀면 경사로가 벽처럼 보임)
    BACK_SPEED=4,        # 후진 속도 단위
    BACK_TIME=0.8313,       # 후진 시간 (s)
    STUCK_LEN=0.165,      # 가장 긴 궤적이 이보다 짧으면 막힘
    STUCK_N=3,           # 연속 막힘 프레임 수
    TUN_X=0.817,          # 이 앞쪽 거리까지의 벽으로 터널 판정 (m)
    TUN_SIDE=0.2658,       # 좌우 이 거리 안에 벽이 둘 다 있으면 터널 (m)
    TUN_MIN=5,          # 터널 판정에 필요한 한쪽 LiDAR 점 수
    TUN_HALF_W=0.0852,    # 터널 안 차 반폭 + 여유 (m)
    TUN_SOFT=0.0812,       # 터널 안 여유 점수 범위 (m)
    TUN_V=0.30,          # 터널 속도 (m/s)
    TUN_W_CLR=2.5438,       # 터널 안 여유(가운데 유지) 가중치
    TUN_HOLD=0.2066,        # 터널 판정이 끊겨도 유지하는 시간 (s)
)
#__END_PARAMS__

# ---------- 카메라 캘리브레이션 ----------
K = np.array([[310.70, 0.0, 309.52], [0.0, 309.58, 222.31], [0.0, 0.0, 1.0]])
DIST = np.array([0.084568, -0.072728, -0.000606, 0.004212, 0.0])
RVEC = np.array([1.203605, -1.24103, 1.213053])
TVEC = np.array([0.005633, 0.101028, -0.13409])
R, _ = cv2.Rodrigues(RVEC)
BEV_RES = 0.005
BX0, BX1, BY = 0.24, 1.10, 0.55
BEV_W = int(round(2 * BY / BEV_RES))
BEV_H = int(round((BX1 - BX0) / BEV_RES))
# BEV 픽셀 -> 원본(왜곡) 영상 좌표
_u, _v = np.meshgrid(np.arange(BEV_W) + 0.5, np.arange(BEV_H) + 0.5)
_g = np.stack([BX1 - _v * BEV_RES, BY - _u * BEV_RES, np.zeros_like(_u)], -1).reshape(-1, 3)
_img, _ = cv2.projectPoints(_g, RVEC, TVEC, K, DIST)
_img = _img.reshape(BEV_H, BEV_W, 2).astype(np.float32)
MAPX, MAPY = _img[..., 0], _img[..., 1]
_cam = (_g @ R.T + TVEC).reshape(BEV_H, BEV_W, 3)
# 화각 밖의 점은 왜곡 다항식이 접혀서 영상 안으로 되돌아오므로 반경으로도 걸러낸다
_r2 = (_cam[..., 0] ** 2 + _cam[..., 1] ** 2) / np.maximum(_cam[..., 2], 0.05) ** 2
VALID = (MAPX > 6) & (MAPX < 633) & (MAPY > 6) & (MAPY < 394) & (_cam[..., 2] > 0.05) & (_r2 < 1.5)
VALID = cv2.erode(VALID.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0

# ---------- 지역 점유맵 (1 cm) ----------
RES = 0.01
GX0, GX1, GY = -0.20, 1.14, 0.64
GH = int(round((GX1 - GX0) / RES))
GW = int(round(2 * GY / RES))


def to_cells(x, y):
    """차량 좌표(m) -> 점유맵 (행, 열). 행 0 = 뒤쪽, 열 0 = 오른쪽."""
    return np.floor((x - GX0) / RES).astype(np.int32), np.floor((y + GY) / RES).astype(np.int32)


# BEV 를 1cm 로 줄였을 때 각 칸의 차량 좌표
_hu = (np.arange(BEV_W // 2) * 2 + 1) * BEV_RES
_hv = (np.arange(BEV_H // 2) * 2 + 1) * BEV_RES
OBS_X = np.repeat((BX1 - _hv)[:, None], BEV_W // 2, 1)
OBS_Y = np.repeat((BY - _hu)[None, :], BEV_H // 2, 0)
OBS_VALID = VALID[0:BEV_H // 2 * 2:2, 0:BEV_W // 2 * 2:2]
# 점유맵 칸이 지금 카메라에 보이는지
_cx = GX0 + (np.arange(GH) + 0.5) * RES
_cy = -GY + (np.arange(GW) + 0.5) * RES
_vv = np.floor((BX1 - _cx) / BEV_RES).astype(int)
_uu = np.floor((BY - _cy) / BEV_RES).astype(int)
VIS = np.zeros((GH, GW), bool)
_okv = (_vv >= 0) & (_vv < BEV_H)
_oku = (_uu >= 0) & (_uu < BEV_W)
VIS[np.ix_(_okv, _oku)] = VALID[np.ix_(_vv[_okv], _uu[_oku])]


def observe(img):
    """영상 -> (BEV, 1cm 해상도 막힘 마스크)"""
    bev = cv2.remap(img, MAPX, MAPY, cv2.INTER_LINEAR)
    hsv = cv2.cvtColor(bev, cv2.COLOR_BGR2HSV)
    gray = cv2.GaussianBlur(cv2.cvtColor(bev, cv2.COLOR_BGR2GRAY), (3, 3), 0)
    # 조명 밝기 변화 보정: 가까운 도로의 어두운 쪽 값을 기준으로 임계값 이동
    near = gray[BEV_H * 2 // 3:, BEV_W // 4: 3 * BEV_W // 4]
    base = float(np.percentile(near[::3, ::3], 30))
    shift = min(max(base - 45.0, -20.0), 45.0)
    gray = np.where(VALID, gray, np.uint8(min(max(base, 0.0), 255.0)))
    k = int(P['TOPHAT_K']) | 1
    tophat = cv2.morphologyEx(gray, cv2.MORPH_TOPHAT, cv2.getStructuringElement(cv2.MORPH_RECT, (k, k)))
    warm = cv2.subtract(cv2.GaussianBlur(bev[..., 2], (3, 3), 0), cv2.GaussianBlur(bev[..., 0], (3, 3), 0))
    green = cv2.subtract(cv2.GaussianBlur(bev[..., 1], (3, 3), 0), cv2.GaussianBlur(bev[..., 0], (3, 3), 0))
    blocked = ((warm > P['WARM']) | (green > P['GREEN']) | ((hsv[..., 1] > P['SAT_MAX']) & (hsv[..., 2] > P['SAT_V_MIN'] + max(shift, 0.0)))
               | (gray > P['GRAY_MAX'] + shift) | (tophat > P['TOPHAT']))
    blocked &= VALID
    small = blocked[:BEV_H // 2 * 2, :BEV_W // 2 * 2].reshape(BEV_H // 2, 2, BEV_W // 2, 2).sum(axis=(1, 3)) >= 1
    small = small.astype(np.uint8)
    n, lab, stats, _ = cv2.connectedComponentsWithStats(small, connectivity=8)
    if n > 1:
        keep = stats[:, cv2.CC_STAT_AREA] >= P['MIN_BLOB']
        keep[0] = False
        small = keep[lab]
    return bev, small.astype(bool)


# ---------- 궤적 후보 (서보 2구간) ----------
SERVOS1 = np.arange(-10, 11)
SERVOS2 = np.array([-10, -7, -4, -2, 0, 2, 4, 7, 10])
WHEELBASE = 0.144
DS = 0.025


def _curv(servo):
    return math.tan(math.radians(-2.0 * servo)) / WHEELBASE   # + = 왼쪽


def _build():
    paths = []
    n1 = max(1, int(round(P['L1'] / DS)))
    n2 = max(1, int(round(P['L2'] / DS)))
    for s1 in SERVOS1:
        for s2 in SERVOS2:
            x = y = h = 0.0
            pts = []
            for i in range(n1 + n2):
                k = _curv(s1 if i < n1 else s2)
                h += k * DS * 0.5
                x += math.cos(h) * DS
                y += math.sin(h) * DS
                h += k * DS * 0.5
                pts.append((x, y, h))
            paths.append(pts)
    a = np.array(paths)                                   # (N, T, 3)
    offs = np.array([0.005, 0.085, 0.160])                # 차체를 덮는 원 중심 (뒤축 기준)
    px = a[..., 0:1] + np.cos(a[..., 2:3]) * offs         # (N, T, 3)
    py = a[..., 1:2] + np.sin(a[..., 2:3]) * offs
    first = np.repeat(SERVOS1, len(SERVOS2))
    second = np.tile(SERVOS2, len(SERVOS1))
    return px, py, first, second


PX, PY, FIRST, SECOND = _build()
NT = PX.shape[1]


def plan(dist, pose, prev_servo, tunnel=False):
    half_w = P['TUN_HALF_W'] if tunnel else P['HALF_W']
    soft_w = P['TUN_SOFT'] if tunnel else P['SOFT']
    w_clr = P['TUN_W_CLR'] if tunnel else P['W_CLR']
    w_left = 0.0 if tunnel else P['W_LEFT']
    """dist: 각 칸에서 막힌 곳까지 거리(m). pose: 명령이 반영될 때의 예상 위치(dx, dy, dth)."""
    dx, dy, th = pose
    c, s = math.cos(th), math.sin(th)
    wx = dx + c * PX - s * PY
    wy = dy + s * PX + c * PY
    row, col = to_cells(wx, wy)
    inside = (row >= 0) & (row < GH) & (col >= 0) & (col < GW)
    d = dist[np.clip(row, 0, GH - 1), np.clip(col, 0, GW - 1)]
    d = np.where(inside, d, 1.0)
    clear = d.min(axis=2)                                  # (N, T)
    # 지금 이미 가까운 상태에서는 더 가까워지지 않는 경로를 허용
    ref = dist_at(dist, [(dx + c * o, dy + s * o) for o in (0.005, 0.085, 0.160)])
    limit = min(half_w, max(ref - 0.012, 0.055))
    hit = clear < limit
    free_n = np.where(hit.any(axis=1), hit.argmax(axis=1), NT)
    length = free_n * DS
    mask = np.arange(NT)[None, :] < free_n[:, None]
    soft = np.minimum(clear, half_w + soft_w) - half_w
    wsum = mask.sum(axis=1)
    quality = np.where(wsum > 0, (soft * mask).sum(axis=1) / np.maximum(wsum, 1) / soft_w, -1.0)
    score = (P['W_LEN'] * length / (NT * DS) + w_clr * quality
             - w_left * (FIRST + 0.6 * SECOND) / 16.0
             - P['W_SMOOTH'] * np.abs(FIRST - prev_servo) / 20.0
             - P['W_STEER'] * (np.abs(FIRST) + np.abs(SECOND)) / 20.0)
    i = int(np.argmax(score))
    return int(FIRST[i]), float(length[i]), i, float(length.max())


def dist_at(dist, points):
    out = 1.0
    for x, y in points:
        r, c = int((x - GX0) / RES), int((y + GY) / RES)
        if 0 <= r < GH and 0 <= c < GW:
            out = min(out, float(dist[r, c]))
    return out


# ---------- 추측항법: 보낸 명령이 LAT 초 뒤에 반영된다고 보고 이동량 계산 ----------
commands = [(-1e9, 0, 0.0)]            # (보낸 시각, 서보, 속도 m/s)
odo_speed = 0.0


def integrate(t0, t1, speed):
    """t0..t1 동안 차량의 이동 (dx, dy, dth) 와 끝 속도"""
    x = y = h = 0.0
    t = t0
    while t < t1 - 1e-6:
        dt = min(0.025, t1 - t)
        servo, target = 0, 0.0
        for sent, sv, sp in reversed(commands):
            if sent + P['LAT'] <= t:
                servo, target = sv, sp
                break
        rate = 1.5 if abs(target) < abs(speed) else 0.6
        speed += max(-rate * dt, min(rate * dt, target - speed))
        dth = speed * _curv(servo) * dt
        x += math.cos(h + dth / 2) * speed * dt
        y += math.sin(h + dth / 2) * speed * dt
        h += dth
        t += dt
    return (x, y, h), speed


def send(servo, speed_mps, at=None):
    units = int(round(speed_mps / 0.0513))
    jchm.control.set_motor(int(servo), int(servo), units)
    commands.append((time.perf_counter() if at is None else at, int(servo), units * 0.0513))
    del commands[:-40]


def lidar_points():
    try:
        theta, dist = jchm.lidar.get_lidar()
    except Exception:
        return np.zeros((0, 2))
    a = np.radians(np.asarray(theta, float))
    r = np.asarray(dist, float) / 1000.0
    ok = (r > 0.06) & (r < P['LIDAR_MAX'])
    x = 0.0717 + r[ok] * np.cos(a[ok])
    y = -r[ok] * np.sin(a[ok])
    # 차체 자체에 해당하는 점은 제외
    own = (x > -0.07) & (x < 0.19) & (np.abs(y) < 0.09)
    return np.stack([x[~own], y[~own]], 1)


# ---------- 주행 루프 ----------
memory = np.zeros((0, 3))              # 지나오며 본 막힌 점 (현재 차량 x, y, 본 시각)
t_prev = None
servo = 0
stuck = 0
backs = 0
good = 0
frame_no = 0
tunnel_until = -1.0
while True:
    img = jchm.camera.get_image("center")
    if img is None:
        continue
    now = time.perf_counter()
    if t_prev is None:
        t_prev = now
    # 1) 지난 프레임 이후 이동만큼 기억을 옮김
    (mx, my, mth), odo_speed = integrate(t_prev, now, odo_speed)
    t_prev = now
    if len(memory):
        c, s = math.cos(mth), math.sin(mth)
        qx, qy = memory[:, 0] - mx, memory[:, 1] - my
        memory = np.stack([c * qx + s * qy, -s * qx + c * qy, memory[:, 2]], 1)
        inside_car = (memory[:, 0] > -0.06) & (memory[:, 0] < 0.19) & (np.abs(memory[:, 1]) < 0.085)
        memory = memory[~inside_car & (now - memory[:, 2] < P['MEM_AGE'])]
    # 2) 관측. 양옆 가까이에 벽이 있으면 터널: 카메라 대신 LiDAR 만 사용
    lp = lidar_points()
    near_x = (lp[:, 0] > -0.05) & (lp[:, 0] < P['TUN_X'])
    walls_l = np.count_nonzero(near_x & (lp[:, 1] > 0.03) & (lp[:, 1] < P['TUN_SIDE']))
    walls_r = np.count_nonzero(near_x & (lp[:, 1] < -0.03) & (lp[:, 1] > -P['TUN_SIDE']))
    if min(walls_l, walls_r) >= P['TUN_MIN']:
        tunnel_until = now + P['TUN_HOLD']
    tunnel = now < tunnel_until
    bev, small = observe(img)
    if tunnel:
        small = np.zeros_like(small)
        memory = memory[:0]
    seen = np.stack([OBS_X[small], OBS_Y[small]], 1)
    grid = np.zeros((GH, GW), np.uint8)
    if P['MEM'] and len(memory):
        r, c_ = to_cells(memory[:, 0], memory[:, 1])
        ok = (r >= 0) & (r < GH) & (c_ >= 0) & (c_ < GW)
        r, c_, memory = r[ok], c_[ok], memory[ok]
        hidden = ~VIS[r, c_]                       # 지금 안 보이는 곳만 기억 유지
        memory = memory[hidden]
        grid[r[hidden], c_[hidden]] = 1
    r, c_ = to_cells(seen[:, 0], seen[:, 1])
    ok = (r >= 0) & (r < GH) & (c_ >= 0) & (c_ < GW)
    grid[r[ok], c_[ok]] = 1
    if P['MEM']:
        keep = seen[ok & (seen[:, 0] < P['MEM_X'])]
        memory = np.concatenate([memory, np.column_stack([keep, np.full(len(keep), now)])])
        if len(memory) > 6000:
            memory = memory[-6000:]
    if P['LIDAR'] or tunnel:
        r, c_ = to_cells(lp[:, 0], lp[:, 1])
        ok = (r >= 0) & (r < GH) & (c_ >= 0) & (c_ < GW)
        grid[r[ok], c_[ok]] = 1
    dist = cv2.distanceTransform(1 - grid, cv2.DIST_L2, 3) * RES
    # 3) 명령이 반영되는 시점의 위치를 예측하고 궤적 선택
    pose, _ = integrate(now, now + P['LAT'], odo_speed)
    best_servo, length, index, longest = plan(dist, pose, servo, tunnel)
    if longest < P['STUCK_LEN']:
        stuck += 1
    else:
        stuck = 0
    if stuck >= P['STUCK_N'] and backs < 6:
        # 막힘: 반대 방향으로 꺾어 짧게 후진
        steer_back = -int(np.sign(servo if servo else -1)) * 7
        send(steer_back, -P['BACK_SPEED'] * 0.0513)
        time.sleep(P['BACK_TIME'])
        send(0, 0.0)
        time.sleep(0.3)
        backs += 1
        stuck = 0
        continue
    servo = best_servo
    reach = min(max((length - P['STUCK_LEN']) / max(P['L1'] + P['L2'] - P['STUCK_LEN'], 1e-3), 0.0), 1.0)
    speed = P['V_MIN'] + (P['V_MAX'] - P['V_MIN']) * reach ** P['V_POW'] * max(0.0, 1.0 - P['V_CURVE'] * abs(servo) / 10.0)
    if longest < P['STUCK_LEN']:
        speed = 0.0
    if tunnel and speed > 0.0:
        speed = min(speed, P['TUN_V'])
    send(servo, speed, now)
    if length > 0.4:
        good += 1
        if good >= 15:
            backs = 0
    else:
        good = 0
    frame_no += 1
    if frame_no % 8 == 0:
        view = bev.copy()
        view[~VALID] = 0
        occ = np.where(grid[::-1, ::-1] > 0, 255, 40).astype(np.uint8)
        occ = cv2.cvtColor(occ, cv2.COLOR_GRAY2BGR)
        for i in range(NT):
            r, c_ = to_cells(pose[0] + math.cos(pose[2]) * PX[index, i, 0] - math.sin(pose[2]) * PY[index, i, 0],
                             pose[1] + math.sin(pose[2]) * PX[index, i, 0] + math.cos(pose[2]) * PY[index, i, 0])
            if 0 <= r < GH and 0 <= c_ < GW:
                cv2.circle(occ, (int(GW - 1 - c_), int(GH - 1 - r)), 1, (0, 0, 255), -1)
        occ = cv2.resize(occ, (int(GW * view.shape[0] / GH), view.shape[0]), interpolation=cv2.INTER_NEAREST)
        jchm.camera.show_image(np.hstack([view, occ]), "center", quality=80)
        print(f"servo {servo} speed {speed:.2f} free {length:.2f}" + (" tunnel" if tunnel else ""))
