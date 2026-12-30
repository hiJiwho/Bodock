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

## 2. Security Boundary: In-Container SDK vs. External REST API

Bo-dock separates **sandboxed in-container module execution** from **external teacher-authenticated HTTP APIs** so untrusted `.web.BDM` widgets can never escalate into classroom credentials or Drive tokens:

| Surface | Transport & Entry | Auth & Scope | Permitted Capabilities | Blocked / Out-of-Scope |
|---|---|---|---|---|
| **In-Container JS SDK (`window.BodockSDK` v2.0.0)** | In-app WebView/iframe bridge (`https://bodock.web.app/sdk/bodock-sdk.js`, CORS `Access-Control-Allow-Origin: *`) | Module sandbox (`first` / `second` / `third`); **no OAuth or RTDB token exposed** | `school.getProfile`, `neis.*`, `timetable.*`, module-scoped `kv`/`storage`, `toast`, `theme`, `widget`, `ui` | `auth`, `cloud-core` (`sys-drive`/`sys-cloud`), `class-messaging`, `fs`, `net`, `zip`, `os.launchProcess`, `os.windowOverlay` |
| **BDM Cloud Public REST API (`https://bodock.753210.xyz`)** | External HTTPS JSON/binary REST (Cloudflare Worker, allowlisted CORS + `OPTIONS` preflight) | Caller-supplied `Authorization: Bearer <Google OAuth access_token>` (`drive.appdata` via `bodock-login.web.app`) | Teacher `appDataFolder` file list/meta/download/upload, `.tbp` link listing, `.web.BDM`/`.flutter.BDM` metadata inspection, class-shared file queries | Full Google Drive root access (unless caller explicitly holds `drive.file`), unauthenticated access, cross-teacher Drive access |
| **Firebase RTDB Direct HTTP (`https://jiwhosboardest-default-rtdb.firebaseio.com`)** | Direct Firebase REST / SSE governed by `database.rules.json` | Public `.read` on classroom feeds; Firebase Auth ID token (`?auth=<idToken>`) required on protected writes | Classroom meal calls, class messages, class tasks, timetables, room notices | Unauthenticated writes to `eat_calls`, `meal_calls`, `messages`, `fcm_tokens`, `cloud_notes`, `bodock_teachers` |
| **Comcigan Timetable Proxy (`https://bodock.753210.xyz/api/comcigan/*`)** | Public HTTPS JSON proxy (Firebase Functions v2 `comcigan`, project `jiwhosboardest`, `asia-northeast3` via Hosting rewrite) | Public read-only (no auth) | School search, class/teacher timetable lookup | Any write or user-private data |

---

## 3. In-Container JS SDK (`window.BodockSDK` v2.0.0)
Embedded `.web.BDM` modules load `https://bodock.web.app/sdk/bodock-sdk.js` (served with `Access-Control-Allow-Origin: *`, `Access-Control-Allow-Methods: GET, HEAD, OPTIONS`, `Access-Control-Allow-Headers: Content-Type` on both Firebase Hosting and Firebase Functions Assets) and invoke Bo-dock host APIs through `window.BodockSDK`:

| Namespace | Methods / Properties | Permission Tier |
|---|---|---|
| `BodockSDK` | `version` (`"2.0.0"`), `isNative` | `first`, `second`, `third` |
| `BodockSDK.school` | `getProfile()` | `first`, `second`, `third` |
| `BodockSDK.neis` | `getMeal({ offsetDays?, ymd? })`, `getMonthMeals({ year?, month? })`, `getSchedule({ year?, month? })` | `first`, `second`, `third` |
| `BodockSDK.timetable` | `getToday(options?)`, `getWeek(options?)` | `first`, `second`, `third` |
| `BodockSDK.kv` | `get(key)`, `set(key, value)`, `remove(key)` (module-scoped) | `first`, `second`, `third` |
| `BodockSDK.storage` | `get(key)`, `set(key, value)`, `remove(key)`, `clear()` (module-scoped) | `first`, `second`, `third` |
| `BodockSDK.toast` | `show(message)` | `first`, `second`, `third` |
| `BodockSDK.theme` | `get()` | `first`, `second`, `third` |
| `BodockSDK.widget` | `id`, `isWidgetMode`, `getSize()`, `onResize(listener)`, `openApp(params?)`, `requestRefresh()` | `first`, `second`, `third` |
| `BodockSDK.ui` | `toast(message)`, `close()` (backward-compatible helpers) | `first`, `second`, `third` |

> **Security Boundary (`BodockPermissionGuard`)**: External (`second` / `third`) modules are strictly blocked from `auth`, `cloud-core`, `class-messaging`, `fs`, `net`, `zip`, `os.launchProcess`, and `os.windowOverlay`. To access teacher cloud files from an external web tool, use the **External OAuth Portal** (Section 4) and the **BDM Cloud Public REST API** (Section 5) instead of `window.BodockSDK`.

