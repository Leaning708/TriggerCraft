import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

class MultiPointPage extends StatelessWidget {
  const MultiPointPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppTheme.seedColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.ads_click_rounded,
                      color: AppTheme.seedColor, size: 28),
                ),
                const SizedBox(height: 16),
                Text(
                  '多点与高级脚本（预留模块）',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  '当前架构已为后续自动化功能预留独立菜单与核心抽象接口，不影响现有的快捷连点与宏录制流程：',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: theme.hintColor),
                ),
                const SizedBox(height: 18),
                const _RoadmapItem('屏幕悬浮数字靶标（多点顺序点击 / 拖拽）'),
                const _RoadmapItem('窗口绑定模式（相对坐标，移动窗口不失效）'),
                const _RoadmapItem('条件触发与定时任务（像素色值检测 / 定时启停）'),
                const _RoadmapItem('跨平台扩展（macOS CGEvent / Android 无障碍服务 / BLE HID）'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoadmapItem extends StatelessWidget {
  final String text;
  const _RoadmapItem(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          const Icon(Icons.check_circle_outline_rounded,
              size: 16, color: AppTheme.seedColor),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}
