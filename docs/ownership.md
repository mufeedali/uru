# Uru Ownership Inventory

Status: 2026-12-20, against pinned Armada `f5af3ab9e3bbc595cce8db777bbd0d9958ab895`
(`ARMADA_COMMIT` in `armada.env`).

Uru is the RP6 platform/distro. This file tracks every Armada package stage and
file set Uru consumes, who owns it, and the condition for changing or removing
it. Update it when `integrations/armada/files.manifest` changes.

## Rules

- **Own RP6 integration and policy**; reuse generic upstream work without
  maintaining a fork whose purpose is only to satisfy upstream.
- **No copy-then-delete.** Only files listed in
  `integrations/armada/files.manifest` are copied from Armada, then
  `integrations/armada/overrides/` and Uru's `system_files/` overlay apply.
- **Freeze `ARMADA_COMMIT` during migration.** Bump it deliberately with a
  manifest/override check and device smoke test; do not chase upstream merges.
- **Provenance and licenses** stay recorded when Armada recipes, patches, or
  files move into Uru-owned packages.
- Status labels: `OWN` (Uru-maintained), `UPSTREAM-BUILD` (build/consume from
  the real upstream project), `ARMADA-TEMP` (pinned Armada stage until moved),
  and `DROP` (not wanted on RP6).

## Armada package stages

All 34 stages resolved by `scripts/resolve-armada-refs.sh` are currently
`ARMADA-TEMP`; none are allowed to become permanent without an explicit
decision here.

| Stage | RP6 role | Next owner / exit condition |
|---|---|---|
| `kernel` | Linux 7.2.6 + SM8550/display/audio/input/system patches | `OWN`: build in `packages/kernel`, trim to RP6/SM8550 queue, port Picnic RP6 fixes |
| `steam-bootstrap` | Preseeded Steam client/home state under `/var/home/armada` | `OWN`/`UPSTREAM-BUILD`: pinned Uru verification stage |
| `fex` | FEX-Emu x86_64 user-mode emulation | `UPSTREAM-BUILD`: Uru stage from pinned FEX release |
| `fex-rootfs-archlinux` | x86_64 Arch guest rootfs for FEX | `UPSTREAM-BUILD`: pinned rootfs artifact |
| `mesa` | Mesa/Turnip + Flatpak GL host tree | `UPSTREAM-BUILD`: Mesa release + minimal RP6/Adreno patch queue |
| `mangohud` | Adreno GPU monitoring overlay | `UPSTREAM-BUILD`: upstream build, or `DROP` if not exposed |
| `gamescope` | Gamescope with HDR/lease/display patches | `UPSTREAM-BUILD`: upstream + RP6/needed patch queue |
| `gamescope-session` | Game Mode session scripts/hardware quirks | `UPSTREAM-BUILD`: upstream + RP6 session hooks |
| `gamescope-session-steam` | Steam session unit/files | `UPSTREAM-BUILD` |
| `proton-cachyos` | Proton ARM64 compatibility runtime | `UPSTREAM-BUILD`: consume pinned upstream artifact |
| `protontricks` | Prefix helper | `UPSTREAM-BUILD` or `DROP` if unused on RP6 |
| `inputplumber` | Controller/input daemon | `UPSTREAM-BUILD`; RP6 device data `OWN` |
| `libssc` | Qualcomm sensor core library | `UPSTREAM-BUILD` |
| `hexagonrpc` | Hexagon DSP RPC daemon | `UPSTREAM-BUILD` |
| `fastrpc` | FastRPC/cDSP runtime (NPU offload) | `UPSTREAM-BUILD`/Fedora build; Uru keeps the ACL rule |
| `steamos-manager` | SteamOS session/power D-Bus APIs | `UPSTREAM-BUILD`; verify RP6 session cleanup without SDDM |
| `networkmanager` | NetworkManager suspend/keep-awake patches | `UPSTREAM-BUILD`/Fedora + minimal patch if fake-suspend stays |
| `wpa_supplicant` | Wi-Fi resume patches | `UPSTREAM-BUILD`/Fedora + minimal patch if needed |
| `wireplumber` | Audio routing patches | `UPSTREAM-BUILD`/Fedora + minimal patch if needed |
| `scx-scheds` | Scheduler binaries for power profiles | `UPSTREAM-BUILD` or `DROP` if power helpers no longer use it |
| `jupiter-hw-support` | SteamOS storage/system helpers | Evaluate: trim to RP6 helpers and `OWN`, or `DROP` unused |
| `mesa-android` | Waydroid vendor Mesa | `UPSTREAM-BUILD` or `DROP` if Waydroid is out of scope |
| `lepton` | Steam Android compatibility host | `UPSTREAM-BUILD` or `DROP` based on RP6 scope |
| `mesa-x86` | Guest Mesa squashfs for FEX | `UPSTREAM-BUILD` |
| `extest` | X11 test extension used by Steam | `UPSTREAM-BUILD`/Fedora or `DROP` if unnecessary |
| `qcom-va-driver` | VA-API over Qualcomm Iris decoder | `UPSTREAM-BUILD` |
| `armada-aurora` | Aurora Google Play helper for Armada Store | `DROP` or `OWN` only if store/Play support is kept |
| `armada-splash` | Boot/reboot/poweroff splash | `ARMADA-TEMP` -> `OWN` (RP6 boot integration) or replaced |
| `armada-logos` | Armada branding/images | `DROP` / replace with Uru branding |
| `openabl-updater` | OpenABL bootloader images + updater | `UPSTREAM-BUILD`/`OWN`: needed for RP6 bootloader updates |
| `armada-rgb` | RGB CLI, persistence, brightness watcher | `OWN`: keep CLI/service; desktop UI via `mechanix-settings` patch (`uru-todo.md`); decide vs Picnic LEDs |
| `armada-ssc` | Sensor calibration registry + firmware hashes | `OWN`: package only RP6 data (`retroid-pocket-6.tar.gz`) after extraction |
| `dtbloader` | EFI devicetree loader | Evaluate RP6 boot-chain need, then `UPSTREAM-BUILD`/`DROP` |
| `umtp-responder` | USB MTP gadget responder | `UPSTREAM-BUILD`/Fedora or `DROP` if MTP is not kept |

