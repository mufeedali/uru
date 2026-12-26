//! Device profiles: which LEDs form which zone, and which backlight to follow.
//!
//! One TOML file per device in the profiles directory, matched against the device tree. Adding a
//! device is a new file; a new kind of LED hardware is a new [`BackendSpec`] variant.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::Deserialize;

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    pub name: String,
    /// Device-tree `compatible` entries; any one matching selects the profile.
    #[serde(default)]
    pub compatible: Vec<String>,
    /// Exact device-tree `model` strings, for boards without a distinct compatible.
    #[serde(default)]
    pub models: Vec<String>,
    /// The display backlight (`/sys/class/backlight/<name>`) the LEDs follow.
    pub backlight: Option<String>,
    #[serde(rename = "zone")]
    pub zones: Vec<ZoneSpec>,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct ZoneSpec {
    pub id: String,
    pub label: String,
    pub backend: BackendSpec,
    /// Where each segment sits, as a compass bearing in degrees (0 at the top, clockwise), in the
    /// backend's order. Effects lay colours out by these; without them, segments are taken as
    /// evenly spaced clockwise from the top in backend order.
    #[serde(default)]
    pub bearings: Option<Vec<f64>>,
}

impl ZoneSpec {
    pub fn segment_count(&self) -> usize {
        match &self.backend {
            BackendSpec::Multicolor { leds } => leds.len(),
        }
    }
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(tag = "type", rename_all = "lowercase", deny_unknown_fields)]
pub enum BackendSpec {
    /// Linux multicolor LED class devices (`/sys/class/leds/<name>/multi_intensity`).
    Multicolor { leds: Vec<String> },
}

/// What the device tree says the board is.
#[derive(Clone, Debug, Default)]
pub struct DeviceIdentity {
    pub compatible: Vec<String>,
    pub model: String,
}

impl DeviceIdentity {
    pub fn read(sysfs: &Path) -> Self {
        let base = sysfs.join("firmware/devicetree/base");
        let strings = |name: &str| -> Vec<String> {
            fs::read(base.join(name))
                .map(|raw| {
                    raw.split(|b| *b == 0)
                        .filter(|s| !s.is_empty())
                        .map(|s| String::from_utf8_lossy(s).into_owned())
                        .collect()
                })
                .unwrap_or_default()
        };
        DeviceIdentity {
            compatible: strings("compatible"),
            model: strings("model").join(""),
        }
    }
}

impl Profile {
    pub fn matches(&self, device: &DeviceIdentity) -> bool {
        self.compatible
            .iter()
            .any(|c| device.compatible.contains(c))
            || self.models.contains(&device.model)
    }

    pub fn zone_ids(&self) -> Vec<&str> {
        self.zones.iter().map(|z| z.id.as_str()).collect()
    }

    fn validate(&self) -> Result<(), String> {
        if self.compatible.is_empty() && self.models.is_empty() {
            return Err("names no compatible or model".into());
        }
        if self.zones.is_empty() {
            return Err("has no zones".into());
        }
        for (i, zone) in self.zones.iter().enumerate() {
            if self.zones[..i].iter().any(|z| z.id == zone.id) {
                return Err(format!("repeats zone {:?}", zone.id));
            }
            let BackendSpec::Multicolor { leds } = &zone.backend;
            if leds.is_empty() {
                return Err(format!("zone {:?} has no LEDs", zone.id));
            }
            if let Some(b) = &zone.bearings {
                if b.len() != leds.len() {
                    return Err(format!(
                        "zone {:?} has {} bearings for {} LEDs",
                        zone.id,
                        b.len(),
                        leds.len()
                    ));
                }
                if b.iter().any(|x| !x.is_finite()) {
                    return Err(format!(
                        "zone {:?} has a bearing that is not a number",
                        zone.id
                    ));
                }
            }
        }
        Ok(())
    }
}

