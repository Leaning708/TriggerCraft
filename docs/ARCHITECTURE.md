# TriggerCraft 架构说明

## 1. 工作区模块与依赖关系

```mermaid
flowchart TD
    UI["Flutter Desktop App (app/)"] -->|"C-ABI FFI"| FFI["autoclicker-ffi (crates/ffi)"]
    FFI --> Core["autoclicker-core (crates/core)"]
    FFI --> Router["DeviceRouter"]
    Router -->|"Local Mode"| Win["autoclicker-platform-windows"]
    Router -->|"ADB Mode"| Adb["autoclicker-platform-adb"]
    Win --> Core
    Adb --> Core
    Adb -->|"scrcpy-server v3.1 (H.264 + Control)"| Phone["Android Device"]
```

- **`autoclicker-core`**：零平台依赖，定义 `MacroScript`、`MacroStep`、`ConditionBranch`、`ClickJitterConfig`、`PlaybackOptions`、`Humanizer`、`MonitorTracker`、`EngineController` 以及所有硬件抽象 Trait：`InputDriver`、`VisionBackend`、`VisualOverlayBackend`、`SystemPowerBackend`、`RecorderBackend`、`SoundFeedback`、`InterruptibleTimer`。
- **`autoclicker-platform-windows`**：
  - `input.rs`：扫描码 + 虚拟桌面坐标归一化 `SendInput`。
  - `vision.rs`：拆分出 `ScreenCapturer` trait（`WindowsGdiCapturer` + `WindowsVisionBackend::with_capturer`），上层复用 Windows WinRT OCR（含 `OcrResult::TextAngle()` 逆旋转纠偏）与彩色 ZNCC 模板匹配。
  - `overlay.rs`：`UpdateLayeredWindow` + `WS_EX_TRANSPARENT` + `WDA_EXCLUDEFROMCAPTURE` 点击穿透且防截图叠加层。
  - `system.rs`：提权检测、窗口置顶、`WindowsSystemPowerBackend`（`ExitWindowsEx`、`SetSuspendState`、`LockWorkStation`）。
- **`autoclicker-platform-adb`**：
  - `adb.rs`：`adb` / `scrcpy-server` 路径解析（自动查找 `tools/scrcpy/` 与 `PATH`）、`CREATE_NO_WINDOW` 静默执行、设备枚举、无线配对 (`adb pair`)、mDNS 自动发现、已记住地址快速 TCP 探测重连（600ms 超时）、一键 `adb tcpip 5555`。
  - `protocol.rs`：`scrcpy v3.1` 精确大端序二进制协议编码/解码。
  - `session.rs`：`scrcpy-server` 生命周期管理、双 Socket 握手、控制通道排空线程、`openh264 v0.9.11` 实时 H.264 解码线程（SPS/PPS 缓存）、区域 BGRA 裁剪与模板 PNG 导出。
- **`autoclicker-ffi`**：
  - `router.rs`：进程级共享 `DeviceRouter`（`OnceLock<Arc<DeviceRouter>>`），让主引擎和 Isolate 中的 `ac_test_ocr_json` / `ac_test_image_match_json` 始终路由到当前活跃设备。
  - `lib.rs`：导出 C-ABI 接口，包括零 Churn 缓冲复用的 `ac_adb_copy_latest_frame`。

## 2. 视觉识别与坐标精度

### OCR 多 Pass 与 `TextAngle` 逆旋转
`WindowsVisionBackend::find_text` 依次执行：
1. Pass 1：正立原图（小 ROI 放大 `2x` + `24px` 边距）；
2. Pass 2：水平斜切纠偏（`shear_x = 0.16`），针对游戏斜体字；
3. Pass 3（仅小 ROI）：反色灰度 + 斜切；
4. Pass 4（全屏）：2×2 重叠分块放大斜切。

Windows `OcrEngine` 在检测到倾斜角时会返回以图像中心 `(W/2, H/2)` 为原点、经 `-TextAngle` 摆正后的 `BoundingRect`。`unrotate_ocr_point` 会先按 `text_angle_deg` 逆映射回预处理坐标，再通过 `map_to_screen_coords` 还原 `shear_x` / `pad` / `eff_scale`，避免右下角目标向右上偏移。

### 两级拟人抖动与叠加层
- **宏级默认**：`vision_click_ratio`（默认 `60%`）、`vision_max_jitter_px`（默认 `0` 不限）、`show_visual_overlay`（默认 `false`）。
- **步骤级覆盖**：`ClickJitterConfig::{Inherit, Exact, Radius{radius_x, radius_y}, RectRatio{ratio_x, ratio_y, max_px}}`。
- **叠加层生命周期**：下一步触发时自动替换上一步（`ttl_ms = 0`），编辑器预览 `ttl_ms = 3000`；在 ADB 模式下标记保存在 `DeviceRouter::adb_overlay`，由 Flutter `LivePhoneViewport` 按设备分辨率实时绘制。

## 3. `scrcpy-server v3.1` 线协议摘要

启动参数：
```text
CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 3.1 \
  scid=<8位hex> tunnel_forward=true audio=false video=true control=true \
  video_codec=h264 max_size=<size> max_fps=<fps> video_bit_rate=<bps> \
  stay_awake=true cleanup=true send_dummy_byte=true send_device_meta=true \
  send_codec_meta=true send_frame_meta=true
```

- **握手顺序**（`tunnel_forward=true`）：
  1. 连接第 1 个 Socket（`video_stream`），读取 1 字节 dummy byte；
  2. 读取 64 字节 UTF-8 设备名；
  3. 读取 12 字节视频头：`codec_id(u32)`、`width(u32)`、`height(u32)`（H.264 = `0x68323634`）；
  4. 连接第 2 个 Socket（`control_stream`），无 dummy byte。
- **视频帧头（12B BE）**：`pts_and_flags(u64)` + `packet_size(u32)`，`bit63 = CONFIG (SPS/PPS)`，`bit62 = KEY_FRAME`。
- **控制指令（BE）**：
  - `INJECT_TOUCH_EVENT`（type `2`，**32 字节**）：`action(u8)`、`pointer_id(u64)`、`x(i32)`、`y(i32)`、`screen_w(u16)`、`screen_h(u16)`、`pressure(u16)`、`action_button(u32)`、`buttons(u32)`。
  - `INJECT_KEYCODE`（type `0`，**14 字节**）：`action(u8)`、`keycode(u32)`、`repeat(u32)`、`metastate(u32)`。
  - `SET_DISPLAY_POWER`（type `10`，**2 字节**）：`on(u8)`。

## 4. Flutter 客户端与数据持久化

- 状态中心：`app/lib/state/app_store.dart`（`ChangeNotifier`，150ms 轮询引擎快照与设备状态）。
- 投屏视图：`app/lib/widgets/phone_viewport.dart`（33ms 轮询最新 RGBA 帧，使用 `ui.decodeImageFromPixels` 并立即 `dispose` 旧 `ui.Image` 防止显存泄漏）。
- 数据存储目录（Windows）：`%APPDATA%\TriggerCraft\`
  - `settings.json`（热键、主题、字体、HUD、ADB 路径与已记住无线设备）
  - `presets.json`（快捷连点预设）
  - `macros.json`（宏脚本库）
  - `templates\`（采集的模板 PNG）
