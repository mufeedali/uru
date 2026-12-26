//! What a zone shows: a colour, a pattern across its segments, or an animation.
//!
//! Every effect renders to one colour per segment (an LED of the zone, in profile order) at a
//! point in time. Static effects render the same at every time; animated ones are re-rendered by
//! the daemon's animation loop.

use serde::{Deserialize, Serialize};

use crate::settings::Rgb;

/// The shortest and longest cycle an animated effect may have.
pub const MIN_PERIOD_MS: u32 = 250;
pub const MAX_PERIOD_MS: u32 = 60_000;
/// Most colours a multi-colour effect or a custom frame may list.
pub const MAX_COLORS: usize = 32;
pub const MAX_FRAMES: usize = 32;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Effect {
    /// One colour on every segment.
    Solid { color: Rgb },
    /// A colour per segment; segments past the list repeat it from the start.
    Segments { colors: Vec<Rgb> },
    /// The colours spread evenly round the zone, blended in between.
    Gradient { colors: Vec<Rgb> },
    /// One colour fading in and out.
    Breathing { color: Rgb, period_ms: u32 },
    /// The whole zone blends through the colours and back to the first.
    Shift { colors: Vec<Rgb>, period_ms: u32 },
    /// A gradient of the colours travelling round the zone.
    Wave { colors: Vec<Rgb>, period_ms: u32 },
    /// Every hue travelling round the zone.
    Rainbow { period_ms: u32 },
    /// Frames of per-segment colours, each held and then faded into the next, looping.
    Custom { frames: Vec<Frame> },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Frame {
    pub colors: Vec<Rgb>,
    pub hold_ms: u32,
    pub fade_ms: u32,
}

impl Effect {
    pub fn solid(color: Rgb) -> Self {
        Effect::Solid { color }
    }

    /// Whether the effect changes over time (and so needs the animation loop).
    pub fn is_animated(&self) -> bool {
        match self {
            Effect::Solid { .. } | Effect::Segments { .. } | Effect::Gradient { .. } => false,
            Effect::Breathing { .. }
            | Effect::Shift { .. }
            | Effect::Wave { .. }
            | Effect::Rainbow { .. } => true,
            Effect::Custom { frames } => frames.len() > 1,
        }
    }

    /// The colour to show where only one fits (the solid-colour API, a menu swatch).
    pub fn primary(&self) -> Rgb {
        match self {
            Effect::Solid { color } | Effect::Breathing { color, .. } => *color,
            Effect::Segments { colors }
            | Effect::Gradient { colors }
            | Effect::Shift { colors, .. }
            | Effect::Wave { colors, .. } => colors.first().copied().unwrap_or(WHITE),
            Effect::Rainbow { .. } => Rgb(255, 0, 0),
            Effect::Custom { frames } => frames
                .first()
                .and_then(|f| f.colors.first())
                .copied()
                .unwrap_or(WHITE),
        }
    }

    /// Checks the effect is renderable: colours present, periods sane.
    pub fn validate(&self) -> Result<(), String> {
        let colors = |c: &Vec<Rgb>, min: usize| -> Result<(), String> {
            if c.len() < min {
                return Err(format!("needs at least {min} colour(s)"));
            }
            if c.len() > MAX_COLORS {
                return Err(format!("at most {MAX_COLORS} colours"));
            }
            Ok(())
        };
        let period = |p: u32| -> Result<(), String> {
            if (MIN_PERIOD_MS..=MAX_PERIOD_MS).contains(&p) {
                Ok(())
            } else {
                Err(format!(
                    "period_ms must be {MIN_PERIOD_MS}-{MAX_PERIOD_MS}, not {p}"
                ))
            }
        };
        match self {
            Effect::Solid { .. } => Ok(()),
            Effect::Segments { colors: c } => colors(c, 1),
            Effect::Gradient { colors: c } => colors(c, 2),
            Effect::Breathing { period_ms, .. } | Effect::Rainbow { period_ms } => {
                period(*period_ms)
            }
            Effect::Shift {
                colors: c,
                period_ms,
            }
            | Effect::Wave {
                colors: c,
                period_ms,
            } => {
                colors(c, 2)?;
                period(*period_ms)
            }
            Effect::Custom { frames } => {
                if frames.is_empty() || frames.len() > MAX_FRAMES {
                    return Err(format!("needs 1-{MAX_FRAMES} frames"));
                }
                for f in frames {
                    colors(&f.colors, 1)?;
                    if f.hold_ms > MAX_PERIOD_MS || f.fade_ms > MAX_PERIOD_MS {
                        return Err(format!("hold_ms and fade_ms are at most {MAX_PERIOD_MS}"));
                    }
                }
                if frames.len() > 1 && frames.iter().all(|f| f.hold_ms + f.fade_ms == 0) {
                    return Err("an animated custom effect needs some hold or fade time".into());
                }
                Ok(())
            }
        }
    }

    /// A colour per segment, in the layout's (hardware) order, at `t_ms` (milliseconds on any
    /// monotonic clock). Lists of colours go round the zone clockwise from the top.
    pub fn render(&self, layout: &Layout, t_ms: u64) -> Vec<Rgb> {
        let n = layout.len();
        match self {
            Effect::Solid { color } => vec![*color; n],
            Effect::Segments { colors } => (0..n)
                .map(|i| colors[layout.rank[i] % colors.len()])
                .collect(),
            Effect::Gradient { colors } => (0..n)
                .map(|i| along(colors, layout.strip(i), false))
                .collect(),
            Effect::Breathing { color, period_ms } => {
                // A smooth cosine swell, never quite dark so the ring stays visibly "on".
                let phase = phase(t_ms, *period_ms);
                let level = 0.1 + 0.9 * (0.5 - 0.5 * (phase * std::f64::consts::TAU).cos());
                vec![scale(*color, level); n]
            }
            Effect::Shift { colors, period_ms } => {
                vec![along(colors, phase(t_ms, *period_ms), true); n]
            }
            // Travelling effects turn clockwise: a spot shows what was just anticlockwise of it.
            Effect::Wave { colors, period_ms } => {
                let p = phase(t_ms, *period_ms);
                (0..n)
                    .map(|i| along(colors, (layout.positions[i] - p).rem_euclid(1.0), true))
                    .collect()
            }
            Effect::Rainbow { period_ms } => {
                let p = phase(t_ms, *period_ms);
                (0..n)
                    .map(|i| hue((layout.positions[i] - p).rem_euclid(1.0)))
                    .collect()
            }
            Effect::Custom { frames } => custom(frames, layout, t_ms),
        }
    }
}

const WHITE: Rgb = Rgb(255, 255, 255);

/// How far through a cycle of `period_ms` we are, 0.0-1.0.
fn phase(t_ms: u64, period_ms: u32) -> f64 {
    let period = u64::from(period_ms.max(1));
    (t_ms % period) as f64 / period as f64
}

/// Where a zone's segments sit: each one's place round the zone, 0.0-1.0 clockwise from the top,
/// in hardware order. Effects lay colours out by place, so zones wired in different orders (the
/// RP6's right ring is mounted half a turn from the left) look the same.
#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub positions: Vec<f64>,
    /// Each segment's index in clockwise order from the top.
    pub rank: Vec<usize>,
}

