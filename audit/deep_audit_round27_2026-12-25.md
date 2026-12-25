# Bodock 27차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `3002254` (PR #329 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round27-deep-audit`
- **감사 대상**: `hosting/bodock-login/{sso-client.js,sso.html}`, `firebase.json` 보안 헤더, `database.rules.json` 잔여(`cloud_notes`)
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 절대 금지(코드/PR만)

---

## 1. 이번 라운드 해소 항목

### BDK-R27-01 (P2 → **Resolved**) — `hosting/bodock-login/sso-client.js` `postMessage` 소스 검증 강화

- `restoreSession()`의 `onMsg` 및 전역 `BODOCK_SSO_LOGOUT` 리스너가 `event.origin === SSO_ORIGIN`만 검사하고 **`event.source`를 검증하지 않던 문제**를 수정하여, 각각 `iframe.contentWindow` / `iframeEl.contentWindow` 일치 여부를 fail-closed로 확인합니다.
- `failBridge(err)` 내부 `catch (err)` 변수 섀도잉을 `catch (rmErr)`로 정리하고, `restoreSession()`의 `postMessage` 실패에 `console.debug` 로깅을 추가했습니다.

### BDK-R27-02 (P2 → **Resolved**) — `hosting/bodock-login/sso.html` 만료 세션 토큰 즉시 파기

- `readSession()`에서 `expiresAt`가 지난 세션 감지 시 `null` 반환만 하던 문제를 수정하여, `localStorage`에서 만료된 `STORAGE_KEY` 항목을 즉시 삭제하도록 개선했습니다 (`LOGOUT_KEY`는 건드리지 않아 타 탭 강제 로그아웃 부작용 없음).
- `readSession()` `catch` 블록에도 `console.debug` 진단 로깅을 추가했습니다.

### BDK-R27-03 (P2 → **Resolved**) — `firebase.json` `bodock-admin` `Cache-Control: no-store` 추가

- 관리자 포털(`bodock-admin`)의 `**` 헤더에 `Cache-Control: no-cache, no-store, must-revalidate`를 추가하여 브라우저/프록시에 관리자 화면이 잔류 캐시되지 않도록 강화했습니다.

### BDK-R27-04 (P2 → **Resolved**) — `database.rules.json` `cloud_notes/$room_key` 교실 계정 쓰기 차단

- `cloud_notes/$room_key`의 `.read: "auth != null"`은 기존 호환성 유지를 위해 보존하고, 교사 전용 쓰기 경로임을 반영하여 `.write`에 `!auth.token.email.toLowerCase().endsWith('.bodock.local')` 가드를 추가했습니다(`assessments`, `school_notices` 패턴과 동일).

---

## 2. 점검 완료(이상 없음)

- `firebase.json` 전 타깃 `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `X-Frame-Options` / `CSP frame-ancestors` 설정 정상.
- `hosting/bodock-login/sso.html`: `event.source === window.parent` 검증 및 `ALLOWED_ORIGINS` 화이트리스트 정상.

---

## 3. 검증 결과

- `node --check`: `hosting/bodock-login/sso-client.js` 및 `sso.html` 인라인 스크립트 → **OK**
- `database.rules.json` / `firebase.json` JSON 파싱 검증 → **OK**
- `packages/bodock_kernel`: `flutter test` (Round 17/26/27 + RTDB/AI 회귀 5개 스위트) → **38/38 passed**
