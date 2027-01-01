enum HudAnchor { topLeft, topRight, bottomLeft, bottomRight }

extension HudAnchorExt on HudAnchor {
  String get wire {
    switch (this) {
      case HudAnchor.topLeft:
        return 'TopLeft';
      case HudAnchor.topRight:
        return 'TopRight';
      case HudAnchor.bottomLeft:
        return 'BottomLeft';
      case HudAnchor.bottomRight:
        return 'BottomRight';
    }
  }

  String get label {
    switch (this) {
      case HudAnchor.topLeft:
        return '左上角';
      case HudAnchor.topRight:
        return '右上角';
      case HudAnchor.bottomLeft:
        return '左下角';
      case HudAnchor.bottomRight:
        return '右下角';
    }
  }

  static HudAnchor fromWire(String? s) {
    return HudAnchor.values.firstWhere(
      (e) => e.wire == s,
      orElse: () => HudAnchor.topRight,
    );
  }
}

class HudConfig {
  final bool enabled;
  final bool clickThrough;
  final double opacity;
  final HudAnchor anchor;

  const HudConfig({
    this.enabled = false,
    this.clickThrough = true,
    this.opacity = 0.88,
    this.anchor = HudAnchor.topRight,
  });

  HudConfig copyWith({
    bool? enabled,
    bool? clickThrough,
    double? opacity,
    HudAnchor? anchor,
  }) =>
      HudConfig(
        enabled: enabled ?? this.enabled,
        clickThrough: clickThrough ?? this.clickThrough,
        opacity: (opacity ?? this.opacity).clamp(0.4, 1.0),
        anchor: anchor ?? this.anchor,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'click_through': clickThrough,
        'opacity': opacity,
        'anchor': anchor.wire,
      };

  factory HudConfig.fromJson(Map<String, dynamic> json) => HudConfig(
        enabled: json['enabled'] == true,
        clickThrough: json['click_through'] != false,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 0.88,
        anchor: HudAnchorExt.fromWire(json['anchor']?.toString()),
      );
}

class HotkeyBinding {
  final int vkCode;
  final int modifiers;

  const HotkeyBinding({required this.vkCode, this.modifiers = 0});

  HotkeyBinding copyWith({int? vkCode, int? modifiers}) => HotkeyBinding(
        vkCode: vkCode ?? this.vkCode,
        modifiers: modifiers ?? this.modifiers,
      );

  Map<String, dynamic> toJson() => {
        'vk_code': vkCode,
        'modifiers': modifiers,
      };

  factory HotkeyBinding.fromJson(Map<String, dynamic> json, int fallbackVk) =>
      HotkeyBinding(
        vkCode: (json['vk_code'] as num?)?.toInt() ?? fallbackVk,
        modifiers: (json['modifiers'] as num?)?.toInt() ?? 0,
      );
}

class GlobalHotkeys {
  final HotkeyBinding togglePlay;
  final HotkeyBinding toggleRecord;
  final HotkeyBinding emergencyStop;

  const GlobalHotkeys({
    this.togglePlay = const HotkeyBinding(vkCode: 0x75), // F6
    this.toggleRecord = const HotkeyBinding(vkCode: 0x78), // F9
    this.emergencyStop = const HotkeyBinding(vkCode: 0x79), // F10
  });

  GlobalHotkeys copyWith({
    HotkeyBinding? togglePlay,
    HotkeyBinding? toggleRecord,
    HotkeyBinding? emergencyStop,
  }) =>
      GlobalHotkeys(
        togglePlay: togglePlay ?? this.togglePlay,
        toggleRecord: toggleRecord ?? this.toggleRecord,
        emergencyStop: emergencyStop ?? this.emergencyStop,
      );

  Map<String, dynamic> toJson() => {
        'toggle_play': togglePlay.toJson(),
        'toggle_record': toggleRecord.toJson(),
        'emergency_stop': emergencyStop.toJson(),
      };

