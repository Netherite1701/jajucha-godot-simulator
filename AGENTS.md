# Jajucha 시뮬레이터를 에이전트로 사용하기

경기 트랙 위에서 카메라 3대와 LiDAR를 갖춘 자동차입니다. 셸 또는 MCP를 통해 제어합니다.
Windows 전용입니다. 설치된 사본에서 이 파일은 `agent\jajucha.cmd` 옆에 있습니다
(`%LOCALAPPDATA%\Netherite1701.JajuchaGodotSimulator\current`); 설치 프로그램이 `jajucha`를 PATH에 추가합니다.
(시뮬레이터 자체 소스 코드를 작업 중이라면 대신 `CLAUDE.md`를 읽으세요.)

## 빠른 시작

```
jajucha start --paused      # 창을 엽니다. 시간은 운전할 때만 흐릅니다
jajucha see                 # 카메라 PNG 경로 + 방향별 가장 가까운 LiDAR 히트. PNG를 여세요.
jajucha drive --speed 3 --steer -4 --seconds 1.5    # 음수 조향 = 왼쪽
jajucha status
jajucha reset               # 시작 지점으로 돌아가고 비상 정지를 해제합니다
jajucha quit
```

모든 명령은 JSON 객체 하나를 출력하며, 오류는 종료 코드 1과 함께 stderr로 나옵니다. `jajucha -h`가 모든 명령을 나열합니다.

## MCP

```
claude mcp add jajucha -- "%LOCALAPPDATA%\Netherite1701.JajuchaGodotSimulator\current\python\python.exe" "%LOCALAPPDATA%\Netherite1701.JajuchaGodotSimulator\current\agent\jajucha.py" mcp
```

다른 클라이언트: `agent\mcp.example.json`을 참조하세요. 도구: start, status, see, drive, stop, reset, set_track, set_light,
set_paused, screenshot.

## 드라이버 작성하기

손으로 보고 운전하는 것은 느립니다. 실제 드라이버를 만들려면 자동차의 API로 Python을 작성하고 실행하세요:

```
jajucha run my_driver.py    # 번들 Python 사용 (numpy 1.26, OpenCV)
```

```python
import jchm, time                              # `time`은 시뮬레이션 시간을 따릅니다
image = jchm.camera.get_image("center")        # BGR uint8, 640 x 400 ("left", "right", "depth"도 가능)
(V, L, R), grid = jchm.camera.gridFront(image) # 자동차에서와 같은 가장자리 거리
angles_deg, ranges_mm = jchm.lidar.get_lidar() # 0 = 전방, 양수 = 오른쪽
jchm.control.set_motor(left, right, speed)     # 서보 -10..10 (음수 = 왼쪽), 속도 -30..30
jchm.camera.show_image(grid)                   # 시뮬레이터의 Python 출력 패널에 표시
```

같은 코드가 앱의 Code 작업공간에서 실행되며, 시뮬레이터 전용 `time` 동작을 제외하고는
자동차의 `jchm` 이름을 따릅니다. 예: `agent\examples\first_drive.py`.

## 사실

- 조향: 단위당 2도, 앞바퀴당 ±10단위. 속도 3 ≈ 0.20 m/s, 4 ≈ 0.25 m/s, 6 ≈ 0.33 m/s.
- 자동차는 명령 후 약 0.15초 뒤에 반응합니다.
- 트랙: `gym` (경기 코스, 0.9 m 패널 41개) 및 `type1` (검은색 위 흰색 테이프, 주변에
  LiDAR가 볼 것이 없음). 조명: `strong`, `weak`.
- 대회 코스: `gym`에서 `jajucha course final --seed 3`(예선은 `prelim`, 연습은 `practice`)으로 미션을 켭니다.
  시드 0–2는 프리셋, 그 외는 시드 기반 무작위 배치입니다. `jajucha light-go`는 스타팅 라이트를 시작하고,
  `jajucha relocate`는 실패한 구간 다음 자세로 옮기며 비상 정지를 해제합니다. 대회 코스에서 `status.mission`은
  심판 보고서(상태, 시계, 점수, 미션별 결과, 최근 이벤트)이고 연습 코스에는 없습니다. `type1`을 고르면 미션이
  꺼지고, 대회 코스를 고르면 `gym`으로 돌아갑니다. 미션과 채점 규칙은 `docs/MISSIONS.md`를 참조하세요.
- `status.pose`는 디버깅용 시뮬레이터 실제값(ground truth)입니다. 실제 자동차는 이를 측정할 수 없으며, 이를 기준으로 주행하지 마세요.
- 창 앞에 있는 사람이 언제든지 자동차를 멈출 수 있습니다 (Space 또는 F8). `status.emergency_stopped`가 이를 알려주고, `reset`이 해제합니다.
- `jajucha stop`은 모든 움직임을 끝냅니다 (자동차가 정지 상태로 제동). 스크립트가 설정한 모터는 스크립트가 종료될 때 멈춥니다.

프로토콜 상세: `docs/AGENT_API.md`.
