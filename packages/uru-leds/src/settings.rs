//! The user's lighting settings, saved across reboots (sysfs forgets them).

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::io::{self, Write};
use std::path::Path;
use std::str::FromStr;

use serde::{Deserialize, Deserializer, Serialize, Serializer};

use crate::effect::Effect;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rgb(pub u8, pub u8, pub u8);

impl Rgb {
    pub fn from_u32(value: u32) -> Self {
        Rgb((value >> 16) as u8, (value >> 8) as u8, value as u8)
    }

    pub fn to_u32(self) -> u32 {
        (u32::from(self.0) << 16) | (u32::from(self.1) << 8) | u32::from(self.2)
    }
}

impl fmt::Display for Rgb {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{:02X}{:02X}{:02X}", self.0, self.1, self.2)
    }
}

impl FromStr for Rgb {
    type Err = String;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        let hex = s.strip_prefix('#').unwrap_or(s);
        if hex.len() != 6 {
            return Err(format!("not an RRGGBB colour: {s:?}"));
        }
        u32::from_str_radix(hex, 16)
            .map(Rgb::from_u32)
            .map_err(|_| format!("not an RRGGBB colour: {s:?}"))
    }
}

impl Serialize for Rgb {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.to_string())
    }
}

impl<'de> Deserialize<'de> for Rgb {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let s = String::deserialize(deserializer)?;
        s.parse().map_err(serde::de::Error::custom)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct ZoneSetting {
    pub effect: Effect,
    /// 0-255, before following the display.
    pub brightness: u8,
}

impl ZoneSetting {
    pub fn solid(color: Rgb, brightness: u8) -> Self {
        ZoneSetting {
            effect: Effect::solid(color),
            brightness,
        }
    }
}

/// Reads both `{"effect": ..., "brightness": n}` and the first format, `{"color": "RRGGBB", ...}`.
impl<'de> Deserialize<'de> for ZoneSetting {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        #[derive(Deserialize)]
        struct Raw {
            effect: Option<Effect>,
            color: Option<Rgb>,
            brightness: u8,
        }
        let raw = Raw::deserialize(deserializer)?;
        let effect = match (raw.effect, raw.color) {
            (Some(effect), _) => effect,
            (None, Some(color)) => Effect::solid(color),
            (None, None) => return Err(serde::de::Error::missing_field("effect")),
        };
        Ok(ZoneSetting {
            effect,
            brightness: raw.brightness,
        })
    }
}

pub fn default_zone() -> ZoneSetting {
    ZoneSetting::solid(Rgb(0x00, 0xC8, 0xFF), 180)
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub enabled: bool,
    /// Every zone shares the first zone's colour and brightness.
    pub linked: bool,
    /// Scale the LEDs with the display backlight.
    pub follow_display: bool,
    pub zones: BTreeMap<String, ZoneSetting>,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            enabled: false,
            linked: true,
            follow_display: true,
            zones: BTreeMap::new(),
        }
    }
}

impl Settings {
    /// Reads saved settings; a missing or unreadable file gives the defaults.
    pub fn load(path: &Path) -> Self {
        match fs::read_to_string(path) {
            Ok(text) => serde_json::from_str(&text).unwrap_or_else(|err| {
                eprintln!("uru-ledsd: ignoring unreadable {}: {err}", path.display());
                Settings::default()
            }),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Settings::default(),
            Err(err) => {
                eprintln!("uru-ledsd: cannot read {}: {err}", path.display());
                Settings::default()
            }
        }
    }

    /// Replaces the file in one step, so a crash never leaves half of it.
    pub fn save(&self, path: &Path) -> io::Result<()> {
        if let Some(dir) = path.parent() {
            fs::create_dir_all(dir)?;
        }
        let tmp = path.with_extension("json.tmp");
        let mut file = fs::File::create(&tmp)?;
        file.write_all(serde_json::to_string_pretty(self)?.as_bytes())?;
        file.write_all(b"\n")?;
        file.sync_all()?;
        fs::rename(&tmp, path)
    }

    /// Gives every zone of the device a setting and, while linked, the first zone's.
    pub fn normalize(&mut self, zone_ids: &[&str]) {
        for id in zone_ids {
            self.zones
                .entry((*id).to_string())
                .or_insert_with(default_zone);
        }
        if self.linked {
            self.link(zone_ids);
        }
    }

