import 'dart:io';

import 'package:flutter/services.dart';

class WindowService {
  static const MethodChannel _channel = MethodChannel('triggercraft/window');

  static Future<void> startDragging() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('startDragging');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<bool> toggleMaximize() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await _channel.invokeMethod<bool>('toggleMaximize');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isMaximized() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await _channel.invokeMethod<bool>('isMaximized');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> close() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }
}
