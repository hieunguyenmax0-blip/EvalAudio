import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
import 'package:eval_audio/features/library/albums_view.dart';
import 'package:eval_audio/features/library/artists_view.dart';
import 'package:eval_audio/features/library/playlists_view.dart';
import 'package:eval_audio/features/library/up_next_queue_card.dart';
import 'package:eval_audio/features/lyrics/fullscreen_lyrics_screen.dart';
import 'package:eval_audio/features/lyrics/lyrics_card.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/player/widgets/audio_specs_card.dart';
import 'package:eval_audio/features/player/widgets/dot_matrix_clock_card.dart';
import 'package:eval_audio/features/player/widgets/now_playing_card.dart';
import 'package:eval_audio/features/player/widgets/queue_library_card.dart';
import 'package:eval_audio/features/player/widgets/transport_card.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/features/settings/settings_screen.dart';
import 'package:eval_audio/features/splitter/split_studio_card.dart';
import 'package:eval_audio/features/sync/lan_sync_card.dart';
import 'package:eval_audio/ui/theme/cover_color_extractor.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Top-level destinations combining Harmonoid's adaptive navigation,
/// Rune's dark hardware aesthetic, and Namida's local library organization.
enum EvalNavSection {
  nowPlaying,
  songs,
  albums,
  artists,
  playlists,
  splitStudio,
  lanSync,
  settings,
}

/// Companion panel switcher inside the Now Playing stage.
enum StageCompanionTab {
  library,
  lyrics,
  upNext,
}

/// Adaptive root shell ("One Core, Adaptive Skins") featuring:
/// - Desktop Left Hardware Sidebar + Persistent Bottom Mini-Player
/// - Mobile Bottom Navigation Bar + Compact Mini-Player
/// - Dedicated full-width Songs, Albums Grid, Artists, Playlists, Split & Sync views
/// - Smart Drag & Drop (Audio -> Songs, Video -> Split Studio) & Media Keys
class AdaptivePlayerShell extends ConsumerStatefulWidget {
  const AdaptivePlayerShell({super.key});

  static const double desktopBreakpoint = 900;

  @override
  ConsumerState<AdaptivePlayerShell> createState() =>
      _AdaptivePlayerShellState();
}

class _AdaptivePlayerShellState extends ConsumerState<AdaptivePlayerShell> {
  bool _isDraggingOver = false;
  bool _preferThreeColumnDesktop = true;
  EvalNavSection _navSection = EvalNavSection.nowPlaying;
  StageCompanionTab _companionTab = StageCompanionTab.library;
  StageCompanionTab _centerQueueTab = StageCompanionTab.library;
  String? _pendingSplitFilePath;

  void _selectSection(EvalNavSection section, {bool enableHaptics = false}) {
    if (enableHaptics) {
      HapticFeedback.selectionClick();
    }
    setState(() => _navSection = section);
  }

  void _jumpToLyricsStage() {
    setState(() {
      _navSection = EvalNavSection.nowPlaying;
      _companionTab = StageCompanionTab.lyrics;
    });
  }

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

