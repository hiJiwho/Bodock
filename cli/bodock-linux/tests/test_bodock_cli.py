#!/usr/bin/env python3
"""Unit and smoke tests for the Bodock Linux CLI (Python 3 standard library only).

Run:
  python3 -m unittest discover -s cli/bodock-linux/tests -v
"""

from __future__ import annotations

import contextlib
import http.server
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
CLI_DIR = TESTS_DIR.parent
BIN = CLI_DIR / "bin" / "bodock"
INSTALLER = CLI_DIR / "install-linux.sh"
README = CLI_DIR / "README.md"
REPO_ROOT = CLI_DIR.parents[1]
VERSION_JSON = REPO_ROOT / "hosting" / "bdo" / "kernel" / "version.json"
REGISTRY_JSON = REPO_ROOT / "hosting" / "bodock" / "registry.json"
CLI_VERSION = "1.0.0"

CLEAR_ENV_KEYS = (
    "BODOCK_RELEASES_API_URLS",
    "BODOCK_REGISTRY_URLS",
    "BODOCK_DOCTOR_HOSTS",
    "BODOCK_REPO_ROOT",
    "BODOCK_TIMEOUT",
)


@contextlib.contextmanager
def mock_http(routes):
    """Serve the given {path: (status, body)} mapping on 127.0.0.1:<ephemeral>."""

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802 - http.server API
            path = urllib.parse.urlparse(self.path).path
            if path in routes:
                status, body = routes[path]
            else:
                status, body = 404, {"error": "not found"}
            if isinstance(body, bytes):
                data = body
            elif isinstance(body, str):
                data = body.encode("utf-8")
            else:
                data = json.dumps(body).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *args):  # noqa: D401 - silence request logs
            return

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{port}"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=3)


def run_cli(args, env=None, timeout=30, direct=False):
    run_env = os.environ.copy()
    for key in CLEAR_ENV_KEYS:
        run_env.pop(key, None)
    if env:
        run_env.update(env)
    cmd = [str(BIN), *args] if direct else [sys.executable, str(BIN), *args]
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", timeout=timeout, env=run_env)


