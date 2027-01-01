use serde::{Deserialize, Serialize};

use crate::action::TriggerAction;

pub const MIN_INTERVAL_MS: u64 = 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TimingConfig {
    pub interval_ms: u64,
    #[serde(default)]
    pub jitter_ms: u64,
    #[serde(default = "default_hold_duration")]
    pub hold_duration_ms: u64,
    #[serde(default = "default_hold_jitter")]
    pub hold_jitter_ms: u64,
    #[serde(default = "default_double_click_gap")]
    pub double_click_gap_ms: u64,
}

fn default_hold_duration() -> u64 {
    35
}
fn default_hold_jitter() -> u64 {
    10
}
fn default_double_click_gap() -> u64 {
    60
}

impl Default for TimingConfig {
    fn default() -> Self {
        Self {
            interval_ms: 150,
            jitter_ms: 20,
            hold_duration_ms: default_hold_duration(),
            hold_jitter_ms: default_hold_jitter(),
            double_click_gap_ms: default_double_click_gap(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum StopCondition {
    Infinite,
    Count { max_count: u64 },
    Duration { max_seconds: u64 },
}

impl Default for StopCondition {
    fn default() -> Self {
        Self::Infinite
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuickClickConfig {
    pub name: String,
    pub action: TriggerAction,
    pub timing: TimingConfig,
    pub stop_condition: StopCondition,
}

impl Default for QuickClickConfig {
    fn default() -> Self {
        Self {
            name: "默认左键连点".to_string(),
            action: TriggerAction::default(),
            timing: TimingConfig::default(),
            stop_condition: StopCondition::Infinite,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct HotkeyBinding {
    pub vk_code: u32,
    #[serde(default)]
    pub modifiers: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlobalHotkeys {
    pub toggle_play: HotkeyBinding,
    pub toggle_record: HotkeyBinding,
    pub emergency_stop: HotkeyBinding,
}

impl Default for GlobalHotkeys {
    fn default() -> Self {
        Self {
            toggle_play: HotkeyBinding {
                vk_code: 0x75, // F6
                modifiers: 0,
            },
            toggle_record: HotkeyBinding {
                vk_code: 0x78, // F9
                modifiers: 0,
            },
            emergency_stop: HotkeyBinding {
                vk_code: 0x79, // F10
                modifiers: 0,
            },
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ActiveMode {
    QuickClicker,
    MacroPlayer,
}

impl Default for ActiveMode {
    fn default() -> Self {
        Self::QuickClicker
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct RecordOptions {
    #[serde(default)]
    pub record_mouse_move: bool,
    #[serde(default = "default_move_throttle")]
    pub move_throttle_ms: u64,
    #[serde(default = "default_move_min_dist")]
    pub move_min_distance_px: i32,
    #[serde(default = "default_true")]
    pub record_mouse_wheel: bool,
    #[serde(default = "default_true")]
    pub record_keyboard: bool,
    #[serde(default = "default_true")]
    pub record_mouse_clicks: bool,
}

fn default_move_throttle() -> u64 {
    25
}
fn default_move_min_dist() -> i32 {
    8
}
fn default_true() -> bool {
    true
}

impl Default for RecordOptions {
    fn default() -> Self {
        Self {
            record_mouse_move: false,
            move_throttle_ms: default_move_throttle(),
            move_min_distance_px: default_move_min_dist(),
            record_mouse_wheel: true,
            record_keyboard: true,
            record_mouse_clicks: true,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MouseMoveProfile {
    Off,
    Fast,
    Natural,
    Gentle,
}

impl Default for MouseMoveProfile {
    fn default() -> Self {
        Self::Natural
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct PlaybackOptions {
    #[serde(default = "default_speed")]
    pub speed: f64,
    #[serde(default = "default_loop_once")]
    pub loop_mode: StopCondition,
    #[serde(default = "default_true")]
    pub humanize: bool,
    #[serde(default = "default_delay_jitter_pct")]
    pub delay_jitter_percent: u32,
    #[serde(default = "default_coord_jitter")]
    pub coord_jitter_px: u32,
    #[serde(default = "default_vision_click_ratio")]
    pub vision_click_ratio: u32,
    #[serde(default)]
    pub vision_max_jitter_px: u32,
    #[serde(default)]
    pub show_visual_overlay: bool,
    #[serde(default)]
    pub mouse_move_profile: MouseMoveProfile,
}

fn default_speed() -> f64 {
    1.0
}
fn default_loop_once() -> StopCondition {
    StopCondition::Count { max_count: 1 }
}
fn default_delay_jitter_pct() -> u32 {
    10
}
fn default_coord_jitter() -> u32 {
    2
}
fn default_vision_click_ratio() -> u32 {
    60
}

impl Default for PlaybackOptions {
    fn default() -> Self {
        Self {
            speed: default_speed(),
            loop_mode: default_loop_once(),
            humanize: true,
            delay_jitter_percent: default_delay_jitter_pct(),
            coord_jitter_px: default_coord_jitter(),
            vision_click_ratio: default_vision_click_ratio(),
            vision_max_jitter_px: 0,
            show_visual_overlay: false,
            mouse_move_profile: MouseMoveProfile::default(),
        }
    }
}

impl PlaybackOptions {
    pub fn clamped_speed(&self) -> f64 {
        if !self.speed.is_finite() {
            return 1.0;
        }
        self.speed.clamp(0.25, 5.0)
    }
}
