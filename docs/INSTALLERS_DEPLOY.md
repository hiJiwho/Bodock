# Bo-dock · Codock 통합 인스톨러 배포 및 운영 가이드 (Track W)

## 1. 아키텍처 개요

통합 인스톨러(`install.753210.xyz`)는 **웹 UI(`hosting/install/`)** 와 **로컬 설치 에이전트(`127.0.0.1:54321`)** 를 결합해 관리자 권한 없이 사용자 영역에 앱을 설치합니다. MSIX 및 자체 서명 인증서(`.cer`) 배포 방식은 폐기되었습니다.

- **웹 호스팅 (`hosting/install/`)**: `apps.json`에서 앱 목록과 OS별 다운로드 URL을 동적으로 로드합니다.
- **Windows 로컬 에이전트 (`hosting/install/install.ps1`)**: PowerShell 5.1+ 호환 `.NET System.Net.HttpListener`를 `http://127.0.0.1:54321/`에만 바인딩하여 `%LOCALAPPDATA%\Programs\<App>`에 압축 해제하고 바로가기(`.lnk`)를 생성합니다.
- **Windows 런처 (`tools/windows_installer/` → `Install.exe`)**: .NET 8 WinForms + `Microsoft.Web.WebView2` 기반의 **자체 포함(self-contained) 단일 실행 파일** 온라인 런처(`win-x64`, 별도 .NET 런타임 설치 불필요)입니다. `UserAgent`에 ` bodock-inst`를 추가해 `https://install.753210.xyz`를 로드하며, 시작 시 자동 설치 없이 사용자가 웹 UI에서 [설치 시작]을 클릭한 경우에만 `WebMessageReceived`로 설치를 수행합니다(백신 휴리스틱 오탐 최소화).
- **macOS 로컬 에이전트 (`hosting/install/install.sh`)**: macOS 기본 `python3` 표준 라이브러리(`http.server`)만 사용하여 동일한 `127.0.0.1:54321` 브릿지 및 비대화형 CLI(`--app bodock --yes`)를 제공합니다.
- **Android**: 로컬 브릿지 없이 `bodock` 최신 APK(`bodock-launcher-android.apk`) 직접 다운로드 버튼을 제공합니다.

---

## 2. 지원 앱 및 OS 매트릭스

직접 설치 대상 앱은 **`bodock`** 과 **`codock`** 2종뿐입니다(`bodock-tools`는 포함되지 않습니다).

| 앱 ID | 표시 이름 | Windows | macOS | Android | 릴리스 출처 |
| :--- | :--- | :---: | :---: | :---: | :--- |
| `bodock` | Bo-dock | 지원 (`bodock-launcher-windows.zip`) | 지원 (`bodock-launcher-macos.zip`) | 지원 (`bodock-launcher-android.apk`) | `hiJiwho/Bodock-releases` |
| `codock` | Codock Studio | 지원 (`Codock.Studio-0.5.1-win.zip`) | 지원 (`Codock.Studio-0.5.1-arm64-mac.zip`, Intel 폴백 포함) | 미지원 | `hiJiwho/Codock` |

---

## 3. 서브도메인 · 쿼리 파싱 규칙

호스트명은 `window.location.hostname`을 라벨 단위로 오른쪽에서 왼쪽으로 파싱합니다(`hosting/install/parser.js`). 우선순위는 **OS: 서브도메인 > `?os=` > `bodock-inst` 런처 > User-Agent**, **App: 서브도메인 > `?app=` > 기본값(`bodock`)** 입니다.

