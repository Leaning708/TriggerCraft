import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/key_codes.dart';
import '../ffi/native_bridge.dart';
import '../models/app_settings.dart';
import '../models/device_target.dart';
import '../models/engine_snapshot.dart';
import '../models/macro_script.dart';
import '../models/quick_click_config.dart';
import '../services/font_list_service.dart';

class AppStore extends ChangeNotifier {
  final EngineBridge bridge;
  final bool enablePersistence;
  final FontListService _fontService;

  int _navIndex = 0;
  AppSettings _settings = const AppSettings();
  List<QuickPreset> _presets = _defaultPresets();
  String _activePresetId = 'preset_left_click';
  QuickClickConfig _quickConfig = _defaultPresets().first.config;
  List<MacroScript> _macros = [];
  String? _selectedMacroId;
  RecordOptions _recordOptions = const RecordOptions();
  EngineSnapshot _snapshot = const EngineSnapshot();
  bool _isElevated = false;
  int _pickCountdown = 0;
  String? _uiMessage;
  DeviceStatus _deviceStatus = const DeviceStatus();
  List<AdbDeviceInfo> _adbDevices = const [];
  bool _showPhonePane = true;
  bool _connectingDevice = false;
  bool _pinningTcpip = false;
  bool _hasPairingKey = false;
  String? _deviceError;

  Timer? _pollTimer;
  Timer? _pickTimer;

  AppStore({
    required this.bridge,
    this.enablePersistence = true,
    FontListService? fontService,
  }) : _fontService = fontService ?? FontListService() {
    if (enablePersistence) {
      _loadFromDisk();
    }
    _isElevated = bridge.isElevated();
    _syncAllToBridge();
    _snapshot = bridge.getSnapshot();
    unawaited(_loadFonts());
    if (enablePersistence &&
        bridge.isNativeLoaded &&
        _settings.adbAutoReconnect &&
        ((_settings.lastAdbAddr?.isNotEmpty ?? false) ||
            (_settings.lastAdbSerial?.isNotEmpty ?? false))) {
      unawaited(_autoReconnectOnStartup());
    }
    _pollTimer = Timer.periodic(const Duration(milliseconds: 150), (_) => _poll());
  }

  Future<void> _autoReconnectOnStartup() async {
    final res = await bridge.listAdbDevices();
    _adbDevices = res.devices;
    _hasPairingKey = res.hasPairingKey;
    final lastAddr = _settings.lastAdbAddr;
    final lastSerial = _settings.lastAdbSerial;
    final hasReady = _adbDevices.any((d) =>
        d.isReady &&
        ((lastSerial != null && d.serial == lastSerial) ||
            (lastAddr != null && d.serial == lastAddr)));
    if (!hasReady && lastAddr != null && lastAddr.isNotEmpty) {
      await bridge.connectAdbTcp(lastAddr);
      final res2 = await bridge.listAdbDevices();
      _adbDevices = res2.devices;
      _hasPairingKey = res2.hasPairingKey;
    }
    final match = _adbDevices.where((d) => d.isReady).toList();
    if (match.isEmpty) {
      notifyListeners();
      return;
    }
    final target = match.firstWhere(
      (d) =>
          (lastSerial != null && d.serial == lastSerial) ||
          (lastAddr != null && d.serial == lastAddr),
      orElse: () => match.first,
    );
    await selectAdbDevice(
      target.serial,
      maxSize: _settings.adbMaxSize,
      maxFps: _settings.adbMaxFps,
      turnScreenOff: _settings.adbTurnScreenOff,
    );
  }

  Future<void> _loadFonts() async {
    await _fontService.load();
    notifyListeners();
  }

  List<String> get fontFamilies => _fontService.fontFamilies;

  void updateFontFamily(String? family) {
    updateSettings(_settings.copyWith(fontFamily: family));
  }

