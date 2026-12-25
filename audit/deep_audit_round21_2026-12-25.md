# Bodock 21차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `bd8de93` (PR #323 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round21-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R21-01 (P1/P2 → **Resolved**) — `bodock_web_widget_bridge_helpers.dart` `sdk.storage.clear()` 교차 모듈 데이터 삭제 버그 수정

- 기존 `sdk.storage.clear()`가 `safeStorage.clear()`를 호출해 동일 Origin의 **모든** `localStorage` 키(타 모듈 `bodock_kv_<other>_*` 데이터 및 호스트 설정·세션)를 삭제하던 문제를 수정했습니다.
- `safeStorage.length`/`key(i)` 지원 시(및 `memStore` 폴백 시 `Object.keys(memStore)`) **현재 모듈의 `prefix`(`bodock_kv_<moduleId>_`)로 시작하는 키만** 수집·삭제하도록 격리했습니다.

### BDK-R21-02 (P3 → **Resolved**) — `runtime/` 핵심 5개 파일 빈 `catch` 0건 달성 (총 18건)

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `bodock_native_window_launcher_io.dart` | 7건 | **0건** |
| `bodock_web_widget_bridge_helpers.dart` | 5건 | **0건** |
| `bodock_cloud_session_signal_io.dart` | 3건 | **0건** |
| `bodock_module_view.dart` | 2건 | **0건** |
| `bodock_web_platform_stub.dart` | 1건 | **0건** |

---

## 2. 잔여 티켓 (`BDK-R21-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R21-03** | P3 | `packages/bodock_kernel/lib/src/runtime/` 잔여 | `bodock_module_manager.dart`(51), `bodock_web_platform_web.dart`(26). |
| **BDK-R17-02 (이월)** | P3 | `packages/bodock_kernel/lib/src/ui/` 잔여 | `bodock_tbp_dhash_engine.dart`(57), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15) 등. |

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- `packages/bodock_kernel`: `flutter test` (Round 21 7개 스위트) → **41/41 passed**