    final primaryCtx = FocusManager.instance.primaryFocus?.context;
    final isTypingInEditable = primaryCtx != null &&
        (primaryCtx.widget is EditableText ||
            primaryCtx.findAncestorWidgetOfExactType<EditableText>() != null);
    if (isTypingInEditable) {
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.space) {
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

  void _handleDroppedFiles(List<String> paths) {
    if (paths.isEmpty) return;

    final droppedVideo = paths.where((fp) {
      final ext = p.extension(fp).replaceFirst('.', '').toLowerCase();
      return kVideoSplitExtensions.contains(ext);
    }).firstOrNull;

    if (droppedVideo != null) {
      setState(() {
        _pendingSplitFilePath = droppedVideo;
        _navSection = EvalNavSection.splitStudio;
      });
      return;
    }

    setState(() {
      _navSection = EvalNavSection.nowPlaying;
      _companionTab = StageCompanionTab.library;
    });
    final controller = ref.read(playerControllerProvider.notifier);
    unawaited(controller.importDroppedPaths(paths));
  }

  Widget _buildStageCompanionPanel({required bool isDesktop}) {
    final mobileHeight = isDesktop ? 510.0 : 380.0;
    return switch (_companionTab) {
      StageCompanionTab.library => QueueLibraryCard(
          maxListHeight: mobileHeight,
          expandHeight: isDesktop,
          onOpenLyrics: () =>
              setState(() => _companionTab = StageCompanionTab.lyrics),
        ),
      StageCompanionTab.lyrics => LyricsCard(
          maxHeight: mobileHeight,
          expandHeight: isDesktop,
          onOpenLibrary: () =>
              setState(() => _companionTab = StageCompanionTab.library),
        ),
      StageCompanionTab.upNext => UpNextQueueCard(
          maxHeight: mobileHeight,
          expandHeight: isDesktop,
          onOpenSongs: () => setState(() => _navSection = EvalNavSection.songs),
        ),
    };
  }

  Widget _buildActiveSection({
    required EvalNavSection effectiveSection,
    required bool isDesktop,
    required PlatformCapabilities caps,
  }) {
    final companionSwitcher = _StageCompanionTabBar(
      activeTab: _companionTab,
      onTabSelected: (tab) {
        if (caps.supportsHaptics) {
          HapticFeedback.selectionClick();
        }
        setState(() => _companionTab = tab);
      },
    );

    final centerQueueSwitcher = _CenterQueueTabBar(
      activeTab: _centerQueueTab,
      onTabSelected: (tab) => setState(() => _centerQueueTab = tab),
    );
    final centerQueuePanel = _centerQueueTab == StageCompanionTab.upNext
        ? UpNextQueueCard(
            expandHeight: true,
            onOpenSongs: () => setState(() => _navSection = EvalNavSection.songs),
          )
        : QueueLibraryCard(
            expandHeight: true,
            onOpenLyrics: _jumpToLyricsStage,
          );

    return switch (effectiveSection) {
      EvalNavSection.nowPlaying => isDesktop
          ? _DesktopNowPlayingStage(
              preferThreeColumn: _preferThreeColumnDesktop,
              companionSwitcher: companionSwitcher,
              companionPanel: _buildStageCompanionPanel(isDesktop: true),
              centerQueueSwitcher: centerQueueSwitcher,
              centerQueuePanel: centerQueuePanel,
              onOpenAudioSettings: () =>
                  _selectSection(EvalNavSection.settings),
              onFocusLibrary: () =>
                  setState(() => _centerQueueTab = StageCompanionTab.library),
            )
          : _MobileNowPlayingStage(
              companionSwitcher: companionSwitcher,
              companionPanel: _buildStageCompanionPanel(isDesktop: false),
            ),
      EvalNavSection.songs => QueueLibraryCard(
          expandHeight: true,
          onOpenLyrics: _jumpToLyricsStage,
        ),
      EvalNavSection.albums => AlbumsLibraryView(
          onOpenNowPlaying: _jumpToLyricsStage,
        ),
      EvalNavSection.artists => ArtistsLibraryView(
          onOpenNowPlaying: _jumpToLyricsStage,
        ),
      EvalNavSection.playlists => PlaylistsLibraryView(
          onOpenNowPlaying: _jumpToLyricsStage,
        ),
      EvalNavSection.splitStudio => SplitStudioCard(
          expandHeight: true,
          initialFilePath: _pendingSplitFilePath,
          onSplitImported: () {
            if (mounted) {
              setState(() => _navSection = EvalNavSection.albums);
            }
          },
        ),
      EvalNavSection.lanSync => const LanSyncCard(expandHeight: true),
      EvalNavSection.settings => SettingsScreen(
          onOpenLanSync: () => _selectSection(EvalNavSection.lanSync),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final caps = ref.watch(platformCapabilitiesProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final paletteAsync = ref.watch(ambientPaletteProvider);
    final ambientPalette = paletteAsync.asData?.value ??
        CoverColorExtractor.fallbackFor(
          isLossless: state.currentTrack?.isLossless ?? false,
        );

    final effectiveSection = (!caps.supportsLocalFfmpegSplit &&
            _navSection == EvalNavSection.splitStudio)
        ? EvalNavSection.nowPlaying
        : _navSection;

    final showMiniPlayer = effectiveSection != EvalNavSection.nowPlaying;

    final isOledBlack = state.themeSurfaceMode == EvalThemeSurfaceMode.oledBlack;
    final hapticsAllowed = caps.supportsHaptics && state.hapticsEnabled;

    final scaffold = Scaffold(
      backgroundColor: isOledBlack ? Colors.black : EvalColors.background,
      body: AmbientGlowBackdrop(
        palette: ambientPalette,
        enabled: state.ambientGlowEnabled,
        pureOledBlack: isOledBlack,
        coverPath: state.currentTrack?.coverArtPath,
        isRemoteCover: state.currentTrack?.isRemoteCoverArt ?? false,
        isPlaying: state.isPlaying,
        child: DotGridBackdrop(
          dotColor: state.ambientGlowEnabled
              ? Colors.white.withAlpha(18)
              : (isOledBlack
                  ? const Color(0xFF101014)
                  : EvalColors.dotMatrix),
          child: Stack(
            children: [
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isDesktop = constraints.maxWidth >=
                        AdaptivePlayerShell.desktopBreakpoint;

                    final contentBody = _buildActiveSection(
                      effectiveSection: effectiveSection,
                      isDesktop: isDesktop,
                      caps: caps,
                    );

                    if (isDesktop) {
                      return Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _DesktopNavSidebar(
                              activeSection: effectiveSection,
                              state: state,
                              caps: caps,
                              ambientPalette: ambientPalette,
                              threeColumnEnabled: _preferThreeColumnDesktop,
                              onToggleThreeColumn: () => setState(
                                () => _preferThreeColumnDesktop =
                                    !_preferThreeColumnDesktop,
                              ),
                              onToggleAmbientGlow:
                                  controller.toggleAmbientGlow,
                              onSelect: (s) => _selectSection(s),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (state.lastError != null) ...[
                                    _ErrorStrip(
                                      message: state.lastError!,
                                      onDismiss: controller.dismissError,
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  Expanded(child: contentBody),
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 240),
                                    curve: Curves.easeOutCubic,
                                    child: showMiniPlayer
                                        ? Padding(
                                            padding:
                                                const EdgeInsets.only(top: 12),
                                            child: _MiniPlayerBar(
                                              state: state,
                                              controller: controller,
                                              onOpenStage: () => _selectSection(
                                                EvalNavSection.nowPlaying,
                                              ),
                                              onOpenLyrics: _jumpToLyricsStage,
                                              onOpenFullscreenLyrics: () =>
                                                  FullscreenLyricsScreen.open(
                                                context,
                                              ),
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    // Mobile / Android Adaptive Layout
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                          child: _MobileTopBar(
                            isPlaying: state.isPlaying,
                            ambientGlowEnabled: state.ambientGlowEnabled,
                            ambientAccent: ambientPalette.primary,
                            isSettingsActive:
                                effectiveSection == EvalNavSection.settings,
                            onToggleAmbientGlow: () {
                              if (hapticsAllowed) {
                                HapticFeedback.selectionClick();
                              }
                              controller.toggleAmbientGlow();
                            },
                            onTapSettings: () => _selectSection(
                              effectiveSection == EvalNavSection.settings
                                  ? EvalNavSection.nowPlaying
                                  : EvalNavSection.settings,
                              enableHaptics: hapticsAllowed,
                            ),
                            onTapBrand: () => _selectSection(
                              EvalNavSection.nowPlaying,
                              enableHaptics: hapticsAllowed,
                            ),
                          ),
                        ),
                        if (state.lastError != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                            child: _ErrorStrip(
                              message: state.lastError!,
                              onDismiss: controller.dismissError,
                            ),
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: contentBody,
                          ),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: showMiniPlayer
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    6,
                                    12,
                                    4,
                                  ),
                                  child: _MiniPlayerBar(
                                    state: state,
                                    controller: controller,
                                    compact: true,
                                    onOpenStage: () => _selectSection(
                                      EvalNavSection.nowPlaying,
                                      enableHaptics: caps.supportsHaptics,
                                    ),
                                    onOpenLyrics: _jumpToLyricsStage,
                                    onOpenFullscreenLyrics: () =>
                                        FullscreenLyricsScreen.open(context),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        _MobileBottomNavBar(
                          activeSection: effectiveSection,
                          showSplitTab: caps.supportsLocalFfmpegSplit,
                          onSelect: (s) => _selectSection(
                            s,
                            enableHaptics: caps.supportsHaptics,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (_isDraggingOver) const _DropOverlay(),
            ],
          ),
        ),
      ),
    );

    return Focus(
      autofocus: true,
      onKeyEvent: _handleGlobalKeyEvent,
      child: caps.supportsDragAndDrop
          ? DropTarget(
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
              child: scaffold,
            )
          : scaffold,
    );
  }
}

class _DesktopNavSidebar extends StatelessWidget {
  const _DesktopNavSidebar({
    required this.activeSection,
    required this.state,
    required this.caps,
    required this.ambientPalette,
    required this.threeColumnEnabled,
    required this.onToggleThreeColumn,
    required this.onToggleAmbientGlow,
    required this.onSelect,
  });

  final EvalNavSection activeSection;
  final EvalPlayerState state;
  final PlatformCapabilities caps;
  final AmbientPalette ambientPalette;
  final bool threeColumnEnabled;
  final VoidCallback onToggleThreeColumn;
  final VoidCallback onToggleAmbientGlow;
  final ValueChanged<EvalNavSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final ambient = AmbientSurfaceScope.maybeOf(context);
    return Container(
      width: 204,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: ambient?.chromeFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: ambient?.borderColor() ?? EvalColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Brand header
          Row(
            children: [
              _EvalBrandMark(size: 26, isPlaying: state.isPlaying),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'EVALAUDIO',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EvalTheme.monoStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: EvalColors.textPrimary,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'v0.95',
                style: EvalTheme.monoStyle(
                  fontSize: 9.5,
                  color: EvalColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const CompactDotMatrixClock(showDate: false),
          const SizedBox(height: 16),

          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _NavSectionHeader('STAGE'),
                  _SidebarNavItem(
                    icon: Icons.album_rounded,
                    label: 'NOW PLAYING',
                    selected: activeSection == EvalNavSection.nowPlaying,
                    trailingDot: state.isPlaying,
                    onTap: () => onSelect(EvalNavSection.nowPlaying),
                  ),
                  const SizedBox(height: 14),
                  _NavSectionHeader('LIBRARY'),
                  _SidebarNavItem(
                    icon: Icons.music_note_rounded,
                    label: 'SONGS',
                    badge: state.libraryTracks.length.toString(),
                    selected: activeSection == EvalNavSection.songs,
                    onTap: () => onSelect(EvalNavSection.songs),
                  ),
                  _SidebarNavItem(
                    icon: Icons.grid_view_rounded,
                    label: 'ALBUMS',
                    badge: state.albums.length.toString(),
                    selected: activeSection == EvalNavSection.albums,
                    onTap: () => onSelect(EvalNavSection.albums),
                  ),
                  _SidebarNavItem(
                    icon: Icons.person_rounded,
                    label: 'ARTISTS',
                    badge: state.artists.length.toString(),
                    selected: activeSection == EvalNavSection.artists,
                    onTap: () => onSelect(EvalNavSection.artists),
                  ),
                  _SidebarNavItem(
                    icon: Icons.queue_music_rounded,
                    label: 'PLAYLISTS',
                    badge: (state.playlists.length + 1).toString(),
                    selected: activeSection == EvalNavSection.playlists,
                    onTap: () => onSelect(EvalNavSection.playlists),
                  ),
                  const SizedBox(height: 14),
                  _NavSectionHeader('STUDIO & SYNC'),
                  if (caps.supportsLocalFfmpegSplit)
                    _SidebarNavItem(
                      icon: Icons.content_cut_rounded,
                      label: 'SPLIT',
                      goldAccent: true,
                      selected: activeSection == EvalNavSection.splitStudio,
                      onTap: () => onSelect(EvalNavSection.splitStudio),
                    ),
                  _SidebarNavItem(
                    icon: Icons.wifi_tethering_rounded,
                    label: 'SYNC',
                    goldAccent: true,
                    selected: activeSection == EvalNavSection.lanSync,
                    onTap: () => onSelect(EvalNavSection.lanSync),
                  ),
                  _SidebarNavItem(
                    icon: Icons.settings_rounded,
                    label: 'SETTINGS',
                    selected: activeSection == EvalNavSection.settings,
                    onTap: () => onSelect(EvalNavSection.settings),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 8),
          Tooltip(
            message: state.ambientGlowEnabled
                ? 'Ambient Glow ON (dynamic cover backdrop) — click to disable'
                : 'Ambient Glow OFF (pure dark) — click to enable',
            child: InkWell(
              onTap: onToggleAmbientGlow,
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: state.ambientGlowEnabled
                      ? ambientPalette.primary.withAlpha(30)
                      : EvalColors.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: state.ambientGlowEnabled
                        ? ambientPalette.primary.withAlpha(135)
                        : EvalColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      state.ambientGlowEnabled
                          ? Icons.auto_awesome_rounded
                          : Icons.blur_off_rounded,
                      size: 13,
                      color: state.ambientGlowEnabled
                          ? ambientPalette.primary
                          : EvalColors.textMuted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        state.ambientGlowEnabled
                            ? 'AMBIENT: ON'
                            : 'AMBIENT: OFF',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: EvalTheme.monoStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: state.ambientGlowEnabled
                              ? EvalColors.textPrimary
                              : EvalColors.textMuted,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: state.ambientGlowEnabled
                            ? ambientPalette.primary
                            : EvalColors.borderActive,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: threeColumnEnabled
                ? '3-Column Tech Glyph Dashboard (Deck • Waveform • Lyrics)'
                : '2-Column Compact Desktop Dashboard',
            child: InkWell(
              onTap: onToggleThreeColumn,
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: threeColumnEnabled
                      ? EvalColors.accentSoft
                      : EvalColors.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: threeColumnEnabled
                        ? EvalColors.accent.withAlpha(125)
                        : EvalColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      threeColumnEnabled
                          ? Icons.view_column_rounded
                          : Icons.view_agenda_rounded,
                      size: 13,
                      color: threeColumnEnabled
                          ? EvalColors.accent
                          : EvalColors.textMuted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        threeColumnEnabled ? 'DECK: 3-COL' : 'DECK: 2-COL',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: EvalTheme.monoStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: threeColumnEnabled
                              ? EvalColors.textPrimary
                              : EvalColors.textMuted,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: EvalColors.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: EvalColors.border),
            ),
            child: Text(
              caps.platformBadge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: EvalTheme.monoStyle(
                fontSize: 8.5,
                color: EvalColors.textMuted,
                letterSpacing: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EvalBrandMark extends StatelessWidget {
  const _EvalBrandMark({
    required this.size,
    required this.isPlaying,
  });

  final double size;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: isPlaying
            ? [
                BoxShadow(
                  color: EvalColors.accent.withAlpha(95),
                  blurRadius: 10,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.asset(
          'assets/images/evalaudio_logo.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Container(
            color: const Color(0xFF15191D),
            alignment: Alignment.center,
            child: Icon(
              Icons.graphic_eq_rounded,
              size: size * 0.6,
              color: isPlaying ? EvalColors.accent : EvalColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _NavSectionHeader extends StatelessWidget {
  const _NavSectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: Text(
        title,
        style: EvalTheme.monoStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: EvalColors.textMuted,
          letterSpacing: 1.6,
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  const _SidebarNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
    this.goldAccent = false,
    this.trailingDot = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final bool goldAccent;
  final bool trailingDot;

  @override
  Widget build(BuildContext context) {
    final activeColor = goldAccent ? EvalColors.hiResGold : EvalColors.accent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? activeColor.withAlpha(28) : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? activeColor.withAlpha(140) : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? activeColor : EvalColors.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EvalTheme.monoStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? activeColor : EvalColors.textPrimary,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              if (trailingDot)
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: EvalColors.accent,
                  ),
                )
              else if (badge != null)
                Text(
                  badge!,
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    color: selected ? activeColor : EvalColors.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniPlayerBar extends StatelessWidget {
  const _MiniPlayerBar({
    required this.state,
    required this.controller,
    required this.onOpenStage,
    required this.onOpenLyrics,
    required this.onOpenFullscreenLyrics,
    this.compact = false,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final VoidCallback onOpenStage;
  final VoidCallback onOpenLyrics;
  final VoidCallback onOpenFullscreenLyrics;
  final bool compact;

  String _fmtDuration(Duration d) {
    final total = d.inSeconds;
    final mins = (total ~/ 60).toString().padLeft(2, '0');
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final coverPath = track?.coverArtPath;
    final hasCover = coverPath != null &&
        coverPath.isNotEmpty &&
        !coverPath.startsWith('http') &&
        File(coverPath).existsSync();
    final progressColor =
        (track?.isLossless ?? false) ? EvalColors.hiResGold : EvalColors.accent;
    final ambient = AmbientSurfaceScope.maybeOf(context);
    final totalMs = state.duration.inMilliseconds;
    final canSeek = state.hasTrack &&
        totalMs > 0 &&
        !(track?.isRemoteStream ?? false);

    return Container(
      decoration: BoxDecoration(
        color: ambient?.chromeFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: state.isPlaying
              ? progressColor.withAlpha(140)
              : (ambient?.borderColor() ?? EvalColors.borderActive),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 14,
              compact ? 8 : 10,
              compact ? 10 : 14,
              compact ? 4 : 6,
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onOpenStage,
                    borderRadius: BorderRadius.circular(10),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: EvalColors.background,
                            borderRadius: BorderRadius.circular(9),
                            border: hasCover
                                ? null
                                : Border.all(color: EvalColors.border),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: hasCover
                                ? Image.file(File(coverPath), fit: BoxFit.cover)
                                : Icon(
                                    Icons.album_rounded,
                                    size: 20,
                                    color: state.isPlaying
                                        ? EvalColors.accent
                                        : EvalColors.textMuted,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track?.title ?? 'NO TRACK PLAYING',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: EvalColors.textPrimary,
                                ),
                              ),
                              Text(
                                track != null
                                    ? '${track.artist} • ${track.album}'
                                    : 'Tap to open Now Playing stage',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: EvalColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (!compact) ...[
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: state.hasTrack ? controller.previous : null,
                    icon: const Icon(Icons.skip_previous_rounded, size: 20),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
                Material(
                  color: EvalColors.accent,
                  borderRadius: BorderRadius.circular(11),
                  child: InkWell(
                    onTap: (state.hasTrack ||
                            state.filteredLibraryTracks.isNotEmpty)
                        ? controller.playOrPause
                        : null,
                    borderRadius: BorderRadius.circular(11),
                    child: Padding(
                      padding: const EdgeInsets.all(7),
                      child: Icon(
                        state.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next',
                  onPressed: state.hasTrack ? controller.next : null,
                  icon: const Icon(Icons.skip_next_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                ),
                if (!compact) ...[
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: onOpenLyrics,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: EvalColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: EvalColors.border),
                      ),
                      child: Text(
                        'LYRICS',
                        style: EvalTheme.monoStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  if (state.hasTrack) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Fullscreen Immersive Lyrics',
                      child: InkWell(
                        onTap: onOpenFullscreenLyrics,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: EvalColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: EvalColors.border),
                          ),
                          child: const Icon(
                            Icons.open_in_full_rounded,
                            size: 13,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          // Clean bottom track time & seekable progress bar
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 14,
              0,
              compact ? 10 : 14,
              compact ? 7 : 9,
            ),
            child: Row(
              children: [
                Text(
                  _fmtDuration(state.position),
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: state.isPlaying
                        ? progressColor
                        : EvalColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      void seekAtDx(double dx) {
                        if (!canSeek || constraints.maxWidth <= 0) return;
                        final ratio =
                            (dx / constraints.maxWidth).clamp(0.0, 1.0);
                        controller.seek(
                          Duration(milliseconds: (ratio * totalMs).round()),
                        );
                      }

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => seekAtDx(d.localPosition.dx),
                        onHorizontalDragUpdate: (d) =>
                            seekAtDx(d.localPosition.dx),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: state.progress,
                              minHeight: 3.5,
                              backgroundColor: Colors.white.withAlpha(24),
                              color: progressColor,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  totalMs > 0 ? _fmtDuration(state.duration) : 'LIVE',
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    color: EvalColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.isPlaying,
    required this.ambientGlowEnabled,
    required this.ambientAccent,
    required this.isSettingsActive,
    required this.onToggleAmbientGlow,
    required this.onTapSettings,
    required this.onTapBrand,
  });

  final bool isPlaying;
  final bool ambientGlowEnabled;
  final Color ambientAccent;
  final bool isSettingsActive;
  final VoidCallback onToggleAmbientGlow;
  final VoidCallback onTapSettings;
  final VoidCallback onTapBrand;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: onTapBrand,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _EvalBrandMark(size: 22, isPlaying: isPlaying),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    'EVALAUDIO',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: EvalTheme.monoStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textPrimary,
                      letterSpacing: 1.6,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: ambientGlowEnabled
              ? 'Ambient Glow ON — tap to disable'
              : 'Ambient Glow OFF — tap to enable',
          child: InkWell(
            onTap: onToggleAmbientGlow,
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: ambientGlowEnabled
                    ? ambientAccent.withAlpha(32)
                    : EvalColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: ambientGlowEnabled
                      ? ambientAccent.withAlpha(140)
                      : EvalColors.border,
                ),
              ),
              child: Icon(
                ambientGlowEnabled
                    ? Icons.auto_awesome_rounded
                    : Icons.blur_off_rounded,
                size: 13,
                color: ambientGlowEnabled
                    ? ambientAccent
                    : EvalColors.textMuted,
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Tooltip(
          message: 'Settings',
          child: InkWell(
            onTap: onTapSettings,
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: isSettingsActive
                    ? EvalColors.accent.withAlpha(38)
                    : EvalColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isSettingsActive
                      ? EvalColors.accent.withAlpha(160)
                      : EvalColors.border,
                ),
              ),
              child: Icon(
                Icons.settings_rounded,
                size: 13,
                color: isSettingsActive
                    ? EvalColors.accent
                    : EvalColors.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        const CompactDotMatrixClock(showDate: false, compact: true),
      ],
    );
  }
}

class _MobileBottomNavBar extends StatelessWidget {
  const _MobileBottomNavBar({
    required this.activeSection,
    required this.showSplitTab,
    required this.onSelect,
  });

  final EvalNavSection activeSection;
  final bool showSplitTab;
  final ValueChanged<EvalNavSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final items = <(EvalNavSection, IconData, String, bool)>[
      (EvalNavSection.nowPlaying, Icons.album_rounded, 'PLAY', false),
      (EvalNavSection.songs, Icons.music_note_rounded, 'SONGS', false),
      (EvalNavSection.albums, Icons.grid_view_rounded, 'ALBUMS', false),
      (EvalNavSection.artists, Icons.person_rounded, 'ARTISTS', false),
      (EvalNavSection.playlists, Icons.queue_music_rounded, 'LISTS', false),
      (EvalNavSection.lanSync, Icons.wifi_tethering_rounded, 'SYNC', true),
    ];

    final ambient = AmbientSurfaceScope.maybeOf(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      decoration: BoxDecoration(
        color: ambient?.chromeFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ambient?.borderColor() ?? EvalColors.border,
        ),
      ),
      child: Row(
        children: items.map((entry) {
          final (section, icon, label, isGold) = entry;
          final selected = activeSection == section;
          final activeColor = isGold ? EvalColors.hiResGold : EvalColors.accent;
          return Expanded(
            child: InkWell(
              onTap: () => onSelect(section),
              borderRadius: BorderRadius.circular(11),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? activeColor.withAlpha(28)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 16,
                      color: selected ? activeColor : EvalColors.textSecondary,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: EvalTheme.monoStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color:
                            selected ? activeColor : EvalColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}

class _StageCompanionTabBar extends StatelessWidget {
  const _StageCompanionTabBar({
    required this.activeTab,
    required this.onTabSelected,
  });

  final StageCompanionTab activeTab;
  final ValueChanged<StageCompanionTab> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final ambient = AmbientSurfaceScope.maybeOf(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: ambient?.chromeFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ambient?.borderColor() ?? EvalColors.border,
        ),
      ),
      child: Row(
        children: [
          _TabSegment(
            icon: Icons.library_music_rounded,
            label: 'LIBRARY',
            selected: activeTab == StageCompanionTab.library,
            onTap: () => onTabSelected(StageCompanionTab.library),
          ),
          _TabSegment(
            icon: Icons.lyrics_rounded,
            label: 'LYRICS',
            selected: activeTab == StageCompanionTab.lyrics,
            onTap: () => onTabSelected(StageCompanionTab.lyrics),
          ),
          _TabSegment(
            icon: Icons.queue_music_rounded,
            label: 'UP NEXT',
            selected: activeTab == StageCompanionTab.upNext,
            goldAccent: true,
            onTap: () => onTabSelected(StageCompanionTab.upNext),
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

class _CenterQueueTabBar extends StatelessWidget {
  const _CenterQueueTabBar({
    required this.activeTab,
    required this.onTabSelected,
  });

  final StageCompanionTab activeTab;
  final ValueChanged<StageCompanionTab> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final ambient = AmbientSurfaceScope.maybeOf(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: ambient?.chromeFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ambient?.borderColor() ?? EvalColors.border,
        ),
      ),
      child: Row(
        children: [
          _TabSegment(
            icon: Icons.library_music_rounded,
            label: 'LIBRARY',
            selected: activeTab != StageCompanionTab.upNext,
            onTap: () => onTabSelected(StageCompanionTab.library),
          ),
          _TabSegment(
            icon: Icons.queue_music_rounded,
            label: 'UP NEXT',
            selected: activeTab == StageCompanionTab.upNext,
            goldAccent: true,
            onTap: () => onTabSelected(StageCompanionTab.upNext),
          ),
        ],
      ),
    );
  }
}

class _DesktopNowPlayingStage extends StatelessWidget {
  const _DesktopNowPlayingStage({
    required this.preferThreeColumn,
    required this.companionSwitcher,
    required this.companionPanel,
    required this.centerQueueSwitcher,
    required this.centerQueuePanel,
    required this.onOpenAudioSettings,
    required this.onFocusLibrary,
  });

  final bool preferThreeColumn;
  final Widget companionSwitcher;
  final Widget companionPanel;
  final Widget centerQueueSwitcher;
  final Widget centerQueuePanel;
  final VoidCallback onOpenAudioSettings;
  final VoidCallback onFocusLibrary;

  /// Stage width threshold where the 3-Column Tech Glyph Matrix Dashboard
  /// activates automatically (activates on 1280px+ Windows screens, collapses
  /// smoothly to 2-Column on narrower desktop windows).
  static const double threeColumnStageWidth = 920;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final useThreeColumn =
            preferThreeColumn && constraints.maxWidth >= threeColumnStageWidth;

        if (useThreeColumn) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // LEFT COLUMN: Album Art / Vinyl Disc + Signal Path / DAC Info
              Expanded(
                flex: 29,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const NowPlayingCard(
                        compact: true,
                        showSeekSection: false,
                        dashboardLeftMode: true,
                      ),
                      const SizedBox(height: 12),
                      SignalPathDacCard(
                        onOpenAudioSettings: onOpenAudioSettings,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // CENTER COLUMN: Large Red Waveform + Transport Controls + Queue
              Expanded(
                flex: 39,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const TransportCard(includeWaveform: true),
                    const SizedBox(height: 12),
                    centerQueueSwitcher,
                    const SizedBox(height: 10),
                    Expanded(child: centerQueuePanel),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // RIGHT COLUMN: Always-Visible Synced Lyrics (Space Mono / Inter)
              Expanded(
                flex: 32,
                child: LyricsCard(
                  expandHeight: true,
                  onOpenLibrary: onFocusLibrary,
                ),
              ),
            ],
          );
        }

        // 2-COLUMN COMPACT DESKTOP DASHBOARD
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: const [
                    NowPlayingCard(compact: false),
                    SizedBox(height: 14),
                    TransportCard(),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  companionSwitcher,
                  const SizedBox(height: 12),
                  Expanded(child: companionPanel),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MobileNowPlayingStage extends StatelessWidget {
  const _MobileNowPlayingStage({
    required this.companionSwitcher,
    required this.companionPanel,
  });

  final Widget companionSwitcher;
  final Widget companionPanel;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NowPlayingCard(compact: true),
          const SizedBox(height: 12),
          const TransportCard(),
          const SizedBox(height: 12),
          companionSwitcher,
          const SizedBox(height: 10),
          companionPanel,
        ],
      ),
    );
  }
}
