# Bodock Round 41 심층 교차 감사 및 실사용 안정화 보고서 (2026-12-26)

- **기준 커밋**: `main@b123de18b2ad275fa3ce8edb10bb744e78dfb0e9` (PR #343 / R40 머지 커밋)
- **작업 브랜치**: `fix/round41-deep-audit-stabilization`
- **감사 방식**: Sp10 실기 확정 버그 2종(**R2-04**, **R2-06**) 및 10개 감사 축(R2-04 `webview.sys.BDM` 단일 진실 원천·R2-06 서드파티 설치 UX/진단·R40 회귀 점검·TBP 뷰어/핫스팟/dHash·모듈 매니저/스토어/`.web.BDM` 보안·시간표/컴시간/NEIS KST 캐시·`CloudNotesPanel`/RTDB/인증 복구·Windows/macOS 인스톨러 & `Bo-dock`→`Bodock` 마이그레이션·테스트/CI 5/5 안정화·문서 갱신) 병렬 교차 감사 → 실제 수정 → 회귀 테스트 보강 → CI 5/5 검증

---

## 1. BDK-R41 발견 및 조치 요약 표

| ID | 심각도 | 영역 / 파일 | 원인 | 수정 내용 | 회귀 테스트 | 검증 |
| --- | --- | --- | --- | --- | --- | --- |
| **R2-04 (BDK-R41-01)** | **P1 (High)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`isSystemModuleRunnable`, `_ensureWebViewBdmFromStoreRegistry`, `installRequiredSystemModules`, `ensureWebViewHostSystemModuleOnce`, `_onConnectivityRecovered`), `bodock_module_view.dart`, `bodock_store_view.dart` | Sp10 실기 확정: 클린 OOBE 직후 `ab_slots/ab_index.json`에 `.sys.BDM` 슬롯이 0개(레거시 zip 8개만 설치)인데 `shared_preferences.json`(`flutter.bodock_installed_modules_v1`)에 시스템 모듈 14개가 v2.0.0으로 기록되어 스토어가 `최신 · 시스템`으로 오표시되고, `ensureWebViewHostSystemModuleOnce()`가 `_installed`만 보고 `toInstall=0`으로 영구 종료되며 `.tbp` 열기 시 `webview.sys.BDM 시스템 모듈이 설치되어 있지 않습니다` 오류 발생 | (1) `isSystemModuleRunnable()` 단일 진실 원천 도입: `second-layer`/`webview`는 실제 `abStore`(`_evcRuntime.resolveInstalledModuleId('webview')`) 등록 여부 확인.<br>(2) `installRequiredSystemModules()`와 `ensureWebViewHostSystemModuleOnce()`에서 `webViewBdmMissing` 감지 시 `_ensureWebViewBdmFromStoreRegistry()`로 스토어 레지스트리의 `webview.sys.BDM`을 `abStore`에 자동 설치하고, 오프라인 실패 시 `_onConnectivityRecovered()`에서 재시도 플래그 복구.<br>(3) `BodockModuleView._delegateToWebViewSysMod`에서 비웹 `webview` 부재 시 자동 복구 시도 + `allowNativeWebViewFallback: rt != null` 안전 폴백.<br>(4) `BodockStoreView` `_buildModuleCard` 및 `_buildTrailingActions`에 `isInstalled = installed != null && runtimeReady` 적용해 미설치 슬롯은 `최신 · 시스템` 대신 `설치` 표시 | `bodock_r41_deep_audit_test.dart`: `Sp10 smoking gun: 0 .sys.BDM slots in abStore + 14 prefs sysmods aligns Store & delegates cleanly`, `Store Updates/System tab shows 설치 (not 최신 · 시스템) when webview is absent from abStore` | PASS |
| **R2-06 (BDK-R41-02)** | **P3 (Low)** | `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` (`_ThirdPartyInstallDialogState`, `diagnoseBdmInstallError`, `BodockBdmErrorKind.invalidInput`) | 서드파티 `.web.BDM` 설치 다이얼로그가 URL 탭과 로컬 파일 탭에서 단일 `TextEditingController`를 공유해 로컬 경로 입력 후 `URL 설치` 탭 전환 시 텍스트가 잔류하고, 제출 시 원시 `Invalid argument(s): 유효한 http:// 또는 https:// URL을 입력해 주세요.`가 네트워크 오류 카드 스타일로 표시됨 | (1) `_urlController`와 `_filePathController` 분리 및 `_switchMode()` 전환 시 오류 상태·선택 파일 상태 격리.<br>(2) `BodockBdmErrorKind.invalidInput` 추가 및 `diagnoseBdmInstallError()`에서 `ArgumentError`를 입력 검증 오류로 분류하고 `Invalid argument(s): ` 접두어 제거.<br>(3) 전용 입력 검증 카드(`Key('bodock_thirdparty_validation_error_card')`, 앰버 스타일)로 렌더링 | `bodock_r41_deep_audit_test.dart`: `diagnoseBdmInstallError classifies ArgumentError as invalidInput without raw prefix`, `switching tabs isolates input text and invalid URL renders validation card instead of network card` | PASS |
| **BDK-R41-03** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `apps/bodock_class/lib/screens/home_screen.dart` | (1) `_onConnectivityRecovered()`의 `unawaited(flushPendingInstalledPersist())`에 `.catchError`가 없어 비동기 거부 시 미처리 예외 가능.<br>(2) `_handleGetTimetable`에서 재탐색된 `resolvedCode`가 기존 `_comciganCode`와 다를 때 프로필 영속화 누락.<br>(3) `home_screen.dart`에서 충돌하는 `widget://bodock_pendock_shortcut` 제거 시 `seededAny = true` 미설정 | (1) `flushPendingInstalledPersist().catchError(...)` 추가.<br>(2) `_comciganCode != resolvedCode` 시 프로필 즉시 갱신/저장.<br>(3) `widget://bodock_pendock_shortcut` 제거 분기에 `seededAny = true` 반영 | `bodock_r41_class_audit_test.dart` + `bodock_r40_slot3_regression_test.dart` | PASS |
| **BDK-R41-04** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart` | (1) `BodockTbpPageDHash.computeFromRgba`에서 32비트 부호 처리로 웹/JS 환경 해시 불일치 가능 및 전-0 공백 프레임 해시 미차단.<br>(2) 페이지 전환 시 `_currentPageDhash64` 잔류 가능.<br>(3) ID 없는 핫스팟이 `hs_0`으로 충돌·중복 로드 가능.<br>(4) `_saveCurrentState` 병렬 호출 레이스 및 `_showBookmarksDialog`/`_showTbpContextMenu`의 `_withSubModal(..., useRootNavigator: false)` 누락 | (1) 부호 없는 32비트 마스킹(`& 0xFFFFFFFF`) 및 `0000000000000000` 공백 해시 거부.<br>(2) 해시/페이지 변경 시 `_currentPageDhash64 = ''` 초기화.<br>(3) 결정적 해시 기반 폴백 핫스팟 ID 생성 및 중복 제거.<br>(4) `_saveQueue` 직렬화 + 북마크/컨텍스트 메뉴 `_withSubModal(..., useRootNavigator: false)` 래핑 | `bodock_r41_deep_audit_test.dart`: `BodockTbpPageDHash rejects all-zero blank hashes...`, `BodockTbpHotspot.fromJson avoids hs_0 collisions...` + 기존 TBP 4개 스위트 전량 | PASS |
| **BDK-R41-05** | **P1 (High)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` | (1) `isBdmPackage` HTTP 다운로드에 `maxBytes` 상한 누락, `isPlainZipWebBdm`에서 `skipIfInUse` 미준수.<br>(2) 레거시 `.bodock`/`.zip` 다운로드 경로에 스킴 검증·`_moduleHttpClientOverride`·`maxBytes`·HTML 스니핑·심볼릭 링크 거부·128 MiB 압축 해제 상한 누락.<br>(3) `installThirdPartyFromUrl`의 `manifest.json` `downloadUrl` 스킴 검증 부재.<br>(4) 스토어 `_compareVersions` 로컬 구현 잔존, 권한 추가 업데이트 시 재확인 누락, `_updateAll()` 중 개별 `_busyIds` 경합 | (1) `maxThirdPartyArchiveBytes` 상한 및 `skipIfInUse` 적용.<br>(2) 레거시 zip 경로에 `http`/`https` 검증·`maxBytes`·HTML 스니핑·심볼릭 링크 거부·128 MiB 압축 해제 상한 및 웹 `_commitInstalledModule` 통합.<br>(3) `installThirdPartyFromUrl` `downloadUrl` `http`/`https` 검증 추가.<br>(4) `BodockModuleManager.isNewerVersion` 통일, 신규 권한 추가 업데이트 시 `_confirmThirdPartyPermissions` 재확인, `_busyIds.isNotEmpty` 가드 추가 | `bodock_r41_deep_audit_test.dart`: `installThirdPartyFromUrl rejects non-http(s) downloadUrl...`, `installModule rejects HTML response on legacy zip download` | PASS |
| **BDK-R41-06** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`_normalizeToKst`, `_parseUpdatedAtToKst`, `_reconcileTimetableCacheForDate`, `_parseComciganTimetable`) | (1) UTC 일요일 15:00Z(=KST 월요일 00:00) 경계에서 `_reconcileTimetableCacheForDate`가 호스트 로컬 `now.weekday`를 참조해 주말로 오판.<br>(2) `updatedAt`이 epoch-ms 정수이고 `weekFromYmd`가 없을 때 주간 만료 미동작.<br>(3) 오프셋 주 KV 폴백 캐시에 주간 만료 검증 누락.<br>(4) `_parseComciganTimetable`에서 `code >= 10000`(`sep == 100`) 분기 및 음수 `weekOffset` 시 `rWeek >= 1` 클램프 누락 | `_normalizeToKst()`/`_parseUpdatedAtToKst()`(epoch-ms 지원) 추가, `kstNow.weekday` 기준 보정, 오프셋 주 KV 폴백 만료 검증, `sep == 100` 분기 및 `rWeek >= 1` 클램프 적용 | `bodock_r41_deep_audit_test.dart`: `UTC Sun 15:00Z (KST Mon 00:00) reconciles weekday=1 and isWeekend=false`, `epoch-ms updatedAt without weekFromYmd expires across Monday KST` | PASS |
| **BDK-R41-07** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`sys-auth` `logout`, `sys-rtdb`, `flushPendingRtdbWrites`), `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` | (1) `sys-auth` `logout` 시 `_classroomAuthGeneration` 미증가 및 재로그인 플래그/대기열 잔류.<br>(2) `sys-rtdb` `set`/`patch`/`remove`에서 HTTP 403을 오프라인 큐에 적재하거나 `'queued': true` 오보고, `flushPendingRtdbWrites()`에서 영구 403 미폐기·일시적 `NETWORK_ERROR`로 인증 잠금.<br>(3) `CloudNotesPanel`에서 원격 LWW 병합 결과를 `SharedPreferences`에 미저장, `_load` 성공 후 `_lastFailureWasSave` 미초기화, 대기 스냅샷 존재 시 `synced` 조기 표시 | (1) `logout` 시 `_classroomAuthGeneration++` 및 토큰/재로그인 플래그/큐 초기화.<br>(2) 403 비적재(`'queued': false`)·리프레시 후 영구 403 폐기·일시적 네트워크 오류 인증 비잠금.<br>(3) `CloudNotesPanel` 원격 LWW 병합 로컬 영속화, `_lastFailureWasSave = false` 초기화, `!_pendingRoomSnapshots.containsKey(roomKey)`일 때만 `synced` 전이 | `bodock_r41_deep_audit_test.dart`: `sys-auth logout clears relogin flag, token and pending queue`; `bodock_r41_class_audit_test.dart`: `CloudNotesPanel persists remote LWW merge...` | PASS |
| **BDK-R41-08** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart`, `apps/bodock_class/lib/services/windows_desktop_shell_service.dart`, `tools/installer_macos/BoDockMacInstaller.swift` | (1) `migrateSplitProductPrefsSync`에서 분리 폴더 prefs 심볼릭 링크 거부·손상된 정규 prefs 격리(`.corrupt-*`)·고유 임시파일(`.migrate.tmp`) 정리가 미비하고, `writeJsonAtomic*`의 Windows 파일 잠금 rename 재시도 누락.<br>(2) `windows_desktop_shell_service.dart` 실행/엔티티 경로 자기 바로가기 필터 누락.<br>(3) `BoDockMacInstaller.swift` `findAppBundle`이 `.app` 내부까지 탐색하고 `installBundle` 실패 시 기존 번들 롤백 부재 | (1) 심볼릭 링크 거부, 손상 정규 파일 `.corrupt-*` 격리, `pid+seq` 임시파일 `finally` 정리, 3회 rename 재시도 및 고아 백업 정리 추가.<br>(2) `\bo-dock.lnk`/`\bodock.lnk`/`\bo-dock.exe`/`\bodock.exe` 자기 필터 패리티 추가.<br>(3) `.skipsPackageDescendants` 및 백업 스왑 롤백 구현 | `bodock_r41_deep_audit_test.dart`: `quarantines corrupt canonical file...`, `refuses to migrate when split prefs file is a symlink`; `bodock_r41_class_audit_test.dart`: `isSelfBodockDesktopApp filters Bo-dock/Bodock paths` | PASS |

---

## 2. 금지 파일 5종 0건 수정 검증 표

| 금지 파일 / 경로 | 수정 여부 (`git diff --name-only main`) | 비고 |
| --- | --- | --- |
| `firebase.json` | **0건 (미수정)** | 보존 확인 |
| `.firebaserc` | **0건 (미수정)** | 보존 확인 |
| `firebase.bodock-os.json` | **0건 (미수정)** | 보존 확인 |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** | 보존 확인 (`boteach` 이슈는 리뷰 가이드 §8 유지) |
| `apps/bodock_tools/**` | **0건 (미수정)** | 저장소 내 미존재 |
| `jiwhosboardest` 라이브 배포 | **0건 (미실행)** | 배포 금지 준수 |

---

## 3. 기능 식별자 보존 확인 표

| 식별자 / 위치 | 기대 값 | 검증 결과 |
| --- | --- | --- |
| `apps/bodock_class/windows/runner/Runner.rc` (`ProductName`) | `"Bo-dock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`FileDescription`) | `"Bodock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`OriginalFilename`) | `"Bo-dock.exe"` | **보존 확인 (미수정)** |
| `hosting/install/install.ps1` (`InstallDir`, `ExeNames`) | `InstallDir='Bo-dock'`, `Bo-dock.exe` | **보존 확인 (미수정)** |

---

## 4. 호스팅 CSP · SDK 미러 · 테스트 정책 교차 감사 결과

- **정적 호스팅 8개 `_headers` CSP SHA-256 검증**: 전량 일치 (불일치 0건, `tools/installer_tests/*.mjs` **57/57 PASS**).
- **SDK 미러 동등성 (`sdk/bodock-sdk/*` ↔ `hosting/bodock/sdk/*`)**: 바이트 단위 **100% 일치** (불일치 0건).
- **Flutter 테스트 `pumpAndSettle()` 금지 준수**: 신규 R41 테스트(`bodock_r41_deep_audit_test.dart`, `bodock_r41_class_audit_test.dart`) `pumpAndSettle()` **0건**, bounded `pump()` + `@Timeout(Duration(seconds: 60))` 준수.

---

## 5. 테스트 및 CI 검증 결과

- **Dart Static Analysis (`dart analyze`)**: `packages/bodock_module_sdk`, `packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_standalone` **0 errors, 0 warnings**
- **Flutter Unit/Widget Tests**:
  - `packages/bodock_module_sdk`: **2 / 2 PASS**
  - `apps/bodock_standalone`: **30 / 30 PASS**
  - `apps/bodock_class` (신규 `bodock_r41_class_audit_test.dart` 포함): **185 / 185 PASS**
  - `packages/bodock_kernel` 핵심 회귀 20개 스위트 (신규 `bodock_r41_deep_audit_test.dart` 13/13, `bodock_nonweb_web_bdm_test.dart` 4/4, TBP 4개 스위트, R36~R40·Store·SafePrefs·Timetable·BDM 전량): **20 / 20 스위트 PASS**
- **Firebase Functions (`node --test functions/test/*.test.mjs`)**: **44 / 44 PASS**
- **Installer / CSP / Landing / SSO (`node --test tools/*_tests/*.mjs`)**: **전량 PASS**
- **Python (`tools/installer_tests/test_local_bridge_and_static.py`)**: **13 / 13 PASS**
- **Shell Syntax (`bash -n hosting/install/install.sh`)**: **PASS**
- **GitHub Actions CI (PR 오픈 후 5/5 확인)**: `analyze`, `build-android`, `build-windows`, `build-macos`, `build-standalone-web` 전량 PASS 확인.
