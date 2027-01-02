# Bodock Linux CLI (`bodock`)

Bodock 리눅스 CLI는 Linux에서 Bodock의 상태·최신 버전·모듈 카탈로그·환경 진단·환경별 설치 안내를 터미널에서 확인하는 도구입니다.
**Python 3.8+ 표준 라이브러리만 사용**하며 외부 패키지 의존성이 없습니다.

## 요구 사항

- Linux (bash 4+, `readlink`, `ln` — 설치 스크립트용)
- Python 3.8 이상 (`python3`, 추가 패키지 불필요)
- 네트워크는 `version`(GitHub 조회), `modules list --source remote`, `doctor`(기본 네트워크 검사)에서만 사용합니다.

## 설치

저장소 루트에서 실행합니다. `sudo`는 필요하지 않습니다.

```bash
bash cli/bodock-linux/install-linux.sh                    # ~/.local/bin/bodock 심볼릭 링크 생성
bash cli/bodock-linux/install-linux.sh --dry-run          # 변경 없이 계획만 출력
bash cli/bodock-linux/install-linux.sh --prefix "$HOME/.local"
bash cli/bodock-linux/install-linux.sh --force            # 기존 일반 파일을 백업(.bak.<timestamp>) 후 교체
```

- 기본 설치 위치: `$HOME/.local/bin/bodock` → `<repo>/cli/bodock-linux/bin/bodock` 심볼릭 링크
- `--prefix <dir>`(또는 `--prefix=<dir>`): `<dir>/bin/bodock`에 링크를 만듭니다.
- `--dry-run`: 파일을 만들거나 바꾸지 않고 수행할 작업만 출력합니다.
- `--force`: 대상 위치에 심볼릭 링크가 아닌 일반 파일이 있으면 백업 후 교체합니다. (없으면 오류로 중단)
- 설치 없이 저장소에서 바로 실행할 수도 있습니다: `./cli/bodock-linux/bin/bodock --help`

`$HOME/.local/bin`이 `PATH`에 없으면 설치 스크립트가 아래 안내를 출력합니다.

```bash
export PATH="$HOME/.local/bin:$PATH"
```

## 명령어

모든 명령은 `--json`을 지원합니다. `--json`은 명령 앞(`bodock --json status`)과 뒤(`bodock status --json`) 어디에나 둘 수 있습니다.

| 명령어 | 설명 |
|---|---|
| `bodock status` | CLI 버전, 플랫폼, 저장소 감지, 설치 위치/PATH, 로컬 버전 메타데이터, 모듈 카탈로그 요약 |
| `bodock version` | 최신 Bodock 릴리스 버전 조회 (GitHub `hiJiwho/Bodock` `releases/latest`), 실패 시 로컬 메타데이터 폴백 |
| `bodock modules list` | 모듈 카탈로그 조회 (저장소의 `hosting/bodock/registry.json` 또는 원격 Bodock-store 카탈로그) |
| `bodock doctor` | Linux 환경·권한·도구·네트워크/DNS 도달성 점검 |
| `bodock install-guide` | 현재 환경(또는 `--target`)에 맞는 설치 단계 안내 |
| `bodock help`, `-h`, `--help` | 도움말 |
| `bodock --version` | `bodock version`과 동일 |

### `bodock status [--json]`

네트워크를 사용하지 않고 현재 상태를 요약합니다.

- CLI 버전, Python 버전, 플랫폼/배포판
- 저장소 체크아웃 감지 여부(`BODOCK_REPO_ROOT` 또는 스크립트 위치 기준)
- `bodock` 설치 위치(`PATH` 탐색), 심볼릭 링크 대상, `PATH` 포함 여부
- 로컬 버전 메타데이터(`hosting/bdo/kernel/version.json`의 `latestVersion`, `buildNumber`, `channel`)
- 로컬 모듈 카탈로그 모듈 수·`generatedAt`

### `bodock version [--local] [--timeout <sec>] [--json]`