/// The first profile, in file-name order, that matches the device.
pub fn find(dir: &Path, device: &DeviceIdentity) -> io::Result<Option<(PathBuf, Profile)>> {
    let mut files: Vec<PathBuf> = match fs::read_dir(dir) {
        Ok(entries) => entries
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().is_some_and(|ext| ext == "toml"))
            .collect(),
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err),
    };
    files.sort();
    for path in files {
        let profile: Profile = match fs::read_to_string(&path)
            .map_err(|e| e.to_string())
            .and_then(|text| toml::from_str(&text).map_err(|e| e.to_string()))
            .and_then(|p: Profile| p.validate().map(|()| p))
        {
            Ok(profile) => profile,
            Err(err) => {
                eprintln!("uru-ledsd: skipping profile {}: {err}", path.display());
                continue;
            }
        };
        if profile.matches(device) {
            return Ok(Some((path, profile)));
        }
    }
    Ok(None)
}

#[cfg(test)]
mod tests {
    use super::*;

    const RP6: &str = r#"
name = "Retroid Pocket 6"
compatible = ["retroidpocket,rp6"]
backlight = "ae94000.dsi.0"

[[zone]]
id = "left"
label = "Left stick"
backend = { type = "multicolor", leds = ["rgb:l1", "rgb:l2"] }

[[zone]]
id = "right"
label = "Right stick"
backend = { type = "multicolor", leds = ["rgb:r1"] }
"#;

    fn rp6() -> DeviceIdentity {
        DeviceIdentity {
            compatible: vec!["retroidpocket,rp6".into(), "qcom,sm8550".into()],
            model: "Retroid Pocket 6".into(),
        }
    }

    #[test]
    fn reads_the_device_tree() {
        let dir = tempfile::tempdir().unwrap();
        let dt = dir.path().join("firmware/devicetree/base");
        fs::create_dir_all(&dt).unwrap();
        fs::write(dt.join("compatible"), b"retroidpocket,rp6\0qcom,sm8550\0").unwrap();
        fs::write(dt.join("model"), b"Retroid Pocket 6\0").unwrap();
        let id = DeviceIdentity::read(dir.path());
        assert_eq!(id.compatible, ["retroidpocket,rp6", "qcom,sm8550"]);
        assert_eq!(id.model, "Retroid Pocket 6");
    }

    #[test]
    fn finds_the_matching_profile() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("00-other.toml"),
            RP6.replace("retroidpocket,rp6", "other,board"),
        )
        .unwrap();
        fs::write(dir.path().join("10-broken.toml"), "name = ").unwrap();
        fs::write(dir.path().join("20-rp6.toml"), RP6).unwrap();
        fs::write(dir.path().join("README"), "not a profile").unwrap();
        let (path, profile) = find(dir.path(), &rp6()).unwrap().unwrap();
        assert!(path.ends_with("20-rp6.toml"));
        assert_eq!(profile.zone_ids(), ["left", "right"]);
        assert_eq!(profile.backlight.as_deref(), Some("ae94000.dsi.0"));
    }

    #[test]
    fn matches_by_model_too() {
        let profile: Profile = toml::from_str(&RP6.replace(
            r#"compatible = ["retroidpocket,rp6"]"#,
            r#"models = ["Retroid Pocket 6"]"#,
        ))
        .unwrap();
        assert!(profile.matches(&rp6()));
        assert!(!profile.matches(&DeviceIdentity::default()));
    }

    #[test]
    fn rejects_bad_profiles() {
        let dup = RP6.replace(r#"id = "right""#, r#"id = "left""#);
        let profile: Profile = toml::from_str(&dup).unwrap();
        assert!(profile.validate().is_err());
        assert!(toml::from_str::<Profile>(&RP6.replace("multicolor", "laser")).is_err());
        assert!(toml::from_str::<Profile>(&format!("{RP6}\nunknown = 1")).is_err());
    }

    #[test]
    fn no_directory_means_no_profile() {
        assert!(
            find(Path::new("/nonexistent/uru-leds"), &rp6())
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn shipped_profiles_parse() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("data/devices");
        let (_, profile) = find(&dir, &rp6()).unwrap().expect("the RP6 profile ships");
        assert_eq!(profile.zone_ids(), ["left", "right"]);
    }
}
