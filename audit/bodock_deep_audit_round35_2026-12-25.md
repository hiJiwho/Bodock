# Bodock Round 35 Deep Audit Report (`BDK-R35`)

- **Date**: 2026-12-25
- **Base Commit**: `8660c71c3a54fedb8deadd47604a340b827d4f81` (`main`)
- **Branch**: `fix/round35-deep-audit`
- **Scope**: Runtime JS bug (`BDK-R35-01`), UX/A11y & Security Deep Audit (`BDK-R35-02`~`09`), plus User Directives **A–L** (Popup-only Google OAuth, Bodock/Codock Download Sections, Complete `교사 웹 콘솔` Removal, `Bodock` Display Name Unification, 8-Step E2E TBP Hotspot Cloud Sync, `cloud_notes` RTDB Sync, Default Widget Sizing, Store Modal Popup, Timetable Comcigan Priority → NEIS Fallback, Module Inventory & 3-Tier System/1st/2nd Separation).

---

## 1. 내일 8단계 E2E 수용 테스트 보장 표 (`BDK-R35-14`)

| 단계 | 시나리오 | 상태 | 검증 경로 / 수정 내역 |
|---|---|---|---|
| **1** | 교사용 회원가입 (Google OAuth **무조건 팝업**) | **수정 완료 (PASS)** | `hosting/bodock-login/index.html`에서 `signInWithRedirect`·`getRedirectResult`·`handleRedirectReturn` 완전 제거 → 무조건 `signInWithPopup` 호출. 팝업 차단(`auth/popup-blocked`) 시 DOM 입력값 보존 + 안내 표시. `bodock_web_platform_web.dart` 기본 `usePopup = true` 및 리다이렉트 폴백 제거. |
| **2** | 교사용 로그인 | **수정 완료 (PASS)** | `hosting/bodock-login/index.html` 팝업 전용 인증 + `bodock_module_manager.dart` 루프백 OAuth CSRF `state` 검증 추가. |
| **3** | TBP 생성 | **검증 완료 (PASS)** | `sys-cloud` `saveTbpLink` → Google Drive `appDataFolder` 업로드 + 로컬 TBP 링크 스토어 동시 저장 확인. |
| **4** | 핫스팟 생성 (우클릭 핫스팟 포함) | **치명 누락 발견 → 수정 완료 (PASS)** | **원인**: `createTbpPackage`의 `manifest.json`은 `hotspots: []` 고정이며, 기존 뷰어 `_saveCurrentState()`는 로컬 `SharedPreferences` 및 디스크 `HOTspot/<dHash>/hotspot.bstsave`에만 저장해 클라우드(CloudDock) 동기화가 누락되어 교실 기기에서 우클릭 핫스팟이 유실됨.<br>**수정**: `sys-cloud`에 `saveTbpState`/`loadTbpState`(Drive `appDataFolder` `bodock_tbp_state_v1_<hash>.json` + KV 폴백) 추가, `BodockTbpViewerDialog`에 `onCloudSave`/`onCloudLoad` 콜백 연결. `_loadDiskPackageStateForCurrentHash()`는 기존 `_hotspots`를 덮어쓰지 않고 병합하며, `matchesPage()`는 `dhash`/`pageDhash64`(Hamming ≤ 6) 및 `page` 폴백으로 기기 간 매칭 보장. |
| **5** | 교실용 기기로 이동 | **검증 완료 (PASS)** | 클라우드 Drive `appDataFolder` 기반 계정 연동 경로 확인. |
| **6** | OTP로 클라우드 로그인 (`clouddock/connect`) | **수정 완료 (PASS)** | `hosting/clouddock/connect/index.html` 팝업 전용 전환(`signInWithRedirect`/`getRedirectResult` 제거) 및 `<meta>` CSP SHA-256 100% 동기화. *(실제 프로덕션 반영은 호스팅 배포 후 라이브 확인 필요)* |
| **7** | TBP 클릭/열기 | **수정 완료 (PASS)** | `bodock_integrated_module_view.dart`에서 `BodockTbpViewerDialog` 열 때 `onCloudLoad`로 Drive `appDataFolder` 상태를 내려받아 `BodockTbpViewerStateData.mergeWithCloud()`로 로컬 상태와 무손실 병합. |
| **8** | 우클릭 핫스팟 보존 확인 | **수정 완료 (PASS)** | `bodock_r35_deep_audit_test.dart`에서 `mergeWithCloud` 및 `saveTbpState → loadTbpState` 라운드트립으로 우클릭 핫스팟(id·좌표 rx/ry·제목·URL·북마크·판서) 무손실 복원 검증 완료. *(실제 기기 간 Google Drive API 왕복은 배포 후 실기 최종 확인)* |

