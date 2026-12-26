# Bodock 심층 교차 감사 보고서 — Round 47 (2026-12-26)

- 기준 커밋(Base): `main@be19cf70d9bf0288eebe61b7057fba85b4d71458` (PR #349 R46 squash 머지, Build & Release Bo-dock 6/6 success, Latest v0.9.7)
- 작업 브랜치: `fix/round47-deep-audit`
- 최우선 P1 범위: W1(`bodock_native_pen_engine.dart`) · W2(`bodock_module_launcher.dart`) · W3(`document_tools_service.dart`) · W4(`bodock_noise_meter_panel.dart`)
- 금지 영역 5개 파일 수정: **0건** (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `.github/workflows/deploy-web.yml`, `apps/bodock_tools/**`)

## 1. Round 47 발견 및 수정 요약 (BDK-R47-01 .. BDK-R47-10)

| ID | 심각도 | 대상 영역 | 핵심 결함 / 잔여 엣지 | 수정 내용 |
| --- | --- | --- | --- | --- |
| **BDK-R47-01** | P1 | W1 `bodock_native_pen_engine.dart` | `importNormalizedJson`/`importJson` 조용한 `catch`, `BodockPenStroke.fromJson` 비숫자/비유한 좌표 `TypeError`, 지연 iterable `.clear()` 선행으로 상태 손상, 빈 freehand `pts.first` `StateError` | `debugPrint` 로깅 + `tryImportJson`/`tryImportNormalizedJson` 추가, `p[0]/[1] is num && isFinite`·`c`/`w` 범위 가드, `_isValidSurface` + 스케일 오버플로 가드, 즉시 파싱 후 커밋, `_activePoints = null`, `_drawStroke` 빈 포인트 가드 |
| **BDK-R47-02** | P1 | W2 `bodock_module_launcher.dart` | `_loadGeometry` NaN/Infinity/0/음수/문자열 미검증, 최초 오픈 헤더 드래그 시 `_windowSize == null`로 저장 생략, `BodockFloatingWindowController` dispose 가드 누락·ID 충돌·최소화 폭 클램프·리사이즈 오프셋 미재클램프·`onTapDown` 경쟁 | `_parseFiniteDouble` 검증 + 손상 prefs 키 제거, `_clampedSize`/`_clampedOffset` 유한성 가드, `onHeaderDrag` `sizeOverride`/`offsetOverride` 전달, `_disposed`·단조 `_seq` ID·최소화 `260px`·리사이즈 재클램프·`closeWindow` 변경 시만 알림·`Listener(onPointerDown)` 전환·`context.mounted` 가드 |
| **BDK-R47-03** | P1 | W3 `document_tools_service.dart` | `Process.run().timeout()`은 타임아웃 시 OS 프로세스를 kill하지 못함, LibreOffice 출력이 `outputDir`에 직접 기록되어 stale PDF 오반환 및 임시/락 파일 잔류, 심볼릭 링크 미차단, 무음 `catch` | `BodockProcessStarter` 주입 지점 + `_runProcessWithTimeout` 타임아웃 시 `sigkill`, `Directory.systemTemp` 스테이징(`bodock_hwp_stage_`) 및 프로필 격리(`bodock_lo_profile_`) + `try/finally` 정리, 심볼릭 링크·빈 basename 차단, `BodockErrorSanitizer.sanitize` 로깅 |
| **BDK-R47-04** | P1 | W4 `bodock_noise_meter_panel.dart` · `bodock_noise_audio_*.dart` | `start()`/`stop()` 예외 미포착으로 UI 복구 실패 및 리스닝 고착, `dispose()` 미처리 비동기 예외, 웹 폴링 무음 catch·`_analyser!` 해제 순서 경쟁 | `BodockNoiseAudioMonitorPort` 인터페이스 및 `monitor` 주입, `_busy` 재진입 가드·`start`/`stop` `try/catch/finally`·`onError` 콜백·`_safeStop()` 적용, 웹 폴링 5회 연속 오류 시 자동 중지·로깅 및 `dispose`/세션 순서 수정 |
| **BDK-R47-05** | P2 | W5 `bodock_standalone_app.dart` · `bodock_module_sub_window_app.dart` | `_mount!` null-bang 3건(L297/752/757) 및 `_errorDetail!` L847, `onMounted` 콜백 선행 실행, 서브윈도우 `_bootstrapSubWindow` 미포착 예외·`context` 상위 참조·`_closing` 영구 잠금·`onUnknownRoute` 부재 | 지역 스냅샷으로 `!` 제거, 상태 커밋 후 `onMounted` 실행, `_handleRetry`/`_handleCancelLoading` `mounted` 가드, 서브윈도우 `_navigatorKey.currentContext`·`try/catch`·빈 ID 차단·`displayDpr > 0`·`_closing` 복구·`onUnknownRoute` 추가 |
| **BDK-R47-06** | P2 | `cloud-core` 별칭 표시명 일관성 (`bodock_design_system.dart`) | `BodockPluginBrand.registry`에 `'cloud-core'` 누락으로 `cloud-core`/`sys-cloud`가 `'sys-drive'`(`Google 드라이브 브리지`)로 폴백 | `'cloud-core'` 정규 항목(`클라우드 코어`) 단일 등록으로 런처·서랍·스토어·검색 표시명 통일(`CloudDock`/`mod-cloud` 영향 0) |
| **BDK-R47-07** | P2 | 홈 화면 앱 서랍·수업 루틴 pill 무반응 (`home_screen.dart`) | 바깥 `GestureDetector`와 안쪽 `InkWell` 이중 `onTap` 제스처 경쟁, 닫힘 애니메이션(`t <= 0.05`) 중 투명 스크림이 탭 흡수, 프리셋 로드 순차 `await`(최대 4초 지연) | 단일 `InkWell(customBorder: StadiumBorder())`로 통합(48dp 히트 영역 유지), 닫힘 중 스크림 `IgnorePointer(ignoring: t <= 0.05)` 적용, `Future.wait` 병렬 로드 |
| **BDK-R47-08** | P2 | W6~W11 대형 UI·서비스 6종 | 메모 Undo가 동시 편집을 `prevNotes`로 덮어씀·길이 제한 부재, QR >271 UTF-8 바이트 `ArgumentError` 크래시·빈/비정형 `modules` 미가드, 시종 계산기 자정 클램프(`00:00`)·느슨한 시간 파싱, 학사 일정 비정상 날짜, `TaskQuickParser` `D-99999999` 소비·`_removeSpan` 경계, `home_settings_screen` `mounted` 가드 | 메모 Undo 재삽입·`maxLength`(120/5000)·로깅, QR fallback UI·`_BodockQrPainter`/`_computePenalty` 경계 가드, `formatMinutes` 자정 래핑·엄격 정규식, `dayOfMonth` 실날짜 검증, `_removeSpan` 범위 가드·범위 초과 D-N 미소비, `_updatePreferences` `mounted` 가드 |
| **BDK-R47-09** | P2 | W12~W13 잔여 파일 | `ReorderPreviewResult.fromJson` 하드 캐스트 `TypeError`, `LauncherIcon` `iconSize < 28` `.clamp` `ArgumentError`, `BodockTeamScoreboardPanel` `setState` 중 `TypeError`, `bodock_pen_dock_export` `pageGap` 비유한/XML 제어문자, `bodock_backup_export_service` 차단 키워드 보강, `bodock_tbp_creator_dialog` `_formKey!`, `student_home` 무음 catch | 안전 캐스트·`math.max` 상한 가드·`setState` 전 파싱·`safeGap` & 제어문자 제거·`apikey`/`api_key`/`credential`/`private_key`/`cookie`/`bearer` 추가·`formState` 지역 변수·`debugPrint` 로깅 |
| **BDK-R47-10** | P2 | R46 교차 감사 잔여 · 테스트 마이그레이션 | `BodockRootBridge.startLoopbackCallbackServer` catch 시 HTTP `500` 누락(기본 `200 OK`), SDK `loginPortalBaseUrl` 끝 `/` 미제거 및 원본 예외 문자열 로그, `home_routine_preset_button_test.dart` `pumpAndSettle()` 5건 | 루프백 `HttpStatus.internalServerError` 설정, SDK trailing `/` 제거·`runtimeType` 로그, `home_routine_preset_button_test.dart` `@Timeout(Duration(seconds: 60))` + bounded `pump()` 마이그레이션 및 앱 서랍 pill 탭 단언 추가 |

## 2. 크로스플랫폼 유지 체크리스트 (E)

- `.github/workflows/build.yml` 6잡 유지 확인: `analyze`, `build-android`, `build-windows`, `build-standalone-web`, `build-macos`(L243–321), `publish-latest-release`(4계열 자산 발행).
- `tools/installer_macos/`, `apps/bodock_class/macos/`, `hosting/install/install.sh`, `Platform.isMacOS` 분기(12파일 25줄, `third_party/dart_eval` 제외 11파일 22줄) 모두 보존.
- 인스톨러/브리지 테스트 사전 실행 결과: `test_web_installer.mjs` **11/11 PASS**, `test_round39_deep_audit.mjs` **3/3 PASS**, `test_local_bridge_and_static.py` **15/15 PASS**.

## 3. 금지 파일 5종 & 기능 식별자 보존 검증

### 3.1 금지 파일 5종 (`git diff --name-only main`)
- `firebase.json`: **0건**
- `.firebaserc`: **0건**
- `firebase.bodock-os.json`: **0건**
- `.github/workflows/deploy-web.yml`: **0건**
- `apps/bodock_tools/**`: **0건**

### 3.2 기능 식별자 보존
- `apps/bodock_class/windows/runner/Runner.rc`: `FileDescription "Bodock"`, `OriginalFilename "Bo-dock.exe"`, `ProductName "Bo-dock"` 보존.
- `hosting/install/install.ps1`: `InstallDir  = 'Bo-dock'` 보존.
- `tools/installer/BoDockInstaller.cs`: `"Bo-dock.exe"` 보존.
- `tools/installer_macos/BoDockMacInstaller.swift`: `/Applications/Bo-dock.app` 보존.

## 4. 위생 가드 및 테스트 현황

- **빈 `catch` 4개 `lib` 루트 전수 검사**:
  - `apps/bodock_class/lib`: **0건** (PowerShell 문자열 내부 `catch {}` 1건 제외, Dart 코드 0건)
  - `packages/bodock_kernel/lib`: **0건**
  - `packages/bodock_module_sdk/lib`: **0건**
  - `apps/bodock_standalone/lib`: **0건**
- **신규/마이그레이션 테스트 `pumpAndSettle(` 0건 & `@Timeout(Duration(seconds: 60))`**:
  - `packages/bodock_kernel/test/bodock_r47_deep_audit_test.dart`: `pumpAndSettle=0`, `@Timeout=true`
  - `apps/bodock_class/test/bodock_r47_class_audit_test.dart`: `pumpAndSettle=0`, `@Timeout=true`
  - `apps/bodock_class/test/home_routine_preset_button_test.dart`: `pumpAndSettle=0`, `@Timeout=true`
- **CI 검증**: 로컬 VM `/dev/vdb`(`/home/spark`) 잔여 용량 180K(`engine.stamp.tmp` 쓰기 불가)로 `flutter test`는 GitHub Actions `build.yml` 6잡에서 전량 검증 예정.
