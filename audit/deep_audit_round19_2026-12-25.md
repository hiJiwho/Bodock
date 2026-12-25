# Bodock 19차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `a96231b` (PR #321 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round19-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R19-01 (P2 → **Resolved**) — `bodock_kernel_update_service.dart` HTTPS 강제 및 업데이트 마커 순서 수정

1. **비-HTTPS 업데이트 URL 차단**: `downloadAndInstall()`이 `uri.hasScheme`만 검사하여 `http://`, `file://`, `ftp://` 등을 허용하던 문제를 `uri.scheme.toLowerCase() == 'https' && uri.host.trim().isNotEmpty`로 강화했습니다.
2. **설치기 실행 실패 시 업데이트 억제 버그 수정**: `_lastPublishedAtPrefKey`를 `_launchPlatformInstaller()` 호출 *이전*에 저장하던 문제를 수정하여, `_launchPlatformInstaller()`가 `true`를 반환한 경우에만 저장하도록 변경했습니다.
3. **진단 로깅 보강**: `_lastPublishedAtPrefKey` 저장, partial download `sink.close()`, `tmpFile.delete()`, Android `am start` fallback, `_launchPlatformInstaller` 실패 `catch` 5건에 `debugPrint` 로깅을 추가했습니다.

### BDK-R18-02 (P3 → **Resolved**) — `sdk/bodock-sdk/templates/rfw-module/logic.js` 빈 `catch` 0건 달성

- 템플릿 내 빈 `catch (_) {}` 4건을 `console.debug(...)`로 전환했습니다.

### BDK-R19-02 (P3 → **Resolved**) — 커널 핵심/보안/EVC/서비스 10개 파일 빈 `catch` 0건 달성

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart` | 4건 | **0건** |
| `packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart` | 2건 | **0건** |
| `packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart` | 1건 | **0건** |
| `packages/bodock_kernel/lib/src/services/bodock_backup_io_io.dart` | 1건 | **0건** |
| `packages/bodock_kernel/lib/src/services/bodock_classroom_identity_service.dart` | 2건 | **0건** |
| `packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart` | 2건 | **0건** |
| `packages/bodock_kernel/lib/src/services/bodock_connectivity_service.dart` | 1건 | **0건** |
| `packages/bodock_kernel/lib/src/syscalls/bodock_syscalls.dart` | 1건 | **0건** |
| `packages/bodock_kernel/lib/src/models/bodock_module.dart` | 1건 | **0건** |
| `packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart` | 3건 (+2) | **0건** |

---

## 2. 점검 완료(이상 없음)

- `allowBadCertificates`: 기본값 `false`, 프로덕션 호출부에서 `true` 전달 없음 확인.
- `bodock_classroom_identity_service.dart`: SSE 스트림 종료 시 trailing event flush 정상 구현 확인.
- `bodock_safe_prefs_io.dart` / `bodock_native_webview.dart` / `bodock_cloud_session_signal_io.dart`: 직렬화 큐의 `prev.catchError((_) {})` 패턴은 후속 작업이 영구 중단되지 않도록 의도된 체이닝 가드임을 확인(개별 오류는 호출자 `Completer`로 전달).

---

## 3. 잔여 티켓 (`BDK-R19-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R19-03** | P3 | `packages/bodock_kernel/lib/src/services/` 잔여 빈 `catch` | `teacher_parity_service.dart`(16), `document_tools_service.dart`(6), `bodock_tbp_storage_io.dart`(5), `drive_write_service.dart`(4), `sleep_scheduler_service.dart`(3), `bodock_class_session_service.dart`(2), `bodock_tbp_storage_service.dart`(1). |
| **BDK-R17-02 (이월)** | P3 | `packages/bodock_kernel/lib/src/{ui,runtime}/` 잔여 빈 `catch` | `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(51), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15) 등. |

---

## 4. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 5. 검증 결과

- `node --check`: `sdk/bodock-sdk/templates/rfw-module/logic.js` → **OK**
- `packages/bodock_kernel`: `flutter test` (Round 19 11개 스위트) → **60/60 passed**
