import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/key_codes.dart';
import '../../core/theme.dart';
import '../../models/quick_click_config.dart';
import '../../state/app_store.dart';

class QuickClickerPage extends StatefulWidget {
  final AppStore store;
  const QuickClickerPage({super.key, required this.store});

  @override
  State<QuickClickerPage> createState() => _QuickClickerPageState();
}

class _QuickClickerPageState extends State<QuickClickerPage> {
  final TextEditingController _intervalCtrl = TextEditingController();
  final TextEditingController _jitterCtrl = TextEditingController();
  final TextEditingController _holdCtrl = TextEditingController();
  final TextEditingController _holdJitterCtrl = TextEditingController();
  final TextEditingController _xCtrl = TextEditingController();
  final TextEditingController _yCtrl = TextEditingController();
  final TextEditingController _posJitterCtrl = TextEditingController();
  final TextEditingController _countCtrl = TextEditingController();
  final TextEditingController _durationCtrl = TextEditingController();
  final FocusNode _captureFocus = FocusNode();
  bool _capturingKey = false;
  String? _syncedPresetKey;

  @override
  void dispose() {
    _intervalCtrl.dispose();
    _jitterCtrl.dispose();
    _holdCtrl.dispose();
    _holdJitterCtrl.dispose();
    _xCtrl.dispose();
    _yCtrl.dispose();
    _posJitterCtrl.dispose();
    _countCtrl.dispose();
    _durationCtrl.dispose();
    _captureFocus.dispose();
    super.dispose();
  }

  void _syncControllersIfNeeded(QuickClickConfig cfg, String presetId) {
    final sig = '$presetId:${cfg.action.position.x}:${cfg.action.position.y}:${widget.store.pickCountdown}';
    if (_syncedPresetKey == sig) return;
    _syncedPresetKey = sig;
    _intervalCtrl.text = cfg.timing.intervalMs.toString();
    _jitterCtrl.text = cfg.timing.jitterMs.toString();
    _holdCtrl.text = cfg.timing.holdDurationMs.toString();
    _holdJitterCtrl.text = cfg.timing.holdJitterMs.toString();
    _xCtrl.text = cfg.action.position.x.toString();
    _yCtrl.text = cfg.action.position.y.toString();
    _posJitterCtrl.text = cfg.action.position.jitterPx.toString();
    _countCtrl.text = cfg.stopCondition.maxCount.toString();
    _durationCtrl.text = cfg.stopCondition.maxSeconds.toString();
  }

  int _parseInt(String s, int fallback) => int.tryParse(s.trim()) ?? fallback;

