# Bodock 18차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `462addb` (PR #320 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round18-deep-audit`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 금지

---

## 1. 이번 라운드 해소 항목

### BDK-R17-01 (P3 → **Resolved**) — `hosting/` 전역 빈 `catch` 0건 달성

잔여 8개 호스팅 파일의 모든 빈 `catch` / `catch (_) {}` 블록(총 29건)을 진단 로깅(`console.debug` / `Write-AgentLog -Level 'DEBUG'`)으로 전환했습니다.

| 파일 | 전환 건수 | 잔여 빈 `catch` |
|---|---|---|
| `hosting/install/install.ps1` | 8건 | **0건** |
| `hosting/install/app.js` | 4건 | **0건** |
| `hosting/bodock/web-modules/msgdock/index.html` | 4건 | **0건** |
| `hosting/bodock/web-modules/meal/index.html` | 4건 | **0건** |
| `hosting/bdm/index.html` | 3건 | **0건** |
| `hosting/bodock/join/index.html` | 3건 | **0건** |
| `hosting/bdo/index.html` | 2건 | **0건** |
| `hosting/bdo/pdf-pen/index.html` | 1건 | **0건** |

### BDK-R18-01 (P2 → **Resolved**) — `hosting/bdm/index.html` 런타임 안정성 버그 3건 수정

1. **미처리 `URIError` 크래시 수정**: `mount()`의 `decodeURIComponent(parts[...])` 호출이 잘못된 퍼센트 인코딩 경로(예: `/mod/%E0%A4%A`)에서 uncaught `URIError`로 전체 마운트를 중단시키던 문제를 `safeDecodePathSegment(raw, fallback)` 헬퍼로 방어했습니다.
2. **전역 `window` 이벤트 리스너 누수 수정**: `pendock` 모듈을 열 때마다 `window.addEventListener('mouseup'|'touchend', end)`가 누적 등록되고 해제되지 않던 문제를 `cleanupPendockListeners`로 전환하여 `renderModule()` 재진입 시 이전 리스너를 정리하도록 수정했습니다.
3. **비동기 `beep()` 미처리 예외 방어**: `setTimeout(() => { osc.stop(); ctx.close(); }, 350)` 콜백이 외부 `try/catch` 바깥에서 실행되던 문제를 내부 `try/catch` + `console.debug`로 보강했습니다.

---

## 2. 점검 완료(이상 없음)

- `hosting/install/app.js:833`: `target = '_blank'` 링크에 `rel = 'noopener noreferrer'` 적용 확인.
- `hosting/bodock/web-modules/msgdock/index.html:359`: `AbortController` 10s 타임아웃 및 `resp.ok` 검증 적용 확인.
- `functions/src/bdm_cloud.js`, `functions/src/comcigan.js`: 빈 `catch` 0건, 타임아웃 없는 외부 `fetch()` 0건 확인.

---

## 3. 잔여 티켓 (`BDK-R18-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R17-02 (이월)** | P3 | `packages/bodock_kernel/lib/` 잔여 빈 `catch` | `bodock_tbp_dhash_engine.dart`(57), `bodock_module_manager.dart`(51), `bodock_web_platform_web.dart`(26), `bodock_tbp_viewer_dialog.dart`(24), `bodock_integrated_module_view.dart`(15), `teacher_parity_service.dart`(16) 등. |
| **BDK-R18-02** | P3 | `sdk/bodock-sdk/templates/rfw-module/logic.js` | 템플릿 내 빈 `catch` 4건 진단 로깅 보강 권장. |

---

## 4. 운영/배포 이월 체크리스트 (변동 없음)

1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 확인
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 확정 반영
3. `.firebaserc`의 `codock` / `codock-edit` 호스팅 타깃 매핑 확인
4. 라이브 배포 순서 준수: **새 클라이언트 및 Firebase Hosting 선배포 → `database.rules.json` 배포** (`firebase deploy --only database --project jiwhosboardest`)

---

## 5. 검증 결과

- `node --check`: `hosting/install/app.js` 및 6개 HTML 인라인 `<script>` 블록 전체 → **OK**
- `hosting/` 전역 빈 `catch` 스캔 → **0건**
- `packages/bodock_kernel`: `flutter test test/bodock_r18_deep_audit_test.dart test/bodock_r17_deep_audit_test.dart test/bodock_r16_deep_audit_test.dart test/bodock_r15_deep_audit_test.dart test/bodock_track_ai_regressions_test.dart test/bodock_track_w_installer_test.dart test/bodock_bdm_assessment_map_sync_test.dart test/hosting_xss_escaping_test.dart test/web_modules_hash_auth_scrub_test.dart` → **47/47 passed**
