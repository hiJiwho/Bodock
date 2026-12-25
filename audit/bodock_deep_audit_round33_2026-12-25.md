# Bo-dock Round 33 심층 보안 감사 및 조치 보고서 (2026-12-25)

- **대상 저장소**: `hiJiwho/Bodock`
- **기준 커밋**: `main` @ `421c53c1db17a21691026e3ff638c6a9b833bb2d` (R32 PR #335 머지 직후)
- **작업 브랜치**: `fix/round33-deep-audit`
- **감사 방식**: 10개 병렬 심층 감사 트랙(① R32 교차 회귀·커널 EVC/패키지 IO, ② 커널 서비스·`bodock_module_sdk`, ③ `apps/bodock_class`, ④ `bodock_standalone`/`bodock_teacher_web`/`boteach`, ⑤ Firebase Functions, ⑥ Firestore/RTDB 보안 규칙, ⑦ `hosting/` Stage-2 CSP ↔ `firebase*.json` 헤더 동기화 설계, ⑧ 호스팅 정적 웹앱, ⑨ SDK/CLI/인스톨러, ⑩ CI 워크플로·테스트 커버리지)
- **R32 교차 회귀 점검 결과**: R32 30파일 머지(`421c53c`)에서 기능적 회귀 **0건** 확인. 단, 인접 코드 경로에 남아 있던 미완 패리티·우회 경로·리소스 누수(`BDK-R33-01` ~ `BDK-R33-10`)를 본 라운드에서 전량 보완함.
- **제약 준수 확인**: `apps/bodock_tools/`, `hosting/codock/`, `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers` 및 `.github/workflows/deploy-web.yml` 실서비스 `jiwhosboardest` 배포 스텝·시크릿 영역 **무수정(0건 변경)**, 라이브 배포·시크릿 변경·`meet.google.com` 접속·PR 머지 미수행.

## 1. 핵심 조치 요약 (Finding ID: `BDK-R33-01` ~ `BDK-R33-11`)

| ID | 심각도 | 영역 | 핵심 발견 및 조치 내용 | 상태 |
|---|---|---|---|---|
| **BDK-R33-01** | **High (P1)** | `netFetch` 리다이렉트 검증 및 루프백 서버 메서드·CSP 강화 (`bodock_root_bridge.dart`, `bodock_module_sdk.dart`) | `BodockRootBridge.netFetch`와 `DefaultBodockNetApi.fetch`가 `followRedirects` 기본값(`true`)으로 동작해 `https -> http` 다운그레이드·`userInfo` 포함 리다이렉트·교차 출처 `Authorization`/`Cookie` 전달이 가능했고, 초과 `contentLength` 시 `.drain()`으로 전체 스트림을 소모하던 결함을 수정. `followRedirects = false` 수동 리다이렉트 루프(최대 5홉, 단일 `deadline`, 홉별 URL/다운그레이드 검증, 교차 출처 민감 헤더 제거, 즉시 `sub.cancel()`) 적용. 루프백 OAuth 서버에 `GET` 외 `405`, `/favicon.ico` `204` 단락, `Content-Security-Policy` 헤더, `try/catch/finally` 정리 및 오류 마스킹 추가. | **조치 완료** |
| **BDK-R33-02** | **High (P1)** | ZIP/BDM/TBP 심볼릭 링크·예약어·마감 타임아웃 패리티 (`bodock_root_bridge.dart`, `bodock_bdm_package_reader.dart`, `bodock_tbp_package_io.dart`, `bodock_evc_runtime.dart`, 커널 원자적 복사 폴백 5종) | `BodockRootBridge.zipExtract`에 `resolveSymbolicLinksSync()` 기반 상위 디렉터리 심볼릭 링크 탈출 차단 및 `_preflightRootZip` CD 엔트리 수 일치·파일명 검증 추가. `BodockBdmPackageReader._preflightZipCentralDirectory`에 Unix 심볼릭 링크(`extAttr` `0xA000`) 거부 추가. `bodock_tbp_package_io.dart`에 ADS(`:`)·후행 `[. ]+` Windows 예약어 차단, 캐시 반환 전 심볼릭 링크 검사, 리다이렉트+본문 단일 `deadline` 적용. `bodock_evc_runtime.dart` `webview.loadHtml`의 `baseUrl` 검증 및 `BodockErrorSanitizer.sanitize(e)` 적용. 커널 5개 파일(`bodock_pen_dock_file_saver_io.dart`, `bodock_tbp_capture_io.dart`, `bodock_ab_slot_store.dart`, `bodock_safe_prefs_io.dart`, `bodock_kernel_update_service.dart`)의 `copy`/`copySync` 폴백 전 `isLinkSync` 가드 추가. | **조치 완료** |
| **BDK-R33-03** | **High (P1)** | `BodockErrorSanitizer` 경계 우회·스킴 확장 & Drive MIME 헤더 인젝션 차단 (`bodock_error_sanitizer.dart`, `drive_write_service.dart`) | `BodockErrorSanitizer.sanitize`가 16 KiB 절단 후 정규식을 적용해 경계(offset 16384)에 걸친 API 키/토큰 접두사가 노출되던 결함을 256자 오버랩 선마스킹 후 절단으로 수정. `_urlCredentialsPattern`을 `ws`/`wss`/`ftp`/`postgres`/`mysql`/`redis`/`mongodb` 및 비밀번호 내 `@`까지 확장하고 `_mapSecretPattern`/`_jsonSecretPattern` 키 목록을 동기화(`oauthToken`, `firebaseToken`, `customToken`, `authToken`, `csrfToken`, `x-goog-api-key`, `x-auth-token`, `proxy-authorization`, `set-cookie`). `drive_write_service.dart` 멀티파트 `Content-Type` 헤더에 삽입되는 `mimeType`을 정규식으로 검증해 CR/LF 인젝션 차단. | **조치 완료** |
| **BDK-R33-04** | **High (P1)** | `bodock_class` 캐시 경로 탈출·심볼릭 링크·TOCTOU·오류 마스킹·Win32 경계 검증 (`remote_wallpaper_service.dart`, `wallpaper_luminance_service.dart`, `deep_link_platform_io.dart`, `cockpit_panel.dart`, `desktop_system_apps_service.dart`, `flutter_window.cpp`) | `remote_wallpaper_service.dart`의 캐시 경로 검증을 `resolveSymbolicLinksSync()`로 전환해 `..`/상위 심볼릭 링크 탈출을 차단하고 `_writeAtomically` 복사 폴백 전 심볼릭 링크 거부 및 `_readBoundedResponseBytes` 취소 예외 삼킴 처리. `wallpaper_luminance_service.dart`를 `openRead()` 상한 스트리밍 읽기로 전환해 TOCTOU 제거. `deep_link_platform_io.dart`에 RFC 3986 스킴 정규식 및 실행 경로 제어문자 제거 추가. `cockpit_panel.dart`·`desktop_system_apps_service.dart` 원시 오류/stderr에 `BodockErrorSanitizer.sanitize` 적용. `flutter_window.cpp` `Utf8ToWide` 길이 상한·`MB_ERR_INVALID_CHARS`·반환값 검사 및 `ClampAndCenterSubWindow` `work_w/work_h <= 0` 가드 추가. | **조치 완료** |
| **BDK-R33-05** | **Medium (P2)** | `bodock_teacher_web`·`bodock_standalone` 오류 마스킹, 세션 경합 가드 & CSP 보강 (`bodock_teacher_web/lib/main.dart`, `student_join_session_dialog.dart`, `bodock_teacher_web/web/_headers`, `bodock_standalone/lib/src/*`) | `apps/bodock_teacher_web/lib/main.dart`(4곳) 및 `apps/bodock_standalone/lib/src/`(`standalone_recent_store.dart`, `standalone_settings_store.dart`, `standalone_web_drop_web.dart`)의 원시 `$e` 로그에 `BodockErrorSanitizer.sanitize(e)` 적용. `student_join_session_dialog.dart` `_confirmResetResponses`에 `_sessionGeneration` 세대 검증 추가(대화상자 대기 중 세션 재시작 경합 방지). `apps/bodock_teacher_web/web/_headers` CSP에 `worker-src 'self' blob:;` 추가. | **조치 완료** |
| **BDK-R33-06** | **High (P1/P2)** | Firebase Functions 스트리밍 본문 상한·UTF-8 바이트 검증·`comcigan` 선형시간 `deobfAll` (`cloud_auth.js`, `bdm_cloud.js`, `comcigan.js`) | `cloud_auth.js`에서 `Content-Length` 누락/chunked 요청 시 16 KiB 초과 본문이 메모리에 전량 버퍼링되던 결함을 `request.body.getReader()` 스트리밍 카운터+조기 취소(`413`)로 수정. `bdm_cloud.js` JSON `utf8` 업로드를 UTF-16 `.length` 대신 `Buffer.byteLength(rawContent, 'utf8')`로 선검사. `comcigan.js`의 `O(N^2)` 정규식 `deobfAll`을 선형 `indexOf` 파서로 교체해 ReDoS 제거 및 `bootstrapComciSession` 응답을 512 KiB 스트리밍 상한으로 제한. | **조치 완료** |
| **BDK-R33-07** | **High (P1)** | Firestore `schoolCode` 불변성·권한 필드 확장 & RTDB 캐스케이드/조인코드 격리 (`firestore.rules`, `database.rules.json`) | `firestore.rules`에 `schoolCodeUnchanged()`를 추가해 `classrooms`/`eat_calls` 비관리자 수정 시 타 학교 이동 차단, `noPrivilegedFields`/`privilegedFieldsUnchanged`에 `roles`, `is_admin`, `claims`, `entitlements`, `subscription` 추가, `teacher_profiles`/`teacher_cloud_tokens`에 `!isClassroomEmail()` 추가, `isClassroomEmail()`에서 `request.auth.token.get('email', null)` 안전 참조 적용. `database.rules.json`의 `class_session_codes/$join_code`에 `.bodock.local` 배제 추가 및 `class_sessions/$school/$class_id/.write`에서 `meta/teacherUid` 미설정 시 무제한 하위 쓰기 캐스케이드 차단. | **조치 완료** |
| **BDK-R33-08** | **High (P1/P2)** | 호스팅 루프백 OAuth `state`·포트 강화, `bdm` 타이머 누수 수정 & SDK 템플릿 CSP 호환 (`hosting/bodock-login/*`, `hosting/bdm/*`, `sdk/bodock-sdk/templates/web-module/index.html`) | `hosting/bodock-login/index.html` 데스크톱 루프백 분기 이전에 `activeState`를 계산해 `/oauth-callback`에 `state`를 전달하고, 허용 포트를 비특권 범위(`1024..65535`)로 제한. `hosting/bdm/index.html` `clock` 모듈의 `clockInterval`/`timer`를 모듈 전환 정리 훅에 등록해 인터벌 누적 누수 제거. 두 페이지의 변경된 인라인 `<script>` SHA-256 해시를 재산출해 `_headers`에 100% 동기화. `sdk/bodock-sdk/templates/web-module/index.html`(및 미러 `hosting/bodock/sdk/templates/web-module/index.html`)의 인라인 `onerror=` 속성을 `addEventListener('error', ...)`로 교체해 `script-src-attr 'none'` 호환성 확보. | **조치 완료** |
| **BDK-R33-09** | **High (P1/P2)** | 인스톨러·CLI·SDK 심볼릭 링크·Host·ZIP 스트림 크기 검증 강화 (`install.sh`, `bodock.js`, `bodock-cli.mjs`, `pack_standalone_app.ps1`, `build_web_module.sh`) | `hosting/install/install.sh`에 대소문자 무시 심볼릭 링크 부모 검사(macOS APFS/HFS+ 우회 차단), 순수 Python 폴백 `_is_zip_symlink` 거부, `install_bundle` 예외 정리 경로 `is_symlink()` 가드 추가. `tools/bodock_cli/bin/bodock.js` `cmdDev`에 `Host` 헤더 검증·`decodeURIComponent`·`\0` 차단·와일드카드 CORS 제거 및 `validateManifest` `isFile()` 검증 추가. `sdk/bodock-sdk/bodock-cli.mjs`(및 완전 미러 `hosting/bodock/sdk/bodock-cli.mjs`) `cmdDev`에 `Host` 검증 및 `new URL()` 예외 처리 추가. `tools/pack_standalone_app.ps1`에서 CD 헤더 `$entry.Length` 신뢰 대신 실제 스트리밍 해제 바이트를 카운트하도록 강화. `tools/web_modules/build_web_module.sh` 빈 디렉터리 글롭 가드 추가. | **조치 완료** |
| **BDK-R33-10** | **Medium (P2)** | PR CI 게이트 커버리지 확대 (`.github/workflows/build.yml`) | PR 트리거 워크플로(`build.yml` `analyze` 잡)에서 누락되어 있던 `packages/bodock_module_sdk` 분석·테스트, `npm --prefix functions test`, `tools/sso_tests/test_sso_bridge.mjs`, `tools/landing_tests/test_landing_pages.mjs`, `tools/installer_tests/test_round33_deep_audit.mjs`를 추가해 PR 단계에서 전 계층 회귀가 차단되도록 보강(`deploy-web.yml` 실배포/시크릿 영역 무수정). | **조치 완료** |
| **BDK-R33-11** | **High (P1 — 설계/보고서 기록)** | `hosting/` Stage-2 CSP ↔ `firebase.json` / `firebase.bodock-os.json` 헤더 동기화 설계 | Firebase Hosting이 `_headers` 파일을 해석하지 않는 플랫폼 격차를 공식 기록하고, 13개 `firebase.json` 타깃 및 4개 `firebase.bodock-os.json` 사이트별 헤더 델타, 이관 대상 블록, 단일 진실 원천(SSOT) 생성기 및 자동 정합성 테스트 설계안을 Section 2에 상세 기록(**`firebase.json`·`.firebaserc`·`firebase.bodock-os.json` 무수정**). | **설계 기록 완료** |

---

## 2. `hosting/` Stage-2 CSP ↔ `firebase.json` / `firebase.bodock-os.json` 헤더 동기화 설계안 (`BDK-R33-11`)

> **중요 제약 준수**: 본 섹션은 **설계 및 감사 기록 전용**이며, 본 라운드에서 `firebase.json`, `.firebaserc`, `firebase.bodock-os.json` 파일 수정 및 라이브 `jiwhosboardest` 배포·시크릿 변경은 일절 수행하지 않았다.

### 2.1 플랫폼 격차 근거 (Firebase Hosting은 `_headers`를 해석하지 않음)

- 저장소 내 정적 웹 사이트용 `wrangler.toml` / `netlify.toml`은 존재하지 않으며(`.github/workflows/deploy-web.yml:162-220`), 실제 웹 앱/포털은 모두 `firebase-tools`로 **Firebase Hosting**(`bodock` 프로젝트 3타깃, `jiwhosboardest` 프로젝트 8타깃)에 배포된다.
- **핵심 격차**: `_headers` 파일은 **Cloudflare Pages 및 Netlify 전용 규격**이며, **Firebase Hosting은 `_headers` 파일을 전혀 해석하지 않는다.** Firebase Hosting은 오직 `firebase.json`(및 `firebase.bodock-os.json`)의 `hosting[].headers` 배열에 선언된 HTTP 응답 헤더만 적용한다. 심지어 `ignore` 배열에 `"_headers"`가 빠져 있으면 `_headers`가 일반 정적 텍스트 파일로 공개 서빙될 수 있다.
- 따라서 R29~R33에 걸쳐 `hosting/*/_headers`에 구축한 Stage-2 CSP(인라인 `<script>`/`<style>` SHA-256 해시 포함), `Strict-Transport-Security`, `Permissions-Policy`가 라이브 Firebase Hosting 응답 헤더에는 반영되지 않는 상태다.

### 2.2 사이트별 헤더 정합성 매트릭스 (`firebase.json` & `firebase.bodock-os.json` vs `_headers`)

| 설정 파일 / 타깃 | `public` 경로 | 대응 `_headers` | `X-Frame-Options` | `HSTS` | `Permissions-Policy` | `Content-Security-Policy` (SHA-256 해시 포함) | 주요 불일치 / 비고 |
|---|---|---|---|---|---|---|---|
| `firebase.json` / `bodock` | `hosting/bodock` | `hosting/bodock/_headers` | `SAMEORIGIN` (일치) | **누락** | **누락** | `**` **누락**, `/web-modules/**` **부분**(frame-ancestors만 존재, `script-src` 해시 등 누락) | `/web-modules/**` 부분 CSP가 전체 CSP를 덮어쓰는 Firebase 병합 규칙 주의 |
| `firebase.json` / `bdo` | `hosting/bdo` | `hosting/bdo/_headers` | **불일치** (`SAMEORIGIN` vs `DENY`) | **누락** | **누락** | **누락** (3개 인라인 스크립트 SHA-256 해시 미반영) | `hosting/bdo/_deprecated/pdf-pen/index.before.html` 잔존 확인 |
| `firebase.json` / `clouddock` | `hosting/clouddock` | 없음 (`<meta>` CSP 전용) | `SAMEORIGIN` | **누락** | **누락** | HTTP CSP **누락** (`<meta>`는 `frame-ancestors` 미지원) | HTTP 응답 헤더로 `HSTS`, `Permissions-Policy`, `frame-ancestors 'self'` 보강 필요 |
| `firebase.json` / `bodock-teacher` | `apps/bodock_class/build/web` | `apps/bodock_class/web/_headers` | `SAMEORIGIN` | **누락** | **누락** | **양측 모두 누락** (`bodock_teacher_web/web/_headers`와 경로 불일치) | `bodock_class/web/index.html` 3개 인라인 스크립트 해시+Flutter WASM CSP 필요 |
| `firebase.json` / `bodock-by-jiwho` | `apps/bodock_class/build/web` | `apps/bodock_class/web/_headers` | `SAMEORIGIN` | **누락** | **누락** | **양측 모두 누락** | `/assets/**` `Cache-Control`이 `bodock-teacher`와 상이 |
| `firebase.json` / `boteach` | `hosting/boteach` | `hosting/boteach/_headers` | **불일치** (`SAMEORIGIN` vs `DENY`) | **누락** | **누락** | **누락** (2개 인라인 스크립트 해시 미반영) | `/*.BDM`, `/**/*.BDM` 헤더 누락 |
| `firebase.json` / `bdm` | `hosting/bdm` | `hosting/bdm/_headers` | **누락** (`_headers`: `SAMEORIGIN`) | **누락** | **누락** | **부분** (`frame-ancestors`만 존재, 2개 스크립트 해시 등 누락) | R33 갱신 해시 `'sha256-yk1LpXIRoDyc6yOWVeMjWVBI0xBGFpHk8eCDDoXkrsE='` 반영 필요 |
| `firebase.json` / `bodock-login` | `hosting/bodock-login` | `hosting/bodock-login/_headers` | **불일치** (`/`·`/index.html` `DENY` vs `/*` `SAMEORIGIN`) | **누락** | **누락** | **부분** (`**`·`/sso`에 `frame-ancestors`만 존재; 스크립트 2종·스타일 2종·`/sso` 1종 해시 누락) | R33 갱신 해시 `'sha256-QS48pa1MfZt+aGgvBWqoKJuagrshf+pbkCzmJnf5hWs='` 반영 필요. `/sso`에는 `X-Frame-Options` 미적용 필수 |
| `firebase.json` / `bodock-admin` | `hosting/bodock-admin` | `hosting/bodock-admin/_headers` | `DENY` (일치) | **누락** | **누락** | **누락** (2개 인라인 스크립트 해시 미반영) | `/*.BDM`, `/**/*.BDM` 헤더 누락 |
| `firebase.json` / `bdmsys`, `bdmmod` | `hosting/bdm` (301 리다이렉트) | — | — | **누락** | — | — | 301 응답에도 `HSTS` 및 `X-Content-Type-Options: nosniff` 추가 권장 |
| `firebase.bodock-os.json` / `bodock-fast-os`, `bodock-login-os`, `bodock-sys-mod`, `bodock-first-mod` | `hosting/bdo`, `bodock-login`, `bdm` | 각 대응 `_headers` | `bodock-sys-mod`/`first-mod` `DENY` vs `SAMEORIGIN` 불일치 | **누락** | **누락** | **4개 사이트 전체 누락** | 현재 CI 미참조 파일 — 동기화 또는 공식 폐기 결정 필요 |

### 2.3 향후 `firebase.json` / `firebase.bodock-os.json` 동기화 설계

1. **글롭 변환 및 `ignore` 보강**:
   - `_headers`의 `/*`, `/web-modules/*`, `/store/*`, `/sdk/*`, `/brand/*`는 Firebase Hosting에서 하위 경로까지 매칭되도록 각각 `**`, `/web-modules/**`, `/store/**`, `/sdk/**`, `/brand/**`로 변환한다.
   - 모든 `hosting[]` 엔트리의 `ignore` 배열에 `"_headers"`(및 `bdm`의 `"_redirects"`)를 추가해 정적 노출을 차단한다.
2. **Firebase Hosting 헤더 병합·덮어쓰기 주의사항**:
   - Firebase Hosting은 일치하는 모든 `headers` 규칙을 순서대로 평가하며 **동일 헤더 키는 뒤 규칙이 앞 규칙을 완전히 덮어쓰고, 다른 키는 누적 병합**한다.
   - 따라서 `bodock`의 `/web-modules/**`와 `bodock-login`의 `/sso`, `/sso.html`에는 `frame-ancestors`만 단독으로 적지 말고 **전체 `Content-Security-Policy` 문자열**(해당 경로의 SHA-256 해시 포함)을 기재해야 상위 `**` CSP가 소실되지 않는다.
   - `bodock-login`에서는 `X-Frame-Options: DENY`를 `**`가 아닌 `/`와 `/index.html`에만 지정해 교차 출처 `/sso` iframe 임베딩과 충돌하지 않도록 유지한다.
3. **단일 진실 원천(SSOT) 동기화 스크립트 제안 (`tools/sync_firebase_headers.mjs`)**:
   - 각 사이트의 `_headers` 파일을 단일 진실 원천으로 두고, `node tools/sync_firebase_headers.mjs --write`로 `firebase.json` 및 `firebase.bodock-os.json`의 `hosting[].headers`와 `ignore`만 결정적으로 갱신(기존 `rewrites`, `redirects`, `cleanUrls`, `functions` 보존).
   - CI에서는 `node tools/sync_firebase_headers.mjs --check`를 실행해 드리프트 발생 시 즉시 실패 처리.
4. **자동 정합성 회귀 테스트 설계 (`tools/installer_tests/test_firebase_header_parity.mjs`, 향후 동기화 라운드에서 추가)**:
   - **(검증 1 — 인라인 해시 신선도)**: `hosting/codock/` 및 `_deprecated/`를 제외한 모든 매핑 HTML의 인라인 `<script>`(및 `'unsafe-inline'`이 없는 `<style>`) SHA-256 해시를 재산출하여 `_headers`와 `firebase*.json` 양쪽 CSP에 100% 포함되는지 검증.
   - **(검증 2 — 필수 보안 헤더 존재)**: 모든 비-리다이렉트 Firebase 타깃에 `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `Strict-Transport-Security: max-age=31536000; includeSubDomains`, `Permissions-Policy`, 완전한 `Content-Security-Policy`(`default-src`, `script-src-attr 'none'`, `object-src 'none'`, `base-uri 'self'`, `form-action 'self'`)가 존재하는지 검증.
   - **(검증 3 — `_headers` ↔ `firebase*.json` 1:1 동치)**: 정규화된 `(glob, key, value)` 튜플이 `_headers`와 `firebase*.json` 간 100% 일치하는지 비교.
   - **(검증 4 — `/sso` `X-Frame-Options` 비누출 및 `_headers` 무시)**: `bodock-login`의 `**`/`/sso`/`/sso.html`에 `X-Frame-Options`가 없고, 모든 사이트 `ignore`에 `"_headers"`가 포함되었는지 검증.

---

## 3. 잔여 관찰 사항 (후속 라운드 권장)

- **Windows/macOS 네이티브 인스톨러(`tools/installer/BoDockInstaller.cs`, `tools/installer_macos/BoDockMacInstaller.swift`, `tools/windows_installer/{VcRedist,WebView2}Bootstrapper.cs`)**: 리다이렉트 홉 재검증(`AllowAutoRedirect = false` / `willPerformHTTPRedirection`), Authenticode(`WinVerifyTrust`)/SHA-256 서명 검증, `ScheduleSelfDestruct` 셸 메타문자 방어, `hosting/install/apps.json` SHA-256 고정은 Windows/macOS 빌드 검증 환경에서 통합 패치 권장.
- **정적 호스팅 SDK 번들 ZIP**: `hosting/bodock/sdk/bodock-sdk-v0.7.0.0.zip`, `bodock-sdk-v1.0.0.zip`은 R32 이전 스냅샷 상태이므로 다음 릴리스에서 최신 `sdk/bodock-sdk/` 기준으로 재생성 권장.
- **Firebase Emulator 기반 규칙 단위 테스트**: 현재 `firestore.rules`·`database.rules.json` 검증은 정적 구문/계약 테스트 중심이므로 향후 `@firebase/rules-unit-testing` 에뮬레이터 매트릭스 테스트 도입 권장.

---

## 4. 검증 결과

| 검증 항목 | 명령 | 결과 |
|---|---|---|
| Firebase Functions 전체 스위트 (11개 테스트 파일, R33 신규 포함) | `cd functions && npm test` | **PASS (27/27)** |
| 호스팅 CSP·규칙·CLI·SSO·랜딩·인스톨러 Node.js 테스트 (R33 신규 포함) | `node --test tools/installer_tests/test_round33_deep_audit.mjs tools/installer_tests/test_round32_deep_audit.mjs tools/installer_tests/test_round31_stage2_csp_and_regressions.mjs tools/installer_tests/test_round30_csp_and_regressions.mjs tools/installer_tests/test_round29_sdk_and_hosting.mjs tools/installer_tests/test_web_installer.mjs tools/sso_tests/test_sso_bridge.mjs tools/landing_tests/test_landing_pages.mjs` | **PASS (35/35)** |
| 로컬 브리지·정적 계약 Python 테스트 | `python3 -m unittest -v tools/installer_tests/test_local_bridge_and_static.py` | **PASS (13/13)** |
| Dart 정적 분석 (6개 패키지/앱 전체) | `dart analyze packages/bodock_module_sdk packages/bodock_kernel apps/bodock_class apps/bodock_teacher_web apps/bodock_standalone apps/boteach` | **PASS (0 errors, 0 warnings)** |
| Flutter/Dart 회귀 테스트 (R33 신규 포함) | `flutter test --timeout 90s` (`bodock_module_sdk` 2, `bodock_kernel` 1,007, `bodock_class` 167, `bodock_teacher_web` 35, `bodock_standalone` 28, `boteach` 5) | **PASS (1,244/1,244)** |
| SDK 미러 정합성 & 셸/JSON 문법 | `diff -u` (`bodock-cli.mjs`, `templates/web-module/index.html`), `bash -n hosting/install/install.sh`, `bash -n tools/web_modules/build_web_module.sh`, `python3 -m json.tool database.rules.json` | **PASS (0 diff)** |
| 금지 경로 무수정 검증 | `git diff --name-only 421c53c1db17a21691026e3ff638c6a9b833bb2d` | **PASS** (`apps/bodock_tools/`, `hosting/codock/`, `firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers` **0건 변경**) |
