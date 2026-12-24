# Uru (ഉരു)

A distroless Fedora 44 `bootc` OS for the Retroid Pocket 6 built around [Mechanix](https://github.com/mecha-org) as its primary mobile/handheld shell, with ARM64 Steam/gamescope gaming support and small `chunkah` delta updates.

> **LLM usage disclosure:** Much of this repository's build scripts, container definitions, CI workflows, and documentation was written and iterated with coding agents (LLMs), reviewed and validated against upstream sources.

## What Uru ships

- **Mechanix shell, greeter & daemons:** Uses `greetd` with autologin straight into `mechanix-session` (`mechanix-comp`, `mechanix-launcher`, `mxbrightnessd`, `mxclockd`, `mxpowerd`, `mxconfig` / `mxconfigd`) and `mechanix-greeter` on logout, with RP6 display orientation/scaling (`90`, `2.5`) and immediate power-key sleep configured out of the box.
- **Mechanix apps & Flatpak:** Includes the Mechanix Flutter app suite alongside `bazaar` / Flathub for user applications and `distrobox` for development environments.
- **Snapdragon hardware & gaming base:** Currently consumes pinned `armada-os/armada` prebuilt OCI package stages (kernel, Turnip/Mesa, FEX-Emu, gamescope, Steam, InputPlumber, OpenABL, sensors/RGB) and an explicit system-file manifest/override set ([`integrations/armada/`](integrations/armada/)) built by [`20-armada-packages.sh`](build_files/20-armada-packages.sh) and [`25-armada-files.sh`](build_files/25-armada-files.sh), so hardware and gaming components can be replaced independently over time.
- **Distroless & content-chunked:** Strips `dnf5` in the final image stage and repacks the rootfs with `chunkah` into separate `turnip`, `steam`, `proton`, `mechanix`, `mechanix-apps`, and `mechanix-browser` OCI layers so updates stay small.

## Iterative testing (`systemd-sysext`)

`/usr` remains read-only and backed by the immutable `bootc` deployment. [`scripts/sysext.sh`](scripts/sysext.sh) layers reversible `systemd-sysext` overlays pinned to the booted image via `SYSEXT_LEVEL`, so they stop merging after the next `bootc upgrade` (`--sticky` uses `ID=_any`). Dev overlays created before `SYSEXT_LEVEL` support need one-time cleanup with `just sysext-clear`:

- **Build and overlay a local Mechanix checkout** (uses the repo's own `Cross.toml` and `packaging/nfpm/nfpm.yaml`; pass `--no-build` if already compiled):
  ```bash
  just sysext-local armada@<rp6-ip> /path/to/mechanix-launcher
  ```
- **Overlay any `.rpm` or `<dir>/usr` staging tree:**
  ```bash
  just sysext-install armada@<rp6-ip> ./mxpowerd.rpm
  ```
- **Sync `system_files/` plus `integrations/armada/overrides/`:**
  ```bash
  just sysext-sync armada@<rp6-ip>
  ```
- **Inspect or revert immediately to stock `/usr` (no reboot):**
  ```bash
  just sysext-status armada@<rp6-ip>
  just sysext-clear armada@<rp6-ip>
  ```
- **Ephemeral scratch:** `sudo bootc usr-overlay` on the device remains available for quick one-off edits (wiped on reboot).

## SSH over USB-C

Uru exposes a USB NCM ethernet gadget (`usb0` at `172.16.43.1/24`) with DHCP via `usb-signaller` and `dnsmasq`. Connect the RP6 over USB-C and run `ssh armada@uru.local` (assuming the default user). Hosts whose systemd tags this gadget ID as link-local only (recent systemd with NetworkManager) never ask for DHCP; `usb0` also answers on IPv4 and IPv6 link-local, so the mDNS name works there, and `172.16.43.1` works on hosts that take a DHCP lease.

## Checks, tests, and RP6 smoke

- `just fetch-armada` (once) then `just check` validates shell syntax, the pinned Armada manifest/overrides, and package hashes.
- `just test` runs host-side unit and policy tests (and includes `check`).
- `just smoke armada@<rp6-ip>` runs safe on-device health checks over SSH (`--full` also exercises Desktop↔Game Mode switching and restarts the graphical session).
- Image builds run `scripts/validate-rootfs.sh` from `55-validate.sh`: ELF dependency scan (tracked gaps in `scripts/known-elf-gaps.txt`), relevant system/user unit verification, Uru udev rule verification, and sysusers/tmpfiles syntax checks.

## CI & builds

All builds run natively on GitHub Actions `ubuntu-24.04-arm` runners:

1. **`.github/workflows/packages.yml`** — builds Uru's own package stages (kernel, Mechanix core RPMs, audio topologies) into content-hashed OCI stages (`ghcr.io/<owner>/uru/pkg/<pkg>:<hash>`), each changed package in its own parallel job; a package's hash covers only its own files and Containerfile stages, and the kernel keeps its ccache between runs.
2. **`.github/workflows/build.yml`** — assembles the `bootc` rootfs, runs `bootc container lint` and `chunkah` validation, and publishes `ghcr.io/<owner>/uru:testing`.
3. **`.github/workflows/build-disk.yml`** — called automatically after `build.yml` on `main` (and manually via `workflow_dispatch`) to produce a flashable `uru-<version>.img.gz` SD image artifact.

## Roadmap

- **Bring-up (current):** First ARM64 CI build and RP6 boot straight into `mechanix-session` (with one-tap switching to Steam Game Mode and `mechanix-greeter` on logout).
- **RP6 polish:** Own kernel OCI stage carrying RP6 suspend/wake latency, touch resume, power-key abort, mic, and panel dimming patches, plus Cosign signing enforcement.
- **Mechanix gaps:** Wire `mechanix-settings` Display/Power/Security tabs to `mxbrightnessd` / `mxpowerd` / `mxconfig` / `mxpin`, add `oo7` persistence to `mechanix-launcher`'s NetworkManager secret agent, polish `mechanix-files`, and add gamepad navigation across the shell and greeter.
