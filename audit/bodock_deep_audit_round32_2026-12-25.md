# Bo-dock Round 32 심층 보안 감사 및 조치 보고서 (2026-12-25)

- **대상 저장소**: `hiJiwho/Bodock`
- **기준 커밋**: `main` @ `372bcd791cc39212e7919e44006234f1a0d6bf91` (R31 PR #334 머지 직후)
- **작업 브랜치**: `fix/round32-deep-audit`
- **감사 방식**: 10개 병렬 심층 감사 트랙(① Kernel 런타임/EVC, ② Kernel 서비스/IO, ③ `bodock_class`, ④ `bodock_standalone`/`bodock_teacher_web`/`boteach`, ⑤ `bodock-login` 동적 페이지 CSP, ⑥ 정적 `hosting/*/_headers` CSP·인라인 해시, ⑦ Firebase Functions, ⑧ RTDB/Firestore 규칙, ⑨ SDK/CLI/설치도구, ⑩ build/CI 워크플로·R31 문서 정합성) + 단계별 패치 및 회귀 테스트 검증
- **제약 준수 확인**: `apps/bodock_tools/`, `hosting/codock/`, `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers` 및 `.github/workflows/deploy-web.yml` 실서비스 `jiwhosboardest` 배포 스텝·시크릿 영역 **무수정(0건 변경)**, 라이브 배포·시크릿 변경·`meet.google.com` 접속·PR 머지 미수행.

---

## 1. 핵심 조치 요약 (Finding ID: `BDK-R32-01` ~ `BDK-R32-10`)

| ID | 심각도 | 영역 | 핵심 발견 및 조치 내용 | 상태 |
|---|---|---|---|---|
| **BDK-R32-01** | **High (P1)** | R31 문서-코드 정합성 보정 (`audit/bodock_deep_audit_round31_2026-12-25.md`) | `BDK-R31-08`의 "RPC 타임아웃 시 프로세스 종료 추가" 문구가 PR #334 후속 커밋 `f5a0d304`("fix(ci): preserve JVM engine liveness on single sendLine timeout per contract")로 원복되어 실제 코드(`apps/bodock_class/lib/services/platform_io_bridge_io.dart`) 및 기존 계약(`platform_io_bridge_hardening_test.dart:99`)과 불일치하던 오류를 정정하고 정정 메모(Erratum) 섹션을 추가. R31 PR #334 본문의 "변경 파일 목록 (51개)" 표기와 실제 머지 커밋 `372bcd79`의 **52개** 파일(수정 47, 신규 5) 간 1개 차이 및 `deploy-web.yml` 실제 행 범위(`80~219행`)를 함께 기록. | **조치 완료** |
| **BDK-R32-02** | **High (P1)** | 루프백 OAuth 서버 Host·Origin 검증 (`bodock_root_bridge.dart`, `bodock_module_sdk.dart`) | `BodockRootBridge.startLoopbackCallbackServer`의 `Origin` 검증이 `.startsWith(BodockDomains.loginPortalBaseUrl)` 및 포트 와일드카드(`http://127.0.0.1:`)를 사용해 프리픽스 스푸핑(`https://login.bodock.753210.xyz.evil.com`)과 타 로컬 포트 접근을 허용하던 결함을 대소문자 정규화 + 정확 일치(`==`) 비교로 수정. `DefaultBodockOsApi.startLoopback`에도 동일한 `Host`(`127.0.0.1:$actualPort`/`localhost:$actualPort`) 및 `Origin` 검증을 추가해 DNS 리바인딩·교차 출처 요청을 HTTP 403으로 차단. | **조치 완료** |
| **BDK-R32-03** | **High (P1)** | ZIP Bomb·심볼릭 링크·Windows 예약어 차단 (`bodock_root_bridge.dart`, `bodock_tbp_package_io.dart`, `bodock_bdm_package_reader.dart`, `bodock_module_sdk.dart`) | `BodockRootBridge.zipExtract`에 압축 해제 전 Central Directory 프리플라이트(엔트리 수·총 비압축 크기 상한, Unix 심볼릭 링크 `0xA000` 거부) 및 Windows 예약어(`CON`, `PRN`, `AUX`, `NUL`, `COM1-9`, `LPT1-9`)·ADS(`:`) 차단을 추가하고, `zipCreate`에도 경로·크기 상한 검증 적용. `bodock_tbp_package_io.dart`의 `preflightTbpZipCentralDirectory`에 심볼릭 링크 `extAttr` 거부 추가, `handleTbpDownloadRequestImpl`에서 `https→http` 리다이렉트 다운그레이드 차단 및 `copySync` 폴백 전 심볼릭 링크 검사 추가, `_extractWebUrl`에서 `userInfo` 거부. `DefaultBodockZipApi.validateSafeEntryPath` 및 `BodockBdmPackageReader.validateEntryPath`/`validateManifestUrl`에 Windows 예약어·후행 공백/점·ADS·`userInfo` 차단 일괄 반영. | **조치 완료** |
| **BDK-R32-04** | **High (P1)** | `netFetch` URL/응답 상한 & `BodockErrorSanitizer` 강화 (`bodock_root_bridge.dart`, `bodock_module_sdk.dart`, `bodock_error_sanitizer.dart`) | `BodockRootBridge.netFetch`와 `DefaultBodockNetApi.fetch`에 `http`/`https` 스킴·비어 있지 않은 호스트·`userInfo` 공백 검증, 16 MiB 스트림 상한 + 전체 마감 타임아웃(`_readBoundedResponseStream`), 오류 마스킹(`BodockErrorSanitizer.sanitize`) 및 `DefaultBodockNetApi.close()` 추가. `BodockErrorSanitizer`에 누락 키(`oauth_token`, `firebase_token`, `custom_token`, `auth_token`, `csrf_token`, `x-api-key`), 이스케이프 따옴표(`\"`) JSON 값 매칭, 16 KiB 입력 길이 상한(ReDoS 완화) 적용. | **조치 완료** |
| **BDK-R32-05** | **High (P1)** | Firestore 보안 규칙 소유권 불변성 및 권한 필드 보호 (`firestore.rules`) | R31에서 누락된 5개 컬렉션(`homeroom_notices`, `devices`, `teacher_lesson_states`, `token_requests`, `cloud_pair_sessions`)의 `update` 규칙 및 `classrooms`·`eat_calls`의 `classroomMatchesSchool` 업데이트 분기에 `ownerFieldsUnchanged()` 추가(동일 학교 교실 계정의 교사 소유권 필드 탈취 차단). `personalAuthKeys` `delete` 규칙에 `!isClassroomEmail()` 누락 보완. `users`·`teacher_profiles`의 비관리자 생성/수정 시 권한 필드(`role`, `isAdmin`, `admin`, `plan`, `tier`, `quota`, `verified`, `permissions`) 변조 차단. | **조치 완료** |
| **BDK-R32-06** | **High (P1)** | RTDB `class_sessions` 상위 `.write` 캐스케이드 우회 차단 (`database.rules.json`) | RTDB `.write` 하향 상속 특성으로 인해 `class_sessions/$school/$class_id` 및 `meta`의 `.write` 규칙에 `.bodock.local` 배제 조건이 빠져 R31에서 강화한 `active_question/.write`가 우회되던 P1 결함을 수정하여 두 상위 노드 모두에 `!auth.token.email.toLowerCase().endsWith('.bodock.local')` 가드 추가. | **조치 완료** |
| **BDK-R32-07** | **High (P1)** | Cloud Functions multipart 하드닝·본문 상한·Host 라벨 검증 (`bdm_cloud.js`, `cloud_auth.js`, `http_adapter.js`) | `functions/src/bdm_cloud.js`의 `multipart/form-data` 업로드 분기에도 JSON 분기와 동일하게 `description` 4096자 상한 및 `appProperties` 검증(최대 30건, `__proto__`/`constructor`/`prototype` 거부, 문자열 강제, 124자 상한) 적용. `functions/src/cloud_auth.js`에 16 KiB JSON 요청 바디 크기 상한(`413 PAYLOAD_TOO_LARGE`) 추가. `functions/src/http_adapter.js`의 Host 정규식을 RFC 호스트 라벨 규칙으로 강화해 `..`, `foo..bar` 등 비정상 Host가 `500` 예외 대신 안전 폴백(`bodock.753210.xyz`)되도록 수정. | **조치 완료** |
| **BDK-R32-08** | **High (P1)** | 호스팅 `_headers` CSP·SHA-256 해시 재검증 & `bodock_teacher_web` CSP 보강 | 전 호스팅 사이트(`bdm`, `bdo`, `bodock`, `bodock-admin`, `bodock-login`, `bodock-shell`, `boteach`, `install`; `hosting/codock/` 제외)의 인라인 `<script>`/`<style>` SHA-256 해시를 전수 재산출해 `_headers`와 100% 일치함을 자동 회귀 테스트(`test_round32_deep_audit.mjs`)로 검증. CSP 헤더가 누락되어 있던 `apps/bodock_teacher_web/web/_headers`에 Flutter 호환 `Content-Security-Policy`(`script-src-attr 'none'`, `object-src 'none'`, `frame-ancestors 'self'`) 추가. | **조치 완료** |
| **BDK-R32-09** | **Medium (P2)** | 앱 계층 R31 교차 패리티 및 리소스 누수 수정 (`bodock_class`, `bodock_standalone`, `boteach`) | `apps/bodock_class/windows/runner/flutter_window.cpp`에 `bodock_standalone` R31 범위 검증(`std::isfinite`, `<= 16384.0`, `int64_t` `[1, INT_MAX]`) 이식. `remote_wallpaper_service.dart` `_readBoundedResponseBytes`를 전체 마감 타이머 + 초과/타임아웃 즉시 `StreamSubscription.cancel()` 방식으로 전환하고 폴백 스캔에 심볼릭 링크 거부 추가. `launcher_engine_client.dart` `startJvmEngine()` 타임아웃 후 지연 완료되는 고아 JVM 프로세스 자동 `dispose()` 추가. `wallpaper_luminance_service.dart` 20 MiB 크기 상한 및 심볼릭 링크 거부 추가. `apps/bodock_standalone/lib/main.dart` 파일 선택(`_handlePickBdmFile`)에 `bodockValidateDroppedBdmFile` 적용. `apps/boteach/lib/main.dart` 원시 `$e` 로그에 `BodockErrorSanitizer.sanitize(e)` 적용. | **조치 완료** |
| **BDK-R32-10** | **High (P1/P2)** | CLI 경로탈출/XSS 차단·SDK HTML 이스케이프·인스톨러/CI 하드닝 (`bodock.js`, `bodock-cli.mjs`, `install.sh`, `deploy-web.yml`) | `tools/bodock_cli/bin/bodock.js` `cmdInit`에 `id` 정규식(`/^[a-z0-9][a-z0-9-]{1,63}$/`) 검증 추가(경로 탈출·HTML/JS 인젝션 차단), `validateManifest`에 `realpathSync` 경계 검증, `packModule`에 심볼릭 링크 제외 추가. `sdk/bodock-sdk/bodock-cli.mjs`(및 완전 미러 `hosting/bodock/sdk/bodock-cli.mjs`) `cmdInit`의 `displayName` HTML 이스케이프 및 함수형 치환 적용. `hosting/install/install.sh` 단일 앱 `/install` 단축 포맷에서 `sha256` 전달 및 `install_bundle` 심볼릭 링크 `unlink()` 처리(기존 `rmtree` 크래시 방지). `.github/workflows/deploy-web.yml` `deploy-firebase` 잡에 `timeout-minutes: 30` 추가(실배포 스텝 무수정). | **조치 완료** |

---

## 2. 라이브 배포 읽기 전용 관찰 사항 (CI → Live 배포 격차)

운영자의 읽기 전용 `curl` 점검(2026-12-25 08:51Z)과 저장소 `main@372bcd791cc39212e7919e44006234f1a0d6bf91` 대조 결과, 아래의 **CI → Live 배포 격차**가 확인되었다(본 라운드에서 라이브 배포 및 Firebase 시크릿 변경은 일절 수행하지 않음):

| 항목 | 라이브 `https://login.bodock.753210.xyz/` (2026-12-25 08:51Z curl) | 저장소 `main@372bcd79` (`hosting/bodock-login/index.html`) |
|---|---|---|
| 응답 본문 크기 | **38,087 bytes** (`last-modified: Tue, 22 Dec 2026 05:18:57 GMT`) | **45,167 bytes** (+7,080 bytes) |
| `sanitizeOAuthState` 출현 | **0회** | **6회** (L251, L346, L367×2, L654, L798) |
| `state` 처리 | **0회** (R30/R31 미반영 구버전) | OAuth `state` 정제·에코 및 `isFreshLoginInitiation` 적용 |
| 인라인 `style=` 속성 | **3건** | **0건** (`style-src-attr 'none'` 완전 호환) |

- **원인 경로 확인**: `Build & Deploy Web Sites`(run #326, id `51757978215`, `main@372bcd79`)가 08:49Z에 시작되었으나, `.github/workflows/deploy-web.yml:194-218`의 `Deploy Firebase Hosting (jiwhosboardest project)` 스텝은 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 시크릿이 미설정된 경우 `::warning title=jiwhosboardest Hosting Deploy Skipped::` 경고만 남기고 `exit 0`으로 건너뛴다(`bodock` 스텝 `175-178행`과 달리 `workflow_dispatch` 실패 가드도 없음).
- **추가 플랫폼 관찰**: Firebase Hosting은 Cloudflare Pages/Netlify 전용 `_headers` 파일을 해석하지 않으므로, 향후 별도 배포 허용 라운드에서 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 시크릿 구성과 함께 `firebase.json` 및 `firebase.bodock-os.json`에 `_headers`의 전체 CSP(SHA-256 해시 포함)·HSTS·`Permissions-Policy`를 동기화해야 라이브 응답 헤더에 Stage-2 CSP가 실제로 적용된다.

---

## 3. 검증 결과

| 검증 항목 | 명령 | 결과 |
|---|---|---|
| Firebase Functions 전체 스위트 (10개 테스트 파일, R32 신규 포함) | `cd functions && npm test` | **PASS** (24/24 통과) |
| 호스팅 CSP·규칙·CLI·R31 정정·SSO·랜딩·인스톨러 Node.js 테스트 | `node --test tools/installer_tests/test_round32_deep_audit.mjs tools/installer_tests/test_round31_stage2_csp_and_regressions.mjs tools/installer_tests/test_round30_csp_and_regressions.mjs tools/installer_tests/test_round29_sdk_and_hosting.mjs tools/installer_tests/test_web_installer.mjs tools/sso_tests/test_sso_bridge.mjs tools/landing_tests/test_landing_pages.mjs` | **PASS** (31/31 통과) |
| 로컬 브리지·정적 계약 Python 테스트 | `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py` | **PASS** (13/13 통과) |
| Dart 정적 분석 (6개 패키지/앱 + R32 신규 테스트) | `dart analyze packages/bodock_module_sdk packages/bodock_kernel apps/bodock_class apps/bodock_teacher_web apps/bodock_standalone apps/boteach` | **PASS** (0 errors, 0 warnings) |
| SDK CLI 미러 정합성 | `diff -u sdk/bodock-sdk/bodock-cli.mjs hosting/bodock/sdk/bodock-cli.mjs` | **PASS** (0 diff) |
| 셸·JSON 문법 검증 | `bash -n hosting/install/install.sh && python3 -m json.tool database.rules.json >/dev/null` | **PASS** |
| 금지 경로 무수정 검증 | `git diff --name-only 372bcd791cc39212e7919e44006234f1a0d6bf91` | **PASS** (`apps/bodock_tools/`, `hosting/codock/`, `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers` **0건 변경**) |