---

## 4. External OAuth Portal (`https://bodock-login.web.app`)
External web apps (such as Codock or standalone HTML modules) authenticate via `bodock-login.web.app` (external alias `login.bodock.753210.xyz`):

```text
https://bodock-login.web.app/?role=teacher&target=web&redirect=<encoded_return_url>[&app=codock&scope=drive.appdata]
```

- Default Bo-dock flows request `drive.file` + `drive.appdata`.
- Codock (`app=codock` or `scope=drive.appdata`) requests **`https://www.googleapis.com/auth/drive.appdata` only**, keeping project files invisible in the user's regular Google Drive.

---

## 5. BDM Cloud Public REST API (`https://bodock.753210.xyz`)

Base URL constant: `BodockDomains.bdmCloudApiBaseUrl` (`https://bodock.753210.xyz`), implemented by Cloudflare Worker `functions/src/bdm_cloud.js/src/index.js` (`bodock-bdm-cloud-api`).

### 5.1 Authentication
- Every `/api/bdm-cloud/*` endpoint (except `/health` and `/api/bdm-cloud/health`) requires a teacher Google OAuth access token obtained from `https://bodock-login.web.app` with at least the `https://www.googleapis.com/auth/drive.appdata` scope:
  ```http
  Authorization: Bearer <google_oauth_access_token>
  ```
- The worker is **stateless**: it never persists teacher tokens and forwards the caller's Bearer token directly to Google Drive v3 APIs scoped to `appDataFolder` by default.

### 5.2 Endpoints

| Method | Path | Auth | Description |
|---|---|---|---|
| `GET` | `/health` (alias `/api/bdm-cloud/health`) | None | Service health & API version check |
| `GET` | `/api/bdm-cloud/files` | Bearer | List files in teacher `appDataFolder` (includes `.tbp` URLs and `.web.BDM`/`.flutter.BDM` metadata) |
| `GET` | `/api/bdm-cloud/files/:id` | Bearer | Fetch file metadata (`?alt=meta`, default) or stream/download file bytes (`?alt=media` / `?download=1&filename=...`) |
| `POST` | `/api/bdm-cloud/files` | Bearer | Upload a file into `appDataFolder` via `application/json` (UTF-8/Base64) or `multipart/form-data` (max 10 MiB) |
| `GET` | `/api/bdm-cloud/tbp-links` | Bearer | List `.tbp` (TextbookPro) link descriptors (`bodock.tbp.v1`) with resolved target URLs |
| `GET` | `/api/bdm-cloud/classes/:school/:classId/shared` | Bearer | List class-shared files tagged with `appProperties.bodockSchool` & `appProperties.bodockClassId` (optional `?includeNotes=1` RTDB merge) |

### 5.3 Request & Response Schemas

#### `GET /api/bdm-cloud/files`
- **Query parameters**:
  - `space` (`appDataFolder` | `drive`, default `appDataFolder`)
  - `kind` (`all` | `tbp` | `bdm` | `bdm-web` | `bdm-flutter` | `bdm-sys` | `document` | `other`, default `all`)
  - `q` (optional filename substring filter)
  - `pageSize` (integer `1..100`, default `50`)
  - `pageToken` (optional Google Drive pagination cursor)
- **Response (`200 OK`)**:
  ```json
  {
    "ok": true,
    "space": "appDataFolder",
    "count": 2,
    "nextPageToken": null,
    "files": [
      {
        "id": "1AbCdEfGhIjKlMnOp",
        "name": "중학_수학_1.tbp",
        "mimeType": "application/vnd.bodock.tbp",
        "size": 142,
        "modifiedTime": "2026-12-20T08:00:00.000Z",
        "createdTime": "2026-12-20T07:55:00.000Z",
        "space": "appDataFolder",
        "kind": "tbp",
        "tbpUrl": "https://textbook.example.edu/math1",
        "tbp": {
          "schema": "bodock.tbp.v1",
          "title": "중학 수학 1",
          "url": "https://textbook.example.edu/math1",
          "pageTurnMode": "double"
        }
      },
      {
        "id": "2QrStUvWxYz",
        "name": "quiz-timer.web.BDM",
        "mimeType": "application/octet-stream",
        "size": 20480,
        "modifiedTime": "2026-12-20T07:00:00.000Z",
        "createdTime": "2026-12-20T07:00:00.000Z",
        "space": "appDataFolder",
        "kind": "bdm-web",
        "bdmMeta": {
          "packageKind": "web",
          "extension": ".web.BDM",
          "tier": "third",
          "moduleId": "quiz-timer",
          "version": "1.2.0"
        }
      }
    ]
  }
  ```

