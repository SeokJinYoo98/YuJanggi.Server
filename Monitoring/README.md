<h3 align="center">Tech Stack</h3>
<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/devicons/devicon@latest/icons/csharp/csharp-original.svg" height="40" alt="C#" title="C#" />
  <img src="https://cdn.jsdelivr.net/gh/devicons/devicon@latest/icons/dotnetcore/dotnetcore-original.svg" height="40" alt=".NET" title=".NET" />
  <img src="https://cdn.jsdelivr.net/gh/devicons/devicon@latest/icons/postgresql/postgresql-original.svg" height="40" alt="PostgreSQL" title="PostgreSQL" />
</p>
<p align="center">.NET 10 · ASP.NET Core Razor Pages · Npgsql 10.0.3 · PostgreSQL · systemd</p>

# 유장기 접속 로그 관제

`yujanggi.service`의 본문 길이 검증 오류를 한국 시간으로 집계합니다. 어제까지 7일간의 수신 오류를 일별 그래프와 상위 5개 값으로 표시합니다. 송신 오류와 출처 미확인은 같은 기간의 합계를 따로 표시합니다.

- 로컬 JSON Lines 파일과 운영 서버의 systemd 저널 지원
- 날짜별 재집계, 미수집과 오류 0건 구분
- DB 쓰기 계정과 조회 계정 분리, 웹 인증 필수
- 게임 서버 코드 및 게임 DB와 독립된 솔루션

## 로그인 없는 공개 페이지

