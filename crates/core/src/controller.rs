use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::action::{ClickPosition, ClickType, KeyPressMode, MouseButton, TriggerAction};
use crate::config::{
    ActiveMode, MouseMoveProfile, PlaybackOptions, QuickClickConfig, RecordOptions, StopCondition,
    MIN_INTERVAL_MS,
};
use crate::driver::{
    InputDriver, InterruptibleTimer, NoopSystemPowerBackend, NoopVisualOverlayBackend,
    OverlayMarker, PressedGuard, RecorderBackend, SoundCue, SoundFeedback, SystemPowerBackend,
    VisionBackend, VisualOverlayBackend,
};
use crate::humanizer::{compute_point_click_zone, compute_vision_click_zone, Humanizer};
use crate::macro_model::{
    build_steps_from_raw, BranchCondition, BranchFlowAction, BranchMatchMode, ClickJitterConfig,
    MacroScript, MacroStep, ScreenRect, SystemPowerAction,
};
use crate::monitor::{
    describe_macro_step, describe_trigger_action, label_android_key, label_power_action,
    MonitorLogEntry, MonitorLogLevel, MonitorTracker,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum EngineStatus {
    Idle,
    QuickClicking,
    MacroPlaying,
    MacroRecording,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EngineSnapshot {
    pub status: EngineStatus,
    pub active_mode: ActiveMode,
    pub active_task_name: String,
    pub action_count: u64,
    pub loop_count: u64,
    pub elapsed_ms: u64,
    pub recorded_event_count: u64,
    pub has_recorded_macro: bool,
    pub sound_enabled: bool,
    pub is_elevated: bool,
    pub last_error: Option<String>,
    pub prev_action: String,
    pub current_action: String,
    pub next_action: String,
    pub current_step_index: Option<usize>,
    pub total_steps: usize,
    pub target_count: Option<u64>,
    pub target_seconds: Option<u64>,
    pub actions_per_sec: f64,
    pub last_interval_ms: Option<u64>,
    pub last_hold_ms: Option<u64>,
    pub recent_intervals_ms: Vec<u64>,
    pub pressed_inputs: Vec<String>,
    pub logs: Vec<MonitorLogEntry>,
}

struct SharedState {
    status: EngineStatus,
    active_mode: ActiveMode,
    active_task_name: String,
    quick_config: QuickClickConfig,
    active_macro: Option<MacroScript>,
    record_options: RecordOptions,
    latest_recorded_macro: Option<MacroScript>,
    start_instant: Option<Instant>,
    last_elapsed_ms: u64,
    last_error: Option<String>,
    record_counter: u64,
}

pub struct EngineController {
    input: Arc<dyn InputDriver>,
    sound: Arc<dyn SoundFeedback>,
    timer: Arc<dyn InterruptibleTimer>,
    recorder: Arc<dyn RecorderBackend>,
    vision: Arc<dyn VisionBackend>,
    overlay: Arc<dyn VisualOverlayBackend>,
    power: Arc<dyn SystemPowerBackend>,
    monitor: Arc<MonitorTracker>,
    state: Arc<Mutex<SharedState>>,
    stop_flag: Arc<AtomicBool>,
    action_count: Arc<AtomicU64>,
    loop_count: Arc<AtomicU64>,
    sound_enabled: Arc<AtomicBool>,
    worker: Mutex<Option<JoinHandle<()>>>,
}

fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

impl EngineController {
    pub fn new(
        input: Arc<dyn InputDriver>,
        sound: Arc<dyn SoundFeedback>,
        timer: Arc<dyn InterruptibleTimer>,
        recorder: Arc<dyn RecorderBackend>,
        vision: Arc<dyn VisionBackend>,
    ) -> Self {
        Self::with_overlay(
            input,
            sound,
            timer,
            recorder,
            vision,
            Arc::new(NoopVisualOverlayBackend),
        )
    }

    pub fn with_overlay(
        input: Arc<dyn InputDriver>,
        sound: Arc<dyn SoundFeedback>,
        timer: Arc<dyn InterruptibleTimer>,
        recorder: Arc<dyn RecorderBackend>,
        vision: Arc<dyn VisionBackend>,
        overlay: Arc<dyn VisualOverlayBackend>,
    ) -> Self {
        Self::with_backends(
            input,
            sound,
            timer,
            recorder,
            vision,
            overlay,
            Arc::new(NoopSystemPowerBackend),
        )
    }

    pub fn with_backends(
        input: Arc<dyn InputDriver>,
        sound: Arc<dyn SoundFeedback>,
        timer: Arc<dyn InterruptibleTimer>,
        recorder: Arc<dyn RecorderBackend>,
        vision: Arc<dyn VisionBackend>,
        overlay: Arc<dyn VisualOverlayBackend>,
        power: Arc<dyn SystemPowerBackend>,
    ) -> Self {
        Self {
            input,
            sound,
            timer,
            recorder,
            vision,
            overlay,
            power,
            monitor: Arc::new(MonitorTracker::new()),
            state: Arc::new(Mutex::new(SharedState {
                status: EngineStatus::Idle,
                active_mode: ActiveMode::QuickClicker,
                active_task_name: "未运行".to_string(),
                quick_config: QuickClickConfig::default(),
                active_macro: None,
                record_options: RecordOptions::default(),
                latest_recorded_macro: None,
                start_instant: None,
                last_elapsed_ms: 0,
                last_error: None,
                record_counter: 0,
            })),
            stop_flag: Arc::new(AtomicBool::new(false)),
            action_count: Arc::new(AtomicU64::new(0)),
            loop_count: Arc::new(AtomicU64::new(0)),
            sound_enabled: Arc::new(AtomicBool::new(true)),
            worker: Mutex::new(None),
        }
    }

    fn play_cue(&self, cue: SoundCue) {
        if self.sound_enabled.load(Ordering::Relaxed) {
            self.sound.play(cue);
        }
    }

    fn lock_state(&self) -> std::sync::MutexGuard<'_, SharedState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn refresh_idle_preview(&self) {
        let (status, mode, quick_desc, macro_preview) = {
            let s = self.lock_state();
            let qd = describe_trigger_action(&s.quick_config.action);
            let mp = s.active_macro.as_ref().map(|m| {
                if let Some(first) = m.steps.first() {
                    format!("宏「{}」第1步: {}", m.name, describe_macro_step(first))
                } else {
                    format!("宏「{}」(空)", m.name)
                }
            });
            (s.status, s.active_mode, qd, mp)
        };
        if status == EngineStatus::Idle {
            let next = match mode {
                ActiveMode::QuickClicker => format!("下次启动: {quick_desc}"),
                ActiveMode::MacroPlayer => macro_preview
                    .map(|p| format!("下次启动: {p}"))
                    .unwrap_or_else(|| "尚未选择宏脚本".to_string()),
            };
            self.monitor
                .set_timeline(None, "待机中 · 等待启动".to_string(), next);
        }
    }

    pub fn update_quick_config(&self, cfg: QuickClickConfig) {
        self.lock_state().quick_config = cfg;
        self.refresh_idle_preview();
    }

    pub fn update_active_macro(&self, script: Option<MacroScript>) {
        self.lock_state().active_macro = script;
        self.refresh_idle_preview();
    }

    pub fn set_active_mode(&self, mode: ActiveMode) {
        self.lock_state().active_mode = mode;
        self.refresh_idle_preview();
    }

    pub fn set_record_options(&self, opts: RecordOptions) {
        self.lock_state().record_options = opts;
    }

    pub fn set_sound_enabled(&self, enabled: bool) {
        self.sound_enabled.store(enabled, Ordering::Relaxed);
    }

    pub fn set_error(&self, err: Option<String>) {
        if let Some(e) = &err {
            self.monitor.push_log(MonitorLogLevel::Warning, e.clone());
        }
        self.lock_state().last_error = err;
    }

    pub fn clear_monitor_logs(&self) {
        self.monitor.clear_logs();
    }

    pub fn set_overlay_markers(&self, markers: Vec<OverlayMarker>, ttl_ms: u64) {
        self.overlay.set_markers(markers, ttl_ms);
    }

    pub fn clear_overlay(&self) {
        self.overlay.clear();
    }

    fn join_worker(&self) {
        let handle = self
            .worker
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take();
        if let Some(h) = handle {
            let _ = h.join();
        }
    }

    pub fn stop_all(&self) {
        let current_status = self.lock_state().status;
        if current_status == EngineStatus::MacroRecording {
            let _ = self.stop_recording();
            return;
        }

        self.stop_flag.store(true, Ordering::SeqCst);
        self.join_worker();

        let mut s = self.lock_state();
        let was_running = matches!(
            s.status,
            EngineStatus::QuickClicking | EngineStatus::MacroPlaying
        );
        if let Some(started) = s.start_instant.take() {
            s.last_elapsed_ms = started.elapsed().as_millis() as u64;
        }
        s.status = EngineStatus::Idle;
        drop(s);

        self.monitor.set_pressed(Vec::new());
        if was_running {
            self.overlay.clear();
            self.monitor
                .push_log(MonitorLogLevel::System, "任务已停止 · 所有按键已释放".to_string());
            self.refresh_idle_preview();
            self.play_cue(SoundCue::Stop);
        }
    }

    pub fn start_quick_click(&self) -> Result<(), String> {
        self.stop_all();
        let cfg = {
            let mut s = self.lock_state();
            s.status = EngineStatus::QuickClicking;
            s.active_mode = ActiveMode::QuickClicker;
            s.active_task_name = cfg_task_name(&s.quick_config);
            s.start_instant = Some(Instant::now());
            s.last_elapsed_ms = 0;
            s.last_error = None;
            s.quick_config.clone()
        };

        let (target_count, target_seconds) = stop_condition_targets(cfg.stop_condition);
        self.monitor.reset_for_run(target_count, target_seconds, 0);
        let desc = describe_trigger_action(&cfg.action);
        self.monitor.set_timeline(
            None,
            format!("准备执行: {desc}"),
            desc.clone(),
        );
        self.monitor.push_log(
            MonitorLogLevel::System,
            format!("启动快捷连点 · {}", cfg_task_name(&cfg)),
        );

        self.action_count.store(0, Ordering::Relaxed);
        self.loop_count.store(0, Ordering::Relaxed);
        self.stop_flag.store(false, Ordering::SeqCst);
        self.play_cue(SoundCue::Start);

        let input = Arc::clone(&self.input);
        let timer = Arc::clone(&self.timer);
        let sound = Arc::clone(&self.sound);
        let sound_enabled = Arc::clone(&self.sound_enabled);
        let stop_flag = Arc::clone(&self.stop_flag);
        let action_count = Arc::clone(&self.action_count);
        let state = Arc::clone(&self.state);
        let monitor = Arc::clone(&self.monitor);

        let handle = thread::Builder::new()
            .name("ac-quick-worker".to_string())
            .spawn(move || {
                let res = run_quick_click(
                    cfg,
                    input.as_ref(),
                    timer.as_ref(),
                    stop_flag.as_ref(),
                    action_count.as_ref(),
                    Arc::clone(&monitor),
                );
                let natural_finish = !stop_flag.load(Ordering::SeqCst);
                let mut s = state.lock().unwrap_or_else(|e| e.into_inner());
                if let Some(started) = s.start_instant.take() {
                    s.last_elapsed_ms = started.elapsed().as_millis() as u64;
                }
                if let Err(err) = res {
                    monitor.push_log(MonitorLogLevel::Warning, format!("连点出错: {err}"));
                    s.last_error = Some(err);
                    if sound_enabled.load(Ordering::Relaxed) {
                        sound.play(SoundCue::Error);
                    }
                } else if natural_finish {
                    monitor.push_log(MonitorLogLevel::System, "快捷连点已完成".to_string());
                    if sound_enabled.load(Ordering::Relaxed) {
                        sound.play(SoundCue::Stop);
                    }
                }
                if s.status == EngineStatus::QuickClicking {
                    s.status = EngineStatus::Idle;
                    let next_preview = describe_trigger_action(&s.quick_config.action);
                    monitor.set_timeline(
                        None,
                        "待机中 · 等待启动".to_string(),
                        format!("下次启动: {next_preview}"),
                    );
                }
                monitor.set_pressed(Vec::new());
            })
            .map_err(|e| format!("启动连点线程失败: {e}"))?;

        *self.worker.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle);
        Ok(())
    }

    pub fn start_macro_playback(&self) -> Result<(), String> {
        self.stop_all();
        let script = self.lock_state().active_macro.clone();
        let Some(script) = script else {
            let msg = "请先选择或录制一个宏脚本".to_string();
            self.set_error(Some(msg.clone()));
            self.play_cue(SoundCue::Error);
            return Err(msg);
        };
        if script.steps.is_empty() {
            let msg = "当前宏脚本为空，无法回放".to_string();
            self.set_error(Some(msg.clone()));
            self.play_cue(SoundCue::Error);
            return Err(msg);
        }

        {
            let mut s = self.lock_state();
            s.status = EngineStatus::MacroPlaying;
            s.active_mode = ActiveMode::MacroPlayer;
            s.active_task_name = format!("宏: {}", script.name);
            s.start_instant = Some(Instant::now());
            s.last_elapsed_ms = 0;
            s.last_error = None;
        }

        let (target_count, target_seconds) = stop_condition_targets(script.playback.loop_mode);
        self.monitor
            .reset_for_run(target_count, target_seconds, script.steps.len());
        let first_desc = describe_macro_step(&script.steps[0]);
        self.monitor
            .set_timeline(None, format!("准备回放: {}", script.name), first_desc);
        self.monitor.push_log(
            MonitorLogLevel::System,
            format!("开始回放宏「{}」（{} 步）", script.name, script.steps.len()),
        );

        self.action_count.store(0, Ordering::Relaxed);
        self.loop_count.store(0, Ordering::Relaxed);
        self.stop_flag.store(false, Ordering::SeqCst);
        self.play_cue(SoundCue::Start);

        let input = Arc::clone(&self.input);
        let timer = Arc::clone(&self.timer);
        let vision = Arc::clone(&self.vision);
        let overlay = Arc::clone(&self.overlay);
        let power = Arc::clone(&self.power);
        let sound = Arc::clone(&self.sound);
        let sound_enabled = Arc::clone(&self.sound_enabled);
        let stop_flag = Arc::clone(&self.stop_flag);
        let action_count = Arc::clone(&self.action_count);
        let loop_count = Arc::clone(&self.loop_count);
        let state = Arc::clone(&self.state);
        let monitor = Arc::clone(&self.monitor);

        let handle = thread::Builder::new()
            .name("ac-macro-worker".to_string())
            .spawn(move || {
                let clear_on_exit = script.playback.show_visual_overlay;
                let res = run_macro_playback(
                    script,
                    input.as_ref(),
                    timer.as_ref(),
                    vision.as_ref(),
                    overlay.as_ref(),
                    power.as_ref(),
                    stop_flag.as_ref(),
                    action_count.as_ref(),
                    loop_count.as_ref(),
                    Arc::clone(&monitor),
                );
                if clear_on_exit {
                    overlay.clear();
                }
                let natural_finish = !stop_flag.load(Ordering::SeqCst);
                let mut s = state.lock().unwrap_or_else(|e| e.into_inner());
                if let Some(started) = s.start_instant.take() {
                    s.last_elapsed_ms = started.elapsed().as_millis() as u64;
                }
                if let Err(err) = res {
                    monitor.push_log(MonitorLogLevel::Warning, format!("宏回放出错: {err}"));
                    s.last_error = Some(err);
                    if sound_enabled.load(Ordering::Relaxed) {
                        sound.play(SoundCue::Error);
                    }
                } else if natural_finish {
                    monitor.push_log(MonitorLogLevel::System, "宏回放已完成".to_string());
                    if sound_enabled.load(Ordering::Relaxed) {
                        sound.play(SoundCue::Stop);
                    }
                }
                if s.status == EngineStatus::MacroPlaying {
                    s.status = EngineStatus::Idle;
                    let next_preview = s
                        .active_macro
                        .as_ref()
                        .and_then(|m| m.steps.first().map(|st| format!("宏「{}」: {}", m.name, describe_macro_step(st))))
                        .unwrap_or_else(|| "尚未选择宏脚本".to_string());
                    monitor.set_timeline(
                        None,
                        "待机中 · 等待启动".to_string(),
                        format!("下次启动: {next_preview}"),
                    );
                }
                monitor.set_pressed(Vec::new());
            })
            .map_err(|e| format!("启动宏回放线程失败: {e}"))?;

        *self.worker.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle);
        Ok(())
    }

    pub fn toggle_active_mode(&self) -> Result<(), String> {
        let (status, mode) = {
            let s = self.lock_state();
            (s.status, s.active_mode)
        };
        match status {
            EngineStatus::Idle => match mode {
                ActiveMode::QuickClicker => self.start_quick_click(),
                ActiveMode::MacroPlayer => self.start_macro_playback(),
            },
            EngineStatus::QuickClicking | EngineStatus::MacroPlaying => {
                self.stop_all();
                Ok(())
            }
            EngineStatus::MacroRecording => self.stop_recording(),
        }
    }

    pub fn start_recording(&self, ignore_vk: u32) -> Result<(), String> {
        self.stop_all();
        if let Err(err) = self.recorder.start(ignore_vk) {
            self.set_error(Some(err.clone()));
            self.play_cue(SoundCue::Error);
            return Err(err);
        }

        {
            let mut s = self.lock_state();
            s.status = EngineStatus::MacroRecording;
            s.active_task_name = "宏录制中".to_string();
            s.start_instant = Some(Instant::now());
            s.last_elapsed_ms = 0;
            s.last_error = None;
        }
        self.monitor.reset_for_run(None, None, 0);
        self.monitor.set_timeline(
            Some("开始录制".to_string()),
            "等待捕获鼠键输入...".to_string(),
            "按录制热键结束并保存宏".to_string(),
        );
        self.monitor
            .push_log(MonitorLogLevel::System, "开始录制宏（已按需挂载输入钩子）".to_string());
        self.action_count.store(0, Ordering::Relaxed);
        self.loop_count.store(0, Ordering::Relaxed);
        self.play_cue(SoundCue::RecordStart);
        Ok(())
    }

    pub fn stop_recording(&self) -> Result<(), String> {
        let status = self.lock_state().status;
        if status != EngineStatus::MacroRecording {
            return Ok(());
        }

        let raw_result = self.recorder.stop();
        let (opts, seq) = {
            let mut s = self.lock_state();
            if let Some(started) = s.start_instant.take() {
                s.last_elapsed_ms = started.elapsed().as_millis() as u64;
            }
            s.status = EngineStatus::Idle;
            s.record_counter += 1;
            (s.record_options, s.record_counter)
        };

        let raw_events = match raw_result {
            Ok(ev) => ev,
            Err(err) => {
                self.set_error(Some(err.clone()));
                self.play_cue(SoundCue::Error);
                return Err(err);
            }
        };

        let steps = build_steps_from_raw(&raw_events, &opts);
        let step_count = steps.len();
        let ts = now_epoch_ms();
        let script = MacroScript {
            id: format!("macro_{ts}_{seq}"),
            name: format!("录制宏 #{seq}"),
            created_at_ms: ts,
            updated_at_ms: ts,
            steps,
            playback: PlaybackOptions::default(),
        };

        {
            let mut s = self.lock_state();
            s.active_task_name = format!("已录制: {}", script.name);
            s.active_macro = Some(script.clone());
            s.latest_recorded_macro = Some(script);
        }

        self.monitor.push_log(
            MonitorLogLevel::System,
            format!("录制完成 · 共生成 {step_count} 个步骤（已卸载钩子）"),
        );
        self.refresh_idle_preview();
        self.play_cue(SoundCue::RecordStop);
        Ok(())
    }

    pub fn toggle_recording(&self, ignore_vk: u32) -> Result<(), String> {
        let status = self.lock_state().status;
        if status == EngineStatus::MacroRecording {
            self.stop_recording()
        } else {
            self.start_recording(ignore_vk)
        }
    }

    pub fn take_recorded_macro(&self) -> Option<MacroScript> {
        self.lock_state().latest_recorded_macro.take()
    }

    pub fn snapshot(&self, is_elevated: bool, extra_error: Option<String>) -> EngineSnapshot {
        let (status, active_mode, active_task_name, has_recorded_macro, elapsed_ms, last_error) = {
            let s = self.lock_state();
            let elapsed_ms = s
                .start_instant
                .map(|t| t.elapsed().as_millis() as u64)
                .unwrap_or(s.last_elapsed_ms);
            (
                s.status,
                s.active_mode,
                s.active_task_name.clone(),
                s.latest_recorded_macro.is_some(),
                elapsed_ms,
                s.last_error.clone().or(extra_error),
            )
        };

        let mut view = self.monitor.read_view();
        let recorded_event_count = if status == EngineStatus::MacroRecording {
            let (prev_ev, cur_ev) = self.recorder.live_recent_actions();
            if !prev_ev.is_empty() {
                view.prev_action = prev_ev;
            }
            if !cur_ev.is_empty() {
                view.current_action = cur_ev;
            }
            view.next_action = "继续录制输入... (按录制热键结束保存)".to_string();
            self.recorder.live_event_count()
        } else {
            0
        };

        EngineSnapshot {
            status,
            active_mode,
            active_task_name,
            action_count: self.action_count.load(Ordering::Relaxed),
            loop_count: self.loop_count.load(Ordering::Relaxed),
            elapsed_ms,
            recorded_event_count,
            has_recorded_macro,
            sound_enabled: self.sound_enabled.load(Ordering::Relaxed),
            is_elevated,
            last_error,
            prev_action: view.prev_action,
            current_action: view.current_action,
            next_action: view.next_action,
            current_step_index: view.current_step_index,
            total_steps: view.total_steps,
            target_count: view.target_count,
            target_seconds: view.target_seconds,
            actions_per_sec: view.actions_per_sec,
            last_interval_ms: view.last_interval_ms,
            last_hold_ms: view.last_hold_ms,
            recent_intervals_ms: view.recent_intervals_ms,
            pressed_inputs: view.pressed_inputs,
            logs: view.logs,
        }
    }
}

