import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/key_codes.dart';
import '../../core/theme.dart';
import '../../ffi/native_bridge.dart';
import '../../models/macro_script.dart';
import '../../models/quick_click_config.dart';
import '../../state/app_store.dart';
import '../../widgets/phone_viewport.dart';

class _StepVisual {
  final MacroStepType type;
  final IconData icon;
  final Color color;
  final String label;

  const _StepVisual(this.type, this.icon, this.color, this.label);
}

const List<_StepVisual> _stepVisualCatalog = [
  _StepVisual(MacroStepType.delay, Icons.timer_outlined, AppTheme.statusIdle, '等待延迟 (Delay)'),
  _StepVisual(MacroStepType.mouseClick, Icons.ads_click_rounded, Color(0xFF10B981), '鼠标单击 (MouseClick)'),
  _StepVisual(MacroStepType.mouseDoubleClick, Icons.touch_app_rounded, Color(0xFF14B8A6), '鼠标双击 (MouseDoubleClick)'),
  _StepVisual(MacroStepType.mouseDown, Icons.mouse_rounded, Color(0xFF22C55E), '鼠标按下 (MouseDown)'),
  _StepVisual(MacroStepType.mouseUp, Icons.mouse_outlined, Color(0xFF4ADE80), '鼠标抬起 (MouseUp)'),
  _StepVisual(MacroStepType.mouseMove, Icons.open_with_rounded, Color(0xFF38BDF8), '鼠标移动 (MouseMove)'),
  _StepVisual(MacroStepType.mouseWheel, Icons.swap_vert_rounded, Color(0xFF06B6D4), '鼠标滚轮 (MouseWheel)'),
  _StepVisual(MacroStepType.keyTap, Icons.keyboard_alt_rounded, AppTheme.seedColor, '键盘单击 (KeyTap)'),
  _StepVisual(MacroStepType.keyDoubleTap, Icons.keyboard_double_arrow_down_rounded, Color(0xFF8B5CF6), '键盘双击 (KeyDoubleTap)'),
  _StepVisual(MacroStepType.keyDown, Icons.keyboard_rounded, Color(0xFF6366F1), '键盘按下 (KeyDown)'),
  _StepVisual(MacroStepType.keyUp, Icons.keyboard_outlined, Color(0xFFA5B4FC), '键盘抬起 (KeyUp)'),
  _StepVisual(MacroStepType.clickText, Icons.font_download_outlined, Color(0xFFFB923C), '点击文字 (ClickText)'),
  _StepVisual(MacroStepType.clickImage, Icons.center_focus_strong_rounded, Color(0xFF0EA5E9), '点击图片 (ClickImage)'),
  _StepVisual(MacroStepType.conditional, Icons.call_split_rounded, Color(0xFFF59E0B), '条件分支 (IF / ELSE IF / ELSE)'),
  _StepVisual(MacroStepType.label, Icons.bookmark_outline_rounded, Color(0xFFEC4899), '标记点 (Label)'),
  _StepVisual(MacroStepType.gotoStep, Icons.shortcut_rounded, Color(0xFFF43F5E), '跳转 (Goto)'),
  _StepVisual(MacroStepType.systemPower, Icons.power_settings_new_rounded, Color(0xFFEF4444), '系统电源 (关机 / 休眠 / 锁定)'),
  _StepVisual(MacroStepType.swipe, Icons.swipe_rounded, Color(0xFF06B6D4), '滑动屏幕 (Swipe)'),
  _StepVisual(MacroStepType.androidKey, Icons.smartphone_rounded, Color(0xFF10B981), '安卓按键 / 息屏 (AndroidKey)'),
];

({IconData icon, Color color}) _powerActionVisual(SystemPowerAction action) {
  switch (action) {
    case SystemPowerAction.shutdown:
      return (icon: Icons.power_settings_new_rounded, color: const Color(0xFFEF4444));
    case SystemPowerAction.hibernate:
      return (icon: Icons.nights_stay_rounded, color: const Color(0xFF8B5CF6));
    case SystemPowerAction.sleep:
      return (icon: Icons.bedtime_outlined, color: const Color(0xFF6366F1));
    case SystemPowerAction.lock:
      return (icon: Icons.lock_outline_rounded, color: const Color(0xFFF59E0B));
  }
}

const List<Color> _branchAccents = [
  Color(0xFF10B981), // IF
  Color(0xFF38BDF8), // ELSE IF #2
  Color(0xFF818CF8), // ELSE IF #3
  Color(0xFFA78BFA), // ELSE IF #4+
];

_StepVisual _visualFor(MacroStepType type) {
  for (final item in _stepVisualCatalog) {
    if (item.type == type) return item;
  }
  return _stepVisualCatalog.first;
}

class _ConditionDraft {
  BranchConditionType condType;
  final TextEditingController textCtrl;
  final TextEditingController templatePathCtrl;
  final TextEditingController roiXCtrl;
  final TextEditingController roiYCtrl;
  final TextEditingController roiWCtrl;
  final TextEditingController roiHCtrl;
  bool useRegion;
  double threshold;
  bool ocrTesting = false;
  OcrTestResult? ocrResult;
  bool imgTesting = false;
  ImageTestResult? imgResult;
  bool capturingTpl = false;
  String? captureErr;
  int previewVersion = 0;

  _ConditionDraft({
    required this.condType,
    String text = '',
    String templatePath = '',
    ScreenRect? region,
    double threshold = 0.85,
  })  : textCtrl = TextEditingController(text: text),
        templatePathCtrl = TextEditingController(text: templatePath),
        roiXCtrl = TextEditingController(text: (region?.x ?? 0).toString()),
        roiYCtrl = TextEditingController(text: (region?.y ?? 0).toString()),
        roiWCtrl = TextEditingController(text: (region?.width ?? 400).toString()),
        roiHCtrl = TextEditingController(text: (region?.height ?? 200).toString()),
        useRegion = region != null,
        threshold = threshold.clamp(0.5, 0.99);

  factory _ConditionDraft.fromCondition(BranchCondition cond) {
    return _ConditionDraft(
      condType: cond.type,
      text: cond.text,
      templatePath: cond.templatePath,
      region: cond.region,
      threshold: cond.threshold,
    );
  }

  ScreenRect? currentRoi() {
    if (!useRegion) return null;
    return ScreenRect(
      x: int.tryParse(roiXCtrl.text.trim()) ?? 0,
      y: int.tryParse(roiYCtrl.text.trim()) ?? 0,
      width: (int.tryParse(roiWCtrl.text.trim()) ?? 400).clamp(1, 16000),
      height: (int.tryParse(roiHCtrl.text.trim()) ?? 200).clamp(1, 16000),
    );
  }

  BranchCondition buildCondition() {
    if (condType == BranchConditionType.image) {
      return BranchCondition.image(
        templatePath: templatePathCtrl.text.trim(),
        region: currentRoi(),
        threshold: threshold,
      );
    }
    return BranchCondition.text(
      text: textCtrl.text.trim(),
      region: currentRoi(),
    );
  }
}

class _EditableBranchEntry {
  final List<_ConditionDraft> drafts;
  BranchMatchMode matchMode;
  int activeCondIdx;
  BranchFlowAction flow;
  final List<MacroStep> steps;

  _EditableBranchEntry({
    required this.drafts,
    required this.matchMode,
    required this.activeCondIdx,
    required this.flow,
    required this.steps,
  });

  factory _EditableBranchEntry.fromBranch(ConditionBranch branch) {
    final drafts = branch.conditions.isNotEmpty
        ? branch.conditions.map(_ConditionDraft.fromCondition).toList()
        : <_ConditionDraft>[_ConditionDraft(condType: BranchConditionType.text)];
    return _EditableBranchEntry(
      drafts: drafts,
      matchMode: branch.matchMode,
      activeCondIdx: 0,
      flow: branch.flow,
      steps: List<MacroStep>.from(branch.steps),
    );
  }

  factory _EditableBranchEntry.newDefault() {
    return _EditableBranchEntry(
      drafts: <_ConditionDraft>[_ConditionDraft(condType: BranchConditionType.text)],
      matchMode: BranchMatchMode.any,
      activeCondIdx: 0,
      flow: BranchFlowAction.continueNext,
      steps: const [],
    );
  }

  ConditionBranch buildBranch() {
    final conds = drafts.map((d) => d.buildCondition()).toList();
    return ConditionBranch(
      conditions: conds,
      matchMode: matchMode,
      steps: steps,
      flow: flow,
    );
  }
}

class _StepJitterDraft {
  ClickJitterMode mode;
  bool splitAxes;
  int radiusX;
  int radiusY;
  int ratioX;
  int ratioY;
  final TextEditingController maxPxCtrl;

  _StepJitterDraft({
    required this.mode,
    required this.splitAxes,
    required this.radiusX,
    required this.radiusY,
    required this.ratioX,
    required this.ratioY,
    required int maxPx,
  }) : maxPxCtrl = TextEditingController(text: maxPx.toString());

  factory _StepJitterDraft.fromConfig(ClickJitterConfig? cfg, PlaybackOptions playback) {
    if (cfg == null || cfg.isInherit) {
      return _StepJitterDraft(
        mode: ClickJitterMode.inherit,
        splitAxes: false,
        radiusX: playback.coordJitterPx.clamp(0, 80),
        radiusY: playback.coordJitterPx.clamp(0, 80),
        ratioX: playback.visionClickRatio.clamp(0, 100),
        ratioY: playback.visionClickRatio.clamp(0, 100),
        maxPx: playback.visionMaxJitterPx.clamp(0, 200),
      );
    }
    switch (cfg.mode) {
      case ClickJitterMode.exact:
        return _StepJitterDraft(
          mode: ClickJitterMode.exact,
          splitAxes: false,
          radiusX: playback.coordJitterPx.clamp(0, 80),
          radiusY: playback.coordJitterPx.clamp(0, 80),
          ratioX: playback.visionClickRatio.clamp(0, 100),
          ratioY: playback.visionClickRatio.clamp(0, 100),
          maxPx: playback.visionMaxJitterPx.clamp(0, 200),
        );
      case ClickJitterMode.radius:
        return _StepJitterDraft(
          mode: ClickJitterMode.radius,
          splitAxes: cfg.radiusX != cfg.radiusY,
          radiusX: cfg.radiusX.clamp(0, 80),
          radiusY: cfg.radiusY.clamp(0, 80),
          ratioX: playback.visionClickRatio.clamp(0, 100),
          ratioY: playback.visionClickRatio.clamp(0, 100),
          maxPx: playback.visionMaxJitterPx.clamp(0, 200),
        );
      case ClickJitterMode.rectRatio:
        return _StepJitterDraft(
          mode: ClickJitterMode.rectRatio,
          splitAxes: cfg.ratioX != cfg.ratioY,
          radiusX: playback.coordJitterPx.clamp(0, 80),
          radiusY: playback.coordJitterPx.clamp(0, 80),
          ratioX: cfg.ratioX.clamp(0, 100),
          ratioY: cfg.ratioY.clamp(0, 100),
          maxPx: cfg.maxPx.clamp(0, 200),
        );
      case ClickJitterMode.inherit:
        return _StepJitterDraft.fromConfig(null, playback);
    }
  }

