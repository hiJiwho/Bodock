# Bo-dock 앱·웹 전 영역 심층 분석 및 모듈 전수 검증 보고서 (Track U)

- 기준 커밋: `main` `9de3a9bf` (2026-12-21)
- 대상 범위: `apps/bodock_class`, `apps/bodock_tools`, `apps/boteach`, `apps/bodock_teacher_web`, `packages/bodock_kernel`, `hosting/*`, `hosting/bdo/modules/*.bodock` (83개), `hosting/bdo/sysmod/*.bodock` (16개), `database.rules.json`

## 1. 대청소 실기 결함(T1~T10) 및 U-1/U-2 수정 내역

| 항목 | 심각도 | 원인 | 수정 파일 | 회귀 테스트 |
|---|---|---|---|---|
| T1 / T1b 스토어 필터 초기화·빈 문구 | 중 | `hasActiveTag`가 `_favoritesOnly` 등을 포함하는데 `_selectedTagId!` 강제 언래핑으로 `Null check` 크래시 발생 및 활성 필터 문구 누락 | `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` | `bodock_track_u_regressions_test.dart` |
| T2 `.web.BDM` 랜딩페이지 폴백 | 높음 | `extractInlineHtmlFromWebBdmBytes` 호출 시 `manifest.entry` 미전달, 평문 JSON `.web.BDM` 미파싱, `.web.BDM` 아카이브 URL이 런타임 `url`로 복사, 빈 HTML 시 `BodockDomains.portalBaseUrl`로 무음 폴백 | `bodock_module_manager.dart`, `bodock_module_view.dart` | `bodock_track_u_regressions_test.dart` |
| T3 / T3b MemoDock 갱신 및 탭 반응 | 중 | 프로세스 간 `SharedPreferences` 변경 시 `kvChanges` 미발행(서브윈도우 종료/복귀·웹 팝업 종료), `Material(transparency)` 위 불투명 `Container` 및 위젯 모드 `autofocus: true` | `bodock_syscalls.dart`, `bodock_module_manager.dart`, `bodock_module_launcher.dart`, `bodock_memo_panel.dart`, `bodock_class_shell.dart`, `bodock_module_view.dart` | `bodock_track_u_regressions_test.dart` |
| T4 TBP 뷰어 쪽수 동기화·버튼·레이아웃 | 높음 | `_onDhashDetected`에서 `hashParsedPage ?? explicitPage` 역순 우선순위, `TOC_EXCLUDE_SEL`에 `nav` 포함, `stepRes === false` 미검사, 색 선택 시 `_inputMode` 미동기화, `LayoutBuilder` 내 동기 줌 적용 | `bodock_tbp_viewer_dialog.dart`, `bodock_tbp_dhash_engine.dart` | `bodock_track_u_regressions_test.dart` |
| T5 학사일정 NEIS 0건 | 중 | `_handleGetSchedule`에서 NEIS `RESULT.CODE`(`ERROR-*`) 미검사 및 빈 결과 캐시 오염, `year`/`month` 미지원, `BodockSyscalls` `getSchedule` 폴백 누락, 패널 에러 미표시 | `bodock_module_manager.dart`, `bodock_syscalls.dart`, `bodock_academic_calendar_panel.dart` | `bodock_track_u_regressions_test.dart` |
| T6 SearchDock 빠른 실행 무반응 | 중 | `BodockModuleSubWindowApp`에서 `BodockModuleManager()` 생성 시 `syscalls.onOpenModule` 미연결 | `bodock_module_sub_window_app.dart` | `bodock_track_u_regressions_test.dart` |
| T7 스낵바 40분+ 미소멸 | 경미 | Flutter 3.50 `SnackBar`에서 `action != null`이면 `persist` 기본값이 `true`가 되어 `duration` 무시 | `home_screen.dart`, `bodock_store_view.dart`, `bodock_clock_timer_panel.dart`, `bodock_oobe_fallback.dart` | `bodock_track_u_regressions_test.dart` |
| T8 Win32 첫 클릭·타이틀바 X 히트영역 | 중 | `EnsureWindowInputReady`가 활성 `FLUTTERVIEW` 캡처 해제, `EnumChildProc` 무조건 `SWP_FRAMECHANGED`, 비동기 `WM_CANCELMODE` 경합, `bodock_tools` `WM_ACTIVATE` `return 0`, 타이틀바 닫기 버튼 46x40 및 20px 패딩 안쪽 배치 | `apps/bodock_class/windows/runner/flutter_window.cpp`, `apps/bodock_tools/windows/runner/win32_window.cpp`, `bodock_custom_title_bar.dart`, `bodock_module_view.dart` | `bodock_track_u_regressions_test.dart`, `bodock_track_u_hosting_and_modules_test.dart` |
| T10 / U-2 호스팅 파비콘·HTML 위생 | 경미 | `hosting/*` 전체 `favicon.ico` 부재(404), `bodock/favicon.png` 누락, 15개 HTML `<link rel="icon">` 누락, 리터럴 백틱·`rel="noopener noreferrer"`·`aria-label`·`lang="ko"` 보완 | `hosting/*/favicon.ico`, `hosting/bodock/favicon.png`, `hosting/**/*.html` | `bodock_track_u_hosting_and_modules_test.dart` |
| U-1 앱 정적·런타임 결함 | 중~높음 | `teacherdock`→`teacher-hub` 별칭 불일치, `bodock_tools` 글로벌 에러 핸들러 누락, `bodock_tools`/`boteach` 대소문자 구분 딥링크, `home_screen.dart` `sys-store` 사문화 분기 | `bodock_bdm_spec.dart`, `apps/bodock_tools/lib/main.dart`, `apps/boteach/lib/main.dart`, `apps/bodock_class/lib/screens/home_screen.dart` | `bodock_track_u_regressions_test.dart` |

