use rand::Rng;

use crate::config::{MouseMoveProfile, PlaybackOptions};
use crate::macro_model::{ClickJitterConfig, ScreenRect};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ClickZone {
    pub cx: i32,
    pub cy: i32,
    pub rx: f64,
    pub ry: f64,
}

/// Computes the exact elliptical jitter zone for a fixed-coordinate mouse step.
/// Both the screen marker overlay and `Humanizer::sample_in_zone` share this result.
pub fn compute_point_click_zone(
    x: i32,
    y: i32,
    step_jitter: Option<ClickJitterConfig>,
    playback: &PlaybackOptions,
) -> ClickZone {
    if !playback.humanize {
        return ClickZone {
            cx: x,
            cy: y,
            rx: 0.0,
            ry: 0.0,
        };
    }
    match step_jitter.unwrap_or(ClickJitterConfig::Inherit) {
        ClickJitterConfig::Exact => ClickZone {
            cx: x,
            cy: y,
            rx: 0.0,
            ry: 0.0,
        },
        ClickJitterConfig::Radius { radius_x, radius_y } => ClickZone {
            cx: x,
            cy: y,
            rx: radius_x as f64,
            ry: radius_y as f64,
        },
        ClickJitterConfig::Inherit | ClickJitterConfig::RectRatio { .. } => {
            let r = playback.coord_jitter_px as f64;
            ClickZone {
                cx: x,
                cy: y,
                rx: r,
                ry: r,
            }
        }
    }
}

