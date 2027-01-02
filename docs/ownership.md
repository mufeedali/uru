# Uru Ownership Inventory

Status: 2027-01-02 against Armada `cada9639e6c47987ee5117297aaf1f7116e71a08` (Fedora 45) (`ARMADA_COMMIT` in `armada.env`). Update when `integrations/armada/files.manifest` changes.

## Rules

- Uru owns RP6 integration, policy, and session/hardware glue; generic upstream work is reused without maintaining a fork just to match upstream.
- Consume only `integrations/armada/files.manifest`; apply `integrations/armada/overrides/` and `system_files/` afterward.
- Keep `ARMADA_COMMIT` frozen during migration; bump it deliberately with checks and a device smoke test.
- Labels: `OWN` (Uru-maintained), `UPSTREAM-BUILD`, `ARMADA-TEMP`, `DROP`.

## Armada package stages

All 28 stages resolved by `scripts/resolve-armada-refs.sh` are `ARMADA-TEMP`; `kernel`, `steamos-manager`, `libssc` and `inputplumber` are Uru stages built from Armada's recipes at the pin.

| Stage | RP6 role | Next owner / exit |
|---|---|---|
| `kernel` | Linux 7.2.6 + SM8550/display/audio/input patches | Uru stage `packages/kernel`: Armada's recipe at the pin + Uru layer (`uru/`: Picnic's RP6 patches, RP6 DT, pstore/PM watchdog config); trims via `uru/drop` |
| `steam-bootstrap` | Preseeded Steam home | `OWN`/`UPSTREAM-BUILD`: pinned verified stage |
| `fex`, `fex-rootfs-archlinux` | x86_64 emulation | `UPSTREAM-BUILD` |
| `mesa` | Mesa/Turnip + Flatpak GL | `UPSTREAM-BUILD`: minimal Adreno/RP6 patches |
| `mangohud` | GPU monitoring overlay | `UPSTREAM-BUILD` or `DROP` |
| `gamescope` | Patched Wayland compositor | `UPSTREAM-BUILD`: RP6/HDR patch queue |
| `gamescope-session`, `gamescope-session-steam` | Game Mode session files | `UPSTREAM-BUILD` |
| `protontricks` | Prefix helper | `UPSTREAM-BUILD` or `DROP` |
| `inputplumber` | Controller daemon | Uru stage (`packages/inputplumber`): Armada's recipe + motion sources paused while unused |
| `libssc` | Sensor core client library | Uru stage (`packages/libssc`): Armada's recipe (Terra's spec from git, built with rpmbuild) + NO_WAKEUP delivery |
| `hexagonrpc`, `fastrpc` | Sensor/cDSP stack | `UPSTREAM-BUILD`; RP6 data `OWN` |
| (Fedora) `iio-sensor-proxy` | Sensor D-Bus service | Uru stage (`packages/iio-sensor-proxy`): Fedora 45's 3.9 rebuilt with SSC support, so the accelerometer reaches rotation |
| `steamos-manager` | SteamOS session/power D-Bus | Uru stage `packages/steamos-manager`: Armada's recipe at the pin, its wpa_supplicant pin replaced by never switching the Wi-Fi backend |
| `networkmanager`, `wpa_supplicant`, `wireplumber` | Suspend/audio patches; wpa_supplicant unused since Uru's Wi-Fi backend is iwd (Uru stage `packages/iwd`) | `UPSTREAM-BUILD`/Fedora + minimal patches; `wpa_supplicant` → `DROP` |
| `scx-scheds` | Scheduler binaries | `UPSTREAM-BUILD` or `DROP`; its `scx-tools` dependency is a Uru stage (`packages/scx-tools`, upstream scx-loader) |
| (Terra) `steam-notif-daemon` | Steam notifications in Game Mode | Uru stage (`packages/steam-notif-daemon`) from upstream; Uru installs nothing from Terra |
| `jupiter-hw-support` | Storage/system helpers | trim to RP6 `OWN` or `DROP` |
| `mesa-android` | Waydroid vendor Mesa | `UPSTREAM-BUILD` or `DROP` |
| `lepton` | Steam Android compatibility | `UPSTREAM-BUILD` or `DROP` |
| `mesa-x86` | Guest Mesa squashfs | `UPSTREAM-BUILD` |
| `extest` | X11 test extension | `UPSTREAM-BUILD`/Fedora or `DROP` |
| `qcom-va-driver` | VA-API Iris decoder | `UPSTREAM-BUILD` |
| `armada-aurora` | Aurora Play helper | `DROP` or `OWN` if store/Play kept |
| `armada-splash` | Boot/reboot/poweroff splash | `OWN` or replace |
| `armada-logos` | Armada branding | `DROP` / Uru branding |
| `openabl-updater` | OpenABL images + updater | `UPSTREAM-BUILD`/`OWN` |
| ~~`armada-rgb`~~ | RGB CLI/service/watcher | Replaced by Uru's `packages/uru-leds` |
| `armada-ssc` | Sensor calibration registry | `OWN`: RP6 data only |
| `dtbloader` | EFI DT loader | evaluate; `UPSTREAM-BUILD`/`DROP` |
| `umtp-responder` | USB MTP responder | `UPSTREAM-BUILD`/Fedora or `DROP` |

