#!/bin/bash
set -euxo pipefail

# Temporary upstream Armada integration layer (isolated here so pieces such as
# the kernel or gaming stack can be replaced independently over time).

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
curl --retry 3 --retry-delay 2 -fsSL -o /usr/bin/winetricks \
    "https://raw.githubusercontent.com/Winetricks/winetricks/${WINETRICKS_VER}/src/winetricks"
echo "${WINETRICKS_SHA256}  /usr/bin/winetricks" | sha256sum -c -
chmod 0755 /usr/bin/winetricks

armada_rpms=(
    /packages/networkmanager/*.rpm
    /packages/wpa_supplicant/*.rpm
    /packages/wireplumber/*.rpm
    /packages/armada-splash/*.rpm
    /packages/openabl-updater/*.rpm
    /packages/armada-rgb/*.rpm
    /packages/armada-ssc/*.rpm
    /packages/armada-logos/*.rpm
    /packages/scx-scheds/scx-scheds-[0-9]*.rpm
    /packages/dtbloader/dtbloader-*.rpm
    /packages/umtp-responder/umtp-responder-*.rpm
    /packages/mesa/mesa-*.fc44.armada.*.rpm
    /packages/mangohud/mangohud-*.fc44.armada.*.rpm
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
# 2. Prebuilt kernel + firmware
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

mkdir -p /usr/lib/firmware
cp -a /ctx/armada/system_files/usr/lib/firmware/. /usr/lib/firmware/

# ---------------------------------------------------------------------------
# 3. Steam bootstrap & Proton CachyOS
# ---------------------------------------------------------------------------
STEAM_BOOTSTRAP_HOME=/var/home/armada
STEAM_HOME="${STEAM_BOOTSTRAP_HOME}/.local/share/Steam"

(cd /packages/steam-bootstrap && sha256sum -c steam-bootstrap.tar.zst.sha256)
rm -rf "${STEAM_BOOTSTRAP_HOME}"
mkdir -p "${STEAM_BOOTSTRAP_HOME}"
tar --zstd -xf /packages/steam-bootstrap/steam-bootstrap.tar.zst -C "${STEAM_BOOTSTRAP_HOME}"
python3 /ctx/armada/build_files/verify-steam-bootstrap.py \
    "${STEAM_HOME}/package/steam_client_steamdeck_stable_linuxarm64.installed" "${STEAM_HOME}"
rm -f /etc/steamos-oobe-image

mkdir -p /usr/share/steam/compatibilitytools.d
cp -a /packages/proton-cachyos/proton-cachyos-11.0-arm64 /usr/share/steam/compatibilitytools.d/

# ---------------------------------------------------------------------------
# 4. Armada system files (excluding KDE/Plasma) + Decky plugins
# ---------------------------------------------------------------------------
cp -a /ctx/armada/system_files/. /

rm -rf \
    /etc/pki/containers/armada*.pub \
    /etc/sddm.conf.d \
    /etc/xdg/autostart/armada-desktop-bootstrap.desktop \
    /etc/xdg/krunnerrc \
    /etc/xdg/kscreenlockerrc \
    /etc/xdg/kwinrulesrc \
    /usr/bin/armada-nested-desktop \
    /usr/lib/armada/plasma-session-lib \
    /usr/lib/sddm \
    /usr/lib/systemd/system/armada-session-default.service \
    /usr/lib/systemd/system/sddm.service.d \
    /usr/lib/systemd/user/armada-steam-default-session.service \
    /usr/libexec/armada/armada-plasma-session \
    /usr/libexec/armada/steam-default-session \
    /usr/share/armada/plasma \
    /usr/share/applications/armada-return-to-gamemode.desktop \
    /usr/share/kde-settings \
    /usr/share/plasma \
    /usr/share/wayland-sessions/armada-plasma.desktop \
    /usr/share/wayland-sessions/armada-plasma-mobile.desktop

# RP6 owns its udev/module policy in Uru's system_files overlay. Drop Armada's
# multi-device rules, debug hook, and module list before Uru's overlay lands.
rm -f \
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
    /usr/libexec/armada/backlight-acl \
    /usr/libexec/armada/save-devcoredump \
    /usr/lib/systemd/system/armada-save-devcoredump@.service \
    /usr/lib/tmpfiles.d/armada-devcoredump.conf \
    /usr/lib/modules-load.d/armada-handheld.conf

for source in /usr/share/armada/ssc/*/SOURCE; do
    hashes=$(sed -n 's/^adsp_sha256=//p' "${source}")
    [[ -n "${hashes}" ]] || { echo "ERROR: ${source} records no ADSP firmware hashes" >&2; exit 1; }
    for entry in ${hashes}; do
        firmware="/usr/lib/firmware/${entry%%:*}"
        shipped=$(sha256sum "${firmware}" 2>/dev/null | cut -d' ' -f1)
        [[ "${shipped}" == "${entry#*:}" ]] || { echo "ERROR: SSC mismatch for ${firmware}" >&2; exit 1; }
    done
done

rm -f /usr/share/wireplumber/wireplumber.conf.d/media-role-nodes.conf
ln -sf libbz2.so.1 /usr/lib64/libbz2.so.1.0
ln -sf libz.so.1 /usr/lib64/libz.so
python3 /usr/lib/armada/armada_fex_thunks.py /usr/share/fex-emu/ThunksDB.json

splash_font="$(rpm -ql google-noto-sans-mono-fonts | grep -m1 '/NotoSansMono-SemiBold\.ttf$')"
[[ -n "${splash_font}" ]]
ln -sf "${splash_font}" /usr/share/armada/splash/font.ttf

install -Dpm 0755 /ctx/armada/build_files/vendor/mkbootimg/mkbootimg.py /usr/libexec/armada/mkbootimg.py
install -Dpm 0755 /ctx/armada/build_files/vendor/mkbootimg/gki/generate_gki_certificate.py \
    /usr/libexec/armada/gki/generate_gki_certificate.py
sha256sum -c <<'EOF'
37d84b3d162e0bc62e36c1f4e1c63c85ea0caa9f29be023eb2f8efe006ad948c  /usr/libexec/armada/mkbootimg.py
1bb1feec68a13da18d581aa2c631798f86f6bc10b55d587b2dd31446a0f8a203  /usr/libexec/armada/gki/generate_gki_certificate.py
EOF

find /etc/NetworkManager/system-connections -name '*.nmconnection' \
    -exec chmod 0600 {} + -exec chown root:root {} + 2>/dev/null || true

bash /ctx/armada/build_files/install-decky-plugin.sh /ctx/armada/decky/armada-control /packages/decky-dist \
    /usr/share/decky-plugins/armada-control
bash /ctx/armada/build_files/install-decky-plugin.sh /ctx/armada/decky/armada-store /packages/decky-store-dist \
    /usr/share/decky-plugins/armada-store
bash /ctx/armada/build_files/install-decky-plugin.sh /ctx/armada/decky/armada-emulation /packages/decky-emulation-dist \
    /usr/share/decky-plugins/armada-emulation
test -f /usr/share/decky-plugins/armada-store/catalog-v1.json
chmod 0755 /usr/lib/decky-loader/armada-decky-sync /usr/lib/decky-loader/armada-decky-loader

decky_releases="$(
    curl --retry 12 --retry-delay 10 -fsSL \
        'https://api.github.com/repos/SteamDeckHomebrew/decky-loader/releases?per_page=100'
)"
for ui in webpack vite; do
    release="$(jq -r --arg ui "${ui}" '
        def ver: .tag_name | capture("^v(?<a>[0-9]+)\\.(?<b>[0-9]+)\\.(?<c>[0-9]+)(-pre(?<p>[0-9]+))?$")
            | [(.a, .b, .c | tonumber), (if .p then 0 else 1 end), (.p // "0" | tonumber)];
        [.[] | select(.draft | not) | {r: ., v: ver}
             | select(if $ui == "vite" then .v[0] >= 4 else .v[0] < 4 and (.r.prerelease | not) end)]
        | sort_by([(.r.prerelease | not), .v]) | last | .r
        | [.tag_name, (.assets[] | select(.name == "PluginLoader-arm64") | .browser_download_url, .digest)]
        | @tsv' <<<"${decky_releases}")"
    IFS=$'\t' read -r tag url digest <<<"${release}"
    [[ -n "${tag}" && "${url}" == https://* && "${digest}" == sha256:* ]]
    install -d -m 0755 "/usr/share/decky-loader/${ui}"
    curl --retry 12 --retry-delay 10 -fL -o "/usr/share/decky-loader/${ui}/PluginLoader" "${url}"
    sha256sum -c <<<"${digest#sha256:}  /usr/share/decky-loader/${ui}/PluginLoader"
    chmod 0755 "/usr/share/decky-loader/${ui}/PluginLoader"
    printf '%s\n' "${tag}" >"/usr/share/decky-loader/${ui}/.loader.version"
done
decky_webpack_tag="$(</usr/share/decky-loader/webpack/.loader.version)"

decky_service_tmp="$(mktemp)"
curl --retry 12 --retry-delay 10 -fsSL \
    "https://raw.githubusercontent.com/SteamDeckHomebrew/decky-loader/${decky_webpack_tag}/dist/plugin_loader-release.service" \
    | sed 's#${HOMEBREW_FOLDER}#/var/home/armada/homebrew#g' >"${decky_service_tmp}"
install -D -m 0644 "${decky_service_tmp}" /etc/systemd/system/plugin_loader.service
rm -f "${decky_service_tmp}"

# ---------------------------------------------------------------------------
# 5. Armada systemd units + initramfs
# ---------------------------------------------------------------------------
systemctl disable getty@tty1.service || true
systemctl disable sshd.service || true
systemctl disable armada-mtp.service || true
systemctl disable waydroid-container.service

systemctl enable \
    seatd.service \
    armada-input-calibration.service \
    armada-controller-type.service \
    inputplumber.service \
    inputplumber-suspend.service \
    armada-ssc.service \
    armada-guestos.service \
    armada-container-binfmt.service \
    usr-share-guestos-android.mount \
    armada-device-quirks.service \
    armada-panel-calibration.service \
    armada-rgb.service \
    armada-rgb-brightness-watch.service \
    armada-rgb-brightness-watch.path \
    armada-fixups.service \
    armada-update-reserve.service \
    armada-installer-visibility.service \
    armada-steamapps.service \
    armada-powerd.service \
    armada-control.service \
    steamos-manager.service \
    armada-bootimg-sync.service \
    armada-esp-rename.service \
    armada-boot-hotkeys.service \
    armada-flatpak-setup.service \
    armada-waydroid-input.service \
    armada-splash-stall.service \
    armada-splash-early.service \
    armada-splash-reboot-screen.service \
    armada-splash-poweroff-screen.service \
    armada-decky-sync.service \
    plugin_loader.service \
    armada-decky-ui.path

systemctl --global enable \
    steamos-manager.service \
    steamos-manager-session-cleanup.service \
    armada-steam-charging-eta.service

login1_policy=/usr/share/polkit-1/actions/org.freedesktop.login1.policy
grep -q 'imply.*set-wall-message' "${login1_policy}"
sed -i '/imply.*set-wall-message/d' "${login1_policy}"

# Keep systemd-backlight@.service available: it saves/restores the panel level
# across reboots, and its udev rule would otherwise request a masked unit on
# every brightness change (fade) event.
systemctl mask \
    bootc-fetch-apply-updates.timer \
    bootloader-update.service \
    irqbalance.service \
    adsprpcd.service adsprpcd@.service adsprpcd_audiopd.service adsprpcd_audiopd@.service \
    sdsprpcd.service cdsp1rpcd.service cdsprpcd@.service gdsp0rpcd.service gdsp1rpcd.service \
    systemd-hibernate.service systemd-hybrid-sleep.service systemd-suspend-then-hibernate.service \
    flatpak-add-fedora-repos.service
systemctl --global mask steamos-manager-configure-cecd.service
