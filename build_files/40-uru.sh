#!/bin/bash
set -euxo pipefail

# Uru system overlay, OTA target, user setup, and OS identity.
cp -a /ctx/system_files/. /

chmod 0755 /usr/libexec/armada/* /usr/libexec/os-session-select /usr/libexec/uru/*
update-desktop-database -q /usr/share/applications

# Point OTA updates at Uru's GHCR repository.
uru_registry="${URU_IMAGE_REGISTRY:-ghcr.io/mufeedali/uru}"
sed -i \
    -e "s|^ARMADA_CANONICAL_REGISTRY=.*|ARMADA_CANONICAL_REGISTRY=\"${uru_registry}\"|" \
    -e "s|^ARMADA_LEGACY_REGISTRY=.*|ARMADA_LEGACY_REGISTRY=\"${uru_registry}\"|" \
    /usr/lib/armada/update-lib
grep -qxF "ARMADA_CANONICAL_REGISTRY=\"${uru_registry}\"" /usr/lib/armada/update-lib

# Create default user & group memberships after all sysusers.d entries land.
systemd-sysusers
for group in wheel video render input audio seat gamemode fastrpc; do
    gid=$(getent group "${group}" | cut -d: -f3)
    [[ -n "${gid}" ]] || { echo "ERROR: missing group: ${group}" >&2; exit 1; }
    if ! grep -q "^${group}:" /etc/group; then
        echo "${group}:x:${gid}:armada" >> /etc/group
    elif ! id -nG armada | grep -qw "${group}"; then
        gpasswd -a armada "${group}"
    fi
done

# Ensure greetd can drive backlight/sensors (video group) for mxbrightnessd on the greeter.
for group in video render input seat; do
    gid=$(getent group "${group}" | cut -d: -f3)
    [[ -n "${gid}" ]] || continue
    if ! grep -q "^${group}:" /etc/group; then
        echo "${group}:x:${gid}:greetd" >> /etc/group
    elif ! id -nG greetd | grep -qw "${group}"; then
        gpasswd -a greetd "${group}"
    fi
done

install -d -m 0700 -o armada -g armada /var/home/armada
chmod 0700 /var/home/armada
cp -af /etc/skel/. /var/home/armada/
chown -R armada:armada /var/home/armada
echo 'armada:armada' | chpasswd

cat > /etc/sudoers.d/uru-user <<'EOF'
%wheel ALL=(ALL) NOPASSWD: /usr/libexec/armada/session-control switch-desktop
%wheel ALL=(ALL) NOPASSWD: /usr/libexec/armada/session-control switch-gamemode
%wheel ALL=(ALL) NOPASSWD: /usr/bin/systemctl poweroff
%wheel ALL=(ALL) NOPASSWD: /usr/bin/systemctl reboot
%wheel ALL=(ALL) NOPASSWD: /usr/libexec/armada/armada-installer *
EOF
chmod 0440 /etc/sudoers.d/uru-user

# Configure os-release (preserve Fedora VERSION_ID for ID_LIKE="fedora" checks).
os_release=/usr/lib/os-release
base_version_id=$(
    source "${os_release}"
    printf '%s' "${VERSION_ID:-}"
)
[[ -n "${base_version_id}" && "${base_version_id}" != *[!a-z0-9._-]* ]]
uru_version=$(</usr/lib/armada/version)
[[ -n "${uru_version}" && "${uru_version}" != *[!a-z0-9._-]* ]]

cat >"${os_release}" <<EOF
NAME="Uru"
VERSION="${uru_version}"
ID=uru
ID_LIKE="fedora"
VERSION_ID="${base_version_id}"
BUILD_ID="${uru_version}"
PRETTY_NAME="Uru ${uru_version}"
DEFAULT_HOSTNAME=uru
LOGO=armada-logo
ANSI_COLOR="1"
IMAGE_ID=uru
IMAGE_VERSION="${uru_version}"
SYSEXT_LEVEL="${uru_version}"
HOME_URL="https://github.com/mufeedali/uru"
BUG_REPORT_URL="https://github.com/mufeedali/uru/issues"
EOF
chmod 0644 "${os_release}"
printf 'Uru release %s (%s)\n' "${base_version_id}" "${uru_version}" >"$(readlink -f /etc/system-release)"
ln -sfnT ../usr/lib/os-release /etc/os-release

# Backport Fedora 45's pam_oo7.so hooks into Fedora 44's greetd & passwd PAM
# stacks so password login through mechanix-greeter unlocks oo7 automatically
# and password changes stay in sync (never on the lockscreen PAM stack).
if ! grep -q 'pam_oo7\.so' /etc/pam.d/greetd; then
    sed -i \
        -e '/pam_gnome_keyring\.so$/a -auth       optional    pam_oo7.so' \
        -e '/pam_gnome_keyring\.so auto_start$/a -session    optional    pam_oo7.so auto_start' \
        /etc/pam.d/greetd
fi
grep -qE '^-?auth[[:space:]]+optional[[:space:]]+pam_oo7\.so$' /etc/pam.d/greetd
grep -qE '^-?session[[:space:]]+optional[[:space:]]+pam_oo7\.so[[:space:]]+auto_start$' /etc/pam.d/greetd

if [[ -f /etc/pam.d/passwd ]] && ! grep -q 'pam_oo7\.so' /etc/pam.d/passwd; then
    sed -i \
        -e '/pam_gnome_keyring\.so/a -password   optional    pam_oo7.so' \
        /etc/pam.d/passwd
    grep -qE '^-?password[[:space:]]+optional[[:space:]]+pam_oo7\.so' /etc/pam.d/passwd
fi

systemctl enable \
    greetd.service \
    sshd.service \
    usb-signaller.service \
    bluetooth.service \
    polkit-agent-helper.socket \
    systemd-sysext.service \
    uru-gamepad-target.service \
    uru-pwrkey-guard.service \
    iwd.service \
    uru-leds.service
chmod 0600 /etc/NetworkManager/system-connections/uru-usb.nmconnection
# oo7-daemon ships no D-Bus activation file, so it must start with the user session.
# mxclockd schedules alarms/timers for the session; enable it so saved timers and
# alarms restore as soon as the graphical session starts (D-Bus activation is
# also installed).
systemctl --global enable oo7-daemon.service mxclockd.service uru-gamepad-desktop.service
# CLOCK_REALTIME_ALARM needs CAP_WAKE_ALARM so alarms can wake the RP6.
setcap cap_wake_alarm+ep /usr/bin/mxclockd
# Uru uses greetd, not SDDM: steamos-manager only exports SessionManagement1
# when SDDM's holo.conf marker exists, so its SDDM temp-session cleanup unit
# cannot run here (and Uru's session-control handles switching itself).
systemctl --global disable steamos-manager-session-cleanup.service 2>/dev/null || true
systemctl set-default graphical.target
# Game Mode relaunches itself under greetd (no SDDM relogin), from the greeter and Steam's switch too.
for s in /usr/share/wayland-sessions/gamescope-session-steam.desktop /usr/share/wayland-sessions/gamescope-wayland.desktop; do
    sed -i 's|^Exec=gamescope-session-plus steam$|Exec=/usr/libexec/uru/uru-gamemode-session|' "${s}"
    grep -qx 'Exec=/usr/libexec/uru/uru-gamemode-session' "${s}"
done
# No NFS mounts on a handheld (enable the target to mount NFS); no network root either, so the
# initramfs below omits nfs/cifs, whose module started rpcbind and rpc.statd in early boot.
# InputPlumber's IIO trigger module is for polled IMUs: this kernel lacks it, the RP6 IMU uses armada-ssc.
systemctl disable nfs-client.target 2>/dev/null || true
rm -f /usr/lib/modules-load.d/inputplumber-hrtimer.conf

# Generate initramfs after os-release is configured so /etc/initrd-release
# identifies Uru (and before 50-finalize.sh removes binutils).
KVER="$(ls /usr/lib/modules)"
IMG="/usr/lib/modules/${KVER}/initramfs.img"
mkdir -p /var/roothome

early_firmware=(
    /usr/lib/firmware/qcom/gen71700_sqe.fw
    /usr/lib/firmware/qcom/gen71700_gmu.bin
    /usr/lib/firmware/qcom/sm7750/retroidpocket/duo/gen70e00_zap.mbn
    /usr/lib/firmware/qcom/sm7750/retroidpocket/duo/adsp.mbn
    /usr/lib/firmware/qcom/sm7750/retroidpocket/duo/adsp_dtb.mbn
)

dracut \
    --force \
    --no-hostonly \
    --reproducible \
    --kver "${KVER}" \
    --add ostree \
    --add armada-splash \
    --add armada-ostree-fallback \
    --omit "nfs cifs" \
    --install "${early_firmware[*]}" \
    "${IMG}" "${KVER}"

required=(
    usr/lib/systemd/system/armada-splash-initrd.service
    usr/lib/systemd/system/dracut-pre-mount.service.d/armada-splash.conf
    usr/libexec/armada/armada-splash
    usr/libexec/armada/armada-splash-launcher
    usr/libexec/armada/device-env
    usr/share/armada/splash/splash.asp
    usr/libexec/armada/armada-ostree-fallback
    usr/lib/systemd/system/ostree-prepare-root.service.d/armada-fallback.conf
    usr/lib/ostree/ostree-prepare-root
    "${early_firmware[@]#/}"
)

lsinitrd "${IMG}" | awk '
    BEGIN {
        count = ARGC - 1
        for (i = 1; i <= count; i++) { paths[i] = ARGV[i]; required[ARGV[i]] = 1 }
        ARGC = 1
    }
    $NF in required { found[$NF] = 1 }
    END {
        for (i = 1; i <= count; i++) {
            if (!(paths[i] in found)) {
                print "ERROR: " paths[i] " missing from initramfs" > "/dev/stderr"
                missing = 1
            }
        }
        exit missing
    }
' "${required[@]}"
