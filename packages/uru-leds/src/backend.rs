//! Writing a colour and level to a zone's LEDs.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::profile::BackendSpec;
use crate::settings::Rgb;

pub trait Backend: Send {
    /// Lights the zone at `level` (0-255, 0 is off), one colour per segment (repeating if
    /// fewer colours than segments are given).
    fn apply(&mut self, colors: &[Rgb], level: u8) -> io::Result<()>;
    /// How many separately coloured segments the zone has.
    fn segments(&self) -> usize;
    /// Whether any of the zone's LEDs exist yet (drivers can load after the daemon starts).
    fn present(&self) -> bool;
    /// Forgets what was written, so the next apply writes everything (the hardware was reset).
    fn forget(&mut self);
}

pub fn build(spec: &BackendSpec, sysfs: &Path) -> Box<dyn Backend> {
    match spec {
        BackendSpec::Multicolor { leds } => Box::new(Multicolor {
            leds: leds
                .iter()
                .map(|name| Led {
                    dir: sysfs.join("class/leds").join(name),
                    written: None,
                })
                .collect(),
        }),
    }
}

/// Linux multicolor LEDs: `multi_intensity` sets the colour, `brightness` the level.
///
/// Each file is written only when its value changes. Besides saving I2C traffic, this matters
/// for blocking LED drivers (the RP6's leds-group-multicolor over the HTR3212): a
/// `multi_intensity` write queues a brightness update, and the kernel keeps reporting the old
/// `brightness` while one is queued, so redundant writes only pile up queued work.
pub struct Multicolor {
    leds: Vec<Led>,
}

struct Led {
    dir: PathBuf,
    /// The (multi_intensity, brightness) last written.
    written: Option<(String, u32)>,
}

impl Led {
    fn write(&mut self, color: Rgb, level: u8) -> io::Result<()> {
        // multi_intensity follows multi_index's channel order, which is not always red green blue
        // (the RP6 is blue green red).
        let order = fs::read_to_string(self.dir.join("multi_index"))?;
        let intensity = order
            .split_whitespace()
            .map(|channel| match channel {
                "red" => color.0,
                "green" => color.1,
                "blue" => color.2,
                _ => 0,
            })
            .map(|v| v.to_string())
            .collect::<Vec<_>>()
            .join(" ");
        let max: u32 = fs::read_to_string(self.dir.join("max_brightness"))?
            .trim()
            .parse()
            .map_err(|e| {
                io::Error::new(io::ErrorKind::InvalidData, format!("max_brightness: {e}"))
            })?;
        let brightness = (u32::from(level) * max + 127) / 255;

        let (old_intensity, old_brightness) = match self.written.take() {
            Some((i, b)) => (Some(i), Some(b)),
            None => (None, None),
        };
        if old_intensity.as_deref() != Some(intensity.as_str()) {
            fs::write(self.dir.join("multi_intensity"), format!("{intensity}\n"))?;
        }
        if old_brightness != Some(brightness) {
            fs::write(self.dir.join("brightness"), format!("{brightness}\n"))?;
        }
        self.written = Some((intensity, brightness));
        Ok(())
    }
}

impl Backend for Multicolor {
    fn apply(&mut self, colors: &[Rgb], level: u8) -> io::Result<()> {
        let mut first_err = None;
        let black = [Rgb(0, 0, 0)];
        let colors = if colors.is_empty() {
            &black[..]
        } else {
            colors
        };
        for (i, led) in self.leds.iter_mut().enumerate() {
            let color = colors[i % colors.len()];
            if !led.dir.exists() {
                led.written = None;
                continue;
            }
            if let Err(err) = led.write(color, level) {
                first_err.get_or_insert(io::Error::new(
                    err.kind(),
                    format!("{}: {err}", led.dir.display()),
                ));
            }
        }
        first_err.map_or(Ok(()), Err)
    }

    fn present(&self) -> bool {
        self.leds.iter().any(|led| led.dir.exists())
    }

    fn segments(&self) -> usize {
        self.leds.len()
    }