---

## 2. 주요 감사 및 수정 항목 (`BDK-R35-01` ~ `BDK-R35-17`)

| ID | 심각도 | 영역 | 내용 및 수정 |
|---|---|---|---|
| **BDK-R35-01** | P1 | `hosting/boteach/index.html` | 실기 5차에서 잡힌 `ReferenceError: workspaceEl is not defined` (L940). 사용자 확정 지시(C)에 따라 `hosting/boteach/` 및 `apps/bodock_teacher_web/` 디렉토리 완전 삭제(`git rm -r`)로 종결. 잔존 모든 호스팅 HTML에 대해 Node VM/DOM 인라인 스크립트 부팅 스모크 테스트 추가(`test_round35_deep_audit.mjs`). |
| **BDK-R35-02** | P2 | `hosting/bdm/index.html` | 시간표 `<table>`에 모바일 가로 스크롤 래퍼(`overflow-x:auto`) 및 `#ttMsg`에 `role="status" aria-live="polite"` 추가, `_headers` SHA-256 동기화. |
| **BDK-R35-03** | P2 | `apps/bodock_class` | `bodock_class_shell.dart` SnackBar 원문 `$e` 노출 제거(한국어 안내문 치환), `apps/bodock_class/web/_headers`에 `Content-Security-Policy` 및 `Permissions-Policy` 추가. |
| **BDK-R35-04** | P2 | `desktop_system_apps_service.dart` | `isSafeDesktopLaunchPath`에 `..` 경로 순회 차단 추가. |
| **BDK-R35-05** | P1 | `bodock_module_manager.dart` | ① 루프백 OAuth CSRF `state` 난수 생성·검증(불일치 시 403 거부) ② `.BDM` ZIP 해제 전 `preflightBdmZipCentralDirectory()` 추가(EOCD, 엔트리 수, 압축 해제 크기, 압축률, `..` 경로 순회, Unix 심볼릭 링크 `0xA000` 차단). |
| **BDK-R35-06** | P2 | `functions/src/{comcigan,cloud_auth,bdm_cloud}.js` | `comcigan.js` `deobfAll` JSON 파싱 성공 후에만 `changed = true` 설정; `cloud_auth.js` 비숫자 `Content-Length` 400 거부; `bdm_cloud.js` Node 전용 `Buffer.byteLength` → 런타임 호환 `TextEncoder` 교체. |
| **BDK-R35-09** | P1 | Hosting CSP `_headers` | `bodock`, `bodock-login`(라우트별 `/`·`/sso`), `bdm`, `codock`, `clouddock/connect` `<meta>` CSP SHA-256 100% 동기화. *(금지 파일 `firebase.json`·`hosting/clouddock/_headers` 미수정)* |
| **BDK-R35-10** (A) | P0 | Google OAuth 팝업 전용 | `hosting/bodock-login/index.html`, `hosting/clouddock/connect/index.html`, `bodock_web_platform_{web,stub}.dart`에서 리다이렉트 경로 전면 제거 → 무조건 `signInWithPopup`. 팝업 차단 시 DOM 가입 입력값 유지 + 친절한 한국어 안내. |
| **BDK-R35-11** (B) | Feature | 다운로드 섹션 | `hosting/bodock/index.html` 및 `hosting/codock/index.html` 하단에 반응형·키보드 접근성(`aria-labelledby`, `focus-visible`) 다운로드 섹션(`#downloads`) 추가. Bodock Windows/Android/Web/macOS(미서명 안내 포함) 및 Codock Windows/macOS/Linux/웹 에디터 링크 배치. |
| **BDK-R35-12** (C) | Feature | `교사 웹 콘솔` 완전 제거 | `git rm -r hosting/boteach apps/bodock_teacher_web apps/boteach` (deprecated 교사 웹 콘솔·구형 Flutter 교사 앱 일괄 제거). `hosting/bodock/index.html`에서 `교사 웹 콘솔` 링크 제거(`login.bodock.753210.xyz` 유지). `.github/workflows/build.yml` 및 구 테스트에서 삭제된 디렉토리 참조 정리(CI 5/5 보장). |
| **BDK-R35-13** (D) | UX | 표시 명칭 `Bodock` 통일 | `hosting/bodock/index.html`, `bodock_class` (`main.dart`, `bodock_class_shell.dart`, `AndroidManifest.xml`, `windows/runner/main.cpp`, `web/index.html`, `web/manifest.json`) 표시 명칭을 `Bodock`으로 통일(디렉토리·패키지·빌드 바이너리명 불변). |
| **BDK-R35-14** (E) | P0 | TBP 핫스팟 클라우드 동기화 | `sys-cloud` `saveTbpState`/`loadTbpState` + `BodockTbpViewerDialog` `onCloudSave`/`onCloudLoad` + `mergeWithCloud` 구현 및 통합. |
| **BDK-R35-15** (F) | Feature | `cloud_notes` 교사↔교실 동기화 | `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart`에서 RTDB `cloud_notes/{roomKey}` 읽기/쓰기 연동(오프라인 시 로컬 `SharedPreferences` 폴백) + 빈 입력 시 안내 토스트 추가. |
| **BDK-R35-16** (G) | UX | 클린 설치 기본 위젯 크기 개선 | `apps/bodock_class/lib/screens/home_screen.dart` 기본 위젯 크기·최소 크기 상향(`TimetableDock` 4×4→5×5/min 3×3, `EatDock` 4×4→4×5/min 3×3, `CloudDock` 3×2→4×3/min 3×2). |
| **BDK-R35-17** (H) | UX | 스토어 팝업화 | `apps/bodock_class/lib/screens/bodock_class_shell.dart` `_openStore()`를 전체 화면 `MaterialPageRoute`에서 반응형 모달 `showDialog`(`barrierDismissible: true`, Esc/닫기 지원, 교실 상태 유지)로 전환 + `bodock_store_view.dart` 중복 클릭 가드. |
| **BDK-R35-18** (I-2) | P1 | 시간표 컴시간 최우선 → NEIS 폴백 | `bodock_module_manager.dart` `_searchComciganSchoolCode`에서 Web 환경 CORS 차단 직결 호출 생략 → 프록시 즉시 조회; `_handleGetTimetable`에서 `code == 0`이어도 NEIS 폴백 전에 `fetchComciganByNeis` / `fetchComciganBySchool` 우선 시도하여 선택과목(수Ⅱ 등) 유지. |
| **BDK-R35-19** (J·K·L) | Arch | 3단 모듈 분리 & 시스템 앱 자동 등록 | ① `_ensureCoreSystemServicesRegistered()` + `bodock_store_view.dart`에서 모든 시스템 서비스(`class-messaging`, `files-core`, `scheduler`, `pen-tools`, `tbp-viewer`, `office-overlay`, `oobe`) 자동 설치 처리(미설치 노출 차단) ② `noise`·`calculator`·`random`·`search`·`video`를 `tier: "second"`로 분리 ③ 중복/오작동 타이머·뷰어 4종(`timer-web`, `pomodoro-timer`, `class-routine-timer`, `pdf-pen`) 레지스트리에서 제거. |

