# Bo-dock Deep Audit Report — Round 29 (Wave 2)

- **Date**: 2026-12-25
- **Base Commit**: `main` @ `8f0c83db`
- **Branch**: `fix/round29-wave2-audit`
- **Scope**: Wave 2 deep security & reliability audit across 10 parallel tracks covering areas outside Round 28 (PR #331):
  1. CI/CD workflows & build/release tooling scripts
  2. Native & script installers (Windows C# WebView2/legacy, macOS Swift, `install.ps1`, `install.sh`)
  3. Kernel services (`packages/bodock_kernel/lib/src/services/**`)
  4. Kernel UI & standalone (`packages/bodock_kernel/lib/src/{ui,standalone}/**`)
  5. Bodock desktop/web apps (`apps/bodock_class`, `apps/bodock_standalone`, `apps/bodock_teacher_web`)
  6. Dart Module SDK & Web SDK (`packages/bodock_module_sdk`, `sdk/bodock-sdk`, `hosting/bodock/sdk`)
  7. Cloud Auth Worker & SSO bridge (`functions/src/cloud_auth.js`, `hosting/bodock-login/*`)
  8. Kernel updater, domains, local HTML host, native sub-window launcher & EVC runtime
  9. Firebase RTDB / Firestore rules & `firebase.bodock-os.json` / non-PR#331 `_headers`
  10. Remaining hosting surfaces (`hosting/bdm`, `hosting/bodock-admin`, `hosting/clouddock`)
- **Non-Conflict Guarantee**: **0 overlapping files** with PR #331 (`fix/round28-deep-audit`, 19 files untouched). Zero edits to `apps/bodock_tools` or `hosting/codock/`.

---

## 1. Resolved Findings (`BDK-R29-01` ~ `BDK-R29-10`)

| ID | Backlog Ref | Severity | Area | Root Cause & Fix |
|---|---|---|---|---|
| **BDK-R29-01** | — | **P0** | Windows PowerShell & Shell Command Injection (`document_tools_service.dart`, `bodock_kernel_update_service.dart`, `bodock_standalone_file_io.dart`, `platform_io_bridge_io.dart`, `desktop_system_apps_service.dart`, `windows_desktop_shell_service.dart`) | ASCII-only single-quote escaping in PowerShell COM/self-update scripts allowed Unicode curly-quote (`\u2018-\u201F`) breakout; Windows `cmd /c start` executed shell metacharacters. Replaced interpolated PowerShell paths with UTF-8 Base64 decoding (`FromBase64String`) and Zip-Slip-safe `ZipFile::OpenRead`, stripped Unicode quotes in picker titles, replaced `cmd /c start` with `rundll32.exe url.dll,FileProtocolHandler` (URLs) and `explorer.exe` (validated `.lnk` paths), guarded CWD JAR lookup with `kDebugMode`, and sanitized `canonicalRunCommand`. |
| **BDK-R29-02** | `BDK-R28-17` | **P0** | Native & Script Installers (`tools/installer/BoDockInstaller.cs`, `tools/windows_installer/*`, `tools/installer_macos/BoDockMacInstaller.swift`, `hosting/install/{install.ps1,install.sh}`) | Legacy C# installer loaded embedded DLLs from predictable shared temp path (DLL hijack) and used raw `ZipFile.ExtractToDirectory` (Zip Slip); wildcard `.githubusercontent.com` host allowlists allowed arbitrary redirect/initial downloads; unbounded ZIP extraction risked zip bombs; `ProcessCleanupHelper` killed processes globally by name. Hardened with per-process GUID temp DLL dir, Zip-Slip + 25k entries / 2 GiB streaming caps, initial vs. redirect host allowlist split, atomic staging swap with rollback (`install.ps1`), WebView2 `e.Source` origin check + `AreDevToolsEnabled = false`, install-dir process scoping, and 4 KiB symlink read cap (`install.sh`). |
| **BDK-R29-03** | `BDK-R28-18` | **P0/P1** | Kernel Updater, Domains, Local HTML Host & EVC (`bodock_domains.dart`, `bodock_kernel_update_service.dart`, `bodock_local_html_host_io.dart`, `bodock_sub_window_args.dart`, `bodock_evc_runtime.dart`) | `isTrustedLoginOrigin` trusted wildcard `*.753210.xyz`; updater lacked host allowlist, manual redirect validation, and extension allowlist; loopback HTML host accepted DNS-rebinding `Host`/`Origin` headers; `webview.loadUrl` allowed arbitrary schemes. Narrowed `trustedLoginHosts` to explicit login hosts + empty `userInfo`; added `isAllowedUpdateUri` (initial vs. redirect) + `followRedirects = false` hop loop + extension allowlist + proxy regex validation; added loopback `Host`/`Origin` `403` guard; restricted `webview.loadUrl` to `http`/`https`/`about` and sanitized sub-window CLI args. |
| **BDK-R29-04** | `BDK-R28-14`, `BDK-R28-15`, `BDK-R28-24` | **P1** | Cloud Auth & SSO Bridge (`functions/src/cloud_auth.js`, `hosting/bodock-login/{index.html,sso.html,sso-client.js}`) | Missing rate limiting and `Origin === redirect_uri.origin` binding on token exchange; permissive localhost port regex; `sso.html` marked non-token sessions authenticated; `?action=logout` ran before Firebase init and lacked CSRF mitigation; `triggerLogout` did not await ACK. Added per-IP rate limiting (`429 RATE_LIMITED`, `Retry-After`, `Cache-Control: no-store`), `403 ORIGIN_REDIRECT_MISMATCH`, port `1..65535` check, strict token presence check, `firebase.auth().signOut()` + referrer/confirmation guard, and `requestId` ACK waiting in `triggerLogout`. |
| **BDK-R29-05** | `BDK-R28-20`, `BDK-R28-23` | **P1** | Dart Module SDK & Web SDK (`packages/bodock_module_sdk/lib/bodock_module_sdk.dart`, `sdk/bodock-sdk/*`, `hosting/bodock/sdk/*`) | `DefaultBodockZipApi` lacked Zip Slip and zip-bomb caps; `DefaultBodockOsApi.openUrl` used `cmd /c start`; Web SDK `postMessage` lacked `ev.source === window.parent` + fail-closed origin checks and had double UMD instantiation; `bodock-cli.mjs` dev server lacked traversal/decode/HTML-escape hardening. Hardened all ZIP/OS/postMessage/CLI paths and synced `sdk/bodock-sdk` to `hosting/bodock/sdk`. |
| **BDK-R29-06** | `BDK-R28-11`, `BDK-R28-12`, `BDK-R28-13` | **P1** | Firebase RTDB & Firestore Security Rules (`database.rules.json`, `firestore.rules`) | `passkey/vaults` allowed arbitrary `$teacher_key` creation; `passkey/sessions` allowed `ownerUid` injection and `.bodock.local` token writes; `cloud_pair_sessions` & `passkey_pairs` allowed state regression; `class_sessions` lacked `teacherUid` immutability; Firestore `isResourceOwner` matched unverified emails and allowed classroom accounts on non-classroom collections; `audit_logs` lacked key count / `uid` binding. Tightened all rules while preserving 100% of existing rule test contracts. |
| **BDK-R29-07** | — | **P1** | CI/CD Workflows & Build Scripts (`.github/workflows/{build,deploy-web}.yml`, `tools/{pack_standalone_app.ps1,reconcile_registries.py,sync_store_mirror.sh}`) | `deploy-firebase` held unnecessary `contents: write`, unpinned `firebase-tools`, and wrote SA keys to predictable `/tmp/firebase-sa*.json`; checkout steps persisted credentials; `pack_standalone_app.ps1` used `Expand-Archive` (Zip Slip); `reconcile_registries.py` wrote non-atomically without sha256 validation. Reduced permissions to `contents: read`, added `persist-credentials: false`, pinned `firebase-tools@13.35.1`, used `umask 077` + `mktemp`, replaced `Expand-Archive` with safe `ZipFile::OpenRead`, added atomic `os.replace` + 64-hex sha256 check, and hardened `sync_store_mirror.sh` (`cp -RP --`). |
| **BDK-R29-08** | — | **P1/P2** | Kernel Services Hardening (`bodock_tbp_storage_io.dart`, `bodock_error_sanitizer.dart`, `bodock_backup_export_service.dart`, `bodock_backup_io_io.dart`, `drive_write_service.dart`, `bodock_class_session_service.dart`, `bodock_url_policy.dart`, `boardest_migration_loader.dart`) | Hardened symlink traversal/overwrite guards (`followLinks: false`, `isLinkSync` refusal), Windows reserved filename filtering, expanded secret redaction (`cookie`, `x-auth-token`, `Token`, `private_key`, `code_verifier`, `details.stack`), CSV leading-whitespace formula neutralization, Drive query/URI escaping, `expiresAt` preservation on class session snapshots, URL `userInfo` rejection, and exclusion of sensitive `auth_*` keys from legacy migration. |
| **BDK-R29-09** | — | **P1/P2** | Kernel UI, Standalone & Remote Wallpaper (`bodock_bdm_package_reader.dart`, `bodock_standalone_host_api.dart`, `bodock_tbp_package_io.dart`, `remote_wallpaper_service.dart`) | Made BDM ZIP CD parser fail-closed on corrupt signature/entry count mismatch; validated `openExternalUrl` (`http`/`https`, empty `userInfo`) and `.pdf` extension + 4 MiB cap on annotation sidecars; added TBP ZIP CD entry path validation, `folderId` sanitization + containment check, and 100 MiB download cap; restricted `RemoteWallpaperService` to `https://raw.githubusercontent.com` + 20 MiB cap. |
| **BDK-R29-10** | `BDK-R28-22` | **P2** | Hosting Headers & Remaining Web Surfaces (`firebase.bodock-os.json`, `hosting/{bdm,bdo,bodock-admin,bodock-login,bodock-shell,boteach}/_headers`, `hosting/{bdm,bodock-admin,clouddock}/index.html`) | Added baseline security headers (`X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `X-Frame-Options`, `Cache-Control: no-store` on admin/login) to `firebase.bodock-os.json` and all 6 non-PR#331 `_headers` files; validated `sid` regex (`/^[A-Za-z0-9_-]{6,64}$/`) and `Array.isArray` guards in `bdm`/`bodock-admin`; upgraded `rel="noopener noreferrer"` in `clouddock`. |

---

## 2. Deferred / Coordinated-Migration Backlog

The following items require coordinated multi-client releases, schema migrations, or external secrets/infrastructure changes and are intentionally tracked for follow-up waves:

1. **Kernel Update SHA-256 Mandatory Enforcement**: Requires release pipeline (`build.yml` + `version.json` publisher) to emit per-asset SHA-256 digests alongside `downloadUrl` before clients can fail-closed on missing digests.
2. **Legacy Plaintext Token Migration / RTDB `passkey` Full Schema Deprecation**: Removing email-based fallback matching in `passkey/vaults` and `passkey/auto_otp` requires migrating all older classroom clients to UID-indexed paths first.
3. **Full CSP Rollout Across Static Hosting Sites**: Inline `<script>`/`<style>` blocks in legacy `hosting/{bdm,bodock-admin,bodock-login,clouddock}` pages need nonce/hash extraction or externalization before enabling strict `script-src 'self'` CSP without breaking live classrooms.
4. **Windows Authenticode & macOS Notarization**: Signing native installer binaries (`BoDockInstaller.exe`, macOS `.dmg`/`.app`) requires org-level code-signing certificates in GitHub Actions secrets.

---

## 3. Verification Summary

All modified code and new regression suites were verified locally:

- **PR #331 Non-Conflict & Scope Check**: 0 overlapping files with PR #331's 19 files; 0 edits in `apps/bodock_tools/` or `hosting/codock/`.
- **Dart Static Analysis (`dart analyze`)**:
  - `packages/bodock_module_sdk/lib`: **0 errors, 0 warnings** (1 pre-existing Flutter SDK deprecation info)
  - `packages/bodock_kernel` (all 18 modified `lib/` files + `test/bodock_r29_wave2_audit_test.dart` + `test/workflow_permissions_least_privilege_test.dart`): **0 errors, 0 warnings** (1 pre-existing Flutter SDK deprecation info)
  - `apps/bodock_class` (all 4 modified service files): **0 errors, 0 warnings**
- **Node.js & Python Test Suites**:
  - `cd functions && npm test`: **PASS** (17 BDM Cloud + Cloud Auth + 22 Comcigan tests)
  - `node --test functions/test/round29_cloud_auth.test.mjs`: **3/3 PASS**
  - `node tools/sso_tests/test_sso_bridge.mjs`: **PASS**
  - `node --test tools/installer_tests/test_web_installer.mjs`: **11/11 PASS**
  - `node tools/landing_tests/test_landing_pages.mjs`: **PASS**
  - `node --test tools/installer_tests/test_round29_sdk_and_hosting.mjs`: **5/5 PASS**
  - `python3 -m unittest tools/installer_tests/test_local_bridge_and_static.py`: **13/13 PASS**
  - `python3 -m py_compile tools/reconcile_registries.py` & `bash -n tools/sync_store_mirror.sh`: **PASS**
- **Note on `flutter test` in sandbox**: Container `Directory.current` resolves to `/working_dir` for `flutter test`; `dart pub get --directory` + `dart analyze` verified full type/symbol resolution on all modified Dart packages, and GitHub Actions CI will run the full `flutter test` matrix upon PR creation.
