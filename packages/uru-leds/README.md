# uru-leds

Uru's LED service. `uru-ledsd` is the one writer for the device's lighting: it applies the saved
settings at boot, scales them with the display backlight, turns the LEDs off across sleep, and
serves the settings on the system bus. `uru-leds` is a small command-line client.

## Behaviour

- **Zones** are what the user sets: a colour (RRGGBB) and a brightness (0-255) each. On the RP6 they
  are the left and right stick rings.
- **Linked** (default): every zone takes the first zone's colour and brightness.
- **Follow display** (default): the LED level is the zone's brightness times the backlight's
  `brightness / max_brightness`, never rounding a lit zone down to off. The kernel sends a uevent on
  every backlight write, so this works without polling and whoever sets the backlight
  (mxbrightnessd, Steam, idle dimming).
- **Sleep**: a logind delay inhibitor holds sleep until the LEDs are off; on wake they are restored
  after the system has resumed, so the restore never delays the wake.
- Off by default. Settings live in `/var/lib/uru-leds/state.json`.

## Devices

One TOML file per device in `/usr/share/uru-leds/devices/` (`data/devices/` here). The first file,
in name order, whose `compatible` (or exact `models`) entry matches the device tree is used:

```toml
name = "Retroid Pocket 6"
compatible = ["retroidpocket,rp6"]
backlight = "ae94000.dsi.0"          # /sys/class/backlight/<name>; omit to never follow

[[zone]]
id = "left"
label = "Left stick"
backend = { type = "multicolor", leds = ["rgb:l1", "rgb:l2", "rgb:l3", "rgb:l4"] }
```

Backends: `multicolor` (Linux multicolor LED class devices; channel order from `multi_index`).
Other hardware (separate per-channel LEDs, serial controllers) is a new `BackendSpec` variant and a
`Backend` implementation in `src/backend.rs`.

## D-Bus

`dev.mufeed.Uru.Leds1` at `/dev/mufeed/Uru/Leds1`, interface of the same name:

| Member | Type | |
|---|---|---|
| `Available` | `b` property | a profile matched and its LEDs exist |
| `Device` | `s` property | the profile's name |
| `Enabled`, `Linked`, `FollowDisplay` | `b` properties | |
| `Zones` | `a(ssuy)` property | id, label, colour `0xRRGGBB`, brightness |
| `SetEnabled(b)`, `SetLinked(b)`, `SetFollowDisplay(b)` | methods | |
| `SetZone(s zone, u colour, y brightness)` | method | every zone while linked |

Properties emit `PropertiesChanged`. Every method checks polkit action
`dev.mufeed.Uru.leds.configure` (granted to the active local session, admin otherwise;
root always).

```sh
uru-leds status
uru-leds on
uru-leds colour FF8000
uru-leds brightness 120 right
```

## Development

`cargo test`; set `CARGO_TARGET_DIR` outside this directory (the package hash covers every file
here). `URU_LEDS_SYSFS`, `URU_LEDS_PROFILES` and `STATE_DIRECTORY` point the daemon elsewhere.
