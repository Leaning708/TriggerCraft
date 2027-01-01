import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/app_settings.dart';
import '../models/device_target.dart';
import '../models/engine_snapshot.dart';
import '../models/macro_script.dart';
import '../models/quick_click_config.dart';

class OcrTestResult {
  final bool ok;
  final bool matched;
  final String recognizedText;
  final int? centerX;
  final int? centerY;
  final ScreenRect? matchRect;
  final int elapsedMs;
  final String? error;

  const OcrTestResult({
    required this.ok,
    this.matched = false,
    this.recognizedText = '',
    this.centerX,
    this.centerY,
    this.matchRect,
    this.elapsedMs = 0,
    this.error,
  });
}

class ImageTestResult {
  final bool ok;
  final bool matched;
  final double confidence;
  final int? centerX;
  final int? centerY;
  final ScreenRect? matchRect;
  final int elapsedMs;
  final String? error;

  const ImageTestResult({
    required this.ok,
    this.matched = false,
    this.confidence = 0.0,
    this.centerX,
    this.centerY,
    this.matchRect,
    this.elapsedMs = 0,
    this.error,
  });
}

class CapturedTemplateResult {
  final bool ok;
  final bool cancelled;
  final String path;
  final ScreenRect? rect;
  final String? error;

  const CapturedTemplateResult({
    required this.ok,
    this.cancelled = false,
    this.path = '',
    this.rect,
    this.error,
  });
}

DynamicLibrary _openWindowsDllStatic() {
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  final candidates = [
    '$exeDir\\autoclicker_ffi.dll',
    'autoclicker_ffi.dll',
    '..\\target\\release\\autoclicker_ffi.dll',
    'target\\release\\autoclicker_ffi.dll',
  ];
  Object? lastErr;
  for (final path in candidates) {
    if (path == 'autoclicker_ffi.dll' || File(path).existsSync()) {
      try {
        return DynamicLibrary.open(path);
      } catch (e) {
        lastErr = e;
      }
    }
  }
  throw Exception(lastErr ?? '未找到 autoclicker_ffi.dll');
}

String _runTestOcrOnIsolate(String dllPath, String reqJson) {
  final lib = DynamicLibrary.open(dllPath);
  final testOcr = lib.lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_test_ocr_json');
  final freeStr = lib.lookupFunction<
      Void Function(Pointer<Utf8>),
      void Function(Pointer<Utf8>)>('ac_free_string');
  final reqPtr = reqJson.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = testOcr(reqPtr);
    if (resPtr == nullptr) {
      return '{"ok":false,"error":"OCR 返回空指针"}';
    }
    return resPtr.toDartString();
  } finally {
    calloc.free(reqPtr);
    if (resPtr != nullptr) {
      freeStr(resPtr);
    }
  }
}

String? _runPickRegionOnIsolate(String dllPath) {
  final lib = DynamicLibrary.open(dllPath);
  final pick = lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
      'ac_pick_screen_region_json');
  final freeStr = lib.lookupFunction<
      Void Function(Pointer<Utf8>),
      void Function(Pointer<Utf8>)>('ac_free_string');
  final resPtr = pick();
  if (resPtr == nullptr) return null;
  try {
    return resPtr.toDartString();
  } finally {
    freeStr(resPtr);
  }
}

String _runTestImageMatchOnIsolate(String dllPath, String reqJson) {
  final lib = DynamicLibrary.open(dllPath);
  final testImg = lib.lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_test_image_match_json');
  final freeStr = lib.lookupFunction<
      Void Function(Pointer<Utf8>),
      void Function(Pointer<Utf8>)>('ac_free_string');
  final reqPtr = reqJson.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = testImg(reqPtr);
    if (resPtr == nullptr) {
      return '{"ok":false,"error":"图像匹配返回空指针"}';
    }
    return resPtr.toDartString();
  } finally {
    calloc.free(reqPtr);
    if (resPtr != nullptr) {
      freeStr(resPtr);
    }
  }
}

String _runCaptureTemplateOnIsolate(String dllPath, String savePath) {
  final lib = DynamicLibrary.open(dllPath);
  final capture = lib.lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_capture_template_png_json');
  final freeStr = lib.lookupFunction<
      Void Function(Pointer<Utf8>),
      void Function(Pointer<Utf8>)>('ac_free_string');
  final pathPtr = savePath.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = capture(pathPtr);
    if (resPtr == nullptr) {
      return '{"ok":false,"error":"模板截图返回空指针"}';
    }
    return resPtr.toDartString();
  } finally {
    calloc.free(pathPtr);
    if (resPtr != nullptr) {
      freeStr(resPtr);
    }
  }
}

String _runAdbListDevicesOnIsolate(String dllPath) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
      'ac_adb_list_devices_json');
  final freeStr = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'ac_free_string');
  final ptr = fn();
  if (ptr == nullptr) return '{"ok":false,"error":"枚举 ADB 返回空指针","devices":[]}';
  try {
    return ptr.toDartString();
  } finally {
    freeStr(ptr);
  }
}

String _runAdbConnectTcpOnIsolate(String dllPath, String addr) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_adb_connect_tcp_json');
  final freeStr = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'ac_free_string');
  final addrPtr = addr.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = fn(addrPtr);
    if (resPtr == nullptr) return '{"ok":false,"error":"ADB TCP 连接返回空指针"}';
    return resPtr.toDartString();
  } finally {
    calloc.free(addrPtr);
    if (resPtr != nullptr) freeStr(resPtr);
  }
}

