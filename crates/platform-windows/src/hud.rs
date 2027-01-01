use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};

use autoclicker_core::{
    EngineController, EngineStatus, GlobalHotkeys, HudAnchor, HudConfig,
};
use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BeginPaint, BitBlt, CreateCompatibleBitmap, CreateCompatibleDC, CreateFontW, CreatePen,
    CreateSolidBrush, DeleteDC, DeleteObject, DrawTextW, Ellipse, EndPaint, FillRect, Rectangle,
    RoundRect, SelectObject, SetBkMode, SetTextColor, CLEARTYPE_QUALITY, DEFAULT_CHARSET,
    DEFAULT_PITCH, DT_END_ELLIPSIS, DT_LEFT, DT_NOPREFIX, DT_RIGHT, DT_SINGLELINE, DT_VCENTER,
    FF_DONTCARE, FW_BOLD, FW_NORMAL, FW_SEMIBOLD, HDC, OUT_DEFAULT_PRECIS, PAINTSTRUCT, PS_SOLID,
    SRCCOPY, TRANSPARENT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetClientRect, GetMessageW,
    GetWindowLongPtrW, GetWindowRect, IsWindowVisible, KillTimer, PostThreadMessageW,
    RegisterClassW, SetLayeredWindowAttributes, SetTimer, SetWindowDisplayAffinity,
    SetWindowLongPtrW, SetWindowPos, ShowWindow, SystemParametersInfoW, TranslateMessage,
    CS_HREDRAW, CS_VREDRAW, GWL_EXSTYLE, HTCAPTION, HTTRANSPARENT, LWA_ALPHA, MA_NOACTIVATE, MSG,
    SPI_GETWORKAREA, SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER,
    SW_HIDE, SW_SHOWNOACTIVATE, WDA_EXCLUDEFROMCAPTURE, WM_APP, WM_DESTROY, WM_ERASEBKGND,
    WM_MOUSEACTIVATE, WM_NCHITTEST, WM_PAINT, WM_QUIT, WM_TIMER, WNDCLASSW, WS_EX_LAYERED,
    WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_EX_TRANSPARENT, WS_POPUP,
};

const HUD_WIDTH: i32 = 430;
const HUD_HEIGHT: i32 = 198;
const HUD_MARGIN: i32 = 20;
const HUD_TIMER_ID: usize = 1;
const WM_HUD_UPDATE: u32 = WM_APP + 2;

const fn rgb(r: u8, g: u8, b: u8) -> COLORREF {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(s: &str) -> Vec<u16> {
    OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect()
}

fn vk_short_label(vk: u32) -> String {
    match vk {
        0x70..=0x7B => format!("F{}", vk - 0x6F),
        0x2D => "Ins".to_string(),
        0x24 => "Home".to_string(),
        0x23 => "End".to_string(),
        0x21 => "PgUp".to_string(),
        0x22 => "PgDn".to_string(),
        0x13 => "Pause".to_string(),
        _ => format!("0x{vk:X}"),
    }
}

fn format_mmss(ms: u64) -> String {
    let total = ms / 1000;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

struct HudRuntime {
    controller: Arc<EngineController>,
    config: Arc<Mutex<HudConfig>>,
    hotkeys: Arc<Mutex<GlobalHotkeys>>,
    last_anchor: HudAnchor,
    font_title: isize,
    font_body: isize,
    font_small: isize,
}

static HUD_STATE: Mutex<Option<HudRuntime>> = Mutex::new(None);
static HUD_HWND: AtomicIsize = AtomicIsize::new(0);
static HUD_CAPTURE_EXCLUDED: AtomicBool = AtomicBool::new(false);

unsafe fn ensure_excluded_from_capture(hwnd: HWND) {
    let ok = SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE) != 0;
    HUD_CAPTURE_EXCLUDED.store(ok, Ordering::SeqCst);
}

/// Returns the visible HUD screen rect only when `WDA_EXCLUDEFROMCAPTURE` is
/// unavailable/failed (e.g. Windows older than 10 2004), so OCR capture can
/// mask out the overlay as a safety fallback.
pub(crate) fn fallback_hud_mask_rect() -> Option<(i32, i32, i32, i32)> {
    if HUD_CAPTURE_EXCLUDED.load(Ordering::Relaxed) {
        return None;
    }
    let raw = HUD_HWND.load(Ordering::Relaxed);
    if raw == 0 {
        return None;
    }
    unsafe {
        let hwnd = raw as HWND;
        if IsWindowVisible(hwnd) == 0 {
            return None;
        }
        let mut rc = std::mem::zeroed::<RECT>();
        if GetWindowRect(hwnd, &mut rc) != 0 && rc.right > rc.left && rc.bottom > rc.top {
            Some((rc.left, rc.top, rc.right, rc.bottom))
        } else {
            None
        }
    }
}

fn anchor_position(anchor: HudAnchor) -> (i32, i32) {
    let mut work = RECT {
        left: 0,
        top: 0,
        right: 1920,
        bottom: 1080,
    };
    unsafe {
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &mut work as *mut _ as *mut _, 0);
    }
    match anchor {
        HudAnchor::TopLeft => (work.left + HUD_MARGIN, work.top + HUD_MARGIN),
        HudAnchor::TopRight => (work.right - HUD_WIDTH - HUD_MARGIN, work.top + HUD_MARGIN),
        HudAnchor::BottomLeft => (work.left + HUD_MARGIN, work.bottom - HUD_HEIGHT - HUD_MARGIN),
        HudAnchor::BottomRight => (
            work.right - HUD_WIDTH - HUD_MARGIN,
            work.bottom - HUD_HEIGHT - HUD_MARGIN,
        ),
    }
}

