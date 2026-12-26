# Bodock 심층 교차 감사 보고서 — Round 50 (2026-12-27)

- 기준 커밋(Base): `main@ab3b02fb8d2c0002785770d8742355e37dd4f63a` (PR #352 R49 squash 머지)
- 작업 브랜치: `fix/r50-deep-audit-x14-x21`
- 범위: 슬롯1 선제 감사 **R50 후보 X14~X21**(`bodock_module_manager`, `bodock_integrated_module_view`, `web_widget_card`, `bodock_tbp_viewer_dialog`, `bodock_class_shell`, `bodock_store_view`, `home_screen`, `teacher_parity_service.loadSettings`)의 무음 catch 정리·상태 경쟁·KV 방어·Esc 브리지
- `.github/workflows/*` 수정: **0건** (워크플로 권한 제약 유지 — §5 참조)

## 1. Round 50 발견 및 수정 요약 (BDK-R50-01 .. BDK-R50-08)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R50-01** | P2 | **X14** `bodock_module_manager.dart` (14,964줄) | ① 스토어/부트스트랩/업데이트 루프의 `catch (_)` 7곳이 오류를 통째로 무음 처리(`8767·9028·9052·9059·9171·11199·13072`). ② `_startCloudQrPolling` 타이머 콜백이 **`_isCloudPolling` 가드를 OTP 계산 `await` 뒤에 설정** — 1.5초 틱 두 개가 겹치면 같은 QR 세션을 두 번 폴링하고 `approved` 처리도 중복 실행 가능. ③ 폴링 응답을 `decoded is! Map<String, dynamic>`로만 확인하고 `Map<String,dynamic>.from` 캐스트 없이 사용 | ① 7곳 모두 `catch (e)` + `BodockErrorSanitizer.sanitize` 로깅(레지스트리/업데이트 실패한 모듈 ID 포함). ② 첫 `await` 전에 `_isCloudPolling = true` 선점 + 전체를 try/finally로 감싸 틱 중첩 차단. ③ `decoded is! Map` 확인 후 `Map<String, dynamic>.from(decoded)`로 안전 변환 |
| **BDK-R50-02** | P2 | **X15** `bodock_integrated_module_view.dart` (9,405줄) | ① TeacherHub 통계 새로고침·동기화·시간표/급식 오프셋·RTDB 호출·수행평가/공지 로드의 무음 catch 10곳이 실패 원인을 남기지 않음. 2) `bodockLooksLikeRawJson`의 JSON 유효성 프로브가 **모든 예외**를 삼킴(`catch (_)`) | ① 10곳 모두 `catch (e)` + `BodockErrorSanitizer.sanitize` 로깅. ② JSON 프로브를 `on FormatException`으로 축소 — 비정상 오류는 더 이상 숨기지 않음. 파일 내 `catch (_)` **0건** |
| **BDK-R50-03** | P2 | **X16** `web_widget_card.dart` (6,867줄) | ① RandomDock `_loadState`가 늦게 끝나면 그 사이 사용자가 뽑기/주사위/초기화한 결과를 저장 상태로 덮어씀(로드 경쟁). ② `decoded['maxNumber'] as num?`·`(rawDice.first as num?)` 캐스트가 문자열/객체 KV 값에서 `TypeError` → **로드 전체가 중단**. ③ `_persistState`의 `Map<String,dynamic>.from(decoded)`가 비문자열 키에서 실패. ④ 수행평가 목록·급식 호출/취소/쪽지 보내기 catch 4곳이 `catch (_)` 무음. ⑤ OTP 복사가 클립보드 실패에도 즉시 `복사됨` 표시 + 미처리 Future. ⑥ 매니저 교체 시 OTP 세션 재킥스타트 불가. ⑦ 특별실 pill 로드 실패 미처리 | ① `_stateMutated` 플래그(뽑기·주사위·최대인원·초기화 진입 시 즉시 set) + `_loadState` 적용 전 확인. ② `_asIntValue` 방어 파싱(정수/실수/숫자 문자열) + 기록 항목 1..50 필터. ③ 문자열 키만 병합. ④ 4곳 `catch (e)` + sanitize 로깅. ⑤ `_copyOtpToClipboard`로 분리해 성공 시에만 `복사됨` 표시 + 실패 로깅. ⑥ `didUpdateWidget`에서 `_kickstarted` 초기화. ⑦ pill 로드 try/catch + 로깅 |
| **BDK-R50-04** | P3 | **X17** `bodock_tbp_viewer_dialog.dart` (4,630줄) | ① Esc 브리지 JS의 실패 처리 14곳이 `console.debug`만 출력해 호스트에서 원인 확인 불가. ② `onEscKey`가 **한글 IME 조합 중 Esc(`isComposing`/keyCode 229)** 도 가로채 뷰어 전체를 닫음. ③ 서브 모달 열림 중 JS Esc 무시 시 `noteBlockedEscape` 미기록. ④ 닫기 시 저장 타임아웃·플랫폼 WebView 정리 타임아웃 catch 2곳 무음 | ① `escDiag(where, err)` 단일 헬퍼로 통합(사이트별 1회 `bodock_tbp_escape_diag` 메시지 → Dart `_logEscBridgeDiagnostic` 최대 8건 throttle 로깅, `console.debug`는 헬퍼 안 1곳만 유지). ② `if (e.isComposing || e.keyCode === 229) return;`로 조합 취소 우선. ③ `_onWebViewJsMessage`에서 서브 모달 중 `noteBlockedEscape()` 호출 + diag를 escape보다 먼저 판별(공유 접두사). ④ 타임아웃 catch 2곳 sanitize 로깅, 파일 내 `catch (_)` **0건** |
| **BDK-R50-05** | P3 | **X18** `bodock_class_shell.dart` (4,199줄) | 특별실 공지 KV 조회·부트 자동시작 환경설정·학교 프로필 조회·네이티브 이미지 피커 폴백의 무음 catch 4곳(`511·644·921·995`) | 4곳 모두 `catch (e)` + `BodockErrorSanitizer.sanitize` 로깅(문맥 포함) |
| **BDK-R50-06** | P3 | **X19** `bodock_store_view.dart` (3,826줄) | ① 레지스트리 새로고침 실패 문구·일괄 업데이트·제거 실패·파일 선택·모듈 열기 실패 스낵바가 **예외 원문(`$e`)을 그대로 노출**(토큰/이메일 포함 가능). ② 설치/업데이트 실패가 화면이 닫힌 뒤에는 어디에도 기록되지 않음. ③ 일괄 업데이트·제거·콜백 로그 미살균 | ① 모든 사용자 노출 오류 문구를 `BodockErrorSanitizer.sanitize`로 살균. ② 설치/업데이트/일괄/제거/서드파티 설치 실패를 화면 생존 여부와 무관하게 `debugPrint` 로깅. ③ 콜백·루프 로그 sanitize |
| **BDK-R50-07** | P3 | **X20** `home_screen.dart` (3,385줄) | ① AOSP 라벨 정렬·수업 루틴 프리셋 시트 catch 2곳 무음. ② 폴더 다이얼로그 재진입 가드 없음(더블 탭 시 중첩) + 자식 제거/폴더 이름 변경 콜백 예외 미처리. ③ 서드파티 모듈 삭제 실패 시 미처리 Future·무피드백. ④ Android 시스템 위젯 추가에서 `info['minWidth'] as num?` 캐스트 `TypeError` 가능 + 위젯 추가 실패 시 예외 전파 | ① 두 곳 `catch (e)` + sanitize 로깅. ② `if (_isFolderOpen) return;` 가드 + 콜백 try/catch 로깅. ③ 삭제 try/catch + 실패 스낵바 + 로깅. ④ `_asIntInfo` 방어 파싱 + 전체 try/catch + 실패 스낵바/로깅 |
| **BDK-R50-08** | P3 | **X21** `teacher_parity_service.dart:636` | `BodockSpecialRoomService.loadSettings`의 무음 `catch (_)` 1곳 — 잘못된 타입의 pref 값에서 폴백하되 원인 기록 없음 | `catch (e)` + `debugPrint('[TeacherParity] Failed to load teacher profile prefs: …')` sanitize 로깅, 폴백 동작 유지 |