String _runAdbPairTcpOnIsolate(String dllPath, String addr, String code) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)>('ac_adb_pair_tcp_json');
  final freeStr = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'ac_free_string');
  final addrPtr = addr.toNativeUtf8();
  final codePtr = code.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = fn(addrPtr, codePtr);
    if (resPtr == nullptr) return '{"ok":false,"error":"ADB 无线配对返回空指针"}';
    return resPtr.toDartString();
  } finally {
    calloc.free(addrPtr);
    calloc.free(codePtr);
    if (resPtr != nullptr) freeStr(resPtr);
  }
}

String _runAdbSelectTargetOnIsolate(String dllPath, String reqJson) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_adb_select_target_json');
  final freeStr = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'ac_free_string');
  final reqPtr = reqJson.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = fn(reqPtr);
    if (resPtr == nullptr) return '{"ok":false,"error":"切换目标设备返回空指针"}';
    return resPtr.toDartString();
  } finally {
    calloc.free(reqPtr);
    if (resPtr != nullptr) freeStr(resPtr);
  }
}

String _runAdbEnableTcpipOnIsolate(String dllPath, String serial) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('ac_adb_enable_tcpip_json');
  final freeStr = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'ac_free_string');
  final sPtr = serial.toNativeUtf8();
  Pointer<Utf8> resPtr = nullptr;
  try {
    resPtr = fn(sPtr);
    if (resPtr == nullptr) return '{"ok":false,"error":"固定 5555 端口返回空指针"}';
    return resPtr.toDartString();
  } finally {
    calloc.free(sPtr);
    if (resPtr != nullptr) freeStr(resPtr);
  }
}

abstract class EngineBridge {
  bool get isNativeLoaded;
  String? get loadError;

  void updateQuickConfig(QuickClickConfig config);
  void updateActiveMacro(MacroScript? script);
  void setActiveMode(ActiveMode mode);
  void setRecordOptions(RecordOptions options);
  void setSoundEnabled(bool enabled);
  void setHotkeys(GlobalHotkeys hotkeys);
  void setHudConfig(HudConfig config);
  void clearMonitorLogs();
  void previewOverlayMarkers(List<Map<String, dynamic>> markers, {int ttlMs = 3000});
  void clearOverlay();

  void startQuickClick();
  void startMacroPlayback();
  void toggleActiveMode();
  void startRecording();
  void stopRecording();
  void stopAll();

  EngineSnapshot getSnapshot();
  MacroScript? takeRecordedMacro();

  ({int x, int y})? getCursorPos();
  Future<OcrTestResult> testOcr({required String text, ScreenRect? region});
  Future<ImageTestResult> testImageMatch({
    required String templatePath,
    ScreenRect? region,
    double threshold = 0.85,
  });
  Future<CapturedTemplateResult> captureTemplatePng(String savePath);
  Future<ScreenRect?> pickScreenRegion();
  bool isElevated();
  bool relaunchAsAdmin();
  bool setAlwaysOnTop(bool enabled);

  // ADB / scrcpy single-device controls
  void setAdbToolPaths({String? adbPath, String? serverPath});
  void setSavedAdbAddrs(List<String> addrs);
  Future<({bool ok, List<AdbDeviceInfo> devices, bool hasPairingKey, String? error})>
      listAdbDevices();
  Future<({bool ok, String? message, String? error})> connectAdbTcp(String addr);
  Future<({bool ok, String? message, String? error})> pairAdbTcp(String addr, String code);
  Future<({bool ok, String? address, String? error})> enableAdbTcpip5555(String serial);
  Future<({bool ok, DeviceStatus? status, String? error})> selectTargetDevice({
    required String mode,
    String serial = '',
    int maxSize = 0,
    int maxFps = 30,
    int bitRate = 4000000,
    bool stayAwake = true,
    bool turnScreenOff = false,
  });
  DeviceStatus getDeviceStatus();
  bool setPhoneDisplayPower(bool on);
  bool sendAndroidKey(String keyWire);
  bool sendPhoneTouchEvent(int action, int x, int y);
  PhoneFrameData? copyLatestPhoneFrame(int lastSeq);
  CapturedTemplateResult savePhoneFrameCropPng(String savePath, ScreenRect rect);
  List<OverlayMarkerModel> getActiveOverlayMarkers();

  void dispose();
}

typedef _EngineNewC = Pointer<Void> Function();
typedef _EngineNewDart = Pointer<Void> Function();

typedef _EngineFreeC = Void Function(Pointer<Void>);
typedef _EngineFreeDart = void Function(Pointer<Void>);

typedef _FreeStringC = Void Function(Pointer<Utf8>);
typedef _FreeStringDart = void Function(Pointer<Utf8>);

typedef _SetStrC = Int32 Function(Pointer<Void>, Pointer<Utf8>);
typedef _SetStrDart = int Function(Pointer<Void>, Pointer<Utf8>);

typedef _SetIntC = Int32 Function(Pointer<Void>, Int32);
typedef _SetIntDart = int Function(Pointer<Void>, int);

typedef _SetU8C = Int32 Function(Pointer<Void>, Uint8);
typedef _SetU8Dart = int Function(Pointer<Void>, int);

typedef _CmdC = Int32 Function(Pointer<Void>);
typedef _CmdDart = int Function(Pointer<Void>);

