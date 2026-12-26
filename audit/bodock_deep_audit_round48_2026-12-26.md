# Bodock 심층 교차 감사 보고서 — Round 48 (2026-12-26)

- 기준 커밋(Base): `main@d58b2bfdeefb36fbddf17894e73ab245f57081c4` (PR #350 R47 squash 머지, Build & Release Bo-dock 6/6 success, Latest v0.9.7)
- 작업 브랜치: `fix/round48-s1-s7-deep-audit`
- 범위: 슬롯3 13·14차 실기·사이트 UX 감사 **S1~S7** 전면 수정 + 슬롯1 선제 감사 **X1·X2·X7·X9·X10·X11**(안전 핵심) + 슬롯3 14차 `cloud-core` 표시명 후속
- `.github/workflows/*` 수정: **0건** (워크플로 파일은 GitHub App 토큰 권한 제약으로 무수정 — §6 참조)

## 1. Round 48 발견 및 수정 요약 (BDK-R48-01 .. BDK-R48-10)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R48-01** | P1 | **S1** 홈 EatDock 위젯 stale (`785 Kcal · 12/27`) · `cloud-core` 표시명 | ① `web_widget_card._resolveLiveMeal`이 NEIS 데이터가 없으면 **더미 식단(현미밥…·785 Kcal)** 을 그려 홈 위젯에 가짜 급식 표시. ② `bodock_module_manager._executeGetMeal` 마지막 fallback이 같은 더미(785.4 Kcal)를 반환. ③ 캐시된 식단이 어제 요청분이어도 오늘 위젯에 그대로 노출. ④ 슬롯3 14차: `Hv 1` 스토어에서 `cloud` 검색 카드가 여전히 `실시간 교실 동기화` (`sys-rtdb` 표시명) | ①·② 더미 폐기 — NEIS 행이 없으면 빈 식단 + `origin:'neis'`, `resultCode:'INFO-200'` (EatDock 빈 상태 문구 `급식 정보가 없습니다`). ③ 위젯에 `requestedYmd`·`ymd` 기준 stale 가드(`_isStaleMealPayload`): 이전 날짜 요청분·과거 ymd는 표시하지 않음(오늘/내일 위젯). ④ `BodockPluginBrand.registry`의 `sys-rtdb`·`sys-drive` 표시명을 `클라우드 코어`로 통일(`cloud-core` 별칭 정합) |
| **BDK-R48-02** | P1 | **S2** `hosting/bodock/index.html` 랜딩 | 상단 `모듈 스토어` nav가 원시 44KB JSON(`/store/registry.json`)으로 바로 이동, 최신 버전 표기 0건, Linux 안내 없음 | nav → `https://hijiwho.github.io/Bodock-store/`(codock 랜딩과 동일). 히어로 pill에 버전 뱃지 `#bodockLatestVersion`(기본 `v0.9.7`, `raw.githubusercontent.com/.../hosting/bdo/kernel/version.json` fetch로 자동 최신화 — CSP connect-src 허용 도메인) + 새 인라인 스크립트 sha256을 `hosting/bodock/_headers` 두 CSP 블록에 추가. 다운로드 그리드에 **Linux(준비 중)** 카드 추가 |
| **BDK-R48-03** | P1 | **S3** `hosting/clouddock` 허브/`/connect` | 허브 `v0.7.0.0 (Beta)` · `/connect` `v0.7.2.0 (Beta)` 구버전 문자열, CTA 버튼 라벨에 `/connect?role=teacher` 경로 노출 | 허브·connect 타이틀/배지/부제/푸터를 **`v0.9.7 (Beta)`** 로 통일(현재 커널/앱 버전). CTA 보조 라벨 `/connect?role=teacher` → `OTP · QR` (href는 유지) |
| **BDK-R48-04** | P1 | **S4** `HOSTING.md` | `store`·`comcigan`·`timetable.753210.xyz`가 실제로는 **NXDOMAIN**(Worker 삭제)인데 "유지 중 Worker"로 기재 | DoH 실측(2026-12-27, `dns.google` Status=3) + `docs/INSTALLERS_DEPLOY.md` §9와 일치하게 3행을 `(폐기) · Worker 삭제 · DNS NXDOMAIN`으로 정정, §3 유지 Worker를 `bodock-mod-router` 1종 + 삭제 목록으로 분리, §4 전환 항목 완료 처리 |
| **BDK-R48-05** | P2 | **S5** 로컬 `.web.BDM` `예시 경로 채우기` | `./my-module.web.BDM` 상대경로 → `FileSystemException '/my-module.web.BDM'` | `bodock_local_bdm_sample_path_io.dart`(조건부 import, 웹 stub) 추가: 홈/`USERPROFILE`의 `Downloads` 절대경로(Android `/storage/emulated/0/Download`, macOS `/Users/Shared` 폴백). `다운로드 폴더 예시` → `임시 폴더 예시`(systemTemp 절대경로)로 정리 |
| **BDK-R48-06** | P2 | **S6** Esc 포커스 트랩 (슬롯3 14차에서 **3대 모두 잔존** 확인) | ① 앱 서랍: 열어도 포커스가 셸 루트에 남아(서랍은 셸 Focus의 후손) 서랍 `CallbackShortcuts`에 Esc가 닿지 않고, 셸 Esc 핸들러는 서랍을 모름 → 무반응. ② 수업 루틴 시트: 라우트 FocusScope 의존 → 포커스 미획득 시 무반응. ③ 서드파티 다이얼로그: 자체 Esc 핸들러·포커스 없음 → 열기 직후 무반응, 제목 클릭 후에는 스토어와 이중 닫힘 | ① `AllAppsDrawer` 루트 `Focus(_drawerRootFocusNode)` + 열림 postFrame `requestFocus`(검색 autofocus면 검색창). ② `RoutinePresetSheet`에 `CallbackShortcuts(Esc→시트 라우트만 pop)` + `Focus(autofocus)` 추가. ③ `_wrapDialogHost`에 `CallbackShortcuts` + `Focus(autofocus, onKeyEvent Esc→handled)` — 열자마자 포커스 획득, Esc 이벤트를 소비해 다이얼로그만 닫고 뒤의 스토어는 유지 |
| **BDK-R48-07** | P2 | **S7** 급식/쪽지 웹모듈 UX | `B10`·`yangdong_ms` 같은 내부 코드 직접 입력 요구, 학교명 검색 없음 | `web-modules/meal`: **NEIS 학교명 검색**(`open.neis.go.kr/hub/schoolInfo`, CORS `*`) 추가 → 결과 선택 시 `atptCode`·`schulCode`·`schoolId` 자동 입력·저장. `web-modules/msgdock`: 학교 코드 라벨/플레이스홀더를 `NEIS 표준학교코드(예: 7041143) · Bodock 앱과 동일한 값`으로 명확화. 변경된 인라인 스크립트 해시를 `_headers`에 반영 |
| **BDK-R48-08** | P2 | **X1** `bodock_pen_dock_models.dart` | `json['bg'] as String?`·`json['page'] as num?`이 비정상 타입이면 `TypeError`, `BodockPenDocument.tryParse`·`_readIndex` 무음 `catch (_)`, `_writeIndex` 반환값 미확인 | `bg`/`page` 타입 가드(문자열 숫자 허용), 실패 시 `debugPrint('[BodockPenDockModels] …')`, `setString` false 로깅 |
| **BDK-R48-09** | P2 | **X10** `bodock_oobe_bridge.dart` | 외부 파일에서 온 OOBE 프로필 JSON의 `grade`/`classNo`/`comciganCode`가 문자열이면 `TypeError`, `finalizeProfile` JSON catch 무음 | `_asIntOr()` 방어 파싱(num/숫자문자열/그 외 fallback), JSON 파싱 실패 `debugPrint` |
| **BDK-R48-10** | P3 | **X2·X7·X9·X11** 무음 catch · null-bang | `bodock_drawer_sheet` `custom!.customLabel!`/`custom!.photoPath!` 4건, `BodockConnectivityService._runProbe`·`BodockTbpLinkService.decodeList/fromTbpJsonString`·`BodockModalOverlayRegistry._tryCurrentFrameTimeStamp` 무음 `catch (_)` | `customLabel?.trim()`/`photoPath` 지역변수 + null 승격으로 `!` 제거, 각 catch를 `catch (e)` + `debugPrint('[ClassName] …')` 로깅 |

## 2. 크로스플랫폼 유지 체크리스트 (E)

- macOS·Linux·Windows·Android **전부 유지** — 삭제 0건. `apps/bodock_class/macos/`, `apps/bodock_standalone/macos/`, `tools/installer_macos/`, `hosting/install/install.sh`, `Platform.isMacOS` 분기 무변경.
- `hosting/bodock/index.html`에는 **Linux(준비 중)** 카드를 추가하고 웹 런처(`fast.bodock.753210.xyz`)을 안내 — 리눅스 빌드 워크플로 패치는 `evidence/bodock_linux_workflow_patch_2026-12-27.patch`(워크플로 권한 확보 후 적용).
- `HOSTING.md`에도 Linux/크로스플랫폼 지원 문구 유지.

## 3. 기능 식별자 & 위생 가드

- 식별자 보존: `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `%APPDATA%\com.launcher3\Bo-dock`, `Bo-dock.app`, `Runner.rc` `ProductName "Bo-dock"` — 변경 0건.
- **새 빈 `catch` 0건** (4개 `lib` 루트 Dart 전수), **`pumpAndSettle(` 신규 0건** — `bodock_r48_deep_audit_test.dart`·`bodock_r48_class_audit_test.dart` 모두 `@Timeout(Duration(seconds: 60))` + bounded `pump`.
- `.github/workflows/*`·`firebase.json`·`.firebaserc`·`firebase.bodock-os.json`·`apps/bodock_tools/**` 변경 **0건**.
- `jiwhosboardest` 라이브 배포 호출 **0건** (이 라운드는 PR/머지까지만).

## 4. 신규/갱신 테스트

- `packages/bodock_kernel/test/bodock_r48_deep_audit_test.dart` — S1 더미 급식 제거(503 → `INFO-200` 빈 식단), X1 PenDock 모델 타입 가드, X10 OOBE 문자열 숫자, X9 TBP 링크 폴백, S5 절대 경로 예시.
- `apps/bodock_class/test/bodock_r48_class_audit_test.dart` — S1 위젯: 더미 `785 Kcal`/`현미밥` 미표시, 어제 캐시 미표시, 오늘 캐시 표시 / S6: 셸 포커스 상태에서 서랍 Esc 닫힘, 수업 루틴 Esc 닫힘, 스토어+서드파티 다이얼로그 Esc 1회=다이얼로그만·2회=스토어 / S5: `예시 경로 채우기` 절대경로.
- `apps/bodock_class/test/home_widget_board_parity_test.dart` — 더미 `현미밥` 탭 → 빈 상태 문구 탭으로 갱신 + `785 Kcal` 부재 단언.
- `packages/bodock_kernel/test/bodock_store_third_party_dialog_test.dart` — 칩 라벨 `임시 폴더 예시` 반영.
- `packages/bodock_kernel/test/bodock_r47_deep_audit_test.dart`의 `cloud-core` 표시명 단언과 함께 `sys-rtdb`/`sys-drive` → `클라우드 코어` 일관성 확인.

## 5. 버전 범프(0.9.8) 보류

- `evidence/bodock_0.9.8_bump_prep_2026-12-27.md` §A(비-워크플로 10곳)는 `build.yml`의 `v0.9.7` 태그(§B, 워크플로)와 **같은 PR/연속 PR**이어야 릴리스 매니페스트·Latest 태그 불일치가 없다.
- GitHub App 토큰에 `Workflows` 권한이 없어 §B를 올릴 수 없으므로 이번 라운드는 **§A만 적용하지 않고 패치 파일로 준비**했다(§6). 테스트/CI 5/5 PASS를 최우선.

## 6. R48에서 다루지 않은 항목 (후속 후보)

- **Z1** `.github/workflows/deploy-web.yml`의 삭제된 `apps/bodock_teacher_web`/`hosting/boteach` 참조 정리 — 워크플로 파일이라 패치만 가능(권한 확보 후).
- **§A 0.9.8 버전 범프** — 위 §5.
- X3~X6, X8, X12~X13의 나머지 항목(비디오/검색 패널, 인증 서비스, 테마 배치 등)은 회귀 위험이 낮은 순서로 R49 후보.
