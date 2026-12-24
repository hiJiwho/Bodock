# Bodock 12차 심층 감사 (`audit/deep_audit_round12_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `ba3a404` (PR #314 squash 머지 직후)
- **중점 범위**:
  1. `BDK-R11-01`: 잔여 빈 `catch (_) {}` 블록 로깅 보강 (`bodock_local_html_host_io.dart`, `workspace_persistence_service.dart`, `bodock_root_bridge.dart`, `standalone_settings_store.dart`)
  2. `BDK-R11-02`: `hosting/bdo/index.html` `bodock_bdo_session_v2` 명시적 TTL/만료 추가 + 회귀 테스트
  3. `apps/bodock_class` / `apps/bodock_standalone` 추가 엣지 케이스 점검

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R11-01** | **P2** | `bodock_local_html_host_io.dart`, `workspace_persistence_service.dart`, `bodock_root_bridge.dart` | 서버/임시파일 정리, 워크스페이스 저장소, 브리지 모드/클립보드/파라미터 JSON 파싱 경로의 빈 `catch (_) {}`가 오류를 삼켜 장애 진단 불가 | **이번 PR 수정 + 회귀 테스트** (`debugPrint` 로깅 일괄 보강, `workspace_persistence_service.dart` 빈 catch 0건) |
| **BDK-R11-02** | **P2** | `hosting/bdo/index.html` | `bodock_bdo_session_v2` 세션에 만료 TTL이 없어 무기한 잔류 | **이번 PR 수정 + 회귀 테스트** (12시간 `SESSION_TTL_MS`, `savedAt`/`expiresAt` 저장, 만료·비유한·레거시 무만료 세션 자동 `clearSession()`, `launchModule` 진입 시 재검증 및 재로그인 유도) |
| **BDK-R12-01** | **P2** | `apps/bodock_standalone/lib/src/standalone_settings_store.dart` | `load()`/`save()` 실패가 빈 `catch (_) {}`로 삼켜짐 | **이번 PR 수정 + 회귀 테스트** (`debugPrint` 로깅 추가) |
| **BDK-R12-02** | P3 | `packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart` | WebView 네이티브 해제/블러 등 best-effort 정리 경로에 잔여 빈 `catch (_) {}` 존재 | 후속 정리 |
| **BDK-R12-03** | P3 | `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` | `ProcessSignal.sigkill` 타임아웃 정리 및 파일 stat 스킵 등 best-effort catch 일부 잔존 | 후속 정리 |

---

## 영역별 점검 결과 요약

### 1. `packages/bodock_kernel`
- **`bodock_local_html_host_io.dart`**: loopback 서버 종료, tempDir 정리, 요청 핸들러 예외 로깅 보강(**BDK-R11-01**).
- **`bodock_root_bridge.dart`**: `_loadMode`/`setMode`, `osClipboardSet`, `_decodeParams` 로깅 보강(**BDK-R11-01**).

### 2. `apps/bodock_class` / `apps/bodock_standalone`
- **`workspace_persistence_service.dart`**: 12개 빈 `catch (_) {}` 전부 `debugPrint` 로깅으로 전환(**BDK-R11-01**).
- **`standalone_settings_store.dart`**: `load()`/`save()` 오류 로깅 보강(**BDK-R12-01**).
- **`standalone_recent_store.dart` / `standalone_web_drop_validation.dart`**: 10차/9차 점검 결과(64MiB 상한, URL 재검증, NUL 제거) 양호 유지.

### 3. `hosting/bdo`
- **`hosting/bdo/index.html`**: 12시간 TTL 도입 및 `launchModule` 만료 재검증 완료(**BDK-R11-02**).

### 4. 운영 후속 (기존 승계)
1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 (`jiwhosboardest` 8타깃 자동 배포 활성화).
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 주입.
3. `.firebaserc`에 `codock` / `codock-edit` 타깃 매핑 확정.
