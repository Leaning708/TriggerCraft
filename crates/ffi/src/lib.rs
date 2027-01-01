mod router;

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Mutex};

use autoclicker_core::{
    ActiveMode, EngineController, GlobalHotkeys, HudConfig, MacroScript, OverlayMarker,
    QuickClickConfig, RecordOptions, ScreenRect,
};
#[cfg(windows)]
use autoclicker_core::AndroidKey;
#[cfg(windows)]
use autoclicker_platform_adb::{AdbToolPaths, ScrcpyConnectOptions};

#[cfg(windows)]
use autoclicker_platform_windows::{
    capture_template_png, get_cursor_pos, is_elevated, pick_screen_region, relaunch_as_admin,
    set_always_on_top, WindowsHotkeyManager, WindowsHudOverlay, WindowsMacroRecorder,
    WindowsSoundFeedback, WindowsTimer, WindowsVisionOverlay,
};
#[cfg(windows)]
use router::{
    global_router, RoutableInputDriver, RoutableSystemPower, RoutableVisualOverlay,
};

pub struct EngineHandle {
    controller: Arc<EngineController>,
    record_vk: Mutex<u32>,
    #[cfg(windows)]
    hotkeys: WindowsHotkeyManager,
    #[cfg(windows)]
    hud: WindowsHudOverlay,
}

fn read_cstr<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr).to_str().ok() }
}

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{}").expect("static json"))
        .into_raw()
}

fn with_handle<F>(ptr: *mut EngineHandle, f: F) -> i32
where
    F: FnOnce(&EngineHandle) -> Result<(), String>,
{
    if ptr.is_null() {
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        let handle = unsafe { &*ptr };
        f(handle)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            let handle = unsafe { &*ptr };
            handle.controller.set_error(Some(err));
            -2
        }
        Err(_) => -99,
    }
}

#[no_mangle]
pub extern "C" fn ac_engine_new() -> *mut EngineHandle {
    let res = catch_unwind(|| {
        #[cfg(windows)]
        {
            let router = global_router();
            let local_overlay = Arc::new(WindowsVisionOverlay::start());
            router.attach_local_overlay(local_overlay);
            let input = Arc::new(RoutableInputDriver {
                router: Arc::clone(&router),
            });
            let sound = Arc::new(WindowsSoundFeedback::new());
            let timer = Arc::new(WindowsTimer::new());
            let recorder = Arc::new(WindowsMacroRecorder::new());
            let vision = router.vision();
            let overlay = Arc::new(RoutableVisualOverlay {
                router: Arc::clone(&router),
            });
            let power = Arc::new(RoutableSystemPower {
                router: Arc::clone(&router),
            });
            let controller = Arc::new(EngineController::with_backends(
                input, sound, timer, recorder, vision, overlay, power,
            ));
            let initial_hotkeys = GlobalHotkeys::default();
            let rec_vk = initial_hotkeys.toggle_record.vk_code;
            let shared_hk = Arc::new(Mutex::new(initial_hotkeys));
            let hotkeys = WindowsHotkeyManager::start(Arc::clone(&controller), initial_hotkeys);
            let hud = WindowsHudOverlay::start(
                Arc::clone(&controller),
                shared_hk,
                HudConfig::default(),
            );
            Box::into_raw(Box::new(EngineHandle {
                controller,
                record_vk: Mutex::new(rec_vk),
                hotkeys,
                hud,
            }))
        }
        #[cfg(not(windows))]
        {
            std::ptr::null_mut()
        }
    });
    res.unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub extern "C" fn ac_engine_free(handle: *mut EngineHandle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            let boxed = Box::from_raw(handle);
            boxed.controller.stop_all();
            drop(boxed);
        }));
    }
}

