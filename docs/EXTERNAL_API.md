# Bo-dock External API & Module Routing Specification (v0.9.7)

This document defines the official external API surface for third-party web apps, Codock-built modules, and standalone HTML web tools integrating with Bo-dock.

---

## 1. Architecture Principles
1. **Bo-dock App / Web Shell (`bodock-class-753210.web.app`, alias `fast.bodock.753210.xyz`)**: Runs modules inside Flutter (`BodockIntegratedModuleView` / `BodockEvcRuntime`). Classroom mode is Flutter-only.
2. **Direct Module Links (`*.mod.bodock.753210.xyz`, `{app}.first.mod.bodock.753210.xyz`)**:
   - **Meal / MealCall (`meal`, `eat`, `eatdock`, `meal-call`, `mealcalldock`)**: Served directly as a standalone HTML web app at `https://bodock.web.app/web-modules/meal/` (alias `bodock.753210.xyz`).
   - **MsgDock (`class-msg`, `msgdock`)**: Served directly as a standalone HTML web app at `https://bodock.web.app/web-modules/msgdock/` (alias `bodock.753210.xyz`).
   - **General Modules (`clock`, `timetable`, `taskdock`, `pendock`, `cloud`, etc.)**: Redirected (`302`) to `https://bodock-class-753210.web.app/?module=<id>`.
3. **OOBE**: Implemented **exclusively in Flutter native** (`BodockOobeFallback`). No external `oobe.sys.mod.bodock.753210.xyz` probe or iframe is used.
4. **System Modules**: Implemented as **pure Dart / L0 Syscall APIs only** (`BodockSyscalls` + `BodockRootBridge`), with no external `*.sys.mod.bodock.753210.xyz` web/iframe pages.

---

## 2. In-Container JS SDK (`window.BodockSDK` v2.0.0)
Embedded `.web.BDM` modules load `https://bodock.web.app/sdk/bodock-sdk.js` and invoke Bo-dock host APIs through `window.BodockSDK`:

| Namespace | Methods / Properties | Permission Tier |
|---|---|---|
| `BodockSDK` | `version` (`"2.0.0"`), `isNative` | `first`, `second`, `third` |
| `BodockSDK.school` | `getProfile()` | `first`, `second`, `third` |
| `BodockSDK.neis` | `getMeal(options?)`, `getMonthMeals(options?)`, `getSchedule(options?)` | `first`, `second`, `third` |
| `BodockSDK.timetable` | `getToday(options?)`, `getWeek(options?)` | `first`, `second`, `third` |
| `BodockSDK.kv` | `get(key)`, `set(key, value)`, `remove(key)` (module-scoped) | `first`, `second`, `third` |
| `BodockSDK.storage` | `get(key)`, `set(key, value)`, `remove(key)`, `clear()` (module-scoped) | `first`, `second`, `third` |
| `BodockSDK.toast` | `show(message)` | `first`, `second`, `third` |
| `BodockSDK.theme` | `get()` | `first`, `second`, `third` |
| `BodockSDK.widget` | `id`, `isWidgetMode`, `getSize()`, `onResize(listener)`, `openApp(params?)`, `requestRefresh()` | `first`, `second`, `third` |
| `BodockSDK.ui` | `toast(message)`, `close()` (backward-compatible helpers) | `first`, `second`, `third` |

> **Security Boundary (`BodockPermissionGuard`)**: External (`second` / `third`) modules are strictly blocked from `auth`, `cloud-core`, `class-messaging`, `fs`, `net`, `zip`, `os.launchProcess`, and `os.windowOverlay`.

---

## 3. External OAuth Portal (`https://bodock-login.web.app`)
External web apps (such as Codock or standalone HTML modules) authenticate via `bodock-login.web.app` (external alias `login.bodock.753210.xyz`):

```text
https://bodock-login.web.app/?role=teacher&target=web&redirect=<encoded_return_url>[&app=codock&scope=drive.appdata]
```

- Default Bo-dock flows request `drive.file` + `drive.appdata`.
- Codock (`app=codock` or `scope=drive.appdata`) requests **`https://www.googleapis.com/auth/drive.appdata` only**, keeping project files invisible in the user's regular Google Drive.

---

## 4. Direct HTTP / Firebase RTDB Contracts
External authorized clients communicate with Bo-dock classroom devices via Firebase RTDB (`https://jiwhosboardest-default-rtdb.firebaseio.com`, defined by `kBodockDefaultRtdbBaseUrl` in `packages/bodock_kernel/lib/src/runtime/bodock_rtdb_config.dart` and governed by `database.rules.json`):

- **Meal Call (`PATCH /eat_calls/{schoolCode}_{grade}_{classNum}.json`)**:
  - **Rules (`database.rules.json`)**: `.read: true`; `.write` requires `auth != null` (Firebase Auth ID token via `?auth=<idToken>`) plus `schoolCode`, `grade`, `classNum` (or matching existing `schoolCode` / delete); `.validate` requires `schoolCode` (`string`).
  - **Dispatch (`sendMealCall`)**:
    ```json
    {
      "schoolCode": "yangdong_ms",
      "grade": 1,
      "classNum": 1,
      "classNo": 1,
      "called": true,
      "cancelled": false,
      "mealMessage": "급식실로 이동해 주세요!",
      "lastCalledAt": 1766113200000,
      "calledAt": 1766113200000,
      "calledBy": "교사"
    }
    ```
  - **Cancel / Recall (`cancelMealCall`)** — reuses `eat_calls/{schoolCode}_{grade}_{classNum}.json` and existing RTDB write validation rules (`schoolCode`, `grade`, `classNum`). Classroom SSE and polling listeners immediately retract matching active banners and alert history entries when `called: false` or `cancelled: true` arrives:
    ```json
    {
      "schoolCode": "yangdong_ms",
      "grade": 1,
      "classNum": 1,
      "classNo": 1,
      "called": false,
      "cancelled": true,
      "cancelledAt": 1766113260000,
      "cancelledBy": "교사",
      "mealMessage": ""
    }
    ```
  - **School-wide / Legacy Meal Call (`PATCH /meal_calls/{schoolCode}/latest.json`)**: Used when `targetClass` is `"ALL"` without a specific `grade`/`classNum`. `.read: true`, `.write: auth != null`; validated with required `schoolCode` (`string`) and `called`.