impl Layout {
    /// `n` segments evenly round the zone, in hardware order.
    pub fn even(n: usize) -> Self {
        Self::from_positions((0..n.max(1)).map(|i| i as f64 / n.max(1) as f64).collect())
    }

    /// From compass bearings in degrees (0 at the top, clockwise), in hardware order.
    pub fn from_bearings(bearings: &[f64]) -> Self {
        Self::from_positions(
            bearings
                .iter()
                .map(|b| (b / 360.0).rem_euclid(1.0))
                .collect(),
        )
    }

    fn from_positions(positions: Vec<f64>) -> Self {
        let mut order: Vec<usize> = (0..positions.len()).collect();
        order.sort_by(|&a, &b| positions[a].total_cmp(&positions[b]));
        let mut rank = vec![0; positions.len()];
        for (r, &i) in order.iter().enumerate() {
            rank[i] = r;
        }
        Layout { positions, rank }
    }

    pub fn len(&self) -> usize {
        self.positions.len()
    }

    pub fn is_empty(&self) -> bool {
        self.positions.is_empty()
    }

    /// The segments' positions in clockwise order from the top (the API's segment order).
    pub fn clockwise(&self) -> Vec<f64> {
        let mut p = self.positions.clone();
        p.sort_by(f64::total_cmp);
        p
    }

    /// A segment's place along the zone as an open strip, clockwise from the top: 0.0 at the
    /// first segment and 1.0 at the last.
    fn strip(&self, i: usize) -> f64 {
        let n = self.len();
        if n <= 1 {
            0.0
        } else {
            self.rank[i] as f64 / (n - 1) as f64
        }
    }
}

