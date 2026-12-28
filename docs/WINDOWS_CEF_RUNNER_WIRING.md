# Windows 내장 CEF WebView Runner 배선 보고서 (`feat/bodock-cef-runner-wiring`)

본 문서는 `feat/bodock-cef-webview`(`c850071511e8`)에 포함된 Windows CEF 프로토타입 플러그인을 실제 Bo-dock Windows 앱 Runner(`apps/bodock_class`, `apps/bodock_standalone`), Dart 브리지(`BodockNativeWebView`), CI/패키징 파이프라인에 연결한 후속 패치의 변경 사항과 검증 결과를 정리합니다.

## 1. 파일별 변경 요약

| 파일 | 변경 내용 |
|---|---|
| `apps/bodock_class/windows/CMakeLists.txt` | `BODOCK_ENABLE_CEF` 옵션(환경변수 `BODOCK_ENABLE_CEF=1` 기본값 연동) 추가, `windows_cef` 서브디렉터리 등록, `launcher3_app`에 `bodock_cef_webview` 정적 링크 및 `BODOCK_ENABLE_CEF=1` 매크로 정의, `bodock_cef_helper` 의존성 및 `BODOCK_CEF_BINARY_DIR`/`RESOURCE_DIR`/`BINARY_FILES`/`RESOURCE_FILES` 기반 `install(FILES/DIRECTORY/TARGETS ...)` 규칙 추가(디렉터리 `locales/`, `resources/` 안전 분기 포함). |
| `apps/bodock_standalone/windows/CMakeLists.txt` | `bodock_standalone` 타깃에 `bodock_class`와 동일한 `BODOCK_ENABLE_CEF` 배선 및 `install()` 규칙 적용. |
| `scripts/fetch_cef_windows.ps1` *(신규)* | 고정 버전(`131.3.5+g573cec5+chromium-131.0.6778.205`, `-CefVersion`/`$env:BODOCK_CEF_VERSION` 오버라이드 가능) CEF Minimal Windows x64 배포본을 공식 `cef-builds.spotifycdn.com` URL에서 TLS 1.2로 내려받아 SHA-1 사이드카 검증 후 압축 해제하는 멱등(idempotent) PowerShell 스크립트. 이미 필수 파일과 버전 마커가 존재하면 스킵, 실패 시 비0 종료. |
| `windows_cef/CMakeLists.txt` | 기존 `USE_SANDBOX OFF` 강제를 `option(BODOCK_CEF_USE_SANDBOX ... OFF)`로 전환. `ON`일 때 `/MT` + `USE_SANDBOX=ON` + `Release/cef_sandbox.lib` 검증 및 `bodock_cef_webview`/`bodock_cef_helper` 링크·매크로(`CEF_USE_SANDBOX=1`, `BODOCK_CEF_USE_SANDBOX=1`) 분기 추가. |
| `windows_cef/bodock_cef_webview_plugin.h` | `BodockCefWebviewPluginRegister` 멱등성 문서화 및 표준 registrar 시그니처 호환 래퍼 `BodockCefWebViewPluginRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef)` 선언 추가. |
| `windows_cef/bodock_cef_webview_plugin.cpp` | `EnsureCefInitialized()`에서 `bodock_cef_helper.exe`, `libcef.dll`, `chrome_elf.dll`, `icudtl.dat`, `locales` 누락을 사전 점검해 구체적 오류 문자열을 반환하도록 강화. `BODOCK_CEF_USE_SANDBOX` 시 `CefScopedSandboxInfo` 적용(`settings.no_sandbox = false`). 동일 엔진 중복 등록 방지 및 `BodockCefWebViewPluginRegisterWithRegistrar` 래퍼 구현. |
| `windows_cef/bodock_cef_helper_main.cpp` | `BODOCK_CEF_USE_SANDBOX` 활성화 시 `CefScopedSandboxInfo`를 `CefExecuteProcess`에 전달하도록 분기 추가. |
| `apps/bodock_class/windows/runner/flutter_window.cpp` | `RegisterPlugins(...)` 직후 `#ifdef BODOCK_ENABLE_CEF`로 `BodockCefWebviewPluginRegister(flutter_controller_->engine(), GetHandle())` 호출. `WM_CLOSE`/`WM_QUERYENDSESSION` 및 `OnDestroy()`에서 `BodockCefWasInitialized()`를 확인해 `BodockCefShutdown()`을 멱등 호출하고, WebView2 미사용(`!g_native_webview_created`) CEF 전용 세션은 `TerminateProcess` 대신 정상 종료 경로를 타도록 기존 `is_sub_window_`/`g_native_webview_created` 가드와 충돌 없이 분기. |
| `apps/bodock_standalone/windows/runner/flutter_window.cpp` | `bodock_class`와 동일한 CEF 플러그인 등록 및 안전한 종료 분기 적용. |
| `packages/bodock_kernel/lib/src/evc/bodock_cef_webview_windows.dart` | `BodockCefWindowsController.dispose()` 추가(네이티브 `dispose` 채널 호출 + 스트림 정리, 중복 호출·미등록 채널 안전). |
| `packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart` | `kBodockEnableCef`(`bool.fromEnvironment('BODOCK_ENABLE_CEF', defaultValue: false)`), `BodockWindowsWebViewBackend`, `resolveWindowsWebViewBackendOrder()`, `detectMissingBodockCefFiles()`, `formatBodockWindowsWebViewError()` 추가. Windows 초기화 경로에 CEF 우선 시도 → `MissingPluginException`/`PlatformException`/기타 실패 시 진단 로그 후 `webview_windows` 폴백 분기 구현. 누락 CEF 파일 및 WebView2 미설치에 대한 한국어 안내 메시지 정규화 및 오류 카드(`maxLines: 5`) 연동. |
| `.github/workflows/build.yml` | `workflow_dispatch` 입력 `enable_windows_cef` 및 `vars/env.BODOCK_CEF_CI == '1'` 옵트인 가드 추가(기본 `main` 빌드 무영향). 활성화 시 `actions/cache@v4` + `scripts/fetch_cef_windows.ps1` + `$env:BODOCK_ENABLE_CEF="1"` + `--dart-define=BODOCK_ENABLE_CEF=true`로 두 앱 빌드 후 Release ZIP 내 필수 CEF DLL/리소스 누락 검증 스텝 실행. `analyze` job에 `scripts/fetch_cef_windows.ps1` PowerShell AST 구문 검사 추가. |
| `docs/WINDOWS_CEF_BUILD.md` *(신규)* | Windows CEF 빌드 절차, `BODOCK_CEF_USE_SANDBOX=ON`(정적 CRT `/MT`, Release 전용, `cef_sandbox.lib`) 요구사항, 배포 DLL/리소스 목록, 문제 해결 한국어 가이드 작성. |
| `packages/bodock_kernel/test/bodock_cef_runner_wiring_test.dart` *(신규)* | 백엔드 선택 순서, 누락 파일/WebView2 미설치/복합 폴백 한국어 오류 정규화, `BodockCefWindowsController` `create`/`dispose` 채널 라이프사이클 단위 테스트 8건 작성. |

