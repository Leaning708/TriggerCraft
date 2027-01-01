enum MouseButtonType { left, right, middle, x1, x2 }

extension MouseButtonExt on MouseButtonType {
  String get wire {
    switch (this) {
      case MouseButtonType.left:
        return 'Left';
      case MouseButtonType.right:
        return 'Right';
      case MouseButtonType.middle:
        return 'Middle';
      case MouseButtonType.x1:
        return 'X1';
      case MouseButtonType.x2:
        return 'X2';
    }
  }

  String get label {
    switch (this) {
      case MouseButtonType.left:
        return '左键';
      case MouseButtonType.right:
        return '右键';
      case MouseButtonType.middle:
        return '中键';
      case MouseButtonType.x1:
        return '侧键1 (X1)';
      case MouseButtonType.x2:
        return '侧键2 (X2)';
    }
  }

  static MouseButtonType fromWire(String s) {
    return MouseButtonType.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => MouseButtonType.left,
    );
  }
}

enum ClickTypeMode { single, doubleClick, hold }

extension ClickTypeExt on ClickTypeMode {
  String get wire {
    switch (this) {
      case ClickTypeMode.single:
        return 'Single';
      case ClickTypeMode.doubleClick:
        return 'Double';
      case ClickTypeMode.hold:
        return 'Hold';
    }
  }

  String get label {
    switch (this) {
      case ClickTypeMode.single:
        return '单击';
      case ClickTypeMode.doubleClick:
        return '双击';
      case ClickTypeMode.hold:
        return '按住不放';
    }
  }

  static ClickTypeMode fromWire(String s) {
    return ClickTypeMode.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => ClickTypeMode.single,
    );
  }
}

enum KeyPressModeType { tap, hold }

extension KeyPressModeExt on KeyPressModeType {
  String get wire {
    switch (this) {
      case KeyPressModeType.tap:
        return 'Tap';
      case KeyPressModeType.hold:
        return 'Hold';
    }
  }

  String get label {
    switch (this) {
      case KeyPressModeType.tap:
        return '循环点按';
      case KeyPressModeType.hold:
        return '持续按住';
    }
  }

  static KeyPressModeType fromWire(String s) {
    return KeyPressModeType.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => KeyPressModeType.tap,
    );
  }
}

class ClickPosition {
  final bool isFixed;
  final int x;
  final int y;
  final int jitterPx;

  const ClickPosition.followCursor()
      : isFixed = false,
        x = 0,
        y = 0,
        jitterPx = 0;

  const ClickPosition.fixed({
    required this.x,
    required this.y,
    this.jitterPx = 2,
  }) : isFixed = true;

  ClickPosition copyWith({bool? isFixed, int? x, int? y, int? jitterPx}) {
    final fixed = isFixed ?? this.isFixed;
    if (!fixed) return const ClickPosition.followCursor();
    return ClickPosition.fixed(
      x: x ?? this.x,
      y: y ?? this.y,
      jitterPx: jitterPx ?? this.jitterPx,
    );
  }

  Map<String, dynamic> toJson() {
    if (!isFixed) {
      return {'type': 'follow_cursor'};
    }
    return {
      'type': 'fixed',
      'x': x,
      'y': y,
      'jitter_px': jitterPx,
    };
  }

  factory ClickPosition.fromJson(Map<String, dynamic> json) {
    if (json['type'] == 'fixed') {
      return ClickPosition.fixed(
        x: (json['x'] as num?)?.toInt() ?? 0,
        y: (json['y'] as num?)?.toInt() ?? 0,
        jitterPx: (json['jitter_px'] as num?)?.toInt() ?? 2,
      );
    }
    return const ClickPosition.followCursor();
  }
}

class TriggerAction {
  final bool isMouse;
  final MouseButtonType button;
  final ClickTypeMode clickType;
  final ClickPosition position;
  final List<String> modifiers;
  final String key;
  final KeyPressModeType pressMode;

