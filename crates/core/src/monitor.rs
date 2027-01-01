use std::collections::VecDeque;
use std::sync::Mutex;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::action::{ClickType, KeyCode, KeyPressMode, MouseButton, TriggerAction};
use crate::macro_model::{
    AndroidKey, BranchCondition, BranchMatchMode, ClickJitterConfig, ConditionBranch, MacroStep,
    SystemPowerAction,
};

const MAX_LOG_ENTRIES: usize = 80;
const MAX_INTERVAL_SAMPLES: usize = 30;
const RATE_WINDOW_SECS: f64 = 2.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MonitorLogLevel {
    Info,
    Action,
    System,
    Warning,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MonitorLogEntry {
    pub id: u64,
    pub timestamp_ms: u64,
    pub level: MonitorLogLevel,
    pub message: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum HudAnchor {
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

impl Default for HudAnchor {
    fn default() -> Self {
        Self::TopRight
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct HudConfig {
    pub enabled: bool,
    pub click_through: bool,
    pub opacity: f64,
    pub anchor: HudAnchor,
}

impl Default for HudConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            click_through: true,
            opacity: 0.88,
            anchor: HudAnchor::TopRight,
        }
    }
}

impl HudConfig {
    pub fn clamped_opacity(&self) -> f64 {
        if !self.opacity.is_finite() {
            return 0.88;
        }
        self.opacity.clamp(0.4, 1.0)
    }
}

pub struct MonitorView {
    pub prev_action: String,
    pub current_action: String,
    pub next_action: String,
    pub current_step_index: Option<usize>,
    pub total_steps: usize,
    pub target_count: Option<u64>,
    pub target_seconds: Option<u64>,
    pub actions_per_sec: f64,
    pub last_interval_ms: Option<u64>,
    pub last_hold_ms: Option<u64>,
    pub recent_intervals_ms: Vec<u64>,
    pub pressed_inputs: Vec<String>,
    pub logs: Vec<MonitorLogEntry>,
}

struct MonitorInner {
    prev_action: String,
    current_action: String,
    next_action: String,
    current_step_index: Option<usize>,
    total_steps: usize,
    target_count: Option<u64>,
    target_seconds: Option<u64>,
    last_interval_ms: Option<u64>,
    last_hold_ms: Option<u64>,
    recent_intervals_ms: VecDeque<u64>,
    recent_action_ts: VecDeque<Instant>,
    pressed_inputs: Vec<String>,
    logs: VecDeque<MonitorLogEntry>,
    next_log_id: u64,
}

pub struct MonitorTracker {
    inner: Mutex<MonitorInner>,
}

impl Default for MonitorTracker {
    fn default() -> Self {
        Self::new()
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

impl MonitorTracker {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(MonitorInner {
                prev_action: "暂无历史操作".to_string(),
                current_action: "待机中 · 等待启动".to_string(),
                next_action: "按启停热键开始任务".to_string(),
                current_step_index: None,
                total_steps: 0,
                target_count: None,
                target_seconds: None,
                last_interval_ms: None,
                last_hold_ms: None,
                recent_intervals_ms: VecDeque::with_capacity(MAX_INTERVAL_SAMPLES),
                recent_action_ts: VecDeque::new(),
                pressed_inputs: Vec::new(),
                logs: VecDeque::with_capacity(MAX_LOG_ENTRIES),
                next_log_id: 1,
            }),
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, MonitorInner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn reset_for_run(
        &self,
        target_count: Option<u64>,
        target_seconds: Option<u64>,
        total_steps: usize,
    ) {
        let mut g = self.lock();
        g.current_step_index = None;
        g.total_steps = total_steps;
        g.target_count = target_count;
        g.target_seconds = target_seconds;
        g.last_interval_ms = None;
        g.last_hold_ms = None;
        g.recent_intervals_ms.clear();
        g.recent_action_ts.clear();
        g.pressed_inputs.clear();
    }

    pub fn set_timeline(&self, prev: Option<String>, current: String, next: String) {
        let mut g = self.lock();
        if let Some(p) = prev {
            g.prev_action = p;
        }
        g.current_action = current;
        g.next_action = next;
    }

    pub fn advance_action(
        &self,
        completed: Option<String>,
        current: String,
        next: String,
        step_index: Option<usize>,
    ) {
        let mut g = self.lock();
        if let Some(done) = completed {
            g.prev_action = done;
        }
        g.current_action = current;
        g.next_action = next;
        g.current_step_index = step_index;
    }

    pub fn record_timing(&self, interval_ms: Option<u64>, hold_ms: Option<u64>) {
        let mut g = self.lock();
        let now = Instant::now();
        g.recent_action_ts.push_back(now);
        while let Some(front) = g.recent_action_ts.front() {
            if now.duration_since(*front).as_secs_f64() > RATE_WINDOW_SECS {
                g.recent_action_ts.pop_front();
            } else {
                break;
            }
        }
        if let Some(iv) = interval_ms {
            g.last_interval_ms = Some(iv);
            if g.recent_intervals_ms.len() >= MAX_INTERVAL_SAMPLES {
                g.recent_intervals_ms.pop_front();
            }
            g.recent_intervals_ms.push_back(iv);
        }
        if let Some(hd) = hold_ms {
            g.last_hold_ms = Some(hd);
        }
    }

    pub fn set_pressed(&self, inputs: Vec<String>) {
        self.lock().pressed_inputs = inputs;
    }

    pub fn push_log(&self, level: MonitorLogLevel, message: String) {
        let mut g = self.lock();
        if g.logs.len() >= MAX_LOG_ENTRIES {
            g.logs.pop_front();
        }
        let id = g.next_log_id;
        g.next_log_id += 1;
        g.logs.push_back(MonitorLogEntry {
            id,
            timestamp_ms: now_ms(),
            level,
            message,
        });
    }

    pub fn clear_logs(&self) {
        self.lock().logs.clear();
    }

    pub fn read_view(&self) -> MonitorView {
        let mut g = self.lock();
        let now = Instant::now();
        while let Some(front) = g.recent_action_ts.front() {
            if now.duration_since(*front).as_secs_f64() > RATE_WINDOW_SECS {
                g.recent_action_ts.pop_front();
            } else {
                break;
            }
        }
        let aps = (g.recent_action_ts.len() as f64) / RATE_WINDOW_SECS;
        MonitorView {
            prev_action: g.prev_action.clone(),
            current_action: g.current_action.clone(),
            next_action: g.next_action.clone(),
            current_step_index: g.current_step_index,
            total_steps: g.total_steps,
            target_count: g.target_count,
            target_seconds: g.target_seconds,
            actions_per_sec: (aps * 10.0).round() / 10.0,
            last_interval_ms: g.last_interval_ms,
            last_hold_ms: g.last_hold_ms,
            recent_intervals_ms: g.recent_intervals_ms.iter().copied().collect(),
            pressed_inputs: g.pressed_inputs.clone(),
            logs: g.logs.iter().cloned().collect(),
        }
    }
}

pub fn label_mouse_button(button: MouseButton) -> &'static str {
    match button {
        MouseButton::Left => "左键",
        MouseButton::Right => "右键",
        MouseButton::Middle => "中键",
        MouseButton::X1 => "侧键1",
        MouseButton::X2 => "侧键2",
    }
}

pub fn label_key_code(key: KeyCode) -> &'static str {
    match key {
        KeyCode::A => "A",
        KeyCode::B => "B",
        KeyCode::C => "C",
        KeyCode::D => "D",
        KeyCode::E => "E",
        KeyCode::F => "F",
        KeyCode::G => "G",
        KeyCode::H => "H",
        KeyCode::I => "I",
        KeyCode::J => "J",
        KeyCode::K => "K",
        KeyCode::L => "L",
        KeyCode::M => "M",
        KeyCode::N => "N",
        KeyCode::O => "O",
        KeyCode::P => "P",
        KeyCode::Q => "Q",
        KeyCode::R => "R",
        KeyCode::S => "S",
        KeyCode::T => "T",
        KeyCode::U => "U",
        KeyCode::V => "V",
        KeyCode::W => "W",
        KeyCode::X => "X",
        KeyCode::Y => "Y",
        KeyCode::Z => "Z",
        KeyCode::Digit0 => "0",
        KeyCode::Digit1 => "1",
        KeyCode::Digit2 => "2",
        KeyCode::Digit3 => "3",
        KeyCode::Digit4 => "4",
        KeyCode::Digit5 => "5",
        KeyCode::Digit6 => "6",
        KeyCode::Digit7 => "7",
        KeyCode::Digit8 => "8",
        KeyCode::Digit9 => "9",
        KeyCode::F1 => "F1",
        KeyCode::F2 => "F2",
        KeyCode::F3 => "F3",
        KeyCode::F4 => "F4",
        KeyCode::F5 => "F5",
        KeyCode::F6 => "F6",
        KeyCode::F7 => "F7",
        KeyCode::F8 => "F8",
        KeyCode::F9 => "F9",
        KeyCode::F10 => "F10",
        KeyCode::F11 => "F11",
        KeyCode::F12 => "F12",
        KeyCode::Space => "Space",
        KeyCode::Enter => "Enter",
        KeyCode::Tab => "Tab",
        KeyCode::Escape => "Esc",
        KeyCode::Backspace => "Backspace",
        KeyCode::Delete => "Delete",
        KeyCode::Insert => "Insert",
        KeyCode::Home => "Home",
        KeyCode::End => "End",
        KeyCode::PageUp => "PageUp",
        KeyCode::PageDown => "PageDown",
        KeyCode::ArrowUp => "↑",
        KeyCode::ArrowDown => "↓",
        KeyCode::ArrowLeft => "←",
        KeyCode::ArrowRight => "→",
        KeyCode::LeftCtrl => "Ctrl",
        KeyCode::RightCtrl => "RCtrl",
        KeyCode::LeftShift => "Shift",
        KeyCode::RightShift => "RShift",
        KeyCode::LeftAlt => "Alt",
        KeyCode::RightAlt => "RAlt",
        KeyCode::LeftWin => "Win",
        KeyCode::RightWin => "RWin",
        KeyCode::CapsLock => "CapsLock",
        KeyCode::Pause => "Pause",
        KeyCode::Minus => "-",
        KeyCode::Equal => "=",
        KeyCode::BracketLeft => "[",
        KeyCode::BracketRight => "]",
        KeyCode::Backslash => "\\",
        KeyCode::Semicolon => ";",
        KeyCode::Quote => "'",
        KeyCode::Comma => ",",
        KeyCode::Period => ".",
        KeyCode::Slash => "/",
        KeyCode::Backquote => "`",
        KeyCode::Numpad0 => "Num0",
        KeyCode::Numpad1 => "Num1",
        KeyCode::Numpad2 => "Num2",
        KeyCode::Numpad3 => "Num3",
        KeyCode::Numpad4 => "Num4",
        KeyCode::Numpad5 => "Num5",
        KeyCode::Numpad6 => "Num6",
        KeyCode::Numpad7 => "Num7",
        KeyCode::Numpad8 => "Num8",
        KeyCode::Numpad9 => "Num9",
        KeyCode::NumpadAdd => "Num+",
        KeyCode::NumpadSubtract => "Num-",
        KeyCode::NumpadMultiply => "Num*",
        KeyCode::NumpadDivide => "Num/",
        KeyCode::NumpadDecimal => "Num.",
    }
}

pub fn describe_trigger_action(action: &TriggerAction) -> String {
    match action {
        TriggerAction::MouseClick {
            button,
            click_type,
            position,
        } => {
            let ct = match click_type {
                ClickType::Single => "单击",
                ClickType::Double => "双击",
                ClickType::Hold => "长按",
            };
            let pos = match position {
                crate::action::ClickPosition::FollowCursor => String::new(),
                crate::action::ClickPosition::Fixed { x, y, .. } => format!(" @ ({x}, {y})"),
            };
            format!("鼠标{ct} {}{pos}", label_mouse_button(*button))
        }
        TriggerAction::KeyPress {
            modifiers,
            key,
            press_mode,
        } => {
            let mut parts: Vec<&str> = modifiers.iter().map(|m| label_key_code(*m)).collect();
            parts.push(label_key_code(*key));
            let mode = match press_mode {
                KeyPressMode::Tap => "点按",
                KeyPressMode::Hold => "长按",
            };
            format!("键盘{mode} [{}]", parts.join("+"))
        }
    }
}

pub fn describe_branch_condition(cond: &BranchCondition) -> String {
    match cond {
        BranchCondition::Text { text, region } => {
            let area = match region {
                Some(r) => format!("区域 {}×{}", r.width, r.height),
                None => "全屏".to_string(),
            };
            format!("文字「{text}」({area})")
        }
        BranchCondition::Image {
            template_path,
            region,
            threshold,
        } => {
            let name = std::path::Path::new(template_path)
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or(template_path);
            let area = match region {
                Some(r) => format!("区域 {}×{}", r.width, r.height),
                None => "全屏".to_string(),
            };
            let pct = (threshold * 100.0).round() as i32;
            format!("图片「{name}」({area} · ≥{pct}%)")
        }
    }
}

pub fn describe_branch_conditions(branch: &ConditionBranch) -> String {
    match branch.conditions.as_slice() {
        [] => "未配置条件".to_string(),
        [single] => describe_branch_condition(single),
        many => {
            let sep = match branch.match_mode {
                BranchMatchMode::Any => " 或 ",
                BranchMatchMode::All => " 且 ",
            };
            many.iter()
                .map(describe_branch_condition)
                .collect::<Vec<_>>()
                .join(sep)
        }
    }
}

fn format_offset(ox: i32, oy: i32) -> String {
    if ox == 0 && oy == 0 {
        String::new()
    } else {
        format!(" · 偏移 ({ox:+}, {oy:+})")
    }
}

fn format_jitter_tag(jitter: Option<ClickJitterConfig>) -> String {
    match jitter {
        None | Some(ClickJitterConfig::Inherit) => String::new(),
        Some(ClickJitterConfig::Exact) => " · 精准点击".to_string(),
        Some(ClickJitterConfig::Radius { radius_x, radius_y }) => {
            if radius_x == radius_y {
                format!(" · 抖动 ±{radius_x}px")
            } else {
                format!(" · 抖动 ±{radius_x}×±{radius_y}px")
            }
        }
        Some(ClickJitterConfig::RectRatio {
            ratio_x,
            ratio_y,
            max_px,
        }) => {
            let cap = if max_px > 0 {
                format!(" ≤{max_px}px")
            } else {
                String::new()
            };
            if ratio_x == ratio_y {
                format!(" · 框内 {ratio_x}%{cap}")
            } else {
                format!(" · 框内 {ratio_x}%×{ratio_y}%{cap}")
            }
        }
    }
}

pub fn label_power_action(action: SystemPowerAction) -> &'static str {
    match action {
        SystemPowerAction::Shutdown => "电脑关机",
        SystemPowerAction::Hibernate => "电脑休眠",
        SystemPowerAction::Sleep => "电脑睡眠",
        SystemPowerAction::Lock => "电脑锁定",
    }
}

pub fn label_android_key(key: AndroidKey) -> &'static str {
    match key {
        AndroidKey::Back => "返回 (Back)",
        AndroidKey::Home => "主页 (Home)",
        AndroidKey::AppSwitch => "多任务 (Recent)",
        AndroidKey::Power => "电源键",
        AndroidKey::VolumeUp => "音量+",
        AndroidKey::VolumeDown => "音量-",
        AndroidKey::ScreenOff => "息屏挂机",
        AndroidKey::ScreenOn => "亮屏",
    }
}

