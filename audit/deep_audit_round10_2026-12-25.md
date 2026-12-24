# Bodock 10차 심층 감사 (`audit/deep_audit_round10_2026-12-25.md`)

- **감사 일자**: 2026-12-25
- **기준 커밋**: `main` @ `8e3934f` (PR #312 squash 머지 직후)
- **중점 범위**:
  1. `hosting/boteach`, `hosting/bdo`, `hosting/bodock-admin` — 인증/세션 처리, XSS/CSS 주입, 오류 처리, 네트워크/HTTP 타임아웃 및 실패 엣지 케이스
  2. `packages/bodock_kernel` — BDEC 복호화·매니페스트 파싱, EVC/A/B 슬롯 스토어 수명·동시성·롤백·캐시 엣지 케이스
  3. `apps/bodock_class` / `apps/boteach` / `apps/bodock_teacher_web` — 딥링크, 인증 토큰 갱신, 오류 처리 잔여 갭

---

## 티켓 요약

| ID | 심각도 | 위치 | 요약 | 조치 |
|---|---|---|---|---|
| **BDK-R10-01** | **P2** | `hosting/boteach/index.html` | ① `loadRegistry` 타임아웃(`AbortController`) 및 JSON 객체 검증 누락 ② `rm.color`가 inline `style="color:..."`에 미검증 삽입되어 CSS 주입 가능 ③ `loadPinned`/`loadAssessments`가 손상된 비문자열·비객체 항목 미필터링 ④ `issueOtp`가 `Math.random()` 사용 ⑤ `copyOtp`가 거부된 Clipboard Promise 무시 및 무조건 성공 로그 ⑥ `catalogSearchInput` `oninput`이 전체 `body.innerHTML`을 재렌더링해 한글 IME 조합·포커스 파괴 ⑦ `drive`/`sync`/`timetable`/`meal` 템플릿 값 `escapeHtml` 누락 | **이번 PR 수정 + 회귀 테스트** (`sanitizeHexColor`, `AbortController`, JSON 객체 검증, `crypto.getRandomValues`, clipboard promise 처리, `#catalogGrid` 부분 갱신, `escapeHtml` 일괄 적용) |
| **BDK-R10-02** | **P2** | `hosting/bodock-admin/index.html` | `onAuthStateChanged` 관리자 권한 확인, `rtdbFetch`, `searchNeis` `fetch`에 타임아웃이 없어 네트워크 지연 시 무한 대기 가능. `searchNeis`가 비객체 응답 및 NEIS `RESULT.MESSAGE` 에러를 구분하지 않음 | **이번 PR 수정 + 회귀 테스트** (`fetchWithTimeout` 도입 및 `RESULT.MESSAGE` 안내) |
| **BDK-R10-03** | **P2** | `packages/bodock_kernel/lib/src/standalone/bodock_bdm_package_reader.dart` | `readZipBytes`가 `BodockModuleCrypto.decrypt()`의 `FormatException`(변조·잘린 헤더·키 불일치)을 그대로 누출해 `BodockBdmPackageException` 기반 에러 화면에서 미처리 예외 발생 | **이번 PR 수정 + 회귀 테스트** (`FormatException` → `BodockBdmPackageException(code: E_BDM_INVALID_ZIP)` 변환) |
| **BDK-R10-04** | **P2** | `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart` | `readActiveBytecode`가 비동기 슬롯 읽기(`await _readRawSlotBytes`) 도중 동시 `removeModule`/`silentAbUpdate`로 레코드가 제거·교체돼도 `_decryptedCache[moduleId]`에 stale 바이트코드를 다시 채우는 레이스 | **이번 PR 수정 + 회귀 테스트** (캐시 적재 전 `identical(_records[moduleId], rec)` / `fallbackRec` 확인) |
| **BDK-R10-05** | P3 | `hosting/bdo/index.html` | `consumeOAuth`가 레거시 호환을 위해 query string(`location.search`)의 `token`도 읽음(즉시 `history.replaceState`로 제거) | 현행 유지 (레거시 콜백 제거 시점 검토) |
| **BDK-R10-06** | P3 | `packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart` | `removeModule`이 `_persistIndex()` 실패를 무시하고 반환 | 후속 정리 |
| **BDK-R10-07** | P3 | `apps/bodock_teacher_web/lib/main.dart` | `refreshAuthToken`이 갱신된 `refreshToken` 회전을 저장하지 않음 | 후속 정리 |
| **BDK-R10-08** | P3 | `apps/bodock_class`, `apps/boteach`, `apps/bodock_teacher_web` | 일부 빈 `catch (_) {}` 블록에 `debugPrint` 로깅 보강 여지 | 후속 정리 |

---

## 영역별 점검 결과 요약

### 1. `hosting/boteach`, `hosting/bdo`, `hosting/bodock-admin`
- **`hosting/boteach/index.html`**: **BDK-R10-01** 일괄 수정 완료.
- **`hosting/bodock-admin/index.html`**: 기존 `bodock_admins/{uid} === true` 게이트, `rtdbFetch` 401 토큰 갱신, `textContent` 렌더링 양호. **BDK-R10-02** 타임아웃·NEIS 응답 검증 보강.
- **`hosting/bdo/index.html`**: `VALID_ROLES`/정규식 입력 검증, `textContent`, fragment 기반 토큰 전달 양호 (**BDK-R10-05** 참고).

### 2. `packages/bodock_kernel`
- **`bodock_bdm_package_reader.dart`**: ZIP/BDEC 크기 제한, Zip Slip 경로 차단(`E_BDM_UNSAFE_ENTRY_PATH`), URL 스킴 검증(`E_BDM_INVALID_URL`) 양호. **BDK-R10-03** BDEC 예외 타입 정규화 수정.
- **`bodock_ab_slot_store.dart`**: SHA-256 선검증, 원자적 tmp write + rename, 인덱스 저장 실패 롤백 양호. **BDK-R10-04** stale 캐시 부활 레이스 수정.
- **`bodock_module_crypto.dart`**: `Random.secure()`, constant-time 태그 비교, moduleId 바인딩 HMAC-SHA256 양호.

### 3. `apps/bodock_class` / `apps/bodock_teacher_web` / `apps/boteach`
- **`deep_link_service.dart`**: malformed percent encoding 차단, auth 호스트 `?module=` 하이재킹 차단, 교사 전용 모듈 역할 경계, cold/warm 중복 제거 양호.
- **`bodock_teacher_web/lib/main.dart`**: OAuth 콜백 파싱 및 `TeacherAuthRefreshCoordinator` 연동 양호 (**BDK-R10-07** 참고).

### 4. 운영 후속 (기존 승계)
1. GitHub Secret `FIREBASE_SERVICE_ACCOUNT_JIWHOSBOARDEST` 등록 (`jiwhosboardest` 8타깃 자동 배포 활성화).
2. `hosting/clouddock/.well-known/assetlinks.json` SHA-256 지문 주입.
3. `.firebaserc`에 `codock` / `codock-edit` 타깃 매핑 확정.