| 접속 URL 예시 | 해석 결과 | 동작 모드 |
| :--- | :--- | :--- |
| `https://windows.bodock.install.753210.xyz` | `os=windows`, `apps=[bodock]` | Windows 명령어/브릿지 대기 |
| `https://macos.codock.install.753210.xyz` | `os=macos`, `apps=[codock]` | macOS 명령어/브릿지 대기 |
| `https://android.bodock.install.753210.xyz` | `os=android`, `apps=[bodock]` | Android APK 바로 다운로드 |
| `https://bodock.install.753210.xyz` | `os=UA 감지`, `apps=[bodock]` | 감지된 OS 기준 분기 |
| `https://install.753210.xyz/?app=bodock,codock` | `os=UA 감지`, `apps=[bodock,codock]` | 복수 앱 선택 |
| `https://android.codock.install.753210.xyz` | `os=android`, `apps=[codock]` | 미지원 OS 안내 표시 |
| `https://unknown.install.753210.xyz` | 알 수 없는 라벨 무시 | 쿼리/UA/기본값 폴백 |

---

## 4. 로컬 브릿지 HTTP API 규격 (`http://127.0.0.1:54321`)

Windows(`install.ps1`)와 macOS(`install.sh`)는 동일한 HTTP 규격을 구현합니다.

### 공통 헤더
- `Access-Control-Allow-Origin`: 허용 Origin과 일치할 때만 해당 Origin을 그대로 반환(`*` 금지)
- `Vary: Origin`
- `Access-Control-Allow-Methods: GET, POST, OPTIONS`
- `Access-Control-Allow-Headers: Content-Type`
- `Access-Control-Allow-Private-Network: true`

### 엔드포인트
1. **`OPTIONS *`** → `204 No Content` (허용되지 않은 `Origin`은 `403 Forbidden`)
2. **`GET /ping`** → `200 OK`
   ```json
   {"status":"ready","os":"windows","version":"1.0.0"}
   ```
   (macOS는 `"os":"macos"`)
3. **`POST /install`**
   - 요청 예시:
     ```json
     {
       "apps": [
         {
           "id": "bodock",
           "downloadUrl": "https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip"
         }
       ],
       "options": {
         "createDesktopShortcut": true,
         "createStartMenuShortcut": true,
         "launchAfterInstall": true
       }
     }
     ```
   - 성공 응답 (`200 OK`) 후 로컬 에이전트는 자동으로 종료됩니다:
     ```json
     {
       "status": "ok",
       "os": "windows",
       "version": "1.0.0",
       "results": [
         {
           "id": "bodock",
           "status": "installed",
           "installPath": "C:\\Users\\...\\AppData\\Local\\Programs\\Bo-dock",
           "executablePath": "C:\\Users\\...\\AppData\\Local\\Programs\\Bo-dock\\launcher3_app.exe",
           "launched": true
         }
       ]
     }
     ```
4. **`GET /progress`** → `200 OK` (Windows `install.ps1` · macOS `install.sh` 공통)
   - 설치 또는 제거가 진행 중일 때 스레드 세이프한 실시간 진행 상태를 반환합니다.
   ```json
   {
     "status": "ok",
     "os": "windows",
     "version": "1.0.0",
     "progress": {
       "phase": "uninstalling",
       "appId": "bodock",
       "step": "removing-app",
       "percent": 65,
       "message": "Bodock 앱 폴더 제거 중...",
       "updatedAt": 1798441200
     }
   }
   ```
   - 제거 단계(`step`): `stopping` → `removing-shortcuts` → `removing-app` → `removing-data` → `done`
5. **`POST /uninstall`** → `200 OK` (`Host`/`Origin`/동의 가드는 `POST /install`과 동일)
   - 요청 예시 (`apps`는 문자열 배열 `["bodock"]` 또는 객체 배열 `[{"id":"bodock"}]` 모두 허용, `purgeData` 기본 `false`, `dryRun` 기본 `false`):
     ```json
     {
       "apps": ["bodock"],
       "purgeData": false,
       "dryRun": false
     }
     ```
   - `dryRun: true`인 경우 실제 파일 삭제나 프로세스 종료 없이 삭제 예정 항목만 반환하며 로컬 에이전트는 종료하지 않습니다.
   - `dryRun: false`로 정상 완료되면 로컬 에이전트가 자동 종료됩니다.
   - 독립 CLI 언인스톨러:
     - Windows: `irm https://install.753210.xyz/uninstall.ps1 | iex` (`-App`, `-PurgeData`, `-DryRun`, `-Yes`, `-Json`)
     - macOS/Linux: `curl -fsSL https://install.753210.xyz/uninstall.sh | bash` (`--app`, `--purge-data`, `--dry-run`, `--yes`, `--json`)

