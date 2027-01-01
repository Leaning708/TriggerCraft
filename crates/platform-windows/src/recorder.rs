use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{mpsc, Mutex, OnceLock};
use std::thread::{self, JoinHandle};
use std::time::Instant;

use autoclicker_core::{
    label_key_code, label_mouse_button, MouseButton, RawEventKind, RawRecordedEvent,
    RecorderBackend,
};
use windows_sys::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetMessageW, PeekMessageW, PostThreadMessageW, SetWindowsHookExW,
    UnhookWindowsHookEx, KBDLLHOOKSTRUCT, LLKHF_EXTENDED, LLKHF_INJECTED, LLMHF_INJECTED,
    MSLLHOOKSTRUCT, MSG, PM_NOREMOVE, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_KEYDOWN, WM_KEYUP,
    WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MBUTTONDOWN, WM_MBUTTONUP, WM_MOUSEMOVE, WM_MOUSEWHEEL,
    WM_QUIT, WM_RBUTTONDOWN, WM_RBUTTONUP, WM_SYSKEYDOWN, WM_SYSKEYUP, WM_XBUTTONDOWN,
    WM_XBUTTONUP,
};

use crate::input::vk_to_key_code;

static IS_RECORDING: AtomicBool = AtomicBool::new(false);
static IGNORE_VK: AtomicU32 = AtomicU32::new(0);
static LIVE_COUNT: AtomicU64 = AtomicU64::new(0);
static START_TIME: OnceLock<Mutex<Option<Instant>>> = OnceLock::new();
static RECORD_TX: OnceLock<Mutex<Option<mpsc::Sender<RawRecordedEvent>>>> = OnceLock::new();
static RECENT_DESC: OnceLock<Mutex<(String, String)>> = OnceLock::new();

fn start_time_cell() -> &'static Mutex<Option<Instant>> {
    START_TIME.get_or_init(|| Mutex::new(None))
}

fn sender_cell() -> &'static Mutex<Option<mpsc::Sender<RawRecordedEvent>>> {
    RECORD_TX.get_or_init(|| Mutex::new(None))
}

fn recent_desc_cell() -> &'static Mutex<(String, String)> {
    RECENT_DESC.get_or_init(|| Mutex::new((String::new(), String::new())))
}

fn describe_raw_kind(kind: &RawEventKind) -> String {
    match kind {
        RawEventKind::MouseMove { x, y } => format!("移动鼠标 ({x}, {y})"),
        RawEventKind::MouseDown { button, x, y } => {
            format!("鼠标按下 {} @ ({x}, {y})", label_mouse_button(*button))
        }
        RawEventKind::MouseUp { button, x, y } => {
            format!("鼠标抬起 {} @ ({x}, {y})", label_mouse_button(*button))
        }
        RawEventKind::MouseWheel { delta } => {
            let dir = if *delta >= 0 { "上" } else { "下" };
            format!("滚轮向{dir} ({delta})")
        }
        RawEventKind::KeyDown { key } => format!("键盘按下 [{}]", label_key_code(*key)),
        RawEventKind::KeyUp { key } => format!("键盘抬起 [{}]", label_key_code(*key)),
    }
}

fn elapsed_ms() -> u64 {
    start_time_cell()
        .try_lock()
        .ok()
        .and_then(|g| *g)
        .map(|t| t.elapsed().as_millis() as u64)
        .unwrap_or(0)
}

fn emit_event(kind: RawEventKind) {
    if let Ok(mut recent) = recent_desc_cell().try_lock() {
        let prev = std::mem::replace(&mut recent.1, describe_raw_kind(&kind));
        if !prev.is_empty() {
            recent.0 = prev;
        }
    }
    if let Ok(guard) = sender_cell().try_lock() {
        if let Some(tx) = guard.as_ref() {
            let _ = tx.send(RawRecordedEvent {
                timestamp_ms: elapsed_ms(),
                kind,
            });
            LIVE_COUNT.fetch_add(1, Ordering::Relaxed);
        }
    }
}