unsafe fn create_font(height: i32, weight: i32) -> isize {
    let face = wide("Microsoft YaHei UI");
    CreateFontW(
        height,
        0,
        0,
        0,
        weight,
        0,
        0,
        0,
        DEFAULT_CHARSET as u32,
        OUT_DEFAULT_PRECIS as u32,
        0,
        CLEARTYPE_QUALITY as u32,
        (DEFAULT_PITCH | FF_DONTCARE) as u32,
        face.as_ptr(),
    ) as isize
}

unsafe fn draw_text_rect(
    hdc: HDC,
    text: &str,
    rect: RECT,
    color: COLORREF,
    align_right: bool,
) {
    let mut r = rect;
    let buf: Vec<u16> = OsStr::new(text).encode_wide().collect();
    SetTextColor(hdc, color);
    let flags = DT_SINGLELINE
        | DT_VCENTER
        | DT_NOPREFIX
        | DT_END_ELLIPSIS
        | if align_right { DT_RIGHT } else { DT_LEFT };
    DrawTextW(hdc, buf.as_ptr(), buf.len() as i32, &mut r, flags);
}

unsafe fn paint_hud(hwnd: HWND) {
    let mut ps: PAINTSTRUCT = std::mem::zeroed();
    let hdc = BeginPaint(hwnd, &mut ps);
    let mut client = RECT {
        left: 0,
        top: 0,
        right: HUD_WIDTH,
        bottom: HUD_HEIGHT,
    };
    GetClientRect(hwnd, &mut client);
    let w = (client.right - client.left).max(1);
    let h = (client.bottom - client.top).max(1);

    let mem_dc = CreateCompatibleDC(hdc);
    let mem_bmp = CreateCompatibleBitmap(hdc, w, h);
    let old_bmp = SelectObject(mem_dc, mem_bmp);
    SetBkMode(mem_dc, TRANSPARENT as i32);

    // Fetch snapshot and HUD config outside heavy drawing calls
    let (snap, click_through, hk, f_title, f_body, f_small) = {
        let guard = HUD_STATE.lock().unwrap_or_else(|e| e.into_inner());
        let Some(rt) = guard.as_ref() else {
            SelectObject(mem_dc, old_bmp);
            DeleteObject(mem_bmp);
            DeleteDC(mem_dc);
            EndPaint(hwnd, &ps);
            return;
        };
        let cfg = *rt.config.lock().unwrap_or_else(|e| e.into_inner());
        let hk = *rt.hotkeys.lock().unwrap_or_else(|e| e.into_inner());
        let snap = rt.controller.snapshot(false, None);
        (
            snap,
            cfg.click_through,
            hk,
            rt.font_title,
            rt.font_body,
            rt.font_small,
        )
    };

    // Background & outer border
    let bg_brush = CreateSolidBrush(rgb(17, 20, 31));
    FillRect(mem_dc, &client, bg_brush);
    DeleteObject(bg_brush);

    let border_pen = CreatePen(PS_SOLID as i32, 1, rgb(55, 65, 94));
    let null_brush = CreateSolidBrush(rgb(17, 20, 31));
    let old_pen = SelectObject(mem_dc, border_pen);
    let old_brush = SelectObject(mem_dc, null_brush);
    Rectangle(mem_dc, 0, 0, w, h);
    SelectObject(mem_dc, old_pen);
    SelectObject(mem_dc, old_brush);
    DeleteObject(border_pen);
    DeleteObject(null_brush);

    let (status_label, status_color) = match snap.status {
        EngineStatus::Idle => ("待机", rgb(148, 163, 184)),
        EngineStatus::QuickClicking => ("连点中", rgb(16, 185, 129)),
        EngineStatus::MacroPlaying => ("宏回放中", rgb(56, 189, 248)),
        EngineStatus::MacroRecording => ("录制中", rgb(239, 68, 68)),
    };

    // Row 1: Header status + hotkey hints
    let dot_brush = CreateSolidBrush(status_color);
    let dot_pen = CreatePen(PS_SOLID as i32, 1, status_color);
    let prev_b = SelectObject(mem_dc, dot_brush);
    let prev_p = SelectObject(mem_dc, dot_pen);
    Ellipse(mem_dc, 14, 17, 24, 27);
    SelectObject(mem_dc, prev_b);
    SelectObject(mem_dc, prev_p);
    DeleteObject(dot_brush);
    DeleteObject(dot_pen);

    SelectObject(mem_dc, f_title as *mut _);
    draw_text_rect(
        mem_dc,
        &format!("{status_label} · {}", snap.active_task_name),
        RECT {
            left: 32,
            top: 8,
            right: w - 134,
            bottom: 36,
        },
        rgb(241, 245, 249),
        false,
    );

    SelectObject(mem_dc, f_small as *mut _);
    let hk_text = format!(
        "[{}启停] [{}急停]",
        vk_short_label(hk.toggle_play.vk_code),
        vk_short_label(hk.emergency_stop.vk_code)
    );
    draw_text_rect(
        mem_dc,
        &hk_text,
        RECT {
            left: w - 134,
            top: 10,
            right: w - 14,
            bottom: 34,
        },
        rgb(148, 163, 184),
        true,
    );

    // Row 2: Progress text & rate
    let (progress_text, ratio) = match snap.status {
        EngineStatus::MacroRecording => (format!("已捕获 {} 条原始事件", snap.recorded_event_count), 1.0_f64),
        EngineStatus::MacroPlaying => {
            let step_no = snap.current_step_index.map(|i| i + 1).unwrap_or(0);
            let step_ratio = if snap.total_steps > 0 {
                (step_no as f64) / (snap.total_steps as f64)
            } else {
                0.0
            };
            let txt = if let Some(tc) = snap.target_count {
                format!("第 {}/{} 轮 · 步骤 {}/{}", snap.loop_count + 1, tc, step_no, snap.total_steps)
            } else {
                format!("第 {} 轮 · 步骤 {}/{}", snap.loop_count + 1, step_no, snap.total_steps)
            };
            (txt, step_ratio.clamp(0.0, 1.0))
        }
        _ => {
            if let Some(tc) = snap.target_count {
                let r = (snap.action_count as f64 / tc.max(1) as f64).clamp(0.0, 1.0);
                (format!("进度: {} / {} 次", snap.action_count, tc), r)
            } else if let Some(ts) = snap.target_seconds {
                let r = ((snap.elapsed_ms as f64 / 1000.0) / ts.max(1) as f64).clamp(0.0, 1.0);
                (format!("时长: {} / {}s", snap.elapsed_ms / 1000, ts), r)
            } else {
                (format!("累计计数: {}", snap.action_count), if snap.status == EngineStatus::Idle { 0.0 } else { 1.0 })
            }
        }
    };

    draw_text_rect(
        mem_dc,
        &progress_text,
        RECT {
            left: 14,
            top: 36,
            right: w - 134,
            bottom: 56,
        },
        rgb(203, 213, 225),
        false,
    );
    draw_text_rect(
        mem_dc,
        &format!("{:.1}/s · {}", snap.actions_per_sec, format_mmss(snap.elapsed_ms)),
        RECT {
            left: w - 134,
            top: 36,
            right: w - 14,
            bottom: 56,
        },
        rgb(148, 163, 184),
        true,
    );

    // Progress bar
    let bar_bg = CreateSolidBrush(rgb(36, 42, 60));
    let bar_rect = RECT {
        left: 14,
        top: 60,
        right: w - 14,
        bottom: 65,
    };
    FillRect(mem_dc, &bar_rect, bar_bg);
    DeleteObject(bar_bg);

    let fill_w = ((w - 28) as f64 * ratio).round() as i32;
    if fill_w > 0 {
        let bar_fg = CreateSolidBrush(status_color);
        let fill_rect = RECT {
            left: 14,
            top: 60,
            right: (14 + fill_w).min(w - 14),
            bottom: 65,
        };
        FillRect(mem_dc, &fill_rect, bar_fg);
        DeleteObject(bar_fg);
    }

    // Row 3: Previous action
    SelectObject(mem_dc, f_body as *mut _);
    draw_text_rect(
        mem_dc,
        "上次",
        RECT { left: 14, top: 75, right: 54, bottom: 99 },
        rgb(120, 132, 160),
        false,
    );
    draw_text_rect(
        mem_dc,
        &snap.prev_action,
        RECT { left: 56, top: 75, right: w - 14, bottom: 99 },
        rgb(148, 163, 184),
        false,
    );

    // Row 4: Current action (highlighted strip)
    let hl_brush = CreateSolidBrush(rgb(29, 38, 61));
    let hl_pen = CreatePen(PS_SOLID as i32, 1, rgb(65, 84, 132));
    let pb = SelectObject(mem_dc, hl_brush);
    let pp = SelectObject(mem_dc, hl_pen);
    RoundRect(mem_dc, 10, 103, w - 10, 134, 8, 8);
    SelectObject(mem_dc, pb);
    SelectObject(mem_dc, pp);
    DeleteObject(hl_brush);
    DeleteObject(hl_pen);

    draw_text_rect(
        mem_dc,
        "▶ 当前",
        RECT { left: 16, top: 105, right: 70, bottom: 132 },
        status_color,
        false,
    );
    SelectObject(mem_dc, f_title as *mut _);
    draw_text_rect(
        mem_dc,
        &snap.current_action,
        RECT { left: 72, top: 105, right: w - 16, bottom: 132 },
        rgb(248, 250, 252),
        false,
    );

    // Row 5: Upcoming next action
    SelectObject(mem_dc, f_body as *mut _);
    draw_text_rect(
        mem_dc,
        "下次",
        RECT { left: 14, top: 139, right: 54, bottom: 163 },
        rgb(251, 191, 36),
        false,
    );
    draw_text_rect(
        mem_dc,
        &snap.next_action,
        RECT { left: 56, top: 139, right: w - 14, bottom: 163 },
        rgb(203, 213, 225),
        false,
    );

    // Footer: Pressed inputs + click-through status
    let sep_brush = CreateSolidBrush(rgb(36, 42, 60));
    FillRect(
        mem_dc,
        &RECT {
            left: 14,
            top: 168,
            right: w - 14,
            bottom: 169,
        },
        sep_brush,
    );
    DeleteObject(sep_brush);

    SelectObject(mem_dc, f_small as *mut _);
    let pressed_text = if snap.pressed_inputs.is_empty() {
        "按住: 无".to_string()
    } else {
        format!("按住: {}", snap.pressed_inputs.join(" + "))
    };
    draw_text_rect(
        mem_dc,
        &pressed_text,
        RECT { left: 14, top: 171, right: w - 124, bottom: h - 4 },
        if snap.pressed_inputs.is_empty() {
            rgb(148, 163, 184)
        } else {
            rgb(52, 211, 153)
        },
        false,
    );
    draw_text_rect(
        mem_dc,
        if click_through { "穿透: 开" } else { "穿透: 关 (可拖动)" },
        RECT { left: w - 124, top: 171, right: w - 14, bottom: h - 4 },
        if click_through {
            rgb(125, 211, 252)
        } else {
            rgb(251, 191, 36)
        },
        true,
    );

    BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
    SelectObject(mem_dc, old_bmp);
    DeleteObject(mem_bmp);
    DeleteDC(mem_dc);
    EndPaint(hwnd, &ps);
}

