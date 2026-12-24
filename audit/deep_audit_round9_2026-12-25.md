# Bodock 9차 심층 감사 (`audit/deep_audit_round9_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `5093473` (PR #311 squash 머지 직후)
- **중점 범위**:
  1. **BDK-R7-03 (P1 긴급 hotfix)**: `tools/pack_standalone_app.ps1` PowerShell 5.1 상대경로 우회 및 원본 `.BDM` 삭제 버그
  2. **BDK-R8-03 잔여 항목 확인**: `audit/deep_audit_round8_2026-12-25.md` 대조 (`clipboard.write`는 PR #310 / `2c3ad88`로 `main` 반영 완료)
  3. **전수 점검**: `functions/`, `hosting/` (`bodock-login`, `boteach`, `bdm`, `bdo`, `bodock-admin`, `clouddock/connect`), `apps/bodock_standalone`, `packages/bodock_kernel`, `.github/workflows/deploy-web.yml` ↔ `.firebaserc` / `firebase.json` 정합성

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R7-03** | **P1** | `tools/pack_standalone_app.ps1` | Windows PowerShell 5.1에서 `[System.IO.Path]::GetFullPath()`가 `$PWD`가 아닌 프로세스 CWD(`[Environment]::CurrentDirectory`) 기준으로 해석되어, `.\od1` 같은 상대경로 전달 시 `Test-PathInsideDirectory` 가드가 우회되고 `-Force`가 `-OutputDir` 내부 원본 `.BDM`까지 삭제함 | **이번 PR 수정** (`Resolve-NormalizedPath` 헬퍼로 `$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath` 기반 정규화, 모든 입출력 경로 선행 정규화, `OutputDir`이 `StandaloneDir` 내부인 경우도 추가 차단) |
| **BDK-R8-03** | P2 | `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` | `bodockCallSync('clipboard.write', ...)` 누락 | **기해결 확인** (PR #310 / `2c3ad88`로 `main` 머지 완료, PR #311 충돌 해결 시 양쪽 모두 보존) |
| **BDK-R9-01** | **P2** | `functions/src/http_adapter.js` | `x-forwarded-proto` / `x-forwarded-host` / `host` 헤더가 비정상이거나 공백·제어문자·잘못된 스킴을 포함하면 `new Request(url)`가 `TypeError`로 500 실패 | **이번 PR 수정** (`proto`를 `http`/`https`로 화이트리스트 제한, `host`를 정규식 검증 후 안전한 기본값 폴백) |
| **BDK-R9-02** | 참고 | `functions/src/bdm_cloud.js`, `cloud_auth.js`, `comcigan.js` | 타임아웃(`AbortController`), Origin 검증, base64 크기 선검증, filename/MIME 인젝션 방지, rate-limit, safe JSON 파싱, fallback HTTP 200 등 양호 | 현행 유지 (테스트 통과 확인) |
| **BDK-R9-03** | **P1/P2** | `hosting/bdm/index.html` | ① `btnAdd`가 RTDB `GET` 실패(`!ok`/네트워크 오류) 시 `curData = null`로 간주하고 `PUT`으로 기존 `class_tasks`/`cloud_notes` 전체를 덮어써 데이터 손실 발생(P1) ② `btnApproveQr`, `btnSendMealCall`, `btnSendMsg`가 HTTP 401/403/500 및 네트워크 오류를 무시하고 성공 메시지 표시(P2) ③ `clock` `setInterval`이 DOM 분리 후에도 미해제, `timetable` `localStorage.setItem` 미예외처리, `meal` `r.ok` 및 `DDISH_NM` 타입 미검증 | **이번 PR 수정** (fail-closed `GET` 확인 후 `PUT`, 모든 쓰기 `Content-Type: application/json` + `res.ok` + `try/catch` 에러 안내, `clock` interval 자동 정리, `localStorage` `try/catch`, `meal` `r.ok` 및 타입 가드) |
| **BDK-R9-04** | **P2** | `.github/workflows/deploy-web.yml` ↔ `.firebaserc` / `firebase.json` | `deploy-web.yml`이 `bodock` 프로젝트 3타깃(`bdmsys`, `bdmmod`, `bodock-by-jiwho`)만 배포하고 `jiwhosboardest` 프로젝트 8타깃(`bodock`, `bdo`, `clouddock`, `bodock-teacher`, `boteach`, `bdm`, `bodock-login`, `bodock-admin`) 배포 단계가 누락됨. `hosting/boteach/**`, `hosting/bodock-admin/**`가 `paths` 트리거 및 아티팩트 업로드에서도 누락 | **이번 PR 수정** (`paths` 트리거·아티팩트 업로드에 누락 호스팅 추가, `secrets.FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 기반 `jiwhosboardest` 배포 스텝 추가 — 시크릿 미등록 시 push CI를 깨뜨리지 않고 경고·Summary 표시) |
| **BDK-R9-05** | P3 | `.firebaserc` ↔ `firebase.json` | `firebase.json`의 `codock`, `codock-edit` 타깃이 `.firebaserc` 프로젝트 매핑에 없음 | 운영 후속 (호스팅 프로젝트 확정 후 매핑 필요) |
| **BDK-R9-06** | P3 | `hosting/clouddock/.well-known/assetlinks.json` | SHA-256 플레이스홀더 유지 (BDK-R8-04 승계) | 운영 후속 (실제 서명 지문 주입 필요) |

---

## 영역별 점검 결과 요약

### 1. `functions/`
- **`bdm_cloud.js`**: Bearer 추출, Origin 화이트리스트(`DEFAULT_ALLOWED_ORIGINS`), Base64 사전 크기 검증, `sanitizeFileName`/`sanitizeMimeType`, RFC 5987 `Content-Disposition`, `AbortController` 타임아웃, `TBP_MEDIA_CONCURRENCY`/`MAX_TBP_DESCRIPTOR_BYTES` 제한, RTDB notes `partialFailure` 처리 양호.
- **`cloud_auth.js`**: Origin 필수/화이트리스트, `redirect_uri` Origin 검증, `no-store` 캐시 헤더, `safeUpstreamErrorCode`, `AbortController` 타임아웃 양호.
- **`comcigan.js`**: `(length - 1)` 익명 교사 매칭, LRU TTL 캐시, rate limit 버킷 상한, `sanitizeFallbackWarning`, HTTP 200 폴백 응답 양호.
- **`http_adapter.js`**: 프록시 헤더(`x-forwarded-proto`, `x-forwarded-host`) 비정상 값에 대한 방어 강화(**BDK-R9-01** 수정).

### 2. `hosting/`
- **`bodock-login/index.html` & `sso-client.js`**: `isAllowedRedirectOrigin` 화이트리스트, URL hash fragment 토큰 전달(로그/Referer 노출 방지), `postMessage` strict targetOrigin, `sso-client.js` origin 검증 및 iframe 타임아웃 정리 양호.
- **`bodock-admin/index.html`**: `bodock_admins/{uid} === true` 게이트, `rtdbFetch` 401 토큰 갱신 및 origin 검증, `textContent` 기반 XSS 방지, `isValidSchoolId`/`isSafeRtdbKey` 검증 양호.
- **`clouddock/connect/index.html`**: 메모리 전용 OAuth 상태(Zero-Persistence), `escapeHtml`, `buildRtdbSessionUrl` ID 토큰 첨부, `writeRtdbSession` `res.ok` 검증, 팝업 차단 시 redirect 폴백 및 `auth/network-request-failed` 안내 양호.
- **`bdm/index.html`**: 네트워크/인증 실패 시 데이터 손실 및 가짜 성공 안내 버그 전수 수정(**BDK-R9-03**).
- **`bdo/index.html`**, **`boteach/index.html`**: 세션 파싱 `try/catch`, `VALID_ROLES`/정규식 입력 검증, `textContent` 렌더링 양호. `boteach`의 `deploy-web.yml` 경로/아티팩트/배포 누락 수정(**BDK-R9-04**).

### 3. `apps/bodock_standalone/` & `tools/pack_standalone_app.ps1`
- **`tools/pack_standalone_app.ps1`**: PowerShell 5.1 `$PWD` 기반 경로 해석으로 **BDK-R7-03** 근본 수정 및 `OutputDir` inside `StandaloneDir` 가드 추가.
- **`apps/bodock_standalone/lib/`**: CLI 인자 NUL 바이트 제거, cross-origin `.BDM` 확인, 드롭 파일 64MiB 상한 및 확장자 선검증, recent store URL 재검증 양호.

### 4. `packages/bodock_kernel/`
- **PR #311 (`5093473`)**: `module.open` 동기/비동기 별칭 및 `ipc.call` `kv.*` 위임 반영.
- **PR #310 (`2c3ad88`)**: `controllerId`/`webviewMessage` 모듈별 네임스페이스 분리 및 `clipboard.write` 동기 별칭 반영(**BDK-R8-03** 해결).

### 5. 운영 후속 체크리스트
1. GitHub Repository Secrets에 `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 시 `jiwhosboardest` 8개 호스팅 사이트 자동 배포 활성화.
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 주입.
3. `.firebaserc`에 `codock` / `codock-edit` 타깃 프로젝트 매핑 확정.
