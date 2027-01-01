use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;

use autoclicker_core::{SystemPowerAction, SystemPowerBackend};
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, BOOL, ERROR_NOT_ALL_ASSIGNED, HANDLE, HWND, LPARAM, LUID, POINT,
};
use windows_sys::Win32::Security::{
    AdjustTokenPrivileges, GetTokenInformation, LookupPrivilegeValueW, TokenElevation,
    LUID_AND_ATTRIBUTES, SE_PRIVILEGE_ENABLED, SE_SHUTDOWN_NAME, TOKEN_ADJUST_PRIVILEGES,
    TOKEN_ELEVATION, TOKEN_PRIVILEGES, TOKEN_QUERY,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleFileNameW;
use windows_sys::Win32::System::Power::{
    IsPwrHibernateAllowed, IsPwrSuspendAllowed, SetSuspendState,
};
use windows_sys::Win32::System::Shutdown::{
    ExitWindowsEx, LockWorkStation, EWX_FORCE, EWX_POWEROFF, EWX_SHUTDOWN,
    SHTDN_REASON_FLAG_PLANNED, SHTDN_REASON_MAJOR_APPLICATION,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken};
use windows_sys::Win32::UI::Shell::ShellExecuteW;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetCursorPos, GetWindowThreadProcessId, IsWindowVisible, SetWindowPos,
    HWND_NOTOPMOST, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_SHOWNORMAL,
};

fn wide(s: &str) -> Vec<u16> {
    OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect()
}

pub fn get_cursor_pos() -> Result<(i32, i32), String> {
    unsafe {
        let mut pt = POINT { x: 0, y: 0 };
        if GetCursorPos(&mut pt) != 0 {
            Ok((pt.x, pt.y))
        } else {
            Err("获取当前鼠标坐标失败".to_string())
        }
    }
}

pub fn is_elevated() -> bool {
    unsafe {
        let mut token: HANDLE = std::ptr::null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
        }
        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut return_len = 0u32;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            &mut elevation as *mut _ as *mut _,
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut return_len,
        );
        CloseHandle(token);
        ok != 0 && elevation.TokenIsElevated != 0
    }
}

pub fn relaunch_as_admin() -> Result<(), String> {
    unsafe {
        let mut buf = vec![0u16; 1024];
        let len = GetModuleFileNameW(std::ptr::null_mut(), buf.as_mut_ptr(), buf.len() as u32);
        if len == 0 {
            return Err("无法获取当前程序路径".to_string());
        }
        buf.truncate(len as usize);
        buf.push(0);

        let verb = wide("runas");
        let res = ShellExecuteW(
            std::ptr::null_mut(),
            verb.as_ptr(),
            buf.as_ptr(),
            std::ptr::null(),
            std::ptr::null(),
            SW_SHOWNORMAL,
        );
        if (res as isize) <= 32 {
            return Err("未能请求管理员权限（可能已取消 UAC 弹窗）".to_string());
        }
        Ok(())
    }
}

struct EnumTarget {
    pid: u32,
    hwnd: HWND,
}

unsafe extern "system" fn enum_windows_cb(hwnd: HWND, lparam: LPARAM) -> BOOL {
    let target = &mut *(lparam as *mut EnumTarget);
    let mut win_pid = 0u32;
    GetWindowThreadProcessId(hwnd, &mut win_pid);
    if win_pid == target.pid && IsWindowVisible(hwnd) != 0 {
        target.hwnd = hwnd;
        return 0; // stop enumeration
    }
    1
}

pub fn set_always_on_top(enabled: bool) -> Result<(), String> {
    unsafe {
        let mut target = EnumTarget {
            pid: GetCurrentProcessId(),
            hwnd: std::ptr::null_mut(),
        };
        EnumWindows(Some(enum_windows_cb), &mut target as *mut _ as LPARAM);
        if target.hwnd.is_null() {
            return Err("未找到主窗口句柄".to_string());
        }
        let insert_after = if enabled { HWND_TOPMOST } else { HWND_NOTOPMOST };
        let ok = SetWindowPos(
            target.hwnd,
            insert_after,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        );
        if ok == 0 {
            return Err("设置窗口置顶失败".to_string());
        }
        Ok(())
    }
}

fn enable_shutdown_privilege() -> Result<(), String> {
    unsafe {
        let mut token: HANDLE = std::ptr::null_mut();
        if OpenProcessToken(
            GetCurrentProcess(),
            TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY,
            &mut token,
        ) == 0
        {
            return Err(format!("打开进程令牌失败 (Win32 error {})", GetLastError()));
        }

        let mut luid = LUID {
            LowPart: 0,
            HighPart: 0,
        };
        if LookupPrivilegeValueW(std::ptr::null(), SE_SHUTDOWN_NAME, &mut luid) == 0 {
            let err = GetLastError();
            CloseHandle(token);
            return Err(format!("查询关机权限失败 (Win32 error {err})"));
        }

        let tp = TOKEN_PRIVILEGES {
            PrivilegeCount: 1,
            Privileges: [LUID_AND_ATTRIBUTES {
                Luid: luid,
                Attributes: SE_PRIVILEGE_ENABLED,
            }],
        };
        let ok = AdjustTokenPrivileges(
            token,
            0,
            &tp,
            0,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        );
        let err = GetLastError();
        CloseHandle(token);
        if ok == 0 || err == ERROR_NOT_ALL_ASSIGNED {
            return Err(format!("启用关机权限失败 (Win32 error {err})"));
        }
        Ok(())
    }
}

pub struct WindowsSystemPowerBackend;

impl WindowsSystemPowerBackend {
    pub fn new() -> Self {
        Self
    }
}

impl Default for WindowsSystemPowerBackend {
    fn default() -> Self {
        Self::new()
    }
}

impl SystemPowerBackend for WindowsSystemPowerBackend {
    fn execute(&self, action: SystemPowerAction, force: bool) -> Result<(), String> {
        unsafe {
            match action {
                SystemPowerAction::Lock => {
                    if LockWorkStation() == 0 {
                        return Err(format!("锁定电脑失败 (Win32 error {})", GetLastError()));
                    }
                    Ok(())
                }
                SystemPowerAction::Shutdown => {
                    enable_shutdown_privilege()?;
                    let flags = EWX_SHUTDOWN | EWX_POWEROFF | if force { EWX_FORCE } else { 0 };
                    let reason = SHTDN_REASON_MAJOR_APPLICATION | SHTDN_REASON_FLAG_PLANNED;
                    if ExitWindowsEx(flags, reason) == 0 {
                        return Err(format!("执行关机失败 (Win32 error {})", GetLastError()));
                    }
                    Ok(())
                }
                SystemPowerAction::Hibernate => {
                    if IsPwrHibernateAllowed() == 0 {
                        return Err(
                            "当前系统未启用休眠功能（请以管理员身份运行 powercfg /h on 开启，或改用「电脑睡眠」）"
                                .to_string(),
                        );
                    }
                    enable_shutdown_privilege()?;
                    if SetSuspendState(1, 0, 0) == 0 {
                        return Err(format!("执行休眠失败 (Win32 error {})", GetLastError()));
                    }
                    Ok(())
                }
                SystemPowerAction::Sleep => {
                    if IsPwrSuspendAllowed() == 0 {
                        return Err("当前系统不支持睡眠待机模式".to_string());
                    }
                    enable_shutdown_privilege()?;
                    if SetSuspendState(0, 0, 0) == 0 {
                        return Err(format!("执行睡眠失败 (Win32 error {})", GetLastError()));
                    }
                    Ok(())
                }
            }
        }
    }
}