impl Drop for EngineController {
    fn drop(&mut self) {
        self.stop_all();
    }
}

fn cfg_task_name(cfg: &QuickClickConfig) -> String {
    if cfg.name.trim().is_empty() {
        "快捷连点".to_string()
    } else {
        cfg.name.clone()
    }
}

fn stop_condition_targets(cond: StopCondition) -> (Option<u64>, Option<u64>) {
    match cond {
        StopCondition::Infinite => (None, None),
        StopCondition::Count { max_count } => (Some(max_count), None),
        StopCondition::Duration { max_seconds } => (None, Some(max_seconds)),
    }
}

fn duration_reached(started: Instant, cond: StopCondition) -> bool {
    match cond {
        StopCondition::Duration { max_seconds } => {
            max_seconds > 0 && started.elapsed().as_secs() >= max_seconds
        }
        _ => false,
    }
}

fn run_quick_click(
    cfg: QuickClickConfig,
    input: &dyn InputDriver,
    timer: &dyn InterruptibleTimer,
    stop_flag: &AtomicBool,
    action_count: &AtomicU64,
    monitor: Arc<MonitorTracker>,
) -> Result<(), String> {
    let observer_monitor = Arc::clone(&monitor);
    let observer: Arc<dyn Fn(Vec<String>) + Send + Sync> = Arc::new(move |inputs: Vec<String>| {
        observer_monitor.set_pressed(inputs);
    });
    let mut guard = PressedGuard::with_observer(input, observer);
    let mut humanizer = Humanizer::new();
    let started = Instant::now();
    let timing = cfg.timing;
    let base_interval = timing.interval_ms.max(MIN_INTERVAL_MS);
    let action_desc = describe_trigger_action(&cfg.action);

    match cfg.action {
        TriggerAction::MouseClick {
            button,
            click_type: ClickType::Hold,
            position,
        } => {
            let pos = match position {
                ClickPosition::FollowCursor => None,
                ClickPosition::Fixed { x, y, jitter_px } => {
                    let target = humanizer.jitter_point(x, y, jitter_px);
                    if let Some((cx, cy)) = guard.cursor_pos() {
                        let dist = (((target.0 - cx) as f64).powi(2)
                            + ((target.1 - cy) as f64).powi(2))
                        .sqrt();
                        if dist > 25.0 {
                            if !move_mouse_smooth(
                                &guard,
                                timer,
                                &mut humanizer,
                                target,
                                MouseMoveProfile::Natural,
                                1.0,
                                stop_flag,
                            )? {
                                guard.release_all();
                                return Ok(());
                            }
                            None
                        } else {
                            Some(target)
                        }
                    } else {
                        Some(target)
                    }
                }
            };
            monitor.set_timeline(
                None,
                format!("持续按住: {action_desc}"),
                "停止后自动释放按键".to_string(),
            );
            guard.mouse_down(button, pos)?;
            action_count.store(1, Ordering::Relaxed);
            monitor.push_log(MonitorLogLevel::Action, format!("开始持续按住: {action_desc}"));
            while !stop_flag.load(Ordering::SeqCst) {
                if duration_reached(started, cfg.stop_condition) {
                    break;
                }
                if !timer.wait_ms(20, stop_flag) {
                    break;
                }
            }
            guard.release_all();
            Ok(())
        }
        TriggerAction::KeyPress {
            modifiers,
            key,
            press_mode: KeyPressMode::Hold,
        } => {
            monitor.set_timeline(
                None,
                format!("持续按住: {action_desc}"),
                "停止后自动释放组合键".to_string(),
            );
            for m in &modifiers {
                guard.key_down(*m)?;
                let stagger = humanizer.modifier_stagger_ms();
                if !timer.wait_ms(stagger, stop_flag) {
                    guard.release_all();
                    return Ok(());
                }
            }
            guard.key_down(key)?;
            action_count.store(1, Ordering::Relaxed);
            monitor.push_log(MonitorLogLevel::Action, format!("开始持续按住: {action_desc}"));
            while !stop_flag.load(Ordering::SeqCst) {
                if duration_reached(started, cfg.stop_condition) {
                    break;
                }
                if !timer.wait_ms(20, stop_flag) {
                    break;
                }
            }
            guard.release_all();
            Ok(())
        }
        TriggerAction::MouseClick {
            button,
            click_type,
            position,
        } => {
            let mut count: u64 = 0;
            while !stop_flag.load(Ordering::SeqCst) {
                if duration_reached(started, cfg.stop_condition) {
                    break;
                }
                if let StopCondition::Count { max_count } = cfg.stop_condition {
                    if count >= max_count {
                        break;
                    }
                }

                let is_last = matches!(
                    cfg.stop_condition,
                    StopCondition::Count { max_count } if count + 1 >= max_count
                );
                let next_label = if is_last {
                    "达到次数上限后停止".to_string()
                } else {
                    action_desc.clone()
                };
                monitor.advance_action(None, action_desc.clone(), next_label.clone(), None);

                let clicks = if click_type == ClickType::Double { 2 } else { 1 };
                let mut last_hold = timing.hold_duration_ms;
                for idx in 0..clicks {
                    let pos = match position {
                        ClickPosition::FollowCursor => None,
                        ClickPosition::Fixed { x, y, jitter_px } => {
                            let target = humanizer.jitter_point(x, y, jitter_px);
                            if let Some((cx, cy)) = guard.cursor_pos() {
                                let dist = (((target.0 - cx) as f64).powi(2)
                                    + ((target.1 - cy) as f64).powi(2))
                                .sqrt();
                                if dist > 25.0 {
                                    if !move_mouse_smooth(
                                        &guard,
                                        timer,
                                        &mut humanizer,
                                        target,
                                        MouseMoveProfile::Natural,
                                        1.0,
                                        stop_flag,
                                    )? {
                                        return Ok(());
                                    }
                                    None
                                } else {
                                    Some(target)
                                }
                            } else {
                                Some(target)
                            }
                        }
                    };
                    guard.mouse_down(button, pos)?;
                    let hold = humanizer.jitter_u64(
                        timing.hold_duration_ms,
                        timing.hold_jitter_ms,
                        5,
                    );
                    last_hold = hold;
                    let completed = timer.wait_ms(hold, stop_flag);
                    let _ = guard.mouse_up(button, None);
                    if !completed {
                        return Ok(());
                    }
                    if idx + 1 < clicks {
                        let gap = humanizer.jitter_u64(timing.double_click_gap_ms, 15, 15);
                        if !timer.wait_ms(gap, stop_flag) {
                            return Ok(());
                        }
                    }
                }

                count += 1;
                action_count.store(count, Ordering::Relaxed);

                if is_last {
                    monitor.record_timing(None, Some(last_hold));
                    monitor.advance_action(
                        Some(format!("{action_desc} ({last_hold}ms)")),
                        "已完成".to_string(),
                        "即将停止".to_string(),
                        None,
                    );
                    monitor.push_log(
                        MonitorLogLevel::Action,
                        format!("#{count} {action_desc} · 按压 {last_hold}ms"),
                    );
                    break;
                }
                let wait = humanizer.jitter_u64(base_interval, timing.jitter_ms, MIN_INTERVAL_MS);
                monitor.record_timing(Some(wait), Some(last_hold));
                monitor.advance_action(
                    Some(format!("{action_desc} ({last_hold}ms)")),
                    format!("等待 {wait} ms"),
                    next_label,
                    None,
                );
                monitor.push_log(
                    MonitorLogLevel::Action,
                    format!("#{count} {action_desc} · 按压 {last_hold}ms · 间隔 {wait}ms"),
                );
                if !timer.wait_ms(wait, stop_flag) {
                    break;
                }
            }
            Ok(())
        }
        TriggerAction::KeyPress {
            modifiers,
            key,
            press_mode: KeyPressMode::Tap,
        } => {
            let mut count: u64 = 0;
            while !stop_flag.load(Ordering::SeqCst) {
                if duration_reached(started, cfg.stop_condition) {
                    break;
                }
                if let StopCondition::Count { max_count } = cfg.stop_condition {
                    if count >= max_count {
                        break;
                    }
                }

                let is_last = matches!(
                    cfg.stop_condition,
                    StopCondition::Count { max_count } if count + 1 >= max_count
                );
                let next_label = if is_last {
                    "达到次数上限后停止".to_string()
                } else {
                    action_desc.clone()
                };
                monitor.advance_action(None, action_desc.clone(), next_label.clone(), None);

                for m in &modifiers {
                    guard.key_down(*m)?;
                    let stagger = humanizer.modifier_stagger_ms();
                    if !timer.wait_ms(stagger, stop_flag) {
                        return Ok(());
                    }
                }

                guard.key_down(key)?;
                let hold = humanizer.jitter_u64(
                    timing.hold_duration_ms,
                    timing.hold_jitter_ms,
                    8,
                );
                let completed = timer.wait_ms(hold, stop_flag);
                let _ = guard.key_up(key);
                if !completed {
                    return Ok(());
                }

                for m in modifiers.iter().rev() {
                    let stagger = humanizer.modifier_stagger_ms();
                    if !timer.wait_ms(stagger, stop_flag) {
                        return Ok(());
                    }
                    let _ = guard.key_up(*m);
                }

                count += 1;
                action_count.store(count, Ordering::Relaxed);

                if is_last {
                    monitor.record_timing(None, Some(hold));
                    monitor.advance_action(
                        Some(format!("{action_desc} ({hold}ms)")),
                        "已完成".to_string(),
                        "即将停止".to_string(),
                        None,
                    );
                    monitor.push_log(
                        MonitorLogLevel::Action,
                        format!("#{count} {action_desc} · 按压 {hold}ms"),
                    );
                    break;
                }
                let wait = humanizer.jitter_u64(base_interval, timing.jitter_ms, MIN_INTERVAL_MS);
                monitor.record_timing(Some(wait), Some(hold));
                monitor.advance_action(
                    Some(format!("{action_desc} ({hold}ms)")),
                    format!("等待 {wait} ms"),
                    next_label,
                    None,
                );
                monitor.push_log(
                    MonitorLogLevel::Action,
                    format!("#{count} {action_desc} · 按压 {hold}ms · 间隔 {wait}ms"),
                );
                if !timer.wait_ms(wait, stop_flag) {
                    break;
                }
            }
            Ok(())
        }
    }
}

