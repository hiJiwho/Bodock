# Bodock 15차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `c405f901c2cd9ee232f22ed998fe1666bf8610ed` (PR #317 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round15-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지

---

## 1. 이번 라운드 해소 항목

### BDK-R14-01 (P3 → **Resolved**) — `apps/bodock_standalone/lib/` 빈 `catch (_) {}` 4건 제거

`apps/bodock_standalone/lib/` 내 모든 Dart 파일을 전수 점검하여 남아 있던 빈 `catch (_) {}` 4건을 `debugPrint` 진단 로깅으로 전환하고, 재발 방지 회귀 테스트를 추가했습니다.

| 파일 | 위치 | 변경 내용 |
|---|---|---|
| `apps/bodock_standalone/lib/main.dart` | `_buildCrossOriginConfirmScreen` (L829) | `BodockStandaloneBdmSource.resolveBdmUri` 파싱 실패 시 `[BodockStandalone] Failed to parse remote BDM URI: $e` 로깅 |
| `apps/bodock_standalone/lib/src/standalone_recent_store.dart` | `clear()` (L263) | `SharedPreferences.remove` 실패 시 `[BodockStandalone] Failed to clear recent BDMs: $e` 로깅 (`package:flutter/foundation.dart` `debugPrint` import 추가) |
| `apps/bodock_standalone/lib/src/standalone_recent_store.dart` | `_save()` (L273) | `SharedPreferences.setString` 실패 시 `[BodockStandalone] Failed to save recent BDMs: $e` 로깅 |
| `apps/bodock_standalone/lib/src/standalone_web_drop_web.dart` | `bodockStandaloneAttachWebDrop` `onDragOver` (L40) | `event.dataTransfer.dropEffect = 'copy'` 실패 시 `[BodockStandalone] Failed to set drag dropEffect: $e` 로깅 (`debugPrint` show 추가) |

**검증**:
- `rg -c "catch\s*\([^)]*\)\s*\{\s*\}" apps/bodock_standalone/lib` → **0건**
- 회귀 테스트: `packages/bodock_kernel/test/bodock_r15_deep_audit_test.dart`

---

## 2. 잔여 엣지 케이스 스캔 결과 (`BDK-R15-xx`, P3)

이번 스캔에서 P1/P2 신규 결함은 발견되지 않았으며, 후속 라운드에서 단계적으로 보강할 P3 티켓 3건을 기록합니다.

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R15-01** | P3 | `hosting/bodock-login/index.html` (L637, L644), `hosting/bdm/index.html`, `hosting/bodock/join/index.html`, `hosting/bodock/web-modules/{msgdock,meal}/index.html`, `hosting/boteach/index.html`, `hosting/clouddock/connect/index.html` | 일부 `fetch()` 호출에 `AbortController` 타임아웃/`res.ok` 검증이 없고, 특히 `bodock-login/index.html:644`는 `fetch(...).then(r => r.json())` 결과 오류를 빈 `catch {}`로 삼킴. `bodock-admin/index.html`과 동일한 타임아웃 헬퍼 적용 검토 필요. |
| **BDK-R15-02** | P3 | `packages/bodock_kernel/lib/` | `standalone/` 외 영역에 빈 `catch (_) {}`가 남아 있음 — 상위 분포: `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(56), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15), `teacher_parity_service.dart`(13). 핵심 런타임(`bodock_module_manager.dart` 등)부터 우선 로깅 보강 권장. |
| **BDK-R15-03** | P3 | `hosting/` | JS 빈 `catch` 잔여 파일: `hosting/bodock-login/sso.html`(9), `hosting/bodock/sdk/bodock-sdk.js`(8), `hosting/bodock-login/sso-client.js`(5), `hosting/bodock-login/index.html`(4), `hosting/boteach/index.html`(4), `hosting/install/app.js`(4), `hosting/bodock/web-modules/{msgdock,meal}/index.html`(각 4), `hosting/bodock/join/index.html`(3), `hosting/clouddock/connect/index.html`(1), `hosting/bodock/sdk/bodock-cli.mjs`(1). |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `packages/bodock_kernel`: `flutter test test/bodock_r15_deep_audit_test.dart` → **2/2 passed**
- `apps/bodock_standalone`: `flutter test test/standalone_app_test.dart` → **10/10 passed**
