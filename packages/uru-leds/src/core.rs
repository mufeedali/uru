//! The daemon's state: the device's zones, the user's settings, and what is on the LEDs now.

use std::io;
use std::path::{Path, PathBuf};
use std::time::Instant;

use crate::backend::{self, Backend};
use crate::backlight::Backlight;
use crate::effect::{Effect, Layout};
use crate::profile::{self, DeviceIdentity, Profile};
use crate::settings::{self, Rgb, Settings, ZoneSetting};

pub struct Paths {
    pub sysfs: PathBuf,
    pub profiles: PathBuf,
    pub state: PathBuf,
}

struct Zone {
    id: String,
    label: String,
    backend: Box<dyn Backend>,
    layout: Layout,
}

pub struct Core {
    device: Option<String>,
    zones: Vec<Zone>,
    backlight: Option<Backlight>,
    settings: Settings,
    state: PathBuf,
    asleep: bool,
    /// The display's level (0.0-1.0) as last read; `None` without a backlight to follow.
    display: Option<f64>,
    /// Animations run on time since the daemon started.
    start: Instant,
}

#[derive(Debug)]
pub enum Error {
    /// No profile matches this device.
    Unsupported,
    UnknownZone(String),
    InvalidEffect(String),
    Io(io::Error),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Unsupported => write!(f, "this device has no LED profile"),
            Error::UnknownZone(id) => write!(f, "no zone {id:?}"),
            Error::InvalidEffect(why) => write!(f, "invalid effect: {why}"),
            Error::Io(err) => write!(f, "{err}"),
        }
    }
}

impl From<io::Error> for Error {
    fn from(err: io::Error) -> Self {
        Error::Io(err)
    }
}

impl Core {
    pub fn new(paths: &Paths) -> Self {
        let identity = DeviceIdentity::read(&paths.sysfs);
        let profile = match profile::find(&paths.profiles, &identity) {
            Ok(Some((path, profile))) => {
                eprintln!("uru-ledsd: {} ({})", profile.name, path.display());
                Some(profile)
            }
            Ok(None) => {
                eprintln!(
                    "uru-ledsd: no LED profile for {:?} {:?}",
                    identity.model, identity.compatible
                );
                None
            }
            Err(err) => {
                eprintln!("uru-ledsd: cannot read {}: {err}", paths.profiles.display());
                None
            }
        };
        Self::with_profile(profile, &paths.sysfs, paths.state.clone())
    }

    fn with_profile(profile: Option<Profile>, sysfs: &Path, state: PathBuf) -> Self {
        let mut settings = Settings::load(&state);
        let (device, zones, backlight) = match profile {
            Some(p) => {
                let zones = p
                    .zones
                    .iter()
                    .map(|z| Zone {
                        id: z.id.clone(),
                        label: z.label.clone(),
                        backend: backend::build(&z.backend, sysfs),
                        layout: match &z.bearings {
                            Some(b) => Layout::from_bearings(b),
                            None => Layout::even(z.segment_count()),
                        },
                    })
                    .collect();
                let backlight = p
                    .backlight
                    .as_deref()
                    .map(|name| Backlight::new(sysfs, name));
                settings.normalize(&p.zone_ids());
                (Some(p.name), zones, backlight)
            }
            None => (None, Vec::new(), None),
        };
        let mut core = Core {
            device,
            zones,
            backlight,
            settings,
            state,
            asleep: false,
            display: None,
            start: Instant::now(),
        };
        core.refresh_display();
        core
    }

    fn zone_ids(&self) -> Vec<&str> {
        self.zones.iter().map(|z| z.id.as_str()).collect()
    }

    pub fn device(&self) -> &str {
        self.device.as_deref().unwrap_or("")
    }

    pub fn available(&self) -> bool {
        self.zones.iter().any(|z| z.backend.present())
    }

    pub fn settings(&self) -> &Settings {
        &self.settings
    }

    pub fn backlight_name(&self) -> Option<&str> {
        self.backlight.as_ref().map(Backlight::name)
    }

    /// (id, label, main colour, brightness) for every zone, in profile order.
    pub fn zones(&self) -> Vec<(String, String, Rgb, u8)> {
        self.zones
            .iter()
            .map(|z| {
                let s = self.settings.zone(&z.id);
                (
                    z.id.clone(),
                    z.label.clone(),
                    s.effect.primary(),
                    s.brightness,
                )
            })
            .collect()
    }

