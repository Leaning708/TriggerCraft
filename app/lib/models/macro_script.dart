import '../core/key_codes.dart';
import 'quick_click_config.dart';

class ScreenRect {
  final int x;
  final int y;
  final int width;
  final int height;

  const ScreenRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'width': width,
        'height': height,
      };

  factory ScreenRect.fromJson(Map<String, dynamic> json) => ScreenRect(
        x: (json['x'] as num?)?.toInt() ?? 0,
        y: (json['y'] as num?)?.toInt() ?? 0,
        width: (json['width'] as num?)?.toInt() ?? 100,
        height: (json['height'] as num?)?.toInt() ?? 100,
      );
}

enum MouseMoveProfile { off, fast, natural, gentle }

extension MouseMoveProfileExt on MouseMoveProfile {
  String get wire {
    switch (this) {
      case MouseMoveProfile.off:
        return 'off';
      case MouseMoveProfile.fast:
        return 'fast';
      case MouseMoveProfile.natural:
        return 'natural';
      case MouseMoveProfile.gentle:
        return 'gentle';
    }
  }

  String get label {
    switch (this) {
      case MouseMoveProfile.off:
        return '关闭';
      case MouseMoveProfile.fast:
        return '极速';
      case MouseMoveProfile.natural:
        return '自然';
      case MouseMoveProfile.gentle:
        return '柔和';
    }
  }

  static MouseMoveProfile fromWire(String? s) {
    switch (s) {
      case 'off':
        return MouseMoveProfile.off;
      case 'fast':
        return MouseMoveProfile.fast;
      case 'gentle':
        return MouseMoveProfile.gentle;
      default:
        return MouseMoveProfile.natural;
    }
  }
}

enum BranchFlowAction { continueNext, restartLoop, stopMacro }

extension BranchFlowActionExt on BranchFlowAction {
  String get wire {
    switch (this) {
      case BranchFlowAction.continueNext:
        return 'continue';
      case BranchFlowAction.restartLoop:
        return 'restart_loop';
      case BranchFlowAction.stopMacro:
        return 'stop_macro';
    }
  }

  String get label {
    switch (this) {
      case BranchFlowAction.continueNext:
        return '继续下一步';
      case BranchFlowAction.restartLoop:
        return '重跑本轮循环';
      case BranchFlowAction.stopMacro:
        return '停止整个宏';
    }
  }

  static BranchFlowAction fromWire(String? s) {
    switch (s) {
      case 'restart_loop':
        return BranchFlowAction.restartLoop;
      case 'stop_macro':
        return BranchFlowAction.stopMacro;
      default:
        return BranchFlowAction.continueNext;
    }
  }
}

enum BranchConditionType { text, image }

class BranchCondition {
  final BranchConditionType type;
  final String text;
  final String templatePath;
  final ScreenRect? region;
  final double threshold;

  const BranchCondition.text({
    required this.text,
    this.region,
  })  : type = BranchConditionType.text,
        templatePath = '',
        threshold = 0.85;

  const BranchCondition.image({
    required this.templatePath,
    this.region,
    this.threshold = 0.85,
  })  : type = BranchConditionType.image,
        text = '';

  String describe() {
    final area = region != null ? '区域 ${region!.width}×${region!.height}' : '全屏';
    if (type == BranchConditionType.image) {
      final parts = templatePath.split(RegExp(r'[\\/]'));
      final name = parts.isNotEmpty && parts.last.isNotEmpty ? parts.last : '未采集';
      final pct = (threshold * 100).round();
      return '图片「$name」($area · ≥$pct%)';
    }
    return '文字「$text」($area)';
  }

  Map<String, dynamic> toJson() {
    if (type == BranchConditionType.image) {
      return {
        'type': 'image',
        'template_path': templatePath,
        'region': region?.toJson(),
        'threshold': threshold,
      };
    }
    return {
      'type': 'text',
      'text': text,
      'region': region?.toJson(),
    };
  }

  factory BranchCondition.fromJson(Map<String, dynamic> json) {
    final rect = json['region'] is Map<String, dynamic>
        ? ScreenRect.fromJson(json['region'] as Map<String, dynamic>)
        : null;
    if (json['type'] == 'image') {
      return BranchCondition.image(
        templatePath: json['template_path']?.toString() ?? '',
        region: rect,
        threshold: (json['threshold'] as num?)?.toDouble() ?? 0.85,
      );
    }
    return BranchCondition.text(
      text: json['text']?.toString() ?? '',
      region: rect,
    );
  }
}

enum BranchMatchMode { any, all }

extension BranchMatchModeExt on BranchMatchMode {
  String get wire => this == BranchMatchMode.all ? 'all' : 'any';
  String get label => this == BranchMatchMode.all ? '全部满足 (AND)' : '任一满足 (OR)';
  String get badge => this == BranchMatchMode.all ? '全部' : '任一';
  String get connector => this == BranchMatchMode.all ? ' 且 ' : ' 或 ';

  static BranchMatchMode fromWire(String? s) =>
      s == 'all' ? BranchMatchMode.all : BranchMatchMode.any;
}

class ConditionBranch {
  final List<BranchCondition> conditions;
  final BranchMatchMode matchMode;
  final List<MacroStep> steps;
  final BranchFlowAction flow;

  const ConditionBranch({
    required this.conditions,
    this.matchMode = BranchMatchMode.any,
    this.steps = const [],
    this.flow = BranchFlowAction.continueNext,
  });

  BranchCondition get condition =>
      conditions.isNotEmpty ? conditions.first : const BranchCondition.text(text: '');

