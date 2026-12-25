# Bo-dock Round 30 심층 보안 감사 및 조치 보고서 (2026-12-25)

- **대상 저장소**: `hiJiwho/Bodock`
- **기준 커밋**: `main` @ `0393bd0` (PR #331 R28 `a23013e` · PR #332 R29 `0393bd0` 머지 직후)
- **작업 브랜치**: `fix/round30-deep-audit`
- **감사 방식**: 10개 병렬 심층 감사 트랙(업데이터 SHA-256, 레거시 패스키 마이그레이션/정리, 단계적 CSP, 코드 서명·릴리스 파이프라인, `deploy-web.yml` 읽기 전용 원인 분석, R28 사소 관찰 3건, 커널·앱 교차 회귀, Functions·규칙·호스팅·SDK 교차 회귀, 스탠드얼론·어드민·설치 스크립트 교차 회귀, Firebase 규칙·헤더·문서 정합성) + 단계별 패치 및 회귀 테스트 검증
- **제약 준수 확인**: `apps/bodock_tools/`, `hosting/codock/`, `hosting/cocdock/`, `.github/workflows/deploy-web.yml`, `firebase.json`, `.firebaserc`, `firebase.bodock-os.json` **무수정(0건 변경)**, 실서비스 `jiwhosboardest` 배포/시크릿 변경 없음, PR 머지 미수행.

---

## 1. 핵심 조치 요약 (Finding ID: `BDK-R30-01` ~ `BDK-R30-10`)

| ID | 심각도 | 영역 | 핵심 발견 및 조치 내용 | 상태 |
|---|---|---|---|---|
| **BDK-R30-01** | **High** | 업데이터·인스톨러 무결성 | `BodockKernelUpdateService`에 `sha256` 필드·`version.json` 및 GitHub Release(`asset.digest` / `SHA256SUMS.txt`) 파싱·`downloadAndInstall` fail-closed 검증·스트리밍 SHA-256 해싱·Windows PowerShell 자가 업데이트 스크립트 `Get-FileHash` + ZIP 폭탄(4096 엔트리/512MB)·NTFS ADS(`:`) 차단 추가. `hosting/install/{app.js,install.ps1,install.sh}` 및 `tools/windows_installer/*`에 선택적 64-hex SHA-256 검증 경로 통합. | **조치 완료** |
| **BDK-R30-02** | **High** | 레거시 패스키 정리·RTDB 규칙 | `BoardestLegacyMigrationLoader`의 민감 키 정리 패턴을 `passkey\|totp\|otp\|pin\|refresh\|jwt\|auth_?code\|bearer\|pair`로 확장하고 마이그레이션 후 `auth_refresh_token` 및 잔여 민감 `auth_*` 키 제거. `BodockModuleManager` `sys-auth` 로그아웃 시 `class_drive_token`/`teacher_drive_token`/`_cloudOtpSessionKey`/`_cloudSessionId` 완전 소거. `database.rules.json`의 `passkey/sessions`, `passkey/vaults`, `passkey/auto_otp` 이메일 폴백에 `auth.token.email_verified == true` 강제, `.bodock.local` 차단 및 `ownerUid` 불변성 검증 추가. | **조치 완료** |
| **BDK-R30-03** | **High** | 정적 호스팅 단계적 CSP | 8개 호스팅 `_headers`(`bdm`, `bdo`, `bodock`, `bodock-admin`, `bodock-login`, `bodock-shell`, `boteach`, `install`)에 Stage-1 `Content-Security-Policy`, `Strict-Transport-Security`, `Permissions-Policy` 전면 적용. 인라인 이벤트 핸들러가 없는 6개 사이트(`bdm`, `bdo`, `bodock`, `bodock-admin`, `bodock-login`, `bodock-shell`)는 인라인 `<script>` 실측 SHA-256 해시 화이트리스트 적용, `install`은 `script-src 'self'` 엄격 적용, `boteach` 및 `clouddock/connect`는 Stage-1 `'unsafe-inline'` 유지하되 `object-src 'none'`, `base-uri 'self'`, `form-action 'self'`, `connect-src`/`frame-src` 제한. `install`/`bodock-login`은 `http://127.0.0.1` 루프백 보호를 위해 `upgrade-insecure-requests` 제외, `bodock-login` `/sso`·`/sso.html` 임베드 허용(`frame-ancestors`). `clouddock`은 Track AI 규칙(`hosting/clouddock/_headers` 미생성) 및 `firebase.json` 동결을 준수하여 `<meta http-equiv="Content-Security-Policy">` 적용. | **조치 완료** |
| **BDK-R30-04** | **High** | 코드 서명·릴리스 파이프라인 | `.github/workflows/build.yml` 전 잡에 `timeout-minutes` 부여, Windows Authenticode(`signtool`) 및 macOS Developer ID(`codesign`/`notarytool`/`stapler`) 시크릿 게이트 서명 단계와 임시 키체인/PFX 정리(`finally`/`trap`) 추가, `publish-latest-release`에서 단일 `git ls-remote` 가드 + `SHA256SUMS.txt`(`sha256sum -c` 자가검증)·`release-manifest.json` 생성, `hiJiwho/Bodock` `gh release create` 누락 인자(`-- all-assets/*`) 수정. `reconcile_registries.py`·`sync_store_mirror.sh`·`build_web_module.sh`·`pack_standalone_app.ps1`의 원자적 쓰기·심볼릭 링크 차단·인자 검증 강화. | **조치 완료** |
| **BDK-R30-05** | **Medium** | R28 사소 관찰 3건 | (1) `hosting/clouddock/connect/index.html` `handleOtpConnect`에 중복 제출 가드(`isSubmitting \|\| isCompleted`) 및 `schoolId(48)`/`schoolName(80)`/`device(64)`/`teacher(80)` `.slice()` 클램핑, `tsParam` 엄격 숫자 파싱 및 `hydrateRtdbSession` `Number.isFinite` 검증 적용. (2) `stopCountdown()` 도입 및 `startCountdown()`의 `Number.isFinite(expiresAtMs)` 가드·만료 시 타이머 누수 차단. (3) `hosting/bdo/index.html`의 `allow-modals` 미부여 보안 정책을 유지하면서 `hosting/bdm/index.html` `#btnSendMealCall`의 `alert()` 3건을 인라인 DOM 상태 영역(`#mealCallStatus`, `textContent`)으로 교체. | **조치 완료** |
| **BDK-R30-06** | **High** | Functions·Firestore/RTDB·문서 정합성 | `drive_write_service.dart`의 `oauthWorkerUrl` 리프레시 POST에 `Origin: https://bodock.753210.xyz` 추가(R29 `403 ORIGIN_REQUIRED` 네이티브 회귀 해소). `http_adapter.js`에서 스푸핑된 `x-bodock-socket-ip` 제거 후 신뢰 소켓 IP 주입, `cloud_auth.js`/`comcigan.js`의 스푸핑 가능 `cf-connecting-ip`/`x-real-ip` 폴백 제거 및 lookup-before-evict 레이트 리미터 수정, `comcigan.js` 오류/폴백 `Cache-Control: no-store` 및 `office`/`neisCode` 정규식 검증 추가, `bdm_cloud.js` IP당 분당 120회 레이트 리미터 및 502/503/504 업스트림 오류 메시지 정제. `firestore.rules`의 `isClassroomEmail()` 도메인 패턴 보강 및 `audit_logs` `uid == request.auth.uid` 강제. `docs/RTDB_RULES_DEPLOYMENT.md` 표 드리프트 정정. | **조치 완료** |
| **BDK-R30-07** | **Medium** | 호스팅·클래스웹·SDK 교차 회귀 | `apps/bodock_class/web/index.html` 선행 슬래시 정규화 및 `url.origin === allowedOrigin` 오픈 리다이렉트 방지. `hosting/bodock-login/sso-client.js` `triggerLogout` 타임아웃 `Number.isFinite && > 0` 검증. `hosting/bodock-login/index.html` 루프백 리퍼러 자동 로그아웃 방지(확인 버튼 요구) 및 `.finally()` 상태 갱신. `sdk/bodock-sdk/bodock-cli.mjs`(및 `hosting/bodock/sdk/bodock-cli.mjs` 미러) `cmdDev` `X-Content-Type-Options: nosniff` 추가 및 `validateModuleDir` 엔트리 심볼릭 링크 탈출/`isFile()` 검증. `hosting/install/app.js` 모든 `href` 할당에 `safeHttpsUrl()` 적용. `hosting/install/install.ps1` 스테이징 디렉터리를 `$installParent` 하위로 이동(동일 볼륨 원자적 `Move-Item`), `install.sh` 연쇄 심볼릭 링크 부모 경로 차단, `ProcessCleanupHelper.cs` 광범위 `modulePath == null && nameMatch` 프로세스 종료 폴백 제거. | **조치 완료** |
| **BDK-R30-08** | **Medium** | 커널·모듈 SDK·앱 교차 회귀 | `bodock_module_manager.dart` 웹 모듈 패키지 저장 전 64-hex `manifest.sha256` 선검증(write-before-verify 순서 역전 해소). `bodock_module_sdk.dart` `extractBytes`/`listEntries` ZIP 중앙 디렉터리 프리플라이트 검증 추가. `remote_wallpaper_service.dart` `followRedirects = false` + 수동 5-hop 허용목록 검증. `platform_io_bridge_io.dart` 제어문자/따옴표/공백 차단 및 macOS `open --`. `bodock_local_html_host_io.dart` 실제 `server.port` 바인딩 및 `Origin: null` 거부. `bodock_evc_runtime.dart` `webview.loadUrl` `userInfo.isEmpty`/`about:blank` 한정. `bodock_tbp_package_io.dart` Windows 예약어·대소문자 무시·심볼릭 링크 차단. `bodock_bdm_package_reader.dart` 잘린 CD 엔트리 예외 처리. `bodock_root_bridge.dart` 쓰기 전 `isLinkSync` 검사. `bodock_error_sanitizer.dart` `Cookie`/`Set-Cookie` 마스킹. `bodock_sub_window_args.dart` 비허용 `--url=` 폐기. | **조치 완료** |
| **BDK-R30-09** | **Info (Read-Only)** | `Build & Deploy Web Sites` 실패 분석 | 아래 섹션 2에 읽기 전용 근본 원인 및 잔여 관찰 사항 정리 완료(`deploy-web.yml` 및 Firebase 설정 무수정). | **분석 완료 (읽기 전용)** |
| **BDK-R30-10** | **High** | Codock Drive OAuth `state` 에코 | `hosting/bodock-login/index.html`에 `sanitizeOAuthState()`(최대 256자, 제어문자 차단) 도입 후 초기 URL `state` 파싱, `savePendingState`/`collectOAuthMeta` 보존, 팝업 `postMessage` 및 리다이렉트 해시 파라미터 `state` 에코 지원(`state` 미전달 기존 호출 100% 하위호환). 변경된 인라인 `<script>` SHA-256 해시를 `hosting/bodock-login/_headers` CSP에 동기화. | **조치 완료** |

---

## 2. `Build & Deploy Web Sites` (`deploy-web.yml`) 실패 읽기 전용 원인 분석 (`BDK-R30-09`)

GitHub Actions 실행 이력(`gh run list` / `gh run view`)을 읽기 전용으로 확인한 결과는 다음과 같습니다.

1. **실패 이력 및 근본 원인**:
   - **실패 런**: `51728854822` (커밋 `8f0c83d`, PR #330 R27) 및 `51737733440` (커밋 `a23013e`, PR #331 R28)
   - **실패 위치**: 잡 `deploy-firebase`, 스텝 #7 `Test Cross-Subdomain SSO Bridge & Landing Pages` (`node --test tools/sso_tests/test_sso_bridge.mjs`), 종료 코드 `1`
   - **오류 내용**: `AssertionError: actual undefined !== expected 't@example.com'` (`tools/sso_tests/test_sso_bridge.mjs:123`)
   - **원인**: PR #330(`8f0c83d`)에서 `hosting/bodock-login/sso-client.js:63,125`에 fail-closed `event.source !== iframe.contentWindow` 검증을 도입했으나, 당시 `tools/sso_tests/test_sso_bridge.mjs`의 모의 `postMessage` 디스패처에 `source` 속성이 누락되어 스텝 #7이 실패했고, 후속 스텝 #8~#14(웹 빌드 및 호스팅 배포)가 전부 스킵됨.
2. **현재 `main` (`0393bd0f`, PR #332 R29) 상태**:
   - **해결됨**: 런 `51739268488` (`2026-12-25T06:25:09Z`, 소요 4분 23초)이 **전 단계 통과(PASS)** 하여 `bodock` 프로젝트의 `bdmsys`, `bdmmod`, `bodock-by-jiwho` 배포가 정상 완료됨.
3. **읽기 전용 부가 관찰 사항 (향후 운영/별도 라운드 권고 — 본 라운드 무수정)**:
   - `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 시크릿이 미설정 상태여서 스텝 #14에서 `::warning`을 출력하고 `jiwhosboardest` 8개 호스팅 타깃(`bodock`, `bdo`, `clouddock`, `bodock-teacher`, `boteach`, `bdm`, `bodock-login`, `bodock-admin`) 배포를 스킵함.
   - `bodock-by-jiwho` 배포 시 4개 Cloud Function rewrite(`bdmCloud`, `comcigan`, `cloudAuth` ×2) 미연결 경고 발생.
   - `deploy-web.yml:67-69`의 Functions 테스트 명령에 `comcigan_cache_rl`, `http_adapter`, `round28_deep_audit`, `round29_cloud_auth`, `round30_deep_audit`가 아직 포함되지 않음(`npm test` 통합 권장).
   - `firebase.bodock-os.json`이 `deploy-web.yml`에서 참조되지 않으며, `HOSTING.md` 및 `docs/EXTERNAL_API.md` 일부 경로에 구 도메인/워커 참조(`bodock-login.web.app`, `tools/cloud_auth_worker`)가 잔존함.

---

## 3. 검증 결과

| 검증 항목 | 명령 | 결과 |
|---|---|---|
| Dart 정적 분석 (`bodock_module_sdk`, `bodock_kernel`, `bodock_class`, R30 신규 테스트) | `dart analyze /working_dir/.../packages/bodock_module_sdk`, `.../packages/bodock_kernel`, `.../apps/bodock_class`, `.../test/bodock_r30_deep_audit_test.dart` | **PASS** (Error 0, Warning 0; Flutter 3.47 기존 `material.dart` deprecation info만 존재) |
| Firebase Functions 전체 + R29/R30 회귀 테스트 | `cd functions && npm test && node --test test/round29_cloud_auth.test.mjs test/round30_deep_audit.test.mjs` | **PASS** (17 BDM Cloud + Cloud Auth + 22 Comcigan + 3 Comcigan RL + 2 http_adapter + 5 R28 + 3 R29 + 4 R30 = 전원 통과) |
| 호스팅 CSP·SSO·랜딩·인스톨러 Node.js 테스트 | `node --test tools/installer_tests/test_round30_csp_and_regressions.mjs tools/installer_tests/test_round29_sdk_and_hosting.mjs tools/installer_tests/test_web_installer.mjs tools/sso_tests/test_sso_bridge.mjs tools/landing_tests/test_landing_pages.mjs` | **PASS** (21/21 통과) |
| 로컬 브리지·정적 계약 Python 테스트 | `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py` | **PASS** (13/13 통과) |
| 셸·파이썬 구문 검사 | `bash -n hosting/install/install.sh tools/sync_store_mirror.sh tools/web_modules/build_web_module.sh && python3 -m py_compile tools/reconcile_registries.py` | **PASS** |
| RTDB 규칙 JSON 문법 검증 | `python3 -m json.tool database.rules.json` | **PASS** |

> 참고: 로컬 샌드박스 VM의 `Directory.current` 경로 특성상 `flutter test`는 GitHub Actions PR CI(`build.yml` `analyze` 잡)에서 전체 5개 Flutter 패키지/앱 스위트로 최종 실행·검증됩니다.

---

## 4. 후속 라운드 권장 과제

1. **Stage-2 CSP (인라인 핸들러 제거)**: `hosting/boteach/index.html`(25개 `onclick=`)과 `hosting/clouddock/connect/index.html`(9개 인라인 핸들러)을 `addEventListener`로 리팩터링해 `'unsafe-inline'` 완전 제거.
2. **코드 서명 시크릿 활성화**: GitHub Secrets에 `WINDOWS_SIGN_CERT_BASE64`/`WINDOWS_SIGN_CERT_PASSWORD`, `MACOS_SIGN_CERT_BASE64`/`MACOS_SIGN_CERT_PASSWORD`/`MACOS_SIGN_IDENTITY`(+ Apple Notarization 시크릿) 등록 후 릴리스 서명 검증.
3. **Firebase 배포 및 `deploy-web.yml` 정비(별도 배포 허용 라운드)**: `deploy-web.yml` Functions 테스트를 `npm test`로 통합하고, `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 시크릿 및 `firebase.json` 내 CloudDock CSP 헤더 반영.
