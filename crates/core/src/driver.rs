use std::collections::HashSet;
use std::sync::atomic::AtomicBool;
use std::sync::Arc;

use crate::action::{KeyCode, MouseButton};
use crate::macro_model::{AndroidKey, RawRecordedEvent, ScreenRect, SystemPowerAction};
use crate::monitor::{label_key_code, label_mouse_button};
use serde::{Deserialize, Serialize};

pub trait InputDriver: Send + Sync {
    fn cursor_pos(&self) -> Option<(i32, i32)> {
        None
    }
    fn mouse_move(&self, x: i32, y: i32) -> Result<(), String>;
    fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String>;
    fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String>;
    fn mouse_wheel(&self, delta: i32) -> Result<(), String>;
    fn key_down(&self, key: KeyCode) -> Result<(), String>;
    fn key_up(&self, key: KeyCode) -> Result<(), String>;
    fn send_android_key(&self, _key: AndroidKey) -> Result<(), String> {
        Err("当前目标设备不支持安卓按键/息屏指令（请先连接 ADB 真机）".to_string())
    }
}

pub type PressedObserver = Arc<dyn Fn(Vec<String>) + Send + Sync>;

/// RAII guard tracking pressed mouse buttons and keyboard keys.
/// Automatically releases every active input in reverse order when dropped,
/// preventing stuck Ctrl/Shift/Alt/mouse buttons on stop, error, or panic.
pub struct PressedGuard<'a> {
    driver: &'a dyn InputDriver,
    pressed_mouse: HashSet<MouseButton>,
    pressed_keys: Vec<KeyCode>,
    on_change: Option<PressedObserver>,
}

impl<'a> PressedGuard<'a> {
    pub fn new(driver: &'a dyn InputDriver) -> Self {
        Self {
            driver,
            pressed_mouse: HashSet::new(),
            pressed_keys: Vec::new(),
            on_change: None,
        }
    }

    pub fn with_observer(driver: &'a dyn InputDriver, on_change: PressedObserver) -> Self {
        Self {
            driver,
            pressed_mouse: HashSet::new(),
            pressed_keys: Vec::new(),
            on_change: Some(on_change),
        }
    }

    fn notify(&self) {
        if let Some(cb) = &self.on_change {
            let mut items: Vec<String> = self
                .pressed_keys
                .iter()
                .map(|k| label_key_code(*k).to_string())
                .collect();
            let mut buttons: Vec<MouseButton> = self.pressed_mouse.iter().copied().collect();
            buttons.sort_by_key(|b| match b {
                MouseButton::Left => 0,
                MouseButton::Right => 1,
                MouseButton::Middle => 2,
                MouseButton::X1 => 3,
                MouseButton::X2 => 4,
            });
            for b in buttons {
                items.push(label_mouse_button(b).to_string());
            }
            cb(items);
        }
    }

    pub fn cursor_pos(&self) -> Option<(i32, i32)> {
        self.driver.cursor_pos()
    }

    pub fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
        self.driver.mouse_move(x, y)
    }

    pub fn mouse_down(
        &mut self,
        button: MouseButton,
        pos: Option<(i32, i32)>,
    ) -> Result<(), String> {
        self.driver.mouse_down(button, pos)?;
        self.pressed_mouse.insert(button);
        self.notify();
        Ok(())
    }

    pub fn mouse_up(
        &mut self,
        button: MouseButton,
        pos: Option<(i32, i32)>,
    ) -> Result<(), String> {
        let res = self.driver.mouse_up(button, pos);
        self.pressed_mouse.remove(&button);
        self.notify();
        res
    }

    pub fn mouse_wheel(&self, delta: i32) -> Result<(), String> {
        self.driver.mouse_wheel(delta)
    }

    pub fn key_down(&mut self, key: KeyCode) -> Result<(), String> {
        self.driver.key_down(key)?;
        if !self.pressed_keys.contains(&key) {
            self.pressed_keys.push(key);
        }
        self.notify();
        Ok(())
    }

    pub fn key_up(&mut self, key: KeyCode) -> Result<(), String> {
        let res = self.driver.key_up(key);
        self.pressed_keys.retain(|k| *k != key);
        self.notify();
        res
    }

    pub fn send_android_key(&self, key: AndroidKey) -> Result<(), String> {
        self.driver.send_android_key(key)
    }

    pub fn release_all(&mut self) {
        let had_any = !self.pressed_keys.is_empty() || !self.pressed_mouse.is_empty();
        while let Some(key) = self.pressed_keys.pop() {
            let _ = self.driver.key_up(key);
        }
        let buttons: Vec<MouseButton> = self.pressed_mouse.drain().collect();
        for button in buttons {
            let _ = self.driver.mouse_up(button, None);
        }
        if had_any {
            self.notify();
        }
    }
}