## 2. 미수정 항목 및 사유

- **T9 (Firebase Hosting 수동 재배포)**: 수동 배포 동기화 작업으로 코드 변경 대상 아님.
- **`hosting/bdo/sysmod/registry.json` 버전 표기(`2.0.0` vs `0.7.1.0`) 및 미참조 `1.0.0` 아카이브 8개**: 8개 번들 `0.7.1.0` SHA-256이 레지스트리와 100% 일치하며 기존 클라이언트 자동업데이트 호환성 유지를 위해 현행 유지.
- **RTDB 보안 규칙(`database.rules.json`)**: 앱·웹 전체 경로 정합성 100% 일치 확인(보안 규칙 완화 없음).

## 3. `hosting/bdo/modules/*.bodock` 전수 검증 표 (83개 파일 · 29개 ID — 83/83 PASS)

| 모듈 ID | 파일 수 | 최신 버전 | entry | ui 파일 | 정적·런타임 결과 |
|---|---:|---|---|---|---|
| `mod-assessment` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-assessment-teacher` | 4 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-board-tools` | 4 | 1.2.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-calendardock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-canvadock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-clock` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-cloud` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-cloud-teacher` | 4 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-filesdock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-meal` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-mealcall-teacher` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-msgdock-teacher` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-noisedock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-pendock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-randomdock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-searchdock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-student` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-teacher` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-timetable` | 5 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-timetable-student` | 4 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-timetable-teacher` | 4 | 1.3.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `mod-usbdock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `mod-videodock` | 2 | 1.3.0 | `logic.js` | `main.rfwtxt` | PASS |
| `second-layer` | 1 | 1.0.0 | `logic.js` | `widget.rfwtxt`, `app.rfwtxt` | PASS |
| `sys-auth` | 1 | 1.0.0 | `service.js` | (headless) | PASS |
| `sys-drive` | 1 | 1.0.0 | `service.js` | (headless) | PASS |
| `sys-neis` | 1 | 1.0.0 | `service.js` | (headless) | PASS |
| `sys-rtdb` | 1 | 1.0.0 | `service.js` | (headless) | PASS |
| `sys-store` | 1 | 1.0.0 | `service.js` | (headless) | PASS |

## 4. `hosting/bdo/sysmod/*.bodock` 전수 검증 표 (16개 파일 — 16/16 PASS)

| sysmod ID | 버전 | entry | SHA-256 (`0.7.1.0` 레지스트리) | 문법·런타임 결과 |
|---|---|---|---|---|
| `second-layer` | `0.7.1.0` / `1.0.0` | `logic.js` | `0.7.1.0` 일치 | PASS |
| `sys-auth` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-drive` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-neis` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-pdf` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-rtdb` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-school` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
| `sys-store` | `0.7.1.0` / `1.0.0` | `service.js` | `0.7.1.0` 일치 | PASS |