pub fn describe_macro_step(step: &MacroStep) -> String {
    match step {
        MacroStep::Delay { ms } => format!("等待 {ms}ms"),
        MacroStep::MouseMove { x, y, jitter } => {
            format!("移动鼠标 ({x}, {y}){}", format_jitter_tag(*jitter))
        }
        MacroStep::MouseClick {
            button,
            x,
            y,
            press_ms,
            jitter,
        } => {
            let coord = match (x, y) {
                (Some(px), Some(py)) => format!(" @ ({px}, {py})"),
                _ => String::new(),
            };
            format!(
                "鼠标单击 {}{coord} ({press_ms}ms){}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::MouseDoubleClick {
            button,
            x,
            y,
            press_ms,
            gap_ms,
            jitter,
        } => {
            let coord = match (x, y) {
                (Some(px), Some(py)) => format!(" @ ({px}, {py})"),
                _ => String::new(),
            };
            format!(
                "鼠标双击 {}{coord} ({press_ms}ms/{gap_ms}ms){}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::MouseDown {
            button,
            x,
            y,
            jitter,
        } => {
            let coord = match (x, y) {
                (Some(px), Some(py)) => format!(" @ ({px}, {py})"),
                _ => String::new(),
            };
            format!(
                "鼠标按下 {}{coord}{}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::MouseUp {
            button,
            x,
            y,
            jitter,
        } => {
            let coord = match (x, y) {
                (Some(px), Some(py)) => format!(" @ ({px}, {py})"),
                _ => String::new(),
            };
            format!(
                "鼠标抬起 {}{coord}{}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::MouseWheel { delta } => {
            let dir = if *delta >= 0 { "上" } else { "下" };
            format!("滚轮向{dir} ({delta})")
        }
        MacroStep::KeyTap { key, press_ms } => {
            format!("键盘单击 [{}] ({press_ms}ms)", label_key_code(*key))
        }
        MacroStep::KeyDoubleTap {
            key,
            press_ms,
            gap_ms,
        } => {
            format!(
                "键盘双击 [{}] ({press_ms}ms/{gap_ms}ms)",
                label_key_code(*key)
            )
        }
        MacroStep::KeyDown { key } => format!("键盘按下 [{}]", label_key_code(*key)),
        MacroStep::KeyUp { key } => format!("键盘抬起 [{}]", label_key_code(*key)),
        MacroStep::ClickText {
            text,
            button,
            double_click,
            offset_x,
            offset_y,
            jitter,
            ..
        } => {
            let target = if text.trim().is_empty() {
                "「未设置」".to_string()
            } else {
                format!("「{text}」")
            };
            let mode = if *double_click { "双击" } else { "单击" };
            let off = format_offset(*offset_x, *offset_y);
            format!(
                "点击文字 {target} ({}{mode}{off}){}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::ClickImage {
            template_path,
            button,
            double_click,
            offset_x,
            offset_y,
            jitter,
            ..
        } => {
            let target = if template_path.trim().is_empty() {
                "「未设置」".to_string()
            } else {
                let name = std::path::Path::new(template_path)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or(template_path);
                format!("「{name}」")
            };
            let mode = if *double_click { "双击" } else { "单击" };
            let off = format_offset(*offset_x, *offset_y);
            format!(
                "点击图片 {target} ({}{mode}{off}){}",
                label_mouse_button(*button),
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::Conditional {
            branches,
            timeout_ms,
            else_steps,
            ..
        } => {
            let timeout_s = (*timeout_ms as f64) / 1000.0;
            if branches.len() == 1 {
                format!(
                    "条件[{}] (超时 {timeout_s:.1}s · 超时步数:{})",
                    describe_branch_conditions(&branches[0]),
                    else_steps.len()
                )
            } else {
                format!(
                    "多条件分支 ({}个分支 · 超时 {timeout_s:.1}s · 超时步数:{})",
                    branches.len(),
                    else_steps.len()
                )
            }
        }
        MacroStep::Label { name } => format!("标记点「{name}」"),
        MacroStep::Goto {
            target_label,
            max_jumps,
        } => {
            if *max_jumps > 0 {
                format!("跳转到「{target_label}」(限 {max_jumps} 次)")
            } else {
                format!("跳转到「{target_label}」")
            }
        }
        MacroStep::SystemPower {
            action,
            delay_sec,
            force,
        } => {
            let label = label_power_action(*action);
            let mut details = Vec::new();
            if *delay_sec > 0 {
                details.push(format!("倒计时 {delay_sec}s"));
            }
            if *force && *action == SystemPowerAction::Shutdown {
                details.push("强制关闭应用".to_string());
            }
            if details.is_empty() {
                format!("系统电源：{label}")
            } else {
                format!("系统电源：{label}（{}）", details.join(" · "))
            }
        }
        MacroStep::Swipe {
            x1,
            y1,
            x2,
            y2,
            duration_ms,
            jitter,
        } => {
            format!(
                "滑动屏幕 ({x1}, {y1}) → ({x2}, {y2}) ({duration_ms}ms){}",
                format_jitter_tag(*jitter)
            )
        }
        MacroStep::AndroidKey { key } => {
            format!("安卓按键：{}", label_android_key(*key))
        }
    }
}
