# Bodock Deep Audit — Round 34 (2026-12-25)

- **Repository**: `hiJiwho/Bodock`
- **Base Commit**: `main@1cea66910690d01fb30403cef5e53e1e1b8e54bc` (PR #336, Round 33)
- **Audit Branch**: `fix/round34-deep-audit` (PR #337)
- **Scope**:
  1. Round 33 (48-file) cross-regression verification & fixes (`BDK-R34-01`)
  2. Read-only CI investigation of `Build & Release Bo-dock` runs #566 / #568 and `Build & Deploy Web Sites` run #328 (report only; zero workflow edits)
  3. Unaudited P1/P2 security & reliability hardening across Kernel, Apps, Firebase Functions, Firestore/RTDB Rules, SDK, CLI, Tools, and Installers (`BDK-R34-02` ~ `BDK-R34-10`)
  4. **Wave 2 Deep Bypass & Edge-Case Hardening (`BDK-R34-11`)** + **Before/After Behavioral Proof against `1cea6691`**
  5. Full static analysis, test suites, and Hosting inline `<script>`/`<style>` SHA-256 CSP parity verification
- **Prohibited Files Modified**: `0` (`firebase.json`, `.firebaserc`, `firebase.bodock-os.json`, `hosting/clouddock/_headers`, `.github/workflows/*`, `apps/bodock_tools/`, `hosting/codock/` untouched)

---

## 1. Findings & Fixes (`BDK-R34-01` ~ `BDK-R34-11`)

### `BDK-R34-01` — Round 33 Cross-Regression Fixes (P1)
- **`apps/bodock_class/lib/services/desktop_system_apps_service.dart`**: Restored PowerShell environment variable references accidentally corrupted during R33 error-sanitizer substitution (`${BodockErrorSanitizer.sanitize(e)}nv:ProgramData` / `APPDATA` → `$env:ProgramData` / `$env:APPDATA`), which broke Windows desktop app discovery.
- **`functions/src/comcigan.js`**: Fixed `deobfAll` tail duplication by advancing `pos = cur.length;` before breaking out of the scan loop, and replaced the naive `indexOf(']]')` array terminator with a JSON string-aware bracket-depth scanner supporting an optional trailing semicolon.
- **`tools/web_modules/build_web_module.sh`**: Restored missing newline after `[[ -d "$m" ]] || continue` that previously concatenated the next statement onto the `continue` line.

### `BDK-R34-02` — `netFetch` Redirect, Header-Strip & Deadline Parity (P1)
- **`packages/bodock_kernel/lib/src/syscalls/bodock_syscalls.dart`**: Added `userInfo` URL rejection, manual redirect loop (`followRedirects = false`, max 5 hops, single cumulative deadline, `https` → `http` downgrade block, cross-origin stripping of `authorization`/`cookie`/`proxy-authorization`/`host`, `301`/`302`/`303` `POST` → `GET` conversion stripping entity headers, strict `maxBytes > 0` check), and 10 MiB streaming response byte cap.
- **`packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart` & `packages/bodock_module_sdk/lib/bodock_module_sdk.dart`**: Added `proxy-authorization`/`host` cross-origin header stripping, `POST` → `GET` entity-header stripping on `301`/`302`/`303`, and immediate `TimeoutException` when `remaining <= Duration.zero`.

### `BDK-R34-03` — Kernel Symlink/TOCTOU Guards & Sanitizer Hardening (P1/P2)
- **`packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart`**, **`lib/src/runtime/bodock_cloud_session_signal_io.dart`**, **`lib/src/services/bodock_safe_prefs_io.dart`**, **`lib/src/ui/bodock_tbp_close_diag_io.dart`**: Added `FileSystemEntity.isLinkSync` symlink guards before writes/renames/appends and added 2 MiB log rotation on diagnostic logs.
- **`packages/bodock_kernel/lib/src/services/bodock_error_sanitizer.dart`**: Prevented splitting UTF-16 surrogate pairs at the 16 KiB truncation boundary.
- **`packages/bodock_kernel/lib/src/ui/bodock_pen_dock_file_saver_io.dart` & `lib/src/ui/bodock_tbp_capture_io.dart`**: Prefixed Windows reserved device filenames (`CON`, `PRN`, `AUX`, `NUL`, `COM0`-`COM9`, `LPT0`-`LPT9`, superscripts `¹²³`, space-before-dot `CON .png`), stripped DEL/C1/BiDi override controls, and refused symlink targets before write/rename.

### `BDK-R34-04` — Kernel Services & Native WebView Hardening (P1/P2)
- **`packages/bodock_kernel/lib/src/services/bodock_classroom_identity_service.dart`**: Validated `rtdbBaseUrl` scheme/host, URL-encoded `?key=`, wrapped JSON parsing in `try / on FormatException`, enforced a 1 MiB SSE line/event buffer cap, and sanitized SSE error logs.
- **`packages/bodock_kernel/lib/src/services/drive_write_service.dart`**: Added `try / on FormatException` handling in `ensureFolder`.
- **`packages/bodock_kernel/lib/src/services/document_tools_service.dart`**: Added symlink guard + copy-and-cleanup fallback (with sanitized debug logging) in `saveSidecar`, 16 MiB size cap and symlink skip in `loadSidecar`, absolute `soffice` path resolution, and sanitized error logs.
- **`packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart`**: Sanitized `_lastError` via `BodockErrorSanitizer.sanitize`.

### `BDK-R34-05` — `apps/bodock_class` Hardening (P1/P2)
- **`apps/bodock_class/windows/runner/main.cpp`**: Hardened `Utf8ToWideMain` against invalid lengths, integer overflow, and conversion errors.
- **`apps/bodock_class/lib/services/remote_wallpaper_service.dart`**: Enforced HTTPS port 443 and added symlink guard on local cache writes.
- **`apps/bodock_class/lib/services/workspace_persistence_service.dart` (11 sites) & `lib/screens/home_screen.dart`**: Sanitized raw `$e` log interpolations through `BodockErrorSanitizer.sanitize`.

### `BDK-R34-06` — `apps/bodock_teacher_web` & `apps/bodock_standalone` Hardening (P2)
- **`apps/bodock_teacher_web/lib/screens/meal_call_screen.dart`**: Added `_sendingCall` re-entrancy guard and non-empty `schoolCode` validation before dispatch.
- **`apps/bodock_teacher_web/lib/screens/assessment_notice_screen.dart`**: Sanitized exception logs.
- **`apps/bodock_teacher_web/lib/screens/files_archive_screen.dart`**: Added missing `dispose()` to clean up controllers/subscriptions.
- **`apps/bodock_teacher_web/lib/widgets/student_join_session_dialog.dart`**: Added `_sessionGeneration` stale-response guards across async join transitions.
- **`apps/bodock_teacher_web/lib/models/teacher_console_models.dart`**: Fixed `copyWith` to preserve `officeCode` and `comciganCode`.
- **`apps/bodock_teacher_web/lib/screens/textbook_lookup_screen.dart`**: Enforced `isAllowedCoverUrl` before loading external textbook cover images.
- **`apps/bodock_standalone/lib/src/standalone_web_drop_validation.dart`**: Added strict filename validation (path traversal, Windows ADS `:`, forbidden chars `[<>:"|?*]`, C0/C1/BiDi controls, leading-dot empty stem `.bdm`/`.flutter.bdm`/`.web.bdm`, Windows reserved device names, and length/extension checks) on dropped files.

### `BDK-R34-07` — Firebase Functions Hardening (P1/P2)
- **`functions/src/bdm_cloud.js`**: Added streaming response byte cap, strict non-negative safe-integer `/^\d+$/` `Content-Length` validation (rejecting decimals, hex, scientific notation, negatives), `includeNotes` 512 KiB size cap, and `pageToken` 1,024-char length cap.
- **`functions/src/comcigan.js`**: Set `redirect: 'error'` on upstream fetches and enforced capped byte reads to prevent SSRF redirect bounces and memory exhaustion.
- **`functions/src/cloud_auth.js`**: Rejected `redirect_uri` values containing embedded `username`/`password` credentials, control chars, or backslashes (`[\x00-\x1F\x7F\\]`) before origin matching.

### `BDK-R34-08` — Firestore & Realtime Database Security Rules (P1)
- **`firestore.rules`**:
  - Used crash-safe `request.auth.token.get('email', null) != null` and `request.auth.token.get('email_verified', false) == true` checks when claims may be absent.
  - Enforced `!isClassroomEmail()` and `noPrivilegedFields(request.resource.data)` / `privilegedFieldsUnchanged()` on `user_settings`, `teachers_cloud`, and `cloud_connections`.
  - Closed classroom-email write bypasses on `teachers_cloud/{uid}/{document=**}`, `cloud_connections/{uid}/{document=**}`, and `teacher_lesson_states/{id}`.
  - Added `schoolCodeUnchanged()` guard on `homeroom_notices` updates.
- **`database.rules.json`**: Enforced `newData.child('teacherUid').val() == auth.uid` on initial `class_sessions/.../meta` creation to prevent session spoofing.

### `BDK-R34-09` & `BDK-R34-10` — SDK, CLI, Tools & Installers (P1/P2)
- **`sdk/bodock-sdk/bodock-cli.mjs`** (and byte-identical mirror **`hosting/bodock/sdk/bodock-cli.mjs`**): Hardened path/argument validation, dev-server backslash/ADS `:` & `realpathSync` containment checks, and archive/symlink safety checks.
- **`tools/bodock_cli/bin/bodock.js`**, **`tools/sync_store_mirror.sh`**, **`tools/reconcile_registries.py`**: Hardened shell quoting, dev-server path containment (`\`/`:` rejection, `rel === '..' || rel.startsWith('..' + path.sep)`), and JSON/registry validation.
- **`hosting/install/install.ps1` & `hosting/install/install.sh`**: Hardened download URL/TLS validation, temporary file/symlink handling, and error reporting.

### `BDK-R34-11` — Wave 2 Deep Bypass & Edge-Case Hardening (Follow-up Audit)
A second-pass adversarial audit of all Wave 1 patches closed the following bypasses:
1. **`netFetch` Redirect Protocol Edge Cases (`bodock_syscalls.dart`, `bodock_root_bridge.dart`, `bodock_module_sdk.dart`)**:
   - Case-insensitive `Location` header lookup (handles `Location` / `location` / `LOCATION` from custom HTTP clients).
   - Strictly limited redirect-following status codes to `{301, 302, 303, 307, 308}` so `300`/`304`/`305`/`306` are never erroneously followed.
   - Preserved `HEAD` method on `303` (`candidate.statusCode == 303 && currentMethod != 'HEAD'`) and preserved `POST` + body on `307`/`308`.
   - Rejected control chars (`[\x00-\x1F\x7F]`) in `Location` and caught `FormatException` on malformed relative/absolute `Location` URIs.
   - Expanded cross-origin strip set (`authorization`, `cookie`, `proxy-authorization`, `host`) and `POST → GET` entity-header strip set (`content-type`, `content-length`, `content-encoding`, `content-language`, `content-location`).
   - Rejected `maxBytes <= 0` with `ArgumentError` in `BodockSyscalls.netFetch`.
2. **Filename, ADS, BiDi & Symlink Edge Cases (`bodock_pen_dock_file_saver_io.dart`, `bodock_tbp_capture_io.dart`, `standalone_web_drop_validation.dart`)**:
   - Blocked Windows space-before-dot reserved names (`CON .png`, `CON .flutter.bdm`), `COM0`/`LPT0`, superscript digits (`COM¹`, `LPT²`), ADS (`evil.bdm:hidden.bdm`), C1/DEL/BiDi override controls (`\u202E`), and empty-stem dotfiles (`.bdm`).
   - Added upfront `FileSystemEntity.isLinkSync(target.path)` refusal before file write/rename.
3. **Firestore Rules Subcollection & Lesson-State Bypass (`firestore.rules`)**:
   - Closed `!isClassroomEmail()` write gaps on `teachers_cloud/{uid}/{document=**}`, `cloud_connections/{uid}/{document=**}`, and `teacher_lesson_states/{id}`.
4. **Functions & CLI Strict Parsing (`bdm_cloud.js`, `cloud_auth.js`, `bodock.js`, `bodock-cli.mjs`)**:
   - Enforced strict integer `/^\d+$/` + `Number.isSafeInteger` `Content-Length` parsing (rejects `12.5`, `0x10`, `1e5`).
   - Rejected backslashes and control chars in `redirect_uri`.
   - Rejected `\` and `:` (ADS) in CLI/SDK dev-server URL paths with safe `realpathSync` error handling.

---

## 2. Before/After Behavioral Regression Proof (`1cea6691` vs. Fixed)

Verified in an isolated temporary git worktree checked out at base commit `1cea6691` (cleaned up after verification):

| Test Suite | Base `1cea6691` Result | Post-R34 Result | Key Behavioral Reproductions |
|---|---|---|---|
| `packages/bodock_kernel/test/bodock_r34_deep_audit_test.dart` (9 tests) | **FAIL** (`maxBytes` absent; no reserved-name/symlink refusal) | **9 / 9 PASS** | Live `netFetch` mock HTTP client: `userInfo` rejection, `maxBytes <= 0`, `https→http` downgrade block, cross-origin header strip, mixed-case `Location` + relative resolution, `303 HEAD`, `307`/`308` POST preservation, `304` non-redirect, malformed `Location`, cumulative redirect deadline, UTF-16 surrogate boundary, `TbpCloseDiag` & `saveSidecar` symlink refusal, `CON .png`/BiDi/symlink filename sanitizer |
| `apps/bodock_standalone/test/standalone_r34_drop_validation_test.dart` (2 tests) | **1 / 2 PASS (1 FAIL)** (`"evil.bdm:hidden.bdm"` accepted) | **2 / 2 PASS** | Rejects ADS `:`, `CON.bdm`, `CON .flutter.bdm`, `COM0.bdm`, `LPT¹.bdm`, `.bdm`, BiDi `\u202E`, traversal |
| `functions/test/round34_deep_audit.test.mjs` (4 tests) | **0 / 4 PASS (4 FAIL)** | **4 / 4 PASS** | Live `deobfAll` tail-duplication & `]]` string-literal test, `redirect_uri` creds/backslash/control rejection, `Content-Length` strict integer rejection (`12.5`, `0x10`, `1e5`, `-1`), `firestore.rules` & `database.rules.json` checks |
| `tools/installer_tests/test_round34_deep_audit.mjs` (6 tests) | **1 / 6 PASS (5 FAIL)** (only existing CSP check passed) | **6 / 6 PASS** | Live `validateModuleDir`, live `cmdPack` dangling-symlink refusal, live `cmdDev` invalid-port rejection, CLI/SDK mirror parity, R33 cross-regression guards, full Hosting SHA-256 CSP parity |

Updated 4 legacy static-contract tests (`bdo_widget_hash_and_bdm_json_safety_test.dart`, `bodock_firestore_rules_and_admin_auth_test.dart`, `bodock_r26_deep_audit_test.dart`, `bodock_r29_wave2_audit_test.dart`) to reflect the stricter R34 contracts.

---

## 3. Read-Only CI Investigation (Runs #566, #568, #328)

> **Policy**: Read-only investigation only; zero `.github/workflows/*` files were modified.

| Workflow | Run # | Run ID | Commit | Conclusion | Timing (UTC) | Link |
|---|---|---|---|---|---|---|
| Build & Release Bo-dock (Android, Windows, macOS) | **#566** | `51768221674` | `421c53c1` (PR #335, R32) | `failure` (`build-macos` `cancelled`) | `2026-12-25T10:09:55Z` → `10:33:47Z` | [Run #566](https://github.com/hiJiwho/Bodock/actions/runs/51768221674) |
| Build & Release Bo-dock (Android, Windows, macOS) | **#568** | `51779525864` | `1cea6691` (PR #336, R33) | `failure` (`build-macos` `cancelled`) | `2026-12-25T11:42:00Z` → `12:04:45Z` | [Run #568](https://github.com/hiJiwho/Bodock/actions/runs/51779525864) |
| Build & Deploy Web Sites (Firebase Hosting & Functions) | **#328** | `51779525907` | `1cea6691` (PR #336, R33) | **`success`** | `2026-12-25T11:42:00Z` → `11:45:56Z` | [Run #328](https://github.com/hiJiwho/Bodock/actions/runs/51779525907) |

### Root-Cause Analysis
- **Run #566 (`51768221674`) & Run #568 (`51779525864`) — Identical Infrastructure Failure (NOT a Code/Test Defect)**:
  - In both runs, `analyze`, `build-android`, `build-windows`, `build-standalone-web`, and `publish-latest-release` all completed with `success`.
  - Only `build-macos` failed — specifically `cancelled` before running any step (`steps: []`, `runner_id: 0`, runner label `macos-latest`):
    - Run #566 job `160042178451`: `10:17:22Z` → `10:32:24Z` (15m02s).
    - Run #568 job `160077883890`: `11:48:19Z` → `12:03:21Z` (15m02s).
  - Verbatim GitHub Actions annotations on both jobs:
    - `failure`: `"The job was not acquired by Runner of type hosted even after multiple attempts"`
    - `notice`: `"Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."`
  - **Secondary Impact Observation**: `.github/workflows/build.yml:328` (`publish-latest-release`) does not gate on `needs.build-macos.result == 'success'`, so `v0.9.7`/`latest` was published without macOS artifacts when `build-macos` was cancelled. (Recommended for a separate explicit workflow maintenance PR if desired.)
- **Run #328 (`51779525907`)**: Completed cleanly with `success` (prior Run #327 `51768221615` on `421c53c` also `success`).

---

## 4. Hosting Inline SHA-256 CSP Parity

Verified via `tools/installer_tests/test_round34_deep_audit.mjs` across all 8 production static hosting sites:
- **Inline `<script>` hashes**: **14 / 14** 100% match with `_headers`
- **Inline `<style>` hashes (`bodock-login`)**: **2 / 2** 100% match with `_headers`
- **Stale / orphaned hashes**: **0**

---

## 5. Verification Results (Post-Wave 2)

| Check | Scope | Result |
|---|---|---|
| `dart analyze` | All 6 packages/apps (`bodock_kernel`, `bodock_module_sdk`, `bodock_class`, `bodock_teacher_web`, `bodock_standalone`, `boteach`) | **0 errors, 0 warnings** |
| `flutter test` | `packages/bodock_kernel` | **1,016 / 1,016 PASS** |
| `flutter test` | `packages/bodock_module_sdk` | **2 / 2 PASS** |
| `flutter test` | `apps/bodock_class` | **167 / 167 PASS** |
| `flutter test` | `apps/bodock_teacher_web` | **35 / 35 PASS** |
| `flutter test` | `apps/bodock_standalone` | **30 / 30 PASS** |
| `flutter test` | `apps/boteach` | **5 / 5 PASS** |
| **Flutter Total** | **All 6 packages/apps** | **1,255 / 1,255 PASS** |
| `npm --prefix functions test` | Firebase Functions unit & regression tests | **31 / 31 PASS** |
| Node tests | `tools/installer_tests/*.mjs` + `landing_tests` + `sso_tests` | **41 / 41 PASS** |
| Python `unittest` | `tools/installer_tests/test_local_bridge_and_static.py` | **13 / 13 PASS** |
| Shell & JSON & Mirror checks | `bash -n`, `python3 -m json.tool`, `diff -u sdk/bodock-sdk/bodock-cli.mjs hosting/bodock/sdk/bodock-cli.mjs` | **PASS (0 diff)** |

---

## 6. Residual Observations for Next Round

1. **Native Desktop Installers (`BoDockInstaller.cs`, `BoDockMacInstaller.swift`)**: Redirect hop validation, `ScheduleSelfDestruct` hardening, `ditto` ZIP preflight, and `WinVerifyTrust`/`codesign` verification require native Windows/macOS build hosts to compile and test.
2. **Kernel Archive & Download Hardening**: `bodock_module_manager.dart` (`extractInlineHtmlFromWebBdmBytes` ZIP preflight, loopback OAuth CSRF `state`, `downloadDriveFileToTemp`) and `bodock_tbp_package_io.dart` streaming download cap.
3. **Web Security Headers & Token Transport**: `apps/bodock_class/web/_headers` CSP tightening, `hosting/bdm` & `web-modules` query-parameter token deprecation, and `firebase.json` `_headers` synchronization (tracked since R33 §2).
4. **Release Workflow Gate**: `.github/workflows/build.yml:328` `publish-latest-release` macOS job gate (requires explicit user approval before modifying workflows).
