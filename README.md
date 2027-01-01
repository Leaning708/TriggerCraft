# TriggerCraft

基于 **Rust + Flutter** 的跨平台输入自动化与宏编排工作室，支持 **本机 Windows** 与 **Android 真机（`scrcpy-server v3.1` 实时画面 + 原生触控注入）** 单设备无缝切换。

## 核心功能

- **快捷连点**：鼠标/键盘组合键连点、固定坐标或跟随鼠标、可配置按压时长/间隔抖动/停止条件，支持 `RegisterHotKey` 零钩子全局热键。
- **宏录制与可视化编排 (`Macro Studio`)**：
  - 按需低级录制钩子，自动合并/过滤鼠标轨迹并闭合悬空按键。
  - **多分支条件 (`IF / ELSE IF / ELSE`)**：支持多条件 `AND / OR` 组合、文字识别（OCR）与彩色模板图片匹配、公共超时与轮询控制、命中/超时流程动作（继续/重跑循环/停止宏）。
  - **标签与跳转 (`Label / Goto`)**：拖拽增删步骤不失效，支持最大跳转次数防死循环。
  - **两级拟人抖动与屏幕可视化标记**：支持宏级默认比例/像素上限与步骤级覆盖（跟随宏默认 / 精准点击 / 固定像素范围 / 识别框比例）；回放时通过点击穿透、防截图叠加层实时显示识别框、抖动椭圆与落点准星。
  - **系统电源步骤**：支持电脑关机（可选 `EWX_FORCE`）、休眠、睡眠、锁定，带可取消倒计时并自动释放按键。
  - **移动端专属步骤**：滑动屏幕 (`Swipe`，缓动插值 + 抖动) 与安卓按键/息屏挂机 (`AndroidKey`)。
- **Android 真机实时控制 (`scrcpy-server v3.1`)**：
  - 手机端免装 APK、免 Root，运行时推送 `scrcpy-server` 建立 H.264 视频流 + 控制通道，`openh264` 实时解码并 100% 复用现有 OCR 与模板匹配引擎。
  - 支持 USB 与无线调试（含 Android 11+ **配对码配对**、mDNS 自动发现、一键 **固定 5555**、**已记住无线设备** 列表与启动静默重连）。
  - 右侧停靠可拖拽调宽的实时投屏栏（横竖屏自动适配默认宽度 + 一键大屏放大视图 + 鼠标悬停像素坐标），支持息屏挂机（`SET_DISPLAY_POWER`）防烧屏。
- **实时监控与悬浮 HUD**：实时执行轨迹、CPS/间隔趋势、按住键状态、时间戳日志与鼠标穿透悬浮窗。

## 目录结构

| 路径 | 说明 |
|---|---|
| `crates/core` | 平台无关的宏引擎、条件分支、拟人抖动、监控统计与后端 Trait |
| `crates/platform-windows` | Windows `SendInput`、WinRT OCR（含 `TextAngle` 逆旋转）、彩色 ZNCC 模板匹配、叠加层/HUD、系统电源 |
| `crates/platform-adb` | ADB 管理、`scrcpy-server v3.1` 二进制协议、mDNS/重连/`tcpip 5555`、`openh264` 实时解码 |
| `crates/ffi` | `DeviceRouter` 统一设备路由与 C-ABI 动态库导出 (`autoclicker_ffi.dll`) |
| `crates/platform-{macos,android,ios}` | 预留的跨平台驱动占位 Crate |
| `app/` | Flutter 桌面客户端（UI、状态管理、FFI 桥接、Widget 测试） |
| `third_party/scrcpy/` | 内置 `scrcpy-server`（Windows `adb.exe`/DLL 通过脚本拉取） |
| `scripts/` | 辅助脚本（如 `fetch_scrcpy_tools.ps1`） |
| `docs/` | 架构说明、ADB/scrcpy 使用指南、macOS 移植规划 |

## 构建与测试

### 前置依赖
- Windows 10/11 x64
- Rust 工具链（`msvc`）+ Visual Studio C++ 生成工具
- Flutter SDK（Dart `^3.14.0`）
- 首次拉取仓库后获取 Windows ADB 工具：
  ```powershell
  powershell -ExecutionPolicy Bypass -File scripts/fetch_scrcpy_tools.ps1
  ```

### 常用命令

```powershell
# Rust 单元测试（core + platform-windows + platform-adb）
cargo test

# Flutter 静态检查与单元测试
cd app
flutter analyze
flutter test

# 构建 Windows Release（会自动编译 autoclicker_ffi.dll 并打包 tools/scrcpy/）
flutter build windows --release
```

## 文档

- [系统架构与协议设计](docs/ARCHITECTURE.md)
- [Android 真机 (ADB / scrcpy) 使用与排错指南](docs/ADB_SCRCPY_GUIDE.md)
- [macOS 控制 Android 移植规划](docs/MACOS_PORTING_PLAN.md)
