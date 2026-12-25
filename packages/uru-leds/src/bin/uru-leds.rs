//! uru-leds: change the LEDs through uru-ledsd.

use std::process::ExitCode;

use uru_leds::settings::Rgb;

const USAGE: &str = "\
usage: uru-leds status
       uru-leds on | off | toggle
       uru-leds colour RRGGBB [ZONE]       one zone, or all of them
       uru-leds brightness 0-255 [ZONE]    one zone, or all of them
       uru-leds linked on | off            every zone shares the first zone's settings
       uru-leds follow on | off            scale with the display backlight

While linked, changing one zone changes them all.";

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

    fn set_enabled(&self, enabled: bool) -> zbus::Result<()>;
    fn set_linked(&self, linked: bool) -> zbus::Result<()>;
    fn set_follow_display(&self, follow: bool) -> zbus::Result<()>;
    fn set_zone(&self, zone: &str, color: u32, brightness: u8) -> zbus::Result<()>;
}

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
    for (id, label, color, brightness) in leds.zones()? {
        println!(
            "zone {id}: {} at {brightness} ({label})",
            Rgb::from_u32(color)
        );
    }
    Ok(())
}

/// Applies `edit` to the named zone, or to every zone (just the first while linked: the daemon
/// spreads it).
fn edit_zones(
    leds: &LedsProxyBlocking<'_>,
    zone: Option<&str>,
    edit: impl Fn(u32, u8) -> (u32, u8),
) -> zbus::Result<Result<(), String>> {
    let zones = leds.zones()?;
    let targets: Vec<_> = match zone {
        Some(name) => match zones.iter().find(|(id, ..)| id == name) {
            Some(z) => vec![z],
            None => {
                let ids: Vec<_> = zones.iter().map(|(id, ..)| id.as_str()).collect();
                return Ok(Err(format!("no zone {name:?} (zones: {})", ids.join(", "))));
            }
        },
        None if leds.linked()? => zones.iter().take(1).collect(),
        None => zones.iter().collect(),
    };
    for (id, _, color, brightness) in targets {
        let (color, brightness) = edit(*color, *brightness);
        leds.set_zone(id, color, brightness)?;
    }
    Ok(Ok(()))
}

fn run(args: &[String]) -> zbus::Result<Result<(), String>> {
    let conn = zbus::blocking::Connection::system()?;
    let leds = LedsProxyBlocking::new(&conn)?;
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args.as_slice() {
        ["status"] => status(&leds)?,
        ["on"] => leds.set_enabled(true)?,
        ["off"] => leds.set_enabled(false)?,
        ["toggle"] => leds.set_enabled(!leds.enabled()?)?,
        ["colour" | "color", rgb, zone @ ..] if zone.len() <= 1 => {
            let rgb: Rgb = match rgb.parse() {
                Ok(rgb) => rgb,
                Err(err) => return Ok(Err(err)),
            };
            return edit_zones(&leds, zone.first().copied(), |_, b| (rgb.to_u32(), b));
        }
        ["brightness", level, zone @ ..] if zone.len() <= 1 => {
            let Ok(level) = level.parse::<u8>() else {
                return Ok(Err(format!("brightness is 0-255, not {level:?}")));
            };
            return edit_zones(&leds, zone.first().copied(), |c, _| (c, level));
        }
        ["linked", word] if on_off(word).is_some() => leds.set_linked(on_off(word).unwrap())?,
        ["follow", word] if on_off(word).is_some() => {
            leds.set_follow_display(on_off(word).unwrap())?
        }
        _ => return Ok(Err(USAGE.to_string())),
    }
    Ok(Ok(()))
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
