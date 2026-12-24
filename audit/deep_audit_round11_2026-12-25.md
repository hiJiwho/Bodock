# Bodock 11차 심층 감사 (`audit/deep_audit_round11_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `4184d3f` (PR #313 squash 머지 직후)
- **중점 범위**:
  1. 10차 잔여 티켓(`BDK-R10-05~08`) 일괄 해소
  2. `packages/bodock_kernel`, `apps/bodock_teacher_web`, `apps/boteach`, `apps/bodock_class` 추가 엣지 케이스 점검

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R10-05** | **P2** | `hosting/bdo/index.html` | `consumeOAuth()`가 레거시 query string(`location.search`)의 OAuth 토큰도 허용해 HTTP 로그/Referer 노출 위험 잔존 | **이번 PR 수정 + 회귀 테스트** (hash fragment 토큰만 수용, query string 토큰 감지 시 경고 로그 후 `history.replaceState`로 즉시 제거) |
| **BDK-R10-06** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart` | `removeModule()`이 슬롯 파일 삭제 및 `_persistIndex()` 실패를 빈 `catch (_) {}`로 무시해 진단 불가 | **이번 PR 수정 + 회귀 테스트** (`debugPrint`로 슬롯/레거시 파일 삭제 및 인덱스 영속화 오류 로깅) |
| **BDK-R10-07** | **P2** | `apps/bodock_teacher_web/lib/main.dart` | `refreshAuthToken()`이 Firebase가 반환한 회전된 `refreshToken` 및 새 `idToken`을 영속화하지 않아 재방문 시 구 토큰 재사용·인증 만료 위험 | **이번 PR 수정 + 회귀 테스트** (`persistProfile()` 헬퍼 추출, `activeIdToken`/`activeRefreshToken` 갱신 및 `SharedPreferences` 저장, 예외 시 `debugPrint` 후 안전 반환) |
| **BDK-R10-08** | **P2/P3** | `apps/bodock_teacher_web`, `apps/boteach` | 주요 인증·저장소 경로의 빈 `catch (_) {}`가 오류를 삼킴 | **이번 PR 수정 + 회귀 테스트** (`teacher_web/lib/main.dart`, `assessment_notice_screen.dart`, `boteach/lib/main.dart` 총 9개 블록에 `debugPrint` 로깅 추가) |
| **BDK-R11-01** | P3 | `bodock_local_html_host_io.dart`, `bodock_native_webview.dart`, `bodock_root_bridge.dart`, `workspace_persistence_service.dart` | 잔여 best-effort 빈 `catch (_) {}` 블록(정리/폴백 경로) | 후속 정리 |
| **BDK-R11-02** | P3 | `hosting/bdo/index.html` | `bodock_bdo_session_v2` 세션 저장소에 명시적 만료 TTL 없음 | 후속 정리 |
| **BDK-R11-03** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` | Sp10 실기에서 Codock 생성 `.flutter.BDM`(`tier: second`)을 `bodock_standalone.exe`로 실행 시 `clipboard.write`가 `BodockPermissionException(tier=second, capability=os.clipboard)`로 거부됨 (`second`/`third`가 동일한 `externalAllowedCapabilities` 공유) | **이번 PR 수정 + 회귀 테스트** (`secondExtraAllowedCapabilities`에 `os.clipboard` 추가, `third` 티어는 계속 거부 유지) |

---

## 추가 엣지 케이스 점검 요약

### 1. `packages/bodock_kernel`
- **`bodock_ab_slot_store.dart`**: `removeModule` 오류 로깅 보강(**BDK-R10-06**). A/B 슬롯 교체 시 `_runSerializedForModule`, `identical` 기반 stale 캐시 방지(R10-04), 원자적 tmp write 확인.
- **`bodock_evc_runtime.dart` / `bodock_root_bridge.dart`**: PR #310/#311 기준 `controllerId`/`webviewMessage` 모듈별 네임스페이스 및 `module.open`/`clipboard.write`/`ipc.call kv.*` 정합성 유지 확인.

### 2. `apps/bodock_teacher_web` & `apps/boteach`
- **`bodock_teacher_web/lib/main.dart`**: 회전된 `refreshToken` 및 `idToken` 영속화, 예외 처리 및 로깅 보강(**BDK-R10-07**, **BDK-R10-08**).
- **`assessment_notice_screen.dart`**, **`boteach/lib/main.dart`**: 캐시·세션·레지스트리·온라인 교실 조회 오류 로깅 보강(**BDK-R10-08**).

### 3. `hosting/bdo`
- **`hosting/bdo/index.html`**: 레거시 query-param OAuth 토큰 차단 및 경고·URL 정리 완료(**BDK-R10-05**).

### 4. 운영 후속 (기존 승계)
1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 (`jiwhosboardest` 8타깃 자동 배포 활성화).
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 주입.
3. `.firebaserc`에 `codock` / `codock-edit` 타깃 매핑 확정.