- 기본: GitHub API `https://api.github.com/repos/hiJiwho/Bodock/releases/latest`를 조회하고, 실패하면 `hiJiwho/Bodock-releases` `releases/latest`를 시도한 뒤, 그래도 실패하면 저장소의 로컬 메타데이터(`hosting/bdo/kernel/version.json`)로 폴백합니다.
- `--local`: 네트워크 조회 없이 로컬 메타데이터만 읽습니다.
- `--timeout <sec>`: 네트워크 타임아웃(초). 기본값은 6초(`BODOCK_TIMEOUT` 환경 변수로 변경 가능).
- 출력: `source`(`github-release` | `github-release-fallback` | `local-metadata`), `latestVersion`, `tag`, `name`, `publishedAt`, `releaseUrl`, `assets`, `localVersion`, `upToDate` 등
- GitHub 조회가 모두 실패하고 로컬 메타데이터도 없으면 종료 코드 1입니다.

### `bodock modules list [--source auto|local|remote] [--tier <tier>] [--search <text>] [--timeout <sec>] [--json]`

- `--source auto`(기본): 저장소의 로컬 카탈로그(`hosting/bodock/registry.json`)가 있으면 로컬을 사용하고, 없으면 원격 카탈로그를 조회합니다.
- `--source local`: 로컬 카탈로그만 사용합니다.
- `--source remote`: 원격 카탈로그를 조회합니다. 기본 후보:
  1. `https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/registry.json`
  2. `https://hijiwho.github.io/Bodock-store/registry.json`
  3. `https://bodock.753210.xyz/registry.json`
- `--tier system|first|second|third`: 계층 필터
- `--search <text>`: `id`/`name`/`description`/`category`/`tier`/`format` 부분 문자열 검색(대소문자 무시)
- 출력 필드: `id`, `name`, `version`, `tier`, `format`, `required`, `category`, `description`
- 카탈로그를 불러오지 못하면 종료 코드 1입니다.

### `bodock doctor [--no-network] [--strict] [--timeout <sec>] [--json]`

점검 항목(`checks` 배열의 `id`):

| 그룹 | id | 내용 |
|---|---|---|
| environment | `os` | Linux 여부, 커널/아키텍처, `/etc/os-release` 배포판 이름 |
| environment | `python` | Python 3.8 이상 여부 |
| environment | `display` | `DISPLAY`/`WAYLAND_DISPLAY` 존재 여부 (헤드리스면 경고) |
| environment | `path` | `~/.local/bin`이 `PATH`에 있는지 |
| permissions | `home-writable` | `$HOME` 쓰기 가능 여부 |
| permissions | `local-bin` | `~/.local/bin` 쓰기 가능 여부(없으면 생성 가능 여부) |
| repository | `repository` | Bodock 저장소 체크아웃 감지 여부 |
| repository | `registry-local` | 로컬 모듈 카탈로그 읽기 가능 여부 |
| tools | `tools` | `git`, `curl`, `unzip` 존재 여부 |
| network | `dns:<host>`, `http:<host>` | DNS 조회 및 HTTPS 도달성 |

- 기본 네트워크 대상: `open.neis.go.kr`, `bodock.753210.xyz`, `install.753210.xyz`
- `--no-network`: DNS/HTTP 검사를 건너뜁니다(`skipped`로 표시).
- `--strict`: 경고(warn)가 하나라도 남으면 종료 코드 1을 반환합니다.
- 기본 종료 코드: 치명 항목(`fail`)이 없으면 0. `fail`이 있으면 1.
- 네트워크/DNS 실패는 `warn`으로 기록됩니다(오프라인 환경에서도 CLI는 정상 종료).

### `bodock install-guide [--target auto|linux|wsl|windows|macos|android] [--json]`

