# kernel

Uru's kernel stage: Armada's kernel recipe (`packages/kernel` in armada-os/armada) at the commit in
`PIN.env`, which must equal `ARMADA_COMMIT` in `../../armada.env`, plus Uru's layer in `uru/`. The
build fetches only that directory, applies the layer, and runs Armada's own `build.sh` and
`scripts/build-kernel.sh`. Output: `/kernel/armada-kernel-<kver>.tar.zst` and its `.sha256`, which
`build_files/20-armada-packages.sh` installs.

## Uru layer (`uru/`)

| Path | Effect |
|---|---|
| `series` | Uru patches, applied after Armada's series; file names relative to `uru/patches/` |
| `patches/` | The patch files, copied to `patches/uru/` so names never collide with Armada's |
| `drop` | Armada series entries to skip, one file name per line with a reason |
| `config.overrides` | Kconfig fragment merged after Armada's (later lines win) |
| `dts/` | Extra `.dts`/`.dtsi` files, and DT edit patches applied after Armada's |

## Devices

The RP6 is the first device. Keep device-specific work separable so another device can be added the
same way: group `series` entries under `# --- <device> ---` (generic fixes under `common`), name DT
edit patches after the device tree they touch, and keep config that only one device needs commented with
that device. A new device adds its own section, DT patches and config lines; nothing in `build.sh` is
device-specific.
