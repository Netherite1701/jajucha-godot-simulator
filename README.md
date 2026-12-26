# Jajucha 대회 시뮬레이터

[최신 Windows 설치 프로그램 다운로드](https://github.com/Netherite1701/jajucha-godot-simulator/releases/latest/download/JajuchaGodotSimulator-win-x64-Setup.exe)

Windows 10/11 x64용 Godot 4.7.2 시뮬레이터입니다. 2026 트랙 제작 설명서의 41셀 GridMap과 전체 크기 900 × 900 mm 패널 텍스처(각각 3 mm 폼보드 두께)를 모델링합니다. 트랙은 재사용 가능한 메시 라이브러리를 통해 `scenes/course_assembly.tscn`에서 계속 편집할 수 있습니다.

## 설치

PowerShell에서 (관리자 권한 없이, 다른 것 불필요):

```powershell
irm https://github.com/Netherite1701/jajucha-godot-simulator/releases/latest/download/install.ps1 | iex
```

또는 위 링크에서 설치 프로그램을 실행하세요.

## 코딩 에이전트용

시뮬레이터는 셸(`jajucha start`, `see`, `drive`, `run driver.py`) 또는 MCP
(`jajucha mcp`)로 주행할 수 있습니다. 에이전트는 [AGENTS.md](AGENTS.md)를 참조하세요. 프로토콜은 [docs/AGENT_API.md](docs/AGENT_API.md)에 있습니다.

Windows 패키지는 시뮬레이터, 전용 Python 3.12.15 런타임, 잠긴 노트북 종속성을 함께 묶습니다. `PATH`에 Godot나 Python이 필요하지 않습니다. 릴리스는 서명되지 않았으므로 Windows가 알 수 없는 게시자 경고를 표시할 수 있습니다. [설치 가이드](docs/INSTALLATION.md)를 참조하세요.

앱에는 **주행**(Drive) 및 **코드**(Code) 작업공간이 포함됩니다. 노트북 셀은 실행(Run)을 선택할 때만 실행되며, 노트북을 열어도 코드가 실행되지 않습니다. 커널은 별도의 IPython 프로세스에서 실행됩니다. 예제 노트북은 `notebooks/`에 있습니다.

노트북은 `Documents\JajuchaSimulator\Notebooks`에 저장하세요. 복구 데이터, 설정, 로그, 녹화는 업데이트 폴더 바깥의 `%LOCALAPPDATA%\JajuchaGodotSimulatorData`에 저장됩니다.

진단을 위해 PowerShell에서 `JajuchaGodotSimulator.exe --self-test`를 실행하면 `evidence\self-test.json`을 작성합니다. `--self-test-lap`을 실행하면 렌더러 기반 랩 모니터가 열리며, 랩 결과와 센서 녹화를 같은 `evidence\laps` 폴더에 작성합니다. 랩 검사는 컨트롤러가 실시간 카메라 이미지를 읽기 때문에 일반 Godot 렌더러가 필요합니다.

## 소스 개발

이 폴더를 Godot 4.7.2에서 열거나 `launch_godot.ps1`을 실행하세요. 도구 모음의 **컨트롤러 실행**은 루프백 `jchm` 심(shim)을 통해 제공된 카메라 전용 컨트롤러를 시작합니다. 개발 시 `JAJUCHA_PYTHON`을 Python 3.12 실행 파일로 설정할 수 있습니다. 설치된 빌드는 번들 인터프리터를 사용합니다. 원본 붙여넣기 컨트롤러 소스는 `python_bridge/user_supplied_original.txt`로 로컬에 보존되며 공개 내보내기에서 제외됩니다.

노트북의 `jchm.camera`는 640 × 400의 BGR `uint8` 이미지를 제공하고, `jchm.lidar`는 도(degree)와 밀리미터 배열을 반환하며, `jchm.control.set_motor`는 기존 컨트롤러의 서보 및 모터 규약을 사용합니다. F8은 전역 비상 정지를 트리거합니다. Drive 작업공간이 활성화된 동안 Space가 정지합니다.

## 대회 미션 코스

기본 연습 코스 위에 2026 대회 예선(`prelim`)과 결선(`final`) 미션을 켤 수 있습니다. 스타팅 라이트, 터널, 경사로, 장애물 구역, 피트 표지판, 옐로 플래그/속도 측정, 돌발 장애물과 채점 규칙은 [미션 코스 문서](docs/MISSIONS.md)에 있습니다. 대시보드의 Course 선택, `jajucha course final --seed 3`, `-- --course=final --course-seed=3`으로 사용합니다.

## 트랙 및 보정

기계 판독 가능한 레지스터는 [calibration.json](calibration.json), 출처와 한계는 [구현 노트](docs/IMPLEMENTATION_NOTES.md)를 참조하세요. 치수는 미터 단위입니다. 트랙 배치는 설명서의 그림 조립을 따르며, 배치는 설명서의 41패널 재고와 일치하고 잠정 차량 치수가 문서화되어 있습니다. 두 번째 트랙인 TYPE-1 연습 매트는 트랙 보기 위에서 강한/약한 조명과 함께 선택할 수 있으며, **컨트롤러 실행**이 선택된 트랙에 해당하는 드라이버를 시작합니다. 측면 카메라 외부 파라미터는 물리적으로 보정되지 않았습니다. 스테레오 깊이는 실제 거리 측정이 아니라 시뮬레이터 추정치입니다.

## 개발자 검사

구조 치수 검사를 실행합니다:

```powershell
& 'C:\dev\Godot_Installations\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe' --headless --path . --script res://tests/smoke_test.gd
```

루프백 접근으로 노트북 호스트 테스트를 실행합니다:

```powershell
python tests\notebook_host_smoke.py -v
python tests\agent_smoke.py      # 창을 엽니다; JAJUCHA_GODOT 설정 필요
```

카메라로 기록된 전체 회로는 다음을 실행합니다:

```powershell
& 'C:\dev\Godot_Installations\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe' --path . --script res://scripts/run_lap_monitor.gd
```

랩 모니터는 7개의 순서 있는 체크포인트 모두, 30 m 이상의 주행, 그리고 22 cm·30도 이내의 전방 출발선 통과를 요구합니다. 센서 이미지와 기계 판독 가능한 증거를 `.cache/`에 기록하며, 이는 배포에서 제외됩니다.

## 프로젝트 구조

- `scenes/main.tscn`: 시뮬레이션, 센서, 대시보드.
- `scenes/course_assembly.tscn`: 에디터에 표시되는 41타일 GridMap.
- `scripts/notebook_workspace.gd`: 앱 내 노트북 셀과 `.ipynb` 파일.
- `python_bridge/notebook_host.py`: 인증된 세션 호스트 및 IPython 관리자.
- `python_bridge/jchm.py`: 노트북용 카메라, LiDAR 및 제어 API.
- `python_bridge/run_python_controller.py`: 레거시 소스 개발 컨트롤러 브리지.
- `launcher/`: Velopack을 사용하는 자체 포함 .NET 업데이터 셸.
- `requirements.in` / `requirements.lock`: 고정된 종속성 입력 및 해시.
- `notebooks/`: 빠른 시작 및 검증된 랩 노트북 예제.

공개 릴리스를 만들기 전에 [검증 및 릴리스 게이트](docs/RELEASE_GATES.md)를 참조하세요. 타사 아트워크 및 종속성은 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 나열되어 있습니다.
