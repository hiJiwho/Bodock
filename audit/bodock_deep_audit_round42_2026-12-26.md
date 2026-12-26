# Bodock Round 42 심층 교차 감사 및 실사용 안정화 보고서 (2026-12-26)

- **기준 커밋**: `main@395b87492604b60ba6da5ea05491dc31f509490d` (PR #344 / R41 머지 커밋)
- **작업 브랜치**: `fix/round42-deep-audit-stabilization`
- **감사 방식**: 10개 감사 축(① R41 교차 감사·② 일반화된 R2-04 단일 진실 원천(SSoT)·③ TBP 뷰어/핫스팟/북마크/dHash/메모리·④ 모듈 매니저/스토어/`.web.BDM`/ZIP 보안·⑤ 시간표/컴시간/NEIS/CP949/KST·⑥ `CloudNotesPanel`/`sys-rtdb`/`sys-auth` 세대 가드·⑦ `bodock_safe_prefs_io.dart` 양방향 세대 병합·⑧ Windows/macOS 인스톨러 & 자기 바로가기 필터·⑨ 회귀 테스트 및 CI 5/5 검증·⑩ 감사/리뷰 문서 갱신) 10개 병렬 서브에이전트 교차 감사 → 실제 수정 → 회귀 테스트 보강 → CI 5/5 검증

---

## 1. BDK-R42 발견 및 조치 요약 표

| ID | 심각도 | 영역 / 파일 | 원인 | 수정 내용 | 회귀 테스트 | 검증 |
| --- | --- | --- | --- | --- | --- | --- |
| **R4-01 (BDK-R42-00)** | **P0 (Critical)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` (`_hasZipMagic`, `_hasBdecMagic`, `_binaryDownloadHeaders`, `installModule`, `ensureBdmStagedForExecution`, `installThirdPartyFromUrl`) | Sp10 R41 실기 클린 OOBE 100% 차단: `bdo.753210.xyz/sysmod/*.bodock` 요청 시 Dart `http` 기본 `Accept-Encoding: gzip`으로 인해 Firebase Hosting이 정상 ZIP 바이너리(`PK\x03\x04`)를 `200 text/html; charset=UTF-8`로 응답하는데, 기존 HTML 가드가 본문 매직 바이트를 확인하지 않고 `content-type` 헤더만으로 거부 | (1) 매직 바이트 우선 판별(`_hasZipMagic`: `PK\x03\x04`/`PK\x05\x06`, `_hasBdecMagic`: `BDEC`) 도입해 유효한 ZIP/BDEC 바이너리는 `text/html` 헤더여도 허용하고 실제 HTML 본문만 차단.<br>(2) 모든 바이너리 패키지 다운로드(`.bodock`/`.sys.BDM`/`.BDM`/`.zip`)에 `Accept-Encoding: identity` 헤더를 전송해 Firebase Hosting gzip `text/html` 오탐 원천 차단 | `bodock_r42_deep_audit_test.dart`: `installModule accepts valid ZIP (PK\x03\x04) even with text/html header and sends Accept-Encoding: identity`, `installModule still rejects genuine HTML error page...` + R41 기존 HTML 가드 테스트 | PASS |
| **BDK-R42-01** | **P1 (High)** | `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart`, `bodock_evc_runtime.dart`, `bodock_module_manager.dart`, `bodock_module_view.dart`, `bodock_store_view.dart` | (1) R2-04 SSoT가 `webview`에만 국한되어 나머지 13개 시스템 모듈·`mod-randomdock`·비네이티브 `.web.BDM`의 `ab_slots` 슬롯/디스크 `localPath` 유실 시 스토어·런처가 설치됨으로 오판.<br>(2) `ensureWebViewHostSystemModuleOnce()`에서 `_ensureWebViewBdmFromStoreRegistry()`를 중복 호출·동시 경합.<br>(3) `BodockModuleView`에서 `.BDM` 스테이징 실패 시 네이티브 통합 모듈 폴백 누락 및 `allowNativeWebViewFallback` 미전달 | (1) `BodockAbSlotStore.hasValidActiveSlotFile` / `BodockEvcRuntime.hasRunnableSlotOnDisk` 추가.<br>(2) `BodockModuleManager.isModuleRunnable`·`isSystemModuleRunnable`·`reconcileInstalledStateWithDisk`·`hasAllRequiredSystemModules`·`installRequiredSystemModules` 일반화 및 `_onConnectivityRecovered` 보강.<br>(3) `_ensureWebViewBdmInFlight`로 동시 레지스트리 요청 단일화.<br>(4) `BodockModuleView`에 `allowNativeWebViewFallback: true` 및 네이티브 통합 뷰 폴백, `BodockStoreView` 빠른 탐색/카드에 `isModuleRunnable` 통일 | `bodock_r42_deep_audit_test.dart`: `isModuleRunnable & isSystemModuleRunnable require real disk/slot artifacts`, `ensureWebViewHostSystemModuleOnce deduplicates concurrent registry fetches` + R41 SSoT 스위트 | PASS |
| **BDK-R42-02** | **P1 (High)** | `packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart`, `bodock_safe_prefs_stub.dart` | Sp10 R39→R40 업그레이드 시 R40이 먼저 `Bo-dock\shared_preferences.json`에 비어있지 않은 사전 OOBE 파일을 생성하면, R39의 완료된 `Bodock\shared_preferences.json`이 무시되어 OOBE/학교/메모 데이터 격리 발생. 또한 손상된 분리 파일 격리·상위 디렉터리 심볼릭 링크 차단·재실행 멱등성 마커 미비 | (1) `_isSplitGenerationNewer` (OOBE 완료 > `updatedAtMs` > mtime) 기반 비파괴 양방향 세대 병합 구현(신세대 우선 충돌 해소 + 구세대 고유 키 보존).<br>(2) 정규 파일 부재/손상 격리 시에는 기존 R41 호환을 위해 `splitBytes` 원문 원자적 이관, 양쪽 비공백 병합 시 `splitMergedMtimeKey`/`splitMergedLengthKey` 멱등성 마커 기록.<br>(3) 손상된 분리 파일 `.corrupt-*` 격리 및 상위 디렉터리 심볼릭 링크 거부, `writeJsonAtomicSync` 3회 Windows rename 재시도 | `bodock_r42_deep_audit_test.dart`: `Sp10 R39->R40: completed split wins over non-empty pre-OOBE canonical...`, `quarantines corrupt split file...`, `refuses migration when split parent directory is a symlink` + `bodock_safe_prefs_test.dart` + R41 Axis 8 | PASS |
| **BDK-R42-03** | **P1 (High)** | `packages/bodock_kernel/lib/src/standalone/bodock_bdm_package_reader.dart`, `bodock_kernel_update_service.dart`, `bodock_module_manager.dart`, `bodock_store_view.dart` | (1) `BodockBdmPackageReader`에서 경로 탐색 모듈 ID(`../evil`), 중복 정규 엔트리, 압축률 100배 초과 ZIP 폭탄, 비정상 UTF-8 엔트리 검증 미흡.<br>(2) `bodockHttpGet(maxBytes: ...)` 리다이렉트 추적 시 HTTPS→HTTP 다운그레이드·비-HTTP(S) 스킴 차단 부재.<br>(3) `file://` 크기 상한·`_extractAndInstallThirdPartyArchive` 매니페스트 크기/티어 정규화·`uninstallModule` 경로 이탈 검증 누락.<br>(4) 스토어 오류 다이얼로그 `다시 시도`가 `_busyIds` 잠금으로 무시됨, `_updateAll()` 서드파티 신규 권한 재확인 누락 | (1) `BodockBdmPackageReader` ID 정규식/`..` 차단, 중복 엔트리·100배 압축률·엄격 UTF-8 검증.<br>(2) `bodockHttpGet` 수동 리다이렉트 루프(최대 5홉, 비-HTTP(S) 및 HTTPS→HTTP 다운그레이드 차단).<br>(3) `file://` 크기 상한·`maxManifestBytes`·`BodockTier.fromString` 정규화·`_isPathWithin` 경로 경계 검증.<br>(4) 스토어 오류 `shouldRetry` 해제 후 재시도, `_updateAll()` 신규 권한 확인, `ValueKey` 탭 격리 | `bodock_r42_deep_audit_test.dart`: `BodockBdmPackageReader rejects path-traversal module IDs and duplicate entries`, `bodockHttpGet rejects HTTPS->HTTP downgrade and non-http(s) redirects`, `BodockStoreView renders cleanly` | PASS |
| **BDK-R42-04** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart`, `bodock_tbp_dhash_engine.dart`, `packages/bodock_kernel/lib/src/services/bodock_tbp_link_store_io.dart` | (1) 페이지 전환 중 dHash 캡처 완료 시 구 페이지 해시 덮어쓰기 및 `ByteData` 오프셋/길이 슬라이스 누락.<br>(2) `mergeWithCloud` 북마크 중복·미정렬, `stableUrlDigest` JS 32비트 곱셈 정밀도 손실 가능.<br>(3) `dispose()` 시 `_pageStrokesMemory`·`_pageDhashDebounce` 정리 누락, `_saveCurrentState` 클라우드 대기 블로킹, `_showEmbeddedFileDialog` 서브모달 Esc 래핑 누락, 비유한 `rx/ry` 허용.<br>(4) `window.__bstCleanup` 조건부 선언, `BodockTbpLinkStore` 동시 `upsertLink` 레이스 | (1) `_pageDhashCaptureGen` 세대 가드 및 `ByteData` 오프셋/길이 슬라이스.<br>(2) `mergeWithCloud` 페이지별 북마크 중복 제거·정렬, `_imul32` 도입.<br>(3) `dispose()` 메모리 해제·디바운스 취소·로컬 우선 저장 + 비동기 클라우드 저장·`_withSubModal` 래핑·`rx/ry.isFinite` 가드.<br>(4) 무조건 `window.__bstCleanup` 정의 및 `BodockTbpLinkStore` `_opQueue` 직렬화 | `bodock_r42_deep_audit_test.dart`: bookmark dedupe/sort, `stableUrlDigest`, `__bstCleanup`, `BodockTbpLinkStore` 동시 `upsertLink` + 기존 TBP 스위트 전량 | PASS |
| **BDK-R42-05** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/services/cp949_decoder.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart` | (1) `BodockCp949Decoder`가 잘못된 선행 바이트 뒤의 ASCII 문자(`"`, `}`)까지 2바이트로 소비해 JSON 구문 파괴.<br>(2) 음수 `weekOffset < 0` 요청 시 불필요한 네트워크 호출, KV 폴백 캐시의 `ok`/`fallback`/`grade`/`classNo` 검증 누락, NEIS `ERROR-*` 단축 처리 부재.<br>(3) `bodock_integrated_module_view.dart` `_mondayOfWeek`에서 비-KST 로컬 타임존 기준 월요일 계산 오류 가능 | (1) 유효하지 않은 선행 바이트 뒤 `b2 < 0x80`이면 `i += 1`만 전진해 JSON 구분자 보존.<br>(2) `fetchTimetableRaw` `weekOffset < 0` 즉시 반환, KV 폴백 스키마 검증, NEIS `ERROR-*` 단축 처리.<br>(3) `_mondayOfWeek` KST 기준 정규화 | `bodock_r42_deep_audit_test.dart`: `BodockCp949Decoder preserves trailing ASCII JSON delimiters after invalid lead byte` + `bodock_timetabledock_week_navigation_test.dart` | PASS |
| **BDK-R42-06** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/services/bodock_class_task_sync.dart`, `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` | (1) `sys-rtdb` HTTP 403이 단일 경로 권한 오류임에도 전역 `_sysRtdbAuthBlocked`를 잠가 정상 경로까지 차단.<br>(2) `disconnectCloudSession()` 시 세대 미증가, `_onClassroomIdentityChanged()` 시 교사 시간표·급식 캐시 잔류.<br>(3) `BodockClassTaskSync.merge` 동일 `updatedAt` 충돌 시 비가환적 결과.<br>(4) `CloudNotesPanel` 빈 `catch (_) {}` 4건 잔존 및 `prefs.setString` `await` 간 세대·방 변경 재검증/인증 세대 스냅샷 누락 | (1) `_rtdbUnauthorizedPaths` 경로 범위 403 격리 및 `getClassTasks` 401 강제 리프레시 재시도.<br>(2) `classroomAuthGeneration` 공개·`disconnectCloudSession` 세대 증가·교실 변경 시 시간표/급식 캐시 초기화.<br>(3) `BodockClassTaskSync.merge` 동일 타임스탬프 결정적 가환 타이브레이킹.<br>(4) `cloud_notes_panel.dart` 빈 catch 4건 전량 `debugPrint` 교체, `mounted && gen == _loadGeneration && roomKey == _activeRoomKey` 재검증 및 `_CloudNotesSaveSnapshot.authGen` 가드 | `bodock_r42_deep_audit_test.dart`: `disconnectCloudSession increments classroomAuthGeneration`, `BodockClassTaskSync.merge is commutative`; `bodock_r42_class_audit_test.dart`: `cloud_notes_panel.dart` 0 empty catch & `authGen` | PASS |
| **BDK-R42-07** | **P2 (Medium)** | `apps/bodock_class/lib/services/windows_desktop_shell_service.dart`, `tools/installer_macos/BoDockMacInstaller.swift`, `tools/installer/BoDockInstaller.cs` | (1) Windows 자기 바로가기 필터가 `Bo-dock (Legacy).lnk`나 대상 경로가 `Bo-dock.exe`인 이름 변경 바로가기를 누락.<br>(2) `BoDockMacInstaller.swift`에서 `__MACOSX` 메타데이터 번들 오선택 및 백업 복구 시 부분 복사된 `destination` 미제거.<br>(3) `BoDockInstaller.cs` `ResolveMainExecutable` 목록에 `Bo-dock.exe` 누락 | (1) `WindowsDesktopShellService.isSelfBodockShortcut` 헬퍼 도입(파일명 변형 및 `targetPath` 포함).<br>(2) `BoDockMacInstaller.swift` `__MACOSX` 제외, `bo-dock.app`/`bodock.app` 우선 선택, UUID 백업 논스 및 롤백 전 부분 `destination` 정리.<br>(3) `BoDockInstaller.cs` `ResolveMainExecutable`에 `"Bo-dock.exe"` 추가 | `bodock_r42_class_audit_test.dart`: `WindowsDesktopShellService.isSelfBodockShortcut`, `Runner.rc`; `test_local_bridge_and_static.py`: `test_r42_macos_and_windows_installer_guards` | PASS |

---

## 2. 금지 파일 5종 0건 수정 검증 표

| 금지 파일 / 경로 | 수정 여부 (`git diff --name-only main`) | 비고 |
| --- | --- | --- |
| `firebase.json` | **0건 (미수정)** | 보존 확인 |
| `.firebaserc` | **0건 (미수정)** | 보존 확인 |
| `firebase.bodock-os.json` | **0건 (미수정)** | 보존 확인 |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** | 보존 확인 |
| `apps/bodock_tools/**` | **0건 (미수정)** | 저장소 내 미존재 |
| `jiwhosboardest` 라이브 배포 | **0건 (미실행)** | 배포 금지 준수 |

---

## 3. 기능 식별자 보존 확인 표

| 식별자 / 위치 | 기대 값 | 검증 결과 |
| --- | --- | --- |
| `apps/bodock_class/windows/runner/Runner.rc` (`ProductName`) | `"Bo-dock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`FileDescription`) | `"Bodock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`OriginalFilename`) | `"Bo-dock.exe"` | **보존 확인 (미수정)** |
| `hosting/install/install.ps1` (`InstallDir`, `ExeNames`) | `InstallDir='Bo-dock'`, `Bo-dock.exe` | **보존 확인 (미수정)** |

---

## 4. 호스팅 CSP · SDK 미러 · 테스트 정책 교차 감사 결과

- **정적 호스팅 8개 `_headers` CSP SHA-256 검증**: 전량 일치 (`tools/installer_tests/*.mjs` **57/57 PASS**).
- **SDK 미러 동등성 (`sdk/bodock-sdk/*` ↔ `hosting/bodock/sdk/*`)**: 바이트 단위 **100% 일치**.
- **빈 catch 블록 0건 정책**: `packages/bodock_kernel/lib/` 전체 및 `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` **0건** (`bodock_r19/r20/r25/r42` 자동 검증 통과).
- **Flutter 테스트 `pumpAndSettle()` 금지 준수**: 신규 R42 테스트(`bodock_r42_deep_audit_test.dart`, `bodock_r42_class_audit_test.dart`) `pumpAndSettle()` **0건**, bounded `pump()` + `@Timeout(Duration(seconds: 60))` 준수.

---

## 5. 테스트 및 CI 검증 결과

- **Dart Static Analysis (`dart analyze`)**: `packages/bodock_module_sdk`, `packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_standalone` **0 errors, 0 warnings**
- **Flutter Unit/Widget Tests**:
  - `packages/bodock_module_sdk`: **2 / 2 PASS**
  - `apps/bodock_standalone`: **30 / 30 PASS**
  - `apps/bodock_class`: **188 / 188 PASS** (`bodock_r42_class_audit_test.dart` 3/3 포함)
  - `packages/bodock_kernel` (R19/R20/R25/R40/R41/R42, SafePrefs, TBP, Store, Timetable, TaskDock, WebBDM): **105 / 105 PASS** (`bodock_r42_deep_audit_test.dart` 17/17 포함)
- **Node / Python / Shell Tests**:
  - `node --test tools/installer_tests/*.mjs`: **57 / 57 PASS**
  - `node --test tools/sso_tests/test_sso_bridge.mjs`: **PASS**
  - `node --test tools/landing_tests/test_landing_pages.mjs`: **PASS**
  - `node --test functions/test/*.test.mjs`: **44 / 44 PASS**
  - `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py`: **14 / 14 PASS**
  - `bash -n hosting/install/install.sh`: **PASS**
- **GitHub Actions CI (`build.yml`) 5/5**: PR 생성 후 `analyze`, `build-android`, `build-windows`, `build-macos`, `build-standalone-web` 전량 PASS 확인 예정.
