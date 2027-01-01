//! Placeholder crate for the future macOS driver.
//!
//! Planned implementation:
//! - Input injection via CoreGraphics (`CGEventCreateMouseEvent` / `CGEventCreateKeyboardEvent` / `CGEventPost`)
//! - Accessibility permission checks (`AXIsProcessTrusted`)
//! - Global hotkeys via Carbon `RegisterEventHotKey` or `CGEventTap`
//! - On-demand macro recording via `CGEventTapCreate`
