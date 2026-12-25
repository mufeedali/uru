# Mechanix App Issues

Fixes are developed in RP6 patch repos under `/home/mufeed/Projects/rp6/` or upstream, then carried in Uru package stages until merged.

## Issues

- **Flutter engine scaling/touch:** `mechanix-flutter-engine` 3.47.1-5 lacks upstream touch-scale fix `7fd71c2`; fractional scaling is unsupported (`2.5` output is reported as `3`). `-k` apps (Browser, Clock) get wrong scale and touch only hits the top-left third. Engine is packaged from `dhruveshb-mecha/mechanix-flutter-engine` using `flutter-elinux/flutter-elinux` 3.47.1 artifacts.
- **Remaining `-s 1` apps:** Files, Settings, Notes, Terminal, Music still force scale 1, masking touch but breaking HiDPI. Remove after engine fix.
- **mechanix-browser:** CEF Terms dialog is a separate ~600×508 native window, taller than RP6's ~396px logical work area; needs clamping/scrolling/responsive layout. Forced OSK shrinks Browser to ~766×166 and cached `_baseHeight`/`OverflowBox` clips content.
- **mechanix-clock:** fixed-height layout clips timer buttons at RP6 logical size; make responsive/scrollable.
- **mechanix-files packaging:** RPM omits `libaudioplayers_elinux_plugin.so` and `libvideo_player_elinux_plugin.so` (tracked ELF gap). Fix: add both bundle plugin libraries to `packaging/nfpm/nfpm.yaml`.
- **mechanix-files behavior:** open unsupported files/“Open with…” via `org.freedesktop.portal.OpenURI.OpenFile`; honor XDG user dirs; load `libpdfium` by soname; declare `gio` runtime dependency.
- **mechanix-settings:** Display/Power tabs still call removed legacy services; wire to `mxbrightnessd`, `mxpowerd`, `mxconfig`; hide Battery profiles when `power-profiles-daemon` is absent; drop Comet branding; remove `-s 1`.

## Uru Nice-to-Haves

- LED controls in `mechanix-settings` on `uru-leds`' D-Bus API (`dev.mufeed.Uru.Leds1`, polkit-gated; see `packages/uru-leds/README.md`).
- Armada Control's Game Mode RGB tab reports no RGB support since `armada-rgb` is gone; an adapter onto `uru-leds` would bring it back.