## 2. 빌드 및 패키징 순서 (Windows x64)

1. **CEF Minimal SDK 확보** (최초 1회, 이후 멱등 스킵):
   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/fetch_cef_windows.ps1
   ```
2. **환경변수 및 Flutter Release 빌드**:
   ```powershell
   $env:BODOCK_ENABLE_CEF = "1"
   (cd apps/bodock_class && flutter pub get && flutter build windows --release --no-tree-shake-icons --dart-define=BODOCK_ENABLE_CEF=true)
   (cd apps/bodock_standalone && flutter pub get && flutter build windows --release --no-tree-shake-icons --dart-define=BODOCK_ENABLE_CEF=true)
   ```
3. **출력 폴더 필수 파일 확인** (`apps/*/build/windows/x64/runner/Release/`):
   - `bodock_cef_helper.exe`, `libcef.dll`, `chrome_elf.dll`, `icudtl.dat`, `v8_context_snapshot.bin`, `resources.pak`, `chrome_100_percent.pak`, `locales/ko.pak`, `locales/en-US.pak`
4. **CI 옵트인 실행**:
   - GitHub Actions `Build & Release Bo-dock` 수동 실행(`workflow_dispatch`)에서 `enable_windows_cef: true` 선택, 또는 저장소 변수 `BODOCK_CEF_CI=1` 설정.

## 3. `BODOCK_CEF_USE_SANDBOX=ON` 요약

상세 내용은 `docs/WINDOWS_CEF_BUILD.md`를 참고합니다.
- 기본값 `OFF`: Flutter Windows 기본 `/MD` 동적 CRT와 호환되며 `settings.no_sandbox = true`로 동작합니다.
- `ON` 전환 시: Release 구성 전용이며, `Release/cef_sandbox.lib`와 `/MT` 정적 CRT 일치(`CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded` 또는 별도 `/MT` 호스트 분리)가 필수입니다.

## 4. 정적 검증 및 테스트 실행 결과

Linux x64 샌드박스 환경에서 Windows MSVC 빌드는 불가하므로 가능한 정적 분석·단위 테스트·회귀 스크립트를 모두 실행했습니다.

1. **`dart analyze` (수정/신규 Dart 파일 3개)**
   - 명령: `dart analyze packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart packages/bodock_kernel/lib/src/evc/bodock_cef_webview_windows.dart packages/bodock_kernel/test/bodock_cef_runner_wiring_test.dart`
   - 결과: **에러 0건, 경고 0건** (Flutter 3.47+ 전역 `package:flutter/material.dart` deprecation info 2건만 존재).
2. **`flutter test` (`packages/bodock_kernel`)**
   - 명령: `flutter test --no-pub test/bodock_cef_runner_wiring_test.dart test/bodock_native_webview_large_html_test.dart`
   - 결과: **`00:03 +14: All tests passed!`** (신규 CEF 배선/오류 매핑/라이프사이클 테스트 8건 + 기존 대용량 HTML 라우팅 테스트 6건 전부 통과).
3. **`python3 scripts/check_version_sync.py`**
   - `--self-test`: **`RESULT: PASS — 1 positive + 11 negative cases`**
   - 기본 실행: **`RESULT: PASS — version 0.9.8 (build 0), 8 checks`**
4. **YAML 구문 검증 (`.github/workflows/build.yml`)**
   - `yaml.safe_load` 통과 (`jobs = ['analyze', 'build-android', 'build-windows', 'build-standalone-web', 'build-linux', 'build-macos', 'publish-latest-release']`).
5. **`git diff --check`**
   - 공백/줄끝 오류 **0건** 통과.
6. **CEF 다운로드 URL 및 `.sha1` 사이드카 HTTP 200 실검증 (`curl -sSI`)**
   - `.tar.bz2`: `https://cef-builds.spotifycdn.com/cef_binary_131.3.5%2Bg573cec5%2Bchromium-131.0.6778.205_windows64_minimal.tar.bz2` → **`HTTP/2 200`** (`content-type: application/x-tar`, `190,706,822` bytes)
   - `.tar.bz2.sha1`: `https://cef-builds.spotifycdn.com/cef_binary_131.3.5%2Bg573cec5%2Bchromium-131.0.6778.205_windows64_minimal.tar.bz2.sha1` → **`HTTP/2 200`** (`40` bytes, SHA-1: `118b108912f934ea0d84a2c746c19a477ae5f3c8`)

## 5. 남은 리스크 및 Windows 10 LTSC 2021 실기 테스트 항목

- **실제 Windows MSVC x64 빌드 및 링크 검증**: `windows_cef/CMakeLists.txt` + `libcef_dll_wrapper` + `bodock_cef_helper.exe` + `launcher3_app.exe`/`bodock_standalone.exe` Release/Profile 빌드 및 `install()` 산출물 확인 (GitHub Actions `workflow_dispatch` `enable_windows_cef=true`로 1차 검증 권장).
- **Windows 10 LTSC 2021 실기(WebView2 Runtime 미설치 장비: Yb R64, Ip, Hv 3)**:
  1. Edge WebView2 Runtime이 완전히 없는 상태에서 `.web.BDM` 모듈 로드, 한국어 IME 입력, 터치/펜/마우스 포인터, 오디오/비디오 재생, 고DPI(125%/150%) 스케일링 확인.
  2. 멀티 프로세스(메인 런처 홈 위젯 + `--module=<id>` 서브윈도우 동시 실행)에서 `root_cache_path` PID 분리 및 `WM_CLOSE`/`OnDestroy()` 시 `bodock_cef_helper.exe` 잔류 프로세스(좀비) 여부 확인.
  3. 의도적으로 `libcef.dll` 또는 `bodock_cef_helper.exe`를 제거했을 때 `webview_windows` 자동 폴백 및 한국어 진단 카드 메시지 노출 확인.
- **ZIP 크기 및 Defender 오탐 점검**: CEF Minimal 번들 포함 시 Windows ZIP 크기가 약 80~110 MB 증가하므로 온라인 인스톨러 다운로드 시간 및 Windows Defender SmartScreen 서명(`signtool` 대상에 `bodock_cef_helper.exe` 추가 검토) 확인 필요.
- **Linux 샌드박스 환경 제약**: `pwsh`가 설치되어 있지 않아 `scripts/fetch_cef_windows.ps1`의 PowerShell AST 파싱은 GitHub Actions `analyze` job(또는 Windows 로컬 `pwsh`)에서 최종 확인 필요.
