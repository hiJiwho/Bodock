import json
import os
import shutil
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.request
from pathlib import Path

INSTALL_DIR = Path(__file__).resolve().parent.parent
UNINSTALL_SH = INSTALL_DIR / "uninstall.sh"
INSTALL_SH = INSTALL_DIR / "install.sh"
UNINSTALL_PS1 = INSTALL_DIR / "uninstall.ps1"
INSTALL_PS1 = INSTALL_DIR / "install.ps1"


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class TestUninstallCliAndBridge(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bodock-uninstall-test-"))
        self.fake_root = self.tmp / "root"
        self.fake_home = self.tmp / "home"
        (self.fake_root / "Applications" / "Bo-dock.app" / "Contents").mkdir(parents=True)
        (self.fake_root / "Applications" / "Bo-dock.app" / "Contents" / "Info.plist").write_text("bodock", encoding="utf-8")
        (self.fake_home / "Applications" / "Codock Studio.app" / "Contents").mkdir(parents=True)
        (self.fake_home / "Applications" / "Codock Studio.app" / "Contents" / "Info.plist").write_text("codock", encoding="utf-8")
        (self.fake_home / ".config" / "bodock-installer").mkdir(parents=True)
        (self.fake_home / ".config" / "bodock-installer" / "trusted-origins.json").write_text("[]", encoding="utf-8")
        (self.fake_home / "Library" / "Application Support" / "Bodock").mkdir(parents=True)
        (self.fake_home / "Library" / "Application Support" / "Bodock" / "user.json").write_text('{"keep":true}', encoding="utf-8")
        (self.fake_home / "Library" / "Caches" / "Bodock").mkdir(parents=True)
        (self.fake_home / "Library" / "Caches" / "Bodock" / "cache.json").write_text("{}", encoding="utf-8")

        self.env = os.environ.copy()
        self.env["UNINSTALL_SH_ROOT"] = str(self.fake_root)
        self.env["UNINSTALL_SH_HOME"] = str(self.fake_home)
        self.env["UNINSTALL_SH_SKIP_PROCS"] = "1"

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_bash_syntax_and_help(self):
        for script in (UNINSTALL_SH, INSTALL_SH):
            res = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"bash -n failed for {script}: {res.stderr}")

        env = os.environ.copy()
        env["INSTALL_SH_ALLOW_NON_DARWIN"] = "1"
        res_help = subprocess.run([str(INSTALL_SH), "--help"], env=env, capture_output=True, text=True)
        self.assertEqual(res_help.returncode, 0, res_help.stderr)
        self.assertIn("--app", res_help.stdout)

        res_uhelp = subprocess.run([str(UNINSTALL_SH), "--help"], capture_output=True, text=True)
        self.assertEqual(res_uhelp.returncode, 0, res_uhelp.stderr)
        self.assertIn("--dry-run", res_uhelp.stdout)

    def test_dry_run_lists_targets_and_deletes_nothing(self):
        res = subprocess.run(
            [str(UNINSTALL_SH), "--app", "all", "--dry-run", "--json"],
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual(data["status"], "ok")
        self.assertTrue(data["dryRun"])
        self.assertFalse(data["purgeData"])
        removed_paths = [item["path"] for item in data["removed"]]
        self.assertIn(str(self.fake_root / "Applications" / "Bo-dock.app"), removed_paths)
        self.assertIn(str(self.fake_home / "Applications" / "Codock Studio.app"), removed_paths)
        # User data must NOT be in dry-run without --purge-data
        self.assertNotIn(str(self.fake_home / "Library" / "Application Support" / "Bodock"), removed_paths)
        # Nothing actually deleted
        self.assertTrue((self.fake_root / "Applications" / "Bo-dock.app").exists())
        self.assertTrue((self.fake_home / "Applications" / "Codock Studio.app").exists())
        self.assertTrue((self.fake_home / "Library" / "Application Support" / "Bodock" / "user.json").exists())

    def test_dry_run_with_purge_data_includes_data_paths_and_deletes_nothing(self):
        res = subprocess.run(
            [str(UNINSTALL_SH), "--app", "bodock", "--purge-data", "--dry-run", "--json"],
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertTrue(data["purgeData"])
        self.assertTrue(data["dryRun"])
        removed_paths = [item["path"] for item in data["removed"]]
        self.assertIn(str(self.fake_home / "Library" / "Application Support" / "Bodock"), removed_paths)
        self.assertIn(str(self.fake_home / "Library" / "Caches" / "Bodock"), removed_paths)
        self.assertIn(str(self.fake_home / ".config" / "bodock-installer"), removed_paths)
        # Still 0 files deleted!
        self.assertTrue((self.fake_root / "Applications" / "Bo-dock.app").exists())
        self.assertTrue((self.fake_home / "Library" / "Application Support" / "Bodock" / "user.json").exists())

    def test_real_uninstall_preserves_data_by_default_and_purges_when_requested(self):
        # 1. Remove bodock only (default: preserve data)
        res1 = subprocess.run(
            [str(UNINSTALL_SH), "--app", "bodock", "--yes", "--json"],
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res1.returncode, 0, res1.stderr)
        self.assertFalse((self.fake_root / "Applications" / "Bo-dock.app").exists())
        self.assertTrue((self.fake_home / "Applications" / "Codock Studio.app").exists())
        self.assertTrue((self.fake_home / "Library" / "Application Support" / "Bodock" / "user.json").exists())

        # 2. Remove all with --purge-data
        res2 = subprocess.run(
            [str(UNINSTALL_SH), "--app", "all", "--purge-data", "--yes", "--json"],
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertFalse((self.fake_home / "Applications" / "Codock Studio.app").exists())
        self.assertFalse((self.fake_home / "Library" / "Application Support" / "Bodock").exists())
        self.assertFalse((self.fake_home / "Library" / "Caches" / "Bodock").exists())
        self.assertFalse((self.fake_home / ".config" / "bodock-installer").exists())

    def test_install_sh_bridge_uninstall_and_progress(self):
        port = _free_port()
        env = self.env.copy()
        env["INSTALL_SH_ALLOW_NON_DARWIN"] = "1"
        env["INSTALL_SH_NO_CONFIRM"] = "1"
        proc = subprocess.Popen(
            [str(INSTALL_SH), "--port", str(port), "--no-confirm"],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            # Wait for /ping
            ready = False
            for _ in range(30):
                try:
                    req = urllib.request.Request(
                        f"http://127.0.0.1:{port}/ping",
                        headers={"Origin": "https://install.753210.xyz"},
                    )
                    with urllib.request.urlopen(req, timeout=1) as resp:
                        if resp.status == 200:
                            ready = True
                            break
                except Exception:
                    time.sleep(0.1)
            self.assertTrue(ready, "install.sh bridge did not become ready")

            # POST /uninstall dryRun=true with string array
            body = json.dumps({"apps": ["bodock"], "purgeData": False, "dryRun": True}).encode("utf-8")
            req_dry = urllib.request.Request(
                f"http://127.0.0.1:{port}/uninstall",
                data=body,
                method="POST",
                headers={
                    "Content-Type": "application/json",
                    "Origin": "https://install.753210.xyz",
                },
            )
            with urllib.request.urlopen(req_dry, timeout=5) as resp:
                self.assertEqual(resp.status, 200)
                payload = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(payload["status"], "ok")
                self.assertTrue(payload["dryRun"])
                self.assertTrue((self.fake_root / "Applications" / "Bo-dock.app").exists())

            # GET /progress
            req_prog = urllib.request.Request(
                f"http://127.0.0.1:{port}/progress",
                headers={"Origin": "https://install.753210.xyz"},
            )
            with urllib.request.urlopen(req_prog, timeout=2) as resp:
                self.assertEqual(resp.status, 200)
                prog = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(prog["progress"]["step"], "done")
                self.assertEqual(prog["progress"]["percent"], 100)

            # POST /uninstall dryRun=false with object array
            body2 = json.dumps({"apps": [{"id": "bodock"}], "purgeData": False, "dryRun": False}).encode("utf-8")
            req_real = urllib.request.Request(
                f"http://127.0.0.1:{port}/uninstall",
                data=body2,
                method="POST",
                headers={
                    "Content-Type": "application/json",
                    "Origin": "https://install.753210.xyz",
                },
            )
            with urllib.request.urlopen(req_real, timeout=5) as resp:
                self.assertEqual(resp.status, 200)
                payload2 = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(payload2["status"], "ok")
                self.assertFalse((self.fake_root / "Applications" / "Bo-dock.app").exists())
                self.assertTrue((self.fake_home / "Library" / "Application Support" / "Bodock" / "user.json").exists())
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
            if proc.stdout:
                proc.stdout.close()
            if proc.stderr:
                proc.stderr.close()

    def test_powershell_ast_if_available(self):
        pwsh = shutil.which("pwsh")
        if not pwsh:
            self.skipTest("pwsh not installed in VM environment")
        for ps_file in (UNINSTALL_PS1, INSTALL_PS1):
            cmd = [
                pwsh,
                "-NoProfile",
                "-Command",
                f"$e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile('{ps_file}', [ref]$null, [ref]$e); if ($e.Count -gt 0) {{ $e | ForEach-Object {{ Write-Error $_.Message }}; exit 1 }}",
            ]
            res = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"PS AST error in {ps_file}: {res.stderr}")


if __name__ == "__main__":
    unittest.main()