  static List<QuickPreset> _defaultPresets() => const [
        QuickPreset(
          id: 'preset_left_click',
          config: QuickClickConfig(
            name: '默认左键连点',
            action: TriggerAction.mouse(
              button: MouseButtonType.left,
              clickType: ClickTypeMode.single,
              position: ClickPosition.followCursor(),
            ),
            timing: TimingConfig(
              intervalMs: 150,
              jitterMs: 20,
              holdDurationMs: 35,
              holdJitterMs: 10,
            ),
            stopCondition: StopCondition.infinite(),
          ),
        ),
        QuickPreset(
          id: 'preset_skill_combo',
          config: QuickClickConfig(
            name: 'Shift+E 技能循环',
            action: TriggerAction.keyboard(
              modifiers: ['LeftShift'],
              key: 'E',
              pressMode: KeyPressModeType.tap,
            ),
            timing: TimingConfig(
              intervalMs: 450,
              jitterMs: 45,
              holdDurationMs: 45,
              holdJitterMs: 12,
            ),
            stopCondition: StopCondition.infinite(),
          ),
        ),
        QuickPreset(
          id: 'preset_auto_run',
          config: QuickClickConfig(
            name: '按住 W 自动前进',
            action: TriggerAction.keyboard(
              modifiers: [],
              key: 'W',
              pressMode: KeyPressModeType.hold,
            ),
            timing: TimingConfig(),
            stopCondition: StopCondition.infinite(),
          ),
        ),
      ];

  // Getters
  int get navIndex => _navIndex;
  AppSettings get settings => _settings;
  List<QuickPreset> get presets => List.unmodifiable(_presets);
  String get activePresetId => _activePresetId;
  QuickClickConfig get quickConfig => _quickConfig;
  List<MacroScript> get macros => List.unmodifiable(_macros);
  String? get selectedMacroId => _selectedMacroId;
  MacroScript? get selectedMacro {
    if (_selectedMacroId == null) return null;
    for (final m in _macros) {
      if (m.id == _selectedMacroId) return m;
    }
    return null;
  }

  RecordOptions get recordOptions => _recordOptions;
  EngineSnapshot get snapshot => _snapshot;
  bool get isElevated => _isElevated || _snapshot.isElevated;
  int get pickCountdown => _pickCountdown;
  String? get uiMessage => _uiMessage;
  DeviceStatus get deviceStatus => _deviceStatus;
  bool get isAdbTarget => _deviceStatus.isAdb;
  List<AdbDeviceInfo> get adbDevices => List.unmodifiable(_adbDevices);
  bool get showPhonePane => _showPhonePane;
  bool get connectingDevice => _connectingDevice;
  bool get pinningTcpip => _pinningTcpip;
  bool get hasPairingKey => _hasPairingKey;
  String? get deviceError => _deviceError;