  String describeConditions() {
    if (conditions.isEmpty) return '未配置条件';
    if (conditions.length == 1) return conditions.first.describe();
    return conditions.map((c) => c.describe()).join(matchMode.connector);
  }

  ConditionBranch copyWith({
    List<BranchCondition>? conditions,
    BranchMatchMode? matchMode,
    List<MacroStep>? steps,
    BranchFlowAction? flow,
  }) {
    return ConditionBranch(
      conditions: conditions ?? this.conditions,
      matchMode: matchMode ?? this.matchMode,
      steps: steps ?? this.steps,
      flow: flow ?? this.flow,
    );
  }

  Map<String, dynamic> toJson() => {
        'conditions': conditions.map((e) => e.toJson()).toList(),
        'match_mode': matchMode.wire,
        'steps': steps.map((e) => e.toJson()).toList(),
        'flow': flow.wire,
      };

  factory ConditionBranch.fromJson(Map<String, dynamic> json) {
    final rawList = json['conditions'];
    final List<BranchCondition> conditions;
    if (rawList is List && rawList.isNotEmpty) {
      conditions = rawList
          .whereType<Map<String, dynamic>>()
          .map(BranchCondition.fromJson)
          .toList();
    } else if (json['condition'] is Map<String, dynamic>) {
      conditions = [BranchCondition.fromJson(json['condition'] as Map<String, dynamic>)];
    } else {
      conditions = const [BranchCondition.text(text: '')];
    }
    return ConditionBranch(
      conditions: conditions,
      matchMode: BranchMatchModeExt.fromWire(json['match_mode']?.toString()),
      steps: ((json['steps'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MacroStep.fromJson)
          .toList(),
      flow: BranchFlowActionExt.fromWire(json['flow']?.toString()),
    );
  }
}

enum ClickJitterMode { inherit, exact, radius, rectRatio }

extension ClickJitterModeExt on ClickJitterMode {
  String get wire {
    switch (this) {
      case ClickJitterMode.inherit:
        return 'inherit';
      case ClickJitterMode.exact:
        return 'exact';
      case ClickJitterMode.radius:
        return 'radius';
      case ClickJitterMode.rectRatio:
        return 'rect_ratio';
    }
  }

  String get label {
    switch (this) {
      case ClickJitterMode.inherit:
        return '跟随宏默认';
      case ClickJitterMode.exact:
        return '精准点击';
      case ClickJitterMode.radius:
        return '固定像素范围';
      case ClickJitterMode.rectRatio:
        return '识别框比例';
    }
  }
}

class ClickJitterConfig {
  final ClickJitterMode mode;
  final int radiusX;
  final int radiusY;
  final int ratioX;
  final int ratioY;
  final int maxPx;

  const ClickJitterConfig.inherit()
      : mode = ClickJitterMode.inherit,
        radiusX = 0,
        radiusY = 0,
        ratioX = 60,
        ratioY = 60,
        maxPx = 0;

  const ClickJitterConfig.exact()
      : mode = ClickJitterMode.exact,
        radiusX = 0,
        radiusY = 0,
        ratioX = 0,
        ratioY = 0,
        maxPx = 0;

  const ClickJitterConfig.radius({
    required this.radiusX,
    required this.radiusY,
  })  : mode = ClickJitterMode.radius,
        ratioX = 60,
        ratioY = 60,
        maxPx = 0;

  const ClickJitterConfig.rectRatio({
    required this.ratioX,
    required this.ratioY,
    this.maxPx = 0,
  })  : mode = ClickJitterMode.rectRatio,
        radiusX = 0,
        radiusY = 0;

  bool get isInherit => mode == ClickJitterMode.inherit;

  String describeTag() {
    switch (mode) {
      case ClickJitterMode.inherit:
        return '';
      case ClickJitterMode.exact:
        return ' · 精准点击';
      case ClickJitterMode.radius:
        return radiusX == radiusY
            ? ' · 抖动 ±${radiusX}px'
            : ' · 抖动 ±$radiusX×±${radiusY}px';
      case ClickJitterMode.rectRatio:
        final cap = maxPx > 0 ? ' ≤${maxPx}px' : '';
        return ratioX == ratioY
            ? ' · 框内 $ratioX%$cap'
            : ' · 框内 $ratioX%×$ratioY%$cap';
    }
  }

  /// Mirrors Rust `compute_point_click_zone` / `compute_vision_click_zone` so
  /// editor overlay previews match actual playback sampling 100%.
  ({int cx, int cy, int rx, int ry}) computePreviewZone({
    required int cx,
    required int cy,
    ScreenRect? rect,
    required PlaybackOptions playback,
    required bool isVision,
  }) {
    if (!playback.humanize) {
      return (cx: cx, cy: cy, rx: 0, ry: 0);
    }
    double calcRatioAxis(int dim, int ratio, int cap) {
      double v = dim > 2
          ? dim * ratio.clamp(0, 100) / 200.0
          : playback.coordJitterPx.toDouble();
      if (cap > 0 && v > cap) v = cap.toDouble();
      return v;
    }

    switch (mode) {
      case ClickJitterMode.exact:
        return (cx: cx, cy: cy, rx: 0, ry: 0);
      case ClickJitterMode.radius:
        return (cx: cx, cy: cy, rx: radiusX.clamp(0, 200), ry: radiusY.clamp(0, 200));
      case ClickJitterMode.rectRatio:
        if (isVision && rect != null) {
          return (
            cx: cx,
            cy: cy,
            rx: calcRatioAxis(rect.width, ratioX, maxPx).round(),
            ry: calcRatioAxis(rect.height, ratioY, maxPx).round(),
          );
        }
        final fallback = playback.coordJitterPx.clamp(0, 200);
        return (cx: cx, cy: cy, rx: fallback, ry: fallback);
      case ClickJitterMode.inherit:
        if (isVision && rect != null) {
          return (
            cx: cx,
            cy: cy,
            rx: calcRatioAxis(
              rect.width,
              playback.visionClickRatio,
              playback.visionMaxJitterPx,
            ).round(),
            ry: calcRatioAxis(
              rect.height,
              playback.visionClickRatio,
              playback.visionMaxJitterPx,
            ).round(),
          );
        }
        final fallback = playback.coordJitterPx.clamp(0, 200);
        return (cx: cx, cy: cy, rx: fallback, ry: fallback);
    }
  }

  Map<String, dynamic> toJson() {
    switch (mode) {
      case ClickJitterMode.inherit:
        return {'mode': 'inherit'};
      case ClickJitterMode.exact:
        return {'mode': 'exact'};
      case ClickJitterMode.radius:
        return {
          'mode': 'radius',
          'radius_x': radiusX.clamp(0, 200),
          'radius_y': radiusY.clamp(0, 200),
        };
      case ClickJitterMode.rectRatio:
        return {
          'mode': 'rect_ratio',
          'ratio_x': ratioX.clamp(0, 100),
          'ratio_y': ratioY.clamp(0, 100),
          'max_px': maxPx.clamp(0, 500),
        };
    }
  }

  static ClickJitterConfig? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    switch (raw['mode']?.toString()) {
      case 'exact':
        return const ClickJitterConfig.exact();
      case 'radius':
        return ClickJitterConfig.radius(
          radiusX: (raw['radius_x'] as num?)?.toInt().clamp(0, 200) ?? 0,
          radiusY: (raw['radius_y'] as num?)?.toInt().clamp(0, 200) ?? 0,
        );
      case 'rect_ratio':
        return ClickJitterConfig.rectRatio(
          ratioX: (raw['ratio_x'] as num?)?.toInt().clamp(0, 100) ?? 60,
          ratioY: (raw['ratio_y'] as num?)?.toInt().clamp(0, 100) ?? 60,
          maxPx: (raw['max_px'] as num?)?.toInt().clamp(0, 500) ?? 0,
        );
      case 'inherit':
      default:
        return null;
    }
  }
}

enum SystemPowerAction { shutdown, hibernate, sleep, lock }

extension SystemPowerActionExt on SystemPowerAction {
  String get wire {
    switch (this) {
      case SystemPowerAction.shutdown:
        return 'shutdown';
      case SystemPowerAction.hibernate:
        return 'hibernate';
      case SystemPowerAction.sleep:
        return 'sleep';
      case SystemPowerAction.lock:
        return 'lock';
    }
  }

