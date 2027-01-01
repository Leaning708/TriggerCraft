import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_localization.dart';
import 'core/theme.dart';
import 'ffi/native_bridge.dart';
import 'shell/app_shell.dart';
import 'state/app_store.dart';

void _appendCrashLog(String source, Object error, StackTrace? stack) {
  try {
    final appData = Platform.environment['APPDATA'];
    final dirPath = (appData != null && appData.isNotEmpty)
        ? '$appData\\TriggerCraft'
        : '${Directory.current.path}\\.triggercraft_data';
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final logFile = File('$dirPath\\crash.log');
    final entry = '[${DateTime.now().toIso8601String()}] $source: $error\n${stack ?? ''}\n---\n';
    logFile.writeAsStringSync(entry, mode: FileMode.append);
  } catch (_) {
    // Never throw from crash logger.
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    _appendCrashLog('FlutterError', details.exception, details.stack);
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    _appendCrashLog('PlatformDispatcher', error, stack);
    return true;
  };

  final store = AppStore(bridge: NativeEngineBridge());
  runApp(TriggerCraftApp(store: store));
}

class TriggerCraftApp extends StatelessWidget {
  final AppStore store;
  const TriggerCraftApp({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return MaterialApp(
          title: 'TriggerCraft',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: AppLocalization.delegates,
          supportedLocales: AppLocalization.supportedLocales,
          theme: AppTheme.light(fontFamily: store.settings.fontFamily),
          darkTheme: AppTheme.dark(fontFamily: store.settings.fontFamily),
          themeMode: store.settings.darkMode ? ThemeMode.dark : ThemeMode.light,
          home: ExcludeSemantics(child: AppShell(store: store)),
        );
      },
    );
  }
}
