# Bundled `scrcpy-server` & ADB Runtime

This directory stores the minimal runtime files used by `autoclicker-platform-adb`:

- **`scrcpy-server`** (v3.1, Apache-2.0, ~90 KB) — tracked in Git because it is a tiny cross-platform Android bytecode JAR pushed to `/data/local/tmp/scrcpy-server.jar` at runtime.
- **`adb.exe`, `AdbWinApi.dll`, `AdbWinUsbApi.dll`** — ignored by Git (platform-specific Windows binaries).

## Windows Setup

Run the fetch script from the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/fetch_scrcpy_tools.ps1
```

## macOS Setup

Install `adb` via Homebrew:

```bash
brew install android-platform-tools
```

`TriggerCraft` automatically discovers `adb` in `PATH` or custom paths configured in **全局设置 → ADB / scrcpy 真机工具路径**.

Source: <https://github.com/Genymobile/scrcpy/releases/tag/v3.1> (Apache License 2.0).