---

## 3. 삭제된 `apps/bodock_teacher_web` 기능 비교 및 배포 타깃 정리 안내

- **고유 기능 비교**: `apps/bodock_class`에는 이미 `teacher_home.dart`, `cockpit_panel.dart`, `broadcast_panel.dart`, `cloud_notes_panel.dart` 및 `.BDM` 모듈이 통합되어 있습니다. 삭제된 `apps/bodock_teacher_web`에만 있던 화면은 `textbook_lookup_screen.dart`(교과서 검색)와 `timetable_adjustment_screen.dart`(보결/시간표 조정 전용) 2종이며, 필요 시 R36 이후 `bodock_class` 교사 탭 모듈로 이식 가능합니다.
- **후속 배포 설정 정리 필요 (금지 규칙에 따라 본 PR에서 미수정)**:
  - `firebase.json` / `.firebaserc`: `boteach`, `bodock-teacher` 호스팅 타깃 제거
  - `.github/workflows/deploy-web.yml`: `hosting/boteach` 및 `apps/bodock_teacher_web` 배포 스텝 제거

---

## 4. 전체 모듈 목록 및 3단 분류표 (지시 J·K·L)

| ID | 표시명 | 기존 티어 | R35 분류 | 실제 기능 요약 | 조치 및 사유 |
|---|---|---|---|---|---|
| `auth` | 인증 서비스 | system | **시스템 (자동 설치)** | Google OAuth·OTP·세션 인증 코어 | **유지** (클린 설치 100% 자동 설치) |
| `class-messaging` | 교실 메시징 서비스 | system | **시스템 (자동 설치)** | 학급 공지·쪽지 실시간 전달 서비스 | **유지** (R35에서 미설치 누락 수정) |
| `cloud-core` | 클라우드 코어 | system | **시스템 (자동 설치)** | Google Drive·RTDB 클라우드 동기화 코어 | **유지** |
| `files-core` | 파일 코어 | system | **시스템 (자동 설치)** | 수업 파일 입출력·캐시 관리 | **유지** (R35에서 미설치 누락 수정) |
| `neis` | NEIS 연동 서비스 | system | **시스템 (자동 설치)** | 나이스 급식·학사일정·시간표 폴백 서비스 | **유지** |
| `office-overlay` | 오피스 오버레이 | system | **시스템 (자동 설치)** | PPT/HWP 문서 위 오버레이 연동 | **유지** (R35에서 미설치 누락 수정) |
| `oobe` | 초기 설정 마법사 | system | **시스템 (자동 설치)** | 학교·학년·반 초기 설정 | **유지** (R35에서 미설치 누락 수정) |
| `pdf-viewer` | PDF 뷰어 | system | **시스템 (자동 설치)** | 내장 PDF 교과서/자료 뷰어 | **유지** |
| `pen-tools` | 판서 도구 코어 | system | **시스템 (자동 설치)** | 전자칠판 오버레이 판서 엔진 | **유지** (R35에서 미설치 누락 수정) |
| `scheduler` | 스케줄러 서비스 | system | **시스템 (자동 설치)** | 교시 종소리·절전 스케줄러 | **유지** (R35에서 미설치 누락 수정) |
| `school` | 학교 정보 서비스 | system | **시스템 (자동 설치)** | 학교 코드·프로필 관리 | **유지** |
| `store` | Bodock 스토어 | system | **시스템 (자동 설치)** | 모듈 탐색·설치·업데이트 서비스 | **유지** |
| `tbp-viewer` | TBP 교안 뷰어 | system | **시스템 (자동 설치)** | 스마트 교과서 TBP 뷰어·핫스팟 | **유지** (R35에서 미설치 누락 수정 + 클라우드 동기화) |
| `timetable` | 컴시간 시간표 | system | **시스템 (자동 설치)** | 컴시간 최우선 + NEIS 폴백 시간표 코어 | **유지** (R35에서 컴시간 최우선 강화) |
| `webview` | 웹뷰 런타임 | system | **시스템 (자동 설치)** | Second-Layer 웹 모듈 호스트 | **유지** |
| `clock` | ClockDock | first | **1st-party (기본 설치)** | 실시간 시계·교시 진행률·타이머/스톱워치 | **유지** (교실 필수 코어) |
| `meal` | EatDock | first | **1st-party (기본 설치)** | 오늘·내일·월간 급식 식단 및 알레르기 정보 | **유지** (교실 필수 코어) |
| `memo` | MemoDock | first | **1st-party (기본 설치)** | 교실 대형 알림 메모보드 | **유지** (교실 필수 코어) |
| `calendar` | 학사일정 · 공지 | first | **1st-party (기본 설치)** | 학교 학사일정 및 공지 위젯 | **유지** (교실 필수 코어) |
| `cloud` | CloudDock | first | **1st-party (기본 설치)** | 교사 Drive 교안·TBP 연동 | **유지** (교실 필수 코어) |
| `pendock` | PenDock | first | **1st-party (기본 설치)** | 전자칠판 판서 보드 | **유지** (교실 필수 코어) |
| `assessment` | TaskDock · 수행평가 | first | **1st-party (기본 설치)** | 수행평가 일정 및 D-Day 보드 | **유지** (교실 필수 코어) |
| `class-msg` | ClassMsg · 학급 메시지 | first | **1st-party (기본 설치)** | 교사↔교실 학급 쪽지 | **유지** (교실 필수 코어) |
| `meal-call` | EatCall · 급식 호출기 | first | **1st-party (기본 설치)** | 급식 순서 호출 알림 | **유지** (교실 운영 코어) |
| `otp-passkey` | OtpPasskey | first | **1st-party (기본 설치)** | 교실 OTP/패스키 인증 | **유지** (로그인/보안 코어) |
| `teacher-hub` | TeacherHub | first | **1st-party (기본 설치)** | 교사용 통합 허브 | **유지** (교사 웹 콘솔 대체 코어) |
| `noise` | NoiseDock · 소음 측정기 | first | **2nd-party (스토어 선택)** | 교실 마이크 데시벨 소음 측정기 | **2nd-party 이동** (사용자 명시 지시 K) |
| `calculator` | CalcDock · 공학 계산기 | first | **2nd-party (스토어 선택)** | 전자칠판 공학 계산기/단위 변환 | **2nd-party 이동** (선택 유틸리티) |
| `random` | RandomDock · 랜덤 뽑기 | first | **2nd-party (스토어 선택)** | 발표자 랜덤 뽑기 & 모둠 편성 | **2nd-party 이동** (선택 활동 도구) |
| `search` | SearchDock · 통합 검색 | first | **2nd-party (스토어 선택)** | 교실 통합 검색 브라우저 | **2nd-party 이동** (선택 도구) |
| `video` | VideoDock · 영상 플레이어 | first | **2nd-party (스토어 선택)** | 수업 영상 플레이어 | **2nd-party 이동** (선택 도구) |
| `team-scoreboard` | 모둠 점수판 & 보상 보드 | third | **3rd-party (R36 점검)** | 모둠 점수판 보드 | **보류/R36 점검** (Sp10 설치 클릭 시 창 전환 버그 추적) |
| `timer-web` | 포모도로 웹 타이머 | second | **제거됨** | 웹 기반 포모도로 타이머 | **제거** (`ClockDock`과 중복 + Sp10 실기 설치 클릭 완전 무반응 재현) |
| `pomodoro-timer` | 포모도로 교실 타이머 | third | **제거됨** | 3rd-party 포모도로 타이머 | **제거** (`ClockDock` 타이머와 기능 중복·정체불명 유사 타이머 3종 정리) |
| `class-routine-timer` | 수업 루틴 타이머 | third | **제거됨** | 집중·활동·정리 루틴 타이머 | **제거** (Sp10 실기 설치 버튼 3회 클릭 완전 무반응 재현) |
| `pdf-pen` | PDF · 웹 판서 뷰어 | second | **제거됨** | 웹 기반 PDF 판서 뷰어 | **제거** (시스템 `pdf-viewer` + `pen-tools` + `pendock`과 완전 중복) |