  String get dataDirPath {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      return '$appData\\TriggerCraft';
    }
    return '${Directory.current.path}\\.triggercraft_data';
  }

  String? get hotkeyConflictWarning {
    final hk = _settings.hotkeys;
    final p = hk.togglePlay.vkCode;
    final r = hk.toggleRecord.vkCode;
    final s = hk.emergencyStop.vkCode;
    if (p == r || p == s || r == s) {
      return '全局热键之间存在重复绑定，请确保「启停 / 录制 / 急停」各不相同。';
    }
    if (!_quickConfig.action.isMouse) {
      final targetVk = KeyCatalog.vkOf(_quickConfig.action.key);
      if (targetVk != 0 && targetVk == p) {
        return '目标按键与全局启停热键 (${KeyCatalog.labelOfVk(p)}) 冲突，连点时会误触停止！';
      }
      if (targetVk != 0 && targetVk == s) {
        return '目标按键与全局急停热键 (${KeyCatalog.labelOfVk(s)}) 冲突，连点时会立即急停！';
      }
    }
    return null;
  }

  void clearUiMessage() {
    _uiMessage = null;
    notifyListeners();
  }

  void _flashMessage(String msg) {
    _uiMessage = msg;
    notifyListeners();
  }

  void setNavIndex(int index) {
    _navIndex = index;
    if (index == 0) {
      bridge.setActiveMode(ActiveMode.quickClicker);
    } else if (index == 1) {
      bridge.setActiveMode(ActiveMode.macroPlayer);
    }
    notifyListeners();
  }

  void _syncAllToBridge() {
    bridge.updateQuickConfig(_quickConfig);
    bridge.updateActiveMacro(selectedMacro);
    bridge.setRecordOptions(_recordOptions);
    bridge.setSoundEnabled(_settings.soundEnabled);
    bridge.setHotkeys(_settings.hotkeys);
    bridge.setHudConfig(_settings.hud);
    bridge.setAdbToolPaths(
      adbPath: _settings.adbPath,
      serverPath: _settings.scrcpyServerPath,
    );
    _syncSavedAddrs();
    _deviceStatus = bridge.getDeviceStatus();
    if (_settings.alwaysOnTop) {
      bridge.setAlwaysOnTop(true);
    }
  }

  void _poll() {
    final snap = bridge.getSnapshot();
    bool changed = snap.status != _snapshot.status ||
        snap.activeMode != _snapshot.activeMode ||
        snap.activeTaskName != _snapshot.activeTaskName ||
        snap.actionCount != _snapshot.actionCount ||
        snap.loopCount != _snapshot.loopCount ||
        (snap.elapsedMs ~/ 200) != (_snapshot.elapsedMs ~/ 200) ||
        snap.recordedEventCount != _snapshot.recordedEventCount ||
        snap.hasRecordedMacro != _snapshot.hasRecordedMacro ||
        snap.isElevated != _snapshot.isElevated ||
        snap.lastError != _snapshot.lastError ||
        snap.prevAction != _snapshot.prevAction ||
        snap.currentAction != _snapshot.currentAction ||
        snap.nextAction != _snapshot.nextAction ||
        snap.currentStepIndex != _snapshot.currentStepIndex ||
        snap.pressedInputs.length != _snapshot.pressedInputs.length ||
        snap.logs.length != _snapshot.logs.length ||
        snap.lastIntervalMs != _snapshot.lastIntervalMs;
    _snapshot = snap;

    if (snap.hasRecordedMacro) {
      final script = bridge.takeRecordedMacro();
      if (script != null) {
        _macros = [script, ..._macros];
        _selectedMacroId = script.id;
        _navIndex = 1;
        bridge.setActiveMode(ActiveMode.macroPlayer);
        bridge.updateActiveMacro(script);
        _saveMacros();
        _flashMessage('录制完成：已保存「${script.name}」（共 ${script.steps.length} 步）');
        changed = true;
      }
    }

    if (_deviceStatus.isAdb) {
      final dst = bridge.getDeviceStatus();
      if (dst.connected != _deviceStatus.connected ||
          dst.videoWidth != _deviceStatus.videoWidth ||
          dst.videoHeight != _deviceStatus.videoHeight ||
          dst.screenOff != _deviceStatus.screenOff ||
          dst.lastError != _deviceStatus.lastError) {
        _deviceStatus = dst;
        changed = true;
      }
    }

    if (changed) {
      notifyListeners();
    }
  }

  // --- Quick Clicker ---
  void updateQuickConfig(QuickClickConfig config, {bool syncPreset = true}) {
    _quickConfig = config;
    if (syncPreset) {
      _presets = _presets
          .map((p) => p.id == _activePresetId ? QuickPreset(id: p.id, config: config) : p)
          .toList();
      _savePresets();
    }
    bridge.updateQuickConfig(config);
    notifyListeners();
  }

  void selectPreset(String id) {
    for (final p in _presets) {
      if (p.id == id) {
        _activePresetId = p.id;
        _quickConfig = p.config;
        bridge.updateQuickConfig(_quickConfig);
        notifyListeners();
        return;
      }
    }
  }

  void saveNewPreset(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final id = 'preset_${DateTime.now().millisecondsSinceEpoch}';
    final cfg = _quickConfig.copyWith(name: trimmed);
    _presets = [..._presets, QuickPreset(id: id, config: cfg)];
    _activePresetId = id;
    _quickConfig = cfg;
    _savePresets();
    bridge.updateQuickConfig(cfg);
    _flashMessage('已保存新预设「$trimmed」');
  }

  void deleteActivePreset() {
    if (_presets.length <= 1) {
      _flashMessage('至少保留一个快捷预设');
      return;
    }
    _presets = _presets.where((p) => p.id != _activePresetId).toList();
    _activePresetId = _presets.first.id;
    _quickConfig = _presets.first.config;
    _savePresets();
    bridge.updateQuickConfig(_quickConfig);
    notifyListeners();
  }

  void startCursorPickCountdown() {
    _pickTimer?.cancel();
    _pickCountdown = 3;
    notifyListeners();
    _pickTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _pickCountdown -= 1;
      if (_pickCountdown <= 0) {
        timer.cancel();
        _pickCountdown = 0;
        final pos = bridge.getCursorPos();
        if (pos != null) {
          final currentJitter = _quickConfig.action.position.isFixed
              ? _quickConfig.action.position.jitterPx
              : 2;
          updateQuickConfig(
            _quickConfig.copyWith(
              action: _quickConfig.action.copyWith(
                position: ClickPosition.fixed(
                  x: pos.x,
                  y: pos.y,
                  jitterPx: currentJitter,
                ),
              ),
            ),
          );
          _flashMessage('已拾取坐标: (${pos.x}, ${pos.y})');
        } else {
          _flashMessage('拾取坐标失败');
        }
      }
      notifyListeners();
    });
  }

  // --- Macro Studio ---
  void updateRecordOptions(RecordOptions opts) {
    _recordOptions = opts;
    bridge.setRecordOptions(opts);
    notifyListeners();
  }

  void selectMacro(String id) {
    _selectedMacroId = id;
    bridge.updateActiveMacro(selectedMacro);
    bridge.setActiveMode(ActiveMode.macroPlayer);
    notifyListeners();
  }

  void createEmptyMacro(String name) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final script = MacroScript(
      id: 'macro_$now',
      name: name.trim().isEmpty ? '新建宏脚本' : name.trim(),
      createdAtMs: now,
      updatedAtMs: now,
      steps: const [
        MacroStep.mouseClick(button: 'Left', pressMs: 35),
      ],
    );
    _macros = [script, ..._macros];
    _selectedMacroId = script.id;
    bridge.updateActiveMacro(script);
    _saveMacros();
    notifyListeners();
  }

  void updateSelectedMacro(MacroScript updated) {
    final stamped = updated.copyWith(
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _macros = _macros.map((m) => m.id == stamped.id ? stamped : m).toList();
    if (_selectedMacroId == stamped.id) {
      bridge.updateActiveMacro(stamped);
    }
    _saveMacros();
    notifyListeners();
  }

  void duplicateSelectedMacro() {
    final current = selectedMacro;
    if (current == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = current.copyWith(
      id: 'macro_$now',
      name: '${current.name} (副本)',
      createdAtMs: now,
      updatedAtMs: now,
    );
    _macros = [copy, ..._macros];
    _selectedMacroId = copy.id;
    bridge.updateActiveMacro(copy);
    _saveMacros();
    notifyListeners();
  }

  void deleteSelectedMacro() {
    final id = _selectedMacroId;
    if (id == null) return;
    _macros = _macros.where((m) => m.id != id).toList();
    _selectedMacroId = _macros.isEmpty ? null : _macros.first.id;
    bridge.updateActiveMacro(selectedMacro);
    _saveMacros();
    notifyListeners();
  }

  String? importMacroJson(String raw) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final now = DateTime.now().millisecondsSinceEpoch;
      final parsed = MacroScript.fromJson(decoded).copyWith(
        id: 'macro_${now}_imp',
        updatedAtMs: now,
      );
      _macros = [parsed, ..._macros];
      _selectedMacroId = parsed.id;
      bridge.updateActiveMacro(parsed);
      _saveMacros();
      _flashMessage('已导入宏「${parsed.name}」');
      return null;
    } catch (e) {
      return 'JSON 格式无效: $e';
    }
  }

  MacroStep _scaleStepDelays(MacroStep s, double factor) {
    if (s.type == MacroStepType.delay) {
      final nextMs = (s.ms * factor).round().clamp(1, 3600000);
      return MacroStep.delay(nextMs);
    }
    if (s.type == MacroStepType.conditional) {
      return s.copyWithConditional(
        branches: s.branches
            .map((b) => b.copyWith(
                  steps: b.steps.map((c) => _scaleStepDelays(c, factor)).toList(),
                ))
            .toList(),
        elseSteps: s.elseSteps.map((c) => _scaleStepDelays(c, factor)).toList(),
      );
    }
    return s;
  }

  void scaleSelectedMacroDelays(double factor) {
    final current = selectedMacro;
    if (current == null) return;
    final scaled = current.steps.map((s) => _scaleStepDelays(s, factor)).toList();
    updateSelectedMacro(current.copyWith(steps: scaled));
    _flashMessage('已将所有等待时间缩放为 ${(factor * 100).round()}%');
  }

  // --- Engine controls ---
  void togglePlay() {
    if (_snapshot.isBusy) {
      bridge.stopAll();
    } else if (_navIndex == 1 && selectedMacro != null) {
      bridge.updateActiveMacro(selectedMacro);
      bridge.setActiveMode(ActiveMode.macroPlayer);
      bridge.startMacroPlayback();
    } else {
      bridge.updateQuickConfig(_quickConfig);
      bridge.setActiveMode(ActiveMode.quickClicker);
      bridge.startQuickClick();
    }
    _poll();
    notifyListeners();
  }

  void playSelectedMacro() {
    final m = selectedMacro;
    if (m == null) {
      _flashMessage('请先新建或录制一个宏脚本');
      return;
    }
    bridge.updateActiveMacro(m);
    bridge.setActiveMode(ActiveMode.macroPlayer);
    bridge.startMacroPlayback();
    _poll();
    notifyListeners();
  }

  void toggleRecording() {
    if (_snapshot.isRecording) {
      bridge.stopRecording();
    } else {
      bridge.setRecordOptions(_recordOptions);
      bridge.startRecording();
    }
    _poll();
    notifyListeners();
  }

  void emergencyStop() {
    bridge.stopAll();
    _poll();
    notifyListeners();
  }

  // --- Settings & HUD ---
  void updateSettings(AppSettings updated) {
    final prevTop = _settings.alwaysOnTop;
    _settings = updated;
    bridge.setSoundEnabled(updated.soundEnabled);
    bridge.setHotkeys(updated.hotkeys);
    bridge.setHudConfig(updated.hud);
    bridge.setAdbToolPaths(
      adbPath: updated.adbPath,
      serverPath: updated.scrcpyServerPath,
    );
    if (prevTop != updated.alwaysOnTop) {
      bridge.setAlwaysOnTop(updated.alwaysOnTop);
    }
    _saveSettings();
    notifyListeners();
  }

  // --- ADB / scrcpy single-device controls ---
  void togglePhonePane() {
    _showPhonePane = !_showPhonePane;
    notifyListeners();
  }

  void _syncSavedAddrs() {
    final set = <String>{};
    for (final d in _settings.savedAdbDevices) {
      if (d.addr.trim().isNotEmpty) set.add(d.addr.trim());
    }
    final last = _settings.lastAdbAddr?.trim();
    if (last != null && last.isNotEmpty) set.add(last);
    bridge.setSavedAdbAddrs(set.toList());
  }

  void _rememberAdbDevice(String addr, {String? model}) {
    final trimmed = addr.trim();
    if (trimmed.isEmpty || !trimmed.contains(':')) return;
    final host = trimmed.substring(0, trimmed.lastIndexOf(':'));
    final existing = _settings.savedAdbDevices;
    String resolvedModel = (model ?? '').trim();
    if (resolvedModel.isEmpty) {
      for (final d in existing) {
        if ((d.addr == trimmed || d.addr.startsWith('$host:')) && d.model.isNotEmpty) {
          resolvedModel = d.model;
          break;
        }
      }
    }
    final updated = <SavedAdbDevice>[
      SavedAdbDevice(addr: trimmed, model: resolvedModel),
      ...existing.where((d) => d.addr != trimmed && !d.addr.startsWith('$host:')),
    ].take(8).toList();
    _settings = _settings.copyWith(savedAdbDevices: updated, lastAdbAddr: trimmed);
    _syncSavedAddrs();
    _saveSettings();
  }

  void removeSavedAdbDevice(String addr) {
    final updated = _settings.savedAdbDevices.where((d) => d.addr != addr).toList();
    _settings = _settings.copyWith(
      savedAdbDevices: updated,
      lastAdbAddr: _settings.lastAdbAddr == addr ? null : _settings.lastAdbAddr,
    );
    _syncSavedAddrs();
    _saveSettings();
    notifyListeners();
  }

  Future<void> refreshAdbDevices() async {
    _deviceError = null;
    _syncSavedAddrs();
    notifyListeners();
    final res = await bridge.listAdbDevices();
    _adbDevices = res.devices;
    _hasPairingKey = res.hasPairingKey;
    if (!res.ok) {
      _deviceError = res.error ?? '枚举 ADB 设备失败';
    }
    notifyListeners();
  }

  Future<bool> connectAdbTcp(String addr) async {
    final trimmed = addr.trim();
    if (trimmed.isEmpty) {
      _deviceError = '请输入 IP:端口，例如 192.168.1.50:5555';
      notifyListeners();
      return false;
    }
    _deviceError = null;
    notifyListeners();
    final res = await bridge.connectAdbTcp(trimmed);
    if (!res.ok) {
      _deviceError = res.error ?? '无线连接失败';
      notifyListeners();
      return false;
    }
    await refreshAdbDevices();
    String? model;
    for (final d in _adbDevices) {
      if (d.serial == trimmed && d.model.isNotEmpty) {
        model = d.model;
        break;
      }
    }
    _rememberAdbDevice(trimmed, model: model);
    _flashMessage(res.message ?? '已连接 $trimmed');
    return true;
  }

  Future<bool> pinDeviceTcpip5555(String serial) async {
    _pinningTcpip = true;
    _deviceError = null;
    notifyListeners();
    String? model;
    for (final d in _adbDevices) {
      if (d.serial == serial && d.model.isNotEmpty) {
        model = d.model;
        break;
      }
    }
    final res = await bridge.enableAdbTcpip5555(serial);
    _pinningTcpip = false;
    if (!res.ok || res.address == null) {
      _deviceError = res.error ?? '固定 5555 端口失败';
      notifyListeners();
      return false;
    }
    final pinned = res.address!;
    _rememberAdbDevice(pinned, model: model);
    _settings = _settings.copyWith(lastAdbSerial: pinned);
    _saveSettings();
    await refreshAdbDevices();
    final connected = await selectAdbDevice(
      pinned,
      maxSize: _settings.adbMaxSize,
      maxFps: _settings.adbMaxFps,
      turnScreenOff: _settings.adbTurnScreenOff,
    );
    if (connected) {
      _flashMessage('已固定端口为 $pinned（设备重启前无需再填动态端口）');
    }
    return connected;
  }

  Future<bool> quickReconnectLastAdb() async {
    _connectingDevice = true;
    _deviceError = null;
    notifyListeners();
    await refreshAdbDevices();
    final lastAddr = _settings.lastAdbAddr;
    final lastSerial = _settings.lastAdbSerial;
    var ready = _adbDevices.where((d) => d.isReady).toList();
    if (ready.isEmpty && lastAddr != null && lastAddr.isNotEmpty) {
      final conn = await bridge.connectAdbTcp(lastAddr);
      if (!conn.ok) {
        _connectingDevice = false;
        _deviceError = conn.error ?? '重连 $lastAddr 失败';
        notifyListeners();
        return false;
      }
      await refreshAdbDevices();
      ready = _adbDevices.where((d) => d.isReady).toList();
    }
    if (ready.isEmpty) {
      _connectingDevice = false;
      _deviceError = '未发现已配对在线设备，请确认手机与电脑在同一 Wi-Fi 且「无线调试」已开启';
      notifyListeners();
      return false;
    }
    final target = ready.firstWhere(
      (d) =>
          (lastSerial != null && d.serial == lastSerial) ||
          (lastAddr != null && d.serial == lastAddr),
      orElse: () => ready.first,
    );
    return selectAdbDevice(
      target.serial,
      maxSize: _settings.adbMaxSize,
      maxFps: _settings.adbMaxFps,
      turnScreenOff: _settings.adbTurnScreenOff,
    );
  }

  Future<bool> pairAdbTcp(String addr, String code) async {
    final trimmedAddr = addr.trim();
    final trimmedCode = code.trim();
    if (trimmedAddr.isEmpty || trimmedCode.isEmpty) {
      _deviceError = '请输入手机配对弹窗中的「IP:端口」和「6 位配对码」';
      notifyListeners();
      return false;
    }
    _deviceError = null;
    notifyListeners();
    final res = await bridge.pairAdbTcp(trimmedAddr, trimmedCode);
    if (!res.ok) {
      _deviceError = res.error ?? '无线配对失败';
      notifyListeners();
      return false;
    }
    await refreshAdbDevices();
    _flashMessage(res.message ?? '配对成功，请使用无线调试主界面的连接端口点击「无线连接」');
    return true;
  }

  Future<bool> selectLocalDevice() async {
    _connectingDevice = true;
    _deviceError = null;
    notifyListeners();
    final res = await bridge.selectTargetDevice(mode: 'local');
    _connectingDevice = false;
    if (res.status != null) {
      _deviceStatus = res.status!;
    } else {
      _deviceStatus = const DeviceStatus();
    }
    _flashMessage('已切换至本机 (Windows)');
    return true;
  }

  Future<bool> selectAdbDevice(
    String serial, {
    int maxSize = 1080,
    int maxFps = 30,
    bool turnScreenOff = false,
  }) async {
    _connectingDevice = true;
    _deviceError = null;
    notifyListeners();
    final res = await bridge.selectTargetDevice(
      mode: 'adb',
      serial: serial,
      maxSize: maxSize,
      maxFps: maxFps,
      turnScreenOff: turnScreenOff,
    );
    _connectingDevice = false;
    if (!res.ok) {
      _deviceError = res.error ?? '连接 scrcpy-server 失败';
      notifyListeners();
      return false;
    }
    _syncSavedAddrs();
    _deviceStatus = res.status ?? bridge.getDeviceStatus();
    _settings = _settings.copyWith(
      lastAdbSerial: serial,
      lastAdbAddr: serial.contains(':') ? serial : _settings.lastAdbAddr,
      adbMaxSize: maxSize,
      adbMaxFps: maxFps,
      adbTurnScreenOff: turnScreenOff,
    );
    _saveSettings();
    _showPhonePane = true;
    _flashMessage('已连接真机「${_deviceStatus.shortLabel}」（scrcpy 实时流）');
    return true;
  }

  void setPhoneDisplayPower(bool on) {
    if (!_deviceStatus.isAdb) return;
    if (bridge.setPhoneDisplayPower(on)) {
      _deviceStatus = bridge.getDeviceStatus();
      notifyListeners();
    }
  }

  void sendAndroidKey(String keyWire) {
    if (!_deviceStatus.isAdb) return;
    bridge.sendAndroidKey(keyWire);
  }

  void sendPhoneTouch(int action, int x, int y) {
    if (!_deviceStatus.isAdb) return;
    bridge.sendPhoneTouchEvent(action, x, y);
  }

  void updateHudConfig(HudConfig hud) {
    updateSettings(_settings.copyWith(hud: hud));
  }

  void toggleHud() {
    final current = _settings.hud;
    updateHudConfig(current.copyWith(enabled: !current.enabled));
  }

  void clearMonitorLogs() {
    bridge.clearMonitorLogs();
    _poll();
    notifyListeners();
  }

  void relaunchAsAdmin() {
    final ok = bridge.relaunchAsAdmin();
    if (ok) {
      exit(0);
    } else {
      _flashMessage('提权重启失败或已取消 UAC 确认');
    }
  }

  Future<void> openDataDirectory() async {
    try {
      final dir = Directory(dataDirPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [dir.path]);
      }
    } catch (e) {
      _flashMessage('打开数据目录失败: $e');
    }
  }

  // --- Persistence ---
  void _ensureDir() {
    final dir = Directory(dataDirPath);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
  }

  void _loadFromDisk() {
    try {
      final settingsFile = File('$dataDirPath\\settings.json');
      if (settingsFile.existsSync()) {
        _settings = AppSettings.fromJson(
          jsonDecode(settingsFile.readAsStringSync()) as Map<String, dynamic>,
        );
      }
      final presetsFile = File('$dataDirPath\\presets.json');
      if (presetsFile.existsSync()) {
        final list = (jsonDecode(presetsFile.readAsStringSync()) as List)
            .whereType<Map<String, dynamic>>()
            .map(QuickPreset.fromJson)
            .toList();
        if (list.isNotEmpty) {
          _presets = list;
          _activePresetId = list.first.id;
          _quickConfig = list.first.config;
        }
      }
      final macrosFile = File('$dataDirPath\\macros.json');
      if (macrosFile.existsSync()) {
        _macros = (jsonDecode(macrosFile.readAsStringSync()) as List)
            .whereType<Map<String, dynamic>>()
            .map(MacroScript.fromJson)
            .toList();
        if (_macros.isNotEmpty) {
          _selectedMacroId = _macros.first.id;
        }
      }
    } catch (_) {
      // Ignore corrupt local cache and fall back to defaults.
    }
  }

  void _saveSettings() {
    if (!enablePersistence) return;
    try {
      _ensureDir();
      File('$dataDirPath\\settings.json')
          .writeAsStringSync(jsonEncode(_settings.toJson()));
    } catch (_) {}
  }

  void _savePresets() {
    if (!enablePersistence) return;
    try {
      _ensureDir();
      File('$dataDirPath\\presets.json')
          .writeAsStringSync(jsonEncode(_presets.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  void _saveMacros() {
    if (!enablePersistence) return;
    try {
      _ensureDir();
      File('$dataDirPath\\macros.json')
          .writeAsStringSync(jsonEncode(_macros.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pickTimer?.cancel();
    bridge.dispose();
    super.dispose();
  }
}
