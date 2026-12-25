# Bodock 22차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `7528e70` (PR #324 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round22-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R22-01 (P1/P2 → **Resolved**) — `_BodockWebSrcdocHost` `postMessage` 소스 검증 Fail-Closed 수정

- `packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart`의 `_BodockWebSrcdocHostState`에서 `targetWindow == null`일 때 `if (targetWindow != null && event.source != targetWindow) return;` 조건이 **fail-open**되어 iframe 생성 전이나 재마운트 시 임의 창/공격자 출처의 `postMessage`를 허용할 수 있던 문제를 수정했습니다.
- `_registeredSrcdocIframes` 맵으로 등록된 iframe 참조를 추적하고, `if (targetWindow == null || event.source != targetWindow) return;`으로 **fail-closed** 전환했습니다. (재마운트 시 `_iframe`이 `null`로 남던 버그도 함께 해소)

### BDK-R22-02 (P3 → **Resolved**) — `bodock_web_platform_web.dart` 빈 `catch` 26건 → 0건 달성

- 모든 `catch (_) {}` 26건을 `debugPrint('[BodockWebPlatform] ...')` 진단 로깅으로 전환했습니다.

---

## 2. 잔여 티켓 (`BDK-R22-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R21-03 (부분 해소)** | P3 | `bodock_module_manager.dart` | 잔여 빈 `catch` 51건. |
| **BDK-R17-02 (이월)** | P3 | `packages/bodock_kernel/lib/src/ui/` 잔여 | `bodock_tbp_dhash_engine.dart`(57), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15) 등. |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `packages/bodock_kernel`: `flutter test test/bodock_r22_deep_audit_test.dart test/bodock_r21_deep_audit_test.dart test/bodock_r20_deep_audit_test.dart test/bodock_r19_deep_audit_test.dart test/bodock_r18_deep_audit_test.dart` → **32/32 passed**
