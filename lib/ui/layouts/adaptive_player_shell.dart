import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
import 'package:eval_audio/features/lyrics/lyrics_card.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/widgets/audio_specs_card.dart';
import 'package:eval_audio/features/player/widgets/dot_matrix_clock_card.dart';
import 'package:eval_audio/features/player/widgets/now_playing_card.dart';
import 'package:eval_audio/features/player/widgets/queue_library_card.dart';
import 'package:eval_audio/features/player/widgets/transport_card.dart';
import 'package:eval_audio/features/splitter/split_studio_card.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

enum EvalPanelTab {
  library,
  lyrics,
  splitStudio,
}

/// Adaptive root shell ("One Core, Adaptive Skins") with Dot-Grid Hardware
/// backdrop, Smart Drag & Drop (Audio -> Library, Video -> Split Studio),
/// Media Keys, Synced Lyrics, and 3-Tier FFmpeg Split Studio.
class AdaptivePlayerShell extends ConsumerStatefulWidget {
  const AdaptivePlayerShell({super.key});

  static const double desktopBreakpoint = 900;

  @override
  ConsumerState<AdaptivePlayerShell> createState() =>
      _AdaptivePlayerShellState();
}

class _AdaptivePlayerShellState extends ConsumerState<AdaptivePlayerShell> {
  bool _isDraggingOver = false;
  EvalPanelTab _activeTab = EvalPanelTab.library;
  String? _pendingSplitFilePath;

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

  Widget _buildActiveRightPanel({required bool isDesktop}) {
    final height = isDesktop ? 510.0 : 360.0;
    return switch (_activeTab) {
      EvalPanelTab.library => QueueLibraryCard(maxListHeight: height),
      EvalPanelTab.lyrics => LyricsCard(maxHeight: height),
      EvalPanelTab.splitStudio => SplitStudioCard(
          maxHeight: height,
          initialFilePath: _pendingSplitFilePath,
          onSplitImported: () {
            if (mounted) {
              setState(() => _activeTab = EvalPanelTab.library);
            }
          },
        ),
    };
  }

  void _handleDroppedFiles(List<String> paths) {
    if (paths.isEmpty) return;

    // Smart routing: if the user drops a raw video (.mp4/.mkv/.webm/.mov),
    // route directly into Split Studio for 3-tier lossless album splitting!
    final droppedVideo = paths.where((fp) {
      final ext = p.extension(fp).replaceFirst('.', '').toLowerCase();
      return kVideoSplitExtensions.contains(ext);
    }).firstOrNull;

    if (droppedVideo != null) {
      setState(() {
        _pendingSplitFilePath = droppedVideo;
        _activeTab = EvalPanelTab.splitStudio;
      });
      return;
    }

    setState(() => _activeTab = EvalPanelTab.library);
    final controller = ref.read(playerControllerProvider.notifier);
    unawaited(controller.importDroppedPaths(paths));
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
          _handleDroppedFiles(paths);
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
                      final tabSwitcher = _PanelTabBar(
                        activeTab: _activeTab,
                        onTabSelected: (tab) =>
                            setState(() => _activeTab = tab),
                      );
                      final activePanel =
                          _buildActiveRightPanel(isDesktop: isDesktop);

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
                                  ? _DesktopBentoLayout(
                                      tabSwitcher: tabSwitcher,
                                      activePanel: activePanel,
                                    )
                                  : _MobileBentoLayout(
                                      tabSwitcher: tabSwitcher,
                                      activePanel: activePanel,
                                    ),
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

class _PanelTabBar extends StatelessWidget {
  const _PanelTabBar({
    required this.activeTab,
    required this.onTabSelected,
  });

  final EvalPanelTab activeTab;
  final ValueChanged<EvalPanelTab> onTabSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: EvalColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: EvalColors.border),
      ),
      child: Row(
        children: [
          _TabSegment(
            icon: Icons.library_music_rounded,
            label: 'LIBRARY',
            selected: activeTab == EvalPanelTab.library,
            onTap: () => onTabSelected(EvalPanelTab.library),
          ),
          _TabSegment(
            icon: Icons.lyrics_rounded,
            label: 'LYRICS',
            selected: activeTab == EvalPanelTab.lyrics,
            onTap: () => onTabSelected(EvalPanelTab.lyrics),
          ),
          _TabSegment(
            icon: Icons.content_cut_rounded,
            label: 'SPLIT',
            selected: activeTab == EvalPanelTab.splitStudio,
            goldAccent: true,
            onTap: () => onTabSelected(EvalPanelTab.splitStudio),
          ),
        ],
      ),
    );
  }
}

class _TabSegment extends StatelessWidget {
  const _TabSegment({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.goldAccent = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool goldAccent;

  @override
  Widget build(BuildContext context) {
    final activeColor = goldAccent ? EvalColors.hiResGold : EvalColors.accent;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? activeColor.withAlpha(30) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? activeColor.withAlpha(140) : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? activeColor : EvalColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EvalTheme.monoStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? activeColor : EvalColors.textSecondary,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
            ],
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
                    'DROP AUDIO OR VIDEO FILES',
                    style: EvalTheme.monoStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textPrimary,
                      letterSpacing: 2.0,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Audio/Folders → Library  •  Video (.mp4/.mkv/.webm) → Split Studio',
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
              'v0.5',
              style: EvalTheme.monoStyle(
                fontSize: 11,
                color: EvalColors.textMuted,
              ),
            ),
          ],
        ),
        CompactDotMatrixClock(showDate: isDesktop),
        if (isDesktop)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: EvalColors.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: EvalColors.border),
            ),
            child: Text(
              'WINDOWS // BENTO GRID',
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
  const _DesktopBentoLayout({
    required this.tabSwitcher,
    required this.activePanel,
  });

  final Widget tabSwitcher;
  final Widget activePanel;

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
              children: [
                tabSwitcher,
                const SizedBox(height: 12),
                activePanel,
                const SizedBox(height: 12),
                const AudioSpecsCard(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MobileBentoLayout extends StatelessWidget {
  const _MobileBentoLayout({
    required this.tabSwitcher,
    required this.activePanel,
  });

  final Widget tabSwitcher;
  final Widget activePanel;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NowPlayingCard(compact: true),
          const SizedBox(height: 14),
          const TransportCard(),
          const SizedBox(height: 14),
          tabSwitcher,
          const SizedBox(height: 12),
          activePanel,
          const SizedBox(height: 12),
          const AudioSpecsCard(),
        ],
      ),
    );
  }
}