  factory GlobalHotkeys.fromJson(Map<String, dynamic> json) => GlobalHotkeys(
        togglePlay: json['toggle_play'] is Map<String, dynamic>
            ? HotkeyBinding.fromJson(json['toggle_play'] as Map<String, dynamic>, 0x75)
            : const HotkeyBinding(vkCode: 0x75),
        toggleRecord: json['toggle_record'] is Map<String, dynamic>
            ? HotkeyBinding.fromJson(json['toggle_record'] as Map<String, dynamic>, 0x78)
            : const HotkeyBinding(vkCode: 0x78),
        emergencyStop: json['emergency_stop'] is Map<String, dynamic>
            ? HotkeyBinding.fromJson(json['emergency_stop'] as Map<String, dynamic>, 0x79)
            : const HotkeyBinding(vkCode: 0x79),
      );
}

class SavedAdbDevice {
  final String addr;
  final String model;

  const SavedAdbDevice({
    required this.addr,
    this.model = '',
  });

  String get displayName => model.isNotEmpty ? model : addr;

  Map<String, dynamic> toJson() => {
        'addr': addr,
        'model': model,
      };

  factory SavedAdbDevice.fromJson(Map<String, dynamic> json) => SavedAdbDevice(
        addr: json['addr']?.toString().trim() ?? '',
        model: json['model']?.toString().trim() ?? '',
      );
}

const Object _unsetFontFamily = Object();
const Object _unsetAdbPath = Object();
const Object _unsetScrcpyServerPath = Object();
const Object _unsetLastAdbAddr = Object();
const Object _unsetLastAdbSerial = Object();

class AppSettings {
  final GlobalHotkeys hotkeys;
  final bool soundEnabled;
  final bool darkMode;
  final bool alwaysOnTop;
  final HudConfig hud;
  final String? fontFamily;
  final String? adbPath;
  final String? scrcpyServerPath;
  final String? lastAdbAddr;
  final String? lastAdbSerial;
  final bool adbAutoReconnect;
  final int adbMaxSize;
  final int adbMaxFps;
  final bool adbTurnScreenOff;
  final List<SavedAdbDevice> savedAdbDevices;

  const AppSettings({
    this.hotkeys = const GlobalHotkeys(),
    this.soundEnabled = true,
    this.darkMode = true,
    this.alwaysOnTop = false,
    this.hud = const HudConfig(),
    this.fontFamily,
    this.adbPath,
    this.scrcpyServerPath,
    this.lastAdbAddr,
    this.lastAdbSerial,
    this.adbAutoReconnect = true,
    this.adbMaxSize = 1080,
    this.adbMaxFps = 30,
    this.adbTurnScreenOff = false,
    this.savedAdbDevices = const [],
  });

  AppSettings copyWith({
    GlobalHotkeys? hotkeys,
    bool? soundEnabled,
    bool? darkMode,
    bool? alwaysOnTop,
    HudConfig? hud,
    Object? fontFamily = _unsetFontFamily,
    Object? adbPath = _unsetAdbPath,
    Object? scrcpyServerPath = _unsetScrcpyServerPath,
    Object? lastAdbAddr = _unsetLastAdbAddr,
    Object? lastAdbSerial = _unsetLastAdbSerial,
    bool? adbAutoReconnect,
    int? adbMaxSize,
    int? adbMaxFps,
    bool? adbTurnScreenOff,
    List<SavedAdbDevice>? savedAdbDevices,
  }) =>
      AppSettings(
        hotkeys: hotkeys ?? this.hotkeys,
        soundEnabled: soundEnabled ?? this.soundEnabled,
        darkMode: darkMode ?? this.darkMode,
        alwaysOnTop: alwaysOnTop ?? this.alwaysOnTop,
        hud: hud ?? this.hud,
        fontFamily: identical(fontFamily, _unsetFontFamily)
            ? this.fontFamily
            : fontFamily as String?,
        adbPath: identical(adbPath, _unsetAdbPath)
            ? this.adbPath
            : adbPath as String?,
        scrcpyServerPath: identical(scrcpyServerPath, _unsetScrcpyServerPath)
            ? this.scrcpyServerPath
            : scrcpyServerPath as String?,
        lastAdbAddr: identical(lastAdbAddr, _unsetLastAdbAddr)
            ? this.lastAdbAddr
            : lastAdbAddr as String?,
        lastAdbSerial: identical(lastAdbSerial, _unsetLastAdbSerial)
            ? this.lastAdbSerial
            : lastAdbSerial as String?,
        adbAutoReconnect: adbAutoReconnect ?? this.adbAutoReconnect,
        adbMaxSize: adbMaxSize ?? this.adbMaxSize,
        adbMaxFps: adbMaxFps ?? this.adbMaxFps,
        adbTurnScreenOff: adbTurnScreenOff ?? this.adbTurnScreenOff,
        savedAdbDevices: savedAdbDevices ?? this.savedAdbDevices,
      );

