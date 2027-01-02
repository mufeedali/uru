#!/bin/bash
set -euxo pipefail

# Pinned Armada package stages (isolated here so pieces such as the kernel or
# gaming stack can be replaced independently over time).

# ---------------------------------------------------------------------------
# 1. Armada non-KDE hardware, graphics, FEX, and gaming RPMs + assets
# ---------------------------------------------------------------------------
mkdir -p /usr/share/armada
cp -a /packages/mesa/turnip /usr/share/armada/turnip
cp -a /packages/mesa/flatpak-gl /usr/share/armada/flatpak-mesa
cp -al /usr/share/armada/turnip /usr/share/armada/flatpak-mesa/turnip

install -Dpm 0755 /packages/extest/libextest.so /usr/lib/extest/libextest.so

mkdir -p /usr/share/armada/waydroid
cp -a /packages/mesa-android/waydroid/vendor /usr/share/armada/waydroid/
install -Dm0644 /packages/mesa-x86/ArmadaMesa.sqsh /usr/share/fex-emu/RootFS/ArmadaMesa.sqsh

WINETRICKS_VER="20260125"
WINETRICKS_SHA256="431f82fc74000e6c864409f1d8fb495d696c03928808e3e8acffc45179312a7b"
curl --retry 3 --retry-delay 2 --retry-connrefused --retry-all-errors -fsSL -o /usr/bin/winetricks \
    "https://raw.githubusercontent.com/Winetricks/winetricks/${WINETRICKS_VER}/src/winetricks"
echo "${WINETRICKS_SHA256}  /usr/bin/winetricks" | sha256sum -c -
chmod 0755 /usr/bin/winetricks

armada_rpms=(
    /packages/networkmanager/*.rpm
    /packages/wpa_supplicant/*.rpm
    /packages/wireplumber/*.rpm
    /packages/armada-splash/*.rpm
    /packages/openabl-updater/*.rpm
    /packages/armada-ssc/*.rpm
    /packages/armada-logos/*.rpm
    /packages/scx-scheds/scx-scheds-[0-9]*.rpm
    /packages/scx-tools/scx-tools-[0-9]*.rpm
    /packages/dtbloader/dtbloader-*.rpm
    /packages/umtp-responder/umtp-responder-*.rpm
    /packages/mesa/mesa-*.fc45.armada.*.rpm
    /packages/mangohud/mangohud-*.fc45.armada.*.rpm
    /packages/qcom-va-driver/qcom-va-driver-[0-9]*.rpm
    /packages/inputplumber/inputplumber-*.rpm
    /packages/libssc/libssc-[0-9]*.rpm
    /packages/hexagonrpc/hexagonrpc-[0-9]*.rpm
    /packages/fastrpc/fastrpc-[0-9]*.rpm
    /packages/fastrpc/fastrpc-services-[0-9]*.rpm
    /packages/fastrpc/fastrpc-devel-[0-9]*.rpm
    /packages/fex/fex-emu-*.rpm
    /packages/fex-rootfs-archlinux/*.rpm
    /packages/protontricks/protontricks-[0-9]*.rpm
    /packages/jupiter-hw-support/*.rpm
    /packages/steamos-manager/steamos-manager-[0-9]*.rpm
    /packages/gamescope/terra-gamescope{,-libs}-[0-9]*.aarch64.rpm
    /packages/gamescope-session/gamescope-session-*.rpm
    /packages/gamescope-session-steam/gamescope-session-steam-*.rpm
    /packages/lepton/lepton-{guestos,armada}-[0-9]*.rpm
    /packages/armada-aurora/*.rpm
)

dnf5 -y install --allowerasing --setopt=install_weak_deps=False "${armada_rpms[@]}"

ensure_armada_rpm() {
    local pkg_name=$1
    local rpm_dir=$2
    case "$(rpm -q --qf '%{RELEASE}' "${pkg_name}" 2>/dev/null || true)" in
        *armada*) return 0 ;;
    esac
    dnf5 -y downgrade --allowerasing --setopt=install_weak_deps=False "${rpm_dir}"/*.rpm
}

ensure_armada_rpm NetworkManager /packages/networkmanager
ensure_armada_rpm wpa_supplicant /packages/wpa_supplicant
ensure_armada_rpm wireplumber /packages/wireplumber
ensure_armada_rpm mesa-vulkan-drivers /packages/mesa

# ---------------------------------------------------------------------------
# 2. Prebuilt kernel
# ---------------------------------------------------------------------------
shopt -s nullglob
tarballs=(/packages/kernel/armada-kernel-*.tar.zst)
if [[ "${#tarballs[@]}" -ne 1 ]]; then
    echo "ERROR: expected exactly one kernel tarball, found ${#tarballs[@]}" >&2
    exit 1
fi
TARBALL="${tarballs[0]}"
KVER="${TARBALL##*/armada-kernel-}"
KVER="${KVER%.tar.zst}"
CHECKSUM="${TARBALL}.sha256"

dnf5 -y remove kernel kernel-core kernel-modules kernel-modules-core 2>/dev/null || true
rm -rf /usr/lib/modules/*

[[ -f "${CHECKSUM}" ]] || { echo "ERROR: kernel checksum missing at ${CHECKSUM}" >&2; exit 1; }
(cd /packages/kernel && sha256sum -c "$(basename "${CHECKSUM}")")
tar --extract --zstd -f "${TARBALL}" -C /usr/
depmod -a "${KVER}" -b /

# ---------------------------------------------------------------------------
# 3. Steam bootstrap & Proton CachyOS
# ---------------------------------------------------------------------------
STEAM_BOOTSTRAP_HOME=/var/home/armada
STEAM_HOME="${STEAM_BOOTSTRAP_HOME}/.local/share/Steam"

(cd /packages/steam-bootstrap && sha256sum -c steam-bootstrap.tar.zst.sha256)
rm -rf "${STEAM_BOOTSTRAP_HOME}"
mkdir -p "${STEAM_BOOTSTRAP_HOME}"
tar --zstd -xf /packages/steam-bootstrap/steam-bootstrap.tar.zst -C "${STEAM_BOOTSTRAP_HOME}"
# sessions.d/steam reads this name to know when first-run setup is done.
grep -q CompletedOOBEStage1 "${STEAM_HOME}/steamrtarm64/steamui.so"
python3 /ctx/armada/build_files/verify-steam-bootstrap.py \
    "${STEAM_HOME}/package/steam_client_linux_arm64_stable_linuxarm64.installed" "${STEAM_HOME}"
rm -f /etc/steamos-oobe-image

mkdir -p /usr/share/steam/compatibilitytools.d
