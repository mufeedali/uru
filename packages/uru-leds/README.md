# uru-leds

Uru's LED service. `uru-ledsd` is the one writer for the device's lighting: it applies the saved
settings at boot, scales them with the display backlight, turns the LEDs off across sleep, and
serves the settings on the system bus. `uru-leds` is a small command-line client.

## Behaviour

- **Zones** are what the user sets: an effect and a brightness (0-255) each. On the RP6 they are the
  left and right stick rings, each four separately coloured segments.
- **Effects** run from a plain colour to fully custom animation (below). Animated effects render about
  25 frames a second, only while the LEDs are lit and the display is on; static ones cost nothing
  after they are written.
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

Backends: `multicolor` (Linux multicolor LED class devices; channel order from `multi_index`). A
zone's `leds` are its segments. `bearings` (optional, one per LED, degrees clockwise from the top)
say where each sits; effects lay colours out by place, clockwise from the top, and travelling
effects turn clockwise, so zones wired in different orders look alike (the RP6's right ring is
mounted half a turn from the left). Without `bearings`, segments are taken as evenly spaced in
`leds` order.
Other hardware (separate per-channel LEDs, serial controllers) is a new `BackendSpec` variant and a
`Backend` implementation in `src/backend.rs`.

## Effects

JSON, tagged by `kind`; colours are `"RRGGBB"`, periods `period_ms` (250-60000) per cycle. Colour
lists go round the zone clockwise from the top. Animated effects cost little: on the RP6 a rainbow
adds about 5 mA (2% of a core, ~2400 I2C interrupts a second) over static colours.

| `kind` | Fields | Shows |
|---|---|---|
| `solid` | `color` | one colour |
| `segments` | `colors` | a colour per segment, repeating |
| `gradient` | `colors` (2+) | the colours spread round the zone |
| `breathing` | `color`, `period_ms` | fading in and out |
| `shift` | `colors` (2+), `period_ms` | the whole zone blending through the colours |
| `wave` | `colors` (2+), `period_ms` | a gradient travelling round the zone |
| `rainbow` | `period_ms` | every hue travelling round the zone |
| `custom` | `frames`: `[{colors, hold_ms, fade_ms}]` | frames of per-segment colours, each held and faded into the next |

```json
{"kind": "wave", "colors": ["FF0000", "0000FF"], "period_ms": 3000}
```

## D-Bus

`dev.mufeed.Uru.Leds1` at `/dev/mufeed/Uru/Leds1`, interface of the same name:

| Member | Type | |
|---|---|---|
| `Available` | `b` property | a profile matched and its LEDs exist |
| `Device` | `s` property | the profile's name |
| `Enabled`, `Linked`, `FollowDisplay` | `b` properties | |
| `Zones` | `a(ssuy)` property | id, label, main colour `0xRRGGBB`, brightness |
| `Effects` | `a{ss}` property | zone id → its effect as JSON |
| `Segments` | `a{su}` property | zone id → segment count |
| `SegmentPositions` | `a{sad}` property | zone id → each segment's place, 0.0-1.0 clockwise from the top, in the order colour lists use |
| `SetEnabled(b)`, `SetLinked(b)`, `SetFollowDisplay(b)` | methods | |
| `SetEffect(s zone, s effect_json)` | method | keeps the brightness; every zone while linked |
| `SetBrightness(s zone, y brightness)` | method | keeps the effect; every zone while linked |
| `SetZone(s zone, u colour, y brightness)` | method | a solid colour and brightness; every zone while linked |

Properties emit `PropertiesChanged`. Every method checks polkit action
`dev.mufeed.Uru.leds.configure` (granted to the active local session, admin otherwise;
root always).

```sh
uru-leds status
uru-leds on
uru-leds colour FF8000
uru-leds brightness 120 right
uru-leds wave FF0000 0000FF 2000
uru-leds effect '{"kind":"breathing","color":"00C8FF","period_ms":4000}' left
```

## Development

`cargo test`; set `CARGO_TARGET_DIR` outside this directory (the package hash covers every file
here). `URU_LEDS_SYSFS`, `URU_LEDS_PROFILES` and `STATE_DIRECTORY` point the daemon elsewhere.
