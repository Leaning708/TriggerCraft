use autoclicker_core::{AndroidKey, KeyCode};

pub const SCRCPY_SERVER_VERSION: &str = "3.1";
pub const SC_POINTER_ID_MOUSE: u64 = u64::MAX;
pub const SC_POINTER_ID_GENERIC_FINGER: u64 = u64::MAX - 1;

pub const SC_CONTROL_MSG_TYPE_INJECT_KEYCODE: u8 = 0;
pub const SC_CONTROL_MSG_TYPE_INJECT_TOUCH_EVENT: u8 = 2;
pub const SC_CONTROL_MSG_TYPE_BACK_OR_SCREEN_ON: u8 = 4;
pub const SC_CONTROL_MSG_TYPE_SET_DISPLAY_POWER: u8 = 10;
pub const SC_CONTROL_MSG_TYPE_RESET_VIDEO: u8 = 17;

pub const AKEY_EVENT_ACTION_DOWN: u8 = 0;
pub const AKEY_EVENT_ACTION_UP: u8 = 1;

pub const AMOTION_EVENT_ACTION_DOWN: u8 = 0;
pub const AMOTION_EVENT_ACTION_UP: u8 = 1;
pub const AMOTION_EVENT_ACTION_MOVE: u8 = 2;

pub const PACKET_FLAG_CONFIG: u64 = 1u64 << 63;
pub const PACKET_FLAG_KEY_FRAME: u64 = 1u64 << 62;
pub const PACKET_PTS_MASK: u64 = !(PACKET_FLAG_CONFIG | PACKET_FLAG_KEY_FRAME);

pub const CODEC_ID_H264: u32 = 0x6832_3634; // "h264"

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AndroidCommand {
    Keycode(u32),
    DisplayPower(bool),
}

pub fn encode_inject_touch(
    action: u8,
    pointer_id: u64,
    x: i32,
    y: i32,
    screen_w: u16,
    screen_h: u16,
    pressure: u16,
) -> [u8; 32] {
    let mut buf = [0u8; 32];
    buf[0] = SC_CONTROL_MSG_TYPE_INJECT_TOUCH_EVENT;
    buf[1] = action;
    buf[2..10].copy_from_slice(&pointer_id.to_be_bytes());
    buf[10..14].copy_from_slice(&x.to_be_bytes());
    buf[14..18].copy_from_slice(&y.to_be_bytes());
    buf[18..20].copy_from_slice(&screen_w.to_be_bytes());
    buf[20..22].copy_from_slice(&screen_h.to_be_bytes());
    buf[22..24].copy_from_slice(&pressure.to_be_bytes());
    // action_button = 0 (buf[24..28]), buttons = 0 (buf[28..32])
    buf
}

pub fn encode_inject_keycode(action: u8, keycode: u32, repeat: u32, metastate: u32) -> [u8; 14] {
    let mut buf = [0u8; 14];
    buf[0] = SC_CONTROL_MSG_TYPE_INJECT_KEYCODE;
    buf[1] = action;
    buf[2..6].copy_from_slice(&keycode.to_be_bytes());
    buf[6..10].copy_from_slice(&repeat.to_be_bytes());
    buf[10..14].copy_from_slice(&metastate.to_be_bytes());
    buf
}

pub fn encode_back_or_screen_on(action: u8) -> [u8; 2] {
    [SC_CONTROL_MSG_TYPE_BACK_OR_SCREEN_ON, action]
}

pub fn encode_set_display_power(on: bool) -> [u8; 2] {
    [SC_CONTROL_MSG_TYPE_SET_DISPLAY_POWER, u8::from(on)]
}

pub fn encode_reset_video() -> [u8; 1] {
    [SC_CONTROL_MSG_TYPE_RESET_VIDEO]
}

pub fn parse_video_header(buf: &[u8; 12]) -> (u32, u32, u32) {
    let codec_id = u32::from_be_bytes([buf[0], buf[1], buf[2], buf[3]]);
    let width = u32::from_be_bytes([buf[4], buf[5], buf[6], buf[7]]);
    let height = u32::from_be_bytes([buf[8], buf[9], buf[10], buf[11]]);
    (codec_id, width, height)
}