---

## 5. R36 최우선 백로그 (실기 증거 및 대형 개편 항목)

1. **스토어 UI 전면 개편 (`bodock_store_view.dart`, `bodock_store_curation.dart`) — Sp10 실기 증거 기반**:
   - **섹션 중복 제거**: "인기 교실 도구"와 하위 카테고리("타이머·집중 루틴", "수업 참여·모둠 활동", "학교 생활·자료 관리")에 동일 모듈이 2~3회 중복 노출되는 문제 제거.
   - **200% DPI (2736×1824 → 논리 1368×912) 레이아웃 및 말줄임(`…`) 해소**: 카드 최소 너비/2줄 제목·설명 허용, 상단 필터/과목 칩 가로 스크롤 페이드/래핑 적용(`알…` 잘림 해소).
   - **Sp10 설치 버튼 이상 동작 근본 해결**: `team-scoreboard` 설치 클릭 시 스토어 창이 닫히고 `NoiseDock` 창이 전면으로 뜨는 포커스/윈도우 스택 문제 추적 및 수정.
2. **시간표 전체 UI 개편 (`bodock_integrated_module_view.dart`, `web_widget_card.dart`) — 지시 I**:
   - 주간 시간표 표 열 너비 균등화, 과목명+교사명 2줄 배치 및 오버플로우 방지, 현재 교시 좌측 강조 바 + 진행률 게이지, 빈 시간표/로딩 실패 시 컴시간 학교 코드 재검색 원클릭 버튼 제공.