unsafe extern "system" fn kb_hook_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 && IS_RECORDING.load(Ordering::Relaxed) {
        let info = &*(lparam as *const KBDLLHOOKSTRUCT);
        if (info.flags & LLKHF_INJECTED) == 0 {
            let vk = info.vkCode;
            if vk != IGNORE_VK.load(Ordering::Relaxed) {
                let is_ext = (info.flags & LLKHF_EXTENDED) != 0;
                let normalized_vk = match vk {
                    0x11 => {
                        if is_ext {
                            0xA3 // VK_RCONTROL
                        } else {
                            0xA2 // VK_LCONTROL
                        }
                    }
                    0x12 => {
                        if is_ext {
                            0xA5 // VK_RMENU
                        } else {
                            0xA4 // VK_LMENU
                        }
                    }
                    0x10 => {
                        if info.scanCode == 0x36 {
                            0xA1 // VK_RSHIFT
                        } else {
                            0xA0 // VK_LSHIFT
                        }
                    }
                    other => other,
                };
                if let Some(key) = vk_to_key_code(normalized_vk as u16) {
                    let msg = wparam as u32;
                    if msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN {
                        emit_event(RawEventKind::KeyDown { key });
                    } else if msg == WM_KEYUP || msg == WM_SYSKEYUP {
                        emit_event(RawEventKind::KeyUp { key });
                    }
                }
            }
        }
    }
    CallNextHookEx(std::ptr::null_mut(), code, wparam, lparam)
}

unsafe extern "system" fn mouse_hook_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 && IS_RECORDING.load(Ordering::Relaxed) {
        let info = &*(lparam as *const MSLLHOOKSTRUCT);
        if (info.flags & LLMHF_INJECTED) == 0 {
            let x = info.pt.x;
            let y = info.pt.y;
            let msg = wparam as u32;
            match msg {
                WM_MOUSEMOVE => emit_event(RawEventKind::MouseMove { x, y }),
                WM_LBUTTONDOWN => emit_event(RawEventKind::MouseDown {
                    button: MouseButton::Left,
                    x,
                    y,
                }),
                WM_LBUTTONUP => emit_event(RawEventKind::MouseUp {
                    button: MouseButton::Left,
                    x,
                    y,
                }),
                WM_RBUTTONDOWN => emit_event(RawEventKind::MouseDown {
                    button: MouseButton::Right,
                    x,
                    y,
                }),
                WM_RBUTTONUP => emit_event(RawEventKind::MouseUp {
                    button: MouseButton::Right,
                    x,
                    y,
                }),
                WM_MBUTTONDOWN => emit_event(RawEventKind::MouseDown {
                    button: MouseButton::Middle,
                    x,
                    y,
                }),
                WM_MBUTTONUP => emit_event(RawEventKind::MouseUp {
                    button: MouseButton::Middle,
                    x,
                    y,
                }),
                WM_XBUTTONDOWN => {
                    let hi = (info.mouseData >> 16) as u16;
                    let button = if hi == 2 {
                        MouseButton::X2
                    } else {
                        MouseButton::X1
                    };
                    emit_event(RawEventKind::MouseDown { button, x, y });
                }
                WM_XBUTTONUP => {
                    let hi = (info.mouseData >> 16) as u16;
                    let button = if hi == 2 {
                        MouseButton::X2
                    } else {
                        MouseButton::X1
                    };
                    emit_event(RawEventKind::MouseUp { button, x, y });
                }
                WM_MOUSEWHEEL => {
                    let delta = (info.mouseData >> 16) as i16 as i32;
                    emit_event(RawEventKind::MouseWheel { delta });
                }
                _ => {}
            }
        }
    }
    CallNextHookEx(std::ptr::null_mut(), code, wparam, lparam)
}

struct HookSession {
    thread_id: u32,
    rx: mpsc::Receiver<RawRecordedEvent>,
    handle: JoinHandle<()>,
}

pub struct WindowsMacroRecorder {
    session: Mutex<Option<HookSession>>,
}

impl WindowsMacroRecorder {
    pub fn new() -> Self {
        Self {
            session: Mutex::new(None),
        }
    }
}