---

## 5. 보안 원칙 및 검증 규칙

1. **루프백 전용 바인딩**: `127.0.0.1:54321`에만 바인딩합니다(`0.0.0.0`, `+`, `*` 금지). `Host` 헤더도 `127.0.0.1:54321` 또는 `localhost:54321`만 허용합니다.
2. **Origin 화이트리스트**: 정규식 `\Ahttps://([a-z0-9-]+\.)*install\.753210\.xyz\z`와 일치하는 Origin만 허용합니다. Private Network Access(PNA) 환경에서 `Access-Control-Allow-Origin: *`는 브라우저 정책 및 CSRF 방어상 금지됩니다. 로컬 개발용 `localhost` Origin은 기본 비활성화이며 명시적 플래그(`-AllowLocalhostOrigins` / `INSTALL_SH_ALLOW_LOCALHOST_ORIGINS=1`)로만 켤 수 있습니다.
3. **다운로드 URL 화이트리스트**: `https://` 기본 443 포트만 허용하며, `github.com`은 `/hiJiwho/(Bodock-releases|Bodock|Codock)/` 경로 접두사만, 그 외에는 `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `install.753210.xyz`만 허용합니다. 모든 HTTP 리다이렉트 홉(최대 5회)에서 동일 검증을 재수행합니다.
4. **앱 ID 화이트리스트**: `bodock`, `codock` 외 모든 값(`bodock-tools`, 경로 탐색 문자열 등)을 거부합니다.
5. **압축 해제 및 무권한 설치**: PowerShell, C#, Python 모두 Zip-Slip(`..`, 절대 경로, 드라이브 문자, 외부 탈출 심볼릭 링크)을 차단합니다. 관리자 권한(`asInvoker`, `sudo` 미사용), 레지스트리, 시스템 서비스, 영구 백그라운드 데몬을 건드리지 않으며 임시 디렉터리는 `finally`에서 즉시 삭제합니다.
6. **WebView2 Origin 검증**: `Install.exe`는 `NavigationStarting`과 `WebMessageReceived` 모두에서 `CoreWebView2.Source`가 허용 Origin인지 검증하고 `AreHostObjectsAllowed = false`를 유지합니다.

---

## 6. `apps.json` 재활용 방법

`hosting/install/apps.json`을 교체하거나 항목을 수정하면 HTML/JS 수정 없이 인스톨러 UI와 다운로드 대상을 재구성할 수 있습니다. Codock Studio 새 릴리스 배포 시 `apps.json`의 `codock.platforms.windows.downloadUrl` 및 `macos.downloadUrl`의 버전 태그만 갱신하면 됩니다.

---

## 7. 수동 호스팅 배포 가이드 (`install.753210.xyz`)

> 주의: `bodock.753210.xyz`는 기존 `firebase.bl2.json` 원칙을 그대로 유지하며 이 작업에서 수정하지 않습니다.

### Firebase Hosting 배포 절차
레포의 `.firebaserc`(`targets.bodock.hosting.install = ["bodock-install"]`)와 `firebase.json`(`target: "install"`, `public: "hosting/install"`, `cleanUrls: false`, catch-all rewrite 없음)에 `install` 타깃이 미리 연결되어 있습니다.
> 참고: Firebase Hosting은 정적 디렉터리의 `_headers` 파일을 무시하므로, `hosting/install/_headers`의 모든 경로·보안·캐시·CORS 규칙은 `firebase.json`의 `install` 타깃 `headers`가 담당합니다.

1. (최초 1회) Firebase 콘솔(`bodock` 프로젝트, `bodock-install` 사이트)에서 커스텀 도메인 `install.753210.xyz` 및 필요한 서브도메인(`windows.bodock.install.753210.xyz`, `macos.codock.install.753210.xyz`, `android.bodock.install.753210.xyz`, `bodock.install.753210.xyz`, `codock.install.753210.xyz`) 연결 상태를 확인합니다.
2. 배포 실행: `firebase deploy --project bodock --only hosting:install`.

### CI 자동 빌드 (`Install.exe`)
- `.github/workflows/build.yml`의 `build-windows` 잡이 `tools/windows_installer/BodockInstaller.csproj`를 `.NET 8` `win-x64` 자체 포함(`--self-contained true`) 단일 실행 파일(`PublishSingleFile=true`, `PublishTrimmed=false`)로 퍼블리시해 별도 .NET 데스크톱 런타임 없이 실행 가능한 `release-assets/Install.exe`로 업로드하고, `publish-latest-release` 잡이 `hiJiwho/Bodock-releases` 최신 릴리스에 자동 게시합니다.

---

## 8. 레거시 인스톨러 정리 상태

기존 `tools/installer/`(`BoDock-Online-Installer.exe`)와 `tools/installer_macos/`(`BoDock-Online-Installer-macOS.zip`)는 기존 릴리스 링크 호환을 위해 즉시 삭제하지 않고 **레거시(Deprecated — Track W 통합 인스톨러로 대체)** 로 유지합니다. 신규 안내는 모두 `https://install.753210.xyz`와 `Install.exe` / `install.ps1` / `install.sh`를 사용합니다.

