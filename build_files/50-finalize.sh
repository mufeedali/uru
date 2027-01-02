#!/bin/bash
set -euxo pipefail

# ---------------------------------------------------------------------------
# 1. Remove unrelated firmware, AWS SDK, and build-only tools
# ---------------------------------------------------------------------------
dnf5 -y remove --no-autoremove \
    amd-gpu-firmware \
    amd-ucode-firmware \
    brcmfmac-firmware \
    cirrus-audio-firmware \
    intel-audio-firmware \
    intel-gpu-firmware \
    mt7xxx-firmware \
    nvidia-gpu-firmware \
    nxpwireless-firmware \
    qcom-wwan-firmware \
    realtek-firmware \
    tiwilink-firmware \
    python3-boto3 \
    python3-botocore \
    python3-s3transfer \
    binutils

rm -rf \
    /usr/lib/binfmt.d/qemu-*.conf \
    /usr/lib/firmware/amdgpu \
    /usr/lib/firmware/amd-ucode \
    /usr/lib/firmware/brcm \
    /usr/lib/firmware/cirrus \
    /usr/lib/firmware/cypress \
    /usr/lib/firmware/intel \
    /usr/lib/firmware/i915 \
    /usr/lib/firmware/iwlwifi-* \
    /usr/lib/firmware/mediatek \
    /usr/lib/firmware/mrvl \
    /usr/lib/firmware/nvidia \
    /usr/lib/firmware/nxp \
    /usr/lib/firmware/rtw89 \
    /usr/lib/firmware/rtl_nic \
    /usr/lib/firmware/ti-connectivity \
    /usr/lib/firmware/xe

# ---------------------------------------------------------------------------
# 2. Verify required/forbidden packages and patched releases
# ---------------------------------------------------------------------------
for required in \
    qcom-firmware \
    atheros-firmware \
    bootc \
    podman \
    skopeo \
    gamescope-session \
    newt \
    python-unversioned-command \
    lsb_release \
    fuse-libs \
    sdl2-compat \
    greetd \
    oo7-daemon \
    pam_oo7 \
    mechanix-compositor \
    mechanix-launcher \
    mechanix-session \
    mxbrightnessd \
    mxclockd \
    sound-theme-freedesktop \
    mxconfig \
    mxpowerd \
    mechanix-flutter-engine \
    mechanix-settings \
    mechanix-files \
    mechanix-terminal \
    usb-signaller \
    dnsmasq; do
    rpm -q "${required}" >/dev/null || { echo "ERROR: missing required package: ${required}" >&2; exit 1; }
done

for forbidden in \
    plymouth \
    power-profiles-daemon \
    tuned \
    tuned-ppd \
    plasma-workspace \
    plasma-desktop \
    plasma-mobile \
    kwin \
    powerdevil \
    sddm \
    mxconf \
    mxsearch \
    mechanix-wallpapers; do
    if rpm -q "${forbidden}" >/dev/null 2>&1; then
        echo "ERROR: forbidden package got installed: ${forbidden}" >&2
        exit 1
    fi
done

for package in \
    armada-jupiter-hw-support \
    armada-splash \
    armada-logos \
    armada-ssc \
    fex-emu-utils \
    fex-emu-rootfs-archlinux \
    terra-gamescope \
    terra-gamescope-libs \
    gamescope-session \
    gamescope-session-steam \
    fastrpc \
    hexagonrpc \
    inputplumber \
    mangohud \
    mesa-vulkan-drivers \
    NetworkManager \
    wireplumber \
    protontricks \
    steamos-manager \
    umtp-responder; do
    case "$(rpm -q --qf '%{release}' "${package}" 2>/dev/null)" in
        *armada*) ;;
        *) echo "ERROR: patched .armada package not installed: ${package}" >&2; exit 1 ;;
    esac
done
# libssc is Uru's build of Armada's recipe (packages/libssc), without Terra's tooling.
case "$(rpm -q --qf '%{release}' libssc 2>/dev/null)" in
    *uru*) ;;
    *) echo "ERROR: Uru's libssc build not installed" >&2; exit 1 ;;
esac

# RP6 udev/permission policy is Uru-owned; ensure audited Armada leftovers are
# gone and our minimal rule/module set landed.
for removed in \
    /usr/libexec/armada/backlight-acl \
    /usr/libexec/armada/save-devcoredump \
    /usr/lib/systemd/system/armada-save-devcoredump@.service \
    /usr/lib/tmpfiles.d/armada-devcoredump.conf \
    /usr/lib/modules-load.d/armada-handheld.conf \
    /usr/lib/udev/rules.d/60-armada-block-scheduler.rules \
    /usr/lib/udev/rules.d/60-armada-ntsync.rules \
    /usr/lib/udev/rules.d/60-armada-perf-acls.rules \
    /usr/lib/udev/rules.d/60-armada-usb-autosuspend.rules \
    /usr/lib/udev/rules.d/61-armada-fastrpc.rules \
    /usr/lib/udev/rules.d/70-armada-devcoredump.rules \
    /usr/lib/udev/rules.d/70-armada-inputplumber.rules \
    /usr/lib/udev/rules.d/70-armada-uinput.rules \
    /usr/lib/udev/rules.d/99-konkr-pfe-audio-nosleep.rules \
    /usr/lib/udev/rules.d/99-mangmi-wsa881x-nosleep.rules \
    /usr/lib/udev/rules.d/99-wcd938x-nosleep.rules \
    /usr/lib/modules-load.d/inputplumber-hrtimer.conf; do
    [[ ! -e "${removed}" ]] || { echo "ERROR: removed Armada file still present: ${removed}" >&2; exit 1; }
