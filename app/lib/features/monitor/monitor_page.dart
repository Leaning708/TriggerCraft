import 'package:material_ui/material_ui.dart';

import '../../core/key_codes.dart';
import '../../core/theme.dart';
import '../../models/app_settings.dart';
import '../../models/engine_snapshot.dart';
import '../../state/app_store.dart';

class MonitorPage extends StatefulWidget {
  final AppStore store;
  const MonitorPage({super.key, required this.store});

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> {
  final ScrollController _logScroll = ScrollController();
  bool _autoScroll = true;
  int _lastLogCount = 0;

  @override
  void dispose() {
    _logScroll.dispose();
    super.dispose();
  }

  String _formatLogTime(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    final ms = dt.millisecond.toString().padLeft(3, '0');
    return '$hh:$mm:$ss.$ms';
  }

  Color _statusColor(EngineStatus status) {
    switch (status) {
      case EngineStatus.idle:
        return AppTheme.statusIdle;
      case EngineStatus.quickClicking:
        return AppTheme.statusRunning;
      case EngineStatus.macroPlaying:
        return const Color(0xFF38BDF8);
      case EngineStatus.macroRecording:
        return AppTheme.statusRecording;
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final snap = store.snapshot;
    final hud = store.settings.hud;
    final theme = Theme.of(context);
    final sColor = _statusColor(snap.status);

    if (_autoScroll && snap.logs.length != _lastLogCount) {
      _lastLogCount = snap.logs.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_logScroll.hasClients) {
          _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
        }
      });
    }