  ClickJitterConfig? buildConfig({required bool isVision}) {
    switch (mode) {
      case ClickJitterMode.inherit:
        return null;
      case ClickJitterMode.exact:
        return const ClickJitterConfig.exact();
      case ClickJitterMode.radius:
        return ClickJitterConfig.radius(
          radiusX: radiusX.clamp(0, 200),
          radiusY: (splitAxes ? radiusY : radiusX).clamp(0, 200),
        );
      case ClickJitterMode.rectRatio:
        if (!isVision) return null;
        final cap = (int.tryParse(maxPxCtrl.text.trim()) ?? 0).clamp(0, 500);
        return ClickJitterConfig.rectRatio(
          ratioX: ratioX.clamp(0, 100),
          ratioY: (splitAxes ? ratioY : ratioX).clamp(0, 100),
          maxPx: cap,
        );
    }
  }
}

class _StepJitterEditor extends StatelessWidget {
  final _StepJitterDraft draft;
  final PlaybackOptions playback;
  final bool isVision;
  final void Function(VoidCallback) setLocal;
  final VoidCallback onPreview;

  const _StepJitterEditor({
    required this.draft,
    required this.playback,
    required this.isVision,
    required this.setLocal,
    required this.onPreview,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final modes = isVision
        ? ClickJitterMode.values
        : const [
            ClickJitterMode.inherit,
            ClickJitterMode.exact,
            ClickJitterMode.radius,
          ];

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor.withValues(alpha: 0.45),
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.radar_rounded, size: 15, color: AppTheme.statusWarning),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '点击抖动范围',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onPreview,
                icon: const Icon(Icons.visibility_outlined, size: 14),
                label: const Text('预览点击范围', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in modes)
                ChoiceChip(
                  label: Text(m.label),
                  selected: draft.mode == m,
                  onSelected: (_) => setLocal(() => draft.mode = m),
                ),
            ],
          ),
          if (draft.mode == ClickJitterMode.inherit) ...[
            const SizedBox(height: 6),
            Text(
              playback.humanize
                  ? (isVision
                      ? '当前宏默认：识别框内 ${playback.visionClickRatio}%${playback.visionMaxJitterPx > 0 ? ' (上限 ${playback.visionMaxJitterPx}px)' : ''}'
                      : '当前宏默认：固定坐标 ±${playback.coordJitterPx}px')
                  : '当前宏已关闭「拟人回放」，所有步骤均为精准中心点击。',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
          ],
          if (draft.mode == ClickJitterMode.exact) ...[
            const SizedBox(height: 6),
            Text(
              '强制 0px 抖动，严格点击目标中心（适合小图标或关闭按钮）。',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
          ],
          if (draft.mode == ClickJitterMode.rectRatio && isVision) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  draft.splitAxes
                      ? '水平 X: ${draft.ratioX}%'
                      : '安全比例: ${draft.ratioX}%',
                  style: monoStyle(fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: draft.ratioX.clamp(0, 100).toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    onChanged: (v) => setLocal(() {
                      draft.ratioX = v.round();
                      if (!draft.splitAxes) draft.ratioY = draft.ratioX;
                    }),
                  ),
                ),
              ],
            ),
            if (draft.splitAxes)
              Row(
                children: [
                  Text('垂直 Y: ${draft.ratioY}%', style: monoStyle(fontSize: 11.5)),
                  Expanded(
                    child: Slider(
                      value: draft.ratioY.clamp(0, 100).toDouble(),
                      min: 0,
                      max: 100,
                      divisions: 20,
                      onChanged: (v) => setLocal(() => draft.ratioY = v.round()),
                    ),
                  ),
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: draft.maxPxCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '最大像素上限 (0 = 不限)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('独立 X/Y'),
                  selected: draft.splitAxes,
                  onSelected: (v) => setLocal(() {
                    draft.splitAxes = v;
                    if (!v) draft.ratioY = draft.ratioX;
                  }),
                ),
              ],
            ),
          ],
          if (draft.mode == ClickJitterMode.radius) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  draft.splitAxes
                      ? '水平 ±${draft.radiusX}px'
                      : '抖动半径 ±${draft.radiusX}px',
                  style: monoStyle(fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    value: draft.radiusX.clamp(0, 80).toDouble(),
                    min: 0,
                    max: 80,
                    divisions: 80,
                    onChanged: (v) => setLocal(() {
                      draft.radiusX = v.round();
                      if (!draft.splitAxes) draft.radiusY = draft.radiusX;
                    }),
                  ),
                ),
              ],
            ),
            if (draft.splitAxes)
              Row(
                children: [
                  Text('垂直 ±${draft.radiusY}px', style: monoStyle(fontSize: 11.5)),
                  Expanded(
                    child: Slider(
                      value: draft.radiusY.clamp(0, 80).toDouble(),
                      min: 0,
                      max: 80,
                      divisions: 80,
                      onChanged: (v) => setLocal(() => draft.radiusY = v.round()),
                    ),
                  ),
                ],
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                label: const Text('独立调节 X/Y'),
                selected: draft.splitAxes,
                onSelected: (v) => setLocal(() {
                  draft.splitAxes = v;
                  if (!v) draft.radiusY = draft.radiusX;
                }),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _conditionChipLabel(int index, _ConditionDraft draft) {
  final num = index + 1;
  if (draft.condType == BranchConditionType.image) {
    return '条件$num: 图片';
  }
  final t = draft.textCtrl.text.trim();
  if (t.isEmpty) {
    return '条件$num';
  }
  final short = t.length > 6 ? '${t.substring(0, 6)}…' : t;
  return '条件$num: $short';
}

class _MultiConditionEditor extends StatelessWidget {
  final BuildContext dialogContext;
  final AppStore store;
  final _EditableBranchEntry entry;
  final void Function(VoidCallback) setLocal;

  const _MultiConditionEditor({
    super.key,
    required this.dialogContext,
    required this.store,
    required this.entry,
    required this.setLocal,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    entry.activeCondIdx = entry.activeCondIdx.clamp(0, entry.drafts.length - 1);
    final activeDraft = entry.drafts[entry.activeCondIdx];

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < entry.drafts.length; i++)
                ChoiceChip(
                  label: Text(_conditionChipLabel(i, entry.drafts[i])),
                  selected: i == entry.activeCondIdx,
                  onSelected: (_) => setLocal(() => entry.activeCondIdx = i),
                ),
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 16),
                label: const Text('添加条件'),
                onPressed: () => setLocal(() {
                  entry.drafts.add(_ConditionDraft(condType: activeDraft.condType));
                  entry.activeCondIdx = entry.drafts.length - 1;
                }),
              ),
            ],
          ),
          if (entry.drafts.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '匹配规则：',
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
                ChoiceChip(
                  label: Text(BranchMatchMode.any.label),
                  selected: entry.matchMode == BranchMatchMode.any,
                  onSelected: (_) =>
                      setLocal(() => entry.matchMode = BranchMatchMode.any),
                ),
                ChoiceChip(
                  label: Text(BranchMatchMode.all.label),
                  selected: entry.matchMode == BranchMatchMode.all,
                  onSelected: (_) =>
                      setLocal(() => entry.matchMode = BranchMatchMode.all),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    foregroundColor: AppTheme.statusRecording,
                  ),
                  onPressed: () => setLocal(() {
                    entry.drafts.removeAt(entry.activeCondIdx);
                    entry.activeCondIdx =
                        entry.activeCondIdx.clamp(0, entry.drafts.length - 1);
                  }),
                  icon: const Icon(Icons.delete_outline_rounded, size: 14),
                  label: const Text('删除此条件', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          _ConditionFieldsEditor(
            key: ValueKey(('cond_draft', activeDraft)),
            dialogContext: dialogContext,
            store: store,
            draft: activeDraft,
            allowSwitchType: true,
            setLocal: setLocal,
          ),
        ],
      ),
    );
  }
}

typedef _OnTestMatched = void Function(
  ScreenRect? roi,
  ScreenRect? matchRect,
  int centerX,
  int centerY,
  String label,
);

class _ConditionFieldsEditor extends StatelessWidget {
  final BuildContext dialogContext;
  final AppStore store;
  final _ConditionDraft draft;
  final bool allowSwitchType;
  final void Function(VoidCallback) setLocal;
  final _OnTestMatched? onTestMatched;

  const _ConditionFieldsEditor({
    super.key,
    required this.dialogContext,
    required this.store,
    required this.draft,
    required this.allowSwitchType,
    required this.setLocal,
    this.onTestMatched,
  });