## 2. 크로스플랫폼 유지 체크리스트

- macOS·Linux·Windows·Android **전부 유지** — 삭제 0건, 워크플로 무변경.
- 플랫폼 분기(`Platform.isWindows/isMacOS/isLinux/isAndroid`, WebView2/네이티브 브리지)는 로그·가드만 추가하고 동작 변경 없음.

## 3. 기능 식별자 & 위생 가드

- 식별자 보존: `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `%APPDATA%\com.launcher3\Bo-dock`, `Bo-dock.app`, `Runner.rc` `ProductName "Bo-dock"` — 변경 0건.
- **새 빈 `catch` 0건** (4개 `lib` 루트 Dart 전수), **`pumpAndSettle(` 신규 0건** — 신규 테스트 2종 모두 `@Timeout(Duration(seconds: 60))` + bounded `pump`.
- `.github/workflows/*`·`firebase.json`·`.firebaserc`·`firebase.bodock-os.json`·`apps/bodock_tools/**` 변경 **0건**.
- `jiwhosboardest` 라이브 배포 호출 **0건**.

## 4. 신규/갱신 테스트

- `packages/bodock_kernel/test/bodock_r50_deep_audit_test.dart` (15 tests) — X14 무음 catch 7곳 로그 태그·QR 폴링 가드 순서·`decoded is! Map` 안전 캐스트, X15 `catch (_)` 0건·`on FormatException`·`bodockLooksLikeRawJson`/`bodockSanitizeDisplayText` 동작, X17 Esc 브리지 `escDiag` 단일화·diag 우선 판별·IME 조합 가드·닫기 타임아웃 로깅, X19 예외 원문 미노출·실패 로그, X21 `loadSettings` 정상/빈 값/잘못된 타입 폴백.
- `apps/bodock_class/test/bodock_r50_class_audit_test.dart` (6 tests) — X16 소스 핀 + RandomDock 잘못된 `maxNumber` 문자열 방어 로드·`1~42` 표시·저장 기록 로드 후 뽑기 갱신(1..50), X18 4곳 로그 태그, X20 핸들러 가드·방어 파싱·폴더 재진입 가드.
- 기존 회귀: kernel 관련 115 tests(R25·Track AA/AC/AH·PR179·R46~R49), class 관련 35 tests(v7 grid widgets·home widget parity·R46~R49 class audit·classroom routine presets·mealcall widget) 모두 PASS.

## 5. 워크플로/0.9.8 버프 보류 (유지)

- `publish-latest-release` `if` 가드 + 0.9.8 §B + 리눅스 빌드 + `deploy-web.yml` Z1 정리는 워크플로 권한 확보 후 한 PR로(패치 파일 유지: `evidence/bodock_0.9.8_bump_A_prepared_2026-12-27.patch`, `evidence/bodock_linux_workflow_patch_2026-12-27.patch`).

## 6. R50에서 남긴 항목 (분류 결과)

- `bodock_module_manager.dart`의 나머지 `catch (_)` 25건은 전부 **의도된 폴백**(`return null/false`·플랫폼 분기 대체 실행·정리 단계)으로 분류해 유지 — 빈 catch 0건.
- `pumpAndSettle(` 잔여 390건 마이그레이션(상위 6파일 104건)은 범위 외 유지.
- `deploy-web.yml` Z1·워크플로 가드·`bodock-sdk` 저장소·스토어 registry 동기화·`jiwhosboardest` 시크릿은 아침 확인 항목 유지(리뷰 가이드 §8).