#[no_mangle]
pub extern "C" fn ac_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[no_mangle]
pub extern "C" fn ac_update_quick_config_json(
    handle: *mut EngineHandle,
    json: *const c_char,
) -> i32 {
    with_handle(handle, |h| {
        let s = read_cstr(json).ok_or_else(|| "无效的配置 JSON 指针".to_string())?;
        let cfg: QuickClickConfig =
            serde_json::from_str(s).map_err(|e| format!("解析快捷连点配置失败: {e}"))?;
        h.controller.update_quick_config(cfg);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_update_active_macro_json(
    handle: *mut EngineHandle,
    json: *const c_char,
) -> i32 {
    with_handle(handle, |h| {
        if json.is_null() {
            h.controller.update_active_macro(None);
            return Ok(());
        }
        let s = read_cstr(json).ok_or_else(|| "无效的宏 JSON 指针".to_string())?;
        if s.trim().is_empty() || s.trim() == "null" {
            h.controller.update_active_macro(None);
            return Ok(());
        }
        let script: MacroScript =
            serde_json::from_str(s).map_err(|e| format!("解析宏脚本失败: {e}"))?;
        h.controller.update_active_macro(Some(script));
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_active_mode(handle: *mut EngineHandle, mode: i32) -> i32 {
    with_handle(handle, |h| {
        let m = match mode {
            0 => ActiveMode::QuickClicker,
            1 => ActiveMode::MacroPlayer,
            _ => return Err("未知的运行模式".to_string()),
        };
        h.controller.set_active_mode(m);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_record_options_json(
    handle: *mut EngineHandle,
    json: *const c_char,
) -> i32 {
    with_handle(handle, |h| {
        let s = read_cstr(json).ok_or_else(|| "无效的录制选项 JSON 指针".to_string())?;
        let opts: RecordOptions =
            serde_json::from_str(s).map_err(|e| format!("解析录制选项失败: {e}"))?;
        h.controller.set_record_options(opts);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_sound_enabled(handle: *mut EngineHandle, enabled: u8) -> i32 {
    with_handle(handle, |h| {
        h.controller.set_sound_enabled(enabled != 0);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_hotkeys_json(handle: *mut EngineHandle, json: *const c_char) -> i32 {
    with_handle(handle, |h| {
        let s = read_cstr(json).ok_or_else(|| "无效的热键 JSON 指针".to_string())?;
        let hk: GlobalHotkeys =
            serde_json::from_str(s).map_err(|e| format!("解析全局热键失败: {e}"))?;
        *h.record_vk.lock().unwrap_or_else(|e| e.into_inner()) = hk.toggle_record.vk_code;
        #[cfg(windows)]
        {
            h.hotkeys.update_hotkeys(hk);
            h.hud.update_hotkeys(hk);
        }
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_hud_config_json(handle: *mut EngineHandle, json: *const c_char) -> i32 {
    with_handle(handle, |h| {
        let s = read_cstr(json).ok_or_else(|| "无效的 HUD 配置 JSON 指针".to_string())?;
        let cfg: HudConfig =
            serde_json::from_str(s).map_err(|e| format!("解析 HUD 配置失败: {e}"))?;
        #[cfg(windows)]
        h.hud.update_config(cfg);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_clear_monitor_logs(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| {
        h.controller.clear_monitor_logs();
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_set_overlay_markers_json(
    handle: *mut EngineHandle,
    markers_json: *const c_char,
    ttl_ms: u64,
) -> i32 {
    with_handle(handle, |h| {
        let s = read_cstr(markers_json).ok_or_else(|| "无效的叠加层标记 JSON 指针".to_string())?;
        let markers: Vec<OverlayMarker> =
            serde_json::from_str(s).map_err(|e| format!("解析叠加层标记失败: {e}"))?;
        h.controller.set_overlay_markers(markers, ttl_ms);
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_clear_overlay(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| {
        h.controller.clear_overlay();
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_start_quick_click(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| h.controller.start_quick_click())
}

#[no_mangle]
pub extern "C" fn ac_start_macro_playback(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| h.controller.start_macro_playback())
}

#[no_mangle]
pub extern "C" fn ac_toggle_active_mode(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| h.controller.toggle_active_mode())
}

#[no_mangle]
pub extern "C" fn ac_start_recording(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| {
        let rec_vk = *h.record_vk.lock().unwrap_or_else(|e| e.into_inner());
        h.controller.start_recording(rec_vk)
    })
}

#[no_mangle]
pub extern "C" fn ac_stop_recording(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| h.controller.stop_recording())
}

#[no_mangle]
pub extern "C" fn ac_stop_all(handle: *mut EngineHandle) -> i32 {
    with_handle(handle, |h| {
        h.controller.stop_all();
        Ok(())
    })
}

#[no_mangle]
pub extern "C" fn ac_get_snapshot_json(handle: *mut EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        let h = unsafe { &*handle };
        #[cfg(windows)]
        let elevated = is_elevated();
        #[cfg(not(windows))]
        let elevated = false;
        #[cfg(windows)]
        let extra_err = h.hotkeys.last_error();
        #[cfg(not(windows))]
        let extra_err = None;
        let snap = h.controller.snapshot(elevated, extra_err);
        serde_json::to_string(&snap).unwrap_or_else(|_| "{}".to_string())
    }));
    match res {
        Ok(json) => into_c_string(json),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn ac_take_recorded_macro_json(handle: *mut EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        let h = unsafe { &*handle };
        h.controller
            .take_recorded_macro()
            .and_then(|script| serde_json::to_string(&script).ok())
    }));
    match res {
        Ok(Some(json)) => into_c_string(json),
        _ => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn ac_get_cursor_pos(out_x: *mut i32, out_y: *mut i32) -> i32 {
    if out_x.is_null() || out_y.is_null() {
        return -1;
    }
    #[cfg(windows)]
    {
        match get_cursor_pos() {
            Ok((x, y)) => {
                unsafe {
                    *out_x = x;
                    *out_y = y;
                }
                0
            }
            Err(_) => -2,
        }
    }
    #[cfg(not(windows))]
    {
        -3
    }
}

#[no_mangle]
pub extern "C" fn ac_is_elevated() -> u8 {
    #[cfg(windows)]
    {
        u8::from(is_elevated())
    }
    #[cfg(not(windows))]
    {
        0
    }
}

#[no_mangle]
pub extern "C" fn ac_relaunch_as_admin() -> i32 {
    #[cfg(windows)]
    {
        match relaunch_as_admin() {
            Ok(()) => 0,
            Err(_) => -1,
        }
    }
    #[cfg(not(windows))]
    {
        -3
    }
}

#[no_mangle]
pub extern "C" fn ac_set_always_on_top(enabled: u8) -> i32 {
    #[cfg(windows)]
    {
        match set_always_on_top(enabled != 0) {
            Ok(()) => 0,
            Err(_) => -1,
        }
    }
    #[cfg(not(windows))]
    {
        -3
    }
}

#[no_mangle]
pub extern "C" fn ac_test_ocr_json(req_json: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| {
        #[derive(serde::Deserialize)]
        struct OcrReq {
            text: String,
            #[serde(default)]
            region: Option<ScreenRect>,
        }
        let s = read_cstr(req_json).ok_or_else(|| "无效的 OCR 请求指针".to_string())?;
        let req: OcrReq =
            serde_json::from_str(s).map_err(|e| format!("解析 OCR 请求失败: {e}"))?;
        #[cfg(windows)]
        {
            global_router().vision().find_text(&req.text, req.region)
        }
        #[cfg(not(windows))]
        {
            let _ = req;
            Err("当前平台暂不支持 OCR".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(result)) => serde_json::json!({ "ok": true, "result": result }),
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "OCR 执行异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_pick_screen_region_json() -> *mut c_char {
    let res = catch_unwind(|| {
        #[cfg(windows)]
        {
            pick_screen_region().ok().flatten()
        }
        #[cfg(not(windows))]
        {
            Option::<ScreenRect>::None
        }
    });
    match res {
        Ok(Some(rect)) => {
            if let Ok(json) = serde_json::to_string(&rect) {
                into_c_string(json)
            } else {
                std::ptr::null_mut()
            }
        }
        _ => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn ac_capture_template_png_json(save_path: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| {
        let p = read_cstr(save_path).ok_or_else(|| "无效的模板路径指针".to_string())?;
        #[cfg(windows)]
        {
            capture_template_png(p).map(|opt| (p.to_string(), opt))
        }
        #[cfg(not(windows))]
        {
            let _ = p;
            Err("当前平台暂不支持截图采集模板".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok((path, Some(rect)))) => serde_json::json!({
            "ok": true,
            "path": path,
            "rect": rect
        }),
        Ok(Ok((_, None))) => serde_json::json!({
            "ok": true,
            "cancelled": true
        }),
        Ok(Err(err)) => serde_json::json!({
            "ok": false,
            "error": err
        }),
        Err(_) => serde_json::json!({
            "ok": false,
            "error": "模板截图采集异常"
        }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_test_image_match_json(req_json: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| {
        #[derive(serde::Deserialize)]
        struct ImgReq {
            template_path: String,
            #[serde(default)]
            region: Option<ScreenRect>,
            #[serde(default = "default_img_threshold")]
            threshold: f32,
        }
        fn default_img_threshold() -> f32 {
            0.85
        }
        let s = read_cstr(req_json).ok_or_else(|| "无效的图像匹配请求指针".to_string())?;
        let req: ImgReq =
            serde_json::from_str(s).map_err(|e| format!("解析图像匹配请求失败: {e}"))?;
        #[cfg(windows)]
        {
            global_router()
                .vision()
                .find_image(&req.template_path, req.region, req.threshold)
        }
        #[cfg(not(windows))]
        {
            let _ = req;
            Err("当前平台暂不支持图像模板匹配".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(result)) => serde_json::json!({ "ok": true, "result": result }),
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "图像匹配执行异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_set_tool_paths_json(req_json: *const c_char) -> i32 {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        #[cfg(windows)]
        {
            let s = read_cstr(req_json).ok_or_else(|| "无效的工具路径 JSON 指针".to_string())?;
            let paths: AdbToolPaths =
                serde_json::from_str(s).map_err(|e| format!("解析工具路径失败: {e}"))?;
            global_router().set_tool_paths(paths);
            Ok(())
        }
        #[cfg(not(windows))]
        {
            let _ = req_json;
            Ok(())
        }
    }));
    match res {
        Ok(Ok(())) => 0,
        _ => -1,
    }
}

#[no_mangle]
pub extern "C" fn ac_adb_set_saved_addrs_json(req_json: *const c_char) -> i32 {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        #[cfg(windows)]
        {
            let s = read_cstr(req_json).ok_or_else(|| "无效的已保存设备列表指针".to_string())?;
            let addrs: Vec<String> =
                serde_json::from_str(s).map_err(|e| format!("解析已保存设备列表失败: {e}"))?;
            global_router().set_saved_addrs(addrs);
            Ok(())
        }
        #[cfg(not(windows))]
        {
            let _ = req_json;
            Ok(())
        }
    }));
    match res {
        Ok(Ok(())) => 0,
        _ => -1,
    }
}

#[no_mangle]
pub extern "C" fn ac_adb_list_devices_json() -> *mut c_char {
    let res = catch_unwind(|| -> Result<serde_json::Value, String> {
        #[cfg(windows)]
        {
            let devices = global_router().list_adb_devices()?;
            let has_pairing_key = autoclicker_platform_adb::has_saved_pairing_key();
            Ok(serde_json::json!({
                "ok": true,
                "devices": devices,
                "has_pairing_key": has_pairing_key
            }))
        }
        #[cfg(not(windows))]
        {
            Err("当前平台暂不支持 ADB".to_string())
        }
    });
    let payload = match res {
        Ok(Ok(v)) => v,
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err, "devices": [] }),
        Err(_) => serde_json::json!({ "ok": false, "error": "枚举 ADB 设备异常", "devices": [] }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_connect_tcp_json(addr: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<String, String> {
        #[cfg(windows)]
        {
            let s = read_cstr(addr).ok_or_else(|| "无效的地址指针".to_string())?;
            global_router().connect_adb_tcp(s)
        }
        #[cfg(not(windows))]
        {
            let _ = addr;
            Err("当前平台暂不支持 ADB".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(msg)) => serde_json::json!({ "ok": true, "message": msg }),
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "连接 ADB TCP 异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_pair_tcp_json(
    addr: *const c_char,
    code: *const c_char,
) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<String, String> {
        #[cfg(windows)]
        {
            let a = read_cstr(addr).ok_or_else(|| "无效的配对地址指针".to_string())?;
            let c = read_cstr(code).ok_or_else(|| "无效的配对码指针".to_string())?;
            global_router().pair_adb_tcp(a, c)
        }
        #[cfg(not(windows))]
        {
            let _ = (addr, code);
            Err("当前平台暂不支持 ADB".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(msg)) => serde_json::json!({ "ok": true, "message": msg }),
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "ADB 无线配对异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_enable_tcpip_json(serial: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<String, String> {
        #[cfg(windows)]
        {
            let s = read_cstr(serial).ok_or_else(|| "无效的设备序列号指针".to_string())?;
            global_router().enable_tcpip_5555(s)
        }
        #[cfg(not(windows))]
        {
            let _ = serial;
            Err("当前平台暂不支持 ADB".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(address)) => serde_json::json!({ "ok": true, "address": address }),
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "固定 5555 端口异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_select_target_json(req_json: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<serde_json::Value, String> {
        #[cfg(windows)]
        {
            #[derive(serde::Deserialize)]
            struct TargetReq {
                mode: String,
                #[serde(default)]
                serial: String,
                #[serde(default)]
                max_size: u32,
                #[serde(default = "default_fps")]
                max_fps: u32,
                #[serde(default = "default_br")]
                bit_rate: u32,
                #[serde(default = "default_true")]
                stay_awake: bool,
                #[serde(default)]
                turn_screen_off: bool,
            }
            fn default_fps() -> u32 {
                30
            }
            fn default_br() -> u32 {
                4_000_000
            }
            fn default_true() -> bool {
                true
            }
            let s = read_cstr(req_json).ok_or_else(|| "无效的设备切换请求".to_string())?;
            let req: TargetReq =
                serde_json::from_str(s).map_err(|e| format!("解析设备切换请求失败: {e}"))?;
            let router = global_router();
            let status = if req.mode == "adb" {
                router.select_adb(&ScrcpyConnectOptions {
                    serial: req.serial,
                    max_size: req.max_size,
                    max_fps: req.max_fps,
                    bit_rate: req.bit_rate,
                    stay_awake: req.stay_awake,
                    turn_screen_off: req.turn_screen_off,
                })?
            } else {
                router.select_local();
                router.status()
            };
            Ok(serde_json::json!({ "ok": true, "status": status }))
        }
        #[cfg(not(windows))]
        {
            let _ = req_json;
            Err("当前平台暂不支持设备切换".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(v)) => v,
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "切换目标设备异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_adb_status_json() -> *mut c_char {
    let res = catch_unwind(|| {
        #[cfg(windows)]
        {
            serde_json::to_string(&global_router().status()).unwrap_or_else(|_| "{}".to_string())
        }
        #[cfg(not(windows))]
        {
            r#"{"is_adb":false,"connected":true}"#.to_string()
        }
    });
    match res {
        Ok(json) => into_c_string(json),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn ac_adb_set_display_power(on: u8) -> i32 {
    let res = catch_unwind(|| -> Result<(), String> {
        #[cfg(windows)]
        {
            let session = global_router()
                .active_session()
                .ok_or_else(|| "当前未连接 ADB 真机".to_string())?;
            session.set_display_power(on != 0)
        }
        #[cfg(not(windows))]
        {
            let _ = on;
            Err("当前平台暂不支持".to_string())
        }
    });
    match res {
        Ok(Ok(())) => 0,
        _ => -1,
    }
}

#[no_mangle]
pub extern "C" fn ac_adb_send_android_key(key_name: *const c_char) -> i32 {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        #[cfg(windows)]
        {
            let s = read_cstr(key_name).ok_or_else(|| "无效的按键名称".to_string())?;
            let key = match s {
                "back" => AndroidKey::Back,
                "home" => AndroidKey::Home,
                "app_switch" => AndroidKey::AppSwitch,
                "power" => AndroidKey::Power,
                "volume_up" => AndroidKey::VolumeUp,
                "volume_down" => AndroidKey::VolumeDown,
                "screen_off" => AndroidKey::ScreenOff,
                "screen_on" => AndroidKey::ScreenOn,
                _ => return Err(format!("未知安卓按键: {s}")),
            };
            let session = global_router()
                .active_session()
                .ok_or_else(|| "当前未连接 ADB 真机".to_string())?;
            session.send_android_key(key)
        }
        #[cfg(not(windows))]
        {
            let _ = key_name;
            Err("当前平台暂不支持".to_string())
        }
    }));
    match res {
        Ok(Ok(())) => 0,
        _ => -1,
    }
}

#[no_mangle]
pub extern "C" fn ac_adb_touch_event(action: u8, x: i32, y: i32) -> i32 {
    let res = catch_unwind(|| -> Result<(), String> {
        #[cfg(windows)]
        {
            let session = global_router()
                .active_session()
                .ok_or_else(|| "当前未连接 ADB 真机".to_string())?;
            match action {
                0 => session.touch_down(x, y),
                2 => session.touch_move(x, y),
                1 => session.touch_up(Some((x, y))),
                _ => Err("未知触控动作".to_string()),
            }
        }
        #[cfg(not(windows))]
        {
            let _ = (action, x, y);
            Err("当前平台暂不支持".to_string())
        }
    });
    match res {
        Ok(Ok(())) => 0,
        _ => -1,
    }
}

/// Copies the latest decoded RGBA8 phone frame if `frame.seq != last_seq`.
/// Return codes:
/// - `1`: copied new frame
/// - `0`: no new frame
/// - `2`: buffer too small (`out_w`/`out_h`/`out_seq` still populated)
/// - `-1`: no active ADB session or invalid args
#[no_mangle]
pub extern "C" fn ac_adb_copy_latest_frame(
    out_buf: *mut u8,
    buf_cap: usize,
    last_seq: u64,
    out_seq: *mut u64,
    out_w: *mut u32,
    out_h: *mut u32,
) -> i32 {
    let res = catch_unwind(AssertUnwindSafe(|| {
        #[cfg(windows)]
        {
            if out_seq.is_null() || out_w.is_null() || out_h.is_null() {
                return -1;
            }
            let Some(session) = global_router().active_session() else {
                return -1;
            };
            let Some(frame) = session.latest_frame() else {
                return 0;
            };
            unsafe {
                *out_seq = frame.seq;
                *out_w = frame.width;
                *out_h = frame.height;
            }
            if frame.seq == last_seq {
                return 0;
            }
            let needed = frame.rgba.len();
            if out_buf.is_null() || buf_cap < needed {
                return 2;
            }
            unsafe {
                std::ptr::copy_nonoverlapping(frame.rgba.as_ptr(), out_buf, needed);
            }
            1
        }
        #[cfg(not(windows))]
        {
            let _ = (out_buf, buf_cap, last_seq, out_seq, out_w, out_h);
            -1
        }
    }));
    res.unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn ac_adb_save_frame_crop_png_json(req_json: *const c_char) -> *mut c_char {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<serde_json::Value, String> {
        #[cfg(windows)]
        {
            #[derive(serde::Deserialize)]
            struct CropReq {
                save_path: String,
                rect: ScreenRect,
            }
            let s = read_cstr(req_json).ok_or_else(|| "无效的裁剪请求指针".to_string())?;
            let req: CropReq =
                serde_json::from_str(s).map_err(|e| format!("解析裁剪请求失败: {e}"))?;
            let session = global_router()
                .active_session()
                .ok_or_else(|| "当前未连接 ADB 真机".to_string())?;
            let clamped = session.save_crop_png(req.rect, &req.save_path)?;
            Ok(serde_json::json!({
                "ok": true,
                "path": req.save_path,
                "rect": clamped
            }))
        }
        #[cfg(not(windows))]
        {
            let _ = req_json;
            Err("当前平台暂不支持".to_string())
        }
    }));
    let payload = match res {
        Ok(Ok(v)) => v,
        Ok(Err(err)) => serde_json::json!({ "ok": false, "error": err }),
        Err(_) => serde_json::json!({ "ok": false, "error": "裁剪设备画面异常" }),
    };
    into_c_string(payload.to_string())
}

#[no_mangle]
pub extern "C" fn ac_get_active_overlay_markers_json() -> *mut c_char {
    let res = catch_unwind(|| {
        #[cfg(windows)]
        {
            let markers = global_router().current_adb_markers();
            serde_json::to_string(&markers).unwrap_or_else(|_| "[]".to_string())
        }
        #[cfg(not(windows))]
        {
            "[]".to_string()
        }
    });
    match res {
        Ok(json) => into_c_string(json),
        Err(_) => into_c_string("[]".to_string()),
    }
}
