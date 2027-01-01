use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use autoclicker_core::InterruptibleTimer;
use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
use windows_sys::Win32::System::Threading::{
    CreateWaitableTimerExW, SetWaitableTimer, WaitForSingleObject,
    CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS,
};

pub struct WindowsTimer;

impl WindowsTimer {
    pub fn new() -> Self {
        Self
    }

    fn sleep_slice(ms: u64) {
        if ms == 0 {
            return;
        }
        unsafe {
            let handle: HANDLE = CreateWaitableTimerExW(
                std::ptr::null(),
                std::ptr::null(),
                CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
                TIMER_ALL_ACCESS,
            );
            if !handle.is_null() {
                // Negative value = relative time in 100-nanosecond intervals
                let due_time: i64 = -(ms as i64) * 10_000;
                let ok = SetWaitableTimer(handle, &due_time, 0, None, std::ptr::null(), 0);
                if ok != 0 {
                    WaitForSingleObject(handle, (ms as u32).saturating_add(50));
                } else {
                    std::thread::sleep(Duration::from_millis(ms));
                }
                CloseHandle(handle);
                return;
            }
        }
        std::thread::sleep(Duration::from_millis(ms));
    }
}

impl Default for WindowsTimer {
    fn default() -> Self {
        Self::new()
    }
}

impl InterruptibleTimer for WindowsTimer {
    fn wait_ms(&self, ms: u64, stop_flag: &AtomicBool) -> bool {
        if ms == 0 {
            return !stop_flag.load(Ordering::SeqCst);
        }
        let target = Duration::from_millis(ms);
        let start = Instant::now();
        while start.elapsed() < target {
            if stop_flag.load(Ordering::SeqCst) {
                return false;
            }
            let remaining = target.saturating_sub(start.elapsed());
            let slice_ms = remaining.as_millis().clamp(1, 10) as u64;
            Self::sleep_slice(slice_ms);
        }
        !stop_flag.load(Ordering::SeqCst)
    }
}
