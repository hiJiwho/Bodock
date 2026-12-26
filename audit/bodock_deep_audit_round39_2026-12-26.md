# Bodock Round 39 심층 교차 감사 보고서 (2026-12-26)

- **기준 커밋**: `main@442b3d71d4722897d76b17c4ee255576ca6131c0` (R38 PR #341, 2026-12-26 08:42:01 KST 머지)
- **작업 브랜치**: `fix/round39-final-review-readiness`
- **목적**: 오전 09:00 / 10:00 / 11:00 KST 사용자 전체 리뷰 대응 최종 안정화(R38 신규 변경 4개 축 교차 감사, 엣지 케이스 수정·회귀 테스트 보강, `Bo-dock` UI 잔여 0건 마감, 리뷰 가이드 최신화)

---

## 1. BDK-R39 발견 및 조치 요약 표

| ID | 심각도 | 영역 / 파일 | 원인 | 수정 내용 | 회귀 테스트 | 검증 증거 |
| --- | --- | --- | --- | --- | --- | --- |
| **BDK-R39-01a** | **P1 (High)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`loadLocalStateForSubWindow`) | 서브윈도우 읽기 전용 로더가 주간 만료 시간표 캐시 발견 시 `await prefs.remove(_cacheTodayTimetablePrefKey)`를 실행하고, `_ensureTbpLinksLoaded(prefs)`가 파일 백업 마이그레이션 쓰기(`saveAll`)를 수행해 읽기 전용 불변식을 위반 | 서브윈도우 로더에서 `prefs.remove` 제거(메모리 `_cachedTodayTimetable = null`만 갱신) 및 `_ensureTbpLinksLoaded(prefs, allowMigrationWrite: false)`로 읽기 전용 가드 적용 | `bodock_r39_deep_audit_test.dart`: `loadLocalStateForSubWindow never removes stale timetable cache from global prefs` | PASS |
| **BDK-R39-01b** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`_persistInstalled`, `isNewerVersion`) | (1) `_persistInstalled()`가 `_disposed`를 확인하지 않아 dispose 이후 늦게 실행된 턴이 prefs를 덮어쓸 수 있고, `safeGetInstance() == null` / `setString == false` 시 dirty 상태 추적이 없었음.<br>(2) `isNewerVersion()` 프리릴리스 비교가 문자열 사전순(`'rc.10' < 'rc.2'`, 대소문자 구분)이라 다자리 숫자 프리릴리스(`1.0.0-rc.10` vs `1.0.0-rc.2`)가 역전됨 | (1) `_persistInstalled()` 진입·비동기 재개 시 `_disposed` 가드 추가 + `_installedPersistDirty` / `hasPendingInstalledPersist` 추적.<br>(2) SemVer 2.0.0 §11.4 준수 `_comparePreRelease()` 헬퍼 도입(`.` 분리, 숫자 세그먼트 정수 비교, 비숫자 대소문자 무시 비교) | `bodock_r39_deep_audit_test.dart`: `isNewerVersion handles prerelease numeric ordering...`, `disposed manager does not overwrite prefs on late persist calls` | PASS |
| **BDK-R39-02a** | **P1 (High)** | `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` (`_save`, `_performSaveSnapshot`, `_resetForRoomChange`) | (1) `while (_pendingSave && mounted)` 및 `if (!mounted)` 조기 반환으로 인해 저장 중 두 번째 변경을 큐에 넣고 화면을 이탈(unmount)하면 마지막 대기 쓰기가 유실됨.<br>(2) 단일 전역 `_saveInFlight`로 방 전환 시 방 A의 지연 요청이 방 B 저장을 Head-of-Line 차단하고 방 A 대기 스냅샷을 폐기 | 방별 직렬화 큐(`_activeRoomSaves`, `_pendingRoomSnapshots`)로 리팩터링해 동기 스냅샷 후 unmount/방 전환 시에도 로컬·RTDB flush 완료(UI `setState`/`SnackBar`만 `mounted && gen == _loadGeneration && roomKey == _activeRoomKey`로 가드) | `cloud_notes_r39_audit_test.dart`: `pending save queued before unmount is still flushed...`, `room switch does not block room B behind hanging room A save` | PASS |
| **BDK-R39-02b** | **P1 (High)** | `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` (`_retrySync`) | `_retrySync()`가 `_loadGeneration`을 캡처한 뒤 `await _load()`를 호출하는데, `_load()`가 무조건 `++_loadGeneration`을 수행해 `finally`의 `gen == _loadGeneration`이 **항상 `false`**가 되어 `_retrying`이 영구 `true`로 고착(재시도 버튼 영구 비활성화) | 전용 `_retryEpoch` 카운터 도입(`_retrySync`와 `_resetForRoomChange`에서만 증가)하여 로드 재시도 실패 후에도 `cloud_notes_retry_button` 정상 복구 | `cloud_notes_r39_audit_test.dart`: `retry button re-enables after failed load retry instead of staying permanently stuck` | PASS |
| **BDK-R39-02c** | **P1 (High)** | `hosting/bdm/index.html`, `hosting/bdm/_headers`, `cloud_notes_panel.dart` | (1) `hosting/bdm/index.html`이 `cloud_notes`에 문자열 배열을 직접 PUT해 R38 `database.rules.json`(`hasChildren(['items'])`, `$other: false`)에서 100% 거부되었고 `roomKey` 64자 제한도 누락.<br>(2) `CloudNotesPanel` 입력창에 `maxLength` 제한이 없어 200자/8000자 초과 시 RTDB `.validate` 403이 로그인 오류로 오분류, 노트 ID도 시계 역행 시 충돌 가능 | (1) `hosting/bdm/index.html`을 `{ items: [{id, title, body, updatedAt}], tombstones?, updatedAt }` (빈 경우 `null`) + `roomKey.slice(0, 64)`로 정렬하고 `hosting/bdm/_headers` CSP SHA-256 동기화.<br>(2) `CloudNotesPanel`에 `maxTitleLength=200`, `maxBodyLength=8000`, `TextField.maxLength`, 단조 증가 ID(`${monoMs}_${++_noteIdCounter}`) 적용 | `cloud_notes_r39_audit_test.dart` (길이 제한), `test_round39_deep_audit.mjs` (bdm envelope & CSP), `functions/test/round39_deep_audit.test.mjs` | PASS |
| **BDK-R39-03a** | **P1 (High)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`installThirdPartyFromUrl`, `installThirdPartyFromBytes`, `installThirdPartyFromLocalFile`, `_extractAndInstallThirdPartyArchive`, `_installModuleUnlocked`) | (1) `content-type: text/html` 헤더가 없거나 `.json` 엔드포인트에서 로그인 HTML 200이 내려오면 HTML 가드를 통과해 `invalidZip`/`unknown`으로 오분류.<br>(2) `installThirdPartyFromBytes` / `installThirdPartyFromLocalFile`에 64MB 최대 압축 크기 사전 가드 누락 | 공통 `_looksLikeHtmlBytes()`(UTF-8 BOM·선행 공백 제거 후 `<!doctype html`/`<html` 판별)을 URL(`.bdm`/`.json`)·카탈로그·로컬 bytes/file 전 경로에 적용하고 `maxThirdPartyArchiveBytes = 64 MiB` 사전 가드(`file.length()` 선확인) 추가 | `bodock_r39_deep_audit_test.dart`: `installThirdPartyFromBytes rejects BOM HTML bytes...`, `installThirdPartyFromUrl rejects HTTP 200 HTML without content-type header...` | PASS |
| **BDK-R39-03b** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` (`diagnoseBdmInstallError`, `_ThirdPartyInstallDialogState`) | (1) `diagnoseBdmInstallError()`가 `HandshakeException`/`TlsException`, 대소문자 `Text/HTML`·`sha256`·`bdec`, `preflightBdmZipCentralDirectory()` 세부 오류(symlink, compression ratio, nested archive 등)를 놓치고, HTML 메시지에 `ZIP`/`.web.BDM` 포함 시 `plainJson`이 `networkOrHttp`를 가림.<br>(2) 서드파티 다이얼로그 탭 전환·샘플 입력·빈 입력 검증 시 `_dialogDiagnostic`을 초기화하지 않아 이전 오류 카드가 새 `_dialogError`를 가림 | (1) `isNetworkOrHttp` 최우선 판정(`HandshakeException`, `TlsException`, 대소문자 무관 `text/html`/`<!doctype html`/`<html`), 대소문자 무관 `sha-256`/`bdec`, ZIP preflight 전 오류 및 64MB 크기 제한 분류 추가.<br>(2) 탭 전환·`_fillSample`·빈 입력·파일 선택 오류 시 `_dialogDiagnostic = null` 초기화 | `bodock_r39_deep_audit_test.dart`: `diagnoseBdmInstallError covers HandshakeException...`, `switching tabs clears stale bodock_thirdparty_error_card...` | PASS |
| **BDK-R39-04** | **P2 (Medium)** | 데스크톱 인스톨러(`tools/installer/BoDockInstaller.cs`, `tools/installer_macos/BoDockMacInstaller.swift`, `Info.plist`, `tools/windows_installer/*`), `tools/bodock_cli/bin/bodock.js`, `functions/src/comcigan.js`, `.github/workflows/build.yml` | R38 이후 Flutter 앱·호스팅 HTML의 UI `Bo-dock`은 0건이었으나, Windows/macOS 인스톨러 UI 제목·대화상자·메타데이터, CLI 출력, `comcigan.js` `service` 필드, GitHub Release 제목/노트에 사용자 노출 `Bo-dock` 34건 잔존 | 사용자 노출 문자열 전량을 `Bodock`으로 통일하되 기능 식별자(`Bo-dock.exe`, `InstallSubDir="Bo-dock"`, `Bo-dock-Installer`, `Bo-dock.app`, `LegacyShortcutName`, `URL:Bo-dock Protocol`, `InternalName`/`OriginalFilename`, `defaultProductDir='Bo-dock'` 등)는 100% 보존 | `test_round39_deep_audit.mjs`, `functions/test/round39_deep_audit.test.mjs`, `test_local_bridge_and_static.py` | PASS |

---

## 2. 금지 파일 0건 수정 검증 표

| 금지 파일 / 경로 | 수정 여부 (`git diff --name-only`) | 비고 |
| --- | --- | --- |
| `firebase.json` | **0건 (미수정)** | 보존 확인 |
| `.firebaserc` | **0건 (미수정)** | 보존 확인 |
| `firebase.bodock-os.json` | **0건 (미수정)** | 보존 확인 |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** | 보존 확인 (`boteach` 이슈는 리뷰 가이드 §8 유지) |
| `apps/bodock_tools/` | **0건 (미수정)** | 저장소 내 미존재 |
| Codock 저장소 | **0건 (미접근)** | 미접촉 확인 |
| 라이브 배포 | **0건 (미실행)** | 배포 금지 준수 |

---

## 3. CSP SHA-256 동기화 및 SDK 미러 동등성 결과

- **수정된 호스팅 HTML**: `hosting/bdm/index.html` (`cloud_notes` RTDB 표준 스키마 및 64자 `roomKey` 반영)
- **동기화된 `_headers`**: `hosting/bdm/_headers`
  - Inline `<script>` #1: `'sha256-CbqQwbBM4k5tXoUptIjWJhVGnagvgQa13ULzTNYs8q4='`
  - Inline `<script>` #2 (갱신): `'sha256-p2T/3U3TcrakOrrODGIETn0wbCEiNS4naOLQw0wf8ig='`
  - Inline `<style>` #1: `'sha256-lSBRlqrK35zixY1Qto9x7CuSRKh5TtV83B0Z3fA+EPI='`
- **전체 정적 호스팅 8개 `_headers` 검증**: `test_round30_csp_and_regressions.mjs` ~ `test_round39_deep_audit.mjs` 전량 PASS (불일치 0건).
- **SDK 미러 동등성 (`sdk/bodock-sdk/*` ↔ `hosting/bodock/sdk/*`)**: 13개 소스 파일 바이트 단위 100% 일치 확인 (`test_round39_deep_audit.mjs`, `test_round29_sdk_and_hosting.mjs`, `test_round38_deep_audit.mjs` PASS).

---

## 4. `Bo-dock` 잔여 전수 스캔 분류 요약 표

| 파일 / 영역 | 대표 문자열 | 판정 | 조치 |
| --- | --- | --- | --- |
| `hosting/**/*.html`, `apps/bodock_class/lib/**`, `packages/bodock_kernel/lib/**`, `apps/bodock_class/web/index.html`, `Runner.rc` (`FileDescription`/`ProductName`) | *(사용자 노출 0건 — R38 완료)* | UI 노출 0건 | 유지 |
| `tools/installer/BoDockInstaller.cs` (L19-23, 77-78, 147, 284, 317, 717, 998, 1000, 1231) | `"Bo-dock 온라인 설치 마법사"`, `"Bo-dock 제거 마법사"`, `AssemblyTitle`, `DisplayName`, `Publisher`, `MessageBox` | UI 노출 | **`Bodock`으로 수정** |
| `tools/installer_macos/BoDockMacInstaller.swift` (L155, 247), `Info.plist` (L8, 16) | `window.title = "Bo-dock 온라인 설치 마법사"`, `Bo-dock Installer` | UI 노출 | **`Bodock`으로 수정** |
| `tools/windows_installer/AppCatalog.cs` (L15), `MainForm.cs` (L16), `BodockInstaller.csproj` (L14-15, 27-28) | `DisplayName: "Bo-dock"`, `WindowTitle = "Bo-dock 인스톨러"`, `<Product>`, `<Description>` | UI 노출 | **`Bodock`으로 수정** |
| `tools/bodock_cli/bin/bodock.js` (L84, 106, 148, 161, 172, 273, 279, 296, 312, 412, 432) | `'Bo-dock CLI v1.0.0'`, `platform: 'Bo-dock'`, `'Bo-dock Class (교실 전자칠판)'` | UI 노출 | **`Bodock`으로 수정** |
| `functions/src/comcigan.js` (L1134) | `service: 'Bo-dock REAL Comcigan v2 API'` | UI 노출 | **`Bodock`으로 수정** |
| `.github/workflows/build.yml` (L381-382, 421-422, 459-460) | `RELEASE_TITLE` / `RELEASE_NOTES` (`"Bo-dock Latest ..."`) | UI 노출 | **`Bodock`으로 수정** |
| `hosting/install/install.ps1`, `install.sh`, `apps.json`, `hosting/bodock/sdk/package.json`, `deep_link_platform_io.dart`, `AppInfo.xcconfig`, `Runner.rc` (`InternalName`/`OriginalFilename`), `bodock_cloud_session_signal_io.dart`, `bodock_safe_prefs_io.dart`, `BoDockInstaller.cs` (`LegacyShortcutName`, `.lnk`, 프로세스명), `BoDockMacInstaller.swift` (`Bo-dock.app`), `AppCatalog.cs` (`InstallSubDir`, `Bo-dock.exe`), `MainForm.cs` (`Bo-dock-Installer`), `build_mac_installer.sh` (`APP_NAME`) | `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `Bo-dock.app`, `%APPDATA%\com.launcher3\Bo-dock`, `URL:Bo-dock Protocol`, `PRODUCT_NAME`, `InternalName`, `OriginalFilename`, npm keyword `"bo-dock"`, `LegacyShortcutName` | 기능 식별자 | **보존 (호환성 유지)** |
| `docs/*.md`, `README.md`, `HOSTING.md`, 코드 주석·테스트명, `.github/workflows/build.yml` step names | 주석·문서·회귀 테스트명 | 주석·테스트 | **보존** |
| `.github/workflows/deploy-web.yml` (L82, 98, 117) | 워크플로 스텝 이름 | 금지 파일 | **보존 (미수정)** |

---

## 5. R38 회귀 0 및 전량 테스트 결과

- **Node / Installer / SSO / Landing (`tools/*_tests`)**: **58 / 58 PASS** (R29~R39 전 회귀 포함)
- **Firebase Functions (`functions/test/*.test.mjs`)**: **42 / 42 PASS** (R36~R39 포함)
- **Python (`tools/installer_tests/test_local_bridge_and_static.py`)**: **13 / 13 PASS**
- **Flutter `packages/bodock_kernel`**: `bodock_r38_deep_audit_test.dart` + `bodock_r39_deep_audit_test.dart` **17 / 17 PASS** (R38 회귀 0)
- **Flutter `apps/bodock_class`**: `cloud_notes_r38_audit_test.dart` + `cloud_notes_r39_audit_test.dart` + `bodock_r37_class_ux_test.dart` **11 / 11 PASS** (R38 회귀 0)
- **Flutter `apps/bodock_standalone`**: **30 / 30 PASS**
- **GitHub Actions CI**: PR OPEN 후 5/5 체크(`analyze`, `build-android`, `build-windows`, `build-standalone-web`, `build-macos`) 결과 최종 보고서에 첨부.
