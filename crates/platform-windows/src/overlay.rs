use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::{self, JoinHandle};

use autoclicker_core::{OverlayMarker, ScreenRect, VisualOverlayBackend};
use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, POINT, RECT, SIZE, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, CreateFontW, DeleteDC, DeleteObject, DrawTextW,
    GdiFlush, GetDC, ReleaseDC, SelectObject, SetBkMode, SetTextColor, AC_SRC_ALPHA, AC_SRC_OVER,
    ANTIALIASED_QUALITY, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, BLENDFUNCTION, DEFAULT_CHARSET,
    DEFAULT_PITCH, DIB_RGB_COLORS, DT_CALCRECT, DT_LEFT, DT_NOPREFIX, DT_SINGLELINE, DT_VCENTER,
    FF_DONTCARE, FW_SEMIBOLD, HDC, OUT_DEFAULT_PRECIS, TRANSPARENT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW,
    GetSystemMetrics, KillTimer, PostMessageW, PostThreadMessageW, RegisterClassW, SetTimer,
    SetWindowDisplayAffinity, SetWindowPos, ShowWindow, TranslateMessage, UpdateLayeredWindow,
    CS_HREDRAW, CS_VREDRAW, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN,
    SM_YVIRTUALSCREEN, SWP_NOACTIVATE, SWP_SHOWWINDOW, SW_HIDE, ULW_ALPHA, WDA_EXCLUDEFROMCAPTURE,
    WM_APP, WM_DESTROY, WM_QUIT, WM_TIMER, WNDCLASSW, WS_EX_LAYERED, WS_EX_NOACTIVATE,
    WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_EX_TRANSPARENT, WS_POPUP,
};

const WM_OVERLAY_UPDATE: u32 = WM_APP + 11;
const OVERLAY_TIMER_ID: usize = 1;

