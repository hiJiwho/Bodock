# Bodock 16차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `a04b63dfc5418ce4c2b513d94c1e1323eeb95846` (PR #318 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round16-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지

---

## 1. 이번 라운드 해소 항목

### BDK-R15-01 (P2/P3 → **Resolved**) — 호스팅 `fetch()` 타임아웃(`AbortController`), `res.ok` 검증 및 silent catch 제거

`hosting/bodock-admin/index.html`의 `fetchWithTimeout` 패턴을 기준으로 주요 호스팅 파일의 네트워크 요청을 점검·보강했습니다.

| 파일 | 변경 내용 |
|---|---|
| `hosting/bodock-login/index.html` | `fetchWithTimeout(url, opts, timeoutMs)` 헬퍼 추가. NEIS 학교 검색(L410)·회원가입 프로필 `PUT`(L656)·로그인 프로필 `GET`(L669)에 타임아웃과 `res.ok` 검증 적용, `.catch(() => {})` 및 빈 `catch {}`를 `console.warn` 로깅으로 전환. |
| `hosting/clouddock/connect/index.html` | `fetchWithTimeout` 헬퍼 추가. `hydrateRtdbSession` 및 `writeRtdbSession`에 타임아웃 적용(기존 `res.ok` 검증 유지). |
| `hosting/bodock/web-modules/msgdock/index.html` | 쪽지 전송 `PUT` 요청에 `AbortController` 10s 타임아웃 적용(기존 `resp.ok` 검증 유지). |
| `hosting/bodock/web-modules/meal/index.html` | 급식 호출 `PATCH` 및 NEIS 식단 조회 `GET` 요청에 `AbortController` 10s 타임아웃 적용(기존 `resp.ok` 검증 유지). |

> 점검 결과: `hosting/bodock/join/index.html`, `hosting/boteach/index.html`, `hosting/install/app.js`는 이미 `AbortController` 타임아웃을 보유하고 있음을 확인했습니다.

### BDK-R15-02 / BDK-R15-03 (부분 해소) — 핵심 빈 `catch` 로깅 보강

PR diff를 검수 가능한 범위로 유지하기 위해 핵심 런타임/인증 경로의 빈 `catch`를 우선 로깅 전환했습니다.

| 파일 | 변경 내용 |
|---|---|
| `hosting/bodock-login/index.html` | `catch (_) {}` 4건(SSO 세션 저장/삭제, 쿠키 삭제, BroadcastChannel) + `getIdToken()` 빈 `catch {}` 1건 → `console.warn` 로깅 전환 (`catch (_) {}` **0건** 달성). |
| `hosting/clouddock/connect/index.html` | `buildRtdbSessionUrl`의 `getIdToken()` 빈 `catch (_) {}` 1건 → `console.warn` 로깅 전환 (`catch (_) {}` **0건** 달성). |
| `packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart` | `_handleEvcFallbackIpc` JSON 파싱, `_clearTimetableDiskCache`, `lowSpecMode` 저장 실패 `catch (_) {}` 3건 → `debugPrint` 진단 로깅 전환. |

---

## 2. 잔여 티켓 (`BDK-R16-xx`, P3)

이번 스캔에서 추가 P1/P2 신규 결함은 발견되지 않았으며, 후속 라운드 정리를 위해 잔여 P3 항목을 문서화합니다.

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R16-01** | P3 | `hosting/bdm/index.html` | L334 외 나머지 `fetch()` 호출(L210, L408, L437, L468-469, L503, L662, L677, L738)에 공통 `fetchWithTimeout` 헬퍼 적용 권장. |
| **BDK-R16-02** | P3 | `packages/bodock_kernel/lib/` | 잔여 빈 `catch (_) {}`: `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(53), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15), `teacher_parity_service.dart`(13) 등. 모듈별 배치로 단계적 정리 권장. |
| **BDK-R16-03** | P3 | `hosting/` | 잔여 JS 빈 `catch`: `hosting/bodock-login/sso.html`(9), `hosting/bodock/sdk/bodock-sdk.js`(8), `hosting/bodock-login/sso-client.js`(5), `hosting/boteach/index.html`(4), `hosting/install/app.js`(4), `hosting/bodock/web-modules/{msgdock,meal}/index.html`(각 4), `hosting/bodock/join/index.html`(3), `hosting/bodock/sdk/bodock-cli.mjs`(1) 및 `hosting/bodock-login/index.html`의 storage/window.close bare `catch {}` 7건. |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `packages/bodock_kernel`: `flutter test test/bodock_r16_deep_audit_test.dart test/bodock_r15_deep_audit_test.dart test/bodock_r14_deep_audit_test.dart test/hosting_xss_escaping_test.dart` → **12/12 passed**
