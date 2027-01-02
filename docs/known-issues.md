# Known Issues

Every issue Uru knows of or patches for. Open issues come first; then issues upstream still has that Uru
fixes, each with the patch that does it; then the patches Uru carries for features rather than fixes.
Kernel patches live in `packages/kernel/uru/` (listed in its `series`), other patches in each package's
`uru/patches/` (or `patches/`) directory.

## Open (Uru and upstream)

- **First-boot ALSA state warning:** on a fresh install `alsa-state.service` (`alsactl rdaemon`) logs
  `Cannot open /var/lib/alsa/asound.state` before it initializes the card from UCM. `load_state()` in
  alsa-utils reports a missing state file as an error even when it is about to initialize, which is
  what a first boot is. Harmless; the fix belongs in alsa-utils.
- **InputPlumber udev label warnings:** the packaged InputPlumber (0.83.0) logs udev label warnings at
  boot. Fixed upstream after 0.83.0; comes with an InputPlumber update.
- **Web pages render at 1x in the Browser:** the browser's CEF web view ignores the display scale on
  the accelerated off-screen path, so pages are drawn at 1x and stretched. Fixed in webview_cef's
  open Wayland-subsurface work (page zoom plus a scaled view, `WEBVIEW_CEF_MAX_RENDER_SCALE`), which the
  packaged browser does not include yet.
- **Image timestamp:** Uru images report a creation time of 1970-01-01 (`bootc status`, file times),
  which likely also trips `rpm-ostree status`.

## Fixed in Uru (still upstream)

### Kernel

- **Power key wake press read as "suspend now":** the press that wakes the device reached userspace as
  a normal power key press and put it straight back to sleep. `1080`.
- **Power key press during suspend entry ignored:** a second press while a suspend was starting did not
  stop it, and was then read as "suspend now" after the next wake. `2020`.
- **5 GHz networks lost after association:** the WCN7850 firmware on some boards stops starting scans
  after the driver's 11d offload runs. A device tree property skips it. `0507`.
- **Slow Wi-Fi in resume:** ath12k powered the WCN7850 up and waited for its firmware during resume
  (~0.7 s). It now powers up when mac80211 next starts it. `2019`.
- **PCIe link-up waits in resume:** the DesignWare host slept 90 ms between link checks (`2018`), and
  the Qualcomm host always waited the 100 ms add-in-card power-stable time, even for a soldered
  endpoint that had already waited its own power-up delay (`2024`).
- **Gamepad and touch delaying resume:** the gamepad MCU handshake (~340 ms, `2015`) and the touch
  controller's post-reset wait (~330 ms, `2016`) ran inside resume; both now finish in work items.
- **GPU suspend stalling for a second:** an opened but never initialised Adreno 740 with IFPC made
  runtime suspend wait its full idle timeout before forcing the GPU off. `2017`.
- **Aborted suspend breaking USB:** a dwc3-qcom controller that was runtime suspended when an aborted
  system suspend began was fully resumed without its power domain. `2021`.
- **pmic_glink worker touching devices during suspend:** backport of upstream c7c56b6ec077. `2025`.
- **Type-C changes handled mid-resume:** UCSI connector changes reported during resume were handled
  before devices finished resuming. They now wait until tasks are thawed. `2026`.
- **Stick LED controllers slowing resume:** the htr3212 was powered up and rewritten on every resume
  (~77 ms for both); it now powers up on first use. `2027`.
- **Display power changes invisible to userspace:** backlight on/off and `bl_power` writes sent no
  uevent, so the LED service never saw the display go dark or come back. `2028`.
- **LPASS kept powered across sleep:** the LPI pin controller stayed runtime active through system
  sleep while a SoundWire codec was held active for jack detection. `2010`.
- **Microphones missing:** SoundWire could not allocate the highest numbered master port (`2013`), and
  the lpass-tx-macro routed SWR_MIC10/11 to each other's inputs (`2014`).