Armada's `kwin` and `powerdevil` stages are **DROP** and never resolved by Uru.

### Armada source-tree dependencies (not package stages)

| Source path | Use | Decision |
|---|---|---|
| `build/armada-src/system_files/...` | Explicit files from `integrations/armada/files.manifest` | `ARMADA-TEMP`, shrinking |
| `build/armada-src/decky/armada-{control,store,emulation}` | Decky plugin builds in `Containerfile` `decky-build` | `ARMADA-TEMP`: decide keep/own or `DROP` |
| `install-decky-plugin.sh`, `verify-steam-bootstrap.py`, `vendor/mkbootimg/` | Build helpers copied into `/ctx/armada` | `ARMADA-TEMP`: vendor/own with provenance or replace |
| `post_process/make-bootimg.sh`, `finalize-armada-image.sh` | Disk-image assembly in `Justfile disk` | `ARMADA-TEMP`: replace with Uru post-processing |
| `packages/package-hash.sh`, `toolchain.env` via `resolve-armada-refs.sh` | Resolve pinned package-stage tags | `ARMADA-TEMP`: replaced by Uru package stage resolution |

## Armada system files

The exact consumed set is `integrations/armada/files.manifest` (540 files and
symlinks at the pinned commit, out of 585 in Armada's `system_files/`). 45
entries are intentionally excluded:

- KDE/Plasma/SDDM desktop stack and Armada's plasma session helpers;
- audited removals: Armada backlight ACL helper, devcoredump hook/service,
  multi-device udev rules, `armada-handheld.conf` module list, and
  `99-*-nosleep.rules` device-specific audio rules;
- paths supplied by Uru instead of Armada: `etc/containers/policy.json`,
  `etc/xdg/mimeapps.list`, `usr/libexec/os-session-select`, and
  `usr/libexec/armada/session-control` (in
  `integrations/armada/overrides/usr/libexec/armada/session-control`).

### Ownership categories

| Category | Paths in manifest | Current owner / exit |
|---|---|---|
| Firmware, device profiles, DT list | `usr/lib/firmware/**`, `usr/lib/armada/devices/**`, `usr/lib/armada/supported-dtbs` | `ARMADA-TEMP`: RP6 subset becomes `OWN` in `packages/rp6-hardware`; prune other devices |
| Audio | `usr/share/alsa/**`, `usr/share/pipewire/**`, `usr/share/wireplumber/**` | `ARMADA-TEMP`: keep RP6/shared SM8550 configs as `OWN` data; audit other devices |
| Input/controllers | `usr/share/inputplumber/**`, `usr/lib/udev/hwdb.d/10-ayaneo.hwdb`, input polkit rule | `ARMADA-TEMP`: own RP6 mapping/config; upstream daemon build |
| GPU/display/gaming assets | `usr/share/gamescope/scripts/**`, `usr/share/fex-emu/**`, `usr/share/hexagon-dsp/**` | `ARMADA-TEMP`: keep RP6/Adreno-relevant scripts & cDSP runtime, prune others |
| Boot/update files | `usr/lib/bootc/**`, `usr/lib/dracut/**`, `ostree-finalize-staged`/`bootc-generic-growpart`/`systemd-fsck` drop-ins | `ARMADA-TEMP`: fold RP6 boot flow into `OWN` build scripts |
| System services and session/sleep hooks | `usr/lib/systemd/**`, `usr/libexec/armada/**` (except removed), `usr/bin/*` helpers | `ARMADA-TEMP`: keep RP6-needed subset; remove KDE/Plasma-only paths already excluded |
| System/account/policy rules | `usr/lib/sysusers.d/**`, `usr/lib/sysctl.d/**`, `etc/security/limits.d/**`, `etc/systemd/**`, `usr/share/polkit-1/**` | `ARMADA-TEMP`: audit and replace with minimal Uru policy (see below) |
| Steam/Decky/Proton/FEX integration | `usr/bin/steam`, `steam.desktop`, gamescope-session files, decky-loader helpers, FEX thunk helper | `ARMADA-TEMP`: replaceable with upstream + Uru session glue |
| Network/codec/display tuning | `etc/NetworkManager/**`, WirePlumber/PipeWire snippets, UPower config | `ARMADA-TEMP`: keep RP6-needed pieces as `OWN` |

### Explicit RP6-specific pieces currently coming from Armada

- Device profile: `usr/lib/armada/devices/retroid-pocket-6.conf`
  (`ARMADA_SOC_CLASS=SM8550`, DSI primary backlight
  `ae94000.dsi.0`, orientation `left`, HDR 750 nits).
- Kernel/DTS: `packages/kernel/dts/qcs8550-retroidpocket-rp6.dts`,
  `qcs8550-retroidpocket-rp6-top-dpad.dts`, `qcs8550-retroidpocket-rp6.dts.patch`,
  panel patch `0104-drm-panel-Add-Retroid-Pocket-6-panel.patch`, plus SM8550
  shared patches.
- Firmware: `usr/lib/firmware/qcom/sm8550/retroidpocket/rp6/*` (7 files).
- Sensor/FastRPC data: `packages/armada-ssc/data/retroid-pocket-6.tar.gz`;
  `usr/share/hexagon-dsp/conf.d/armada.yaml` selects
  `usr/share/hexagon-dsp/sm8550/ayn/dsp/cdsp/*`.
- Display/gaming quirks: `usr/share/gamescope/scripts/10-armada/retroid.vtdr6130.oled.lua`.
- Audio UCM: the SM8550 AYN/Odin2 profile chain used by the shared
  `qcs8550-ayn-common` DTSI (`usr/share/alsa/ucm2/AYN/Odin2/**` and
  `conf.d/sm8550/AYN-Odin2.conf`), plus shared codec sequences.

### Audited policy decisions already applied in Uru

- **Backlight/brightness:** no `backlight-acl`; Uru relies on stock
  `90-mxbrightnessd.rules` (`mxbrightnessd` + `armada` in `video`). RP6 has two
  backlight nodes (`ae94000.dsi.0` real panel, `backlight` inherited PWM aux).
  Preserve `ae94000.dsi.0`; candidate kernel cleanup removes the unused PWM node
  (mirrors Nova). Steam Game Mode target check remains open.
- **Udev/module policy:** Uru owns the minimal rules:
  `60-uru-block-scheduler` (microSD BFQ/readahead),
  `60-uru-ntsync`, `60-uru-usb-autosuspend` (dwc3-qcom controller),
  `61-uru-fastrpc` (keep non-cDSP nodes root-only),
  `70-uru-inputplumber` (deck-uhid hidraw),
  `70-uru-uinput`; and `modules-load.d/uru-handheld.conf` (`hid_*`, `rsinput`,
  `cpufreq_conservative`). Removed: Armada's multi-device udev rules,
  devcoredump hook, `99-*-nosleep` audio rules, `armada-handheld.conf`,
  `save-devcoredump`/tmpfiles, and their finalize masks.
- **`systemd-backlight@.service`:** left unmasked so save/restore works across
  reboots and masking does not cause `SYSTEMD_WANTS` job failures on every
  brightness write. Full boot verification remains open.
- **Pending decision:** add desktop-mode RGB controls in `mechanix-settings`
  (feature patch over `armada-rgb` / privileged helper); Armada only provides
  RGB UI in Game Mode via the Decky Armada Control plugin. See `uru-todo.md`.

## Uru-owned files outside the manifest

`system_files/` contains only Uru-owned configuration: greetd/session units,
user units/drop-ins, `os-session-select`, `uru/*` helpers, Uru udev rules and
module list, networkmanager polkit rule, and Uru return-to-gamemode desktop
entry. `integrations/armada/overrides/` contains full replacements of Armada
paths (`session-control`). No path may appear in both a manifest and
`system_files/`; `scripts/check-armada-files.sh` enforces this.

## Build-time validation

`build_files/55-validate.sh` runs `scripts/validate-rootfs.sh` after finalize:
- ELF dependency scan over Uru/Armada/Mechanix runtime paths. The only known
  gap is `mechanix_files` missing `libaudioplayers_elinux_plugin.so` and
  `libvideo_player_elinux_plugin.so` (tracked in `scripts/known-elf-gaps.txt`;
  remove once the app packaging is fixed).
- `systemd-analyze verify` over relevant system and user units; Uru udev rule
  verification; sysusers/tmpfiles dry-run syntax checks.
