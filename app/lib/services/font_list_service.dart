import 'dart:io';

import 'package:flutter/services.dart';

class FontListService {
  FontListService({Future<List<String>> Function()? loader})
      : _customLoader = loader;

  final Future<List<String>> Function()? _customLoader;
  static const MethodChannel _channel = MethodChannel('triggercraft/fonts');

  bool _loaded = false;
  List<String> _cache = const [];

  List<String> get fontFamilies => _cache;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (_customLoader != null) {
        _cache = _normalize(await _customLoader());
      } else if (Platform.isWindows || Platform.isMacOS) {
        final families = await _channel.invokeMethod<List<Object?>>('list');
        _cache = _normalize(families ?? const []);
      }
    } catch (_) {
      _cache = const [];
    }
  }

  static List<String> _normalize(Iterable<Object?> families) {
    return families.whereType<String>().toSet().toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }
}