#### `GET /api/bdm-cloud/files/:id`
- `?alt=meta` (default): returns `{ "ok": true, "file": { ... } }` (`200 OK`).
- `?alt=media`: returns raw binary/text response body with original `Content-Type` and CORS headers.
- `?alt=media&download=1&filename=lesson.pdf`: adds `Content-Disposition: attachment; filename="lesson.pdf"`.

#### `POST /api/bdm-cloud/files`
- **Option A (`Content-Type: application/json`)**:
  ```json
  {
    "name": "중학_수학_1.tbp",
    "mimeType": "application/vnd.bodock.tbp",
    "encoding": "utf8",
    "content": "{\"schema\":\"bodock.tbp.v1\",\"title\":\"중학 수학 1\",\"url\":\"https://textbook.example.edu/math1\"}",
    "description": "https://textbook.example.edu/math1",
    "appProperties": {
      "bodockSchool": "yangdong_ms",
      "bodockClassId": "2-3"
    }
  }
  ```
  - Use `"encoding": "base64"` for binary files (`.pdf`, `.web.BDM`, `.flutter.BDM`).
- **Option B (`Content-Type: multipart/form-data`)**: fields `file` (required File/Blob), `name` (optional), `mimeType` (optional), `description` (optional), `appProperties` (optional JSON object string).
- **Response (`201 Created`)**: `{ "ok": true, "file": { ... } }`.

#### `GET /api/bdm-cloud/tbp-links`
- Lists `.tbp` files from `appDataFolder`, resolving target URLs from `appProperties.tbpUrl`, `description`, or `alt=media` (`bodock.tbp.v1` JSON; set `?resolveMedia=false` to skip media reads).
- **Response (`200 OK`)**:
  ```json
  {
    "ok": true,
    "count": 1,
    "links": [
      {
        "id": "1AbCdEfGhIjKlMnOp",
        "fileName": "중학_수학_1.tbp",
        "title": "중학 수학 1",
        "url": "https://textbook.example.edu/math1",
        "pageTurnMode": "double",
        "modifiedTime": "2026-12-20T08:00:00.000Z",
        "space": "appDataFolder"
      }
    ]
  }
  ```

#### `GET /api/bdm-cloud/classes/:school/:classId/shared`
- Queries `appDataFolder` for files with `appProperties.bodockSchool == <school>` (lowercased) and `appProperties.bodockClassId == <classId>`.
- Optional `?includeNotes=1` merges read-only classroom notes from RTDB `cloud_notes/{school}_{classId}.json`.
- **Response (`200 OK`)**:
  ```json
  {
    "ok": true,
    "school": "yangdong_ms",
    "classId": "2-3",
    "count": 1,
    "files": [ { "id": "shared_1", "name": "2단원_활동지.pdf", "kind": "document" } ],
    "notes": []
  }
  ```

### 5.4 Standard Error JSON
All error responses follow a uniform envelope (with CORS headers preserved for allowed origins):
```json
{
  "ok": false,
  "error": {
    "code": "UNAUTHORIZED",
    "message": "Missing or invalid Authorization: Bearer <token> header.",
    "status": 401
  }
}
```

| HTTP Status | `error.code` | Cause |
|---|---|---|
| `400` | `BAD_REQUEST` | Invalid path/query parameter, file ID, JSON/multipart body, or encoding |
| `401` | `UNAUTHORIZED` | Missing/malformed Bearer token or expired Google OAuth token |
| `403` | `FORBIDDEN` | Google Drive rejected access (missing `drive.appdata` scope) |
| `404` | `NOT_FOUND` | Unknown API route or Drive file ID not found |
| `405` | `METHOD_NOT_ALLOWED` | Unsupported HTTP method on route |
| `413` | `PAYLOAD_TOO_LARGE` | Upload exceeds 10 MiB limit |
| `502` | `UPSTREAM_ERROR` | Google Drive or upstream network failure |

### 5.5 CORS Policy
- **Allowed Origins** (default, overridable via Worker env var `ALLOWED_ORIGINS`):
  - Canonical Firebase Hosting: `https://bodock.web.app`, `https://bodock-class-753210.web.app`, `https://bodock-login.web.app`, `https://bodock-teacher.web.app`, `https://clouddock.web.app`, `https://bdo.web.app`, `https://bdm.web.app`
  - Custom aliases & Codock: `https://bodock.753210.xyz`, `https://fast.bodock.753210.xyz`, `https://teach.753210.xyz`, `https://login.bodock.753210.xyz`, `https://bdm.753210.xyz`, `https://codock.753210.xyz`, `https://edit.codock.753210.xyz`
  - Local development: `http://localhost[:port]`, `http://127.0.0.1[:port]`, `http://127.0.0.2[:port]`
