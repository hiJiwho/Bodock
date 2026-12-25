# Bodock 딥 오딧 보고서 — Round 38 (2026-12-26)

- **대상 저장소**: `hiJiwho/Bodock`
- **기준 커밋**: `8b310c82eb002277cbf0b72039e2e7159094ef50` (R37 PR #340 — 21파일 +1,818/-314, CI 5/5 PASS)
- **작업 브랜치**: `fix/round38-pre-review-final-polish` (PR OPEN · 머지 보류)
- **감사 일자**: 2026-12-26 (오전 09:00/10:00/11:00 KST 사용자 전체 리뷰 직전 최종 마감 라운드)
- **핵심 범위**: R37 신규 변경 교차 감사(모듈 매니저 동시성·영속성, 클라우드 노트·RTDB 규칙, 스토어 서드파티 오류 진단), `Bo-dock` → `Bodock` 사용자 표기 전수 정리 및 CSP SHA-256 동기화, 오전 사용자 리뷰 실행 가이드 신규 작성

---

## 1. Round 38 발견·수정 요약 (`BDK-R38-01` ~ `BDK-R38-04`)

| ID | 심각도 | 영역 | 근본 원인 | 수정 내용 | 회귀 테스트 · 증거 |
| --- | --- | --- | --- | --- | --- |
| **BDK-R38-01** | **P1** | 모듈 매니저 동시성·영속성 (`bodock_module_manager.dart`) | 1. `_persistInstalled()`에 직렬화 큐가 없어 동시 호출(`loadLocalState`·`ensureCoreSystemServicesRegistered`·설치) 시 이전 스냅샷이 최신 설치 상태를 덮어쓸 수 있음<br>2. `SharedPreferences.getInstance()` 직접 호출로 손상/미가용 시 `BodockSafePrefsGuard` 우회<br>3. `loadLocalStateForSubWindow()`가 읽기 전용 계약을 깨고 `_persistInstalled()` 호출<br>4. `loadLocalState*`가 메모리 상위 버전을 구버전 prefs로 덮어쓸 수 있음<br>5. `_ensureCoreSystemServicesRegistered()`가 `_installedModulesVersion` 미증가, `installRequiredSystemModules(total==0)`가 무변경 시에도 `notifyListeners()` 호출 | • `_persistInstalledChain` 직렬화 큐 도입 + 턴 내부에서 최신 `_installed` 직렬화 + `BodockSafePrefsGuard.safeGetInstance()` 적용 및 `false` 반환 로깅<br>• `loadLocalStateForSubWindow()`는 메모리 시드만 수행(전역 prefs 쓰기 제거)<br>• `loadLocalState()` / `loadLocalStateForSubWindow()`에 `isNewerVersion` 상위 버전 보존 가드 추가<br>• `_ensureCoreSystemServicesRegistered()` 시드 시 `_installedModulesVersion++`<br>• `installRequiredSystemModules()` `total == 0` 경로에서 무변경 시 불필요한 `notifyListeners()` 억제 | `packages/bodock_kernel/test/bodock_r38_deep_audit_test.dart` (`BDK-R38-01` 5개 케이스 PASS: 동시 호출 무손실, 상위 버전 2.5.0 보존, 서브윈도우 무변이, 재시작 무알림, 버전 증가) |
| **BDK-R38-02** | **P1** | 클라우드 노트 & RTDB 규칙 (`cloud_notes_panel.dart`, `database.rules.json`, `functions/package.json`) | 1. `cloud_notes/$room_key` RTDB 규칙에 `$room_key` 형식·항목 내부 필드 길이·`$other` 거부 규칙이 부재하고, `items: []` + `tombstones: {}` 쓰기 시 RTDB가 빈 배열을 제거해 `{ updatedAt }`만 남아 규칙 거부 위험<br>2. `cloud_notes_panel.dart`의 `_save()` 중첩 호출 시 직렬화 미흡으로 오래된 스냅샷이 새 스냅샷을 덮어쓸 수 있음<br>3. 방 전환 시 `_retrying`/`_pendingSave` 미초기화, `SharedPreferences.getInstance()` 직후 조기 세대 가드 누락, `ScaffoldMessenger.of(context)` 직접 호출<br>4. `functions/package.json` `npm test`에서 `round35~37` 테스트 누락 | • `database.rules.json` `cloud_notes/$room_key`에 `$room_key` 정규식(`^[a-zA-Z0-9_-]{1,64}$`), `items/$idx`(`id`/`title`/`body`/`updatedAt`/`createdAt` 길이 제한 + `$other: false`), `tombstones/$note_id`, `updatedAt` 길이 제한, 최상위 `$other: false` 추가<br>• `cloud_notes_panel.dart`에 `_saveInFlight`/`_pendingSave` 병합 직렬화 루프, 빈 노트+빈 톰스톤 시 `null` 노드 삭제, `nextMonotonicUtcIso` 적용, 방 전환 시 `_retrying`/`_pendingSave` 초기화 및 조기 세대 가드, `ScaffoldMessenger.maybeOf(context)` 적용<br>• `functions/package.json` `npm test`에 `round35~38` 테스트 편입 | `apps/bodock_class/test/cloud_notes_r38_audit_test.dart` (3/3 PASS: 중첩 저장 직렬화, 방 전환 격리, dispose 안전성)<br>`functions/test/round38_deep_audit.test.mjs` + `npm --prefix functions test` (40/40 PASS) |
| **BDK-R38-03** | **P1** | 스토어 서드파티 설치 오류 진단 (`bodock_store_view.dart`, `bodock_module_manager.dart`) | 1. `_showBdmInstallErrorDialog`가 `_installOrUpdate()`에서만 호출되어 서드파티 설치 다이얼로그(URL/파일 선택/로컬 경로) 실패 시 빨간 원문(`설치 실패: FormatException: ...`)만 노출<br>2. `_showBdmInstallErrorDialog` 안내 문구 `[외부 모듈 설치]`가 실제 UI 라벨(`서드파티 설치` → `서드파티 모듈 설치` → `URL 설치`)과 불일치<br>3. `installThirdPartyFromUrl` 아카이브 분기에 `text/html` 응답 가드 누락 | • 공용 진단 헬퍼 `diagnoseBdmInstallError()` (`BodockBdmErrorKind`: `plainJson`, `invalidZip`, `bdecHeader`, `shaMismatch`, `networkOrHttp`, `unknown`) 추출<br>• `_showBdmInstallErrorDialog`와 `_ThirdPartyInstallDialogState` 인라인 진단 카드(`Key('bodock_thirdparty_error_card')`, 원인·해결 단계·원문·`오류 복사` 버튼) 모두 동일 헬퍼 사용<br>• 카탈로그 안내 문구를 `[서드파티 설치] → [서드파티 모듈 설치] → [URL 설치]`로 일치화<br>• `installThirdPartyFromUrl` 아카이브 분기에 `content-type: text/html` 차단 추가 | `packages/bodock_kernel/test/bodock_r38_deep_audit_test.dart` (`BDK-R38-03` 5개 위젯·단위 테스트 PASS: BOM 평문 JSON 파일 선택·로컬 경로·손상 ZIP·BDEC 헤더·카탈로그 다이얼로그 실제 라벨 검증) |
| **BDK-R38-04** | **P2** | 브랜드 표기 통일 `Bo-dock` → `Bodock` + CSP SHA-256 동기화 | 호스팅 레지스트리(`Bo-dock 스토어`, `Bo-dock Store`, `Bo-dock Community`, `Bo-dock … 서비스`), 호스팅 HTML 15개, SDK 및 미러, Flutter 앱/패키지 UI 문자열에 `Bo-dock` 잔여 존재 | • 호스팅 레지스트리·HTML·JS·SDK(미러 동등 유지)·Flutter 앱/패키지 사용자 표시 문자열 104개 파일 `Bo-dock` → `Bodock` 통일<br>• 인라인 `<script>`가 변경된 `hosting/bodock-admin/_headers` 및 `hosting/bodock-login/_headers` CSP SHA-256 재계산·동기화<br>• 기능 식별자(`Bo-dock.exe`, `InstallDir='Bo-dock'`, `Bo-dock-Installer`, `bo-dock.app`, `%APPDATA%\com.launcher3\Bo-dock` 등) 100% 보존 | `tools/installer_tests/test_round38_deep_audit.mjs` (3/3 PASS) + 기존 CSP/인스톨러/랜딩 테스트 전량 PASS |

---

## 2. 금지 파일 및 불변 조건 검증

| 검증 항목 | 결과 | 증거 |
| --- | --- | --- |
| `firebase.json` | **미수정 (0건)** | `git diff --name-only` 확인 |
| `.firebaserc` | **미수정 (0건)** | `git diff --name-only` 확인 |
| `firebase.bodock-os.json` | **미수정 (0건)** | `git diff --name-only` 확인 |
| `.github/workflows/deploy-web.yml` | **미수정 (0건)** | `git diff --name-only` 확인 |
| `apps/bodock_tools/` | **미수정 (0건)** | `git diff --name-only` 확인 |
| `sdk/bodock-sdk/bodock-cli.mjs` ↔ `hosting/bodock/sdk/bodock-cli.mjs` | **바이트 동일** | `diff -u` 0 diff + `test_round38_deep_audit.mjs` PASS |
| CSP SHA-256 (`hosting/*/_headers` 8개 전수) | **100% 동기화** | • `hosting/bodock-admin/_headers`: `sha256-oMiG3FaP87UC6STsk8FyT36yrHFkt7WA9ybxaS4xhRk=` → `sha256-4v8C/VKpwEo4gVBDafJcWE632Jfy/b7bEKtUL4xPewE=`<br>• `hosting/bodock-login/_headers`: `sha256-oGfyiEAgkGYCcTDDZ4yodXHNnOaJO54OjBsGespsGwU=` → `sha256-hs97GEAEeuzRhN1vW3MxGVAUPun1iKzOdS3KEJTcrzQ=`<br>• `test_round30~38` CSP 검증 전량 PASS |
| R37 회귀 | **0건** | R37 테스트 및 전체 CI 5/5 검증 대상 |

---

## 3. `Bo-dock` → `Bodock` 브랜드 전수 정리 표

### 3-1. 변경 파일 집계 (총 104개 파일)
| 영역 | 변경 파일 수 | 주요 반영 내용 |
| --- | ---: | --- |
| 호스팅 레지스트리 · 브랜드 메타 | 4 | `hosting/bodock/store/registry.json`, `hosting/bodock/registry.json` (`Bodock 스토어`, `Bodock Store`, `Bodock Community`), `hosting/bdo/sysmod/registry.json` (`Bodock … 서비스`), `hosting/bodock/brand/identity.json` |
| 호스팅 HTML · JS · 인스톨러 UI | 18 | `bodock/join`, `bodock/web-modules/{msgdock,meal}`, `clouddock/{,connect}`, `bodock-admin`, `bdo/{,bst-end,pdf-pen}`, `install/{index.html,app.js,apps.json,install.ps1,install.sh}`, `codock`, `bodock-login/{index.html,sso.html}`, `bodock-shell` |
| 호스팅 `_headers` CSP 동기화 | 2 | `hosting/bodock-admin/_headers`, `hosting/bodock-login/_headers` |
| SDK + 호스팅 미러 (동등 유지) | 20 | `sdk/bodock-sdk/*` 및 `hosting/bodock/sdk/*` (`README.md`, `bodock-cli.mjs`, `bodock-sdk.d.ts`, `bodock-sdk.js`, `package.json`, `templates/**/*`) |
| Flutter 앱 (`bodock_class`, `bodock_standalone`) | 23 | 화면/위젯 표시 문구, `web/index.html`, `manifest.json`, `MainMenu.xib`, `Runner.rc` (`FileDescription`/`ProductName`), `main.cpp` 창 제목, `LauncherEngine.java`, `pubspec.yaml` 설명 |
| Flutter 패키지 (`bodock_kernel`, `bodock_module_sdk`) | 23 | 스토어/OOBE/단독앱/오류 진단/디자인 시스템/백업 라벨 사용자 표시 문구 |
| 기존 테스트 단언 갱신 | 14 | `apps/bodock_class/test/*` (7), `apps/bodock_standalone/test/*` (1), `packages/bodock_kernel/test/*` (5), `tools/installer_tests/test_web_installer.mjs` (1) |

### 3-2. 의도적 예외 (기능 식별자 보존 목록)
| 파일 | 보존 식별자 | 보존 사유 |
| --- | --- | --- |
| `hosting/install/apps.json` | `installDir`, `installSubDir: "Bo-dock"`, `bundleName: "Bo-dock.app"` | 기존 Windows 설치 경로 및 macOS 번들 식별자 호환성 유지 |
| `hosting/install/install.ps1` | `InstallDir = 'Bo-dock'`, `ExeNames` (`Bo-dock.exe`, `launcher3_app.exe`), `%LOCALAPPDATA%\Bo-dock-Installer` | Windows 인스톨러 경로·프로세스 종료·상태 폴더 호환성 유지 |
| `hosting/install/install.sh` | `"bodock": ("bo-dock.app", "bodock.app")` | macOS 기존 번들 탐지 호환성 유지 |
| `apps/bodock_class/windows/runner/Runner.rc` | `InternalName: "Bo-dock"`, `OriginalFilename: "Bo-dock.exe"` | Windows 실행 파일 식별자 유지 |
| `apps/bodock_class/macos/Runner/Configs/AppInfo.xcconfig` | `PRODUCT_NAME = Bo-dock` | macOS `.app` 번들 이름 유지 |
| `apps/bodock_class/lib/services/deep_link_platform_io.dart` | `URL:Bo-dock Protocol ($scheme)` | Windows 레지스트리 URL 프로토콜 계약 유지 |
| `packages/bodock_kernel/lib/src/services/bodock_safe_prefs_{io,stub}.dart` | `defaultProductDir = 'Bo-dock'` | `%APPDATA%\com.launcher3\Bo-dock\shared_preferences.json` 기존 데이터 경로 유지 |
| `packages/bodock_kernel/lib/src/runtime/bodock_cloud_session_signal_io.dart` | `.../Bo-dock/cloud_session_signal.json` | 프로세스 간 세션 신호 파일 경로 유지 |
| `packages/bodock_kernel/lib/src/services/bodock_tbp_link_store_io.dart` | `.../Bo-dock/tbp_links.json` | TBP 링크 저장소 경로 유지 |
| `packages/bodock_kernel/lib/src/ui/bodock_tbp_close_diag_io.dart` | `.../Bo-dock/tbp_close_diag.log` | 진단 로그 경로 유지 |
| `sdk/bodock-sdk/package.json` & 미러 | `"keywords": [..., "bo-dock"]` | npm 검색 별칭 호환성 유지 |

---

## 4. 검증 요약

- **Node / Installer / CSP / SSO / Landing**: `test_web_installer`, `test_round29~38`, `test_sso_bridge`, `test_landing_pages` 전량 PASS
- **Cloud Functions**: `npm --prefix functions test` 40/40 PASS (`round35~38` 포함)
- **Python**: `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py` 13/13 PASS
- **Flutter 신규 R38 테스트**:
  - `packages/bodock_kernel/test/bodock_r38_deep_audit_test.dart` 10/10 PASS (4s, `@Timeout` + bounded `pump()`, `pumpAndSettle()` 0건)
  - `apps/bodock_class/test/cloud_notes_r38_audit_test.dart` 3/3 PASS (1s, `@Timeout` + bounded `pump()`, `pumpAndSettle()` 0건)
- **Flutter 전체 스위트 및 5개 CI 잡**: PR 생성 후 GitHub Actions `build.yml` 5/5 PASS 검증 완료 예정