  Map<String, dynamic> toJson() => {
        'hotkeys': hotkeys.toJson(),
        'sound_enabled': soundEnabled,
        'dark_mode': darkMode,
        'always_on_top': alwaysOnTop,
        'hud': hud.toJson(),
        'font_family': fontFamily,
        'adb_path': adbPath,
        'scrcpy_server_path': scrcpyServerPath,
        'last_adb_addr': lastAdbAddr,
        'last_adb_serial': lastAdbSerial,
        'adb_auto_reconnect': adbAutoReconnect,
        'adb_max_size': adbMaxSize,
        'adb_max_fps': adbMaxFps,
        'adb_turn_screen_off': adbTurnScreenOff,
        'saved_adb_devices': savedAdbDevices.map((e) => e.toJson()).toList(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        hotkeys: json['hotkeys'] is Map<String, dynamic>
            ? GlobalHotkeys.fromJson(json['hotkeys'] as Map<String, dynamic>)
            : const GlobalHotkeys(),
        soundEnabled: json['sound_enabled'] != false,
        darkMode: json['dark_mode'] != false,
        alwaysOnTop: json['always_on_top'] == true,
        hud: json['hud'] is Map<String, dynamic>
            ? HudConfig.fromJson(json['hud'] as Map<String, dynamic>)
            : const HudConfig(),
        fontFamily: json['font_family'] is String && (json['font_family'] as String).isNotEmpty
            ? json['font_family'] as String
            : null,
        adbPath: json['adb_path'] is String && (json['adb_path'] as String).trim().isNotEmpty
            ? (json['adb_path'] as String).trim()
            : null,
        scrcpyServerPath: json['scrcpy_server_path'] is String &&
                (json['scrcpy_server_path'] as String).trim().isNotEmpty
            ? (json['scrcpy_server_path'] as String).trim()
            : null,
        lastAdbAddr: json['last_adb_addr'] is String &&
                (json['last_adb_addr'] as String).trim().isNotEmpty
            ? (json['last_adb_addr'] as String).trim()
            : null,
        lastAdbSerial: json['last_adb_serial'] is String &&
                (json['last_adb_serial'] as String).trim().isNotEmpty
            ? (json['last_adb_serial'] as String).trim()
            : null,
        adbAutoReconnect: json['adb_auto_reconnect'] != false,
        adbMaxSize: (json['adb_max_size'] as num?)?.toInt() ?? 1080,
        adbMaxFps: (json['adb_max_fps'] as num?)?.toInt() ?? 30,
        adbTurnScreenOff: json['adb_turn_screen_off'] == true,
        savedAdbDevices: ((json['saved_adb_devices'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SavedAdbDevice.fromJson)
            .where((d) => d.addr.isNotEmpty)
            .toList(),
      );
}