  String get label {
    switch (this) {
      case SystemPowerAction.shutdown:
        return '电脑关机';
      case SystemPowerAction.hibernate:
        return '电脑休眠';
      case SystemPowerAction.sleep:
        return '电脑睡眠';
      case SystemPowerAction.lock:
        return '电脑锁定';
    }
  }

  String get shortDesc {
    switch (this) {
      case SystemPowerAction.shutdown:
        return '关闭系统并断电（S5），执行后自动停止宏回放';
      case SystemPowerAction.hibernate:
        return '保存当前状态到硬盘并断电（S4），需系统开启休眠功能';
      case SystemPowerAction.sleep:
        return '保存当前状态到内存并低功耗待机（S3），唤醒速度最快';
      case SystemPowerAction.lock:
        return '锁定当前桌面并返回锁屏界面，宏可继续执行后续步骤';
    }
  }

  int get defaultDelaySec {
    switch (this) {
      case SystemPowerAction.shutdown:
        return 10;
      case SystemPowerAction.hibernate:
      case SystemPowerAction.sleep:
        return 5;
      case SystemPowerAction.lock:
        return 0;
    }
  }

  static SystemPowerAction fromWire(String? s) {
    switch (s) {
      case 'hibernate':
        return SystemPowerAction.hibernate;
      case 'sleep':
        return SystemPowerAction.sleep;
      case 'lock':
        return SystemPowerAction.lock;
      default:
        return SystemPowerAction.shutdown;
    }
  }
}

enum AndroidKeyCode {
  back,
  home,
  appSwitch,
  power,
  volumeUp,
  volumeDown,
  screenOff,
  screenOn,
}

extension AndroidKeyCodeExt on AndroidKeyCode {
  String get wire {
    switch (this) {
      case AndroidKeyCode.back:
        return 'back';
      case AndroidKeyCode.home:
        return 'home';
      case AndroidKeyCode.appSwitch:
        return 'app_switch';
      case AndroidKeyCode.power:
        return 'power';
      case AndroidKeyCode.volumeUp:
        return 'volume_up';
      case AndroidKeyCode.volumeDown:
        return 'volume_down';
      case AndroidKeyCode.screenOff:
        return 'screen_off';
      case AndroidKeyCode.screenOn:
        return 'screen_on';
    }
  }

  String get label {
    switch (this) {
      case AndroidKeyCode.back:
        return '返回 (Back)';
      case AndroidKeyCode.home:
        return '主页 (Home)';
      case AndroidKeyCode.appSwitch:
        return '多任务 (Recent)';
      case AndroidKeyCode.power:
        return '电源键';
      case AndroidKeyCode.volumeUp:
        return '音量+';
      case AndroidKeyCode.volumeDown:
        return '音量-';
      case AndroidKeyCode.screenOff:
        return '息屏挂机';
      case AndroidKeyCode.screenOn:
        return '亮屏';
    }
  }

