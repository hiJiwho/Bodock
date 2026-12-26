# Bodock 심층 교차 감사 보고서 — Round 45 (`2026-12-26`)

- **기준 커밋(Base)**: `main@5272ae67df023b1ba55e3498fcf69e1ad819bf07` (PR #347 R44 squash 머지 — `BDK-R44-01..08`, Build & Release Bo-dock run `51933387643` attempt 2 6/6 success)
- **작업 브랜치**: `fix/round45-deep-audit-security-hygiene`
- **최우선 P1 범위**: (A1) `apps/bodock_class/lib` 빈 `catch` 15건(+ PowerShell 문자열 1건 비-Dart 확인) 제거 및 앱+커널 전수 빈 `catch` 가드 테스트 / (A2) `BodockNativeWebView` 내비게이션 allowlist(`NavigationDecision.prevent`) + JS 브리지 nonce/origin 검증
- **금지 영역 5개 파일 수정**: **0건** (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/**`)

---

## 1. Round 45 발견 및 수정 요약 (`BDK-R45-01` .. `BDK-R45-08`)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | :---: | --- | --- | --- |
| **BDK-R45-01** | **P1** | `apps/bodock_class/lib` (A1) | 앱 레이어 6개 파일에 Dart 빈 `catch (_) {}` **15건** 잔존 (`web_widget_card.dart` 4건, `bodock_class_shell.dart` 1건, `desktop_system_apps_service.dart` 3건, `bodock_customization_service.dart` 3건, `platform_io_bridge_io.dart` 1건, `launcher_engine_client.dart` 3건). `desktop_system_apps_service.dart:81`은 PowerShell `r'''...'''` 문자열 내부 `catch {}`로 비-Dart 오탐 확인. `launchDesktopApp:223`은 호출처(`home_screen.dart:875-880`)가 `false`를 이미 UI 피드백 경로로 처리함 확인. | 15건 전수에 `debugPrint('[Class] ...: ${BodockErrorSanitizer.sanitize(e)}')` 로깅 추가(폴백·정리 유지, rethrow 없음). `bodock_r45_deep_audit_test.dart`에 Dart 문자열 리터럴 제외 lexer(`_stripDartStrings`) 기반 **앱+커널 전수 빈 catch 0건 가드** 신설. |
| **BDK-R45-02** | **P1** | `bodock_native_webview.dart` (A2) | ① 모바일/macOS `NavigationDelegate`에 `onNavigationRequest` 부재로 서드파티 모듈 HTML 내 외부 링크/리다이렉트가 동일 WebView로 이동 가능. ② `dispatchJsMessage`에 origin/nonce 검증 0건. ③ Windows `webview_windows 0.4.0`은 Dart/C++(`webview.cc`) 모두 `NavigationStarting`/`WebResourceRequested` 미구현으로 사전 차단 불가 + parked 슬롯 재사용 시 이전 세션 nonce/origin 격리 부재. | ① 순수 Dart 검증 함수 `canonicalizeNavigationOrigin`, `isAllowedNavigationUrl`, `verifyJsMessageNonce`(constant-time), `buildBodockJsBridgeNonceBootstrapScript` 분리. ② 모바일/macOS `onNavigationRequest`에 `about:blank`/`data:`/정확한 루프백 `http://127.0.0.1:<port>`/`allowedOrigins`만 허용하고 외부는 `NavigationDecision.prevent` + 로깅. ③ `BodockNativeWebView`에 `allowedOrigins`·`enforceJsBridgeNonce` 파라미터 추가(기존 호출처 100% 호환), `dispatchJsMessage` nonce 검증 및 불일치/누락 drop. ④ Windows `_WindowsWebViewSlot`에 `activeNonce`/`activeOrigin` 추가, park 시 초기화 및 재사용 시 CSPRNG 128-bit nonce 회전. |
| **BDK-R45-03** | **P2** | `desktop_system_apps_service.dart`, `platform_launcher_service.dart`, `home_screen.dart` (A3) | 앱 서랍 첫 오픈 시 PowerShell COM 스캔(`windowsScanTimeout=40s`)에 디스크 캐시가 없어 20~30초 대기 및 메인 스레드 JSON 파싱 블로킹 발생. | `DesktopSystemAppsService`에 `BodockSafePrefsGuard.writeJsonAtomic` 기반 디스크 캐시(`desktop_apps_cache_v1.json`, `schemaVersion`, `platform`, `TTL=6h`), **stale-while-revalidate** (`onRefreshed` 콜백), 대용량 JSON `Isolate.run` 파싱 분리 적용. `PlatformLauncherService.onDesktopAppsRefreshed`로 기존 `getInstalledApps()` 시그니처 100% 호환 유지. |
| **BDK-R45-04** | **P2** | `workspace_grid.dart`, `home_screen.dart`, `aosp_popups.dart`, `all_apps_drawer.dart` (A4 · R44-01) | 홈 그리드 `WorkspaceGrid` 아이콘(`L804`)·위젯(`L727`) 우클릭이 `iconContext`를 전달하지 않고 raw `globalPosition`만 전달. `aosp_popups.dart` 3개 함수가 `Overlay.of(context)` 비보호 캐스팅 사용. `all_apps_drawer.dart:1625` 드래그 핸드오프 시 `_suppressNextTap` 미해제. | `onItemSecondaryTap`에 `{BuildContext? anchorContext}` 추가해 `LauncherIcon`(`iconContext`) 및 `WebWidgetCard`(`cardContext`)를 `showItemContextPopup(..., anchorContext: ...)`로 통일. `aosp_popups.dart`에 `Overlay.maybeOf(context)` + `hasSize && attached` 안전 폴백 적용. `all_apps_drawer.dart` 드래그 핸드오프 시 `_suppressNextTap = false` 리셋. |
| **BDK-R45-05** | **P2** | `bodock_message_ack.dart`, `bodock_module_manager.dart` (A5) | `BodockMessageAck` `displayLabel`/`canonicalClassKey`가 무제한 `\d+` regex 매치 후 `int.parse` 호출 → 40자리 숫자 입력 시 `FormatException`. `bodock_module_manager.dart` `_deobfuscateHourJs`(`L14011, 14021`), `permKeyMatch`(`L14152-14155`), `_ComciganAes256.hexToBytes`(`L14704-14711`)에서 홀수 길이·비-hex·빈 문자열·대용량 입력 미방어. | `BodockMessageAck`에 `int.tryParse` + `1..99` 범위 상한 + 실패 시 원문 반환 + `debugPrint` 적용. `bodock_module_manager.dart` `int.tryParse`·4자리 hex 청크 경계 검사·`hexToBytes` 엄격 검증(빈 문자열/홀수 길이/비-hex/`maxLength=1024` 거부)·AES 키 32바이트 가드 추가. |
| **BDK-R45-06** | **P1/P2** | `bodock_class_shell.dart`, `classroom_routine_preset.dart`, `widgets_picker_sheet.dart` (A7) | ① `bodock_class_shell.dart`: `_manager.dispose()` 미호출(대규모 타이머/리스너 누수 P1), `_openBackupExportDialog` async 후 `dialogCtx.mounted` 누락 2곳(P1), `_sleepScheduler.start()` dispose 레이스(P1), 학년/반 음수 허용(P2). ② `classroom_routine_preset.dart`: `fromJson`의 `NaN`/`Infinity`/타입 불일치 크래시(P1), 무제한 `folderItems` 재귀 및 `countX/Y` OOM(P1), `resolveForGrid(targetCountX: 0)` `ArgumentError`/0 나눗셈(P1). ③ `widgets_picker_sheet.dart`: Android 위젯 메타 `NaN` 캐스팅, 비동기 로더 레이스, `_commitPickAndroidWidget` 예외 미포착, 드래그 핸드오프 `_suppressNextTap` 미해제, `_parseAccentColor` 부호(`+/-`) 오파싱. | 3개 대형 파일 핵심 P1/P2 결함 전수 수정: `_manager.dispose()` 및 `mounted` 가드 추가, `ClassroomRoutinePreset` 안전 파서·깊이(4)/그리드(32)/배열 상한·`resolveForGrid` 정규화, `WidgetsPickerSheet` `_androidLoadGen`·try/catch·strict hex regex·`_suppressNextTap` 리셋 적용. |
| **BDK-R45-07** | **P2** | `bodock_tbp_viewer_dialog.dart`, `bodock_kernel_update_service.dart`, `bodock_ab_slot_store.dart`, `bodock_module_manager.dart` (R44 교차 감사 · 축 ⑧) | ① R44 보고서에 기재된 `bodock_tbp_viewer_dialog.dart` 3건이 `5272ae67`에 미포함 확인(LRU 히트 갱신 누락, `_withSubModal` `!mounted`, `_showTbpContextMenu` `ancestor: overlay` 누락). ② `bodockHttpGet` `bodyRemaining <= 0` 스트림 미취소, `_downloadAssetToTemp` `Location` 제어문자/다운그레이드·oversize 드레인 타임아웃 누락. ③ `BodockAbSlotStore` `.bak` 심링크 미검사, `.corrupt-*` 999회 초과 폴백 누락, `readActiveBytecode` 자동 롤백 CAS 경합. ④ `bodock_module_manager.dart` `reconcileInstalledStateWithDisk` 동시 호출 미병합, `uninstallModule`/`bootstrapPreset` 별칭 키 조회, `_BoundedGzipByteSink.add()` `maxBytes` 직접 검증 누락. | 위 4개 파일 잔여 엣지 전수 보강. `BodockAbSlotStore.rollback`에 `expectedUpdatedAtMs` CAS 가드 추가. *(로컬 HTML 호스트 `bodock_local_html_host_io.dart` 세션 토큰 검토 결과는 아래 2.3절 기록.)* |
| **BDK-R45-08** | **P3** | `apps/bodock_class/test` (3개 파일), `tools/installer_tests/test_local_bridge_and_static.py` (A6 · 축 ⑨) | 레거시 `pumpAndSettle(` 528건 중 `apps/bodock_class/test` 상위 3개 파일(32건 = 앱 레이어의 46.4%)에 무한 애니메이션/타이머 타임아웃 위험 존재. 인스톨러 정적 테스트에 R44 변경분(`Find-AppExecutable`/`ResolveMainExecutable` 순서, `Runner.rc` 식별자) 단언 누락. | `mobile_responsive_regression_test.dart`(10건), `home_routine_preset_button_regression_test.dart`(10건), `clouddock_drawer_fallback_regression_test.dart`(12건) → **32건 전량 bounded `pump()` + `@Timeout(Duration(seconds: 60))` 마이그레이션** + R45 가드 테스트에 신규/마이그레이션 파일 0건 단언 추가. `test_local_bridge_and_static.py`에 R45 정적 계약 테스트 추가(15/15 PASS). |

---

## 2. 핵심 보안·위생 항목 상세 분석

### 2.1 [A1·P1] `apps/bodock_class/lib` 빈 `catch` 16건 실측 및 전후 검증
- **수정 전 실측**: `apps/bodock_class/lib`에서 `catch (...) {}` 패턴 16건 검출 → 이 중 **15건이 실제 Dart 빈 catch**, 1건(`desktop_system_apps_service.dart:81`)은 PowerShell raw string(`r'''...'''`) 내부 `catch {}`로 확인.
- **수정 후 검증**: 15건 전수에 `debugPrint('[Class] ...: ${BodockErrorSanitizer.sanitize(e)}')` 로깅을 추가하고, `packages/bodock_kernel/test/bodock_r45_deep_audit_test.dart`의 `_stripDartStrings` lexer 가드로 `apps/bodock_class/lib` + `packages/bodock_kernel/lib` 전수 **Dart 빈 catch 0건** 확인(기존 R19/R20/R25/R44 커널 가드도 동시 100% PASS).

### 2.2 [A2·P1] `BodockNativeWebView` 내비게이션 allowlist + JS 브리지 nonce 검증
- **모바일/macOS (`webview_flutter 4.14.1`)**: `wf.NavigationDelegate.onNavigationRequest`에서 `isAllowedNavigationUrl`로 `about:blank`, `data:`, `activeLoopbackOrigin`(`http://127.0.0.1:<port>` 정확 일치), `allowedOrigins` + `initialUrl`/`baseUrl` origin만 허용하고 그 외 외부 URL·스푸핑 호스트(`evil.127.0.0.1`, `127.0.0.1.evil.com`, `localhost` vs `127.0.0.1`)·위험 스킴(`javascript:`, `file:`, `vbscript:`, `blob:`)·`userInfo` URL은 `wf.NavigationDecision.prevent`로 차단.
- **Windows (`webview_windows 0.4.0`) API 한계 근거**: 실제 설치된 `webview_windows-0.4.0`의 Dart(`lib/src/webview.dart`) 및 네이티브 C++(`windows/webview.cc`) 소스를 전수 확인한 결과, `add_NavigationStarting`과 `add_WebResourceRequested` COM 이벤트가 노출되어 있지 않아 Dart 레벨 사전 내비게이션 차단이 불가함. 이에 대한 방어 심화로 ① `dispatchJsMessage`의 constant-time 128-bit CSPRNG nonce 검증(`verifyJsMessageNonce`), ② `_WindowsWebViewSlot`의 `activeNonce`/`activeOrigin` 추적 및 park 시 초기화, ③ parked 슬롯 재사용 시 세션별 새 nonce 회전 격리를 적용함.

### 2.3 [축 ⑧] `bodock_local_html_host_io.dart` 루프백 세션 토큰(`/index.html?t=<nonce>`) 보안 판단
- `BodockLocalHtmlHost`는 비비밀 대용량 HTML의 단일 문서 인메모리 서빙 전용이며, 이미 `127.0.0.1:0` 바인딩, `Host`/`Origin` allowlist(DNS 리바인딩·교차 출처 차단), `CORP: same-origin`, `Cache-Control: no-store`, `Referrer-Policy: no-referrer`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, 파일시스템 미접근이 적용되어 있음.
- 기본 경로에 `?t=<nonce>`를 강제할 경우 기존 단위 테스트 및 HTML 내부 `window.location.search` 파싱 호환성 리스크 대비 한계 보안 이득이 낮고, 향후 서브 리소스 서빙 확장 시 쿼리 파라미터는 상대 경로로 전파되지 않는 한계가 있으므로 **현행 기본 계약을 유지**하기로 판단함(향후 멀티 파일 서빙 필요 시 경로 prefix `/t/<nonce>/...` opt-in 방식 권장).

---

## 3. R44 (`BDK-R44-01..08`) 교차 감사 결과

| R44 항목 | 재감사 상태 | R45 보강 내용 |
| --- | :---: | --- |
| **BDK-R44-01** | 잔여 엣지 보강 | `workspace_grid.dart` rect 앵커 통일(A4), `aosp_popups.dart` `Overlay.maybeOf` 안전 폴백, `all_apps_drawer.dart:1625` 드래그 핸드오프 `_suppressNextTap = false` 초기화 |
| **BDK-R44-02** | 잔여 엣지 보강 | `bodockHttpGet` `bodyRemaining <= 0` 스트림 즉시 취소, `_downloadAssetToTemp` `Location` 제어문자/스킴/userInfo/HTTPS→HTTP 가드 및 oversize 드레인 2s 타임아웃, `_BoundedGzipByteSink.add()` `maxBytes` 직접 검증 |
| **BDK-R44-03** | 잔여 엣지 보강 | `BodockAbSlotStore` `.bak` 읽기 전 심링크 가드·`.corrupt-*` 999회 초과 마이크로초 폴백·`rollback` `expectedUpdatedAtMs` CAS 가드, `bodock_module_manager.dart` `reconcileInstalledStateWithDisk` 동시 호출 병합·별칭 키 조회 통일 |
| **BDK-R44-04** | **PASS** | `hasSymlinkInHierarchySync`, ISO `+HH`, 0패딩, stub 동기화 정상 확인 |
| **BDK-R44-05** | **PASS** | `validateEntryPath` C1/BiDi/ZW/BOM, ZIP 갭/0바이트 압축 크기 거부, 스토어 WCAG AA 대비·빈 권한 필터 정상 확인 |
| **BDK-R44-06** | **미반영분 복구** | `5272ae67`에 누락되었던 `bodock_tbp_viewer_dialog.dart` 3건(32페이지 진정한 LRU 히트 갱신, `_withSubModal` `!mounted` 조기 반환, `_showTbpContextMenu` `hasSize && attached` + `ancestor: overlay`) 실제 반영 완료 |
| **BDK-R44-07** | **PASS** | CP949 `0xFF`, `BodockClassTaskSync.merge` 교환법칙, UTC 주간 캐시, `degraded != true` 가드, `CloudNotesPanel` `_activeAuthGen` 정상 확인 |
| **BDK-R44-08** | **PASS** | `install.ps1`, `BoDockInstaller.cs`, `BoDockMacInstaller.swift`, `Runner.rc` 회귀 없음 + `test_local_bridge_and_static.py` 정적 계약 보강 |

---

## 4. 금지 파일 5종 0-편집 & 기능 식별자 보존 검증

### 4.1 금지 파일 5종 검증
| 금지 경로 | 변경 여부 |
| --- | :---: |
| `firebase.json` | **0건 (미수정)** |
| `.firebaserc` | **0건 (미수정)** |
| `firebase.bodock-os.json` | **0건 (미수정)** |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** |
| `apps/bodock_tools/**` | **0건 (미수정)** |

### 4.2 기능 식별자 보존 검증
| 파일 | 보존된 기능 식별자 | 상태 |
| --- | --- | :---: |
| `apps/bodock_class/windows/runner/Runner.rc` | `ProductName "Bo-dock"`, `OriginalFilename "Bo-dock.exe"`, `FileDescription "Bodock"` | **PASS** |
| `hosting/install/install.ps1` | `InstallDir = 'Bo-dock'`, `'Bo-dock.exe'`, `'bodock_class.exe'` | **PASS** |
| `tools/installer/BoDockInstaller.cs` | `"Bo-dock.exe"` | **PASS** |
| `tools/installer_macos/BoDockMacInstaller.swift` | `"/Applications/Bo-dock.app"` | **PASS** |

---

## 5. 위생 가드 및 로컬 검증 결과

- **빈 `catch` 블록**: `apps/bodock_class/lib` **0건** (15건 제거, PowerShell 문자열 1건 비-Dart 확인) / `packages/bodock_kernel/lib` **0건**
- **`pumpAndSettle(`**: 신규 R45 테스트 파일 **0건**, 레거시 상위 3개 파일 **32건 → 0건** 마이그레이션 (전체 잔존 528 → 496건)
- **로컬 정적 분석 & 테스트**:
  - `packages/bodock_kernel`: `dart analyze` 에러/경고 0건, `bodock_r45_deep_audit_test.dart`(9/9) + `bodock_r44_deep_audit_test.dart`(12/12) + `bodock_r25_deep_audit_test.dart`(2/2) + `bodock_r19_deep_audit_test.dart`(13/13) + `bodock_r20_deep_audit_test.dart`(2/2) = **38/38 PASS**
  - `apps/bodock_class`: `dart analyze` 에러/경고 0건, `bodock_r45_class_audit_test.dart`(5/5) + `bodock_r44_drawer_ux_test.dart`(10/10) + `mobile_responsive_regression_test.dart`(10/10) + `home_routine_preset_button_regression_test.dart`(3/3) + `clouddock_drawer_fallback_regression_test.dart`(3/3) + `desktop_system_apps_hardening_test.dart`(5/5) = **36/36 PASS**
  - `tools/installer_tests/test_local_bridge_and_static.py`: **15/15 PASS**