- 기본(`auto`)은 현재 환경을 감지합니다: Termux → `android`, Windows → `windows`, macOS → `macos`, WSL → `wsl`, 그 외 Linux → `linux`.
- 환경별 설치 단계와 자산 URL을 출력합니다.
  - **linux**: `bodock-launcher-linux.zip` 내려받아 압축 해제 후 `bodock_class` 실행 (선택: `bodock-standalone-linux.zip`의 `bodock_standalone`). Linux에는 `install.753210.xyz` 원라인 스크립트가 없고 GitHub 릴리스 ZIP 배포만 있습니다.
  - **wsl**: Windows 호스트의 `install.ps1` 설치를 권장하고, WSLg에서 Linux ZIP 실행 방법을 함께 안내합니다.
  - **windows**: `irm https://install.753210.xyz/install.ps1 | iex`, `BoDock-Install.exe`, `bodock-launcher-windows.zip`, `Codock-Install.exe`
  - **macos**: `curl -fsSL https://install.753210.xyz/install.sh | bash`(macOS 전용), `bodock-launcher-macos.zip`, `BoDock-Online-Installer-macOS.zip`
  - **android**: `bodock-launcher-android.apk`
- 릴리스 자산 기본 주소: `https://github.com/hiJiwho/Bodock/releases/latest/download/<파일명>`

## 환경 변수

| 변수 | 설명 |
|---|---|
| `BODOCK_REPO_ROOT` | 저장소 루트를 직접 지정합니다. 미지정 시 이 스크립트 위치에서 자동 감지합니다. |
| `BODOCK_TIMEOUT` | 네트워크 타임아웃(초). 기본 6초. |
| `BODOCK_RELEASES_API_URLS` | `version`이 조회할 GitHub API URL 목록(쉼표 구분). |
| `BODOCK_REGISTRY_URLS` | `modules list --source remote`가 조회할 카탈로그 URL 목록(쉼표 구분). |
| `BODOCK_DOCTOR_HOSTS` | `doctor` 네트워크 점검 대상 목록(쉼표 구분). 호스트(`bodock.753210.xyz`) 또는 URL(`http://127.0.0.1:8080/health`) 형식. |
| `BODOCK_PYTHON` | 설치 스크립트가 버전 확인에 사용할 python3 실행 파일. |
| `GITHUB_TOKEN` | 선택: GitHub API 요청에 `Authorization: Bearer` 헤더로 사용됩니다(비공개/속도 제한 완화). |

## 종료 코드

| 코드 | 의미 |
|---|---|
| `0` | 성공 |
| `1` | 런타임/네트워크 오류, 또는 `doctor --strict`에서 경고 존재 |
| `2` | 사용법 오류(알 수 없는 명령/옵션) |

## 테스트

```bash
python3 -m unittest discover -s cli/bodock-linux/tests -v
# 또는
bash cli/bodock-linux/tests/run_tests.sh
```

테스트는 표준 라이브러리 `unittest`만 사용하며, 외부 네트워크 없이 로컬 HTTP 서버(`127.0.0.1`)로
GitHub API·원격 카탈로그·`doctor` 도달성 검사를 모의 검증합니다.

## 파일 구성

| 경로 | 역할 |
|---|---|
| `cli/bodock-linux/bin/bodock` | 실행 파일 (Python 3) |
| `cli/bodock-linux/lib/bodock_cli.py` | CLI 구현 (표준 라이브러리만 사용) |
| `cli/bodock-linux/install-linux.sh` | `<prefix>/bin/bodock` 심볼릭 링크 설치 스크립트 |
| `cli/bodock-linux/tests/test_bodock_cli.py` | 단위·스모크 테스트 |
| `cli/bodock-linux/tests/run_tests.sh` | 테스트 실행 래퍼 |
| `cli/bodock-linux/README.md` | 이 문서 |

## 참고

- 기존 저장소의 `tools/bodock_cli/`(Node.js 모듈 개발자 CLI, `bodock init/pack/registry/dev`)와는 별개의 도구이며 서로 충돌하지 않습니다.
- 기존 파일 수정 없이 신규 디렉터리 `cli/bodock-linux/`만 추가합니다.