const fn rgb(r: u8, g: u8, b: u8) -> COLORREF {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(s: &str) -> Vec<u16> {
    OsStr::new(s)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect()
}

struct OverlayPayload {
    markers: Vec<OverlayMarker>,
    ttl_ms: u64,
}

#[derive(Clone)]
struct OverlayShared {
    payload: Arc<Mutex<OverlayPayload>>,
    capture_excluded: Arc<AtomicBool>,
    hwnd: Arc<Mutex<isize>>,
}

static OVERLAY_SHARED: Mutex<Option<OverlayShared>> = Mutex::new(None);

/// Alpha-blends a premultiplied-ready `(r, g, b, a)` color over a BGRA premultiplied pixel.
#[inline]
fn blend_px(buf: &mut [u8], w: i32, h: i32, x: i32, y: i32, r: u8, g: u8, b: u8, a: u8) {
    if x < 0 || y < 0 || x >= w || y >= h || a == 0 {
        return;
    }
    let idx = ((y as usize) * (w as usize) + (x as usize)) * 4;
    let sa = a as u32;
    let inv = 255 - sa;
    let sr = (r as u32 * sa) / 255;
    let sg = (g as u32 * sa) / 255;
    let sb = (b as u32 * sa) / 255;
    buf[idx] = (sb + (buf[idx] as u32 * inv) / 255).min(255) as u8;
    buf[idx + 1] = (sg + (buf[idx + 1] as u32 * inv) / 255).min(255) as u8;
    buf[idx + 2] = (sr + (buf[idx + 2] as u32 * inv) / 255).min(255) as u8;
    buf[idx + 3] = (sa + (buf[idx + 3] as u32 * inv) / 255).min(255) as u8;
}

fn fill_rect_alpha(
    buf: &mut [u8],
    w: i32,
    h: i32,
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
    r: u8,
    g: u8,
    b: u8,
    a: u8,
) {
    let lx = x0.max(0);
    let ly = y0.max(0);
    let rx = x1.min(w);
    let ry = y1.min(h);
    for y in ly..ry {
        for x in lx..rx {
            blend_px(buf, w, h, x, y, r, g, b, a);
        }
    }
}

fn draw_rect_outline(
    buf: &mut [u8],
    w: i32,
    h: i32,
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
    thickness: i32,
    dashed: bool,
    r: u8,
    g: u8,
    b: u8,
    a: u8,
) {
    let t = thickness.max(1);
    let on = |p: i32| !dashed || ((p / 7) % 2 == 0);
    for x in x0..=x1 {
        if on(x - x0) {
            for dy in 0..t {
                blend_px(buf, w, h, x, y0 + dy, r, g, b, a);
                blend_px(buf, w, h, x, y1 - dy, r, g, b, a);
            }
        }
    }
    for y in y0..=y1 {
        if on(y - y0) {
            for dx in 0..t {
                blend_px(buf, w, h, x0 + dx, y, r, g, b, a);
                blend_px(buf, w, h, x1 - dx, y, r, g, b, a);
            }
        }
    }
}

fn draw_ellipse_filled_and_outline(
    buf: &mut [u8],
    w: i32,
    h: i32,
    cx: i32,
    cy: i32,
    rx: i32,
    ry: i32,
    fill_rgba: (u8, u8, u8, u8),
    stroke_rgba: (u8, u8, u8, u8),
) {
    let eff_rx = rx.max(1) as f64;
    let eff_ry = ry.max(1) as f64;
    let pad = 3;
    let x0 = (cx - rx - pad).max(0);
    let x1 = (cx + rx + pad).min(w - 1);
    let y0 = (cy - ry - pad).max(0);
    let y1 = (cy + ry + pad).min(h - 1);

    for y in y0..=y1 {
        let ny = (y - cy) as f64 / eff_ry;
        for x in x0..=x1 {
            let nx = (x - cx) as f64 / eff_rx;
            let d = (nx * nx + ny * ny).sqrt();
            // Approximate pixel distance to ellipse boundary
            let grad_x = nx / eff_rx;
            let grad_y = ny / eff_ry;
            let g_len = (grad_x * grad_x + grad_y * grad_y).sqrt().max(1e-6);
            let dist_px = (d - 1.0) / g_len;
            if dist_px <= -1.2 {
                blend_px(
                    buf,
                    w,
                    h,
                    x,
                    y,
                    fill_rgba.0,
                    fill_rgba.1,
                    fill_rgba.2,
                    fill_rgba.3,
                );
            } else if dist_px.abs() <= 1.2 {
                blend_px(
                    buf,
                    w,
                    h,
                    x,
                    y,
                    stroke_rgba.0,
                    stroke_rgba.1,
                    stroke_rgba.2,
                    stroke_rgba.3,
                );
            }
        }
    }
}

fn draw_crosshair(buf: &mut [u8], w: i32, h: i32, cx: i32, cy: i32) {
    // White halo ring/arms for visibility on any game background
    for d in -11..=11 {
        for off in -1..=1 {
            blend_px(buf, w, h, cx + d, cy + off, 255, 255, 255, 220);
            blend_px(buf, w, h, cx + off, cy + d, 255, 255, 255, 220);
        }
    }
    // Red precision core
    for d in -10..=10 {
        blend_px(buf, w, h, cx + d, cy, 239, 68, 68, 255);
        blend_px(buf, w, h, cx, cy + d, 239, 68, 68, 255);
    }
    draw_ellipse_filled_and_outline(
        buf,
        w,
        h,
        cx,
        cy,
        3,
        3,
        (239, 68, 68, 255),
        (255, 255, 255, 255),
    );
}

unsafe fn draw_label_pill(
    mem_dc: HDC,
    buf: &mut [u8],
    w: i32,
    h: i32,
    anchor_x: i32,
    anchor_y: i32,
    text: &str,
    accent: COLORREF,
) {
    if text.trim().is_empty() {
        return;
    }
    let wtext: Vec<u16> = OsStr::new(text).encode_wide().collect();
    let mut calc = RECT {
        left: 0,
        top: 0,
        right: 420,
        bottom: 24,
    };
    DrawTextW(
        mem_dc,
        wtext.as_ptr(),
        wtext.len() as i32,
        &mut calc,
        DT_CALCRECT | DT_LEFT | DT_SINGLELINE | DT_NOPREFIX,
    );
    let tw = (calc.right - calc.left).clamp(16, 420);
    let th = (calc.bottom - calc.top).clamp(14, 24);
    let pad_x = 6;
    let pad_y = 2;
    let pw = tw + pad_x * 2;
    let ph = th + pad_y * 2;
    let px0 = anchor_x.clamp(2, (w - pw - 2).max(2));
    let py0 = if anchor_y - ph - 3 >= 2 {
        anchor_y - ph - 3
    } else {
        (anchor_y + 4).clamp(2, (h - ph - 2).max(2))
    };
    let px1 = (px0 + pw).min(w);
    let py1 = (py0 + ph).min(h);
    if px1 <= px0 || py1 <= py0 {
        return;
    }

    // Fill opaque dark slate pill so GDI antialiased text renders cleanly over it,
    // then premultiply alpha over the pill rect after GdiFlush().
    for y in py0..py1 {
        for x in px0..px1 {
            let idx = ((y as usize) * (w as usize) + (x as usize)) * 4;
            buf[idx] = 32; // B
            buf[idx + 1] = 20; // G
            buf[idx + 2] = 15; // R
            buf[idx + 3] = 255;
        }
    }

    let mut text_rc = RECT {
        left: px0 + pad_x,
        top: py0 + pad_y,
        right: px1 - pad_x,
        bottom: py1 - pad_y,
    };
    SetTextColor(mem_dc, accent);
    DrawTextW(
        mem_dc,
        wtext.as_ptr(),
        wtext.len() as i32,
        &mut text_rc,
        DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX,
    );
    GdiFlush();

    let pill_alpha: u32 = 228;
    for y in py0..py1 {
        for x in px0..px1 {
            let idx = ((y as usize) * (w as usize) + (x as usize)) * 4;
            buf[idx] = ((buf[idx] as u32 * pill_alpha) / 255) as u8;
            buf[idx + 1] = ((buf[idx + 1] as u32 * pill_alpha) / 255) as u8;
            buf[idx + 2] = ((buf[idx + 2] as u32 * pill_alpha) / 255) as u8;
            buf[idx + 3] = pill_alpha as u8;
        }
    }
}

unsafe fn render_and_present(hwnd: HWND, shared: &OverlayShared) {
    let (markers, ttl_ms) = {
        let g = shared.payload.lock().unwrap_or_else(|e| e.into_inner());
        (g.markers.clone(), g.ttl_ms)
    };

    if markers.is_empty() {
        KillTimer(hwnd, OVERLAY_TIMER_ID);
        ShowWindow(hwnd, SW_HIDE);
        return;
    }

    // Safety guard: never render persistent playback markers if WDA_EXCLUDEFROMCAPTURE failed.
    if ttl_ms == 0 && !shared.capture_excluded.load(Ordering::Relaxed) {
        KillTimer(hwnd, OVERLAY_TIMER_ID);
        ShowWindow(hwnd, SW_HIDE);
        return;
    }

    let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
    let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
    let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN).max(1);
    let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN).max(1);

    SetWindowPos(hwnd, std::ptr::null_mut(), vx, vy, vw, vh, SWP_NOACTIVATE | SWP_SHOWWINDOW);

    let screen_dc = GetDC(std::ptr::null_mut());
    if screen_dc.is_null() {
        return;
    }
    let mem_dc = CreateCompatibleDC(screen_dc);
    if mem_dc.is_null() {
        ReleaseDC(std::ptr::null_mut(), screen_dc);
        return;
    }

    let mut bmi: BITMAPINFO = std::mem::zeroed();
    bmi.bmiHeader = BITMAPINFOHEADER {
        biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
        biWidth: vw,
        biHeight: -vh, // top-down DIB
        biPlanes: 1,
        biBitCount: 32,
        biCompression: BI_RGB,
        biSizeImage: 0,
        biXPelsPerMeter: 0,
        biYPelsPerMeter: 0,
        biClrUsed: 0,
        biClrImportant: 0,
    };

    let mut bits_ptr: *mut std::ffi::c_void = std::ptr::null_mut();
    let hbm = CreateDIBSection(
        mem_dc,
        &bmi,
        DIB_RGB_COLORS,
        &mut bits_ptr,
        std::ptr::null_mut(),
        0,
    );
    if hbm.is_null() || bits_ptr.is_null() {
        DeleteDC(mem_dc);
        ReleaseDC(std::ptr::null_mut(), screen_dc);
        return;
    }

    let old_bmp = SelectObject(mem_dc, hbm);
    let byte_len = (vw as usize) * (vh as usize) * 4;
    let buf = std::slice::from_raw_parts_mut(bits_ptr as *mut u8, byte_len);
    buf.fill(0);

    let face = wide("Microsoft YaHei UI");
    let font = CreateFontW(
        -13,
        0,
        0,
        0,
        FW_SEMIBOLD as i32,
        0,
        0,
        0,
        DEFAULT_CHARSET as u32,
        OUT_DEFAULT_PRECIS as u32,
        0,
        ANTIALIASED_QUALITY as u32,
        (DEFAULT_PITCH | FF_DONTCARE) as u32,
        face.as_ptr(),
    );
    let old_font = SelectObject(mem_dc, font as *mut _);
    SetBkMode(mem_dc, TRANSPARENT as i32);

    // Layer 1: Search ROI (sky blue dashed)
    for m in &markers {
        if let OverlayMarker::SearchRoi { rect, label } = m {
            let x0 = rect.x - vx;
            let y0 = rect.y - vy;
            let x1 = x0 + rect.width as i32 - 1;
            let y1 = y0 + rect.height as i32 - 1;
            draw_rect_outline(buf, vw, vh, x0, y0, x1, y1, 2, true, 56, 189, 248, 225);
            draw_label_pill(mem_dc, buf, vw, vh, x0, y0, label, rgb(125, 211, 252));
        }
    }

    // Layer 2: Match Box (emerald solid + subtle tint)
    for m in &markers {
        if let OverlayMarker::MatchBox { rect, label } = m {
            let x0 = rect.x - vx;
            let y0 = rect.y - vy;
            let x1 = x0 + rect.width as i32 - 1;
            let y1 = y0 + rect.height as i32 - 1;
            fill_rect_alpha(buf, vw, vh, x0, y0, x1 + 1, y1 + 1, 16, 185, 129, 24);
            draw_rect_outline(buf, vw, vh, x0, y0, x1, y1, 2, false, 16, 185, 129, 240);
            draw_label_pill(mem_dc, buf, vw, vh, x0, y0, label, rgb(110, 231, 183));
        }
    }

    // Layer 3: Click Jitter Zone (amber translucent ellipse)
    for m in &markers {
        if let OverlayMarker::ClickZone {
            cx,
            cy,
            rx,
            ry,
            label,
        } = m
        {
            let lx = *cx - vx;
            let ly = *cy - vy;
            let irx = (*rx as i32).max(0);
            let iry = (*ry as i32).max(0);
            if irx == 0 && iry == 0 {
                draw_ellipse_filled_and_outline(
                    buf,
                    vw,
                    vh,
                    lx,
                    ly,
                    6,
                    6,
                    (245, 158, 11, 45),
                    (245, 158, 11, 240),
                );
                draw_label_pill(mem_dc, buf, vw, vh, lx + 10, ly - 8, label, rgb(252, 211, 77));
            } else {
                draw_ellipse_filled_and_outline(
                    buf,
                    vw,
                    vh,
                    lx,
                    ly,
                    irx,
                    iry,
                    (245, 158, 11, 56),
                    (245, 158, 11, 240),
                );
                draw_label_pill(
                    mem_dc,
                    buf,
                    vw,
                    vh,
                    lx - irx,
                    ly + iry + 22,
                    label,
                    rgb(252, 211, 77),
                );
            }
        }
    }

    // Layer 4: Actual Click Point crosshair (red + white core)
    for m in &markers {
        if let OverlayMarker::ClickPoint { x, y, label } = m {
            let lx = *x - vx;
            let ly = *y - vy;
            draw_crosshair(buf, vw, vh, lx, ly);
            draw_label_pill(mem_dc, buf, vw, vh, lx + 14, ly + 8, label, rgb(252, 165, 165));
        }
    }

    GdiFlush();
    let pt_dst = POINT { x: vx, y: vy };
    let pt_src = POINT { x: 0, y: 0 };
    let size = SIZE { cx: vw, cy: vh };
    let blend = BLENDFUNCTION {
        BlendOp: AC_SRC_OVER as u8,
        BlendFlags: 0,
        SourceConstantAlpha: 255,
        AlphaFormat: AC_SRC_ALPHA as u8,
    };
    UpdateLayeredWindow(
        hwnd,
        screen_dc,
        &pt_dst,
        &size,
        mem_dc,
        &pt_src,
        0,
        &blend,
        ULW_ALPHA,
    );

    if ttl_ms > 0 {
        SetTimer(hwnd, OVERLAY_TIMER_ID, ttl_ms.min(60_000) as u32, None);
    } else {
        KillTimer(hwnd, OVERLAY_TIMER_ID);
    }

    SelectObject(mem_dc, old_font);
    DeleteObject(font);
    SelectObject(mem_dc, old_bmp);
    DeleteObject(hbm);
    DeleteDC(mem_dc);
    ReleaseDC(std::ptr::null_mut(), screen_dc);
}

