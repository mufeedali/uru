#!/usr/bin/env python3
"""Host-side tests for uru-gamemode-session (Game Mode relogin under greetd)."""

import os
import signal
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "system_files/usr/libexec/uru/uru-gamemode-session"


class GamemodeSessionTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.runs = self.root / "runs"
        self.fake = self.root / "session"

    def tearDown(self):
        self.tmp.cleanup()

    def write_session(self, body):
        self.fake.write_text(f'#!/bin/sh\necho "$1" >> "{self.runs}"\n{body}\n')
        self.fake.chmod(0o755)

    def env(self, fast_secs="30", fast_max="3"):
        return {**os.environ, "URU_GAMEMODE_CMD": str(self.fake),
                "URU_GAMEMODE_FAST_SECS": fast_secs, "URU_GAMEMODE_FAST_MAX": fast_max}

    def runs_count(self):
        return len(self.runs.read_text().splitlines()) if self.runs.exists() else 0

    def test_relaunches_after_the_session_ends(self):
        # Sessions longer than FAST_SECS=0 never count as fast; stop it after a few relaunches.
        self.write_session("sleep 0.2")
        proc = subprocess.Popen(["bash", str(SCRIPT)], env=self.env(fast_secs="0"))
        deadline = time.time() + 5
        while self.runs_count() < 3 and time.time() < deadline:
            time.sleep(0.05)
        proc.send_signal(signal.SIGTERM)
        self.assertEqual(proc.wait(timeout=5), 0)
        self.assertGreaterEqual(self.runs_count(), 3)
        self.assertEqual(self.runs.read_text().splitlines()[0], "steam")

    def test_stops_when_greetd_ends_the_session(self):
        self.write_session("sleep 30")
        proc = subprocess.Popen(["bash", str(SCRIPT)], env=self.env())
        deadline = time.time() + 5
        while self.runs_count() < 1 and time.time() < deadline:
            time.sleep(0.05)
        proc.send_signal(signal.SIGTERM)
        # The session finishes its own shutdown; the wrapper must not start another.
        subprocess.run(["pkill", "-f", f"{self.fake} steam"])
        self.assertEqual(proc.wait(timeout=5), 0)
        self.assertEqual(self.runs_count(), 1)

    def test_gives_up_when_it_keeps_dying(self):
        self.write_session("exit 1")
        proc = subprocess.run(["bash", str(SCRIPT)], env=self.env(fast_max="3"),
                              capture_output=True, text=True, timeout=10)
        self.assertEqual(proc.returncode, 1)
        self.assertEqual(self.runs_count(), 3)
        self.assertIn("giving up", proc.stderr)

    def test_stops_when_its_parent_is_gone(self):
        self.write_session("sleep 0.3")
        parent = subprocess.Popen(["bash", "-c", f'bash "{SCRIPT}" & echo $! ; sleep 0.1'],
                                  env=self.env(fast_secs="0"), stdout=subprocess.PIPE, text=True)
        child = int(parent.stdout.readline())
        parent.stdout.close()
        parent.wait(timeout=5)
        deadline = time.time() + 5
        while time.time() < deadline:
            try:
                os.kill(child, 0)
            except ProcessLookupError:
                break
            time.sleep(0.05)
        else:
            os.kill(child, signal.SIGKILL)
            self.fail("wrapper kept relaunching after its parent exited")
        self.assertEqual(self.runs_count(), 1)


if __name__ == "__main__":
    unittest.main()
