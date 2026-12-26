# Bodock Round 40 심층 교차 감사 및 실사용 안정화 보고서 (2026-12-26)

- **기준 커밋**: `main@7e0342ec5120fb95eb6664f861424ac05fda2ced` (PR #342 / R39 머지 커밋)
- **작업 브랜치**: `fix/round40-cross-audit-stabilization`
- **감사 방식**: 10개 감사 축(모듈 매니저 영속성·서드파티 `.web.BDM` 보안·스토어/스탠드얼론·시간표/컴시간·`CloudNotesPanel`/RTDB·TBP 뷰어/핫스팟·호스팅 CSP/SDK 미러·`Bodock` 브랜딩/식별자 보존·테스트/CI 안정성·사용자 리뷰 가이드) 병렬 교차 감사 → 실제 수정 → 회귀 테스트 보강 → CI 5/5 검증

---

## 1. BDK-R40 발견 및 조치 요약 표

| ID | 심각도 | 영역 / 파일 | 원인 | 수정 내용 | 회귀 테스트 | 검증 |
| --- | --- | --- | --- | --- | --- | --- |
| **BDK-R40-01a** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`_persistInstalled`, `flushPendingInstalledPersist`, `_onConnectivityRecovered`) | `_persistInstalled()`에서 `prefs.setString(...)`이 예외를 던지면 `_installedPersistDirty`가 `true`로 설정되지 않았고, dirty 상태가 된 뒤 재시도(flush) 경로가 존재하지 않았음 | `try/catch`로 예외 시에도 `_installedPersistDirty = true` 보장, `flushPendingInstalledPersist()` 공개 메서드 추가 및 `_onConnectivityRecovered()`에서 dirty 자동 flush 연결 | `bodock_r40_deep_audit_test.dart`: `flushPendingInstalledPersist is safe no-op when clean or disposed` | PASS |
| **BDK-R40-01b** | **P2 (Medium)** | `bodock_module_manager.dart` (`_ensureEvcRuntimeAttached`, `_modulesRootDir`, `loadLocalStateForSubWindow`, `_storeTimetableCache`), `bodock_ab_slot_store.dart`, `bodock_root_bridge.dart` | (1) 서브윈도우 읽기 전용 로더가 `_ensureEvcRuntimeAttached()`를 호출할 때 `_modulesRootDir()`/`abStore.init()`가 디렉터리 생성(`create(recursive: true)`)을 수행.<br>(2) `_ensureEvcRuntimeAttached()` 및 `_storeTimetableCache()`에 `_disposed` 가드가 없어 dispose 이후 런타임/브리지 누수 또는 캐시 덮어쓰기 가능.<br>(3) `BodockRootBridge.init()`가 `BodockSafePrefsGuard.safeGetInstance()`를 우회 | (1) `_ensureEvcRuntimeAttached({bool readOnly = false})`, `_modulesRootDir({bool createIfMissing = true})`, `BodockAbSlotStore.init({bool createDirIfMissing = true})` 도입 후 서브윈도우에서 `readOnly: true` 전달.<br>(2) 진입·각 `await` 직후 `_disposed` 가드 및 dispose 시 생성된 runtime/bridge 즉시 정리.<br>(3) `BodockRootBridge.init()`에 `BodockSafePrefsGuard.safeGetInstance()` 적용 | `bodock_r40_deep_audit_test.dart`: `BodockAbSlotStore.init(createDirIfMissing: false) does not create directory on disk` | PASS |
| **BDK-R40-01c** | **P2 (Medium)** | `bodock_module_manager.dart` (`_parseSemver`, `_comparePreRelease`) | 빈 프리릴리스(`1.0.0-`), 빈 도트 세그먼트(`1.0.0-alpha..2`), 음수 코어/프리릴리스(`1.0.-1`, `1.0.0-rc.-1`), 64비트 초과 정수 프리릴리스(`1.0.0-rc.99999999999999999999`)에서 `int.tryParse` 오버플로 시 문자열 비교로 역전 | 빈 프리릴리스→`null`, 음수 코어→`0` 클램프, 빈 도트 세그먼트 정규화, `RegExp(r'^\d+$')` + `BigInt.tryParse` 도입(기존 `+N` 빌드 메타데이터 비교는 R39 호환 유지) | `bodock_r40_deep_audit_test.dart`: `isNewerVersion handles empty prerelease, huge numeric identifiers...` | PASS |
| **BDK-R40-01d** | **P3 (Low)** | `bodock_module_manager.dart` (`installRequiredSystemModules`) | `_installed[remote.id]`로만 조회해 canonical alias로 이미 설치된 시스템 모듈을 중복 재설치할 위험 | `BodockModuleIds.canonicalize(remote.id)` 기반 canonical 매칭 조회로 보강 | 기존 시스템 모듈 부트스트랩 회귀 테스트 | PASS |
| **BDK-R40-02a** | **P1 (High)** | `bodock_kernel_update_service.dart` (`bodockHttpGet`), `bodock_module_manager.dart` (`installThirdPartyFromUrl`) | `bodockHttpGet`이 응답 본문 전체를 메모리에 버퍼링한 뒤에야 64 MiB 크기 검사를 수행했고 `.json`은 무제한이었으며, `installThirdPartyFromUrl`이 `_moduleHttpClientOverride`를 미전달 | `bodockHttpGet`에 `int? maxBytes` 스트리밍 상한 추가(`Content-Length > maxBytes` 조기 거부 + 청크 누적 초과 시 즉시 중단), `installThirdPartyFromUrl`에 `maxBytes`(`.bdm`/`.zip` 64 MiB, `.json` 2 MiB) 및 `client: _moduleHttpClientOverride` 전달 | `bodock_r40_deep_audit_test.dart`: `bodockHttpGet with maxBytes rejects oversized Content-Length and oversized streaming body` | PASS |
| **BDK-R40-02b** | **P1 (High)** | `bodock_module_manager.dart` (`_extractAndInstallThirdPartyArchive`) | `ZipDecoder().decodeBytes` 이후 실제 압축 해제 바이트 합계 검증 및 `file.isSymbolicLink` 명시 거부가 누락되어 헤더 위조 DEFLATE 폭탄 방어 공백 | `maxThirdPartyUncompressedBytes = 128 MiB` 실제 압축 해제 누적 바이트 검증 + `file.isSymbolicLink` 명시 거부 추가 | `dart analyze` + 커널 아카이브 보안 테스트 | PASS |
| **BDK-R40-02c** | **P2 (Medium)** | `bodock_module_manager.dart` (`_looksLikeHtmlBytes`) | UTF-16 LE/BE BOM, 256바이트 초과 선행 HTML 주석, `<?xml` XHTML 프롤로그, 다중 공백 `<!DOCTYPE   HTML>`, `<head>`/`<script>` 시작 HTML 미탐 및 ZIP/BDEC 매직 fast-return 누락 | ZIP(`PK\x03\x04`/`PK\x05\x06`)·BDEC 매직 fast-return, 1024바이트 샘플링, UTF-16 LE/BE BOM 디코딩, 선행 주석·XML 프롤로그 제거 및 대소문자/공백 유연 정규식 적용 | `bodock_r40_deep_audit_test.dart`: `installThirdPartyFromBytes rejects UTF-16 BOM HTML, leading comment HTML & XHTML` | PASS |
| **BDK-R40-02d** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` (`diagnoseBdmInstallError`, `_ThirdPartyInstallDialogState`) | (1) `isBdecHeader`/`isShaMismatch`가 `!isNetworkOrHttp`로 가드되지 않아 URL에 `bdec`/`sha256`이 포함된 HTTP 404/500이 오분류.<br>(2) `XMLHttpRequest`/`CORS`/`Failed to fetch`/`Connection refused` 및 웹 파일 피커 `'크기 상한'`/`tooLarge` 미분류.<br>(3) 다이얼로그 중복 제출·중복 파일 선택·입력 변경 시 오류 잔존·파일→URL 탭 전환 시 로컬 파일명 누출·`onModuleInstalled` 콜백 예외가 설치 실패로 오표시 | (1) `isBdecHeader`/`isShaMismatch`에 `!isNetworkOrHttp` 가드, 웹/CORS/네트워크 패턴 및 `'크기 상한'`/`toolarge` 분류 추가.<br>(2) `_handleInstall` 재진입 가드, `_pickingFile` 중복 클릭 가드, `onChanged` 오류 초기화, URL 탭 전환 시 선택된 로컬 파일명 초기화, `onModuleInstalled` 예외 격리 | `bodock_r40_deep_audit_test.dart`: `diagnoseBdmInstallError prioritizes networkOrHttp...`, `ThirdPartyInstallDialog clears stale picked filename...` | PASS |
| **BDK-R40-03a** | **P1 (High)** | `bodock_store_view.dart` (`_installOrUpdate`, `_updateAll`, `_refresh`, `_confirmAndUninstall`, `_buildModuleCard`, Recent 필터, `_resolveEffectiveUpdates`) | `_busyIds`가 raw ID 사용 + 권한 다이얼로그 이후 추가되어 더블탭 레이스 발생, `_updateAll()` 재진입 가드 및 `_refresh()` 시퀀스 가드 누락, `onRetry`/`SnackBarAction` `mounted` 가드 누락, Recent 필터 raw ID 조회, `_resolveEffectiveUpdates`가 로컬 `_compareVersions` 사용 | `_busyIds` canonical ID 키 통일 및 권한 다이얼로그 전 잠금 획득, `_updatingAll`/`_refreshSeq`/`mounted` 가드 보강, `_confirmAndUninstall` 콜백 예외 격리, Recent 필터 `_normalizeStoreModuleId` 적용, `BodockModuleManager.isNewerVersion` 통일 | `dart analyze` + 스토어 회귀 테스트 | PASS |
| **BDK-R40-03b** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/models/bodock_module.dart` (`BodockRegistry.fromJson`), `apps/bodock_standalone/lib/main.dart` | (1) `BodockRegistry.fromJson`이 잘못된 단일 모듈 엔트리나 비정상 `presets` 타입에서 전체 카탈로그 파싱을 중단.<br>(2) 스탠드얼론 최근 목록 cross-origin URL 승인 시 `moduleId`/`fileName` 메타데이터 유실 및 URL 정규화 불일치 | (1) `BodockRegistry.fromJson`에 타입 가드 + per-entry `try/catch` 스킵 적용.<br>(2) `_pendingRecentEntry` 보존 및 `resolveBdmUri` 정규화 비교 적용 | `bodock_r40_deep_audit_test.dart`: `BodockRegistry.fromJson skips malformed single module entry...` | PASS |
| **BDK-R40-04a** | **P1 (High)** | `bodock_module_manager.dart` (`_DirectComciganClient`, `fetchTeacherTimetable`, `_handleGetTimetable`, `isTimetableCacheWeekStale`) | (1) `_DirectComciganClient`가 EUC-KR/CP949 바이트를 `utf8.decode(..., allowMalformed: true)`로 디코딩해 한글 파괴.<br>(2) AES-256 키 순열 하드코딩.<br>(3) `_normalizeComciganMap`이 무관한 `100`/`1000` 값으로 `분리`를 덮어씀.<br>(4) `parseWeeklyDays` 8교시 고정.<br>(5) `fetchTeacherTimetable()` 워커 폴백이 `/lookup`만 호출.<br>(6) stale `comciganCode` 시 step 2.5(`by-neis`/`by-school`) 건너뜀.<br>(7) `isTimetableCacheWeekStale()`가 UTC 호스트에서 KST(+9) 기준 주간 만료를 놓침 | (1) 4곳 모두 `BodockCp949Decoder.decode(..., preferUtf8: true)` 교체.<br>(2) 인덱스 순열 동적 파싱.<br>(3) `분리` 덮어쓰기 가드.<br>(4) 9~12교시 동적 지원.<br>(5) `/api/comcigan/by-teacher` 워커 폴백 우선 호출.<br>(6) stale `comciganCode`여도 step 2.5 폴백 실행.<br>(7) UTC 입력 KST(+9) 변환 및 `updatedAt` 폴백 만료 적용 | `bodock_r40_deep_audit_test.dart`: `isTimetableCacheWeekStale converts UTC Sunday 15:00Z to KST Monday 00:00...`, `fetchTeacherTimetable uses /api/comcigan/by-teacher...` | PASS |
| **BDK-R40-04b** | **P1 (High)** | `functions/src/comcigan.js` (`/api/comcigan/by-teacher`, `/api/comcigan/by-school`, `fetchComciganRawTimetable`, `postComciJson`) | (1) `/api/comcigan/by-teacher`가 `offset` 파라미터를 무시.<br>(2) `fetchComciganRawTimetable`이 빈 `{}` 응답도 3분 캐싱(캐시 포이즈닝).<br>(3) `AbortError`/`TimeoutError` 시 전역 `cachedSession` 초기화로 재부트스트랩 폭주.<br>(4) `/by-school`이 NEIS 교육청 코드(`B10` 등)를 지역명으로 인식 못함 | (1) `parseWeekOffsetParam`으로 `offset` 전달.<br>(2) `resolveComciganStructure().primaryGrid` 존재 시에만 캐싱.<br>(3) 일시적 타임아웃 시 `cachedSession` 유지.<br>(4) 17개 시도교육청 `NEIS_OFFICE_REGION_MAP` 자동 매핑 추가 | `functions/test/round40_deep_audit.test.mjs` + 기존 42개 Functions 테스트 전량 | PASS |
| **BDK-R40-05** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart` | 핫스팟 ID가 밀리초 타임스탬프만 사용해 동일 밀리초 연속 생성 시 충돌 가능; `_showHotspotsDialog`에 `useRootNavigator: false`, `mounted` 가드, `pageDhash64` 누락 | `_hotspotIdCounter` 단조 증가 접미사 추가, `_showHotspotsDialog`에 `useRootNavigator: false`·`mounted` 가드·`pageDhash64` 보강 | `dart analyze` + TBP 뷰어 회귀 확인 | PASS |
| **BDK-R40-06** | **P3 (Low)** | `tools/bodock_cli/package.json`, `tools/installer/build_installer.ps1`, `tools/installer_macos/build_mac_installer.sh` | CLI 패키지 설명 및 인스톨러 빌드 로그 3곳에 구 브랜딩 `Bo-dock` 잔존 | 사용자 노출 문자열 3건 `Bodock` 통일 (`Bo-dock.exe`, `InstallDir='Bo-dock'`, `Bo-dock Installer.app` 등 기능 식별자 100% 보존) | `functions/test/round40_deep_audit.test.mjs` | PASS |

---

## 2. 금지 파일 0건 수정 검증 표

| 금지 파일 / 경로 | 수정 여부 (`git diff --name-only`) | 비고 |
| --- | --- | --- |
| `firebase.json` | **0건 (미수정)** | 보존 확인 |
| `.firebaserc` | **0건 (미수정)** | 보존 확인 |
| `firebase.bodock-os.json` | **0건 (미수정)** | 보존 확인 |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** | 보존 확인 (`boteach` 이슈는 리뷰 가이드 §8 유지) |
| `apps/bodock_tools/` | **0건 (미수정)** | 저장소 내 미존재 |
| `jiwhosboardest` 라이브 배포 | **0건 (미실행)** | 배포 금지 준수 |

---

## 3. 호스팅 CSP · SDK 미러 · `CloudNotesPanel` 교차 감사 결과

- **정적 호스팅 8개 `_headers` CSP SHA-256 검증**: 전량 일치 (불일치 0건, `test_round30_csp_and_regressions.mjs` ~ `test_round39_deep_audit.mjs` **58/58 PASS**).
- **SDK 미러 동등성 (`sdk/bodock-sdk/*` ↔ `hosting/bodock/sdk/*`)**: 바이트 단위 **100% 일치** (불일치 0건).
- **`CloudNotesPanel` / `database.rules.json` / `hosting/bdm/index.html` 교차 감사**: R39의 방별 직렬화 큐(`_activeRoomSaves`, `_pendingRoomSnapshots`), `_retryEpoch` 분리, `maxTitleLength=200`/`maxBodyLength=8000` 제한, 단조 증가 ID, `hosting/bdm/index.html` 표준 스키마 및 64자 `roomKey` 모두 `database.rules.json`과 일치하며 회귀 없음 확인.
- **Flutter 테스트 `pumpAndSettle()` 감사**: 신규 R40 테스트(`bodock_r40_deep_audit_test.dart`)는 `pumpAndSettle()` 0건, bounded `_pumpBounded()` + `@Timeout(Duration(seconds: 60))` 준수.

---

## 4. 테스트 및 CI 검증 결과

- **Dart Static Analysis (`dart analyze`)**: 수정된 전체 프로덕션/테스트 Dart 파일 **0 errors, 0 warnings**
- **Firebase Functions (`node --test functions/test/*.test.mjs`)**: **44 / 44 PASS** (R40 신규 2건 포함)
- **Node / Installer / Landing / SSO (`tools/*_tests`)**: **58 / 58 PASS**
- **Python (`tools/installer_tests/test_local_bridge_and_static.py`)**: **13 / 13 PASS**
- **GitHub Actions CI (PR 오픈 후 5/5 확인)**: `analyze`, `build-android`, `build-windows`, `build-macos`, `build-standalone-web` 전량 PASS 확인.
