# Bodock 17차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `8627f4bd1b2a84e0dac5b911c8a695abea019217` (PR #319 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round17-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지

---

## 1. 이번 라운드 해소 항목

### BDK-R16-01 (P3 → **Resolved**) — `hosting/bdm/index.html` 공통 `fetchWithTimeout` 전면 적용

공통 `fetchWithTimeout(url, opts = {}, timeoutMs = 10000)`(`AbortController`) 헬퍼를 추가하고, 기존 L334(시간표) 외 모든 나머지 `fetch()` 호출(L210 QR 세션, L408 NEIS 급식, L437 급식 호출, L468~469 쪽지/호출 조회, L503 쪽지 전송, L662 `saveList`, L677 `loadItems`, L738 `btnAdd` 사전 조회)을 `fetchWithTimeout`으로 전환했습니다. 모든 호출부의 `res.ok` 검증이 유지됩니다. 또한 `beep()`의 빈 `catch {}`를 `console.debug`로 보강했습니다.

### BDK-R16-03 (핵심 해소) — 호스팅 인증·SDK·`boteach` 빈 `catch` 0건 달성

외부 동작 호환성(특히 `bodock-sdk.js` fallback 반환)을 보존한 채, 아래 파일들의 모든 빈 `catch` / `catch (_) {}` 블록을 `console.debug`/`console.warn` 로깅으로 전환했습니다.

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `hosting/bodock-login/sso.html` | 9건 | **0건** |
| `hosting/bodock/sdk/bodock-sdk.js` | 8건 | **0건** |
| `hosting/bodock-login/index.html` (bare `catch {}`) | 7건 | **0건** |
| `hosting/bodock-login/sso-client.js` | 5건 | **0건** |
| `hosting/boteach/index.html` | 4건 | **0건** |
| `hosting/bodock/sdk/bodock-cli.mjs` | 1건 | **0건** |
| `hosting/clouddock/connect/index.html` (16차 완료) | — | **0건** |

### BDK-R16-02 (부분 해소) — `bodock_module_manager.dart` 큐레이션 저장 로깅

- `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart`: 즐겨찾기(`_favoriteModulesPrefKey`) 및 최근 사용 모듈(`_recentModulesPrefKey`) `SharedPreferences` 저장 실패 `catch (_) {}` 2건을 `debugPrint` 진단 로깅으로 전환했습니다.

---

## 2. 잔여 티켓 (`BDK-R17-xx`, P3)

이번 스캔에서 추가 P1/P2 결함은 발견되지 않았으며, 잔여 P3 항목을 기록합니다.

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R17-01** | P3 | `hosting/` 잔여 빈 `catch` | `hosting/install/install.ps1`(8), `hosting/install/app.js`(4), `hosting/bodock/web-modules/{msgdock,meal}/index.html`(각 4), `hosting/bdm/index.html`(3), `hosting/bodock/join/index.html`(3), `hosting/bdo/index.html`(2), `hosting/bdo/pdf-pen/index.html`(1). |
| **BDK-R17-02** | P3 | `packages/bodock_kernel/lib/` 잔여 빈 `catch` | `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(51), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15), `teacher_parity_service.dart`(13) 등. |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `node --check`: `sso-client.js`, `bodock-sdk.js`, `bodock-cli.mjs` → **OK**
- `packages/bodock_kernel`: `flutter test test/bodock_r17_deep_audit_test.dart test/bodock_r16_deep_audit_test.dart test/bodock_r15_deep_audit_test.dart test/bodock_r14_deep_audit_test.dart test/hosting_xss_escaping_test.dart` → **21/21 passed**
