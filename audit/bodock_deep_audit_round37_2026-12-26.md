# Bodock 딥 오딧 보고서 — Round 37 (2026-12-26)

- **대상 저장소**: `hiJiwho/Bodock`
- **기준 커밋 (`main`)**: `f94e305ed5f73dcaa69d9a5eda7e2a127f47b46d` (Round 36, PR #339)
- **작업 브랜치**: `fix/round37-timetable-seed-r36-audit`
- **감사 일자**: 2026-12-26 (KST)
- **핵심 범위**: 실기 10차(`TimetableDock` 시드 누락)·실기 11차(`files-core`/`pen-tools`/`scheduler` 업그레이드 누락 및 스토어 빠른 탐색 중복 카드 1줄 회귀) 완전 해결 + Round 36 교차 감사(클라우드 노트 LWW/RTDB, TBP 뷰어 서브모달, `.BDM` ZIP 프리플라이트, 컴시간 시간표/API, 랜딩/CSP/SDK 미러, 스토어·Bento 15×9 UX)

---

## 1. 발견·수정 사항 요약 (BDK-R37-01 ~ BDK-R37-08)

| ID | 심각도 | 영역 | 근본 원인 | 수정 내용 | 회귀 테스트 |
|---|---|---|---|---|---|
| **BDK-R37-01** | **P0** | 시스템 모듈 부트스트랩·업그레이드·스토어·Bento 15×9 | (1) `timetable`이 `requiredSystemModuleIds`·`_ensureCoreSystemServicesRegistered()`에서 누락되고 `buildClassroomAutoWidgetSpecs()`가 `mod.isService`를 일괄 제외함(실기 10차). (2) `bodock_module_view.dart:133` `_delegateToWebViewSysMod()`가 `resolveInstalledModuleId('webview') == null`일 때만 `ensureWebViewHostSystemModuleOnce()`를 호출해 기존 설치(`second-layer` 기설치) 업그레이드 시 코어 서비스 등록이 실행되지 않음(실기 11차). | (1) `requiredSystemModuleIds`에 `'timetable'` 추가(8→9), `hasAllRequiredSystemModules` canonical 비교. (2) `_ensureCoreSystemServicesRegistered()`에 `timetable` (`컴시간 시간표`, v2.0.0, `BodockLayer.sysmod`, `isService`) 추가 및 public `ensureCoreSystemServicesRegistered()` 노출. (3) `loadLocalState()`, `loadLocalStateForSubWindow()`, `installRequiredSystemModules()`(오프라인 catch 포함), `ensureWebViewHostSystemModuleOnce()`, `_delegateToWebViewSysMod()`(조건문 앞) 등 모든 공통 진입 경로에서 1회 idempotent 등록(기존 상위 버전 덮어쓰기 금지). (4) `buildClassroomAutoWidgetSpecs()`가 service 기반 canonical `timetable`/`timetabledock` 허용 → Bento 15×9 (`TimetableDock 8×6 @(0,3)`). (5) 스토어 `_buildModuleCard` `isInstalled = installed != null` 통일. | `bodock_r37_deep_audit_test.dart` (클린·업그레이드·`_delegateToWebViewSysMod` 실제 앱 경로·idempotency·스토어 카드), `bodock_r37_class_ux_test.dart` (Bento 15×9), `bodock_kernel_upgrade_test.dart`, `bodock_track_aa_regressions_test.dart`, `bodock_track_ai_regressions_test.dart` |
| **BDK-R37-02** | **P1** | 클라우드 노트 LWW·RTDB 규칙·커널 오프라인 큐 | (1) 동일 timestamp·시계 역전·tombstone 부활 경합. (2) 방 전환/로그아웃 중 비동기 쓰기가 새 방에 덮어쓰기 유발. (3) 손상된 로컬 JSON 시 노트/tombstone 전체 유실 및 재시도 UI 부재. (4) `database.rules.json`에서 마지막 노트 삭제 시 tombstone-only payload 거부 가능. (5) 커널 `_pendingRtdbWrites`가 방/인증 전환 시 미정리 및 영구 `403` 무한 재큐잉. | (1) `cloud_notes_panel.dart` 결정적 LWW+tombstone 병합, 단조 증가 UTC 타임스탬프, pre-await 스냅샷·generation 가드, 노트/tombstone 분리 JSON 디코드, `queued`/`offlineCached` 상태 및 `Key('cloud_notes_retry_button')` 재시도 버튼 추가. (2) `database.rules.json`에 tombstone-only payload 허용 `.validate` 보강. (3) `functions/src/bdm_cloud.js` envelope 가드 보강. (4) 커널 `_onClassroomIdentityChanged()`에서 `_pendingRtdbWrites` 정리, `_classroomAuthGeneration` 가드·예외 시도 상한·`403` 영구 실패 재큐잉 차단. | `bodock_r37_class_ux_test.dart`, `bodock_r37_deep_audit_test.dart`, `functions/test/round37_deep_audit.test.mjs`, `tools/installer_tests/test_round37_deep_audit.mjs` |
| **BDK-R37-03** | **P1** | TBP 뷰어 서브모달 포커스/포인터 누수 | `_subModalOpenCount` 증감이 각 다이얼로그 호출부에 흩어져 예외·취소·중첩·Esc·외부 pop·dispose 시 0으로 복귀하지 않거나 뷰어 자체가 닫히는 경로 존재. | `_withSubModal<T>()` 단일 헬퍼(호출별 `acquired` 가드) 도입해 `_showAddHotspotPinModal`(`useRootNavigator: false`)·`_promptNewClass`·`_showHotspotsDialog` 일원화, `dispose()`에서 `_subModalOpenCount = 0` 초기화, `_subModalOpenCount > 0` 동안 `_onWebViewJsMessage`·`_onKeyEvent`·`PopScope` 차단, `_HotspotPinDialog` Esc에 `isCurrent && canPop` 가드 적용. | `bodock_r37_deep_audit_test.dart` (계약·Esc·포인터 복원) + 기존 TBP 회귀 테스트(AB-2/AH/R25/AA/AC/`tbp_viewer_hotspot_dialog_dispose_test`) 유지 |
| **BDK-R37-04** | **P1** | `.BDM` ZIP 프리플라이트 및 `.web.BDM` 판별 | EOCD 코멘트, CD-EOCD 갭, ZIP64 locator(`0x07064b50`)/extra(`0x0001`)/LFH sentinel, LFH-CD GPBF/CRC/method/중첩 오프셋 불일치, data descriptor, 제어/bidi 문자, 끝 점/공백, 중첩 아카이브(`.zip`/`.bdm`/`.bodock`) 우회 여지 및 UTF-8 BOM 포함 plain JSON `.web.BDM` 미처리. | `preflightBdmZipCentralDirectory()`에 상기 모든 바이패스 차단 규칙 추가, `extractInlineHtmlFromWebBdmBytes()`에 `PK\x05\x06`/`PK\x07\x08` 가드 및 UTF-8 BOM 제거 후 `{` plain-JSON 감지 추가, `_showBdmInstallErrorDialog` `isPlainJson` 판별 정교화. | `bodock_r37_deep_audit_test.dart` |
| **BDK-R37-05** | **P1** | 컴시간 시간표 API·파서·UI | (1) `functions/src/comcigan.js` 4개 라우트의 `grade`/`class` 정수 범위 검증 미흡 및 `/by-school`·`/by-neis` `offset` 미전달. (2) Dart `_parseComciganTimetable` `sep=1000` 셀 디코딩 오류 및 공휴일 빈 요일 캐시 불일치. (3) 주간 전 교시 공강 시 빈 상태 미표시 및 offset별 오류 메시지 소실. | (1) `comcigan.js`에 `parseBoundedIntParam`/`parseWeekOffsetParam` 및 `parseTimetableGrid` 경계 가드 적용, `offset` 전달. (2) Dart `sep=1000` 디코딩 수정, `fetchComciganByNeis`/`fetchComciganBySchool` `offset` 전달, `_reconcileTimetableCacheForDate` 공휴일 빈 요일 동기화. (3) `bodock_integrated_module_view.dart` `_extractTimetableErrorMessage`·`_offsetTimetableErrors`·`hasAnyScheduledClass` 빈 상태 처리. | `functions/test/round37_deep_audit.test.mjs`, `bodock_r37_deep_audit_test.dart` |
| **BDK-R37-06** | **P2** | 브랜딩 일관성·CSP SHA-256·SDK 미러 | `hosting/bodock/index.html:155` `"Bo-dock 스토어"`, `hosting/bdm/index.html:7` `<title>` `"Bo-dock"` 잔존 표기. | `"Bodock 스토어"` / `"Bodock"`으로 통일. `hosting/bodock/_headers`·`hosting/bdm/_headers` 8개 인라인 `<style>`/`<script>` CSP SHA-256 해시 일치 및 `sdk/bodock-sdk/bodock-cli.mjs` ↔ `hosting/bodock/sdk/bodock-cli.mjs` 바이트 동일성 검증. | `tools/installer_tests/test_round37_deep_audit.mjs` |
| **BDK-R37-07** | **P2** | 스토어 200% DPI / 협폭·Bento 위젯 UX | 200% DPI(1368×912)·`<560px` 협폭에서 스토어 헤더/카드/권한칩/오류 재시도 부족; Bento 위젯(CloudDock·TaskDock·EatDock·TimetableDock) 텍스트 스케일 및 오류 재시도·최대 교시 표시 제한. | 스토어 `<560px`/`<520px` 반응형 브레이크포인트, `textScaler` 반영 빠른 탐색 높이, 권한 `Wrap`, 시스템 모듈 헤더 `Expanded`, 온라인 오류 재시도 버튼(`Key('bodock_store_error_retry_button')`); CloudDock `ConstrainedBox`, TaskDock `_loadError`+재시도+스케일 행, EatDock 스케일 라인, TimetableDock `maxFit` 10교시 확장. | `bodock_r37_deep_audit_test.dart`, `bodock_r37_class_ux_test.dart` |
| **BDK-R37-08** | **P0** | 스토어 빠른 탐색 선반 중복 카드 (R36-01 1줄 회귀) | 실기 11차(Sp10) 확인: `bodock_store_view.dart:2286`이 `_buildQuickExploreSection(baseVisible)`로 전체 목록을 전달해 `quickExploreShownIds`(`quickExplorePool` 기준)로 하단 목록에서 제외된 기설치 모듈(EatDock·MemoDock 등)이 상단 빠른 탐색 선반에 그대로 중복 노출됨. | `bodock_store_view.dart:2286`을 `_buildQuickExploreSection(quickExplorePool)`로 수정. | `bodock_r37_deep_audit_test.dart` (기설치 모듈 선반+하단 목록 중복 0건 검증) |

---

## 2. 실기 10차·11차 재현 판정 및 R36-16 거짓 통과 사유

### 2.1 실기 10차 (클린 설치 `TimetableDock` 누락)
- **재현 여부**: **R36 exe(`f94e305e`)에서 코드 경로상 100% 재현됨**.
- **원인**: `hosting/bodock/store/registry.json`에는 `timetable`(`tier: "system"`, `required: true`, `hasUi: false`, `entryLibrary: "package:timetable/main.dart"`, 표시명 `TimetableDock (v2.0.0)`)이 존재했으나, 커널의 `requiredSystemModuleIds`와 `_ensureCoreSystemServicesRegistered()`에서 누락되어 클린 설치 22개 목록에 포함되지 않았다. 또한 `apps/bodock_class/lib/screens/home_screen.dart`의 `buildClassroomAutoWidgetSpecs()`가 `mod.isService`를 일괄 스킵해 설령 서비스로 등록되더라도 Bento 8×6 위젯 스펙에서 제외되는 구조였다.
- **조치**: `timetable`을 필수 시스템 모듈·코어 시스템 서비스에 추가하고 `buildClassroomAutoWidgetSpecs()`가 canonical `timetable`/`timetabledock` 서비스를 허용하도록 수정하여 15×9 Bento(ClockDock 6×3@(0,0), TaskDock 5×3@(6,0), CloudDock 4×3@(11,0), TimetableDock 8×6@(0,3), EatDock 7×6@(8,3), 겹침 0, 135/135 셀)를 복원했다.

### 2.2 실기 11차 (Sp10, R36 exe `f94e305e` 업그레이드 설치 시 `files-core`/`pen-tools`/`scheduler` `[설치]` 노출) & R36-16 거짓 통과 사유
- **재현 여부**: **R36 exe(`f94e305e`)에서 코드 경로상 100% 재현됨**.
- **원인**: `packages/bodock_kernel/lib/src/runtime/bodock_module_view.dart:133`의 `_delegateToWebViewSysMod()`는 아래와 같이 `webview`가 미설치일 때만 `ensureWebViewHostSystemModuleOnce()`를 호출했다.
  - 기존 설치(업그레이드 환경)에는 이미 `second-layer`(=`webview`)가 설치되어 `resolveInstalledModuleId('webview') != null`이므로 `ensureWebViewHostSystemModuleOnce()`가 **아예 호출되지 않았다**.
  - R36에서 `_ensureCoreSystemServicesRegistered()`를 `ensureWebViewHostSystemModuleOnce()` 내부 조기 `return` 앞으로 옮겼더라도, 함수 자체가 호출되지 않아 `files-core`·`pen-tools`·`scheduler`가 등록되지 않았다.
- **R36-16 단위테스트 거짓 통과 사유**: `packages/bodock_kernel/test/bodock_r36_deep_audit_test.dart:317`의 테스트가 실제 앱 기동/`BodockModuleView` 경로를 타지 않고 `await manager.ensureWebViewHostSystemModuleOnce()`를 **직접 호출**했기 때문에, 업그레이드 환경에서 호출부가 건너뛰어지는 결함을 검출하지 못하고 통과했다.
- **조치**:
  1. `ensureCoreSystemServicesRegistered()`를 `loadLocalState()`, `loadLocalStateForSubWindow()`, `installRequiredSystemModules()`(오프라인 catch 포함), `ensureWebViewHostSystemModuleOnce()`, 그리고 `_delegateToWebViewSysMod()`의 `webviewSysId == null` 분기 **이전**에서 무조건 1회 idempotent 실행되도록 수정.
  2. `second-layer`/`webview`가 이미 설치된 기존 상태를 EVC `BodockAbSlotStore`에 시드한 뒤 실제 `BodockModuleView`를 마운트해 `_delegateToWebViewSysMod` 경로로 진입하는 실제 앱 경로 회귀 테스트를 `bodock_r37_deep_audit_test.dart`에 추가.

### 2.3 실기 11차 추가 확인 (BDK-R36-01 1줄 회귀 → `BDK-R37-08`)
- `bodock_store_view.dart:2286`이 `_buildQuickExploreSection(baseVisible)`로 전체 목록을 넘겨 기설치 모듈이 빠른 탐색 선반과 하단 목록 양쪽에 중복 노출되는 1줄 버그를 `_buildQuickExploreSection(quickExplorePool)`로 수정하고 회귀 테스트를 추가했다.

---

## 3. `hosting/bodock/store/registry.json` 시스템 모듈 15종 전수 교차 검증

| # | Module ID | `required` | `hasUi` | 충족/등록 경로 | 상태 |
|---|---|---|---|---|---|
| 1 | `auth` | `true` | `false` | `requiredSystemModuleIds` / sysmod (`sys-auth`) | 충족 |
| 2 | `class-messaging` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 3 | `cloud-core` | `true` | `false` | `requiredSystemModuleIds` / canonical alias (`sys-rtdb`) | 충족 |
| 4 | `files-core` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 5 | `neis` | `true` | `false` | `requiredSystemModuleIds` / sysmod (`sys-neis`) | 충족 |
| 6 | `office-overlay` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 7 | `pdf-viewer` | `true` | `true` | `requiredSystemModuleIds` / sysmod | 충족 |
| 8 | `pen-tools` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 9 | `scheduler` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 10 | `school` | `true` | `false` | `requiredSystemModuleIds` / sysmod | 충족 |
| 11 | `store` | `true` | `true` | `requiredSystemModuleIds` / sysmod | 충족 |
| 12 | `tbp-viewer` | `true` | `false` | `_ensureCoreSystemServicesRegistered()` | 충족 |
| 13 | `timetable` | `true` | `false` | `requiredSystemModuleIds` + `_ensureCoreSystemServicesRegistered()` (R37 추가) | **충족 (R37)** |
| 14 | `webview` | `true` | `false` | `requiredSystemModuleIds` / sysmod (`second-layer`) | 충족 |
| 15 | `oobe` | `false` | `true` | `pending: true` — 의도적 부트스트랩 제외 | 의도적 제외 |

- 결과: `required: true` 14종 **14/14 전수 충족**, `oobe`(`required: false, pending: true`)만 의도적 제외.

---

## 4. 불변 규칙·무결성·테스트 검증 결과

- **금지 파일 변경 0건**: `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/` 변경 없음.
- **SDK 미러 바이트 동일성**: `sdk/bodock-sdk/bodock-cli.mjs` ↔ `hosting/bodock/sdk/bodock-cli.mjs` 동일 (`40,012` bytes, SHA-256 `54199916ba8e537a8399108f10fe762eaa072af1f0aa135adb9dec23b7990e20`).
- **CSP SHA-256 해시 일치**: `hosting/bodock/_headers` (style 3개, script 2개) 및 `hosting/bdm/_headers` (style 1개, script 2개) 총 8개 해시 전부 HTML 인라인 블록과 100% 일치.
- **로컬 검증 결과**:
  - `dart analyze` (`packages/bodock_module_sdk`, `packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_standalone`): **0 errors / 0 warnings**
  - Node 인스톨러/랜딩/SSO/R37 테스트 (12개 파일): **52/52 PASS**
  - Cloud Functions 테스트 (`npm --prefix functions test` + `round35`~`round37`): **31/31 + 8/8 PASS**
  - Python 로컬 브리지·정적 검증 (`tools/installer_tests/test_local_bridge_and_static.py`): **13/13 PASS**
  - `bash -n hosting/install/install.sh`: PASS
  - 전체 Flutter 테스트 스위트 및 Windows 빌드 검증: GitHub Actions CI 5/5 잡으로 최종 확인.