typedef _SetOverlayC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Uint64);
typedef _SetOverlayDart = int Function(Pointer<Void>, Pointer<Utf8>, int);

typedef _GetStrC = Pointer<Utf8> Function(Pointer<Void>);
typedef _GetStrDart = Pointer<Utf8> Function(Pointer<Void>);

typedef _GetCursorC = Int32 Function(Pointer<Int32>, Pointer<Int32>);
typedef _GetCursorDart = int Function(Pointer<Int32>, Pointer<Int32>);

typedef _IsElevatedC = Uint8 Function();
typedef _IsElevatedDart = int Function();

typedef _NoArgCmdC = Int32 Function();
typedef _NoArgCmdDart = int Function();

typedef _SysU8C = Int32 Function(Uint8);
typedef _SysU8Dart = int Function(int);

typedef _StrOnlyC = Int32 Function(Pointer<Utf8>);
typedef _StrOnlyDart = int Function(Pointer<Utf8>);

typedef _StrToStrC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StrToStrDart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _NoArgStrC = Pointer<Utf8> Function();
typedef _NoArgStrDart = Pointer<Utf8> Function();

typedef _TouchC = Int32 Function(Uint8, Int32, Int32);
typedef _TouchDart = int Function(int, int, int);

typedef _CopyFrameC = Int32 Function(
  Pointer<Uint8>,
  IntPtr,
  Uint64,
  Pointer<Uint64>,
  Pointer<Uint32>,
  Pointer<Uint32>,
);
typedef _CopyFrameDart = int Function(
  Pointer<Uint8>,
  int,
  int,
  Pointer<Uint64>,
  Pointer<Uint32>,
  Pointer<Uint32>,
);

class NativeEngineBridge implements EngineBridge {
  DynamicLibrary? _lib;
  Pointer<Void> _handle = nullptr;
  String? _loadError;

  late final _EngineFreeDart _engineFree;
  late final _FreeStringDart _freeString;
  late final _SetStrDart _updateQuickConfig;
  late final _SetStrDart _updateActiveMacro;
  late final _SetIntDart _setActiveMode;
  late final _SetStrDart _setRecordOptions;
  late final _SetU8Dart _setSoundEnabled;
  late final _SetStrDart _setHotkeys;
  late final _SetStrDart _setHudConfig;
  late final _CmdDart _clearMonitorLogs;
  late final _SetOverlayDart _setOverlayMarkers;
  late final _CmdDart _clearOverlay;
  late final _CmdDart _startQuickClick;
  late final _CmdDart _startMacroPlayback;
  late final _CmdDart _toggleActiveMode;
  late final _CmdDart _startRecording;
  late final _CmdDart _stopRecording;
  late final _CmdDart _stopAll;
  late final _GetStrDart _getSnapshot;
  late final _GetStrDart _takeRecordedMacro;
  late final _GetCursorDart _getCursorPos;
  late final _IsElevatedDart _isElevated;
  late final _NoArgCmdDart _relaunchAsAdmin;
  late final _SysU8Dart _setAlwaysOnTop;
  late final _StrOnlyDart _adbSetToolPaths;
  late final _StrOnlyDart _adbSetSavedAddrs;
  late final _NoArgStrDart _adbStatusJson;
  late final _SysU8Dart _adbSetDisplayPower;
  late final _StrOnlyDart _adbSendAndroidKey;
  late final _TouchDart _adbTouchEvent;
  late final _CopyFrameDart _adbCopyLatestFrame;
  late final _StrToStrDart _adbSaveCropPng;
  late final _NoArgStrDart _getOverlayMarkersJson;

  Pointer<Uint8> _frameBuf = nullptr;
  int _frameBufCap = 0;
  Pointer<Uint64> _outSeq = nullptr;
  Pointer<Uint32> _outW = nullptr;
  Pointer<Uint32> _outH = nullptr;