    fn forget(&mut self) {
        for led in &mut self.leds {
            led.written = None;
        }
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A fake multicolor LED under `sysfs/class/leds/<name>`.
    pub(crate) fn fake_led(sysfs: &Path, name: &str, order: &str, max: u32) -> PathBuf {
        let dir = sysfs.join("class/leds").join(name);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("multi_index"), format!("{order}\n")).unwrap();
        fs::write(dir.join("max_brightness"), format!("{max}\n")).unwrap();
        fs::write(dir.join("multi_intensity"), "0 0 0\n").unwrap();
        fs::write(dir.join("brightness"), "0\n").unwrap();
        dir
    }

    fn read(dir: &Path, file: &str) -> String {
        fs::read_to_string(dir.join(file))
            .unwrap()
            .trim()
            .to_string()
    }

    #[test]
    fn writes_channels_in_multi_index_order() {
        let sysfs = tempfile::tempdir().unwrap();
        let bgr = fake_led(sysfs.path(), "rgb:l1", "blue green red", 255);
        let rgb = fake_led(sysfs.path(), "rgb:l2", "red green blue", 255);
        let mut backend = build(
            &BackendSpec::Multicolor {
                leds: vec!["rgb:l1".into(), "rgb:l2".into()],
            },
            sysfs.path(),
        );
        backend.apply(&[Rgb(1, 2, 3)], 180).unwrap();
        assert_eq!(read(&bgr, "multi_intensity"), "3 2 1");
        assert_eq!(read(&rgb, "multi_intensity"), "1 2 3");
        assert_eq!(read(&bgr, "brightness"), "180");
    }

    #[test]
    fn scales_to_max_brightness() {
        let sysfs = tempfile::tempdir().unwrap();
        let led = fake_led(sysfs.path(), "rgb:l1", "red green blue", 1023);
        let mut backend = build(
            &BackendSpec::Multicolor {
                leds: vec!["rgb:l1".into()],
            },
            sysfs.path(),
        );
        backend.apply(&[Rgb(0, 0, 0)], 255).unwrap();
        assert_eq!(read(&led, "brightness"), "1023");
        backend.apply(&[Rgb(0, 0, 0)], 1).unwrap();
        assert_eq!(read(&led, "brightness"), "4");
        backend.apply(&[Rgb(0, 0, 0)], 0).unwrap();
        assert_eq!(read(&led, "brightness"), "0");
    }

    #[test]
    fn unchanged_files_are_not_rewritten() {
        let sysfs = tempfile::tempdir().unwrap();
        let led = fake_led(sysfs.path(), "rgb:l1", "red green blue", 255);
        let mut backend = build(
            &BackendSpec::Multicolor {
                leds: vec!["rgb:l1".into()],
            },
            sysfs.path(),
        );
        backend.apply(&[Rgb(1, 2, 3)], 100).unwrap();
        // Stand-ins for the hardware having moved on (or reset): only changed values are rewritten.
        fs::write(led.join("multi_intensity"), "9 9 9\n").unwrap();
        fs::write(led.join("brightness"), "9\n").unwrap();
        backend.apply(&[Rgb(1, 2, 3)], 50).unwrap();
        assert_eq!(
            read(&led, "multi_intensity"),
            "9 9 9",
            "same colour: untouched"
        );
        assert_eq!(read(&led, "brightness"), "50");
        backend.forget();
        backend.apply(&[Rgb(1, 2, 3)], 50).unwrap();
        assert_eq!(
            read(&led, "multi_intensity"),
            "1 2 3",
            "forget rewrites everything"
        );
    }

    #[test]
    fn missing_leds_are_skipped() {
        let sysfs = tempfile::tempdir().unwrap();
        let mut backend = build(
            &BackendSpec::Multicolor {
                leds: vec!["rgb:l1".into()],
            },
            sysfs.path(),
        );
        assert!(!backend.present());
        backend.apply(&[Rgb(1, 2, 3)], 10).unwrap();
        fake_led(sysfs.path(), "rgb:l1", "red green blue", 255);
        assert!(backend.present());
    }
}
