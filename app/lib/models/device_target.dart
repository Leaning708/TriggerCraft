import 'dart:typed_data';

import 'macro_script.dart';

class AdbDeviceInfo {
  final String serial;
  final String state;
  final String model;
  final String product;
  final String device;

  const AdbDeviceInfo({
    required this.serial,
    required this.state,
    required this.model,
    this.product = '',
    this.device = '',
  });

  bool get isReady => state == 'device';
  bool get isUnauthorized => state == 'unauthorized';

  String get stateLabel {
    switch (state) {
      case 'device':
        return '已授权';
      case 'unauthorized':
        return '待手机授权';
      case 'offline':
        return '离线';
      default:
        return state;
    }
  }

  factory AdbDeviceInfo.fromJson(Map<String, dynamic> json) => AdbDeviceInfo(
        serial: json['serial']?.toString() ?? '',
        state: json['state']?.toString() ?? '',
        model: json['model']?.toString() ?? '',
        product: json['product']?.toString() ?? '',
        device: json['device']?.toString() ?? '',
      );
}

class DeviceStatus {
  final bool isAdb;
  final String serial;
  final String deviceName;
  final bool connected;
  final int videoWidth;
  final int videoHeight;
  final bool screenOff;
  final int frameSeq;
  final String adbPath;
  final String serverPath;
  final String? lastError;

  const DeviceStatus({
    this.isAdb = false,
    this.serial = '',
    this.deviceName = '本机 (Windows)',
    this.connected = true,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.screenOff = false,
    this.frameSeq = 0,
    this.adbPath = '',
    this.serverPath = '',
    this.lastError,
  });

  String get shortLabel {
    if (!isAdb) return '本机';
    return deviceName.isNotEmpty ? deviceName : serial;
  }

  String get resolutionLabel {
    if (videoWidth > 0 && videoHeight > 0) {
      return '$videoWidth×$videoHeight';
    }
    return '等待首帧';
  }

  factory DeviceStatus.fromJson(Map<String, dynamic> json) => DeviceStatus(
        isAdb: json['is_adb'] == true,
        serial: json['serial']?.toString() ?? '',
        deviceName: json['device_name']?.toString() ?? '本机 (Windows)',
        connected: json['connected'] != false,
        videoWidth: (json['video_width'] as num?)?.toInt() ?? 0,
        videoHeight: (json['video_height'] as num?)?.toInt() ?? 0,
        screenOff: json['screen_off'] == true,
        frameSeq: (json['frame_seq'] as num?)?.toInt() ?? 0,
        adbPath: json['adb_path']?.toString() ?? '',
        serverPath: json['server_path']?.toString() ?? '',
        lastError: json['last_error']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'is_adb': isAdb,
        'serial': serial,
        'device_name': deviceName,
        'connected': connected,
        'video_width': videoWidth,
        'video_height': videoHeight,
        'screen_off': screenOff,
        'frame_seq': frameSeq,
        'adb_path': adbPath,
        'server_path': serverPath,
        'last_error': lastError,
      };
}

class PhoneFrameData {
  final int seq;
  final int width;
  final int height;
  final Uint8List rgba;

  const PhoneFrameData({
    required this.seq,
    required this.width,
    required this.height,
    required this.rgba,
  });
}

enum OverlayMarkerKind { searchRoi, matchBox, clickZone, clickPoint }

class OverlayMarkerModel {
  final OverlayMarkerKind kind;
  final ScreenRect? rect;
  final int cx;
  final int cy;
  final int rx;
  final int ry;
  final int x;
  final int y;
  final String label;

  const OverlayMarkerModel({
    required this.kind,
    this.rect,
    this.cx = 0,
    this.cy = 0,
    this.rx = 0,
    this.ry = 0,
    this.x = 0,
    this.y = 0,
    this.label = '',
  });

  static OverlayMarkerModel? fromJson(Map<String, dynamic> json) {
    final label = json['label']?.toString() ?? '';
    switch (json['kind']) {
      case 'search_roi':
        if (json['rect'] is! Map<String, dynamic>) return null;
        return OverlayMarkerModel(
          kind: OverlayMarkerKind.searchRoi,
          rect: ScreenRect.fromJson(json['rect'] as Map<String, dynamic>),
          label: label,
        );
      case 'match_box':
        if (json['rect'] is! Map<String, dynamic>) return null;
        return OverlayMarkerModel(
          kind: OverlayMarkerKind.matchBox,
          rect: ScreenRect.fromJson(json['rect'] as Map<String, dynamic>),
          label: label,
        );
      case 'click_zone':
        return OverlayMarkerModel(
          kind: OverlayMarkerKind.clickZone,
          cx: (json['cx'] as num?)?.toInt() ?? 0,
          cy: (json['cy'] as num?)?.toInt() ?? 0,
          rx: (json['rx'] as num?)?.toInt() ?? 0,
          ry: (json['ry'] as num?)?.toInt() ?? 0,
          label: label,
        );
      case 'click_point':
        return OverlayMarkerModel(
          kind: OverlayMarkerKind.clickPoint,
          x: (json['x'] as num?)?.toInt() ?? 0,
          y: (json['y'] as num?)?.toInt() ?? 0,
          label: label,
        );
      default:
        return null;
    }
  }
}
