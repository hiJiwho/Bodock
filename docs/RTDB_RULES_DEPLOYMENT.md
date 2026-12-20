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

## 2. Cloud Shell 배포 명령어 (`jiwhosboardest-default-rtdb`)

저장소 루트의 `database.rules.json`은 `jiwhosboardest-default-rtdb`와 `bodock` 양쪽 모두와 하위 호환되도록 구성되어 있습니다. Cloud Shell에서 아래 명령으로 배포하세요.

```bash
# 1) 저장소 최신화
git pull --ff-only

# 2) jiwhosboardest 프로젝트의 기본 RTDB 인스턴스에 database.rules.json 배포
firebase deploy --only database --project jiwhosboardest

# (선택) bodock 프로젝트 RTDB에도 동일 규칙 동기화
firebase deploy --only database --project bodock
```

> Firebase CLI가 `.firebaserc`의 기본 프로젝트(`bodock`)로 먼저 가리킬 수 있으므로 **`--project jiwhosboardest`** 플래그를 반드시 명시하세요. 다중 DB 인스턴스 환경이면 `firebase target:apply database default jiwhosboardest-default-rtdb --project jiwhosboardest` 후 배포할 수 있습니다.
>
> **2026-12-19 Cloud Shell 실배포 참고**: 실제 `jiwhosboardest-default-rtdb` 현행 규칙은 저장소 `database.rules.json`보다 레거시 8키(`demo_active_devices`, `meal_votes`, `assessments`, `school_notices`, `passkey.vaults`/`auto_otp` 등)가 더 관대하게 남아 있어, 기존 레거시 키는 그대로 보존하고 누락된 신규 키만 병합한 병합본(`~/bd-main/database.jiwhosboardest.json`, `firebase.dbrules.json`)을 배포했습니다.

---

## 3. 전수 조사된 RTDB 경로 ↔ `database.rules.json` 매핑

| RTDB 경로 | 주요 사용처 | 읽기/쓰기 규칙 요약 |
|---|---|---|
| `eat_calls/{school}_{grade}_{classNum}` | 교실 급식 호출 수신(폴링/SSE)·체크인·응답, 교사 급식 호출 발신 | `.read: true`, `.write`: `auth != null` + (`schoolCode`+`grade`+`classNum` 보유 또는 기존 `schoolCode` 일치) |
| `meal_calls/{school}/latest` | 교사 급식 호출 최신 미러 (`sys-rtdb`) | `.read: true`, `.write: auth != null`, `.validate`: `schoolCode`(string), `called` |
| `messages/{school}/{classId}/latest` | 교실 알림 메시지 발신·수신 | `.read: true`, `.write: auth != null`, `.validate`: `schoolCode`, `classId`, `text`(<=1000), `sentAt`(number) |
| `class_tasks/{school}/{classId}` | TaskDock 학급 할 일·수행평가 양방향 실시간 공유 (`sys-rtdb` / SSE·폴링) | `.read: true`, `.write: true`, `.validate`: `schoolCode`(string), `classId`(string), `updatedAt`(number) |
| `message_responses/{respKey}` | 교실 알림 확인 응답 | `.read: true`, `.write: true`, `.validate`: `respondedAt`(number) |
| `passkey/sessions/{sid}` | CloudDock QR / OTP 페어링 | `.read: true`, `.write`: 생성/삭제 또는 `waiting -> approved|rejected` 전이 |
| `fcm_tokens/{school}/{grade}-{classNo}` | 숨김 교실 계정 FCM 토큰 등록 | `.read: auth != null`, `.write: auth != null`, `.validate`: `token`, `platform`, `updatedAt` |
| `teacher_inbox/{school}/{targetKey}` | 교사 웹 알림 발송 내역 (`message_screen.dart`) | `.read: true`, `.write: true`, `.validate`: `schoolId`(string), `sentAt`(number) |
| `timetable_adjustments/{school}/{grade}_{classNo}/{slotKey}` | 보강/시간표 변경 (`BodockTimetableAdjustmentService`) | `.read: true`, `.write: true`, `.validate`: `grade`, `classNo`, `weekdayIndex`, `period` 숫자 검증 |
| `special_rooms/{school}/{roomId}/reservations/{id}` | 특별실 예약 (`BodockSpecialRoomService`) | `.read: true`, `.write: true`, `.validate`: `id` 필수 |
| `qr_sessions/{sid}` | `hosting/bdm/index.html` QR 승인 | `.read: true`, `.write`: 최초 생성/삭제, `.validate`: `school`, `expiresAt`(number) |
| `cloud_notes/{roomKey}` | `hosting/bdm/index.html` 클라우드 노트 | `.read: true`, `.write: auth != null` |
| `classrooms/{school}`, `meal_votes/{voteKey}`, `assessments`, `bodock_schools`, `bodock_teachers/{uid}`, `bodock_admins/{uid}` | 기존 규칙 유지 (인증 기반 쓰기 보호) | 기존 보안 규칙 유지 — 추후 클라이언트 `?auth=<idToken>` 첨부 권장 |

