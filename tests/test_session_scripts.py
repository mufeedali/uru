#!/usr/bin/env python3
"""Host-side tests for Uru's greetd/session-switch scripts."""

import os
import subprocess
import tempfile
import textwrap
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SESSION_CONTROL = ROOT / "system_files/usr/libexec/armada/session-control"
if not SESSION_CONTROL.exists():
    SESSION_CONTROL = ROOT / "integrations/armada/overrides/usr/libexec/armada/session-control"
OS_SESSION_SELECT = ROOT / "system_files/usr/libexec/os-session-select"
URU_SESSION_STOP = ROOT / "system_files/usr/libexec/uru/uru-session-stop"


class SessionScriptsTest(unittest.TestCase):
    def make_fake_bin(self, root: Path, sudo_log: Path | None = None) -> Path:
        bin_dir = root / "bin"
        bin_dir.mkdir()
        scripts = {
            "install": """#!/bin/sh
mkdir_mode=0
while [ $# -gt 0 ]; do
  case "$1" in
    -d) mkdir_mode=1; shift ;;
    -m|-o|-g) shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
[ "$mkdir_mode" = 1 ] || exit 99
for d in "$@"; do mkdir -p "$d"; done
""",
            "chown": "#!/bin/sh\nexit 0\n",
            "systemctl": '#!/bin/sh\nprintf "%s\\n" "$*" >> "${SYSTEMCTL_LOG:-/dev/null}"\nexit 0\n',
            "id": "#!/bin/sh\nexit 1\n",
        }
        if sudo_log is not None:
            scripts["sudo"] = f'#!/bin/sh\nprintf "%s\\n" "$*" >> "{sudo_log}"\nexit 0\n'
        for name, body in scripts.items():
            path = bin_dir / name
            path.write_text(body)
            path.chmod(0o755)
        return bin_dir

    def session_env(self, root: Path, bin_dir: Path) -> dict:
        return {
            **os.environ,
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "URU_GREETD_CONFIG": str(root / "etc/greetd/config.toml"),
            "URU_GREETD_RUNFILE": str(root / "run/greetd.run"),
            "URU_GREETER_STATE": str(root / "greeter/last-login"),
            "URU_DEFAULT_USER": "armada",
            "SYSTEMCTL_LOG": str(root / "systemctl.log"),
        }

    def test_default_gamemode_preserves_runfile_and_sets_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bin_dir = self.make_fake_bin(root)
            env = self.session_env(root, bin_dir)
            runfile = root / "run/greetd.run"
            runfile.parent.mkdir(parents=True)
            runfile.write_text("keep\n")

            result = subprocess.run(
                ["bash", str(SESSION_CONTROL), "default-gamemode"],
                env=env, text=True, capture_output=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(runfile.exists())
            config = Path(env["URU_GREETD_CONFIG"]).read_text()
            self.assertIn('vt = "current"', config)
            self.assertIn('command = "/usr/bin/env XDG_SESSION_TYPE=wayland', config)
            self.assertIn("/usr/libexec/uru/uru-gamemode-session", config)
            self.assertIn('user = "armada"', config)
            self.assertIn(
                "account armada\nsession armada gamescope-session-steam\n",
                Path(env["URU_GREETER_STATE"]).read_text(),
            )
            self.assertFalse(Path(env["SYSTEMCTL_LOG"]).exists())

    def test_switch_desktop_updates_session_removes_runfile_and_restarts(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bin_dir = self.make_fake_bin(root)
            env = self.session_env(root, bin_dir)
            runfile = root / "run/greetd.run"
            runfile.parent.mkdir(parents=True)
            runfile.write_text("stale\n")

            result = subprocess.run(
                ["bash", str(SESSION_CONTROL), "switch-desktop"],
                env=env, text=True, capture_output=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(runfile.exists())
            config = Path(env["URU_GREETD_CONFIG"]).read_text()
            self.assertIn('command = "/usr/bin/mechanix-session"', config)
            self.assertIn('vt = "current"', config)
            self.assertIn(
                "account armada\nsession armada mechanix\n",
                Path(env["URU_GREETER_STATE"]).read_text(),
            )
            log = Path(env["SYSTEMCTL_LOG"]).read_text()
            self.assertIn("reset-failed greetd.service", log)
            self.assertIn("--no-block restart greetd.service", log)

    def test_os_session_select_maps_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sudo_log = root / "sudo.log"
            bin_dir = self.make_fake_bin(root, sudo_log)
            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"}
            for name, expected in (
                ("desktop", "switch-desktop"),
                ("mechanix", "switch-desktop"),
                ("plasma", "switch-desktop"),
                ("gamescope", "switch-gamemode"),
            ):
                result = subprocess.run(
                    ["bash", str(OS_SESSION_SELECT), name],
                    env=env, text=True, capture_output=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(
                    f"/usr/libexec/armada/session-control {expected}",
                    sudo_log.read_text(),
                )
            result = subprocess.run(
                ["bash", str(OS_SESSION_SELECT), "bogus"],
                env=env, text=True, capture_output=True,
            )
            self.assertNotEqual(result.returncode, 0)

    def test_uru_session_stop_terminates_greetd_pid(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bin_dir = self.make_fake_bin(root)
            proc = subprocess.Popen(["sleep", "30"])
            try:
                systemctl = bin_dir / "systemctl"
                systemctl.write_text(
                    "#!/bin/sh\n"
                    'printf "%s\\n" "$*" >> "${SYSTEMCTL_LOG:-/dev/null}"\n'
                    'if [ "$1" = show ]; then echo "${GREETD_PID}"; fi\n'
                    "exit 0\n"
                )
                systemctl.chmod(0o755)
                env = self.session_env(root, bin_dir)
                env["GREETD_PID"] = str(proc.pid)
                result = subprocess.run(
                    ["bash", str(URU_SESSION_STOP)],
                    env=env, text=True, capture_output=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                proc.wait(timeout=2)
                self.assertIn("show -p MainPID --value greetd.service", Path(env["SYSTEMCTL_LOG"]).read_text())
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()


if __name__ == "__main__":
    unittest.main(verbosity=2)