unsafe extern "system" fn overlay_wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_OVERLAY_UPDATE => {
            let shared = OVERLAY_SHARED.lock().ok().and_then(|g| g.clone());
            if let Some(s) = shared {
                render_and_present(hwnd, &s);
            }
            0
        }
        WM_TIMER => {
            if wparam == OVERLAY_TIMER_ID {
                KillTimer(hwnd, OVERLAY_TIMER_ID);
                if let Some(s) = OVERLAY_SHARED.lock().ok().and_then(|g| g.clone()) {
                    let mut g = s.payload.lock().unwrap_or_else(|e| e.into_inner());
                    g.markers.clear();
                    g.ttl_ms = 0;
                }
                ShowWindow(hwnd, SW_HIDE);
            }
            0
        }
        WM_DESTROY => 0,
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

pub struct WindowsVisionOverlay {
    shared: OverlayShared,
    thread_id: u32,
    handle: Option<JoinHandle<()>>,
}

impl WindowsVisionOverlay {
    pub fn start() -> Self {
        let shared = OverlayShared {
            payload: Arc::new(Mutex::new(OverlayPayload {
                markers: Vec::new(),
                ttl_ms: 0,
            })),
            capture_excluded: Arc::new(AtomicBool::new(false)),
            hwnd: Arc::new(Mutex::new(0)),
        };
        *OVERLAY_SHARED.lock().unwrap_or_else(|e| e.into_inner()) = Some(shared.clone());

        let (tx, rx) = mpsc::channel::<u32>();
        let thread_shared = shared.clone();
        let handle = thread::Builder::new()
            .name("ac-vision-overlay".to_string())
            .spawn(move || unsafe {
                let tid = GetCurrentThreadId();
                let hinstance = GetModuleHandleW(std::ptr::null());
                let class_name = wide("TriggerCraftVisionOverlay");
                let wc = WNDCLASSW {
                    style: CS_HREDRAW | CS_VREDRAW,
                    lpfnWndProc: Some(overlay_wnd_proc),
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

                let hwnd = CreateWindowExW(
                    WS_EX_LAYERED
                        | WS_EX_TRANSPARENT
                        | WS_EX_TOPMOST
                        | WS_EX_NOACTIVATE
                        | WS_EX_TOOLWINDOW,
                    class_name.as_ptr(),
                    wide("TriggerCraft Overlay").as_ptr(),
                    WS_POPUP,
                    0,
                    0,
                    1,
                    1,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    hinstance,
                    std::ptr::null(),
                );
                if !hwnd.is_null() {
                    let excluded = SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE) != 0;
                    thread_shared
                        .capture_excluded
                        .store(excluded, Ordering::SeqCst);
                    *thread_shared.hwnd.lock().unwrap_or_else(|e| e.into_inner()) = hwnd as isize;
                }
                let _ = tx.send(tid);

                let mut msg: windows_sys::Win32::UI::WindowsAndMessaging::MSG = std::mem::zeroed();
                while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
                    if msg.message == WM_QUIT {
                        break;
                    }
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }

                if !hwnd.is_null() {
                    KillTimer(hwnd, OVERLAY_TIMER_ID);
                    *thread_shared.hwnd.lock().unwrap_or_else(|e| e.into_inner()) = 0;
                    DestroyWindow(hwnd);
                }
            })
            .expect("spawn overlay thread");

        let thread_id = rx.recv().unwrap_or(0);
        Self {
            shared,
            thread_id,
            handle: Some(handle),
        }
    }

    pub fn notify_update(&self) {
        let raw = *self.shared.hwnd.lock().unwrap_or_else(|e| e.into_inner());
        if raw != 0 {
            unsafe {
                PostMessageW(raw as HWND, WM_OVERLAY_UPDATE, 0, 0);
            }
        }
    }
}

impl VisualOverlayBackend for WindowsVisionOverlay {
    fn set_markers(&self, markers: Vec<OverlayMarker>, ttl_ms: u64) {
        {
            let mut g = self.shared.payload.lock().unwrap_or_else(|e| e.into_inner());
            g.markers = markers;
            g.ttl_ms = ttl_ms;
        }
        self.notify_update();
    }

    fn clear(&self) {
        {
            let mut g = self.shared.payload.lock().unwrap_or_else(|e| e.into_inner());
            g.markers.clear();
            g.ttl_ms = 0;
        }
        self.notify_update();
    }
}

impl Drop for WindowsVisionOverlay {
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

// Keep unused imports guard satisfied cleanly
#[allow(dead_code)]
fn _assert_rect_type(_r: ScreenRect) {}
