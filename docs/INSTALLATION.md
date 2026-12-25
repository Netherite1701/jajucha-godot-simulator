# Windows 설치

릴리스 설치 프로그램의 이름은 `JajuchaGodotSimulator-win-x64-Setup.exe`입니다. 이는
Velopack의 사용자별 Windows 설치를 사용하고, 시작 메뉴 바로가기를 만들며,
일반 Windows 제거 항목을 등록합니다. 관리자 권한은
필요하지 않습니다.

## 한 줄 명령

```powershell
irm https://github.com/Netherite1701/jajucha-godot-simulator/releases/latest/download/install.ps1 | iex
```

설치 프로그램을 다운로드하고 SHA-256을 검사한 후 설치하고, `jajucha`(에이전트용 명령줄 및 MCP 서버,
`AGENTS.md` 참조)를 PATH에 추가합니다. 파일을 이미 한 폴더에 다운로드했다면
`.\install.ps1 -From <folder>`를 실행하세요. `-NoPath`는 PATH를 그대로 둡니다.

## Windows 게시자 경고

릴리스는 서명되지 않았습니다. Windows SmartScreen이 알 수 없는
게시자 경고를 표시할 수 있습니다. 계속하기 전에 설치 프로그램 SHA-256을 릴리스에 첨부된
`SHA256SUMS.txt`와 비교하세요. 서명 인증서가 없기 때문에
게시자 이름이 표시되지 않습니다.

## 데이터 위치

- 노트북: `%USERPROFILE%\Documents\JajuchaSimulator\Notebooks`
- 설정, 자동 저장 복구, 로그, 녹화:
  `%LOCALAPPDATA%\JajuchaGodotSimulatorData`
- 설치된 프로그램 파일: `%LOCALAPPDATA%` 아래 Velopack의 사용자별
  응용 프로그램 폴더

업데이트와 복구는 사용자 데이터를 대체하지 않습니다. 일반 제거는 노트북과
로컬 데이터 폴더를 모두 그대로 남깁니다. 작업을 지우려는 경우에만 직접
제거하세요. `install.ps1`을 사용했다면 `current\agent`로 끝나는 PATH 항목이 제거 후에도
남습니다. 이는 무해합니다.

## 업데이트

런처는 시작 시와 6시간마다 안정 GitHub 피드를 확인하도록 구성되어 있습니다.
확인은 Setup에서도 이용할 수 있습니다. 업데이트에는 승인이 필요합니다.
**업데이트 및 다시 시작**은 복구 데이터를 저장하고, 차량을 정지하고, 노트북
커널을 닫고, 패키지를 적용합니다. **나중에**는 현재 버전을 유지합니다.

업데이트 소스는 `Netherite1701/jajucha-godot-simulator`를 가리킵니다. 두 버전
업그레이드, 복구, 손상된 다운로드 동작은 아직 라이브 릴리스에 대해
검증되지 않았습니다.

## 진단

PowerShell에서 `JajuchaGodotSimulator.exe --self-test`를 실행하여 설치된
트랙, 센서, Python 실행 파일, 스타터 노트북을 검사합니다. JSON
보고서는 `%LOCALAPPDATA%\JajuchaGodotSimulatorData\evidence`에 기록됩니다.
카메라 렌더링을 활성화한 상태로 제공된 랩 컨트롤러 샘플을 실행하려면 `JajuchaGodotSimulator.exe --self-test-lap`을 실행하세요. 기계 판독 가능한 랩 결과와 카메라 데이터를 `evidence\laps` 아래에 기록합니다. 기록된 설치 실행에서 샘플은 7개 체크포인트 중 5개에서 멈췄으며, 성공적인 랩 예제가 아닙니다. 진단은 시뮬레이션 시간 약 90초가 걸리며 실행 중 시뮬레이터 창을 표시합니다.
