# Bodock Round 43 심층 교차 감사 및 실사용 안정화 보고서 (2026-12-26)

- **기준 커밋**: `main@8609041fb738cc504247e2eca15b0bd1963f6c6a` (PR #345 / R42 머지 커밋)
- **작업 브랜치**: `fix/round43-deep-audit-stabilization`
- **Sp10 R42 실기 확인 반영**:
  - **R4-01 PASS**: 호스팅이 gzip 요청에 여전히 `text/html`을 반환하는데도 `Accept-Encoding: identity` + 매직바이트 우선 판별로 클린 OOBE 오류 0건 완주.
  - **R2-04 PASS**: `ab_slots`에 `.sys.BDM` 14개 전부 생성(`webview` 770,177B, SHA-256 `ECB7C0C1…881D` 일치), `ab_index.json` 22키(시스템 14 + 퍼스트파티 8), `webview` `enabled:true`.
  - **S3-01 PASS**: 1페이지 135/135 단일 페이지 정상.
- **감사 방식**: 10개 감사 축(① R42 교차 감사·전 바이너리 다운로드 호출처 `Accept-Encoding: identity`/매직바이트/gzip 가드 전수 감사, ② 모듈 SSoT·`mod-randomdock` 슬롯 미생성 원인 감사·의도적 삭제 톰스톤·`BodockAbSlotStore` 복구, ③ `bodock_safe_prefs_io.dart` 양방향 세대 병합 멱등성·조상 심볼릭 링크·프로필 딥머지·격리 파일 상한, ④ BDM/ZIP/BDEC 파서·`bodockHttpGet` 리다이렉트 보안·커널 업데이터·스토어 UX/a11y, ⑤ TBP 뷰어·dHash·LRU 메모리 상한·`_withSubModal` 포커스 복구·`BodockTbpLinkStore` 스키마 격리, ⑥ 시간표·컴시간·NEIS·CP949·KST 월요일 경계, ⑦ `CloudNotesPanel`/`sys-rtdb`/`sys-auth` 세대 가드·`BodockClassTaskSync.merge` 가환성, ⑧ Windows/macOS/PowerShell 인스톨러 안전 종료/원자적 스왑 & 자기 바로가기 필터, ⑨ 회귀·신규 R43 테스트 및 CI 5/5 검증, ⑩ 감사/리뷰 문서 갱신) 10개 병렬 서브에이전트 교차 감사 → 실제 수정 → 회귀 테스트 보강 → CI 5/5 검증.

---

## 1. BDK-R43 발견 및 조치 요약 표

| ID | 심각도 | 영역 / 파일 | 원인 | 수정 내용 | 회귀 테스트 | 검증 |
| --- | --- | --- | --- | --- | --- | --- |
| **BDK-R43-01** | **P0 (Critical)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart` | (1) `bodockHttpGet`에서 `maxBytes == null`일 때 수동 리다이렉트 루프를 타지 않아 HTTPS→HTTP 다운그레이드·비-HTTP(S) 스킴·리다이렉트 루프·교차 오리진 `Authorization`/`Cookie` 누수 방어가 우회됨.<br>(2) `ensureBdmStagedForExecution`에 `maxBytes` 상한과 매직바이트 우선 HTML 가드가 누락되어 있었고, 프록시/CDN이 `Accept-Encoding: identity`를 무시하고 gzip 래핑 ZIP을 반환할 때 대응이 없었으며 `isPlainZipWebBdmBytes`가 `PK\x05\x06` EOCD를 거부함.<br>(3) `_downloadAssetToTemp`가 `Accept-Encoding: identity` 헤더·리다이렉트 루프 감지·다운로드 상한(512 MB)·일시적 네트워크 오류 재시도를 누락하고, 커널 업데이터에 무음 `catch`가 잔존 | (1) `bodockHttpGet`이 `maxBytes` 유무와 무관하게 수동 리다이렉트 루프(초기 스킴 검증, `seenUris` 루프 차단, 교차 오리진 `Authorization`/`Cookie`/`Proxy-Authorization` 제거)를 항상 수행.<br>(2) `_maybeDecompressGzipBinaryPackage`(바운디드 gzip 폴백)를 `ensureBdmStagedForExecution`·`installModule`(BDM/레거시 ZIP)·`installThirdPartyFromUrl` 전 경로에 적용하고, `ensureBdmStagedForExecution`에 `maxBytes` + 매직바이트 우선 HTML 가드 추가, `isPlainZipWebBdmBytes`가 `_hasZipMagic`을 재사용하도록 통일.<br>(3) `_downloadAssetToTemp`에 `Accept-Encoding: identity`, `{301,302,303,307,308}` 엄격 리다이렉트, `seenUris`, 512 MB 상한 추가, `downloadAndInstall` 일시 오류 재시도 및 무음 catch `debugPrint` 로깅 | `bodock_r43_deep_audit_test.dart`: `bodockHttpGet enforces redirect guards even when maxBytes is null`, `strips Authorization and Cookie on cross-origin redirect`, `ensureBdmStagedForExecution rejects genuine HTML and BOM-prefixed HTML`, `installModule accepts gzip-wrapped valid ZIP even with text/html content-type`, `isPlainZipWebBdmBytes accepts PK\x05\x06 EOCD magic...` | PASS |
| **BDK-R43-02** | **P1 (High)** | `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart` | (1) **Sp10 실기 제보(`mod-randomdock`)**: `isModuleRunnable`이 네이티브 통합 모듈에 `installed != null \|\| manifest != null`을 반환해 미설치 상태에서도 카탈로그 매니페스트만 넘기면 설치/실행 가능으로 오판하고, 의도적 삭제 후 `silentSyncAndForceUpdateAll()`에서 재설치(부활)될 수 있음.<br>(2) `installRequiredSystemModules`가 `hasRunnableSlotOnDisk` 검증 및 `localDirMissing` 예외 방어를 누락(`isSystemModuleRunnable`의 `_evcRuntime == null` 분기는 헤드리스 테스트/R37·R41 호환성 확인 필요).<br>(3) `BodockAbSlotStore`가 0바이트 슬롯 파일을 유효로 취급하고, `ab_index.json` 손상 시 `.bak` 복구/격리 및 고아 `*.tmp` GC가 없었음 | (1) `isModuleRunnable`의 네이티브 통합 모듈 분기를 `return installed != null;`로 엄격화하고, `uninstallModule()`/`_commitInstalledModule()`/`silentSyncAndForceUpdateAll()`에 의도적 삭제 톰스톤(`bodock_uninstalled_modules_v1`) 추가.<br>(2) `isSystemModuleRunnable`은 `path_provider`가 없는 헤드리스 테스트 및 R37/R41 호환을 위해 기존 동작(`requiresAbSlot && _evcRuntime != null`일 때만 AB 슬롯 검사; `0a51dda7`에서 fail-closed 변경 되돌림)을 유지하고, `installRequiredSystemModules`의 `hasRunnableSlotOnDisk` 검사·`localDirMissing` `try/catch` 보강 및 손상된 `bodock_installed_modules_v1` 백업(`*_corrupt_bak`) 적용.<br>(3) `BodockAbSlotStore` 0바이트 슬롯 거부, `init()` 시 고아 `*.tmp` GC, `ab_index.json` 손상 시 `.corrupt-*` 격리 + `ab_index.json.bak` 자동 복구 및 매 저장 시 `.bak` 유지 | `bodock_r43_deep_audit_test.dart`: `mod-randomdock requires installed state (no false positive from catalog manifest) and survives disk reconciliation without AB slot`, `BodockAbSlotStore rejects 0-byte slot files, recovers corrupt ab_index.json from .bak, and GCs orphan .tmp` | PASS |
| **BDK-R43-03** | **P1 (High)** | `packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart` | (1) `split -> canonical` 마이그레이션 이후 무변경(2회차 이후) 경로에 멱등성 마커가 기록되지 않아 이후 사용자가 OOBE를 초기화해도 구 분리 파일이 재주입(부활)될 수 있음.<br>(2) 심볼릭 링크 검사가 직계 부모 디렉터리만 확인해 조부모 이상 조상 심볼릭 링크를 놓침.<br>(3) `flutter.bodock_oobe_profile_v1` 병합 시 신세대 문자열이 구세대 고유 필드를 통째로 덮어써 유실 가능.<br>(4) `.corrupt-*` 격리 파일 무한 누적, UTC 타임스탬프 비교 누락, 비정규 쓰기 체인 키, `ensureHealthyStartupPrefsSync` 파라미터 전달 누락 | (1) 최초 `split -> canonical` 복사는 R41 바이트 동일성 호환을 위해 원문 바이트 그대로 유지하고, 무변경(2회차 이후) 경로에서만 `splitMergedMtimeKey`/`splitMergedLengthKey` 멱등성 마커를 기록해 이후 OOBE 초기화 시 구 분리 파일 재주입을 차단.<br>(2) `_hasSymlinkInHierarchySync`로 조상 디렉터리 전체 계층 심볼릭 링크 차단.<br>(3) `_mergeOobeProfileKey`로 `flutter.bodock_oobe_profile_v1` JSON 딥머지 구현.<br>(4) `_pruneOldQuarantineFilesSync`(최신 5개 유지), UTC 안전 ISO 파싱, `_normalizeWriteChainKey`, `ensureHealthyStartupPrefsSync` `now`/`recoveryLogPath` 전달 | `bodock_r43_deep_audit_test.dart`: `no-change pass after initial copy stamps idempotency markers...`, `refuses migration when grandparent ancestor directory is a symlink`, `deep-merges OOBE profile fields... and caps .corrupt-* files` + `bodock_safe_prefs_test.dart` | PASS |
| **BDK-R43-04** | **P1 (High)** | `packages/bodock_kernel/lib/src/standalone/bodock_bdm_package_reader.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/ui/bodock_store_view.dart` | (1) `BodockBdmPackageReader`가 제어/BiDi 문자, Windows 예약 후행 점(`.`)·공백, `./` 및 중복 `/` 정규화 우회 중복 엔트리, 잘못된 UTF-8 HTML/JS/CSS를 허용.<br>(2) `preflightBdmZipCentralDirectory`가 64 KB 미만의 작은 JSON 파일도 압축률 100배 초과로 오탐 거부.<br>(3) `BodockStoreView`에서 `_updateAll()` 권한 비교 시 비정규 권한 문자열 불일치 가능, 닫기 버튼 툴팁 영문 `'Back'` 잔존, 스낵바/오류 배너 WCAG AA 대비 미달 및 `Semantics(liveRegion: true)` 누락 | (1) `validateEntryPath`에 제어/BiDi 문자 및 후행 점/공백 차단, `seenCanonicalNames` `./`·중복 `/` 정규화, `main.dart`/`.css`/`.js`/`.mjs`/`index.html` 엄격 UTF-8(`allowMalformed: false`) 강제.<br>(2) `preflightBdmZipCentralDirectory` 100배 압축률 검사에 64 KB 최소 크기 하한 추가.<br>(3) `_updateAll()` 서드파티 권한 정규화, 닫기 툴팁 `'닫기'` 현지화, WCAG AA 대비(`#111827` on `#F59E0B`, `#B45309` 배너) 및 `Semantics(liveRegion: true)` 적용 | `bodock_r43_deep_audit_test.dart`: `preflightBdmZipCentralDirectory allows small (<64KB) high-ratio JSON`, `BodockBdmPackageReader rejects ./ duplicate, trailing dot/space, bidi chars, and invalid UTF-8 HTML`, `BodockStoreView exposes localized Korean close tooltip` | PASS |
| **BDK-R43-05** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart`, `packages/bodock_kernel/lib/src/ui/bodock_tbp_dhash_engine.dart`, `packages/bodock_kernel/lib/src/services/bodock_tbp_link_store_io.dart` | (1) `_pageStrokesMemory` 캐시 크기 상한 부재로 다페이지 PDF/교과서 판서 시 메모리 누적 가능.<br>(2) `_withSubModal` 종료 후 `_keyboardFocus` 미복구, `_handleClosePressed` `mounted` 미확인, 우클릭 컨텍스트 메뉴 좌표 오버레이 경계 클램핑 부재, `_captureScreen` `ByteData` 오프셋/길이 슬라이스 누락.<br>(3) `BodockTbpDhashEngine` `__bstCleanup`에서 `window.__bstMutationObserverBound` 미초기화로 재주입 시 MutationObserver 미바인딩.<br>(4) `BodockTbpLinkStore`가 유효 JSON이지만 스키마가 깨진 루트 객체(`{"unexpected":1}`)를 격리하지 않고 덮어쓰며, `.corrupt-*` 격리 시 심볼릭 링크 거부 및 개수 상한 부재 | (1) `_cachePageStrokesLru`(최대 32페이지 LRU 상한) 적용.<br>(2) `_withSubModal` 완료 시 `_keyboardFocus.requestFocus()` 복구, `_handleClosePressed` `mounted` 가드, 컨텍스트 메뉴 `gpos` 클램핑, `_captureScreen` `offsetInBytes`/`lengthInBytes` 적용.<br>(3) `__bstCleanup`에 `window.__bstMutationObserverBound = false;` 추가.<br>(4) `_readLinksStrict` 비스키마 루트 `FormatException` 발생으로 `_readLinksForMutation` 자동 격리 유도, `_quarantineCorruptFile` 심볼릭 링크 거부 및 `.corrupt-*` 5개 상한 적용 | `bodock_r43_deep_audit_test.dart`: `BodockTbpPageDHash rejects blank all-zero/non-hex hashes...`, `BodockTbpDhashEngine.__bstCleanup resets __bstMutationObserverBound`, `BodockTbpLinkStore quarantines invalid root JSON schema on upsertLink` + 기존 TBP 스위트 전량 | PASS |
| **BDK-R43-06** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/services/cp949_decoder.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart` | (1) `BodockCp949Decoder`가 잘못된 선행 바이트(`0xFF`) 뒤의 유효한 한글 선행 바이트(`0xB0 0xA1`)까지 2바이트로 삼켜 `'가'`를 유실.<br>(2) `_normalizeToKst`, `_mondayOfWeek`, `_timetableWeekLabel`이 비-KST 타임존에서 로컬 `DateTime(...)` 생성으로 일요일 15:00 UTC(=KST 월요일 00:00) 주간 롤오버 오차 유발 가능.<br>(3) `fetchTimetableRaw`가 `weekOffset > 4` 범위를 재시도 루프에 진입시켰고, `_executeGetMeal`이 `INFO-200` 미캐싱·`ERROR-*` 무음 처리, `_handleGetTimetable`이 degraded 워커 응답·비정상 KV 스키마를 수용 | (1) `b1 < _minLead \|\| b1 > _maxLead \|\| b2 < 0x80`일 때 `i += 1` 전진해 후속 한글 선행 바이트 보존.<br>(2) `_normalizeToKst`, `_mondayOfWeek`, `_timetableWeekLabel`을 무조건 `toUtc().add(Duration(hours: 9))` + `DateTime.utc(...)`로 통일.<br>(3) `fetchTimetableRaw` 재시도 전 `weekOffset < 0 \|\| weekOffset > 4` 즉시 단축 및 `is! Map<String, dynamic>` 검증, `_executeGetMeal` `INFO-200` 캐싱 + `ERROR-*` 로깅, `_handleGetTimetable` degraded 응답 거부 및 KV 스키마 검증 | `bodock_r43_deep_audit_test.dart`: `BodockCp949Decoder does not swallow Hangul lead byte after stray 0xFF`, `isTimetableCacheWeekStale rolls over cleanly at KST Monday 00:00`, `fetchDirectComciganWithFallback short-circuits weekOffset < 0 and > 4 with 0 HTTP calls` | PASS |
| **BDK-R43-07** | **P2 (Medium)** | `packages/bodock_kernel/lib/src/services/bodock_class_task_sync.dart`, `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`, `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` | (1) `BodockClassTaskSync.merge`의 동일 `updatedAt` 타이브레이킹 시그니처에 `dueDate`/`date`/`createdAt`/`savedAt`이 빠져 비가환적 결과 발생.<br>(2) `disconnectCloudSession()` 및 `_onClassroomIdentityChanged()` 시 `_rtdbUnauthorizedPaths`·`_classroomTasks`·`_classroomTaskTombstones` 잔류.<br>(3) `sys-rtdb` `patch`/`remove` 및 `loadClassroomTasks`/`getClassTasks` 예외 분기에 `authGen` 스냅샷 가드 미비, 일시적 `NETWORK_ERROR` 리프레시 실패가 세션을 영구 차단, `flushPendingRtdbWrites`가 오프라인 폴백 중 실패한 `class_tasks/` PUT을 유실.<br>(4) `CloudNotesPanel._load()`에 `authGen` 스냅샷 누락 및 `_persist()`에서 `SharedPreferences` 쓰기 전 `snapshot.authGen` 미검증 | (1) `_itemTieBreakSig`에 `dueDate\|due_date\|date\|createdAt\|savedAt` 포함 및 `_isCandidateNewerOrHigherTie`로 엄격 가환 병합/중복 제거.<br>(2) `disconnectCloudSession()`/`_onClassroomIdentityChanged()` 시 RTDB 인증 오류·태스크/톰스톤 상태 완전 초기화.<br>(3) `sys-rtdb` `patch`/`remove`/`loadClassroomTasks`/`getClassTasks` `authGen` 가드, 일시적 `NETWORK_ERROR` 비영구 차단, `startClassroomAlertPolling` 알림 경로만 초기화, `flushPendingRtdbWrites` 오프라인 폴백 실패 PUT 보존.<br>(4) `CloudNotesPanel` `_load()`/`_persist()` 전 구간 `authGen` 검증 및 예외 `debugPrint` 로깅 | `bodock_r43_deep_audit_test.dart`: `BodockClassTaskSync.merge is strictly commutative when updatedAt ties but dueDate differs`, `disconnectCloudSession increments generation and clears classroom tasks`; `bodock_r43_class_audit_test.dart`: `cloud_notes_panel.dart has 0 empty catch blocks and verifies authGen across load & save` | PASS |
| **BDK-R43-08** | **P2 (Medium)** | `apps/bodock_class/lib/services/windows_desktop_shell_service.dart`, `tools/installer/BoDockInstaller.cs`, `tools/installer_macos/BoDockMacInstaller.swift`, `hosting/install/install.ps1` | (1) `WindowsDesktopShellService.isSelfBodockShortcut`이 따옴표/CLI 인자가 붙은 `targetPath`, `.url` 파일, 단독 실행파일명, 한글 이름(`보독`, `보독교실`)을 누락하고 `scanInstalledApps()`가 한글 제거 항목(`제거`)을 필터링하지 못함.<br>(2) `BoDockInstaller.cs`가 실행 중인 앱을 즉시 `Kill()`하고 설치 디렉터리에 직접 덮어써 중단 시 반파 위험.<br>(3) `BoDockMacInstaller.swift`가 `app.terminate()` 직후 대기 없이 `forceTerminate()` 호출 가능.<br>(4) `install.ps1`이 기존 실행 프로세스 종료 없이 `Move-Item`을 시도하고 예외 시 `$stageDir` 임시 폴더가 잔존 가능 | (1) `isSelfBodockShortcut` 따옴표/인자 정규화, `.url`·단독 exe·한글명(`보독`/`보독교실`) 지원 및 `scanInstalledApps()` `'제거'` 필터 추가.<br>(2) `BoDockInstaller.cs` `CloseMainWindow()` 유예 종료 후 `Kill()` + `Trace.WriteLine`, `HandleExtractAndCopyApp` 스테이징→백업→원자적 스왑 + 롤백 구현.<br>(3) `BoDockMacInstaller.swift` `app.terminate()` 후 최대 2초(`0.1s` 폴링) 정상 종료 대기.<br>(4) `install.ps1` 설치 디렉터리 내부 실행 프로세스 `CloseMainWindow()` 유예 종료 + `try/finally` `$stageDir` 정리 | `bodock_r43_class_audit_test.dart`: `handles quoted paths, .url, arg-suffixed targetPath, and localized Korean names without false positives`, `preserves functional Windows identifiers in Runner.rc and installers` + `test_local_bridge_and_static.py` 14/14 | PASS |

---

## 2. Sp10 실기 추가 점검 ① — `mod-randomdock` SSoT 및 슬롯 미생성 원인 감사

Sp10 R42 클린 OOBE 실측에서 확인된 **`mod-randomdock`이 `flutter.bodock_installed_modules_v1`에만 존재하고 `ab_slots/ab_index.json`에 슬롯이 없는 현상**을 전수 추적한 결과는 다음과 같습니다.

1. **슬롯이 생성되지 않는 원인 (의도된 아키텍처 설계)**:
   - `BodockModuleIds.canonicalize('mod-randomdock') == 'random'`이며, `packages/bodock_kernel/lib/src/models/bodock_native_modules.dart`의 `bodockNativeIntegratedModuleIds`에 `'random'`/`'randomdock'`이 등록되어 있습니다.
   - `mod-randomdock`은 커널 내부의 네이티브 Flutter 위젯(`BodockRandomDicePanel` / `BodockIntegratedModuleView`)으로 직접 렌더링되는 **빌트인 네이티브 통합 퍼스트파티 모듈**이며, 카탈로그 매니페스트에도 `downloadUrl`/`bdmUrl`이 존재하지 않습니다.
   - 따라서 `.flutter.BDM`/`.web.BDM` 패키지를 내려받아 `ab_slots`에 적재하는 EVC 경로를 타지 않는 것이 **정상적이고 의도된 동작**입니다(`ab_index.json` 22키 = 시스템 14 + 다운로드형 퍼스트파티 8).
2. **R42에서 발견된 SSoT 결함 및 R43 보강 내역**:
   - **결함 A (`isModuleRunnable` 오판)**: 기존 `bodock_module_manager.dart`의 `isModuleRunnable()`은 네이티브 통합 모듈에 대해 `return installed != null || manifest != null;`을 반환해, 사용자가 `mod-randomdock`을 미설치/삭제한 상태에서도 스토어가 카탈로그 `manifest`를 넘기면 **"실행 가능/설치됨"으로 오판**할 여지가 있었습니다. → R43에서 **`return installed != null;`**로 수정해 `_installed` 상태와 100% 일치시켰습니다.
   - **결함 B (의도적 삭제 후 부활 방지)**: 사용자가 `mod-randomdock` 등 기본 시딩 모듈을 명시적으로 삭제(`uninstallModule`)한 뒤 앱을 재시작하면 `silentSyncAndForceUpdateAll()`이 다시 시딩할 위험이 있었습니다. → R43에서 `bodock_uninstalled_modules_v1` 삭제 톰스톤을 도입해 의도적 삭제를 영속 보존하고, 명시적 재설치(`_commitInstalledModule`) 시에만 톰스톤을 해제하도록 보강했습니다.
   - **검증**: `bodock_r43_deep_audit_test.dart`의 `BDK-R43-02` 테스트에서 (1) `manifest`만 있고 `_installed`가 비어 있을 때 `isModuleRunnable`이 `false`를 반환함, (2) `_installed` 등록 시 `ab_slots` 없이도 `reconcileInstalledStateWithDisk`에서 삭제되지 않고 `isModuleRunnable == true` 유지됨을 회귀 테스트로 고정했습니다.

---

## 3. Sp10 실기 추가 점검 ② — 전 바이너리 다운로드 호출처 `Accept-Encoding: identity` + 매직바이트 가드 전수 확인

호스팅(`bdo.753210.xyz` 등)이 gzip 요청에 여전히 `text/html`을 반환함이 Sp10 실기에서 확인됨에 따라, 저장소 내 **모든 바이너리 다운로드 호출처**를 전수 점검했습니다.

| 호출처 / 파일 | 대상 바이너리 | `Accept-Encoding: identity` | 매직바이트 우선 HTML 가드 | 바운디드 gzip 폴백 / 무결성 | R43 상태 |
| --- | --- | --- | --- | --- | --- |
| `bodock_module_manager.dart` `ensureBdmStagedForExecution` | `.sys.BDM` / `.flutter.BDM` / `.web.BDM` | 적용 (`_binaryDownloadHeaders`) | **R43 신규 추가** (ZIP/BDEC 매직 우선 + BOM HTML 차단) | **R43 신규 추가** (`_maybeDecompressGzipBinaryPackage` + `maxBytes` + SHA-256) | **PASS (보강 완료)** |
| `bodock_module_manager.dart` `installModule` (BDM 경로) | `.sys.BDM` / `.flutter.BDM` / `.web.BDM` | 적용 (`_binaryDownloadHeaders`) | 적용 (`_hasZipMagic` / `_hasBdecMagic`) | **R43 신규 추가** (`_maybeDecompressGzipBinaryPackage` + SHA-256) | **PASS (보강 완료)** |
| `bodock_module_manager.dart` `installModule` (레거시 ZIP/bodock 경로) | 레거시 `.bodock` / `.zip` | 적용 (`_binaryDownloadHeaders`) | 적용 (`_hasZipMagic` — `PK\x03\x04` & `PK\x05\x06`) | **R43 신규 추가** (`_maybeDecompressGzipBinaryPackage` + `preflightBdmZipCentralDirectory`) | **PASS (보강 완료)** |
| `bodock_module_manager.dart` `installThirdPartyFromUrl` | 서드파티 `.web.BDM` / `.zip` | 적용 (`_binaryDownloadHeaders`) | 적용 (`_hasZipMagic` / `_hasBdecMagic`) | **R43 신규 추가** (`_maybeDecompressGzipBinaryPackage` + 64 MB 상한) | **PASS (보강 완료)** |
| `bodock_kernel_update_service.dart` `_downloadAssetToTemp` | 커널 업데이트 ZIP / APK / 인스톨러 | **R43 신규 추가** (`Accept-Encoding: identity`) | 해당 없음 (임의 바이너리; fail-closed SHA-256 강제) | **R43 신규 추가** (512 MB 상한 + 엄격 리다이렉트/루프 차단 + SHA-256 필수) | **PASS (보강 완료)** |
| `bodock_tbp_package_io.dart` | TBP `.bsttbp` / ZIP 패키지 | N/A (로컬 파일 전용, HTTP 다운로드 경로 없음) | 로컬 ZIP 시그니처/경로 검증 적용 | N/A | **PASS (확인 완료)** |

---

## 4. 금지 파일 5종 0건 수정 검증 표

| 금지 파일 / 경로 | 수정 여부 (`git diff --name-only main`) | 비고 |
| --- | --- | --- |
| `firebase.json` | **0건 (미수정)** | 보존 확인 |
| `.firebaserc` | **0건 (미수정)** | 보존 확인 |
| `firebase.bodock-os.json` | **0건 (미수정)** | 보존 확인 |
| `.github/workflows/deploy-web.yml` | **0건 (미수정)** | 보존 확인 |
| `apps/bodock_tools/**` | **0건 (미수정)** | 저장소 내 미존재 |
| `jiwhosboardest` 라이브 배포 | **0건 (미실행)** | 배포 금지 준수 |

---

## 5. 기능 식별자 보존 확인 표

| 식별자 / 위치 | 기대 값 | 검증 결과 |
| --- | --- | --- |
| `apps/bodock_class/windows/runner/Runner.rc` (`ProductName`) | `"Bo-dock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`FileDescription`) | `"Bodock"` | **보존 확인 (미수정)** |
| `apps/bodock_class/windows/runner/Runner.rc` (`OriginalFilename`) | `"Bo-dock.exe"` | **보존 확인 (미수정)** |
| `hosting/install/install.ps1` (`InstallDir`, `ExeNames`) | `InstallDir  = 'Bo-dock'`, `'Bo-dock.exe'` | **보존 확인 (`bodock_r43_class_audit_test.dart` 자동 검증)** |
| `tools/installer/BoDockInstaller.cs` (`ResolveMainExecutable`) | `"Bo-dock.exe"` | **보존 확인 (`bodock_r43_class_audit_test.dart` 자동 검증)** |
| `tools/installer_macos/BoDockMacInstaller.swift` | `Bo-dock.app` | **보존 확인 (`bodock_r43_class_audit_test.dart` 자동 검증)** |

---

## 6. 호스팅 CSP · SDK 미러 · 테스트 정책 교차 감사 결과

- **정적 호스팅 8개 `_headers` CSP SHA-256 검증**: 전량 일치 (`tools/installer_tests/*.mjs` **33/33 PASS**).
- **SDK 미러 동등성 (`sdk/bodock-sdk/*` ↔ `hosting/bodock/sdk/*`)**: 바이트 단위 **100% 일치**.
- **빈 catch 블록 0건 정책**: `packages/bodock_kernel/lib/` 전체 및 `apps/bodock_class/lib/features/teacher/cloud_notes_panel.dart` **0건** (`bodock_r19/r20/r25/r42/r43` 자동 검증 통과).
- **Flutter 테스트 `pumpAndSettle()` 금지 준수**: 신규 R43 테스트(`bodock_r43_deep_audit_test.dart`, `bodock_r43_class_audit_test.dart`) `pumpAndSettle()` **0건**, bounded `pump()` + `@Timeout(Duration(seconds: 60))` 준수.

---

## 7. 테스트 및 CI 검증 결과

- **Dart Static Analysis (`dart analyze`)**: `packages/bodock_module_sdk`, `packages/bodock_kernel`, `apps/bodock_class`, `apps/bodock_standalone` **0 errors, 0 warnings**
- **Flutter Unit/Widget Tests**:
  - `packages/bodock_module_sdk`: **2 / 2 PASS**
  - `packages/bodock_kernel` (R43 21/21, R42 17/17, R19/R20/R25, SafePrefs 12/12, TBP v2 6/6, TBP dHash 13/13, BDM Spec 5/5, Kernel Upgrade 5/5): **전량 PASS**
  - `apps/bodock_class` (R43 3/3, R42 3/3, R41 2/2): **전량 PASS**
- **Node / Python / Shell Tests**:
  - `node --test tools/installer_tests/*.mjs`: **33 / 33 PASS**
  - `node --test tools/sso_tests/test_sso_bridge.mjs`: **PASS**
  - `node --test tools/landing_tests/test_landing_pages.mjs`: **PASS**
  - `npm --prefix functions test`: **40 / 40 PASS**
  - `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py`: **14 / 14 PASS**
  - `bash -n hosting/install/install.sh`: **PASS**
- **GitHub Actions CI (`build.yml`) 5/5**: PR 생성 후 `analyze`, `build-android`, `build-windows`, `build-macos`, `build-standalone-web` 전량 PASS 검증.