fn calc_playback_delay(
    raw_ms: u64,
    speed: f64,
    playback: &PlaybackOptions,
    humanizer: &mut Humanizer,
    min_ms: u64,
) -> u64 {
    let scaled = ((raw_ms as f64) / speed).round() as u64;
    if playback.humanize {
        humanizer.jitter_percent(scaled, playback.delay_jitter_percent, min_ms)
    } else {
        scaled.max(min_ms)
    }
}

fn format_zone_label(rx: u32, ry: u32) -> String {
    if rx == 0 && ry == 0 {
        "精准".to_string()
    } else if rx == ry {
        format!("±{rx}px")
    } else {
        format!("±{rx}×±{ry}px")
    }
}

fn push_point_overlay(
    overlay: &dyn VisualOverlayBackend,
    enabled: bool,
    zone_cx: i32,
    zone_cy: i32,
    rx: u32,
    ry: u32,
    tx: i32,
    ty: i32,
    label: &str,
) {
    if !enabled {
        return;
    }
    overlay.set_markers(
        vec![
            OverlayMarker::ClickZone {
                cx: zone_cx,
                cy: zone_cy,
                rx,
                ry,
                label: if label.is_empty() {
                    format_zone_label(rx, ry)
                } else {
                    format!("{label} {}", format_zone_label(rx, ry))
                },
            },
            OverlayMarker::ClickPoint {
                x: tx,
                y: ty,
                label: format!("({tx}, {ty})"),
            },
        ],
        0,
    );
}

