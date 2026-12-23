#!/bin/bash
set -euxo pipefail

# ---------------------------------------------------------------------------
# Armada manifest files + overrides, then platform/system integration
# ---------------------------------------------------------------------------
# Copy only the Armada system files explicitly listed for RP6.
armada_src=/ctx/armada/system_files
manifest=/ctx/integrations/armada/files.manifest

while IFS= read -r rel || [[ -n "${rel}" ]]; do
    [[ -z "${rel}" || "${rel}" == \#* ]] && continue
    src="${armada_src}/${rel}"
    [[ -f "${src}" || -L "${src}" ]] || {
        echo "ERROR: Armada manifest path missing: ${rel}" >&2
        exit 1
    }
    (cd "${armada_src}" && cp -a --parents -- "${rel}" /)
done < "${manifest}"

cp -a /ctx/integrations/armada/overrides/. /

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
    curl --retry 12 --retry-delay 10 --retry-connrefused --retry-all-errors -fsSL \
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
    curl --retry 12 --retry-delay 10 --retry-connrefused --retry-all-errors -fL -o "/usr/share/decky-loader/${ui}/PluginLoader" "${url}"
    sha256sum -c <<<"${digest#sha256:}  /usr/share/decky-loader/${ui}/PluginLoader"
    chmod 0755 "/usr/share/decky-loader/${ui}/PluginLoader"
    printf '%s\n' "${tag}" >"/usr/share/decky-loader/${ui}/.loader.version"
done
decky_webpack_tag="$(</usr/share/decky-loader/webpack/.loader.version)"

decky_service_tmp="$(mktemp)"
curl --retry 12 --retry-delay 10 --retry-connrefused --retry-all-errors -fsSL \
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

# Uru's uru-gamepad-target is the only writer of InputPlumber's pad: it applies Armada's
# controller type (`controller-type get`) in Game Mode only, a standard pad in Mechanix.
systemctl disable armada-controller-type.service 2>/dev/null || true

systemctl enable \
    seatd.service \
    armada-input-calibration.service \
    inputplumber.service \
    inputplumber-suspend.service \
    armada-ssc.service \
    armada-guestos.service \
    armada-container-binfmt.service \
    usr-share-guestos-android.mount \
    armada-device-quirks.service \
    armada-panel-calibration.service \
    armada-rgb.service \
    armada-steam-oobe-marker.service \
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