impl Default for WindowsMacroRecorder {
    fn default() -> Self {
        Self::new()
    }
}

impl RecorderBackend for WindowsMacroRecorder {
    fn start(&self, ignore_vk: u32) -> Result<(), String> {
        let _ = self.stop();

        let (tx, rx) = mpsc::channel::<RawRecordedEvent>();
        let (ready_tx, ready_rx) = mpsc::channel::<Result<u32, String>>();

        *start_time_cell().lock().unwrap_or_else(|e| e.into_inner()) = Some(Instant::now());
        *sender_cell().lock().unwrap_or_else(|e| e.into_inner()) = Some(tx);
        *recent_desc_cell().lock().unwrap_or_else(|e| e.into_inner()) =
            (String::new(), String::new());
        IGNORE_VK.store(ignore_vk, Ordering::Relaxed);
        LIVE_COUNT.store(0, Ordering::Relaxed);
        IS_RECORDING.store(true, Ordering::SeqCst);

        let handle = thread::Builder::new()
            .name("ac-macro-hook".to_string())
            .spawn(move || unsafe {
                let mut msg: MSG = std::mem::zeroed();
                PeekMessageW(&mut msg, std::ptr::null_mut(), 0, 0, PM_NOREMOVE);
                let tid = GetCurrentThreadId();

                let kb_hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(kb_hook_proc), std::ptr::null_mut(), 0);
                let mouse_hook = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_hook_proc), std::ptr::null_mut(), 0);

                if kb_hook.is_null() || mouse_hook.is_null() {
                    if !kb_hook.is_null() {
                        UnhookWindowsHookEx(kb_hook);
                    }
                    if !mouse_hook.is_null() {
                        UnhookWindowsHookEx(mouse_hook);
                    }
                    let _ = ready_tx.send(Err("安装低级输入录制钩子失败".to_string()));
                    return;
                }

                let _ = ready_tx.send(Ok(tid));

                while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {}

                UnhookWindowsHookEx(kb_hook);
                UnhookWindowsHookEx(mouse_hook);
            })
            .map_err(|e| format!("启动录制线程失败: {e}"))?;

        match ready_rx.recv() {
            Ok(Ok(thread_id)) => {
                *self.session.lock().unwrap_or_else(|e| e.into_inner()) = Some(HookSession {
                    thread_id,
                    rx,
                    handle,
                });
                Ok(())
            }
            Ok(Err(err)) => {
                IS_RECORDING.store(false, Ordering::SeqCst);
                *sender_cell().lock().unwrap_or_else(|e| e.into_inner()) = None;
                let _ = handle.join();
                Err(err)
            }
            Err(_) => {
                IS_RECORDING.store(false, Ordering::SeqCst);
                *sender_cell().lock().unwrap_or_else(|e| e.into_inner()) = None;
                let _ = handle.join();
                Err("录制线程异常退出".to_string())
            }
        }
    }

    fn stop(&self) -> Result<Vec<RawRecordedEvent>, String> {
        IS_RECORDING.store(false, Ordering::SeqCst);
        let session = self.session.lock().unwrap_or_else(|e| e.into_inner()).take();
        *sender_cell().lock().unwrap_or_else(|e| e.into_inner()) = None;
        *start_time_cell().lock().unwrap_or_else(|e| e.into_inner()) = None;

        let Some(session) = session else {
            return Ok(Vec::new());
        };

        unsafe {
            PostThreadMessageW(session.thread_id, WM_QUIT, 0, 0);
        }
        let _ = session.handle.join();

        let mut events = Vec::new();
        while let Ok(ev) = session.rx.try_recv() {
            events.push(ev);
        }
        Ok(events)
    }

    fn live_event_count(&self) -> u64 {
        LIVE_COUNT.load(Ordering::Relaxed)
    }

    fn live_recent_actions(&self) -> (String, String) {
        recent_desc_cell()
            .try_lock()
            .map(|g| g.clone())
            .unwrap_or_default()
    }
}

impl Drop for WindowsMacroRecorder {
    fn drop(&mut self) {
        let _ = self.stop();
    }
}