  NativeEngineBridge() {
    if (!Platform.isWindows) {
      _loadError = '当前平台原生驱动尚未实现（预留占位）';
      return;
    }
    try {
      final lib = _openWindowsDll();
      _lib = lib;
      final engineNew =
          lib.lookupFunction<_EngineNewC, _EngineNewDart>('ac_engine_new');
      _engineFree =
          lib.lookupFunction<_EngineFreeC, _EngineFreeDart>('ac_engine_free');
      _freeString =
          lib.lookupFunction<_FreeStringC, _FreeStringDart>('ac_free_string');
      _updateQuickConfig = lib.lookupFunction<_SetStrC, _SetStrDart>(
          'ac_update_quick_config_json');
      _updateActiveMacro = lib.lookupFunction<_SetStrC, _SetStrDart>(
          'ac_update_active_macro_json');
      _setActiveMode =
          lib.lookupFunction<_SetIntC, _SetIntDart>('ac_set_active_mode');
      _setRecordOptions = lib.lookupFunction<_SetStrC, _SetStrDart>(
          'ac_set_record_options_json');
      _setSoundEnabled =
          lib.lookupFunction<_SetU8C, _SetU8Dart>('ac_set_sound_enabled');
      _setHotkeys =
          lib.lookupFunction<_SetStrC, _SetStrDart>('ac_set_hotkeys_json');
      _setHudConfig =
          lib.lookupFunction<_SetStrC, _SetStrDart>('ac_set_hud_config_json');
      _clearMonitorLogs =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_clear_monitor_logs');
      _setOverlayMarkers = lib.lookupFunction<_SetOverlayC, _SetOverlayDart>(
          'ac_set_overlay_markers_json');
      _clearOverlay = lib.lookupFunction<_CmdC, _CmdDart>('ac_clear_overlay');
      _startQuickClick =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_start_quick_click');
      _startMacroPlayback =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_start_macro_playback');
      _toggleActiveMode =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_toggle_active_mode');
      _startRecording =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_start_recording');
      _stopRecording =
          lib.lookupFunction<_CmdC, _CmdDart>('ac_stop_recording');
      _stopAll = lib.lookupFunction<_CmdC, _CmdDart>('ac_stop_all');
      _getSnapshot =
          lib.lookupFunction<_GetStrC, _GetStrDart>('ac_get_snapshot_json');
      _takeRecordedMacro = lib.lookupFunction<_GetStrC, _GetStrDart>(
          'ac_take_recorded_macro_json');
      _getCursorPos =
          lib.lookupFunction<_GetCursorC, _GetCursorDart>('ac_get_cursor_pos');
      _isElevated =
          lib.lookupFunction<_IsElevatedC, _IsElevatedDart>('ac_is_elevated');
      _relaunchAsAdmin = lib.lookupFunction<_NoArgCmdC, _NoArgCmdDart>(
          'ac_relaunch_as_admin');
      _setAlwaysOnTop =
          lib.lookupFunction<_SysU8C, _SysU8Dart>('ac_set_always_on_top');
      _adbSetToolPaths = lib.lookupFunction<_StrOnlyC, _StrOnlyDart>(
          'ac_adb_set_tool_paths_json');
      _adbSetSavedAddrs = lib.lookupFunction<_StrOnlyC, _StrOnlyDart>(
          'ac_adb_set_saved_addrs_json');
      _adbStatusJson =
          lib.lookupFunction<_NoArgStrC, _NoArgStrDart>('ac_adb_status_json');
      _adbSetDisplayPower = lib.lookupFunction<_SysU8C, _SysU8Dart>(
          'ac_adb_set_display_power');
      _adbSendAndroidKey = lib.lookupFunction<_StrOnlyC, _StrOnlyDart>(
          'ac_adb_send_android_key');
      _adbTouchEvent =
          lib.lookupFunction<_TouchC, _TouchDart>('ac_adb_touch_event');
      _adbCopyLatestFrame = lib.lookupFunction<_CopyFrameC, _CopyFrameDart>(
          'ac_adb_copy_latest_frame');
      _adbSaveCropPng = lib.lookupFunction<_StrToStrC, _StrToStrDart>(
          'ac_adb_save_frame_crop_png_json');
      _getOverlayMarkersJson = lib.lookupFunction<_NoArgStrC, _NoArgStrDart>(
          'ac_get_active_overlay_markers_json');

      _outSeq = calloc<Uint64>();
      _outW = calloc<Uint32>();
      _outH = calloc<Uint32>();

      _handle = engineNew();
      if (_handle == nullptr) {
        _loadError = '原生引擎初始化失败';
      }
    } catch (e) {
      _loadError = '加载 autoclicker_ffi.dll 失败: $e';
    }
  }

  DynamicLibrary _openWindowsDll() => _openWindowsDllStatic();

