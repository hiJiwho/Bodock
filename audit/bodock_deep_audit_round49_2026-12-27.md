# Bodock 심층 교차 감사 보고서 — Round 49 (2026-12-27)

- 기준 커밋(Base): `main@dcc6011753402bec9fcf90f19f9a80d5b28afae4` (PR #351 R48 squash 머지)
- 작업 브랜치: `fix/r49-x3-x13-deep-audit`
- 범위: 슬롯1 선제 감사 **R49 후보 X3~X6 · X8 · X12 · X13**(비디오/검색 패널, 교실 인증 서비스, 급식 파서, 호스트 API, 테마/대화상자 배치, BDM 스펙 + 1,000줄+ 서비스 4종) + 무음 catch 정리 + `hosting/` 정적 사이트 모바일 안전 여백/빈 화면 안내
- `.github/workflows/*` 수정: **0건** (워크플로 파일은 GitHub App 토큰 `Workflows` 권한 제약으로 무수정 — §6 참조)

## 1. Round 49 발견 및 수정 요약 (BDK-R49-01 .. BDK-R49-10)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R49-01** | P2 | **X3** `bodock_video_player_panel.dart` (561줄) | ① `initState → _loadPlaylist()`가 늦게 완료되면 그 사이 사용자가 재생/삭제/비우기한 재생목록을 **저장분으로 덮어씀**(로드 경쟁). ② 저장 JSON이 List가 아니거나 항목 하나가 손상되면 조용히 무시. ③ 재생목록 제목 길이 무제한. ④ `_selectSaved` 파싱 실패 시 무반응. ⑤ 외부 열기/클립보드 복사 예외 미처리(`Clipboard.setData` 무가드). ⑥ 컨트롤러 `.text` 대입으로 커서 선택이 무효(-1) | ① `_playlistMutated` 플래그 + 병합(사용자 항목 우선, videoId 중복 제거, 15개 상한). ② 손상 항목은 건너뛰고 `BodockErrorSanitizer.sanitize` 로깅. ③ 제목 100자 상한(`…`). ④ 검증 오류 문구 표시. ⑤ 열기/복사 try/catch + 실패 스낵바. ⑥ `TextEditingValue`로 커서를 끝으로 이동. 삭제/비우기 버튼 키 추가 |
| **BDK-R49-02** | P2 | **X4** `bodock_search_panel.dart` (439줄) | ① 최근 검색어 로드 경쟁(늦게 온 저장 기록이 새 검색어를 덮어씀). ② `_launchWebSearch`가 URL 조립 시 질의 길이(200자)를 다시 자르지 않음 — 웹 검색 URL과 기록이 달라질 수 있음. ③ 저장 기록에 대소문자 중복·200자 초과 항목이 그대로 노출. ④ 최근 검색어 칩 탭 시 `.text` 대입 → 커서 무효. ⑤ `bodockWebOpenExternalUrl` 예외 미처리 | ① `_historyMutated` + `_mergeHistory`(대소문자 무시 중복 제거, 10개 상한). ② `_boundQuery()`로 공통 200자 제한. ③ 로드 시 정제·길이 제한·중복 제거. 4 `_applyRecentQuery()`가 커서를 끝으로 이동. ⑤ try/catch + sanitize 로깅. 지우기 버튼 키 추가 |
| **BDK-R49-03** | P2 | **X5** `bodock_classroom_identity_service.dart` (439줄) | ① 200 응답인데 `id_token`/`localId`가 없거나 JSON이 객체가 아니면 `lastAuthErrorCode`가 **null로 남음** → 호출자가 원인 불명 실패로 처리. ② `expires_in`이 0·음수면 세션이 즉시 만료, 무제한 값은 방어 없음. ③ `isNonRetryableAuthFailure` 문서 주석과 코드 불일치(INVALID_REFRESH_TOKEN은 일부러 재로그인 폴백 대상). ④ 인증 실패/네트워크 catch가 `catch (_)` 무음. ⑤ `key=`·`?auth=`가 실린 인증 URL을 마스킹할 공용 헬퍼 없음. ⑥ Firebase 오류 JSON 파싱 실패 로그에 원문 예외(본문 일부 포함 가능) | ① `INVALID_RESPONSE` 코드 설정(객체 아님·토큰 누락 모두). ② `_normalizedExpiresInSeconds` 60..86400 clamp(비정상 값은 3600). ③ 주석을 실제 동작에 맞게 정정(폴백 유지). ④ `catch (e)` + `BodockErrorSanitizer.sanitize` 로깅(네트워크 오류 코드 체계 `NETWORK_ERROR` 유지). ⑤ `redactAuthUrl()` 공개 헬퍼 + `registerFcmToken` URL 로깅 금지 주석. ⑥ sanitize 로깅 |
| **BDK-R49-04** | P3 | **X6** `meal_dish_parser.dart` (344줄) | ① `{'name': '   ', 'raw': '현미밥(1.5)'}`처럼 `name`이 공백이면 `??` 폴백이 동작하지 않아 요리명이 빈 문자열. ② 전각 괄호·혼합 구분자·비알레르겐 괄호·범위 외 코드·중복 코드 등 경계 단위 테스트 부재 | ① `nonBlank()` 체인으로 `name → dish → title → raw` 폴백. ② 경계 테스트 6종 추가(정규식 2종 유한 확인 유지) |
| **BDK-R49-05** | P3 | **X8** `bodock_kernel_host_api.dart` (312줄)·`bodock_host_api.dart` | ① `BodockKernelHostApi.supportsCapability`가 **비어 있지 않으면 무엇이든 true** — `made-up-capability`나 미등록 capability도 지원으로 보고(Standalone 호스트는 허용목록). ② `_asMap(null)`이 `{'ok': true, 'data': null}` → L0 IPC 미등록/무응답을 성공으로 오보. ③ `Map<String, dynamic>.from()`이 비문자열 키에서 `TypeError`. ④ `openExternalUrl`이 URL 스킴 검증 없이 핸들러에 전달. ⑤ `handleBridgeIpc`가 `dispatch` 예외를 그대로 전파. ⑥ `currentPage as num?` 캐스트가 문자열에서 `TypeError`, PDF stroke 한 건 손상 시 전체 예외 | ① `supportedCapabilities` 허용목록(정본 + `defaultCapabilities`/dispatcher 별칭, 대소문자 무시). ② null → `E_HOST_EMPTY_RESPONSE` (`ok:false`). ③ `_stringKeyedMap` 안전 변환. ④ `BodockUrlPolicy.sanitizeExternalUrl` 선통과(`file:`/`javascript:`/빈 값 거부). ⑤ try/catch → `ipc_dispatch_failed` 오류 봉투. ⑥ `_asPositiveInt` + 손상 stroke 건너뛰기 로깅 |
| **BDK-R49-06** | P3 | **X12** 테마·대화상자 배치 | ① `bodockDisplayName`/`BodockPluginBrand.of`/`bodockDisplayDescription`에 중복된 `drive-manager` 제외 조건 — 마지막 함수에는 제외 누락. ② `badgeText!`/`title!`/`subtitle!`/`leading!`/`badge!` null-bang 다수. ③ `FolderDialog` 이름 입력 길이 제한 없음, 빈 이름 안내 없음, 내부 공백 그대로 저장. ④ `aosp_wallpaper` `Color.lerp(...)!` | ① `BodockPluginBrand.isDeprecatedBrandAlias()` 단일화 + `bodockDisplayDescription`에도 적용. ② 지역 변수 승격으로 null-bang 제거. ③ 이름 40자 제한(`LengthLimitingTextInputFormatter` + `maxLength`), 빈 이름 인라인 안내 `folder_name_empty_hint`, 공백 축약·길이 상한 후 저장. ④ `?? preset.baseColor` |
| **BDK-R49-07** | P3 | **X13** `bodock_bdm_spec.dart` (330줄) | ① `isSystemModule`이 대소문자를 구분(`SCHOOL`·`Sys-School` → false)하지만 `canonicalize`의 레거시 조회는 대소문자 무시라 비대칭. ② `legacyToCanonical` 81쌍의 정합성(정본 값·연쇄 없음·소문자 키)을 고정하는 테스트 없음 | ① `isSystemModule`을 `canonicalize(id).toLowerCase()`로 대소문자 무시. ② 정합성 불변 테스트 4종 추가(81쌍·14 시스템·21 1군·aliasesFor 우선순위) |
| **BDK-R49-08** | P3 | **X13** `teacher_parity_service.dart` (1,293줄) | ① 캐시 목록 파싱이 **전부 아니면 전무** — 항목 하나가 손상되거나 숫자 필드가 문자열(`"3"`)이면 `as num?` TypeError → 목록 전체 유실. ② RTDB 원격 병합 중 한 건 손상 시 전체 병합 실패. ③ 시간표 보정·특별실 예약 동기화 catch 6곳이 `catch (_)` 무음. ④ `meal_votes` 값이 문자열이면 맵 전체 유실. ⑤ `dateKey`가 RTDB 경로 금지 문자를 포함하면 쓰기 실패 | ① `_asInt()` 방어 파싱(num/숫자문자열) + 항목별 try/catch(손상 항목만 건너뛰고 로깅). ② `_stringKeyedMap()` + 원격 항목별 가드. ③ 모든 동기화 catch를 `catch (e)` + `debugPrint('[TeacherParity] …')`. ④ `_asInt(v, 0)`으로 투표 수 보존. ⑤ `safeDate`로 경로 문자 정제 |
| **BDK-R49-09** | P3 | **X13** `drive_write_service.dart` (1,109줄) | ① `ensureFolder`가 `files` 필드가 List가 아니면 캐스트 TypeError로 던짐(업로드 경로로 전파). ② `uploadFile` 성공 응답을 `resp.body`(latin1 기본)로 읽어 **한글 파일명 깨짐**. ③ `renameFile` 성공 응답 캐스트 TypeError 시 이름 변경 실패로 오보. ④ 직접 Google 토큰 갱신에서 문자열 `expires_in` TypeError → 워커로 우회. ⑤ `deleteFile`·`deleteWithCascade` catch 무음/미살균 로그. ⑥ `extract` 경로 `contentResp.body` latin1 | ① `rawFiles is List` 가드. ②·③·⑥ `utf8.decode(resp.bodyBytes)` + FormatException 가드. ④ `_parseExpiresIn` 사용. ⑤ `catch (e)` + `BodockErrorSanitizer.sanitize` 로깅 |
| **BDK-R49-10** | P3 | **X13** `bodock_kernel_update_service.dart` (1,306줄) · `bodock_web_platform_web.dart` (1,300줄) | ① `_pickAssetForCurrentOs`의 Windows 폴백 `!name.contains('mac') && .zip`이 **`*linux*.zip` 자산까지 Windows 업데이트로 선택** 가능. ② `version.json`의 `buildNumber`가 문자열이거나 `downloads`/`sha256` 모양이 다르면 캐스트 TypeError로 업데이트 조회 전체 실패. ③ `bodockHttpGet` 오류 로그가 URL·예외를 sanitize 없이 출력. ④ `_BodockWebSrcdocHost`(웹 `.web.BDM` iframe)에 `didUpdateWidget`이 없어 HTML이 갱신돼도 **이전 iframe 고정**. ⑤ `hosting/bdm/index.html` 루트(`bdm.753210.xyz/`)가 빈 CLOUD 목록만 표시, `bodock`/`meal`/`msgdock`/`bdm` 모바일 노치 안전 여백·`viewport-fit=cover` 누락 | ① Windows 매칭에서 `linux`·`mac`·`darwin` 제외. ② `_mapAt`/`_intAt` 방어 파싱. ③ `BodockErrorSanitizer.sanitize` 로깅. ④ `didUpdateWidget` 추가 + viewId 재등록. ⑤ bdm 루트 안내 패널(내장 모듈 바로가기 7종) + 인라인 `<style>`/`<script>` 해시를 `hosting/bdm/_headers` CSP에 동기화(style-src/script-src 정확 해시), 4개 페이지 `viewport-fit=cover` + `env(safe-area-inset-*)` 패딩 |

## 2. 크로스플랫폼 유지 체크리스트

- macOS·Linux·Windows·Android **전부 유지** — 삭제 0건.
- `_pickAssetForCurrentOs`의 Windows 폴백이 Linux 자산을 고르던 경로를 차단(리눅스 자산을 빼앗지 않음). 리눅스 빌드 워크플로 패치는 `evidence/bodock_linux_workflow_patch_2026-12-27.patch` 유지.

## 3. 기능 식별자 & 위생 가드

- 식별자 보존: `Bo-dock.exe`, `InstallDir='Bo-dock'`, `%LOCALAPPDATA%\Bo-dock-Installer`, `%APPDATA%\com.launcher3\Bo-dock`, `Bo-dock.app`, `Runner.rc` `ProductName "Bo-dock"` — 변경 0건.
- **새 빈 `catch` 0건** (4개 `lib` 루트 Dart 전수), **`pumpAndSettle(` 신규 0건** — `bodock_r49_deep_audit_test.dart`·`bodock_r49_class_audit_test.dart` 모두 `@Timeout(Duration(seconds: 60))` + bounded `pump`.
- `.github/workflows/*`·`firebase.json`·`.firebaserc`·`firebase.bodock-os.json`·`apps/bodock_tools/**` 변경 **0건**.
- `jiwhosboardest` 라이브 배포 호출 **0건**.

## 4. 신규/갱신 테스트

- `packages/bodock_kernel/test/bodock_r49_deep_audit_test.dart` (40 tests) — X3 재생목록 로드 경쟁·검증·제목 상한, X4 기록 병합·칩 커서·빈 상태, X5 `INVALID_RESPONSE`·expires clamp·redact, X6 파서 경계, X8 capability 허용목록·URL 가드·IPC 오류 봉투, X12 브랜드/헤더/타이틀바, X13 BDM 스펙 불변·teacher parity 손상 캐시·drive write·update 자산 선택.
- `apps/bodock_class/test/bodock_r49_class_audit_test.dart` (5 tests) — FolderDialog 40자 제한·빈 이름 안내·공백 축약·이름 유지, AOSP 월페이퍼 프리셋 전수 렌더.
- 기존 회귀: kernel 117 + 188 tests, class 33 tests, `tools/installer_tests/test_*.mjs` 57 tests, `test_local_bridge_and_static.py` 15 tests 모두 PASS.

## 5. 0.9.8 버전 범프 · 워크플로 보류 (유지)

- `evidence/bodock_0.9.8_bump_A_prepared_2026-12-27.patch`(§A) + `build.yml` `v0.9.7`(§B, 워크플로 권한 필요) + `evidence/bodock_linux_workflow_patch_2026-12-27.patch`는 한 PR로 함께 적용해야 매니페스트·태그 정합이 맞는다. 이번 라운드도 워크플로 무수정.

## 6. R49에서 다루지 않은 항목 (R50 후보)

- **Z1** `.github/workflows/deploy-web.yml` 정리(삭제된 `bodock_teacher_web`/`boteach` 참조) — 워크플로 권한 확보 후.
- **publish-latest-release `if` 가드**: `needs.build-macos.result == 'success'` 요구가 없어 macOS 잡이 cancelled여도 매니페스트가 발행된다(2026-12-27 04:28 KST main run `51989594589` attempt 3에서 `build-macos` cancelled → publish success → `release-manifest.json`에 macOS 자산 없음). 워크플로 패치 필요.
- **`pumpAndSettle(` 390건 마이그레이션**(상위 6파일 104건)은 이번 라운드 범위 외 유지.
- `BodockTier.fromString(null/미지 값) → first` 기본값은 레거시 매니페스트 호환을 위해 유지(감사 문서화만).
