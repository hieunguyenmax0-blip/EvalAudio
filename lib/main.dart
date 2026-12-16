import 'package:eval_audio/ui/layouts/adaptive_player_shell.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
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
