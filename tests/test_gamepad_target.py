#!/usr/bin/env python3
"""Host-side tests for uru-gamepad-target (which virtual pad InputPlumber publishes per session)."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "system_files/usr/libexec/uru/uru-gamepad-target"

BUSCTL = """#!/bin/sh
case "$2" in
  tree) [ -n "$NO_COMPOSITE" ] || echo '  /org/shadowblip/InputPlumber/CompositeDevice0'; exit 0 ;;
  call) shift 2; echo "$*" >> "$BUSCTL_LOG"; exit 0 ;;
esac
exit 1
"""


class GamepadTargetTest(unittest.TestCase):
    def run_script(self, mode, *, saved=None, controller_type="deck-uhid", gamemode=False, composite=True):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            fakes = {
                "busctl": BUSCTL,
                "systemctl": f"#!/bin/sh\nexit {0 if gamemode else 3}\n",
                "sleep": "#!/bin/sh\nexit 0\n",
                "controller-type": f"#!/bin/sh\necho {controller_type}\n",
                # mxconfig dump's output, with the user's choice when there is one.
                "mxconfig": "#!/bin/sh\necho 'org.mechanix.input \u2014 app class, schema v1'\necho values:\n"
                + (f"echo '  gamepad.target = \"{saved}\"    [user /home/u/.config/mechanix/input/config.toml]'\n"
                   if saved else "echo '  gamepad.target = \"xbox-series\"    [schema]'\n"),
            }
            for name, body in fakes.items():
                (bin_dir / name).write_text(body)
                (bin_dir / name).chmod(0o755)
            log = root / "busctl.log"
            env = {
                **os.environ,
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
                "BUSCTL_LOG": str(log),
                "URU_CONTROLLER_TYPE": str(bin_dir / "controller-type"),
            }
            if not composite:
                env["NO_COMPOSITE"] = "1"
            proc = subprocess.run(["bash", str(SCRIPT), mode], env=env, capture_output=True, text=True)
            calls = log.read_text().splitlines() if log.exists() else []
            return proc.returncode, calls

    def assert_target(self, calls, expected):
        self.assertEqual(len(calls), 1, calls)
        self.assertIn("SetTargetDevices", calls[0])
        self.assertTrue(calls[0].endswith(expected), calls[0])

    def test_desktop_defaults_to_xbox_series(self):
        rc, calls = self.run_script("desktop")
        self.assertEqual(rc, 0)
        self.assert_target(calls, "as 4 xbox-series keyboard mouse touchpad")

    def test_desktop_uses_the_users_choice(self):
        rc, calls = self.run_script("desktop", saved="ds5")
        self.assertEqual(rc, 0)
        self.assert_target(calls, "as 3 ds5 keyboard mouse")

    def test_unknown_desktop_target_falls_back(self):
        rc, calls = self.run_script("desktop", saved="deck-uhid")
        self.assertEqual(rc, 0)
        self.assert_target(calls, "as 4 xbox-series keyboard mouse touchpad")

    def test_gamemode_uses_armada_controller_type(self):
        rc, calls = self.run_script("gamemode", controller_type="xb360")
        self.assertEqual(rc, 0)
        self.assert_target(calls, "as 4 xb360 keyboard mouse touchpad")

    def test_auto_follows_running_session(self):
        _, calls = self.run_script("auto", gamemode=True)
        self.assert_target(calls, "as 3 deck-uhid keyboard mouse")
        _, calls = self.run_script("auto", gamemode=False)
        self.assert_target(calls, "as 4 xbox-series keyboard mouse touchpad")

    def test_no_composite_device_fails(self):
        rc, calls = self.run_script("desktop", composite=False)
        self.assertEqual(rc, 1)
        self.assertEqual(calls, [])

    def test_only_writer_of_the_pad(self):
        build = (ROOT / "build_files/25-armada-files.sh").read_text()
        enable = build[build.index("systemctl enable \\\n    seatd.service"):]
        enable = enable[:enable.index("\n\n")]
        self.assertNotIn("armada-controller-type.service", enable)
        self.assertIn("systemctl disable armada-controller-type.service", build)
        unit = (ROOT / "system_files/usr/lib/systemd/system/uru-gamepad-target.service").read_text()
        self.assertIn("PartOf=inputplumber.service", unit)
        after = [l for l in unit.splitlines() if l.startswith("After=")]
        self.assertEqual(after, ["After=inputplumber.service"])

    def test_usage(self):
        rc, _ = self.run_script("bogus")
        self.assertEqual(rc, 2)


if __name__ == "__main__":
    unittest.main()