  static AndroidKeyCode fromWire(String? s) {
    return AndroidKeyCode.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => AndroidKeyCode.back,
    );
  }
}

enum MacroStepType {
  delay,
  mouseMove,
  mouseClick,
  mouseDoubleClick,
  mouseDown,
  mouseUp,
  mouseWheel,
  keyTap,
  keyDoubleTap,
  keyDown,
  keyUp,
  clickText,
  clickImage,
  conditional,
  label,
  gotoStep,
  systemPower,
  swipe,
  androidKey,
}

String _formatOffset(int ox, int oy) {
  if (ox == 0 && oy == 0) return '';
  final sx = ox >= 0 ? '+$ox' : '$ox';
  final sy = oy >= 0 ? '+$oy' : '$oy';
  return ' · 偏移 ($sx, $sy)';
}

class MacroStep {
  final MacroStepType type;
  final int ms;
  final int? x;
  final int? y;
  final String button;
  final int delta;
  final String key;
  final int pressMs;
  final int gapMs;
  // ClickText / ClickImage fields
  final String text;
  final String templatePath;
  final ScreenRect? region;
  final double threshold;
  final bool doubleClick;
  final int offsetX;
  final int offsetY;
  // Optional step-level click jitter override
  final ClickJitterConfig? jitter;
  // Conditional fields
  final List<ConditionBranch> branches;
  final int timeoutMs;
  final int pollIntervalMs;
  final List<MacroStep> elseSteps;
  final BranchFlowAction elseFlow;
  // Label / Goto fields
  final String labelName;
  final String targetLabel;
  final int maxJumps;
  // SystemPower fields
  final SystemPowerAction powerAction;
  final int powerDelaySec;
  final bool powerForce;
  // Swipe / AndroidKey fields
  final int swipeX1;
  final int swipeY1;
  final int swipeX2;
  final int swipeY2;
  final int swipeDurationMs;
  final AndroidKeyCode androidKey;

  const MacroStep.delay(this.ms)
      : type = MacroStepType.delay,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseMove(int px, int py, {this.jitter})
      : type = MacroStepType.mouseMove,
        ms = 0,
        x = px,
        y = py,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseClick({
    required this.button,
    this.x,
    this.y,
    this.pressMs = 35,
    this.jitter,
  })  : type = MacroStepType.mouseClick,
        ms = 0,
        delta = 0,
        key = 'Space',
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseDoubleClick({
    required this.button,
    this.x,
    this.y,
    this.pressMs = 35,
    this.gapMs = 70,
    this.jitter,
  })  : type = MacroStepType.mouseDoubleClick,
        ms = 0,
        delta = 0,
        key = 'Space',
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseDown({required this.button, this.x, this.y, this.jitter})
      : type = MacroStepType.mouseDown,
        ms = 0,
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseUp({required this.button, this.x, this.y, this.jitter})
      : type = MacroStepType.mouseUp,
        ms = 0,
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.mouseWheel(this.delta)
      : type = MacroStepType.mouseWheel,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.keyTap(this.key, {this.pressMs = 35})
      : type = MacroStepType.keyTap,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.keyDoubleTap(
    this.key, {
    this.pressMs = 35,
    this.gapMs = 70,
  })  : type = MacroStepType.keyDoubleTap,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.keyDown(this.key)
      : type = MacroStepType.keyDown,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.keyUp(this.key)
      : type = MacroStepType.keyUp,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.clickText({
    this.text = '',
    this.region,
    this.button = 'Left',
    this.doubleClick = false,
    this.pressMs = 35,
    this.gapMs = 70,
    this.offsetX = 0,
    this.offsetY = 0,
    this.jitter,
  })  : type = MacroStepType.clickText,
        ms = 0,
        x = null,
        y = null,
        delta = 0,
        key = 'Space',
        templatePath = '',
        threshold = 0.85,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.clickImage({
    this.templatePath = '',
    this.region,
    this.threshold = 0.85,
    this.button = 'Left',
    this.doubleClick = false,
    this.pressMs = 35,
    this.gapMs = 70,
    this.offsetX = 0,
    this.offsetY = 0,
    this.jitter,
  })  : type = MacroStepType.clickImage,
        ms = 0,
        x = null,
        y = null,
        delta = 0,
        key = 'Space',
        text = '',
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.conditional({
    required this.branches,
    this.timeoutMs = 10000,
    this.pollIntervalMs = 250,
    this.elseSteps = const [],
    this.elseFlow = BranchFlowAction.continueNext,
  })  : type = MacroStepType.conditional,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.label(this.labelName)
      : type = MacroStepType.label,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.gotoStep({
    required this.targetLabel,
    this.maxJumps = 0,
  })  : type = MacroStepType.gotoStep,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.systemPower({
    this.powerAction = SystemPowerAction.shutdown,
    this.powerDelaySec = 10,
    this.powerForce = false,
  })  : type = MacroStepType.systemPower,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300,
        androidKey = AndroidKeyCode.back;

  const MacroStep.swipe({
    required this.swipeX1,
    required this.swipeY1,
    required this.swipeX2,
    required this.swipeY2,
    this.swipeDurationMs = 300,
    this.jitter,
  })  : type = MacroStepType.swipe,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        androidKey = AndroidKeyCode.back;

