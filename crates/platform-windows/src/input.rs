use autoclicker_core::{InputDriver, KeyCode, MouseButton};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    MapVirtualKeyW, SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT,
    KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE, MAPVK_VK_TO_VSC, MOUSEEVENTF_ABSOLUTE,
    MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP,
    MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK,
    MOUSEEVENTF_WHEEL, MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, MOUSEINPUT, VK_0, VK_1, VK_2, VK_3,
    VK_4, VK_5, VK_6, VK_7, VK_8, VK_9, VK_A, VK_ADD, VK_B, VK_BACK, VK_C, VK_CAPITAL, VK_D,
    VK_DECIMAL, VK_DELETE, VK_DIVIDE, VK_DOWN, VK_E, VK_END, VK_ESCAPE, VK_F, VK_F1, VK_F10,
    VK_F11, VK_F12, VK_F2, VK_F3, VK_F4, VK_F5, VK_F6, VK_F7, VK_F8, VK_F9, VK_G, VK_H, VK_HOME,
    VK_I, VK_INSERT, VK_J, VK_K, VK_L, VK_LCONTROL, VK_LEFT, VK_LMENU, VK_LSHIFT, VK_LWIN, VK_M,
    VK_MULTIPLY, VK_N, VK_NEXT, VK_NUMPAD0, VK_NUMPAD1, VK_NUMPAD2, VK_NUMPAD3, VK_NUMPAD4,
    VK_NUMPAD5, VK_NUMPAD6, VK_NUMPAD7, VK_NUMPAD8, VK_NUMPAD9, VK_O, VK_OEM_1, VK_OEM_2,
    VK_OEM_3, VK_OEM_4, VK_OEM_5, VK_OEM_6, VK_OEM_7, VK_OEM_COMMA, VK_OEM_MINUS, VK_OEM_PERIOD,
    VK_OEM_PLUS, VK_P, VK_PAUSE, VK_PRIOR, VK_Q, VK_R, VK_RCONTROL, VK_RETURN, VK_RIGHT,
    VK_RMENU, VK_RSHIFT, VK_RWIN, VK_S, VK_SPACE, VK_SUBTRACT, VK_T, VK_TAB, VK_U, VK_UP, VK_V,
    VK_W, VK_X, VK_Y, VK_Z,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetSystemMetrics, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
};

const XBUTTON1_DATA: u32 = 1;
const XBUTTON2_DATA: u32 = 2;

pub struct WindowsInputDriver;

impl WindowsInputDriver {
    pub fn new() -> Self {
        Self
    }

    fn normalize_virtual_desktop(x: i32, y: i32) -> (i32, i32) {
        unsafe {
            let vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
            let vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
            let vw = GetSystemMetrics(SM_CXVIRTUALSCREEN).max(1);
            let vh = GetSystemMetrics(SM_CYVIRTUALSCREEN).max(1);
            let nx = (((x - vx) as f64) * 65535.0 / ((vw - 1).max(1) as f64)).round() as i32;
            let ny = (((y - vy) as f64) * 65535.0 / ((vh - 1).max(1) as f64)).round() as i32;
            (nx.clamp(0, 65535), ny.clamp(0, 65535))
        }
    }

    fn send_inputs(inputs: &[INPUT]) -> Result<(), String> {
        let sent = unsafe {
            SendInput(
                inputs.len() as u32,
                inputs.as_ptr(),
                std::mem::size_of::<INPUT>() as i32,
            )
        };
        if sent as usize != inputs.len() {
            return Err("SendInput 发送失败（目标窗口可能拥有更高管理员权限）".to_string());
        }
        Ok(())
    }

    fn send_key(key: KeyCode, is_up: bool) -> Result<(), String> {
        let vk = key_code_to_vk(key);
        let extended = is_extended_vk(vk);
        let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;

        let mut flags = if is_up { KEYEVENTF_KEYUP } else { 0 };
        if extended {
            flags |= KEYEVENTF_EXTENDEDKEY;
        }
        let (w_vk, w_scan) = if scan != 0 {
            flags |= KEYEVENTF_SCANCODE;
            (0u16, scan)
        } else {
            (vk, 0u16)
        };

        let input = INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: w_vk,
                    wScan: w_scan,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        };
        Self::send_inputs(&[input])
    }
}

impl Default for WindowsInputDriver {
    fn default() -> Self {
        Self::new()
    }
}

