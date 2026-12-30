//! `bootc --progress-fd` JSON lines (`progress-v0`) as one forward-only
//! fraction: downloading to 0.6, importing to 0.8, staging to 1.0.

use serde::Deserialize;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Event {
    #[serde(rename = "type")]
    kind: String,
    #[serde(default)]
    task: String,
    #[serde(default)]
    bytes: u64,
    #[serde(default)]
    bytes_total: u64,
    #[serde(default)]
    steps: u64,
    #[serde(default)]
    steps_total: u64,
}

/// The phase a fraction is in, for a label.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Downloading,
    Importing,
    Staging,
}

impl Phase {
    pub fn as_str(self) -> &'static str {
        match self {
            Phase::Downloading => "downloading",
            Phase::Importing => "importing",
            Phase::Staging => "staging",
        }
    }
}

#[derive(Debug, Default)]
pub struct Progress {
    fraction: f64,
}

impl Progress {
    /// Feed one line; the new fraction and phase if it moved forward.
    pub fn feed(&mut self, line: &str) -> Option<(f64, Phase)> {
        let e: Event = serde_json::from_str(line.trim()).ok()?;
        let ratio = |done: u64, total: u64| (done as f64 / total as f64).min(1.0);
        let (fraction, phase) = match (e.kind.as_str(), e.task.as_str()) {
            ("ProgressBytes", _) if e.bytes_total > 0 => {
                (0.6 * ratio(e.bytes, e.bytes_total), Phase::Downloading)
            }
            // Fully cached: nothing to download.
            ("ProgressBytes", "pulling") => (0.6, Phase::Downloading),
            ("ProgressSteps", "importing") if e.steps_total > 0 => {
                (0.6 + 0.2 * ratio(e.steps, e.steps_total), Phase::Importing)
            }
            ("ProgressSteps", "staging") if e.steps_total > 0 => {
                (0.8 + 0.2 * ratio(e.steps, e.steps_total), Phase::Staging)
            }
            _ => return None,
        };
        if fraction <= self.fraction {
            return None;
        }
        self.fraction = fraction;
        Some((fraction, phase))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_the_phases_forward_only() {
        let mut p = Progress::default();
        let bytes = |b, t| {
            format!(r#"{{"type":"ProgressBytes","task":"pulling","bytes":{b},"bytesTotal":{t}}}"#)
        };
        assert_eq!(p.feed(&bytes(50, 100)), Some((0.3, Phase::Downloading)));
        assert_eq!(p.feed(&bytes(40, 100)), None);
        assert_eq!(
            p.feed(r#"{"type":"ProgressSteps","task":"importing","steps":1,"stepsTotal":1}"#),
            Some((0.8, Phase::Importing))
        );
        let staged = p
            .feed(r#"{"type":"ProgressSteps","task":"staging","steps":3,"stepsTotal":3}"#)
            .unwrap();
        assert!((staged.0 - 1.0).abs() < 1e-9 && staged.1 == Phase::Staging);
        assert_eq!(p.feed("not json"), None);
    }

    #[test]
    fn a_cached_image_skips_the_download() {
        let mut p = Progress::default();
        assert_eq!(
            p.feed(r#"{"type":"ProgressBytes","task":"pulling","bytes":0,"bytesTotal":0}"#),
            Some((0.6, Phase::Downloading))
        );
    }
}