unsafe fn apply_hud_config(hwnd: HWND) {
    let (cfg, anchor_changed) = {
        let mut guard = HUD_STATE.lock().unwrap_or_else(|e| e.into_inner());
        let Some(rt) = guard.as_mut() else {
            return;
        };
        let cfg = *rt.config.lock().unwrap_or_else(|e| e.into_inner());
        let changed = rt.last_anchor != cfg.anchor;
        rt.last_anchor = cfg.anchor;
        (cfg, changed)
    };

    let mut ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE) as usize;
    ex_style |= (WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED) as usize;
    if cfg.click_through {
        ex_style |= WS_EX_TRANSPARENT as usize;
    } else {
        ex_style &= !(WS_EX_TRANSPARENT as usize);
    }
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex_style as isize);

    let alpha = (cfg.clamped_opacity() * 255.0).round().clamp(100.0, 255.0) as u8;
    SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);

    if anchor_changed {
        let (x, y) = anchor_position(cfg.anchor);
        SetWindowPos(
            hwnd,
            std::ptr::null_mut(),
            x,
            y,
            HUD_WIDTH,
            HUD_HEIGHT,
            SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED,
        );
    } else {
        SetWindowPos(
            hwnd,
            std::ptr::null_mut(),
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED,
        );
    }

    if cfg.enabled {
        if !HUD_CAPTURE_EXCLUDED.load(Ordering::Relaxed) {
            ensure_excluded_from_capture(hwnd);
        }
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        SetTimer(hwnd, HUD_TIMER_ID, 80, None);
    } else {
        KillTimer(hwnd, HUD_TIMER_ID);
        ShowWindow(hwnd, SW_HIDE);
    }
}