impl InputDriver for WindowsInputDriver {
    fn cursor_pos(&self) -> Option<(i32, i32)> {
        crate::system::get_cursor_pos().ok()
    }

    fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
        let (nx, ny) = Self::normalize_virtual_desktop(x, y);
        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: nx,
                    dy: ny,
                    mouseData: 0,
                    dwFlags: MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        };
        Self::send_inputs(&[input])
    }

    fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
        if let Some((x, y)) = pos {
            self.mouse_move(x, y)?;
        }
        let (flags, data) = match button {
            MouseButton::Left => (MOUSEEVENTF_LEFTDOWN, 0),
            MouseButton::Right => (MOUSEEVENTF_RIGHTDOWN, 0),
            MouseButton::Middle => (MOUSEEVENTF_MIDDLEDOWN, 0),
            MouseButton::X1 => (MOUSEEVENTF_XDOWN, XBUTTON1_DATA),
            MouseButton::X2 => (MOUSEEVENTF_XDOWN, XBUTTON2_DATA),
        };
        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: 0,
                    dy: 0,
                    mouseData: data,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        };
        Self::send_inputs(&[input])
    }

    fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
        if let Some((x, y)) = pos {
            self.mouse_move(x, y)?;
        }
        let (flags, data) = match button {
            MouseButton::Left => (MOUSEEVENTF_LEFTUP, 0),
            MouseButton::Right => (MOUSEEVENTF_RIGHTUP, 0),
            MouseButton::Middle => (MOUSEEVENTF_MIDDLEUP, 0),
            MouseButton::X1 => (MOUSEEVENTF_XUP, XBUTTON1_DATA),
            MouseButton::X2 => (MOUSEEVENTF_XUP, XBUTTON2_DATA),
        };
        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: 0,
                    dy: 0,
                    mouseData: data,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        };
        Self::send_inputs(&[input])
    }

    fn mouse_wheel(&self, delta: i32) -> Result<(), String> {
        let input = INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 {
                mi: MOUSEINPUT {
                    dx: 0,
                    dy: 0,
                    mouseData: delta as u32,
                    dwFlags: MOUSEEVENTF_WHEEL,
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        };
        Self::send_inputs(&[input])
    }

    fn key_down(&self, key: KeyCode) -> Result<(), String> {
        Self::send_key(key, false)
    }

    fn key_up(&self, key: KeyCode) -> Result<(), String> {
        Self::send_key(key, true)
    }
}

pub fn is_extended_vk(vk: u16) -> bool {
    matches!(
        vk,
        VK_INSERT
            | VK_DELETE
            | VK_HOME
            | VK_END
            | VK_PRIOR
            | VK_NEXT
            | VK_LEFT
            | VK_RIGHT
            | VK_UP
            | VK_DOWN
            | VK_RCONTROL
            | VK_RMENU
            | VK_LWIN
            | VK_RWIN
            | VK_DIVIDE
    )
}

