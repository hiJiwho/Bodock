import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

INSTALL_DIR = Path(__file__).resolve().parent.parent
INSTALL_SH = INSTALL_DIR / "install.sh"
UNINSTALL_SH = INSTALL_DIR / "uninstall.sh"
INSTALL_PS1 = INSTALL_DIR / "install.ps1"
UNINSTALL_PS1 = INSTALL_DIR / "uninstall.ps1"

MARKER = "codock-cli-wrapper (managed by Bodock installer)"
RC_BEGIN = "# >>> codock CLI (managed by Bodock installer) >>>"
RC_END = "# <<< codock CLI (managed by Bodock installer) <<<"
EMPTY_CATCH_RE = re.compile(r"catch\s*(\([^)]*\))?\s*\{\s*\}")


class CodockCliInstallerHookTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="codock-cli-hook-"))
        self.home = self.tmp / "home"
        self.home.mkdir()
        self.fakebin = self.tmp / "bin"
        self.fakebin.mkdir()
        self.app_zip = self.tmp / "codock.zip"
        with zipfile.ZipFile(self.app_zip, "w") as zf:
            zf.writestr("Codock Studio.app/Contents/Info.plist", "<plist></plist>")
        self.manifest = self.tmp / "apps.json"
        self.manifest.write_text(
            json.dumps({
                "apps": [
                    {
                        "id": "codock",
                        "platforms": {"macos": {"downloadUrl": self.app_zip.as_uri()}},
                    }
                ]
            }),
            encoding="utf-8",
        )
        self.dest = self.tmp / "Applications"
        self.dest.mkdir()
        self.root = self.tmp / "root"
        self.root.mkdir()
        self._write_fake_node("v22.12.0")
        self.env = {
            "PATH": f"{self.fakebin}:/usr/bin:/bin",
            "HOME": str(self.home),
            "SHELL": "/bin/bash",
            "INSTALL_SH_PYTHON": sys.executable,
            "INSTALL_SH_ALLOW_NON_DARWIN": "1",
            "INSTALL_SH_ALLOW_LOCAL_FILE": "1",
            "INSTALL_SH_DEST_DIR": str(self.dest),
            "INSTALL_SH_SKIP_XATTR": "1",
            "INSTALL_SH_SKIP_OPEN": "1",
            "UNINSTALL_SH_HOME": str(self.home),
            "UNINSTALL_SH_ROOT": str(self.root),
            "UNINSTALL_SH_SKIP_PROCS": "1",
        }

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def _write_fake_node(self, version_text: str) -> None:
        node = self.fakebin / "node"
        node.write_text(
            "#!/bin/sh\n"
            'if [ "$1" = "--version" ]; then echo ' + version_text + "; exit 0; fi\n"
            'printf "FAKE_NODE %s\\n" "$*"\n',
            encoding="utf-8",
        )
        os.chmod(node, 0o755)

    def _parse_last_json(self, stdout: str) -> dict:
        start = stdout.rfind("\n{")
        self.assertGreaterEqual(start, 0, "JSON payload not found in install.sh output")
        return json.loads(stdout[start:])

    def _install_codock(self, env=None):
        return subprocess.run(
            [
                "bash",
                str(INSTALL_SH),
                "--app",
                "codock",
                "--yes",
                "--no-launch",
                "--apps-json",
                str(self.manifest),
            ],
            env=env or self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def _uninstall_codock(self, *extra_args):
        return subprocess.run(
            ["bash", str(UNINSTALL_SH), "--app", "codock", "--yes", "--json", *extra_args],
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_install_creates_wrapper_and_rc_block_idempotently(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_text("# my zshrc\nexport FOO=1\n", encoding="utf-8")
        res = self._install_codock()
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = self._parse_last_json(res.stdout)
        cli = payload["results"][0]["codockCli"]
        self.assertEqual(cli["status"], "registered")
        self.assertEqual(cli["command"], "codock")

        wrapper = self.home / ".local" / "bin" / "codock"
        self.assertTrue(wrapper.is_file())
        self.assertTrue(stat.S_IMODE(wrapper.stat().st_mode) & 0o111)
        text = wrapper.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("#!/usr/bin/env bash\n"))
        self.assertIn(MARKER, text)

        rc_text = zshrc.read_text(encoding="utf-8")
        self.assertIn("# my zshrc", rc_text)
        self.assertEqual(rc_text.count(RC_BEGIN), 1)
        self.assertIn(RC_END, rc_text)

        # Re-running keeps a single guarded block.
        res2 = self._install_codock()
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertEqual(zshrc.read_text(encoding="utf-8").count(RC_BEGIN), 1)

    def test_install_skips_hook_without_node22(self):
        self._write_fake_node("v20.11.0")
        res = self._install_codock()
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = self._parse_last_json(res.stdout)
        self.assertEqual(payload["results"][0]["status"], "installed")
        cli = payload["results"][0]["codockCli"]
        self.assertEqual(cli["status"], "skipped")
        self.assertEqual(cli["reason"], "node_below_22")
        self.assertFalse((self.home / ".local" / "bin" / "codock").exists())

        (self.fakebin / "node").unlink()
        res2 = self._install_codock()
        self.assertEqual(res2.returncode, 0, res2.stderr)
        payload2 = self._parse_last_json(res2.stdout)
        self.assertEqual(payload2["results"][0]["codockCli"]["reason"], "node_missing")

    def test_wrapper_forwards_to_cli_from_env_or_cwd(self):
        res = self._install_codock()
        self.assertEqual(res.returncode, 0, res.stderr)
        wrapper = self.home / ".local" / "bin" / "codock"
        fake_cli = self.tmp / "codock-cli.mjs"
        fake_cli.write_text("// fake\n", encoding="utf-8")

        env = dict(self.env)
        env["CODOCK_CLI_JS"] = str(fake_cli)
        run = subprocess.run([str(wrapper), "validate", "."], env=env, cwd=str(self.tmp), capture_output=True, text=True, check=False)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("FAKE_NODE", run.stdout)
        self.assertIn(str(fake_cli), run.stdout)
        self.assertIn("validate .", run.stdout)

        # Without CODOCK_CLI_JS the wrapper walks up from CWD to ./cli/codock-cli.mjs
        project = self.tmp / "workspace" / "nested"
        project.mkdir(parents=True)
        (self.tmp / "workspace" / "cli").mkdir()
        (self.tmp / "workspace" / "cli" / "codock-cli.mjs").write_text("// fake\n", encoding="utf-8")
        env2 = dict(self.env)
        env2.pop("CODOCK_CLI_JS", None)
        run2 = subprocess.run([str(wrapper), "init", "."], env=env2, cwd=str(project), capture_output=True, text=True, check=False)
        self.assertEqual(run2.returncode, 0, run2.stderr)
        self.assertIn(str(self.tmp / "workspace" / "cli" / "codock-cli.mjs"), run2.stdout)

    def test_uninstall_removes_managed_wrapper_and_rc_block(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_text("# my zshrc\nexport FOO=1\n", encoding="utf-8")
        res = self._install_codock()
        self.assertEqual(res.returncode, 0, res.stderr)

        # Dry-run previews the removal without deleting anything.
        dry = subprocess.run(
            ["bash", str(UNINSTALL_SH), "--app", "codock", "--dry-run", "--json"],
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(dry.returncode, 0, dry.stderr)
        dry_data = json.loads(dry.stdout)
        dry_cats = {(item["category"], item["action"]) for item in dry_data["removed"]}
        self.assertIn(("cli-wrapper", "dry-run"), dry_cats)
        self.assertIn(("cli-rc", "dry-run"), dry_cats)
        self.assertTrue((self.home / ".local" / "bin" / "codock").exists())
        self.assertIn(RC_BEGIN, zshrc.read_text(encoding="utf-8"))

        real = self._uninstall_codock()
        self.assertEqual(real.returncode, 0, real.stderr)
        data = json.loads(real.stdout)
        cats = {(item["category"], item["action"]) for item in data["removed"]}
        self.assertIn(("cli-wrapper", "removed"), cats)
        self.assertIn(("cli-rc", "removed"), cats)
        self.assertFalse((self.home / ".local" / "bin" / "codock").exists())
        rc_text = zshrc.read_text(encoding="utf-8")
        self.assertNotIn(RC_BEGIN, rc_text)
        self.assertNotIn(RC_END, rc_text)
        self.assertEqual(rc_text.rstrip(), "# my zshrc\nexport FOO=1")

    def test_uninstall_preserves_unmanaged_codock_file(self):
        bin_dir = self.home / ".local" / "bin"
        bin_dir.mkdir(parents=True)
        foreign = bin_dir / "codock"
        foreign.write_text("#!/bin/sh\necho user-owned\n", encoding="utf-8")
        os.chmod(foreign, 0o755)
        res = self._uninstall_codock()
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertTrue(foreign.exists())
        reasons = {(item["category"], item.get("reason")) for item in data["skipped"]}
        self.assertIn(("cli-wrapper", "not_managed_by_installer"), reasons)

    def test_ps1_codock_cli_hook_static_contracts(self):
        install_text = INSTALL_PS1.read_text(encoding="ascii")
        uninstall_text = UNINSTALL_PS1.read_text(encoding="ascii")
        for text in (install_text, uninstall_text):
            self.assertIsNone(EMPTY_CATCH_RE.search(text), "empty catch block found")
            self.assertEqual(text.count("{"), text.count("}"))
            self.assertEqual(text.count("("), text.count(")"))
            self.assertNotIn("HKLM", text)
            self.assertIn(".codock", text)
            self.assertIn("codock-cli-wrapper (managed by Bodock installer)", text)
            self.assertIn("Environment]::SetEnvironmentVariable('Path'", text)

        for needle in (
            "function Get-NodeRuntimeInfo",
            "function Add-UserPathEntry",
            "function Register-CodockCliHook",
            "$requiredMajor = 22",
            "'codock.cmd'",
            "'codock.ps1'",
            "%USERPROFILE%\\.codock\\bin",
        ):
            self.assertIn(needle, install_text, f"install.ps1 missing: {needle}")
        for needle in (
            "function Test-CodockManagedWrapper",
            "cli-wrapper",
            "cli-path",
            "not_managed_by_installer",
            "ExpandEnvironmentVariables",
        ):
            self.assertIn(needle, uninstall_text, f"uninstall.ps1 missing: {needle}")


if __name__ == "__main__":
    unittest.main()
