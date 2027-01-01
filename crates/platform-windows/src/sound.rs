use autoclicker_core::{SoundCue, SoundFeedback};
use windows_sys::Win32::System::Diagnostics::Debug::Beep;

pub struct WindowsSoundFeedback;

impl WindowsSoundFeedback {
    pub fn new() -> Self {
        Self
    }
}

impl Default for WindowsSoundFeedback {
    fn default() -> Self {
        Self::new()
    }
}

impl SoundFeedback for WindowsSoundFeedback {
    fn play(&self, cue: SoundCue) {
        std::thread::spawn(move || unsafe {
            match cue {
                SoundCue::Start => {
                    Beep(880, 70);
                }
                SoundCue::Stop => {
                    Beep(520, 90);
                }
                SoundCue::RecordStart => {
                    Beep(1046, 60);
                    Beep(1318, 60);
                }
                SoundCue::RecordStop => {
                    Beep(1318, 60);
                    Beep(880, 80);
                }
                SoundCue::Error => {
                    Beep(300, 140);
                }
            }
        });
    }
}