- **Class Message (`PUT /messages/{schoolCode}/{targetClass}/latest.json`, `targetClass` = `"{grade}-{classNum}"` or `"ALL"`)**:
  - **Rules (`database.rules.json`)**: `.read: true`, `.write: auth != null` (Firebase Auth ID token via `?auth=<idToken>`); `.validate` requires `schoolCode` (`string`), `classId`, `text` (`string`, `<= 1000` chars), and `sentAt` (`number`). `PATCH` is used for pin updates (`updateClassMessagePin`), and `DELETE` removes the latest banner (`deleteClassMessage`).
  ```json
  {
    "id": "msg_1766113200000",
    "messageId": "msg_1766113200000",
    "schoolCode": "yangdong_ms",
    "classId": "1-1",
    "title": "[긴급] 선생님 메시지",
    "body": "4교시 체육관으로 집합하세요",
    "text": "4교시 체육관으로 집합하세요",
    "message": "4교시 체육관으로 집합하세요",
    "from": "교사",
    "sender": "교사",
    "priority": "긴급",
    "urgent": true,
    "pinned": true,
    "grade": 1,
    "classNum": 1,
    "sentAt": 1766113200000
  }
  ```
- **Class Tasks / TaskDock (`PUT /class_tasks/{schoolCode}/{classId}.json`, `classId` = `"{grade}-{classNum}"`)**:
  - Shared classroom to-do / assessment list synced bidirectionally between teacher and classroom/student clients via SSE + 6s polling fallback with automatic local KV fallback & lossless merge (`BodockClassTaskSync`).
  - **Rules (`database.rules.json`)**: `.read: true`, `.write: true`; `.validate` requires `schoolCode` (`string`, normalized lowercase), `classId` (`string`), and `updatedAt` (`number`). `tombstones` is optional and omitted when empty.
  ```json
  {
    "schoolCode": "yangdong_ms",
    "classId": "2-3",
    "updatedAt": 1766113200000,
    "updatedBy": "teacher",
    "items": {
      "task-1766113200000": {
        "id": "task-1766113200000",
        "subject": "수학",
        "title": "함수 단원 수행평가",
        "dday": "D-2",
        "dueDate": "2026-12-22",
        "priority": "높음",
        "done": false,
        "updatedAt": 1766113200000
      }
    },
    "tombstones": {
      "task-1766113100000": 1766113150000
    }
  }
  ```

### Other Active RTDB Paths (`database.rules.json`)
All paths below live under `https://jiwhosboardest-default-rtdb.firebaseio.com` (default root `.read: false`, `.write: false`):

| RTDB Path | Required Validation Fields | Access Rule (Current) |
|---|---|---|
| `message_responses/{respKey}` | `respondedAt` (`number`) | `.read: true`, `.write: true` |
| `teacher_inbox/{school}/{targetKey}/{msgKey}` | `schoolId` (`string`), `sentAt` (`number`) | `.read: true`, `.write: true` |
| `timetable_adjustments/{school}/{classKey}/{slotKey}` | `grade`, `classNo`, `weekdayIndex`, `period` (`number`) | `.read: true`, `.write: true` |
| `special_rooms/{school}/{roomId}/reservations/{reservationId}` | `id` | `.read: true`, `.write: true` |
| `qr_sessions/{sessionId}` | `school`, `expiresAt` (`number`) | `.read: true`, create/delete only |
| `passkey/sessions/{sessionId}` | `status` (`string`) | `.read: true`, state-transition write |
| `fcm_tokens/{school}/{classKey}` | `token` (`string`), `platform` (`string`), `updatedAt` (`number`) | `auth != null` |
| `classrooms/{school}`, `meal_votes/{voteKey}`, `cloud_notes/{roomKey}`, `school_notices` | — | `.read: true`, `.write: auth != null` |
| `assessments`, `passkey/vaults/{teacherKey}`, `passkey/auto_otp/{token}` | — | `auth != null` |

---

## 5. External Proxy & Open APIs
- **Timetable Proxy (`https://comcigan.753210.xyz`)**:
  - `GET /api/comcigan/by-neis?office=<office>&neisCode=<code>&grade=<g>&class=<c>`
  - `GET /api/comcigan/by-school?region=<region>&school=<name>&grade=<g>&class=<c>`
  - `GET /api/comcigan/by-teacher?region=<region>&school=<name>&teacher=<name>` (or `?code=<comciganCode>&teacher=<name>`)
  - `GET /api/comcigan/timetable?code=<comciganCode>&grade=<g>&class=<c>`
  - `GET /api/comcigan/search?school=<name>`
  - `GET /api/comcigan/lookup?code=<comciganCode>&offset=<weekOffset>`
- **NEIS Open API**: `GET https://open.neis.go.kr/hub/mealServiceDietInfo`