  const TriggerAction.mouse({
    this.button = MouseButtonType.left,
    this.clickType = ClickTypeMode.single,
    this.position = const ClickPosition.followCursor(),
  })  : isMouse = true,
        modifiers = const [],
        key = 'F',
        pressMode = KeyPressModeType.tap;

  const TriggerAction.keyboard({
    this.modifiers = const [],
    this.key = 'E',
    this.pressMode = KeyPressModeType.tap,
  })  : isMouse = false,
        button = MouseButtonType.left,
        clickType = ClickTypeMode.single,
        position = const ClickPosition.followCursor();

  const TriggerAction._raw({
    required this.isMouse,
    required this.button,
    required this.clickType,
    required this.position,
    required this.modifiers,
    required this.key,
    required this.pressMode,
  });

  TriggerAction copyWith({
    bool? isMouse,
    MouseButtonType? button,
    ClickTypeMode? clickType,
    ClickPosition? position,
    List<String>? modifiers,
    String? key,
    KeyPressModeType? pressMode,
  }) {
    return TriggerAction._raw(
      isMouse: isMouse ?? this.isMouse,
      button: button ?? this.button,
      clickType: clickType ?? this.clickType,
      position: position ?? this.position,
      modifiers: modifiers ?? this.modifiers,
      key: key ?? this.key,
      pressMode: pressMode ?? this.pressMode,
    );
  }

  Map<String, dynamic> toJson() {
    if (isMouse) {
      return {
        'type': 'mouse_click',
        'button': button.wire,
        'click_type': clickType.wire,
        'position': position.toJson(),
      };
    }
    return {
      'type': 'key_press',
      'modifiers': modifiers,
      'key': key,
      'press_mode': pressMode.wire,
    };
  }