impl Drop for PressedGuard<'_> {
    fn drop(&mut self) {
        self.release_all();
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SoundCue {
    Start,
    Stop,
    RecordStart,
    RecordStop,
    Error,
}

pub trait SoundFeedback: Send + Sync {
    fn play(&self, cue: SoundCue);
}

pub trait InterruptibleTimer: Send + Sync {
    /// Waits up to `ms` milliseconds. Returns `true` if full duration elapsed,
    /// or `false` if interrupted early by `stop_flag`.
    fn wait_ms(&self, ms: u64, stop_flag: &AtomicBool) -> bool;
}

pub trait RecorderBackend: Send + Sync {
    fn start(&self, ignore_vk: u32) -> Result<(), String>;
    fn stop(&self) -> Result<Vec<RawRecordedEvent>, String>;
    fn live_event_count(&self) -> u64 {
        0
    }
    fn live_recent_actions(&self) -> (String, String) {
        (String::new(), String::new())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OcrMatchResult {
    pub matched: bool,
    pub recognized_text: String,
    pub center_x: Option<i32>,
    pub center_y: Option<i32>,
    #[serde(default)]
    pub match_rect: Option<ScreenRect>,
    pub elapsed_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ImageMatchResult {
    pub matched: bool,
    pub confidence: f32,
    pub center_x: Option<i32>,
    pub center_y: Option<i32>,
    #[serde(default)]
    pub match_rect: Option<ScreenRect>,
    pub elapsed_ms: u64,
}

pub trait VisionBackend: Send + Sync {
    fn find_text(&self, needle: &str, region: Option<ScreenRect>) -> Result<OcrMatchResult, String>;
    fn find_image(
        &self,
        template_path: &str,
        region: Option<ScreenRect>,
        threshold: f32,
    ) -> Result<ImageMatchResult, String>;
}

pub struct NoopVisionBackend;

impl VisionBackend for NoopVisionBackend {
    fn find_text(
        &self,
        _needle: &str,
        _region: Option<ScreenRect>,
    ) -> Result<OcrMatchResult, String> {
        Err("当前平台暂不支持 OCR 文字识别".to_string())
    }

    fn find_image(
        &self,
        _template_path: &str,
        _region: Option<ScreenRect>,
        _threshold: f32,
    ) -> Result<ImageMatchResult, String> {
        Err("当前平台暂不支持图像模板匹配".to_string())
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum OverlayMarker {
    SearchRoi {
        rect: ScreenRect,
        #[serde(default)]
        label: String,
    },
    MatchBox {
        rect: ScreenRect,
        #[serde(default)]
        label: String,
    },
    ClickZone {
        cx: i32,
        cy: i32,
        rx: u32,
        ry: u32,
        #[serde(default)]
        label: String,
    },
    ClickPoint {
        x: i32,
        y: i32,
        #[serde(default)]
        label: String,
    },
}

pub trait VisualOverlayBackend: Send + Sync {
    /// Replaces current screen markers. `ttl_ms == 0` persists until replaced or cleared.
    fn set_markers(&self, markers: Vec<OverlayMarker>, ttl_ms: u64);
    fn clear(&self);
}

pub struct NoopVisualOverlayBackend;

impl VisualOverlayBackend for NoopVisualOverlayBackend {
    fn set_markers(&self, _markers: Vec<OverlayMarker>, _ttl_ms: u64) {}
    fn clear(&self) {}
}

pub trait SystemPowerBackend: Send + Sync {
    fn execute(&self, action: SystemPowerAction, force: bool) -> Result<(), String>;
}

pub struct NoopSystemPowerBackend;

impl SystemPowerBackend for NoopSystemPowerBackend {
    fn execute(&self, _action: SystemPowerAction, _force: bool) -> Result<(), String> {
        Err("当前平台暂不支持系统电源操作".to_string())
    }
}
