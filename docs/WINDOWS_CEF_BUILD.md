# Windows 내장 CEF WebView 빌드 및 `BODOCK_CEF_USE_SANDBOX=ON` 가이드

이 문서는 Bo-dock Windows 앱(`apps/bodock_class`, `apps/bodock_standalone`)에 내장된 Chromium Embedded Framework(CEF) WebView를 빌드·패키징하고, 필요 시 CEF Windows Sandbox(`BODOCK_CEF_USE_SANDBOX=ON`)를 활성화하는 절차를 설명합니다.

## 1. 아키텍처 요약

- **네이티브 플러그인**: `windows_cef/bodock_cef_webview_plugin.h/.cpp` (`bodock_cef_webview` 정적 라이브러리)
- **서브프로세스 헬퍼**: `windows_cef/bodock_cef_helper_main.cpp` (`bodock_cef_helper.exe`)
  - Renderer/GPU/Network/Utility 프로세스를 별도 실행 파일로 분리해 Flutter Runner(`wWinMain`) 재진입 및 `flutter_windows.dll` 중복 로드를 방지합니다.
- **Dart 브리지**: `packages/bodock_kernel/lib/src/evc/bodock_cef_webview_windows.dart` 및 `bodock_native_webview.dart`
  - `--dart-define=BODOCK_ENABLE_CEF=true` 빌드 시 CEF를 우선 사용하고, 채널 미등록(`MissingPluginException`)이나 초기화 실패(`PlatformException`) 시 기존 `webview_windows`(Edge WebView2)로 자동 폴백합니다.

## 2. 기본 빌드 절차 (Sandbox OFF, `/MD` 동적 CRT — 권장 기본값)

Windows 10 LTSC 2021 등 Edge WebView2 Runtime이 없는 환경을 대상으로 한 기본 CEF 빌드입니다.

### 2-1. CEF Minimal Windows x64 SDK 다운로드

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/fetch_cef_windows.ps1
```

- 기본 저장 경로: `third_party/cef/windows_x64`
- 멱등(idempotent) 동작: 고정 버전(`131.3.5+g573cec5+chromium-131.0.6778.205`)과 필수 파일이 이미 존재하면 다운로드를 건너뜁니다.
- 다른 경로를 쓰려면 `-OutDir <경로>` 또는 환경변수 `CEF_ROOT`를 지정합니다.
- CMake 단계에서 자동 내려받기를 원하면 `-DBODOCK_CEF_AUTO_FETCH=ON`을 사용할 수 있습니다.

### 2-2. Bo-dock Launcher / Standalone Release 빌드

```powershell
$env:BODOCK_ENABLE_CEF = "1"

# 1) Bo-dock Launcher (launcher3_app.exe)
Push-Location apps/bodock_class
flutter pub get
flutter build windows --release --no-tree-shake-icons --dart-define=BODOCK_ENABLE_CEF=true
Pop-Location