---

## 4. 주의 사항 (후속 인증 연동 권장)
- `fcm_tokens`, `classrooms`, `meal_votes`, `assessments`, `cloud_notes`, `bodock_teachers`는 보안상 `auth != null` 규칙을 유지합니다.
- 교실 앱에서 숨김 교실 계정(`BodockClassroomIdentityService.signInOrSignUp`)으로 ID Token을 발급받아 `BodockModuleManager.setClassroomAuthIdToken()`에 주입하면 `fcm_tokens` 등록 및 SSE `?auth=<idToken>` 요청이 인증 규칙을 통과합니다.
---

## 5. 9-2 무인증 쓰기 보호 배포 순서 및 하위 호환성 (`eat_calls` · `meal_calls` · `messages`)

### 인증 방식 선택 이유 (`auth != null` + `?auth=<idToken>`)
- Bo-dock 커널(`bodock_kernel`), 교사 웹 콘솔(`bodock_teacher_web`), 웹 모듈(`web-modules/meal`, `web-modules/msgdock`)은 Firebase 네이티브 SDK가 아닌 순수 HTTP REST(`*.json`)로 RTDB와 통신합니다.
- **App Check**는 플랫폼별 네이티브/reCAPTCHA 증명 및 SDK 연동이 필요하고, **Custom Token**은 별도 백엔드 Admin SDK 서명 서버가 필요합니다.
- 반면 기존 `database.rules.json`의 `fcm_tokens`·`classrooms`·`meal_votes`가 이미 `auth != null`을 사용하며, 커널에 `BodockClassroomIdentityService.signInOrSignUp` + `BodockModuleManager.setClassroomAuthIdToken` 경로가 구현되어 있어 **Firebase Auth ID 토큰(`?auth=<idToken>`)** 이 가장 최소 침습적이고 현실적인 보호 수단입니다.

### 영향 범위 및 하위 호환성 경고
- **쓰기 차단**: `database.rules.json`을 배포하면 `?auth=<idToken>`을 첨부하지 않는 **구버전 0.9.7 앱(Windows/Android/macOS/Web)** 의 `eat_calls`·`meal_calls`·`messages` 쓰기(급식 호출 발송/취소, 쪽지 발송/고정/삭제, 교실 확인 응답, 교실 체크인)가 **HTTP 401(Permission denied)** 로 차단됩니다.
- **읽기 유지**: 세 경로 모두 `.read: true`를 유지하므로 교실 익명 폴링/SSE 수신은 구버전에서도 중단 없이 계속 동작합니다.
- **Firebase 프로젝트 토큰 일치 주의**: 주 RTDB(`jiwhosboardest-default-rtdb`)에 쓰는 Firebase Auth ID 토큰은 반드시 `jiwhosboardest` 프로젝트에서 발급된 토큰이어야 합니다. (`bodock-login.web.app`은 현재 `bodock` 프로젝트 설정 + Google OIDC `credential.idToken`을 반환하므로, `jiwhosboardest` RTDB 쓰기에는 `BodockClassroomIdentityService.signInOrSignUp`에 `jiwhosboardest` Web API Key(`--dart-define=BODOCK_FIREBASE_API_KEY=...`)를 주입하거나 별도 `jiwhosboardest` Firebase Auth 토큰 발급을 연동해야 합니다.)

### 필수 배포 순서 (절대 규칙 먼저 배포 금지)
1. **1단계 — 클라이언트 먼저 배포**:
   - 본 PR 머지 후 `bodock_class`(웹·Windows·Android·macOS), `bodock_teacher_web`, `hosting/bodock/web-modules/{meal,msgdock}`를 먼저 배포합니다.
   - 클라이언트 빌드 시 `--dart-define=BODOCK_FIREBASE_API_KEY=<jiwhosboardest_web_api_key>`를 설정하거나 런타임에서 `setClassroomAuthIdToken` / `TeacherSession.rtdbAuthToken`을 주입합니다.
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
   > **롤백**: 구버전 앱 호환 이슈 발생 시 직전 커밋의 `database.rules.json`으로 체크아웃 후 위 `firebase deploy --only database --project jiwhosboardest`를 재실행하면 즉시 복구됩니다.
