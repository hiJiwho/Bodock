# Bodock 25차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `1286a1f` (PR #327 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round25-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R17-02 (P3 → **Resolved**) — `packages/bodock_kernel/lib/` 전역 빈 `catch` **0건 달성**

최종 잔여 3개 대형 UI 파일의 모든 빈 `catch` 96건(Dart 29건 + 내장 JS 67건)을 언어별로 정확히 분리하여 진단 로깅으로 전환했습니다.

| 파일 | Dart `debugPrint` | 내장 JS `console.debug` | 잔여 빈 `catch` |
|---|---|---|---|
| `bodock_tbp_dhash_engine.dart` | 3건 | 54건 | **0건** |
| `bodock_tbp_viewer_dialog.dart` | 11건 | 13건 | **0건** |
| `bodock_integrated_module_view.dart` | 15건 | — | **0건** |

> 내장 JavaScript 문자열 리터럴(`r'''...'''` / `'''...'''`) 내부의 `catch`에는 `console.debug('[tbp-dhash|tbp-esc] skipped:', err)`를 사용하여 Dart 문자열 보간(`$`) 충돌 및 런타임 오류를 방지했습니다.

---

## 2. 마일스톤 달성 현황 (Round 18 → Round 25)

- `hosting/` 전역 빈 `catch`: **0건** (PR #321)
- `sdk/bodock-sdk/templates/rfw-module/logic.js`: **0건** (PR #322)
- `packages/bodock_kernel/lib/` **전역** (`evc/`, `syscalls/`, `models/`, `services/`, `runtime/`, `ui/`, `standalone/`): **0건** (PR #322~#328)
- 병행 해소한 주요 보안·안정성 결함:
  - `hosting/bdm/index.html` 미처리 `URIError`, `pendock` `window` 리스너 누수, `beep()` 비동기 예외 (BDK-R18-01, PR #321)
  - `bodock_kernel_update_service.dart` 비-HTTPS 업데이트 URL 차단 및 `_lastPublishedAtPrefKey` 저장 순서 버그 (BDK-R19-01, PR #322)
  - `document_tools_service.dart` 한컴 HWP COM `finally { Quit() }` 프로세스 누수 (BDK-R20-01, PR #323)
  - `bodock_web_widget_bridge_helpers.dart` `sdk.storage.clear()` 교차 모듈 데이터 삭제 버그 격리 (BDK-R21-01, PR #324)
  - `bodock_web_platform_web.dart` `_BodockWebSrcdocHost` `postMessage` 소스 검증 fail-closed 전환 (BDK-R22-01, PR #325)

---

## 3. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 4. 검증 결과

- 전역 빈 `catch` 스캔: `hosting/`(**0건**), `sdk/`(**0건**), `functions/src/`(**0건**), `packages/bodock_kernel/lib/`(**0건**), `apps/bodock_standalone/lib/`(**0건**)
- `dart analyze` (3개 UI 파일) → **오류·경고 0건** (기존 Flutter 3.47 `material.dart` deprecation `info` 2건만 존재)
- `packages/bodock_kernel`: `flutter test` (Round 18~25 8개 스위트) → **50/50 passed**