unsafe extern "system" fn hud_wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_ERASEBKGND => 1,
        WM_MOUSEACTIVATE => MA_NOACTIVATE as LRESULT,
        WM_NCHITTEST => {
            let click_through = HUD_STATE
                .lock()
                .ok()
                .and_then(|g| g.as_ref().map(|rt| rt.config.lock().map(|c| c.click_through).unwrap_or(true)))
                .unwrap_or(true);
            if click_through {
                HTTRANSPARENT as LRESULT
            } else {
                HTCAPTION as LRESULT
            }
        }
        WM_TIMER => {
            if wparam == HUD_TIMER_ID {
                windows_sys::Win32::Graphics::Gdi::InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            0
        }
        WM_PAINT => {
            paint_hud(hwnd);
            0
        }
        WM_DESTROY => {
            KillTimer(hwnd, HUD_TIMER_ID);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

pub struct WindowsHudOverlay {
    thread_id: u32,
    config: Arc<Mutex<HudConfig>>,
    hotkeys: Arc<Mutex<GlobalHotkeys>>,
    handle: Option<JoinHandle<()>>,
}

impl WindowsHudOverlay {
    pub fn start(
        controller: Arc<EngineController>,
        hotkeys: Arc<Mutex<GlobalHotkeys>>,
        initial: HudConfig,
    ) -> Self {
        let config = Arc::new(Mutex::new(initial));
        let (ready_tx, ready_rx) = mpsc::channel::<u32>();

        let cfg_ref = Arc::clone(&config);
        let hk_ref = Arc::clone(&hotkeys);

        let handle = thread::Builder::new()
            .name("ac-hud-window".to_string())
            .spawn(move || unsafe {
                let hinstance = GetModuleHandleW(std::ptr::null());
                let class_name = wide("TriggerCraftHudWnd");
                let wc = WNDCLASSW {
                    style: CS_HREDRAW | CS_VREDRAW,
                    lpfnWndProc: Some(hud_wnd_proc),
                    cbClsExtra: 0,
                    cbWndExtra: 0,
                    hInstance: hinstance,
                    hIcon: std::ptr::null_mut(),
                    hCursor: std::ptr::null_mut(),
                    hbrBackground: std::ptr::null_mut(),
                    lpszMenuName: std::ptr::null(),
                    lpszClassName: class_name.as_ptr(),
                };
                RegisterClassW(&wc);

                let init_cfg = *cfg_ref.lock().unwrap_or_else(|e| e.into_inner());
                let (x, y) = anchor_position(init_cfg.anchor);
                let mut ex_style =
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED;
                if init_cfg.click_through {
                    ex_style |= WS_EX_TRANSPARENT;
                }
                let title = wide("TriggerCraft HUD");
                let hwnd = CreateWindowExW(
                    ex_style,
                    class_name.as_ptr(),
                    title.as_ptr(),
                    WS_POPUP,
                    x,
                    y,
                    HUD_WIDTH,
                    HUD_HEIGHT,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    hinstance,
                    std::ptr::null(),
                );

                let font_title = create_font(-15, FW_BOLD as i32);
                let font_body = create_font(-13, FW_SEMIBOLD as i32);
                let font_small = create_font(-12, FW_NORMAL as i32);

                *HUD_STATE.lock().unwrap_or_else(|e| e.into_inner()) = Some(HudRuntime {
                    controller,
                    config: cfg_ref,
                    hotkeys: hk_ref,
                    last_anchor: init_cfg.anchor,
                    font_title,
                    font_body,
                    font_small,
                });

                let tid = GetCurrentThreadId();
                let _ = ready_tx.send(tid);

                if !hwnd.is_null() {
                    HUD_HWND.store(hwnd as isize, Ordering::SeqCst);
                    ensure_excluded_from_capture(hwnd);
                    apply_hud_config(hwnd);
                    let mut msg: MSG = std::mem::zeroed();
                    loop {
                        let ret = GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0);
                        if ret <= 0 {
                            break;
                        }
                        if msg.message == WM_HUD_UPDATE {
                            apply_hud_config(hwnd);
                            windows_sys::Win32::Graphics::Gdi::InvalidateRect(
                                hwnd,
                                std::ptr::null(),
                                0,
                            );
                            continue;
                        }
                        TranslateMessage(&msg);
                        DispatchMessageW(&msg);
                    }
                    DestroyWindow(hwnd);
                    HUD_HWND.store(0, Ordering::SeqCst);
                    HUD_CAPTURE_EXCLUDED.store(false, Ordering::SeqCst);
                }

                if let Some(rt) = HUD_STATE.lock().unwrap_or_else(|e| e.into_inner()).take() {
                    if rt.font_title != 0 {
                        DeleteObject(rt.font_title as *mut _);
                    }
                    if rt.font_body != 0 {
                        DeleteObject(rt.font_body as *mut _);
                    }
                    if rt.font_small != 0 {
                        DeleteObject(rt.font_small as *mut _);
                    }
                }
            })
            .expect("failed to spawn HUD thread");

        let thread_id = ready_rx.recv().unwrap_or(0);
        Self {
            thread_id,
            config,
            hotkeys,
            handle: Some(handle),
        }
    }

    pub fn update_config(&self, updated: HudConfig) {
        *self.config.lock().unwrap_or_else(|e| e.into_inner()) = updated;
        if self.thread_id != 0 {
            unsafe {
                PostThreadMessageW(self.thread_id, WM_HUD_UPDATE, 0, 0);
            }
        }
    }

    pub fn update_hotkeys(&self, updated: GlobalHotkeys) {
        *self.hotkeys.lock().unwrap_or_else(|e| e.into_inner()) = updated;
        if self.thread_id != 0 {
            unsafe {
                PostThreadMessageW(self.thread_id, WM_HUD_UPDATE, 0, 0);
            }
        }
    }
}

impl Drop for WindowsHudOverlay {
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
