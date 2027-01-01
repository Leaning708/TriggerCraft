use std::net::{TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use serde::{Deserialize, Serialize};

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AdbToolPaths {
    #[serde(default)]
    pub adb_path: Option<String>,
    #[serde(default)]
    pub server_path: Option<String>,
}

impl AdbToolPaths {
    fn candidate_dirs() -> Vec<PathBuf> {
        let mut dirs = Vec::new();
        if let Ok(exe) = std::env::current_exe() {
            if let Some(parent) = exe.parent() {
                dirs.push(parent.join("tools").join("scrcpy"));
                dirs.push(parent.to_path_buf());
            }
        }
        if let Ok(cwd) = std::env::current_dir() {
            dirs.push(cwd.join("third_party").join("scrcpy"));
            if let Some(parent) = cwd.parent() {
                dirs.push(parent.join("third_party").join("scrcpy"));
            }
        }
        dirs
    }

    pub fn resolve_adb(&self) -> Result<PathBuf, String> {
        if let Some(custom) = self.adb_path.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            let p = PathBuf::from(custom);
            if p.is_file() {
                return Ok(p);
            }
            return Err(format!("自定义 adb.exe 路径不存在：{custom}"));
        }
        let exe_name = if cfg!(windows) { "adb.exe" } else { "adb" };
        for dir in Self::candidate_dirs() {
            let cand = dir.join(exe_name);
            if cand.is_file() {
                return Ok(cand);
            }
        }
        // Fallback to PATH
        let probe = adb_command(Path::new(exe_name)).arg("version").output();
        if let Ok(out) = probe {
            if out.status.success() {
                return Ok(PathBuf::from(exe_name));
            }
        }
        Err("未找到 adb.exe，请确认程序目录 tools/scrcpy/ 完整或在设置中指定路径".to_string())
    }

    pub fn resolve_server(&self) -> Result<PathBuf, String> {
        if let Some(custom) = self
            .server_path
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            let p = PathBuf::from(custom);
            if p.is_file() {
                return Ok(p);
            }
            return Err(format!("自定义 scrcpy-server 路径不存在：{custom}"));
        }
        for dir in Self::candidate_dirs() {
            let cand = dir.join("scrcpy-server");
            if cand.is_file() {
                return Ok(cand);
            }
        }
        Err("未找到 scrcpy-server，请确认程序目录 tools/scrcpy/ 完整或在设置中指定路径".to_string())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AdbDeviceInfo {
    pub serial: String,
    pub state: String,
    pub model: String,
    pub product: String,
    pub device: String,
}

pub fn adb_command(adb_path: &Path) -> Command {
    let mut cmd = Command::new(adb_path);
    #[cfg(windows)]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

pub fn parse_adb_devices_output(stdout: &str) -> Vec<AdbDeviceInfo> {
    let mut list = Vec::new();
    for line in stdout.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || trimmed.starts_with("List of devices")
            || trimmed.starts_with('*')
        {
            continue;
        }
        let mut parts = trimmed.split_whitespace();
        let Some(serial) = parts.next() else {
            continue;
        };
        let Some(state) = parts.next() else {
            continue;
        };
        let mut model = String::new();
        let mut product = String::new();
        let mut device = String::new();
        for tok in parts {
            if let Some(v) = tok.strip_prefix("model:") {
                model = v.replace('_', " ");
            } else if let Some(v) = tok.strip_prefix("product:") {
                product = v.to_string();
            } else if let Some(v) = tok.strip_prefix("device:") {
                device = v.to_string();
            }
        }
        if model.is_empty() {
            model = serial.to_string();
        }
        list.push(AdbDeviceInfo {
            serial: serial.to_string(),
            state: state.to_string(),
            model,
            product,
            device,
        });
    }
    list
}

fn run_adb_checked(adb_path: &Path, args: &[&str]) -> Result<String, String> {
    let out = adb_command(adb_path)
        .args(args)
        .output()
        .map_err(|e| format!("启动 adb 失败: {e}"))?;
    let stdout = String::from_utf8_lossy(&out.stdout).to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).to_string();
    if !out.status.success() {
        let msg = if !stderr.trim().is_empty() {
            stderr.trim()
        } else if !stdout.trim().is_empty() {
            stdout.trim()
        } else {
            "命令返回非零退出码"
        };
        return Err(format!("adb {} 失败: {msg}", args.join(" ")));
    }
    Ok(stdout)
}