fn resolve_optional_pos(
    x: Option<i32>,
    y: Option<i32>,
    step_jitter: Option<ClickJitterConfig>,
    playback: &PlaybackOptions,
    humanizer: &mut Humanizer,
    overlay: &dyn VisualOverlayBackend,
    label: &str,
) -> Option<(i32, i32)> {
    match (x, y) {
        (Some(px), Some(py)) => {
            let zone = compute_point_click_zone(px, py, step_jitter, playback);
            let (tx, ty) = humanizer.sample_in_zone(zone);
            push_point_overlay(
                overlay,
                playback.show_visual_overlay,
                zone.cx,
                zone.cy,
                zone.rx.round() as u32,
                zone.ry.round() as u32,
                tx,
                ty,
                label,
            );
            Some((tx, ty))
        }
        _ => None,
    }
}

const MAX_BRANCH_DEPTH: usize = 8;

#[derive(Debug, Clone, PartialEq, Eq)]
enum StepFlowSignal {
    Continue,
    RestartLoop,
    StopMacro,
    JumpToLabel(String),
}

#[derive(Debug, Clone, Copy)]
struct MatchLocation {
    center_x: i32,
    center_y: i32,
    rect: Option<ScreenRect>,
}

#[derive(Default)]
struct PlaybackRuntimeCtx {
    last_text_match: Option<MatchLocation>,
    last_image_match: Option<MatchLocation>,
    jump_counts: HashMap<String, u32>,
}

fn move_mouse_smooth(
    guard: &PressedGuard,
    timer: &dyn InterruptibleTimer,
    humanizer: &mut Humanizer,
    target: (i32, i32),
    profile: MouseMoveProfile,
    speed: f64,
    stop_flag: &AtomicBool,
) -> Result<bool, String> {
    if profile == MouseMoveProfile::Off {
        guard.mouse_move(target.0, target.1)?;
        return Ok(true);
    }
    let Some(from) = guard.cursor_pos() else {
        guard.mouse_move(target.0, target.1)?;
        return Ok(true);
    };
    let path = humanizer.generate_mouse_path(from, target, profile, speed);
    for s in path {
        if stop_flag.load(Ordering::SeqCst) {
            return Ok(false);
        }
        guard.mouse_move(s.x, s.y)?;
        if s.delay_ms > 0 && !timer.wait_ms(s.delay_ms, stop_flag) {
            return Ok(false);
        }
    }
    Ok(true)
}

fn flow_to_signal(flow: BranchFlowAction) -> StepFlowSignal {
    match flow {
        BranchFlowAction::Continue => StepFlowSignal::Continue,
        BranchFlowAction::RestartLoop => StepFlowSignal::RestartLoop,
        BranchFlowAction::StopMacro => StepFlowSignal::StopMacro,
    }
}

#[allow(clippy::too_many_arguments)]
fn prepare_mouse_pos(
    guard: &PressedGuard,
    timer: &dyn InterruptibleTimer,
    humanizer: &mut Humanizer,
    x: Option<i32>,
    y: Option<i32>,
    step_jitter: Option<ClickJitterConfig>,
    playback: &PlaybackOptions,
    speed: f64,
    stop_flag: &AtomicBool,
    overlay: &dyn VisualOverlayBackend,
    label: &str,
) -> Result<(bool, Option<(i32, i32)>), String> {
    let Some(target) = resolve_optional_pos(x, y, step_jitter, playback, humanizer, overlay, label)
    else {
        return Ok((true, None));
    };
    if playback.mouse_move_profile != MouseMoveProfile::Off && guard.cursor_pos().is_some() {
        let completed = move_mouse_smooth(
            guard,
            timer,
            humanizer,
            target,
            playback.mouse_move_profile,
            speed,
            stop_flag,
        )?;
        Ok((completed, None))
    } else {
        Ok((true, Some(target)))
    }
}

