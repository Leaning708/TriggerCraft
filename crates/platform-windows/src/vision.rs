use std::collections::HashMap;
use std::fs::{self, File};
use std::io::BufWriter;
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Instant, SystemTime};

use autoclicker_core::{ImageMatchResult, OcrMatchResult, ScreenRect, VisionBackend};
use windows::core::HSTRING;
use windows::Globalization::Language;
use windows::Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap};
use windows::Media::Ocr::OcrEngine;
use windows::Storage::Streams::DataWriter;
use windows::Win32::System::Com::{CoInitializeEx, COINIT_MULTITHREADED};
use windows_sys::Win32::Graphics::Gdi::{
    BitBlt, CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, GetDC, ReleaseDC,
    SelectObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, CAPTUREBLT, DIB_RGB_COLORS, SRCCOPY,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetSystemMetrics, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
};

pub struct CapturedImage {
    pub origin_x: i32,
    pub origin_y: i32,
    pub width: u32,
    pub height: u32,
    pub bgra: Vec<u8>,
}

pub trait ScreenCapturer: Send + Sync {
    fn capture_bgra(&self, region: Option<ScreenRect>) -> Result<CapturedImage, String>;
}

pub struct WindowsGdiCapturer;

impl ScreenCapturer for WindowsGdiCapturer {
    fn capture_bgra(&self, region: Option<ScreenRect>) -> Result<CapturedImage, String> {
        capture_bgra(region)
    }
}

pub struct WindowsVisionBackend {
    capturer: Arc<dyn ScreenCapturer>,
}

impl WindowsVisionBackend {
    pub fn new() -> Self {
        Self {
            capturer: Arc::new(WindowsGdiCapturer),
        }
    }

    pub fn with_capturer(capturer: Arc<dyn ScreenCapturer>) -> Self {
        Self { capturer }
    }
}

impl Default for WindowsVisionBackend {
    fn default() -> Self {
        Self::new()
    }
}

fn capture_bgra(region: Option<ScreenRect>) -> Result<CapturedImage, String> {
    unsafe {
        let (x, y, width, height) = match region {
            Some(r) => (r.x, r.y, r.width.max(1), r.height.max(1)),
            None => (
                GetSystemMetrics(SM_XVIRTUALSCREEN),
                GetSystemMetrics(SM_YVIRTUALSCREEN),
                GetSystemMetrics(SM_CXVIRTUALSCREEN).max(1) as u32,
                GetSystemMetrics(SM_CYVIRTUALSCREEN).max(1) as u32,
            ),
        };

        let screen_dc = GetDC(std::ptr::null_mut());
        if screen_dc.is_null() {
            return Err("无法获取屏幕 DC 进行截图".to_string());
        }
        let mem_dc = CreateCompatibleDC(screen_dc);
        if mem_dc.is_null() {
            ReleaseDC(std::ptr::null_mut(), screen_dc);
            return Err("无法创建内存 DC".to_string());
        }

        let mut bmi: BITMAPINFO = std::mem::zeroed();
        bmi.bmiHeader = BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: width as i32,
            biHeight: -(height as i32), // top-down DIB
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
            if !hbm.is_null() {
                DeleteObject(hbm);
            }
            DeleteDC(mem_dc);
            ReleaseDC(std::ptr::null_mut(), screen_dc);
            return Err("创建截图位图缓冲区失败".to_string());
        }

        let old = SelectObject(mem_dc, hbm);
        let ok = BitBlt(
            mem_dc,
            0,
            0,
            width as i32,
            height as i32,
            screen_dc,
            x,
            y,
            SRCCOPY | CAPTUREBLT,
        );

        let byte_len = (width as usize) * (height as usize) * 4;
        let bgra = if ok != 0 {
            std::slice::from_raw_parts(bits_ptr as *const u8, byte_len).to_vec()
        } else {
            Vec::new()
        };

        SelectObject(mem_dc, old);
        DeleteObject(hbm);
        DeleteDC(mem_dc);
        ReleaseDC(std::ptr::null_mut(), screen_dc);

        if ok == 0 {
            return Err("屏幕区域截图失败 (BitBlt)".to_string());
        }

        let mut img = CapturedImage {
            origin_x: x,
            origin_y: y,
            width,
            height,
            bgra,
        };
        if let Some(mask) = crate::hud::fallback_hud_mask_rect() {
            mask_rect_in_bgra(&mut img, mask);
        }
        Ok(img)
    }
}

