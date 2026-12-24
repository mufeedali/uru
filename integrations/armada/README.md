# Armada integration inputs

Temporary inputs Uru consumes from pinned `armada-os/armada`
(`ARMADA_COMMIT` in `../../armada.env`). See
[`../../docs/ownership.md`](../../docs/ownership.md) for the inventory and exit
plan.

- **`files.manifest`** lists exact files/symlinks copied from Armada's
  `system_files/` by `build_files/25-armada-files.sh`. Entries are relative to
  `system_files/`; blank lines and `#` comments are ignored. Upstream additions
  are ignored until deliberately added here.
- **`overrides/`** contains full replacements of Armada paths (currently
  `usr/libexec/armada/session-control`, `usr/libexec/armada/steam-oobe-marker` and
  `etc/NetworkManager/conf.d/99-valve-wifi-backend.conf`). It is applied after the manifest copy;
  overrides must not also appear in the manifest.

Validate the manifest and overrides against the pinned Armada checkout:

```bash
just fetch-armada
./scripts/check-armada-files.sh
```

When bumping `ARMADA_COMMIT`: fetch, update this manifest/overrides for any
renames or removals, run `just check` and `just test`, then verify on RP6.