  String _resolveDllPath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      '$exeDir\\autoclicker_ffi.dll',
      '..\\target\\release\\autoclicker_ffi.dll',
      'target\\release\\autoclicker_ffi.dll',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return 'autoclicker_ffi.dll';
  }

  @override
  bool get isNativeLoaded => _lib != null && _handle != nullptr;

  @override
  String? get loadError => _loadError;

  void _sendJson(_SetStrDart fn, Object? value) {
    if (!isNativeLoaded) return;
    final raw = value == null ? 'null' : jsonEncode(value);
    final ptr = raw.toNativeUtf8();
    try {
      fn(_handle, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  String? _readOwnedString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return null;
    try {
      return ptr.toDartString();
    } finally {
      _freeString(ptr);
    }
  }

  @override
  void updateQuickConfig(QuickClickConfig config) =>
      _sendJson(_updateQuickConfig, config.toJson());

  @override
  void updateActiveMacro(MacroScript? script) =>
      _sendJson(_updateActiveMacro, script?.toJson());

  @override
  void setActiveMode(ActiveMode mode) {
    if (!isNativeLoaded) return;
    _setActiveMode(_handle, mode == ActiveMode.macroPlayer ? 1 : 0);
  }

  @override
  void setRecordOptions(RecordOptions options) =>
      _sendJson(_setRecordOptions, options.toJson());

  @override
  void setSoundEnabled(bool enabled) {
    if (!isNativeLoaded) return;
    _setSoundEnabled(_handle, enabled ? 1 : 0);
  }

  @override
  void setHotkeys(GlobalHotkeys hotkeys) =>
      _sendJson(_setHotkeys, hotkeys.toJson());

  @override
  void setHudConfig(HudConfig config) =>
      _sendJson(_setHudConfig, config.toJson());

  @override
  void clearMonitorLogs() {
    if (!isNativeLoaded) return;
    _clearMonitorLogs(_handle);
  }

  @override
  void previewOverlayMarkers(List<Map<String, dynamic>> markers, {int ttlMs = 3000}) {
    if (!isNativeLoaded) return;
    final raw = jsonEncode(markers);
    final ptr = raw.toNativeUtf8();
    try {
      _setOverlayMarkers(_handle, ptr, ttlMs);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  void clearOverlay() {
    if (!isNativeLoaded) return;
    _clearOverlay(_handle);
  }

  @override
  void startQuickClick() {
    if (!isNativeLoaded) return;
    _startQuickClick(_handle);
  }

  @override
  void startMacroPlayback() {
    if (!isNativeLoaded) return;
    _startMacroPlayback(_handle);
  }

  @override
  void toggleActiveMode() {
    if (!isNativeLoaded) return;
    _toggleActiveMode(_handle);
  }

  @override
  void startRecording() {
    if (!isNativeLoaded) return;
    _startRecording(_handle);
  }

  @override
  void stopRecording() {
    if (!isNativeLoaded) return;
    _stopRecording(_handle);
  }

  @override
  void stopAll() {
    if (!isNativeLoaded) return;
    _stopAll(_handle);
  }

  @override
  EngineSnapshot getSnapshot() {
    if (!isNativeLoaded) {
      return EngineSnapshot(lastError: _loadError);
    }
    final str = _readOwnedString(_getSnapshot(_handle));
    if (str == null) return const EngineSnapshot();
    try {
      return EngineSnapshot.fromJson(jsonDecode(str) as Map<String, dynamic>);
    } catch (_) {
      return const EngineSnapshot();
    }
  }

  @override
  MacroScript? takeRecordedMacro() {
    if (!isNativeLoaded) return null;
    final str = _readOwnedString(_takeRecordedMacro(_handle));
    if (str == null) return null;
    try {
      return MacroScript.fromJson(jsonDecode(str) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  ({int x, int y})? getCursorPos() {
    if (!isNativeLoaded) return null;
    final px = calloc<Int32>();
    final py = calloc<Int32>();
    try {
      if (_getCursorPos(px, py) == 0) {
        return (x: px.value, y: py.value);
      }
      return null;
    } finally {
      calloc.free(px);
      calloc.free(py);
    }
  }

  @override
  Future<OcrTestResult> testOcr({required String text, ScreenRect? region}) async {
    if (!isNativeLoaded) {
      return OcrTestResult(ok: false, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    final reqJson = jsonEncode({'text': text, 'region': region?.toJson()});
    try {
      final raw = await Isolate.run(() => _runTestOcrOnIsolate(dllPath, reqJson));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['ok'] == true && map['result'] is Map<String, dynamic>) {
        final r = map['result'] as Map<String, dynamic>;
        return OcrTestResult(
          ok: true,
          matched: r['matched'] == true,
          recognizedText: r['recognized_text']?.toString() ?? '',
          centerX: (r['center_x'] as num?)?.toInt(),
          centerY: (r['center_y'] as num?)?.toInt(),
          matchRect: r['match_rect'] is Map<String, dynamic>
              ? ScreenRect.fromJson(r['match_rect'] as Map<String, dynamic>)
              : null,
          elapsedMs: (r['elapsed_ms'] as num?)?.toInt() ?? 0,
        );
      }
      return OcrTestResult(ok: false, error: map['error']?.toString() ?? '识别失败');
    } catch (e) {
      return OcrTestResult(ok: false, error: e.toString());
    }
  }

  @override
  Future<ImageTestResult> testImageMatch({
    required String templatePath,
    ScreenRect? region,
    double threshold = 0.85,
  }) async {
    if (!isNativeLoaded) {
      return ImageTestResult(ok: false, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    final reqJson = jsonEncode({
      'template_path': templatePath,
      'region': region?.toJson(),
      'threshold': threshold,
    });
    try {
      final raw = await Isolate.run(() => _runTestImageMatchOnIsolate(dllPath, reqJson));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['ok'] == true && map['result'] is Map<String, dynamic>) {
        final r = map['result'] as Map<String, dynamic>;
        return ImageTestResult(
          ok: true,
          matched: r['matched'] == true,
          confidence: (r['confidence'] as num?)?.toDouble() ?? 0.0,
          centerX: (r['center_x'] as num?)?.toInt(),
          centerY: (r['center_y'] as num?)?.toInt(),
          matchRect: r['match_rect'] is Map<String, dynamic>
              ? ScreenRect.fromJson(r['match_rect'] as Map<String, dynamic>)
              : null,
          elapsedMs: (r['elapsed_ms'] as num?)?.toInt() ?? 0,
        );
      }
      return ImageTestResult(ok: false, error: map['error']?.toString() ?? '匹配失败');
    } catch (e) {
      return ImageTestResult(ok: false, error: e.toString());
    }
  }

  @override
  Future<CapturedTemplateResult> captureTemplatePng(String savePath) async {
    if (!isNativeLoaded) {
      return CapturedTemplateResult(ok: false, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runCaptureTemplateOnIsolate(dllPath, savePath));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['ok'] == true) {
        if (map['cancelled'] == true) {
          return const CapturedTemplateResult(ok: true, cancelled: true);
        }
        return CapturedTemplateResult(
          ok: true,
          path: map['path']?.toString() ?? savePath,
          rect: map['rect'] is Map<String, dynamic>
              ? ScreenRect.fromJson(map['rect'] as Map<String, dynamic>)
              : null,
        );
      }
      return CapturedTemplateResult(ok: false, error: map['error']?.toString() ?? '截图采集失败');
    } catch (e) {
      return CapturedTemplateResult(ok: false, error: e.toString());
    }
  }

  @override
  Future<ScreenRect?> pickScreenRegion() async {
    if (!isNativeLoaded) return null;
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runPickRegionOnIsolate(dllPath));
      if (raw == null || raw.isEmpty) return null;
      return ScreenRect.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  bool isElevated() {
    if (!isNativeLoaded) return false;
    return _isElevated() != 0;
  }

  @override
  bool relaunchAsAdmin() {
    if (!isNativeLoaded) return false;
    return _relaunchAsAdmin() == 0;
  }

  @override
  bool setAlwaysOnTop(bool enabled) {
    if (!isNativeLoaded) return false;
    return _setAlwaysOnTop(enabled ? 1 : 0) == 0;
  }

  @override
  void setAdbToolPaths({String? adbPath, String? serverPath}) {
    if (!isNativeLoaded) return;
    final raw = jsonEncode({
      'adb_path': (adbPath != null && adbPath.trim().isNotEmpty) ? adbPath.trim() : null,
      'server_path':
          (serverPath != null && serverPath.trim().isNotEmpty) ? serverPath.trim() : null,
    });
    final ptr = raw.toNativeUtf8();
    try {
      _adbSetToolPaths(ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  void setSavedAdbAddrs(List<String> addrs) {
    if (!isNativeLoaded) return;
    final raw = jsonEncode(addrs);
    final ptr = raw.toNativeUtf8();
    try {
      _adbSetSavedAddrs(ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<({bool ok, List<AdbDeviceInfo> devices, bool hasPairingKey, String? error})>
      listAdbDevices() async {
    if (!isNativeLoaded) {
      return (
        ok: false,
        devices: const <AdbDeviceInfo>[],
        hasPairingKey: false,
        error: _loadError ?? '原生引擎未加载',
      );
    }
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runAdbListDevicesOnIsolate(dllPath));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final devs = ((map['devices'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AdbDeviceInfo.fromJson)
          .toList();
      return (
        ok: map['ok'] == true,
        devices: devs,
        hasPairingKey: map['has_pairing_key'] == true,
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (
        ok: false,
        devices: const <AdbDeviceInfo>[],
        hasPairingKey: false,
        error: '$e',
      );
    }
  }

  @override
  Future<({bool ok, String? message, String? error})> connectAdbTcp(String addr) async {
    if (!isNativeLoaded) {
      return (ok: false, message: null, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runAdbConnectTcpOnIsolate(dllPath, addr));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message: map['message']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (ok: false, message: null, error: '$e');
    }
  }

  @override
  Future<({bool ok, String? message, String? error})> pairAdbTcp(String addr, String code) async {
    if (!isNativeLoaded) {
      return (ok: false, message: null, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runAdbPairTcpOnIsolate(dllPath, addr, code));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        message: map['message']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (ok: false, message: null, error: '$e');
    }
  }

  @override
  Future<({bool ok, String? address, String? error})> enableAdbTcpip5555(String serial) async {
    if (!isNativeLoaded) {
      return (ok: false, address: null, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    try {
      final raw = await Isolate.run(() => _runAdbEnableTcpipOnIsolate(dllPath, serial));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        ok: map['ok'] == true,
        address: map['address']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (ok: false, address: null, error: '$e');
    }
  }

  @override
  Future<({bool ok, DeviceStatus? status, String? error})> selectTargetDevice({
    required String mode,
    String serial = '',
    int maxSize = 0,
    int maxFps = 30,
    int bitRate = 4000000,
    bool stayAwake = true,
    bool turnScreenOff = false,
  }) async {
    if (!isNativeLoaded) {
      return (ok: false, status: null, error: _loadError ?? '原生引擎未加载');
    }
    final dllPath = _resolveDllPath();
    final reqJson = jsonEncode({
      'mode': mode,
      'serial': serial,
      'max_size': maxSize,
      'max_fps': maxFps,
      'bit_rate': bitRate,
      'stay_awake': stayAwake,
      'turn_screen_off': turnScreenOff,
    });
    try {
      final raw = await Isolate.run(() => _runAdbSelectTargetOnIsolate(dllPath, reqJson));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final st = map['status'] is Map<String, dynamic>
          ? DeviceStatus.fromJson(map['status'] as Map<String, dynamic>)
          : null;
      return (
        ok: map['ok'] == true,
        status: st,
        error: map['error']?.toString(),
      );
    } catch (e) {
      return (ok: false, status: null, error: '$e');
    }
  }

  @override
  DeviceStatus getDeviceStatus() {
    if (!isNativeLoaded) return const DeviceStatus();
    final raw = _readOwnedString(_adbStatusJson());
    if (raw == null || raw.isEmpty) return const DeviceStatus();
    try {
      return DeviceStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const DeviceStatus();
    }
  }

  @override
  bool setPhoneDisplayPower(bool on) {
    if (!isNativeLoaded) return false;
    return _adbSetDisplayPower(on ? 1 : 0) == 0;
  }

  @override
  bool sendAndroidKey(String keyWire) {
    if (!isNativeLoaded) return false;
    final ptr = keyWire.toNativeUtf8();
    try {
      return _adbSendAndroidKey(ptr) == 0;
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  bool sendPhoneTouchEvent(int action, int x, int y) {
    if (!isNativeLoaded) return false;
    return _adbTouchEvent(action, x, y) == 0;
  }

  @override
  PhoneFrameData? copyLatestPhoneFrame(int lastSeq) {
    if (!isNativeLoaded || _outSeq == nullptr) return null;
    int code = _adbCopyLatestFrame(_frameBuf, _frameBufCap, lastSeq, _outSeq, _outW, _outH);
    if (code == 2) {
      final w = _outW.value;
      final h = _outH.value;
      final needed = w * h * 4;
      if (needed <= 0) return null;
      if (_frameBuf != nullptr) {
        calloc.free(_frameBuf);
      }
      _frameBuf = calloc<Uint8>(needed);
      _frameBufCap = needed;
      code = _adbCopyLatestFrame(_frameBuf, _frameBufCap, lastSeq, _outSeq, _outW, _outH);
    }
    if (code != 1) return null;
    final w = _outW.value;
    final h = _outH.value;
    final len = w * h * 4;
    if (len <= 0 || len > _frameBufCap) return null;
    final copy = Uint8List.fromList(_frameBuf.asTypedList(len));
    return PhoneFrameData(seq: _outSeq.value, width: w, height: h, rgba: copy);
  }

  @override
  CapturedTemplateResult savePhoneFrameCropPng(String savePath, ScreenRect rect) {
    if (!isNativeLoaded) {
      return const CapturedTemplateResult(ok: false, error: '原生引擎未加载');
    }
    final reqPtr = jsonEncode({'save_path': savePath, 'rect': rect.toJson()}).toNativeUtf8();
    try {
      final raw = _readOwnedString(_adbSaveCropPng(reqPtr));
      if (raw == null || raw.isEmpty) {
        return const CapturedTemplateResult(ok: false, error: '裁剪设备画面失败');
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['ok'] == true) {
        return CapturedTemplateResult(
          ok: true,
          path: map['path']?.toString() ?? savePath,
          rect: map['rect'] is Map<String, dynamic>
              ? ScreenRect.fromJson(map['rect'] as Map<String, dynamic>)
              : rect,
        );
      }
      return CapturedTemplateResult(ok: false, error: map['error']?.toString() ?? '裁剪失败');
    } catch (e) {
      return CapturedTemplateResult(ok: false, error: '$e');
    } finally {
      calloc.free(reqPtr);
    }
  }

  @override
  List<OverlayMarkerModel> getActiveOverlayMarkers() {
    if (!isNativeLoaded) return const [];
    final raw = _readOwnedString(_getOverlayMarkersJson());
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map(OverlayMarkerModel.fromJson)
          .whereType<OverlayMarkerModel>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  void dispose() {
    if (_frameBuf != nullptr) {
      calloc.free(_frameBuf);
      _frameBuf = nullptr;
      _frameBufCap = 0;
    }
    if (_outSeq != nullptr) {
      calloc.free(_outSeq);
      _outSeq = nullptr;
    }
    if (_outW != nullptr) {
      calloc.free(_outW);
      _outW = nullptr;
    }
    if (_outH != nullptr) {
      calloc.free(_outH);
      _outH = nullptr;
    }
    if (_handle != nullptr && _lib != null) {
      _engineFree(_handle);
      _handle = nullptr;
    }
  }
}

/// Safe in-memory stub used by widget tests or non-Windows previews.
class StubEngineBridge implements EngineBridge {
  EngineSnapshot _snapshot = const EngineSnapshot();
  List<Map<String, dynamic>>? lastPreviewMarkers;
  int? lastPreviewTtlMs;
  int clearOverlayCalls = 0;
  DeviceStatus _stubDeviceStatus = const DeviceStatus();
  List<AdbDeviceInfo> stubAdbDevices = const [
    AdbDeviceInfo(
      serial: 'MOCK_PHONE_01',
      state: 'device',
      model: 'Pixel Test',
      device: 'test',
    ),
  ];
  final List<String> stubAndroidEvents = [];

  @override
  bool get isNativeLoaded => false;

  @override
  String? get loadError => null;

  @override
  void updateQuickConfig(QuickClickConfig config) {}

  @override
  void updateActiveMacro(MacroScript? script) {}

  @override
  void setActiveMode(ActiveMode mode) {}

  @override
  void setRecordOptions(RecordOptions options) {}

  @override
  void setSoundEnabled(bool enabled) {}

  @override
  void setHotkeys(GlobalHotkeys hotkeys) {}

  @override
  void setHudConfig(HudConfig config) {}

  @override
  void clearMonitorLogs() {}

  @override
  void previewOverlayMarkers(List<Map<String, dynamic>> markers, {int ttlMs = 3000}) {
    lastPreviewMarkers = List<Map<String, dynamic>>.from(markers);
    lastPreviewTtlMs = ttlMs;
  }

  @override
  void clearOverlay() {
    lastPreviewMarkers = null;
    clearOverlayCalls += 1;
  }

  @override
  void startQuickClick() {
    _snapshot = const EngineSnapshot(
      status: EngineStatus.quickClicking,
      activeMode: ActiveMode.quickClicker,
      activeTaskName: '模拟连点',
    );
  }

  @override
  void startMacroPlayback() {
    _snapshot = const EngineSnapshot(
      status: EngineStatus.macroPlaying,
      activeMode: ActiveMode.macroPlayer,
      activeTaskName: '模拟宏回放',
    );
  }

  @override
  void toggleActiveMode() {
    if (_snapshot.isBusy) {
      stopAll();
    } else {
      startQuickClick();
    }
  }

  @override
  void startRecording() {
    _snapshot = const EngineSnapshot(
      status: EngineStatus.macroRecording,
      activeTaskName: '宏录制中',
    );
  }

  @override
  void stopRecording() {
    _snapshot = const EngineSnapshot();
  }

  @override
  void stopAll() {
    _snapshot = const EngineSnapshot();
  }

  @override
  EngineSnapshot getSnapshot() => _snapshot;

  @override
  MacroScript? takeRecordedMacro() => null;

  @override
  ({int x, int y})? getCursorPos() => (x: 960, y: 540);

  @override
  Future<OcrTestResult> testOcr({required String text, ScreenRect? region}) async {
    return OcrTestResult(
      ok: true,
      matched: text.isNotEmpty,
      recognizedText: '测试识别: $text',
      centerX: 640,
      centerY: 360,
      matchRect: const ScreenRect(x: 600, y: 345, width: 80, height: 30),
      elapsedMs: 18,
    );
  }

  @override
  Future<ImageTestResult> testImageMatch({
    required String templatePath,
    ScreenRect? region,
    double threshold = 0.85,
  }) async {
    return ImageTestResult(
      ok: true,
      matched: templatePath.isNotEmpty,
      confidence: 0.96,
      centerX: 640,
      centerY: 360,
      matchRect: const ScreenRect(x: 580, y: 330, width: 120, height: 60),
      elapsedMs: 11,
    );
  }

  @override
  Future<CapturedTemplateResult> captureTemplatePng(String savePath) async {
    return CapturedTemplateResult(
      ok: true,
      path: savePath,
      rect: const ScreenRect(x: 100, y: 120, width: 120, height: 60),
    );
  }

  @override
  Future<ScreenRect?> pickScreenRegion() async {
    return const ScreenRect(x: 100, y: 120, width: 320, height: 180);
  }

  @override
  bool isElevated() => false;

  @override
  bool relaunchAsAdmin() => false;

  @override
  bool setAlwaysOnTop(bool enabled) => true;

  @override
  void setAdbToolPaths({String? adbPath, String? serverPath}) {}

  @override
  void setSavedAdbAddrs(List<String> addrs) {}

  @override
  Future<({bool ok, List<AdbDeviceInfo> devices, bool hasPairingKey, String? error})>
      listAdbDevices() async {
    return (ok: true, devices: stubAdbDevices, hasPairingKey: true, error: null);
  }

  @override
  Future<({bool ok, String? message, String? error})> connectAdbTcp(String addr) async {
    return (ok: true, message: 'connected to $addr', error: null);
  }

  @override
  Future<({bool ok, String? message, String? error})> pairAdbTcp(String addr, String code) async {
    stubAndroidEvents.add('pair:$addr:$code');
    return (ok: true, message: 'Successfully paired to $addr', error: null);
  }

  @override
  Future<({bool ok, String? address, String? error})> enableAdbTcpip5555(String serial) async {
    const pinned = '192.168.1.181:5555';
    stubAndroidEvents.add('tcpip5555:$serial');
    stubAdbDevices = const [
      AdbDeviceInfo(
        serial: pinned,
        state: 'device',
        model: 'Pixel Test',
        device: 'test',
      ),
    ];
    return (ok: true, address: pinned, error: null);
  }

  @override
  Future<({bool ok, DeviceStatus? status, String? error})> selectTargetDevice({
    required String mode,
    String serial = '',
    int maxSize = 0,
    int maxFps = 30,
    int bitRate = 4000000,
    bool stayAwake = true,
    bool turnScreenOff = false,
  }) async {
    if (mode == 'adb') {
      _stubDeviceStatus = DeviceStatus(
        isAdb: true,
        serial: serial,
        deviceName: stubAdbDevices
            .firstWhere(
              (d) => d.serial == serial,
              orElse: () => AdbDeviceInfo(serial: serial, state: 'device', model: serial),
            )
            .model,
        connected: true,
        videoWidth: 1080,
        videoHeight: 2400,
        screenOff: turnScreenOff,
        frameSeq: 1,
      );
    } else {
      _stubDeviceStatus = const DeviceStatus();
    }
    return (ok: true, status: _stubDeviceStatus, error: null);
  }

  @override
  DeviceStatus getDeviceStatus() => _stubDeviceStatus;

  @override
  bool setPhoneDisplayPower(bool on) {
    _stubDeviceStatus = DeviceStatus(
      isAdb: _stubDeviceStatus.isAdb,
      serial: _stubDeviceStatus.serial,
      deviceName: _stubDeviceStatus.deviceName,
      connected: _stubDeviceStatus.connected,
      videoWidth: _stubDeviceStatus.videoWidth,
      videoHeight: _stubDeviceStatus.videoHeight,
      screenOff: !on,
      frameSeq: _stubDeviceStatus.frameSeq,
    );
    return true;
  }

  @override
  bool sendAndroidKey(String keyWire) {
    stubAndroidEvents.add('key:$keyWire');
    return true;
  }

  @override
  bool sendPhoneTouchEvent(int action, int x, int y) {
    stubAndroidEvents.add('touch:$action:$x,$y');
    return true;
  }

  @override
  PhoneFrameData? copyLatestPhoneFrame(int lastSeq) => null;

  @override
  CapturedTemplateResult savePhoneFrameCropPng(String savePath, ScreenRect rect) {
    return CapturedTemplateResult(ok: true, path: savePath, rect: rect);
  }

  @override
  List<OverlayMarkerModel> getActiveOverlayMarkers() => const [];

  @override
  void dispose() {}
}
