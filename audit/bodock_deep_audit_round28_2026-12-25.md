# Bodock 28차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `3002254` (Round 26 PR #329 머지 완료 기준; 열린 PR #330 Round 27 `BDK-R27-01~04`는 중복 제외 및 머지 충돌 회피)
- **작업 브랜치**: `fix/round28-deep-audit`
- **감사 방식**: 플랫폼 최대 병렬 한도인 **10개 모듈별 전담 감사 트랙**을 동시 실행하여 Bodock 전역 보안·엣지케이스·에러 처리·회귀 테스트 공백을 심층 점검
  1. `database.rules.json` (RTDB 보안 규칙)
  2. `firestore.rules`, `firebase.json`, `firebase.bodock-os.json`, `hosting/*/_headers`
  3. `functions/src/{bdm_cloud,cloud_auth,comcigan,http_adapter}.js` & `functions/test/*`
  4. `hosting/bodock-login/*` & `tools/sso_tests/*`
  5. `hosting/{bodock-admin,bodock-shell,boteach,bdo}/**`
  6. `hosting/{clouddock,bdm,bodock}/**` (Codock 제외)
  7. `hosting/install/*` & `tools/installer_tests/*`
  8. `sdk/bodock-sdk/*`, `hosting/bodock/sdk/*`, `tools/bodock_cli/*`, `packages/bodock_module_sdk/*`
  9. `packages/bodock_kernel/lib/src/{runtime,evc}/**`
  10. `packages/bodock_kernel/lib/src/{syscalls,oobe}/**`
- **제약 준수**: Bodock 전용(Codock 리포·`hosting/codock/` 미혼합), `apps/bodock_tools` 미수정, 라이브 `jiwhosboardest` 배포 없음, `meet.google.com` 미사용, `force push` 및 `main` 직접 push 금지

---

## 1. 이번 라운드 해소 항목 (`BDK-R28-01` ~ `BDK-R28-10`)

### BDK-R28-01 (P1 → **Resolved**) — `hosting/bodock-shell/index.html` 프로토콜 상대 Open Redirect 및 토큰 유출 차단
- **원인**: `rule.pathPrefix`가 없는 라우트에서 `location.pathname`이 `//evil.example/path` 형태일 때 `new URL(pathname, rule.origin)`이 외부 오리진으로 해석되어 `location.search` 및 OAuth `#hash` 토큰을 외부 도메인으로 전달할 수 있었습니다. 또한 `ROUTES[host]` 조회 시 프로토타입 키 검사가 없었습니다.
- **조치**:
  - `Object.prototype.hasOwnProperty.call(ROUTES, host)` 적용
  - 선행 슬래시 정규화(`'/' + String(location.pathname || '/').replace(/^\/+/, '')`)
  - `url.origin !== allowedOrigin` 시 `new URL('/', allowedOrigin)`로 fail-closed 강제

### BDK-R28-02 (P1 → **Resolved**) — `hosting/bdo/pdf-pen/index.html` PDF.js CVE-2024-4367 완화, 페이지 상한 및 렌더링 취소/오류 처리
- **원인**: PDF.js `3.11.174`가 기본값 `isEvalSupported: true`로 로드되어 악성 PDF 폰트 렌더링 시 `bdo` 오리진 내 임의 JS 실행 위험(CVE-2024-4367)이 있었으며, 64MB 파일 크기 제한만 존재해 다중 페이지 PDF에서 듀얼 풀 DPI 캔버스 할당으로 OOM/탭 프리징이 발생할 수 있었습니다. 또한 `zoom()` → `renderAll()`에 `try/catch`와 이전 `renderTask.cancel()`이 없었고, `pos()`에서 0 나누기 가드가 누락되어 있었습니다.
- **조치**:
  - `pdfjsLib.getDocument({ data, isEvalSupported: false, enableXfa: false })` 강제
  - `MAX_PDF_PAGES = 150` 및 `dpr = Math.min(window.devicePixelRatio || 1, 2)` 상한 적용
  - `activeRenderTask.cancel()` + `try/catch` (`RenderingCancelledException` 무시, 오류 시 안내 표시)
  - `pos()` 0-width/height 가드, `setPointerCapture` 예외 처리, 파일 재선택을 위한 `e.target.value = ''` 초기화