- **Headphone jack controls restored on every boot:** wcd938x's `HPH Type` and `HPHL`/`HPHR Impedance`
  are read-only in practice but advertised read-write, so `alsactl` saved them and failed to write
  them back (`Operation not permitted`) on each restore. `2029`.
- **Coarse brightness fades:** the RP6 panel driver left the DDIC's dimming off, so fades written in
  a few steps showed as steps. `2023`.
- **ramoops refused a kernel-placed region:** a `/reserved-memory` ramoops node with only size and
  alloc-ranges was rejected. `2022`, with the RP6 device tree's ramoops region
  (`dts/qcs8550-retroidpocket-rp6.patch`).
- **Primary DSI TE sleep state name:** the AYN common device tree named the primary panel's TE sleep
  state after the secondary one. `dts/qcs8550-ayn-common-primary-te-sleep-state.patch`.

### Wi-Fi (iwd)

- **Parser and report bugs:** a stack buffer overflow building beacon reports (`0001`), an off-by-one
  reading HE Channel Width Set (`0002`), `mde_equal()` comparing an element with itself (`0003`), and a
  length underflow in the FTE sub-element parser (`0004`).
- **Slow reconnect after resume:** an empty quick scan went straight to a full passive scan (~10 s on
  the WCN7850); it is now retried once first. `0005`.

### Sensors

- **Sensors never started:** iio-sensor-proxy took its D-Bus name before it had found and opened its
  sensors, so a client claiming one during discovery got no readings. `iio-sensor-proxy 0001`.
- **Sensor samples waking the processor:** libssc asked for wakeup delivery, so every sample interrupted
  the application processor, and one during suspend entry aborted it. `libssc 0001`.
- **Motion sensors always on:** InputPlumber kept the SSC IMU sampling (~20-55 mA) even when no target
  device takes motion. `inputplumber 0010`.

### Session and USB

- **Steam switching the network backend:** SteamOS Manager's Wi-Fi backend switch disabled the other
  backend and restarted NetworkManager on every Steam launch. `steamos-manager 0003`.
- **No DHCP over USB networking:** systemd's hwdb tags 1D6B:0103 as link-local only, so hosts never
  asked for a lease in developer or tethering mode. usb-signaller now takes per-mode USB IDs.
  `usb-signaller 0001`.

### Mechanix apps and Flutter

- **Flutter apps capped at 60 fps:** the app main loop slept in fixed steps and handled vsync late. The
  Flutter embedder gains an event-driven wait (`mechanix-flutter-engine` patch `0002`), which Settings'
  runner uses (`mechanix-settings 0015`).
- **Apps crashing on Mecha's newer embedder:** its dialog support adds fields to
  `FlutterDesktopViewProperties`, which apps built against the released headers don't fill in.
  Uru reverts them (`mechanix-flutter-engine` patch `0001`).
- **Apps forced to scale 1:** Settings launched with `-s 1` to keep touch working, which made it
  blurry at the display's scale. `mechanix-settings 0016`; the build also drops `-s 1` from the other
  Mechanix apps' desktop entries.
- **Settings Display page dead:** it called services that no longer exist. It now uses mxbrightnessd
  and mxpowerd. `mechanix-settings 0004`, `0007`.
- **Battery saver shown without a power-saver profile.** `mechanix-settings 0005`.
- **Device type shown as another device:** Settings showed a fixed model instead of the device's own.
  `mechanix-settings 0006`.

## Carried patches (features)

- **Settings pages:** Lighting (`0001`, `0003`), lock-screen PIN (`0008`), Performance (`0009`),
  Controller (`0010`), Developer (`0011`), Sleep (`0012`), Smooth motion (`0013`), Updates (`0014`).
  `0002` resolves the lockfile for the pinned Flutter.
- **mechanix-comp:** `output.refresh`, a configurable refresh rate applied live. `0001`.
- **mechanix-launcher:** `mxpind`, a polkit-gated D-Bus service to set one's own lock-screen PIN.
  `0001`.
- **mxpowerd:** power key and idle sleep as settings, and a managed `sleep.suspend`. `0001`.
- **Kernel:** a Qualcomm-only arm64 defconfig base. `0001`.