#[allow(clippy::too_many_arguments)]
fn click_match_location(
    loc: MatchLocation,
    search_roi: Option<ScreenRect>,
    step_jitter: Option<ClickJitterConfig>,
    button: MouseButton,
    double_click: bool,
    press_ms: u64,
    gap_ms: u64,
    offset_x: i32,
    offset_y: i32,
    guard: &mut PressedGuard,
    timer: &dyn InterruptibleTimer,
    humanizer: &mut Humanizer,
    overlay: &dyn VisualOverlayBackend,
    playback: &PlaybackOptions,
    speed: f64,
    stop_flag: &AtomicBool,
    monitor: &Arc<MonitorTracker>,
    log_prefix: &str,
    marker_label: &str,
) -> Result<bool, String> {
    let zone = compute_vision_click_zone(
        loc.center_x,
        loc.center_y,
        loc.rect,
        offset_x,
        offset_y,
        step_jitter,
        playback,
    );
    let (tx, ty) = humanizer.sample_in_zone(zone);
    let rx_u = zone.rx.round() as u32;
    let ry_u = zone.ry.round() as u32;
    let zone_str = format_zone_label(rx_u, ry_u);
    let rect_str = match loc.rect {
        Some(r) => format!(" [{},{} {}×{}]", r.x, r.y, r.width, r.height),
        None => String::new(),
    };
    monitor.push_log(
        MonitorLogLevel::Action,
        format!("{log_prefix}{rect_str} · 抖动 {zone_str} → 点击 ({tx}, {ty})"),
    );

    if playback.show_visual_overlay {
        let mut markers = Vec::with_capacity(4);
        if let Some(roi) = search_roi {
            markers.push(OverlayMarker::SearchRoi {
                rect: roi,
                label: "ROI".to_string(),
            });
        }
        if let Some(rect) = loc.rect {
            markers.push(OverlayMarker::MatchBox {
                rect,
                label: marker_label.to_string(),
            });
        }
        markers.push(OverlayMarker::ClickZone {
            cx: zone.cx,
            cy: zone.cy,
            rx: rx_u,
            ry: ry_u,
            label: zone_str,
        });
        markers.push(OverlayMarker::ClickPoint {
            x: tx,
            y: ty,
            label: format!("({tx}, {ty})"),
        });
        overlay.set_markers(markers, 0);
    }

    let clicks = if double_click { 2 } else { 1 };
    let mut last_hold = press_ms;
    for click_idx in 0..clicks {
        let pos = if click_idx == 0 {
            if playback.mouse_move_profile != MouseMoveProfile::Off && guard.cursor_pos().is_some()
            {
                let moved = move_mouse_smooth(
                    guard,
                    timer,
                    humanizer,
                    (tx, ty),
                    playback.mouse_move_profile,
                    speed,
                    stop_flag,
                )?;
                if !moved {
                    return Ok(false);
                }
                None
            } else {
                Some((tx, ty))
            }
        } else {
            None
        };
        guard.mouse_down(button, pos)?;
        let hold = calc_playback_delay(press_ms, speed, playback, humanizer, 5);
        last_hold = hold;
        let completed = timer.wait_ms(hold, stop_flag);
        let _ = guard.mouse_up(button, None);
        if !completed {
            return Ok(false);
        }
        if click_idx + 1 < clicks {
            let gap = calc_playback_delay(gap_ms, speed, playback, humanizer, 10);
            if !timer.wait_ms(gap, stop_flag) {
                return Ok(false);
            }
        }
    }
    monitor.record_timing(None, Some(last_hold));
    Ok(true)
}

