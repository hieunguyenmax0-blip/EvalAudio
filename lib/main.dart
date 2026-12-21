import 'dart:io';

import 'package:eval_audio/ui/layouts/adaptive_player_shell.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  // Configure edge-to-edge pure dark Nothing OS system bars on Android.
  if (!kIsWeb && Platform.isAndroid) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );
  }

  runApp(const ProviderScope(child: EvalAudioApp()));
}

class EvalAudioApp extends StatelessWidget {
  const EvalAudioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EvalAudio',
      debugShowCheckedModeBanner: false,
      theme: EvalTheme.dark(),
      home: const AdaptivePlayerShell(),
    );
  }
}