### BDK-R28-03 (P1 → **Resolved**) — `functions/src/bdm_cloud.js` Drive `fileId` dot-segment 순회 차단, 내부 오류 메시지 은닉, BiDi 파일명 살균 및 UTF-8 사전 크기 검사
- **원인**:
  - `DRIVE_FILE_ID_RE = /^[A-Za-z0-9._-]{1,128}$/`가 `'.'` 및 `'..'`를 허용해 `fileId=..` 등이 업스트림 Drive API 경로 세그먼트를 상위 이동할 수 있었습니다.
  - 최상위 `catch`가 502/504 응답의 `error.details.reason`에 원시 `err.message`(소켓/내부 호스트명 등)를 그대로 노출했습니다.
  - `sanitizeFileName()`이 Unicode BiDi 제어 문자(`\u202A–\u202E`, `\u2066–\u2069`)와 길이 상한을 처리하지 않았습니다.
  - `encoding === 'utf8'` 업로드 시 `TextEncoder.encode()` 전에 `rawContent.length > MAX_UPLOAD_BYTES` 사전 검사가 없었습니다.
- **조치**:
  - `isValidDriveFileId()` 도입으로 `.`/`..` 명시적 거부(`GET /files/:id` 및 `POST /files?fileId=...`)
  - 502/504 `details.reason`을 고정 문자열(`upstream_timeout` / `upstream_request_failed`)로 살균하고 상세 오류는 서버 로그로만 기록
  - `sanitizeFileName()`에서 BiDi 문자 제거 및 255자 상한 적용
  - UTF-8 인코딩 전 `rawContent.length > MAX_UPLOAD_BYTES` 즉시 413 반환

### BDK-R28-04 (P1 → **Resolved**) — `functions/src/comcigan.js` 캐시 전역 초기화 완화·`offset` 클램핑·HTTP 메서드 제한 및 `functions/package.json` 테스트 누락 해소
- **원인**:
  - `postComciJson`에서 단건 업스트림 오류/타임아웃이 발생할 때마다 `clearComciSessionCache()`가 호출되어 세션뿐 아니라 모든 사용자의 `searchCache`·`timetableCache`까지 전면 삭제되었습니다.
  - `/api/comcigan/timetable`·`/lookup`의 `offset` 파라미터에 상하한이 없어 임의 정수로 공유 캐시(상한 200)를 무력화할 수 있었습니다.
  - `POST`/`PUT`/`DELETE` 요청도 `GET`과 동일하게 업스트림 조회를 수행했습니다.
  - `functions/package.json`의 `npm test` 스크립트에서 `comcigan_cache_rl.test.mjs`와 `http_adapter.test.mjs`가 빠져 있었습니다.
- **조치**:
  - `postComciJson` 오류 시 세션(`cachedSession`, `cachedSessionAt`, `cachedSessionInFlight`)만 무효화하여 데이터 캐시 보존
  - `offset`을 `-2..12` 범위로 클램핑
  - `GET`/`HEAD`/`OPTIONS` 외 메서드에 `405 Method Not Allowed` 반환
  - `functions/package.json` `test` 스크립트에 `comcigan_cache_rl.test.mjs`, `http_adapter.test.mjs`, `round28_deep_audit.test.mjs` 모두 연결

### BDK-R28-05 (P1 → **Resolved**) — `firebase.json`·`hosting/bodock/_headers` 공용 `*.web.app` 와일드카드 `frame-ancestors` 제거 및 `bodock-login` 비루트 경로 클릭재킹·캐시 차단
- **원인**:
  - `firebase.json`(`bodock:/web-modules/**`, `bdm:**`) 및 `hosting/bodock/_headers`의 `frame-ancestors`에 공용 멀티테넌트 도메인 `https://*.web.app`가 포함되어 있어 임의 외부 Firebase 사이트에서 프레이밍이 가능했습니다.
  - `bodock-login`은 `** → /index.html` SPA 리라이트를 사용하지만 `/`·`/index.html`에만 프레이밍·`no-store` 헤더가 걸려 있어 `/login` 등 비루트 경로가 무방비였습니다.
- **조치**:
  - `https://*.web.app`를 소유 Bodock 호스팅 오리진 명시 목록(`bodock`, `bodock-teacher`, `bodock-by-jiwho`, `bodock-login`, `bdo`, `bdm`, `bodock-admin` `.web.app`)으로 교체
  - `bodock-login` `**` 규칙에 `Content-Security-Policy: frame-ancestors 'none'` 및 `Cache-Control: no-cache, no-store, must-revalidate` 추가(`/sso`·`/sso.html`은 뒤이어 선언된 전용 CSP가 오버라이드하며, `X-Frame-Options`는 기존 회귀 테스트 `bodock_track_ai_regressions_test.dart` 호환을 위해 `**`에 추가하지 않음)
  - PR #330(`BDK-R27-03`)과의 충돌 방지를 위해 `bodock-admin` 블록은 미수정

