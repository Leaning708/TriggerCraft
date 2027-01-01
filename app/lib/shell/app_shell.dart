import 'package:material_ui/material_ui.dart';

import '../core/key_codes.dart';
import '../core/theme.dart';
import '../features/macro_studio/macro_studio_page.dart';
import '../features/monitor/monitor_page.dart';
import '../features/multi_point/multi_point_page.dart';
import '../features/quick_clicker/quick_clicker_page.dart';
import '../features/settings/settings_page.dart';
import '../models/engine_snapshot.dart';
import '../services/window_service.dart';
import '../state/app_store.dart';
import '../widgets/phone_viewport.dart';

class _NavItem {
  final String label;
  final IconData icon;
  final String? badge;
  const _NavItem(this.label, this.icon, {this.badge});
}

class AppShell extends StatefulWidget {
  final AppStore store;
  const AppShell({super.key, required this.store});

  static const List<_NavItem> _items = [
    _NavItem('快捷连点', Icons.bolt_rounded),
    _NavItem('宏录制', Icons.fiber_smart_record_rounded),
    _NavItem('实时监控', Icons.monitor_heart_rounded),
    _NavItem('多点脚本', Icons.ads_click_rounded, badge: '规划中'),
    _NavItem('全局设置', Icons.settings_rounded),
  ];

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool _isMaximized = false;
  double? _phonePaneWidth;
  bool _draggingPhoneDivider = false;

  @override
  void initState() {
    super.initState();
    _syncMaximized();
  }

  Future<void> _syncMaximized() async {
    final max = await WindowService.isMaximized();
    if (mounted && max != _isMaximized) {
      setState(() => _isMaximized = max);
    }
  }

