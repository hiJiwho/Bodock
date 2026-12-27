# Bodock 심층 교차 감사 보고서 — Round 51 (2026-12-27)

- 기준 커밋(Base): `main@cc53a45783b1895e9171f7ce41facadb4f76fd29` (PR #353 R50 squash 머지)
- 작업 브랜치: `fix/r51-deep-audit-x22-x29`
- 범위: **`cloud-core` 표시 부제 결정성**(실기 16·17차에서 `R48`=`24h Zero-Waste 실시간 교실 동기화` ↔ `R49`=`Google Drive v3 클라우드 브리지`로 뒤바뀐 현상) + 슬롯1 심층 감사 **X22~X29**(`bodock_module_view`, `bodock_clock_timer_panel`, `bodock_random_dice_panel`, `bodock_pen_dock_view`, `remote_wallpaper_service`, `bodock_oobe_fallback`, `bodock_module_manager` 잔여 `catch (_)` 25→8, 캘린더 패널/통합 모듈 뷰 로깅·살균)
- `.github/workflows/*` 수정: **0건** (워크플로 권한 제약 유지)

## 1. Round 51 발견 및 수정 요약 (BDK-R51-01 .. BDK-R51-09)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R51-01** | P2 | **`cloud-core` 부제 결정성** `bodock_design_system.dart` · `bodock_module_manager.dart` | ① `cloud-core`/`sys-rtdb`/`sys-drive` 세 별칭의 `BodockPluginBrand.registry` 항목이 **서로 다른 tagline**(`Google Drive · RTDB 실시간 클라우드 동기화 코어` / `24h Zero-Waste 실시간 교실 동기화` / `Google Drive v3 클라우드 브리지`)과 다른 그라디언트·아이콘을 가짐. ② `bodockDisplayDescription`이 별칭 원문 id를 먼저 조회해, 카탈로그 병합에서 어느 별칭이 이기느냐에 따라 스토어 카드 부제가 라운드마다 바뀜(R48=`sys-rtdb` → R49=`sys-drive`). ③ `allCatalogModules` 정렬 키가 승자 id 원문이라 별칭이 바뀌면 카드 위치도 이동 | ① 세 별칭 브랜드를 `cloud-core`와 **동일한 대표 부제·그라디언트·아이콘(badge SYS)** 으로 통일. ② `bodockDisplayDescription`이 비-deprecated 별칭을 **정본(canonical) 브랜드로 먼저 해석**(`sys-rtdb`/`sys-drive`/`sys-cloud` → `cloud-core`)하도록 변경. ③ `allCatalogModules` 정렬에서 cloud-core 계열은 항상 정본 키 `cloud-core` 위치로 고정(다른 모듈의 기존 순서는 유지) |
| **BDK-R51-02** | P2 | **X22** `bodock_module_view.dart` (1,713줄) | `_BodockModuleViewState._loadModule`에 **세대 토큰이 없음** — `didUpdateWidget`으로 모듈이 바뀌거나 `_onManagerChangedForBdm`이 재로드를 걸어도, 앞선 호출이 `await`(`_delegateToWebViewSysMod`·`ensureBdmStagedForExecution`·`readActiveBytecode`·`buildModuleWidget`) 뒤 `setState`하면 **이전 모듈의 위젯/오류로 덮어씀**. 또한 데스크톱 위젯 데이터 watchdog의 `catch (_)`가 실패 원인을 숨김 | `int _loadSeq` 토큰을 `_loadModule` 진입 시 `++`하고, 모든 `await` 이후 `setState`를 `seq == _loadSeq` / `seq != _loadSeq` 가드로 보호(12곳). watchdog 실패는 `[BodockModuleView] widget data watchdog probe failed`로 sanitize 로깅 |
| **BDK-R51-03** | P2 | **X23** `bodock_clock_timer_panel.dart` (1,274줄) | `_restoreState`가 저장 값 `timerBaseSeconds`·`timerTotalSeconds`·`timerRemainingSeconds`·`timerEndEpochMs`·`stopwatchElapsedMs`·`stopwatchStartEpochMs`를 전부 **`as num?` 캐스트**. 구버전/문자열 값 하나만 있어도 `TypeError` → `catch (_)` 무음 → **타이머·스톱워치·랩 전체 복원 실패**(기본값으로 초기화) | `_asIntValue` 방어 파싱(int/유한 num/숫자 문자열) 도입, 복원·저장 실패를 `[BodockClockTimerPanel] restore/save state failed` + sanitize 로깅(파일 내 `catch (_)` 0) |
| **BDK-R51-04** | P2 | **X24** `bodock_random_dice_panel.dart` (1,179줄) | 같은 계열: `_restoreState`의 `maxNumber`·`pickCount`·`groupCount`·`diceCount`가 **`as num?` 캐스트**라 문자열/손상 값 하나에 명단·뽑기 기록·모둠·주사위 전체 복원이 무음 실패 | `_asIntValue` 방어 파싱 + 복원·저장 실패 sanitize 로깅(파일 내 `catch (_)` 0) |
| **BDK-R51-05** | P2 | **X25** `bodock_pen_dock_view.dart` (2,534줄) | ① `initState → _loadFromPrefs()`가 늦게 끝나면 그 사이 사용자가 그린 획을 **저장 문서로 덮어씀**(시동 로드 경쟁). ② 슬롯 저장/불러오기/덮어쓰기/이름변경/삭제·내보내기·로드의 `catch (_)` 8곳이 스낵바만 띄우고(자동저장은 무음) 원인을 남기지 않음 | ① `_documentDirty` 플래그(획 구조 변경·분할/배경 변경 시 set) — 로드 문서 적용 전 확인 후 스킵, `_applyDocument`·컨트롤러 교체 시 초기화 + `@visibleForTesting debugBeforeLoadApply` 훅. ② 8곳 모두 `catch (e)` + sanitize 로깅(파일 내 `catch (_)` 0) |
| **BDK-R51-06** | P3 | **X26** `apps/bodock_class/lib/services/remote_wallpaper_service.dart` (530줄) | 기본 월페이퍼 동기화의 무음 `catch (_)` 7곳(캐시 경로 확인·디렉터리 스캔·매니페스트·**원자적 쓰기 실패 시 `return null`**·캐시 디렉터리 후보·파일 검증·이미지 캐시 evict) — 실패해도 로그가 전혀 없어 월페이퍼가 안 바뀌는 원인 추적 불가 | 7곳 모두 `catch (e)` + `[RemoteWallpaperService] …` sanitize 로깅(`BodockErrorSanitizer` import) |
| **BDK-R51-07** | P3 | **X27** `bodock_oobe_fallback.dart` (2,172줄) | OOBE 오류 문구 7곳이 **예외 원문 `$e`를 그대로 사용자 화면에 노출**(토큰·URL 포함 가능). 부트 자동 업데이트 `catch (_)` 무음 | 7곳 `BodockErrorSanitizer.sanitize(e)`로 치환, 부트 자동 업데이트 스킵은 `[BodockOobeFallback] boot auto-update skipped` 로깅(파일 내 `catch (_)` 0) |
| **BDK-R51-08** | P3 | **X28** `bodock_module_manager.dart` (14,964줄) 잔여 `catch (_)` 25건 | R50에서 무음 7곳을 정리하고 남긴 25건 중 **진단 가치가 있는 17곳**(교실 인증 세션·학교 코드 파싱·프로필 설정 파싱·TBP AppData 업로드 폴백·부트스트랩 모듈 설치 실패·설치 스테이징/이름변경/압축해제·클라우드 OTP 세션·QR RTDB 준비·OTP 검증·드라이브 폴더 목록·교실 과제 푸시 오프라인 폴백·SSE 구독 2종·FCM 토큰·컴시간 엔드포인트)이 원인 없이 무음 처리 | 17곳 `catch (e)` + `[BodockModuleManager] …` sanitize 로깅. **의도된 폴백 8곳만 유지**(ZIP magic 프로브·임시 포트 바인딩·브라우저 실행 체인·파일 선택 취소·UTF-8 재던짐·JSON 정리·URI 폴백). `catch (_)` 25 → **8** |
| **BDK-R51-09** | P3 | **X29** `bodock_academic_calendar_panel.dart` · `bodock_monthly_meal_calendar_dialog.dart` · `bodock_integrated_module_view.dart` | ① 학사일정/월간 급식 로드 실패 `catch (_)` 2곳 무음. ② 통합 모듈 뷰의 교사 코드 인증·클라우드 파일 다운로드/업로드/이름변경/삭제 오류 문구 5곳이 `$e` 원문을 그대로 표시(`bodockSanitizeDisplayText`는 JSON 봉투만 정리) | ① 두 패널 모두 sanitize 로깅 추가. ② 5곳 `BodockErrorSanitizer.sanitize(e)`로 치환 |

## 2. 크로스플랫폼 유지 체크리스트

- macOS·Linux·Windows·Android **전부 유지** — 삭제 0건, 워크플로 무변경.
- 플랫폼 분기(`Platform.isWindows/isMacOS/isLinux/isAndroid`, WebView2/네이티브 브리지)는 로그·가드만 추가하고 동작 변경 없음.
- `allCatalogModules` 정렬은 cloud-core 계열만 정본 키로 고정하고 나머지 모듈 순서는 그대로 유지(기존 스토어 카드 순서 회귀 0).

## 3. 기능 식별자 & 위생 가드

- 식별자 보존: `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `%APPDATA%\com.launcher3\Bo-dock`, `Bo-dock.app`, `Runner.rc` `ProductName "Bo-dock"` — 변경 0건.
- **새 빈 `catch` 0건** (4개 `lib` 루트 Dart 전수), **`pumpAndSettle(` 신규 0건** — 신규 테스트 2종 모두 `@Timeout(Duration(seconds: 60))` + bounded `pump`.
- `.github/workflows/*`·`firebase.json`·`.firebaserc`·`firebase.bodock-os.json`·`apps/bodock_tools/**` 변경 **0건**. `jiwhosboardest` 라이브 배포 호출 **0건**.

## 4. 신규/갱신 테스트

- `packages/bodock_kernel/test/bodock_r51_deep_audit_test.dart` (19 tests) — cloud-core 4별칭 표시명/부제/비주얼 동일성·다른 브랜드 설명 보존·레지스트리/설치 순서 4조합 병합 결정성·승자 별칭별 카드 위치 고정, `bodock_module_view` `_loadSeq` 가드 소스 핀, ClockTimer 문자열/손상 값 복원(위젯), RandomDice 문자열 값 명단 복원(위젯), PenDock 시동 로드 경쟁(위젯 — 로드 대기 중 그린 획 보존 + 정상 로드 대조), OOBE 살균·로깅, module_manager 17개 태그·잔여 `catch (_)` ≤ 8, 캘린더/통합 뷰 로깅·살균.
- `apps/bodock_class/test/bodock_r51_class_audit_test.dart` (3 tests) — RemoteWallpaperService 무음 catch 0·7개 로그 태그·sanitize import, `isAllowedWallpaperUri` 허용목록(https raw.githubusercontent만).
- 기존 회귀: kernel 218 tests(r25·r37·r46~r51·track_aa/ac/ah·pr179·prerelease·clockdock·pendock 4종·oobe 3종·store_open·clouddock_json_guard), class 49 tests(r47~r51 class audit·v7 grid·routine presets·home widget parity·remote wallpaper atomic swap·clockdock before school·routine dispose) 모두 PASS.

## 5. 워크플로/0.9.8 버프 보류 (유지)

- `publish-latest-release` `if` 가드 + 0.9.8 §B + 리눅스 빌드 + `deploy-web.yml` Z1 정리는 워크플로 권한 확보 후 한 PR로(패치 파일 유지: `evidence/bodock_0.9.8_bump_A_prepared_2026-12-27.patch`, `evidence/bodock_linux_workflow_patch_2026-12-27.patch`).

## 6. R51에서 남긴 항목

- `bodock_module_manager.dart`의 남은 `catch (_)` 8건은 의도된 폴백(ZIP magic 프로브·임시 포트 바인딩·브라우저 실행 체인·파일 선택 취소·UTF-8 재던짐·`Uri.parse` 폴백·`_cleanJsonBody` 폴백)으로 유지.
- `pumpAndSettle(` 잔여 마이그레이션(상위 6파일)은 범위 외 유지.
- `deploy-web.yml` Z1·워크플로 가드·`bodock-sdk` 저장소·스토어 registry 동기화·`jiwhosboardest` 시크릿은 아침 확인/별도 권한 항목 유지(리뷰 가이드 §8).