### BDK-R28-06 (P1 → **Resolved**) — `hosting/clouddock/connect/index.html` 만료 QR→OTP 폴백 키 버그, 수동 키 만료 상태 리셋 및 RTDB 메타데이터 우선·길이 클램핑
- **원인**:
  - 만료된 QR 링크(`?key=...`)에서 "6자리 OTP로 연결" 폴백으로 전환해도 `handleOtpConnect`가 `sessionKey || await buildOtpSessionKey(code)`를 사용해 만료된 QR `sessionKey`에 쓰기를 시도했습니다.
  - `onManualKeyInput()`이 새 세션 키 입력 시 `isExpired`만 해제하고 `expiresAtMs`를 초기화하지 않아 승인 클릭 시 즉시 재만료되었습니다.
  - `hydrateRtdbSession()`이 RTDB의 권위 있는 `school`/`room`/`schoolId`보다 URL 쿼리 값을 우선했고, 길이 제한 없이 RTDB에 기록해 규칙 검증 실패 및 UI 스푸핑 여지가 있었습니다.
- **조치**:
  - `handleOtpConnect`에서 항상 `await buildOtpSessionKey(code)` 사용
  - `onManualKeyInput()`에서 키 변경 시 `expiresAtMs = null` 초기화
  - RTDB 메타데이터를 우선 적용하고 `schoolId(48)`·`schoolName(80)`·`device(64)`를 `database.rules.json` 제한에 맞춰 클램핑

### BDK-R28-07 (P1 → **Resolved**) — `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` 원격 모듈 설치 경로의 `manifest.id` 경로 순회 방어
- **원인**: 서드파티 설치 경로(`_extractAndInstallThirdPartyArchive`)와 달리 원격 다운로드 설치 경로(line 8035)에서 `manifest.id`를 검증 없이 `modDir`·`stagingDir` 경로에 직접 결합했습니다.
- **조치**: `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$` 및 `..` 거부 검증과 `_isPathWithin(root.path, ...)` 경로 포함 검증을 원격 설치 경로에도 동일하게 적용했습니다.

### BDK-R28-08 (P1 → **Resolved**) — `BodockRootBridge.zipExtract` 압축 폭탄·경로 탈출 방어 및 `BodockSyscalls.netFetch` URL 스킴 검증
- **원인**:
  - `BodockRootBridge.zipExtract`에 엔트리 수·총 압축 해제 크기 상한과 NUL 바이트/정규화 경로 포함 검사가 없었고, `normalized.contains('..')`로 인해 정상 파일명(`notes..v2.txt`)이 오탐 차단되었습니다.
  - `BodockSyscalls.netFetch`가 `Uri.parse(url)`만 수행해 `file://`, `javascript:`, `data:` 및 빈 호스트 URL을 차단하지 않았습니다.
- **조치**:
  - `zipExtract`에 `maxEntries = 2048`, `maxTotalBytes = 64 MiB`, 세그먼트 단위 `..` 검사, `\u0000` 거부, `canonicalDest` 접두사 포함 검증 추가
  - `netFetch`에서 `Uri.tryParse` 후 `http`/`https` 스킴 및 비어 있지 않은 `host` 강제

### BDK-R28-09 (P2 → **Resolved**) — `hosting/bdo/index.html` 위젯 `iframe` 샌드박스·최소 권한 토큰 전달 및 `hosting/boteach/index.html` OTP 평문 로그 마스킹
- **원인**:
  - `bdo/index.html`의 교차 오리진 위젯 `iframe`에 `sandbox` 속성이 없고, 교사 토큰(`#token=`)이 인증이 불필요한 `clock`·`meal` 위젯에도 전달되었습니다. `launchModule`의 `targetSession`이 역할 불일치 시 구 `session` 인자로 폴백했습니다.
  - `boteach/index.html`이 발급·복사된 6자리 OTP 평문을 `#logList` DOM에 영구 기록했고, `(rm.tier || '').toLowerCase()`가 비문자열 입력 시 `TypeError`를 발생시킬 수 있었습니다.
- **조치**:
  - 위젯 `iframe`에 `sandbox="allow-scripts allow-same-origin allow-forms allow-popups"`(`allow-top-navigation` 제외) 부여, `#token=`을 `msg` 위젯으로 한정, `targetSession = activeSession` 고정
  - `boteach/index.html` 로그에서 평문 OTP 제거 및 `String(rm.tier || '').toLowerCase()` 방어 적용

