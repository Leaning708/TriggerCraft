pub mod hotkey;
pub mod hud;
pub mod input;
pub mod overlay;
pub mod recorder;
pub mod snipper;
pub mod sound;
pub mod system;
pub mod timer;
pub mod vision;

pub use hotkey::WindowsHotkeyManager;
pub use hud::WindowsHudOverlay;
pub use input::{is_extended_vk, key_code_to_vk, vk_to_key_code, WindowsInputDriver};
pub use overlay::WindowsVisionOverlay;
pub use recorder::WindowsMacroRecorder;
pub use snipper::pick_screen_region;
pub use sound::WindowsSoundFeedback;
pub use system::{
    get_cursor_pos, is_elevated, relaunch_as_admin, set_always_on_top, WindowsSystemPowerBackend,
};
pub use timer::WindowsTimer;
pub use vision::{
    capture_template_png, save_bgra_rect_as_png, CapturedImage, ScreenCapturer,
    WindowsGdiCapturer, WindowsVisionBackend,
};
