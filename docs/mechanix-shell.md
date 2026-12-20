# Mechanix Shell Stack Issues

Covers `mechanix-comp`, launcher/shell, greeter, session, portals, and core daemons.

## Issues

- **Gamepad UI navigation missing:** no directional focus/activate/back handling in shell, greeter, lockscreen, or dialogs. Add semantic navigation in `mecha-wayland`/`mechanix-launcher`; never intercept while a client surface is focused.
- **No XWayland:** `mechanix-comp` has no XWayland support, blocking X11 apps/games.
- **Network agent / oo7 secrets:** `network-agent` does not persist/recall secrets in oo7. `SaveSecrets`/`DeleteSecrets` are no-ops, `GetSecrets` refuses when `ALLOW_INTERACTION==0`, and `802-1x`/VPN are unsupported. Agent-owned Wi-Fi profiles lose credentials.
- **Lockscreen PIN management:** `mxpin` requires root; there is no Polkit-gated D-Bus service for `mechanix-settings` to set/change/unset the user's PIN.
- **Clock format:** shell clock is hardcoded to `%H:%M`; add an `mxconfig` clock-format key and honor it in status bar, lockscreen, and greeter.
- **Other known issues:** icon lookup ignores parts of the icon-theme spec and notifications ignore `app_icon`; notification inline reply cannot take keyboard focus; oo7 leaves a dead prompt after a cancelled unlock; prompt-open latency/perf.

## Uru Nice-to-Haves

- Add **Steam Mode / Switch to Gaming Mode** to the launcher power menu (`os-session-select gamescope` / `session-control switch-gamemode`).