pub fn list_devices(adb_path: &Path) -> Result<Vec<AdbDeviceInfo>, String> {
    list_devices_with_saved(adb_path, &[])
}

pub fn list_devices_with_saved(
    adb_path: &Path,
    saved_addrs: &[String],
) -> Result<Vec<AdbDeviceInfo>, String> {
    discover_and_connect_mdns(adb_path);
    reconnect_saved_endpoints(adb_path, saved_addrs);
    let stdout = run_adb_checked(adb_path, &["devices", "-l"])?;
    Ok(parse_adb_devices_output(&stdout))
}

pub fn reconnect_saved_endpoints(adb_path: &Path, saved_addrs: &[String]) {
    if saved_addrs.is_empty() {
        return;
    }
    let existing = adb_command(adb_path)
        .args(["devices", "-l"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
        .unwrap_or_default();
    let existing_devs = parse_adb_devices_output(&existing);

    for raw in saved_addrs {
        let addr = raw.trim();
        if addr.is_empty() || !addr.contains(':') {
            continue;
        }
        let already = existing_devs
            .iter()
            .any(|d| d.state == "device" && d.serial == addr);
        if already {
            continue;
        }
        // Fast 600ms TCP pre-check so offline/sleeping saved IPs never stall refresh.
        let reachable = addr
            .to_socket_addrs()
            .ok()
            .and_then(|mut it| it.next())
            .map(|sock| TcpStream::connect_timeout(&sock, Duration::from_millis(600)).is_ok())
            .unwrap_or(false);
        if reachable {
            let _ = adb_command(adb_path).args(["connect", addr]).output();
        }
    }
}

pub fn parse_mdns_connect_endpoints(stdout: &str) -> Vec<String> {
    let mut out = Vec::new();
    for line in stdout.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with("List of discovered") {
            continue;
        }
        let parts: Vec<&str> = trimmed.split_whitespace().collect();
        if parts.len() >= 3 && parts[1].contains("_adb-tls-connect._tcp") {
            let ep = parts[2].to_string();
            if !out.contains(&ep) {
                out.push(ep);
            }
        }
    }
    out
}

pub fn discover_and_connect_mdns(adb_path: &Path) -> Vec<String> {
    let existing = adb_command(adb_path)
        .args(["devices", "-l"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
        .unwrap_or_default();
    let existing_devs = parse_adb_devices_output(&existing);

    let Ok(mdns_out) = adb_command(adb_path).args(["mdns", "services"]).output() else {
        return Vec::new();
    };
    if !mdns_out.status.success() {
        return Vec::new();
    }
    let stdout = String::from_utf8_lossy(&mdns_out.stdout);
    let endpoints = parse_mdns_connect_endpoints(&stdout);
    for ep in &endpoints {
        let already = existing_devs
            .iter()
            .any(|d| d.state == "device" && d.serial == *ep);
        if !already {
            let _ = adb_command(adb_path).args(["connect", ep]).output();
        }
    }
    endpoints
}

pub fn parse_device_wifi_ip(stdout: &str) -> Option<String> {
    let parse_ipv4 = |tok: &str| -> Option<String> {
        let candidate = tok.split('/').next().unwrap_or(tok);
        let octets: Vec<&str> = candidate.split('.').collect();
        if octets.len() != 4
            || !octets
                .iter()
                .all(|o| !o.is_empty() && o.bytes().all(|b| b.is_ascii_digit()))
        {
            return None;
        }
        let ip = octets
            .iter()
            .map(|o| o.parse::<u8>().ok())
            .collect::<Option<Vec<u8>>>()?;
        if ip[0] == 127 || ip[0] == 0 || ip[3] == 0 || ip[3] == 255 {
            return None;
        }
        Some(format!("{}.{}.{}.{}", ip[0], ip[1], ip[2], ip[3]))
    };

    let tokens: Vec<&str> = stdout.split_whitespace().collect();
    // Prefer explicit `src <ip>` (from `ip route`) or `inet <ip>/...` (from `ip addr`)
    for pair in tokens.windows(2) {
        if pair[0] == "src" || pair[0] == "inet" {
            if let Some(ip) = parse_ipv4(pair[1]) {
                return Some(ip);
            }
        }
    }
    for tok in tokens {
        if let Some(ip) = parse_ipv4(tok) {
            return Some(ip);
        }
    }
    None
}

pub fn enable_tcpip_5555(adb_path: &Path, serial: &str) -> Result<String, String> {
    let trimmed = serial.trim();
    if trimmed.is_empty() {
        return Err("设备序列号为空".to_string());
    }

    let ip = shell_command(adb_path, trimmed, "ip -f inet addr show wlan0")
        .ok()
        .and_then(|s| parse_device_wifi_ip(&s))
        .or_else(|| {
            shell_command(adb_path, trimmed, "ip route")
                .ok()
                .and_then(|s| parse_device_wifi_ip(&s))
        })
        .or_else(|| {
            trimmed
                .rsplit_once(':')
                .map(|(h, _)| h.to_string())
                .filter(|h| parse_device_wifi_ip(h).is_some())
        })
        .ok_or_else(|| "无法获取设备局域网 IP，请确认设备已连接 Wi-Fi".to_string())?;

    run_adb_checked(adb_path, &["-s", trimmed, "tcpip", "5555"])?;
    std::thread::sleep(std::time::Duration::from_millis(1200));

    let target = format!("{ip}:5555");
    let mut last_err = String::new();
    for _ in 0..3 {
        match connect_tcp(adb_path, &target) {
            Ok(_) => return Ok(target),
            Err(e) => {
                last_err = e;
                std::thread::sleep(std::time::Duration::from_millis(600));
            }
        }
    }
    Err(format!("已切换至 5555 端口，但自动回连 {target} 失败：{last_err}"))
}

pub fn has_saved_pairing_key() -> bool {
    let home = std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from);
    let Some(home) = home else {
        return false;
    };
    let dir = home.join(".android");
    dir.join("adb_known_hosts.pb").is_file() || dir.join("adbkey").is_file()
}

pub fn connect_tcp(adb_path: &Path, addr: &str) -> Result<String, String> {
    let trimmed = addr.trim();
    if trimmed.is_empty() {
        return Err("请输入设备 IP:端口（如 192.168.1.50:5555）".to_string());
    }
    let out = run_adb_checked(adb_path, &["connect", trimmed])?;
    let msg = out.trim().to_string();
    let lower = msg.to_lowercase();
    if lower.contains("failed") || lower.contains("cannot connect") || lower.contains("refused") {
        let is_non_5555 = trimmed
            .rsplit_once(':')
            .and_then(|(_, p)| p.parse::<u16>().ok())
            .map(|p| p != 5555)
            .unwrap_or(false);
        let hint = if is_non_5555 {
            "（若为 Android 11+ 无线调试，请先点击「配对码配对」输入手机配对弹窗中的端口与 6 位配对码，再填写无线调试主界面的连接端口）"
        } else {
            ""
        };
        return Err(format!("连接 {trimmed} 失败: {msg}{hint}"));
    }
    Ok(msg)
}

pub fn pair_tcp(adb_path: &Path, addr: &str, code: &str) -> Result<String, String> {
    let trimmed_addr = addr.trim();
    let trimmed_code = code.trim();
    if trimmed_addr.is_empty() {
        return Err("请输入手机配对弹窗中显示的 IP:端口".to_string());
    }
    if trimmed_code.is_empty() {
        return Err("请输入手机配对弹窗中的 6 位配对码".to_string());
    }
    let out = adb_command(adb_path)
        .args(["pair", trimmed_addr, trimmed_code])
        .output()
        .map_err(|e| format!("启动 adb pair 失败: {e}"))?;
    let stdout = String::from_utf8_lossy(&out.stdout).to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).to_string();
    let combined = format!("{} {}", stdout.trim(), stderr.trim())
        .trim()
        .to_string();
    let lower = combined.to_lowercase();
    if !out.status.success()
        || lower.contains("failed")
        || lower.contains("error")
        || lower.contains("cannot")
    {
        let detail = if combined.is_empty() {
            "配对命令返回失败".to_string()
        } else {
            combined
        };
        return Err(format!("无线配对 {trimmed_addr} 失败: {detail}"));
    }
    Ok(if combined.is_empty() {
        format!("已成功配对 {trimmed_addr}")
    } else {
        combined
    })
}

pub fn disconnect_tcp(adb_path: &Path, addr: &str) -> Result<String, String> {
    let trimmed = addr.trim();
    if trimmed.is_empty() {
        return Err("地址为空".to_string());
    }
    let out = run_adb_checked(adb_path, &["disconnect", trimmed])?;
    Ok(out.trim().to_string())
}

pub fn push_file(adb_path: &Path, serial: &str, local: &Path, remote: &str) -> Result<(), String> {
    let local_str = local
        .to_str()
        .ok_or_else(|| "scrcpy-server 路径包含无效 UTF-8 字符".to_string())?;
    run_adb_checked(adb_path, &["-s", serial, "push", local_str, remote])?;
    Ok(())
}

pub fn forward_port(adb_path: &Path, serial: &str, local_port: u16, remote_sock: &str) -> Result<(), String> {
    let local = format!("tcp:{local_port}");
    run_adb_checked(adb_path, &["-s", serial, "forward", &local, remote_sock])?;
    Ok(())
}

pub fn remove_forward(adb_path: &Path, serial: &str, local_port: u16) {
    let local = format!("tcp:{local_port}");
    let _ = adb_command(adb_path)
        .args(["-s", serial, "forward", "--remove", &local])
        .output();
}

pub fn shell_command(adb_path: &Path, serial: &str, cmd: &str) -> Result<String, String> {
    run_adb_checked(adb_path, &["-s", serial, "shell", cmd])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_adb_devices_l_output() {
        let sample = r#"
* daemon not running; starting now at tcp:5037
* daemon started successfully
List of devices attached
R5CT12345AB            device product:dm1qxxx model:SM_S9110 device:dm1q transport_id:1
192.168.1.55:5555      unauthorized transport_id:2
emulator-5554          offline
"#;
        let devs = parse_adb_devices_output(sample);
        assert_eq!(devs.len(), 3);
        assert_eq!(devs[0].serial, "R5CT12345AB");
        assert_eq!(devs[0].state, "device");
        assert_eq!(devs[0].model, "SM S9110");
        assert_eq!(devs[1].serial, "192.168.1.55:5555");
        assert_eq!(devs[1].state, "unauthorized");
        assert_eq!(devs[1].model, "192.168.1.55:5555");
        assert_eq!(devs[2].state, "offline");
    }

    #[test]
    fn parse_mdns_and_wifi_ip_helpers() {
        let mdns = r#"
List of discovered mdns services
adb-398fc029-XbiNvd    _adb-tls-connect._tcp    192.168.1.181:40471
adb-398fc029-XbiNvd    _adb-tls-pairing._tcp    192.168.1.181:37123
adb-398fc029-XbiNvd    _adb-tls-connect._tcp    192.168.1.181:40471
"#;
        assert_eq!(
            parse_mdns_connect_endpoints(mdns),
            vec!["192.168.1.181:40471".to_string()]
        );

        let ip_addr = "27: wlan0: <BROADCAST,MULTICAST,UP> inet 192.168.1.181/24 brd 192.168.1.255 scope global wlan0";
        assert_eq!(
            parse_device_wifi_ip(ip_addr).as_deref(),
            Some("192.168.1.181")
        );

        let ip_route = "192.168.1.0/24 dev wlan0 proto kernel scope link src 192.168.1.181";
        assert_eq!(
            parse_device_wifi_ip(ip_route).as_deref(),
            Some("192.168.1.181")
        );
    }
}
