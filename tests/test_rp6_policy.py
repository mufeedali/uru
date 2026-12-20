#!/usr/bin/env python3
"""Host-side static tests for Uru's RP6 udev/module/backlight policy."""

import grp
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES_DIR = ROOT / "system_files/usr/lib/udev/rules.d"
MODULES_FILE = ROOT / "system_files/usr/lib/modules-load.d/uru-handheld.conf"
GROUP_RE = re.compile(r'(GROUP=")([^"]*)(")')


def replace_unknown_groups(text: str, existing: set[str]) -> str:
    return GROUP_RE.sub(
        lambda match: match.group(1)
        + (match.group(2) if match.group(2) in existing else "root")
        + match.group(3),
        text,
    )


class Rp6PolicyTest(unittest.TestCase):
    def test_expected_uru_rules_exist(self):
        expected = {
            "60-block-scheduler.rules",
            "60-fastrpc.rules",
            "60-uru-ntsync.rules",
            "60-uru-usb-autosuspend.rules",
            "61-uru-fastrpc.rules",
            "70-uru-inputplumber.rules",
            "70-uru-uinput.rules",
        }
        actual = {p.name for p in RULES_DIR.glob("*.rules")}
        self.assertEqual(actual, expected)

    def test_fastrpc_rule_escapes_udev_substitutions(self):
        text = (RULES_DIR / "60-fastrpc.rules").read_text()
        self.assertEqual(text.count("$${1#fastrpc-}"), 4)
        self.assertEqual(text.count("$${n%%-secure}"), 4)
        self.assertNotIn("n=${1#fastrpc-}", text)

    def test_block_scheduler_rule_targets_only_mmc(self):
        text = (RULES_DIR / "60-block-scheduler.rules").read_text()
        self.assertIn('KERNEL=="mmcblk[0-9]"', text)
        self.assertNotIn('"sd*', text)
        self.assertIn("read_ahead_kb", text)

    def test_unknown_groups_are_replaced_for_hosts_without_them(self):
        text = 'GROUP="wheel", MODE="0660"\nGROUP="input", MODE="0660"\n'
        self.assertEqual(
            replace_unknown_groups(text, {"root", "input"}),
            'GROUP="root", MODE="0660"\nGROUP="input", MODE="0660"\n',
        )

    def test_uru_rules_verify(self):
        udevadm = shutil.which("udevadm")
        if not udevadm:
            self.skipTest("udevadm not installed")
        verify = subprocess.run([udevadm, "verify", "--help"], capture_output=True)
        if verify.returncode != 0:
            self.skipTest("udevadm verify is not supported")
        # CI/dev hosts may not define target-only groups such as wheel. Syntax is
        # still verified by mapping unknown groups to root in temporary copies.
        existing = {entry.gr_name for entry in grp.getgrall()}
        with tempfile.TemporaryDirectory() as tmp:
            rules = []
            for source in sorted(RULES_DIR.glob("*.rules")):
                target = Path(tmp) / source.name
                target.write_text(replace_unknown_groups(source.read_text(), existing))
                rules.append(str(target))
            result = subprocess.run([udevadm, "verify", *rules], text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_no_backlight_acl_or_removed_rules(self):
        self.assertFalse((ROOT / "system_files/usr/libexec/armada/backlight-acl").exists())
        self.assertFalse((ROOT / "system_files/usr/lib/udev/rules.d/60-armada-perf-acls.rules").exists())
        for rule in RULES_DIR.glob("*.rules"):
            text = rule.read_text()
            self.assertNotIn("backlight-acl", text)
            self.assertNotIn("chmod go-w /sys/class/backlight", text)

    def test_module_list_is_rp6_minimal(self):
        modules = [
            line.strip()
            for line in MODULES_FILE.read_text().splitlines()
            if line.strip() and not line.startswith("#")
        ]
        self.assertEqual(
            modules,
            [
                "hid_steam",
                "hid_nintendo",
                "hid_playstation",
                "hid_sony",
                "rsinput",
                "cpufreq_conservative",
            ],
        )
        self.assertNotIn("retroid", modules)
        self.assertNotIn("mangmi_pocket_max", modules)

    def test_sysext_release_uses_sysext_level(self):
        os_release_builder = (ROOT / "build_files/40-uru.sh").read_text()
        sysext = (ROOT / "scripts/sysext.sh").read_text()
        readme = (ROOT / "README.md").read_text()
        self.assertIn('SYSEXT_LEVEL="${uru_version}"', os_release_builder)
        self.assertIn("SYSEXT_LEVEL=%s", sysext)
        self.assertIn("VERSION_ID=%s", sysext)
        self.assertIn("ID=_any", sysext)
        self.assertIn("SYSEXT_LEVEL", readme)
        self.assertNotIn("pinned to the device's booted `IMAGE_VERSION`", readme)

    def test_alsa_state_services_disabled(self):
        masker = (ROOT / "build_files/25-armada-files.sh").read_text()
        finalize = (ROOT / "build_files/50-finalize.sh").read_text()
        self.assertIn("alsa-state.service alsa-restore.service", masker)
        self.assertIn("rm -f /etc/alsa/state-daemon.conf", finalize)
        self.assertFalse(
            (ROOT / "system_files/usr/lib/systemd/system/alsa-state.service.d").exists()
        )
        self.assertFalse(
            (ROOT / "system_files/usr/lib/systemd/system/alsa-restore.service.d").exists()
        )

    def test_manifest_copy_is_used_instead_of_whole_tree(self):
        pkg_script = ROOT / "build_files/20-armada-packages.sh"
        files_script = ROOT / "build_files/25-armada-files.sh"
        self.assertTrue(pkg_script.is_file())
        self.assertTrue(files_script.is_file())
        self.assertFalse((ROOT / "build_files/20-armada.sh").exists())
        combined = pkg_script.read_text() + files_script.read_text()
        self.assertNotIn("cp -a /ctx/armada/system_files/. /", combined)
        self.assertIn("/ctx/integrations/armada/files.manifest", files_script.read_text())
        self.assertIn("/ctx/integrations/armada/overrides/.", files_script.read_text())
        self.assertNotIn("systemd-backlight@.service", pkg_script.read_text())
        self.assertIn("25-armada-files.sh", (ROOT / "build_files/build.sh").read_text())


if __name__ == "__main__":
    unittest.main(verbosity=2)
