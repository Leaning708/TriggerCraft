use std::collections::HashSet;

use serde::{Deserialize, Serialize};

use crate::action::{KeyCode, MouseButton};
use crate::config::{PlaybackOptions, RecordOptions};

fn default_press_ms() -> u64 {
    35
}

fn default_gap_ms() -> u64 {
    70
}

fn default_wait_timeout_ms() -> u64 {
    10_000
}

fn default_wait_poll_ms() -> u64 {
    250
}

fn default_match_threshold() -> f32 {
    0.85
}

fn default_mouse_left() -> MouseButton {
    MouseButton::Left
}

fn default_swipe_ms() -> u64 {
    300
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AndroidKey {
    Back,
    Home,
    AppSwitch,
    Power,
    VolumeUp,
    VolumeDown,
    ScreenOff,
    ScreenOn,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScreenRect {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BranchFlowAction {
    Continue,
    RestartLoop,
    StopMacro,
}

impl Default for BranchFlowAction {
    fn default() -> Self {
        Self::Continue
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum BranchMatchMode {
    #[default]
    Any,
    All,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum BranchCondition {
    Text {
        text: String,
        #[serde(default)]
        region: Option<ScreenRect>,
    },
    Image {
        template_path: String,
        #[serde(default)]
        region: Option<ScreenRect>,
        #[serde(default = "default_match_threshold")]
        threshold: f32,
    },
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ConditionBranch {
    pub conditions: Vec<BranchCondition>,
    #[serde(default)]
    pub match_mode: BranchMatchMode,
    #[serde(default)]
    pub steps: Vec<MacroStep>,
    #[serde(default)]
    pub flow: BranchFlowAction,
}

impl<'de> Deserialize<'de> for ConditionBranch {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct RawBranch {
            #[serde(default)]
            conditions: Vec<BranchCondition>,
            #[serde(default)]
            condition: Option<BranchCondition>,
            #[serde(default)]
            match_mode: BranchMatchMode,
            #[serde(default)]
            steps: Vec<MacroStep>,
            #[serde(default)]
            flow: BranchFlowAction,
        }

        let raw = RawBranch::deserialize(deserializer)?;
        let conditions = if !raw.conditions.is_empty() {
            raw.conditions
        } else if let Some(single) = raw.condition {
            vec![single]
        } else {
            Vec::new()
        };

        Ok(ConditionBranch {
            conditions,
            match_mode: raw.match_mode,
            steps: raw.steps,
            flow: raw.flow,
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SystemPowerAction {
    Shutdown,
    Hibernate,
    Sleep,
    Lock,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "mode", rename_all = "snake_case")]
pub enum ClickJitterConfig {
    Inherit,
    Exact,
    Radius {
        radius_x: u32,
        radius_y: u32,
    },
    RectRatio {
        ratio_x: u32,
        ratio_y: u32,
        #[serde(default)]
        max_px: u32,
    },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum MacroStep {
    Delay {
        ms: u64,
    },
    MouseMove {
        x: i32,
        y: i32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    MouseClick {
        button: MouseButton,
        #[serde(default)]
        x: Option<i32>,
        #[serde(default)]
        y: Option<i32>,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    MouseDoubleClick {
        button: MouseButton,
        #[serde(default)]
        x: Option<i32>,
        #[serde(default)]
        y: Option<i32>,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
        #[serde(default = "default_gap_ms")]
        gap_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    MouseDown {
        button: MouseButton,
        #[serde(default)]
        x: Option<i32>,
        #[serde(default)]
        y: Option<i32>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    MouseUp {
        button: MouseButton,
        #[serde(default)]
        x: Option<i32>,
        #[serde(default)]
        y: Option<i32>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    MouseWheel {
        delta: i32,
    },
    KeyTap {
        key: KeyCode,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
    },
    KeyDoubleTap {
        key: KeyCode,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
        #[serde(default = "default_gap_ms")]
        gap_ms: u64,
    },
    KeyDown {
        key: KeyCode,
    },
    KeyUp {
        key: KeyCode,
    },
    ClickText {
        #[serde(default)]
        text: String,
        #[serde(default)]
        region: Option<ScreenRect>,
        #[serde(default = "default_mouse_left")]
        button: MouseButton,
        #[serde(default)]
        double_click: bool,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
        #[serde(default = "default_gap_ms")]
        gap_ms: u64,
        #[serde(default)]
        offset_x: i32,
        #[serde(default)]
        offset_y: i32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    ClickImage {
        #[serde(default)]
        template_path: String,
        #[serde(default)]
        region: Option<ScreenRect>,
        #[serde(default = "default_match_threshold")]
        threshold: f32,
        #[serde(default = "default_mouse_left")]
        button: MouseButton,
        #[serde(default)]
        double_click: bool,
        #[serde(default = "default_press_ms")]
        press_ms: u64,
        #[serde(default = "default_gap_ms")]
        gap_ms: u64,
        #[serde(default)]
        offset_x: i32,
        #[serde(default)]
        offset_y: i32,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    Conditional {
        #[serde(default)]
        branches: Vec<ConditionBranch>,
        #[serde(default = "default_wait_timeout_ms")]
        timeout_ms: u64,
        #[serde(default = "default_wait_poll_ms")]
        poll_interval_ms: u64,
        #[serde(default)]
        else_steps: Vec<MacroStep>,
        #[serde(default)]
        else_flow: BranchFlowAction,
    },
    Label {
        name: String,
    },
    Goto {
        target_label: String,
        #[serde(default)]
        max_jumps: u32,
    },
    SystemPower {
        action: SystemPowerAction,
        #[serde(default)]
        delay_sec: u32,
        #[serde(default)]
        force: bool,
    },
    Swipe {
        x1: i32,
        y1: i32,
        x2: i32,
        y2: i32,
        #[serde(default = "default_swipe_ms")]
        duration_ms: u64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        jitter: Option<ClickJitterConfig>,
    },
    AndroidKey {
        key: AndroidKey,
    },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MacroScript {
    pub id: String,
    pub name: String,
    pub created_at_ms: u64,
    pub updated_at_ms: u64,
    #[serde(default)]
    pub steps: Vec<MacroStep>,
    #[serde(default)]
    pub playback: PlaybackOptions,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RawEventKind {
    MouseMove { x: i32, y: i32 },
    MouseDown { button: MouseButton, x: i32, y: i32 },
    MouseUp { button: MouseButton, x: i32, y: i32 },
    MouseWheel { delta: i32 },
    KeyDown { key: KeyCode },
    KeyUp { key: KeyCode },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawRecordedEvent {
    pub timestamp_ms: u64,
    pub kind: RawEventKind,
}

/// Converts raw OS-captured events into an editable `MacroStep` list:
/// - Applies recording filters (move, wheel, keyboard, clicks)
/// - Throttles consecutive mouse moves by time and distance
/// - Inserts explicit `Delay` steps between retained events
/// - Automatically closes any dangling `KeyDown` / `MouseDown` inputs
pub fn build_steps_from_raw(events: &[RawRecordedEvent], opts: &RecordOptions) -> Vec<MacroStep> {
    let mut steps = Vec::new();
    let mut last_ts: Option<u64> = None;
    let mut last_move_ts: Option<u64> = None;
    let mut last_move_pos: Option<(i32, i32)> = None;
    let mut pressed_mouse: HashSet<MouseButton> = HashSet::new();
    let mut pressed_keys: Vec<KeyCode> = Vec::new();

    for ev in events {
        let should_keep = match &ev.kind {
            RawEventKind::MouseMove { x, y } => {
                if !opts.record_mouse_move {
                    false
                } else {
                    let time_ok = last_move_ts
                        .map(|prev| ev.timestamp_ms.saturating_sub(prev) >= opts.move_throttle_ms)
                        .unwrap_or(true);
                    let dist_ok = last_move_pos
                        .map(|(px, py)| {
                            let dx = (*x as i64 - px as i64).abs();
                            let dy = (*y as i64 - py as i64).abs();
                            let min_d = opts.move_min_distance_px.max(0) as i64;
                            dx * dx + dy * dy >= min_d * min_d
                        })
                        .unwrap_or(true);
                    time_ok && dist_ok
                }
            }
            RawEventKind::MouseDown { .. } | RawEventKind::MouseUp { .. } => {
                opts.record_mouse_clicks
            }
            RawEventKind::MouseWheel { .. } => opts.record_mouse_wheel,
            RawEventKind::KeyDown { .. } | RawEventKind::KeyUp { .. } => opts.record_keyboard,
        };

        if !should_keep {
            continue;
        }

        if let Some(prev_ts) = last_ts {
            let delta = ev.timestamp_ms.saturating_sub(prev_ts);
            if delta > 0 {
                steps.push(MacroStep::Delay { ms: delta });
            }
        }
        last_ts = Some(ev.timestamp_ms);

        match ev.kind {
            RawEventKind::MouseMove { x, y } => {
                last_move_ts = Some(ev.timestamp_ms);
                last_move_pos = Some((x, y));
                steps.push(MacroStep::MouseMove { x, y, jitter: None });
            }
            RawEventKind::MouseDown { button, x, y } => {
                pressed_mouse.insert(button);
                steps.push(MacroStep::MouseDown {
                    button,
                    x: Some(x),
                    y: Some(y),
                    jitter: None,
                });
            }
            RawEventKind::MouseUp { button, x, y } => {
                pressed_mouse.remove(&button);
                steps.push(MacroStep::MouseUp {
                    button,
                    x: Some(x),
                    y: Some(y),
                    jitter: None,
                });
            }
            RawEventKind::MouseWheel { delta } => {
                steps.push(MacroStep::MouseWheel { delta });
            }
            RawEventKind::KeyDown { key } => {
                if !pressed_keys.contains(&key) {
                    pressed_keys.push(key);
                }
                steps.push(MacroStep::KeyDown { key });
            }
            RawEventKind::KeyUp { key } => {
                pressed_keys.retain(|k| *k != key);
                steps.push(MacroStep::KeyUp { key });
            }
        }
    }

    // Auto-close any dangling pressed keys (in reverse press order) and mouse buttons
    // so replaying the macro can never leave inputs stuck.
    for key in pressed_keys.into_iter().rev() {
        steps.push(MacroStep::KeyUp { key });
    }
    let mut remaining_buttons: Vec<MouseButton> = pressed_mouse.into_iter().collect();
    remaining_buttons.sort_by_key(|b| match b {
        MouseButton::Left => 0,
        MouseButton::Right => 1,
        MouseButton::Middle => 2,
        MouseButton::X1 => 3,
        MouseButton::X2 => 4,
    });
    for button in remaining_buttons {
        steps.push(MacroStep::MouseUp {
            button,
            x: None,
            y: None,
            jitter: None,
        });
    }

    steps
}
