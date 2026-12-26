//! uru-leds: change the LEDs through uru-ledsd.

use std::collections::HashMap;
use std::process::ExitCode;

use uru_leds::effect::Effect;
use uru_leds::settings::Rgb;

const USAGE: &str = "\
usage: uru-leds status
       uru-leds on | off | toggle
       uru-leds colour RRGGBB [ZONE]                one colour
       uru-leds brightness 0-255 [ZONE]
       uru-leds gradient RRGGBB RRGGBB... [ZONE]    colours spread round the zone
       uru-leds segments RRGGBB RRGGBB... [ZONE]    a colour per segment
       uru-leds breathing RRGGBB [MS] [ZONE]        fade in and out (MS per cycle)
       uru-leds shift RRGGBB RRGGBB... [MS] [ZONE]  blend through the colours
       uru-leds wave RRGGBB RRGGBB... [MS] [ZONE]   the colours travelling round
       uru-leds rainbow [MS] [ZONE]
       uru-leds effect JSON [ZONE]                  any effect, as in the README
       uru-leds linked on | off                     every zone shares the first zone's settings
       uru-leds follow on | off                     scale with the display backlight

Without ZONE a change reaches every zone (while linked, it does anyway).";

#[zbus::proxy(
    interface = "dev.mufeed.Uru.Leds1",
    default_service = "dev.mufeed.Uru.Leds1",
    default_path = "/dev/mufeed/Uru/Leds1"
)]
trait Leds {
    #[zbus(property)]
    fn available(&self) -> zbus::Result<bool>;
    #[zbus(property)]
    fn device(&self) -> zbus::Result<String>;
    #[zbus(property)]
    fn enabled(&self) -> zbus::Result<bool>;
    #[zbus(property)]
    fn linked(&self) -> zbus::Result<bool>;
    #[zbus(property)]
    fn follow_display(&self) -> zbus::Result<bool>;
    #[zbus(property)]
    fn zones(&self) -> zbus::Result<Vec<(String, String, u32, u8)>>;
    #[zbus(property)]
    fn effects(&self) -> zbus::Result<HashMap<String, String>>;
    #[zbus(property)]
    fn segments(&self) -> zbus::Result<HashMap<String, u32>>;

    fn set_enabled(&self, enabled: bool) -> zbus::Result<()>;
    fn set_linked(&self, linked: bool) -> zbus::Result<()>;
    fn set_follow_display(&self, follow: bool) -> zbus::Result<()>;
    fn set_zone(&self, zone: &str, color: u32, brightness: u8) -> zbus::Result<()>;
    fn set_effect(&self, zone: &str, effect: &str) -> zbus::Result<()>;
    fn set_brightness(&self, zone: &str, brightness: u8) -> zbus::Result<()>;
}

type Outcome = zbus::Result<Result<(), String>>;
/// Parsed effect arguments: colours, an optional period in ms and an optional zone.
type EffectArgs<'a> = (Vec<Rgb>, Option<u32>, Option<&'a str>);

fn on_off(word: &str) -> Option<bool> {
    match word {
        "on" => Some(true),
        "off" => Some(false),
        _ => None,
    }
}

fn status(leds: &LedsProxyBlocking<'_>) -> zbus::Result<()> {
    let yes_no = |b: bool| if b { "on" } else { "off" };
    println!("device:  {}", leds.device()?);
    println!("present: {}", if leds.available()? { "yes" } else { "no" });
    println!("enabled: {}", yes_no(leds.enabled()?));
    println!("linked:  {}", yes_no(leds.linked()?));
    println!("follow:  {}", yes_no(leds.follow_display()?));
    let effects = leds.effects()?;
    let segments = leds.segments()?;
    for (id, label, _, brightness) in leds.zones()? {
        println!(
            "zone {id} ({label}, {} segments) at {brightness}: {}",
            segments.get(&id).copied().unwrap_or(0),
            effects.get(&id).map(String::as_str).unwrap_or("?")
        );
    }
    Ok(())
}

/// The zones a change goes to: the named one, or every zone (just the first while linked: the
/// daemon spreads it).
fn targets(
    leds: &LedsProxyBlocking<'_>,
    zone: Option<&str>,
) -> zbus::Result<Result<Vec<String>, String>> {
    let ids: Vec<String> = leds.zones()?.into_iter().map(|(id, ..)| id).collect();
    Ok(match zone {
        Some(name) if ids.iter().any(|id| id == name) => Ok(vec![name.to_string()]),
        Some(name) => Err(format!("no zone {name:?} (zones: {})", ids.join(", "))),
        None if leds.linked()? => Ok(ids.into_iter().take(1).collect()),
        None => Ok(ids),
    })
}

fn for_zones(
    leds: &LedsProxyBlocking<'_>,
    zone: Option<&str>,
    f: impl Fn(&str) -> zbus::Result<()>,
) -> Outcome {
    match targets(leds, zone)? {
        Ok(ids) => {
            for id in ids {
                f(&id)?;
            }
            Ok(Ok(()))
        }
        Err(msg) => Ok(Err(msg)),
    }
}

fn set_effect(leds: &LedsProxyBlocking<'_>, zone: Option<&str>, effect: &Effect) -> Outcome {
    let json = serde_json::to_string(effect).expect("effects always serialise");
    for_zones(leds, zone, |id| leds.set_effect(id, &json))
}