fn lerp(a: Rgb, b: Rgb, t: f64) -> Rgb {
    let mix = |x: u8, y: u8| {
        (f64::from(x) + (f64::from(y) - f64::from(x)) * t)
            .round()
            .clamp(0.0, 255.0) as u8
    };
    Rgb(mix(a.0, b.0), mix(a.1, b.1), mix(a.2, b.2))
}

fn scale(c: Rgb, level: f64) -> Rgb {
    lerp(Rgb(0, 0, 0), c, level)
}

/// The colour at `t` (0.0-1.0) along evenly spaced stops; `closed` wraps the last back to the first.
fn along(colors: &[Rgb], t: f64, closed: bool) -> Rgb {
    match colors.len() {
        0 => WHITE,
        1 => colors[0],
        len => {
            let spans = if closed { len } else { len - 1 };
            let x = t.clamp(0.0, 1.0) * spans as f64;
            let i = (x.floor() as usize).min(spans - 1);
            lerp(colors[i], colors[(i + 1) % len], x - i as f64)
        }
    }
}

/// A fully saturated colour at hue `h` (0.0-1.0).
fn hue(h: f64) -> Rgb {
    let h6 = h.fract() * 6.0;
    let x = 1.0 - (h6 % 2.0 - 1.0).abs();
    let (r, g, b) = match h6 as u8 {
        0 => (1.0, x, 0.0),
        1 => (x, 1.0, 0.0),
        2 => (0.0, 1.0, x),
        3 => (0.0, x, 1.0),
        4 => (x, 0.0, 1.0),
        _ => (1.0, 0.0, x),
    };
    let byte = |v: f64| (v * 255.0).round() as u8;
    Rgb(byte(r), byte(g), byte(b))
}

fn frame_colors(f: &Frame, layout: &Layout) -> Vec<Rgb> {
    (0..layout.len())
        .map(|i| f.colors[layout.rank[i] % f.colors.len()])
        .collect()
}

fn custom(frames: &[Frame], layout: &Layout, t_ms: u64) -> Vec<Rgb> {
    let total: u64 = frames
        .iter()
        .map(|f| u64::from(f.hold_ms) + u64::from(f.fade_ms))
        .sum();
    if frames.len() == 1 || total == 0 {
        return frame_colors(&frames[0], layout);
    }
    let mut t = t_ms % total;
    for (i, f) in frames.iter().enumerate() {
        let (hold, fade) = (u64::from(f.hold_ms), u64::from(f.fade_ms));
        if t < hold {
            return frame_colors(f, layout);
        }
        t -= hold;
        if t < fade {
            let next = &frames[(i + 1) % frames.len()];
            let k = t as f64 / fade as f64;
            return frame_colors(f, layout)
                .into_iter()
                .zip(frame_colors(next, layout))
                .map(|(a, b)| lerp(a, b, k))
                .collect();
        }
        t -= fade;
    }
    frame_colors(&frames[0], layout)
}

#[cfg(test)]
mod tests {
    use super::*;

    const R: Rgb = Rgb(255, 0, 0);
    const B: Rgb = Rgb(0, 0, 255);

    #[test]
    fn static_effects() {
        assert_eq!(Effect::solid(R).render(&Layout::even(4), 123), vec![R; 4]);
        assert_eq!(
            Effect::Segments { colors: vec![R, B] }.render(&Layout::even(4), 0),
            vec![R, B, R, B]
        );
        let g = Effect::Gradient { colors: vec![R, B] }.render(&Layout::even(3), 999);
        assert_eq!(g, vec![R, Rgb(128, 0, 128), B]);
        assert!(!Effect::Gradient { colors: vec![R, B] }.is_animated());
    }

    #[test]
    fn breathing_swells_and_never_goes_dark() {
        let e = Effect::Breathing {
            color: R,
            period_ms: 1000,
        };
        assert_eq!(
            e.render(&Layout::even(1), 0)[0],
            Rgb(26, 0, 0),
            "trough at 10%"
        );
        assert_eq!(e.render(&Layout::even(1), 500)[0], R, "peak half way");
        assert_eq!(
            e.render(&Layout::even(1), 1000),
            e.render(&Layout::even(1), 0),
            "loops"
        );
        assert!(e.is_animated());
    }

    #[test]
    fn shift_blends_both_ways() {
        let e = Effect::Shift {
            colors: vec![R, B],
            period_ms: 1000,
        };
        assert_eq!(e.render(&Layout::even(2), 0), vec![R, R]);
        assert_eq!(e.render(&Layout::even(2), 250)[0], Rgb(128, 0, 128));
        assert_eq!(e.render(&Layout::even(2), 500)[0], B);
        assert_eq!(
            e.render(&Layout::even(2), 750)[0],
            Rgb(128, 0, 128),
            "and back"
        );
    }

