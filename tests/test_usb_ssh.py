#!/usr/bin/env python3
"""Host-side static tests for Uru's SSH-over-USB setup."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SYSTEM = ROOT / "system_files"


class UsbSshTest(unittest.TestCase):
    def test_networkmanager_and_dnsmasq(self):
        nm = (SYSTEM / "etc/NetworkManager/system-connections/uru-usb.nmconnection").read_text()
        self.assertIn("id=uru-usb", nm)
        self.assertIn("interface-name=usb0", nm)
        self.assertIn("zone=trusted", nm)
        self.assertIn("autoconnect=true", nm)
        self.assertIn("address1=172.16.43.1/24", nm)
        self.assertIn("link-local=enabled", nm)
        self.assertIn("method=link-local", nm)

        tmpfiles = (SYSTEM / "etc/tmpfiles.d/uru-usb.conf").read_text()
        self.assertIn(
            "z /etc/NetworkManager/system-connections/uru-usb.nmconnection 0600 root root -",
            tmpfiles,
        )

        dnsmasq = (SYSTEM / "etc/dnsmasq.d/uru-usb.conf").read_text()
        self.assertIn("interface=usb0", dnsmasq)
        self.assertIn("bind-dynamic", dnsmasq)
        self.assertIn("port=0", dnsmasq)
        self.assertIn("leasefile-ro", dnsmasq)
        self.assertIn("dhcp-range=172.16.43.10,172.16.43.250,255.255.255.0,10m", dnsmasq)
        self.assertIn("dhcp-option=option:router", dnsmasq)

    def test_usb_signaller_and_build_wiring(self):
        cfg = (SYSTEM / "etc/usb-signaller/usb-signaller.toml").read_text()
        self.assertIn('default_mode = "developer_mode"', cfg)
        # 1D6B:0103 is link-local only in systemd's hwdb; hosts must lease DHCP.
        for section in ("[developer_mode]", "[tethering_mode]"):
            self.assertIn(section + "\nid_product = 0x0104", cfg)

        service = (SYSTEM / "usr/lib/systemd/system/usb-signaller-developer-mode.service").read_text()
        self.assertIn(
            "ExecStart=/usr/sbin/dnsmasq -k --conf-file=/etc/dnsmasq.d/uru-usb.conf",
            service,
        )

        dropin = (
            SYSTEM / "usr/lib/systemd/system/usb-signaller.service.d/10-uru-libcomposite.conf"
        ).read_text()
        self.assertIn("Requires=modprobe@libcomposite.service", dropin)
        self.assertIn("After=sys-kernel-config.mount modprobe@libcomposite.service", dropin)

        rule = (SYSTEM / "usr/lib/udev/rules.d/90-uru-usb0-managed.rules").read_text()
        self.assertIn('ENV{INTERFACE}=="usb0"', rule)
        self.assertIn('ENV{NM_UNMANAGED}="0"', rule)

        base = (ROOT / "build_files/10-base.sh").read_text()
        for pkg in ("dnsmasq", "openssh-server"):
            self.assertIn(pkg, base)
        setup = (ROOT / "build_files/30-mechanix.sh").read_text()
        self.assertIn("usb-signaller", setup)
        enable = (ROOT / "build_files/40-uru.sh").read_text()
        for unit in ("sshd.service", "usb-signaller.service"):
            self.assertIn(unit, enable)
        self.assertIn("chmod 0600 /etc/NetworkManager/system-connections/uru-usb.nmconnection", enable)


if __name__ == "__main__":
    unittest.main(verbosity=2)
