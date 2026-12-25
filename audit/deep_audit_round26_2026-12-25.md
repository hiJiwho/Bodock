# Bodock 26차 심층 감사 보고서 (2026-12-25)

- **기준 커밋**: `main` @ `52e3c2a` (PR #328 머지 완료, 열린 PR 0건)
- **작업 브랜치**: `fix/round26-deep-audit`
- **감사 대상**: `functions/src/{bdm_cloud,comcigan,cloud_auth,http_adapter}.js`, `database.rules.json`, `firestore.rules`
- **제약 준수**: `apps/bodock_tools` 미수정, 보독·코독 분리 유지, 라이브 배포 절대 금지(코드/PR만)

---

## 1. 이번 라운드 해소 항목

### BDK-R26-01 (P1 → **Resolved**) — `database.rules.json` `passkey/sessions/$session_id` `refreshToken`/`token` 검증 누락 수정

- 기존 `.write` 규칙이 생성(`!data.exists()`) 및 `waiting → approved|rejected` 전이 분기에서 `newData.hasChild('accessToken')`만 `teacherEmail == auth.token.email`과 바인딩하고, **`refreshToken` 및 `token` 필드는 미검증**이던 문제를 수정했습니다.
- 두 분기 모두 `accessToken`, `refreshToken`, `token` 중 하나라도 기록할 때 `auth.token.email != null && newData.child('teacherEmail').val() == auth.token.email`을 요구하도록 강화했습니다.

### BDK-R26-02 (P2 → **Resolved**) — `database.rules.json` `class_tasks/$school/$class_id` 교차 학교 스푸핑 방어

- `messages/$school/$class_id/latest`와 일관되게 `class_tasks/$school/$class_id`의 `.validate` 규칙에 `newData.child('schoolCode').val() == $school` 검증을 추가했습니다.

### BDK-R26-03 (P2 → **Resolved**) — `firestore.rules` `teachers_cloud`·`cloud_connections` 문서 선점(Squatting) 방어

- 기존 `allow create: if isOwner(uid) || isAdmin() || isResourceOwner(request.resource.data);` 규칙은 임의 인증 사용자가 타인의 UID 경로(`/teachers_cloud/{victimUid}`)에 자신의 `uid` 필드를 넣어 문서를 선점할 수 있었습니다.
- `personalAuthKeys/{tokenId}`(BDK-R3-06)와 동일하게 `allow create: if isOwner(uid) || isAdmin();`로 강화했습니다.

### BDK-R26-04 (P2 → **Resolved**) — `functions/src/bdm_cloud.js` Origin 대소문자 정규화 및 활성 MIME 차단 확장

- `isAllowedOrigin()`에서 `origin`과 `ALLOWED_ORIGINS` 항목을 모두 `.toLowerCase()` 정규화하여 `cloud_auth.js`와 일관성을 확보했습니다.
- `handleGetFile()`의 `activeBrowserMimes` 목록에 `text/xml`, `application/xml`, `text/xsl`, `application/xslt+xml`, `text/ecmascript`, `application/ecmascript`를 추가했습니다.

### BDK-R26-05 (P2 → **Resolved**) — `functions/src/comcigan.js` 쿼리 길이 상한 및 `by-neis` 빈 `regionShort` 매칭 수정

- `search`, `by-teacher`, `by-school`, `by-neis`의 문자열 쿼리 파라미터에 `MAX_QUERY_LEN = 128` 상한을 적용했습니다.
- `/api/comcigan/by-neis`에서 `regionShort`가 빈 문자열일 때 `''.includes('') === true`로 모든 후보가 오매칭되던 문제를 `by-school`과 동일하게 `regionShort ? candidates.filter(...) : candidates`로 수정했습니다.

---

## 2. 점검 완료(이상 없음)

- `functions/src/cloud_auth.js`: Origin 검증, `no-store` 헤더, `redirect_uri` origin 허용목록 검증, `AbortController` 타임아웃 모두 정상.
- `functions/src/http_adapter.js`: `proto`/`host` 검증, `Readable.fromWeb` 스트리밍, 204/500 안전 응답 정상.
- `functions/src/comcigan.js`: TTL 캐시 상한(200), 레이트 리밋(60 req/min, 클라이언트 1000 상한), `sanitizeFallbackWarning` 내부 오류 은닉 정상.

---

## 3. 잔여 티켓 (`BDK-R26-xx`, P3)

| ID | 심각도 | 영역 | 내용 |
|---|---|---|---|
| **BDK-R26-06** | P3 | `database.rules.json` | `passkey_pairs/$pair_id`, `cloud_notes/$room_key`, `message_responses/$resp_key`, `class_sessions` 생성 시 `teacherUid == auth.uid` 등 레거시 호환을 고려한 단계적 스코핑 검토. (클라이언트 구버전 호환 깨뜨리지 않는 선에서 후속 라운드 진행) |

---

## 4. 검증 결과

- `functions`: `node --test test/*.test.mjs` → **5/5 스위트(44개 테스트) 통과**
- `database.rules.json`: JSON 문법 검증 **OK**
- `packages/bodock_kernel`: `flutter test test/bodock_r26_deep_audit_test.dart test/bodock_rtdb_config_and_rules_test.dart test/bodock_firestore_rules_and_admin_auth_test.dart` → **28/28 passed**
