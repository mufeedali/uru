#!/usr/bin/env python3
"""Host-side tests for uru-iwd-seed (NetworkManager profiles -> iwd known networks)."""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SEED = Path(__file__).resolve().parents[1] / "system_files/usr/libexec/uru/uru-iwd-seed"


def profile(ssid, security="", conn_extra="", wifi_extra=""):
    text = f"[connection]\nid=x\ntype=wifi\n{conn_extra}\n[wifi]\nmode=infrastructure\nssid={ssid}\n{wifi_extra}\n"
    if security:
        text += f"[wifi-security]\n{security}\n"
    return text


class IwdSeedTest(unittest.TestCase):
    def run_seed(self, profiles, existing=None):
        with tempfile.TemporaryDirectory() as tmp:
            nm, iwd = Path(tmp, "nm"), Path(tmp, "iwd")
            nm.mkdir()
            for i, text in enumerate(profiles):
                (nm / f"p{i}.nmconnection").write_text(text)
            if existing:
                iwd.mkdir()
                for name, text in existing.items():
                    (iwd / name).write_text(text)
            env = dict(os.environ, URU_NM_CONNECTIONS=str(nm), URU_IWD_STATE=str(iwd))
            subprocess.run([sys.executable, "-I", str(SEED)], env=env, check=True, capture_output=True)
            return {p.name: (p.read_text(), p.stat().st_mode & 0o777) for p in iwd.iterdir()}

    def test_psk_profiles(self):
        out = self.run_seed([
            profile("Home Net", "key-mgmt=wpa-psk\npsk=hunter22=:x"),
            profile("KFON@Wi-Fi", "key-mgmt=sae\npsk=correcthorse", wifi_extra="hidden=true",
                    conn_extra="autoconnect=false"),
            profile("Raw", "key-mgmt=wpa-psk\npsk=" + "ab" * 32),
        ])
        self.assertEqual(out["Home Net.psk"], ("[Security]\nPassphrase=hunter22=:x\n", 0o600))
        name = "=" + b"KFON@Wi-Fi".hex() + ".psk"
        self.assertEqual(out[name][0], "[Security]\nPassphrase=correcthorse\n[Settings]\nHidden=true\nAutoConnect=false\n")
        self.assertEqual(out["Raw.psk"][0], "[Security]\nPreSharedKey=" + "ab" * 32 + "\n")

    def test_open_and_byte_list_ssid(self):
        out = self.run_seed([profile("67;97;102;101;")])
        self.assertEqual(out, {"Cafe.open": ("\n", 0o600)})

    def test_skips(self):
        out = self.run_seed([
            profile("Agent", "key-mgmt=wpa-psk\npsk-flags=1"),
            profile("Corp", "key-mgmt=wpa-eap"),
            profile("Hotspot", "key-mgmt=wpa-psk\npsk=password1", wifi_extra="mode=ap").replace("mode=infrastructure\n", ""),
            "[connection]\nid=usb\ntype=ethernet\n",
        ])
        self.assertEqual(out, {})

    def test_existing_iwd_file_kept(self):
        out = self.run_seed([profile("Home", "key-mgmt=wpa-psk\npsk=newpassword")],
                            existing={"Home.psk": "[Security]\nPassphrase=oldpassword\n"})
        self.assertEqual(out["Home.psk"][0], "[Security]\nPassphrase=oldpassword\n")


if __name__ == "__main__":
    unittest.main()