  @override
  Widget build(BuildContext context) {
    final tplPath = draft.templatePathCtrl.text.trim();
    final tplExists = tplPath.isNotEmpty && File(tplPath).existsSync();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (allowSwitchType) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.text_fields_rounded, size: 16),
                label: const Text('文字 (OCR)'),
                selected: draft.condType == BranchConditionType.text,
                onSelected: (_) => setLocal(() => draft.condType = BranchConditionType.text),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.image_search_rounded, size: 16),
                label: const Text('图片 (模板匹配)'),
                selected: draft.condType == BranchConditionType.image,
                onSelected: (_) => setLocal(() => draft.condType = BranchConditionType.image),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (draft.condType == BranchConditionType.text)
          TextField(
            controller: draft.textCtrl,
            decoration: const InputDecoration(
              labelText: '目标文字（支持中英文，忽略空格）',
              hintText: '例如：跳过 / 训练',
            ),
          ),
        if (draft.condType == BranchConditionType.image) ...[
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: draft.capturingTpl
                    ? null
                    : () async {
                        setLocal(() {
                          draft.capturingTpl = true;
                          draft.captureErr = null;
                        });
                        final savePath =
                            '${store.dataDirPath}\\templates\\tpl_${DateTime.now().millisecondsSinceEpoch}.png';
                        final CapturedTemplateResult res;
                        if (store.isAdbTarget) {
                          final picked = await showPhoneRegionPickerDialog(
                            dialogContext,
                            store,
                            title: '在手机画面上框选模板图片',
                          );
                          if (picked == null) {
                            res = const CapturedTemplateResult(ok: true, cancelled: true);
                          } else {
                            res = store.bridge.savePhoneFrameCropPng(savePath, picked);
                          }
                        } else {
                          res = await store.bridge.captureTemplatePng(savePath);
                        }
                        if (dialogContext.mounted) {
                          setLocal(() {
                            draft.capturingTpl = false;
                            if (!res.ok) {
                              draft.captureErr = res.error ?? '截图采集失败';
                            } else if (!res.cancelled) {
                              draft.templatePathCtrl.text = res.path;
                              draft.previewVersion += 1;
                              draft.imgResult = null;
                            }
                          });
                        }
                      },
                icon: draft.capturingTpl
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.screenshot_monitor_rounded, size: 16),
                label: Text(draft.capturingTpl ? '框选中...' : '截图采集模板'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tplPath.isEmpty
                      ? '尚未采集模板图片'
                      : tplPath.split(RegExp(r'[\\/]')).last,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).hintColor,
                  ),
                ),
              ),
            ],
          ),
          if (draft.captureErr != null) ...[
            const SizedBox(height: 6),
            Text(
              draft.captureErr!,
              style: const TextStyle(color: AppTheme.statusRecording, fontSize: 12),
            ),
          ],
          if (tplExists) ...[
            const SizedBox(height: 8),
            Container(
              height: 84,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Image.file(
                File(tplPath),
                key: ValueKey('${tplPath}_${draft.previewVersion}'),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text(
                  '无法预览模板图片',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '相似度阈值 ${(draft.threshold * 100).round()}%',
                style: monoStyle(fontSize: 12),
              ),
              Expanded(
                child: Slider(
                  value: draft.threshold,
                  min: 0.50,
                  max: 0.99,
                  divisions: 49,
                  onChanged: (v) => setLocal(() => draft.threshold = v),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('全屏识别'),
              selected: !draft.useRegion,
              onSelected: (_) => setLocal(() => draft.useRegion = false),
            ),
            ChoiceChip(
              label: const Text('指定区域 (ROI)'),
              selected: draft.useRegion,
              onSelected: (_) => setLocal(() => draft.useRegion = true),
            ),
            FilledButton.tonalIcon(
              onPressed: () async {
                final picked = store.isAdbTarget
                    ? await showPhoneRegionPickerDialog(
                        dialogContext,
                        store,
                        title: '在手机画面上框选识别区域 (ROI)',
                      )
                    : await store.bridge.pickScreenRegion();
                if (picked != null && dialogContext.mounted) {
                  setLocal(() {
                    draft.useRegion = true;
                    draft.roiXCtrl.text = picked.x.toString();
                    draft.roiYCtrl.text = picked.y.toString();
                    draft.roiWCtrl.text = picked.width.toString();
                    draft.roiHCtrl.text = picked.height.toString();
                  });
                }
              },
              icon: const Icon(Icons.crop_rounded, size: 16),
              label: const Text('框选区域'),
            ),
          ],
        ),
        if (draft.useRegion) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: draft.roiXCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'X'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: draft.roiYCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Y'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: draft.roiWCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '宽'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: draft.roiHCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '高'),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        if (draft.condType == BranchConditionType.text) ...[
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: draft.ocrTesting
                    ? null
                    : () async {
                        setLocal(() => draft.ocrTesting = true);
                        final res = await store.bridge.testOcr(
                          text: draft.textCtrl.text.trim(),
                          region: draft.currentRoi(),
                        );
                        if (dialogContext.mounted) {
                          setLocal(() {
                            draft.ocrTesting = false;
                            draft.ocrResult = res;
                          });
                          if (res.ok &&
                              res.matched &&
                              res.centerX != null &&
                              res.centerY != null) {
                            final lbl = '文字「${draft.textCtrl.text.trim()}」';
                            if (onTestMatched != null) {
                              onTestMatched!(
                                draft.currentRoi(),
                                res.matchRect,
                                res.centerX!,
                                res.centerY!,
                                lbl,
                              );
                            } else {
                              store.bridge.previewOverlayMarkers([
                                if (draft.currentRoi() != null)
                                  {
                                    'kind': 'search_roi',
                                    'rect': draft.currentRoi()!.toJson(),
                                    'label': 'ROI',
                                  },
                                if (res.matchRect != null)
                                  {
                                    'kind': 'match_box',
                                    'rect': res.matchRect!.toJson(),
                                    'label': lbl,
                                  },
                              ], ttlMs: 3000);
                            }
                          }
                        }
                      },
                icon: draft.ocrTesting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.document_scanner_outlined, size: 16),
                label: Text(draft.ocrTesting ? '识别中...' : '立即测试识别'),
              ),
              const SizedBox(width: 10),
              if (draft.ocrResult != null)
                Expanded(
                  child: Text(
                    !draft.ocrResult!.ok
                        ? '错误: ${draft.ocrResult!.error}'
                        : draft.ocrResult!.matched
                            ? '命中 @ (${draft.ocrResult!.centerX}, ${draft.ocrResult!.centerY})${draft.ocrResult!.matchRect != null ? ' [${draft.ocrResult!.matchRect!.width}×${draft.ocrResult!.matchRect!.height}]' : ''} · ${draft.ocrResult!.elapsedMs}ms'
                            : '未命中 · ${draft.ocrResult!.elapsedMs}ms',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: (!draft.ocrResult!.ok || !draft.ocrResult!.matched)
                          ? AppTheme.statusWarning
                          : AppTheme.statusRunning,
                    ),
                  ),
                ),
            ],
          ),
          if (draft.ocrResult != null &&
              draft.ocrResult!.ok &&
              draft.ocrResult!.recognizedText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Text(
                draft.ocrResult!.recognizedText,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: monoStyle(fontSize: 11),
              ),
            ),
          ],
        ] else ...[
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: (draft.imgTesting || tplPath.isEmpty)
                    ? null
                    : () async {
                        setLocal(() => draft.imgTesting = true);
                        final res = await store.bridge.testImageMatch(
                          templatePath: tplPath,
                          region: draft.currentRoi(),
                          threshold: draft.threshold,
                        );
                        if (dialogContext.mounted) {
                          setLocal(() {
                            draft.imgTesting = false;
                            draft.imgResult = res;
                          });
                          if (res.ok &&
                              res.matched &&
                              res.centerX != null &&
                              res.centerY != null) {
                            final fileName =
                                tplPath.split(RegExp(r'[\\/]')).last;
                            final lbl = '图片「$fileName」';
                            if (onTestMatched != null) {
                              onTestMatched!(
                                draft.currentRoi(),
                                res.matchRect,
                                res.centerX!,
                                res.centerY!,
                                lbl,
                              );
                            } else {
                              store.bridge.previewOverlayMarkers([
                                if (draft.currentRoi() != null)
                                  {
                                    'kind': 'search_roi',
                                    'rect': draft.currentRoi()!.toJson(),
                                    'label': 'ROI',
                                  },
                                if (res.matchRect != null)
                                  {
                                    'kind': 'match_box',
                                    'rect': res.matchRect!.toJson(),
                                    'label': lbl,
                                  },
                              ], ttlMs: 3000);
                            }
                          }
                        }
                      },
                icon: draft.imgTesting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.image_search_rounded, size: 16),
                label: Text(draft.imgTesting ? '匹配中...' : '立即测试匹配'),
              ),
              const SizedBox(width: 10),
              if (draft.imgResult != null)
                Expanded(
                  child: Text(
                    !draft.imgResult!.ok
                        ? '错误: ${draft.imgResult!.error}'
                        : draft.imgResult!.matched
                            ? '命中 ${(draft.imgResult!.confidence * 100).round()}% @ (${draft.imgResult!.centerX}, ${draft.imgResult!.centerY})${draft.imgResult!.matchRect != null ? ' [${draft.imgResult!.matchRect!.width}×${draft.imgResult!.matchRect!.height}]' : ''} · ${draft.imgResult!.elapsedMs}ms'
                            : '未命中 (最高 ${(draft.imgResult!.confidence * 100).round()}%) · ${draft.imgResult!.elapsedMs}ms',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: (!draft.imgResult!.ok || !draft.imgResult!.matched)
                          ? AppTheme.statusWarning
                          : AppTheme.statusRunning,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class MacroStudioPage extends StatelessWidget {
  final AppStore store;
  const MacroStudioPage({super.key, required this.store});

  Future<void> _createMacroDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建宏脚本'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入宏名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('创建')),
        ],
      ),
    );
    if (name != null) {
      store.createEmptyMacro(name);
    }
  }

  Future<void> _renameMacroDialog(BuildContext context, MacroScript macro) async {
    final ctrl = TextEditingController(text: macro.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名宏'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('确定')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      store.updateSelectedMacro(macro.copyWith(name: name.trim()));
    }
  }

  Future<void> _importDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('导入宏 JSON'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: ctrl,
                  maxLines: 10,
                  style: monoStyle(fontSize: 12),
                  decoration: const InputDecoration(hintText: '粘贴导出的宏 JSON 内容...'),
                ),
                if (err != null) ...[
                  const SizedBox(height: 8),
                  Text(err!, style: const TextStyle(color: AppTheme.statusRecording, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final res = store.importMacroJson(ctrl.text);
                if (res == null) {
                  Navigator.pop(ctx);
                } else {
                  setLocal(() => err = res);
                }
              },
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportDialog(BuildContext context, MacroScript macro) async {
    final pretty = const JsonEncoder.withIndent('  ').convert(macro.toJson());
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('导出「${macro.name}」'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: TextEditingController(text: pretty),
            readOnly: true,
            maxLines: 12,
            style: monoStyle(fontSize: 11.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: pretty));
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制宏 JSON 到剪贴板')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('复制 JSON'),
          ),
        ],
      ),
    );
  }

  Future<void> _scaleDelaysDialog(BuildContext context) async {
    double factor = 1.0;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('批量缩放所有等待延迟'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('缩放比例：${(factor * 100).round()}%', style: monoStyle(fontSize: 15)),
              Slider(
                value: factor,
                min: 0.25,
                max: 3.0,
                divisions: 11,
                onChanged: (v) => setLocal(() => factor = v),
              ),
              const Text(
                '会递归缩放顶层及所有条件分支内的等待延迟。',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                store.scaleSelectedMacroDelays(factor);
                Navigator.pop(ctx);
              },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBranchEditorDialog(
    BuildContext context, {
    required String title,
    ConditionBranch? initial,
    required ValueChanged<ConditionBranch> onSave,
  }) async {
    final entry = initial != null
        ? _EditableBranchEntry.fromBranch(initial)
        : _EditableBranchEntry.newDefault();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MultiConditionEditor(
                    dialogContext: ctx,
                    store: store,
                    entry: entry,
                    setLocal: setLocal,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<BranchFlowAction>(
                    isExpanded: true,
                    initialValue: entry.flow,
                    decoration: const InputDecoration(labelText: '分支执行完毕后'),
                    items: BranchFlowAction.values
                        .map((a) => DropdownMenuItem(
                              value: a,
                              child: Text(a.label, overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setLocal(() => entry.flow = v);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                onSave(entry.buildBranch());
                Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showElseEditorDialog(
    BuildContext context, {
    required int timeoutMs,
    required int pollIntervalMs,
    required BranchFlowAction elseFlow,
    required void Function(int timeoutMs, int pollIntervalMs, BranchFlowAction elseFlow) onSave,
  }) async {
    final timeoutMsCtrl = TextEditingController(text: timeoutMs.toString());
    final pollMsCtrl = TextEditingController(text: pollIntervalMs.toString());
    var nextElseFlow = elseFlow;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('编辑超时 (ELSE) 设置'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: timeoutMsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '公共超时时间 (ms)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: pollMsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '轮询间隔 (ms)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<BranchFlowAction>(
                  isExpanded: true,
                  initialValue: nextElseFlow,
                  decoration: const InputDecoration(labelText: '全部超时 (ELSE) 执行完毕后'),
                  items: BranchFlowAction.values
                      .map((a) => DropdownMenuItem(
                            value: a,
                            child: Text(a.label, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setLocal(() => nextElseFlow = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final nextTimeout =
                    (int.tryParse(timeoutMsCtrl.text.trim()) ?? 10000).clamp(100, 3600000);
                final nextPoll =
                    (int.tryParse(pollMsCtrl.text.trim()) ?? 250).clamp(50, 10000);
                onSave(nextTimeout, nextPoll, nextElseFlow);
                Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showStepEditorDialog(
    BuildContext context,
    MacroScript macro, {
    required String title,
    MacroStep? initial,
    bool allowConditional = true,
    required ValueChanged<MacroStep> onSave,
  }) async {
    final existing = initial ?? const MacroStep.mouseClick(button: 'Left', pressMs: 35);
    var type = existing.type;
    if (!allowConditional && type == MacroStepType.conditional) {
      type = MacroStepType.mouseClick;
    }

    final msCtrl = TextEditingController(text: existing.ms.toString());
    final xCtrl = TextEditingController(
      text: type == MacroStepType.mouseMove
          ? (existing.x ?? 0).toString()
          : (existing.x?.toString() ?? ''),
    );
    final yCtrl = TextEditingController(
      text: type == MacroStepType.mouseMove
          ? (existing.y ?? 0).toString()
          : (existing.y?.toString() ?? ''),
    );
    final deltaCtrl =
        TextEditingController(text: existing.delta == 0 ? '120' : existing.delta.toString());
    final pressMsCtrl = TextEditingController(text: existing.pressMs.toString());
    final gapMsCtrl = TextEditingController(text: existing.gapMs.toString());
    final offXCtrl = TextEditingController(text: existing.offsetX.toString());
    final offYCtrl = TextEditingController(text: existing.offsetY.toString());
    var doubleClick = existing.doubleClick;
    final jitterDraft = _StepJitterDraft.fromConfig(existing.jitter, macro.playback);

    final visionDraft = _ConditionDraft(
      condType: type == MacroStepType.clickImage
          ? BranchConditionType.image
          : BranchConditionType.text,
      text: existing.text,
      templatePath: existing.templatePath,
      region: existing.region,
      threshold: existing.threshold,
    );

    final timeoutMsCtrl = TextEditingController(text: existing.timeoutMs.toString());
    final pollMsCtrl = TextEditingController(text: existing.pollIntervalMs.toString());
    var elseFlow = existing.elseFlow;
    final branchEntries = existing.branches.isNotEmpty
        ? existing.branches.map(_EditableBranchEntry.fromBranch).toList()
        : <_EditableBranchEntry>[_EditableBranchEntry.newDefault()];
    var activeBranchIdx = 0;
    final preservedElseSteps = List<MacroStep>.from(existing.elseSteps);

    final labelNameCtrl = TextEditingController(text: existing.labelName);
    final labels = macro.collectLabelNames();
    final targetLabelCtrl = TextEditingController(
      text: existing.targetLabel.isNotEmpty
          ? existing.targetLabel
          : (labels.isNotEmpty ? labels.first : ''),
    );
    final maxJumpsCtrl = TextEditingController(text: existing.maxJumps.toString());

    var powerAction = existing.type == MacroStepType.systemPower
        ? existing.powerAction
        : SystemPowerAction.shutdown;
    final powerDelayCtrl = TextEditingController(
      text: (existing.type == MacroStepType.systemPower
              ? existing.powerDelaySec
              : powerAction.defaultDelaySec)
          .toString(),
    );
    var powerForce = existing.type == MacroStepType.systemPower ? existing.powerForce : false;

    final swipeX1Ctrl = TextEditingController(
      text: existing.type == MacroStepType.swipe ? existing.swipeX1.toString() : '540',
    );
    final swipeY1Ctrl = TextEditingController(
      text: existing.type == MacroStepType.swipe ? existing.swipeY1.toString() : '1600',
    );
    final swipeX2Ctrl = TextEditingController(
      text: existing.type == MacroStepType.swipe ? existing.swipeX2.toString() : '540',
    );
    final swipeY2Ctrl = TextEditingController(
      text: existing.type == MacroStepType.swipe ? existing.swipeY2.toString() : '600',
    );
    final swipeDurCtrl = TextEditingController(
      text: (existing.type == MacroStepType.swipe ? existing.swipeDurationMs : 300).toString(),
    );
    var androidKey = existing.type == MacroStepType.androidKey
        ? existing.androidKey
        : AndroidKeyCode.back;

    var button = existing.button;
    var key = existing.key;

    final allowedCatalog = allowConditional
        ? _stepVisualCatalog
        : _stepVisualCatalog.where((v) => v.type != MacroStepType.conditional).toList();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isMousePosStep = type == MacroStepType.mouseMove ||
              type == MacroStepType.mouseClick ||
              type == MacroStepType.mouseDoubleClick ||
              type == MacroStepType.mouseDown ||
              type == MacroStepType.mouseUp;
          final isMouseButtonStep = type == MacroStepType.mouseClick ||
              type == MacroStepType.mouseDoubleClick ||
              type == MacroStepType.mouseDown ||
              type == MacroStepType.mouseUp;
          final isKeyboardStep = type == MacroStepType.keyTap ||
              type == MacroStepType.keyDoubleTap ||
              type == MacroStepType.keyDown ||
              type == MacroStepType.keyUp;
          final isClickVisionStep =
              type == MacroStepType.clickText || type == MacroStepType.clickImage;
          final hasPressDuration = type == MacroStepType.mouseClick ||
              type == MacroStepType.mouseDoubleClick ||
              type == MacroStepType.keyTap ||
              type == MacroStepType.keyDoubleTap ||
              isClickVisionStep;
          final hasDoubleGap = type == MacroStepType.mouseDoubleClick ||
              type == MacroStepType.keyDoubleTap ||
              (isClickVisionStep && doubleClick);

          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: type == MacroStepType.conditional ? 500 : 470,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<MacroStepType>(
                      isExpanded: true,
                      initialValue: type,
                      decoration: const InputDecoration(labelText: '步骤类型'),
                      items: allowedCatalog
                          .map(
                            (v) => DropdownMenuItem<MacroStepType>(
                              value: v.type,
                              child: Row(
                                children: [
                                  Icon(v.icon, size: 17, color: v.color),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(v.label, overflow: TextOverflow.ellipsis),
                                  ),
                                ],
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setLocal(() {
                            type = v;
                            if (type == MacroStepType.mouseMove) {
                              if (xCtrl.text.trim().isEmpty) xCtrl.text = '0';
                              if (yCtrl.text.trim().isEmpty) yCtrl.text = '0';
                            } else if (type == MacroStepType.clickText) {
                              visionDraft.condType = BranchConditionType.text;
                            } else if (type == MacroStepType.clickImage) {
                              visionDraft.condType = BranchConditionType.image;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    if (type == MacroStepType.delay)
                      TextField(
                        controller: msCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '等待时间 (ms)'),
                      ),
                    if (isMousePosStep) ...[
                      if (isMouseButtonStep) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: button,
                          decoration: const InputDecoration(labelText: '鼠标按键'),
                          items: MouseButtonType.values
                              .map((b) => DropdownMenuItem(
                                    value: b.wire,
                                    child: Text(b.label, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setLocal(() => button = v);
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: xCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: type == MacroStepType.mouseMove
                                    ? 'X 坐标'
                                    : 'X 坐标 (留空跟随)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: yCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: type == MacroStepType.mouseMove
                                    ? 'Y 坐标'
                                    : 'Y 坐标 (留空跟随)',
                              ),
                            ),
                          ),
                          if (store.isAdbTarget) ...[
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: '从手机画面点选坐标',
                              onPressed: () async {
                                final pt = await showPhonePointPickerDialog(ctx, store);
                                if (pt != null && ctx.mounted) {
                                  setLocal(() {
                                    xCtrl.text = pt.x.toString();
                                    yCtrl.text = pt.y.toString();
                                  });
                                }
                              },
                              icon: const Icon(Icons.my_location_rounded, size: 17),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (type == MacroStepType.mouseWheel)
                      TextField(
                        controller: deltaCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '滚动量 (正上负下，默认120)'),
                      ),
                    if (isKeyboardStep)
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: KeyCatalog.all.any((k) => k.code == key) ? key : 'Space',
                        decoration: const InputDecoration(labelText: '键盘按键'),
                        items: KeyCatalog.all
                            .map((k) => DropdownMenuItem(
                                  value: k.code,
                                  child: Text(k.label, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setLocal(() => key = v);
                        },
                      ),
                    if (isClickVisionStep) ...[
                      _ConditionFieldsEditor(
                        dialogContext: ctx,
                        store: store,
                        draft: visionDraft,
                        allowSwitchType: false,
                        setLocal: setLocal,
                        onTestMatched: (roi, matchRect, cx, cy, lbl) {
                          final offX = int.tryParse(offXCtrl.text.trim()) ?? 0;
                          final offY = int.tryParse(offYCtrl.text.trim()) ?? 0;
                          final cfg = jitterDraft.buildConfig(isVision: true) ??
                              const ClickJitterConfig.inherit();
                          final zone = cfg.computePreviewZone(
                            cx: cx + offX,
                            cy: cy + offY,
                            rect: matchRect,
                            playback: macro.playback,
                            isVision: true,
                          );
                          final zLabel = (zone.rx == 0 && zone.ry == 0)
                              ? '精准'
                              : (zone.rx == zone.ry
                                  ? '±${zone.rx}px'
                                  : '±${zone.rx}×±${zone.ry}px');
                          store.bridge.previewOverlayMarkers([
                            if (roi != null)
                              {
                                'kind': 'search_roi',
                                'rect': roi.toJson(),
                                'label': 'ROI',
                              },
                            if (matchRect != null)
                              {
                                'kind': 'match_box',
                                'rect': matchRect.toJson(),
                                'label': lbl,
                              },
                            {
                              'kind': 'click_zone',
                              'cx': zone.cx,
                              'cy': zone.cy,
                              'rx': zone.rx,
                              'ry': zone.ry,
                              'label': zLabel,
                            },
                          ], ttlMs: 3000);
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue: button,
                              decoration: const InputDecoration(labelText: '鼠标按键'),
                              items: MouseButtonType.values
                                  .map((b) => DropdownMenuItem(
                                        value: b.wire,
                                        child: Text(b.label, overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setLocal(() => button = v);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilterChip(
                            label: const Text('双击'),
                            selected: doubleClick,
                            onSelected: (v) => setLocal(() => doubleClick = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: offXCtrl,
                              keyboardType: const TextInputType.numberWithOptions(signed: true),
                              decoration: const InputDecoration(labelText: '偏移 X (px)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: offYCtrl,
                              keyboardType: const TextInputType.numberWithOptions(signed: true),
                              decoration: const InputDecoration(labelText: '偏移 Y (px)'),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (isMousePosStep || isClickVisionStep) ...[
                      const SizedBox(height: 10),
                      _StepJitterEditor(
                        draft: jitterDraft,
                        playback: macro.playback,
                        isVision: isClickVisionStep,
                        setLocal: setLocal,
                        onPreview: () async {
                          final cfg = jitterDraft.buildConfig(isVision: isClickVisionStep) ??
                              const ClickJitterConfig.inherit();
                          if (isClickVisionStep) {
                            final offX = int.tryParse(offXCtrl.text.trim()) ?? 0;
                            final offY = int.tryParse(offYCtrl.text.trim()) ?? 0;
                            int? cx;
                            int? cy;
                            ScreenRect? matchRect;
                            String lbl = '';
                            if (type == MacroStepType.clickText) {
                              var res = visionDraft.ocrResult;
                              if (res == null || !res.ok || !res.matched) {
                                setLocal(() => visionDraft.ocrTesting = true);
                                res = await store.bridge.testOcr(
                                  text: visionDraft.textCtrl.text.trim(),
                                  region: visionDraft.currentRoi(),
                                );
                                if (ctx.mounted) {
                                  setLocal(() {
                                    visionDraft.ocrTesting = false;
                                    visionDraft.ocrResult = res;
                                  });
                                }
                              }
                              if (res.ok && res.matched && res.centerX != null && res.centerY != null) {
                                cx = res.centerX;
                                cy = res.centerY;
                                matchRect = res.matchRect;
                                lbl = '文字「${visionDraft.textCtrl.text.trim()}」';
                              }
                            } else {
                              var res = visionDraft.imgResult;
                              final tplPath = visionDraft.templatePathCtrl.text.trim();
                              if ((res == null || !res.ok || !res.matched) && tplPath.isNotEmpty) {
                                setLocal(() => visionDraft.imgTesting = true);
                                res = await store.bridge.testImageMatch(
                                  templatePath: tplPath,
                                  region: visionDraft.currentRoi(),
                                  threshold: visionDraft.threshold,
                                );
                                if (ctx.mounted) {
                                  setLocal(() {
                                    visionDraft.imgTesting = false;
                                    visionDraft.imgResult = res;
                                  });
                                }
                              }
                              if (res != null && res.ok && res.matched && res.centerX != null && res.centerY != null) {
                                cx = res.centerX;
                                cy = res.centerY;
                                matchRect = res.matchRect;
                                lbl = '图片「${tplPath.split(RegExp(r'[\\/]')).last}」';
                              }
                            }
                            if (cx != null && cy != null) {
                              final zone = cfg.computePreviewZone(
                                cx: cx + offX,
                                cy: cy + offY,
                                rect: matchRect,
                                playback: macro.playback,
                                isVision: true,
                              );
                              final zLabel = (zone.rx == 0 && zone.ry == 0)
                                  ? '精准'
                                  : (zone.rx == zone.ry
                                      ? '±${zone.rx}px'
                                      : '±${zone.rx}×±${zone.ry}px');
                              final roi = visionDraft.currentRoi();
                              store.bridge.previewOverlayMarkers([
                                if (roi != null)
                                  {
                                    'kind': 'search_roi',
                                    'rect': roi.toJson(),
                                    'label': 'ROI',
                                  },
                                if (matchRect != null)
                                  {
                                    'kind': 'match_box',
                                    'rect': matchRect.toJson(),
                                    'label': lbl,
                                  },
                                {
                                  'kind': 'click_zone',
                                  'cx': zone.cx,
                                  'cy': zone.cy,
                                  'rx': zone.rx,
                                  'ry': zone.ry,
                                  'label': zLabel,
                                },
                              ], ttlMs: 3000);
                            }
                          } else {
                            final px = int.tryParse(xCtrl.text.trim());
                            final py = int.tryParse(yCtrl.text.trim());
                            if (px != null && py != null) {
                              final zone = cfg.computePreviewZone(
                                cx: px,
                                cy: py,
                                playback: macro.playback,
                                isVision: false,
                              );
                              final zLabel = (zone.rx == 0 && zone.ry == 0)
                                  ? '精准'
                                  : (zone.rx == zone.ry
                                      ? '±${zone.rx}px'
                                      : '±${zone.rx}×±${zone.ry}px');
                              store.bridge.previewOverlayMarkers([
                                {
                                  'kind': 'click_zone',
                                  'cx': zone.cx,
                                  'cy': zone.cy,
                                  'rx': zone.rx,
                                  'ry': zone.ry,
                                  'label': zLabel,
                                },
                              ], ttlMs: 3000);
                            }
                          }
                        },
                      ),
                    ],
                    if (type == MacroStepType.conditional) ...[
                      () {
                        activeBranchIdx = activeBranchIdx.clamp(0, branchEntries.length - 1);
                        final activeEntry = branchEntries[activeBranchIdx];
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (var i = 0; i < branchEntries.length; i++)
                                  ChoiceChip(
                                    label: Text(i == 0 ? 'IF' : 'ELSE IF #${i + 1}'),
                                    selected: i == activeBranchIdx,
                                    onSelected: (_) => setLocal(() => activeBranchIdx = i),
                                  ),
                                ActionChip(
                                  avatar: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text('新增 ELSE IF'),
                                  onPressed: () => setLocal(() {
                                    branchEntries.add(_EditableBranchEntry.newDefault());
                                    activeBranchIdx = branchEntries.length - 1;
                                  }),
                                ),
                              ],
                            ),
                            if (branchEntries.length > 1) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                alignment: WrapAlignment.end,
                                children: [
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    ),
                                    onPressed: activeBranchIdx > 0
                                        ? () => setLocal(() {
                                              final tmp = branchEntries[activeBranchIdx - 1];
                                              branchEntries[activeBranchIdx - 1] =
                                                  branchEntries[activeBranchIdx];
                                              branchEntries[activeBranchIdx] = tmp;
                                              activeBranchIdx -= 1;
                                            })
                                        : null,
                                    icon: const Icon(Icons.arrow_back_rounded, size: 14),
                                    label: const Text('前移', style: TextStyle(fontSize: 11.5)),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    ),
                                    onPressed: activeBranchIdx + 1 < branchEntries.length
                                        ? () => setLocal(() {
                                              final tmp = branchEntries[activeBranchIdx + 1];
                                              branchEntries[activeBranchIdx + 1] =
                                                  branchEntries[activeBranchIdx];
                                              branchEntries[activeBranchIdx] = tmp;
                                              activeBranchIdx += 1;
                                            })
                                        : null,
                                    icon: const Icon(Icons.arrow_forward_rounded, size: 14),
                                    label: const Text('后移', style: TextStyle(fontSize: 11.5)),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      foregroundColor: AppTheme.statusRecording,
                                    ),
                                    onPressed: () => setLocal(() {
                                      branchEntries.removeAt(activeBranchIdx);
                                      activeBranchIdx =
                                          activeBranchIdx.clamp(0, branchEntries.length - 1);
                                    }),
                                    icon: const Icon(Icons.delete_outline_rounded, size: 14),
                                    label: const Text('删除此分支', style: TextStyle(fontSize: 11.5)),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            _MultiConditionEditor(
                              key: ValueKey(('cond_multi', activeEntry)),
                              dialogContext: ctx,
                              store: store,
                              entry: activeEntry,
                              setLocal: setLocal,
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<BranchFlowAction>(
                              key: ValueKey(('flow', activeEntry)),
                              isExpanded: true,
                              initialValue: activeEntry.flow,
                              decoration: const InputDecoration(labelText: '分支执行完毕后'),
                              items: BranchFlowAction.values
                                  .map((a) => DropdownMenuItem(
                                        value: a,
                                        child: Text(a.label, overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setLocal(() => activeEntry.flow = v);
                              },
                            ),
                          ],
                        );
                      }(),
                      const Divider(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: timeoutMsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '公共超时时间 (ms)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: pollMsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '轮询间隔 (ms)'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<BranchFlowAction>(
                        isExpanded: true,
                        initialValue: elseFlow,
                        decoration: const InputDecoration(labelText: '全部超时 (ELSE) 执行完毕后'),
                        items: BranchFlowAction.values
                            .map((a) => DropdownMenuItem(
                                  value: a,
                                  child: Text(a.label, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setLocal(() => elseFlow = v);
                        },
                      ),
                    ],
                    if (type == MacroStepType.label) ...[
                      TextField(
                        controller: labelNameCtrl,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: '标记点名称',
                          hintText: '例如：循环起点 / 检查弹窗',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '标记点本身不执行操作，可被「跳转 (Goto)」引用，拖动或增删步骤不会导致跳转错位。',
                        style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
                      ),
                    ],
                    if (type == MacroStepType.gotoStep) ...[
                      if (labels.isNotEmpty) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: labels.contains(targetLabelCtrl.text.trim())
                              ? targetLabelCtrl.text.trim()
                              : null,
                          decoration: const InputDecoration(labelText: '选择已有标记点'),
                          items: labels
                              .map((l) => DropdownMenuItem(
                                    value: l,
                                    child: Text(l, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setLocal(() => targetLabelCtrl.text = v);
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: targetLabelCtrl,
                        decoration: const InputDecoration(
                          labelText: '目标标记点名称',
                          hintText: '与顶层「标记点 (Label)」名称一致',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: maxJumpsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '最多跳转次数（0 = 无限，防死循环可填如 5）',
                        ),
                      ),
                    ],
                    if (type == MacroStepType.systemPower) ...[
                      DropdownButtonFormField<SystemPowerAction>(
                        isExpanded: true,
                        initialValue: powerAction,
                        decoration: const InputDecoration(labelText: '电源操作'),
                        items: SystemPowerAction.values.map((a) {
                          final pv = _powerActionVisual(a);
                          return DropdownMenuItem<SystemPowerAction>(
                            value: a,
                            child: Row(
                              children: [
                                Icon(pv.icon, size: 17, color: pv.color),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(a.label, overflow: TextOverflow.ellipsis),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (v) {
                          if (v != null && v != powerAction) {
                            setLocal(() {
                              final prevDefault = powerAction.defaultDelaySec.toString();
                              powerAction = v;
                              if (powerDelayCtrl.text.trim() == prevDefault) {
                                powerDelayCtrl.text = v.defaultDelaySec.toString();
                              }
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 6),
                      Text(
                        powerAction.shortDesc,
                        style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: powerDelayCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '执行前倒计时 (秒，0 = 立即执行，期间按停止热键可取消)',
                        ),
                      ),
                      if (powerAction == SystemPowerAction.shutdown) ...[
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('强制关闭未响应程序 (EWX_FORCE)', style: TextStyle(fontSize: 13)),
                          subtitle: const Text(
                            '挂机游戏未退出时建议开启，避免被保存弹窗拦截关机',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: powerForce,
                          onChanged: (v) => setLocal(() => powerForce = v),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _powerActionVisual(powerAction).color.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _powerActionVisual(powerAction).color.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          '提示：关机 / 休眠 / 睡眠执行后会自动停止宏回放；倒计时期间可随时按停止热键取消。'
                          '休眠需要系统已开启休眠功能（powercfg /h on），否则建议改用「电脑睡眠」。',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Theme.of(ctx).textTheme.bodySmall?.color,
                          ),
                        ),
                      ),
                    ],
                    if (type == MacroStepType.swipe) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: swipeX1Ctrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '起点 X'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: swipeY1Ctrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '起点 Y'),
                            ),
                          ),
                          if (store.isAdbTarget) ...[
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: '从手机画面选起点',
                              onPressed: () async {
                                final pt = await showPhonePointPickerDialog(
                                  ctx,
                                  store,
                                  title: '点击选取滑动起点',
                                );
                                if (pt != null && ctx.mounted) {
                                  setLocal(() {
                                    swipeX1Ctrl.text = pt.x.toString();
                                    swipeY1Ctrl.text = pt.y.toString();
                                  });
                                }
                              },
                              icon: const Icon(Icons.my_location_rounded, size: 16),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: swipeX2Ctrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '终点 X'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: swipeY2Ctrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '终点 Y'),
                            ),
                          ),
                          if (store.isAdbTarget) ...[
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: '从手机画面选终点',
                              onPressed: () async {
                                final pt = await showPhonePointPickerDialog(
                                  ctx,
                                  store,
                                  title: '点击选取滑动终点',
                                );
                                if (pt != null && ctx.mounted) {
                                  setLocal(() {
                                    swipeX2Ctrl.text = pt.x.toString();
                                    swipeY2Ctrl.text = pt.y.toString();
                                  });
                                }
                              },
                              icon: const Icon(Icons.my_location_rounded, size: 16),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: swipeDurCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '滑动时长 (ms，默认 300，拟人回放自动施加缓动与抖动)',
                        ),
                      ),
                    ],
                    if (type == MacroStepType.androidKey) ...[
                      DropdownButtonFormField<AndroidKeyCode>(
                        isExpanded: true,
                        initialValue: androidKey,
                        decoration: const InputDecoration(labelText: '安卓按键 / 息屏指令'),
                        items: AndroidKeyCode.values
                            .map((k) => DropdownMenuItem<AndroidKeyCode>(
                                  value: k,
                                  child: Text(k.label, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setLocal(() => androidKey = v);
                        },
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '仅在已连接 ADB 真机 (scrcpy) 模式下生效；「息屏挂机」可关闭手机背光但保持画面流与触控正常运行。',
                        style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
                      ),
                    ],
                    if (hasPressDuration) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: pressMsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: '按下抬起间隔 (ms)'),
                            ),
                          ),
                          if (hasDoubleGap) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: gapMsCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(labelText: '两次单击间隔 (ms)'),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '开启底部「拟人回放」时，按压与双击间隔会自动施加拟人抖动',
                        style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () {
                  final xVal = int.tryParse(xCtrl.text.trim());
                  final yVal = int.tryParse(yCtrl.text.trim());
                  final pressMs =
                      (int.tryParse(pressMsCtrl.text.trim()) ?? 35).clamp(5, 10000);
                  final gapMs =
                      (int.tryParse(gapMsCtrl.text.trim()) ?? 70).clamp(10, 10000);
                  final offX = int.tryParse(offXCtrl.text.trim()) ?? 0;
                  final offY = int.tryParse(offYCtrl.text.trim()) ?? 0;
                  final MacroStep step;
                  switch (type) {
                    case MacroStepType.delay:
                      step = MacroStep.delay(
                        (int.tryParse(msCtrl.text.trim()) ?? 100).clamp(1, 3600000),
                      );
                    case MacroStepType.mouseMove:
                      step = MacroStep.mouseMove(
                        xVal ?? 0,
                        yVal ?? 0,
                        jitter: jitterDraft.buildConfig(isVision: false),
                      );
                    case MacroStepType.mouseClick:
                      step = MacroStep.mouseClick(
                        button: button,
                        x: xVal,
                        y: yVal,
                        pressMs: pressMs,
                        jitter: jitterDraft.buildConfig(isVision: false),
                      );
                    case MacroStepType.mouseDoubleClick:
                      step = MacroStep.mouseDoubleClick(
                        button: button,
                        x: xVal,
                        y: yVal,
                        pressMs: pressMs,
                        gapMs: gapMs,
                        jitter: jitterDraft.buildConfig(isVision: false),
                      );
                    case MacroStepType.mouseDown:
                      step = MacroStep.mouseDown(
                        button: button,
                        x: xVal,
                        y: yVal,
                        jitter: jitterDraft.buildConfig(isVision: false),
                      );
                    case MacroStepType.mouseUp:
                      step = MacroStep.mouseUp(
                        button: button,
                        x: xVal,
                        y: yVal,
                        jitter: jitterDraft.buildConfig(isVision: false),
                      );
                    case MacroStepType.mouseWheel:
                      step = MacroStep.mouseWheel(int.tryParse(deltaCtrl.text.trim()) ?? 120);
                    case MacroStepType.keyTap:
                      step = MacroStep.keyTap(key, pressMs: pressMs);
                    case MacroStepType.keyDoubleTap:
                      step = MacroStep.keyDoubleTap(key, pressMs: pressMs, gapMs: gapMs);
                    case MacroStepType.keyDown:
                      step = MacroStep.keyDown(key);
                    case MacroStepType.keyUp:
                      step = MacroStep.keyUp(key);
                    case MacroStepType.clickText:
                      step = MacroStep.clickText(
                        text: visionDraft.textCtrl.text.trim(),
                        region: visionDraft.currentRoi(),
                        button: button,
                        doubleClick: doubleClick,
                        pressMs: pressMs,
                        gapMs: gapMs,
                        offsetX: offX,
                        offsetY: offY,
                        jitter: jitterDraft.buildConfig(isVision: true),
                      );
                    case MacroStepType.clickImage:
                      step = MacroStep.clickImage(
                        templatePath: visionDraft.templatePathCtrl.text.trim(),
                        region: visionDraft.currentRoi(),
                        threshold: visionDraft.threshold,
                        button: button,
                        doubleClick: doubleClick,
                        pressMs: pressMs,
                        gapMs: gapMs,
                        offsetX: offX,
                        offsetY: offY,
                        jitter: jitterDraft.buildConfig(isVision: true),
                      );
                    case MacroStepType.conditional:
                      final timeoutMs =
                          (int.tryParse(timeoutMsCtrl.text.trim()) ?? 10000).clamp(100, 3600000);
                      final pollMs =
                          (int.tryParse(pollMsCtrl.text.trim()) ?? 250).clamp(50, 10000);
                      final branches = branchEntries.map((e) => e.buildBranch()).toList();
                      step = MacroStep.conditional(
                        branches: branches,
                        timeoutMs: timeoutMs,
                        pollIntervalMs: pollMs,
                        elseSteps: preservedElseSteps,
                        elseFlow: elseFlow,
                      );
                    case MacroStepType.label:
                      step = MacroStep.label(labelNameCtrl.text.trim());
                    case MacroStepType.gotoStep:
                      step = MacroStep.gotoStep(
                        targetLabel: targetLabelCtrl.text.trim(),
                        maxJumps: (int.tryParse(maxJumpsCtrl.text.trim()) ?? 0).clamp(0, 100000),
                      );
                    case MacroStepType.systemPower:
                      step = MacroStep.systemPower(
                        powerAction: powerAction,
                        powerDelaySec:
                            (int.tryParse(powerDelayCtrl.text.trim()) ?? powerAction.defaultDelaySec)
                                .clamp(0, 3600),
                        powerForce: powerAction == SystemPowerAction.shutdown && powerForce,
                      );
                    case MacroStepType.swipe:
                      step = MacroStep.swipe(
                        swipeX1: int.tryParse(swipeX1Ctrl.text.trim()) ?? 0,
                        swipeY1: int.tryParse(swipeY1Ctrl.text.trim()) ?? 0,
                        swipeX2: int.tryParse(swipeX2Ctrl.text.trim()) ?? 0,
                        swipeY2: int.tryParse(swipeY2Ctrl.text.trim()) ?? 0,
                        swipeDurationMs:
                            (int.tryParse(swipeDurCtrl.text.trim()) ?? 300).clamp(30, 10000),
                      );
                    case MacroStepType.androidKey:
                      step = MacroStep.androidKey(androidKey: androidKey);
                  }
                  onSave(step);
                  Navigator.pop(ctx);
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStepWidget(
    BuildContext context,
    MacroScript macro, {
    required MacroStep step,
    required int index,
    required int total,
    required int depth,
    required bool showDragHandle,
    required ValueChanged<MacroStep> onReplace,
    required VoidCallback onMoveUp,
    required VoidCallback onMoveDown,
    required VoidCallback onDelete,
  }) {
    if (step.type == MacroStepType.conditional) {
      return _ConditionalStepCard(
        key: depth == 0 ? ValueKey('${macro.id}_step_$index') : null,
        index: index,
        depth: depth,
        step: step,
        showDragHandle: showDragHandle,
        canMoveUp: index > 0,
        canMoveDown: index + 1 < total,
        onEditSettings: () => _showStepEditorDialog(
          context,
          macro,
          title: '编辑条件分支 #${index + 1}',
          initial: step,
          allowConditional: depth < 2,
          onSave: onReplace,
        ),
        onMoveUp: onMoveUp,
        onMoveDown: onMoveDown,
        onDelete: onDelete,
        onUpdateConditional: onReplace,
        onAddBranch: () => _showBranchEditorDialog(
          context,
          title: step.branches.isEmpty ? '添加 IF 分支' : '添加 ELSE IF 分支',
          onSave: (branch) {
            onReplace(step.copyWithConditional(branches: [...step.branches, branch]));
          },
        ),
        onEditBranch: (bIdx) => _showBranchEditorDialog(
          context,
          title: bIdx == 0 ? '编辑 IF 分支' : '编辑 ELSE IF #${bIdx + 1} 分支',
          initial: step.branches[bIdx],
          onSave: (updated) {
            final next = List<ConditionBranch>.from(step.branches);
            next[bIdx] = updated;
            onReplace(step.copyWithConditional(branches: next));
          },
        ),
        onEditElse: () => _showElseEditorDialog(
          context,
          timeoutMs: step.timeoutMs,
          pollIntervalMs: step.pollIntervalMs,
          elseFlow: step.elseFlow,
          onSave: (nextTimeout, nextPoll, nextElseFlow) {
            onReplace(
              step.copyWithConditional(
                timeoutMs: nextTimeout,
                pollIntervalMs: nextPoll,
                elseFlow: nextElseFlow,
              ),
            );
          },
        ),
        buildChild: (childStep, childIdx, childTotal, onChildReplace, onChildUp, onChildDown,
                onChildDelete) =>
            _buildStepWidget(
          context,
          macro,
          step: childStep,
          index: childIdx,
          total: childTotal,
          depth: depth + 1,
          showDragHandle: false,
          onReplace: onChildReplace,
          onMoveUp: onChildUp,
          onMoveDown: onChildDown,
          onDelete: onChildDelete,
        ),
        onAddBranchStep: (bIdx) => _showStepEditorDialog(
          context,
          macro,
          title: bIdx == 0 ? '添加 IF 分支步骤' : '添加 ELSE IF #${bIdx + 1} 步骤',
          allowConditional: depth + 1 < 2,
          onSave: (added) {
            final next = List<ConditionBranch>.from(step.branches);
            next[bIdx] = next[bIdx].copyWith(steps: [...next[bIdx].steps, added]);
            onReplace(step.copyWithConditional(branches: next));
          },
        ),
        onAddElseStep: () => _showStepEditorDialog(
          context,
          macro,
          title: '添加超时 (ELSE) 步骤',
          allowConditional: depth + 1 < 2,
          onSave: (added) {
            onReplace(step.copyWithConditional(elseSteps: [...step.elseSteps, added]));
          },
        ),
      );
    }

    return _StepRow(
      key: depth == 0 ? ValueKey('${macro.id}_step_$index') : null,
      index: index,
      step: step,
      showDragHandle: showDragHandle,
      canMoveUp: index > 0,
      canMoveDown: index + 1 < total,
      onEdit: () => _showStepEditorDialog(
        context,
        macro,
        title: '编辑步骤 #${index + 1}',
        initial: step,
        allowConditional: depth < 2,
        onSave: onReplace,
      ),
      onMoveUp: onMoveUp,
      onMoveDown: onMoveDown,
      onDelete: onDelete,
    );
  }

  @override
  Widget build(BuildContext context) {
    final macro = store.selectedMacro;
    final recOpts = store.recordOptions;
    final snap = store.snapshot;
    final recKey = KeyCatalog.labelOfVk(store.settings.hotkeys.toggleRecord.vkCode);
    final playKey = KeyCatalog.labelOfVk(store.settings.hotkeys.togglePlay.vkCode);
    final theme = Theme.of(context);

    return Row(
      children: [
        // Left Macro Library column
        Container(
          width: 224,
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: theme.dividerColor)),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('宏脚本库', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const Spacer(),
                  IconButton(
                    tooltip: '导入 JSON',
                    onPressed: () => _importDialog(context),
                    icon: const Icon(Icons.file_upload_outlined, size: 18),
                  ),
                  IconButton(
                    tooltip: '新建空白宏',
                    onPressed: () => _createMacroDialog(context),
                    icon: const Icon(Icons.add_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: store.macros.isEmpty
                    ? Center(
                        child: Text(
                          '暂无宏脚本\n点击「开始录制」\n或右上角「+」创建',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: theme.hintColor),
                        ),
                      )
                    : ListView.separated(
                        itemCount: store.macros.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (ctx, i) {
                          final item = store.macros[i];
                          final selected = item.id == store.selectedMacroId;
                          return Material(
                            color: selected
                                ? AppTheme.seedColor.withValues(alpha: 0.16)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => store.selectMacro(item.id),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                        color: selected ? AppTheme.seedColor : null,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${item.steps.length} 步 · ${(item.totalDelayMs / 1000).toStringAsFixed(1)}s',
                                      style: TextStyle(fontSize: 11, color: theme.hintColor),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        // Right Recording + Timeline Editor + Playback Panel
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Recording Toolbar Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: store.toggleRecording,
                              icon: Icon(
                                snap.isRecording
                                    ? Icons.stop_rounded
                                    : Icons.fiber_manual_record_rounded,
                                size: 17,
                              ),
                              label: Text(
                                snap.isRecording ? '停止录制 ($recKey)' : '开始录制 ($recKey)',
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.statusRecording,
                                foregroundColor: Colors.white,
                              ),
                            ),
                            if (macro != null)
                              FilledButton.tonalIcon(
                                onPressed: snap.isBusy ? null : store.playSelectedMacro,
                                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                label: Text('回放宏 ($playKey)'),
                              ),
                            if (snap.isRecording)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppTheme.statusRecording.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '正在捕获: ${snap.recordedEventCount} 条事件',
                                  style: monoStyle(
                                    fontSize: 12,
                                    color: AppTheme.statusRecording,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilterChip(
                              label: const Text('录制键盘'),
                              selected: recOpts.recordKeyboard,
                              onSelected: (v) =>
                                  store.updateRecordOptions(recOpts.copyWith(recordKeyboard: v)),
                            ),
                            FilterChip(
                              label: const Text('录制点击'),
                              selected: recOpts.recordMouseClicks,
                              onSelected: (v) => store.updateRecordOptions(
                                  recOpts.copyWith(recordMouseClicks: v)),
                            ),
                            FilterChip(
                              label: const Text('录制滚轮'),
                              selected: recOpts.recordMouseWheel,
                              onSelected: (v) => store.updateRecordOptions(
                                  recOpts.copyWith(recordMouseWheel: v)),
                            ),
                            FilterChip(
                              label: Text('录制鼠标轨迹 (${recOpts.moveThrottleMs}ms/${recOpts.moveMinDistancePx}px)'),
                              selected: recOpts.recordMouseMove,
                              onSelected: (v) => store.updateRecordOptions(
                                  recOpts.copyWith(recordMouseMove: v)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Step Timeline Editor
                Expanded(
                  child: macro == null
                      ? Card(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.movie_creation_outlined,
                                    size: 46, color: theme.hintColor),
                                const SizedBox(height: 10),
                                Text(
                                  '按下「开始录制 ($recKey)」即可在游戏内录制鼠键操作',
                                  style: TextStyle(color: theme.hintColor),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '录制时按需挂载低级钩子，停止瞬间自动卸载，并自动闭合未松开的按键',
                                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Card(
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: Wrap(
                                    spacing: 4,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    alignment: WrapAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${macro.name}（${macro.steps.length} 步）',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700),
                                    ),
                                    Wrap(
                                      spacing: 2,
                                      runSpacing: 2,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        TextButton.icon(
                                          onPressed: () => _showStepEditorDialog(
                                            context,
                                            macro,
                                            title: '插入步骤',
                                            onSave: (added) {
                                              final next = [...macro.steps, added];
                                              store.updateSelectedMacro(macro.copyWith(steps: next));
                                            },
                                          ),
                                          icon: const Icon(Icons.add_rounded, size: 16),
                                          label: const Text('插入步骤'),
                                        ),
                                        TextButton.icon(
                                          onPressed: macro.steps.isEmpty
                                              ? null
                                              : () => _scaleDelaysDialog(context),
                                          icon: const Icon(Icons.speed_rounded, size: 16),
                                          label: const Text('缩放延迟'),
                                        ),
                                        IconButton(
                                          tooltip: '重命名',
                                          onPressed: () => _renameMacroDialog(context, macro),
                                          icon: const Icon(Icons.edit_outlined, size: 18),
                                        ),
                                        IconButton(
                                          tooltip: '复制',
                                      onPressed: store.duplicateSelectedMacro,
                                      icon: const Icon(Icons.content_copy_rounded, size: 17),
                                    ),
                                    IconButton(
                                      tooltip: '导出 JSON',
                                      onPressed: () => _exportDialog(context, macro),
                                      icon: const Icon(Icons.file_download_outlined, size: 18),
                                    ),
                                        IconButton(
                                          tooltip: '删除宏',
                                          onPressed: store.deleteSelectedMacro,
                                          icon: const Icon(Icons.delete_outline_rounded,
                                              size: 18, color: AppTheme.statusRecording),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                ),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child: macro.steps.isEmpty
                                    ? Center(
                                        child: Text('当前宏没有步骤，可点击「插入步骤」添加',
                                            style: TextStyle(color: theme.hintColor)),
                                      )
                                    : ReorderableListView.builder(
                                        buildDefaultDragHandles: false,
                                        itemCount: macro.steps.length,
                                        proxyDecorator: (child, index, animation) {
                                          return Material(
                                            elevation: 6,
                                            color: theme.cardTheme.color,
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(6),
                                              side: const BorderSide(color: AppTheme.seedColor),
                                            ),
                                            child: child,
                                          );
                                        },
                                        onReorderItem: (oldIndex, newIndex) {
                                          final next = List<MacroStep>.from(macro.steps);
                                          final moved = next.removeAt(oldIndex);
                                          next.insert(newIndex, moved);
                                          store.updateSelectedMacro(macro.copyWith(steps: next));
                                        },
                                        itemBuilder: (ctx, i) {
                                          final step = macro.steps[i];
                                          return _buildStepWidget(
                                            context,
                                            macro,
                                            step: step,
                                            index: i,
                                            total: macro.steps.length,
                                            depth: 0,
                                            showDragHandle: true,
                                            onReplace: (updated) {
                                              final next = List<MacroStep>.from(macro.steps);
                                              next[i] = updated;
                                              store.updateSelectedMacro(macro.copyWith(steps: next));
                                            },
                                            onMoveUp: () {
                                              final next = List<MacroStep>.from(macro.steps);
                                              final tmp = next[i - 1];
                                              next[i - 1] = next[i];
                                              next[i] = tmp;
                                              store.updateSelectedMacro(macro.copyWith(steps: next));
                                            },
                                            onMoveDown: () {
                                              final next = List<MacroStep>.from(macro.steps);
                                              final tmp = next[i + 1];
                                              next[i + 1] = next[i];
                                              next[i] = tmp;
                                              store.updateSelectedMacro(macro.copyWith(steps: next));
                                            },
                                            onDelete: () {
                                              final next = List<MacroStep>.from(macro.steps)
                                                ..removeAt(i);
                                              store.updateSelectedMacro(macro.copyWith(steps: next));
                                            },
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                        ),
                ),
                if (macro != null) ...[
                  const SizedBox(height: 12),
                  _PlaybackPanel(store: store, macro: macro),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  final int index;
  final MacroStep step;
  final bool showDragHandle;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onEdit;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;

  const _StepRow({
    super.key,
    required this.index,
    required this.step,
    required this.showDragHandle,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onEdit,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final visual = _visualFor(step.type);
    final theme = Theme.of(context);
    final isLabel = step.type == MacroStepType.label;
    final isGoto = step.type == MacroStepType.gotoStep;
    final isPower = step.type == MacroStepType.systemPower;
    final powerVis = isPower ? _powerActionVisual(step.powerAction) : null;
    final rowIcon = powerVis?.icon ?? visual.icon;
    final rowColor = powerVis?.color ?? visual.color;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isLabel
            ? const Color(0xFFEC4899).withValues(alpha: 0.06)
            : isGoto
                ? const Color(0xFFF43F5E).withValues(alpha: 0.05)
                : powerVis?.color.withValues(alpha: 0.06),
        border: Border(
          bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          if (showDragHandle)
            ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6, left: 2),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 18,
                    color: theme.hintColor,
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 34,
            child: Text(
              '#${index + 1}',
              style: monoStyle(fontSize: 11.5, color: theme.hintColor),
            ),
          ),
          Icon(rowIcon, size: 16, color: rowColor),
          const SizedBox(width: 10),
          Expanded(
            child: isLabel
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEC4899).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        step.describe(),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFEC4899),
                        ),
                      ),
                    ),
                  )
                : Text(
                    step.describe(),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isGoto ? FontWeight.w600 : FontWeight.normal,
                      color: isGoto ? const Color(0xFFF43F5E) : null,
                    ),
                  ),
          ),
          IconButton(
            tooltip: '编辑',
            visualDensity: VisualDensity.compact,
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 16),
          ),
          IconButton(
            tooltip: '上移',
            visualDensity: VisualDensity.compact,
            onPressed: canMoveUp ? onMoveUp : null,
            icon: const Icon(Icons.arrow_upward_rounded, size: 16),
          ),
          IconButton(
            tooltip: '下移',
            visualDensity: VisualDensity.compact,
            onPressed: canMoveDown ? onMoveDown : null,
            icon: const Icon(Icons.arrow_downward_rounded, size: 16),
          ),
          IconButton(
            tooltip: '删除',
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: const Icon(Icons.close_rounded, size: 16),
          ),
        ],
      ),
    );
  }
}

typedef _ChildBuilder = Widget Function(
  MacroStep childStep,
  int childIdx,
  int childTotal,
  ValueChanged<MacroStep> onReplace,
  VoidCallback onMoveUp,
  VoidCallback onMoveDown,
  VoidCallback onDelete,
);

class _ConditionalStepCard extends StatelessWidget {
  final int index;
  final int depth;
  final MacroStep step;
  final bool showDragHandle;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onEditSettings;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;
  final ValueChanged<MacroStep> onUpdateConditional;
  final VoidCallback onAddBranch;
  final ValueChanged<int> onEditBranch;
  final VoidCallback onEditElse;
  final ValueChanged<int> onAddBranchStep;
  final VoidCallback onAddElseStep;
  final _ChildBuilder buildChild;

  const _ConditionalStepCard({
    super.key,
    required this.index,
    required this.depth,
    required this.step,
    required this.showDragHandle,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onEditSettings,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
    required this.onUpdateConditional,
    required this.onAddBranch,
    required this.onEditBranch,
    required this.onEditElse,
    required this.onAddBranchStep,
    required this.onAddElseStep,
    required this.buildChild,
  });

  Widget _buildBranchSection(BuildContext context, int bIdx) {
    final theme = Theme.of(context);
    final branch = step.branches[bIdx];
    final accent = _branchAccents[bIdx % _branchAccents.length];
    final tag = bIdx == 0 ? 'IF' : 'ELSE IF #${bIdx + 1}';

    return Container(
      margin: const EdgeInsets.only(left: 26, right: 10, bottom: 7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: '点击修改该分支条件',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => onEditBranch(bIdx),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                tag,
                                style: monoStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                            if (branch.conditions.length > 1) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: accent.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Text(
                                  branch.matchMode.badge,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${branch.describeConditions()} · 随后: ${branch.flow.label}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  onPressed: () => onAddBranchStep(bIdx),
                  icon: const Icon(Icons.add_rounded, size: 14),
                  label: const Text('步骤', style: TextStyle(fontSize: 11.5)),
                ),
                if (step.branches.length > 1) ...[
                  IconButton(
                    tooltip: '上移分支',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    onPressed: bIdx > 0
                        ? () {
                            final next = List<ConditionBranch>.from(step.branches);
                            final tmp = next[bIdx - 1];
                            next[bIdx - 1] = next[bIdx];
                            next[bIdx] = tmp;
                            onUpdateConditional(step.copyWithConditional(branches: next));
                          }
                        : null,
                    icon: const Icon(Icons.arrow_upward_rounded, size: 14.5),
                  ),
                  IconButton(
                    tooltip: '下移分支',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    onPressed: bIdx + 1 < step.branches.length
                        ? () {
                            final next = List<ConditionBranch>.from(step.branches);
                            final tmp = next[bIdx + 1];
                            next[bIdx + 1] = next[bIdx];
                            next[bIdx] = tmp;
                            onUpdateConditional(step.copyWithConditional(branches: next));
                          }
                        : null,
                    icon: const Icon(Icons.arrow_downward_rounded, size: 14.5),
                  ),
                  IconButton(
                    tooltip: '删除分支',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      final next = List<ConditionBranch>.from(step.branches)..removeAt(bIdx);
                      onUpdateConditional(step.copyWithConditional(branches: next));
                    },
                    icon: const Icon(Icons.close_rounded, size: 14.5),
                  ),
                ],
              ],
            ),
          ),
          if (branch.steps.isNotEmpty) ...[
            Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
            for (var i = 0; i < branch.steps.length; i++)
              buildChild(
                branch.steps[i],
                i,
                branch.steps.length,
                (updated) {
                  final nextBranches = List<ConditionBranch>.from(step.branches);
                  final nextSteps = List<MacroStep>.from(branch.steps);
                  nextSteps[i] = updated;
                  nextBranches[bIdx] = branch.copyWith(steps: nextSteps);
                  onUpdateConditional(step.copyWithConditional(branches: nextBranches));
                },
                () {
                  final nextBranches = List<ConditionBranch>.from(step.branches);
                  final nextSteps = List<MacroStep>.from(branch.steps);
                  final tmp = nextSteps[i - 1];
                  nextSteps[i - 1] = nextSteps[i];
                  nextSteps[i] = tmp;
                  nextBranches[bIdx] = branch.copyWith(steps: nextSteps);
                  onUpdateConditional(step.copyWithConditional(branches: nextBranches));
                },
                () {
                  final nextBranches = List<ConditionBranch>.from(step.branches);
                  final nextSteps = List<MacroStep>.from(branch.steps);
                  final tmp = nextSteps[i + 1];
                  nextSteps[i + 1] = nextSteps[i];
                  nextSteps[i] = tmp;
                  nextBranches[bIdx] = branch.copyWith(steps: nextSteps);
                  onUpdateConditional(step.copyWithConditional(branches: nextBranches));
                },
                () {
                  final nextBranches = List<ConditionBranch>.from(step.branches);
                  final nextSteps = List<MacroStep>.from(branch.steps)..removeAt(i);
                  nextBranches[bIdx] = branch.copyWith(steps: nextSteps);
                  onUpdateConditional(step.copyWithConditional(branches: nextBranches));
                },
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildElseSection(BuildContext context) {
    final theme = Theme.of(context);
    const accent = AppTheme.statusWarning;
    return Container(
      margin: const EdgeInsets.only(left: 26, right: 10, bottom: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: const Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: '点击修改超时 (ELSE) 设置',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: onEditElse,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'ELSE',
                                style: monoStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '全部超时未命中 (${step.elseSteps.length}) · 随后: ${step.elseFlow.label}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  onPressed: onAddElseStep,
                  icon: const Icon(Icons.add_rounded, size: 14),
                  label: const Text('超时步骤', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ),
          if (step.elseSteps.isNotEmpty) ...[
            Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
            for (var i = 0; i < step.elseSteps.length; i++)
              buildChild(
                step.elseSteps[i],
                i,
                step.elseSteps.length,
                (updated) {
                  final next = List<MacroStep>.from(step.elseSteps);
                  next[i] = updated;
                  onUpdateConditional(step.copyWithConditional(elseSteps: next));
                },
                () {
                  final next = List<MacroStep>.from(step.elseSteps);
                  final tmp = next[i - 1];
                  next[i - 1] = next[i];
                  next[i] = tmp;
                  onUpdateConditional(step.copyWithConditional(elseSteps: next));
                },
                () {
                  final next = List<MacroStep>.from(step.elseSteps);
                  final tmp = next[i + 1];
                  next[i + 1] = next[i];
                  next[i] = tmp;
                  onUpdateConditional(step.copyWithConditional(elseSteps: next));
                },
                () {
                  final next = List<MacroStep>.from(step.elseSteps)..removeAt(i);
                  onUpdateConditional(step.copyWithConditional(elseSteps: next));
                },
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visual = _visualFor(MacroStepType.conditional);
    final theme = Theme.of(context);
    final timeoutS = (step.timeoutMs / 1000).toStringAsFixed(1);

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B).withValues(alpha: depth == 0 ? 0.04 : 0.03),
        border: Border(
          bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.6)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                if (showDragHandle)
                  ReorderableDragStartListener(
                    index: index,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6, left: 2),
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 18,
                          color: theme.hintColor,
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 34,
                  child: Text(
                    '#${index + 1}',
                    style: monoStyle(fontSize: 11.5, color: theme.hintColor),
                  ),
                ),
                Icon(visual.icon, size: 16, color: visual.color),
                const SizedBox(width: 10),
                Expanded(
                  child: Tooltip(
                    message: '点击编辑条件分支与超时设置',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: onEditSettings,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                        child: Text(
                          '条件分支（${step.branches.length} 个分支 · 公共超时 ${timeoutS}s · 轮询 ${step.pollIntervalMs}ms）',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  ),
                  onPressed: onAddBranch,
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: Text(
                    step.branches.isEmpty ? 'IF' : 'ELSE IF',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                IconButton(
                  tooltip: '编辑条件分支',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEditSettings,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                ),
                IconButton(
                  tooltip: '上移',
                  visualDensity: VisualDensity.compact,
                  onPressed: canMoveUp ? onMoveUp : null,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                ),
                IconButton(
                  tooltip: '下移',
                  visualDensity: VisualDensity.compact,
                  onPressed: canMoveDown ? onMoveDown : null,
                  icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                ),
                IconButton(
                  tooltip: '删除',
                  visualDensity: VisualDensity.compact,
                  onPressed: onDelete,
                  icon: const Icon(Icons.close_rounded, size: 16),
                ),
              ],
            ),
          ),
          if (step.branches.isEmpty)
            Container(
              margin: const EdgeInsets.only(left: 26, right: 10, bottom: 7),
              decoration: BoxDecoration(
                color: _branchAccents.first.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _branchAccents.first.withValues(alpha: 0.35),
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onAddBranch,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.add_circle_outline_rounded,
                        size: 16,
                        color: _branchAccents.first,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '尚未配置条件分支，点击添加 IF 条件',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _branchAccents.first,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            for (var i = 0; i < step.branches.length; i++) _buildBranchSection(context, i),
          _buildElseSection(context),
        ],
      ),
    );
  }
}

class _PlaybackPanel extends StatelessWidget {
  final AppStore store;
  final MacroScript macro;
  const _PlaybackPanel({required this.store, required this.macro});

  @override
  Widget build(BuildContext context) {
    final pb = macro.playback;
    final loop = pb.loopMode;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Wrap(
          spacing: 16,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('倍速 ${pb.speed.toStringAsFixed(2)}x', style: monoStyle(fontSize: 12.5)),
                SizedBox(
                  width: 120,
                  child: Slider(
                    value: pb.speed,
                    min: 0.25,
                    max: 4.0,
                    divisions: 15,
                    onChanged: (v) => store.updateSelectedMacro(
                      macro.copyWith(playback: pb.copyWith(speed: v)),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('循环：', style: TextStyle(fontSize: 12.5)),
                ChoiceChip(
                  label: const Text('单次'),
                  selected: loop.type == StopConditionType.count && loop.maxCount == 1,
                  onSelected: (_) => store.updateSelectedMacro(
                    macro.copyWith(playback: pb.copyWith(loopMode: const StopCondition.count(1))),
                  ),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('5 次'),
                  selected: loop.type == StopConditionType.count && loop.maxCount == 5,
                  onSelected: (_) => store.updateSelectedMacro(
                    macro.copyWith(playback: pb.copyWith(loopMode: const StopCondition.count(5))),
                  ),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('无限'),
                  selected: loop.type == StopConditionType.infinite,
                  onSelected: (_) => store.updateSelectedMacro(
                    macro.copyWith(playback: pb.copyWith(loopMode: const StopCondition.infinite())),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('平滑移动：', style: TextStyle(fontSize: 12.5)),
                for (final p in MouseMoveProfile.values) ...[
                  ChoiceChip(
                    label: Text(p.label),
                    selected: pb.mouseMoveProfile == p,
                    onSelected: (_) => store.updateSelectedMacro(
                      macro.copyWith(playback: pb.copyWith(mouseMoveProfile: p)),
                    ),
                  ),
                  if (p != MouseMoveProfile.values.last) const SizedBox(width: 4),
                ],
              ],
            ),
            Tooltip(
              message:
                  '默认拟人参数：延迟 ±${pb.delayJitterPercent}% · 坐标 ±${pb.coordJitterPx}px · 视觉框内 ${pb.visionClickRatio}%${pb.visionMaxJitterPx > 0 ? ' (≤${pb.visionMaxJitterPx}px)' : ''}',
              child: FilterChip(
                label: const Text('拟人回放'),
                selected: pb.humanize,
                onSelected: (v) => store.updateSelectedMacro(
                  macro.copyWith(playback: pb.copyWith(humanize: v)),
                ),
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              onPressed: () => _showHumanizeSettingsDialog(context, store, macro),
              icon: const Icon(Icons.tune_rounded, size: 15),
              label: const Text('拟人参数', style: TextStyle(fontSize: 12)),
            ),
            Tooltip(
              message: '回放时在屏幕上标记识别区域、命中框与实际可点击抖动范围，下一步出现时替换上一步',
              child: FilterChip(
                avatar: const Icon(Icons.crop_free_rounded, size: 15),
                label: const Text('屏幕标记'),
                selected: pb.showVisualOverlay,
                onSelected: (v) => store.updateSelectedMacro(
                  macro.copyWith(playback: pb.copyWith(showVisualOverlay: v)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showHumanizeSettingsDialog(
  BuildContext context,
  AppStore store,
  MacroScript macro,
) async {
  final pb = macro.playback;
  var delayPct = pb.delayJitterPercent;
  var coordPx = pb.coordJitterPx;
  var visionRatio = pb.visionClickRatio;
  final maxPxCtrl = TextEditingController(text: pb.visionMaxJitterPx.toString());

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('宏级拟人抖动参数'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '以下为当前宏脚本的默认拟人参数；单个点击步骤可在其编辑弹窗中单独覆盖或设为「精准点击」。',
                  style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('延迟时间抖动 ±$delayPct%', style: monoStyle(fontSize: 12.5)),
                    Expanded(
                      child: Slider(
                        value: delayPct.clamp(0, 50).toDouble(),
                        min: 0,
                        max: 50,
                        divisions: 50,
                        onChanged: (v) => setLocal(() => delayPct = v.round()),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text('固定坐标默认 ±${coordPx}px', style: monoStyle(fontSize: 12.5)),
                    Expanded(
                      child: Slider(
                        value: coordPx.clamp(0, 80).toDouble(),
                        min: 0,
                        max: 80,
                        divisions: 80,
                        onChanged: (v) => setLocal(() => coordPx = v.round()),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text('识别框内安全比例 $visionRatio%', style: monoStyle(fontSize: 12.5)),
                    Expanded(
                      child: Slider(
                        value: visionRatio.clamp(0, 100).toDouble(),
                        min: 0,
                        max: 100,
                        divisions: 20,
                        onChanged: (v) => setLocal(() => visionRatio = v.round()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: maxPxCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '视觉框内最大抖动像素上限 (0 = 不限)',
                    hintText: '例如：12（避免大块文字/图片抖动幅度过大）',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final maxPx = (int.tryParse(maxPxCtrl.text.trim()) ?? 0).clamp(0, 200);
              store.updateSelectedMacro(
                macro.copyWith(
                  playback: macro.playback.copyWith(
                    delayJitterPercent: delayPct,
                    coordJitterPx: coordPx,
                    visionClickRatio: visionRatio,
                    visionMaxJitterPx: maxPx,
                  ),
                ),
              );
              Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}