## 9. CI → 라이브 Firebase Hosting 배포 갭 안내 (`deploy-web.yml`)

- `.github/workflows/deploy-web.yml`은 매 푸시마다 웹 번들(`bodock_class`, `bodock_teacher_web`, `hosting/*`, `Codock/dist`)을 빌드하고 `bodock-codock-web-builds` 아티팩트로 업로드합니다.
- 단, GitHub Repository Secret **`FIREBASE_SERVICE_ACCOUNT_BODOCK`** 이 미등록된 상태에서는 라이브 `firebase deploy` 단계가 `::warning::` 및 `$GITHUB_STEP_SUMMARY` 안내와 함께 안전하게 건너뛰어집니다(아티팩트만 생성되고 라이브 사이트는 자동 갱신되지 않음).
- `hosting/install`은 `.firebaserc`와 `firebase.json`의 `install` 타깃(`bodock-install`)으로 연결되어 있으며 Firebase Hosting 헤더도 `firebase.json` `install` 타깃이 직접 담당합니다(`_headers`는 Firebase에서 적용되지 않음). 단, CI(`.github/workflows/deploy-web.yml`)는 여전히 `bdmsys`, `bdmmod`, `bodock-by-jiwho`만 배포하므로 `hosting/install` 변경 사항은 CI로 자동 반영되지 않으며 `firebase deploy --project bodock --only hosting:install`로 수동 배포해야 합니다.
- Cloudflare Workers 삭제 이후(`store.753210.xyz`, `timetable.753210.xyz`, `comcigan.753210.xyz`, `board.753210.xyz`, `*.mod.bodock.753210.xyz` NXDOMAIN), 백엔드 API는 Firebase Functions(`/api/bdm-cloud`, `/api/comcigan`, `/api/auth`)로 통합되었으며, Functions 미배포(404) 시 클라이언트는 오프라인 캐시 및 한국어 안내 메시지로 안전하게 폴백합니다.

---

## 10. Codock CLI 전역 명령 연동 (installer hook)

`codock` 앱을 설치할 때 Codock CLI(`Codock` 저장소 `cli/codock-cli.mjs`, `package.json` `bin.codock`)를 전역 명령으로 쓸 수 있도록 래퍼와 `PATH`를 등록합니다. `bodock` 설치에는 아무 영향이 없습니다.