pub fn key_code_to_vk(key: KeyCode) -> u16 {
    match key {
        KeyCode::A => VK_A,
        KeyCode::B => VK_B,
        KeyCode::C => VK_C,
        KeyCode::D => VK_D,
        KeyCode::E => VK_E,
        KeyCode::F => VK_F,
        KeyCode::G => VK_G,
        KeyCode::H => VK_H,
        KeyCode::I => VK_I,
        KeyCode::J => VK_J,
        KeyCode::K => VK_K,
        KeyCode::L => VK_L,
        KeyCode::M => VK_M,
        KeyCode::N => VK_N,
        KeyCode::O => VK_O,
        KeyCode::P => VK_P,
        KeyCode::Q => VK_Q,
        KeyCode::R => VK_R,
        KeyCode::S => VK_S,
        KeyCode::T => VK_T,
        KeyCode::U => VK_U,
        KeyCode::V => VK_V,
        KeyCode::W => VK_W,
        KeyCode::X => VK_X,
        KeyCode::Y => VK_Y,
        KeyCode::Z => VK_Z,
        KeyCode::Digit0 => VK_0,
        KeyCode::Digit1 => VK_1,
        KeyCode::Digit2 => VK_2,
        KeyCode::Digit3 => VK_3,
        KeyCode::Digit4 => VK_4,
        KeyCode::Digit5 => VK_5,
        KeyCode::Digit6 => VK_6,
        KeyCode::Digit7 => VK_7,
        KeyCode::Digit8 => VK_8,
        KeyCode::Digit9 => VK_9,
        KeyCode::F1 => VK_F1,
        KeyCode::F2 => VK_F2,
        KeyCode::F3 => VK_F3,
        KeyCode::F4 => VK_F4,
        KeyCode::F5 => VK_F5,
        KeyCode::F6 => VK_F6,
        KeyCode::F7 => VK_F7,
        KeyCode::F8 => VK_F8,
        KeyCode::F9 => VK_F9,
        KeyCode::F10 => VK_F10,
        KeyCode::F11 => VK_F11,
        KeyCode::F12 => VK_F12,
        KeyCode::Space => VK_SPACE,
        KeyCode::Enter => VK_RETURN,
        KeyCode::Tab => VK_TAB,
        KeyCode::Escape => VK_ESCAPE,
        KeyCode::Backspace => VK_BACK,
        KeyCode::Delete => VK_DELETE,
        KeyCode::Insert => VK_INSERT,
        KeyCode::Home => VK_HOME,
        KeyCode::End => VK_END,
        KeyCode::PageUp => VK_PRIOR,
        KeyCode::PageDown => VK_NEXT,
        KeyCode::ArrowUp => VK_UP,
        KeyCode::ArrowDown => VK_DOWN,
        KeyCode::ArrowLeft => VK_LEFT,
        KeyCode::ArrowRight => VK_RIGHT,
        KeyCode::LeftCtrl => VK_LCONTROL,
        KeyCode::RightCtrl => VK_RCONTROL,
        KeyCode::LeftShift => VK_LSHIFT,
        KeyCode::RightShift => VK_RSHIFT,
        KeyCode::LeftAlt => VK_LMENU,
        KeyCode::RightAlt => VK_RMENU,
        KeyCode::LeftWin => VK_LWIN,
        KeyCode::RightWin => VK_RWIN,
        KeyCode::CapsLock => VK_CAPITAL,
        KeyCode::Pause => VK_PAUSE,
        KeyCode::Minus => VK_OEM_MINUS,
        KeyCode::Equal => VK_OEM_PLUS,
        KeyCode::BracketLeft => VK_OEM_4,
        KeyCode::BracketRight => VK_OEM_6,
        KeyCode::Backslash => VK_OEM_5,
        KeyCode::Semicolon => VK_OEM_1,
        KeyCode::Quote => VK_OEM_7,
        KeyCode::Comma => VK_OEM_COMMA,
        KeyCode::Period => VK_OEM_PERIOD,
        KeyCode::Slash => VK_OEM_2,
        KeyCode::Backquote => VK_OEM_3,
        KeyCode::Numpad0 => VK_NUMPAD0,
        KeyCode::Numpad1 => VK_NUMPAD1,
        KeyCode::Numpad2 => VK_NUMPAD2,
        KeyCode::Numpad3 => VK_NUMPAD3,
        KeyCode::Numpad4 => VK_NUMPAD4,
        KeyCode::Numpad5 => VK_NUMPAD5,
        KeyCode::Numpad6 => VK_NUMPAD6,
        KeyCode::Numpad7 => VK_NUMPAD7,
        KeyCode::Numpad8 => VK_NUMPAD8,
        KeyCode::Numpad9 => VK_NUMPAD9,
        KeyCode::NumpadAdd => VK_ADD,
        KeyCode::NumpadSubtract => VK_SUBTRACT,
        KeyCode::NumpadMultiply => VK_MULTIPLY,
        KeyCode::NumpadDivide => VK_DIVIDE,
        KeyCode::NumpadDecimal => VK_DECIMAL,
    }
}