  const MacroStep.androidKey({
    this.androidKey = AndroidKeyCode.back,
  })  : type = MacroStepType.androidKey,
        ms = 0,
        x = null,
        y = null,
        button = 'Left',
        delta = 0,
        key = 'Space',
        pressMs = 35,
        gapMs = 70,
        text = '',
        templatePath = '',
        region = null,
        threshold = 0.85,
        doubleClick = false,
        offsetX = 0,
        offsetY = 0,
        jitter = null,
        branches = const [],
        timeoutMs = 10000,
        pollIntervalMs = 250,
        elseSteps = const [],
        elseFlow = BranchFlowAction.continueNext,
        labelName = '',
        targetLabel = '',
        maxJumps = 0,
        powerAction = SystemPowerAction.lock,
        powerDelaySec = 0,
        powerForce = false,
        swipeX1 = 0,
        swipeY1 = 0,
        swipeX2 = 0,
        swipeY2 = 0,
        swipeDurationMs = 300;

  MacroStep copyWithConditional({
    List<ConditionBranch>? branches,
    int? timeoutMs,
    int? pollIntervalMs,
    List<MacroStep>? elseSteps,
    BranchFlowAction? elseFlow,
  }) {
    return MacroStep.conditional(
      branches: branches ?? this.branches,
      timeoutMs: timeoutMs ?? this.timeoutMs,
      pollIntervalMs: pollIntervalMs ?? this.pollIntervalMs,
      elseSteps: elseSteps ?? this.elseSteps,
      elseFlow: elseFlow ?? this.elseFlow,
    );
  }

  String describe() {
    switch (type) {
      case MacroStepType.delay:
        return '等待 $ms ms';
      case MacroStepType.mouseMove:
        return '移动鼠标到 ($x, $y)${jitter?.describeTag() ?? ''}';
      case MacroStepType.mouseClick:
        final coord = (x != null && y != null) ? ' @ ($x, $y)' : '';
        return '鼠标单击 ${mouseButtonLabel(button)}$coord (按压 ${pressMs}ms)${jitter?.describeTag() ?? ''}';
      case MacroStepType.mouseDoubleClick:
        final coord = (x != null && y != null) ? ' @ ($x, $y)' : '';
        return '鼠标双击 ${mouseButtonLabel(button)}$coord (按压 ${pressMs}ms · 间隔 ${gapMs}ms)${jitter?.describeTag() ?? ''}';
      case MacroStepType.mouseDown:
        final coord = (x != null && y != null) ? ' @ ($x, $y)' : '';
        return '鼠标按下 ${mouseButtonLabel(button)}$coord${jitter?.describeTag() ?? ''}';
      case MacroStepType.mouseUp:
        final coord = (x != null && y != null) ? ' @ ($x, $y)' : '';
        return '鼠标抬起 ${mouseButtonLabel(button)}$coord${jitter?.describeTag() ?? ''}';
      case MacroStepType.mouseWheel:
        final dir = delta >= 0 ? '向上' : '向下';
        return '滚轮$dir ($delta)';
      case MacroStepType.keyTap:
        return '键盘单击 [${KeyCatalog.labelOf(key)}] (按压 ${pressMs}ms)';
      case MacroStepType.keyDoubleTap:
        return '键盘双击 [${KeyCatalog.labelOf(key)}] (按压 ${pressMs}ms · 间隔 ${gapMs}ms)';
      case MacroStepType.keyDown:
        return '键盘按下 [${KeyCatalog.labelOf(key)}]';
      case MacroStepType.keyUp:
        return '键盘抬起 [${KeyCatalog.labelOf(key)}]';
      case MacroStepType.clickText:
        final target = text.trim().isEmpty ? '「未设置」' : '「$text」';
        final mode = doubleClick ? '双击' : '单击';
        return '点击文字 $target (${mouseButtonLabel(button)}$mode${_formatOffset(offsetX, offsetY)})${jitter?.describeTag() ?? ''}';
      case MacroStepType.clickImage:
        final String target;
        if (templatePath.trim().isEmpty) {
          target = '「未设置」';
        } else {
          final parts = templatePath.split(RegExp(r'[\\/]'));
          final name = parts.isNotEmpty && parts.last.isNotEmpty ? parts.last : templatePath;
          target = '「$name」';
        }
        final mode = doubleClick ? '双击' : '单击';
        return '点击图片 $target (${mouseButtonLabel(button)}$mode${_formatOffset(offsetX, offsetY)})${jitter?.describeTag() ?? ''}';
      case MacroStepType.conditional:
        final sec = (timeoutMs / 1000).toStringAsFixed(1);
        if (branches.length == 1) {
          return '条件[${branches.first.describeConditions()}] (超时 ${sec}s)';
        }
        return '多条件分支 (${branches.length}个分支 · 超时 ${sec}s)';
      case MacroStepType.label:
        return '标记点「$labelName」';
      case MacroStepType.gotoStep:
        return maxJumps > 0
            ? '跳转到「$targetLabel」(限 $maxJumps 次)'
            : '跳转到「$targetLabel」';
      case MacroStepType.systemPower:
        final details = <String>[
          if (powerDelaySec > 0) '倒计时 ${powerDelaySec}s',
          if (powerForce && powerAction == SystemPowerAction.shutdown) '强制关闭应用',
        ];
        return details.isEmpty
            ? '系统电源：${powerAction.label}'
            : '系统电源：${powerAction.label}（${details.join(' · ')}）';
      case MacroStepType.swipe:
        return '滑动屏幕 ($swipeX1, $swipeY1) → ($swipeX2, $swipeY2) (${swipeDurationMs}ms)${jitter?.describeTag() ?? ''}';
      case MacroStepType.androidKey:
        return '安卓按键：${androidKey.label}';
    }
  }