    /// (id, effect) for every zone, in profile order.
    pub fn effects(&self) -> Vec<(String, Effect)> {
        self.zones
            .iter()
            .map(|z| (z.id.clone(), self.settings.zone(&z.id).effect))
            .collect()
    }

    /// (id, segment count) for every zone, in profile order.
    pub fn segments(&self) -> Vec<(String, usize)> {
        self.zones
            .iter()
            .map(|z| (z.id.clone(), z.backend.segments()))
            .collect()
    }

    /// (id, segment positions 0.0-1.0 clockwise from the top, in that order) for every zone:
    /// where the colours of a list land.
    pub fn segment_positions(&self) -> Vec<(String, Vec<f64>)> {
        self.zones
            .iter()
            .map(|z| (z.id.clone(), z.layout.clockwise()))
            .collect()
    }

    /// Re-reads the display level; call when the backlight changes.
    pub fn refresh_display(&mut self) {
        self.display = self.backlight.as_ref().and_then(Backlight::fraction);
    }

    fn display_level(&self) -> Option<f64> {
        if self.settings.follow_display {
            self.display
        } else {
            None
        }
    }

    fn lit(&self) -> bool {
        self.settings.enabled && !self.asleep && self.display_level() != Some(0.0)
    }

    /// Whether something on the LEDs is moving and needs frames: lit and an animated effect.
    pub fn animating(&self) -> bool {
        self.lit()
            && self
                .zones
                .iter()
                .any(|z| self.settings.zone(&z.id).effect.is_animated())
    }

    /// Brings the LEDs in line with the settings and the display. The backends skip writes
    /// that would not change anything, so repeated events cost nothing.
    pub fn apply(&mut self) {
        let t = self.start.elapsed().as_millis() as u64;
        self.apply_at(t);
    }

    /// As [`Core::apply`], rendering animated effects at `t_ms`.
    pub fn apply_at(&mut self, t_ms: u64) {
        let display = self.display_level();
        let on = self.settings.enabled && !self.asleep;
        for zone in &mut self.zones {
            let setting = self.settings.zone(&zone.id);
            let level = if on {
                settings::effective_level(setting.brightness, display)
            } else {
                0
            };
            let colors = setting.effect.render(&zone.layout, t_ms);
            if let Err(err) = zone.backend.apply(&colors, level) {
                eprintln!("uru-ledsd: zone {}: {err}", zone.id);
            }
        }
    }

    /// Forgets what the LEDs show, so the next apply rewrites them (hardware reset, new device).
    pub fn invalidate(&mut self) {
        for zone in &mut self.zones {
            zone.backend.forget();
        }
    }

    /// Off before the system sleeps.
    pub fn sleep(&mut self) {
        self.asleep = true;
        self.apply();
    }

    /// Back after waking; the LED controller lost its state, so write everything.
    pub fn wake(&mut self) {
        self.asleep = false;
        self.refresh_display();
        self.invalidate();
        self.apply();
    }

    fn change(
        &mut self,
        edit: impl FnOnce(&mut Settings, &[&str]) -> Result<(), Error>,
    ) -> Result<(), Error> {
        if self.device.is_none() {
            return Err(Error::Unsupported);
        }
        let ids: Vec<String> = self.zone_ids().iter().map(|s| s.to_string()).collect();
        let ids: Vec<&str> = ids.iter().map(String::as_str).collect();
        let mut next = self.settings.clone();
        edit(&mut next, &ids)?;
        next.save(&self.state)?;
        self.settings = next;
        self.apply();
        Ok(())
    }

    pub fn set_enabled(&mut self, enabled: bool) -> Result<(), Error> {
        self.change(|s, _| {
            s.enabled = enabled;
            Ok(())
        })
    }

    pub fn set_linked(&mut self, linked: bool) -> Result<(), Error> {
        self.change(|s, ids| {
            s.set_linked(ids, linked);
            Ok(())
        })
    }

    pub fn set_follow_display(&mut self, follow: bool) -> Result<(), Error> {
        self.refresh_display();
        self.change(|s, _| {
            s.follow_display = follow;
            Ok(())
        })
    }

