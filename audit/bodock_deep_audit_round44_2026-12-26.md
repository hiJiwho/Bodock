# Bodock 심층 교차 감사 보고서 — Round 44 (`2026-12-26`)

- **기준 커밋(Base)**: `main@5c98812d6b0da6a1d2fdcd80b26b3b159d9676ef` (PR #346 R43 squash merge)
- **작업 브랜치**: `fix/round44-deep-audit-drawer-ux`
- **최우선 실기 버그**: Hv 1 (`1680×945`, 100% 배율) `AllAppsDrawer` P1 UX 2건 (`P1-A` 느린 클릭 컨텍스트 메뉴 오발동, `P1-B` 팝업 메뉴 앵커 드리프트) + 접근성·성능 최적화
- **금지 영역 5개 파일 수정**: **0건** (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/**`)

---

## 1. Round 44 발견 및 수정 요약 (`BDK-R44-01` .. `BDK-R44-08`)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R44-01** | **P1** | `all_apps_drawer.dart`, `aosp_popups.dart` | **P1-A**: `_holdDuration = 250ms`로 원격 데스크톱/고지연 클릭(300~450ms) 시 `Bodock 스토어` 실행 대신 컨텍스트 메뉴 오발동 + 비-주 마우스 버튼 미필터링.<br>**P1-B**: `showAllAppsItemPopup` 등이 `RenderBox` 오버레이 로컬 좌표 대신 전역 `Offset`을 그대로 `RelativeRect`로 변환해 좌상단 타일(`~190, 213`) 클릭 시 메뉴가 화면 중앙/우하단으로 드리프트.<br>**A11y/성능**: 타일 `Semantics` 힌트 누락, 스크롤마다 전체 드로어 `setState`, `_filterApps`의 `allCatalogModules` 반복 선형 조회. | **P1-A**: `_holdDuration = kLongPressTimeout` (500ms) 상향, `HapticFeedback.mediumImpact()` 정렬, `_onPointerDown` 주 마우스 버튼(`kPrimaryMouseButton`) 필터, 12dp pre-hold slop & 16dp post-hold 드래그 핸드오프 유지.<br>**P1-B**: `computeAospPopupPosition()` 신설(`anchorContext`의 `RenderBox.localToGlobal(..., ancestor: overlayObj)` 기준, 뷰포트 12px 마진 플립/클램프, 3개 팝업 함수 통일).<br>**A11y/성능**: `Semantics(container: true, button: true, label: ..., onLongPressHint: '옵션 메뉴 열기')`, `_scrollFractionNotifier`(`ValueNotifier<double>`) + `ValueListenableBuilder`, `_filterApps` 내 `catalogByCanonical` 메모이제이션. |
| **BDK-R44-02** | **P2** | `bodock_kernel_update_service.dart`, `bodock_module_manager.dart`, `bodock_standalone_package.dart`, `bodock_tbp_package_io.dart`, `remote_wallpaper_service.dart` | `bodockHttpGet` 타임아웃 시 응답 스트림 미취소(`maxBytes == null/!= null`), 크로스-오리진 리다이렉트 시 `Host` 헤더 미제거, `Location` CRLF/userInfo 미차단; `_maybeDecompressGzipBinaryPackage` 스트림 상한 부재 및 손상 gzip fail-open; `ensureBdmStagedForExecution` 0바이트 미차단; `_downloadAssetToTemp` 비-2xx/리다이렉트 응답 미드레인 및 무음 `catch (_)`; standalone/TBP/wallpaper 다운로더 `Accept-Encoding: identity`·`seenUris` 순환 감지 누락. | `_readHttpStreamWithTimeout`으로 타임아웃 시 스트림 구독 즉시 취소 및 홉+본문 공유 데드라인 적용, `Location` host/userInfo/CRLF 검증, 크로스-오리진 `Host` 헤더 제거, `_downloadAssetToTemp` 제한 드레인 및 `debugPrint` 로깅; `gzip.decoder.startChunkedConversion(_BoundedGzipByteSink)` 스트림 상한 + 손상 gzip fail-closed; `ensureBdmStagedForExecution` 0바이트 차단; 전 바이너리 다운로더에 `Accept-Encoding: identity` 및 `seenUris` 순환 감지 통일. |
| **BDK-R44-03** | **P2** | `bodock_module_manager.dart`, `bodock_ab_slot_store.dart` | `uninstallModule`에서 시스템 모듈 제거 차단 누락; `bootstrapPreset`의 `_userUninstalledIds` 미참조; `_persistUserUninstalledIds` 직렬화 및 `BodockSafePrefsGuard.safeGetInstance()` 미사용; `reconcileInstalledStateWithDisk` 진행 중 작업/ID 경합; `BodockAbSlotStore` 0바이트 업데이트 허용, `tryLoadIndexFrom` 부분 변이, `.bak` 복구 후 `ab_index.json` 미재저장, `.corrupt-*` 심볼릭 링크/5파일 상한 부재. | `BodockModuleIds.isSystemModule(canonical)` 제거 차단, `bootstrapPreset` 톰스톤 존중, `_persistUserUninstalledIds` 직렬화 + `safeGetInstance()`, `reconcileInstalledStateWithDisk` 진행 중/정체성 가드; `BodockAbSlotStore` 0바이트 거부, 로컬 맵 원자적 파싱, `.bak` 복구 직후 재영속화, 심볼릭 링크 차단 및 `.corrupt-*` 최대 5개 상한 적용. |
| **BDK-R44-04** | **P2** | `bodock_safe_prefs_io.dart`, `bodock_safe_prefs_stub.dart` | 조상 심볼릭 링크 검사 깊이 64 도달 시 fail-open, 후행 구분자 미제거, macOS OS 루트 심볼릭 링크(`/var`, `/tmp`, `/etc`) 오탐 위험; ISO-8601 시(hour)-전용 오프셋(`+09`) 정규식 미일치; `_mergeOobeProfileKey`에서 손상된 신규 값이 유효한 구 값을 덮어쓰는 엣지; `.corrupt-*` 충돌 접미사 0-패딩 미적용; `validateAndQuarantineFileSync`/`_recordEvent` 심볼릭 링크 가드 누락. | `hasSymlinkInHierarchySync` 공개 및 후행 구분자 정규화·depth 64 fail-closed·macOS OS 루트 예외 정밀화; ISO-8601 오프셋 정규식 보강(`r'[+-]\d{2}(?::?\d{2})?$'`); 유효 구값 보존 딥머지; `padLeft(3, '0')` 충돌 접미사; 격리/이벤트 기록 심볼릭 링크 차단. |
| **BDK-R44-05** | **P2** | `bodock_bdm_package_reader.dart`, `bodock_module_manager.dart`, `bodock_store_view.dart` | `validateEntryPath`의 `.trim()`으로 선행/후행 공백 우회 가능, C1/BiDi(`LRM`/`RLM`/`ALM`)/ZW/BOM 미차단; `compressedSize == 0 && uncompressedSize > 0` 및 `cdOffset + cdSize != eocdOffset` 갭 미차단; 스토어 오류 배너·`_updateAll` 스낵바·제거 버튼 WCAG AA 대비 부족, `_installOrUpdate` 빈 권한 문자열 미필터, 오프라인 배너 `liveRegion` 누락. | `.trim()` 제거 및 확장 제어/BiDi 정규식 적용(`preflightBdmZipCentralDirectory` 동시 강화), 0-압축/CD-EOCD 갭 거부; 스토어 WCAG AA 대비 보정(`Color(0xFF111827)` 텍스트/액션), 권한 정규화(`.where((p) => p.isNotEmpty)`), 오프라인 배너 `Semantics(liveRegion: true)`. |
| **BDK-R44-06** | **P2** | `bodock_tbp_viewer_dialog.dart`, `bodock_tbp_link_store_io.dart` | `_pageStrokesMemory` 캐시 히트 시 LRU 최신성 미갱신; `_withSubModal` 초기 `!mounted` 반환 누락; `_showTbpContextMenu` 오버레이 로컬 좌표 미변환 및 `hasSize && attached` 미검증; `BodockTbpLinkStore` 읽기/격리 시 심볼릭 링크 미차단 및 `.corrupt-*` 충돌 접미사 부재. | 캐시 히트 시 remove+reinsert로 진정한 32페이지 LRU 구현, `_withSubModal` `!mounted` 가드, `ancestor: overlay` 좌표 변환; `BodockSafePrefsGuard.hasSymlinkInHierarchySync` 심볼릭 링크 차단 및 0-패딩 `.corrupt-*` 고유 경로 생성. |
| **BDK-R44-07** | **P2** | `cp949_decoder.dart`, `bodock_class_task_sync.dart`, `bodock_module_manager.dart`, `cloud_notes_panel.dart` | CP949 `0xFF` 트레일 바이트 범위 검사 누락(`b2 > _maxTrail`); `BodockClassTaskSync.merge`가 추가 메타필드만 다를 때 교환법칙 위반; `isTimetableCacheWeekStale` 로컬/UTC 혼용 및 `_handleGetTimetable` `degraded` KV 저장 오염; `sys-auth` 로그아웃 시 `_classroomTasks` 미정리, `sys-rtdb` `patch`/`remove` `authGen` 가드 누락, 일시적 `NETWORK_ERROR` 시 영구 401 잠금; `CloudNotesPanel` 동일 `roomKey` 로그아웃 잔여물 및 `prefs.setString` 전후 `authGen` 경합. | `b2 < _minTrail || b2 > _maxTrail` 수정; `_itemExtraSig` 추가해 완전 교환법칙 보장; `DateTime.utc(...)` 및 `degraded != true` KV 가드; 로그아웃 시 태스크/톰스톤 초기화, `authGen` 가드 및 `_lastRefreshTransientNetworkError` 분리; `CloudNotesPanel` `_activeAuthGen` 추적 및 `load`/`save` `authGen` 이중 가드. |
| **BDK-R44-08** | **P2** | `BoDockInstaller.cs`, `install.ps1`, `BoDockMacInstaller.swift`, `windows_desktop_shell_service.dart` | 인스톨러 스왑 전 실행 파일 유효성 미검증; `KillBoDockProcesses` 강제 종료 전 유예 종료 및 `using`/로그 누락; `install.ps1` 및 `WindowsDesktopShellService`의 `bodock_class.exe`·한국어 변형 누락 및 비탐욕 regex 오매칭; macOS 신규 설치 실패 시 부분 번들 잔존 및 심볼릭 링크 미정규화. | 스왑 전 바이너리 존재/크기 검증, `CloseMainWindow()`+`WaitForExit(2000)`+`using (p)`+`Trace.WriteLine` 적용; 탐욕 regex(`^(.+\.(?:exe|lnk|url))(?=\s|$)`) 및 `bodock_class.exe`/`보독클래스`/`보독legacy` 필터 보강; macOS `resolvingSymlinksInPath()` 및 부분 번들 롤백 정리. |

---

## 2. P1 실기 버그 상세 분석 (Hv 1 `1680×945` 100% 배율)

### 2.1 P1-A: 앱 서랍 느린 클릭 시 컨텍스트 메뉴 오발동
- **원인**: `apps/bodock_class/lib/widgets/all_apps_drawer.dart`의 `_AllAppsDraggableTileState._holdDuration`이 `250ms`로 설정되어 있어, 원격 데스크톱(Hv 1)·전자칠판·고지연 환경의 일반 클릭(300~450ms)이 롱프레스로 오인되어 `Bodock 스토어` 실행 대신 옵션 팝업이 열림. 또한 비-주 마우스 버튼(중클릭 등) 필터가 없었음.
- **수정**: `_holdDuration = kLongPressTimeout` (`500ms`)로 상향, 롱프레스 진입 시 `HapticFeedback.mediumImpact()`와 `AnimatedScale` 정렬, `_onPointerDown`에서 마우스 입력은 `kPrimaryMouseButton`만 허용(우클릭은 기존 `onSecondaryTapUp` 유지), 12dp pre-hold slop 및 16dp post-hold 홈 드래그 핸드오프 그대로 유지.

### 2.2 P1-B: 컨텍스트 메뉴 화면 중앙/우하단 드리프트
- **원인**: `aosp_popups.dart`가 타일 자체의 `RenderBox` 대신 원시 `globalPosition`을 `RelativeRect.fromLTRB(pos.dx, pos.dy, ...)`에 직접 넣어, 중첩 오버레이/DPI 배율/우하단 경계에서 메뉴가 클릭한 좌상단 타일(`~190, 213`)과 무관한 위치로 드리프트.
- **수정**: `computeAospPopupPosition()` 헬퍼 도입 → `anchorContext`의 `RenderBox.localToGlobal(Offset.zero, ancestor: overlayObj)` 우선 사용, 뷰포트 12px(`kAospPopupViewportMargin`) 마진 기준 자동 상하/좌우 플립 및 클램프 적용, `showAllAppsItemPopup`·`showItemContextPopup`·`showHomeOptionsPopup` 3종에 일괄 적용.

### 2.3 Hv 1 앱 서랍 최초 오픈 20~30초 지연 원인 기록
- `home_screen.dart:779-783`의 `_rescanInstalledAppsIfEmpty()` → `DesktopSystemAppsService.scanDesktopApps()`가 PowerShell COM(`WScript.Shell`) + `[System.Drawing.Icon]::ExtractAssociatedIcon` (`windowsScanTimeout = 40s`)을 최초 1회 실행하는 것이 주원인이며, R44에서는 드로어 스크롤 중 전체 트리 `setState`를 `ValueNotifier<double>` + `ValueListenableBuilder`로 격리하고 `_filterApps`의 `allCatalogModules` 조회를 맵으로 메모이제이션하여 드로어 내부 렌더링 오버헤드를 제거함.

---

## 3. 바이너리 다운로드 호출처 전수 인벤토리 (8개소)

| # | 파일 및 함수 | `Accept-Encoding: identity` | gzip / 매직바이트 / 0바이트 가드 | 리다이렉트·순환(`seenUris`)·타임아웃 |
| --- | --- | :---: | --- | --- |
| 1 | `bodock_module_manager.dart` (`ensureBdmStagedForExecution`) | ✅ | 스트림 상한 gzip + 매직바이트 + HTML + 0바이트 차단 | `bodockHttpGet` (5홉, `seenUris`, 64 MiB, 20s, 스트림 취소) |
| 2 | `bodock_module_manager.dart` (`installModule` BDM) | ✅ | 스트림 상한 gzip + ZIP/BDEC 매직바이트 | `bodockHttpGet` (5홉, `seenUris`, 64 MiB, 20s) |
| 3 | `bodock_module_manager.dart` (`installModule` legacy zip) | ✅ | 스트림 상한 gzip + ZIP 매직바이트 + HTML 차단 | `bodockHttpGet` (5홉, `seenUris`, 64 MiB, 20s) |
| 4 | `bodock_module_manager.dart` (`installThirdPartyFromUrl`) | ✅ | 스트림 상한 gzip + 매직바이트 + HTML 차단 | `bodockHttpGet` (5홉, `seenUris`, 64 MiB, 25s) |
| 5 | `bodock_kernel_update_service.dart` (`_downloadAssetToTemp`) | ✅ | 0바이트 + SHA-256 fail-closed | 5홉 + `seenUris` + `isAllowedUpdateUri` + 제한 드레인 (512 MiB, 5m/30s) |
| 6 | `bodock_standalone_package.dart` (`BodockStandaloneBdmSource.loadBytes`) | ✅ *(R44 추가)* | MIME + ZIP/BDEC 매직바이트 | 5홉 + `seenUris` *(R44 추가)* + `maxRemoteBytes`/`requestTimeout` |
| 7 | `bodock_tbp_package_io.dart` (`downloadTbpPackageImpl`) | ✅ *(R44 추가)* | 0바이트 차단 | 5홉 + `seenUris` *(R44 추가)* + 공유 데드라인 (100 MiB) |
| 8 | `remote_wallpaper_service.dart` (`_syncDefaultWallpaperInternal`) | ✅ *(R44 추가)* | 최소 이미지 바이트 검증 | 5홉 + `seenUris` *(R44 추가)* + `isAllowedWallpaperUri` (6s, `debugPrint`) |

---

## 4. R43 (`BDK-R43-01`..`08`) 교차 감사 결과

| R43 항목 | 재감사 상태 | R44 보강 내용 |
| --- | --- | --- |
| `BDK-R43-01` (gzip/매직바이트 & `bodockHttpGet`) | 엣지 발견 → 보강 | 스트림 타임아웃 취소, 크로스-오리진 `Host` 제거, `Location` CRLF/userInfo 차단, 스트림 상한 gzip, 0바이트 차단 |
| `BDK-R43-02` (모듈 SSoT & `BodockAbSlotStore`) | 엣지 발견 → 보강 | 시스템 모듈 제거 차단, `bootstrapPreset` 톰스톤 존중, `ab_index.json` 원자적 파싱/0바이트 거부/`.bak` 재저장/5파일 상한 |
| `BDK-R43-03` (SafePrefs 멱등/심볼릭/딥머지) | 엣지 발견 → 보강 | depth 64 fail-closed, 후행 구분자 정규화, macOS OS 루트 예외, ISO-8601 `+HH` 정규식, 유효 구값 보존 |
| `BDK-R43-04` (BDM/ZIP & 스토어 a11y) | 엣지 발견 → 보강 | `.trim()` 제거, BiDi/C1/ZW 확장, CD-EOCD 갭 거부, WCAG AA 대비 및 `liveRegion` |
| `BDK-R43-05` (TBP LRU/dHash/LinkStore) | 엣지 발견 → 보강 | 진정한 LRU 최신성 갱신, `_withSubModal` `!mounted`, 컨텍스트 메뉴 오버레이 로컬 좌표, LinkStore 심볼릭 링크 차단 |
| `BDK-R43-06` (CP949/KST/Comcigan) | 엣지 발견 → 보강 | CP949 `0xFF` 트레일 바이트 범위 수정, `DateTime.utc`, `degraded` KV 저장 차단 |
| `BDK-R43-07` (`authGen`/TaskSync/CloudNotes) | 엣지 발견 → 보강 | 추가 메타필드 교환법칙, 로그아웃 태스크 초기화, `NETWORK_ERROR` 401 오잠금 방지, `CloudNotesPanel` `_activeAuthGen` |
| `BDK-R43-08` (인스톨러/셀프 필터) | 엣지 발견 → 보강 | 스왑 전 바이너리 검증, 유예 종료 `using`/로그, 탐욕 regex + `bodock_class.exe`, macOS 부분 번들 정리 |

---

## 5. 금지 파일 5개 0-편집 & 기능 식별자 보존 검증

### 5.1 금지 파일 5개 검증
| 금지 경로 | 변경 여부 |
| --- | :---: |
| `firebase.json` | 0건 (미수정) |
| `.firebaserc` | 0건 (미수정) |
| `firebase.bodock-os.json` | 0건 (미수정) |
| `.github/workflows/deploy-web.yml` | 0건 (미수정) |
| `apps/bodock_tools/**` | 0건 (미수정) |

### 5.2 기능 식별자 보존 검증
| 파일 | 보존된 기능 식별자 | 상태 |
| --- | --- | :---: |
| `apps/bodock_class/windows/runner/Runner.rc` | `ProductName "Bo-dock"`, `FileDescription "Bodock"`, `OriginalFilename "Bo-dock.exe"` | ✅ 보존 |
| `hosting/install/install.ps1` | `InstallDir = 'Bo-dock'`, `'Bo-dock.exe'` | ✅ 보존 |
| `tools/installer/BoDockInstaller.cs` | `"Bo-dock.exe"` | ✅ 보존 |
| `tools/installer_macos/BoDockMacInstaller.swift` | `Bo-dock.app` | ✅ 보존 |

---

## 6. 로컬 검증 및 회귀 테스트 결과

- `apps/bodock_class/test/bodock_r44_drawer_ux_test.dart`: **10/10 PASS** (`pumpAndSettle()` 0회, `@Timeout(60s)`)
- `packages/bodock_kernel/test/bodock_r44_deep_audit_test.dart`: **12/12 PASS** (`pumpAndSettle()` 0회, `@Timeout(60s)`)
- `packages/bodock_kernel` R19/R20/R25/R42/R43 회귀 스위트: **55/55 PASS**
- `apps/bodock_class` 드로어/R42/R43/팝업 회귀 스위트 (12개 파일): **39/39 PASS**
- `tools/installer_tests/test_local_bridge_and_static.py`: **14/14 PASS**, `bash -n hosting/install/install.sh` PASS
- `dart analyze` 수정 파일 기준: **에러 0 / 경고 0**
- 빈 `catch` 블록(`catch\s*(\([^)]*\))?\s*\{\s*\}`): `packages/bodock_kernel/lib` **0건**, R44 수정 파일 **0건**
