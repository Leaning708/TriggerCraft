use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};

use autoclicker_core::{EngineController, GlobalHotkeys, HotkeyBinding};
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{RegisterHotKey, UnregisterHotKey, MOD_NOREPEAT};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetMessageW, PeekMessageW, PostThreadMessageW, MSG, PM_NOREMOVE, WM_APP, WM_HOTKEY, WM_QUIT,
};

const HOTKEY_PLAY_ID: i32 = 1;
const HOTKEY_RECORD_ID: i32 = 2;
const HOTKEY_STOP_ID: i32 = 3;
const WM_UPDATE_HOTKEYS: u32 = WM_APP + 1;

pub struct WindowsHotkeyManager {
    thread_id: u32,
    hotkeys: Arc<Mutex<GlobalHotkeys>>,
    last_error: Arc<Mutex<Option<String>>>,
    handle: Option<JoinHandle<()>>,
}

impl WindowsHotkeyManager {
    pub fn start(controller: Arc<EngineController>, initial: GlobalHotkeys) -> Self {
        let hotkeys = Arc::new(Mutex::new(initial));
        let last_error = Arc::new(Mutex::new(None));
        let (ready_tx, ready_rx) = mpsc::channel::<u32>();

        let hk_ref = Arc::clone(&hotkeys);
        let err_ref = Arc::clone(&last_error);

        let handle = thread::Builder::new()
            .name("ac-hotkey-loop".to_string())
            .spawn(move || unsafe {
                let mut msg: MSG = std::mem::zeroed();
                // Force creation of the thread message queue before reporting readiness.
                PeekMessageW(&mut msg, std::ptr::null_mut(), 0, 0, PM_NOREMOVE);
                let tid = GetCurrentThreadId();
                let _ = ready_tx.send(tid);

                let current = *hk_ref.lock().unwrap_or_else(|e| e.into_inner());
                let reg_err = register_all(current);
                *err_ref.lock().unwrap_or_else(|e| e.into_inner()) = reg_err;

                loop {
                    let ret = GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0);
                    if ret <= 0 {
                        break;
                    }
                    match msg.message {
                        WM_HOTKEY => {
                            let id = msg.wParam as i32;
                            match id {
                                HOTKEY_PLAY_ID => {
                                    let _ = controller.toggle_active_mode();
                                }
                                HOTKEY_RECORD_ID => {
                                    let rec_vk = hk_ref
                                        .lock()
                                        .unwrap_or_else(|e| e.into_inner())
                                        .toggle_record
                                        .vk_code;
                                    let _ = controller.toggle_recording(rec_vk);
                                }
                                HOTKEY_STOP_ID => {
                                    controller.stop_all();
                                }
                                _ => {}
                            }
                        }
                        WM_UPDATE_HOTKEYS => {
                            unregister_all();
                            let updated = *hk_ref.lock().unwrap_or_else(|e| e.into_inner());
                            let reg_err = register_all(updated);
                            *err_ref.lock().unwrap_or_else(|e| e.into_inner()) = reg_err;
                        }
                        _ => {}
                    }
                }

                unregister_all();
            })
            .expect("failed to spawn hotkey thread");

        let thread_id = ready_rx.recv().unwrap_or(0);
        Self {
            thread_id,
            hotkeys,
            last_error,
            handle: Some(handle),
        }
    }

    pub fn update_hotkeys(&self, updated: GlobalHotkeys) {
        *self.hotkeys.lock().unwrap_or_else(|e| e.into_inner()) = updated;
        if self.thread_id != 0 {
            unsafe {
                PostThreadMessageW(self.thread_id, WM_UPDATE_HOTKEYS, 0, 0);
            }
        }
    }

    pub fn last_error(&self) -> Option<String> {
        self.last_error.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
}

impl Drop for WindowsHotkeyManager {
    fn drop(&mut self) {
        if self.thread_id != 0 {
            unsafe {
                PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0);
            }
        }
        if let Some(h) = self.handle.take() {
            let _ = h.join();
        }
    }
}

unsafe fn unregister_all() {
    UnregisterHotKey(std::ptr::null_mut(), HOTKEY_PLAY_ID);
    UnregisterHotKey(std::ptr::null_mut(), HOTKEY_RECORD_ID);
    UnregisterHotKey(std::ptr::null_mut(), HOTKEY_STOP_ID);
}

unsafe fn register_one(id: i32, binding: HotkeyBinding, label: &str) -> Option<String> {
    if binding.vk_code == 0 {
        return None;
    }
    let ok = RegisterHotKey(
        std::ptr::null_mut(),
        id,
        binding.modifiers | MOD_NOREPEAT,
        binding.vk_code,
    );
    if ok == 0 {
        Some(format!(
            "全局热键「{label}」注册失败，可能已被其他程序占用"
        ))
    } else {
        None
    }
}

unsafe fn register_all(hk: GlobalHotkeys) -> Option<String> {
    let mut errors = Vec::new();
    if let Some(e) = register_one(HOTKEY_PLAY_ID, hk.toggle_play, "启停") {
        errors.push(e);
    }
    if let Some(e) = register_one(HOTKEY_RECORD_ID, hk.toggle_record, "录制") {
        errors.push(e);
    }
    if let Some(e) = register_one(HOTKEY_STOP_ID, hk.emergency_stop, "急停") {
        errors.push(e);
    }
    if errors.is_empty() {
        None
    } else {
        Some(errors.join("；"))
    }
}