### BDK-R28-10 (P2 → **Resolved**) — `hosting/install/app.js` 런처 URL 버그, `tools/bodock_cli/bin/bodock.js` 경로 순회·매니페스트 검증, `hosting/bodock/join/index.html` 종단 오류 폴링 중단
- **원인**:
  - `hosting/install/app.js:744`에서 `getSupportedSelectedApps()`가 ID 문자열 배열을 반환함에도 `singleWinApp.platforms` / `singleWinApp.id`를 참조해 단일 앱 선택 시 전용 런처 URL이 항상 기본값으로 폴백했습니다.
  - `tools/bodock_cli/bin/bodock.js` `cmdDev`의 `target.startsWith(absDir)`가 형제 디렉터리 접두사 및 심볼릭 링크를 허용했고, `packModule`이 `manifest.id`·`manifest.version` 경로 문자를 검증하지 않았습니다.
  - `hosting/bodock/join/index.html`이 `401/403/404` 종단 오류 이후에도 3초 폴링을 중단하지 않았습니다.
- **조치**:
  - `getAppMeta(state.manifest, selectedWinApps[0])`로 수정
  - `bodock.js`에 `path.relative` + `fs.realpathSync` 포함 검증 및 `manifest.id`/SemVer 검증 추가
  - `join/index.html`에서 `401/403/404` 수신 시 `stopPolling()` 호출

---

## 2. 잔여 심층 감사 백로그 (`BDK-R28-11` ~ `BDK-R28-24`)

아래 항목은 클라이언트 구버전 호환성, 서버(Cloud Function/Custom Claims) 아키텍처 전환, 또는 열린 PR #330과의 조율이 필요하여 이번 패치에 직접 포함하지 않고 후속 라운드 티켓으로 정리했습니다.