  Future<void> _toggleMaximize() async {
    final max = await WindowService.toggleMaximize();
    if (mounted) {
      setState(() => _isMaximized = max);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final theme = Theme.of(context);
        final snap = store.snapshot;
        final current =
            AppShell._items[store.navIndex.clamp(0, AppShell._items.length - 1)];

        return Scaffold(
          body: Container(
            decoration: _isMaximized
                ? null
                : BoxDecoration(
                    border: Border.all(color: theme.dividerColor, width: 1),
                  ),
            child: Column(
              children: [
                _CustomTitleBar(
                  store: store,
                  title: current.label,
                  isMaximized: _isMaximized,
                  onToggleMaximize: _toggleMaximize,
                ),
                const Divider(height: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isLandscape = store.deviceStatus.videoWidth >
                          store.deviceStatus.videoHeight;
                      final defaultWidth = isLandscape ? 520.0 : 320.0;
                      final maxPaneWidth =
                          (constraints.maxWidth - 204 - 360).clamp(240.0, 1200.0);
                      final effectiveWidth = (_phonePaneWidth ?? defaultWidth)
                          .clamp(240.0, maxPaneWidth);

                      return Row(
                        children: [
                          _Sidebar(store: store, items: AppShell._items),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: Column(
                              children: [
                                if (snap.lastError != null &&
                                    snap.lastError!.isNotEmpty)
                                  _Banner(
                                    color: AppTheme.statusRecording,
                                    icon: Icons.error_outline_rounded,
                                    text: snap.lastError!,
                                  ),
                                if (store.uiMessage != null)
                                  _Banner(
                                    color: AppTheme.seedColor,
                                    icon: Icons.info_outline_rounded,
                                    text: store.uiMessage!,
                                    onDismiss: store.clearUiMessage,
                                  ),
                                Expanded(
                                  child: IndexedStack(
                                    index: store.navIndex,
                                    children: [
                                      QuickClickerPage(store: store),
                                      MacroStudioPage(store: store),
                                      MonitorPage(store: store),
                                      const MultiPointPage(),
                                      SettingsPage(store: store),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (store.isAdbTarget && store.showPhonePane) ...[
                            _PaneResizeHandle(
                              key: const Key('phone_pane_resize_handle'),
                              dragging: _draggingPhoneDivider,
                              onDragStart: () =>
                                  setState(() => _draggingPhoneDivider = true),
                              onDragUpdate: (dx) {
                                setState(() {
                                  _phonePaneWidth =
                                      (effectiveWidth - dx).clamp(240.0, maxPaneWidth);
                                });
                              },
                              onDragEnd: () =>
                                  setState(() => _draggingPhoneDivider = false),
                              onDoubleTap: () =>
                                  setState(() => _phonePaneWidth = null),
                            ),
                            SizedBox(
                              width: effectiveWidth,
                              child: LivePhoneViewport(
                                store: store,
                                onExpand: () =>
                                    showExpandedPhoneDialog(context, store),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    border: Border(top: BorderSide(color: theme.dividerColor)),
                  ),
                  child: _GlobalStatusBar(store: store),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CustomTitleBar extends StatelessWidget {
  final AppStore store;
  final String title;
  final bool isMaximized;
  final VoidCallback onToggleMaximize;

  const _CustomTitleBar({
    required this.store,
    required this.title,
    required this.isMaximized,
    required this.onToggleMaximize,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final elevated = store.isElevated;
    final pinned = store.settings.alwaysOnTop;

    return Container(
      height: 44,
      color: theme.colorScheme.surface,
      child: Row(
        children: [
          // Draggable brand + page title area
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => WindowService.startDragging(),
              onDoubleTap: onToggleMaximize,
              child: Row(
                children: [
                  SizedBox(
                    width: 204,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: AppTheme.seedColor,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(
                              Icons.touch_app_rounded,
                              color: Colors.white,
                              size: 15,
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'TriggerCraft',
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1, indent: 10, endIndent: 10),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Right utility actions
          Tooltip(
            message: store.isAdbTarget ? '点击管理 ADB 真机 / 切回本机' : '点击连接 ADB 真机 (scrcpy)',
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => showDeviceManagerDialog(context, store),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: (store.isAdbTarget ? AppTheme.seedColor : theme.dividerColor)
                      .withValues(alpha: store.isAdbTarget ? 0.18 : 0.35),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: store.isAdbTarget
                        ? AppTheme.seedColor.withValues(alpha: 0.7)
                        : theme.dividerColor,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      store.isAdbTarget
                          ? Icons.phone_android_rounded
                          : Icons.desktop_windows_rounded,
                      size: 13,
                      color: store.isAdbTarget ? AppTheme.seedColor : null,
                    ),
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: Text(
                        store.deviceStatus.shortLabel,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: store.isAdbTarget ? AppTheme.seedColor : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (store.isAdbTarget)
            IconButton(
              tooltip: store.showPhonePane ? '收起手机投屏' : '展开手机投屏',
              visualDensity: VisualDensity.compact,
              onPressed: store.togglePhonePane,
              icon: Icon(
                Icons.smartphone_rounded,
                size: 17,
                color: store.showPhonePane ? AppTheme.seedColor : null,
              ),
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: store.settings.hud.enabled ? '关闭游戏悬浮 HUD' : '开启游戏悬浮 HUD',
            visualDensity: VisualDensity.compact,
            onPressed: store.toggleHud,
            icon: Icon(
              Icons.picture_in_picture_alt_rounded,
              size: 17,
              color: store.settings.hud.enabled ? AppTheme.seedColor : null,
            ),
          ),
          IconButton(
            tooltip: store.settings.soundEnabled ? '提示音已开启' : '提示音已静音',
            visualDensity: VisualDensity.compact,
            onPressed: () => store.updateSettings(
              store.settings
                  .copyWith(soundEnabled: !store.settings.soundEnabled),
            ),
            icon: Icon(
              store.settings.soundEnabled
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              size: 17,
            ),
          ),
          IconButton(
            tooltip: pinned ? '取消窗口置顶' : '窗口置顶',
            visualDensity: VisualDensity.compact,
            onPressed: () => store.updateSettings(
              store.settings.copyWith(alwaysOnTop: !pinned),
            ),
            icon: Icon(
              pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 17,
              color: pinned ? AppTheme.seedColor : null,
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (elevated ? AppTheme.statusRunning : AppTheme.statusWarning)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color:
                    (elevated ? AppTheme.statusRunning : AppTheme.statusWarning)
                        .withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  elevated ? Icons.verified_user_rounded : Icons.shield_outlined,
                  size: 13,
                  color:
                      elevated ? AppTheme.statusRunning : AppTheme.statusWarning,
                ),
                const SizedBox(width: 4),
                Text(
                  elevated ? '管理员' : '普通权限',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: elevated
                        ? AppTheme.statusRunning
                        : AppTheme.statusWarning,
                  ),
                ),
                if (!elevated) ...[
                  const SizedBox(width: 5),
                  InkWell(
                    onTap: store.relaunchAsAdmin,
                    child: const Text(
                      '提权',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          const VerticalDivider(width: 1, indent: 10, endIndent: 10),
          _WindowCaptionButton(
            tooltip: '最小化',
            icon: Icons.remove_rounded,
            onTap: WindowService.minimize,
          ),
          _WindowCaptionButton(
            tooltip: isMaximized ? '向下还原' : '最大化',
            icon: isMaximized
                ? Icons.filter_none_rounded
                : Icons.crop_square_rounded,
            iconSize: isMaximized ? 13 : 15,
            onTap: onToggleMaximize,
          ),
          _WindowCaptionButton(
            tooltip: '关闭',
            icon: Icons.close_rounded,
            isClose: true,
            onTap: WindowService.close,
          ),
        ],
      ),
    );
  }
}

class _PaneResizeHandle extends StatefulWidget {
  final bool dragging;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDoubleTap;

  const _PaneResizeHandle({
    super.key,
    required this.dragging,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDoubleTap,
  });

  @override
  State<_PaneResizeHandle> createState() => _PaneResizeHandleState();
}

class _PaneResizeHandleState extends State<_PaneResizeHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovered || widget.dragging;
    final theme = Theme.of(context);
    return Tooltip(
      message: '拖拽调整投屏宽度（双击还原默认）',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => widget.onDragStart(),
          onHorizontalDragUpdate: (d) => widget.onDragUpdate(d.delta.dx),
          onHorizontalDragEnd: (_) => widget.onDragEnd(),
          onHorizontalDragCancel: widget.onDragEnd,
          onDoubleTap: widget.onDoubleTap,
          child: Container(
            width: 7,
            color: active
                ? AppTheme.seedColor.withValues(alpha: 0.14)
                : theme.dividerColor.withValues(alpha: 0.35),
            alignment: Alignment.center,
            child: Container(
              width: 3,
              height: active ? 48 : 28,
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.seedColor
                    : theme.hintColor.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowCaptionButton extends StatefulWidget {
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final bool isClose;
  final VoidCallback onTap;

  const _WindowCaptionButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.iconSize = 16,
    this.isClose = false,
  });

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = _hovered
        ? (widget.isClose
            ? const Color(0xFFE81123)
            : theme.colorScheme.onSurface.withValues(alpha: 0.1))
        : Colors.transparent;
    final fg = _hovered && widget.isClose
        ? Colors.white
        : theme.colorScheme.onSurface.withValues(alpha: 0.85);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 44,
            height: 44,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final AppStore store;
  final List<_NavItem> items;
  const _Sidebar({required this.store, required this.items});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 204,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            _SidebarTile(
              item: items[i],
              selected: store.navIndex == i,
              onTap: () => store.setNavIndex(i),
            ),
            const SizedBox(height: 4),
          ],
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.dividerColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快捷热键',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.hintColor,
                  ),
                ),
                const SizedBox(height: 6),
                _HotkeyMiniRow(
                  '启停',
                  KeyCatalog.labelOfVk(store.settings.hotkeys.togglePlay.vkCode),
                ),
                const SizedBox(height: 3),
                _HotkeyMiniRow(
                  '录制',
                  KeyCatalog.labelOfVk(
                    store.settings.hotkeys.toggleRecord.vkCode,
                  ),
                ),
                const SizedBox(height: 3),
                _HotkeyMiniRow(
                  '急停',
                  KeyCatalog.labelOfVk(
                    store.settings.hotkeys.emergencyStop.vkCode,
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

class _HotkeyMiniRow extends StatelessWidget {
  final String label;
  final String keyLabel;
  const _HotkeyMiniRow(this.label, this.keyLabel);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
          child: Text(
            keyLabel,
            style: monoStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _SidebarTile extends StatelessWidget {
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;
  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = selected
        ? AppTheme.seedColor.withValues(alpha: 0.16)
        : Colors.transparent;
    final fg = selected
        ? AppTheme.seedColor
        : theme.colorScheme.onSurface.withValues(alpha: 0.8);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Icon(item.icon, size: 19, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              if (item.badge != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: theme.dividerColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    item.badge!,
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;
  final VoidCallback? onDismiss;
  const _Banner({
    required this.color,
    required this.icon,
    required this.text,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: color.withValues(alpha: 0.14),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (onDismiss != null)
            InkWell(
              onTap: onDismiss,
              child: Icon(Icons.close_rounded, size: 16, color: color),
            ),
        ],
      ),
    );
  }
}

class _GlobalStatusBar extends StatelessWidget {
  final AppStore store;
  const _GlobalStatusBar({required this.store});

  @override
  Widget build(BuildContext context) {
    final snap = store.snapshot;
    final playKey =
        KeyCatalog.labelOfVk(store.settings.hotkeys.togglePlay.vkCode);
    final stopKey =
        KeyCatalog.labelOfVk(store.settings.hotkeys.emergencyStop.vkCode);

    final Color dotColor;
    switch (snap.status) {
      case EngineStatus.idle:
        dotColor = AppTheme.statusIdle;
      case EngineStatus.quickClicking:
      case EngineStatus.macroPlaying:
        dotColor = AppTheme.statusRunning;
      case EngineStatus.macroRecording:
        dotColor = AppTheme.statusRecording;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => store.setNavIndex(2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    snap.statusLabel,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: dotColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Flexible(
            child: Text(
              snap.isRecording
                  ? '已捕获 ${snap.recordedEventCount} 条原始输入'
                  : snap.activeTaskName,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          const SizedBox(width: 16),
          Text(
            snap.status == EngineStatus.macroPlaying
                ? '循环: ${snap.loopCount}  步骤: ${snap.actionCount}'
                : '计数: ${snap.actionCount}',
            style: monoStyle(fontSize: 12),
          ),
          const SizedBox(width: 14),
          Text(
            '耗时: ${formatDurationMs(snap.elapsedMs)}',
            style: monoStyle(fontSize: 12),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: snap.isBusy ? store.emergencyStop : null,
            icon: const Icon(Icons.stop_circle_outlined, size: 16),
            label: Text('急停 ($stopKey)'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.statusRecording,
              side: BorderSide(
                color: snap.isBusy
                    ? AppTheme.statusRecording
                    : Theme.of(context).dividerColor,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: store.togglePlay,
            icon: Icon(
              snap.isBusy ? Icons.stop_rounded : Icons.play_arrow_rounded,
              size: 18,
            ),
            label: Text(snap.isBusy ? '停止 ($playKey)' : '开始 ($playKey)'),
            style: FilledButton.styleFrom(
              backgroundColor: snap.isBusy
                  ? AppTheme.statusRecording
                  : AppTheme.statusRunning,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }
}
