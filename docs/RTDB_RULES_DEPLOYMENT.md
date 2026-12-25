# Bo-dock Firebase RTDB 규칙 배포 가이드 (`database.rules.json`)

## 1. 실제 앱이 사용하는 Firebase RTDB 프로젝트

Bo-dock 커널(`kBodockDefaultRtdbBaseUrl`), 교사 웹 콘솔(`TeacherConsoleConstants.rtdbBaseUrl`), CloudDock 페어링(`hosting/clouddock/connect/index.html`)은 아래 **레거시 Boardest RTDB 인스턴스**를 기본 DB로 사용합니다.

| 구분 | RTDB 인스턴스 URL | 주요 사용처 | 규칙 배포 대상 |
|---|---|---|---|
| **주 RTDB (필수 배포)** | `https://jiwhosboardest-default-rtdb.firebaseio.com` | `bodock_kernel` (`BodockModuleManager`, `teacher_parity_service`), `apps/bodock_teacher_web`, `hosting/clouddock/connect` | **`jiwhosboardest-default-rtdb` (본 저장소 `database.rules.json` 배포 필수)** |
| 보조 RTDB (관리자/로그인) | `https://bodock-default-rtdb.asia-southeast1.firebasedatabase.app` | `hosting/bodock-admin`, `hosting/bodock-login`, `hosting/bdm/index.html` (`qr_sessions`, `cloud_notes`, `assessments`) | `bodock` 프로젝트 (`database.rules.json` 동일 적용 권장) |
| 웹 모듈용 RTDB | `https://bodock-4e0af-default-rtdb.firebaseio.com` | `hosting/bodock/web-modules/meal`, `hosting/bodock/web-modules/msgdock` | `bodock-4e0af` 프로젝트 (`eat_calls`, `messages` 사용) |

> **참고**: `control_configs`는 RTDB가 아니라 Firestore 컬렉션(`firestore.rules`)을 사용합니다.

---

## 2. Cloud Shell 배포 명령어 (`jiwhosboardest-default-rtdb` / `bodock`)

저장소 루트의 `database.rules.json`은 `jiwhosboardest-default-rtdb`와 `bodock` 양쪽 모두의 경로(레거시 8키 + 신규 Bo-dock 키 + `class_tasks`)를 포함하도록 구성되어 있습니다. 다만 **라이브 `jiwhosboardest-default-rtdb` 규칙은 9-2(`auth != null`) 강화 이전의 레거시 구조**이므로, 배포 목적에 따라 아래 두 트랙 중 하나를 선택해야 합니다.

### Track A — `class_tasks`만 우선 반영 (구버전 무중단 핫픽스, 레거시 경로 보존)

라이브 `jiwhosboardest-default-rtdb`에 `class_tasks` 경로가 누락되어 TaskDock 실시간 학급 공유가 실패하지만, 아직 모든 현장 클라이언트가 9-2(`?auth=<idToken>`)로 전환되지 않았을 때 사용합니다.

1. Firebase Console(`jiwhosboardest` → Realtime Database → 규칙)에서 현행 라이브 규칙을 백업·추출해 `database.jiwhosboardest.json`으로 저장합니다.
2. 기존 레거시 키(`eat_calls`, `demo_active_devices`, `meal_votes`, `cloud_pair_sessions`, `passkey`, `passkey_pairs`, `assessments`, `school_notices`, `meal_calls`, `messages`)는 그대로 두고, `rules` 하위에 아래 `class_tasks` 블록만 병합합니다(`database.rules.json`의 `class_tasks` 레거시 무인증 폴백 예시(현재 배포본은 `auth != null` + 학교 바인딩 적용)):
   ```json
   "class_tasks": {
     "$school": {
       "$class_id": {
         ".read": true,
         ".write": true,
         ".validate": "!newData.exists() || (newData.hasChildren(['schoolCode', 'classId', 'updatedAt']) && newData.child('schoolCode').isString() && newData.child('classId').isString() && newData.child('updatedAt').isNumber())"
       }
     }
   }
   ```
3. 임시 설정 파일(`firebase.dbrules.json`: `{"database":{"rules":"database.jiwhosboardest.json"}}`)로 병합본만 배포합니다:
   ```bash
   firebase deploy --only database --project jiwhosboardest --config firebase.dbrules.json
   ```
   - `bodock` 프로젝트에도 `class_tasks`가 필요하면 동일한 방식으로 현행 규칙에 `class_tasks`만 병합하거나, 아래 Track B 명령으로 배포합니다.

### Track B — 전체 규칙 배포 (9-2 `auth != null` 포함, 클라이언트 전환 완료 후)