    pub fn zone(&self, id: &str) -> ZoneSetting {
        self.zones.get(id).cloned().unwrap_or_else(default_zone)
    }

    /// Sets one zone, or every zone while linked.
    pub fn set_zone(&mut self, zone_ids: &[&str], id: &str, setting: ZoneSetting) {
        if self.linked {
            for zone in zone_ids {
                self.zones.insert((*zone).to_string(), setting.clone());
            }
        } else {
            self.zones.insert(id.to_string(), setting);
        }
    }

    pub fn set_linked(&mut self, zone_ids: &[&str], linked: bool) {
        self.linked = linked;
        if linked {
            self.link(zone_ids);
        }
    }

    fn link(&mut self, zone_ids: &[&str]) {
        if let Some(first) = zone_ids.first() {
            let setting = self.zone(first);
            for zone in zone_ids {
                self.zones.insert((*zone).to_string(), setting.clone());
            }
        }
    }
}

/// The LED level for a zone: its brightness, scaled by the display's when following it.
/// A lit zone never rounds down to off while the display is on.
pub fn effective_level(brightness: u8, display: Option<f64>) -> u8 {
    match display {
        None => brightness,
        Some(fraction) if brightness == 0 || fraction <= 0.0 => 0,
        Some(fraction) => (f64::from(brightness) * fraction.min(1.0))
            .round()
            .clamp(1.0, 255.0) as u8,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ZONES: [&str; 2] = ["left", "right"];

    #[test]
    fn colour_round_trips_through_hex() {
        let rgb: Rgb = "#00c8ff".parse().unwrap();
        assert_eq!(rgb, Rgb(0, 0xC8, 0xFF));
        assert_eq!(rgb.to_string(), "00C8FF");
        assert_eq!(Rgb::from_u32(rgb.to_u32()), rgb);
        assert!("00c8f".parse::<Rgb>().is_err());
        assert!("zzzzzz".parse::<Rgb>().is_err());
    }

    #[test]
    fn linked_zones_share_the_first_zone() {
        let mut s = Settings {
            linked: false,
            ..Settings::default()
        };
        s.normalize(&ZONES);
        let red = ZoneSetting::solid(Rgb(255, 0, 0), 10);
        s.set_zone(&ZONES, "right", red.clone());
        assert_eq!(s.zone("left"), default_zone());
        assert_eq!(s.zone("right"), red);

        s.set_linked(&ZONES, true);
        assert_eq!(
            s.zone("right"),
            default_zone(),
            "linking copies the first zone"
        );

        s.set_zone(&ZONES, "right", red.clone());
        assert_eq!(s.zone("left"), red, "a linked change reaches every zone");
    }

    #[test]
    fn missing_or_broken_file_gives_defaults() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("state.json");
        assert_eq!(Settings::load(&path), Settings::default());
        fs::write(&path, "{not json").unwrap();
        assert_eq!(Settings::load(&path), Settings::default());
    }

    #[test]
    fn save_then_load() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("sub/state.json");
        let mut s = Settings {
            enabled: true,
            ..Settings::default()
        };
        s.normalize(&ZONES);
        s.save(&path).unwrap();
        assert_eq!(Settings::load(&path), s);
        assert!(fs::read_to_string(&path).unwrap().contains("\"00C8FF\""));
    }

    #[test]
    fn reads_the_first_format() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("state.json");
        fs::write(
            &path,
            r#"{"enabled": true, "zones": {"left": {"color": "4FFF00", "brightness": 23}}}"#,
        )
        .unwrap();
        let s = Settings::load(&path);
        assert_eq!(s.zone("left"), ZoneSetting::solid(Rgb(0x4F, 0xFF, 0), 23));
    }

    #[test]
    fn partial_file_keeps_defaults_for_the_rest() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("state.json");
        fs::write(&path, r#"{"enabled": true}"#).unwrap();
        let s = Settings::load(&path);
        assert!(s.enabled && s.linked && s.follow_display);
    }

    #[test]
    fn level_follows_the_display() {
        assert_eq!(effective_level(180, None), 180);
        assert_eq!(effective_level(180, Some(0.5)), 90);
        assert_eq!(effective_level(180, Some(0.001)), 1, "dim, not off");
        assert_eq!(effective_level(180, Some(0.0)), 0, "display off");
        assert_eq!(effective_level(0, Some(1.0)), 0);
        assert_eq!(effective_level(255, Some(1.5)), 255);
    }
}