def load_json_file(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


class CliBasicsTest(unittest.TestCase):
    def test_files_exist_and_are_executable(self):
        self.assertTrue(BIN.is_file())
        self.assertTrue(INSTALLER.is_file())
        self.assertTrue(README.is_file())
        self.assertTrue(os.access(str(BIN), os.X_OK), "bin/bodock must be executable")
        self.assertTrue(os.access(str(INSTALLER), os.X_OK), "install-linux.sh must be executable")

    def test_help_lists_all_commands(self):
        res = run_cli(["--help"])
        self.assertEqual(res.returncode, 0, res.stderr)
        for word in ("status", "version", "modules", "doctor", "install-guide"):
            self.assertIn(word, res.stdout)

    def test_help_subcommand_alias(self):
        res = run_cli(["help"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("install-guide", res.stdout)

    def test_direct_execution_via_shebang(self):
        res = run_cli(["help"], direct=True)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Bodock Linux CLI", res.stdout)

    def test_unknown_command_is_usage_error(self):
        res = run_cli(["no-such-command"])
        self.assertEqual(res.returncode, 2)

    def test_modules_without_list_is_usage_error(self):
        res = run_cli(["modules"])
        self.assertEqual(res.returncode, 2)

    def test_invalid_choice_is_usage_error(self):
        res = run_cli(["modules", "list", "--tier", "nope"])
        self.assertEqual(res.returncode, 2)


class StatusTest(unittest.TestCase):
    def test_status_json(self):
        res = run_cli(["status", "--json"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["cliVersion"], CLI_VERSION)
        self.assertTrue(payload["repo"]["detected"])
        expected_version = load_json_file(VERSION_JSON)["latestVersion"]
        self.assertEqual(payload["localMetadata"]["version"], expected_version)
        expected_modules = len(load_json_file(REGISTRY_JSON)["modules"])
        self.assertEqual(payload["modules"]["source"], "local")
        self.assertEqual(payload["modules"]["count"], expected_modules)
        self.assertIn("warnings", payload)

    def test_global_json_flag_before_command(self):
        res = run_cli(["--json", "status"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])

    def test_status_text(self):
        res = run_cli(["status"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Bodock Linux CLI", res.stdout)
        self.assertIn("Modules", res.stdout)


class VersionTest(unittest.TestCase):
    def test_version_local_json(self):
        res = run_cli(["version", "--local", "--json"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["source"], "local-metadata")
        expected = load_json_file(VERSION_JSON)["latestVersion"]
        self.assertEqual(payload["latestVersion"], expected)
        self.assertEqual(payload["localVersion"], expected)
        self.assertEqual(payload["upToDate"], True)

    def test_version_local_text(self):
        res = run_cli(["version", "--local"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("local-metadata", res.stdout)
        self.assertIn(load_json_file(VERSION_JSON)["latestVersion"], res.stdout)

    def test_version_github_release_json(self):
        routes = {
            "/releases/latest": (
                200,
                {
                    "tag_name": "latest",
                    "name": "Bodock Latest (v0.9.8 Beta · Android · Windows · macOS · Linux)",
                    "published_at": "2026-12-06T06:52:00Z",
                    "html_url": "https://github.com/hiJiwho/Bodock/releases/tag/latest",
                    "assets": [
                        {"name": "bodock-launcher-linux.zip"},
                        {"name": "bodock-launcher-windows.zip"},
                    ],
                },
            )
        }
        with mock_http(routes) as base:
            res = run_cli(
                ["version", "--json", "--timeout", "3"],
                env={"BODOCK_RELEASES_API_URLS": f"{base}/releases/latest"},
            )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["source"], "github-release")
        self.assertEqual(payload["latestVersion"], "0.9.8")
        self.assertEqual(payload["tag"], "latest")
        self.assertIn("bodock-launcher-linux.zip", payload["assets"])
        self.assertEqual(payload["apiUrl"], f"{base}/releases/latest")

    def test_version_falls_back_to_local_when_github_unreachable(self):
        res = run_cli(
            ["version", "--json", "--timeout", "1"],
            env={"BODOCK_RELEASES_API_URLS": "http://127.0.0.1:1/releases/latest"},
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["source"], "local-metadata")
        self.assertEqual(payload["localVersion"], load_json_file(VERSION_JSON)["latestVersion"])
        self.assertTrue(payload["attempts"], "failed attempts should be recorded")

    def test_top_level_version_flag_matches_version_command(self):
        with mock_http(
            {
                "/releases/latest": (
                    200,
                    {"tag_name": "v0.9.9", "name": "Bodock v0.9.9", "assets": []},
                )
            }
        ) as base:
            res = run_cli(
                ["--version", "--json"],
                env={"BODOCK_RELEASES_API_URLS": f"{base}/releases/latest", "BODOCK_TIMEOUT": "3"},
            )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertEqual(payload["latestVersion"], "0.9.9")
        self.assertEqual(payload["source"], "github-release")

    def test_version_error_when_nothing_available(self):
        # Copy the CLI outside the repository so neither GitHub nor local metadata is available.
        with tempfile.TemporaryDirectory(prefix="bodock-norepo-") as tmp:
            copy_root = Path(tmp) / "cli" / "bodock-linux"
            shutil.copytree(CLI_DIR, copy_root)
            res = subprocess.run(
                [sys.executable, str(copy_root / "bin" / "bodock"), "version", "--json", "--timeout", "1"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                timeout=30,
                env={
                    **{k: v for k, v in os.environ.items() if k not in CLEAR_ENV_KEYS},
                    "BODOCK_RELEASES_API_URLS": "http://127.0.0.1:1/releases/latest",
                },
            )
        self.assertEqual(res.returncode, 1)
        payload = json.loads(res.stdout)
        self.assertFalse(payload["ok"])
        self.assertTrue(payload["attempts"])


class ModulesTest(unittest.TestCase):
    def test_modules_local_json_matches_repository_registry(self):
        res = run_cli(["modules", "list", "--json", "--source", "local"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["source"], "local")
        registry = load_json_file(REGISTRY_JSON)
        self.assertEqual(payload["total"], len(registry["modules"]))
        self.assertEqual(payload["count"], len(registry["modules"]))
        first = payload["modules"][0]
        for field in ("id", "name", "version", "tier", "format", "required", "category", "description"):
            self.assertIn(field, first)

    def test_modules_auto_uses_local_when_available(self):
        res = run_cli(["modules", "list", "--json"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertEqual(payload["source"], "local")

    def test_modules_tier_and_search_filters(self):
        registry = load_json_file(REGISTRY_JSON)
        system_ids = [m["id"] for m in registry["modules"] if m.get("tier") == "system"]
        res = run_cli(["modules", "list", "--json", "--source", "local", "--tier", "system"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertEqual(payload["count"], len(system_ids))
        self.assertTrue(all(m["tier"] == "system" for m in payload["modules"]))

        res = run_cli(["modules", "list", "--json", "--source", "local", "--search", "auth"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertGreaterEqual(payload["count"], 1)
        self.assertIn("auth", [m["id"] for m in payload["modules"]])

    def test_modules_remote_json(self):
        routes = {
            "/registry.json": (
                200,
                {
                    "generatedAt": "2026-01-01T00:00:00.000Z",
                    "modules": [
                        {
                            "id": "alpha",
                            "name": "알파 모듈",
                            "version": "1.0.0",
                            "tier": "first",
                            "format": "web.BDM",
                            "required": False,
                            "category": "tools",
                            "description": "demo module",
                        }
                    ],
                },
            )
        }
        with mock_http(routes) as base:
            res = run_cli(
                ["modules", "list", "--json", "--source", "remote", "--timeout", "3"],
                env={"BODOCK_REGISTRY_URLS": f"{base}/registry.json"},
            )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["source"], "remote")
        self.assertEqual(payload["sourceUrl"], f"{base}/registry.json")
        self.assertEqual(payload["count"], 1)
        self.assertEqual(payload["modules"][0]["id"], "alpha")

    def test_modules_remote_failure_exits_1(self):
        res = run_cli(
            ["modules", "list", "--json", "--source", "remote", "--timeout", "1"],
            env={"BODOCK_REGISTRY_URLS": "http://127.0.0.1:1/registry.json"},
        )
        self.assertEqual(res.returncode, 1)
        payload = json.loads(res.stdout)
        self.assertFalse(payload["ok"])
        self.assertTrue(payload["attempts"])

    def test_modules_text_output(self):
        res = run_cli(["modules", "list", "--source", "local", "--tier", "system"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Bodock modules (local)", res.stdout)
        self.assertIn("system", res.stdout)


class DoctorTest(unittest.TestCase):
    def test_doctor_no_network_json(self):
        res = run_cli(["doctor", "--json", "--no-network"])
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["noNetwork"], True)
        self.assertEqual(res.returncode, 0, res.stderr)
        ids = {c["id"] for c in payload["checks"]}
        for expected in ("os", "python", "display", "home-writable", "local-bin", "path", "repository", "registry-local", "tools"):
            self.assertIn(expected, ids)
        for host in ("open.neis.go.kr", "bodock.753210.xyz", "install.753210.xyz"):
            self.assertIn(f"dns:{host}", ids)
            self.assertIn(f"http:{host}", ids)
        self.assertGreaterEqual(payload["summary"]["skipped"], 6)
        self.assertIn("network", payload["skippedGroups"])

    def test_doctor_network_probe_ok_against_mock(self):
        routes = {"/health": (200, {"status": "ok"})}
        with mock_http(routes) as base:
            res = run_cli(
                ["doctor", "--json", "--timeout", "2"],
                env={"BODOCK_DOCTOR_HOSTS": f"{base}/health"},
            )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        by_id = {c["id"]: c for c in payload["checks"]}
        self.assertEqual(by_id["dns:127.0.0.1"]["status"], "ok")
        self.assertEqual(by_id["http:127.0.0.1"]["status"], "ok")
        self.assertIn("HTTP 200", by_id["http:127.0.0.1"]["detail"])
        self.assertTrue(payload["ok"])

    def test_doctor_network_failure_is_warn_and_strict_fails(self):
        res = run_cli(
            ["doctor", "--json", "--timeout", "1"],
            env={"BODOCK_DOCTOR_HOSTS": "127.0.0.1:1"},
        )
        payload = json.loads(res.stdout)
        by_id = {c["id"]: c for c in payload["checks"]}
        self.assertEqual(by_id["http:127.0.0.1"]["status"], "warn")
        self.assertTrue(payload["ok"])
        self.assertEqual(res.returncode, 0)

        strict = run_cli(
            ["doctor", "--json", "--strict", "--timeout", "1"],
            env={"BODOCK_DOCTOR_HOSTS": "127.0.0.1:1"},
        )
        strict_payload = json.loads(strict.stdout)
        self.assertEqual(strict.returncode, 1)
        self.assertFalse(strict_payload["ok"])
        self.assertEqual(strict_payload["status"], "warn")

    def test_doctor_text_output(self):
        res = run_cli(["doctor", "--no-network"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Bodock doctor", res.stdout)
        self.assertIn("skipped", res.stdout)


class InstallGuideTest(unittest.TestCase):
    def test_install_guide_targets_json(self):
        expectations = {
            "linux": "bodock-launcher-linux.zip",
            "wsl": "bodock-launcher-linux.zip",
            "windows": "BoDock-Install.exe",
            "macos": "bodock-launcher-macos.zip",
            "android": "bodock-launcher-android.apk",
        }
        for target in ("linux", "wsl", "windows", "macos", "android"):
            with self.subTest(target=target):
                res = run_cli(["install-guide", "--json", "--target", target])
                self.assertEqual(res.returncode, 0, res.stderr)
                payload = json.loads(res.stdout)
                self.assertTrue(payload["ok"])
                self.assertEqual(payload["target"], target)
                self.assertGreaterEqual(len(payload["steps"]), 1)
                self.assertGreaterEqual(len(payload["assets"]), 1)
                combined = json.dumps(payload, ensure_ascii=False)
                self.assertIn(expectations[target], combined)
                if target == "windows":
                    self.assertIn("install.ps1", combined)
                if target == "macos":
                    self.assertIn("install.sh", combined)
                if target == "android":
                    self.assertIn("bodock://setup", combined)
                if target == "wsl":
                    self.assertIn("install.ps1", combined)

    def test_install_guide_linux_assets_and_headless_note(self):
        env = os.environ.copy()
        env.pop("DISPLAY", None)
        env.pop("WAYLAND_DISPLAY", None)
        for key in CLEAR_ENV_KEYS:
            env.pop(key, None)
        res = subprocess.run(
            [sys.executable, str(BIN), "install-guide", "--json", "--target", "linux"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=30,
            env=env,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["assets"]["launcher"].endswith("/bodock-launcher-linux.zip"))
        self.assertTrue(payload["assets"]["standalone"].endswith("/bodock-standalone-linux.zip"))
        self.assertEqual(payload["links"]["releases"], "https://github.com/hiJiwho/Bodock/releases/latest")
        self.assertTrue(any("헤드리스" in note for note in payload["notes"]))

    def test_install_guide_linux_with_display_has_no_headless_note(self):
        res = run_cli(
            ["install-guide", "--json", "--target", "linux"],
            env={"DISPLAY": ":0"},
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertFalse(any("헤드리스" in note for note in payload["notes"]))

    def test_install_guide_auto_json(self):
        res = run_cli(["install-guide", "--json"])
        self.assertEqual(res.returncode, 0, res.stderr)
        payload = json.loads(res.stdout)
        self.assertTrue(payload["ok"])
        self.assertIn(payload["target"], ("linux", "wsl", "windows", "macos", "android"))
        for key in ("os", "arch", "display", "target"):
            self.assertIn(key, payload["detected"])

    def test_install_guide_text(self):
        res = run_cli(["install-guide", "--target", "windows"])
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Bodock 설치 안내", res.stdout)
        self.assertIn("install.ps1", res.stdout)


@unittest.skipUnless(os.name == "posix" and shutil.which("bash"), "install-linux.sh tests require bash on POSIX")
class InstallScriptTest(unittest.TestCase):
    def run_installer(self, args):
        return subprocess.run(
            ["bash", str(INSTALLER), *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )

    def test_dry_run_does_not_create_prefix(self):
        with tempfile.TemporaryDirectory(prefix="bodock-dry-") as tmp:
            prefix = os.path.join(tmp, "dry", "prefix")
            res = self.run_installer(["--dry-run", "--prefix", prefix])
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertIn("[dry-run]", res.stdout)
            self.assertIn("ln -sfn", res.stdout)
            self.assertFalse(os.path.exists(prefix))

    def test_install_links_symlink_and_is_idempotent(self):
        with tempfile.TemporaryDirectory(prefix="bodock-install-") as tmp:
            prefix = os.path.join(tmp, "prefix")
            res = self.run_installer(["--prefix", prefix])
            self.assertEqual(res.returncode, 0, res.stderr)
            link = Path(prefix) / "bin" / "bodock"
            self.assertTrue(link.is_symlink())
            self.assertEqual(link.resolve(), BIN.resolve())

            via_link = subprocess.run(
                [str(link), "help"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                timeout=30,
            )
            self.assertEqual(via_link.returncode, 0, via_link.stderr)
            self.assertIn("Bodock Linux CLI", via_link.stdout)

            again = self.run_installer(["--prefix", prefix])
            self.assertEqual(again.returncode, 0, again.stderr)
            self.assertIn("Already installed", again.stdout)

    def test_install_refuses_regular_file_without_force(self):
        with tempfile.TemporaryDirectory(prefix="bodock-conflict-") as tmp:
            prefix = os.path.join(tmp, "prefix")
            bin_dir = Path(prefix) / "bin"
            bin_dir.mkdir(parents=True)
            target = bin_dir / "bodock"
            target.write_text("existing\n", encoding="utf-8")

            refused = self.run_installer(["--prefix", prefix])
            self.assertNotEqual(refused.returncode, 0)
            self.assertFalse(target.is_symlink())

            forced = self.run_installer(["--prefix", prefix, "--force"])
            self.assertEqual(forced.returncode, 0, forced.stderr)
            self.assertTrue(target.is_symlink())
            backups = [p for p in bin_dir.iterdir() if p.name.startswith("bodock.bak.")]
            self.assertEqual(len(backups), 1)

    def test_help_and_unknown_option(self):
        help_res = self.run_installer(["--help"])
        self.assertEqual(help_res.returncode, 0, help_res.stderr)
        self.assertIn("--prefix", help_res.stdout)
        bad = self.run_installer(["--definitely-unknown"])
        self.assertEqual(bad.returncode, 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