```bash
# 1) 저장소 최신화
git pull --ff-only

# 2) jiwhosboardest 프로젝트의 기본 RTDB 인스턴스에 database.rules.json 배포
firebase deploy --only database --project jiwhosboardest

# 3) (선택) bodock 프로젝트 RTDB에도 동일 규칙 동기화
firebase deploy --only database --project bodock
```

> Firebase CLI가 `.firebaserc`의 기본 프로젝트(`bodock`)로 먼저 가리킬 수 있으므로 **`--project jiwhosboardest`** 플래그를 반드시 명시하세요. 다중 DB 인스턴스 환경이면 `firebase target:apply database default jiwhosboardest-default-rtdb --project jiwhosboardest` 후 배포할 수 있습니다.
>
> **2026-12-19 Cloud Shell 실배포 참고**: 실제 `jiwhosboardest-default-rtdb` 현행 규칙은 저장소 `database.rules.json`보다 레거시 8키(`demo_active_devices`, `meal_votes`, `assessments`, `school_notices`, `passkey.vaults`/`auto_otp` 등)가 더 관대하게 남아 있어, 기존 레거시 키는 그대로 보존하고 누락된 신규 키만 병합한 병합본(`~/bd-main/database.jiwhosboardest.json`, `firebase.dbrules.json`)을 배포했습니다.

| 배포 트랙 | 반영 범위 | 구버전(v0.9.7 무인증) 영향 | 레거시 8키 보존 | 권장 시점 |
|---|---|---|---|---|
| **Track A (`class_tasks` 우선 병합)** | 라이브 규칙 + `class_tasks` 블록만 추가 | **없음** (`eat_calls`/`meal_calls`/`messages` 쓰기 유지) | **현행 그대로 보존** | TaskDock 실시간 공유 즉시 복구 시 |
| **Track B (전체 `database.rules.json` 배포)** | `class_tasks` + 9-2 `auth != null` 전체 적용 | 무인증 쓰기 **HTTP 401 차단** (읽기 `.read: true` 유지) | 8키 경로 자체는 모두 보존 (단 일부 쓰기/읽기 `auth != null` 강화) | `BODOCK_FIREBASE_API_KEY` 포함 클라이언트 배포·전환 완료 후 |

---

## 3. 전수 조사된 RTDB 경로 ↔ `database.rules.json` 매핑