  factory TriggerAction.fromJson(Map<String, dynamic> json) {
    if (json['type'] == 'key_press') {
      return TriggerAction.keyboard(
        modifiers: ((json['modifiers'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        key: json['key']?.toString() ?? 'E',
        pressMode: KeyPressModeExt.fromWire(json['press_mode']?.toString() ?? 'Tap'),
      );
    }
    return TriggerAction.mouse(
      button: MouseButtonExt.fromWire(json['button']?.toString() ?? 'Left'),
      clickType: ClickTypeExt.fromWire(json['click_type']?.toString() ?? 'Single'),
      position: json['position'] is Map<String, dynamic>
          ? ClickPosition.fromJson(json['position'] as Map<String, dynamic>)
          : const ClickPosition.followCursor(),
    );
  }
}

class TimingConfig {
  final int intervalMs;
  final int jitterMs;
  final int holdDurationMs;
  final int holdJitterMs;
  final int doubleClickGapMs;

  const TimingConfig({
    this.intervalMs = 150,
    this.jitterMs = 20,
    this.holdDurationMs = 35,
    this.holdJitterMs = 10,
    this.doubleClickGapMs = 60,
  });

  TimingConfig copyWith({
    int? intervalMs,
    int? jitterMs,
    int? holdDurationMs,
    int? holdJitterMs,
    int? doubleClickGapMs,
  }) {
    return TimingConfig(
      intervalMs: (intervalMs ?? this.intervalMs).clamp(20, 3600000),
      jitterMs: (jitterMs ?? this.jitterMs).clamp(0, 60000),
      holdDurationMs: (holdDurationMs ?? this.holdDurationMs).clamp(5, 10000),
      holdJitterMs: (holdJitterMs ?? this.holdJitterMs).clamp(0, 5000),
      doubleClickGapMs: (doubleClickGapMs ?? this.doubleClickGapMs).clamp(15, 2000),
    );
  }

  Map<String, dynamic> toJson() => {
        'interval_ms': intervalMs,
        'jitter_ms': jitterMs,
        'hold_duration_ms': holdDurationMs,
        'hold_jitter_ms': holdJitterMs,
        'double_click_gap_ms': doubleClickGapMs,
      };

  factory TimingConfig.fromJson(Map<String, dynamic> json) => TimingConfig(
        intervalMs: (json['interval_ms'] as num?)?.toInt() ?? 150,
        jitterMs: (json['jitter_ms'] as num?)?.toInt() ?? 20,
        holdDurationMs: (json['hold_duration_ms'] as num?)?.toInt() ?? 35,
        holdJitterMs: (json['hold_jitter_ms'] as num?)?.toInt() ?? 10,
        doubleClickGapMs: (json['double_click_gap_ms'] as num?)?.toInt() ?? 60,
      );
}

enum StopConditionType { infinite, count, duration }

class StopCondition {
  final StopConditionType type;
  final int maxCount;
  final int maxSeconds;

  const StopCondition.infinite()
      : type = StopConditionType.infinite,
        maxCount = 1,
        maxSeconds = 60;

  const StopCondition.count(this.maxCount)
      : type = StopConditionType.count,
        maxSeconds = 60;

  const StopCondition.duration(this.maxSeconds)
      : type = StopConditionType.duration,
        maxCount = 1;

  Map<String, dynamic> toJson() {
    switch (type) {
      case StopConditionType.infinite:
        return {'type': 'infinite'};
      case StopConditionType.count:
        return {'type': 'count', 'max_count': maxCount.clamp(1, 10000000)};
      case StopConditionType.duration:
        return {'type': 'duration', 'max_seconds': maxSeconds.clamp(1, 86400)};
    }
  }

  factory StopCondition.fromJson(Map<String, dynamic> json) {
    switch (json['type']) {
      case 'count':
        return StopCondition.count((json['max_count'] as num?)?.toInt() ?? 10);
      case 'duration':
        return StopCondition.duration((json['max_seconds'] as num?)?.toInt() ?? 60);
      default:
        return const StopCondition.infinite();
    }
  }
}

class QuickClickConfig {
  final String name;
  final TriggerAction action;
  final TimingConfig timing;
  final StopCondition stopCondition;

  const QuickClickConfig({
    this.name = '默认左键连点',
    this.action = const TriggerAction.mouse(),
    this.timing = const TimingConfig(),
    this.stopCondition = const StopCondition.infinite(),
  });

  QuickClickConfig copyWith({
    String? name,
    TriggerAction? action,
    TimingConfig? timing,
    StopCondition? stopCondition,
  }) {
    return QuickClickConfig(
      name: name ?? this.name,
      action: action ?? this.action,
      timing: timing ?? this.timing,
      stopCondition: stopCondition ?? this.stopCondition,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'action': action.toJson(),
        'timing': timing.toJson(),
        'stop_condition': stopCondition.toJson(),
      };

  factory QuickClickConfig.fromJson(Map<String, dynamic> json) => QuickClickConfig(
        name: json['name']?.toString() ?? '默认左键连点',
        action: json['action'] is Map<String, dynamic>
            ? TriggerAction.fromJson(json['action'] as Map<String, dynamic>)
            : const TriggerAction.mouse(),
        timing: json['timing'] is Map<String, dynamic>
            ? TimingConfig.fromJson(json['timing'] as Map<String, dynamic>)
            : const TimingConfig(),
        stopCondition: json['stop_condition'] is Map<String, dynamic>
            ? StopCondition.fromJson(json['stop_condition'] as Map<String, dynamic>)
            : const StopCondition.infinite(),
      );
}

class QuickPreset {
  final String id;
  final QuickClickConfig config;

  const QuickPreset({required this.id, required this.config});

  Map<String, dynamic> toJson() => {
        'id': id,
        'config': config.toJson(),
      };

  factory QuickPreset.fromJson(Map<String, dynamic> json) => QuickPreset(
        id: json['id']?.toString() ?? 'preset_default',
        config: json['config'] is Map<String, dynamic>
            ? QuickClickConfig.fromJson(json['config'] as Map<String, dynamic>)
            : const QuickClickConfig(),
      );
}