| ID | 심각도 | 영역 | 핵심 내용 |
|---|---|---|---|
| **BDK-R28-11** | P1 | `database.rules.json` | `passkey/vaults/$teacher_key` 생성 선점(squatting) 차단(`$teacher_key == auth.uid` 강제), `passkey/sessions/$session_id` 승인 전이 시 호출자 소유권 검증, `passkey_pairs`·`cloud_pair_sessions` 소유권/상태 회귀 차단 |
| **BDK-R28-12** | P1 | `database.rules.json` | `assessments`·`school_notices` 학교 단위 파티셔닝 및 익명(`auth.token.email == null`) 쓰기 차단, `message_responses` 학교 스코핑, 9개 학교 경로의 `email == null \|\| !endsWith('.bodock.local')` 우회를 Custom Claims/멤버십 기반으로 전환, `class_sessions` `teacherUid` 필수화·불변성 강제 |
| **BDK-R28-13** | P1 | `firestore.rules` | `isResourceOwner()` 5-way OR 분리 및 `email_verified == true` 요구, `!isClassroomEmail()`을 교사·사용자 컬렉션 및 `audit_logs`에 적용, `classrooms`/`eat_calls`/`homeroom_notices` 학급·학교 격리, 전 컬렉션 `affectedKeys()`/`hasOnly()` 스키마 검증 |
| **BDK-R28-14** | P1 | `functions/src/cloud_auth.js` | `/token/exchange`·`/refresh` 레이트 리밋 추가, 프로덕션 `LOCAL_ORIGIN_RE` 환경 플래그 게이팅, `code_verifier` PKCE 필수 검증 및 `Origin == redirect_uri.origin` 바인딩 |
| **BDK-R28-15** | P1 | `hosting/bodock-login/index.html` | 데스크톱 로컬호스트 콜백(`127.0.0.1:<port>/oauth-callback`)의 GET 쿼리 토큰 전달을 `state`/PKCE + POST 또는 단기 인가코드 교환으로 전환, `isAllowedRedirectOrigin`의 `*.753210.xyz`/임의 localhost 포트 축소, Bodock(`drive.file`) vs Codock(`drive.appdata`) SSO 세션 키 분리 |
| **BDK-R28-16** | P1 | `hosting/clouddock/` | Passkey/OTP 세션 생성·승인 검증을 Cloud Function으로 이전(6자리 OTP 기반 예측 키 및 `ownerUid` 선점 제거), `.well-known/assetlinks.json` 플레이스홀더 SHA-256을 실제 릴리스 지문으로 교체 |
| **BDK-R28-17** | P1 | `hosting/install/{install.sh,install.ps1,apps.json}` | 클라이언트 전달 초기 `downloadUrl`에서 `objects.githubusercontent.com`/`release-assets.githubusercontent.com` 직접 허용 제거(리다이렉트 홉에서만 허용), `apps.json` SHA-256 체크섬 및 macOS `codesign` 검증 도입, `install.ps1` `Expand-ZipSafe` zip-bomb 상한·스테이징 스왑 추가 |
| **BDK-R28-18** | P1 | `packages/bodock_kernel` (`runtime`/`evc`) | `bodock_module_manager.dart` 내 3개 `ZipDecoder().decodeBytes` 경로를 `BodockBdmPackageReader` bounded 스트림으로 통합, `BDEC` 및 커널 자가 업데이터(`bodock_kernel_update_service.dart`)에 Ed25519 서명·호스트 화이트리스트 적용, `BodockDomains.isTrustedLoginOrigin`의 `*.753210.xyz` 정확 일치화 |
| **BDK-R28-19** | P1 | `packages/bodock_kernel` (`syscalls`) | `BodockSyscalls.ipcCall`에 `callerTier`/`callerModuleId` 전달 및 `BodockPermissionGuard.enforce` 적용, IPC 타임아웃 및 KV 네임스페이스 구분자 인코딩 강화 |
| **BDK-R28-20** | P1 | `packages/bodock_module_sdk` | `DefaultBodockOsApi.openUrl` 스킴 화이트리스트 및 Windows `cmd /c start` 대체, `DefaultBodockZipApi.extractBytes` Zip Slip·해제 용량 상한 추가 |
| **BDK-R28-21** | P2 | `hosting/bdo/index.html`, `hosting/bdo/pdf-pen/index.html` | `bdo/index.html` OAuth `state` 논스 검증 도입(Login CSRF 방어) 및 교사 토큰 `localStorage`→`sessionStorage`/BFF 전환, `pdf-pen` PDF.js 4.x+ 자체 호스팅 |
| **BDK-R28-22** | P2 | `firebase.bodock-os.json`, `firebase.json`, `hosting/*/_headers` | `firebase.bodock-os.json` 4개 사이트 및 `bdmsys`/`bdmmod` 타깃 보안 헤더 보강, `firebase.json` ↔ `hosting/*/_headers` 드리프트 단일 소스화, `/sso` `frame-ancestors`와 `sso.html` `ALLOWED_ORIGINS` 일치화 |
| **BDK-R28-23** | P2 | `sdk/bodock-sdk/`, `hosting/bodock/sdk/` | `hosting/bodock/sdk/`에 누락된 `bodock-sdk.mjs`·`templates/` 동기화 및 `bodock-sdk-v1.0.0.zip` 재패키징, `bodock-sdk.js` `postMessage` fail-closed(`ev.source === window.parent` + `ev.origin`), `BodockSDK.os` 허용목록/타입 정합성 해소 |
| **BDK-R28-24** | P2 | `hosting/bodock-login/sso-client.js`, `sso.html` | *(PR #330 머지 후 진행)* `triggerLogout()`의 `BODOCK_SSO_LOGOUT_ACK` 대기 및 실패 시 `false` 반환, `sso.html` `authenticated` 판정에서 `session.email` 단독 허용 제거, `?action=logout` GET CSRF 완화 및 `firebase.auth().signOut()` 연동 |

---

## 3. 검증 결과

- **JSON / JS 구문 검증**: `firebase.json`, `functions/package.json`, `hosting/install/app.js`, `tools/bodock_cli/bin/bodock.js` → **OK**
- **Cloud Functions (`cd functions && npm test`)**: **6/6 스위트(총 49개 테스트) 전부 통과**
  - `bdm_cloud.test.mjs` (17), `comcigan.test.mjs` (22), `comcigan_cache_rl.test.mjs` (3), `cloud_auth.test.mjs`, `http_adapter.test.mjs` (2), `round28_deep_audit.test.mjs` (5)
- **SSO / 웹 인스톨러 / 랜딩 회귀 테스트**:
  - `node tools/sso_tests/test_sso_bridge.mjs` → **ALL SSO BRIDGE TESTS PASSED**
  - `node --test tools/installer_tests/test_web_installer.mjs` → **11/11 pass**
  - `python3 tools/installer_tests/test_local_bridge_and_static.py` → **13/13 OK**
  - `node tools/landing_tests/test_landing_pages.mjs` → **ALL LANDING PAGE & HOSTING REGRESSION TESTS PASSED**
- **Dart 정적 분석 (`dart analyze`)**: `bodock_r28_deep_audit_test.dart`, `bodock_root_bridge.dart`, `bodock_syscalls.dart`, `bodock_module_manager.dart` → **No issues found (0 errors, 0 warnings)**
- **참고**: 본 원격 샌드박스 컨테이너의 Dart VM `Directory.current` 경로 해석 제약으로 `flutter test` 런타임 실행은 GitHub Actions PR CI에서 자동 검증됩니다.