- **Allowed Methods**: `GET, POST, OPTIONS`
- **Allowed Headers**: `Authorization, Content-Type, X-Bodock-Client`
- **Exposed Headers**: `Content-Disposition, Content-Type, X-Bodock-Api-Version`
- **Preflight (`OPTIONS`)**: Returns `204 No Content` with `Access-Control-Max-Age: 86400` and `Vary: Origin`. Disallowed origins do not receive `Access-Control-Allow-Origin`.

### 5.6 Examples (`curl` & Browser JS)

```bash
# 1. List teacher appDataFolder files
curl -sS "https://bodock.753210.xyz/api/bdm-cloud/files?kind=all&pageSize=20" \
  -H "Authorization: Bearer ${GOOGLE_ACCESS_TOKEN}"

# 2. Upload a TBP link tagged for class 2-3
curl -sS -X POST "https://bodock.753210.xyz/api/bdm-cloud/files" \
  -H "Authorization: Bearer ${GOOGLE_ACCESS_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "중학_수학_1.tbp",
    "mimeType": "application/vnd.bodock.tbp",
    "content": "{\"schema\":\"bodock.tbp.v1\",\"title\":\"중학 수학 1\",\"url\":\"https://textbook.example.edu/math1\"}",
    "appProperties": { "bodockSchool": "yangdong_ms", "bodockClassId": "2-3" }
  }'

# 3. Download raw file bytes
curl -sSL "https://bodock.753210.xyz/api/bdm-cloud/files/${FILE_ID}?alt=media&download=1" \
  -H "Authorization: Bearer ${GOOGLE_ACCESS_TOKEN}" -o downloaded.bin
```

```javascript
// Browser fetch from an allowlisted origin (triggers OPTIONS preflight automatically)
const token = sessionStorage.getItem('bodock_teacher_access_token');
const res = await fetch('https://bodock.753210.xyz/api/bdm-cloud/tbp-links', {
  headers: { Authorization: `Bearer ${token}` },
});
const data = await res.json();
if (!data.ok) {
  throw new Error(`${data.error.code}: ${data.error.message}`);
}
console.log(data.links);
```

### 5.7 Deployment & Cloudflare Dashboard Requirements
- `.github/workflows/deploy-web.yml` runs `node test_bdm_cloud.mjs`, publishes `functions/src/bdm_cloud.js` into the `web-dist` branch for token-free Firebase Functions Git Integration, and runs `wrangler deploy` if `CLOUDFLARE_API_TOKEN` is configured.
- **One-time Cloudflare Dashboard setup** (when activating live routing for the first time):
  1. Create Worker `bodock-bdm-cloud-api` linked to `hiJiwho/Bodock` branch `web-dist` with root directory `functions/src/bdm_cloud.js` (or deploy via `wrangler deploy`).
  2. Bind Custom Domain `cloud.bodock.753210.xyz` in **Workers & Pages -> Settings -> Domains & Routes**.
  3. No secrets are required. Optionally set `ALLOWED_ORIGINS` or `RTDB_BASE_URL` as plain environment variables if overriding defaults.

---

## 6. Direct HTTP / Firebase RTDB Contracts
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

## 7. External Proxy & Open APIs
- **Timetable Proxy (`https://bodock.753210.xyz/api/comcigan/*`)** — Firebase Functions v2 `comcigan` (project `jiwhosboardest`, region `asia-northeast3`) exposed through the Firebase Hosting `/api/comcigan/**` rewrite. Public `GET`/`HEAD`/`OPTIONS`, CORS `*`; upstream failures return HTTP 200 fallback JSON (`{ok:true,fallback:true,degraded:true}`), and rate limiting returns `429`. Legacy `comcigan.753210.xyz` Cloudflare Worker is retired (DNS NXDOMAIN).
  - `GET /api/comcigan/by-neis?office=<office>&neisCode=<code>&grade=<g>&class=<c>`
  - `GET /api/comcigan/by-school?region=<region>&school=<name>&grade=<g>&class=<c>`
  - `GET /api/comcigan/by-teacher?region=<region>&school=<name>&teacher=<name>` (or `?code=<comciganCode>&teacher=<name>`)
  - `GET /api/comcigan/timetable?code=<comciganCode>&grade=<g>&class=<c>`
  - `GET /api/comcigan/search?school=<name>`
  - `GET /api/comcigan/lookup?code=<comciganCode>&offset=<weekOffset>`
- **NEIS Open API**: `GET https://open.neis.go.kr/hub/mealServiceDietInfo`