pub fn parse_frame_meta(buf: &[u8; 12]) -> (u64, bool, bool, u32) {
    let pts_and_flags = u64::from_be_bytes([
        buf[0], buf[1], buf[2], buf[3], buf[4], buf[5], buf[6], buf[7],
    ]);
    let is_config = (pts_and_flags & PACKET_FLAG_CONFIG) != 0;
    let is_keyframe = !is_config && (pts_and_flags & PACKET_FLAG_KEY_FRAME) != 0;
    let pts = if is_config {
        0
    } else {
        pts_and_flags & PACKET_PTS_MASK
    };
    let packet_size = u32::from_be_bytes([buf[8], buf[9], buf[10], buf[11]]);
    (pts, is_config, is_keyframe, packet_size)
}

pub fn map_android_key(key: AndroidKey) -> AndroidCommand {
    match key {
        AndroidKey::Back => AndroidCommand::Keycode(4),       // KEYCODE_BACK
        AndroidKey::Home => AndroidCommand::Keycode(3),       // KEYCODE_HOME
        AndroidKey::AppSwitch => AndroidCommand::Keycode(187), // KEYCODE_APP_SWITCH
        AndroidKey::Power => AndroidCommand::Keycode(26),     // KEYCODE_POWER
        AndroidKey::VolumeUp => AndroidCommand::Keycode(24),  // KEYCODE_VOLUME_UP
        AndroidKey::VolumeDown => AndroidCommand::Keycode(25), // KEYCODE_VOLUME_DOWN
        AndroidKey::ScreenOff => AndroidCommand::DisplayPower(false),
        AndroidKey::ScreenOn => AndroidCommand::DisplayPower(true),
    }
}