  Map<String, dynamic> toJson() {
    switch (type) {
      case MacroStepType.delay:
        return {'type': 'delay', 'ms': ms};
      case MacroStepType.mouseMove:
        return {
          'type': 'mouse_move',
          'x': x ?? 0,
          'y': y ?? 0,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.mouseClick:
        return {
          'type': 'mouse_click',
          'button': button,
          'x': x,
          'y': y,
          'press_ms': pressMs,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.mouseDoubleClick:
        return {
          'type': 'mouse_double_click',
          'button': button,
          'x': x,
          'y': y,
          'press_ms': pressMs,
          'gap_ms': gapMs,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.mouseDown:
        return {
          'type': 'mouse_down',
          'button': button,
          'x': x,
          'y': y,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.mouseUp:
        return {
          'type': 'mouse_up',
          'button': button,
          'x': x,
          'y': y,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.mouseWheel:
        return {'type': 'mouse_wheel', 'delta': delta};
      case MacroStepType.keyTap:
        return {'type': 'key_tap', 'key': key, 'press_ms': pressMs};
      case MacroStepType.keyDoubleTap:
        return {
          'type': 'key_double_tap',
          'key': key,
          'press_ms': pressMs,
          'gap_ms': gapMs,
        };
      case MacroStepType.keyDown:
        return {'type': 'key_down', 'key': key};
      case MacroStepType.keyUp:
        return {'type': 'key_up', 'key': key};
      case MacroStepType.clickText:
        return {
          'type': 'click_text',
          'text': text,
          'region': region?.toJson(),
          'button': button,
          'double_click': doubleClick,
          'press_ms': pressMs,
          'gap_ms': gapMs,
          'offset_x': offsetX,
          'offset_y': offsetY,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.clickImage:
        return {
          'type': 'click_image',
          'template_path': templatePath,
          'region': region?.toJson(),
          'threshold': threshold,
          'button': button,
          'double_click': doubleClick,
          'press_ms': pressMs,
          'gap_ms': gapMs,
          'offset_x': offsetX,
          'offset_y': offsetY,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.conditional:
        return {
          'type': 'conditional',
          'branches': branches.map((e) => e.toJson()).toList(),
          'timeout_ms': timeoutMs,
          'poll_interval_ms': pollIntervalMs,
          'else_steps': elseSteps.map((e) => e.toJson()).toList(),
          'else_flow': elseFlow.wire,
        };
      case MacroStepType.label:
        return {'type': 'label', 'name': labelName};
      case MacroStepType.gotoStep:
        return {
          'type': 'goto',
          'target_label': targetLabel,
          'max_jumps': maxJumps,
        };
      case MacroStepType.systemPower:
        return {
          'type': 'system_power',
          'action': powerAction.wire,
          'delay_sec': powerDelaySec,
          'force': powerForce,
        };
      case MacroStepType.swipe:
        return {
          'type': 'swipe',
          'x1': swipeX1,
          'y1': swipeY1,
          'x2': swipeX2,
          'y2': swipeY2,
          'duration_ms': swipeDurationMs,
          if (jitter != null && !jitter!.isInherit) 'jitter': jitter!.toJson(),
        };
      case MacroStepType.androidKey:
        return {
          'type': 'android_key',
          'key': androidKey.wire,
        };
    }
  }

  factory MacroStep.fromJson(Map<String, dynamic> json) {
    switch (json['type']) {
      case 'delay':
        return MacroStep.delay((json['ms'] as num?)?.toInt() ?? 100);
      case 'mouse_move':
        return MacroStep.mouseMove(
          (json['x'] as num?)?.toInt() ?? 0,
          (json['y'] as num?)?.toInt() ?? 0,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'mouse_click':
        return MacroStep.mouseClick(
          button: json['button']?.toString() ?? 'Left',
          x: (json['x'] as num?)?.toInt(),
          y: (json['y'] as num?)?.toInt(),
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'mouse_double_click':
        return MacroStep.mouseDoubleClick(
          button: json['button']?.toString() ?? 'Left',
          x: (json['x'] as num?)?.toInt(),
          y: (json['y'] as num?)?.toInt(),
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
          gapMs: (json['gap_ms'] as num?)?.toInt() ?? 70,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'mouse_down':
        return MacroStep.mouseDown(
          button: json['button']?.toString() ?? 'Left',
          x: (json['x'] as num?)?.toInt(),
          y: (json['y'] as num?)?.toInt(),
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'mouse_up':
        return MacroStep.mouseUp(
          button: json['button']?.toString() ?? 'Left',
          x: (json['x'] as num?)?.toInt(),
          y: (json['y'] as num?)?.toInt(),
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'mouse_wheel':
        return MacroStep.mouseWheel((json['delta'] as num?)?.toInt() ?? 120);
      case 'key_tap':
        return MacroStep.keyTap(
          json['key']?.toString() ?? 'Space',
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
        );
      case 'key_double_tap':
        return MacroStep.keyDoubleTap(
          json['key']?.toString() ?? 'Space',
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
          gapMs: (json['gap_ms'] as num?)?.toInt() ?? 70,
        );
      case 'key_down':
        return MacroStep.keyDown(json['key']?.toString() ?? 'Space');
      case 'key_up':
        return MacroStep.keyUp(json['key']?.toString() ?? 'Space');
      case 'click_text':
        return MacroStep.clickText(
          text: json['text']?.toString() ?? '',
          region: json['region'] is Map<String, dynamic>
              ? ScreenRect.fromJson(json['region'] as Map<String, dynamic>)
              : null,
          button: json['button']?.toString() ?? 'Left',
          doubleClick: json['double_click'] == true,
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
          gapMs: (json['gap_ms'] as num?)?.toInt() ?? 70,
          offsetX: (json['offset_x'] as num?)?.toInt() ?? 0,
          offsetY: (json['offset_y'] as num?)?.toInt() ?? 0,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'click_image':
        return MacroStep.clickImage(
          templatePath: json['template_path']?.toString() ?? '',
          region: json['region'] is Map<String, dynamic>
              ? ScreenRect.fromJson(json['region'] as Map<String, dynamic>)
              : null,
          threshold: (json['threshold'] as num?)?.toDouble() ?? 0.85,
          button: json['button']?.toString() ?? 'Left',
          doubleClick: json['double_click'] == true,
          pressMs: (json['press_ms'] as num?)?.toInt() ?? 35,
          gapMs: (json['gap_ms'] as num?)?.toInt() ?? 70,
          offsetX: (json['offset_x'] as num?)?.toInt() ?? 0,
          offsetY: (json['offset_y'] as num?)?.toInt() ?? 0,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'conditional':
        return MacroStep.conditional(
          branches: ((json['branches'] as List?) ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(ConditionBranch.fromJson)
              .toList(),
          timeoutMs: (json['timeout_ms'] as num?)?.toInt() ?? 10000,
          pollIntervalMs: (json['poll_interval_ms'] as num?)?.toInt() ?? 250,
          elseSteps: ((json['else_steps'] as List?) ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(MacroStep.fromJson)
              .toList(),
          elseFlow: BranchFlowActionExt.fromWire(json['else_flow']?.toString()),
        );
      case 'label':
        return MacroStep.label(json['name']?.toString() ?? '');
      case 'goto':
        return MacroStep.gotoStep(
          targetLabel: json['target_label']?.toString() ?? '',
          maxJumps: (json['max_jumps'] as num?)?.toInt() ?? 0,
        );
      case 'system_power':
        return MacroStep.systemPower(
          powerAction: SystemPowerActionExt.fromWire(json['action']?.toString()),
          powerDelaySec: (json['delay_sec'] as num?)?.toInt().clamp(0, 3600) ?? 0,
          powerForce: json['force'] == true,
        );
      case 'swipe':
        return MacroStep.swipe(
          swipeX1: (json['x1'] as num?)?.toInt() ?? 0,
          swipeY1: (json['y1'] as num?)?.toInt() ?? 0,
          swipeX2: (json['x2'] as num?)?.toInt() ?? 0,
          swipeY2: (json['y2'] as num?)?.toInt() ?? 0,
          swipeDurationMs: (json['duration_ms'] as num?)?.toInt().clamp(30, 10000) ?? 300,
          jitter: ClickJitterConfig.fromJson(json['jitter']),
        );
      case 'android_key':
        return MacroStep.androidKey(
          androidKey: AndroidKeyCodeExt.fromWire(json['key']?.toString()),
        );
      default:
        return const MacroStep.delay(100);
    }
  }
}

class RecordOptions {
  final bool recordMouseMove;
  final int moveThrottleMs;
  final int moveMinDistancePx;
  final bool recordMouseWheel;
  final bool recordKeyboard;
  final bool recordMouseClicks;

  const RecordOptions({
    this.recordMouseMove = false,
    this.moveThrottleMs = 25,
    this.moveMinDistancePx = 8,
    this.recordMouseWheel = true,
    this.recordKeyboard = true,
    this.recordMouseClicks = true,
  });

  RecordOptions copyWith({
    bool? recordMouseMove,
    int? moveThrottleMs,
    int? moveMinDistancePx,
    bool? recordMouseWheel,
    bool? recordKeyboard,
    bool? recordMouseClicks,
  }) {
    return RecordOptions(
      recordMouseMove: recordMouseMove ?? this.recordMouseMove,
      moveThrottleMs: (moveThrottleMs ?? this.moveThrottleMs).clamp(5, 1000),
      moveMinDistancePx: (moveMinDistancePx ?? this.moveMinDistancePx).clamp(1, 200),
      recordMouseWheel: recordMouseWheel ?? this.recordMouseWheel,
      recordKeyboard: recordKeyboard ?? this.recordKeyboard,
      recordMouseClicks: recordMouseClicks ?? this.recordMouseClicks,
    );
  }

  Map<String, dynamic> toJson() => {
        'record_mouse_move': recordMouseMove,
        'move_throttle_ms': moveThrottleMs,
        'move_min_distance_px': moveMinDistancePx,
        'record_mouse_wheel': recordMouseWheel,
        'record_keyboard': recordKeyboard,
        'record_mouse_clicks': recordMouseClicks,
      };

  factory RecordOptions.fromJson(Map<String, dynamic> json) => RecordOptions(
        recordMouseMove: json['record_mouse_move'] == true,
        moveThrottleMs: (json['move_throttle_ms'] as num?)?.toInt() ?? 25,
        moveMinDistancePx: (json['move_min_distance_px'] as num?)?.toInt() ?? 8,
        recordMouseWheel: json['record_mouse_wheel'] != false,
        recordKeyboard: json['record_keyboard'] != false,
        recordMouseClicks: json['record_mouse_clicks'] != false,
      );
}

class PlaybackOptions {
  final double speed;
  final StopCondition loopMode;
  final bool humanize;
  final int delayJitterPercent;
  final int coordJitterPx;
  final int visionClickRatio;
  final int visionMaxJitterPx;
  final bool showVisualOverlay;
  final MouseMoveProfile mouseMoveProfile;

  const PlaybackOptions({
    this.speed = 1.0,
    this.loopMode = const StopCondition.count(1),
    this.humanize = true,
    this.delayJitterPercent = 10,
    this.coordJitterPx = 2,
    this.visionClickRatio = 60,
    this.visionMaxJitterPx = 0,
    this.showVisualOverlay = false,
    this.mouseMoveProfile = MouseMoveProfile.natural,
  });

  PlaybackOptions copyWith({
    double? speed,
    StopCondition? loopMode,
    bool? humanize,
    int? delayJitterPercent,
    int? coordJitterPx,
    int? visionClickRatio,
    int? visionMaxJitterPx,
    bool? showVisualOverlay,
    MouseMoveProfile? mouseMoveProfile,
  }) {
    return PlaybackOptions(
      speed: (speed ?? this.speed).clamp(0.25, 5.0),
      loopMode: loopMode ?? this.loopMode,
      humanize: humanize ?? this.humanize,
      delayJitterPercent: (delayJitterPercent ?? this.delayJitterPercent).clamp(0, 50),
      coordJitterPx: (coordJitterPx ?? this.coordJitterPx).clamp(0, 80),
      visionClickRatio: (visionClickRatio ?? this.visionClickRatio).clamp(0, 100),
      visionMaxJitterPx: (visionMaxJitterPx ?? this.visionMaxJitterPx).clamp(0, 200),
      showVisualOverlay: showVisualOverlay ?? this.showVisualOverlay,
      mouseMoveProfile: mouseMoveProfile ?? this.mouseMoveProfile,
    );
  }

  Map<String, dynamic> toJson() => {
        'speed': speed,
        'loop_mode': loopMode.toJson(),
        'humanize': humanize,
        'delay_jitter_percent': delayJitterPercent,
        'coord_jitter_px': coordJitterPx,
        'vision_click_ratio': visionClickRatio,
        'vision_max_jitter_px': visionMaxJitterPx,
        'show_visual_overlay': showVisualOverlay,
        'mouse_move_profile': mouseMoveProfile.wire,
      };

  factory PlaybackOptions.fromJson(Map<String, dynamic> json) => PlaybackOptions(
        speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
        loopMode: json['loop_mode'] is Map<String, dynamic>
            ? StopCondition.fromJson(json['loop_mode'] as Map<String, dynamic>)
            : const StopCondition.count(1),
        humanize: json['humanize'] != false,
        delayJitterPercent: (json['delay_jitter_percent'] as num?)?.toInt() ?? 10,
        coordJitterPx: (json['coord_jitter_px'] as num?)?.toInt() ?? 2,
        visionClickRatio: (json['vision_click_ratio'] as num?)?.toInt() ?? 60,
        visionMaxJitterPx: (json['vision_max_jitter_px'] as num?)?.toInt() ?? 0,
        showVisualOverlay: json['show_visual_overlay'] == true,
        mouseMoveProfile: MouseMoveProfileExt.fromWire(json['mouse_move_profile']?.toString()),
      );
}

class MacroScript {
  final String id;
  final String name;
  final int createdAtMs;
  final int updatedAtMs;
  final List<MacroStep> steps;
  final PlaybackOptions playback;

  const MacroScript({
    required this.id,
    required this.name,
    required this.createdAtMs,
    required this.updatedAtMs,
    required this.steps,
    this.playback = const PlaybackOptions(),
  });

  List<String> collectLabelNames() {
    final seen = <String>{};
    final out = <String>[];
    for (final s in steps) {
      if (s.type == MacroStepType.label) {
        final trimmed = s.labelName.trim();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          out.add(trimmed);
        }
      }
    }
    return out;
  }

  int get totalDelayMs => steps.fold(0, (sum, s) {
        switch (s.type) {
          case MacroStepType.delay:
            return sum + s.ms;
          case MacroStepType.mouseClick:
          case MacroStepType.keyTap:
            return sum + s.pressMs;
          case MacroStepType.mouseDoubleClick:
          case MacroStepType.keyDoubleTap:
            return sum + (2 * s.pressMs) + s.gapMs;
          case MacroStepType.clickText:
          case MacroStepType.clickImage:
            return sum + (s.doubleClick ? (2 * s.pressMs + s.gapMs) : s.pressMs);
          default:
            return sum;
        }
      });

  MacroScript copyWith({
    String? id,
    String? name,
    int? createdAtMs,
    int? updatedAtMs,
    List<MacroStep>? steps,
    PlaybackOptions? playback,
  }) {
    return MacroScript(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      steps: steps ?? this.steps,
      playback: playback ?? this.playback,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created_at_ms': createdAtMs,
        'updated_at_ms': updatedAtMs,
        'steps': steps.map((e) => e.toJson()).toList(),
        'playback': playback.toJson(),
      };

  factory MacroScript.fromJson(Map<String, dynamic> json) => MacroScript(
        id: json['id']?.toString() ?? 'macro_${DateTime.now().millisecondsSinceEpoch}',
        name: json['name']?.toString() ?? '未命名宏',
        createdAtMs: (json['created_at_ms'] as num?)?.toInt() ?? 0,
        updatedAtMs: (json['updated_at_ms'] as num?)?.toInt() ?? 0,
        steps: ((json['steps'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(MacroStep.fromJson)
            .toList(),
        playback: json['playback'] is Map<String, dynamic>
            ? PlaybackOptions.fromJson(json['playback'] as Map<String, dynamic>)
            : const PlaybackOptions(),
      );
}
