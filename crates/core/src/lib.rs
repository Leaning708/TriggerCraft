pub mod action;
pub mod config;
pub mod controller;
pub mod driver;
pub mod humanizer;
pub mod macro_model;
pub mod monitor;

pub use action::{ClickPosition, ClickType, KeyCode, KeyPressMode, MouseButton, TriggerAction};
pub use config::{
    ActiveMode, GlobalHotkeys, HotkeyBinding, MouseMoveProfile, PlaybackOptions, QuickClickConfig,
    RecordOptions, StopCondition, TimingConfig, MIN_INTERVAL_MS,
};
pub use controller::{EngineController, EngineSnapshot, EngineStatus};
pub use driver::{
    ImageMatchResult, InputDriver, InterruptibleTimer, NoopSystemPowerBackend, NoopVisionBackend,
    NoopVisualOverlayBackend, OcrMatchResult, OverlayMarker, PressedGuard, PressedObserver,
    RecorderBackend, SoundCue, SoundFeedback, SystemPowerBackend, VisionBackend,
    VisualOverlayBackend,
};
pub use humanizer::{
    compute_point_click_zone, compute_vision_click_zone, ClickZone, Humanizer, MouseMoveStep,
};
pub use macro_model::{
    build_steps_from_raw, AndroidKey, BranchCondition, BranchFlowAction, BranchMatchMode,
    ClickJitterConfig, ConditionBranch, MacroScript, MacroStep, RawEventKind, RawRecordedEvent,
    ScreenRect, SystemPowerAction,
};
pub use monitor::{
    describe_branch_condition, describe_branch_conditions, describe_macro_step,
    describe_trigger_action, label_android_key, label_key_code, label_mouse_button,
    label_power_action, HudAnchor, HudConfig, MonitorLogEntry, MonitorLogLevel, MonitorTracker,
};

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Duration;

    #[derive(Default)]
    struct MockInput {
        events: Mutex<Vec<String>>,
    }

    impl MockInput {
        fn push(&self, s: String) {
            self.events.lock().unwrap().push(s);
        }
        fn take(&self) -> Vec<String> {
            std::mem::take(&mut *self.events.lock().unwrap())
        }
    }

    impl InputDriver for MockInput {
        fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
            self.push(format!("move:{x},{y}"));
            Ok(())
        }
        fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
            self.push(format!("mdown:{button:?}:{pos:?}"));
            Ok(())
        }
        fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
            self.push(format!("mup:{button:?}:{pos:?}"));
            Ok(())
        }
        fn mouse_wheel(&self, delta: i32) -> Result<(), String> {
            self.push(format!("wheel:{delta}"));
            Ok(())
        }
        fn key_down(&self, key: KeyCode) -> Result<(), String> {
            self.push(format!("kdown:{key:?}"));
            Ok(())
        }
        fn key_up(&self, key: KeyCode) -> Result<(), String> {
            self.push(format!("kup:{key:?}"));
            Ok(())
        }
    }

    struct MockSound;
    impl SoundFeedback for MockSound {
        fn play(&self, _cue: SoundCue) {}
    }

    struct FastTimer;
    impl InterruptibleTimer for FastTimer {
        fn wait_ms(&self, _ms: u64, stop_flag: &AtomicBool) -> bool {
            !stop_flag.load(Ordering::SeqCst)
        }
    }

    struct MockRecorder {
        events: Mutex<Vec<RawRecordedEvent>>,
    }
    impl RecorderBackend for MockRecorder {
        fn start(&self, _ignore_vk: u32) -> Result<(), String> {
            Ok(())
        }
        fn stop(&self) -> Result<Vec<RawRecordedEvent>, String> {
            Ok(self.events.lock().unwrap().clone())
        }
    }

    #[test]
    fn humanizer_respects_bounds() {
        let mut h = Humanizer::new();
        for _ in 0..500 {
            let v = h.jitter_u64(100, 20, 20);
            assert!((80..=120).contains(&v), "out of bounds: {v}");
            let p = h.jitter_percent(200, 10, 10);
            assert!((180..=220).contains(&p), "out of bounds: {p}");
            let (x, y) = h.jitter_point(50, 50, 5);
            let dist_sq = (x - 50).pow(2) + (y - 50).pow(2);
            assert!(dist_sq <= 25, "point jitter exceeded radius: ({x}, {y})");
            let st = h.modifier_stagger_ms();
            assert!((15..=40).contains(&st), "stagger out of bounds: {st}");
        }
    }

    #[test]
    fn build_steps_throttles_moves_and_closes_dangling_inputs() {
        let raw = vec![
            RawRecordedEvent {
                timestamp_ms: 0,
                kind: RawEventKind::MouseMove { x: 10, y: 10 },
            },
            RawRecordedEvent {
                timestamp_ms: 5,
                kind: RawEventKind::MouseMove { x: 12, y: 12 }, // too soon & too close
            },
            RawRecordedEvent {
                timestamp_ms: 40,
                kind: RawEventKind::MouseMove { x: 50, y: 50 }, // kept
            },
            RawRecordedEvent {
                timestamp_ms: 100,
                kind: RawEventKind::KeyDown {
                    key: KeyCode::LeftShift,
                },
            },
            RawRecordedEvent {
                timestamp_ms: 150,
                kind: RawEventKind::MouseDown {
                    button: MouseButton::Left,
                    x: 50,
                    y: 50,
                },
            },
        ];
        let opts = RecordOptions {
            record_mouse_move: true,
            move_throttle_ms: 25,
            move_min_distance_px: 8,
            ..Default::default()
        };
        let steps = build_steps_from_raw(&raw, &opts);
        assert_eq!(
            steps,
            vec![
                MacroStep::MouseMove {
                    x: 10,
                    y: 10,
                    jitter: None,
                },
                MacroStep::Delay { ms: 40 },
                MacroStep::MouseMove {
                    x: 50,
                    y: 50,
                    jitter: None,
                },
                MacroStep::Delay { ms: 60 },
                MacroStep::KeyDown {
                    key: KeyCode::LeftShift
                },
                MacroStep::Delay { ms: 50 },
                MacroStep::MouseDown {
                    button: MouseButton::Left,
                    x: Some(50),
                    y: Some(50),
                    jitter: None,
                },
                // Auto-closed dangling inputs
                MacroStep::KeyUp {
                    key: KeyCode::LeftShift
                },
                MacroStep::MouseUp {
                    button: MouseButton::Left,
                    x: None,
                    y: None,
                    jitter: None,
                },
            ]
        );
    }

    #[test]
    fn pressed_guard_releases_in_reverse_order_on_drop() {
        let mock = MockInput::default();
        {
            let mut guard = PressedGuard::new(&mock);
            guard.key_down(KeyCode::LeftCtrl).unwrap();
            guard.key_down(KeyCode::LeftShift).unwrap();
            guard.key_down(KeyCode::E).unwrap();
            guard.mouse_down(MouseButton::Left, None).unwrap();
        }
        assert_eq!(
            mock.take(),
            vec![
                "kdown:LeftCtrl",
                "kdown:LeftShift",
                "kdown:E",
                "mdown:Left:None",
                "kup:E",
                "kup:LeftShift",
                "kup:LeftCtrl",
                "mup:Left:None",
            ]
        );
    }

    #[test]
    fn quick_click_count_and_combo_sequence() {
        let mock = Arc::new(MockInput::default());
        let ctrl = EngineController::new(
            mock.clone(),
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
        );

        ctrl.update_quick_config(QuickClickConfig {
            name: "测试左键".to_string(),
            action: TriggerAction::MouseClick {
                button: MouseButton::Left,
                click_type: ClickType::Single,
                position: ClickPosition::FollowCursor,
            },
            timing: TimingConfig::default(),
            stop_condition: StopCondition::Count { max_count: 3 },
        });
        ctrl.start_quick_click().unwrap();
        std::thread::sleep(Duration::from_millis(50));
        let snap = ctrl.snapshot(false, None);
        assert_eq!(snap.status, EngineStatus::Idle);
        assert_eq!(snap.action_count, 3);
        let evs = mock.take();
        assert_eq!(evs.len(), 6);

        // Now test combo key ordering
        ctrl.update_quick_config(QuickClickConfig {
            name: "技能组合".to_string(),
            action: TriggerAction::KeyPress {
                modifiers: vec![KeyCode::LeftShift, KeyCode::LeftCtrl],
                key: KeyCode::E,
                press_mode: KeyPressMode::Tap,
            },
            timing: TimingConfig::default(),
            stop_condition: StopCondition::Count { max_count: 1 },
        });
        ctrl.start_quick_click().unwrap();
        std::thread::sleep(Duration::from_millis(50));
        assert_eq!(
            mock.take(),
            vec![
                "kdown:LeftShift",
                "kdown:LeftCtrl",
                "kdown:E",
                "kup:E",
                "kup:LeftCtrl",
                "kup:LeftShift",
            ]
        );
    }

    #[test]
    fn macro_playback_loops_and_emergency_stop_interrupts() {
        struct SlowTimer;
        impl InterruptibleTimer for SlowTimer {
            fn wait_ms(&self, ms: u64, stop_flag: &AtomicBool) -> bool {
                let start = std::time::Instant::now();
                while start.elapsed().as_millis() < ms as u128 {
                    if stop_flag.load(Ordering::SeqCst) {
                        return false;
                    }
                    std::thread::sleep(Duration::from_millis(5));
                }
                true
            }
        }

        let mock = Arc::new(MockInput::default());
        let ctrl = EngineController::new(
            mock.clone(),
            Arc::new(MockSound),
            Arc::new(SlowTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
        );

        let script = MacroScript {
            id: "m1".to_string(),
            name: "循环测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::KeyDown { key: KeyCode::Space },
                MacroStep::Delay { ms: 10 },
                MacroStep::KeyUp { key: KeyCode::Space },
            ],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 2 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(120));
        let snap = ctrl.snapshot(false, None);
        assert_eq!(snap.status, EngineStatus::Idle);
        assert_eq!(snap.loop_count, 2);
        assert_eq!(
            mock.take(),
            vec!["kdown:Space", "kup:Space", "kdown:Space", "kup:Space"]
        );

        // Emergency stop mid-macro must release held key
        let hold_script = MacroScript {
            id: "m2".to_string(),
            name: "急停测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::KeyDown { key: KeyCode::W },
                MacroStep::Delay { ms: 5000 },
                MacroStep::KeyUp { key: KeyCode::W },
            ],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Infinite,
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(hold_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(30));
        let t0 = std::time::Instant::now();
        ctrl.stop_all();
        assert!(t0.elapsed() < Duration::from_millis(300));
        assert_eq!(mock.take(), vec!["kdown:W", "kup:W"]);
    }

    #[test]
    fn macro_high_level_click_and_tap_steps() {
        let steps = vec![
            MacroStep::MouseClick {
                button: MouseButton::Left,
                x: Some(100),
                y: Some(200),
                press_ms: 40,
                jitter: None,
            },
            MacroStep::MouseDoubleClick {
                button: MouseButton::Right,
                x: None,
                y: None,
                press_ms: 30,
                gap_ms: 65,
                jitter: None,
            },
            MacroStep::KeyTap {
                key: KeyCode::E,
                press_ms: 45,
            },
            MacroStep::KeyDoubleTap {
                key: KeyCode::Space,
                press_ms: 35,
                gap_ms: 70,
            },
        ];

        // Verify JSON round-trip preserves press_ms / gap_ms
        let json = serde_json::to_string(&steps).unwrap();
        let decoded: Vec<MacroStep> = serde_json::from_str(&json).unwrap();
        assert_eq!(decoded, steps);

        // Verify playback sequence via MockInput
        let mock = Arc::new(MockInput::default());
        let ctrl = EngineController::new(
            mock.clone(),
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
        );
        let script = MacroScript {
            id: "m_hl".to_string(),
            name: "高级步骤测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: decoded,
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(50));
        let snap = ctrl.snapshot(false, None);
        assert_eq!(snap.status, EngineStatus::Idle);
        assert_eq!(snap.action_count, 4);
        assert_eq!(
            mock.take(),
            vec![
                "mdown:Left:Some((100, 200))",
                "mup:Left:None",
                "mdown:Right:None",
                "mup:Right:None",
                "mdown:Right:None",
                "mup:Right:None",
                "kdown:E",
                "kup:E",
                "kdown:Space",
                "kup:Space",
                "kdown:Space",
                "kup:Space",
            ]
        );
    }

    #[test]
    fn monitor_telemetry_tracks_actions_logs_and_clears_pressed() {
        let mock = Arc::new(MockInput::default());
        let ctrl = EngineController::new(
            mock,
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
        );
        ctrl.update_quick_config(QuickClickConfig {
            name: "监控测试".to_string(),
            action: TriggerAction::MouseClick {
                button: MouseButton::Left,
                click_type: ClickType::Single,
                position: ClickPosition::FollowCursor,
            },
            timing: TimingConfig {
                interval_ms: 80,
                jitter_ms: 10,
                hold_duration_ms: 30,
                hold_jitter_ms: 5,
                double_click_gap_ms: 60,
            },
            stop_condition: StopCondition::Count { max_count: 3 },
        });
        ctrl.start_quick_click().unwrap();
        std::thread::sleep(Duration::from_millis(60));
        let snap = ctrl.snapshot(false, None);
        assert_eq!(snap.status, EngineStatus::Idle);
        assert_eq!(snap.target_count, Some(3));
        assert!(snap.pressed_inputs.is_empty());
        assert!(snap.prev_action.contains("鼠标单击 左键"));
        assert!(!snap.logs.is_empty());
        assert_eq!(snap.recent_intervals_ms.len(), 2);

        ctrl.clear_monitor_logs();
        let after_clear = ctrl.snapshot(false, None);
        assert!(after_clear.logs.is_empty());
    }

    #[test]
    fn humanizer_rect_jitter_stays_inside_safe_bounds_and_varies() {
        let mut h = Humanizer::new();
        let rect = ScreenRect {
            x: 100,
            y: 200,
            width: 120,
            height: 40,
        };
        let mut xs = std::collections::HashSet::new();
        let mut ys = std::collections::HashSet::new();
        for _ in 0..500 {
            let (px, py) = h.jitter_point_in_rect(rect, 2);
            assert!(
                (115..=205).contains(&px) && (204..=236).contains(&py),
                "rect jitter out of safe inner bounds: ({px}, {py})"
            );
            xs.insert(px);
            ys.insert(py);
        }
        assert!(xs.len() > 10, "expected spread across X, got {}", xs.len());
        assert!(ys.len() > 5, "expected spread across Y, got {}", ys.len());
    }

    #[test]
    fn humanizer_smooth_mouse_path_is_curved_and_lands_accurately() {
        let mut h = Humanizer::new();
        let path = h.generate_mouse_path((100, 100), (900, 500), MouseMoveProfile::Natural, 1.0);
        assert!(path.len() >= 8, "expected multi-step path, got {}", path.len());
        let last = path.last().unwrap();
        assert_eq!((last.x, last.y), (900, 500));
        assert_eq!(last.delay_ms, 0);

        let max_dev = path
            .iter()
            .map(|p| {
                let num = ((500 - 100) * p.x - (900 - 100) * p.y + 900 * 100 - 500 * 100).abs() as f64;
                num / (800_f64).hypot(400.0)
            })
            .fold(0.0_f64, f64::max);
        assert!(max_dev > 1.0, "expected curved path, max deviation={max_dev}");
    }

    #[test]
    fn macro_conditional_text_and_image_branches_and_flows() {
        struct MockCursorInput {
            inner: MockInput,
        }
        impl InputDriver for MockCursorInput {
            fn cursor_pos(&self) -> Option<(i32, i32)> {
                Some((0, 0))
            }
            fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
                self.inner.mouse_move(x, y)
            }
            fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
                self.inner.mouse_down(button, pos)
            }
            fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
                self.inner.mouse_up(button, pos)
            }
            fn mouse_wheel(&self, delta: i32) -> Result<(), String> {
                self.inner.mouse_wheel(delta)
            }
            fn key_down(&self, key: KeyCode) -> Result<(), String> {
                self.inner.key_down(key)
            }
            fn key_up(&self, key: KeyCode) -> Result<(), String> {
                self.inner.key_up(key)
            }
        }

        struct MockVision {
            calls: AtomicU64,
        }
        impl VisionBackend for MockVision {
            fn find_text(
                &self,
                needle: &str,
                _region: Option<ScreenRect>,
            ) -> Result<OcrMatchResult, String> {
                let n = self.calls.fetch_add(1, Ordering::SeqCst) + 1;
                if needle == "继续" && n >= 2 {
                    Ok(OcrMatchResult {
                        matched: true,
                        recognized_text: "点击继续".to_string(),
                        center_x: Some(320),
                        center_y: Some(240),
                        match_rect: Some(ScreenRect {
                            x: 280,
                            y: 225,
                            width: 80,
                            height: 30,
                        }),
                        elapsed_ms: 12,
                    })
                } else {
                    Ok(OcrMatchResult {
                        matched: false,
                        recognized_text: String::new(),
                        center_x: None,
                        center_y: None,
                        match_rect: None,
                        elapsed_ms: 10,
                    })
                }
            }
            fn find_image(
                &self,
                template_path: &str,
                _region: Option<ScreenRect>,
                _threshold: f32,
            ) -> Result<ImageMatchResult, String> {
                if template_path.contains("btn_ok.png") {
                    Ok(ImageMatchResult {
                        matched: true,
                        confidence: 0.96,
                        center_x: Some(640),
                        center_y: Some(360),
                        match_rect: Some(ScreenRect {
                            x: 600,
                            y: 340,
                            width: 80,
                            height: 40,
                        }),
                        elapsed_ms: 8,
                    })
                } else {
                    Ok(ImageMatchResult {
                        matched: false,
                        confidence: 0.2,
                        center_x: None,
                        center_y: None,
                        match_rect: None,
                        elapsed_ms: 8,
                    })
                }
            }
        }

        // 1. Multi-branch IF / ELSE IF / ELSE: 2nd branch (image) hits immediately
        // even though 1st branch (text) never matches!
        let multi_step = MacroStep::Conditional {
            branches: vec![
                ConditionBranch {
                    conditions: vec![BranchCondition::Text {
                        text: "继续".to_string(),
                        region: Some(ScreenRect {
                            x: 100,
                            y: 100,
                            width: 400,
                            height: 200,
                        }),
                    }],
                    match_mode: BranchMatchMode::Any,
                    steps: vec![
                        MacroStep::KeyTap {
                            key: KeyCode::E,
                            press_ms: 20,
                        },
                        // Click text AFTER KeyTap, reusing last_text_match + offset (+10, -5)
                        MacroStep::ClickText {
                            text: String::new(),
                            region: None,
                            button: MouseButton::Left,
                            double_click: false,
                            press_ms: 20,
                            gap_ms: 70,
                            offset_x: 10,
                            offset_y: -5,
                            jitter: None,
                        },
                    ],
                    flow: BranchFlowAction::Continue,
                },
                ConditionBranch {
                    conditions: vec![BranchCondition::Image {
                        template_path: "templates/btn_ok.png".to_string(),
                        region: None,
                        threshold: 0.85,
                    }],
                    match_mode: BranchMatchMode::Any,
                    steps: vec![MacroStep::ClickImage {
                        template_path: String::new(),
                        region: None,
                        threshold: 0.85,
                        button: MouseButton::Left,
                        double_click: false,
                        press_ms: 20,
                        gap_ms: 70,
                        offset_x: 0,
                        offset_y: 0,
                        jitter: None,
                    }],
                    flow: BranchFlowAction::Continue,
                },
            ],
            timeout_ms: 2000,
            poll_interval_ms: 50,
            else_steps: vec![],
            else_flow: BranchFlowAction::Continue,
        };
        let json = serde_json::to_string(&multi_step).unwrap();
        let decoded: MacroStep = serde_json::from_str(&json).unwrap();
        assert_eq!(decoded, multi_step);

        let mock = Arc::new(MockCursorInput {
            inner: MockInput::default(),
        });
        let vision = Arc::new(MockVision {
            calls: AtomicU64::new(0),
        });
        let ctrl = EngineController::new(
            mock.clone(),
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            vision.clone(),
        );
        // Test 1st branch hits on call >= 2 with custom click timing (E -> ClickText offset)
        let first_branch_only = MacroStep::Conditional {
            branches: vec![ConditionBranch {
                conditions: vec![BranchCondition::Text {
                    text: "继续".to_string(),
                    region: Some(ScreenRect {
                        x: 100,
                        y: 100,
                        width: 400,
                        height: 200,
                    }),
                }],
                match_mode: BranchMatchMode::Any,
                steps: vec![
                    MacroStep::KeyTap {
                        key: KeyCode::E,
                        press_ms: 20,
                    },
                    MacroStep::ClickText {
                        text: String::new(),
                        region: None,
                        button: MouseButton::Left,
                        double_click: false,
                        press_ms: 20,
                        gap_ms: 70,
                        offset_x: 10,
                        offset_y: -5,
                        jitter: None,
                    },
                ],
                flow: BranchFlowAction::Continue,
            }],
            timeout_ms: 2000,
            poll_interval_ms: 50,
            else_steps: vec![],
            else_flow: BranchFlowAction::Continue,
        };
        let script = MacroScript {
            id: "m_cond".to_string(),
            name: "条件分支测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![first_branch_only],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Natural,
            },
        };
        ctrl.update_active_macro(Some(script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        let evs = mock.inner.take();
        // KeyTap E runs BEFORE smooth mouse move + click at (320+10, 240-5) = (330, 235)!
        let kdown_idx = evs.iter().position(|e| e == "kdown:E").unwrap();
        let mdown_idx = evs.iter().position(|e| e == "mdown:Left:None").unwrap();
        assert!(kdown_idx < mdown_idx, "expected KeyTap before ClickText: {evs:?}");
        assert!(evs.iter().filter(|e| e.starts_with("move:")).count() >= 4);
        assert!(evs.contains(&"move:330,235".to_string()), "expected offset move:330,235 in {evs:?}");

        // Test 2: ELSE IF (2nd branch, image) hits immediately even when 1st branch (text) misses!
        let elseif_script = MacroScript {
            id: "m_elseif".to_string(),
            name: "多分支优先命中测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![MacroStep::Conditional {
                branches: vec![
                    ConditionBranch {
                        conditions: vec![BranchCondition::Text {
                            text: "永远找不到".to_string(),
                            region: None,
                        }],
                        match_mode: BranchMatchMode::Any,
                        steps: vec![MacroStep::KeyTap {
                            key: KeyCode::A,
                            press_ms: 20,
                        }],
                        flow: BranchFlowAction::Continue,
                    },
                    ConditionBranch {
                        conditions: vec![BranchCondition::Image {
                            template_path: "templates/btn_ok.png".to_string(),
                            region: None,
                            threshold: 0.85,
                        }],
                        match_mode: BranchMatchMode::Any,
                        steps: vec![MacroStep::ClickImage {
                            template_path: String::new(),
                            region: None,
                            threshold: 0.85,
                            button: MouseButton::Left,
                            double_click: false,
                            press_ms: 20,
                            gap_ms: 70,
                            offset_x: 0,
                            offset_y: 0,
                            jitter: None,
                        }],
                        flow: BranchFlowAction::Continue,
                    },
                ],
                timeout_ms: 5000,
                poll_interval_ms: 50,
                else_steps: vec![MacroStep::KeyTap {
                    key: KeyCode::X,
                    press_ms: 20,
                }],
                else_flow: BranchFlowAction::Continue,
            }],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(elseif_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(
            mock.inner.take(),
            vec!["mdown:Left:Some((640, 360))", "mup:Left:None"]
        );

        // Test 3: ELSE timeout branch runs else_steps and honors StopMacro
        let timeout_script = MacroScript {
            id: "m_cond_to".to_string(),
            name: "超时分支测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::Conditional {
                    branches: vec![ConditionBranch {
                        conditions: vec![BranchCondition::Text {
                            text: "不存在的文字".to_string(),
                            region: None,
                        }],
                        match_mode: BranchMatchMode::Any,
                        steps: vec![MacroStep::KeyTap {
                            key: KeyCode::A,
                            press_ms: 20,
                        }],
                        flow: BranchFlowAction::Continue,
                    }],
                    timeout_ms: 0,
                    poll_interval_ms: 50,
                    else_steps: vec![MacroStep::KeyTap {
                        key: KeyCode::Escape,
                        press_ms: 20,
                    }],
                    else_flow: BranchFlowAction::StopMacro,
                },
                MacroStep::KeyTap {
                    key: KeyCode::Space,
                    press_ms: 20,
                },
            ],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(timeout_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(mock.inner.take(), vec!["kdown:Escape", "kup:Escape"]);

        // Test 4: Label + Goto backward loop (max_jumps=2 => runs body 3 times) + Goto from branch
        let goto_script = MacroScript {
            id: "m_goto".to_string(),
            name: "Goto跳转测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::Label {
                    name: "loop_start".to_string(),
                },
                MacroStep::KeyTap {
                    key: KeyCode::Q,
                    press_ms: 10,
                },
                MacroStep::Conditional {
                    branches: vec![],
                    timeout_ms: 0,
                    poll_interval_ms: 50,
                    else_steps: vec![MacroStep::Goto {
                        target_label: "loop_start".to_string(),
                        max_jumps: 2,
                    }],
                    else_flow: BranchFlowAction::Continue,
                },
                MacroStep::KeyTap {
                    key: KeyCode::Space,
                    press_ms: 10,
                },
            ],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(goto_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(120));
        assert_eq!(
            mock.inner.take(),
            vec![
                "kdown:Q", "kup:Q",
                "kdown:Q", "kup:Q",
                "kdown:Q", "kup:Q",
                "kdown:Space", "kup:Space",
            ]
        );

        // Test 5: Legacy singular `condition` JSON deserializes to 1-element `conditions` with Any mode
        let legacy_json = r#"{
            "type": "conditional",
            "branches": [{
                "condition": { "type": "text", "text": "旧版跳过", "region": null },
                "steps": [],
                "flow": "continue"
            }],
            "timeout_ms": 5000,
            "poll_interval_ms": 200,
            "else_steps": [],
            "else_flow": "continue"
        }"#;
        let legacy_step: MacroStep = serde_json::from_str(legacy_json).unwrap();
        match legacy_step {
            MacroStep::Conditional { branches, .. } => {
                assert_eq!(branches.len(), 1);
                assert_eq!(branches[0].match_mode, BranchMatchMode::Any);
                assert_eq!(branches[0].conditions.len(), 1);
                assert!(matches!(
                    &branches[0].conditions[0],
                    BranchCondition::Text { text, .. } if text == "旧版跳过"
                ));
            }
            _ => panic!("expected Conditional"),
        }

        // Test 6: Multi-condition OR (Any) — 2nd condition hits and ClickText reuses its coords
        let or_script = MacroScript {
            id: "m_or".to_string(),
            name: "多条件OR测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![MacroStep::Conditional {
                branches: vec![ConditionBranch {
                    conditions: vec![
                        BranchCondition::Text {
                            text: "永远找不到".to_string(),
                            region: None,
                        },
                        BranchCondition::Text {
                            text: "继续".to_string(),
                            region: None,
                        },
                    ],
                    match_mode: BranchMatchMode::Any,
                    steps: vec![MacroStep::ClickText {
                        text: String::new(),
                        region: None,
                        button: MouseButton::Left,
                        double_click: false,
                        press_ms: 15,
                        gap_ms: 70,
                        offset_x: 0,
                        offset_y: 0,
                        jitter: None,
                    }],
                    flow: BranchFlowAction::Continue,
                }],
                timeout_ms: 2000,
                poll_interval_ms: 50,
                else_steps: vec![MacroStep::KeyTap {
                    key: KeyCode::X,
                    press_ms: 15,
                }],
                else_flow: BranchFlowAction::Continue,
            }],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(or_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(
            mock.inner.take(),
            vec!["mdown:Left:Some((320, 240))", "mup:Left:None"]
        );

        // Test 7a: Multi-condition AND (All) fails when 1 of 2 does not match => runs else_steps
        let and_miss_script = MacroScript {
            id: "m_and_miss".to_string(),
            name: "多条件AND未命中".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![MacroStep::Conditional {
                branches: vec![ConditionBranch {
                    conditions: vec![
                        BranchCondition::Text {
                            text: "继续".to_string(),
                            region: None,
                        },
                        BranchCondition::Text {
                            text: "永远找不到".to_string(),
                            region: None,
                        },
                    ],
                    match_mode: BranchMatchMode::All,
                    steps: vec![MacroStep::KeyTap {
                        key: KeyCode::A,
                        press_ms: 15,
                    }],
                    flow: BranchFlowAction::Continue,
                }],
                timeout_ms: 0,
                poll_interval_ms: 50,
                else_steps: vec![MacroStep::KeyTap {
                    key: KeyCode::Z,
                    press_ms: 15,
                }],
                else_flow: BranchFlowAction::Continue,
            }],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(and_miss_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(mock.inner.take(), vec!["kdown:Z", "kup:Z"]);

        // Test 7b: Multi-condition AND (All) succeeds when both match
        let and_hit_script = MacroScript {
            id: "m_and_hit".to_string(),
            name: "多条件AND全命中".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![MacroStep::Conditional {
                branches: vec![ConditionBranch {
                    conditions: vec![
                        BranchCondition::Text {
                            text: "继续".to_string(),
                            region: None,
                        },
                        BranchCondition::Image {
                            template_path: "templates/btn_ok.png".to_string(),
                            region: None,
                            threshold: 0.85,
                        },
                    ],
                    match_mode: BranchMatchMode::All,
                    steps: vec![MacroStep::KeyTap {
                        key: KeyCode::E,
                        press_ms: 15,
                    }],
                    flow: BranchFlowAction::Continue,
                }],
                timeout_ms: 2000,
                poll_interval_ms: 50,
                else_steps: vec![MacroStep::KeyTap {
                    key: KeyCode::Z,
                    press_ms: 15,
                }],
                else_flow: BranchFlowAction::Continue,
            }],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                delay_jitter_percent: 0,
                coord_jitter_px: 0,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: false,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(and_hit_script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(mock.inner.take(), vec!["kdown:E", "kup:E"]);
    }

    #[test]
    fn jitter_zones_and_overlay_replacement_lifecycle() {
        let mut h = Humanizer::new();
        let rect = ScreenRect {
            x: 100,
            y: 200,
            width: 100,
            height: 40,
        };
        let pb = PlaybackOptions {
            humanize: true,
            coord_jitter_px: 8,
            vision_click_ratio: 60,
            vision_max_jitter_px: 0,
            show_visual_overlay: true,
            ..Default::default()
        };

        // Inherit vision uses macro vision_click_ratio (60% of 100x40 => rx=30, ry=12)
        let z_inh = compute_vision_click_zone(150, 220, Some(rect), 10, -5, None, &pb);
        assert_eq!((z_inh.cx, z_inh.cy), (160, 215));
        assert!((z_inh.rx - 30.0).abs() < 1e-6 && (z_inh.ry - 12.0).abs() < 1e-6);

        // RectRatio with max_px cap
        let z_cap = compute_vision_click_zone(
            150,
            220,
            Some(rect),
            0,
            0,
            Some(ClickJitterConfig::RectRatio {
                ratio_x: 80,
                ratio_y: 50,
                max_px: 15,
            }),
            &pb,
        );
        assert!((z_cap.rx - 15.0).abs() < 1e-6 && (z_cap.ry - 10.0).abs() < 1e-6);

        // Exact forces 0,0
        let z_exact = compute_vision_click_zone(
            150,
            220,
            Some(rect),
            4,
            -2,
            Some(ClickJitterConfig::Exact),
            &pb,
        );
        assert_eq!((z_exact.cx, z_exact.cy), (154, 218));
        assert_eq!((z_exact.rx, z_exact.ry), (0.0, 0.0));
        assert_eq!(h.sample_in_zone(z_exact), (154, 218));

        // Radius X/Y samples strictly inside ellipse
        let z_rad = compute_point_click_zone(
            500,
            300,
            Some(ClickJitterConfig::Radius {
                radius_x: 16,
                radius_y: 5,
            }),
            &pb,
        );
        for _ in 0..400 {
            let (px, py) = h.sample_in_zone(z_rad);
            let dx = (px - 500) as f64;
            let dy = (py - 300) as f64;
            let norm = (dx / 16.0).hypot(dy / 5.0);
            assert!(
                norm <= 1.0001,
                "sampled ({px},{py}) outside ellipse norm={norm}"
            );
        }

        // Humanize off collapses jitter to 0
        let pb_off = PlaybackOptions {
            humanize: false,
            ..pb
        };
        let z_off = compute_vision_click_zone(
            150,
            220,
            Some(rect),
            0,
            0,
            Some(ClickJitterConfig::Radius {
                radius_x: 20,
                radius_y: 20,
            }),
            &pb_off,
        );
        assert_eq!((z_off.rx, z_off.ry), (0.0, 0.0));

        // Legacy PlaybackOptions & MacroStep JSON without new fields deserialize safely
        let old_pb: PlaybackOptions = serde_json::from_str(r#"{"speed":1.0}"#).unwrap();
        assert_eq!(old_pb.vision_click_ratio, 60);
        assert_eq!(old_pb.vision_max_jitter_px, 0);
        assert!(!old_pb.show_visual_overlay);

        let old_click: MacroStep =
            serde_json::from_str(r#"{"type":"mouse_click","button":"Left","x":10,"y":20}"#)
                .unwrap();
        assert!(matches!(old_click, MacroStep::MouseClick { jitter: None, .. }));

        // Verify MockOverlay records replacement frames (ttl=0) and clears at playback end
        #[derive(Default)]
        struct MockOverlay {
            events: Mutex<Vec<String>>,
        }
        impl VisualOverlayBackend for MockOverlay {
            fn set_markers(&self, markers: Vec<OverlayMarker>, ttl_ms: u64) {
                let kinds: Vec<&str> = markers
                    .iter()
                    .map(|m| match m {
                        OverlayMarker::SearchRoi { .. } => "roi",
                        OverlayMarker::MatchBox { .. } => "match",
                        OverlayMarker::ClickZone { .. } => "zone",
                        OverlayMarker::ClickPoint { .. } => "point",
                    })
                    .collect();
                self.events
                    .lock()
                    .unwrap()
                    .push(format!("set({ttl_ms}):{}", kinds.join(",")));
            }
            fn clear(&self) {
                self.events.lock().unwrap().push("clear".to_string());
            }
        }
        struct StaticVision;
        impl VisionBackend for StaticVision {
            fn find_text(
                &self,
                _needle: &str,
                _region: Option<ScreenRect>,
            ) -> Result<OcrMatchResult, String> {
                Ok(OcrMatchResult {
                    matched: true,
                    recognized_text: "开始".to_string(),
                    center_x: Some(300),
                    center_y: Some(200),
                    match_rect: Some(ScreenRect {
                        x: 260,
                        y: 185,
                        width: 80,
                        height: 30,
                    }),
                    elapsed_ms: 5,
                })
            }
            fn find_image(
                &self,
                _template_path: &str,
                _region: Option<ScreenRect>,
                _threshold: f32,
            ) -> Result<ImageMatchResult, String> {
                unreachable!()
            }
        }

        let overlay = Arc::new(MockOverlay::default());
        let ctrl = EngineController::with_overlay(
            Arc::new(MockInput::default()),
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(StaticVision),
            overlay.clone(),
        );
        let roi = ScreenRect {
            x: 200,
            y: 150,
            width: 300,
            height: 200,
        };
        let script = MacroScript {
            id: "m_ov".to_string(),
            name: "叠加层测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::ClickText {
                    text: "开始".to_string(),
                    region: Some(roi),
                    button: MouseButton::Left,
                    double_click: false,
                    press_ms: 15,
                    gap_ms: 60,
                    offset_x: 0,
                    offset_y: 0,
                    jitter: Some(ClickJitterConfig::Radius {
                        radius_x: 12,
                        radius_y: 4,
                    }),
                },
                MacroStep::MouseClick {
                    button: MouseButton::Left,
                    x: Some(400),
                    y: Some(500),
                    press_ms: 15,
                    jitter: Some(ClickJitterConfig::Exact),
                },
            ],
            playback: PlaybackOptions {
                speed: 1.0,
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: true,
                delay_jitter_percent: 0,
                coord_jitter_px: 6,
                vision_click_ratio: 60,
                vision_max_jitter_px: 0,
                show_visual_overlay: true,
                mouse_move_profile: MouseMoveProfile::Off,
            },
        };
        ctrl.update_active_macro(Some(script));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        assert_eq!(
            *overlay.events.lock().unwrap(),
            vec![
                "set(0):roi,match,zone,point",
                "set(0):zone,point",
                "clear",
            ]
        );
    }

    #[test]
    fn macro_system_power_executes_cancels_and_stops_loop() {
        #[derive(Default)]
        struct MockPower {
            calls: Mutex<Vec<(SystemPowerAction, bool)>>,
        }
        impl SystemPowerBackend for MockPower {
            fn execute(&self, action: SystemPowerAction, force: bool) -> Result<(), String> {
                self.calls.lock().unwrap().push((action, force));
                Ok(())
            }
        }

        struct RealSleepTimer;
        impl InterruptibleTimer for RealSleepTimer {
            fn wait_ms(&self, ms: u64, stop_flag: &AtomicBool) -> bool {
                let start = std::time::Instant::now();
                while start.elapsed().as_millis() < ms as u128 {
                    if stop_flag.load(Ordering::SeqCst) {
                        return false;
                    }
                    std::thread::sleep(Duration::from_millis(5));
                }
                true
            }
        }

        // 1. JSON round-trip & descriptions for all 4 SystemPowerAction variants
        for (action, wire, expect_desc) in [
            (SystemPowerAction::Shutdown, "shutdown", "系统电源：电脑关机（倒计时 10s · 强制关闭应用）"),
            (SystemPowerAction::Hibernate, "hibernate", "系统电源：电脑休眠（倒计时 5s）"),
            (SystemPowerAction::Sleep, "sleep", "系统电源：电脑睡眠（倒计时 5s）"),
            (SystemPowerAction::Lock, "lock", "系统电源：电脑锁定"),
        ] {
            let step = MacroStep::SystemPower {
                action,
                delay_sec: match action {
                    SystemPowerAction::Shutdown => 10,
                    SystemPowerAction::Hibernate | SystemPowerAction::Sleep => 5,
                    SystemPowerAction::Lock => 0,
                },
                force: action == SystemPowerAction::Shutdown,
            };
            let json = serde_json::to_string(&step).unwrap();
            assert!(json.contains(&format!("\"action\":\"{wire}\"")), "json={json}");
            let decoded: MacroStep = serde_json::from_str(&json).unwrap();
            assert_eq!(decoded, step);
            assert_eq!(describe_macro_step(&decoded), expect_desc);
        }

        // 2. Countdown cancellation aborts before invoking power.execute
        let input = Arc::new(MockInput::default());
        let power = Arc::new(MockPower::default());
        let ctrl = EngineController::with_backends(
            input.clone(),
            Arc::new(MockSound),
            Arc::new(RealSleepTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
            Arc::new(NoopVisualOverlayBackend),
            power.clone(),
        );
        ctrl.update_active_macro(Some(MacroScript {
            id: "m_pwr_cancel".to_string(),
            name: "取消关机测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![MacroStep::SystemPower {
                action: SystemPowerAction::Shutdown,
                delay_sec: 5,
                force: true,
            }],
            playback: PlaybackOptions {
                loop_mode: StopCondition::Count { max_count: 1 },
                ..Default::default()
            },
        }));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(80));
        ctrl.stop_all();
        std::thread::sleep(Duration::from_millis(40));
        assert!(power.calls.lock().unwrap().is_empty(), "cancelled countdown must not execute power action");

        // 3. Shutdown / Hibernate / Sleep release held keys and stop looping macro
        for (action, force) in [
            (SystemPowerAction::Shutdown, true),
            (SystemPowerAction::Hibernate, false),
            (SystemPowerAction::Sleep, false),
        ] {
            input.take();
            power.calls.lock().unwrap().clear();
            ctrl.update_active_macro(Some(MacroScript {
                id: "m_pwr_stop".to_string(),
                name: "电源停止测试".to_string(),
                created_at_ms: 0,
                updated_at_ms: 0,
                steps: vec![
                    MacroStep::KeyDown { key: KeyCode::W },
                    MacroStep::SystemPower {
                        action,
                        delay_sec: 0,
                        force,
                    },
                    MacroStep::KeyTap {
                        key: KeyCode::Space,
                        press_ms: 5,
                    },
                ],
                playback: PlaybackOptions {
                    loop_mode: StopCondition::Count { max_count: 5 },
                    humanize: false,
                    ..Default::default()
                },
            }));
            ctrl.start_macro_playback().unwrap();
            std::thread::sleep(Duration::from_millis(60));
            assert_eq!(ctrl.snapshot(false, None).status, EngineStatus::Idle);
            assert_eq!(*power.calls.lock().unwrap(), vec![(action, force)]);
            assert_eq!(
                input.take(),
                vec!["kdown:W", "kup:W"],
                "expected held key released and subsequent Space skipped for {action:?}"
            );
        }

        // 4. Lock continues executing subsequent steps in the same loop
        input.take();
        power.calls.lock().unwrap().clear();
        ctrl.update_active_macro(Some(MacroScript {
            id: "m_pwr_lock".to_string(),
            name: "锁定继续测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                MacroStep::SystemPower {
                    action: SystemPowerAction::Lock,
                    delay_sec: 0,
                    force: false,
                },
                MacroStep::KeyTap {
                    key: KeyCode::Space,
                    press_ms: 5,
                },
            ],
            playback: PlaybackOptions {
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                ..Default::default()
            },
        }));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(60));
        assert_eq!(*power.calls.lock().unwrap(), vec![(SystemPowerAction::Lock, false)]);
        assert_eq!(input.take(), vec!["kdown:Space", "kup:Space"]);
    }

    #[test]
    fn macro_swipe_and_android_key_steps() {
        #[derive(Default)]
        struct MockAndroidInput {
            events: Mutex<Vec<String>>,
        }
        impl InputDriver for MockAndroidInput {
            fn mouse_move(&self, x: i32, y: i32) -> Result<(), String> {
                self.events.lock().unwrap().push(format!("move:{x},{y}"));
                Ok(())
            }
            fn mouse_down(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
                self.events.lock().unwrap().push(format!("down:{button:?}:{pos:?}"));
                Ok(())
            }
            fn mouse_up(&self, button: MouseButton, pos: Option<(i32, i32)>) -> Result<(), String> {
                self.events.lock().unwrap().push(format!("up:{button:?}:{pos:?}"));
                Ok(())
            }
            fn mouse_wheel(&self, _delta: i32) -> Result<(), String> {
                Ok(())
            }
            fn key_down(&self, _key: KeyCode) -> Result<(), String> {
                Ok(())
            }
            fn key_up(&self, _key: KeyCode) -> Result<(), String> {
                Ok(())
            }
            fn send_android_key(&self, key: AndroidKey) -> Result<(), String> {
                self.events.lock().unwrap().push(format!("akey:{key:?}"));
                Ok(())
            }
        }

        // JSON round-trip & descriptions
        let swipe = MacroStep::Swipe {
            x1: 200,
            y1: 1200,
            x2: 200,
            y2: 400,
            duration_ms: 240,
            jitter: Some(ClickJitterConfig::Exact),
        };
        let swipe_json = serde_json::to_string(&swipe).unwrap();
        let swipe_back: MacroStep = serde_json::from_str(&swipe_json).unwrap();
        assert_eq!(swipe_back, swipe);
        assert_eq!(
            describe_macro_step(&swipe_back),
            "滑动屏幕 (200, 1200) → (200, 400) (240ms) · 精准点击"
        );

        let akey = MacroStep::AndroidKey {
            key: AndroidKey::ScreenOff,
        };
        let akey_json = serde_json::to_string(&akey).unwrap();
        let akey_back: MacroStep = serde_json::from_str(&akey_json).unwrap();
        assert_eq!(akey_back, akey);
        assert_eq!(describe_macro_step(&akey_back), "安卓按键：息屏挂机");

        // Execution
        let mock = Arc::new(MockAndroidInput::default());
        let ctrl = EngineController::new(
            mock.clone(),
            Arc::new(MockSound),
            Arc::new(FastTimer),
            Arc::new(MockRecorder {
                events: Mutex::new(vec![]),
            }),
            Arc::new(NoopVisionBackend),
        );
        ctrl.update_active_macro(Some(MacroScript {
            id: "m_android".to_string(),
            name: "安卓滑动测试".to_string(),
            created_at_ms: 0,
            updated_at_ms: 0,
            steps: vec![
                swipe,
                MacroStep::AndroidKey {
                    key: AndroidKey::Back,
                },
            ],
            playback: PlaybackOptions {
                loop_mode: StopCondition::Count { max_count: 1 },
                humanize: false,
                mouse_move_profile: MouseMoveProfile::Off,
                ..Default::default()
            },
        }));
        ctrl.start_macro_playback().unwrap();
        std::thread::sleep(Duration::from_millis(60));
        let evs = mock.events.lock().unwrap().clone();
        assert_eq!(evs.first().map(String::as_str), Some("down:Left:Some((200, 1200))"));
        assert!(evs.iter().any(|e| e.starts_with("move:")));
        assert!(evs.contains(&"up:Left:Some((200, 400))".to_string()));
        assert_eq!(evs.last().map(String::as_str), Some("akey:Back"));
    }
}