/// Computes the exact elliptical jitter zone for a vision (OCR / template match) click step.
/// Both the screen marker overlay and `Humanizer::sample_in_zone` share this result.
pub fn compute_vision_click_zone(
    center_x: i32,
    center_y: i32,
    rect: Option<ScreenRect>,
    offset_x: i32,
    offset_y: i32,
    step_jitter: Option<ClickJitterConfig>,
    playback: &PlaybackOptions,
) -> ClickZone {
    let cx = center_x.saturating_add(offset_x);
    let cy = center_y.saturating_add(offset_y);
    if !playback.humanize {
        return ClickZone {
            cx,
            cy,
            rx: 0.0,
            ry: 0.0,
        };
    }
    let ratio_zone = |ratio_x: u32, ratio_y: u32, max_px: u32| -> ClickZone {
        let (mut rx, mut ry) = if let Some(r) = rect {
            if r.width > 2 && r.height > 2 {
                (
                    (r.width as f64) * (ratio_x.min(100) as f64) / 200.0,
                    (r.height as f64) * (ratio_y.min(100) as f64) / 200.0,
                )
            } else {
                let d = playback.coord_jitter_px as f64;
                (d, d)
            }
        } else {
            let d = playback.coord_jitter_px as f64;
            (d, d)
        };
        if max_px > 0 {
            let cap = max_px as f64;
            rx = rx.min(cap);
            ry = ry.min(cap);
        }
        ClickZone { cx, cy, rx, ry }
    };
    match step_jitter.unwrap_or(ClickJitterConfig::Inherit) {
        ClickJitterConfig::Exact => ClickZone {
            cx,
            cy,
            rx: 0.0,
            ry: 0.0,
        },
        ClickJitterConfig::Radius { radius_x, radius_y } => ClickZone {
            cx,
            cy,
            rx: radius_x as f64,
            ry: radius_y as f64,
        },
        ClickJitterConfig::RectRatio {
            ratio_x,
            ratio_y,
            max_px,
        } => ratio_zone(ratio_x, ratio_y, max_px),
        ClickJitterConfig::Inherit => ratio_zone(
            playback.vision_click_ratio,
            playback.vision_click_ratio,
            playback.vision_max_jitter_px,
        ),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MouseMoveStep {
    pub x: i32,
    pub y: i32,
    pub delay_ms: u64,
}

/// Generates bounded Gaussian timing and spatial jitter so repeated inputs
/// resemble natural human variance instead of rigid constant intervals.
pub struct Humanizer<R: Rng = rand::rngs::ThreadRng> {
    rng: R,
}

impl Default for Humanizer<rand::rngs::ThreadRng> {
    fn default() -> Self {
        Self::new()
    }
}

impl Humanizer<rand::rngs::ThreadRng> {
    pub fn new() -> Self {
        Self {
            rng: rand::thread_rng(),
        }
    }
}

impl<R: Rng> Humanizer<R> {
    pub fn with_rng(rng: R) -> Self {
        Self { rng }
    }

    /// Returns a standard normal sample clamped to `[-2.5, +2.5]`.
    fn clamped_normal(&mut self) -> f64 {
        let u1: f64 = self.rng.gen_range(1e-9_f64..1.0);
        let u2: f64 = self.rng.gen_range(0.0_f64..1.0);
        let z = (-2.0 * u1.ln()).sqrt() * (std::f64::consts::TAU * u2).cos();
        z.clamp(-2.5, 2.5)
    }

    /// Jitters `base` within `[max(min_val, base - max_jitter), base + max_jitter]`
    /// following a truncated normal distribution centered at `base`.
    pub fn jitter_u64(&mut self, base: u64, max_jitter: u64, min_val: u64) -> u64 {
        if max_jitter == 0 {
            return base.max(min_val);
        }
        let sigma = max_jitter as f64 / 2.5;
        let offset = (self.clamped_normal() * sigma).round() as i64;
        let raw = (base as i64 + offset).max(min_val as i64);
        let lo = (base as i64 - max_jitter as i64).max(min_val as i64);
        let hi = base as i64 + max_jitter as i64;
        raw.clamp(lo, hi) as u64
    }

    /// Jitters `base` by a percentage `percent` (e.g. `10` for `±10%`).
    pub fn jitter_percent(&mut self, base: u64, percent: u32, min_val: u64) -> u64 {
        if percent == 0 || base == 0 {
            return base.max(min_val);
        }
        let max_jitter = ((base as f64) * (percent.min(100) as f64) / 100.0).round() as u64;
        self.jitter_u64(base, max_jitter, min_val)
    }

    /// Offsets a 2D coordinate inside a center-weighted circle of `radius_px`.
    pub fn jitter_point(&mut self, x: i32, y: i32, radius_px: u32) -> (i32, i32) {
        if radius_px == 0 {
            return (x, y);
        }
        let r = radius_px as f64;
        let sigma = r / 2.5;
        let mut dx = self.clamped_normal() * sigma;
        let mut dy = self.clamped_normal() * sigma;
        let dist = (dx * dx + dy * dy).sqrt();
        if dist > r && dist > 0.0 {
            let scale = r / dist;
            dx *= scale;
            dy *= scale;
        }
        (x.saturating_add(dx.trunc() as i32), y.saturating_add(dy.trunc() as i32))
    }

    /// Samples a natural click point inside the safe inner 65% ellipse of `rect`
    /// using truncated Gaussian variance so clicks never cluster on one pixel or
    /// slip off rounded button edges.
    pub fn jitter_point_in_rect(&mut self, rect: ScreenRect, fallback_radius_px: u32) -> (i32, i32) {
        if rect.width <= 2 || rect.height <= 2 {
            return self.jitter_point(rect.x, rect.y, fallback_radius_px);
        }
        let cx = rect.x as f64 + rect.width as f64 * 0.5;
        let cy = rect.y as f64 + rect.height as f64 * 0.5;
        let rx = (rect.width as f64 * 0.325).max(0.5);
        let ry = (rect.height as f64 * 0.325).max(0.5);
        let mut dx = self.clamped_normal() * (rx / 2.5);
        let mut dy = self.clamped_normal() * (ry / 2.5);
        let norm = (dx / rx).hypot(dy / ry);
        if norm > 1.0 && norm > 0.0 {
            dx /= norm;
            dy /= norm;
        }
        let min_x = rect.x;
        let max_x = rect.x.saturating_add(rect.width.saturating_sub(1) as i32);
        let min_y = rect.y;
        let max_y = rect.y.saturating_add(rect.height.saturating_sub(1) as i32);
        let px = (cx + dx).round().clamp(min_x as f64, max_x as f64) as i32;
        let py = (cy + dy).round().clamp(min_y as f64, max_y as f64) as i32;
        (px, py)
    }

    /// Samples a truncated Gaussian point guaranteed to lie strictly inside the
    /// ellipse defined by `zone` (`(dx/rx)^2 + (dy/ry)^2 <= 1.0`).
    pub fn sample_in_zone(&mut self, zone: ClickZone) -> (i32, i32) {
        if zone.rx < 0.5 && zone.ry < 0.5 {
            return (zone.cx, zone.cy);
        }
        let mut dx = if zone.rx >= 0.5 {
            self.clamped_normal() * (zone.rx / 2.5)
        } else {
            0.0
        };
        let mut dy = if zone.ry >= 0.5 {
            self.clamped_normal() * (zone.ry / 2.5)
        } else {
            0.0
        };
        if zone.rx >= 0.5 && zone.ry >= 0.5 {
            let norm = (dx / zone.rx).hypot(dy / zone.ry);
            if norm > 1.0 && norm > 0.0 {
                dx /= norm;
                dy /= norm;
            }
        } else {
            dx = dx.clamp(-zone.rx, zone.rx);
            dy = dy.clamp(-zone.ry, zone.ry);
        }
        // Round toward zero on edge boundary so integer point stays inside the ellipse.
        let ix = dx.trunc() as i32;
        let iy = dy.trunc() as i32;
        (zone.cx.saturating_add(ix), zone.cy.saturating_add(iy))
    }

    /// Natural stagger delay between pressing/releasing modifier keys and the main key.
    pub fn modifier_stagger_ms(&mut self) -> u64 {
        self.rng.gen_range(15..=40)
    }

    /// Generates a human-like mouse trajectory from `from` to `to` using:
    /// - Fitts's Law dynamic duration (with Gaussian variance)
    /// - Randomized cubic Bézier curvature (no rigid straight lines)
    /// - Asymmetric velocity easing (fast launch, smooth deceleration)
    /// - Occasional subtle overshoot and pullback for medium/long movements
    /// - Endpoint-fading micro-tremor and slight frame timing jitter
    pub fn generate_mouse_path(
        &mut self,
        from: (i32, i32),
        to: (i32, i32),
        profile: MouseMoveProfile,
        speed: f64,
    ) -> Vec<MouseMoveStep> {
        if profile == MouseMoveProfile::Off {
            return vec![MouseMoveStep {
                x: to.0,
                y: to.1,
                delay_ms: 0,
            }];
        }

        let dx = (to.0 - from.0) as f64;
        let dy = (to.1 - from.1) as f64;
        let dist = (dx * dx + dy * dy).sqrt();
        if dist < 3.0 {
            return vec![MouseMoveStep {
                x: to.0,
                y: to.1,
                delay_ms: 0,
            }];
        }

        let profile_factor = match profile {
            MouseMoveProfile::Off => 0.0,
            MouseMoveProfile::Fast => 0.55,
            MouseMoveProfile::Natural => 1.0,
            MouseMoveProfile::Gentle => 1.65,
        };
        let eff_speed = if speed.is_finite() {
            speed.clamp(0.25, 5.0)
        } else {
            1.0
        };
        let base_ms = (35.0 + 55.0 * (dist / 16.0 + 1.0).ln()) * profile_factor / eff_speed;
        let jitter_scale = 1.0 + self.clamped_normal() * 0.06; // approx ±15%
        let total_ms = (base_ms * jitter_scale).clamp(18.0, 1200.0);

        let ux = dx / dist;
        let uy = dy / dist;
        let nx = -uy;
        let ny = ux;

        let do_overshoot = dist > 150.0 && self.rng.gen_bool(0.32);
        let (main_end, main_ms, pullback_ms) = if do_overshoot {
            let over = self.rng.gen_range(4.0_f64..=12.0_f64);
            let side = self.rng.gen_range(-2.5_f64..=2.5_f64);
            (
                (
                    to.0 as f64 + ux * over + nx * side,
                    to.1 as f64 + uy * over + ny * side,
                ),
                total_ms * 0.82,
                total_ms * 0.18,
            )
        } else {
            ((to.0 as f64, to.1 as f64), total_ms, 0.0)
        };

        // Randomized cubic Bézier control points
        let curve_mag1 = (dist * self.rng.gen_range(0.06_f64..=0.18_f64)).min(140.0);
        let curve_mag2 = (dist * self.rng.gen_range(0.06_f64..=0.18_f64)).min(140.0);
        let sign1 = if self.rng.gen_bool(0.5) { 1.0 } else { -1.0 };
        let sign2 = if self.rng.gen_bool(0.20) {
            -sign1 // subtle S-curve asymmetry
        } else {
            sign1
        };

        let t1 = self.rng.gen_range(0.22_f64..=0.38_f64);
        let t2 = self.rng.gen_range(0.62_f64..=0.78_f64);
        let fx = from.0 as f64;
        let fy = from.1 as f64;
        let p1 = (
            fx + (main_end.0 - fx) * t1 + nx * curve_mag1 * sign1,
            fy + (main_end.1 - fy) * t1 + ny * curve_mag1 * sign1,
        );
        let p2 = (
            fx + (main_end.0 - fx) * t2 + nx * curve_mag2 * sign2,
            fy + (main_end.1 - fy) * t2 + ny * curve_mag2 * sign2,
        );

        let main_steps = ((main_ms / 8.0).round() as usize).clamp(4, 120);
        let avg_delay = (main_ms / main_steps as f64).clamp(4.0, 14.0);
        let mut path = Vec::with_capacity(main_steps + 8);

        let tremor_amp = match profile {
            MouseMoveProfile::Off => 0.0,
            MouseMoveProfile::Fast => 0.6,
            MouseMoveProfile::Natural => 1.1,
            MouseMoveProfile::Gentle => 1.4,
        };

        for i in 1..=main_steps {
            let u = i as f64 / main_steps as f64;
            // Asymmetric human easing: quicker acceleration, slower target settling
            let w = u.powf(0.78);
            let s = w * w * w * (10.0 - 15.0 * w + 6.0 * w * w);
            let inv = 1.0 - s;

            let mut bx = inv * inv * inv * fx
                + 3.0 * inv * inv * s * p1.0
                + 3.0 * inv * s * s * p2.0
                + s * s * s * main_end.0;
            let mut by = inv * inv * inv * fy
                + 3.0 * inv * inv * s * p1.1
                + 3.0 * inv * s * s * p2.1
                + s * s * s * main_end.1;

            if i < main_steps {
                let envelope = (std::f64::consts::PI * u).sin();
                bx += self.rng.gen_range(-tremor_amp..=tremor_amp) * envelope;
                by += self.rng.gen_range(-tremor_amp..=tremor_amp) * envelope;
            }

            let delay_ms = if i == main_steps && !do_overshoot {
                0
            } else {
                let d = avg_delay * self.rng.gen_range(0.75_f64..=1.25_f64);
                d.round().clamp(4.0, 14.0) as u64
            };

            path.push(MouseMoveStep {
                x: bx.round() as i32,
                y: by.round() as i32,
                delay_ms,
            });
        }

        if do_overshoot {
            let pb_steps = ((pullback_ms / 10.0).round() as usize).clamp(3, 6);
            let pb_delay = (pullback_ms / pb_steps as f64).round().clamp(5.0, 16.0) as u64;
            for i in 1..=pb_steps {
                let u = i as f64 / pb_steps as f64;
                // Smooth ease-out pullback
                let s = 1.0 - (1.0 - u) * (1.0 - u);
                let px = main_end.0 + (to.0 as f64 - main_end.0) * s;
                let py = main_end.1 + (to.1 as f64 - main_end.1) * s;
                path.push(MouseMoveStep {
                    x: px.round() as i32,
                    y: py.round() as i32,
                    delay_ms: if i == pb_steps { 0 } else { pb_delay },
                });
            }
        }

        if let Some(last) = path.last_mut() {
            last.x = to.0;
            last.y = to.1;
            last.delay_ms = 0;
        }
        path
    }
}
