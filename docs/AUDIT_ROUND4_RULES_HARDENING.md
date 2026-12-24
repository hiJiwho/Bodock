# 4차 심층 감사 보안 규칙 강화 설계서 (`BDK-R4-01` & `BDK-R4-02`)

작성일: 2026-12-24  
대상 저장소: `hiJiwho/Bodock` (`main` 기준)  
병렬 작업 분리: `database.rules.json`의 `class_session_codes`, `hosting/bodock-login/sso.html`, `functions/src/cloud_auth.js`, `functions/src/comcigan.js`는 본 설계·PR 범위에서 **제외**합니다.

---

## 1. 배경 및 목표

- **BDK-R4-01 (P1)**: `auth != null`만으로 열려 있는 RTDB/Firestore 노드들에 **경로-신원 바인딩**을 추가합니다.
  - 교실 숨김 계정 이메일 형식(`BodockClassroomIdentity.hiddenEmail`): `{grade}{classNum:02d}@{schoolId}.bodock.local` (예: `101@7081508.bodock.local`)
  - Firestore `teacher_profiles/{uid}` 읽기를 본인·관리자로 제한합니다.
  - Firestore `schools/{schoolId}/{document=**}` 쓰기를 관리자로 제한합니다.
  - `homeroom_notices`, `devices`, `classrooms`, `eat_calls`의 `auth != null` 전면 허용 규칙을 소유자·관리자·학교 바인딩 규칙으로 축소합니다.
- **BDK-R4-02 (P2)**: 무인증 `.read: true`로 열려 있는 RTDB 노드를 전수 점검하여 **전역 열거·민감 응답 노출 경로**의 읽기를 인증 필수(`auth != null`)로 전환합니다.
  - 단, 기존 **EatDock `7081508_1_1` 실기 호환**(교실 익명 직접 폴링/SSE)이 깨지지 않도록 `eat_calls` 루트만 인증 필수화하고, 개별 `$doc_id`·`messages/$school/$class_id/latest`·`meal_calls/$school/latest`의 직접 경로 읽기는 단계적 호환성을 유지합니다.

---

## 2. 신원 모델 및 경로-신원 바인딩 원칙

| 계정 유형 | `auth.token.email` 패턴 | 허용 범위 |
|---|---|---|
| 교실 숨김 계정 | `{grade}{classNum:02d}@{schoolId}.bodock.local` (예: `101@7081508.bodock.local`) | 소속 `schoolId` 경로에만 쓰기 허용 (타 학교 쓰기 차단). `eat_calls/$doc_id`는 `$doc_id` 및 `schoolCode`가 본인 학교와 일치해야 함. `fcm_tokens/$school/$class_key`는 본인 학교로 바인딩. |
| 교사 계정 (Google OAuth 등) | `.bodock.local`로 끝나지 않는 일반 이메일 | 기존 학교 내 학급 발송/관리 워크플로 호환 유지 (전역 관리자 노드 `schools`, `bodock_schools`, `teacher_profiles` 타인 열람 등은 차단). |
| 관리자 계정 | `admins/{uid}` (Firestore) / `bodock_admins/{uid}` (RTDB) | 전체 관리 작업 허용 |

> **Firebase 규칙 엔진 API 주의**: Firestore Rules는 `.lower()`, RTDB Rules는 `.toLowerCase()`를 사용합니다. `auth.token.email` 접근 전에는 항상 `auth.token.email != null` 가드를 둡니다.

---

## 3. 단계별 변경 매트릭스

### 3.1 PR 1 — Firestore BDK-R4-01 (`firestore.rules`)

| 컬렉션 | 변경 전 | 변경 후 | 비고 / 호환성 위험 |
|---|---|---|---|
| `teacher_profiles/{uid}` | `read: if signedIn()` | `read: if isOwner(uid) || isAdmin()` | 타 교사 프로필 열거 차단. 본인·관리자는 무영향. |
| `schools/{schoolId}/{document=**}` | `write: if signedIn()` | `write: if isAdmin()` | 일반 교사/교실 계정의 학교 메타데이터 변조 차단. |
| `homeroom_notices/{id}` | `write: if signedIn()` | `create/update/delete`: 관리자 또는 `isResourceOwner` | 작성자 본인 및 관리자만 수정/삭제 가능. |
| `devices/{document=**}` | `read, write: if signedIn()` | `read/create/update/delete`: 관리자 또는 `isResourceOwner` | 타 사용자 기기 정보 열람·변조 차단. |
| `classrooms/{id}` | `read, write: if signedIn()` | 관리자, `isResourceOwner`, 또는 `classroomMatchesSchool(data.get('schoolCode', ''))` | `7081508` 교실 계정의 타 학교 교실 접근 차단. |
| `eat_calls/{id}` | `read, write: if signedIn()` | 관리자, `isResourceOwner`, 또는 `classroomMatchesSchool(data.get('schoolCode', ''))` | EatDock `7081508_1_1` 교실 계정 정상 호환. |

### 3.2 PR 2 — RTDB BDK-R4-01 (`database.rules.json`, `class_session_codes` 제외)