# 2) Bo-dock Standalone (bodock_standalone.exe)
Push-Location apps/bodock_standalone
flutter pub get
flutter build windows --release --no-tree-shake-icons --dart-define=BODOCK_ENABLE_CEF=true
Pop-Location
```

CMake `install()` 규칙이 `apps/*/build/windows/x64/runner/Release/` 출력 폴더에 `bodock_cef_helper.exe`, CEF DLL, V8 스냅샷, `icudtl.dat`, `*.pak`, `locales/*.pak`를 자동으로 복사합니다.

## 3. `BODOCK_CEF_USE_SANDBOX=ON` 가이드 (정적 CRT `/MT` · Release 전용)

기본값(`BODOCK_CEF_USE_SANDBOX=OFF`)은 Flutter Windows 엔진 및 기존 플러그인과 동일한 동적 CRT(`/MD`)를 유지하기 위해 `USE_SANDBOX=OFF`로 빌드됩니다. 보안 강화를 위해 Chromium Windows Sandbox를 켜야 하는 경우 아래 요구사항을 모두 충족해야 합니다.

### 3-1. 필수 요구사항

1. **Release 구성 전용**: CEF 공식 `cef_sandbox.lib`는 Release 최적화/런타임 기준으로 빌드되어 제공되므로 `Debug` 구성에서는 링크 오류가 발생합니다.
2. **정적 CRT(`/MT`) 일치**: `windows_cef/CMakeLists.txt`에서 `BODOCK_CEF_USE_SANDBOX=ON`을 켜면 다음이 자동 설정됩니다.
   - `CEF_RUNTIME_LIBRARY_FLAG=/MT`
   - `USE_SANDBOX=ON`
   - `CEF_USE_SANDBOX=1`, `BODOCK_CEF_USE_SANDBOX=1` 매크로 정의
   - `bodock_cef_webview` 및 `bodock_cef_helper`에 `Release/cef_sandbox.lib` 및 `${CEF_SANDBOX_STANDARD_LIBS}` 링크
   - `bodock_cef_webview_plugin.cpp` / `bodock_cef_helper_main.cpp`에서 `CefScopedSandboxInfo`를 생성해 `CefInitialize` / `CefExecuteProcess`에 전달하고 `settings.no_sandbox = false`로 전환
3. **Runner 및 libcef_dll_wrapper CRT 정합성**:
   - `cef_sandbox.lib`는 `/MT` 정적 CRT로 컴파일되므로, 링크 대상인 `launcher3_app` / `bodock_standalone` 및 정적 링크되는 C++ 타깃도 동일한 `/MT` CRT를 사용해야 `LNK2038: mismatch detected for 'RuntimeLibrary'`를 피할 수 있습니다.
   - Flutter Windows 기본 템플릿(`APPLY_STANDARD_SETTINGS` 및 `flutter_wrapper_app`)은 `/MD`를 사용하므로, `BODOCK_CEF_USE_SANDBOX=ON`을 실제 프로덕션에서 쓰려면 `CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded"`로 러너·래퍼를 통일하거나, CEF 브라우저 프로세스를 별도 `/MT` 호스트 실행 파일로 분리하는 구성이 필요합니다.
4. **CEF 배포본에 `Release/cef_sandbox.lib` 포함 여부 확인**:
   - 일부 경량 배포본에 `cef_sandbox.lib`가 빠져 있는 경우, Standard 배포본(`windows64`)에서 `Release/cef_sandbox.lib`를 확보하거나 `CEF_ROOT`를 Standard 배포본으로 지정해야 합니다. 누락 시 CMake가 `FATAL_ERROR`로 중단됩니다.

### 3-2. 활성화 예시 (CMake 직접 구성 시)

```powershell
cmake -S apps/bodock_class/windows -B apps/bodock_class/build/windows/x64 `
  -DBODOCK_ENABLE_CEF=ON `
  -DBODOCK_CEF_USE_SANDBOX=ON `
  -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded
cmake --build apps/bodock_class/build/windows/x64 --config Release --target INSTALL
```

## 4. 배포 필수 파일 목록 (Release 출력 폴더 기준)

`launcher3_app.exe` 또는 `bodock_standalone.exe`와 **같은 폴더**에 아래 파일들이 모두 존재해야 합니다.

| 구분 | 파일 / 디렉터리 | 역할 |
|---|---|---|
| CEF 서브프로세스 | `bodock_cef_helper.exe` | Renderer / GPU / Network / Utility 서브프로세스 |
| 핵심 DLL | `libcef.dll` | Chromium Embedded Framework 본체 |
| 핵심 DLL | `chrome_elf.dll` | Chromium 초기 로드 / 크래시 핸들러 |
| 그래픽 / GPU | `libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vk_swiftshader.dll`, `vk_swiftshader_icd.json`, `vulkan-1.dll`, `dxil.dll`, `dxcompiler.dll` | ANGLE / SwiftShader / Vulkan 소프트웨어·하드웨어 렌더링 |
| V8 / ICU 데이터 | `icudtl.dat`, `v8_context_snapshot.bin` (또는 `snapshot_blob.bin`) | 국제화(ICU) 테이블 및 V8 엔진 스냅샷 |
| 리소스 패키지 | `resources.pak`, `chrome_100_percent.pak`, `chrome_200_percent.pak` (구버전은 `cef.pak` 포함) | Chromium 내장 리소스 및 DPI 에셋 |
| 로케일 | `locales/ko.pak`, `locales/en-US.pak` 등 `locales/*.pak` | 한국어·영어 UI 및 오류 페이지 문자열 |

## 5. 문제 해결 (Troubleshooting)

1. **`CEF Minimal Windows x64 distribution not found` (CMake 구성 실패)**
   - `scripts/fetch_cef_windows.ps1`를 먼저 실행하거나 `-DCEF_ROOT=<경로>` / `-DBODOCK_CEF_AUTO_FETCH=ON`을 전달하세요.
2. **실행 시 `내장 CEF 브라우저 필수 파일이 누락되었습니다`**
   - Release ZIP을 일부 파일만 꺼내 실행했거나 백신(Defender 등)이 `bodock_cef_helper.exe` 또는 `libcef.dll`을 격리한 경우입니다. ZIP 전체를 새 폴더에 압축 해제하고 파일 목록을 확인하세요.
3. **`MissingPluginException` 후 WebView2로 폴백됨**
   - Dart는 `--dart-define=BODOCK_ENABLE_CEF=true`로 빌드되었으나 CMake 단계에서 `BODOCK_ENABLE_CEF=1`이 설정되지 않아 네이티브 플러그인이 링크되지 않은 상태입니다. `$env:BODOCK_ENABLE_CEF="1"` 설정 후 클린 빌드(`flutter clean` 후 재빌드)하세요.
4. **상세 네이티브 로그 수집**
   - 실행 전 `$env:BODOCK_CEF_DEBUG="1"`을 설정하면 실행 폴더에 `bodock_cef.log`가 생성됩니다.
5. **LNK2038 (`RuntimeLibrary` 불일치) 오류**
   - `BODOCK_CEF_USE_SANDBOX=ON` 사용 시 `/MT`와 `/MD`가 섞인 것입니다. 일반 배포는 `BODOCK_CEF_USE_SANDBOX=OFF`를 유지하세요.