    /// One colour on the zone (every zone while linked).
    pub fn set_zone(&mut self, id: &str, color: Rgb, brightness: u8) -> Result<(), Error> {
        self.edit_zone(id, |z| *z = ZoneSetting::solid(color, brightness))
    }

    pub fn set_effect(&mut self, id: &str, effect: Effect) -> Result<(), Error> {
        effect.validate().map_err(Error::InvalidEffect)?;
        self.edit_zone(id, |z| z.effect = effect)
    }

    pub fn set_brightness(&mut self, id: &str, brightness: u8) -> Result<(), Error> {
        self.edit_zone(id, |z| z.brightness = brightness)
    }

    fn edit_zone(&mut self, id: &str, edit: impl FnOnce(&mut ZoneSetting)) -> Result<(), Error> {
        self.change(|s, ids| {
            if !ids.contains(&id) {
                return Err(Error::UnknownZone(id.to_string()));
            }
            let mut zone = s.zone(id);
            edit(&mut zone);
            s.set_zone(ids, id, zone);
            Ok(())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::tests::fake_led;
    use std::fs;

    struct Rig {
        _dir: tempfile::TempDir,
        sysfs: PathBuf,
        state: PathBuf,
    }

    fn rig() -> Rig {
        let dir = tempfile::tempdir().unwrap();
        let sysfs = dir.path().join("sys");
        for name in ["rgb:l1", "rgb:l2", "rgb:r1"] {
            fake_led(&sysfs, name, "blue green red", 255);
        }
        let bl = sysfs.join("class/backlight/panel");
        fs::create_dir_all(&bl).unwrap();
        fs::write(bl.join("max_brightness"), "100\n").unwrap();
        fs::write(bl.join("brightness"), "50\n").unwrap();
        let state = dir.path().join("state/state.json");
        Rig {
            sysfs,
            state,
            _dir: dir,
        }
    }

    fn profile() -> Profile {
        toml::from_str(
            r#"
name = "Test"
compatible = ["test,board"]
backlight = "panel"
[[zone]]
id = "left"
label = "Left"
backend = { type = "multicolor", leds = ["rgb:l1", "rgb:l2"] }
[[zone]]
id = "right"
label = "Right"
backend = { type = "multicolor", leds = ["rgb:r1"] }
"#,
        )
        .unwrap()
    }

    fn led(rig: &Rig, name: &str) -> (String, String) {
        let dir = rig.sysfs.join("class/leds").join(name);
        let read = |f: &str| fs::read_to_string(dir.join(f)).unwrap().trim().to_string();
        (read("multi_intensity"), read("brightness"))
    }

    fn core(rig: &Rig) -> Core {
        Core::with_profile(Some(profile()), &rig.sysfs, rig.state.clone())
    }

    #[test]
    fn off_by_default_then_on_following_the_display() {
        let rig = rig();
        let mut core = core(&rig);
        assert!(core.available());
        core.apply();
        assert_eq!(led(&rig, "rgb:l1").1, "0");

        core.set_enabled(true).unwrap();
        // Default 00C8FF at 180, display at half: blue green red order, level 90.
        assert_eq!(led(&rig, "rgb:l1"), ("255 200 0".into(), "90".into()));

        core.set_follow_display(false).unwrap();
        assert_eq!(led(&rig, "rgb:r1").1, "180");
    }

    #[test]
    fn display_changes_reach_the_leds() {
        let rig = rig();
        let mut core = core(&rig);
        core.set_enabled(true).unwrap();
        fs::write(rig.sysfs.join("class/backlight/panel/brightness"), "100\n").unwrap();
        core.refresh_display(); // what a backlight uevent does
        core.apply();
        assert_eq!(led(&rig, "rgb:l1").1, "180");
    }

    #[test]
    fn unlinked_zones_are_independent() {
        let rig = rig();
        let mut core = core(&rig);
        core.set_enabled(true).unwrap();
        core.set_follow_display(false).unwrap();
        core.set_linked(false).unwrap();
        core.set_zone("right", Rgb(255, 0, 0), 20).unwrap();
        assert_eq!(led(&rig, "rgb:r1"), ("0 0 255".into(), "20".into()));
        assert_eq!(led(&rig, "rgb:l1"), ("255 200 0".into(), "180".into()));
        assert!(matches!(
            core.set_zone("middle", Rgb(0, 0, 0), 0),
            Err(Error::UnknownZone(_))
        ));
    }

    #[test]
    fn settings_survive_a_restart() {
        let rig = rig();
        core(&rig).set_zone("left", Rgb(1, 2, 3), 4).unwrap();
        let again = core(&rig);
        assert_eq!(
            again.settings().zone("right").effect.primary(),
            Rgb(1, 2, 3),
            "linked by default"
        );
    }

    #[test]
    fn sleep_turns_off_and_wake_rewrites() {
        let rig = rig();
        let mut core = core(&rig);
        core.set_enabled(true).unwrap();
        core.sleep();
        assert_eq!(led(&rig, "rgb:l1").1, "0");
        // The controller resets across sleep; the next write must happen even if nothing changed.
        core.wake();
        assert_eq!(led(&rig, "rgb:l1").1, "90");
        fs::write(rig.sysfs.join("class/leds/rgb:l1/brightness"), "0\n").unwrap();
        core.wake();
        assert_eq!(led(&rig, "rgb:l1").1, "90");
    }

    #[test]
    fn a_failed_save_changes_nothing() {
        let rig = rig();
        let mut core = core(&rig);
        fs::create_dir_all(&rig.state).unwrap(); // a directory where the file should go
        assert!(core.set_enabled(true).is_err());
        assert!(!core.settings().enabled);
        assert_eq!(led(&rig, "rgb:l1").1, "0");
    }

    #[test]
    fn unsupported_device() {
        let rig = rig();
        let mut core = Core::with_profile(None, &rig.sysfs, rig.state.clone());
        assert!(!core.available());
        assert!(matches!(core.set_enabled(true), Err(Error::Unsupported)));
        core.apply();
    }

    #[test]
    fn each_segment_gets_its_colour() {
        let rig = rig();
        let mut core = core(&rig);
        core.set_enabled(true).unwrap();
        core.set_follow_display(false).unwrap();
        core.set_linked(false).unwrap();
        core.set_effect(
            "left",
            Effect::Segments {
                colors: vec![Rgb(255, 0, 0), Rgb(0, 0, 255)],
            },
        )
        .unwrap();
        assert_eq!(
            led(&rig, "rgb:l1").0,
            "0 0 255",
            "red, in blue green red order"
        );
        assert_eq!(led(&rig, "rgb:l2").0, "255 0 0");
        assert_eq!(
            core.segments(),
            vec![("left".into(), 2), ("right".into(), 1)]
        );
    }

    #[test]
    fn brightness_keeps_the_effect() {
        let rig = rig();
        let mut core = core(&rig);
        let rainbow = Effect::Rainbow { period_ms: 2000 };
        core.set_effect("left", rainbow.clone()).unwrap();
        core.set_brightness("left", 40).unwrap();
        let zone = core.settings().zone("right");
        assert_eq!(
            (zone.effect, zone.brightness),
            (rainbow, 40),
            "linked by default"
        );
    }

    #[test]
    fn invalid_effects_are_refused() {
        let rig = rig();
        let mut core = core(&rig);
        let bad = Effect::Wave {
            colors: vec![Rgb(1, 2, 3)],
            period_ms: 2000,
        };
        assert!(matches!(
            core.set_effect("left", bad),
            Err(Error::InvalidEffect(_))
        ));
    }

    #[test]
    fn animates_only_when_lit_and_moving() {
        let rig = rig();
        let mut core = core(&rig);
        core.set_effect("left", Effect::Rainbow { period_ms: 2000 })
            .unwrap();
        assert!(!core.animating(), "off");
        core.set_enabled(true).unwrap();
        assert!(core.animating());
        fs::write(rig.sysfs.join("class/backlight/panel/bl_power"), "4\n").unwrap();
        core.refresh_display();
        assert!(!core.animating(), "display dark");
        core.set_follow_display(false).unwrap();
        assert!(core.animating(), "not following the display");
        core.sleep();
        assert!(!core.animating(), "asleep");
        core.wake();
        core.set_effect("left", Effect::solid(Rgb(1, 2, 3)))
            .unwrap();
        assert!(!core.animating(), "static");
    }
}