    double progressRatio = 0.0;
    String progressText = '累计 ${snap.actionCount} 次';
    if (snap.status == EngineStatus.macroPlaying) {
      final stepNo = snap.currentStepIndex != null ? snap.currentStepIndex! + 1 : 0;
      progressRatio = snap.totalSteps > 0 ? (stepNo / snap.totalSteps).clamp(0.0, 1.0) : 0.0;
      progressText = snap.targetCount != null
          ? '第 ${snap.loopCount + 1}/${snap.targetCount} 轮 · 步骤 $stepNo/${snap.totalSteps}'
          : '第 ${snap.loopCount + 1} 轮 · 步骤 $stepNo/${snap.totalSteps}';
    } else if (snap.status == EngineStatus.macroRecording) {
      progressRatio = 1.0;
      progressText = '已捕获 ${snap.recordedEventCount} 条事件';
    } else if (snap.targetCount != null && snap.targetCount! > 0) {
      progressRatio = (snap.actionCount / snap.targetCount!).clamp(0.0, 1.0);
      progressText = '${snap.actionCount} / ${snap.targetCount} 次';
    } else if (snap.targetSeconds != null && snap.targetSeconds! > 0) {
      final sec = snap.elapsedMs ~/ 1000;
      progressRatio = (snap.elapsedMs / (snap.targetSeconds! * 1000)).clamp(0.0, 1.0);
      progressText = '${sec}s / ${snap.targetSeconds}s';
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 1: Status & Progress | Rate & Timing | Pressed Inputs
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: sColor, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              snap.statusLabel,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: sColor,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              formatDurationMs(snap.elapsedMs),
                              style: monoStyle(fontSize: 12.5, color: theme.hintColor),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          snap.activeTaskName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: snap.isBusy ? progressRatio : 0.0,
                            minHeight: 6,
                            color: sColor,
                            backgroundColor: theme.dividerColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          progressText,
                          style: monoStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '实时速率与拟人反馈',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.hintColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              snap.actionsPerSec.toStringAsFixed(1),
                              style: monoStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                color: sColor,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text('次/秒', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '最近间隔: ${snap.lastIntervalMs ?? '--'}ms · 按压: ${snap.lastHoldMs ?? '--'}ms',
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前按住状态（防卡键）',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.hintColor,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (snap.pressedInputs.isEmpty)
                          Row(
                            children: [
                              const Icon(
                                Icons.check_circle_outline_rounded,
                                size: 17,
                                color: AppTheme.statusRunning,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '全部已释放 · 无卡键',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.statusRunning,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: snap.pressedInputs
                                .map(
                                  (k) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.statusRunning.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: AppTheme.statusRunning),
                                    ),
                                    child: Text(
                                      k,
                                      style: monoStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.statusRunning,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Row 2: Action Timeline Tracker (Prev / Current / Next)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('执行轨迹追踪',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      const Spacer(),
                      if (snap.totalSteps > 0 && snap.currentStepIndex != null)
                        Text(
                          '步骤 ${snap.currentStepIndex! + 1} / ${snap.totalSteps}',
                          style: monoStyle(fontSize: 12, color: theme.hintColor),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _ActionFlowRow(
                    badge: '上次执行',
                    text: snap.prevAction,
                    accent: AppTheme.statusIdle,
                    highlighted: false,
                  ),
                  const SizedBox(height: 8),
                  _ActionFlowRow(
                    badge: '▶ 当前执行',
                    text: snap.currentAction,
                    accent: sColor,
                    highlighted: true,
                  ),
                  const SizedBox(height: 8),
                  _ActionFlowRow(
                    badge: '即将执行',
                    text: snap.nextAction,
                    accent: AppTheme.statusWarning,
                    highlighted: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Row 3: Floating HUD Overlay Controls
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.picture_in_picture_alt_rounded,
                          size: 18, color: AppTheme.seedColor),
                      const SizedBox(width: 8),
                      const Text('游戏内悬浮 HUD 监控窗（原生 Win32 常驻 · 不抢焦点）',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      const Spacer(),
                      Switch(
                        value: hud.enabled,
                        onChanged: (v) => store.updateHudConfig(hud.copyWith(enabled: v)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        label: Text(hud.clickThrough ? '鼠标穿透：已开启' : '鼠标穿透：已关闭（可拖动）'),
                        selected: hud.clickThrough,
                        onSelected: (v) =>
                            store.updateHudConfig(hud.copyWith(clickThrough: v)),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '透明度 ${(hud.opacity * 100).round()}%',
                            style: monoStyle(fontSize: 12),
                          ),
                          SizedBox(
                            width: 130,
                            child: Slider(
                              value: hud.opacity,
                              min: 0.4,
                              max: 1.0,
                              divisions: 12,
                              onChanged: (v) =>
                                  store.updateHudConfig(hud.copyWith(opacity: v)),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('位置：', style: TextStyle(fontSize: 12.5)),
                          for (final anchor in HudAnchor.values) ...[
                            ChoiceChip(
                              label: Text(anchor.label),
                              selected: hud.anchor == anchor,
                              onSelected: (_) =>
                                  store.updateHudConfig(hud.copyWith(anchor: anchor)),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Row 4: Waveform Chart & Event Log Stream
          SizedBox(
            height: 230,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 4,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('拟人节奏波动（最近 30 次间隔）',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                          const SizedBox(height: 8),
                          Expanded(
                            child: snap.recentIntervalsMs.isEmpty
                                ? Center(
                                    child: Text(
                                      '暂无采样数据\n运行后显示实际间隔波形',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                                    ),
                                  )
                                : CustomPaint(
                                    painter: _IntervalChartPainter(
                                      samples: snap.recentIntervalsMs,
                                      color: sColor == AppTheme.statusIdle
                                          ? AppTheme.seedColor
                                          : sColor,
                                      gridColor: theme.dividerColor,
                                    ),
                                    child: const SizedBox.expand(),
                                  ),
                          ),
                          if (snap.recentIntervalsMs.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            _IntervalStatsRow(samples: snap.recentIntervalsMs),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 6,
                  child: Card(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Text(
                                '实时动作日志（${snap.logs.length}）',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              const Spacer(),
                              FilterChip(
                                label: const Text('自动滚动'),
                                visualDensity: VisualDensity.compact,
                                selected: _autoScroll,
                                onSelected: (v) => setState(() => _autoScroll = v),
                              ),
                              const SizedBox(width: 6),
                              TextButton.icon(
                                onPressed: snap.logs.isEmpty ? null : store.clearMonitorLogs,
                                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                                label: const Text('清空'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: snap.logs.isEmpty
                              ? Center(
                                  child: Text('暂无日志',
                                      style: TextStyle(fontSize: 12, color: theme.hintColor)),
                                )
                              : ListView.builder(
                                  controller: _logScroll,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  itemCount: snap.logs.length,
                                  itemBuilder: (ctx, i) {
                                    final entry = snap.logs[i];
                                    final Color tagColor;
                                    switch (entry.level) {
                                      case MonitorLogLevel.action:
                                        tagColor = AppTheme.statusRunning;
                                      case MonitorLogLevel.system:
                                        tagColor = AppTheme.seedColor;
                                      case MonitorLogLevel.warning:
                                        tagColor = AppTheme.statusRecording;
                                      case MonitorLogLevel.info:
                                        tagColor = AppTheme.statusIdle;
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _formatLogTime(entry.timestampMs),
                                            style: monoStyle(
                                              fontSize: 11,
                                              color: theme.hintColor,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            width: 5,
                                            height: 5,
                                            margin: const EdgeInsets.only(top: 6),
                                            decoration: BoxDecoration(
                                              color: tagColor,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              entry.message,
                                              style: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionFlowRow extends StatelessWidget {
  final String badge;
  final String text;
  final Color accent;
  final bool highlighted;

  const _ActionFlowRow({
    required this.badge,
    required this.text,
    required this.accent,
    required this.highlighted,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: highlighted
            ? accent.withValues(alpha: 0.12)
            : theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlighted ? accent : theme.dividerColor,
          width: highlighted ? 1.4 : 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(
              badge,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: highlighted ? 13.5 : 12.5,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IntervalStatsRow extends StatelessWidget {
  final List<int> samples;
  const _IntervalStatsRow({required this.samples});

  @override
  Widget build(BuildContext context) {
    final minV = samples.reduce((a, b) => a < b ? a : b);
    final maxV = samples.reduce((a, b) => a > b ? a : b);
    final avgV = (samples.reduce((a, b) => a + b) / samples.length).round();
    return Text(
      '最小 ${minV}ms · 均值 ${avgV}ms · 最大 ${maxV}ms',
      style: monoStyle(fontSize: 11, color: Theme.of(context).hintColor),
    );
  }
}

class _IntervalChartPainter extends CustomPainter {
  final List<int> samples;
  final Color color;
  final Color gridColor;

  _IntervalChartPainter({
    required this.samples,
    required this.color,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 0 || size.height <= 0) return;
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height * 0.5), Offset(size.width, size.height * 0.5), gridPaint);
    canvas.drawLine(Offset(0, size.height - 1), Offset(size.width, size.height - 1), gridPaint);

    final maxVal = samples.reduce((a, b) => a > b ? a : b).clamp(1, 10000000);
    final count = samples.length;
    final gap = 3.0;
    final barWidth = ((size.width - gap * (count - 1)) / count).clamp(2.0, 18.0);
    final barPaint = Paint()..color = color.withValues(alpha: 0.72);

    for (var i = 0; i < count; i++) {
      final h = (samples[i] / maxVal) * (size.height - 6);
      final left = i * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, size.height - h - 1, barWidth, h.clamp(2.0, size.height)),
        const Radius.circular(2),
      );
      canvas.drawRRect(rect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _IntervalChartPainter oldDelegate) {
    return oldDelegate.samples != samples || oldDelegate.color != color;
  }
}
