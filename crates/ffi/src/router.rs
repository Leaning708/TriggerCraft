#[cfg(windows)]
use std::sync::{Arc, Mutex, OnceLock, RwLock};
#[cfg(windows)]
use std::time::{Duration, Instant};

#[cfg(windows)]
use autoclicker_core::{
    AndroidKey, InputDriver, KeyCode, MouseButton, OverlayMarker, ScreenRect, SystemPowerAction,
    SystemPowerBackend, VisionBackend, VisualOverlayBackend,
};
#[cfg(windows)]
use autoclicker_platform_adb::{
    connect_tcp, enable_tcpip_5555, list_devices_with_saved, pair_tcp, AdbDeviceInfo,
    AdbToolPaths, ScrcpyConnectOptions, ScrcpySession,
};
#[cfg(windows)]
use autoclicker_platform_windows::{
    CapturedImage, ScreenCapturer, WindowsGdiCapturer, WindowsInputDriver,
    WindowsSystemPowerBackend, WindowsVisionBackend, WindowsVisionOverlay,
};
#[cfg(windows)]
use serde::Serialize;

#[cfg(windows)]
#[derive(Clone)]
pub enum ActiveTarget {
    Local,
    Adb {
        #[allow(dead_code)]
        serial: String,
        session: Arc<ScrcpySession>,
    },
}

#[cfg(windows)]
struct AdbOverlayState {
    markers: Vec<OverlayMarker>,
    expires_at: Option<Instant>,
}

#[cfg(windows)]
#[derive(Debug, Clone, Serialize)]
pub struct DeviceStatusPayload {
    pub is_adb: bool,
    pub serial: String,
    pub device_name: String,
    pub connected: bool,
    pub video_width: u32,
    pub video_height: u32,
    pub screen_off: bool,
    pub frame_seq: u64,
    pub adb_path: String,
    pub server_path: String,
    pub last_error: Option<String>,
}

#[cfg(windows)]
pub struct DeviceRouter {
    target: RwLock<ActiveTarget>,
    tool_paths: RwLock<AdbToolPaths>,
    saved_addrs: RwLock<Vec<String>>,
    local_input: WindowsInputDriver,
    local_power: WindowsSystemPowerBackend,
    local_capturer: WindowsGdiCapturer,
    local_overlay: Mutex<Option<Arc<WindowsVisionOverlay>>>,
    adb_overlay: Mutex<AdbOverlayState>,
    last_error: Mutex<Option<String>>,
}

#[cfg(windows)]
pub fn global_router() -> Arc<DeviceRouter> {
    static ROUTER: OnceLock<Arc<DeviceRouter>> = OnceLock::new();
    Arc::clone(ROUTER.get_or_init(|| {
        Arc::new(DeviceRouter {
            target: RwLock::new(ActiveTarget::Local),
            tool_paths: RwLock::new(AdbToolPaths::default()),
            saved_addrs: RwLock::new(Vec::new()),
            local_input: WindowsInputDriver::new(),
            local_power: WindowsSystemPowerBackend::new(),
            local_capturer: WindowsGdiCapturer,
            local_overlay: Mutex::new(None),
            adb_overlay: Mutex::new(AdbOverlayState {
                markers: Vec::new(),
                expires_at: None,
            }),
            last_error: Mutex::new(None),
        })
    }))
}

#[cfg(windows)]
impl DeviceRouter {
    pub fn attach_local_overlay(&self, overlay: Arc<WindowsVisionOverlay>) {
        *self.local_overlay.lock().unwrap_or_else(|e| e.into_inner()) = Some(overlay);
    }

    pub fn set_tool_paths(&self, paths: AdbToolPaths) {
        *self.tool_paths.write().unwrap_or_else(|e| e.into_inner()) = paths;
    }

    pub fn set_saved_addrs(&self, addrs: Vec<String>) {
        *self.saved_addrs.write().unwrap_or_else(|e| e.into_inner()) = addrs;
    }