### 동작 요약
| OS | 인스톨러 | 등록 대상 | 해제 |
|---|---|---|---|
| Windows | `install.ps1` (`Install-SingleApp`, app `codock`) | Node.js 22+ 감지 후 `%USERPROFILE%\.codock\bin\codock.cmd` · `codock.ps1` 생성, HKCU 사용자 `Path`에 `%USERPROFILE%\.codock\bin`을 중복 없이 추가 | `uninstall.ps1` 및 `install.ps1`의 `Uninstall-SingleApp`이 **설치기가 생성한 표식(`codock-cli-wrapper (managed by Bodock installer)`)이 있는 래퍼만** 삭제, HKCU `Path`에서 `~/.codock/bin`으로 확장되는 항목만 제거, 비어 있으면 `.codock\bin` 폴더만 제거(`~/.codock` 자체는 보존) |
| macOS/Linux | `install.sh` (`run_install_pipeline`, app `codock`) | Node.js 22+ 감지 후 `~/.local/bin/codock` (`#!/usr/bin/env bash`, `0755`) 생성 + 기존 셸 rc(`.zshrc`, `.zprofile`, `.bashrc`, `.bash_profile`, `.profile`, 없으면 기본 rc 하나 생성)에 `PATH` 가드 블록 추가 | `uninstall.sh` 및 `install.sh`의 `/uninstall` 파이프라인이 표식이 있는 `~/.local/bin/codock`과 `# >>> codock CLI ... >>>` 블록만 제거(관리 블록 밖 내용·사용자 파일은 보존) |

- Node.js 22+가 없거나 버전이 낮으면 hook은 **건너뛰고 설치 자체는 계속 성공**합니다. 설치 응답 `results[].codockCli`에 `status: "skipped"`, `reason: "node_missing" | "node_below_22"`가 기록되고, 성공 시 `status: "registered"`, `wrapperPath`, `binDir`, `rcFiles`, `nodeVersion`이 반환됩니다.
- 래퍼는 실행 시 다음 순서로 `cli/codock-cli.mjs`를 찾아 `node`로 실행합니다: ① 환경변수 `CODOCK_CLI_JS` ② 현재 디렉터리에서 위로 최대 8단계 올라가며 `cli/codock-cli.mjs`(bash) / `%CD%\cli\codock-cli.mjs`(cmd) ③ 설치된 Codock Studio 리소스(`resources/app.asar.unpacked/cli/codock-cli.mjs`, `resources/cli/codock-cli.mjs` 또는 macOS `Contents/Resources/...`) ④ `~/.codock/cli/codock-cli.mjs`. 찾지 못하면 안내 메시지와 함께 종료 코드 1을 반환합니다.
- 셸 rc 블록은 `case ":$PATH:"` 가드로 중복 추가를 막고 재실행 시 같은 블록을 갱신하므로 멱등합니다.

### 격리 테스트용 환경변수
- `UNINSTALL_SH_HOME`(또는 `HOME`), `UNINSTALL_SH_ROOT`, `UNINSTALL_SH_SKIP_PROCS=1` — `install.sh`/`uninstall.sh` hook 경로와 동일합니다.
- PowerShell: `-RootOverride <dir>` 또는 `UNINSTALL_PS1_ROOT` 지정 시 실제 HKCU `Path`는 건드리지 않고 `cli-path`를 `skipped(isolated_root)`로 보고합니다.

### 현재 한계
- Node 없는 PC용 단독 바이너리(pkg/SEA 번들)는 포함하지 않습니다(별도 과제). 대상 PC에 Node.js 22+가 필요합니다.
- Codock Studio 릴리스가 `cli/codock-cli.mjs`를 `app.asar` 밖(`app.asar.unpacked/cli/`)에 동봉하거나 `CODOCK_CLI_JS`를 지정해야 래퍼가 바로 동작합니다. `app.asar` 내부 경로는 일반 `node`가 읽지 못합니다.
- Windows 실제 레지스트리/래퍼 실행은 Windows 환경에서 검증해야 합니다(PowerShell AST 정적 계약과 bash/Python 기능 테스트는 `hosting/install/tests/test_codock_cli_hook.py`에서 확인).
