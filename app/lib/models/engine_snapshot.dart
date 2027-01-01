enum EngineStatus { idle, quickClicking, macroPlaying, macroRecording }

enum ActiveMode { quickClicker, macroPlayer }

enum MonitorLogLevel { info, action, system, warning }

class MonitorLogEntry {
  final int id;
  final int timestampMs;
  final MonitorLogLevel level;
  final String message;

  const MonitorLogEntry({
    required this.id,
    required this.timestampMs,
    required this.level,
    required this.message,
  });

  factory MonitorLogEntry.fromJson(Map<String, dynamic> json) {
    MonitorLogLevel parseLevel(String? s) {
      switch (s) {
        case 'Action':
          return MonitorLogLevel.action;
        case 'System':
          return MonitorLogLevel.system;
        case 'Warning':
          return MonitorLogLevel.warning;
        default:
          return MonitorLogLevel.info;
      }
    }

    return MonitorLogEntry(
      id: (json['id'] as num?)?.toInt() ?? 0,
      timestampMs: (json['timestamp_ms'] as num?)?.toInt() ?? 0,
      level: parseLevel(json['level']?.toString()),
      message: json['message']?.toString() ?? '',
    );
  }
}

class EngineSnapshot {
  final EngineStatus status;
  final ActiveMode activeMode;
  final String activeTaskName;
  final int actionCount;
  final int loopCount;
  final int elapsedMs;
  final int recordedEventCount;
  final bool hasRecordedMacro;
  final bool soundEnabled;
  final bool isElevated;
  final String? lastError;
  final String prevAction;
  final String currentAction;
  final String nextAction;
  final int? currentStepIndex;
  final int totalSteps;
  final int? targetCount;
  final int? targetSeconds;
  final double actionsPerSec;
  final int? lastIntervalMs;
  final int? lastHoldMs;
  final List<int> recentIntervalsMs;
  final List<String> pressedInputs;
  final List<MonitorLogEntry> logs;

  const EngineSnapshot({
    this.status = EngineStatus.idle,
    this.activeMode = ActiveMode.quickClicker,
    this.activeTaskName = '未运行',
    this.actionCount = 0,
    this.loopCount = 0,
    this.elapsedMs = 0,
    this.recordedEventCount = 0,
    this.hasRecordedMacro = false,
    this.soundEnabled = true,
    this.isElevated = false,
    this.lastError,
    this.prevAction = '暂无历史操作',
    this.currentAction = '待机中 · 等待启动',
    this.nextAction = '按启停热键开始任务',
    this.currentStepIndex,
    this.totalSteps = 0,
    this.targetCount,
    this.targetSeconds,
    this.actionsPerSec = 0.0,
    this.lastIntervalMs,
    this.lastHoldMs,
    this.recentIntervalsMs = const [],
    this.pressedInputs = const [],
    this.logs = const [],
  });

  bool get isBusy => status != EngineStatus.idle;
  bool get isRecording => status == EngineStatus.macroRecording;

  String get statusLabel {
    switch (status) {
      case EngineStatus.idle:
        return '待机';
      case EngineStatus.quickClicking:
        return '连点中';
      case EngineStatus.macroPlaying:
        return '宏回放中';
      case EngineStatus.macroRecording:
        return '录制中';
    }
  }

  factory EngineSnapshot.fromJson(Map<String, dynamic> json) {
    EngineStatus parseStatus(String? s) {
      switch (s) {
        case 'QuickClicking':
          return EngineStatus.quickClicking;
        case 'MacroPlaying':
          return EngineStatus.macroPlaying;
        case 'MacroRecording':
          return EngineStatus.macroRecording;
        default:
          return EngineStatus.idle;
      }
    }

    final mode = json['active_mode'] == 'MacroPlayer'
        ? ActiveMode.macroPlayer
        : ActiveMode.quickClicker;

    return EngineSnapshot(
      status: parseStatus(json['status']?.toString()),
      activeMode: mode,
      activeTaskName: json['active_task_name']?.toString() ?? '未运行',
      actionCount: (json['action_count'] as num?)?.toInt() ?? 0,
      loopCount: (json['loop_count'] as num?)?.toInt() ?? 0,
      elapsedMs: (json['elapsed_ms'] as num?)?.toInt() ?? 0,
      recordedEventCount: (json['recorded_event_count'] as num?)?.toInt() ?? 0,
      hasRecordedMacro: json['has_recorded_macro'] == true,
      soundEnabled: json['sound_enabled'] != false,
      isElevated: json['is_elevated'] == true,
      lastError: json['last_error']?.toString(),
      prevAction: json['prev_action']?.toString() ?? '暂无历史操作',
      currentAction: json['current_action']?.toString() ?? '待机中 · 等待启动',
      nextAction: json['next_action']?.toString() ?? '按启停热键开始任务',
      currentStepIndex: (json['current_step_index'] as num?)?.toInt(),
      totalSteps: (json['total_steps'] as num?)?.toInt() ?? 0,
      targetCount: (json['target_count'] as num?)?.toInt(),
      targetSeconds: (json['target_seconds'] as num?)?.toInt(),
      actionsPerSec: (json['actions_per_sec'] as num?)?.toDouble() ?? 0.0,
      lastIntervalMs: (json['last_interval_ms'] as num?)?.toInt(),
      lastHoldMs: (json['last_hold_ms'] as num?)?.toInt(),
      recentIntervalsMs: ((json['recent_intervals_ms'] as List?) ?? const [])
          .whereType<num>()
          .map((e) => e.toInt())
          .toList(),
      pressedInputs: ((json['pressed_inputs'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      logs: ((json['logs'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MonitorLogEntry.fromJson)
          .toList(),
    );
  }
}