| RTDB 경로 | 주요 사용처 | 읽기/쓰기 규칙 요약 |
|---|---|---|
| `eat_calls/{school}_{grade}_{classNum}` | 교실 급식 호출 수신(폴링/SSE)·체크인·응답, 교사 급식 호출 발신 | `.read: true`, `.write`: `auth != null` + (`schoolCode`+`grade`+`classNum` 보유 또는 기존 `schoolCode` 일치) |
| `meal_calls/{school}/latest` | 교사 급식 호출 최신 미러 (`sys-rtdb`) | `.read: true`, `.write: auth != null`, `.validate`: `schoolCode`(string), `called` |
| `messages/{school}/{classId}/latest` | 교실 알림 메시지 발신·수신 | `.read: true`, `.write: auth != null`, `.validate`: `schoolCode`, `classId`, `text`(<=1000), `sentAt`(number) |
| `class_tasks/{school}/{classId}` | TaskDock 학급 할 일·수행평가 양방향 실시간 공유 (`sys-rtdb` / SSE·폴링) | `.read: auth != null` (학교 바인딩), `.write: auth != null` (학교 바인딩), `.validate`: `schoolCode`(string), `classId`(string), `updatedAt`(number) |
| `message_responses/{respKey}` 및 `byClass/{classKey}` | 교실 알림 확인 응답 (다중 교실 PATCH) | `.read: auth != null`, `.write: auth != null`, `.validate`: `respondedAt`(number), `classLabel`(<=32), `responseText`(<=500), `$other: false` |
| `class_session_codes/{joinCode}` | 학생 무가입 6~8자리 코드 조회 인덱스 | 루트 `.read` 차단(열거 방지), `$join_code` `.read: true`, `.write`: `auth != null` + 교사 소유자(`teacherUid`), 6~8자리 숫자 정규식(`/^[0-9]{6,8}$/`)·길이·상태 enum(`active`/`ended`)·`$other: false` |
| `class_sessions/{school}/{classId}` | 학생 무가입 참여 세션 (`meta`, `active_question`, `participants`, `responses`) | `meta`/`active_question` 공개 읽기, 교사 쓰기 `auth != null` + `teacherUid` 소유·불변 확인, 학생 `participants`/`responses` 쓰기는 `meta/status == 'active'` 동안만 허용(종료 후 차단)·필드 길이·`$other: false` |
| `passkey/sessions/{sid}` | CloudDock QR / OTP 페어링 | `.read: auth != null` (`ownerUid` 또는 검증된 `teacherEmail` 일치), `.write`: 생성/삭제 또는 `waiting -> approved\|rejected` 전이 (`email_verified == true` 필수) |
| `fcm_tokens/{school}/{grade}-{classNo}` | 숨김 교실 계정 FCM 토큰 등록 | `.read: auth != null`, `.write: auth != null`, `.validate`: `token`, `platform`, `updatedAt` |
| `teacher_inbox/{school}/{targetKey}` | 교사 웹 알림 발송 내역 (`message_screen.dart`) | `.read: auth != null` (학교 바인딩), `.write: auth != null` (학교 바인딩), `.validate`: `schoolId`(string), `sentAt`(number) |
| `timetable_adjustments/{school}/{grade}_{classNo}/{slotKey}` | 보강/시간표 변경 (`BodockTimetableAdjustmentService`) | `.read: auth != null` (학교 바인딩), `.write: auth != null` (교사 전용), `.validate`: `grade`, `classNo`, `weekdayIndex`, `period` 숫자 검증 |
| `special_rooms/{school}/{roomId}/reservations/{id}` | 특별실 예약 (`BodockSpecialRoomService`) | `.read: auth != null` (학교 바인딩), `.write: auth != null` (교사 전용), `.validate`: `id` 필수 |
| `qr_sessions/{sid}` | `hosting/bdm/index.html` QR 승인 | `.read: auth != null`, `.write: auth != null` (최초 생성/삭제), `.validate`: `school`, `expiresAt`(number) |
| `cloud_notes/{roomKey}` | `hosting/bdm/index.html` 클라우드 노트 | `.read: auth != null`, `.write: auth != null` (교사 전용) |
| `demo_active_devices/{deviceId}`, `classrooms/{school}`, `meal_votes/{voteKey}`, `cloud_pair_sessions/{sid}`, `passkey_pairs/{pairId}`, `assessments`, `school_notices`, `bodock_schools`, `bodock_teachers/{uid}`, `bodock_admins/{uid}` | 레거시 및 기존 보안 경로 유지 | 레거시 경로 전수 보존 — 인증 기반 경로는 클라이언트 `?auth=<idToken>` 첨부 권장 |

---

## 4. 주의 사항 (후속 인증 연동 권장)
- `fcm_tokens`, `classrooms`, `demo_active_devices`, `meal_votes`, `assessments`, `cloud_notes`, `bodock_teachers`는 보안상 `auth != null` 규칙을 유지합니다.
- 교실 앱에서 숨김 교실 계정(`BodockClassroomIdentityService.signInOrSignUp`)으로 ID Token을 발급받아 `BodockModuleManager.setClassroomAuthIdToken()`에 주입하면 `fcm_tokens` 등록 및 SSE `?auth=<idToken>` 요청이 인증 규칙을 통과합니다.

---

## 5. 9-2 무인증 쓰기 보호 배포 순서 및 하위 호환성 (`eat_calls` · `meal_calls` · `messages`)

### 인증 방식 선택 이유 (`auth != null` + `?auth=<idToken>`)
- Bo-dock 커널(`bodock_kernel`), 교사 웹 콘솔(`bodock_teacher_web`), 웹 모듈(`web-modules/meal`, `web-modules/msgdock`)은 Firebase 네이티브 SDK가 아닌 순수 HTTP REST(`*.json`)로 RTDB와 통신합니다.
- **App Check**는 플랫폼별 네이티브/reCAPTCHA 증명 및 SDK 연동이 필요하고, **Custom Token**은 별도 백엔드 Admin SDK 서명 서버가 필요합니다.
- 반면 기존 `database.rules.json`의 `fcm_tokens`·`classrooms`·`meal_votes`가 이미 `auth != null`을 사용하며, 커널에 `BodockClassroomIdentityService.signInOrSignUp` + `BodockModuleManager.setClassroomAuthIdToken` 경로가 구현되어 있어 **Firebase Auth ID 토큰(`?auth=<idToken>`)** 이 가장 최소 침습적이고 현실적인 보호 수단입니다.

