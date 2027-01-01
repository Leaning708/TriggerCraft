import 'package:triggercraft/ffi/native_bridge.dart';
import 'package:triggercraft/main.dart';
import 'package:triggercraft/models/app_settings.dart';
import 'package:triggercraft/models/device_target.dart';
import 'package:triggercraft/models/engine_snapshot.dart';
import 'package:triggercraft/models/macro_script.dart';
import 'package:triggercraft/models/quick_click_config.dart';
import 'package:triggercraft/services/font_list_service.dart';
import 'package:triggercraft/state/app_store.dart';
import 'package:triggercraft/widgets/phone_viewport.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('QuickClickConfig JSON round-trip (mouse and keyboard combo)', () {
    const mouseCfg = QuickClickConfig(
      name: '固定左键',
      action: TriggerAction.mouse(
        button: MouseButtonType.right,
        clickType: ClickTypeMode.doubleClick,
        position: ClickPosition.fixed(x: 1200, y: 650, jitterPx: 4),
      ),
      timing: TimingConfig(
        intervalMs: 220,
        jitterMs: 30,
        holdDurationMs: 40,
        holdJitterMs: 10,
      ),
      stopCondition: StopCondition.count(25),
    );
    final decodedMouse = QuickClickConfig.fromJson(mouseCfg.toJson());
    expect(decodedMouse.name, '固定左键');
    expect(decodedMouse.action.isMouse, true);
    expect(decodedMouse.action.button, MouseButtonType.right);
    expect(decodedMouse.action.clickType, ClickTypeMode.doubleClick);
    expect(decodedMouse.action.position.isFixed, true);
    expect(decodedMouse.action.position.x, 1200);
    expect(decodedMouse.action.position.y, 650);
    expect(decodedMouse.action.position.jitterPx, 4);
    expect(decodedMouse.stopCondition.type, StopConditionType.count);
    expect(decodedMouse.stopCondition.maxCount, 25);

    const keyCfg = QuickClickConfig(
      name: '技能组合',
      action: TriggerAction.keyboard(
        modifiers: ['LeftCtrl', 'LeftShift'],
        key: 'E',
        pressMode: KeyPressModeType.tap,
      ),
      stopCondition: StopCondition.duration(90),
    );
    final decodedKey = QuickClickConfig.fromJson(keyCfg.toJson());
    expect(decodedKey.action.isMouse, false);
    expect(decodedKey.action.modifiers, ['LeftCtrl', 'LeftShift']);
    expect(decodedKey.action.key, 'E');
    expect(decodedKey.stopCondition.type, StopConditionType.duration);
    expect(decodedKey.stopCondition.maxSeconds, 90);
  });

  test('MacroScript and EngineSnapshot JSON round-trip', () {
    const script = MacroScript(
      id: 'm_test',
      name: '测试宏',
      createdAtMs: 1000,
      updatedAtMs: 2000,
      steps: [
        MacroStep.keyDown('LeftShift'),
        MacroStep.delay(50),
        MacroStep.mouseDown(button: 'Left', x: 500, y: 300),
        MacroStep.delay(40),
        MacroStep.mouseUp(button: 'Left', x: 500, y: 300),
        MacroStep.keyUp('LeftShift'),
      ],
      playback: PlaybackOptions(
        speed: 1.5,
        loopMode: StopCondition.count(3),
        humanize: true,
        delayJitterPercent: 12,
        coordJitterPx: 3,
      ),
    );
    final decoded = MacroScript.fromJson(script.toJson());
    expect(decoded.id, 'm_test');
    expect(decoded.steps.length, 6);
    expect(decoded.totalDelayMs, 90);
    expect(decoded.playback.speed, 1.5);
    expect(decoded.playback.loopMode.maxCount, 3);

    final snap = EngineSnapshot.fromJson({
      'status': 'MacroRecording',
      'active_mode': 'MacroPlayer',
      'active_task_name': '宏录制中',
      'action_count': 42,
      'loop_count': 2,
      'elapsed_ms': 1500,
      'recorded_event_count': 17,
      'has_recorded_macro': true,
      'sound_enabled': true,
      'is_elevated': true,
    });
    expect(snap.status, EngineStatus.macroRecording);
    expect(snap.activeMode, ActiveMode.macroPlayer);
    expect(snap.recordedEventCount, 17);
    expect(snap.hasRecordedMacro, true);
    expect(snap.isElevated, true);
  });

  testWidgets('AppShell renders all 4 tabs cleanly without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();
    expect(find.text('快捷连点'), findsWidgets);
    expect(find.text('鼠标连点'), findsOneWidget);

    await tester.tap(find.text('宏录制'));
    await tester.pump();
    expect(find.text('宏脚本库'), findsOneWidget);

    await tester.tap(find.text('实时监控'));
    await tester.pump();
    expect(find.text('执行轨迹追踪'), findsOneWidget);
    expect(find.text('上次执行'), findsOneWidget);
    expect(find.text('▶ 当前执行'), findsOneWidget);
    expect(find.text('即将执行'), findsOneWidget);
    expect(find.textContaining('鼠标穿透'), findsOneWidget);

    await tester.tap(find.text('多点脚本'));
    await tester.pump();
    expect(find.text('多点与高级脚本（预留模块）'), findsOneWidget);

    await tester.tap(find.text('全局设置'));
    await tester.pump();
    expect(find.text('全局热键设置（RegisterHotKey 零钩子）'), findsOneWidget);
    expect(find.text('界面字体'), findsOneWidget);
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
  });

  test('AppSettings fontFamily round-trip and clear to null', () {
    const s1 = AppSettings(fontFamily: 'Microsoft YaHei UI');
    final decoded = AppSettings.fromJson(s1.toJson());
    expect(decoded.fontFamily, 'Microsoft YaHei UI');

    final cleared = decoded.copyWith(fontFamily: null);
    expect(cleared.fontFamily, isNull);
    expect(AppSettings.fromJson(cleared.toJson()).fontFamily, isNull);
  });

  testWidgets('Settings font picker dialog searches and selects font',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
      fontService: FontListService(
        loader: () async => ['Microsoft YaHei UI', 'Consolas', 'Segoe UI'],
      ),
    );
    addTearDown(store.dispose);

    store.setNavIndex(4);
    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.text('系统默认（微软雅黑 UI）'));
    await tester.pumpAndSettle();
    expect(find.text('选择界面字体'), findsOneWidget);
    expect(find.text('Consolas'), findsOneWidget);

    await tester.tap(find.text('Consolas'));
    await tester.pumpAndSettle();
    expect(store.settings.fontFamily, 'Consolas');
  });

  test('HudConfig and telemetry EngineSnapshot JSON round-trip', () {
    const cfg = HudConfig(
      enabled: true,
      clickThrough: false,
      opacity: 0.75,
      anchor: HudAnchor.bottomLeft,
    );
    final decoded = HudConfig.fromJson(cfg.toJson());
    expect(decoded.enabled, true);
    expect(decoded.clickThrough, false);
    expect(decoded.opacity, 0.75);
    expect(decoded.anchor, HudAnchor.bottomLeft);

    final snap = EngineSnapshot.fromJson({
      'status': 'MacroPlaying',
      'active_mode': 'MacroPlayer',
      'active_task_name': '宏: 测试',
      'action_count': 5,
      'loop_count': 1,
      'elapsed_ms': 2500,
      'recorded_event_count': 0,
      'has_recorded_macro': false,
      'sound_enabled': true,
      'is_elevated': false,
      'prev_action': '键盘单击 [E] (35ms)',
      'current_action': '等待 150ms',
      'next_action': '鼠标单击 左键 (35ms)',
      'current_step_index': 1,
      'total_steps': 3,
      'target_count': 5,
      'actions_per_sec': 2.5,
      'last_interval_ms': 152,
      'last_hold_ms': 36,
      'recent_intervals_ms': [148, 152],
      'pressed_inputs': ['Shift'],
      'logs': [
        {
          'id': 1,
          'timestamp_ms': 1700000000000,
          'level': 'Action',
          'message': '步骤 1/3: 键盘单击 [E]',
        }
      ],
    });
    expect(snap.prevAction, '键盘单击 [E] (35ms)');
    expect(snap.currentAction, '等待 150ms');
    expect(snap.nextAction, '鼠标单击 左键 (35ms)');
    expect(snap.actionsPerSec, 2.5);
    expect(snap.recentIntervalsMs, [148, 152]);
    expect(snap.pressedInputs, ['Shift']);
    expect(snap.logs.length, 1);
  });

  test('MacroStep high-level click/tap round-trip and renamed labels', () {
    final steps = [
      const MacroStep.mouseClick(button: 'Left', x: 100, y: 200, pressMs: 42),
      const MacroStep.mouseDoubleClick(button: 'Right', pressMs: 30, gapMs: 80),
      const MacroStep.keyTap('E', pressMs: 50),
      const MacroStep.keyDoubleTap('Space', pressMs: 35, gapMs: 65),
      const MacroStep.keyDown('LeftShift'),
      const MacroStep.keyUp('LeftShift'),
    ];
    final decoded = steps.map((s) => MacroStep.fromJson(s.toJson())).toList();
    expect(decoded[0].type, MacroStepType.mouseClick);
    expect(decoded[0].pressMs, 42);
    expect(decoded[1].type, MacroStepType.mouseDoubleClick);
    expect(decoded[1].gapMs, 80);
    expect(decoded[2].type, MacroStepType.keyTap);
    expect(decoded[2].pressMs, 50);
    expect(decoded[3].type, MacroStepType.keyDoubleTap);
    expect(decoded[3].gapMs, 65);
    expect(decoded[4].describe(), contains('键盘按下'));
    expect(decoded[5].describe(), contains('键盘抬起'));

    final script = MacroScript(
      id: 'm_total',
      name: '总时长计算',
      createdAtMs: 0,
      updatedAtMs: 0,
      steps: decoded,
    );
    // 42 + (2*30+80) + 50 + (2*35+65) = 42 + 140 + 50 + 135 = 367
    expect(script.totalDelayMs, 367);
  });

  testWidgets('MacroStudio supports reorderable list and icon step dropdown',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('测试宏');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.mouseClick(button: 'Left', pressMs: 35),
          MacroStep.mouseDoubleClick(button: 'Right', pressMs: 30, gapMs: 75),
          MacroStep.keyTap('E', pressMs: 40),
          MacroStep.keyDoubleTap('Space', pressMs: 30, gapMs: 60),
          MacroStep.keyDown('LeftCtrl'),
          MacroStep.keyUp('LeftCtrl'),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    expect(find.byType(ReorderableListView), findsOneWidget);
    expect(find.textContaining('鼠标单击 左键'), findsOneWidget);
    expect(find.textContaining('鼠标双击 右键'), findsOneWidget);
    expect(find.textContaining('键盘单击 [E]'), findsOneWidget);
    expect(find.textContaining('键盘双击 [Space]'), findsOneWidget);
    expect(find.textContaining('键盘按下 [Ctrl]'), findsOneWidget);
    expect(find.textContaining('键盘抬起 [Ctrl]'), findsOneWidget);

    await tester.tap(find.text('插入步骤'));
    await tester.pumpAndSettle();

    // Open the step type dropdown inside the dialog
    await tester.tap(find.text('鼠标单击 (MouseClick)').last);
    await tester.pumpAndSettle();

    expect(find.text('鼠标双击 (MouseDoubleClick)'), findsWidgets);
    expect(find.text('键盘单击 (KeyTap)'), findsWidgets);
    expect(find.text('键盘双击 (KeyDoubleTap)'), findsWidgets);
    expect(find.text('键盘按下 (KeyDown)'), findsWidgets);
    expect(find.text('键盘抬起 (KeyUp)'), findsWidgets);
    expect(find.text('点击文字 (ClickText)'), findsWidgets);
    expect(find.text('点击图片 (ClickImage)'), findsWidgets);
    expect(find.text('条件分支 (IF / ELSE IF / ELSE)'), findsWidgets);
    expect(find.text('标记点 (Label)'), findsWidgets);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('跳转 (Goto)'), findsWidgets);
  });

  test('MacroStep multi-branch conditional, ClickText/Image, Label/Goto JSON round-trip', () {
    const multiCond = MacroStep.conditional(
      branches: [
        ConditionBranch(
          conditions: [
            BranchCondition.text(
              text: '点击继续',
              region: ScreenRect(x: 100, y: 200, width: 400, height: 150),
            ),
          ],
          steps: [
            MacroStep.keyTap('E', pressMs: 35),
            MacroStep.clickText(offsetX: 12, offsetY: -4),
          ],
          flow: BranchFlowAction.continueNext,
        ),
        ConditionBranch(
          conditions: [
            BranchCondition.image(
              templatePath: r'C:\templates\btn_ok.png',
              threshold: 0.90,
            ),
          ],
          steps: [
            MacroStep.clickImage(doubleClick: true),
          ],
          flow: BranchFlowAction.restartLoop,
        ),
      ],
      timeoutMs: 8000,
      pollIntervalMs: 300,
      elseSteps: [
        MacroStep.gotoStep(targetLabel: '循环起点', maxJumps: 3),
      ],
      elseFlow: BranchFlowAction.continueNext,
    );
    final decoded = MacroStep.fromJson(multiCond.toJson());
    expect(decoded.type, MacroStepType.conditional);
    expect(decoded.branches.length, 2);
    expect(decoded.branches[0].condition.type, BranchConditionType.text);
    expect(decoded.branches[0].condition.text, '点击继续');
    expect(decoded.branches[0].steps[1].type, MacroStepType.clickText);
    expect(decoded.branches[0].steps[1].offsetX, 12);
    expect(decoded.branches[0].steps[1].offsetY, -4);
    expect(decoded.branches[1].condition.type, BranchConditionType.image);
    expect(decoded.branches[1].condition.threshold, closeTo(0.90, 0.001));
    expect(decoded.branches[1].steps[0].type, MacroStepType.clickImage);
    expect(decoded.branches[1].steps[0].doubleClick, true);
    expect(decoded.branches[1].flow, BranchFlowAction.restartLoop);
    expect(decoded.elseSteps[0].type, MacroStepType.gotoStep);
    expect(decoded.elseSteps[0].targetLabel, '循环起点');
    expect(decoded.elseSteps[0].maxJumps, 3);

    const script = MacroScript(
      id: 'm_lbl',
      name: '标签测试',
      createdAtMs: 0,
      updatedAtMs: 0,
      steps: [
        MacroStep.label('循环起点'),
        multiCond,
        MacroStep.label('结束'),
        MacroStep.label('循环起点'), // duplicate should be deduplicated
      ],
    );
    expect(script.collectLabelNames(), ['循环起点', '结束']);

    const pb = PlaybackOptions(mouseMoveProfile: MouseMoveProfile.gentle);
    final pbDecoded = PlaybackOptions.fromJson(pb.toJson());
    expect(pbDecoded.mouseMoveProfile, MouseMoveProfile.gentle);
  });

  testWidgets('MacroStudio renders multi-branch IF / ELSE IF / ELSE card cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('多分支测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.label('起点'),
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '跳过')],
                steps: [MacroStep.clickText()],
              ),
              ConditionBranch(
                conditions: [BranchCondition.image(templatePath: r'C:\tpl\ok.png')],
                steps: [MacroStep.clickImage()],
              ),
            ],
            elseSteps: [MacroStep.gotoStep(targetLabel: '起点', maxJumps: 5)],
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    expect(find.text('标记点「起点」'), findsOneWidget);
    expect(find.text('IF'), findsOneWidget);
    expect(find.text('ELSE IF #2'), findsOneWidget);
    expect(find.text('ELSE'), findsOneWidget);
    expect(find.textContaining('点击文字 「未设置」'), findsOneWidget);
    expect(find.textContaining('点击图片 「未设置」'), findsOneWidget);
    expect(find.textContaining('跳转到「起点」(限 5 次)'), findsOneWidget);
  });

  testWidgets('Clicking IF branch row edits condition and flow while preserving child steps',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('分支编辑测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '旧条件')],
                steps: [MacroStep.keyTap('E', pressMs: 35)],
                flow: BranchFlowAction.continueNext,
              ),
            ],
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    // Tap the branch condition bar directly
    await tester.tap(find.textContaining('旧条件'));
    await tester.pumpAndSettle();

    expect(find.text('编辑 IF 分支'), findsOneWidget);
    final textField = find.widgetWithText(TextField, '旧条件');
    expect(textField, findsOneWidget);
    await tester.enterText(textField, '新条件');

    await tester.tap(find.text('继续下一步').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('停止整个宏').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final updated = store.selectedMacro!.steps.first;
    expect(updated.branches.length, 1);
    expect(updated.branches.first.condition.text, '新条件');
    expect(updated.branches.first.flow, BranchFlowAction.stopMacro);
    expect(updated.branches.first.steps.length, 1);
    expect(updated.branches.first.steps.first.type, MacroStepType.keyTap);
    expect(updated.branches.first.steps.first.key, 'E');
  });

  testWidgets('Conditional header editor edits all branches, adds ELSE IF, and preserves children',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('完整条件编辑');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '分支一文字')],
                steps: [MacroStep.keyTap('A', pressMs: 30)],
                flow: BranchFlowAction.continueNext,
              ),
              ConditionBranch(
                conditions: [BranchCondition.text(text: '分支二文字')],
                steps: [MacroStep.keyTap('B', pressMs: 40)],
                flow: BranchFlowAction.restartLoop,
              ),
            ],
            timeoutMs: 10000,
            pollIntervalMs: 250,
            elseSteps: [MacroStep.delay(500)],
            elseFlow: BranchFlowAction.continueNext,
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    await tester.tap(find.byTooltip('编辑条件分支'));
    await tester.pumpAndSettle();

    expect(find.text('编辑条件分支 #1'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'IF'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'ELSE IF #2'), findsOneWidget);

    // Edit IF branch text
    await tester.enterText(find.widgetWithText(TextField, '分支一文字'), '分支一已改');

    // Switch to ELSE IF #2 and verify its own condition and flow are shown
    await tester.tap(find.widgetWithText(ChoiceChip, 'ELSE IF #2'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, '分支二文字'), findsOneWidget);
    expect(find.text('重跑本轮循环'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '分支二文字'), '分支二已改');

    // Add ELSE IF #3
    await tester.tap(find.text('新增 ELSE IF'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'ELSE IF #3'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '目标文字（支持中英文，忽略空格）'),
      '分支三新增',
    );

    // Update timeout
    await tester.enterText(find.widgetWithText(TextField, '10000'), '15000');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final updated = store.selectedMacro!.steps.first;
    expect(updated.branches.length, 3);
    expect(updated.branches[0].condition.text, '分支一已改');
    expect(updated.branches[0].steps.single.key, 'A');
    expect(updated.branches[0].flow, BranchFlowAction.continueNext);
    expect(updated.branches[1].condition.text, '分支二已改');
    expect(updated.branches[1].steps.single.key, 'B');
    expect(updated.branches[1].flow, BranchFlowAction.restartLoop);
    expect(updated.branches[2].condition.text, '分支三新增');
    expect(updated.branches[2].steps, isEmpty);
    expect(updated.timeoutMs, 15000);
    expect(updated.elseSteps.single.type, MacroStepType.delay);
    expect(updated.elseSteps.single.ms, 500);
  });

  testWidgets('Converting an existing mouseClick step to conditional creates IF branch',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('步骤类型转换');

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();

    // Switch step type dropdown from MouseClick to Conditional
    await tester.tap(find.text('鼠标单击 (MouseClick)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('条件分支 (IF / ELSE IF / ELSE)').last);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ChoiceChip, 'IF'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '目标文字（支持中英文，忽略空格）'),
      '确认按钮',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final updated = store.selectedMacro!.steps.first;
    expect(updated.type, MacroStepType.conditional);
    expect(updated.branches.length, 1);
    expect(updated.branches.first.condition.text, '确认按钮');
  });

  testWidgets('Clicking ELSE edit button updates timeout and elseFlow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('ELSE 编辑测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '目标')],
              ),
            ],
            timeoutMs: 10000,
            pollIntervalMs: 250,
            elseFlow: BranchFlowAction.continueNext,
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    // Option A removes redundant '编辑' text buttons on IF/ELSE rows; tap ELSE row directly
    expect(find.text('编辑'), findsNothing);
    await tester.tap(find.textContaining('全部超时未命中'));
    await tester.pumpAndSettle();

    expect(find.text('编辑超时 (ELSE) 设置'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '10000'), '6000');
    await tester.enterText(find.widgetWithText(TextField, '250'), '100');
    await tester.tap(find.text('继续下一步').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重跑本轮循环').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final updated = store.selectedMacro!.steps.first;
    expect(updated.timeoutMs, 6000);
    expect(updated.pollIntervalMs, 100);
    expect(updated.elseFlow, BranchFlowAction.restartLoop);
  });

  testWidgets('Nested multi-branch conditional renders cleanly at 1020x700',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1020, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('窄屏嵌套测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '外层条件一很长的描述文本')],
                steps: [
                  MacroStep.conditional(
                    branches: [
                      ConditionBranch(
                        conditions: [BranchCondition.text(text: '内层 IF 条件')],
                        steps: [MacroStep.clickText()],
                      ),
                      ConditionBranch(
                        conditions: [BranchCondition.image(templatePath: r'C:\tpl\btn_confirm.png')],
                        steps: [MacroStep.clickImage()],
                      ),
                    ],
                  ),
                ],
              ),
              ConditionBranch(
                conditions: [BranchCondition.text(text: '外层条件二')],
                steps: [MacroStep.keyTap('Space', pressMs: 35)],
              ),
            ],
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('IF'), findsNWidgets(2));
    expect(find.text('ELSE IF #2'), findsNWidgets(2));
  });

  test('ConditionBranch legacy singular JSON and multi-condition AND/OR round-trip', () {
    final legacy = ConditionBranch.fromJson({
      'condition': {'type': 'text', 'text': '旧版文字', 'region': null},
      'steps': [],
      'flow': 'continue',
    });
    expect(legacy.conditions.length, 1);
    expect(legacy.conditions.first.text, '旧版文字');
    expect(legacy.matchMode, BranchMatchMode.any);

    const multiAll = ConditionBranch(
      conditions: [
        BranchCondition.text(text: '跳过'),
        BranchCondition.text(text: '点击屏幕继续'),
      ],
      matchMode: BranchMatchMode.all,
      steps: [MacroStep.clickText()],
      flow: BranchFlowAction.continueNext,
    );
    final decoded = ConditionBranch.fromJson(multiAll.toJson());
    expect(decoded.conditions.length, 2);
    expect(decoded.conditions[0].text, '跳过');
    expect(decoded.conditions[1].text, '点击屏幕继续');
    expect(decoded.matchMode, BranchMatchMode.all);
    expect(decoded.describeConditions(), '文字「跳过」(全屏) 且 文字「点击屏幕继续」(全屏)');
  });

  testWidgets('Branch editor adds/deletes multiple conditions and switches OR/AND',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('多条件编辑测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.conditional(
            branches: [
              ConditionBranch(
                conditions: [BranchCondition.text(text: '跳过')],
                steps: [MacroStep.keyTap('E', pressMs: 35)],
              ),
            ],
          ),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    // Open branch editor by tapping IF row
    await tester.tap(find.textContaining('跳过'));
    await tester.pumpAndSettle();

    expect(find.text('添加条件'), findsOneWidget);
    await tester.tap(find.text('添加条件'));
    await tester.pumpAndSettle();

    // Match mode chips appear with OR selected by default
    expect(find.widgetWithText(ChoiceChip, '任一满足 (OR)'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '全部满足 (AND)'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '任一满足 (OR)')).selected,
      isTrue,
    );

    await tester.enterText(
      find.widgetWithText(TextField, '目标文字（支持中英文，忽略空格）'),
      '点击屏幕继续',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final savedOr = store.selectedMacro!.steps.first.branches.first;
    expect(savedOr.conditions.length, 2);
    expect(savedOr.matchMode, BranchMatchMode.any);
    expect(savedOr.conditions[0].text, '跳过');
    expect(savedOr.conditions[1].text, '点击屏幕继续');
    expect(savedOr.steps.single.key, 'E');
    expect(find.text('任一'), findsOneWidget);
    expect(
      find.textContaining('文字「跳过」(全屏) 或 文字「点击屏幕继续」(全屏)'),
      findsOneWidget,
    );

    // Reopen via header editor, switch to AND, add 3rd condition then delete it
    await tester.tap(find.byTooltip('编辑条件分支'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, '全部满足 (AND)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加条件'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '条件3'), findsOneWidget);

    await tester.tap(find.text('删除此条件'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '条件3'), findsNothing);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final savedAnd = store.selectedMacro!.steps.first.branches.first;
    expect(savedAnd.conditions.length, 2);
    expect(savedAnd.matchMode, BranchMatchMode.all);
    expect(find.text('全部'), findsOneWidget);
    expect(
      find.textContaining('文字「跳过」(全屏) 且 文字「点击屏幕继续」(全屏)'),
      findsOneWidget,
    );
  });

  test('ClickJitterConfig and extended PlaybackOptions round-trip and legacy defaults', () {
    final oldPb = PlaybackOptions.fromJson({'speed': 1.25});
    expect(oldPb.visionClickRatio, 60);
    expect(oldPb.visionMaxJitterPx, 0);
    expect(oldPb.showVisualOverlay, false);

    const customPb = PlaybackOptions(
      speed: 1.5,
      delayJitterPercent: 15,
      coordJitterPx: 10,
      visionClickRatio: 40,
      visionMaxJitterPx: 14,
      showVisualOverlay: true,
    );
    final pbDecoded = PlaybackOptions.fromJson(customPb.toJson());
    expect(pbDecoded.coordJitterPx, 10);
    expect(pbDecoded.visionClickRatio, 40);
    expect(pbDecoded.visionMaxJitterPx, 14);
    expect(pbDecoded.showVisualOverlay, true);

    const clickStep = MacroStep.clickText(
      text: '确认',
      jitter: ClickJitterConfig.rectRatio(ratioX: 70, ratioY: 30, maxPx: 16),
    );
    final decodedStep = MacroStep.fromJson(clickStep.toJson());
    expect(decodedStep.jitter, isNotNull);
    expect(decodedStep.jitter!.mode, ClickJitterMode.rectRatio);
    expect(decodedStep.jitter!.ratioX, 70);
    expect(decodedStep.jitter!.ratioY, 30);
    expect(decodedStep.jitter!.maxPx, 16);
    expect(decodedStep.describe(), contains('框内 70%×30% ≤16px'));

    final exactStep = MacroStep.fromJson(
      const MacroStep.mouseClick(
        button: 'Left',
        x: 300,
        y: 400,
        jitter: ClickJitterConfig.exact(),
      ).toJson(),
    );
    expect(exactStep.jitter!.mode, ClickJitterMode.exact);
    expect(exactStep.describe(), contains('精准点击'));

    final legacyClick = MacroStep.fromJson({
      'type': 'mouse_click',
      'button': 'Left',
      'x': 12,
      'y': 34,
    });
    expect(legacyClick.jitter, isNull);
  });

  testWidgets('Macro humanize dialog, overlay chip, step jitter override & preview work',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bridge = StubEngineBridge();
    final store = AppStore(bridge: bridge, enablePersistence: false);
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('抖动配置测试');
    store.updateSelectedMacro(
      store.selectedMacro!.copyWith(
        steps: const [
          MacroStep.mouseClick(button: 'Left', x: 500, y: 300, pressMs: 35),
          MacroStep.clickText(text: '确认'),
        ],
      ),
    );

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    // Toggle overlay chip
    await tester.tap(find.text('屏幕标记'));
    await tester.pump();
    expect(store.selectedMacro!.playback.showVisualOverlay, true);

    // Open macro-level humanize settings dialog and set max px cap
    await tester.tap(find.text('拟人参数'));
    await tester.pumpAndSettle();
    expect(find.text('宏级拟人抖动参数'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '视觉框内最大抖动像素上限 (0 = 不限)'),
      '12',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.selectedMacro!.playback.visionMaxJitterPx, 12);

    // Edit step #1 (MouseClick) -> verify preview button & exact jitter override
    await tester.tap(find.byTooltip('编辑').first);
    await tester.pumpAndSettle();
    expect(find.text('点击抖动范围'), findsOneWidget);
    await tester.tap(find.text('精准点击'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('预览点击范围'));
    await tester.pumpAndSettle();
    expect(bridge.lastPreviewMarkers, isNotNull);
    expect(bridge.lastPreviewMarkers!.single['kind'], 'click_zone');
    expect(bridge.lastPreviewMarkers!.single['cx'], 500);
    expect(bridge.lastPreviewMarkers!.single['cy'], 300);
    expect(bridge.lastPreviewMarkers!.single['rx'], 0);
    expect(bridge.lastPreviewMarkers!.single['ry'], 0);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.selectedMacro!.steps.first.jitter?.mode, ClickJitterMode.exact);
    expect(find.textContaining('精准点击'), findsOneWidget);

    // Edit step #2 (ClickText) -> confirm "复用上次" UI is gone and rectRatio saves
    await tester.tap(find.byTooltip('编辑').at(1));
    await tester.pumpAndSettle();
    expect(find.text('复用上次识别文字'), findsNothing);
    expect(find.text('即时识别指定文字'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '识别框比例'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '识别框比例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.selectedMacro!.steps[1].jitter?.mode, ClickJitterMode.rectRatio);
    expect(find.textContaining('框内 60% ≤12px'), findsOneWidget);
  });

  test('MacroStep SystemPower JSON round-trip and descriptions', () {
    const cases = [
      (
        MacroStep.systemPower(
          powerAction: SystemPowerAction.shutdown,
          powerDelaySec: 10,
          powerForce: true,
        ),
        'shutdown',
        '系统电源：电脑关机（倒计时 10s · 强制关闭应用）',
      ),
      (
        MacroStep.systemPower(
          powerAction: SystemPowerAction.hibernate,
          powerDelaySec: 5,
          powerForce: false,
        ),
        'hibernate',
        '系统电源：电脑休眠（倒计时 5s）',
      ),
      (
        MacroStep.systemPower(
          powerAction: SystemPowerAction.sleep,
          powerDelaySec: 5,
          powerForce: false,
        ),
        'sleep',
        '系统电源：电脑睡眠（倒计时 5s）',
      ),
      (
        MacroStep.systemPower(
          powerAction: SystemPowerAction.lock,
          powerDelaySec: 0,
          powerForce: false,
        ),
        'lock',
        '系统电源：电脑锁定',
      ),
    ];

    for (final (step, wire, desc) in cases) {
      final json = step.toJson();
      expect(json['type'], 'system_power');
      expect(json['action'], wire);
      final decoded = MacroStep.fromJson(json);
      expect(decoded.type, MacroStepType.systemPower);
      expect(decoded.powerAction, step.powerAction);
      expect(decoded.powerDelaySec, step.powerDelaySec);
      expect(decoded.powerForce, step.powerForce);
      expect(decoded.describe(), desc);
    }
  });

  testWidgets('MacroStudio inserts and edits SystemPower step',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = AppStore(
      bridge: StubEngineBridge(),
      enablePersistence: false,
    );
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('电源步骤测试');
    store.updateSelectedMacro(store.selectedMacro!.copyWith(steps: const []));

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    await tester.tap(find.text('插入步骤'));
    await tester.pumpAndSettle();

    // Select SystemPower step type
    await tester.tap(find.byType(DropdownButtonFormField<MacroStepType>));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('系统电源 (关机 / 休眠 / 锁定)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统电源 (关机 / 休眠 / 锁定)').last);
    await tester.pumpAndSettle();

    expect(find.text('强制关闭未响应程序 (EWX_FORCE)'), findsOneWidget);
    await tester.tap(find.text('强制关闭未响应程序 (EWX_FORCE)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(store.selectedMacro!.steps.length, 1);
    final saved = store.selectedMacro!.steps.single;
    expect(saved.type, MacroStepType.systemPower);
    expect(saved.powerAction, SystemPowerAction.shutdown);
    expect(saved.powerDelaySec, 10);
    expect(saved.powerForce, true);
    expect(find.text('系统电源：电脑关机（倒计时 10s · 强制关闭应用）'), findsOneWidget);

    // Edit and switch to Lock (delay auto-updates to default 0, force cleared)
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<SystemPowerAction>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('电脑锁定').last);
    await tester.pumpAndSettle();
    expect(find.text('强制关闭未响应程序 (EWX_FORCE)'), findsNothing);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final edited = store.selectedMacro!.steps.single;
    expect(edited.powerAction, SystemPowerAction.lock);
    expect(edited.powerDelaySec, 0);
    expect(edited.powerForce, false);
    expect(find.text('系统电源：电脑锁定'), findsOneWidget);
  });

  test('Swipe, AndroidKey, DeviceStatus, and AppSettings ADB paths round-trip', () {
    const swipe = MacroStep.swipe(
      swipeX1: 100,
      swipeY1: 1800,
      swipeX2: 100,
      swipeY2: 500,
      swipeDurationMs: 280,
      jitter: ClickJitterConfig.exact(),
    );
    final swipeBack = MacroStep.fromJson(swipe.toJson());
    expect(swipeBack.type, MacroStepType.swipe);
    expect(swipeBack.swipeX1, 100);
    expect(swipeBack.swipeY1, 1800);
    expect(swipeBack.swipeY2, 500);
    expect(swipeBack.swipeDurationMs, 280);
    expect(swipeBack.describe(), '滑动屏幕 (100, 1800) → (100, 500) (280ms) · 精准点击');

    const akey = MacroStep.androidKey(androidKey: AndroidKeyCode.screenOff);
    final akeyBack = MacroStep.fromJson(akey.toJson());
    expect(akeyBack.type, MacroStepType.androidKey);
    expect(akeyBack.androidKey, AndroidKeyCode.screenOff);
    expect(akeyBack.describe(), '安卓按键：息屏挂机');

    const status = DeviceStatus(
      isAdb: true,
      serial: 'ABC123',
      deviceName: 'Xiaomi 14',
      connected: true,
      videoWidth: 1080,
      videoHeight: 2400,
      screenOff: true,
      frameSeq: 42,
    );
    final stBack = DeviceStatus.fromJson(status.toJson());
    expect(stBack.isAdb, true);
    expect(stBack.shortLabel, 'Xiaomi 14');
    expect(stBack.resolutionLabel, '1080×2400');
    expect(stBack.screenOff, true);

    const settings = AppSettings(
      adbPath: r'C:\tools\adb.exe',
      scrcpyServerPath: r'C:\tools\scrcpy-server',
      lastAdbAddr: '192.168.1.181:5555',
      lastAdbSerial: '192.168.1.181:5555',
      adbAutoReconnect: false,
      adbMaxSize: 720,
      adbMaxFps: 60,
      adbTurnScreenOff: true,
      savedAdbDevices: [
        SavedAdbDevice(addr: '192.168.1.181:5555', model: 'M2105K81AC'),
      ],
    );
    final sBack = AppSettings.fromJson(settings.toJson());
    expect(sBack.adbPath, r'C:\tools\adb.exe');
    expect(sBack.scrcpyServerPath, r'C:\tools\scrcpy-server');
    expect(sBack.lastAdbAddr, '192.168.1.181:5555');
    expect(sBack.adbAutoReconnect, false);
    expect(sBack.adbMaxSize, 720);
    expect(sBack.adbMaxFps, 60);
    expect(sBack.adbTurnScreenOff, true);
    expect(sBack.savedAdbDevices.single.addr, '192.168.1.181:5555');
    expect(sBack.savedAdbDevices.single.model, 'M2105K81AC');
  });

  testWidgets('Device manager connects mock ADB phone and docks viewport',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bridge = StubEngineBridge();
    final store = AppStore(bridge: bridge, enablePersistence: false);
    addTearDown(store.dispose);

    store.setNavIndex(1);
    store.createEmptyMacro('真机测试');
    store.updateSelectedMacro(store.selectedMacro!.copyWith(steps: const []));

    await tester.pumpWidget(TriggerCraftApp(store: store));
    await tester.pump();

    // Open device manager from title bar pill
    expect(find.text('本机'), findsOneWidget);
    await tester.tap(find.text('本机'));
    await tester.pumpAndSettle();

    expect(find.text('目标设备管理（本机 / ADB scrcpy 真机）'), findsOneWidget);
    expect(find.text('Pixel Test'), findsOneWidget);

    // Toggle Android 11+ wireless pairing panel and submit pairing code
    await tester.tap(find.text('Android 11+ 首次配对（配对码）'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '配对 IP:端口'), '192.168.1.181:37123');
    await tester.enterText(find.widgetWithText(TextField, '6 位配对码'), '654321');
    await tester.tap(find.text('执行配对'));
    await tester.pumpAndSettle();
    expect(bridge.stubAndroidEvents, contains('pair:192.168.1.181:37123:654321'));

    await tester.tap(find.text('固定 5555'));
    await tester.pumpAndSettle();

    expect(bridge.stubAndroidEvents, contains('tcpip5555:MOCK_PHONE_01'));
    expect(store.settings.lastAdbAddr, '192.168.1.181:5555');
    expect(store.settings.savedAdbDevices.single.addr, '192.168.1.181:5555');
    expect(store.isAdbTarget, true);
    expect(find.text('Pixel Test'), findsWidgets);
    expect(find.text('等待设备首帧画面...'), findsOneWidget);

    // Send Back key from docked phone toolbar
    await tester.tap(find.byTooltip('返回 (Back)'));
    await tester.pump();
    expect(bridge.stubAndroidEvents, contains('key:back'));

    // Drag resize handle to widen the docked phone pane
    final handle = find.byKey(const Key('phone_pane_resize_handle'));
    expect(handle, findsOneWidget);
    final beforeWidth = tester.getSize(find.byType(LivePhoneViewport)).width;
    await tester.drag(handle, const Offset(-120, 0));
    await tester.pumpAndSettle();
    final afterWidth = tester.getSize(find.byType(LivePhoneViewport)).width;
    expect(afterWidth, greaterThan(beforeWidth + 80));

    // Open expanded big-screen view and close it
    await tester.tap(find.byTooltip('大屏放大查看'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭放大视图'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭放大视图'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭放大视图'), findsNothing);

    // Insert AndroidKey step in MacroStudio
    await tester.tap(find.text('插入步骤'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<MacroStepType>));
    await tester.pumpAndSettle();
    final dropdownScrollable = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.text('安卓按键 / 息屏 (AndroidKey)'),
      120,
      scrollable: dropdownScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('安卓按键 / 息屏 (AndroidKey)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.selectedMacro!.steps.single.type, MacroStepType.androidKey);
    expect(find.text('安卓按键：返回 (Back)'), findsOneWidget);
  });
}
