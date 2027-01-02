#!/bin/bash
set -euxo pipefail

# ---------------------------------------------------------------------------
# 1. Uru's own Fedora 45 package stages (Mechanix, audio topology, iwd, LEDs, USB gadget, sensors, Steam
#    notifications)
# ---------------------------------------------------------------------------
dnf5 -y install --setopt=install_weak_deps=False \
    /packages/mechanix-comp/*.rpm \
    /packages/mechanix-launcher/*.rpm \
    /packages/mechanix-session/*.rpm \
    /packages/mxbrightnessd/*.rpm \
    /packages/mxclockd/*.rpm \
    /packages/mxconfig/*.rpm \
    /packages/mxpowerd/*.rpm \
    /packages/audio-topology/*.rpm \
    /packages/iwd/*.rpm \
    /packages/uru-leds/*.rpm \
    /packages/uru-update/*.rpm \
    /packages/usb-signaller/*.rpm \
    /packages/iio-sensor-proxy/*.rpm \
    /packages/steam-notif-daemon/*.rpm

mxpin_stat=$(stat -c '%U:%G %a' /usr/libexec/mechanix/mxpin)
if [[ "${mxpin_stat}" != "mxpin:root 4555" ]]; then
    echo "ERROR: /usr/libexec/mechanix/mxpin expected 'mxpin:root 4555', got '${mxpin_stat}'" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 2. Mechanix Flutter apps and the engine's ICU data from Mecha's Fedora 45 RPM
#    channel, with Uru's engine build (packages/mechanix-flutter-engine). Strict
#    includepkgs allowlist (no priority=1) prevents Comet kernel, firmware,
#    compositor, or legacy daemons from entering.
# ---------------------------------------------------------------------------
mechanix_apps=(
    mechanix-flutter-engine-data
    mechanix-files
    mechanix-terminal
    mechanix-calculator
    mechanix-clock
    mechanix-notes
    mechanix-music
    mechanix-browser
)
includepkgs=$(IFS=,; echo "${mechanix_apps[*]}")

curl --retry 3 --retry-connrefused --retry-all-errors -fsSL -o /tmp/mecha-signing-key.asc https://pkg.mecha.so/keys/mecha-signing-key.asc
rpm --import /tmp/mecha-signing-key.asc
dnf5 -y install --setopt=install_weak_deps=False \
    --repofrompath 'mecha-apps,https://pkg.mecha.so/repo/rpm/fedora-$releasever/canary/' \
    --setopt=mecha-apps.gpgcheck=1 \
    --setopt=mecha-apps.repo_gpgcheck=1 \
    --setopt=mecha-apps.gpgkey=file:///tmp/mecha-signing-key.asc \
    --setopt="mecha-apps.includepkgs=${includepkgs}" \
    /packages/mechanix-flutter-engine/*.rpm \
    "${mechanix_apps[@]}"
rm -f /tmp/mecha-signing-key.asc

# Uru's engine build, not Mecha's prebuilt embedder: without it Flutter apps are capped at
# 60 fps and need a forced scale of 1 to take touches in the right place.
for symbol in FlutterDesktopViewWaitForEvents wp_fractional_scale_manager_v1; do
    grep -q "${symbol}" /usr/lib64/libflutter_elinux_wayland.so \
        || { echo "ERROR: libflutter_elinux_wayland.so is not Uru's patched embedder (no ${symbol})" >&2; exit 1; }
done

# Uru's own mechanix-settings build (packages/mechanix-settings); needs the engine above.
dnf5 -y install --setopt=install_weak_deps=False /packages/mechanix-settings/*.rpm

# With the embedder above, apps run at the display's scale rather than a forced -s 1.
sed -i -E 's/^(Exec=.*mechanix_[a-z]+) -s 1( |$)/\1\2/' /usr/share/applications/org.mechanix.*.desktop
if grep -l -E '^Exec=.* -s 1( |$)' /usr/share/applications/org.mechanix.*.desktop; then
    echo "ERROR: Mechanix app entries above still force scale 1" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 3. Verify ELF dynamic linkage (nfpm RPMs do not auto-generate library Requires)
# ---------------------------------------------------------------------------
for elf in \
    /usr/bin/mechanix-compositor \
    /usr/bin/mechanix-launcher \
    /usr/bin/mechanix-greeter \
    /usr/libexec/mechanix/mxpin \
    /usr/libexec/mechanix/mxpind \
    /usr/lib64/security/pam_mxpin.so \
    /usr/bin/mxbrightnessd \
    /usr/bin/mxclockd \
    /usr/bin/mxconfig \
    /usr/bin/mxconfigd \
    /usr/bin/mxpowerd \
    /usr/libexec/oo7-daemon \
    /usr/libexec/oo7-daemon-login \
    /usr/libexec/oo7-portal \
    /usr/lib64/security/pam_oo7.so \
    /usr/bin/oo7-cli \
    /usr/bin/git-credential-oo7 \
    /usr/bin/scx_loader \
    /usr/bin/scxctl \
    /usr/lib64/libflutter_engine.so \
    /usr/lib64/libflutter_elinux_wayland.so \
    /usr/share/mechanix/mechanix-settings/mechanix_settings; do
    test -f "${elf}"
    if ldd "${elf}" | grep -F 'not found'; then
        echo "ERROR: unresolved shared library in ${elf}" >&2
        exit 1
    fi
done