fn mask_rect_in_bgra(img: &mut CapturedImage, mask: (i32, i32, i32, i32)) {
    let img_right = img.origin_x.saturating_add(img.width as i32);
    let img_bottom = img.origin_y.saturating_add(img.height as i32);
    let left = mask.0.max(img.origin_x);
    let top = mask.1.max(img.origin_y);
    let right = mask.2.min(img_right);
    let bottom = mask.3.min(img_bottom);
    if right <= left || bottom <= top {
        return;
    }
    let fill: [u8; 4] = [17, 20, 31, 255];
    let w = img.width as usize;
    for sy in top..bottom {
        let dy = (sy - img.origin_y) as usize;
        let row = dy * w;
        for sx in left..right {
            let dx = (sx - img.origin_x) as usize;
            let idx = (row + dx) * 4;
            img.bgra[idx..idx + 4].copy_from_slice(&fill);
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct TransformParams {
    sub_x: u32,
    sub_y: u32,
    sub_w: u32,
    sub_h: u32,
    scale: f64,
    shear_x: f64,
    pad: u32,
    invert_gray: bool,
}

#[derive(Debug, Clone)]
pub struct TransformedImage {
    pub width: u32,
    pub height: u32,
    pub bgra: Vec<u8>,
    pub sub_x: u32,
    pub sub_y: u32,
    pub sub_w: u32,
    pub sub_h: u32,
    pub eff_scale: f64,
    pub shear_x: f64,
    pub pad: u32,
}

fn transform_bgra(
    src: &CapturedImage,
    params: TransformParams,
    max_dim: u32,
) -> TransformedImage {
    let sub_x = params.sub_x.min(src.width.saturating_sub(1));
    let sub_y = params.sub_y.min(src.height.saturating_sub(1));
    let sub_w = params.sub_w.max(1).min(src.width.saturating_sub(sub_x)).max(1);
    let sub_h = params.sub_h.max(1).min(src.height.saturating_sub(sub_y)).max(1);

    let limit = max_dim.max(64);
    let avail = limit.saturating_sub(params.pad.saturating_mul(2)).max(1) as f64;
    let max_scale_w = avail / (sub_w as f64 + sub_h as f64 * params.shear_x.abs()).max(1.0);
    let max_scale_h = avail / (sub_h as f64).max(1.0);
    let eff_scale = params.scale.min(max_scale_w).min(max_scale_h).max(0.1);

    let scaled_w = (sub_w as f64 * eff_scale).round().max(1.0) as u32;
    let scaled_h = (sub_h as f64 * eff_scale).round().max(1.0) as u32;
    let extra_x = (scaled_h as f64 * params.shear_x.abs()).ceil() as u32;
    let dst_w = (scaled_w + extra_x + params.pad.saturating_mul(2)).min(limit).max(1);
    let dst_h = (scaled_h + params.pad.saturating_mul(2)).min(limit).max(1);

    let bg: [u8; 4] = if params.invert_gray {
        [255, 255, 255, 255]
    } else {
        [40, 40, 40, 255]
    };
    let mut out = vec![0u8; (dst_w as usize) * (dst_h as usize) * 4];
    let src_w = src.width as usize;
    let max_lx = (sub_w.saturating_sub(1)) as f64;
    let max_ly = (sub_h.saturating_sub(1)) as f64;
    let pad_f = params.pad as f64;

    for dy in 0..dst_h {
        let ry = dy as f64 - pad_f;
        let ly = ry / eff_scale;
        let row_out = (dy as usize) * (dst_w as usize) * 4;
        if ly < 0.0 || ly > max_ly {
            for dx in 0..dst_w {
                let di = row_out + (dx as usize) * 4;
                out[di..di + 4].copy_from_slice(&bg);
            }
            continue;
        }
        let y0 = ly.floor() as u32;
        let y1 = (y0 + 1).min(sub_h - 1);
        let fy = ly - y0 as f64;
        let row0 = ((sub_y + y0) as usize) * src_w;
        let row1 = ((sub_y + y1) as usize) * src_w;
        let shear_ry = params.shear_x * ry;

        for dx in 0..dst_w {
            let rx = dx as f64 - pad_f - shear_ry;
            let lx = rx / eff_scale;
            let di = row_out + (dx as usize) * 4;
            if lx < 0.0 || lx > max_lx {
                out[di..di + 4].copy_from_slice(&bg);
                continue;
            }
            let x0 = lx.floor() as u32;
            let x1 = (x0 + 1).min(sub_w - 1);
            let fx = lx - x0 as f64;

            let i00 = (row0 + (sub_x + x0) as usize) * 4;
            let i10 = (row0 + (sub_x + x1) as usize) * 4;
            let i01 = (row1 + (sub_x + x0) as usize) * 4;
            let i11 = (row1 + (sub_x + x1) as usize) * 4;

            let w00 = (1.0 - fx) * (1.0 - fy);
            let w10 = fx * (1.0 - fy);
            let w01 = (1.0 - fx) * fy;
            let w11 = fx * fy;

            let b = src.bgra[i00] as f64 * w00
                + src.bgra[i10] as f64 * w10
                + src.bgra[i01] as f64 * w01
                + src.bgra[i11] as f64 * w11;
            let g = src.bgra[i00 + 1] as f64 * w00
                + src.bgra[i10 + 1] as f64 * w10
                + src.bgra[i01 + 1] as f64 * w01
                + src.bgra[i11 + 1] as f64 * w11;
            let r = src.bgra[i00 + 2] as f64 * w00
                + src.bgra[i10 + 2] as f64 * w10
                + src.bgra[i01 + 2] as f64 * w01
                + src.bgra[i11 + 2] as f64 * w11;

            if params.invert_gray {
                let lum = (0.114 * b + 0.587 * g + 0.299 * r)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                let v = 255 - lum;
                out[di] = v;
                out[di + 1] = v;
                out[di + 2] = v;
                out[di + 3] = 255;
            } else {
                out[di] = b.round().clamp(0.0, 255.0) as u8;
                out[di + 1] = g.round().clamp(0.0, 255.0) as u8;
                out[di + 2] = r.round().clamp(0.0, 255.0) as u8;
                out[di + 3] = 255;
            }
        }
    }

    TransformedImage {
        width: dst_w,
        height: dst_h,
        bgra: out,
        sub_x,
        sub_y,
        sub_w,
        sub_h,
        eff_scale,
        shear_x: params.shear_x,
        pad: params.pad,
    }
}

pub fn map_to_screen_coords(
    tf: &TransformedImage,
    origin_x: i32,
    origin_y: i32,
    src_w: u32,
    src_h: u32,
    dx: f64,
    dy: f64,
) -> (i32, i32) {
    let ry = dy - tf.pad as f64;
    let rx = dx - tf.pad as f64 - tf.shear_x * ry;
    let src_x = (tf.sub_x as f64 + rx / tf.eff_scale).clamp(0.0, src_w.saturating_sub(1) as f64);
    let src_y = (tf.sub_y as f64 + ry / tf.eff_scale).clamp(0.0, src_h.saturating_sub(1) as f64);
    (
        origin_x + src_x.round() as i32,
        origin_y + src_y.round() as i32,
    )
}

pub fn map_rect_to_screen(
    tf: &TransformedImage,
    origin_x: i32,
    origin_y: i32,
    src_w: u32,
    src_h: u32,
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
) -> ScreenRect {
    let corners = [
        map_to_screen_coords(tf, origin_x, origin_y, src_w, src_h, min_x, min_y),
        map_to_screen_coords(tf, origin_x, origin_y, src_w, src_h, max_x, min_y),
        map_to_screen_coords(tf, origin_x, origin_y, src_w, src_h, min_x, max_y),
        map_to_screen_coords(tf, origin_x, origin_y, src_w, src_h, max_x, max_y),
    ];
    let x0 = corners.iter().map(|c| c.0).min().unwrap_or(origin_x);
    let y0 = corners.iter().map(|c| c.1).min().unwrap_or(origin_y);
    let x1 = corners.iter().map(|c| c.0).max().unwrap_or(x0);
    let y1 = corners.iter().map(|c| c.1).max().unwrap_or(y0);
    ScreenRect {
        x: x0,
        y: y0,
        width: (x1 - x0).max(1) as u32,
        height: (y1 - y0).max(1) as u32,
    }
}

pub fn unrotate_ocr_point(
    ux: f64,
    uy: f64,
    img_w: u32,
    img_h: u32,
    text_angle_deg: f64,
) -> (f64, f64) {
    if !text_angle_deg.is_finite() || text_angle_deg.abs() <= 1e-4 {
        return (ux, uy);
    }
    let cx = img_w as f64 * 0.5;
    let cy = img_h as f64 * 0.5;
    let vx = ux - cx;
    let vy = uy - cy;
    let (sin_a, cos_a) = text_angle_deg.to_radians().sin_cos();
    (cx + vx * cos_a - vy * sin_a, cy + vx * sin_a + vy * cos_a)
}

#[allow(clippy::too_many_arguments)]
pub fn map_ocr_rect_to_screen(
    tf: &TransformedImage,
    origin_x: i32,
    origin_y: i32,
    src_w: u32,
    src_h: u32,
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
    text_angle_deg: f64,
) -> (ScreenRect, (i32, i32)) {
    let unrot = |x: f64, y: f64| unrotate_ocr_point(x, y, tf.width, tf.height, text_angle_deg);
    let map = |x: f64, y: f64| {
        let (ux, uy) = unrot(x, y);
        map_to_screen_coords(tf, origin_x, origin_y, src_w, src_h, ux, uy)
    };
    let corners = [
        map(min_x, min_y),
        map(max_x, min_y),
        map(min_x, max_y),
        map(max_x, max_y),
    ];
    let center = map((min_x + max_x) * 0.5, (min_y + max_y) * 0.5);
    let x0 = corners.iter().map(|c| c.0).min().unwrap_or(origin_x);
    let y0 = corners.iter().map(|c| c.1).min().unwrap_or(origin_y);
    let x1 = corners.iter().map(|c| c.0).max().unwrap_or(x0);
    let y1 = corners.iter().map(|c| c.1).max().unwrap_or(y0);
    (
        ScreenRect {
            x: x0,
            y: y0,
            width: (x1 - x0).max(1) as u32,
            height: (y1 - y0).max(1) as u32,
        },
        center,
    )
}

struct PassOutcome {
    matched: bool,
    recognized_text: String,
    center_x: Option<i32>,
    center_y: Option<i32>,
    match_rect: Option<ScreenRect>,
    #[cfg_attr(not(test), allow(dead_code))]
    text_angle_deg: f64,
}

fn run_ocr_pass(
    engine: &OcrEngine,
    tf: &TransformedImage,
    origin_x: i32,
    origin_y: i32,
    src_w: u32,
    src_h: u32,
    needle_norm: &str,
) -> Result<PassOutcome, String> {
    let writer = DataWriter::new().map_err(|e| format!("创建 OCR 缓冲失败: {e}"))?;
    writer
        .WriteBytes(&tf.bgra)
        .map_err(|e| format!("写入 OCR 图像字节失败: {e}"))?;
    let buffer = writer
        .DetachBuffer()
        .map_err(|e| format!("分离 OCR 缓冲区失败: {e}"))?;

    let bitmap = SoftwareBitmap::CreateCopyFromBuffer(
        &buffer,
        BitmapPixelFormat::Bgra8,
        tf.width as i32,
        tf.height as i32,
    )
    .map_err(|e| format!("创建 SoftwareBitmap 失败: {e}"))?;

    let ocr_result = engine
        .RecognizeAsync(&bitmap)
        .map_err(|e| format!("调用 OCR 识别失败: {e}"))?
        .get()
        .map_err(|e| format!("等待 OCR 结果失败: {e}"))?;

    let text_angle_deg = ocr_result
        .TextAngle()
        .ok()
        .and_then(|r| r.Value().ok())
        .filter(|a| a.is_finite() && a.abs() > 1e-4)
        .unwrap_or(0.0);

    let lines = ocr_result
        .Lines()
        .map_err(|e| format!("读取 OCR 文本行失败: {e}"))?;

    let mut all_lines = Vec::new();
    let mut all_norm = String::new();
    let mut all_boxes = Vec::new();
    let mut all_char_cursor = 0usize;
    let mut matched = false;
    let mut center_x = None;
    let mut center_y = None;
    let mut match_rect = None;

    for line in lines {
        let line_text = line.Text().map(|s| s.to_string()).unwrap_or_default();
        all_lines.push(line_text);

        if !matched && !needle_norm.is_empty() {
            if let Ok(words_view) = line.Words() {
                let mut norm_line = String::new();
                let mut boxes = Vec::new();
                let mut char_cursor = 0usize;
                for word in words_view {
                    let w_text = word.Text().map(|s| s.to_string()).unwrap_or_default();
                    let w_norm = normalize_ocr_text(&w_text);
                    let len = w_norm.chars().count();
                    if len > 0 {
                        if let Ok(rect) = word.BoundingRect() {
                            boxes.push(WordBox {
                                start_char: char_cursor,
                                end_char: char_cursor + len,
                                x: rect.X,
                                y: rect.Y,
                                w: rect.Width,
                                h: rect.Height,
                            });
                            all_boxes.push(WordBox {
                                start_char: all_char_cursor,
                                end_char: all_char_cursor + len,
                                x: rect.X,
                                y: rect.Y,
                                w: rect.Width,
                                h: rect.Height,
                            });
                        }
                        norm_line.push_str(&w_norm);
                        all_norm.push_str(&w_norm);
                        char_cursor += len;
                        all_char_cursor += len;
                    }
                }

                if let Some((x0, y0, x1, y1)) =
                    find_word_span_rect(&norm_line, needle_norm, &boxes)
                {
                    let (rect, (cx, cy)) = map_ocr_rect_to_screen(
                        tf,
                        origin_x,
                        origin_y,
                        src_w,
                        src_h,
                        x0 as f64,
                        y0 as f64,
                        x1 as f64,
                        y1 as f64,
                        text_angle_deg,
                    );
                    matched = true;
                    center_x = Some(cx);
                    center_y = Some(cy);
                    match_rect = Some(rect);
                }
            }
        }
    }

    // Cross-line fallback only if the combined bounding box is spatially compact
    if !matched && !needle_norm.is_empty() {
        if let Some((x0, y0, x1, y1)) = find_word_span_rect(&all_norm, needle_norm, &all_boxes) {
            let (rect, (cx, cy)) = map_ocr_rect_to_screen(
                tf,
                origin_x,
                origin_y,
                src_w,
                src_h,
                x0 as f64,
                y0 as f64,
                x1 as f64,
                y1 as f64,
                text_angle_deg,
            );
            if rect.width <= 420 && rect.height <= 180 {
                matched = true;
                center_x = Some(cx);
                center_y = Some(cy);
                match_rect = Some(rect);
            }
        }
    }

    let joined = all_lines.join("\n");
    // Region-center fallback is strictly restricted to small user-selected ROIs
    // so full-screen OCR never blindly clicks the center of the monitor.
    if !matched && !needle_norm.is_empty() && src_w <= 600 && src_h <= 300 {
        let full_norm = normalize_ocr_text(&joined);
        if full_norm.contains(needle_norm) {
            let rect = ScreenRect {
                x: origin_x,
                y: origin_y,
                width: src_w,
                height: src_h,
            };
            matched = true;
            center_x = Some(rect.x + (rect.width / 2) as i32);
            center_y = Some(rect.y + (rect.height / 2) as i32);
            match_rect = Some(rect);
        }
    }

    Ok(PassOutcome {
        matched,
        recognized_text: joined,
        center_x,
        center_y,
        match_rect,
        text_angle_deg,
    })
}

pub fn normalize_ocr_text(s: &str) -> String {
    s.chars()
        .filter(|c| !c.is_whitespace())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

#[derive(Debug, Clone, Copy)]
pub struct WordBox {
    pub start_char: usize,
    pub end_char: usize,
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

pub fn find_word_span_rect(
    line_norm: &str,
    needle_norm: &str,
    words: &[WordBox],
) -> Option<(f32, f32, f32, f32)> {
    if needle_norm.is_empty() {
        return None;
    }
    let byte_idx = line_norm.find(needle_norm)?;
    let start_char = line_norm[..byte_idx].chars().count();
    let end_char = start_char + needle_norm.chars().count();

    let mut min_x = f32::INFINITY;
    let mut min_y = f32::INFINITY;
    let mut max_x = f32::NEG_INFINITY;
    let mut max_y = f32::NEG_INFINITY;
    let mut found = false;
    for w in words {
        if w.end_char > start_char && w.start_char < end_char {
            min_x = min_x.min(w.x);
            min_y = min_y.min(w.y);
            max_x = max_x.max(w.x + w.w);
            max_y = max_y.max(w.y + w.h);
            found = true;
        }
    }
    if found {
        Some((min_x, min_y, max_x, max_y))
    } else {
        None
    }
}

pub fn find_word_span_center(line_norm: &str, needle_norm: &str, words: &[WordBox]) -> Option<(f32, f32)> {
    find_word_span_rect(line_norm, needle_norm, words)
        .map(|(x0, y0, x1, y1)| ((x0 + x1) * 0.5, (y0 + y1) * 0.5))
}

fn create_ocr_engine() -> Result<OcrEngine, String> {
    if let Ok(engine) = OcrEngine::TryCreateFromUserProfileLanguages() {
        return Ok(engine);
    }
    let zh = Language::CreateLanguage(&HSTRING::from("zh-Hans-CN"))
        .map_err(|e| format!("无法初始化简体中文 OCR 语言包: {e}"))?;
    OcrEngine::TryCreateFromLanguage(&zh)
        .map_err(|e| format!("创建 Windows OCR 引擎失败（请确认已安装中文 OCR 语言包）: {e}"))
}

impl VisionBackend for WindowsVisionBackend {
    fn find_text(&self, needle: &str, region: Option<ScreenRect>) -> Result<OcrMatchResult, String> {
        let t0 = Instant::now();
        let needle_norm = normalize_ocr_text(needle);

        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }

        let max_dim = OcrEngine::MaxImageDimension().unwrap_or(2600);
        let raw_img = self.capturer.capture_bgra(region)?;
        let origin_x = raw_img.origin_x;
        let origin_y = raw_img.origin_y;
        let w = raw_img.width;
        let h = raw_img.height;
        let is_small_roi = w <= 1200 && h <= 800;

        let engine = create_ocr_engine()?;

        let mut best_text = String::new();
        let update_best = |best: &mut String, candidate: &str| {
            if candidate.len() > best.len() {
                best.clear();
                best.push_str(candidate);
            }
        };

        let make_result = |outcome: PassOutcome| OcrMatchResult {
            matched: outcome.matched,
            recognized_text: outcome.recognized_text,
            center_x: outcome.center_x,
            center_y: outcome.center_y,
            match_rect: outcome.match_rect,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        };

        // Pass 1: Fast upright pass (upscale + pad tiny ROIs)
        let p1 = if w < 600 || h < 300 {
            TransformParams {
                sub_x: 0,
                sub_y: 0,
                sub_w: w,
                sub_h: h,
                scale: 2.0,
                shear_x: 0.0,
                pad: 24,
                invert_gray: false,
            }
        } else {
            TransformParams {
                sub_x: 0,
                sub_y: 0,
                sub_w: w,
                sub_h: h,
                scale: 1.0,
                shear_x: 0.0,
                pad: 0,
                invert_gray: false,
            }
        };
        let tf1 = transform_bgra(&raw_img, p1, max_dim);
        let out1 = run_ocr_pass(&engine, &tf1, origin_x, origin_y, w, h, &needle_norm)?;
        if needle_norm.is_empty() || out1.matched {
            return Ok(make_result(out1));
        }
        update_best(&mut best_text, &out1.recognized_text);

        // Pass 2: Italic game-font de-slant
        let p2 = TransformParams {
            sub_x: 0,
            sub_y: 0,
            sub_w: w,
            sub_h: h,
            scale: if is_small_roi { 2.0 } else { 1.0 },
            shear_x: 0.16,
            pad: if is_small_roi { 24 } else { 0 },
            invert_gray: false,
        };
        let tf2 = transform_bgra(&raw_img, p2, max_dim);
        let out2 = run_ocr_pass(&engine, &tf2, origin_x, origin_y, w, h, &needle_norm)?;
        if out2.matched {
            return Ok(make_result(out2));
        }
        update_best(&mut best_text, &out2.recognized_text);

        if is_small_roi {
            // Pass 3: High-contrast inverted grayscale + de-slant for small ROIs
            let p3 = TransformParams {
                sub_x: 0,
                sub_y: 0,
                sub_w: w,
                sub_h: h,
                scale: if w <= 320 && h <= 160 { 3.0 } else { 2.0 },
                shear_x: 0.16,
                pad: 24,
                invert_gray: true,
            };
            let tf3 = transform_bgra(&raw_img, p3, max_dim);
            let out3 = run_ocr_pass(&engine, &tf3, origin_x, origin_y, w, h, &needle_norm)?;
            if out3.matched {
                return Ok(make_result(out3));
            }
            update_best(&mut best_text, &out3.recognized_text);
        } else {
            // Pass 4: Overlapping 2x2 upscaled de-slanted quadrants for full-screen captures
            let mid_x = w / 2;
            let mid_y = h / 2;
            let ov_x = (w / 10).max(80);
            let ov_y = (h / 10).max(60);
            let right_x = mid_x.saturating_sub(ov_x);
            let bottom_y = mid_y.saturating_sub(ov_y);
            let tiles = [
                (0, 0, (mid_x + ov_x).min(w), (mid_y + ov_y).min(h)),
                (right_x, 0, w.saturating_sub(right_x), (mid_y + ov_y).min(h)),
                (0, bottom_y, (mid_x + ov_x).min(w), h.saturating_sub(bottom_y)),
                (
                    right_x,
                    bottom_y,
                    w.saturating_sub(right_x),
                    h.saturating_sub(bottom_y),
                ),
            ];
            for (sx, sy, sw, sh) in tiles {
                let pt = TransformParams {
                    sub_x: sx,
                    sub_y: sy,
                    sub_w: sw,
                    sub_h: sh,
                    scale: 2.0,
                    shear_x: 0.16,
                    pad: 0,
                    invert_gray: false,
                };
                let tft = transform_bgra(&raw_img, pt, max_dim);
                let out_t = run_ocr_pass(&engine, &tft, origin_x, origin_y, w, h, &needle_norm)?;
                if out_t.matched {
                    return Ok(make_result(out_t));
                }
            }
        }

        Ok(OcrMatchResult {
            matched: false,
            recognized_text: best_text,
            center_x: None,
            center_y: None,
            match_rect: None,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        })
    }

    fn find_image(
        &self,
        template_path: &str,
        region: Option<ScreenRect>,
        threshold: f32,
    ) -> Result<ImageMatchResult, String> {
        let t0 = Instant::now();
        let trimmed = template_path.trim();
        if trimmed.is_empty() {
            return Err("模板图片路径为空".to_string());
        }
        let tpl = load_template_cached(trimmed)?;
        let haystack = self.capturer.capture_bgra(region)?;
        if tpl.width > haystack.width || tpl.height > haystack.height {
            return Err(format!(
                "模板尺寸 ({}×{}) 大于捕获区域 ({}×{})",
                tpl.width, tpl.height, haystack.width, haystack.height
            ));
        }
        let thr = threshold.clamp(0.0, 1.0);
        let (confidence, rect_opt) = match_template_in_bgra(&haystack, &tpl, thr);
        let matched = confidence >= thr && rect_opt.is_some();
        Ok(ImageMatchResult {
            matched,
            confidence,
            center_x: rect_opt.map(|r| r.x + (r.width / 2) as i32),
            center_y: rect_opt.map(|r| r.y + (r.height / 2) as i32),
            match_rect: rect_opt,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        })
    }
}

#[derive(Debug, Clone)]
pub struct TemplateImage {
    pub width: u32,
    pub height: u32,
    pub bgra: Vec<u8>,
    pub gray: Vec<f32>,
    pub mean: f32,
    pub var: f32,
    pub keypoints: Vec<(usize, usize, u8, u8, u8)>,
}

impl TemplateImage {
    fn from_bgra(width: u32, height: u32, bgra: Vec<u8>) -> Self {
        let w = width as usize;
        let h = height as usize;
        let n = w * h;
        let mut gray = Vec::with_capacity(n);
        let mut sum = 0.0f32;
        for i in 0..n {
            let b = bgra[i * 4] as f32;
            let g = bgra[i * 4 + 1] as f32;
            let r = bgra[i * 4 + 2] as f32;
            let l = 0.114 * b + 0.587 * g + 0.299 * r;
            gray.push(l);
            sum += l;
        }
        let mean = if n > 0 { sum / (n as f32) } else { 0.0 };
        let var = gray.iter().map(|v| (v - mean) * (v - mean)).sum::<f32>();

        let cols = 6usize.min(w.max(1));
        let rows = 4usize.min(h.max(1));
        let mut keypoints = Vec::with_capacity(cols * rows);

        if w >= 2 && h >= 2 {
            if var < 1e-4 {
                // Flat template: pick up to 16 evenly spaced grid pixels
                let fcols = 4usize.min(w);
                let frows = 4usize.min(h);
                for ry in 0..frows {
                    let ty = ((ry * 2 + 1) * h / (frows * 2)).min(h - 1);
                    for rx in 0..fcols {
                        let tx = ((rx * 2 + 1) * w / (fcols * 2)).min(w - 1);
                        let i = (ty * w + tx) * 4;
                        keypoints.push((tx, ty, bgra[i], bgra[i + 1], bgra[i + 2]));
                    }
                }
            } else {
                let mut bright = Vec::new();
                let mut dark = Vec::new();
                for ry in 0..rows {
                    let y0 = ry * h / rows;
                    let y1 = ((ry + 1) * h / rows).max(y0 + 1).min(h);
                    for rx in 0..cols {
                        let x0 = rx * w / cols;
                        let x1 = ((rx + 1) * w / cols).max(x0 + 1).min(w);
                        let mut best_abs = -1.0f32;
                        let mut best_signed = 0.0f32;
                        let mut bx = x0;
                        let mut by = y0;
                        for ty in y0..y1 {
                            let row_off = ty * w;
                            for tx in x0..x1 {
                                let signed = gray[row_off + tx] - mean;
                                let mag = signed.abs();
                                if mag > best_abs {
                                    best_abs = mag;
                                    best_signed = signed;
                                    bx = tx;
                                    by = ty;
                                }
                            }
                        }
                        let i = (by * w + bx) * 4;
                        let kp = (best_abs, bx, by, bgra[i], bgra[i + 1], bgra[i + 2]);
                        if best_signed >= 0.0 {
                            bright.push(kp);
                        } else {
                            dark.push(kp);
                        }
                    }
                }
                bright.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
                dark.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
                let max_len = bright.len().max(dark.len());
                for idx in 0..max_len {
                    if let Some(&(_, tx, ty, b, g, r)) = bright.get(idx) {
                        keypoints.push((tx, ty, b, g, r));
                    }
                    if let Some(&(_, tx, ty, b, g, r)) = dark.get(idx) {
                        keypoints.push((tx, ty, b, g, r));
                    }
                }
                keypoints.truncate(24);
            }
        }

        Self {
            width,
            height,
            bgra,
            gray,
            mean,
            var,
            keypoints,
        }
    }
}

struct CachedTemplate {
    mtime: Option<SystemTime>,
    image: TemplateImage,
}

static TEMPLATE_CACHE: OnceLock<Mutex<HashMap<String, CachedTemplate>>> = OnceLock::new();

fn save_bgra_png(img: &CapturedImage, save_path: &str) -> Result<(), String> {
    let path = Path::new(save_path);
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent).map_err(|e| format!("创建模板目录失败: {e}"))?;
        }
    }
    let file = File::create(path).map_err(|e| format!("创建模板 PNG 文件失败: {e}"))?;
    let w = BufWriter::new(file);
    let mut encoder = png::Encoder::new(w, img.width, img.height);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder
        .write_header()
        .map_err(|e| format!("写入 PNG 文件头失败: {e}"))?;

    let mut rgba = vec![0u8; img.bgra.len()];
    for i in (0..img.bgra.len()).step_by(4) {
        rgba[i] = img.bgra[i + 2];
        rgba[i + 1] = img.bgra[i + 1];
        rgba[i + 2] = img.bgra[i];
        rgba[i + 3] = 255;
    }
    writer
        .write_image_data(&rgba)
        .map_err(|e| format!("写入 PNG 像素数据失败: {e}"))?;
    Ok(())
}

fn load_template_png(path: &str) -> Result<TemplateImage, String> {
    let file = File::open(path).map_err(|e| format!("无法打开模板图片 ({path}): {e}"))?;
    let mut decoder = png::Decoder::new(file);
    decoder.set_transformations(png::Transformations::normalize_to_color8());
    let mut reader = decoder
        .read_info()
        .map_err(|e| format!("读取模板 PNG 信息失败: {e}"))?;
    let mut buf = vec![0u8; reader.output_buffer_size()];
    let info = reader
        .next_frame(&mut buf)
        .map_err(|e| format!("解码模板 PNG 失败: {e}"))?;
    let bytes = &buf[..info.buffer_size()];
    let pixel_count = (info.width as usize) * (info.height as usize);
    let mut bgra = vec![0u8; pixel_count * 4];
    match info.color_type {
        png::ColorType::Rgba => {
            for i in 0..pixel_count {
                bgra[i * 4] = bytes[i * 4 + 2];
                bgra[i * 4 + 1] = bytes[i * 4 + 1];
                bgra[i * 4 + 2] = bytes[i * 4];
                bgra[i * 4 + 3] = 255;
            }
        }
        png::ColorType::Rgb => {
            for i in 0..pixel_count {
                bgra[i * 4] = bytes[i * 3 + 2];
                bgra[i * 4 + 1] = bytes[i * 3 + 1];
                bgra[i * 4 + 2] = bytes[i * 3];
                bgra[i * 4 + 3] = 255;
            }
        }
        png::ColorType::GrayscaleAlpha => {
            for i in 0..pixel_count {
                let v = bytes[i * 2];
                bgra[i * 4] = v;
                bgra[i * 4 + 1] = v;
                bgra[i * 4 + 2] = v;
                bgra[i * 4 + 3] = 255;
            }
        }
        png::ColorType::Grayscale => {
            for i in 0..pixel_count {
                let v = bytes[i];
                bgra[i * 4] = v;
                bgra[i * 4 + 1] = v;
                bgra[i * 4 + 2] = v;
                bgra[i * 4 + 3] = 255;
            }
        }
        other => return Err(format!("不支持的模板 PNG 色彩格式: {other:?}")),
    }
    Ok(TemplateImage::from_bgra(info.width, info.height, bgra))
}

fn load_template_cached(path: &str) -> Result<TemplateImage, String> {
    let mtime = fs::metadata(path).ok().and_then(|m| m.modified().ok());
    let cache = TEMPLATE_CACHE.get_or_init(|| Mutex::new(HashMap::new()));
    if let Ok(guard) = cache.lock() {
        if let Some(entry) = guard.get(path) {
            if entry.mtime == mtime && mtime.is_some() {
                return Ok(entry.image.clone());
            }
        }
    }
    let img = load_template_png(path)?;
    if let Ok(mut guard) = cache.lock() {
        guard.insert(
            path.to_string(),
            CachedTemplate {
                mtime,
                image: img.clone(),
            },
        );
    }
    Ok(img)
}

pub fn save_bgra_rect_as_png(
    img: &CapturedImage,
    rect: ScreenRect,
    save_path: &str,
) -> Result<ScreenRect, String> {
    if img.width == 0 || img.height == 0 {
        return Err("截图为空，无法裁剪模板".to_string());
    }
    let img_r = img.origin_x.saturating_add(img.width as i32);
    let img_b = img.origin_y.saturating_add(img.height as i32);
    let x0 = rect.x.clamp(img.origin_x, img_r.saturating_sub(1));
    let y0 = rect.y.clamp(img.origin_y, img_b.saturating_sub(1));
    let x1 = rect.x.saturating_add(rect.width as i32).clamp(x0 + 1, img_r);
    let y1 = rect.y.saturating_add(rect.height as i32).clamp(y0 + 1, img_b);
    let cw = (x1 - x0) as u32;
    let ch = (y1 - y0) as u32;
    let mut cropped = Vec::with_capacity((cw as usize) * (ch as usize) * 4);
    let src_w = img.width as usize;
    for sy in y0..y1 {
        let dy = (sy - img.origin_y) as usize;
        let start = (dy * src_w + (x0 - img.origin_x) as usize) * 4;
        let end = start + (cw as usize) * 4;
        cropped.extend_from_slice(&img.bgra[start..end]);
    }
    let out_img = CapturedImage {
        origin_x: x0,
        origin_y: y0,
        width: cw,
        height: ch,
        bgra: cropped,
    };
    save_bgra_png(&out_img, save_path)?;
    Ok(ScreenRect {
        x: x0,
        y: y0,
        width: cw,
        height: ch,
    })
}

pub fn capture_template_png(save_path: &str) -> Result<Option<ScreenRect>, String> {
    let Some(rect) = crate::snipper::pick_screen_region()? else {
        return Ok(None);
    };
    // Allow DWM to finish clearing the translucent snipper overlay before capture
    std::thread::sleep(std::time::Duration::from_millis(50));
    let img = capture_bgra(Some(rect))?;
    save_bgra_png(&img, save_path)?;
    Ok(Some(rect))
}

fn eval_patch_score_bgra(
    haystack: &CapturedImage,
    tpl: &TemplateImage,
    ox: usize,
    oy: usize,
) -> f32 {
    let hw = haystack.width as usize;
    let tw = tpl.width as usize;
    let th = tpl.height as usize;
    let step = if tw * th > 40_000 { 2usize } else { 1usize };

    let mut n = 0.0f32;
    let mut sum_h = 0.0f32;
    let mut sum_h2 = 0.0f32;
    let mut sum_t = 0.0f32;
    let mut sum_t2 = 0.0f32;
    let mut sum_ht = 0.0f32;
    let mut color_diff = 0u64;

    let mut ty = 0usize;
    while ty < th {
        let h_row = (oy + ty) * hw + ox;
        let t_row = ty * tw;
        let mut tx = 0usize;
        while tx < tw {
            let hi = (h_row + tx) * 4;
            let ti = t_row + tx;
            let ti4 = ti * 4;

            let hb = haystack.bgra[hi];
            let hg = haystack.bgra[hi + 1];
            let hr = haystack.bgra[hi + 2];
            let tb = tpl.bgra[ti4];
            let tg = tpl.bgra[ti4 + 1];
            let tr = tpl.bgra[ti4 + 2];

            let hv = 0.114 * (hb as f32) + 0.587 * (hg as f32) + 0.299 * (hr as f32);
            let tv = tpl.gray[ti];
            sum_h += hv;
            sum_h2 += hv * hv;
            sum_t += tv;
            sum_t2 += tv * tv;
            sum_ht += hv * tv;
            color_diff += hb.abs_diff(tb) as u64
                + hg.abs_diff(tg) as u64
                + hr.abs_diff(tr) as u64;
            n += 1.0;

            tx += step;
        }
        ty += step;
    }

    if n < 1.0 {
        return 0.0;
    }
    let color_sim = (1.0 - (color_diff as f32) / (n * 3.0 * 255.0)).clamp(0.0, 1.0);
    let mean_t = if step == 1 { tpl.mean } else { sum_t / n };
    let var_t = if step == 1 {
        tpl.var
    } else {
        (sum_t2 - n * mean_t * mean_t).max(0.0)
    };
    if var_t < 1e-4 {
        return color_sim;
    }

    let mean_h = sum_h / n;
    let var_h = (sum_h2 - n * mean_h * mean_h).max(0.0);
    let zncc = if var_h < 1e-4 {
        0.0
    } else {
        let cov = sum_ht - n * mean_h * mean_t;
        (cov / (var_t * var_h).sqrt()).clamp(-1.0, 1.0)
    };
    (zncc.max(0.0) * 0.65 + color_sim * 0.35).clamp(0.0, 1.0)
}

fn match_template_in_bgra(
    haystack: &CapturedImage,
    tpl: &TemplateImage,
    threshold: f32,
) -> (f32, Option<ScreenRect>) {
    if tpl.width < 2
        || tpl.height < 2
        || tpl.width > haystack.width
        || tpl.height > haystack.height
    {
        return (0.0, None);
    }

    let hw = haystack.width as usize;
    let hh = haystack.height as usize;
    let tw = tpl.width as usize;
    let th = tpl.height as usize;
    let max_x = hw - tw;
    let max_y = hh - th;
    let hay_stride = hw * 4;
    let bgra = &haystack.bgra;

    let kp_offsets: Vec<(usize, u8, u8, u8)> = tpl
        .keypoints
        .iter()
        .map(|&(tx, ty, b, g, r)| ((ty * hw + tx) * 4, b, g, r))
        .collect();
    let k = kp_offsets.len().max(1);
    let max_avg_chan_diff = ((1.0 - threshold.clamp(0.0, 1.0)) * 255.0 * 1.9).clamp(26.0, 100.0);
    let budget_total = ((k as f32) * 3.0 * max_avg_chan_diff).round() as u32;
    let budget_4 = if k >= 6 {
        (4.0 * 3.0 * max_avg_chan_diff * 1.35).round() as u32
    } else {
        budget_total
    };

    let min_sep = (tw.min(th) / 2).max(6);
    let mut candidates: Vec<(u32, usize, usize)> = Vec::new();
    let mut fallback_best = (u32::MAX, 0usize, 0usize);

    // Stage 1: Exact 1x sparse-keypoint cascade scan (zero downsample phase shift)
    for oy in 0..=max_y {
        let row_base = oy * hay_stride;
        let check_fb_y = oy % 8 == 0;
        for ox in 0..=max_x {
            let base = row_base + ox * 4;
            let mut diff = 0u32;
            let mut ok = true;
            for (idx, &(off, tb, tg, tr)) in kp_offsets.iter().enumerate() {
                let p = base + off;
                diff += bgra[p].abs_diff(tb) as u32
                    + bgra[p + 1].abs_diff(tg) as u32
                    + bgra[p + 2].abs_diff(tr) as u32;
                if (idx == 3 && diff > budget_4) || diff > budget_total {
                    ok = false;
                    break;
                }
            }
            if ok {
                let mut merged = false;
                for cand in &mut candidates {
                    if cand.1.abs_diff(ox) <= min_sep && cand.2.abs_diff(oy) <= min_sep {
                        if diff < cand.0 {
                            *cand = (diff, ox, oy);
                        }
                        merged = true;
                        break;
                    }
                }
                if !merged {
                    candidates.push((diff, ox, oy));
                }
            } else if check_fb_y && ox % 8 == 0 {
                let mut fb_diff = 0u32;
                for &(off, tb, tg, tr) in &kp_offsets {
                    let p = base + off;
                    fb_diff += bgra[p].abs_diff(tb) as u32
                        + bgra[p + 1].abs_diff(tg) as u32
                        + bgra[p + 2].abs_diff(tr) as u32;
                }
                if fb_diff < fallback_best.0 {
                    fallback_best = (fb_diff, ox, oy);
                }
            }
        }
    }

    let used_fallback = candidates.is_empty();
    if used_fallback {
        candidates.push(fallback_best);
    } else {
        candidates.sort_by_key(|c| c.0);
        candidates.truncate(16);
    }

    // Stage 2: Exact 1x full ZNCC + RGB similarity verification
    let mut best_score = 0.0f32;
    let mut best_pos = (0usize, 0usize);
    for &(_, cx, cy) in &candidates {
        if used_fallback {
            let sx = cx.saturating_sub(1);
            let ex = (cx + 1).min(max_x);
            let sy = cy.saturating_sub(1);
            let ey = (cy + 1).min(max_y);
            for fy in sy..=ey {
                for fx in sx..=ex {
                    let s = eval_patch_score_bgra(haystack, tpl, fx, fy);
                    if s > best_score {
                        best_score = s;
                        best_pos = (fx, fy);
                    }
                }
            }
        } else {
            let s = eval_patch_score_bgra(haystack, tpl, cx, cy);
            if s > best_score {
                best_score = s;
                best_pos = (cx, cy);
            }
        }
    }

    (
        best_score,
        Some(ScreenRect {
            x: haystack.origin_x + best_pos.0 as i32,
            y: haystack.origin_y + best_pos.1 as i32,
            width: tpl.width,
            height: tpl.height,
        }),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_and_find_cjk_word_span_center() {
        let norm = normalize_ocr_text("点 击   继 续 ABC");
        assert_eq!(norm, "点击继续abc");

        let boxes = vec![
            WordBox { start_char: 0, end_char: 1, x: 10.0, y: 20.0, w: 20.0, h: 30.0 },
            WordBox { start_char: 1, end_char: 2, x: 30.0, y: 20.0, w: 20.0, h: 30.0 },
            WordBox { start_char: 2, end_char: 3, x: 50.0, y: 20.0, w: 20.0, h: 30.0 },
            WordBox { start_char: 3, end_char: 4, x: 70.0, y: 20.0, w: 20.0, h: 30.0 },
        ];
        // "继续" spans chars 2..4 -> x from 50 to 90 (center 70), y from 20 to 50 (center 35)
        let center = find_word_span_center("点击继续", "继续", &boxes).unwrap();
        assert_eq!(center, (70.0, 35.0));
    }

    #[test]
    fn transform_and_inverse_coordinate_roundtrip() {
        let src = CapturedImage {
            origin_x: 100,
            origin_y: 50,
            width: 2000,
            height: 1086,
            bgra: vec![128u8; 2000 * 1086 * 4],
        };
        let max_dim = 2600;
        let params = TransformParams {
            sub_x: 900,
            sub_y: 0,
            sub_w: 1100,
            sub_h: 600,
            scale: 2.0,
            shear_x: 0.16,
            pad: 24,
            invert_gray: false,
        };
        let tf = transform_bgra(&src, params, max_dim);
        assert!(tf.width <= max_dim);
        assert!(tf.height <= max_dim);

        let local_x = 1220.0 - 900.0;
        let local_y = 188.0 - 0.0;
        let ry = local_y * tf.eff_scale;
        let dx = tf.pad as f64 + local_x * tf.eff_scale + tf.shear_x * ry;
        let dy = tf.pad as f64 + ry;

        let (sx, sy) = map_to_screen_coords(
            &tf,
            src.origin_x,
            src.origin_y,
            src.width,
            src.height,
            dx,
            dy,
        );
        assert_eq!((sx, sy), (src.origin_x + 1220, src.origin_y + 188));

        let mapped_rect = map_rect_to_screen(
            &tf,
            src.origin_x,
            src.origin_y,
            src.width,
            src.height,
            dx - 40.0,
            dy - 20.0,
            dx + 40.0,
            dy + 20.0,
        );
        assert!(mapped_rect.width >= 30 && mapped_rect.height >= 15);
    }

    #[test]
    fn mask_rect_in_bgra_only_clears_overlapping_area() {
        let mut img = CapturedImage {
            origin_x: 100,
            origin_y: 200,
            width: 10,
            height: 10,
            bgra: vec![200u8; 10 * 10 * 4],
        };
        mask_rect_in_bgra(&mut img, (105, 204, 120, 208));

        let px = |x: usize, y: usize| -> [u8; 4] {
            let i = (y * 10 + x) * 4;
            [img.bgra[i], img.bgra[i + 1], img.bgra[i + 2], img.bgra[i + 3]]
        };
        assert_eq!(px(4, 4), [200, 200, 200, 200]);
        assert_eq!(px(5, 3), [200, 200, 200, 200]);
        assert_eq!(px(5, 4), [17, 20, 31, 255]);
        assert_eq!(px(9, 7), [17, 20, 31, 255]);
        assert_eq!(px(5, 8), [200, 200, 200, 200]);
    }

    #[test]
    fn template_matching_finds_exact_and_rejects_wrong_color() {
        let mut hay = CapturedImage {
            origin_x: 100,
            origin_y: 50,
            width: 320,
            height: 240,
            bgra: vec![30u8; 320 * 240 * 4],
        };
        let tpl_w = 24u32;
        let tpl_h = 16u32;
        let mut tpl_bgra = vec![0u8; (tpl_w * tpl_h * 4) as usize];

        // Paint a colorful diagonal badge template (blue-gold gradient)
        for y in 0..tpl_h {
            for x in 0..tpl_w {
                let idx = ((y * tpl_w + x) * 4) as usize;
                let diag = (x + y) % 8 < 4;
                tpl_bgra[idx] = if diag { 230 } else { 40 }; // B
                tpl_bgra[idx + 1] = if diag { 140 } else { 200 }; // G
                tpl_bgra[idx + 2] = if diag { 30 } else { 245 }; // R
                tpl_bgra[idx + 3] = 255;
            }
        }
        // Place exact copy at unaligned coordinate (183, 121)
        for y in 0..tpl_h {
            for x in 0..tpl_w {
                let src_i = ((y * tpl_w + x) * 4) as usize;
                let dst_i = (((121 + y) * hay.width + (183 + x)) * 4) as usize;
                hay.bgra[dst_i..dst_i + 4].copy_from_slice(&tpl_bgra[src_i..src_i + 4]);
            }
        }
        let tpl = TemplateImage::from_bgra(tpl_w, tpl_h, tpl_bgra.clone());
        let (score, rect) = match_template_in_bgra(&hay, &tpl, 0.85);
        assert!(score > 0.99, "expected >0.99, got {score}");
        assert_eq!(
            rect,
            Some(ScreenRect {
                x: 100 + 183,
                y: 50 + 121,
                width: tpl_w,
                height: tpl_h,
            })
        );

        // Slightly brightness-shifted (+12) copy must still match >= 0.90
        let mut bright_hay = CapturedImage {
            origin_x: 0,
            origin_y: 0,
            width: 320,
            height: 240,
            bgra: vec![30u8; 320 * 240 * 4],
        };
        for y in 0..tpl_h {
            for x in 0..tpl_w {
                let src_i = ((y * tpl_w + x) * 4) as usize;
                let dst_i = (((73 + y) * bright_hay.width + (91 + x)) * 4) as usize;
                bright_hay.bgra[dst_i] = tpl_bgra[src_i].saturating_add(12);
                bright_hay.bgra[dst_i + 1] = tpl_bgra[src_i + 1].saturating_add(12);
                bright_hay.bgra[dst_i + 2] = tpl_bgra[src_i + 2].saturating_add(12);
                bright_hay.bgra[dst_i + 3] = 255;
            }
        }
        let (bright_score, bright_rect) = match_template_in_bgra(&bright_hay, &tpl, 0.85);
        assert!(
            bright_score >= 0.90,
            "expected brightness-shifted >= 0.90, got {bright_score}"
        );
        assert_eq!(
            bright_rect,
            Some(ScreenRect {
                x: 91,
                y: 73,
                width: tpl_w,
                height: tpl_h,
            })
        );

        // Wrong-color decoy with identical spatial pattern must score below 0.85
        let mut decoy_bgra = vec![0u8; tpl_bgra.len()];
        for i in (0..tpl_bgra.len()).step_by(4) {
            decoy_bgra[i] = tpl_bgra[i + 2]; // swap B and R
            decoy_bgra[i + 1] = 255 - tpl_bgra[i + 1];
            decoy_bgra[i + 2] = tpl_bgra[i];
            decoy_bgra[i + 3] = 255;
        }
        let decoy = TemplateImage::from_bgra(tpl_w, tpl_h, decoy_bgra);
        let (decoy_score, _) = match_template_in_bgra(&hay, &decoy, 0.85);
        assert!(
            decoy_score < 0.85,
            "expected wrong-color decoy < 0.85, got {decoy_score}"
        );
    }

    fn render_text_canvas_bgra(
        width: u32,
        height: u32,
        lines: &[(&str, i32, i32, i32)],
    ) -> Vec<u8> {
        use windows_sys::Win32::Foundation::RECT;
        use windows_sys::Win32::Graphics::Gdi::{
            CreateFontW, CreateSolidBrush, FillRect, SetBkMode, SetTextColor, CLEARTYPE_QUALITY,
            CLIP_DEFAULT_PRECIS, DEFAULT_CHARSET, DEFAULT_PITCH, FF_SWISS, FW_BOLD,
            OUT_DEFAULT_PRECIS, TRANSPARENT,
        };
        use windows_sys::Win32::Graphics::Gdi::{DrawTextW, DT_LEFT, DT_NOCLIP, DT_SINGLELINE, DT_TOP};

        unsafe {
            let mem_dc = CreateCompatibleDC(std::ptr::null_mut());
            assert!(!mem_dc.is_null(), "CreateCompatibleDC failed");

            let mut bmi: BITMAPINFO = std::mem::zeroed();
            bmi.bmiHeader = BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width as i32,
                biHeight: -(height as i32),
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB,
                biSizeImage: 0,
                biXPelsPerMeter: 0,
                biYPelsPerMeter: 0,
                biClrUsed: 0,
                biClrImportant: 0,
            };
            let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
            let dib = CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &mut bits, std::ptr::null_mut(), 0);
            assert!(!dib.is_null() && !bits.is_null(), "CreateDIBSection failed");

            let old_obj = SelectObject(mem_dc, dib as _);

            let bg_brush = CreateSolidBrush(0x00F4F4F4);
            let full = RECT {
                left: 0,
                top: 0,
                right: width as i32,
                bottom: height as i32,
            };
            FillRect(mem_dc, &full, bg_brush);
            DeleteObject(bg_brush as _);

            SetBkMode(mem_dc, TRANSPARENT as i32);
            SetTextColor(mem_dc, 0x00181818);

            let face: Vec<u16> = "Microsoft YaHei UI\0".encode_utf16().collect();
            for &(text, x, y, font_px) in lines {
                let font = CreateFontW(
                    -font_px,
                    0,
                    0,
                    0,
                    FW_BOLD as i32,
                    0,
                    0,
                    0,
                    DEFAULT_CHARSET as u32,
                    OUT_DEFAULT_PRECIS as u32,
                    CLIP_DEFAULT_PRECIS as u32,
                    CLEARTYPE_QUALITY as u32,
                    (DEFAULT_PITCH | FF_SWISS) as u32,
                    face.as_ptr(),
                );
                let old_font = SelectObject(mem_dc, font as _);
                let mut wide: Vec<u16> = text.encode_utf16().collect();
                let mut rc = RECT {
                    left: x,
                    top: y,
                    right: width as i32,
                    bottom: height as i32,
                };
                DrawTextW(
                    mem_dc,
                    wide.as_mut_ptr(),
                    wide.len() as i32,
                    &mut rc,
                    DT_LEFT | DT_TOP | DT_SINGLELINE | DT_NOCLIP,
                );
                SelectObject(mem_dc, old_font);
                DeleteObject(font as _);
            }

            let byte_len = (width as usize) * (height as usize) * 4;
            let mut out = vec![0u8; byte_len];
            std::ptr::copy_nonoverlapping(bits as *const u8, out.as_mut_ptr(), byte_len);

            SelectObject(mem_dc, old_obj);
            DeleteObject(dib as _);
            DeleteDC(mem_dc);
            out
        }
    }

    fn rotate_bgra_cw(
        src: &[u8],
        w: u32,
        h: u32,
        angle_deg: f64,
    ) -> Vec<u8> {
        let mut dst = vec![244u8; (w as usize) * (h as usize) * 4];
        for i in (3..dst.len()).step_by(4) {
            dst[i] = 255;
        }
        let cx = w as f64 * 0.5;
        let cy = h as f64 * 0.5;
        let (sin_a, cos_a) = angle_deg.to_radians().sin_cos();
        for dy in 0..h {
            let vy = dy as f64 - cy;
            for dx in 0..w {
                let vx = dx as f64 - cx;
                // Inverse rotation (-angle_deg) to sample source pixel
                let sx = cx + vx * cos_a + vy * sin_a;
                let sy = cy - vx * sin_a + vy * cos_a;
                if sx >= 0.0 && sx < (w - 1) as f64 && sy >= 0.0 && sy < (h - 1) as f64 {
                    let x0 = sx.floor() as usize;
                    let y0 = sy.floor() as usize;
                    let fx = sx - x0 as f64;
                    let fy = sy - y0 as f64;
                    let i00 = (y0 * w as usize + x0) * 4;
                    let i10 = i00 + 4;
                    let i01 = i00 + (w as usize) * 4;
                    let i11 = i01 + 4;
                    let di = ((dy * w + dx) as usize) * 4;
                    for c in 0..3 {
                        let v = src[i00 + c] as f64 * (1.0 - fx) * (1.0 - fy)
                            + src[i10 + c] as f64 * fx * (1.0 - fy)
                            + src[i01 + c] as f64 * (1.0 - fx) * fy
                            + src[i11 + c] as f64 * fx * fy;
                        dst[di + c] = v.round().clamp(0.0, 255.0) as u8;
                    }
                    dst[di + 3] = 255;
                }
            }
        }
        dst
    }

    fn dark_pixel_centroid(bgra: &[u8], w: u32, h: u32, x0: u32, y0: u32, x1: u32, y1: u32) -> (f64, f64) {
        let mut sx = 0.0;
        let mut sy = 0.0;
        let mut weight = 0.0;
        for y in y0.min(h)..y1.min(h) {
            for x in x0.min(w)..x1.min(w) {
                let i = ((y * w + x) as usize) * 4;
                let lum = 0.114 * bgra[i] as f64 + 0.587 * bgra[i + 1] as f64 + 0.299 * bgra[i + 2] as f64;
                if lum < 180.0 {
                    let wt = 255.0 - lum;
                    sx += x as f64 * wt;
                    sy += y as f64 * wt;
                    weight += wt;
                }
            }
        }
        assert!(weight > 0.0, "no dark pixels found in region");
        (sx / weight, sy / weight)
    }

    #[test]
    fn ocr_text_angle_inverse_rotation_matches_real_engine() {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }
        let engine = create_ocr_engine().expect("Windows OCR engine must be available");
        let max_dim = OcrEngine::MaxImageDimension().unwrap_or(2600);

        let w = 1600u32;
        let h = 900u32;
        let upright_bgra = render_text_canvas_bgra(
            w,
            h,
            &[
                ("厨房准备菜单列表", 120, 100, 44),
                ("点击继续制作美味料理", 120, 260, 44),
                ("花茶与甜点制作中请稍候", 120, 440, 44),
                ("确认配方无误后出发", 120, 620, 44),
                ("开始烹饪", 1260, 740, 44),
            ],
        );
        let (true_ux, true_uy) = dark_pixel_centroid(&upright_bgra, w, h, 1230, 710, 1580, 840);
        let needle = normalize_ocr_text("开始烹饪");

        for angle_deg in [5.0_f64, -5.0_f64] {
            let rot_bgra = rotate_bgra_cw(&upright_bgra, w, h, angle_deg);
            let src = CapturedImage {
                origin_x: 0,
                origin_y: 0,
                width: w,
                height: h,
                bgra: rot_bgra,
            };
            let tf = transform_bgra(
                &src,
                TransformParams {
                    sub_x: 0,
                    sub_y: 0,
                    sub_w: w,
                    sub_h: h,
                    scale: 1.0,
                    shear_x: 0.0,
                    pad: 0,
                    invert_gray: false,
                },
                max_dim,
            );
            let out = run_ocr_pass(&engine, &tf, 0, 0, w, h, &needle).expect("run_ocr_pass");
            let (exp_x, exp_y) = unrotate_ocr_point(true_ux, true_uy, w, h, angle_deg);
            let cx = out.center_x.expect("should match 开始烹饪 on rotated image") as f64;
            let cy = out.center_y.expect("should match 开始烹饪 on rotated image") as f64;
            let err = ((cx - exp_x).powi(2) + (cy - exp_y).powi(2)).sqrt();
            eprintln!(
                "angle={angle_deg:+.1} detected={:+.3} expected=({exp_x:.1},{exp_y:.1}) got=({cx:.1},{cy:.1}) err={err:.1}px rect={:?}",
                out.text_angle_deg, out.match_rect
            );
            assert!(
                out.text_angle_deg.abs() > 1.0,
                "expected Windows OcrEngine to detect non-zero TextAngle for {angle_deg:+.1}°, got {}",
                out.text_angle_deg
            );
            assert!(
                err <= 20.0,
                "angle={angle_deg:+.1}° mapped center ({cx:.1},{cy:.1}) too far from expected ({exp_x:.1},{exp_y:.1}), err={err:.1}px"
            );
        }

        // Also test Pass 2 horizontal shear (shear_x = 0.16) on upright text
        let src_upright = CapturedImage {
            origin_x: 0,
            origin_y: 0,
            width: w,
            height: h,
            bgra: upright_bgra,
        };
        let tf_shear = transform_bgra(
            &src_upright,
            TransformParams {
                sub_x: 0,
                sub_y: 0,
                sub_w: w,
                sub_h: h,
                scale: 1.0,
                shear_x: 0.16,
                pad: 0,
                invert_gray: false,
            },
            max_dim,
        );
        let out_shear =
            run_ocr_pass(&engine, &tf_shear, 0, 0, w, h, &needle).expect("run_ocr_pass shear");
        let cx = out_shear.center_x.expect("should match 开始烹饪 on sheared image") as f64;
        let cy = out_shear.center_y.expect("should match 开始烹饪 on sheared image") as f64;
        let shear_err = ((cx - true_ux).powi(2) + (cy - true_uy).powi(2)).sqrt();
        eprintln!(
            "shear_x=0.16 detected={:+.3} expected=({true_ux:.1},{true_uy:.1}) got=({cx:.1},{cy:.1}) err={shear_err:.1}px rect={:?}",
            out_shear.text_angle_deg, out_shear.match_rect
        );
        assert!(
            shear_err <= 20.0,
            "shear_x=0.16 mapped center ({cx:.1},{cy:.1}) too far from expected ({true_ux:.1},{true_uy:.1}), err={shear_err:.1}px"
        );
    }
}
