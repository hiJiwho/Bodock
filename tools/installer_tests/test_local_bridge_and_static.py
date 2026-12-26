from __future__ import annotations

import http.client
import json
import os
import re
import socket
import subprocess
import tempfile
import time
import unittest
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
INSTALL_DIR = REPO_ROOT / "hosting" / "install"
INSTALL_SH = INSTALL_DIR / "install.sh"
INSTALL_PS1 = INSTALL_DIR / "install.ps1"
APPS_JSON = INSTALL_DIR / "apps.json"
WIN_LAUNCHER_DIR = REPO_ROOT / "tools" / "windows_installer"
BUILD_YML = REPO_ROOT / ".github" / "workflows" / "build.yml"


def find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def make_fake_macos_zip(zip_path: Path, app_name: str = "Bo-dock.app") -> None:
    with zipfile.ZipFile(zip_path, "w") as zf:
        zf.writestr(f"{app_name}/Contents/Info.plist", "<plist></plist>")
        zf.writestr(f"{app_name}/Contents/MacOS/Bo-dock", "#!/bin/sh\necho ok\n")


class LiveMacBridgeTests(unittest.TestCase):
    def _start_bridge(self, port: int, extra_env: dict[str, str] | None = None) -> subprocess.Popen:
        env = os.environ.copy()
        env["INSTALL_SH_ALLOW_NON_DARWIN"] = "1"
        env["INSTALL_SH_SKIP_XATTR"] = "1"
        env["INSTALL_SH_SKIP_OPEN"] = "1"
        if extra_env:
            env.update(extra_env)

        proc = subprocess.Popen(
            ["bash", str(INSTALL_SH), "--port", str(port)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
        )

        deadline = time.time() + 5.0
        while time.time() < deadline:
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                    return proc
            except OSError:
                if proc.poll() is not None:
                    out, err = proc.communicate()
                    raise RuntimeError(f"install.sh exited early: {out}\n{err}")
                time.sleep(0.05)
        proc.kill()
        raise RuntimeError("Timed out waiting for install.sh bridge to listen")

    def test_bridge_ping_options_security_and_install_lifecycle(self) -> None:
        port = find_free_port()
        with tempfile.TemporaryDirectory() as tmp:
            dest_dir = Path(tmp) / "Applications"
            dest_dir.mkdir()
            fake_zip = Path(tmp) / "bodock-launcher-macos.zip"
            make_fake_macos_zip(fake_zip, "Bo-dock.app")

            proc = self._start_bridge(
                port,
                extra_env={
                    "INSTALL_SH_DEST_DIR": str(dest_dir),
                    "INSTALL_SH_ALLOW_LOCAL_FILE": "1",
                },
            )
            try:
                # 1. GET /ping with allowed Origin
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/ping", headers={"Origin": "https://install.753210.xyz"})
                resp = conn.getresponse()
                body = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(resp.status, 200)
                self.assertEqual(body["status"], "ready")
                self.assertEqual(body["os"], "macos")
                self.assertEqual(resp.getheader("Access-Control-Allow-Origin"), "https://install.753210.xyz")
                self.assertEqual(resp.getheader("Access-Control-Allow-Private-Network"), "true")
                self.assertEqual(resp.getheader("Vary"), "Origin")
                conn.close()

                # 2. OPTIONS preflight with subdomain Origin
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("OPTIONS", "/install", headers={"Origin": "https://macos.bodock.install.753210.xyz"})
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 204)
                self.assertEqual(resp.getheader("Access-Control-Allow-Origin"), "https://macos.bodock.install.753210.xyz")
                self.assertEqual(resp.getheader("Access-Control-Allow-Private-Network"), "true")
                conn.close()

                # 2b. Firebase fallback Origin (https://bodock-install.web.app) allowed
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/ping", headers={"Origin": "https://bodock-install.web.app"})
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 200)
                self.assertEqual(resp.getheader("Access-Control-Allow-Origin"), "https://bodock-install.web.app")
                conn.close()

                # 2c. Spoofed web.app Origin rejected with 403 and NO ACAO
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/ping", headers={"Origin": "https://evil-bodock-install.web.app"})
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 403)
                self.assertIsNone(resp.getheader("Access-Control-Allow-Origin"))
                conn.close()

                # 3. Disallowed Origin rejected with 403 and NO ACAO
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/ping", headers={"Origin": "https://evil-install.753210.xyz"})
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 403)
                self.assertIsNone(resp.getheader("Access-Control-Allow-Origin"))
                conn.close()

                # 4. Disallowed Host header rejected with 403 (DNS rebinding defense)
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/ping", headers={"Host": "evil.com:54321"})
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 403)
                conn.close()

                # 5. POST /install rejects bodock-tools
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                payload = json.dumps({
                    "apps": [{
                        "id": "bodock-tools",
                        "downloadUrl": "https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-tools-macos.zip",
                    }]
                })
                conn.request(
                    "POST",
                    "/install",
                    body=payload,
                    headers={
                        "Content-Type": "application/json",
                        "Origin": "https://install.753210.xyz",
                    },
                )
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 400)
                conn.close()

                # 6. POST /install rejects untrusted download URL
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                payload = json.dumps({
                    "apps": [{
                        "id": "bodock",
                        "downloadUrl": "https://evil.example.com/bodock.zip",
                    }]
                })
                conn.request(
                    "POST",
                    "/install",
                    body=payload,
                    headers={
                        "Content-Type": "application/json",
                        "Origin": "https://install.753210.xyz",
                    },
                )
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 403)
                conn.close()

                # 7. POST /install succeeds with local test zip and triggers auto-shutdown
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                payload = json.dumps({
                    "apps": [{"id": "bodock", "downloadUrl": fake_zip.as_uri()}],
                    "options": {"launchAfterInstall": False},
                })
                conn.request(
                    "POST",
                    "/install",
                    body=payload,
                    headers={
                        "Content-Type": "application/json",
                        "Origin": "https://install.753210.xyz",
                    },
                )
                resp = conn.getresponse()
                body = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(resp.status, 200)
                self.assertEqual(body["status"], "ok")
                self.assertEqual(body["results"][0]["id"], "bodock")
                self.assertEqual(body["results"][0]["bundleName"], "Bo-dock.app")
                self.assertTrue((dest_dir / "Bo-dock.app" / "Contents" / "Info.plist").is_file())
                conn.close()

                # Server should auto-exit cleanly
                ret = proc.wait(timeout=5)
                self.assertEqual(ret, 0)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=3)

    def test_cli_non_interactive_mode_and_zip_slip_rejection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dest_dir = Path(tmp) / "Applications"
            dest_dir.mkdir()
            good_zip = Path(tmp) / "bodock.zip"
            make_fake_macos_zip(good_zip, "Bo-dock.app")

            local_manifest = Path(tmp) / "apps.json"
            local_manifest.write_text(
                json.dumps({
                    "apps": [
                        {
                            "id": "bodock",
                            "platforms": {"macos": {"downloadUrl": good_zip.as_uri()}},
                        }
                    ]
                }),
                encoding="utf-8",
            )

            env = os.environ.copy()
            env.update({
                "INSTALL_SH_ALLOW_NON_DARWIN": "1",
                "INSTALL_SH_ALLOW_LOCAL_FILE": "1",
                "INSTALL_SH_DEST_DIR": str(dest_dir),
                "INSTALL_SH_SKIP_XATTR": "1",
                "INSTALL_SH_SKIP_OPEN": "1",
            })

            res = subprocess.run(
                [
                    "bash",
                    str(INSTALL_SH),
                    "--app",
                    "bodock",
                    "--yes",
                    "--no-launch",
                    "--apps-json",
                    str(local_manifest),
                ],
                capture_output=True,
                text=True,
                env=env,
                check=False,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            self.assertTrue((dest_dir / "Bo-dock.app").is_dir())

            # Zip-slip archive must be rejected
            evil_zip = Path(tmp) / "evil.zip"
            with zipfile.ZipFile(evil_zip, "w") as zf:
                zf.writestr("../../escaped.txt", "pwned")
            local_manifest.write_text(
                json.dumps({
                    "apps": [
                        {
                            "id": "bodock",
                            "platforms": {"macos": {"downloadUrl": evil_zip.as_uri()}},
                        }
                    ]
                }),
                encoding="utf-8",
            )
            res_evil = subprocess.run(
                [
                    "bash",
                    str(INSTALL_SH),
                    "--app",
                    "bodock",
                    "--yes",
                    "--no-launch",
                    "--apps-json",
                    str(local_manifest),
                ],
                capture_output=True,
                text=True,
                env=env,
                check=False,
            )
            self.assertNotEqual(res_evil.returncode, 0)
            self.assertIn("zip_slip", res_evil.stderr)



    def test_origin_denied_returns_403(self) -> None:
        port = find_free_port()
        proc = self._start_bridge(port, extra_env={"INSTALL_SH_DENY_ORIGIN": "1"})
        try:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
            conn.request(
                "GET",
                "/ping",
                headers={
                    "Host": f"127.0.0.1:{port}",
                    "Origin": "https://install.753210.xyz",
                },
            )
            resp = conn.getresponse()
            body = json.loads(resp.read().decode("utf-8"))
            self.assertEqual(resp.status, 403)
            self.assertEqual(body.get("error"), "origin_denied")
            conn.close()
        finally:
            proc.terminate()
            proc.wait(timeout=5)


class StaticContractAndSyntaxTests(unittest.TestCase):
    def test_install_sh_bash_syntax(self) -> None:
        res = subprocess.run(["bash", "-n", str(INSTALL_SH)], capture_output=True, text=True, check=False)
        self.assertEqual(res.returncode, 0, msg=res.stderr)

    def test_install_ps1_static_syntax_and_security_contracts(self) -> None:
        raw = INSTALL_PS1.read_bytes()
        # Must be pure 7-bit ASCII for PS 5.1 BOM-free safety
        self.assertTrue(all(b < 128 for b in raw), "install.ps1 must be pure 7-bit ASCII")
        text = raw.decode("ascii")

        # Balanced braces/parens
        self.assertEqual(text.count("{"), text.count("}"))
        self.assertEqual(text.count("("), text.count(")"))

        # Required contracts
        self.assertIn("http://127.0.0.1:54321/", text)
        self.assertIn("Access-Control-Allow-Private-Network", text)
        self.assertIn("SecurityProtocolType]::Tls12", text)
        self.assertIn("System.Net.HttpListener", text)
        self.assertIn("WScript.Shell", text)
        self.assertIn("LOCALAPPDATA", text)
        self.assertIn("Zip-slip", text)
        self.assertIn("$rawPath -match '(?i)%2e|%2f|%5c'", text)
        self.assertIn("release-assets.githubusercontent.com", text)

        # Forbidden patterns (no wildcard bind, no wildcard ACAO, no admin/registry/service, no bodock-tools)
        self.assertNotIn("http://+:", text)
        self.assertNotIn("http://*:", text)
        self.assertNotIn("0.0.0.0", text)
        self.assertNotIn("Access-Control-Allow-Origin'] = '*'", text)
        self.assertNotIn("#Requires -RunAsAdministrator", text)
        self.assertNotIn("-Verb RunAs", text)
        self.assertNotIn("HKLM", text)
        self.assertNotIn("New-Service", text)
        self.assertNotIn("bodock-tools", text)

        # Fix 5: Reuse $async across WaitOne(1000) timeouts instead of leaking orphaned BeginGetContext handles
        loop_idx = text.index("while (-not $shouldExit -and $listener.IsListening)")
        pre_loop = text[:loop_idx]
        in_loop = text[loop_idx:]
        self.assertIn("$async = $null", pre_loop, "$async = $null must be declared before the listener while loop")
        self.assertRegex(
            in_loop,
            r"if\s*\(\$null\s*-eq\s*\$async\)\s*\{\s*\$async\s*=\s*\$listener\.BeginGetContext\(\$null,\s*\$null\)\s*\}",
        )
        self.assertRegex(
            in_loop,
            r"\$context\s*=\s*\$listener\.EndGetContext\(\$async\)\s*\r?\n\s*\$async\s*=\s*\$null",
        )

    def test_legacy_bodock_installer_ui_thread_and_missing_webview2_exit(self) -> None:
        legacy_cs = (REPO_ROOT / "tools" / "installer" / "BoDockInstaller.cs").read_text(encoding="utf-8")
        # PostJsonToWeb must marshal via InvokeRequired/BeginInvoke BEFORE accessing CoreWebView2
        pj_idx = legacy_cs.index("private void PostJsonToWeb(string json)")
        next_idx = legacy_cs.index("private void OnWebMessageReceived", pj_idx)
        pj_body = legacy_cs[pj_idx:next_idx]
        guard_line = pj_body.index("if (this.IsDisposed) return;")
        action_idx = pj_body.index("Action postOnUiThread")
        invoke_idx = pj_body.index("this.InvokeRequired")
        begin_invoke_idx = pj_body.index("this.BeginInvoke(postOnUiThread)")
        self.assertLess(guard_line, action_idx)
        self.assertLess(action_idx, invoke_idx)
        self.assertLess(invoke_idx, begin_invoke_idx)
        self.assertNotIn("CoreWebView2", pj_body[:action_idx])

        # InitializeWebViewAsync catch must show MessageBox and exit instead of staying black forever
        init_idx = legacy_cs.index("catch (Exception ex)")
        nav_idx = legacy_cs.index("private void NavigateToOnlineSite()", init_idx)
        catch_body = legacy_cs[init_idx:nav_idx]
        self.assertIn("MessageBox.Show(", catch_body)
        self.assertIn("Application.Exit();", catch_body)

    def test_legacy_bodock_installer_qa_b_url_normalization_and_allowlist(self) -> None:
        legacy_cs = (REPO_ROOT / "tools" / "installer" / "BoDockInstaller.cs").read_text(encoding="utf-8")

        canonical_url = "https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip"
        self.assertIn(canonical_url, legacy_cs)

        # IsAllowedDownloadUrl must allow /hiJiwho/Bodock-releases/
        allow_idx = legacy_cs.index("private bool IsAllowedDownloadUrl(string urlString)")
        init_idx = legacy_cs.index("private async Task InitializeWebViewAsync()", allow_idx)
        allow_body = legacy_cs[allow_idx:init_idx]
        self.assertIn("/hiJiwho/Bodock-releases/", allow_body)

        # NormalizeDownloadUrl must redirect Bodock-store + bodock-latest to CanonicalLauncherPackageUrl
        norm_idx = legacy_cs.index("private static string NormalizeDownloadUrl(string urlString)")
        norm_body = legacy_cs[norm_idx:allow_idx]
        self.assertIn("/hiJiwho/Bodock-store/", norm_body)
        self.assertIn("bodock-latest", norm_body)
        self.assertIn("return CanonicalLauncherPackageUrl;", norm_body)

        # HandleDownloadPackage must normalize BEFORE allowlist check and WebRequest.Create, and log normalization
        dl_idx = legacy_cs.index("private void HandleDownloadPackage(string reqId, string url, string fileName)")
        ext_idx = legacy_cs.index("private void HandleExtractAndCopyApp(", dl_idx)
        dl_body = legacy_cs[dl_idx:ext_idx]
        call_norm_idx = dl_body.index("NormalizeDownloadUrl(url)")
        call_allow_idx = dl_body.index("IsAllowedDownloadUrl(resolvedUrl)")
        call_req_idx = dl_body.index("WebRequest.Create(resolvedUrl)")
        self.assertLess(call_norm_idx, call_allow_idx)
        self.assertLess(call_allow_idx, call_req_idx)
        self.assertIn("Trace.WriteLine(", dl_body)

    def test_legacy_bodock_installer_qa_c_shortcut_preservation_and_autostart_dedup(self) -> None:
        legacy_cs = (REPO_ROOT / "tools" / "installer" / "BoDockInstaller.cs").read_text(encoding="utf-8")

        # QA-C: Must inspect existing shortcut TargetPath and avoid overwriting another valid install's Bo-dock.lnk
        self.assertIn('private const string LegacyShortcutName = "Bo-dock (Legacy).lnk";', legacy_cs)
        self.assertIn("private string GetShortcutTargetPath(string shortcutPath)", legacy_cs)
        self.assertIn('"TargetPath", BindingFlags.GetProperty', legacy_cs)
        self.assertIn("private string ResolveNonConflictingShortcutPath(", legacy_cs)

        sc_idx = legacy_cs.index("private void HandleCreateShortcutsAndAutostart(")
        helpers_idx = legacy_cs.index("private static bool PathsEqualNormalized(", sc_idx)
        sc_body = legacy_cs[sc_idx:helpers_idx]
        self.assertIn("ResolveNonConflictingShortcutPath(primaryDesktopLnk, fallbackDesktopLnk, targetExe)", sc_body)
        self.assertIn("ResolveNonConflictingShortcutPath(primaryStartLnk, fallbackStartLnk, targetExe)", sc_body)

        # Autostart dedup (PR #176 alignment): always remove legacy Run\BoDock, never SetValue on LegacyRunRegValueName,
        # use canonical BoDockClass --desktop-takeover, and preserve other valid canonical installs
        self.assertIn('private const string RunRegValueName = "BoDockClass";', legacy_cs)
        self.assertIn('private const string LegacyRunRegValueName = "BoDock";', legacy_cs)
        self.assertIn("runKey.DeleteValue(LegacyRunRegValueName, false);", sc_body)
        self.assertIn('--desktop-takeover', sc_body)
        self.assertNotIn("SetValue(LegacyRunRegValueName", legacy_cs)
        self.assertIn("hasOtherValidCanonicalInstall", sc_body)

        # Uninstall must clean both RunRegValueName (when owned) and LegacyRunRegValueName,
        # and only delete shortcuts owned by _installDir or broken
        uninst_idx = legacy_cs.index("private void HandleUninstallApp(string reqId)")
        sched_idx = legacy_cs.index("private void ScheduleSelfDestruct()", uninst_idx)
        uninst_body = legacy_cs[uninst_idx:sched_idx]
        self.assertIn("runKey.DeleteValue(LegacyRunRegValueName, false);", uninst_body)
        self.assertIn("DeleteShortcutIfOwnedOrBroken(", uninst_body)
        self.assertIn("LegacyShortcutName", uninst_body)

    def test_windows_installer_csharp_contracts(self) -> None:
        csproj = (WIN_LAUNCHER_DIR / "BodockInstaller.csproj").read_text(encoding="utf-8")
        manifest = (WIN_LAUNCHER_DIR / "app.manifest").read_text(encoding="utf-8")
        main_form = (WIN_LAUNCHER_DIR / "MainForm.cs").read_text(encoding="utf-8")
        url_val = (WIN_LAUNCHER_DIR / "UrlValidator.cs").read_text(encoding="utf-8")
        catalog = (WIN_LAUNCHER_DIR / "AppCatalog.cs").read_text(encoding="utf-8")
        engine = (WIN_LAUNCHER_DIR / "InstallEngine.cs").read_text(encoding="utf-8")

        self.assertIn("<TargetFramework>net8.0-windows</TargetFramework>", csproj)
        self.assertIn("<PublishSingleFile>true</PublishSingleFile>", csproj)
        self.assertIn("<SelfContained>true</SelfContained>", csproj)
        self.assertNotIn("<SelfContained>false</SelfContained>", csproj)
        self.assertIn("<RuntimeIdentifier>win-x64</RuntimeIdentifier>", csproj)
        self.assertIn("<IncludeNativeLibrariesForSelfExtract>true</IncludeNativeLibrariesForSelfExtract>", csproj)
        self.assertIn("<EnableCompressionInSingleFile>true</EnableCompressionInSingleFile>", csproj)
        self.assertIn("<PublishTrimmed>false</PublishTrimmed>", csproj)
        self.assertIn("<AssemblyName>BoDock-Install</AssemblyName>", csproj)
        self.assertIn("<AssemblyName>Codock-Install</AssemblyName>", csproj)
        self.assertIn("Microsoft.Web.WebView2", csproj)
        self.assertIn('level="asInvoker"', manifest)

        bootstrapper = (WIN_LAUNCHER_DIR / "WebView2Bootstrapper.cs").read_text(encoding="utf-8")
        self.assertIn("GetAvailableBrowserVersionString", bootstrapper)
        self.assertIn("https://go.microsoft.com/fwlink/p/?LinkId=2124703", bootstrapper)
        self.assertIn("IsAllowedWebView2BootstrapperUrl", bootstrapper)
        self.assertIn("UseShellExecute = true", bootstrapper)

        self.assertIn(" bodock-inst", main_form)
        self.assertIn("https://windows.bodock.install.753210.xyz/", main_form)
        self.assertIn("https://windows.codock.install.753210.xyz/", main_form)
        self.assertIn("WebView2Bootstrapper.IsRuntimeInstalled", main_form)
        self.assertIn("WebView2Bootstrapper.DownloadAndInstallAsync", main_form)
        self.assertIn("ExitGracefully()", main_form)
        self.assertIn("Application.Exit()", main_form)
        self.assertIn("NewWindowRequested", main_form)
        self.assertIn("IsAllowedExternalUrl", main_form)
        self.assertIn("UseShellExecute = true", main_form)
        self.assertIn("WebMessageReceived", main_form)
        self.assertIn("IsAllowedOrigin(core.Source)", main_form)
        self.assertIn("AreHostObjectsAllowed = false", main_form)
        self.assertIn("UiThreadDispatcher.Dispatch(", main_form)
        self.assertIn("PostJsonToWeb(string json)", main_form)
        self.assertIn("AutoScaleMode = AutoScaleMode.Dpi;", main_form)
        self.assertIn("FormBorderStyle = FormBorderStyle.FixedSingle;", main_form)
        self.assertIn("MaximizeBox = false;", main_form)
        self.assertIn("Size = new Size(720, 520);", main_form)
        # PostMessage must not touch _webView.CoreWebView2 before PostJsonToWeb/UiThreadDispatcher
        pm_idx = main_form.index("private void PostMessage(object payload)")
        pjw_idx = main_form.index("internal void PostJsonToWeb(string json)")
        pm_body = main_form[pm_idx:pjw_idx]
        self.assertNotIn("CoreWebView2", pm_body)
        pjw_body = main_form[pjw_idx:]
        self.assertLess(pjw_body.index("invokeRequired: InvokeRequired"), pjw_body.index("CoreWebView2"))

        self.assertIn(r"install\.753210\.xyz", url_val)
        self.assertIn("bodock-install.web.app", url_val)
        self.assertIn("Bodock-releases|Bodock|Codock", url_val)
        self.assertIn("ProcessCleanupHelper.StopAppProcessesAsync", engine)
        self.assertIn("ProcessCleanupHelper.ExtractEntryWithRetry", engine)
        self.assertLess(
            engine.index("ProcessCleanupHelper.StopAppProcessesAsync"),
            engine.index("ExtractZipSafely(zipPath, installDir)"),
        )
        self.assertIn("release-assets.githubusercontent.com", url_val)
        self.assertIn("rawPath.ToLowerInvariant()", url_val)
        self.assertIn("IsAllowedExternalUrl", url_val)
        self.assertIn("IsAllowedWebView2BootstrapperUrl", url_val)
        self.assertIn("IsAllowedVcRedistUrl", url_val)
        vcredist = (WIN_LAUNCHER_DIR / "VcRedistBootstrapper.cs").read_text(encoding="utf-8")
        self.assertIn("https://aka.ms/vs/17/release/vc_redist.x64.exe", vcredist)
        self.assertIn("IsAllowedVcRedistUrl", vcredist)
        self.assertIn("vcruntime140.dll", vcredist)
        self.assertIn("vcruntime140_1.dll", vcredist)
        self.assertIn("msvcp140.dll", vcredist)
        self.assertIn("/install /quiet /norestart", vcredist)
        self.assertIn('Verb = "runas"', vcredist)
        self.assertIn("VcRedistBootstrapper.IsRuntimeInstalled", main_form)
        self.assertIn("VcRedistBootstrapper.DownloadAndInstallAsync", main_form)
        self.assertIn("VcRedistBootstrapper.IsRuntimeInstalled", engine)
        self.assertIn("VcRedistBootstrapper.DownloadAndInstallAsync", engine)
        self.assertIn('["bodock"]', catalog)
        self.assertIn('["codock"]', catalog)
        self.assertNotIn("bodock-tools", catalog)
        self.assertIn("AllowAutoRedirect = false", engine)
        self.assertIn("Zip-slip", engine)

    def test_build_yml_includes_installer_tests_and_install_exe_build(self) -> None:
        yml = BUILD_YML.read_text(encoding="utf-8")
        self.assertIn("test_web_installer.mjs", yml)
        self.assertIn("test_local_bridge_and_static.py", yml)
        self.assertIn("tools/windows_installer/BodockInstaller.csproj", yml)
        self.assertIn("release-assets/Install.exe", yml)
        self.assertIn("--self-contained true", yml)
        self.assertNotIn("--self-contained false", yml)
        self.assertIn("-r win-x64", yml)
        self.assertIn("dotnet publish tools/windows_installer/BodockInstaller.csproj -c Release -r win-x64 --self-contained true", yml)
        deploy_doc = (REPO_ROOT / "docs" / "INSTALLERS_DEPLOY.md").read_text(encoding="utf-8")
        self.assertIn("self-contained", deploy_doc)
        self.assertIn("별도 .NET 런타임", deploy_doc)
        # Ensure existing release assets remain intact
        self.assertIn("bodock-launcher-windows.zip", yml)
        self.assertIn("bodock-launcher-android.apk", yml)
        self.assertIn("dotnet test tools/windows_installer_tests/BodockInstallerTests.csproj", yml)

    def test_install_sh_accepts_release_assets_signed_redirect_url_with_encoded_query(self) -> None:
        script_text = INSTALL_SH.read_text(encoding="utf-8")
        marker = "<<'PYEOF'"
        start = script_text.index(marker) + len(marker)
        end = script_text.index("\nPYEOF", start)
        py_src = script_text[start:end]

        ns: dict[str, object] = {}
        exec(compile(py_src, str(INSTALL_SH), "exec"), ns)
        validate = ns["validate_https_url"]
        install_err = ns["InstallError"]

        signed_url = (
            "https://release-assets.githubusercontent.com/github-production-release-asset/"
            "1491055976/5962579f-d7e9-41da-b1f7-d4ba735b2007"
            "?sp=r&sv=2018-11-09&rsct=application%2Foctet-stream"
            "&sig=pkcDq1G0E2d14hkKzu%2FqtJTq36vr2xKMZAeEk3wGeH4o%3D"
            "&response-content-type=application%2Foctet-stream"
        )
        with self.assertRaises(install_err):
            validate(signed_url)
        self.assertEqual(validate(signed_url, is_redirect=True), signed_url)

        with self.assertRaises(install_err):
            validate("https://release-assets.githubusercontent.com/github-production-release-asset/%2e%2e/secret", is_redirect=True)
        with self.assertRaises(install_err):
            validate("https://release-assets.githubusercontent.com/github-production-release-asset/a%2fb", is_redirect=True)


    def test_csharp_sources_have_no_unrecognized_string_escapes(self) -> None:
        valid_escapes = set("'\"\\0abfnrtvuxU")
        cs_files = sorted((REPO_ROOT / "tools").rglob("*.cs"))
        self.assertGreater(len(cs_files), 0)
        issues: list[str] = []
        for cs_path in cs_files:
            text = cs_path.read_text(encoding="utf-8")
            i, n, line = 0, len(text), 1
            while i < n:
                ch = text[i]
                if ch == "\n":
                    line += 1
                    i += 1
                elif ch == "/" and i + 1 < n and text[i + 1] == "/":
                    while i < n and text[i] != "\n":
                        i += 1
                elif ch == "/" and i + 1 < n and text[i + 1] == "*":
                    i += 2
                    while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                        if text[i] == "\n":
                            line += 1
                        i += 1
                    i += 2
                elif (ch == "@" and i + 1 < n and text[i + 1] == '"') or (
                    i + 2 < n and text[i : i + 3] in ('$@"', '@$"')
                ):
                    i += 3 if text[i : i + 3] in ('$@"', '@$"') else 2
                    while i < n:
                        if text[i] == "\n":
                            line += 1
                        if text[i] == '"':
                            if i + 1 < n and text[i + 1] == '"':
                                i += 2
                                continue
                            i += 1
                            break
                        i += 1
                elif ch == '"':
                    i += 1
                    while i < n and text[i] != '"':
                        if text[i] == "\n":
                            line += 1
                            break
                        if text[i] == "\\" and i + 1 < n:
                            if text[i + 1] not in valid_escapes:
                                issues.append(f"{cs_path.relative_to(REPO_ROOT)}:{line}: \\{text[i + 1]}")
                            i += 2
                            continue
                        i += 1
                    if i < n and text[i] == '"':
                        i += 1
                elif ch == "'":
                    i += 1
                    while i < n and text[i] != "'":
                        if text[i] == "\\":
                            i += 2
                            continue
                        i += 1
                    if i < n:
                        i += 1
                else:
                    i += 1
        self.assertEqual(issues, [], f"Unrecognized C# string escape(s): {issues}")


    def test_install_sh_concurrency_and_download_guards(self):
        sh_text = (INSTALL_DIR / "install.sh").read_text(encoding="utf-8")
        self.assertIn("_CONSENT_LOCK = threading.Lock()", sh_text)
        self.assertIn("_INSTALL_LOCK = threading.Lock()", sh_text)
        self.assertIn("os.replace(tmp_path, cfg_path)", sh_text)
        self.assertIn('error": "install_in_progress"', sh_text)
        self.assertIn("Downloaded archive is empty", sh_text)
        self.assertIn("(http.client.HTTPException, TimeoutError, OSError)", sh_text)

    def test_r42_macos_and_windows_installer_guards(self):
        swift_text = (REPO_ROOT / "tools" / "installer_macos" / "BoDockMacInstaller.swift").read_text(encoding="utf-8")
        self.assertIn("__MACOSX", swift_text)
        self.assertIn("UUID().uuidString", swift_text)
        self.assertIn("bo-dock.app", swift_text)

        cs_text = (REPO_ROOT / "tools" / "installer" / "BoDockInstaller.cs").read_text(encoding="utf-8")
        self.assertIn('"Bo-dock.exe"', cs_text)


    def test_r45_installer_and_runner_rc_identifiers_and_r44_guards(self):
        """R45 static guard: preserve functional identifiers and R44 installer checks."""
        ps1 = (REPO_ROOT / "hosting" / "install" / "install.ps1").read_text(encoding="utf-8")
        self.assertIn("InstallDir  = 'Bo-dock'", ps1)
        self.assertIn("'Bo-dock.exe'", ps1)
        self.assertIn("'bodock_class.exe'", ps1)
        self.assertLess(
            ps1.index("Find-AppExecutable -InstallDir $stageDir"),
            ps1.index("Move-Item -LiteralPath $installDir -Destination $backupDir"),
        )

        cs = (REPO_ROOT / "tools" / "installer" / "BoDockInstaller.cs").read_text(encoding="utf-8")
        self.assertIn('"Bo-dock.exe"', cs)
        self.assertIn("CloseMainWindow()", cs)
        self.assertLess(
            cs.index("ResolveMainExecutable(swapStageDir, variant)"),
            cs.index("Directory.Move(_installDir, swapBackupDir)"),
        )

        swift = (
            REPO_ROOT / "tools" / "installer_macos" / "BoDockMacInstaller.swift"
        ).read_text(encoding="utf-8")
        self.assertIn('"/Applications/Bo-dock.app"', swift)
        self.assertIn(".resolvingSymlinksInPath()", swift)

        rc = (
            REPO_ROOT / "apps" / "bodock_class" / "windows" / "runner" / "Runner.rc"
        ).read_text(encoding="utf-8")
        self.assertIn('VALUE "ProductName", "Bo-dock"', rc)
        self.assertIn('VALUE "OriginalFilename", "Bo-dock.exe"', rc)
        self.assertIn('VALUE "FileDescription", "Bodock"', rc)


if __name__ == "__main__":
    unittest.main()
