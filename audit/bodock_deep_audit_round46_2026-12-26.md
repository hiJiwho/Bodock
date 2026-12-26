# Bodock 심층 교차 감사 보고서 — Round 46 (`2026-12-26`)

- **기준 커밋(Base)**: `main@4df110604d3209128d0b18a13338541200806478` (PR #348 R45 squash 머지 커밋, `BDK-R45-01..08` 포함, Latest `v0.9.7`)
- **작업 브랜치**: `fix/round46-deep-audit-sdk-loopback`
- **최우선 P1 범위**: B1(모듈 SDK 빈 `catch` 4건 제거 + 4개 `lib` 루트 전수 가드 확장), B2(루프백 콜백 서버 `/callback/<nonce>`·`Sec-Fetch`·`Origin`·`Host` 검증 + 실제 HTTP 회귀 테스트)
- **금지 영역 5개 파일 수정**: **0건** (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/**` 미변경, `firebase deploy` 미실행)

---

## 1. Round 46 발견 및 수정 요약 (`BDK-R46-01` .. `BDK-R46-10`)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | :---: | --- | --- | --- |
| **BDK-R46-01** | **P1** | `packages/bodock_module_sdk/lib/bodock_module_sdk.dart`, `packages/bodock_kernel/test/bodock_r45_deep_audit_test.dart` | 모듈 SDK에 빈 `catch` **4건** 잔존 (`L414` `BodockKvApi.getJson`, `L1869` `startLoopback` 오류 응답 `close()`, `L1872` `startLoopback` 외부 서버 루프, `L1945` `DefaultBodockEventApi.emit`) 및 R45 가드가 2루트(`apps/bodock_class/lib`, `packages/bodock_kernel/lib`)만 스캔 | 4건 모두 `debugPrint('[ModuleSdk] ...')` 로깅 추가(동작·비재던짐 유지), R45/R46 빈 catch 가드를 **4개 `lib` 루트 전수**(`apps/bodock_class/lib`, `packages/bodock_kernel/lib`, `packages/bodock_module_sdk/lib`, `apps/bodock_standalone/lib`)로 확장하여 0건 단언 (`desktop_system_apps_service.dart:109` PowerShell raw string 오탐 0건 검증) |
| **BDK-R46-02** | **P1 (보안)** | `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` | `startLoopbackCallbackServer` / `os.loopbackStart`가 `Origin` 없는 최상위 내비게이션·임의 경로(`/x?code=...`)·nonce 없는 요청을 허용하여 외부 웹사이트가 `root.loopbackCallback`에 임의 코드/토큰 주입 가능 | 128-bit CSPRNG `nonce` 생성 + `/callback/<nonce>` 경로 강제(timing-safe `constantTimeEquals`), `Sec-Fetch-Site: cross-site` 및 `Sec-Fetch-Mode: navigate`+비-same-origin 차단(`403`), `Origin: null`/변조 `Host` 차단(`403`), `/favicon.ico` `204`, `os.loopbackStart` 응답에 `{'ok','port','nonce','callbackUrl'}` 노출(하위 호환). 교사 OAuth 리스너(`bodock_module_manager.dart`) 충돌 없음 확인 및 `oauthState` 비교를 상수 시간 비교로 보강 |
| **BDK-R46-03** | **P2** | `packages/bodock_module_sdk/lib/bodock_module_sdk.dart` | `DefaultBodockOsApi.startLoopback`이 로그인 포털 Origin을 인라인 하드코딩하고 경로/nonce/`Sec-Fetch` 검증 부재, `BodockModuleContext.standalone(tier: BodockTier.third)`에서도 `callerTier` 미검사(`launchProcess`/`startLoopback` capability 우회 잠재 위험) | 전수 조사 결과 현재 `DefaultBodockOsApi`는 `BodockModuleContext.standalone` 외 외부 샌드박스 직접 주입 지점 0건 확인. `callerTier` 게이트(`BodockTier.system` 강제), 설정 가능한 `loginPortalBaseUrl`(기본값 `defaultLoginPortalBaseUrl`), 커널과 동치인 `/callback/<nonce>`·`Sec-Fetch`·`startLoopbackSession` 적용 및 SDK 단위 테스트 추가 |
| **BDK-R46-04** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_local_html_host_io.dart` | 로컬 HTML 호스트가 세션 토큰 없이 `/`, `/index.html`을 서빙하고 IPv4(`127.0.0.1`) 전용 바인드임에도 `[::1]:port` Host/Origin 허용, `hostViaTempFile` 삭제 실패 시 재시도 부재 | 128-bit CSPRNG 세션 토큰 `?t=<nonce>` 도입(상수 시간 검증, 누락/오타 `403`, R45 `isAllowedNavigationUrl` 및 `activeLoopbackOrigin`과 완전 호환), `[::1]:port` 제거(IPv4 `127.0.0.1`/`localhost` 정렬), `dispose()` 임시 디렉터리 삭제 3회 짧은 재시도 보강(`bodock_r12_deep_audit_test.dart` 로그 계약 보존) |
| **BDK-R46-05** | **P2** | `apps/bodock_class/lib/widgets/web_widget_card.dart` | `_BodockTeacherOtpBodyState`(L5975) 및 CloudDock 미연결 뷰(L4730)에 하드코딩 6자리 OTP `'482917'` 노출·복사 가능; RandomDock `_maxStudent` 상한 불일치(로드 `50` vs 증감 `40`) | 두 지점 모두 `'------'`로 치환하고 `hasLiveOtp` 없을 때 복사 버튼 비활성화·음영 처리, `_maxStudent` 클램프 상한 `50` 통일 및 `bodock_r46_class_audit_test.dart` 회귀 테스트 추가 |
| **BDK-R46-06** | **P3** | `apps/bodock_standalone/test/` 1종 + `packages/bodock_kernel/test/` 5종 | 레거시 `pumpAndSettle(` 139건 잔존 (`standalone_ux_and_security_test.dart` 25, `bodock_tbp_batch3_test.dart` 26, `bodock_097_batch2_fixes_test.dart` 25, `bodock_pendock_batch4b_test.dart` 22, `bodock_tbp_viewer_v2_test.dart` 22, `clockdock_timer_custom_reset_test.dart` 19) | 6개 파일 전량 bounded `_pumpBounded(tester)` + `@Timeout(Duration(seconds: 60))`으로 안전 마이그레이션(139건 → **0건**, 전량 PASS) 및 R46 가드 테스트에서 0건 단언 |
| **BDK-R46-07** | **P2** | 대형 미감사 UI 패널 5종 (`bodock_pen_dock_view.dart`, `bodock_oobe_fallback.dart`, `bodock_clock_timer_panel.dart`, `bodock_random_dice_panel.dart`, `bodock_monthly_meal_calendar_dialog.dart`) | `PenDock` `_applyDocument`·`newNameController.clear()` `await` 이후 `mounted` 누락(dispose 후 controller 사용 크래시), `OOBE` `lookupSchoolsByName` 직후 `mounted` 누락, `ClockTimer` 스톱워치 복원 경과시간 상한 미클램프, `RandomDice` `diceValues` 비숫자 캐스트 예외 | `mounted` 가드 추가(`PenDock`, `OOBE`), 스톱워치 복원 값 `.clamp(0, 864000000)` 보강, `RandomDice` `e is num ? e.toInt() : 1` 안전 파싱 적용 (`bodock_monthly_meal_calendar_dialog.dart`는 월말 계산·`_fetchSeq` 스테일 가드 정상 확인) |
| **BDK-R46-08** | **P2** | 서비스 3종 + `bodock_web_platform_web.dart` (`drive_write_service.dart`, `teacher_parity_service.dart`, `bodock_class_session_service.dart`) | `drive_write_service` 32-hex 포인터 JSON 조회 실패 시 포인터 삭제(자식 파일 고아화), `teacher_parity_service` SVG 교과서 커버 XML 미이스케이프, `bodock_class_session_service` 문자열 `expiresAt` 만료 우회, `bodock_web_platform_web` `bodockWebNavigate` URL 미검증 및 OAuth `loginUrl`·`event.source` 미검증 | 포인터 조회 실패 시 삭제 중단(`pointerFetchFailed`), SVG `_escapeXml` 적용, `_parseInt(expiresAt)` 만료 검사 통일, `bodockWebNavigate` `BodockUrlPolicy.sanitizeExternalUrl` 적용, OAuth `loginUrl` 신뢰 Origin 검증 및 `event.source == activePopup` 검증 보강 |
| **BDK-R46-09** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart` (R45 A2 후속 B8) | `loadUrl`/`_transportLoadUrl`에서 초기 URL allowlist 미검증 및 대소문자 민감 `file://` 분기, `detachWindowsForBackgroundDispose`에서 `slot.activeNonce`/`activeOrigin` 즉시 초기화 누락, Windows `handleWebMessage` 슬롯 nonce 대조 누락, `window.BodockBridge` bootstrap 래핑 누락 | `loadUrl`/`_transportLoadUrl`에 위험 스킴(`javascript:`, `vbscript:`, `blob:`, 비인가 `file:`) 및 `allowedNavigationOrigins` 검증 추가, `allowedHostedFileUri` 정확 경로 일치 예외로 `file:` 최소화, Windows 슬롯 동기 초기화·`activeNonce` 일치 검사·`LoadingState.loading` nonce 동기화, `window.BodockBridge` 래핑 추가 |
| **BDK-R46-10** | **P2** | 테스트 가드 & 감사/리뷰 문서 | R46 전 항목 회귀 단언 및 `bodock_user_review_guide_2026-12-26.md` 최신화 필요 | `bodock_r46_deep_audit_test.dart`(9/9), `bodock_r46_class_audit_test.dart`(2/2), `bodock_module_sdk_test.dart`(5/5) 추가 및 감사 보고서·리뷰 가이드 업데이트 |

---

## 2. 핵심 보안·위생 항목 상세 분석

### 2.1 [B1·P1] 모듈 SDK 빈 `catch` 4건 제거 & 4개 `lib` 루트 전수 가드
- **확장 전 실측**: R45 렉서 기반 스캐너를 4개 `lib` 루트로 확장한 결과, `apps/bodock_class/lib`(0건), `packages/bodock_kernel/lib`(0건), `apps/bodock_standalone/lib`(0건)은 0건이었고 `packages/bodock_module_sdk/lib/bodock_module_sdk.dart`에서 **4건**(L414, L1869, L1872, L1945)이 검출됨.
- **수정 후 실측**: 4건 모두 `debugPrint('[ModuleSdk] ...')` 로깅을 추가(동작 및 비재던짐 유지)한 뒤 4개 루트 전수 스캔 **0건** 달성. `apps/bodock_class/lib/services/desktop_system_apps_service.dart:109` PowerShell raw string 내부 `catch {}`는 오탐 없이 통과.

### 2.2 [B2·P1·보안] `startLoopbackCallbackServer` / `os.loopbackStart` 경로·nonce·`Sec-Fetch` 검증
- **수정 전**: `Origin` 헤더가 비어 있는 최상위 GET 내비게이션이 `http://127.0.0.1:<port>/x?code=ATTACKER`로 접근하면 그대로 `onCallback` 및 `root.loopbackCallback` 이벤트가 발화됨.
- **수정 후**:
  - 서버 바인드 시 128-bit CSPRNG `nonce`(32-char hex)를 발급하고 `/callback/<nonce>` 경로만 timing-safe(`constantTimeEquals`)로 허용.
  - `os.loopbackStart` 응답 JSON을 `{'ok', 'port', 'nonce', 'callbackUrl'}`로 확장(기존 `ok`/`port` 필드 유지).
  - `Sec-Fetch-Site: cross-site` 또는 `Sec-Fetch-Mode: navigate` + 비-same-origin(`same-origin`/`none` 이외) 요청, `Origin: null`, 변조 `Host`, 누락/오타 nonce, 임의 경로는 모두 `403` 응답 + `onCallback` 미호출 + `debugPrint`.
  - `/favicon.ico`는 `204`, 비-`GET`은 `405` 유지. 교사 OAuth 리스너(`bodock_module_manager.dart`)는 독립 포트/서버로 충돌 없으며 `oauthState` 비교도 상수 시간 비교로 통일.

### 2.3 [B3·B4·B8] SDK 주입 지점 조사 & `evaluateJavascript` 전수 점검
- **B3 `DefaultBodockOsApi` 주입 지점 조사**: 저장소 전수 grep 결과 `DefaultBodockOsApi`는 `packages/bodock_module_sdk/lib/bodock_module_sdk.dart:1026`(`BodockModuleContext.standalone`)에서만 생성되며 외부 모듈 샌드박스 직접 주입 경로는 **0건**임. 다만 `standalone(tier: BodockTier.third)` 호출 시 우회 가능성을 원천 차단하기 위해 `callerTier == BodockTier.system` 강제 검사를 추가함.
- **B8 `evaluateJavascript` 전수 점검**: 커널/앱 전체 호출처를 전수 점검한 결과, `bodock_module_view.dart`·`bodock_tbp_dhash_engine.dart`·`bodock_tbp_viewer_dialog.dart`·`bodock_native_webview.dart`는 모두 `jsonEncode`·정규식 sanitize·정적 상수만 사용하며, 임의 스크립트 실행 싱크는 `bodock_evc_runtime.dart:1152`(`webview.evalJs` RPC) 단일 지점으로 호출자 권한 게이트 하에 동작함.

---

## 3. R45 (`BDK-R45-01..08`) 교차 감사 결과

| R45 항목 | 재감사 상태 | R46 보강 내용 |
| --- | :---: | --- |
| `BDK-R45-01` (빈 catch 0건) | **보강** | 2루트 → **4개 `lib` 루트 전수** 확장 및 SDK 4건 제거 |
| `BDK-R45-02` (WebView allowlist/nonce) | **보강** | 초기/프로그래매틱 `loadUrl` 검증, `file:` 정확 temp-file 일치, Windows 슬롯 동기 정리·`activeNonce` 대조, `window.BodockBridge` 래핑 추가 |
| `BDK-R45-03..08` (앱 서랍 캐시·앵커·파싱·루틴·AB CAS·pumpAndSettle) | **정상 (회귀 0건)** | `bodock_r45_deep_audit_test.dart`(9/9) + `bodock_r45_class_audit_test.dart`(5/5) + `installer_tests`(15/15) 전량 PASS |

---

## 4. 금지 파일 5종 0-편집 & 기능 식별자 보존 검증

### 4.1 금지 파일 5종 검증
| 금지 경로 | 변경 여부 |
| --- | :---: |
| `firebase.json` | **미변경 (0건)** |
| `.firebaserc` | **미변경 (0건)** |
| `firebase.bodock-os.json` | **미변경 (0건)** |
| `.github/workflows/deploy-web.yml` | **미변경 (0건)** |
| `apps/bodock_tools/**` | **미변경 (0건)** |

### 4.2 기능 식별자 보존 검증
| 파일 | 보존된 기능 식별자 | 상태 |
| --- | --- | :---: |
| `apps/bodock_class/windows/runner/Runner.rc` | `ProductName "Bo-dock"`, `OriginalFilename "Bo-dock.exe"`, `FileDescription "Bodock"` | **보존 확인** |
| `hosting/install/install.ps1` | `InstallDir = 'Bo-dock'`, `Bo-dock.exe` | **보존 확인** |
| `tools/installer/BoDockInstaller.cs` | `"Bo-dock.exe"` | **보존 확인** |
| `tools/installer_macos/BoDockMacInstaller.swift` | `/Applications/Bo-dock.app` | **보존 확인** |

---

## 5. 위생 가드 및 로컬 검증 결과

- **빈 Dart `catch` (4개 `lib` 루트 전수)**: **0건** (`apps/bodock_class/lib`, `packages/bodock_kernel/lib`, `packages/bodock_module_sdk/lib`, `apps/bodock_standalone/lib`)
- **`pumpAndSettle(` (R46 신규 + 마이그레이션 6개 파일)**: **0건** (기존 139건 → 0건, `@Timeout(Duration(seconds: 60))` 적용)
- **로컬 검증 결과**:
  - `dart analyze --fatal-warnings`: 4개 패키지/앱 에러·경고 **0건**
  - `packages/bodock_module_sdk`: `flutter test` **5/5 PASS**
  - `packages/bodock_kernel`: `bodock_r46_deep_audit_test.dart` **9/9 PASS**, `bodock_r45_deep_audit_test.dart` **9/9 PASS**, `bodock_r19/r20/r25/r32/r33` 전량 PASS, 마이그레이션 5개 파일 **38/38 PASS**
  - `apps/bodock_class`: `bodock_r46_class_audit_test.dart` **2/2 PASS**, `bodock_r45_class_audit_test.dart` **5/5 PASS**
  - `apps/bodock_standalone`: 전체 `flutter test` **30/30 PASS**
  - `tools/installer_tests`: `python3 -m unittest` **15/15 PASS**