### GitHub Actions Secret 등록 및 CI 자동 주입 (`BODOCK_FIREBASE_API_KEY`)
1. **GitHub Secret 등록**: 저장소 `Settings → Secrets and variables → Actions → New repository secret`에서 아래 키를 등록합니다.
   - Name: `BODOCK_FIREBASE_API_KEY`
   - Value: **`jiwhosboardest` 프로젝트**의 Web API Key (Firebase Console → 프로젝트 설정 → 일반 → 웹 API 키). `bodock` 프로젝트 키를 넣으면 `jiwhosboardest-default-rtdb` 쓰기 시 토큰 프로젝트 불일치로 거부됩니다.
2. **CI 자동 주입 범위**:
   - `.github/workflows/build.yml`: `apps/bodock_class`의 Android APK / Windows / macOS 빌드 스텝에만 `--dart-define="BODOCK_FIREBASE_API_KEY=..."`가 주입됩니다.
   - `.github/workflows/deploy-web.yml`: `Bodock/apps/bodock_class`의 `flutter build web` 스텝에 동일 define이 주입됩니다.
   - 시크릿이 미설정된 상태에서는 빈 문자열(`""`)로 컴파일되어 기존과 동일하게 빌드 실패 없이 통과합니다.
3. **Web 번들 반영 검증**:
   - `deploy-web.yml`의 `Verify BODOCK_FIREBASE_API_KEY in Bo-dock Web bundle` 스텝은 시크릿이 설정된 경우에만 `printf '%s' "$BODOCK_FIREBASE_API_KEY" | grep -Fqf - build/web/main.dart.js`로 키가 번들에 포함됐는지 검증합니다(시크릿 값은 로그에 출력하지 않음).

### 영향 범위 및 하위 호환성 경고
- **쓰기 차단**: `database.rules.json`을 배포하면 `?auth=<idToken>`을 첨부하지 않는 **구버전 0.9.7 앱(Windows/Android/macOS/Web)** 의 `eat_calls`·`meal_calls`·`messages` 쓰기(급식 호출 발송/취소, 쪽지 발송/고정/삭제, 교실 확인 응답, 교실 체크인)가 **HTTP 401(Permission denied)** 로 차단됩니다.
- **읽기 유지**: 세 경로 모두 `.read: true`를 유지하므로 교실 익명 폴링/SSE 수신은 구버전에서도 중단 없이 계속 동작합니다.
- **Firebase 프로젝트 토큰 일치 주의**: 주 RTDB(`jiwhosboardest-default-rtdb`)에 쓰는 Firebase Auth ID 토큰은 반드시 `jiwhosboardest` 프로젝트에서 발급된 토큰이어야 합니다. (`bodock-login.web.app`은 현재 `bodock` 프로젝트 설정 + Google OIDC `credential.idToken`을 반환하므로, `jiwhosboardest` RTDB 쓰기에는 `BodockClassroomIdentityService.signInOrSignUp`에 `jiwhosboardest` Web API Key(`--dart-define=BODOCK_FIREBASE_API_KEY=...`)를 주입하거나 별도 `jiwhosboardest` Firebase Auth 토큰 발급을 연동해야 합니다.)

### 필수 배포 순서 (절대 규칙 먼저 배포 금지)
1. **1단계 — GitHub Secret 등록 및 클라이언트 먼저 배포**:
   - GitHub Secrets에 `BODOCK_FIREBASE_API_KEY` (`jiwhosboardest` Web API Key)를 등록합니다.
   - `build.yml` / `deploy-web.yml`을 통해 `bodock_class`(웹·Windows·Android·macOS)가 `--dart-define=BODOCK_FIREBASE_API_KEY`가 포함된 상태로 빌드·배포됐는지(및 Web `main.dart.js` 검증 통과 여부) 확인합니다.
   - `bodock_teacher_web`, `hosting/bodock/web-modules/{meal,msgdock}`도 함께 배포합니다.
   - 규칙 강화 전 상태에서는 `?auth=` 첨부 유무와 무관하게 정상 동작하므로 무중단 전환이 가능합니다.
2. **2단계 — 활성 클라이언트 전환 확인**:
   - 현장 교실/교사 기기가 토큰 첨부 버전으로 업데이트되었는지 확인합니다.
3. **3단계 — Firebase RTDB 규칙 배포 (Cloud Shell 수동 실행)**:
   ```bash
   git pull --ff-only
   firebase deploy --only database --project jiwhosboardest
   # (선택) bodock 프로젝트에도 동일 규칙 동기화
   firebase deploy --only database --project bodock
   ```
   > **롤백**: 구버전 앱 호환 이슈 발생 시 직전 커밋의 `database.rules.json`(또는 백업해 둔 `database.jiwhosboardest.json`)으로 복구 후 위 `firebase deploy --only database --project jiwhosboardest`를 재실행하면 즉시 복구됩니다.

