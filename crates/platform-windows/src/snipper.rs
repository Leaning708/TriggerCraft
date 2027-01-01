use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::sync::Mutex;

use autoclicker_core::ScreenRect;
use windows_sys::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BeginPaint, BitBlt, CreateCompatibleBitmap, CreateCompatibleDC, CreateFontW, CreatePen,
    CreateSolidBrush, DeleteDC, DeleteObject, DrawTextW, EndPaint, FillRect, InvalidateRect,
    Rectangle, SelectObject, SetBkMode, SetTextColor, CLEARTYPE_QUALITY, DEFAULT_CHARSET,
    DEFAULT_PITCH, DT_LEFT, DT_NOPREFIX, DT_SINGLELINE, DT_VCENTER, FF_DONTCARE, FW_SEMIBOLD,
    OUT_DEFAULT_PRECIS, PAINTSTRUCT, PS_SOLID, SRCCOPY, TRANSPARENT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture, VK_ESCAPE};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetClientRect, GetMessageW,
    LoadCursorW, PostQuitMessage, RegisterClassW, SetLayeredWindowAttributes, ShowWindow,
    TranslateMessage, GetSystemMetrics, CS_HREDRAW, CS_VREDRAW, IDC_CROSS, LWA_ALPHA, MSG,
    SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, SW_SHOW,
    WM_ERASEBKGND, WM_KEYDOWN, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSEMOVE, WM_PAINT, WM_RBUTTONDOWN,
    WNDCLASSW, WS_EX_LAYERED, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP,
};

const fn rgb(r: u8, g: u8, b: u8) -> COLORREF {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

fn wide(s: &str) -> Vec<u16> {
    OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect()
}

struct SnipState {
    origin_x: i32,
    origin_y: i32,
    dragging: bool,
    start_x: i32,
    start_y: i32,
    curr_x: i32,
    curr_y: i32,
    result: Option<ScreenRect>,
}

static SNIP_STATE: Mutex<Option<SnipState>> = Mutex::new(None);

fn current_local_rect(st: &SnipState) -> Option<RECT> {
    if !st.dragging {
        return None;
    }
    Some(RECT {
        left: st.start_x.min(st.curr_x),
        top: st.start_y.min(st.curr_y),
        right: st.start_x.max(st.curr_x),
        bottom: st.start_y.max(st.curr_y),
    })
}

unsafe fn paint_snip(hwnd: HWND) {
    let mut ps: PAINTSTRUCT = std::mem::zeroed();
    let hdc = BeginPaint(hwnd, &mut ps);
    let mut client = RECT {
        left: 0,
        top: 0,
        right: 1,
        bottom: 1,
    };
    GetClientRect(hwnd, &mut client);
    let w = (client.right - client.left).max(1);
    let h = (client.bottom - client.top).max(1);

    let mem_dc = CreateCompatibleDC(hdc);
    let mem_bmp = CreateCompatibleBitmap(hdc, w, h);
    let old_bmp = SelectObject(mem_dc, mem_bmp);
    SetBkMode(mem_dc, TRANSPARENT as i32);

    let bg = CreateSolidBrush(rgb(11, 15, 26));
    FillRect(mem_dc, &client, bg);
    DeleteObject(bg);

    let snapshot = SNIP_STATE.lock().ok().and_then(|g| {
        g.as_ref().map(|st| (current_local_rect(st), st.origin_x, st.origin_y))
    });

    if let Some((Some(sel), ox, oy)) = snapshot {
        let fill = CreateSolidBrush(rgb(56, 189, 248));
        let pen = CreatePen(PS_SOLID as i32, 2, rgb(56, 189, 248));
        let old_b = SelectObject(mem_dc, fill);
        let old_p = SelectObject(mem_dc, pen);
        Rectangle(mem_dc, sel.left, sel.top, sel.right, sel.bottom);
        SelectObject(mem_dc, old_b);
        SelectObject(mem_dc, old_p);
        DeleteObject(fill);
        DeleteObject(pen);

        let rw = (sel.right - sel.left).max(0);
        let rh = (sel.bottom - sel.top).max(0);
        let label = format!("{rw} × {rh} @ ({}, {})", ox + sel.left, oy + sel.top);
        let face = wide("Microsoft YaHei UI");
        let font = CreateFontW(
            -16,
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
            CLEARTYPE_QUALITY as u32,
            (DEFAULT_PITCH | FF_DONTCARE) as u32,
            face.as_ptr(),
        );
        let old_f = SelectObject(mem_dc, font as *mut _);
        let mut txt_rc = RECT {
            left: sel.left + 4,
            top: (sel.top - 26).max(8),
            right: sel.left + 320,
            bottom: (sel.top - 4).max(30),
        };
        SetTextColor(mem_dc, rgb(248, 250, 252));
        let wtext: Vec<u16> = OsStr::new(&label).encode_wide().collect();
        DrawTextW(
            mem_dc,
            wtext.as_ptr(),
            wtext.len() as i32,
            &mut txt_rc,
            DT_LEFT | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX,
        );
        SelectObject(mem_dc, old_f);
        DeleteObject(font);
    }

    BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
    SelectObject(mem_dc, old_bmp);
    DeleteObject(mem_bmp);
    DeleteDC(mem_dc);
    EndPaint(hwnd, &ps);
}

unsafe extern "system" fn snip_wnd_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            paint_snip(hwnd);
            0
        }
        WM_LBUTTONDOWN => {
            let x = (lparam & 0xFFFF) as i16 as i32;
            let y = ((lparam >> 16) & 0xFFFF) as i16 as i32;
            if let Ok(mut g) = SNIP_STATE.lock() {
                if let Some(st) = g.as_mut() {
                    st.dragging = true;
                    st.start_x = x;
                    st.start_y = y;
                    st.curr_x = x;
                    st.curr_y = y;
                }
            }
            SetCapture(hwnd);
            InvalidateRect(hwnd, std::ptr::null(), 0);
            0
        }
        WM_MOUSEMOVE => {
            let x = (lparam & 0xFFFF) as i16 as i32;
            let y = ((lparam >> 16) & 0xFFFF) as i16 as i32;
            let mut should_paint = false;
            if let Ok(mut g) = SNIP_STATE.lock() {
                if let Some(st) = g.as_mut() {
                    if st.dragging {
                        st.curr_x = x;
                        st.curr_y = y;
                        should_paint = true;
                    }
                }
            }
            if should_paint {
                InvalidateRect(hwnd, std::ptr::null(), 0);
            }
            0
        }
        WM_LBUTTONUP => {
            ReleaseCapture();
            if let Ok(mut g) = SNIP_STATE.lock() {
                if let Some(st) = g.as_mut() {
                    if let Some(sel) = current_local_rect(st) {
                        let rw = (sel.right - sel.left).max(0) as u32;
                        let rh = (sel.bottom - sel.top).max(0) as u32;
                        if rw >= 8 && rh >= 8 {
                            st.result = Some(ScreenRect {
                                x: st.origin_x + sel.left,
                                y: st.origin_y + sel.top,
                                width: rw,
                                height: rh,
                            });
                        }
                    }
                }
            }
            DestroyWindow(hwnd);
            PostQuitMessage(0);
            0
        }
        WM_RBUTTONDOWN => {
            DestroyWindow(hwnd);
            PostQuitMessage(0);
            0
        }
        WM_KEYDOWN => {
            if wparam as u16 == VK_ESCAPE {
                DestroyWindow(hwnd);
                PostQuitMessage(0);
            }
            0
        }
        _ => DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