`kwin` and `powerdevil` are `DROP` and not resolved.

Source-tree dependencies: `system_files/` via the manifest (`ARMADA-TEMP`); Decky plugin builds and `install-decky-plugin.sh`, `verify-steam-bootstrap.py`, `mkbootimg`, `post_process/` (`ARMADA-TEMP`, vendor/own or drop); package hash/toolchain resolution (`ARMADA-TEMP`).

## Armada system files

Exact set: `integrations/armada/files.manifest` (486 files/symlinks of 587 at pin). Excluded: KDE/Plasma/SDDM stack, audited-removed udev/backlight/devcoredump/modules, and paths supplied by Uru (`etc/containers/policy.json`, `etc/xdg/mimeapps.list`, `os-session-select`, `session-control` override).

- **Firmware/device data** (`usr/lib/firmware/**`, `usr/lib/armada/devices/**`, `supported-dtbs`): `ARMADA-TEMP`; move RP6 subset to `OWN`, prune others.
- **Audio** (`usr/share/alsa/**`, `pipewire`, `wireplumber`): `ARMADA-TEMP`; keep RP6/shared SM8550 configs as `OWN`.
- **Input** (`usr/share/inputplumber/**`, hwdb, input polkit): `ARMADA-TEMP`/`OWN` data; upstream daemon build.
- **GPU/display/gaming assets** (`gamescope/scripts`, `fex-emu`, `hexagon-dsp`): `ARMADA-TEMP`; keep RP6/Adreno/cDSP subset.
- **Boot/update/system services** (`usr/lib/bootc`, `dracut`, `systemd`, `libexec/armada`, `usr/bin` helpers): `ARMADA-TEMP`; own RP6 flow, drop unused helpers.
- **Policy/Steam/Decky/network config**: `ARMADA-TEMP`; replace with minimal Uru policy/upstream builds.

Explicit RP6 pieces currently from Armada: `usr/lib/armada/devices/retroid-pocket-6.conf`; RP6 DTS + panel patch (`0104-drm-panel-Add-Retroid-Pocket-6-panel.patch`); `qcom/sm8550/retroidpocket/rp6` firmware (7 files); `armada-ssc/data/retroid-pocket-6.tar.gz`; `hexagon-dsp` SM8550 cDSP runtime; `gamescope/scripts/10-armada/retroid.vtdr6130.oled.lua`; SM8550 AYN/Odin2 audio UCM.

## Applied audits

- **Backlight:** no `backlight-acl`; rely on stock `90-mxbrightnessd.rules`. `ae94000.dsi.0` is the real panel; `backlight` is unused PWM aux (candidate kernel DTS cleanup). Steam Game Mode slider target still needs verification.
- **Udev/modules:** Uru owns `60-block-scheduler.rules` (microSD only), `60-fastrpc.rules` (escaped `$`/`%` udev substitutions), `60-uru-ntsync`, `60-uru-usb-autosuspend`, `61-uru-fastrpc`, `70-uru-inputplumber`, `70-uru-uinput`, `90-uru-usb0-managed.rules`, and `modules-load.d/uru-handheld.conf`. Removed Armada rules, helpers, devcoredump hook, and `99-*-nosleep` rules.
- **`systemd-backlight@.service`:** unmasked so save/restore survives reboot without `SYSTEMD_WANTS` failures.
- **Dev sysexts:** pinned via `SYSEXT_LEVEL`; extensions from before that fix require one-time `just sysext-clear`.

## Build validation

`build_files/55-validate.sh` runs `scripts/validate-rootfs.sh`: ELF dependency scan (known gap: `mechanix_files` missing audio/video plugin libs, tracked in `scripts/known-elf-gaps.txt`), unit verification, Uru udev verification, and sysusers/tmpfiles checks.

Uru-owned state outside the manifest: `system_files/` (config, session, udev/modules, polkit) and `integrations/armada/overrides/` (`session-control`). `scripts/check-armada-files.sh` prevents collisions.
