# macOS 控制 Android 移植规划

目前 **TriggerCraft** 已具备良好的跨平台基础：`crates/core`、`crates/platform-adb`（`scrcpy-server v3.1` + `openh264`）与 Flutter UI 主体均无 Windows 强绑定。将「Mac 控制 Android」跑通主要涉及以下 4 个改动点：

## 1. 放开 `crates/ffi` 中的 `#[cfg(windows)]` 限制
- 在 [router.rs](../crates/ffi/src/router.rs) 与 [lib.rs](../crates/ffi/src/lib.rs) 中将 `DeviceRouter` 和 ADB/`scrcpy` C-ABI 导出改为 `#[cfg(any(windows, target_os = "macos"))]`。
- macOS 下暂未实现本机键鼠注入时，`Local` 目标使用 `NoopInputDriver` / `NoopSystemPowerBackend` / `NoopVisualOverlayBackend` 占位；**ADB / `scrcpy` 真机通道全功能直接可用**。

## 2. 视觉识别跨平台化（找图 + OCR）
- **找图（模板匹配）**：将 [vision.rs](../crates/platform-windows/src/vision.rs) 中纯 Rust 的 `TemplateImage`、彩色 ZNCC 匹配、PNG 读写提取到公共模块（如 `autoclicker-core` 或独立 `autoclicker-vision`），macOS 与 Windows 100% 复用。
- **OCR 文字识别**：在 `crates/platform-macos` 实现基于系统原生 **Apple Vision (`VNRecognizeTextRequest`)** 的 OCR 后端（支持简体中文/英文，Apple Silicon 上速度快且免打包模型）。

## 3. Flutter macOS 端适配
- `app/lib/ffi/native_bridge.dart`：放开 `Platform.isMacOS`，加载 `libautoclicker_ffi.dylib`。
- `app/lib/state/app_store.dart`：使用 `path.join`（或 `/`）替换硬编码 `\\`，macOS 数据目录使用 `~/Library/Application Support/TriggerCraft`。
- `app/lib/shell/app_shell.dart`：macOS 下保留系统原生红黄绿窗口按钮，隐藏 Windows 自绘窗口控制按钮与「管理员提权」徽章。
- `app/macos/Runner/*.entitlements`：关闭 App Sandbox（`com.apple.security.app-sandbox = false`），允许启动 `adb` 子进程与连接本地转发端口。

## 4. macOS 运行时与构建步骤
1. 安装 `adb`：`brew install android-platform-tools`（`scrcpy-server` 已随仓库跟踪，跨平台通用）。
2. 在 Mac 上编译 `libautoclicker_ffi.dylib`：
   ```bash
   cargo build -p autoclicker-ffi --release
   ```
3. 通过 Xcode / `app/macos/Runner` 将 `libautoclicker_ffi.dylib` 嵌入 `.app/Contents/Frameworks/`。
4. 构建并运行 Flutter macOS 应用：
   ```bash
   cd app
   flutter build macos --release
   ```