---

## 6. Round 4 규칙 강화 반영 내역 (`BDK-R4-01` · PR #302 / `BDK-R4-02` · PR #303)

### 변경 요약
- **BDK-R4-01 (`#302`, `9e53150`) — 교실 숨김 계정(`.bodock.local`) 경로-신원 바인딩**:
  - `eat_calls/$doc_id`, `messages/$school/$class_id/latest`, `meal_calls/$school/latest`, `fcm_tokens/$school/$class_key`, `classrooms/$school`, `class_tasks/$school/$class_id`, `teacher_inbox/$school/$target_key`, `timetable_adjustments/$school/$class_key`, `special_rooms/$school/$room_id/reservations`: `.bodock.local` 계정은 본인 소속 `@<school>.bodock.local` 경로에만 쓰기(및 `fcm_tokens` 읽기) 허용.
  - `school_notices`, `assessments`: `.bodock.local` 계정의 전역 덮어쓰기 차단.
- **BDK-R4-02 (`#303`, `db3cdd1`) — 무인증 `.read: true` 축소**:
  - 인증 필수로 전환: `eat_calls` **루트**, `demo_active_devices`, `meal_votes`, `message_responses/$resp_key`, `message_responses/$resp_key/byClass/$class_key`, `cloud_notes/$room_key`.
  - 인증 필수 + `.bodock.local` 학교 바인딩: `teacher_inbox/$school/$target_key`, `classrooms/$school`.
  - **EatDock `7081508_1_1` 실기 호환 유지**: `eat_calls/$doc_id`는 `.read: true`를 명시적으로 유지.
  - 기존 공개/레거시 읽기 유지: `messages/$school/$class_id/latest`, `meal_calls/$school/latest`, `class_tasks/$school/$class_id`, `school_notices`, `bodock_schools`.

### 수동 배포 순서 (선배포 필수)
1. **클라이언트 선배포 확인**: `BODOCK_FIREBASE_API_KEY`가 주입된 `bodock_class` / `bodock_teacher_web` / `web-modules` 빌드가 현장 기기에 배포·전환되었는지 확인합니다.
   - CI 검증: `deploy-web.yml`의 `Verified BODOCK_FIREBASE_API_KEY is embedded in build/web/main.dart.js.` 로그, `build.yml`의 `build-windows` `--dart-define="BODOCK_FIREBASE_API_KEY=..."` 환경변수 주입 확인.
2. **규칙 백업 후 순차 배포 (`firestore:rules` → `database` 두 프로젝트)**:
   ```bash
   git checkout main && git pull --ff-only origin main
   firebase deploy --only firestore:rules --project bodock
   firebase deploy --only database --project jiwhosboardest
   firebase deploy --only database --project bodock
   ```
3. **롤백**: 이상 발생 시 직전 정상 커밋의 `firestore.rules` / `database.rules.json`(또는 백업 파일)으로 복구 후 위 동일 명령을 재실행합니다.

### 무인증 Read 차단 검증 (`curl` 기대 결과)
```bash
RTDB="https://jiwhosboardest-default-rtdb.firebaseio.com"

# 1) 차단되어야 함 — 기대: HTTP 401 {"error" : "Permission denied"}
curl -s -o /dev/null -w "eat_calls root: %{http_code}\n" "$RTDB/eat_calls.json"
curl -s -o /dev/null -w "demo_active_devices: %{http_code}\n" "$RTDB/demo_active_devices.json"
curl -s -o /dev/null -w "meal_votes: %{http_code}\n" "$RTDB/meal_votes.json"
curl -s -o /dev/null -w "message_responses: %{http_code}\n" "$RTDB/message_responses/test_key.json"
curl -s -o /dev/null -w "teacher_inbox: %{http_code}\n" "$RTDB/teacher_inbox/7081508/1-1.json"
curl -s -o /dev/null -w "cloud_notes: %{http_code}\n" "$RTDB/cloud_notes/room1.json"
curl -s -o /dev/null -w "classrooms: %{http_code}\n" "$RTDB/classrooms/7081508.json"

# 2) 레거시 호환으로 허용되어야 함 — 기대: HTTP 200
curl -s -o /dev/null -w "eat_calls/7081508_1_1: %{http_code}\n" "$RTDB/eat_calls/7081508_1_1.json"
curl -s -o /dev/null -w "messages latest: %{http_code}\n" "$RTDB/messages/7081508/1-1/latest.json"
curl -s -o /dev/null -w "meal_calls latest: %{http_code}\n" "$RTDB/meal_calls/7081508/latest.json"
```