`Monitoring`에서 아래 명령을 실행하고 [로컬 미리보기](http://127.0.0.1:5188/)를 엽니다. 검증은 임시 폴더에서 합성 데이터를 사용합니다. 미리보기는 Ctrl+C로 중지합니다.

```powershell
dotnet build Collector
python -B VerifyPublic.py
python -B Preview.py
```

배포 대상은 `Public/` 아래의 `index.html`, `style.css`, `report.js`, `report.json` 네 파일뿐입니다. 브라우저는 같은 경로의 JSON만 조회합니다. 마지막 집계는 JSON 생성 시각이며 화면은 생성 당시 어제까지 7일을 표시합니다.

### 운영 집계 생성 방법

- 운영 서버의 비공개 출력 디렉터리를 미리 만듭니다. `dotnet Collector.dll --public-journal 출력폴더`는 KST 날짜별로 같은 Collector 분류기를 사용하며 PostgreSQL에 접속하지 않습니다.
- 운영 저널은 2026-12-15 KST부터 전날까지 최대 7일만 조회합니다. 첫날에는 저널을 조회하지 않고 집계 대기 상태를 생성합니다. 빈 날짜는 미수집, 로그가 있고 수신 오류가 없으면 0건입니다. 입력을 읽지 못하면 기존 JSON을 유지합니다.
- `yujanggi-public.timer`가 매일 00:10 KST에 `yujanggi-public.service`를 실행합니다. 앱은 `/opt/yujanggi-monitor/public`, 결과는 `/var/lib/yujanggi-public/report.json`에 있습니다. 기존 내부 DB용 타이머와 독립적입니다.
- 파일 검증은 `dotnet Collector.dll --public-files 출력폴더 입력폴더 [시작일]`로 실행합니다. 대상 날짜마다 서비스 전용 `yyyy-MM-dd.jsonl` 파일이 필요합니다.
- 공개 전에 대상 기간과 표기를 점검하고 검증한 JSON만 정적 경로로 복사합니다. 서비스 로그, 로컬 설정 및 내부 Dashboard는 배포 대상에서 제외합니다.

## Windows 개발 환경

`YuJanggi.Server\Monitoring` 폴더에서 실행합니다. 처음 빌드하거나 코드를 바꿨을 때만 중지 상태에서 `dotnet build Monitoring.slnx -c Release`를 실행합니다.

```powershell
powershell.exe -NoProfile -File .\LocalDev.ps1 Start
powershell.exe -NoProfile -File .\LocalDev.ps1 CopyPassword
```

재부팅 후에도 위 두 명령을 사용합니다. Edge에서 [대시보드](http://127.0.0.1:5187/)를 열고 사용자 이름 `monitor`와 복사된 비밀번호를 입력합니다. 붙여넣은 뒤 `Set-Clipboard -Value ''`로 현재 클립보드를 비우세요.

- 중지할 때는 `powershell.exe -NoProfile -File .\LocalDev.ps1 Stop`을 실행합니다. 개발 DB는 유지됩니다. 아래 임시 검증과 웹 포트가 같으므로 검증 전에 중지하세요.
- 최초 실행은 설치된 PostgreSQL 18로 `%LOCALAPPDATA%\YuJanggi\MonitoringDev`에 전용 클러스터와 Windows 사용자 암호화 설정을 만듭니다. DB는 `127.0.0.1:55487`의 `yj_monitor_dev`만 사용합니다.
- 최초 실행 후 날짜가 바뀌면 실행 중에 `powershell.exe -NoProfile -File .\LocalDev.ps1 Seed`로 어제까지 7일의 합성 샘플을 다시 집계합니다. 이 개발 DB는 샘플 전용입니다. 수요일은 미수집, 금요일은 수신 0건입니다.

## 로컬 검증

Windows에서 .NET 10 SDK, PowerShell 7, PostgreSQL 18 실행 파일이 필요합니다. 이 문서의 작업 경로는 `YuJanggi.Server/Monitoring`입니다.

```powershell
dotnet build Monitoring.slnx
./Verify.ps1
```

설치 경로가 다르면 `./Verify.ps1 -Bin 'PostgreSQL의 bin 경로'`를 사용합니다. 검증은 임시 DB와 임의의 비밀번호를 사용합니다. PostgreSQL은 임의의 로컬 포트, 웹은 127.0.0.1의 5187 포트를 사용합니다. 검증이 끝나면 두 프로세스를 종료하고 임시 디렉터리를 정리합니다.

[샘플](sample.jsonl)의 날짜를 어제로 옮겨 다음 결과를 검사합니다.

| 검증 항목 | 기대 결과 |
| --- | --- |
| KST 자정 경계와 스택 트레이스 | 00:00:00부터 23:59:59까지 3건 |
| 동일한 숫자의 수신·송신·스택 없는 예외 | 각 1건, 수신 그래프와 상위 표에는 1건만 반영 |
| 동일 날짜 두 번 실행 | GET␠ 2건, ABCD 미분류 1건 |
| 파일 누락, 빈 파일, 잘못된 JSON | 기존 값과 최초·마지막 시각 유지 |
| 웹 접근 | 인증 전 401, 인증 후 200 |
| 그래프와 표 | 3건인 날과 0건인 날 각 하루, 미수집 5일, 값별 합계 2건과 1건 |
| 같은 날짜를 음수 6종으로 교체 | 이전 값 제거, 건수 동률이면 값 오름차순으로 5개만 표시 |

## 전용 DB 준비

내부 대시보드용 DB를 수동으로 구성할 때는 **게임 DB와 분리한 새 관제 DB**를 준비합니다. 역할 이름은 같은 PostgreSQL 클러스터에서 중복될 수 없으므로 전용 클러스터를 권장합니다.

1. 역할 생성 권한이 있는 소유자로 전용 DB에 접속합니다. psql에서 `\i schema.sql`을 최초 한 번 실행합니다.
2. psql에서 `\password yj_collector`와 `\password yj_dashboard`를 각각 실행해 서로 다른 비밀번호를 지정합니다. 소유자 계정은 앱에 전달하지 않습니다.
3. 환경변수에는 Npgsql 키워드 형식으로 Host, Port, Database, Username, Password를 설정합니다. 로컬 외의 호스트에는 코드에서 VerifyFull을 강제합니다.

| 프로세스 | 환경변수 | 용도 |
| --- | --- | --- |
| Collector | `YJ_WRITE_DB` | `yj_collector`의 연결 문자열 |
| Dashboard | `YJ_READ_DB` | `yj_dashboard`의 연결 문자열 |
| Dashboard | `YJ_WEB_PASSWORD` | 웹 사용자 `monitor`의 별도 비밀번호. 무작위 ASCII 20자 이상 권장, 최소 20자 필수 |

각 앱은 별도 터미널에서 실행합니다. 비밀값은 아래 입력창에서만 입력하고 소스, 명령 인수, 셸 기록, Git에 기록하지 않습니다.

### 집계 앱

```powershell
$env:YJ_WRITE_DB = Read-Host '집계 전용 Npgsql 연결 문자열' -MaskInput
dotnet run --no-build --project Collector -- 2026-12-12 --file sample.jsonl
Remove-Item Env:YJ_WRITE_DB
```

샘플의 고정 날짜가 화면 범위 밖이면 검증 스크립트로 어제 날짜의 결과를 확인합니다. 샘플은 로컬 검증 DB에서만 사용합니다.

### 웹 대시보드

```powershell
$env:YJ_READ_DB = Read-Host '조회 전용 Npgsql 연결 문자열' -MaskInput
$env:YJ_WEB_PASSWORD = Read-Host '웹 비밀번호' -MaskInput
dotnet run --no-build --project Dashboard
```

[로컬 대시보드](http://127.0.0.1:5187/)에서 `monitor`로 로그인합니다. 종료 후 터미널을 닫거나 두 환경변수를 제거합니다. 웹은 IPv4 루프백에서만 수신하며 외부 공개용 HTTP 포트를 열지 않습니다.

## 집계 기준

[서비스 설정](../docs/deploy/systemd/yujanggi.service)의 표준 출력과 오류가 systemd 저널에 기록됩니다. [로그 출력 코드](../src/View/NetworkView.cs)는 스택 트레이스에도 줄마다 오류 접두사를 붙입니다.

- 입력 형식은 `journalctl --system -u yujanggi.service --all -o json --output-fields=MESSAGE`와 같은 UTF-8 JSON Lines입니다. 각 줄에 문자열 형식의 `__REALTIME_TIMESTAMP`(Unix 마이크로초)와 `MESSAGE`가 필요합니다. 파일은 해당 서비스의 로그만 사용합니다.
- KST 당일 00:00 이상, 다음 날 00:00 미만을 집계합니다. 최초·마지막 발생 시각은 PostgreSQL의 timestamptz로 보관합니다.
- `[Error]: System.IO.InvalidDataException: 유효하지 않은 본문 크기입니다: `로 시작하는 예외와 연이어 나오는 스택 프레임을 한 건으로 셉니다. 발생 시각은 예외 첫 줄을 따릅니다.
- `MessageFramer.DecodeBodyLength`가 확인되면 수신, `MessageFramer.Encode`가 확인되면 송신입니다. 두 메서드가 모두 보이거나 어느 쪽도 확인되지 않으면 출처 미확인입니다. 수신 값만 프로토콜 해석에 사용합니다.
- [수신 코드](../src/Transport/Tcp/TcpClientConnection.cs)의 MessageFramer는 4바이트를 부호 있는 Big-endian 정수로 읽습니다. 1195725856은 `47 45 54 20`, 즉 `GET␠`입니다. GET␠와 PUT␠만 해당 HTTP 메서드의 시작과 일치한다고 표시합니다. 나머지는 미분류입니다.
- 4바이트로 요청 주소, 요청 전체의 유효성, 공격 의도를 확정할 수 없습니다. 건수는 예외 기록 수입니다.

| 종료 코드 | 처리 |
| --- | --- |
| 0 | 해당 날짜에 로그가 있어 집계를 교체함. 오류가 없으면 0건 |
| 1 | 입력 읽기 실패, 형식 오류 또는 journalctl 경고·실패. DB에 쓰지 않음 |
| 2 | 인수 또는 날짜 오류 |
| 3 | 해당 날짜의 로그가 비어 있음. 기존 집계를 유지하고 신규 날짜는 미수집 |
| 4 | DB 설정 또는 저장 실패. DB 상태 확인 후 다시 실행 |

[스키마](schema.sql)의 `monitor.days`에는 수집한 날짜만 남깁니다. `monitor.errors`에는 날짜, 오류 값, 출처, 해석, 건수, 최초·마지막 시각을 저장합니다. 날짜별 트랜잭션 잠금 후 기존 날짜와 종속 행을 교체합니다. 원본 메시지나 접속 식별 정보는 저장하지 않습니다.

출처 열이 없는 기존 관제 DB는 앱 교체 전에 소유자로 [migrate-origin.sql](migrate-origin.sql)을 한 번 적용합니다. 기존 행은 출처 미확인으로 분류되며 수신·송신을 구분하려면 원본 로그로 다시 집계해야 합니다. 새 DB는 schema.sql만 사용합니다.

저널 일부만 남은 날도 기록이 있으면 수집으로 표시합니다. 다시 집계하기 전에 해당 날짜의 보존 범위를 확인하세요. 입력이 비어 있거나 실패하면 과거에 성공한 결과가 계속 표시됩니다.

## 운영 준비

[서비스 예시](systemd/yujanggi-collector.service)와 [타이머 예시](systemd/yujanggi-collector.timer)는 매일 KST 00:10에 전날을 집계합니다. 아래 경로와 계정은 배포 예시입니다. 운영 설치와 공개는 별도 승인 후 진행합니다.

1. .NET 10 런타임과 journalctl 경로, 저널 보존 기간을 확인합니다. 전용 OS 계정 `yj-monitor`의 systemd-journal 그룹 권한은 다른 시스템 로그까지 읽을 수 있으므로 운영 권한 범위를 검토합니다.
2. `dotnet publish Collector -c Release -o ./publish/collector`의 결과를 예시 경로 `/opt/yujanggi-monitor/collector`에 배치합니다. `/etc/yujanggi-monitor/collector.env`는 root 전용 권한 0600으로 관리하고 `YJ_WRITE_DB`만 제공합니다.
3. 두 예시 파일을 systemd 단위로 등록하고 타이머를 활성화합니다. 종료 코드 3은 빈 날로 허용합니다. 실패 및 미수집은 집계 서비스 저널에서 확인합니다.
4. 타이머의 Persistent 설정은 장기간 중단 중 놓친 날짜를 모두 복구하지 않습니다. 누락일은 같은 실행 계정과 환경에서 `dotnet Collector.dll yyyy-MM-dd --journal`로 날짜별 재집계합니다.
5. 웹은 별도 계정과 환경에서 실행합니다. 원격 접속은 인증된 SSH 터널 또는 접근을 제한한 HTTPS 프록시를 사용합니다. Basic 인증 정보를 평문 네트워크로 전달하지 마세요. 프록시에서 Authorization 헤더 기록을 끄고 요청 제한을 설정합니다.

실시간 수집, 자동 차단, AI 요약은 포함하지 않습니다.