  Future<void> _showNewPresetDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存为新预设'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：刷怪右键 / 技能连招'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      widget.store.saveNewPreset(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final cfg = store.quickConfig;
    final theme = Theme.of(context);
    _syncControllersIfNeeded(cfg, store.activePresetId);
    final conflict = store.hotkeyConflictWarning;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Preset selector bar
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.bookmarks_outlined, size: 18),
                  const SizedBox(width: 8),
                  const Text('快捷预设', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: store.activePresetId,
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      items: store.presets
                          .map((p) => DropdownMenuItem(
                                value: p.id,
                                child: Text(p.config.name, overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (id) {
                        if (id != null) {
                          _syncedPresetKey = null;
                          store.selectPreset(id);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _showNewPresetDialog,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('另存为'),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: '删除当前预设',
                    onPressed: store.presets.length > 1 ? store.deleteActivePreset : null,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (conflict != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.statusWarning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.statusWarning.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: AppTheme.statusWarning, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      conflict,
                      style: const TextStyle(color: AppTheme.statusWarning, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          // Action type switcher
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: true,
                icon: Icon(Icons.mouse_rounded, size: 17),
                label: Text('鼠标连点'),
              ),
              ButtonSegment(
                value: false,
                icon: Icon(Icons.keyboard_rounded, size: 17),
                label: Text('键盘 / 组合键'),
              ),
            ],
            selected: {cfg.action.isMouse},
            onSelectionChanged: (sel) {
              final isMouse = sel.first;
              store.updateQuickConfig(
                cfg.copyWith(action: cfg.action.copyWith(isMouse: isMouse)),
              );
            },
          ),
          const SizedBox(height: 14),
          if (cfg.action.isMouse) _buildMouseCard(cfg) else _buildKeyboardCard(cfg, theme),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildTimingCard(cfg)),
              const SizedBox(width: 14),
              Expanded(child: _buildStopCard(cfg)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMouseCard(QuickClickConfig cfg) {
    final action = cfg.action;
    final pos = action.position;
    final countdown = widget.store.pickCountdown;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('鼠标按键与点击方式', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: MouseButtonType.values.map((btn) {
                return ChoiceChip(
                  label: Text(btn.label),
                  selected: action.button == btn,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(action: action.copyWith(button: btn)),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('触发方式：', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 8),
                Wrap(
                  spacing: 8,
                  children: ClickTypeMode.values.map((mode) {
                    return ChoiceChip(
                      label: Text(mode.label),
                      selected: action.clickType == mode,
                      onSelected: (_) => widget.store.updateQuickConfig(
                        cfg.copyWith(action: action.copyWith(clickType: mode)),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
            const Divider(height: 24),
            Row(
              children: [
                const Text('点击位置：', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('跟随当前鼠标'),
                  selected: !pos.isFixed,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(
                      action: action.copyWith(position: const ClickPosition.followCursor()),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('固定屏幕坐标'),
                  selected: pos.isFixed,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(
                      action: action.copyWith(
                        position: ClickPosition.fixed(
                          x: _parseInt(_xCtrl.text, 960),
                          y: _parseInt(_yCtrl.text, 540),
                          jitterPx: _parseInt(_posJitterCtrl.text, 2),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (pos.isFixed) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _xCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'X 坐标'),
                      onChanged: (v) => widget.store.updateQuickConfig(
                        cfg.copyWith(
                          action: action.copyWith(
                            position: pos.copyWith(x: _parseInt(v, pos.x)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _yCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Y 坐标'),
                      onChanged: (v) => widget.store.updateQuickConfig(
                        cfg.copyWith(
                          action: action.copyWith(
                            position: pos.copyWith(y: _parseInt(v, pos.y)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 120,
                    child: TextField(
                      controller: _posJitterCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '散点抖动 ±px'),
                      onChanged: (v) => widget.store.updateQuickConfig(
                        cfg.copyWith(
                          action: action.copyWith(
                            position: pos.copyWith(
                              jitterPx: _parseInt(v, pos.jitterPx).clamp(0, 50),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: countdown > 0 ? null : widget.store.startCursorPickCountdown,
                    icon: const Icon(Icons.my_location_rounded, size: 16),
                    label: Text(countdown > 0 ? '$countdown 秒后拾取...' : '3秒后拾取光标'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildKeyboardCard(QuickClickConfig cfg, ThemeData theme) {
    final action = cfg.action;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('键盘按键与组合键（硬件扫描码发送）', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 12),
            KeyboardListener(
              focusNode: _captureFocus,
              onKeyEvent: (event) {
                if (!_capturingKey || event is! KeyDownEvent) return;
                final code = KeyCatalog.fromLogicalKey(event.logicalKey);
                if (code == null || KeyCatalog.isModifierCode(code)) return;

                final mods = <String>[];
                final pressed = HardwareKeyboard.instance.logicalKeysPressed;
                if (pressed.contains(LogicalKeyboardKey.controlLeft) ||
                    pressed.contains(LogicalKeyboardKey.controlRight)) {
                  mods.add('LeftCtrl');
                }
                if (pressed.contains(LogicalKeyboardKey.shiftLeft) ||
                    pressed.contains(LogicalKeyboardKey.shiftRight)) {
                  mods.add('LeftShift');
                }
                if (pressed.contains(LogicalKeyboardKey.altLeft) ||
                    pressed.contains(LogicalKeyboardKey.altRight)) {
                  mods.add('LeftAlt');
                }
                if (pressed.contains(LogicalKeyboardKey.metaLeft) ||
                    pressed.contains(LogicalKeyboardKey.metaRight)) {
                  mods.add('LeftWin');
                }

                widget.store.updateQuickConfig(
                  cfg.copyWith(action: action.copyWith(modifiers: mods, key: code)),
                );
                setState(() => _capturingKey = false);
              },
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  setState(() => _capturingKey = true);
                  _captureFocus.requestFocus();
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: _capturingKey
                        ? AppTheme.seedColor.withValues(alpha: 0.12)
                        : theme.scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _capturingKey ? AppTheme.seedColor : theme.dividerColor,
                      width: _capturingKey ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.keyboard_command_key_rounded,
                        size: 18,
                        color: _capturingKey ? AppTheme.seedColor : theme.hintColor,
                      ),
                      const SizedBox(width: 10),
                      if (_capturingKey)
                        const Text(
                          '请直接按下目标按键或组合键（例如 Ctrl + Shift + E）...',
                          style: TextStyle(color: AppTheme.seedColor, fontWeight: FontWeight.w600),
                        )
                      else
                        Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final mod in action.modifiers) ...[
                              _KeyCap(KeyCatalog.labelOf(mod)),
                              const Text('+', style: TextStyle(fontWeight: FontWeight.w700)),
                            ],
                            _KeyCap(KeyCatalog.labelOf(action.key), highlight: true),
                          ],
                        ),
                      const Spacer(),
                      Text(
                        _capturingKey ? '监听中' : '点击录入',
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('修饰键：', style: TextStyle(fontSize: 13)),
                for (final mod in ['LeftCtrl', 'LeftShift', 'LeftAlt', 'LeftWin'])
                  FilterChip(
                    label: Text(KeyCatalog.labelOf(mod)),
                    selected: action.modifiers.contains(mod),
                    onSelected: (on) {
                      final next = List<String>.from(action.modifiers);
                      if (on && !next.contains(mod)) next.add(mod);
                      if (!on) next.remove(mod);
                      widget.store.updateQuickConfig(
                        cfg.copyWith(action: action.copyWith(modifiers: next)),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('主键：', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 170,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: KeyCatalog.mainKeys.any((k) => k.code == action.key)
                        ? action.key
                        : 'E',
                    items: KeyCatalog.mainKeys
                        .map((k) => DropdownMenuItem(value: k.code, child: Text(k.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        widget.store.updateQuickConfig(
                          cfg.copyWith(action: action.copyWith(key: v)),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 24),
                const Text('模式：', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 8),
                ...KeyPressModeType.values.map((m) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(m.label),
                        selected: action.pressMode == m,
                        onSelected: (_) => widget.store.updateQuickConfig(
                          cfg.copyWith(action: action.copyWith(pressMode: m)),
                        ),
                      ),
                    )),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimingCard(QuickClickConfig cfg) {
    final t = cfg.timing;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('节奏与拟人化抖动（正态分布）', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _intervalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '点击间隔 (ms)',
                      helperText: '安全下限 20ms',
                    ),
                    onChanged: (v) => widget.store.updateQuickConfig(
                      cfg.copyWith(timing: t.copyWith(intervalMs: _parseInt(v, t.intervalMs))),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _jitterCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '间隔抖动 (±ms)',
                      helperText: '避开固定规律',
                    ),
                    onChanged: (v) => widget.store.updateQuickConfig(
                      cfg.copyWith(timing: t.copyWith(jitterMs: _parseInt(v, t.jitterMs))),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _holdCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '按压时长 (ms)',
                      helperText: '推荐 30~60ms 防吞键',
                    ),
                    onChanged: (v) => widget.store.updateQuickConfig(
                      cfg.copyWith(
                        timing: t.copyWith(holdDurationMs: _parseInt(v, t.holdDurationMs)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _holdJitterCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '按压抖动 (±ms)',
                      helperText: '模拟真实按压',
                    ),
                    onChanged: (v) => widget.store.updateQuickConfig(
                      cfg.copyWith(
                        timing: t.copyWith(holdJitterMs: _parseInt(v, t.holdJitterMs)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStopCard(QuickClickConfig cfg) {
    final cond = cfg.stopCondition;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('停止条件', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('手动停止'),
                  selected: cond.type == StopConditionType.infinite,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(stopCondition: const StopCondition.infinite()),
                  ),
                ),
                ChoiceChip(
                  label: const Text('指定次数'),
                  selected: cond.type == StopConditionType.count,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(
                      stopCondition: StopCondition.count(_parseInt(_countCtrl.text, 50)),
                    ),
                  ),
                ),
                ChoiceChip(
                  label: const Text('指定时长'),
                  selected: cond.type == StopConditionType.duration,
                  onSelected: (_) => widget.store.updateQuickConfig(
                    cfg.copyWith(
                      stopCondition: StopCondition.duration(_parseInt(_durationCtrl.text, 60)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (cond.type == StopConditionType.infinite)
              Text(
                '将持续运行，直到按下全局热键或点击停止按钮。',
                style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor),
              )
            else if (cond.type == StopConditionType.count)
              TextField(
                controller: _countCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '总执行次数'),
                onChanged: (v) => widget.store.updateQuickConfig(
                  cfg.copyWith(stopCondition: StopCondition.count(_parseInt(v, 10))),
                ),
              )
            else
              TextField(
                controller: _durationCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '持续时长 (秒)'),
                onChanged: (v) => widget.store.updateQuickConfig(
                  cfg.copyWith(stopCondition: StopCondition.duration(_parseInt(v, 60))),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  final String text;
  final bool highlight;
  const _KeyCap(this.text, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: highlight
            ? AppTheme.seedColor.withValues(alpha: 0.2)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight ? AppTheme.seedColor : theme.dividerColor,
        ),
      ),
      child: Text(
        text,
        style: monoStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: highlight ? AppTheme.seedColor : null,
        ),
      ),
    );
  }
}