    #[test]
    fn wave_and_rainbow_travel_round_the_ring() {
        let w = Effect::Wave {
            colors: vec![R, B],
            period_ms: 1000,
        };
        let a = w.render(&Layout::even(4), 0);
        let b = w.render(&Layout::even(4), 250);
        assert_eq!(
            b[1], a[0],
            "a quarter period moves the pattern one segment clockwise"
        );
        let r = Effect::Rainbow { period_ms: 3000 }.render(&Layout::even(3), 0);
        assert_eq!(r, vec![Rgb(255, 0, 0), Rgb(0, 255, 0), Rgb(0, 0, 255)]);
    }

    #[test]
    fn custom_holds_then_fades() {
        let e = Effect::Custom {
            frames: vec![
                Frame {
                    colors: vec![R],
                    hold_ms: 100,
                    fade_ms: 100,
                },
                Frame {
                    colors: vec![B, R],
                    hold_ms: 100,
                    fade_ms: 0,
                },
            ],
        };
        assert_eq!(e.render(&Layout::even(2), 50), vec![R, R]);
        assert_eq!(
            e.render(&Layout::even(2), 150),
            vec![Rgb(128, 0, 128), R],
            "half way into the next frame"
        );
        assert_eq!(e.render(&Layout::even(2), 250), vec![B, R]);
        assert_eq!(e.render(&Layout::even(2), 300), vec![R, R], "loops");
        let one = Effect::Custom {
            frames: vec![Frame {
                colors: vec![B],
                hold_ms: 0,
                fade_ms: 0,
            }],
        };
        assert!(!one.is_animated());
    }

    #[test]
    fn layout_follows_position_not_wiring() {
        // The RP6: segment 1 top-right on the left ring, bottom-left on the right one.
        let left = Layout::from_bearings(&[45.0, 315.0, 225.0, 135.0]);
        let right = Layout::from_bearings(&[225.0, 135.0, 45.0, 315.0]);
        let colors = vec![R, B, Rgb(0, 255, 0), Rgb(255, 255, 255)];
        let seg = Effect::Segments {
            colors: colors.clone(),
        };
        let at = |layout: &Layout, out: Vec<Rgb>, bearing: f64| {
            out[layout
                .positions
                .iter()
                .position(|p| (p * 360.0 - bearing).abs() < 1.0)
                .unwrap()]
        };
        for bearing in [45.0, 135.0, 225.0, 315.0] {
            assert_eq!(
                at(&left, seg.render(&left, 0), bearing),
                at(&right, seg.render(&right, 0), bearing)
            );
        }
        assert_eq!(
            at(&left, seg.render(&left, 0), 45.0),
            R,
            "the first colour is the first segment clockwise from the top"
        );
        let rb = Effect::Rainbow { period_ms: 1000 };
        for t in [0, 130, 700] {
            for bearing in [45.0, 135.0, 225.0, 315.0] {
                assert_eq!(
                    at(&left, rb.render(&left, t), bearing),
                    at(&right, rb.render(&right, t), bearing)
                );
            }
        }
        assert_eq!(left.clockwise(), vec![0.125, 0.375, 0.625, 0.875]);
    }

    #[test]
    fn validation() {
        assert!(Effect::Gradient { colors: vec![R] }.validate().is_err());
        assert!(
            Effect::Wave {
                colors: vec![R, B],
                period_ms: 10
            }
            .validate()
            .is_err()
        );
        assert!(Effect::Rainbow { period_ms: 2000 }.validate().is_ok());
        assert!(Effect::Custom { frames: vec![] }.validate().is_err());
        let frozen = Frame {
            colors: vec![R],
            hold_ms: 0,
            fade_ms: 0,
        };
        assert!(
            Effect::Custom {
                frames: vec![frozen.clone(), frozen]
            }
            .validate()
            .is_err()
        );
    }

    #[test]
    fn json_shape() {
        let e: Effect = serde_json::from_str(
            r#"{"kind":"wave","colors":["FF0000","0000FF"],"period_ms":2000}"#,
        )
        .unwrap();
        assert_eq!(
            e,
            Effect::Wave {
                colors: vec![R, B],
                period_ms: 2000
            }
        );
        assert!(serde_json::from_str::<Effect>(r#"{"kind":"disco"}"#).is_err());
        assert_eq!(
            serde_json::to_string(&Effect::solid(R)).unwrap(),
            r#"{"kind":"solid","color":"FF0000"}"#
        );
    }
}
