use std::fs::{self, File};
use std::io::{BufWriter, Read, Write};
use std::net::{Shutdown, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use autoclicker_core::{AndroidKey, KeyCode, ScreenRect};
use openh264::decoder::Decoder;
use openh264::formats::YUVSource;
use serde::{Deserialize, Serialize};

use crate::adb::{adb_command, forward_port, push_file, remove_forward, shell_command};
use crate::protocol::{
    encode_inject_keycode, encode_inject_touch, encode_set_display_power, map_android_key,
    map_key_code_to_android, parse_frame_meta, parse_video_header, AndroidCommand,
    AKEY_EVENT_ACTION_DOWN, AKEY_EVENT_ACTION_UP, AMOTION_EVENT_ACTION_DOWN,
    AMOTION_EVENT_ACTION_MOVE, AMOTION_EVENT_ACTION_UP, CODEC_ID_H264,
    SC_POINTER_ID_GENERIC_FINGER, SCRCPY_SERVER_VERSION,
};

const REMOTE_SERVER_PATH: &str = "/data/local/tmp/scrcpy-server.jar";
const MAX_PACKET_SIZE: usize = 16 * 1024 * 1024;

#[derive(Debug, Clone)]
pub struct DecodedFrame {
    pub seq: u64,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScrcpyConnectOptions {
    pub serial: String,
    #[serde(default)]
    pub max_size: u32,
    #[serde(default = "default_max_fps")]
    pub max_fps: u32,
    #[serde(default = "default_bit_rate")]
    pub bit_rate: u32,
    #[serde(default = "default_true")]
    pub stay_awake: bool,
    #[serde(default)]
    pub turn_screen_off: bool,
}

fn default_max_fps() -> u32 {
    30
}

fn default_bit_rate() -> u32 {
    4_000_000
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScrcpySessionStatus {
    pub serial: String,
    pub device_name: String,
    pub connected: bool,
    pub video_width: u32,
    pub video_height: u32,
    pub screen_off: bool,
    pub frame_seq: u64,
    pub last_error: Option<String>,
}

struct TouchState {
    is_down: bool,
    last_x: i32,
    last_y: i32,
}

pub struct ScrcpySession {
    serial: String,
    device_name: String,
    adb_path: PathBuf,
    local_port: u16,
    stop_flag: Arc<AtomicBool>,
    connected: Arc<AtomicBool>,
    screen_off: AtomicBool,
    video_width: Arc<AtomicU32>,
    video_height: Arc<AtomicU32>,
    frame_seq: Arc<AtomicU64>,
    latest_frame: Arc<RwLock<Option<Arc<DecodedFrame>>>>,
    last_error: Arc<Mutex<Option<String>>>,
    control_writer: Mutex<Option<TcpStream>>,
    video_shutdown: Mutex<Option<TcpStream>>,
    touch_state: Mutex<TouchState>,
    server_child: Mutex<Option<Child>>,
    video_thread: Mutex<Option<JoinHandle<()>>>,
    drain_thread: Mutex<Option<JoinHandle<()>>>,
    cleaned_up: AtomicBool,
}

fn pick_ephemeral_port() -> Result<u16, String> {
    let listener = TcpListener::bind("127.0.0.1:0")
        .map_err(|e| format!("无法分配本地转发端口: {e}"))?;
    let port = listener
        .local_addr()
        .map_err(|e| format!("读取本地端口失败: {e}"))?
        .port();
    drop(listener);
    Ok(port)
}

fn generate_scid() -> u32 {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(1);
    let pid = std::process::id();
    (nanos ^ pid.wrapping_mul(2_654_435_761)) & 0x7FFF_FFFF
}

fn read_device_meta(stream: &mut TcpStream) -> Result<String, String> {
    let mut name_buf = [0u8; 64];
    stream
        .read_exact(&mut name_buf)
        .map_err(|e| format!("读取设备名称失败: {e}"))?;
    let end = name_buf.iter().position(|&b| b == 0).unwrap_or(name_buf.len());
    let name = String::from_utf8_lossy(&name_buf[..end]).trim().to_string();
    Ok(if name.is_empty() {
        "Android Device".to_string()
    } else {
        name
    })
}

fn decode_with_cache(
    decoder: &mut Decoder,
    config_cache: &mut Vec<u8>,
    is_config: bool,
    payload: &[u8],
) -> Result<Option<(u32, u32, Vec<u8>)>, String> {
    if is_config {
        config_cache.clear();
        config_cache.extend_from_slice(payload);
        let _ = decoder.decode(payload);
        return Ok(None);
    }

    let direct = decoder.decode(payload);
    let yuv_opt = match direct {
        Ok(Some(yuv)) => Some(yuv),
        Ok(None) if !config_cache.is_empty() => {
            let mut combined = Vec::with_capacity(config_cache.len() + payload.len());
            combined.extend_from_slice(config_cache);
            combined.extend_from_slice(payload);
            decoder.decode(&combined).ok().flatten()
        }
        Err(_) if !config_cache.is_empty() => {
            let mut combined = Vec::with_capacity(config_cache.len() + payload.len());
            combined.extend_from_slice(config_cache);
            combined.extend_from_slice(payload);
            decoder.decode(&combined).ok().flatten()
        }
        _ => None,
    };

    if let Some(yuv) = yuv_opt {
        let (w, h) = yuv.dimensions();
        let mut rgba = vec![0u8; yuv.rgba8_len()];
        yuv.write_rgba8(&mut rgba);
        Ok(Some((w as u32, h as u32, rgba)))
    } else {
        Ok(None)
    }
}

fn crop_rgba_to_bgra(
    frame: &DecodedFrame,
    region: Option<ScreenRect>,
) -> Result<(i32, i32, u32, u32, Vec<u8>), String> {
    if frame.width == 0 || frame.height == 0 {
        return Err("设备画面帧为空".to_string());
    }
    let fw = frame.width as i32;
    let fh = frame.height as i32;
    let (x0, y0, cw, ch) = match region {
        Some(r) => {
            let sx = r.x.clamp(0, fw.saturating_sub(1));
            let sy = r.y.clamp(0, fh.saturating_sub(1));
            let ex = r.x.saturating_add(r.width as i32).clamp(sx + 1, fw);
            let ey = r.y.saturating_add(r.height as i32).clamp(sy + 1, fh);
            (sx, sy, (ex - sx) as u32, (ey - sy) as u32)
        }
        None => (0, 0, frame.width, frame.height),
    };

    let mut bgra = vec![0u8; (cw as usize) * (ch as usize) * 4];
    let src_w = frame.width as usize;
    let cw_us = cw as usize;
    for dy in 0..ch as usize {
        let src_row = ((y0 as usize) + dy) * src_w + (x0 as usize);
        let dst_row = dy * cw_us;
        for dx in 0..cw_us {
            let si = (src_row + dx) * 4;
            let di = (dst_row + dx) * 4;
            bgra[di] = frame.rgba[si + 2];     // B
            bgra[di + 1] = frame.rgba[si + 1]; // G
            bgra[di + 2] = frame.rgba[si];     // R
            bgra[di + 3] = 255;                // A
        }
    }
    Ok((x0, y0, cw, ch, bgra))
}

fn save_rgba_crop_as_png(
    frame: &DecodedFrame,
    rect: ScreenRect,
    save_path: &str,
) -> Result<ScreenRect, String> {
    if frame.width == 0 || frame.height == 0 {
        return Err("设备画面帧为空，无法裁剪模板".to_string());
    }
    let fw = frame.width as i32;
    let fh = frame.height as i32;
    let x0 = rect.x.clamp(0, fw.saturating_sub(1));
    let y0 = rect.y.clamp(0, fh.saturating_sub(1));
    let x1 = rect.x.saturating_add(rect.width as i32).clamp(x0 + 1, fw);
    let y1 = rect.y.saturating_add(rect.height as i32).clamp(y0 + 1, fh);
    let cw = (x1 - x0) as u32;
    let ch = (y1 - y0) as u32;

    let mut rgba = Vec::with_capacity((cw as usize) * (ch as usize) * 4);
    let src_w = frame.width as usize;
    for sy in y0..y1 {
        let start = ((sy as usize) * src_w + (x0 as usize)) * 4;
        let end = start + (cw as usize) * 4;
        rgba.extend_from_slice(&frame.rgba[start..end]);
    }

    let path = Path::new(save_path);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建模板目录失败: {e}"))?;
    }
    let file = File::create(path).map_err(|e| format!("创建模板 PNG 失败: {e}"))?;
    let w = BufWriter::new(file);
    let mut encoder = png::Encoder::new(w, cw, ch);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder
        .write_header()
        .map_err(|e| format!("写入 PNG 头失败: {e}"))?;
    writer
        .write_image_data(&rgba)
        .map_err(|e| format!("写入 PNG 像素失败: {e}"))?;

    Ok(ScreenRect {
        x: x0,
        y: y0,
        width: cw,
        height: ch,
    })
}

fn friendly_server_error(stderr_text: &str, base: String) -> String {
    let lower = stderr_text.to_lowercase();
    if lower.contains("inject_events") || lower.contains("securityexception") {
        return format!(
            "{base}。请在手机「开发者选项」中开启「USB 调试（安全设置）/ 允许模拟点击」后重试"
        );
    }
    if lower.contains("unauthorized") {
        return "设备未授权 USB 调试，请在手机屏幕上点击「允许」".to_string();
    }
    if !stderr_text.trim().is_empty() {
        format!("{base}: {}", stderr_text.trim())
    } else {
        base
    }
}

impl ScrcpySession {
    pub fn connect(
        adb_path: &Path,
        server_path: &Path,
        opts: &ScrcpyConnectOptions,
    ) -> Result<Arc<Self>, String> {
        let serial = opts.serial.trim();
        if serial.is_empty() {
            return Err("ADB 设备序列号为空".to_string());
        }

        let local_port = pick_ephemeral_port()?;
        let scid = generate_scid();
        let scid_hex = format!("{scid:08x}");
        let remote_sock = format!("localabstract:scrcpy_{scid_hex}");

        push_file(adb_path, serial, server_path, REMOTE_SERVER_PATH)?;
        forward_port(adb_path, serial, local_port, &remote_sock)?;

        let server_cmd = format!(
            "CLASSPATH={REMOTE_SERVER_PATH} app_process / com.genymobile.scrcpy.Server {SCRCPY_SERVER_VERSION} \
             scid={scid_hex} tunnel_forward=true audio=false video=true control=true \
             video_codec=h264 max_size={} max_fps={} video_bit_rate={} stay_awake={} \
             cleanup=true send_dummy_byte=true send_device_meta=true send_codec_meta=true send_frame_meta=true",
            opts.max_size,
            opts.max_fps.clamp(5, 120),
            opts.bit_rate.max(500_000),
            opts.stay_awake,
        );

        let mut child = match adb_command(adb_path)
            .args(["-s", serial, "shell", &server_cmd])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
        {
            Ok(c) => c,
            Err(e) => {
                remove_forward(adb_path, serial, local_port);
                return Err(format!("启动 scrcpy-server 失败: {e}"));
            }
        };

        let addr = format!("127.0.0.1:{local_port}");
        let deadline = Instant::now() + Duration::from_secs(7);
        let mut video_stream: Option<TcpStream> = None;

        while Instant::now() < deadline {
            if let Ok(Some(status)) = child.try_wait() {
                let mut err_buf = String::new();
                if let Some(mut stderr) = child.stderr.take() {
                    let _ = stderr.read_to_string(&mut err_buf);
                }
                remove_forward(adb_path, serial, local_port);
                return Err(friendly_server_error(
                    &err_buf,
                    format!("scrcpy-server 提前退出 ({status})"),
                ));
            }

            if let Ok(mut stream) = TcpStream::connect(&addr) {
                let _ = stream.set_read_timeout(Some(Duration::from_millis(800)));
                let mut dummy = [0u8; 1];
                if stream.read_exact(&mut dummy).is_ok() {
                    video_stream = Some(stream);
                    break;
                }
            }
            thread::sleep(Duration::from_millis(80));
        }

        let Some(mut video_stream) = video_stream else {
            let _ = child.kill();
            let _ = child.wait();
            let mut err_buf = String::new();
            if let Some(mut stderr) = child.stderr.take() {
                let _ = stderr.read_to_string(&mut err_buf);
            }
            remove_forward(adb_path, serial, local_port);
            return Err(friendly_server_error(
                &err_buf,
                "连接 scrcpy 视频流握手超时".to_string(),
            ));
        };

        let _ = video_stream.set_read_timeout(Some(Duration::from_secs(5)));
        let _ = video_stream.set_nodelay(true);

        let control_stream = match TcpStream::connect(&addr) {
            Ok(s) => s,
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                remove_forward(adb_path, serial, local_port);
                return Err(format!("连接 scrcpy 控制通道失败: {e}"));
            }
        };
        let _ = control_stream.set_nodelay(true);
        let _ = control_stream.set_read_timeout(Some(Duration::from_millis(500)));
        let control_reader = control_stream
            .try_clone()
            .map_err(|e| format!("克隆控制通道读取流失败: {e}"))?;

        let device_name = read_device_meta(&mut video_stream).unwrap_or_else(|_| serial.to_string());
        let mut vhdr = [0u8; 12];
        if let Err(e) = video_stream.read_exact(&mut vhdr) {
            let _ = child.kill();
            let _ = child.wait();
            remove_forward(adb_path, serial, local_port);
            return Err(format!("读取 scrcpy 视频头失败: {e}"));
        }
        let (codec_id, init_w, init_h) = parse_video_header(&vhdr);
        if codec_id != CODEC_ID_H264 {
            let _ = child.kill();
            let _ = child.wait();
            remove_forward(adb_path, serial, local_port);
            return Err(format!("不支持的视频编码格式: 0x{codec_id:08x}（预期 h264）"));
        }

        let video_shutdown_clone = video_stream.try_clone().ok();
        let stop_flag = Arc::new(AtomicBool::new(false));
        let connected = Arc::new(AtomicBool::new(true));
        let video_width = Arc::new(AtomicU32::new(init_w));
        let video_height = Arc::new(AtomicU32::new(init_h));
        let frame_seq = Arc::new(AtomicU64::new(0));
        let latest_frame: Arc<RwLock<Option<Arc<DecodedFrame>>>> = Arc::new(RwLock::new(None));
        let last_error: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));

        // Drain server->client control messages so TCP buffers never block writes.
        let drain_stop = Arc::clone(&stop_flag);
        let drain_thread = thread::Builder::new()
            .name("scrcpy-ctrl-drain".to_string())
            .spawn(move || {
                let mut reader = control_reader;
                let mut discard = [0u8; 1024];
                while !drain_stop.load(Ordering::Relaxed) {
                    match reader.read(&mut discard) {
                        Ok(0) => break,
                        Ok(_) => {}
                        Err(ref e)
                            if e.kind() == std::io::ErrorKind::TimedOut
                                || e.kind() == std::io::ErrorKind::WouldBlock => {}
                        Err(_) => break,
                    }
                }
            })
            .ok();

        // Video receive + OpenH264 decode thread.
        let v_stop = Arc::clone(&stop_flag);
        let v_conn = Arc::clone(&connected);
        let v_w = Arc::clone(&video_width);
        let v_h = Arc::clone(&video_height);
        let v_seq = Arc::clone(&frame_seq);
        let v_frame = Arc::clone(&latest_frame);
        let v_err = Arc::clone(&last_error);
        let video_thread = thread::Builder::new()
            .name("scrcpy-video-decode".to_string())
            .spawn(move || {
                let mut decoder = match Decoder::new() {
                    Ok(d) => d,
                    Err(e) => {
                        *v_err.lock().unwrap_or_else(|e| e.into_inner()) =
                            Some(format!("初始化 H.264 解码器失败: {e}"));
                        v_conn.store(false, Ordering::SeqCst);
                        return;
                    }
                };
                let mut config_cache: Vec<u8> = Vec::new();
                let mut meta_buf = [0u8; 12];
                let mut payload: Vec<u8> = Vec::with_capacity(64 * 1024);

                let _ = video_stream.set_read_timeout(Some(Duration::from_millis(500)));

                while !v_stop.load(Ordering::Relaxed) {
                    match video_stream.read_exact(&mut meta_buf) {
                        Ok(()) => {}
                        Err(ref e)
                            if e.kind() == std::io::ErrorKind::TimedOut
                                || e.kind() == std::io::ErrorKind::WouldBlock =>
                        {
                            continue;
                        }
                        Err(e) => {
                            if !v_stop.load(Ordering::Relaxed) {
                                *v_err.lock().unwrap_or_else(|e| e.into_inner()) =
                                    Some(format!("视频流已断开: {e}"));
                            }
                            break;
                        }
                    }

                    let (_pts, is_config, _is_kf, packet_size) = parse_frame_meta(&meta_buf);
                    let pkt_len = packet_size as usize;
                    if pkt_len == 0 || pkt_len > MAX_PACKET_SIZE {
                        continue;
                    }
                    payload.resize(pkt_len, 0);
                    let mut read_ok = true;
                    let mut offset = 0usize;
                    while offset < pkt_len && !v_stop.load(Ordering::Relaxed) {
                        match video_stream.read(&mut payload[offset..]) {
                            Ok(0) => {
                                read_ok = false;
                                break;
                            }
                            Ok(n) => offset += n,
                            Err(ref e)
                                if e.kind() == std::io::ErrorKind::TimedOut
                                    || e.kind() == std::io::ErrorKind::WouldBlock =>
                            {
                                continue;
                            }
                            Err(_) => {
                                read_ok = false;
                                break;
                            }
                        }
                    }
                    if !read_ok || offset < pkt_len {
                        break;
                    }

                    if let Ok(Some((w, h, rgba))) =
                        decode_with_cache(&mut decoder, &mut config_cache, is_config, &payload)
                    {
                        let next_seq = v_seq.fetch_add(1, Ordering::Relaxed) + 1;
                        v_w.store(w, Ordering::Relaxed);
                        v_h.store(h, Ordering::Relaxed);
                        let frame = Arc::new(DecodedFrame {
                            seq: next_seq,
                            width: w,
                            height: h,
                            rgba,
                        });
                        if let Ok(mut guard) = v_frame.write() {
                            *guard = Some(frame);
                        }
                    }
                }

                v_conn.store(false, Ordering::SeqCst);
            })
            .ok();

        let session = Arc::new(Self {
            serial: serial.to_string(),
            device_name,
            adb_path: adb_path.to_path_buf(),
            local_port,
            stop_flag,
            connected,
            screen_off: AtomicBool::new(false),
            video_width,
            video_height,
            frame_seq,
            latest_frame,
            last_error,
            control_writer: Mutex::new(Some(control_stream)),
            video_shutdown: Mutex::new(video_shutdown_clone),
            touch_state: Mutex::new(TouchState {
                is_down: false,
                last_x: 0,
                last_y: 0,
            }),
            server_child: Mutex::new(Some(child)),
            video_thread: Mutex::new(video_thread),
            drain_thread: Mutex::new(drain_thread),
            cleaned_up: AtomicBool::new(false),
        });

        if opts.turn_screen_off {
            let _ = session.set_display_power(false);
        }

        Ok(session)
    }

    pub fn serial(&self) -> &str {
        &self.serial
    }

    pub fn status(&self) -> ScrcpySessionStatus {
        ScrcpySessionStatus {
            serial: self.serial.clone(),
            device_name: self.device_name.clone(),
            connected: self.connected.load(Ordering::Relaxed),
            video_width: self.video_width.load(Ordering::Relaxed),
            video_height: self.video_height.load(Ordering::Relaxed),
            screen_off: self.screen_off.load(Ordering::Relaxed),
            frame_seq: self.frame_seq.load(Ordering::Relaxed),
            last_error: self
                .last_error
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .clone(),
        }
    }

    pub fn latest_frame(&self) -> Option<Arc<DecodedFrame>> {
        self.latest_frame.read().ok().and_then(|g| g.clone())
    }

    pub fn capture_bgra_region(
        &self,
        region: Option<ScreenRect>,
    ) -> Result<(i32, i32, u32, u32, Vec<u8>), String> {
        let frame = self
            .latest_frame()
            .ok_or_else(|| "尚未收到手机视频帧，请稍候重试或检查设备画面".to_string())?;
        crop_rgba_to_bgra(&frame, region)
    }

    pub fn save_crop_png(&self, rect: ScreenRect, save_path: &str) -> Result<ScreenRect, String> {
        let frame = self
            .latest_frame()
            .ok_or_else(|| "尚未收到手机视频帧，无法裁剪模板图片".to_string())?;
        save_rgba_crop_as_png(&frame, rect, save_path)
    }

    fn send_bytes(&self, bytes: &[u8]) -> Result<(), String> {
        let mut guard = self
            .control_writer
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(stream) = guard.as_mut() else {
            return Err("scrcpy 控制通道已断开".to_string());
        };
        stream
            .write_all(bytes)
            .map_err(|e| format!("发送 scrcpy 控制指令失败: {e}"))?;
        let _ = stream.flush();
        Ok(())
    }

    fn current_dims(&self) -> (u16, u16) {
        let w = self.video_width.load(Ordering::Relaxed).max(1).min(u16::MAX as u32) as u16;
        let h = self.video_height.load(Ordering::Relaxed).max(1).min(u16::MAX as u32) as u16;
        (w, h)
    }

    pub fn touch_down(&self, x: i32, y: i32) -> Result<(), String> {
        let (w, h) = self.current_dims();
        let cx = x.clamp(0, w.saturating_sub(1) as i32);
        let cy = y.clamp(0, h.saturating_sub(1) as i32);
        {
            let mut st = self.touch_state.lock().unwrap_or_else(|e| e.into_inner());
            st.is_down = true;
            st.last_x = cx;
            st.last_y = cy;
        }
        let pkt = encode_inject_touch(
            AMOTION_EVENT_ACTION_DOWN,
            SC_POINTER_ID_GENERIC_FINGER,
            cx,
            cy,
            w,
            h,
            0xFFFF,
        );
        self.send_bytes(&pkt)
    }

    pub fn touch_move(&self, x: i32, y: i32) -> Result<(), String> {
        let (w, h) = self.current_dims();
        let cx = x.clamp(0, w.saturating_sub(1) as i32);
        let cy = y.clamp(0, h.saturating_sub(1) as i32);
        let is_down = {
            let mut st = self.touch_state.lock().unwrap_or_else(|e| e.into_inner());
            st.last_x = cx;
            st.last_y = cy;
            st.is_down
        };
        if !is_down {
            // Do not inject hover moves when finger isn't down.
            return Ok(());
        }
        let pkt = encode_inject_touch(
            AMOTION_EVENT_ACTION_MOVE,
            SC_POINTER_ID_GENERIC_FINGER,
            cx,
            cy,
            w,
            h,
            0xFFFF,
        );
        self.send_bytes(&pkt)
    }

    pub fn touch_up(&self, pos: Option<(i32, i32)>) -> Result<(), String> {
        let (w, h) = self.current_dims();
        let (ux, uy) = {
            let mut st = self.touch_state.lock().unwrap_or_else(|e| e.into_inner());
            st.is_down = false;
            match pos {
                Some((px, py)) => {
                    let cx = px.clamp(0, w.saturating_sub(1) as i32);
                    let cy = py.clamp(0, h.saturating_sub(1) as i32);
                    st.last_x = cx;
                    st.last_y = cy;
                    (cx, cy)
                }
                None => (st.last_x, st.last_y),
            }
        };
        let pkt = encode_inject_touch(
            AMOTION_EVENT_ACTION_UP,
            SC_POINTER_ID_GENERIC_FINGER,
            ux,
            uy,
            w,
            h,
            0x0000,
        );
        self.send_bytes(&pkt)
    }

    pub fn key_down(&self, key: KeyCode) -> Result<(), String> {
        let Some(code) = map_key_code_to_android(key) else {
            return Err(format!("该按键 ({key:?}) 暂未映射到 Android KeyCode"));
        };
        self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_DOWN, code, 0, 0))
    }

    pub fn key_up(&self, key: KeyCode) -> Result<(), String> {
        let Some(code) = map_key_code_to_android(key) else {
            return Ok(());
        };
        self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_UP, code, 0, 0))
    }

    pub fn send_android_key(&self, key: AndroidKey) -> Result<(), String> {
        match map_android_key(key) {
            AndroidCommand::Keycode(code) => {
                self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_DOWN, code, 0, 0))?;
                thread::sleep(Duration::from_millis(25));
                self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_UP, code, 0, 0))
            }
            AndroidCommand::DisplayPower(on) => self.set_display_power(on),
        }
    }

    pub fn set_display_power(&self, on: bool) -> Result<(), String> {
        self.send_bytes(&encode_set_display_power(on))?;
        self.screen_off.store(!on, Ordering::Relaxed);
        Ok(())
    }

    pub fn adb_sleep_device(&self) -> Result<(), String> {
        self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_DOWN, 223, 0, 0))?;
        thread::sleep(Duration::from_millis(25));
        self.send_bytes(&encode_inject_keycode(AKEY_EVENT_ACTION_UP, 223, 0, 0))
    }

    pub fn adb_shutdown_device(&self) -> Result<(), String> {
        shell_command(&self.adb_path, &self.serial, "reboot -p").map(|_| ())
    }

    pub fn stop(&self) {
        if self.cleaned_up.swap(true, Ordering::SeqCst) {
            return;
        }
        self.stop_flag.store(true, Ordering::SeqCst);
        self.connected.store(false, Ordering::SeqCst);

        if let Some(s) = self
            .control_writer
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            let _ = s.shutdown(Shutdown::Both);
        }
        if let Some(s) = self
            .video_shutdown
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            let _ = s.shutdown(Shutdown::Both);
        }
        if let Some(mut child) = self
            .server_child
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            let _ = child.kill();
            let _ = child.wait();
        }
        remove_forward(&self.adb_path, &self.serial, self.local_port);

        if let Some(t) = self
            .video_thread
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            let _ = t.join();
        }
        if let Some(t) = self
            .drain_thread
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            let _ = t.join();
        }
    }
}

impl Drop for ScrcpySession {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crop_rgba_to_bgra_swaps_channels_and_clamps_bounds() {
        // 4x2 synthetic RGBA frame
        let mut rgba = Vec::with_capacity(4 * 2 * 4);
        for y in 0..2u8 {
            for x in 0..4u8 {
                rgba.extend_from_slice(&[x * 50, y * 100, 200, 255]); // R, G, B, A
            }
        }
        let frame = DecodedFrame {
            seq: 1,
            width: 4,
            height: 2,
            rgba,
        };
        let (ox, oy, cw, ch, bgra) = crop_rgba_to_bgra(
            &frame,
            Some(ScreenRect {
                x: 2,
                y: 1,
                width: 10, // intentionally overflows right edge
                height: 5, // intentionally overflows bottom edge
            }),
        )
        .unwrap();
        assert_eq!((ox, oy, cw, ch), (2, 1, 2, 1));
        assert_eq!(&bgra[0..4], &[200, 100, 100, 255]); // (2,1): R=100,G=100,B=200 -> BGRA
        assert_eq!(&bgra[4..8], &[200, 100, 150, 255]); // (3,1): R=150,G=100,B=200 -> BGRA
    }
}
