# Bodock 13차 심층 감사 (`audit/deep_audit_round13_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `7b8e65c` (PR #315 squash 머지 직후)
- **중점 범위**:
  1. `BDK-R12-02`: `bodock_native_webview.dart` 정리/해제/블러/포커스/줌/스크립트 등록 경로 빈 `catch (_) {}` 로깅 보강
  2. `BDK-R12-03`: `bodock_root_bridge.dart` `ProcessSignal.sigkill` 타임아웃 정리, 파일 stat 스킵, `osOpenUrl` 빈 `catch (_) {}` 로깅 보강
  3. `hosting/bodock-login/sso.html`, `hosting/clouddock/index.html`, `apps/bodock_teacher_web`, `packages/bodock_kernel` 추가 점검

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R12-02** | P2/P3 | `packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart` | `window_overlay`, `reload`, `setZoomFactor`, park(`stop`/`loadBlank`/`suspend`), `pendingWindowsDispose`, `focus`, `parked setZoomFactor`, `script register`, `enqueueWindowsDispose` 등 11개 빈 `catch (_) {}` | **이번 PR 수정 + 회귀 테스트** (`debugPrint` 로깅 일괄 전환, JS 인라인 문자열 제외 Dart 빈 catch 0건) |
| **BDK-R12-03** | P2/P3 | `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` | 파일 stat 스킵, `ProcessSignal.sigkill` 타임아웃 정리, `osOpenUrl` 실행 실패 빈 `catch (_) {}` | **이번 PR 수정 + 회귀 테스트** (`debugPrint` 로깅 일괄 전환, 파일 내 Dart 빈 catch 0건) |
| **BDK-R13-01** | P3 | `packages/bodock_kernel/lib/src/standalone/bodock_standalone_runtime.dart`, `bodock_host_api.dart`, `bodock_standalone_host_api.dart` | 일부 standalone 브리지/런타임 보조 경로의 잔여 빈 `catch (_) {}` | 후속 정리 |
| **BDK-R13-02** | P3 | `hosting/bodock-login/sso.html` | `ALLOWED_ORIGINS` 명시 화이트리스트 및 `event.source === window.parent` 검증 양호 (현행 유지) | 점검 완료 |

---

## 영역별 점검 결과 요약

### 1. `packages/bodock_kernel`
- **`bodock_native_webview.dart`**: Dart 코드 내 빈 `catch (_) {}` **0건** 달성 (**BDK-R12-02**).
- **`bodock_root_bridge.dart`**: 파일 내 빈 `catch (_) {}` **0건** 달성 (**BDK-R12-03**).

### 2. `hosting/bodock-login` / `hosting/clouddock`
- **`hosting/bodock-login/sso.html`**: 명시적 `ALLOWED_ORIGINS`, `event.source === window.parent`, `expiresAt` 만료 검사 양호.
- **`hosting/clouddock/index.html` & `connect/index.html`**: 정적 안내 페이지 및 메모리 전용 OAuth(Zero-Persistence), `escapeHtml`, `writeRtdbSession` `res.ok` 검증 양호 유지.

### 3. 운영 후속 (기존 승계)
1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 (`jiwhosboardest` 8타깃 자동 배포 활성화).
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 주입.
3. `.firebaserc`에 `codock` / `codock-edit` 타깃 매핑 확정.
