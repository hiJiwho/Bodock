# Bodock 20차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `022f559` (PR #322 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round20-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R20-01 (P2 → **Resolved**) — `document_tools_service.dart` Hancom HWP COM 프로세스 누수 수정

- `BodockDocumentConverter.convertHwpToPdf()`의 Windows HWP COM 자동화 PowerShell 스크립트에서 `$hwp.Open()` / `$hwp.SaveAs()` 예외 발생 시 `$hwp.Quit()`이 호출되지 않아 백그라운드 한컴 HWP 프로세스가 잔류하던 문제를 `$hwp = $null` + `finally { if ($hwp -ne $null) { try { $hwp.Quit() } ... } }` 블록으로 수정했습니다.
- 내장 PowerShell 스크립트의 `catch` 블록에 `Write-Verbose` 진단 로깅(`\$_` 이스케이프 검증 완료)을 추가했습니다.

### BDK-R19-03 (P3 → **Resolved**) — `packages/bodock_kernel/lib/src/services/` 전역 빈 `catch` 0건 달성

잔여 7개 서비스 파일의 모든 빈 `catch` 블록(총 37건)을 `debugPrint` / `Write-Verbose` 진단 로깅으로 전환했습니다.

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `teacher_parity_service.dart` | 16건 | **0건** |
| `document_tools_service.dart` | 6건 | **0건** |
| `bodock_tbp_storage_io.dart` | 5건 | **0건** |
| `drive_write_service.dart` | 4건 | **0건** |
| `sleep_scheduler_service.dart` | 3건 | **0건** |
| `bodock_class_session_service.dart` | 2건 | **0건** |
| `bodock_tbp_storage_service.dart` | 1건 | **0건** |

---

## 2. 누적 달성 마일스톤

- `hosting/` 전역 빈 `catch`: **0건** (Round 18)
- `packages/bodock_kernel/lib/src/evc/` 전역 빈 `catch`: **0건** (Round 19)
- `packages/bodock_kernel/lib/src/services/` 전역 빈 `catch`: **0건** (Round 20)
- `packages/bodock_kernel/lib/src/syscalls/` · `models/` · `bodock_kernel_update_service.dart`: **0건** (Round 19)
- `sdk/bodock-sdk/templates/rfw-module/logic.js`: **0건** (Round 19)

---

## 3. 잔여 티켓 (`BDK-R20-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R17-02 (이월)** | P3 | `packages/bodock_kernel/lib/src/{ui,runtime}/` 잔여 빈 `catch` | `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(51), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15) 등. |

---

## 4. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 5. 검증 결과

- `hosting/`, `src/services/`, `src/evc/`, `src/syscalls/`, `src/models/` 전역 빈 `catch` 스캔 → **전체 0건**
- `packages/bodock_kernel`: `flutter test` (Round 20 11개 스위트) → **45/45 passed**