pub fn map_key_code_to_android(key: KeyCode) -> Option<u32> {
    let code = match key {
        KeyCode::A => 29,
        KeyCode::B => 30,
        KeyCode::C => 31,
        KeyCode::D => 32,
        KeyCode::E => 33,
        KeyCode::F => 34,
        KeyCode::G => 35,
        KeyCode::H => 36,
        KeyCode::I => 37,
        KeyCode::J => 38,
        KeyCode::K => 39,
        KeyCode::L => 40,
        KeyCode::M => 41,
        KeyCode::N => 42,
        KeyCode::O => 43,
        KeyCode::P => 44,
        KeyCode::Q => 45,
        KeyCode::R => 46,
        KeyCode::S => 47,
        KeyCode::T => 48,
        KeyCode::U => 49,
        KeyCode::V => 50,
        KeyCode::W => 51,
        KeyCode::X => 52,
        KeyCode::Y => 53,
        KeyCode::Z => 54,
        KeyCode::Digit0 => 7,
        KeyCode::Digit1 => 8,
        KeyCode::Digit2 => 9,
        KeyCode::Digit3 => 10,
        KeyCode::Digit4 => 11,
        KeyCode::Digit5 => 12,
        KeyCode::Digit6 => 13,
        KeyCode::Digit7 => 14,
        KeyCode::Digit8 => 15,
        KeyCode::Digit9 => 16,
        KeyCode::ArrowUp => 19,
        KeyCode::ArrowDown => 20,
        KeyCode::ArrowLeft => 21,
        KeyCode::ArrowRight => 22,
        KeyCode::Tab => 61,
        KeyCode::Space => 62,
        KeyCode::Enter => 66,
        KeyCode::Backspace => 67,
        KeyCode::Minus => 69,
        KeyCode::Equal => 70,
        KeyCode::BracketLeft => 71,
        KeyCode::BracketRight => 72,
        KeyCode::Backslash => 73,
        KeyCode::Semicolon => 74,
        KeyCode::Quote => 75,
        KeyCode::Slash => 76,
        KeyCode::Comma => 55,
        KeyCode::Period => 56,
        KeyCode::Backquote => 68,
        KeyCode::Escape => 4, // BACK on Android
        KeyCode::Delete => 112,
        KeyCode::Home => 3, // HOME on Android
        KeyCode::End => 123,
        KeyCode::PageUp => 92,
        KeyCode::PageDown => 93,
        KeyCode::LeftAlt => 57,
        KeyCode::RightAlt => 58,
        KeyCode::LeftShift => 59,
        KeyCode::RightShift => 60,
        KeyCode::LeftCtrl => 113,
        KeyCode::RightCtrl => 114,
        KeyCode::CapsLock => 115,
        KeyCode::Numpad0 => 144,
        KeyCode::Numpad1 => 145,
        KeyCode::Numpad2 => 146,
        KeyCode::Numpad3 => 147,
        KeyCode::Numpad4 => 148,
        KeyCode::Numpad5 => 149,
        KeyCode::Numpad6 => 150,
        KeyCode::Numpad7 => 151,
        KeyCode::Numpad8 => 152,
        KeyCode::Numpad9 => 153,
        KeyCode::NumpadDivide => 154,
        KeyCode::NumpadMultiply => 155,
        KeyCode::NumpadSubtract => 156,
        KeyCode::NumpadAdd => 157,
        KeyCode::NumpadDecimal => 158,
        KeyCode::F1 => 131,
        KeyCode::F2 => 132,
        KeyCode::F3 => 133,
        KeyCode::F4 => 134,
        KeyCode::F5 => 135,
        KeyCode::F6 => 136,
        KeyCode::F7 => 137,
        KeyCode::F8 => 138,
        KeyCode::F9 => 139,
        KeyCode::F10 => 140,
        KeyCode::F11 => 141,
        KeyCode::F12 => 142,
        _ => return None,
    };
    Some(code)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scrcpy_v31_touch_packet_layout_is_32_bytes() {
        let pkt = encode_inject_touch(
            AMOTION_EVENT_ACTION_DOWN,
            SC_POINTER_ID_GENERIC_FINGER,
            512,
            1024,
            1080,
            2400,
            0xFFFF,
        );
        assert_eq!(pkt.len(), 32);
        assert_eq!(pkt[0], 2);
        assert_eq!(pkt[1], 0);
        assert_eq!(&pkt[2..10], &SC_POINTER_ID_GENERIC_FINGER.to_be_bytes());
        assert_eq!(&pkt[10..14], &512i32.to_be_bytes());
        assert_eq!(&pkt[14..18], &1024i32.to_be_bytes());
        assert_eq!(&pkt[18..20], &1080u16.to_be_bytes());
        assert_eq!(&pkt[20..22], &2400u16.to_be_bytes());
        assert_eq!(&pkt[22..24], &0xFFFFu16.to_be_bytes());
        assert_eq!(&pkt[24..28], &0u32.to_be_bytes());
        assert_eq!(&pkt[28..32], &0u32.to_be_bytes());
    }

    #[test]
    fn scrcpy_v31_keycode_and_power_packets() {
        let kp = encode_inject_keycode(AKEY_EVENT_ACTION_DOWN, 4, 0, 0);
        assert_eq!(kp.len(), 14);
        assert_eq!(kp[0], 0);
        assert_eq!(kp[1], 0);
        assert_eq!(&kp[2..6], &4u32.to_be_bytes());

        assert_eq!(encode_set_display_power(false), [10, 0]);
        assert_eq!(encode_set_display_power(true), [10, 1]);
        assert_eq!(encode_back_or_screen_on(0), [4, 0]);
        assert_eq!(encode_reset_video(), [17]);
    }

    #[test]
    fn scrcpy_v31_video_header_and_frame_meta_flags() {
        let mut hdr = [0u8; 12];
        hdr[0..4].copy_from_slice(&CODEC_ID_H264.to_be_bytes());
        hdr[4..8].copy_from_slice(&1080u32.to_be_bytes());
        hdr[8..12].copy_from_slice(&2400u32.to_be_bytes());
        assert_eq!(parse_video_header(&hdr), (CODEC_ID_H264, 1080, 2400));

        let mut meta_cfg = [0u8; 12];
        meta_cfg[0..8].copy_from_slice(&PACKET_FLAG_CONFIG.to_be_bytes());
        meta_cfg[8..12].copy_from_slice(&38u32.to_be_bytes());
        assert_eq!(parse_frame_meta(&meta_cfg), (0, true, false, 38));

        let mut meta_kf = [0u8; 12];
        let pts_kf = PACKET_FLAG_KEY_FRAME | 123_456u64;
        meta_kf[0..8].copy_from_slice(&pts_kf.to_be_bytes());
        meta_kf[8..12].copy_from_slice(&4096u32.to_be_bytes());
        assert_eq!(parse_frame_meta(&meta_kf), (123_456, false, true, 4096));
    }
}