pub fn pick_screen_region() -> Result<Option<ScreenRect>, String> {
    unsafe {
        let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
        let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
        let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN).max(1);
        let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN).max(1);

        *SNIP_STATE.lock().unwrap_or_else(|e| e.into_inner()) = Some(SnipState {
            origin_x: vx,
            origin_y: vy,
            dragging: false,
            start_x: 0,
            start_y: 0,
            curr_x: 0,
            curr_y: 0,
            result: None,
        });

        let hinstance = GetModuleHandleW(std::ptr::null());
        let class_name = wide("TriggerCraftSnipOverlay");
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(snip_wnd_proc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinstance,
            hIcon: std::ptr::null_mut(),
            hCursor: LoadCursorW(std::ptr::null_mut(), IDC_CROSS),
            hbrBackground: std::ptr::null_mut(),
            lpszMenuName: std::ptr::null(),
            lpszClassName: class_name.as_ptr(),
        };
        RegisterClassW(&wc);

        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
            class_name.as_ptr(),
            wide("TriggerCraft Region Picker").as_ptr(),
            WS_POPUP,
            vx,
            vy,
            vw,
            vh,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinstance,
            std::ptr::null(),
        );
        if hwnd.is_null() {
            return Err("创建框选遮罩窗口失败".to_string());
        }

        SetLayeredWindowAttributes(hwnd, 0, 110, LWA_ALPHA);
        ShowWindow(hwnd, SW_SHOW);

        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        let picked = SNIP_STATE
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
            .and_then(|st| st.result);
        Ok(picked)
    }
}