pub fn vk_to_key_code(vk: u16) -> Option<KeyCode> {
    Some(match vk {
        VK_A => KeyCode::A,
        VK_B => KeyCode::B,
        VK_C => KeyCode::C,
        VK_D => KeyCode::D,
        VK_E => KeyCode::E,
        VK_F => KeyCode::F,
        VK_G => KeyCode::G,
        VK_H => KeyCode::H,
        VK_I => KeyCode::I,
        VK_J => KeyCode::J,
        VK_K => KeyCode::K,
        VK_L => KeyCode::L,
        VK_M => KeyCode::M,
        VK_N => KeyCode::N,
        VK_O => KeyCode::O,
        VK_P => KeyCode::P,
        VK_Q => KeyCode::Q,
        VK_R => KeyCode::R,
        VK_S => KeyCode::S,
        VK_T => KeyCode::T,
        VK_U => KeyCode::U,
        VK_V => KeyCode::V,
        VK_W => KeyCode::W,
        VK_X => KeyCode::X,
        VK_Y => KeyCode::Y,
        VK_Z => KeyCode::Z,
        VK_0 => KeyCode::Digit0,
        VK_1 => KeyCode::Digit1,
        VK_2 => KeyCode::Digit2,
        VK_3 => KeyCode::Digit3,
        VK_4 => KeyCode::Digit4,
        VK_5 => KeyCode::Digit5,
        VK_6 => KeyCode::Digit6,
        VK_7 => KeyCode::Digit7,
        VK_8 => KeyCode::Digit8,
        VK_9 => KeyCode::Digit9,
        VK_F1 => KeyCode::F1,
        VK_F2 => KeyCode::F2,
        VK_F3 => KeyCode::F3,
        VK_F4 => KeyCode::F4,
        VK_F5 => KeyCode::F5,
        VK_F6 => KeyCode::F6,
        VK_F7 => KeyCode::F7,
        VK_F8 => KeyCode::F8,
        VK_F9 => KeyCode::F9,
        VK_F10 => KeyCode::F10,
        VK_F11 => KeyCode::F11,
        VK_F12 => KeyCode::F12,
        VK_SPACE => KeyCode::Space,
        VK_RETURN => KeyCode::Enter,
        VK_TAB => KeyCode::Tab,
        VK_ESCAPE => KeyCode::Escape,
        VK_BACK => KeyCode::Backspace,
        VK_DELETE => KeyCode::Delete,
        VK_INSERT => KeyCode::Insert,
        VK_HOME => KeyCode::Home,
        VK_END => KeyCode::End,
        VK_PRIOR => KeyCode::PageUp,
        VK_NEXT => KeyCode::PageDown,
        VK_UP => KeyCode::ArrowUp,
        VK_DOWN => KeyCode::ArrowDown,
        VK_LEFT => KeyCode::ArrowLeft,
        VK_RIGHT => KeyCode::ArrowRight,
        VK_LCONTROL | 0x11 => KeyCode::LeftCtrl,
        VK_RCONTROL => KeyCode::RightCtrl,
        VK_LSHIFT | 0x10 => KeyCode::LeftShift,
        VK_RSHIFT => KeyCode::RightShift,
        VK_LMENU | 0x12 => KeyCode::LeftAlt,
        VK_RMENU => KeyCode::RightAlt,
        VK_LWIN => KeyCode::LeftWin,
        VK_RWIN => KeyCode::RightWin,
        VK_CAPITAL => KeyCode::CapsLock,
        VK_PAUSE => KeyCode::Pause,
        VK_OEM_MINUS => KeyCode::Minus,
        VK_OEM_PLUS => KeyCode::Equal,
        VK_OEM_4 => KeyCode::BracketLeft,
        VK_OEM_6 => KeyCode::BracketRight,
        VK_OEM_5 => KeyCode::Backslash,
        VK_OEM_1 => KeyCode::Semicolon,
        VK_OEM_7 => KeyCode::Quote,
        VK_OEM_COMMA => KeyCode::Comma,
        VK_OEM_PERIOD => KeyCode::Period,
        VK_OEM_2 => KeyCode::Slash,
        VK_OEM_3 => KeyCode::Backquote,
        VK_NUMPAD0 => KeyCode::Numpad0,
        VK_NUMPAD1 => KeyCode::Numpad1,
        VK_NUMPAD2 => KeyCode::Numpad2,
        VK_NUMPAD3 => KeyCode::Numpad3,
        VK_NUMPAD4 => KeyCode::Numpad4,
        VK_NUMPAD5 => KeyCode::Numpad5,
        VK_NUMPAD6 => KeyCode::Numpad6,
        VK_NUMPAD7 => KeyCode::Numpad7,
        VK_NUMPAD8 => KeyCode::Numpad8,
        VK_NUMPAD9 => KeyCode::Numpad9,
        VK_ADD => KeyCode::NumpadAdd,
        VK_SUBTRACT => KeyCode::NumpadSubtract,
        VK_MULTIPLY => KeyCode::NumpadMultiply,
        VK_DIVIDE => KeyCode::NumpadDivide,
        VK_DECIMAL => KeyCode::NumpadDecimal,
        _ => return None,
    })
}
