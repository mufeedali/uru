//! The display backlight the LEDs follow.

use std::fs;
use std::path::{Path, PathBuf};

pub struct Backlight {
    name: String,
    dir: PathBuf,
}

impl Backlight {
    pub fn new(sysfs: &Path, name: &str) -> Self {
        Backlight {
            name: name.to_string(),
            dir: sysfs.join("class/backlight").join(name),
        }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    /// How bright the display is, 0.0-1.0; `None` if it can't be read.
    pub fn fraction(&self) -> Option<f64> {
        let read = |file: &str| -> Option<f64> {
            fs::read_to_string(self.dir.join(file))
                .ok()?
                .trim()
                .parse()
                .ok()
        };
        // bl_power is FB_BLANK_*: anything but 0 means the backlight is off.
        if read("bl_power").is_some_and(|power| power != 0.0) {
            return Some(0.0);
        }
        let max = read("max_brightness")?;
        if max <= 0.0 {
            return None;
        }
        Some((read("brightness")? / max).clamp(0.0, 1.0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_fraction() {
        let sysfs = tempfile::tempdir().unwrap();
        let dir = sysfs.path().join("class/backlight/panel");
        let bl = Backlight::new(sysfs.path(), "panel");
        assert_eq!(bl.fraction(), None);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("max_brightness"), "4095\n").unwrap();
        fs::write(dir.join("brightness"), "2048\n").unwrap();
        assert!((bl.fraction().unwrap() - 0.5).abs() < 0.001);
        fs::write(dir.join("bl_power"), "4\n").unwrap();
        assert_eq!(bl.fraction(), Some(0.0));
    }
}