    fn tool_paths(&self) -> AdbToolPaths {
        self.tool_paths
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    pub fn list_adb_devices(&self) -> Result<Vec<AdbDeviceInfo>, String> {
        let adb = self.tool_paths().resolve_adb()?;
        let saved = self
            .saved_addrs
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        list_devices_with_saved(&adb, &saved)
    }

    pub fn connect_adb_tcp(&self, addr: &str) -> Result<String, String> {
        let adb = self.tool_paths().resolve_adb()?;
        connect_tcp(&adb, addr)
    }

    pub fn pair_adb_tcp(&self, addr: &str, code: &str) -> Result<String, String> {
        let adb = self.tool_paths().resolve_adb()?;
        pair_tcp(&adb, addr, code)
    }

    pub fn enable_tcpip_5555(&self, serial: &str) -> Result<String, String> {
        let adb = self.tool_paths().resolve_adb()?;
        let active_is_same = self
            .active_session()
            .map(|s| s.serial() == serial.trim())
            .unwrap_or(false);
        if active_is_same {
            self.select_local();
        }
        enable_tcpip_5555(&adb, serial)
    }

    pub fn active_session(&self) -> Option<Arc<ScrcpySession>> {
        match &*self.target.read().unwrap_or_else(|e| e.into_inner()) {
            ActiveTarget::Local => None,
            ActiveTarget::Adb { session, .. } => Some(Arc::clone(session)),
        }
    }

    pub fn select_local(&self) {
        let prev = {
            let mut g = self.target.write().unwrap_or_else(|e| e.into_inner());
            std::mem::replace(&mut *g, ActiveTarget::Local)
        };
        if let ActiveTarget::Adb { session, .. } = prev {
            session.stop();
        }
        self.clear_adb_overlay();
        *self.last_error.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }

    pub fn select_adb(&self, opts: &ScrcpyConnectOptions) -> Result<DeviceStatusPayload, String> {
        let paths = self.tool_paths();
        let adb = paths.resolve_adb()?;
        let server = paths.resolve_server()?;

        // Stop previous session first if reconnecting to free abstract socket / port cleanly.
        self.select_local();

        match ScrcpySession::connect(&adb, &server, opts) {
            Ok(session) => {
                *self.target.write().unwrap_or_else(|e| e.into_inner()) = ActiveTarget::Adb {
                    serial: opts.serial.trim().to_string(),
                    session,
                };
                *self.last_error.lock().unwrap_or_else(|e| e.into_inner()) = None;
                Ok(self.status())
            }
            Err(err) => {
                *self.last_error.lock().unwrap_or_else(|e| e.into_inner()) = Some(err.clone());
                Err(err)
            }
        }
    }

    pub fn status(&self) -> DeviceStatusPayload {
        let paths = self.tool_paths();
        let adb_path = paths
            .resolve_adb()
            .ok()
            .map(|p| p.display().to_string())
            .unwrap_or_default();
        let server_path = paths
            .resolve_server()
            .ok()
            .map(|p| p.display().to_string())
            .unwrap_or_default();
        let router_err = self
            .last_error
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();

        match &*self.target.read().unwrap_or_else(|e| e.into_inner()) {
            ActiveTarget::Local => DeviceStatusPayload {
                is_adb: false,
                serial: String::new(),
                device_name: "本机 (Windows)".to_string(),
                connected: true,
                video_width: 0,
                video_height: 0,
                screen_off: false,
                frame_seq: 0,
                adb_path,
                server_path,
                last_error: router_err,
            },
            ActiveTarget::Adb { session, .. } => {
                let st = session.status();
                DeviceStatusPayload {
                    is_adb: true,
                    serial: st.serial,
                    device_name: st.device_name,
                    connected: st.connected,
                    video_width: st.video_width,
                    video_height: st.video_height,
                    screen_off: st.screen_off,
                    frame_seq: st.frame_seq,
                    adb_path,
                    server_path,
                    last_error: st.last_error.or(router_err),
                }
            }
        }
    }

    pub fn set_adb_overlay(&self, markers: Vec<OverlayMarker>, ttl_ms: u64) {
        let expires_at = if ttl_ms > 0 {
            Some(Instant::now() + Duration::from_millis(ttl_ms))
        } else {
            None
        };
        let mut g = self.adb_overlay.lock().unwrap_or_else(|e| e.into_inner());
        g.markers = markers;
        g.expires_at = expires_at;
    }

    pub fn clear_adb_overlay(&self) {
        let mut g = self.adb_overlay.lock().unwrap_or_else(|e| e.into_inner());
        g.markers.clear();
        g.expires_at = None;
    }

    pub fn current_adb_markers(&self) -> Vec<OverlayMarker> {
        let mut g = self.adb_overlay.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(exp) = g.expires_at {
            if Instant::now() >= exp {
                g.markers.clear();
                g.expires_at = None;
            }
        }
        g.markers.clone()
    }

    pub fn vision(&self) -> Arc<dyn VisionBackend> {
        Arc::new(WindowsVisionBackend::with_capturer(Arc::new(
            RoutableScreenCapturer {
                router: global_router(),
            },
        )))
    }
}

#[cfg(windows)]
pub struct RoutableInputDriver {
    pub router: Arc<DeviceRouter>,
}

#[cfg(windows)]
impl InputDriver for RoutableInputDriver {
    fn cursor_pos(&self) -> Option<(i32, i32)> {
        if self.router.active_session().is_some() {
            None
        } else {
            self.router.local_input.cursor_pos()
        }
    }

    fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            session.touch_move(x, y)
        } else {
            self.router.local_input.mouse_move(x, y)
        }
    }

    fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            let (x, y) = pos.ok_or_else(|| {
                "ADB 真机模式需要指定点击坐标（不支持「跟随当前鼠标」）".to_string()
            })?;
            session.touch_down(x, y)
        } else {
            self.router.local_input.mouse_down(button, pos)
        }
    }

    fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            session.touch_up(pos)
        } else {
            self.router.local_input.mouse_up(button, pos)
        }
    }

    fn mouse_wheel(&self, delta: i32) -> Result<(), String> {
        if self.router.active_session().is_some() {
            Err("ADB 真机模式暂不支持滚轮步骤，请改用「滑动屏幕 (Swipe)」".to_string())
        } else {
            self.router.local_input.mouse_wheel(delta)
        }
    }

    fn key_down(&self, key: KeyCode) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            session.key_down(key)
        } else {
            self.router.local_input.key_down(key)
        }
    }

    fn key_up(&self, key: KeyCode) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            session.key_up(key)
        } else {
            self.router.local_input.key_up(key)
        }
    }

    fn send_android_key(&self, key: AndroidKey) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            session.send_android_key(key)
        } else {
            Err("当前目标为本机 (Windows)，不支持安卓按键/息屏指令".to_string())
        }
    }
}

#[cfg(windows)]
pub struct RoutableScreenCapturer {
    pub router: Arc<DeviceRouter>,
}

#[cfg(windows)]
impl ScreenCapturer for RoutableScreenCapturer {
    fn capture_bgra(&self, region: Option<ScreenRect>) -> Result<CapturedImage, String> {
        if let Some(session) = self.router.active_session() {
            let (ox, oy, w, h, bgra) = session.capture_bgra_region(region)?;
            Ok(CapturedImage {
                origin_x: ox,
                origin_y: oy,
                width: w,
                height: h,
                bgra,
            })
        } else {
            self.router.local_capturer.capture_bgra(region)
        }
    }
}

#[cfg(windows)]
pub struct RoutableVisualOverlay {
    pub router: Arc<DeviceRouter>,
}

#[cfg(windows)]
impl VisualOverlayBackend for RoutableVisualOverlay {
    fn set_markers(&self, markers: Vec<OverlayMarker>, ttl_ms: u64) {
        if self.router.active_session().is_some() {
            self.router.set_adb_overlay(markers, ttl_ms);
        } else if let Some(ov) = self
            .router
            .local_overlay
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            ov.set_markers(markers, ttl_ms);
        }
    }

    fn clear(&self) {
        self.router.clear_adb_overlay();
        if let Some(ov) = self
            .router
            .local_overlay
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            ov.clear();
        }
    }
}

#[cfg(windows)]
pub struct RoutableSystemPower {
    pub router: Arc<DeviceRouter>,
}

#[cfg(windows)]
impl SystemPowerBackend for RoutableSystemPower {
    fn execute(&self, action: SystemPowerAction, force: bool) -> Result<(), String> {
        if let Some(session) = self.router.active_session() {
            match action {
                SystemPowerAction::Lock => session.adb_sleep_device(),
                SystemPowerAction::Sleep | SystemPowerAction::Hibernate => {
                    session.set_display_power(false)
                }
                SystemPowerAction::Shutdown => session.adb_shutdown_device(),
            }
        } else {
            self.router.local_power.execute(action, force)
        }
    }
}