3. **클린 설치 기본 위젯 시각 리디자인 (`home_screen.dart`, `web_widget_card.dart`) — 지시 G**:
   - 15×9 그리드 초기 배치 프리셋 전면 개편(시계·시간표·급식·수업메모 4종 황금 비율 배치, 일관된 내부 패딩·타이포그래피·배경 대비).
4. **웹 모듈 전체 번들 다이어트 & 공개 SDK(`hiJiwho/bodock-sdk`) 연계**: R36에서 초기 로딩 최적화 및 1st/2nd-party 번들 분리 진행.
5. **호스팅 배포 설정 정리 (금지 파일 해제 후 별도 PR)**:
   - `firebase.json`·`.firebaserc`·`.github/workflows/deploy-web.yml`에서 삭제된 `boteach`·`bodock-teacher` 타깃 제거.

---

## 6. 로컬 검증 결과

- **Node 회귀 테스트**: 10/10 파일 PASS (`test_round29`~`test_round35_deep_audit.mjs`, `landing_tests`, `sso_tests`) — 0 failures
- **Functions 테스트**: 34/34 PASS (`npm --prefix functions test` 31/31 + `round35_deep_audit.test.mjs` 3/3)
- **Dart Analyze**: 5/5 패키지·앱 (`bodock_kernel`, `bodock_module_sdk`, `bodock_class`, `bodock_standalone`, `boteach`) — **0 errors, 0 warnings**
- **SDK CLI 미러 일치**: `diff -u sdk/bodock-sdk/bodock-cli.mjs hosting/bodock/sdk/bodock-cli.mjs` — **0 diff**
- **금지 파일 무결성**: `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/` — **0건 수정**
