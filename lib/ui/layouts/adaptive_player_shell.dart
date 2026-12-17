import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/widgets/audio_specs_card.dart';
import 'package:eval_audio/features/player/widgets/dot_matrix_clock_card.dart';
import 'package:eval_audio/features/player/widgets/now_playing_card.dart';
import 'package:eval_audio/features/player/widgets/queue_library_card.dart';
import 'package:eval_audio/features/player/widgets/transport_card.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Adaptive root shell ("One Core, Adaptive Skins") with Dot-Grid Hardware
/// backdrop, Windows Drag & Drop, and Media Key / Keyboard Shortcuts.
class AdaptivePlayerShell extends ConsumerStatefulWidget {
  const AdaptivePlayerShell({super.key});

  static const double desktopBreakpoint = 900;

  @override
  ConsumerState<AdaptivePlayerShell> createState() =>
      _AdaptivePlayerShellState();
}

class _AdaptivePlayerShellState extends ConsumerState<AdaptivePlayerShell> {
  bool _isDraggingOver = false;

  KeyEventResult _handleGlobalKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final controller = ref.read(playerControllerProvider.notifier);
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      unawaited(controller.playOrPause());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(controller.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(controller.previous());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaStop) {
      unawaited(controller.stop());
      return KeyEventResult.handled;
    }

    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    final isTypingInEditable = focusedWidget is EditableText;
    if (key == LogicalKeyboardKey.space && !isTypingInEditable) {
      unawaited(controller.playOrPause());
      return KeyEventResult.handled;
    }

    final isCtrlPressed = HardwareKeyboard.instance.isControlPressed;
    if (isCtrlPressed) {
      if (key == LogicalKeyboardKey.arrowRight) {
        unawaited(controller.next());
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        unawaited(controller.previous());
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        unawaited(controller.adjustVolume(0.05));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        unawaited(controller.adjustVolume(-0.05));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyS) {
        unawaited(controller.toggleShuffle());
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyL) {
        unawaited(controller.cycleLoopMode());
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    return Focus(
      autofocus: true,
      onKeyEvent: _handleGlobalKeyEvent,
      child: DropTarget(
        onDragEntered: (_) => setState(() => _isDraggingOver = true),
        onDragExited: (_) => setState(() => _isDraggingOver = false),
        onDragDone: (details) {
          setState(() => _isDraggingOver = false);
          final paths = details.files
              .map((item) => item.path)
              .where((path) => path.isNotEmpty)
              .toList(growable: false);
          if (paths.isNotEmpty) {
            unawaited(controller.importDroppedPaths(paths));
          }
        },
        child: Scaffold(
          backgroundColor: EvalColors.background,
          body: DotGridBackdrop(
            child: Stack(
              children: [
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isDesktop = constraints.maxWidth >=
                          AdaptivePlayerShell.desktopBreakpoint;
                      return Padding(
                        padding: EdgeInsets.all(isDesktop ? 22 : 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _TopStatusBar(
                              isDesktop: isDesktop,
                              isPlaying: state.isPlaying,
                            ),
                            if (state.lastError != null) ...[
                              const SizedBox(height: 12),
                              _ErrorStrip(
                                message: state.lastError!,
                                onDismiss: controller.dismissError,
                              ),
                            ],
                            const SizedBox(height: 16),
                            Expanded(
                              child: isDesktop
                                  ? const _DesktopBentoLayout()
                                  : const _MobileBentoLayout(),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (_isDraggingOver) const _DropOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DropOverlay extends StatelessWidget {
  const _DropOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: EvalColors.background.withAlpha(220),
          padding: const EdgeInsets.all(28),
          child: Container(
            decoration: BoxDecoration(
              color: EvalColors.accentSoft,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: EvalColors.accent, width: 2),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.file_download_outlined,
                    size: 54,
                    color: EvalColors.accent,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'DROP AUDIO FILES OR FOLDERS',
                    style: EvalTheme.monoStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textPrimary,
                      letterSpacing: 2.0,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Scans FLAC, WAV, ALAC, MP3 & cover art in background Isolate',
                    style: TextStyle(color: EvalColors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopStatusBar extends StatelessWidget {
  const _TopStatusBar({
    required this.isDesktop,
    required this.isPlaying,
  });

  final bool isDesktop;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isPlaying ? EvalColors.accent : EvalColors.textMuted,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'EVALAUDIO',
              style: EvalTheme.monoStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
                letterSpacing: 3.0,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'v0.3',
              style: EvalTheme.monoStyle(
                fontSize: 11,
                color: EvalColors.textMuted,
              ),
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: EvalColors.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: EvalColors.border),
          ),
          child: Text(
            isDesktop ? 'WINDOWS // BENTO GRID' : 'MOBILE // ADAPTIVE',
            style: EvalTheme.monoStyle(
              fontSize: 10,
              color: EvalColors.textSecondary,
              letterSpacing: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: EvalColors.accentSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: EvalColors.accent.withAlpha(150)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: EvalColors.accent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                color: EvalColors.textPrimary,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }
}

class _DesktopBentoLayout extends StatelessWidget {
  const _DesktopBentoLayout();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const [
                NowPlayingCard(compact: false),
                SizedBox(height: 16),
                TransportCard(),
                SizedBox(height: 16),
                DotMatrixClockCard(),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const [
                AudioSpecsCard(),
                SizedBox(height: 16),
                QueueLibraryCard(maxListHeight: 420),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MobileBentoLayout extends StatelessWidget {
  const _MobileBentoLayout();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: const [
          NowPlayingCard(compact: true),
          SizedBox(height: 14),
          TransportCard(),
          SizedBox(height: 14),
          DotMatrixClockCard(),
          SizedBox(height: 14),
          AudioSpecsCard(),
          SizedBox(height: 14),
          QueueLibraryCard(maxListHeight: 280),
        ],
      ),
    );
  }
}