#[allow(clippy::too_many_arguments)]
fn execute_single_step(
    step: &MacroStep,
    idx: usize,
    total_steps: usize,
    depth: usize,
    site_path: &str,
    next_desc: &str,
    guard: &mut PressedGuard,
    timer: &dyn InterruptibleTimer,
    vision: &dyn VisionBackend,
    overlay: &dyn VisualOverlayBackend,
    power: &dyn SystemPowerBackend,
    humanizer: &mut Humanizer,
    ctx: &mut PlaybackRuntimeCtx,
    playback: &PlaybackOptions,
    speed: f64,
    started: Instant,
    stop_flag: &AtomicBool,
    action_count: &AtomicU64,
    actions_done: &mut u64,
    monitor: &Arc<MonitorTracker>,
) -> Result<StepFlowSignal, String> {
    if stop_flag.load(Ordering::SeqCst) || duration_reached(started, playback.loop_mode) {
        guard.release_all();
        return Ok(StepFlowSignal::StopMacro);
    }

    let cur_desc = describe_macro_step(step);
    let step_idx_opt = if depth == 0 { Some(idx) } else { None };
    let prefix = if depth == 0 {
        format!("步骤 {}/{total_steps}", idx + 1)
    } else {
        format!("分支步骤 {}/{total_steps}", idx + 1)
    };
    monitor.advance_action(None, cur_desc.clone(), next_desc.to_string(), step_idx_opt);

    let signal = match step {
        MacroStep::Delay { ms } => {
            let scaled = ((*ms as f64) / speed).round() as u64;
            let final_ms = if playback.humanize {
                humanizer.jitter_percent(scaled, playback.delay_jitter_percent, 1)
            } else {
                scaled
            };
            monitor.record_timing(Some(final_ms), None);
            monitor.push_log(
                MonitorLogLevel::Action,
                format!("{prefix}: 等待 {final_ms}ms"),
            );
            if final_ms > 0 && !timer.wait_ms(final_ms, stop_flag) {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            StepFlowSignal::Continue
        }
        MacroStep::MouseMove { x, y, jitter } => {
            let zone = compute_point_click_zone(*x, *y, *jitter, playback);
            let target = humanizer.sample_in_zone(zone);
            push_point_overlay(
                overlay,
                playback.show_visual_overlay,
                zone.cx,
                zone.cy,
                zone.rx.round() as u32,
                zone.ry.round() as u32,
                target.0,
                target.1,
                &prefix,
            );
            if !move_mouse_smooth(
                guard,
                timer,
                humanizer,
                target,
                playback.mouse_move_profile,
                speed,
                stop_flag,
            )? {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(
                MonitorLogLevel::Action,
                format!("{prefix}: 移动鼠标 ({}, {})", target.0, target.1),
            );
            StepFlowSignal::Continue
        }
        MacroStep::MouseClick {
            button,
            x,
            y,
            press_ms,
            jitter,
        } => {
            let (moved, pos) = prepare_mouse_pos(
                guard, timer, humanizer, *x, *y, *jitter, playback, speed, stop_flag, overlay,
                &prefix,
            )?;
            if !moved {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            guard.mouse_down(*button, pos)?;
            let hold = calc_playback_delay(*press_ms, speed, playback, humanizer, 5);
            let completed = timer.wait_ms(hold, stop_flag);
            let _ = guard.mouse_up(*button, None);
            if !completed {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, Some(hold));
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::MouseDoubleClick {
            button,
            x,
            y,
            press_ms,
            gap_ms,
            jitter,
        } => {
            let mut last_hold = *press_ms;
            for click_idx in 0..2 {
                let pos = if click_idx == 0 {
                    let (moved, p) = prepare_mouse_pos(
                        guard, timer, humanizer, *x, *y, *jitter, playback, speed, stop_flag,
                        overlay, &prefix,
                    )?;
                    if !moved {
                        guard.release_all();
                        return Ok(StepFlowSignal::StopMacro);
                    }
                    p
                } else {
                    resolve_optional_pos(*x, *y, *jitter, playback, humanizer, overlay, &prefix)
                };
                guard.mouse_down(*button, pos)?;
                let hold = calc_playback_delay(*press_ms, speed, playback, humanizer, 5);
                last_hold = hold;
                let completed = timer.wait_ms(hold, stop_flag);
                let _ = guard.mouse_up(*button, None);
                if !completed {
                    guard.release_all();
                    return Ok(StepFlowSignal::StopMacro);
                }
                if click_idx == 0 {
                    let gap = calc_playback_delay(*gap_ms, speed, playback, humanizer, 10);
                    if !timer.wait_ms(gap, stop_flag) {
                        guard.release_all();
                        return Ok(StepFlowSignal::StopMacro);
                    }
                }
            }
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, Some(last_hold));
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::MouseDown {
            button,
            x,
            y,
            jitter,
        } => {
            let (moved, pos) = prepare_mouse_pos(
                guard, timer, humanizer, *x, *y, *jitter, playback, speed, stop_flag, overlay,
                &prefix,
            )?;
            if !moved {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            guard.mouse_down(*button, pos)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::MouseUp {
            button,
            x,
            y,
            jitter,
        } => {
            let (moved, pos) = prepare_mouse_pos(
                guard, timer, humanizer, *x, *y, *jitter, playback, speed, stop_flag, overlay,
                &prefix,
            )?;
            if !moved {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            guard.mouse_up(*button, pos)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::MouseWheel { delta } => {
            guard.mouse_wheel(*delta)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::KeyTap { key, press_ms } => {
            guard.key_down(*key)?;
            let hold = calc_playback_delay(*press_ms, speed, playback, humanizer, 5);
            let completed = timer.wait_ms(hold, stop_flag);
            let _ = guard.key_up(*key);
            if !completed {
                guard.release_all();
                return Ok(StepFlowSignal::StopMacro);
            }
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, Some(hold));
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::KeyDoubleTap {
            key,
            press_ms,
            gap_ms,
        } => {
            let mut last_hold = *press_ms;
            for tap_idx in 0..2 {
                guard.key_down(*key)?;
                let hold = calc_playback_delay(*press_ms, speed, playback, humanizer, 5);
                last_hold = hold;
                let completed = timer.wait_ms(hold, stop_flag);
                let _ = guard.key_up(*key);
                if !completed {
                    guard.release_all();
                    return Ok(StepFlowSignal::StopMacro);
                }
                if tap_idx == 0 {
                    let gap = calc_playback_delay(*gap_ms, speed, playback, humanizer, 10);
                    if !timer.wait_ms(gap, stop_flag) {
                        guard.release_all();
                        return Ok(StepFlowSignal::StopMacro);
                    }
                }
            }
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, Some(last_hold));
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::KeyDown { key } => {
            guard.key_down(*key)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::KeyUp { key } => {
            guard.key_up(*key)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, None);
            monitor.push_log(MonitorLogLevel::Action, format!("{prefix}: {cur_desc}"));
            StepFlowSignal::Continue
        }
        MacroStep::ClickText {
            text,
            region,
            button,
            double_click,
            press_ms,
            gap_ms,
            offset_x,
            offset_y,
            jitter,
        } => {
            let (loc_opt, log_label, marker_label) = if text.trim().is_empty() {
                (
                    ctx.last_text_match,
                    format!("{prefix}: 点击文字(旧版复用上次)"),
                    format!("{prefix} 文字"),
                )
            } else {
                let res = vision.find_text(text, *region)?;
                if res.matched {
                    if let (Some(cx), Some(cy)) = (res.center_x, res.center_y) {
                        let loc = MatchLocation {
                            center_x: cx,
                            center_y: cy,
                            rect: res.match_rect,
                        };
                        ctx.last_text_match = Some(loc);
                        monitor.record_timing(Some(res.elapsed_ms), None);
                        (
                            Some(loc),
                            format!("{prefix}: 识别文字「{text}」({}ms)", res.elapsed_ms),
                            format!("{prefix} 文字「{text}」"),
                        )
                    } else {
                        (
                            None,
                            format!("{prefix}: 文字「{text}」无有效坐标"),
                            String::new(),
                        )
                    }
                } else {
                    (
                        None,
                        format!("{prefix}: 未识别到文字「{text}」"),
                        String::new(),
                    )
                }
            };

            if let Some(loc) = loc_opt {
                if !click_match_location(
                    loc,
                    *region,
                    *jitter,
                    *button,
                    *double_click,
                    *press_ms,
                    *gap_ms,
                    *offset_x,
                    *offset_y,
                    guard,
                    timer,
                    humanizer,
                    overlay,
                    playback,
                    speed,
                    stop_flag,
                    monitor,
                    &log_label,
                    &marker_label,
                )? {
                    guard.release_all();
                    return Ok(StepFlowSignal::StopMacro);
                }
                *actions_done += 1;
                action_count.store(*actions_done, Ordering::Relaxed);
            } else {
                let warn = if text.trim().is_empty() {
                    format!("{prefix}: 未有上次文字识别记录，跳过点击文字")
                } else {
                    format!("{log_label}，跳过点击")
                };
                monitor.push_log(MonitorLogLevel::Warning, warn);
            }
            StepFlowSignal::Continue
        }
        MacroStep::ClickImage {
            template_path,
            region,
            threshold,
            button,
            double_click,
            press_ms,
            gap_ms,
            offset_x,
            offset_y,
            jitter,
        } => {
            let (loc_opt, log_label, marker_label) = if template_path.trim().is_empty() {
                (
                    ctx.last_image_match,
                    format!("{prefix}: 点击图片(旧版复用上次)"),
                    format!("{prefix} 图片"),
                )
            } else {
                let res = vision.find_image(template_path, *region, *threshold)?;
                if res.matched {
                    if let (Some(cx), Some(cy)) = (res.center_x, res.center_y) {
                        let loc = MatchLocation {
                            center_x: cx,
                            center_y: cy,
                            rect: res.match_rect,
                        };
                        ctx.last_image_match = Some(loc);
                        let pct = (res.confidence * 100.0).round() as i32;
                        monitor.record_timing(Some(res.elapsed_ms), None);
                        let name = std::path::Path::new(template_path)
                            .file_name()
                            .and_then(|s| s.to_str())
                            .unwrap_or(template_path);
                        (
                            Some(loc),
                            format!("{prefix}: 匹配图片 ({pct}% · {}ms)", res.elapsed_ms),
                            format!("{prefix} 图片「{name}」"),
                        )
                    } else {
                        (None, format!("{prefix}: 图片匹配无有效坐标"), String::new())
                    }
                } else {
                    let pct = (res.confidence * 100.0).round() as i32;
                    (
                        None,
                        format!("{prefix}: 未匹配到图片 (最高 {pct}%)"),
                        String::new(),
                    )
                }
            };

            if let Some(loc) = loc_opt {
                if !click_match_location(
                    loc,
                    *region,
                    *jitter,
                    *button,
                    *double_click,
                    *press_ms,
                    *gap_ms,
                    *offset_x,
                    *offset_y,
                    guard,
                    timer,
                    humanizer,
                    overlay,
                    playback,
                    speed,
                    stop_flag,
                    monitor,
                    &log_label,
                    &marker_label,
                )? {
                    guard.release_all();
                    return Ok(StepFlowSignal::StopMacro);
                }
                *actions_done += 1;
                action_count.store(*actions_done, Ordering::Relaxed);
            } else {
                let warn = if template_path.trim().is_empty() {
                    format!("{prefix}: 未有上次图片匹配记录，跳过点击图片")
                } else {
                    format!("{log_label}，跳过点击")
                };
                monitor.push_log(MonitorLogLevel::Warning, warn);
            }
            StepFlowSignal::Continue
        }
        MacroStep::Conditional {
            branches,
            timeout_ms,
            poll_interval_ms,
            else_steps,
            else_flow,
        } => {
            let poll_ms = (*poll_interval_ms).max(50);
            let timeout_s = (*timeout_ms as f64) / 1000.0;
            let mut matched_branch: Option<usize> = None;

            if !branches.is_empty() {
                if playback.show_visual_overlay {
                    let mut seen_rois: Vec<ScreenRect> = Vec::new();
                    let mut roi_markers: Vec<OverlayMarker> = Vec::new();
                    for b in branches {
                        for c in &b.conditions {
                            let roi = match c {
                                BranchCondition::Text { region, .. } => *region,
                                BranchCondition::Image { region, .. } => *region,
                            };
                            if let Some(r) = roi {
                                if !seen_rois.contains(&r) {
                                    seen_rois.push(r);
                                    roi_markers.push(OverlayMarker::SearchRoi {
                                        rect: r,
                                        label: "ROI".to_string(),
                                    });
                                }
                            }
                        }
                    }
                    if !roi_markers.is_empty() {
                        overlay.set_markers(roi_markers, 0);
                    }
                }
                let step_start = Instant::now();
                'poll: loop {
                    if stop_flag.load(Ordering::SeqCst)
                        || duration_reached(started, playback.loop_mode)
                    {
                        guard.release_all();
                        return Ok(StepFlowSignal::StopMacro);
                    }
                    let elapsed_s = step_start.elapsed().as_secs_f64();
                    monitor.advance_action(
                        None,
                        format!(
                            "轮询 {} 个分支 ({elapsed_s:.1}s/{timeout_s:.1}s)",
                            branches.len()
                        ),
                        next_desc.to_string(),
                        step_idx_opt,
                    );

                    for (b_idx, branch) in branches.iter().enumerate() {
                        if branch.conditions.is_empty() {
                            continue;
                        }
                        if stop_flag.load(Ordering::SeqCst)
                            || duration_reached(started, playback.loop_mode)
                        {
                            guard.release_all();
                            return Ok(StepFlowSignal::StopMacro);
                        }
                        match branch.match_mode {
                            BranchMatchMode::Any => {
                                let multi = branch.conditions.len() > 1;
                                for (c_idx, cond) in branch.conditions.iter().enumerate() {
                                    if stop_flag.load(Ordering::SeqCst)
                                        || duration_reached(started, playback.loop_mode)
                                    {
                                        guard.release_all();
                                        return Ok(StepFlowSignal::StopMacro);
                                    }
                                    match cond {
                                        BranchCondition::Text { text, region } => {
                                            let res = vision.find_text(text, *region)?;
                                            if res.matched {
                                                if let (Some(cx), Some(cy)) =
                                                    (res.center_x, res.center_y)
                                                {
                                                    ctx.last_text_match = Some(MatchLocation {
                                                        center_x: cx,
                                                        center_y: cy,
                                                        rect: res.match_rect,
                                                    });
                                                }
                                                monitor.record_timing(Some(res.elapsed_ms), None);
                                                let cond_tag = if multi {
                                                    format!(" 条件 {}", c_idx + 1)
                                                } else {
                                                    String::new()
                                                };
                                                monitor.push_log(
                                                    MonitorLogLevel::Action,
                                                    format!(
                                                        "{prefix}: 分支 {}{cond_tag} 命中文字「{text}」({}ms)",
                                                        b_idx + 1,
                                                        res.elapsed_ms
                                                    ),
                                                );
                                                if playback.show_visual_overlay {
                                                    let mut markers = Vec::new();
                                                    if let Some(roi) = *region {
                                                        markers.push(OverlayMarker::SearchRoi {
                                                            rect: roi,
                                                            label: "ROI".to_string(),
                                                        });
                                                    }
                                                    if let Some(rect) = res.match_rect {
                                                        markers.push(OverlayMarker::MatchBox {
                                                            rect,
                                                            label: format!(
                                                                "{prefix} 分支{} 文字「{text}」",
                                                                b_idx + 1
                                                            ),
                                                        });
                                                    }
                                                    if !markers.is_empty() {
                                                        overlay.set_markers(markers, 0);
                                                    }
                                                }
                                                matched_branch = Some(b_idx);
                                                break 'poll;
                                            }
                                        }
                                        BranchCondition::Image {
                                            template_path,
                                            region,
                                            threshold,
                                        } => {
                                            let res = vision.find_image(
                                                template_path,
                                                *region,
                                                *threshold,
                                            )?;
                                            if res.matched {
                                                if let (Some(cx), Some(cy)) =
                                                    (res.center_x, res.center_y)
                                                {
                                                    ctx.last_image_match = Some(MatchLocation {
                                                        center_x: cx,
                                                        center_y: cy,
                                                        rect: res.match_rect,
                                                    });
                                                }
                                                let pct = (res.confidence * 100.0).round() as i32;
                                                monitor.record_timing(Some(res.elapsed_ms), None);
                                                let cond_tag = if multi {
                                                    format!(" 条件 {}", c_idx + 1)
                                                } else {
                                                    String::new()
                                                };
                                                monitor.push_log(
                                                    MonitorLogLevel::Action,
                                                    format!(
                                                        "{prefix}: 分支 {}{cond_tag} 命中图片 ({pct}% · {}ms)",
                                                        b_idx + 1,
                                                        res.elapsed_ms
                                                    ),
                                                );
                                                if playback.show_visual_overlay {
                                                    let mut markers = Vec::new();
                                                    if let Some(roi) = *region {
                                                        markers.push(OverlayMarker::SearchRoi {
                                                            rect: roi,
                                                            label: "ROI".to_string(),
                                                        });
                                                    }
                                                    if let Some(rect) = res.match_rect {
                                                        let name = std::path::Path::new(template_path)
                                                            .file_name()
                                                            .and_then(|s| s.to_str())
                                                            .unwrap_or(template_path);
                                                        markers.push(OverlayMarker::MatchBox {
                                                            rect,
                                                            label: format!(
                                                                "{prefix} 分支{} 图片「{name}」",
                                                                b_idx + 1
                                                            ),
                                                        });
                                                    }
                                                    if !markers.is_empty() {
                                                        overlay.set_markers(markers, 0);
                                                    }
                                                }
                                                matched_branch = Some(b_idx);
                                                break 'poll;
                                            }
                                        }
                                    }
                                }
                            }
                            BranchMatchMode::All => {
                                let mut pending_text: Option<MatchLocation> = None;
                                let mut pending_image: Option<MatchLocation> = None;
                                let mut pending_markers: Vec<OverlayMarker> = Vec::new();
                                let mut total_elapsed_ms: u64 = 0;
                                let mut all_matched = true;

                                for cond in &branch.conditions {
                                    if stop_flag.load(Ordering::SeqCst)
                                        || duration_reached(started, playback.loop_mode)
                                    {
                                        guard.release_all();
                                        return Ok(StepFlowSignal::StopMacro);
                                    }
                                    match cond {
                                        BranchCondition::Text { text, region } => {
                                            let res = vision.find_text(text, *region)?;
                                            total_elapsed_ms += res.elapsed_ms;
                                            if res.matched {
                                                if let (Some(cx), Some(cy)) =
                                                    (res.center_x, res.center_y)
                                                {
                                                    pending_text = Some(MatchLocation {
                                                        center_x: cx,
                                                        center_y: cy,
                                                        rect: res.match_rect,
                                                    });
                                                }
                                                if playback.show_visual_overlay {
                                                    if let Some(roi) = *region {
                                                        pending_markers.push(
                                                            OverlayMarker::SearchRoi {
                                                                rect: roi,
                                                                label: "ROI".to_string(),
                                                            },
                                                        );
                                                    }
                                                    if let Some(rect) = res.match_rect {
                                                        pending_markers.push(
                                                            OverlayMarker::MatchBox {
                                                                rect,
                                                                label: format!(
                                                                    "{prefix} 分支{} 文字「{text}」",
                                                                    b_idx + 1
                                                                ),
                                                            },
                                                        );
                                                    }
                                                }
                                            } else {
                                                all_matched = false;
                                                break;
                                            }
                                        }
                                        BranchCondition::Image {
                                            template_path,
                                            region,
                                            threshold,
                                        } => {
                                            let res = vision.find_image(
                                                template_path,
                                                *region,
                                                *threshold,
                                            )?;
                                            total_elapsed_ms += res.elapsed_ms;
                                            if res.matched {
                                                if let (Some(cx), Some(cy)) =
                                                    (res.center_x, res.center_y)
                                                {
                                                    pending_image = Some(MatchLocation {
                                                        center_x: cx,
                                                        center_y: cy,
                                                        rect: res.match_rect,
                                                    });
                                                }
                                                if playback.show_visual_overlay {
                                                    if let Some(roi) = *region {
                                                        pending_markers.push(
                                                            OverlayMarker::SearchRoi {
                                                                rect: roi,
                                                                label: "ROI".to_string(),
                                                            },
                                                        );
                                                    }
                                                    if let Some(rect) = res.match_rect {
                                                        let name = std::path::Path::new(template_path)
                                                            .file_name()
                                                            .and_then(|s| s.to_str())
                                                            .unwrap_or(template_path);
                                                        pending_markers.push(
                                                            OverlayMarker::MatchBox {
                                                                rect,
                                                                label: format!(
                                                                    "{prefix} 分支{} 图片「{name}」",
                                                                    b_idx + 1
                                                                ),
                                                            },
                                                        );
                                                    }
                                                }
                                            } else {
                                                all_matched = false;
                                                break;
                                            }
                                        }
                                    }
                                }

                                if all_matched {
                                    if let Some(loc) = pending_text {
                                        ctx.last_text_match = Some(loc);
                                    }
                                    if let Some(loc) = pending_image {
                                        ctx.last_image_match = Some(loc);
                                    }
                                    if playback.show_visual_overlay && !pending_markers.is_empty() {
                                        overlay.set_markers(pending_markers, 0);
                                    }
                                    monitor.record_timing(Some(total_elapsed_ms), None);
                                    monitor.push_log(
                                        MonitorLogLevel::Action,
                                        format!(
                                            "{prefix}: 分支 {} 全部 {} 个条件命中 ({total_elapsed_ms}ms)",
                                            b_idx + 1,
                                            branch.conditions.len()
                                        ),
                                    );
                                    matched_branch = Some(b_idx);
                                    break 'poll;
                                }
                            }
                        }
                    }

                    if step_start.elapsed().as_millis() as u64 >= *timeout_ms {
                        monitor.push_log(
                            MonitorLogLevel::Warning,
                            format!("{prefix}: 全部 {} 个分支超时 ({timeout_ms}ms)", branches.len()),
                        );
                        break;
                    }

                    if !timer.wait_ms(poll_ms, stop_flag) {
                        guard.release_all();
                        return Ok(StepFlowSignal::StopMacro);
                    }
                }
            }

            if let Some(b_idx) = matched_branch {
                *actions_done += 1;
                action_count.store(*actions_done, Ordering::Relaxed);
                let branch = &branches[b_idx];
                if !branch.steps.is_empty() {
                    let sub_path = format!("{site_path}.b{b_idx}");
                    let sub = execute_step_list(
                        &branch.steps,
                        depth + 1,
                        &sub_path,
                        guard,
                        timer,
                        vision,
                        overlay,
                        power,
                        humanizer,
                        ctx,
                        playback,
                        speed,
                        started,
                        stop_flag,
                        action_count,
                        actions_done,
                        monitor,
                        "命中分支结束",
                    )?;
                    if sub != StepFlowSignal::Continue {
                        return Ok(sub);
                    }
                }
                flow_to_signal(branch.flow)
            } else {
                if !else_steps.is_empty() {
                    let sub_path = format!("{site_path}.else");
                    let sub = execute_step_list(
                        else_steps,
                        depth + 1,
                        &sub_path,
                        guard,
                        timer,
                        vision,
                        overlay,
                        power,
                        humanizer,
                        ctx,
                        playback,
                        speed,
                        started,
                        stop_flag,
                        action_count,
                        actions_done,
                        monitor,
                        "超时分支结束",
                    )?;
                    if sub != StepFlowSignal::Continue {
                        return Ok(sub);
                    }
                }
                flow_to_signal(*else_flow)
            }
        }
        MacroStep::Label { name } => {
            monitor.push_log(
                MonitorLogLevel::Info,
                format!("{prefix}: 经过标记点「{name}」"),
            );
            StepFlowSignal::Continue
        }
        MacroStep::Goto {
            target_label,
            max_jumps,
        } => {
            let trimmed = target_label.trim();
            if trimmed.is_empty() {
                monitor.push_log(
                    MonitorLogLevel::Warning,
                    format!("{prefix}: 跳转目标标记点为空，继续下一步"),
                );
                StepFlowSignal::Continue
            } else if *max_jumps > 0 {
                let key = format!("{site_path}:{trimmed}");
                let entry = ctx.jump_counts.entry(key).or_insert(0);
                if *entry >= *max_jumps {
                    monitor.push_log(
                        MonitorLogLevel::Info,
                        format!("{prefix}: 跳转「{trimmed}」已达上限 ({max_jumps} 次)，继续下一步"),
                    );
                    StepFlowSignal::Continue
                } else {
                    *entry += 1;
                    let used = *entry;
                    monitor.push_log(
                        MonitorLogLevel::Info,
                        format!("{prefix}: 跳转到「{trimmed}」({used}/{max_jumps})"),
                    );
                    StepFlowSignal::JumpToLabel(trimmed.to_string())
                }
            } else {
                monitor.push_log(
                    MonitorLogLevel::Info,
                    format!("{prefix}: 跳转到「{trimmed}」"),
                );
                StepFlowSignal::JumpToLabel(trimmed.to_string())
            }
        }
        MacroStep::SystemPower {
            action,
            delay_sec,
            force,
        } => {
            guard.release_all();
            let label = label_power_action(*action);
            if *delay_sec > 0 {
                monitor.push_log(
                    MonitorLogLevel::Warning,
                    format!("{prefix}: 将在 {delay_sec} 秒后执行「{label}」（按停止热键可取消）"),
                );
                for remaining in (1..=*delay_sec).rev() {
                    if stop_flag.load(Ordering::SeqCst) {
                        monitor.push_log(
                            MonitorLogLevel::Info,
                            format!("{prefix}: 已取消「{label}」（剩余 {remaining}s）"),
                        );
                        return Ok(StepFlowSignal::StopMacro);
                    }
                    monitor.advance_action(
                        None,
                        format!("倒计时 {remaining}s · 即将{label}"),
                        next_desc.to_string(),
                        step_idx_opt,
                    );
                    if !timer.wait_ms(1000, stop_flag) {
                        monitor.push_log(
                            MonitorLogLevel::Info,
                            format!("{prefix}: 已取消「{label}」（剩余 {remaining}s）"),
                        );
                        return Ok(StepFlowSignal::StopMacro);
                    }
                }
            }
            if stop_flag.load(Ordering::SeqCst) {
                monitor.push_log(
                    MonitorLogLevel::Info,
                    format!("{prefix}: 已取消「{label}」"),
                );
                return Ok(StepFlowSignal::StopMacro);
            }
            if playback.show_visual_overlay {
                overlay.clear();
            }
            monitor.push_log(
                MonitorLogLevel::System,
                format!("{prefix}: 正在执行「{label}」"),
            );
            power.execute(*action, *force)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            match action {
                SystemPowerAction::Shutdown
                | SystemPowerAction::Hibernate
                | SystemPowerAction::Sleep => StepFlowSignal::StopMacro,
                SystemPowerAction::Lock => StepFlowSignal::Continue,
            }
        }
        MacroStep::Swipe {
            x1,
            y1,
            x2,
            y2,
            duration_ms,
            jitter,
        } => {
            let start_zone = compute_point_click_zone(*x1, *y1, *jitter, playback);
            let end_zone = compute_point_click_zone(*x2, *y2, *jitter, playback);
            let (sx, sy) = humanizer.sample_in_zone(start_zone);
            let (ex, ey) = humanizer.sample_in_zone(end_zone);
            let final_dur = calc_playback_delay((*duration_ms).max(30), speed, playback, humanizer, 30);
            monitor.push_log(
                MonitorLogLevel::Action,
                format!("{prefix}: 滑动 ({sx}, {sy}) → ({ex}, {ey}) ({final_dur}ms)"),
            );
            if playback.show_visual_overlay {
                overlay.set_markers(
                    vec![
                        OverlayMarker::ClickPoint {
                            x: sx,
                            y: sy,
                            label: "起点".to_string(),
                        },
                        OverlayMarker::ClickPoint {
                            x: ex,
                            y: ey,
                            label: "终点".to_string(),
                        },
                    ],
                    0,
                );
            }
            guard.mouse_down(MouseButton::Left, Some((sx, sy)))?;
            let steps = ((final_dur / 16).clamp(6, 36)) as usize;
            let step_dt = (final_dur / steps as u64).max(1);
            for i in 1..=steps {
                if stop_flag.load(Ordering::SeqCst) {
                    let _ = guard.mouse_up(MouseButton::Left, None);
                    return Ok(StepFlowSignal::StopMacro);
                }
                let t = (i as f64) / (steps as f64);
                let t_eased = t * t * (3.0 - 2.0 * t);
                let ix = (sx as f64 + (ex - sx) as f64 * t_eased).round() as i32;
                let iy = (sy as f64 + (ey - sy) as f64 * t_eased).round() as i32;
                guard.mouse_move(ix, iy)?;
                if i < steps && !timer.wait_ms(step_dt, stop_flag) {
                    let _ = guard.mouse_up(MouseButton::Left, None);
                    return Ok(StepFlowSignal::StopMacro);
                }
            }
            guard.mouse_up(MouseButton::Left, Some((ex, ey)))?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            monitor.record_timing(None, Some(final_dur));
            StepFlowSignal::Continue
        }
        MacroStep::AndroidKey { key } => {
            guard.release_all();
            let label = label_android_key(*key);
            monitor.push_log(
                MonitorLogLevel::Action,
                format!("{prefix}: 发送安卓按键「{label}」"),
            );
            guard.send_android_key(*key)?;
            *actions_done += 1;
            action_count.store(*actions_done, Ordering::Relaxed);
            StepFlowSignal::Continue
        }
    };

    monitor.advance_action(Some(cur_desc), next_desc.to_string(), String::new(), step_idx_opt);
    Ok(signal)
}

#[allow(clippy::too_many_arguments)]
fn execute_step_list(
    steps: &[MacroStep],
    depth: usize,
    site_prefix: &str,
    guard: &mut PressedGuard,
    timer: &dyn InterruptibleTimer,
    vision: &dyn VisionBackend,
    overlay: &dyn VisualOverlayBackend,
    power: &dyn SystemPowerBackend,
    humanizer: &mut Humanizer,
    ctx: &mut PlaybackRuntimeCtx,
    playback: &PlaybackOptions,
    speed: f64,
    started: Instant,
    stop_flag: &AtomicBool,
    action_count: &AtomicU64,
    actions_done: &mut u64,
    monitor: &Arc<MonitorTracker>,
    after_last_label: &str,
) -> Result<StepFlowSignal, String> {
    if depth > MAX_BRANCH_DEPTH {
        monitor.push_log(
            MonitorLogLevel::Warning,
            "条件分支嵌套超过最大深度 (8)，已跳过子步骤".to_string(),
        );
        return Ok(StepFlowSignal::Continue);
    }

    let total_steps = steps.len();
    for (idx, step) in steps.iter().enumerate() {
        let next_desc = if idx + 1 < total_steps {
            describe_macro_step(&steps[idx + 1])
        } else {
            after_last_label.to_string()
        };
        let site_path = format!("{site_prefix}.{idx}");
        let sig = execute_single_step(
            step,
            idx,
            total_steps,
            depth,
            &site_path,
            &next_desc,
            guard,
            timer,
            vision,
            overlay,
            power,
            humanizer,
            ctx,
            playback,
            speed,
            started,
            stop_flag,
            action_count,
            actions_done,
            monitor,
        )?;
        if sig != StepFlowSignal::Continue {
            return Ok(sig);
        }
    }

    Ok(StepFlowSignal::Continue)
}

fn run_macro_playback(
    script: MacroScript,
    input: &dyn InputDriver,
    timer: &dyn InterruptibleTimer,
    vision: &dyn VisionBackend,
    overlay: &dyn VisualOverlayBackend,
    power: &dyn SystemPowerBackend,
    stop_flag: &AtomicBool,
    action_count: &AtomicU64,
    loop_count: &AtomicU64,
    monitor: Arc<MonitorTracker>,
) -> Result<(), String> {
    let observer_monitor = Arc::clone(&monitor);
    let observer: Arc<dyn Fn(Vec<String>) + Send + Sync> = Arc::new(move |inputs: Vec<String>| {
        observer_monitor.set_pressed(inputs);
    });
    let mut guard = PressedGuard::with_observer(input, observer);
    let mut humanizer = Humanizer::new();
    let started = Instant::now();
    let playback = script.playback;
    let speed = playback.clamped_speed();
    let mut loops_done: u64 = 0;
    let mut actions_done: u64 = 0;
    let total_steps = script.steps.len();

    while !stop_flag.load(Ordering::SeqCst) {
        if duration_reached(started, playback.loop_mode) {
            break;
        }
        if let StopCondition::Count { max_count } = playback.loop_mode {
            if loops_done >= max_count {
                break;
            }
        }

        let has_more_loops = match playback.loop_mode {
            StopCondition::Infinite => true,
            StopCondition::Count { max_count } => loops_done + 1 < max_count,
            StopCondition::Duration { .. } => true,
        };
        let after_last = if has_more_loops && !script.steps.is_empty() {
            format!("下轮第1步: {}", describe_macro_step(&script.steps[0]))
        } else {
            "全部循环完成，即将停止".to_string()
        };

        let mut ctx = PlaybackRuntimeCtx::default();
        let mut pc = 0usize;
        let mut stop_macro = false;

        while pc < total_steps {
            let next_desc = if pc + 1 < total_steps {
                describe_macro_step(&script.steps[pc + 1])
            } else {
                after_last.clone()
            };
            let site_path = format!("root.{pc}");
            let signal = execute_single_step(
                &script.steps[pc],
                pc,
                total_steps,
                0,
                &site_path,
                &next_desc,
                &mut guard,
                timer,
                vision,
                overlay,
                power,
                &mut humanizer,
                &mut ctx,
                &playback,
                speed,
                started,
                stop_flag,
                action_count,
                &mut actions_done,
                &monitor,
            )?;

            match signal {
                StepFlowSignal::Continue => {
                    pc += 1;
                }
                StepFlowSignal::RestartLoop => {
                    break;
                }
                StepFlowSignal::StopMacro => {
                    stop_macro = true;
                    break;
                }
                StepFlowSignal::JumpToLabel(target) => {
                    if let Some(target_idx) = script
                        .steps
                        .iter()
                        .position(|s| matches!(s, MacroStep::Label { name } if name == &target))
                    {
                        if target_idx <= pc && !timer.wait_ms(1, stop_flag) {
                            stop_macro = true;
                            break;
                        }
                        pc = target_idx;
                    } else {
                        monitor.push_log(
                            MonitorLogLevel::Warning,
                            format!("未找到目标标记点「{target}」，继续下一步"),
                        );
                        pc += 1;
                    }
                }
            }
        }

        guard.release_all();
        if stop_macro {
            break;
        }
        loops_done += 1;
        loop_count.store(loops_done, Ordering::Relaxed);
    }

    Ok(())
}
