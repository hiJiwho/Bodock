# Bodock 심층 감사 및 UX 전면 개선 보고서 — Round 36 (`BDK-R36`)

- **감사 일자**: 2026-12-26
- **기준 브랜치 / 베이스 커밋**: `main@069f281e782fad058c7b04eb146af598aff3e363` (R35 PR #338 squash merge)
- **작업 브랜치**: `fix/round36-store-timetable-ux`
- **범위**: 스토어 UI/UX 전면 개선, 시간표 UI 및 컴시간→NEIS 폴백 보강(지시 I), 클린 설치 기본 Bento 위젯 배치 전면 개선(지시 G), Bodock 소개 페이지 SDK URL 복사 안내 및 `Bodock` 브랜드 통일, 웹 모듈 번들 다이어트 및 초기 로딩 최적화, R35 신규 보안/회귀 전수 감사(10-에이전트 병렬 교차 검증), 실기 8차·9차(Sp10) 발견 버그 즉시 반영.
- **참고(별도 정리 필요 — 금지 파일 미수정)**: `.github/workflows/deploy-web.yml` step 10/11은 삭제된 `apps/bodock_teacher_web`·`hosting/boteach` 타깃(`hosting:bodock-teacher,hosting:boteach`)을 참조해 실패 상태이므로, 사용자 승인 후 별도 PR에서 정리 필요.
- **참고(실기 배포 주의 — 라이브 배포 금지 유지)**: 실기 앱은 원격 `https://hijiwho.github.io/Bodock-store/registry.json`(2026-12-20 구버전)을 읽어 2nd-party 분리가 아직 미반영됨 → 별도 `Bodock-store` 레지스트리 갱신 필요.

---

## 1. 감사·개선 항목 요약 테이블 (`BDK-R36-xx`)

| ID | 심각도 | 영역 | 발견 내용 및 수정 요약 | 상태 |
|---|---|---|---|---|
| `BDK-R36-01` | P1 | 스토어 UI | 모듈 중복 카드(ClockDock·RandomDock·NoiseDock·PenDock·EatDock·MemoDock 등 인기 선반/하단 목록 중복) 제거 — 단일 카드 노출 원칙 적용(설치됨/업데이트 대기 모듈은 하단 관리 목록, 미설치 추천만 600px+ 빠른 탐색 선반) | 수정 완료 |
| `BDK-R36-02` | P1 | 스토어 UI | 200% DPI(논리 1368×912) 카드 제목/설명 `…` 잘림 및 상단 수업 목적 칩 우측 끝 `알…` 잘림 해결 — 600px+ `Wrap` 전환, 빠른 탐색 카드 `248×112` 확장(2줄 설명), 스토어 다이얼로그 최대 폭 `1140→1240` | 수정 완료 |
| `BDK-R36-03` | P1 | 스토어 UI | 평문 JSON `.web.BDM`(예: `timer-web.web.BDM`) 및 잘못된 `.BDM` 설치 실패 시 짧은 SnackBar 대신 원인·해결 단계·오류 복사가 포함된 영구 오류 다이얼로그(`bodock_store_bdm_error_dialog`) 표시 | 수정 완료 |
| `BDK-R36-04` | P1 | 스토어/포커스 | `모둠 점수판 & 보상 보드`(`team-scoreboard`) 클릭 시 스토어 창 소멸 및 `NoiseDock` 포커스 점프 수정 — `BodockModuleIds`에 `team-scoreboard`/`mod-team-scoreboard` → `scoreboard` 정식 매핑 및 `bodock_class_shell.dart`에서 모듈 실행 후 스토어 팝 순서 보정 | 수정 완료 |
| `BDK-R36-05` | P1 | 시간표 UI (지시 I) | 일간·주간 시간표를 리스트 인덱스가 아닌 명시적 `period`/`PERIO` 교시 번호로 인덱싱해 공강 시 뒤 교시가 위로 밀리는 버그 제거; 과목(`수2`)·교사명 2줄 구조화 셀, 560px 미만 가로 스크롤, 오늘 요일·현재 교시 하이라이트, 로딩/빈 상태/오류/부분 주간 상태 분리 및 `BodockSurfaceTokens` 통일 | 수정 완료 |
| `BDK-R36-06` | P1 | 시간표 백엔드 | `functions/src/comcigan.js`에서 `grade`(1..12)·`class`(1..60) 엄격 정수 검증(`INVALID_GRADE_CLASS`); `bodock_module_manager.dart`에서 컴시간 `fallback: true`/`degraded: true` 응답 시 NEIS 자동 폴백이 단락되지 않도록 보정 | 수정 완료 |
| `BDK-R36-07` | P1 | 클린 설치 위젯 (지시 G) | `home_screen.dart` `buildClassroomAutoWidgetSpecs`에 15×9 가로 Bento 그리드 명시 좌표 적용(중복 0, 135/135셀 100% 균형 채움, 200% DPI 1368×912 및 1920×1080 무겹침·무잘림) + `workspace_grid.dart` 카드 간 여백(12~16px) 확대 | 수정 완료 |
| `BDK-R36-08` | P2 | 호스팅/SDK 안내 | `hosting/bodock/index.html`에 `#sdk-guide` 카드(`https://github.com/hiJiwho/bodock-sdk` 안내 + 원클릭 `SDK URL 복사` 버튼 + `aria-live` 피드백) 추가 및 `hosting/bodock/_headers` CSP SHA-256 100% 동기화 | 수정 완료 |
| `BDK-R36-09` | P2 | 번들/로딩 성능 | 데드 에셋 `hosting/bdo/_deprecated/`(8파일, 22,022B)·중복 `hosting/bodock/sdk/bodock-sdk-v0.7.0.0.zip`(21,019B) 제거, `hosting/bdm/index.html` NEIS 급식 5분 캐시(`__bdmMealCache`) 및 `renderItems()`로 불필요 GET RTT 제거, `bodock_class_shell.dart` 초기 로딩 `Future.wait` 병렬화 | 수정 완료 |
| `BDK-R36-10` | P0 | RTDB/클라우드 노트 (`N1~N10`) | `cloud_notes_panel.dart` P0 페이로드 키 오류(`'data'`→`'value'`), 실패/권한차단 배너 표시, `updatedAt` LWW 병합+삭제 톰스톤, 방별 로컬 캐시 격리, `database.rules.json` 익명 쓰기 차단(`auth.token.email != null`+`.validate`), `bodock_rtdb_config.dart` 경로 순회 차단, `functions/src/bdm_cloud.js` `{items:[...]}` 스키마 호환, 로그아웃 시 대기 쓰기 큐 초기화 | 수정 완료 |
| `BDK-R36-11` | P0 | ZIP 보안 (`Z1~Z9`) | `preflightBdmZipCentralDirectory` 강화(EOCD 후행 데이터, 멀티디스크/ZIP64, LFH-CD 불일치, 정규화 중복 경로, 암호화 플래그, Windows 예약어/드라이브 문자/UTF-8 검증, `compSize==0` 압축률 우회 차단), `installModule`/`_extractAndInstallThirdPartyArchive` 전경로 적용, `extractInlineHtmlFromWebBdmBytes` ZIP 매직 실패 시 폴리글랏 폴스루 차단 | 수정 완료 |
| `BDK-R36-12` | P1 | `sys-cloud`/TBP (`C1~C13`) | `sys-cloud` UID별 KV 스코핑·병합 저장·Drive 쿼리 이스케이프·Drive ID 검증, `BodockTbpPageDHash.hammingDistance` 엄격 16자리 hex 및 `0000...` 공백 캔버스 거부(v1 호환 유지), `matchesPage` 해시 우선 검증, `fromJson` `rx`/`ry` `isFinite` 가드, `mergeWithCloud` 결정적 충돌 병합 | 수정 완료 |
| `BDK-R36-13` | P1 | 실기 8차(Sp10) TBP 좌표 | `bodock_tbp_dhash_engine.dart` `contextmenu`에 `pointerdown`/`mousedown`/`pointermove` 좌표 폴백(`__bstLastPointer`) 및 `window.innerWidth`/`innerHeight` CSS 뷰포트 정규화 적용 + Flutter 포인터 폴백 보강 (실기 9차에서도 `X 84% · Y 61%` 정상 확인) | 수정 완료 |
| `BDK-R36-14` | P1 | 실기 8차(Sp10) TBP 닫기/Esc | `bodock_tbp_viewer_dialog.dart` 상단 중앙 칩 가로 스크롤 처리로 `닫기` 버튼 클리핑 방지, `PopScope(canPop: _isClosing)` 및 rootNavigator 폴백으로 Esc/닫기 시 웹뷰 검정 잔존 없이 뷰어 UI 완전 종료 | 수정 완료 |
| `BDK-R36-15` | P2 | 실기 8차(Sp10) 표시명 | `hosting/bodock/index.html` 잔존 `<title>Bo-dock …` 및 `Bo-<span>dock</span>` 2건을 `Bodock`으로 통일 + `_headers` CSP SHA-256 동기화 | 수정 완료 |
| `BDK-R36-16` | P1 | 실기 9차(Sp10) 업그레이드 누락 | 기존 설치(`webview` 존재)에서 `ensureWebViewHostSystemModuleOnce()` 조기 반환 전 `_ensureCoreSystemServicesRegistered()`를 항상 호출하도록 수정 — `파일 코어`/`판서 도구 코어`/`스케줄러 서비스`/`교실 메시징 서비스` 미설치 오표시 제거 + 회귀 테스트 | 수정 완료 |
| `BDK-R36-17` | P2 | 실기 9차(Sp10) 스토어 라벨 | `bodock_store_view.dart` 필터 요약 라벨에서 `'second'`/`'secondmod'`일 때 `'서드파티'`로 표시되던 오타를 **`'세컨드파티'`**로 수정 | 수정 완료 |
| `BDK-R36-18` | P1 | 실기 9차(Sp10) 핫스팟 핀 모달 | `핫스팟 핀 추가` 다이얼로그 표시 중 하부 `BodockNativeWebView`(Windows WebView2)가 클릭·`Esc`를 가로채는 문제를 차단 — `_subModalOpenCount`로 다이얼로그 활성 중 `ExcludeFocus`+`IgnorePointer` 적용, `FocusManager.instance.primaryFocus?.unfocus()`, `useRootNavigator: true`, `_HotspotPinDialog` 내 `Esc` 단축키 바인딩 추가 | 수정 완료 |

---

## 2. 번들 크기 다이어트 및 초기 로딩 전/후 비교

| 대상 | 변경 전 | 변경 후 | 절감 / 개선 효과 |
|---|---:|---:|---|
| `hosting/bdo/_deprecated/` (8파일) | 22,022 B | 0 B | **-22,022 B** (미참조 레거시 파일 완전 제거) |
| `hosting/bodock/sdk/bodock-sdk-v0.7.0.0.zip` | 21,019 B | 0 B | **-21,019 B** (중복 구버전 ZIP 제거) |
| `hosting/bdm/index.html` | 44,663 B | 45,234 B | +571 B (NEIS 급식 5분 인메모리 캐시 `__bdmMealCache` + `renderItems()`로 추가/삭제 시 불필요 GET 왕복 1RTT 제거 + Flutter `{items}` 호환) |
| `hosting/bdm/_headers` | CSP 동기화 | CSP + `Cache-Control` | `/index.html` 및 `/favicon.ico` 캐시 헤더 보강, 인라인 스크립트 SHA-256 100% 일치 |
| `apps/bodock_class/lib/screens/bodock_class_shell.dart` | 순차 await | `Future.wait` 병렬화 | 초기 커스터마이징·배경 스타일·특별교실 공지 로딩 대기 시간 단축 |
| **합계 (`hosting/` 순감)** | **970,041 B** | **927,571 B** | **-42,470 B (-4.38%) + 초기/상호작용 네트워크 RTT 절감** |

---

## 3. 클린 설치 기본 위젯 배치(지시 G) Before / After

- **Before**: `spanX/spanY`가 엔진 자동 배치에 의존해 15×9 그리드에서 빈 틈·비대칭 열·200% DPI(1368×912) 카드 간 여백 부족 발생.
- **After (15×9 Bento 그리드, 중복 0 / 135/135셀 100% 채움)**:
  - 상단 행 (`row 0..2`): `ClockDock (0,0 6×3)` | `TaskDock (6,0 5×3)` | `CloudDock (11,0 4×3)`
  - 하단 행 (`row 3..8`): `TimetableDock (0,3 8×6)` | `EatDock (8,3 7×6)`
  - `workspace_grid.dart`: 위젯 카드 여백 `12px`(1368×912 @ 200% DPI) / `~16px`(1920×1080) 적용.

---

## 4. 검증 결과 및 금지 파일 무변경 확인

- **금지 파일 수정 건수**: **0건** (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/` 전부 미수정).
- **SDK 미러 동등성**: `diff -u sdk/bodock-sdk/bodock-cli.mjs hosting/bodock/sdk/bodock-cli.mjs` → **0 diff**.
- **CSP SHA-256 동기화**: `hosting/bodock/_headers`, `hosting/bdm/_headers` 포함 전체 실페이지 **100% 일치**.
- **로컬 테스트 결과**:
  - Node 통합 테스트 (`test_web_installer`, `test_round29`~`test_round33`, `test_round36_deep_audit`, `test_sso_bridge`, `test_landing_pages`): **39/39 PASS**
  - Firebase Functions (`npm --prefix functions test` + `round36_deep_audit.test.mjs`): **31/31 + 2/2 PASS**
  - Python 인스톨러 브리지 (`test_local_bridge_and_static.py`): **13/13 PASS**
  - Flutter/Dart: `bodock_module_sdk` **2/2 PASS**, `bodock_standalone` **30/30 PASS**, `bodock_class` **168/168 PASS**, `bodock_kernel` R36 신규 16건 + 수정 회귀 스위트 전체 **PASS** (전체 CI 5/5 검증으로 최종 확정).
- **호스팅 실렌더 스모크 (실기 9차 확인)**: `bodock`/`codock` `#downloads`, `bodock-login` `popupFallbackBox` ALL PASS.
