import 'package:material_ui/material_ui.dart';

import '../../core/key_codes.dart';
import '../../core/theme.dart';
import '../../state/app_store.dart';
import '../../widgets/font_family_picker.dart';

class SettingsPage extends StatelessWidget {
  final AppStore store;
  const SettingsPage({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    final s = store.settings;
    final hk = s.hotkeys;
    final elevated = store.isElevated;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('全局热键设置（RegisterHotKey 零钩子）',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 14),
                  _HotkeyDropdownRow(
                    label: '连点 / 宏回放启停',
                    valueVk: hk.togglePlay.vkCode,
                    onChanged: (vk) => store.updateSettings(
                      s.copyWith(hotkeys: hk.copyWith(togglePlay: hk.togglePlay.copyWith(vkCode: vk))),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _HotkeyDropdownRow(
                    label: '宏录制开始 / 停止',
                    valueVk: hk.toggleRecord.vkCode,
                    onChanged: (vk) => store.updateSettings(
                      s.copyWith(
                          hotkeys: hk.copyWith(toggleRecord: hk.toggleRecord.copyWith(vkCode: vk))),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _HotkeyDropdownRow(
                    label: '紧急全部停止',
                    valueVk: hk.emergencyStop.vkCode,
                    onChanged: (vk) => store.updateSettings(
                      s.copyWith(
                          hotkeys:
                              hk.copyWith(emergencyStop: hk.emergencyStop.copyWith(vkCode: vk))),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('启停与录制提示音'),
                  subtitle: const Text('在全屏游戏中通过双音调提示确认状态，无需切出桌面'),
                  value: s.soundEnabled,
                  onChanged: (v) => store.updateSettings(s.copyWith(soundEnabled: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('深色主题'),
                  subtitle: const Text('游戏场景默认开启深色护眼模式'),
                  value: s.darkMode,
                  onChanged: (v) => store.updateSettings(s.copyWith(darkMode: v)),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('界面字体', style: TextStyle(fontSize: 15)),
                                SizedBox(height: 2),
                                Text(
                                  '支持搜索本机已安装字体，中文缺字自动回退至微软雅黑',
                                  style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 240,
                            child: FontFamilyField(
                              value: s.fontFamily,
                              fontFamilies: store.fontFamilies,
                              onChanged: store.updateFontFamily,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '预览：快捷连点 · 宏录制 · 键盘双击 [Shift + E] · 150ms',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: theme.hintColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('主窗口始终置顶'),
                  subtitle: const Text('便于边查看计数和步骤边调试游戏操作'),
                  value: s.alwaysOnTop,
                  onChanged: (v) => store.updateSettings(s.copyWith(alwaysOnTop: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('游戏悬浮 HUD 监控窗'),
                  subtitle: const Text('独立原生置顶小窗，显示上次/当前/即将执行的操作'),
                  value: s.hud.enabled,
                  onChanged: (v) => store.updateHudConfig(s.hud.copyWith(enabled: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('悬浮 HUD 鼠标穿透'),
                  subtitle: const Text('默认开启（点击直达游戏）；关闭后可直接拖动悬浮窗'),
                  value: s.hud.clickThrough,
                  onChanged: (v) => store.updateHudConfig(s.hud.copyWith(clickThrough: v)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('权限与本地数据', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        elevated ? Icons.verified_user_rounded : Icons.shield_outlined,
                        color: elevated ? AppTheme.statusRunning : AppTheme.statusWarning,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          elevated
                              ? '当前以管理员身份运行，可向高权限游戏窗口注入输入。'
                              : '当前为普通权限。如果目标游戏以管理员身份运行，请提权重启。',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      if (!elevated)
                        FilledButton.tonal(
                          onPressed: store.relaunchAsAdmin,
                          child: const Text('以管理员身份重启'),
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Icon(Icons.folder_outlined, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('本地配置与宏库目录', style: TextStyle(fontSize: 13)),
                            Text(store.dataDirPath,
                                style: monoStyle(fontSize: 11.5, color: theme.hintColor)),
                          ],
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: store.openDataDirectory,
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('打开目录'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ADB / scrcpy 真机工具路径',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 6),
                  Text(
                    '默认自动使用程序目录内置的 tools/scrcpy/（含 adb.exe 与 scrcpy-server v3.1）。如需指定自定义版本可在此填写路径：',
                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                  ),
                  const SizedBox(height: 10),
                  _AdbPathEditor(store: store),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('跨平台引擎与驱动状态',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 10),
                  Text(
                    '• 当前活跃后端：Windows SendInput (扫描码 + 多屏虚拟桌面归一化) + 按需低级录制钩子\n'
                    '• 拟人化策略：截断正态分布间隔抖动、按压分离保持、组合键错峰时序、RAII 防卡键保护\n'
                    '• 安全边界：仅使用标准用户态系统 API，不注入 DLL、不读写目标进程内存、不涉及内核驱动\n'
                    '• 已预留平台目录：crates/platform-macos、platform-android、platform-ios 及对应 Flutter 工程目录',
                    style: TextStyle(fontSize: 12.5, height: 1.6, color: theme.hintColor),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdbPathEditor extends StatefulWidget {
  final AppStore store;
  const _AdbPathEditor({required this.store});

  @override
  State<_AdbPathEditor> createState() => _AdbPathEditorState();
}

class _AdbPathEditorState extends State<_AdbPathEditor> {
  late final TextEditingController _adbCtrl;
  late final TextEditingController _srvCtrl;

  @override
  void initState() {
    super.initState();
    _adbCtrl = TextEditingController(text: widget.store.settings.adbPath ?? '');
    _srvCtrl = TextEditingController(text: widget.store.settings.scrcpyServerPath ?? '');
  }

  @override
  void dispose() {
    _adbCtrl.dispose();
    _srvCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final adb = _adbCtrl.text.trim();
    final srv = _srvCtrl.text.trim();
    widget.store.updateSettings(
      widget.store.settings.copyWith(
        adbPath: adb.isEmpty ? null : adb,
        scrcpyServerPath: srv.isEmpty ? null : srv,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _adbCtrl,
          decoration: const InputDecoration(
            isDense: true,
            labelText: '自定义 adb.exe 路径（留空自动使用内置）',
          ),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _srvCtrl,
          decoration: const InputDecoration(
            isDense: true,
            labelText: '自定义 scrcpy-server 路径（留空自动使用内置）',
          ),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 15),
            label: const Text('保存路径设置'),
          ),
        ),
      ],
    );
  }
}

class _HotkeyDropdownRow extends StatelessWidget {
  final String label;
  final int valueVk;
  final ValueChanged<int> onChanged;
  const _HotkeyDropdownRow({
    required this.label,
    required this.valueVk,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final safeVk = KeyCatalog.hotkeyCandidates.any((k) => k.vk == valueVk)
        ? valueVk
        : KeyCatalog.hotkeyCandidates.first.vk;
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5))),
        SizedBox(
          width: 180,
          child: DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: safeVk,
            items: KeyCatalog.hotkeyCandidates
                .map((k) => DropdownMenuItem(value: k.vk, child: Text(k.label, overflow: TextOverflow.ellipsis)))
                .toList(),
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ],
    );
  }
}
