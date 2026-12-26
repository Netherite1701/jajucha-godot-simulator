# 에이전트 API

실행 중인 시뮬레이터는 `127.0.0.1`(8766부터 빈 포트)에서 수신 대기합니다. `scripts/agent_server.gd`가
이를 구현하고, `agent/jajucha.py`가 클라이언트입니다. 다른 기기에서는 접근할 수 없습니다.

## 찾기 및 인증

`%LOCALAPPDATA%\JajuchaGodotSimulatorData\agent.json`(또는 `%JAJUCHA_DATA_DIR%\agent.json`):

```json
{"port": 8766, "token": "…", "pid": 1234, "version": "0.3.0"}
```

토큰은 시작할 때마다 바뀝니다. 시뮬레이터가 여러 개 열려 있으면 파일이 가장 최신 것을 가리킵니다.
`--` 뒤에 올 수 있는 시작 옵션: `--agent-port=N`, `--no-agent`, `--paused`, `--track=type1`, `--light=weak`,
`--course=prelim|final`, `--course-seed=N`.

## 메시지

각 방향으로 한 줄에 JSON 객체 하나씩. 요청: `{"token": …, "cmd": …, "id": 선택}`. 응답:
`{"ok": true, …}` 또는 `{"ok": false, "error": …}`. 토큰이 틀리면 연결이 닫힙니다.

| cmd | fields | reply |
|---|---|---|
| `status` | | state (아래) |
| `sensors` | `images` (`left`, `center`, `right`, `depth`), `format` `png`\|`rgb8`, `after_frame` | `frame`, `time_s`, `images` (base64), `lidar_angles_deg`, `lidar_ranges_mm` |
| `drive` | `left`, `right`, `speed`, `seconds` (≤ 60) | 차량이 정지하면 응답: state와, 도중에 끊긴 경우 `interrupted` |
| `control` | `left`, `right`, `speed` | `ok`; 모터는 변경, `stop`, 또는 연결 해제까지 유지됨 |
| `stop` / `reset` / `manual` | | state |
| `track` / `light` | `name` | state |
| `course` | `name` (`practice`, `prelim`, `final`), `seed` (0–2 프리셋, 그 외 무작위) | state |
| `relocate` | | state (마지막 실패 구간의 재시작 자세, 비상 정지 해제) |
| `start_light` | | state (체육관 트랙의 스타팅 라이트/출발 신호 시작) |
| `pause` / `resume` | | state |
| `controller` | | 선택된 트랙의 내장 드라이버를 시작 |
| `stop_notebook` | | 실행 중인 노트북 셀을 중지 |
| `display` | `display_png_b64` | Python 출력 패널에 그림 표시 |
| `screenshot` | | 창의 `png_b64` |
| `quit` | | 시뮬레이터를 닫음 |

State: `version, track, light, course, course_seed, time_s, frame, paused, emergency_stopped, stop_reason, speed_mps,
steering_deg, driver` (`keyboard`, `agent`, `controller`, `notebook`, `stopped`), `pose {x_m, z_m, heading_deg}`
(ground truth). 대회 코스(`prelim`/`final`)에서는 `mission` 객체가 추가됩니다:
`{course, seed, state, clock_s, score, missions, lane_touches, lane_touch_seconds, departures, last_speed_mps, events}`.
`practice`에서는 `mission`이 없습니다. 자세한 미션과 점수는 `docs/MISSIONS.md`를 참조하세요.

일시정지 중인 `drive`는 주행 동안에만 시간을 흘리고 다시 일시정지합니다. 한 번에 하나의 `drive`만;
실행 중인 컨트롤러나 노트북 셀은 먼저 중지해야 합니다.