/// Splits trailing `[MS] [ZONE]` off a list of colours.
fn parse_colors<'a>(args: &[&'a str], with_period: bool) -> Result<EffectArgs<'a>, String> {
    let mut colors = Vec::new();
    let mut rest = args;
    while let Some((first, tail)) = rest.split_first() {
        match first.parse::<Rgb>() {
            Ok(c) => colors.push(c),
            Err(_) => break,
        }
        rest = tail;
    }
    let mut period = None;
    if with_period
        && let Some((first, tail)) = rest.split_first()
        && let Ok(ms) = first.parse::<u32>()
    {
        period = Some(ms);
        rest = tail;
    }
    match rest {
        [] => Ok((colors, period, None)),
        [zone] => Ok((colors, period, Some(*zone))),
        _ => Err(USAGE.to_string()),
    }
}

/// Colours, then an optional period and zone, with at least `min` colours.
fn effect_args<'a>(rest: &[&'a str], period: bool, min: usize) -> Result<EffectArgs<'a>, String> {
    parse_colors(rest, period).and_then(|parsed| {
        if parsed.0.len() < min {
            Err(format!("needs at least {min} RRGGBB colour(s)\n\n{USAGE}"))
        } else {
            Ok(parsed)
        }
    })
}

fn run(args: &[String]) -> Outcome {
    let conn = zbus::blocking::Connection::system()?;
    let leds = LedsProxyBlocking::new(&conn)?;
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    const PERIOD: u32 = 3000;
    match args.as_slice() {
        ["status"] => {
            status(&leds)?;
            Ok(Ok(()))
        }
        ["on"] => leds.set_enabled(true).map(Ok),
        ["off"] => leds.set_enabled(false).map(Ok),
        ["toggle"] => leds.set_enabled(!leds.enabled()?).map(Ok),
        ["colour" | "color", rgb, zone @ ..] if zone.len() <= 1 => match rgb.parse::<Rgb>() {
            Ok(c) => set_effect(&leds, zone.first().copied(), &Effect::solid(c)),
            Err(err) => Ok(Err(err)),
        },
        ["brightness", level, zone @ ..] if zone.len() <= 1 => match level.parse::<u8>() {
            Ok(level) => for_zones(&leds, zone.first().copied(), |id| {
                leds.set_brightness(id, level)
            }),
            Err(_) => Ok(Err(format!("brightness is 0-255, not {level:?}"))),
        },
        ["gradient", rest @ ..] => match effect_args(rest, false, 2) {
            Ok((colors, _, zone)) => set_effect(&leds, zone, &Effect::Gradient { colors }),
            Err(msg) => Ok(Err(msg)),
        },
        ["segments", rest @ ..] => match effect_args(rest, false, 1) {
            Ok((colors, _, zone)) => set_effect(&leds, zone, &Effect::Segments { colors }),
            Err(msg) => Ok(Err(msg)),
        },
        ["breathing", rest @ ..] => match effect_args(rest, true, 1) {
            Ok((colors, ms, zone)) => set_effect(
                &leds,
                zone,
                &Effect::Breathing {
                    color: colors[0],
                    period_ms: ms.unwrap_or(PERIOD),
                },
            ),
            Err(msg) => Ok(Err(msg)),
        },
        ["shift", rest @ ..] => match effect_args(rest, true, 2) {
            Ok((colors, ms, zone)) => set_effect(
                &leds,
                zone,
                &Effect::Shift {
                    colors,
                    period_ms: ms.unwrap_or(PERIOD),
                },
            ),
            Err(msg) => Ok(Err(msg)),
        },
        ["wave", rest @ ..] => match effect_args(rest, true, 2) {
            Ok((colors, ms, zone)) => set_effect(
                &leds,
                zone,
                &Effect::Wave {
                    colors,
                    period_ms: ms.unwrap_or(PERIOD),
                },
            ),
            Err(msg) => Ok(Err(msg)),
        },
        ["rainbow", rest @ ..] => match effect_args(rest, true, 0) {
            Ok((_, ms, zone)) => set_effect(
                &leds,
                zone,
                &Effect::Rainbow {
                    period_ms: ms.unwrap_or(PERIOD),
                },
            ),
            Err(msg) => Ok(Err(msg)),
        },
        ["effect", json, zone @ ..] if zone.len() <= 1 => {
            match serde_json::from_str::<Effect>(json) {
                Ok(effect) => set_effect(&leds, zone.first().copied(), &effect),
                Err(err) => Ok(Err(format!("invalid effect: {err}"))),
            }
        }
        ["linked", word] if on_off(word).is_some() => {
            leds.set_linked(on_off(word).unwrap()).map(Ok)
        }
        ["follow", word] if on_off(word).is_some() => {
            leds.set_follow_display(on_off(word).unwrap()).map(Ok)
        }
        _ => Ok(Err(USAGE.to_string())),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(Ok(())) => ExitCode::SUCCESS,
        Ok(Err(msg)) => {
            eprintln!("{msg}");
            ExitCode::from(2)
        }
        Err(zbus::Error::MethodError(name, Some(msg), _)) => {
            eprintln!("uru-leds: {msg} ({name})");
            ExitCode::FAILURE
        }
        Err(err) => {
            eprintln!("uru-leds: {err}");
            ExitCode::FAILURE
        }
    }
}