done
! systemctl -q is-enabled nfs-client.target 2>/dev/null || { echo "ERROR: nfs-client.target still enabled" >&2; exit 1; }
! systemctl -q is-enabled armada-controller-type.service 2>/dev/null || { echo "ERROR: armada-controller-type.service enabled beside uru-gamepad-target" >&2; exit 1; }
for owned in \
    /usr/lib/modules-load.d/uru-handheld.conf \
    /usr/lib/udev/rules.d/60-block-scheduler.rules \
    /usr/lib/udev/rules.d/60-fastrpc.rules \
    /usr/lib/udev/rules.d/60-uru-ntsync.rules \
    /usr/lib/udev/rules.d/60-uru-usb-autosuspend.rules \
    /usr/lib/udev/rules.d/61-uru-fastrpc.rules \
    /usr/lib/udev/rules.d/70-uru-inputplumber.rules \
    /usr/lib/udev/rules.d/70-uru-uinput.rules; do
    test -f "${owned}" || { echo "ERROR: missing Uru-owned file: ${owned}" >&2; exit 1; }
done

# ---------------------------------------------------------------------------
# 3. Strip dnf5 so the runtime host is distroless
# ---------------------------------------------------------------------------
dnf5 -y clean all

present=()
for pkg in dnf5-plugins dnf5 yum dnf; do
    if rpm -q "${pkg}" >/dev/null 2>&1; then
        present+=("${pkg}")
    fi
done
if [[ "${#present[@]}" -gt 0 ]]; then
    rpm -e "${present[@]}"
fi

for lib in libdnf5-cli libdnf5; do
    if rpm -q "${lib}" >/dev/null 2>&1; then
        rpm -e "${lib}" 2>/dev/null || true
    fi
done

hash -r
if command -v dnf5 >/dev/null 2>&1 || command -v dnf >/dev/null 2>&1; then
    echo "ERROR: dnf/dnf5 still present after distroless strip" >&2
    exit 1
fi

rm -rf \
    /etc/dnf \
    /etc/yum.repos.d \
    /var/cache/dnf \
    /var/cache/libdnf5 \
    /var/lib/dnf \
    /var/log/dnf5.log* \
    /var/lib/mechanix

rpm -q bootc rpm-ostree >/dev/null

# ---------------------------------------------------------------------------
# 4. Tag Chunkah components for small delta updates + rebuild ld.so.cache
# ---------------------------------------------------------------------------
python3 -c 'import os,sys; [os.setxattr(p,"user.component",b"turnip") for p in sys.argv[1:]]' \
    /usr/share/armada/turnip /usr/share/armada/flatpak-mesa

python3 -c 'import os,sys; os.setxattr(sys.argv[1],"user.component",b"steam")' \
    /var/home/armada/.local/share/Steam


python3 - <<'PY'
import os
import subprocess

groups = {
    "mechanix": (
        [
            "mechanix-compositor",
            "mechanix-launcher",
            "mechanix-session",
            "mxbrightnessd",
            "mxclockd",
            "mxconfig",
            "mxpowerd",
        ],
        ["/usr/libexec/uru/uru-mechanix-display"],
    ),
    "mechanix-apps": (
        [
            "mechanix-flutter-engine",
            "mechanix-flutter-engine-data",
            "mechanix-settings",
            "mechanix-files",
            "mechanix-terminal",
            "mechanix-calculator",
            "mechanix-clock",
            "mechanix-notes",
            "mechanix-music",
        ],
        [],
    ),
    "mechanix-browser": (["mechanix-browser"], []),
}

for component, (pkgs, extra) in groups.items():
    paths = set(subprocess.check_output(["rpm", "-ql", *pkgs], text=True).splitlines())
    paths.update(extra)
    tagged = 0
    for p in sorted(paths):
        if p.startswith("/usr/") and os.path.isfile(p) and not os.path.islink(p):
            os.setxattr(p, "user.component", component.encode())
            tagged += 1
    if tagged == 0:
        raise SystemExit(f"ERROR: no files tagged with user.component={component}")
    print(f"Tagged {tagged} files with user.component={component}")
PY

ldconfig -X
test -s /etc/ld.so.cache
ldconfig -p >/dev/null

# /etc/tunables.conf (from Armada) turns off 2 MB malloc heap pages; ldconfig only warns when glibc
# renames or drops a tunable.
/lib/ld-linux-aarch64.so.1 --list-tunables | grep '^glibc\.malloc\.hugetlb: 0x0 '
