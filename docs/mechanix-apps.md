# Mechanix App Issues

Fixes are developed in RP6 patch repos under `/home/mufeed/Projects/rp6/` or upstream, then carried in Uru package stages until merged.

## Issues

- **Flutter engine:** built by `packages/mechanix-flutter-engine` from `mufeedali/mechanix-flutter-engine` (`uru` branch), which builds the Wayland embedder from Mecha's flutter-embedded-linux `master` (vsync, fractional scaling, texture damage and Wayland handles for webview_cef) with two patches: the released `FlutterDesktopViewProperties` layout and an event-driven main loop. Apps run at the display's scale; the build strips `-s 1` from Mecha's app entries.
- **mechanix-browser:** CEF Terms dialog is a separate ~600×508 native window, taller than RP6's ~396px logical work area; needs clamping/scrolling/responsive layout. Forced OSK shrinks Browser to ~766×166 and cached `_baseHeight`/`OverflowBox` clips content.
- **mechanix-clock:** fixed-height layout clips timer buttons at RP6 logical size; make responsive/scrollable.
- **mechanix-files packaging:** RPM omits `libaudioplayers_elinux_plugin.so` and `libvideo_player_elinux_plugin.so` (tracked ELF gap). Fix: add both bundle plugin libraries to `packaging/nfpm/nfpm.yaml`.
- **mechanix-files behavior:** open unsupported files/“Open with…” via `org.freedesktop.portal.OpenURI.OpenFile`; honor XDG user dirs; load `libpdfium` by soname; declare `gio` runtime dependency.
- **mechanix-settings:** Display/Power tabs still call removed legacy services; wire to `mxbrightnessd`, `mxpowerd`, `mxconfig`; hide Battery profiles when `power-profiles-daemon` is absent; drop Comet branding.

## Uru Nice-to-Haves

- LED controls in `mechanix-settings` on `uru-leds`' D-Bus API (`dev.mufeed.Uru.Leds1`, polkit-gated; see `packages/uru-leds/README.md`).
- Armada Control's Game Mode RGB tab reports no RGB support since `armada-rgb` is gone; an adapter onto `uru-leds` would bring it back.
