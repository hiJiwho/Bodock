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
| `eat_calls/{school}_{grade}_{classNum}` | 교실 급식 호출 수신(폴링/SSE)·체크인·응답, 교사 급식 호출 발신 | `.read: true`, `.write`: `schoolCode`+`grade`+`classNum` 보유 또는 기존 `schoolCode` 일치 |
| `meal_calls/{school}/latest` | 교사 급식 호출 최신 미러 (`sys-rtdb`) | `.read: true`, `.write: true`, `.validate`: `schoolCode`(string), `called` |
| `messages/{school}/{classId}/latest` | 교실 알림 메시지 발신·수신 | `.read: true`, `.write: true`, `.validate`: `schoolCode`, `classId`, `text`(<=1000), `sentAt`(number) |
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