| RTDB 경로 | 변경 전 `.write` | 변경 후 `.write` (요지) |
|---|---|---|
| `eat_calls/$doc_id` | `auth != null && (hasChildren \| schoolCode 일치)` | 동일 조건 + `.bodock.local` 계정은 `newData/data.schoolCode` 및 `$doc_id` 접두사가 본인 `@school.bodock.local`과 일치해야 함 (`7081508_1_1` ↔ `101@7081508.bodock.local` 허용, `9999999_1_1` 차단). |
| `messages/$school/$class_id/latest` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `meal_calls/$school/latest` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `fcm_tokens/$school/$class_key` | `.read/.write: auth != null` | `.read/.write` 모두 `.bodock.local` 계정은 `$school` 일치 필수 |
| `classrooms/$school` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `class_tasks/$school/$class_id` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `teacher_inbox/$school/$target_key` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `timetable_adjustments/$school/$class_key` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `special_rooms/$school/$room_id/reservations` | `auth != null` | `.bodock.local` 계정은 `$school` 일치 필수 |
| `school_notices` | `auth != null` | `.bodock.local` 교실 계정의 전역 공지 덮어쓰기 차단 |
| `assessments` | `auth != null` | `.bodock.local` 교실 계정의 전역 평가 덮어쓰기 차단 |

### 3.3 PR 3 — RTDB BDK-R4-02 (무인증 `.read: true` 축소)

| RTDB 경로 | 변경 전 `.read` | 변경 후 `.read` | 근거 및 호환성 |
|---|---|---|---|
| `eat_calls` (루트) | `true` | `"auth != null"` | 타 학교 전체 교실 목록 무인증 열거 차단. 교사 웹 `message_screen.dart`는 `?auth=<idToken>` 첨부 중. |
| `eat_calls/$doc_id` | (루트 상속) | `true` | **EatDock `7081508_1_1` 실기 호환 유지** (개별 학급 직접 폴링/SSE). |
| `demo_active_devices` | `true` | `"auth != null"` | 활성 기기 목록 무인증 노출 차단. |
| `meal_votes` | `true` | `"auth != null"` | `BodockMealVoteService`는 로컬 조회 + 인증 PUT 사용. |
| `message_responses/$resp_key` & `byClass/$class_key` | `true` | `"auth != null"` | 응답자 이름·내용(`responderName`, `responseText`) 무인증 노출 차단. |
| `teacher_inbox/$school/$target_key` | `true` | `"auth != null && (비교실 계정 \|\| 본인 학교 일치)"` | 교사 수신함 쪽지 무인증 노출 및 타 학교 교실 열람 차단. |
| `cloud_notes/$room_key` | `true` | `"auth != null"` | 클라우드 노트 무인증 노출 차단. |
| `classrooms/$school` | `true` | `"auth != null && (비교실 계정 \|\| 본인 학교 일치)"` | 학교 교실 메타데이터 무인증 열거 차단. |
| `messages/$school/$class_id/latest` | `true` | `true` (유지) | 구버전 교실 앱 직접 폴링 호환. (클라이언트 완전 전환 후 후속 강화) |
| `meal_calls/$school/latest` | `true` | `true` (유지) | 구버전 교실 앱 직접 폴링 호환. |
| `class_tasks/$school/$class_id` | `true` | `true` (유지) | TaskDock 실시간 학급 공유 호환. |
| `school_notices`, `bodock_schools` | `true` | `true` (유지) | 공개 공지·학교 디렉터리. |

---

## 4. EatDock `7081508_1_1` 실기 호환성 검증

| 시나리오 | 경로 | 계정 | 예상 결과 |
|---|---|---|---|
| 구버전 교실 익명 폴링/SSE | `GET /eat_calls/7081508_1_1.json` | 무인증 | **허용** (`$doc_id` `.read: true`) |
| 타 학교 전체 열거 시도 | `GET /eat_calls.json` | 무인증 | **차단** (루트 `.read: "auth != null"`) |
| 교실 체크인/응답 | `PATCH /eat_calls/7081508_1_1.json` | `101@7081508.bodock.local` | **허용** (`schoolCode == '7081508'`, `$doc_id` 접두사 일치) |
| 타 학교 변조 시도 | `PATCH /eat_calls/9999999_1_1.json` | `101@7081508.bodock.local` | **차단** (학교 불일치) |
| 교사 급식 호출 발송 | `PUT /eat_calls/7081508_1_1.json` | `teacher@sen.go.kr` | **허용** (비-`.bodock.local` 교사 계정) |
| 교사 온라인 교실 조회 | `GET /eat_calls.json?auth=...` | `teacher@sen.go.kr` | **허용** |

---

## 5. 필수 배포 순서 및 롤백 계획

1. **교실 앱·교사 웹 클라이언트 선배포 (필수)**: 규칙을 먼저 배포하지 마세요. `BODOCK_FIREBASE_API_KEY`가 주입된 `bodock_class` / `bodock_teacher_web` / `web-modules` 클라이언트가 현장 기기에 배포·전환되었는지 확인합니다.
2. **규칙 배포 (수동 실행)**:
   ```bash
   git pull --ff-only
   firebase deploy --only firestore:rules --project bodock
   firebase deploy --only database --project jiwhosboardest
   firebase deploy --only database --project bodock
   ```
3. **롤백**: 이슈 발생 시 직전 커밋의 `firestore.rules` / `database.rules.json`으로 복구 후 동일 명령을 재실행합니다.
