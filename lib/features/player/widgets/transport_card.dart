import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/widgets/now_playing_card.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:eval_audio/ui/widgets/nothing_hardware_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TransportCard extends ConsumerStatefulWidget {
  const TransportCard({
    super.key,
    this.includeWaveform = false,
  });

  /// When true (Windows 3-Column Center Deck), renders the large interactive
  /// Red Dot-Matrix Waveform directly above the transport controls.
  final bool includeWaveform;

  @override
  ConsumerState<TransportCard> createState() => _TransportCardState();
}

enum _DeckMode { volume, speed }

void _noopCallback() {}

class _TransportCardState extends ConsumerState<TransportCard> {
  static const List<double> _speedPresets = [
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
    2.5,
    3.0,
  ];

  _DeckMode _deckMode = _DeckMode.volume;
  bool _isSliderDragging = false;
  double _lastNonZeroVolume = 0.85;

  String _formatRate(double rate) {
    final formatted = rate == rate.roundToDouble()
        ? rate.toStringAsFixed(1)
        : (rate * 10 == (rate * 10).roundToDouble()
            ? rate.toStringAsFixed(1)
            : rate.toStringAsFixed(2));
    return '${formatted}x';
  }

  void _toggleMute(double currentVol, PlayerController controller) {
    if (currentVol > 0.01) {
      _lastNonZeroVolume = currentVol;
      controller.setVolume(0.0);
    } else {
      controller.setVolume(
        _lastNonZeroVolume > 0.05 ? _lastNonZeroVolume : 0.75,
      );
    }
  }

  void _toggleDeckMode(bool enableHaptics) {
    if (enableHaptics) {
      HapticFeedback.lightImpact();
    }
    setState(() {
      _deckMode =
          _deckMode == _DeckMode.volume ? _DeckMode.speed : _DeckMode.volume;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final caps = ref.watch(platformCapabilitiesProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    void hapticTap(VoidCallback action) {
      if (caps.supportsHaptics) {
        HapticFeedback.lightImpact();
      }
      action();
    }

    final loopIcon = switch (state.loopMode) {
      EvalLoopMode.off => Icons.repeat_rounded,
      EvalLoopMode.all => Icons.repeat_rounded,
      EvalLoopMode.one => Icons.repeat_one_rounded,
    };

    final fadeLabel = state.crossfadeSeconds == 0
        ? 'FADE: GAPLESS'
        : 'FADE: ${state.crossfadeSeconds}S';
    final rgLabel = 'RG: ${state.replayGainMode.name.toUpperCase()}';
    final exclusiveLabel =
        state.exclusiveAudio ? 'WASAPI: EXCL' : 'WASAPI: SHARED';
    final isCustomSpeed = (state.playbackRate - 1.0).abs() > 0.01;
    final isSpeedMode = _deckMode == _DeckMode.speed;
    final volumeIcon = state.volume <= 0.005
        ? Icons.volume_off_rounded
        : (state.volume < 0.45
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded);
    final activeModeColor =
        isSpeedMode ? EvalColors.hiResGold : EvalColors.accent;
    final podBorderColor = _isSliderDragging
        ? activeModeColor.withAlpha(200)
        : (isSpeedMode
            ? EvalColors.hiResGold.withAlpha(115)
            : EvalColors.border);

    return BentoCard(
      label: widget.includeWaveform
          ? (state.isShuffle
              ? 'Waveform & Deck • Smart Shuffle'
              : 'Waveform & Transport')
          : (state.isShuffle
              ? 'Transport • Smart Shuffle'
              : 'Transport & Gain'),
      isActive: state.isPlaying,
      padding: EdgeInsets.all(widget.includeWaveform ? 15 : 18),
      trailing: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: Text(
          'VOL ${(state.volume * 100).round()}%  •  ${_formatRate(state.playbackRate).toUpperCase()}',
          key: ValueKey(
            '${(state.volume * 100).round()}_${_formatRate(state.playbackRate)}',
          ),
          style: EvalTheme.monoStyle(
            fontSize: 10.5,
            color: isCustomSpeed
                ? EvalColors.hiResGold
                : EvalColors.textSecondary,
          ),
        ),
      ),
      child: Column(
        children: [
          if (widget.includeWaveform) ...[
            NowPlayingSeekWaveform(
              state: state,
              controller: controller,
              waveformHeight: 56,
              waveformRows: 7,
            ),
            const SizedBox(height: 12),
          ],
          // Symmetrical 5-button hardware transport row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _HardwareButton(
                tooltip: 'Smart Shuffle (Ctrl+S)',
                icon: Icons.shuffle_rounded,
                isToggled: state.isShuffle,
                onPressed: () => hapticTap(controller.toggleShuffle),
              ),
              _HardwareButton(
                tooltip: 'Previous (Ctrl+Left)',
                icon: Icons.skip_previous_rounded,
                onPressed: state.hasTrack
                    ? () => hapticTap(controller.previous)
                    : null,
              ),
              _PrimaryPlayButton(
                isPlaying: state.isPlaying,
                onPressed:
                    (state.hasTrack || state.filteredLibraryTracks.isNotEmpty)
                        ? () => hapticTap(controller.playOrPause)
                        : null,
              ),
              _HardwareButton(
                tooltip: 'Next (Ctrl+Right)',
                icon: Icons.skip_next_rounded,
                onPressed:
                    state.hasTrack ? () => hapticTap(controller.next) : null,
              ),
              _HardwareButton(
                tooltip: 'Repeat: ${state.loopMode.name} (Ctrl+L)',
                icon: loopIcon,
                isToggled: state.loopMode != EvalLoopMode.off,
                onPressed: () => hapticTap(controller.cycleLoopMode),
              ),
            ],
          ),
          SizedBox(height: widget.includeWaveform ? 12 : 16),
          // Unified Nothing OS 2-in-1 Volume <-> Speed Morph Pod
          AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: const Color(0xFF0A0A0D),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: podBorderColor, width: 1),
              boxShadow: [
                if (_isSliderDragging || isSpeedMode)
                  BoxShadow(
                    color: activeModeColor
                        .withAlpha(_isSliderDragging ? 34 : 18),
                    blurRadius: _isSliderDragging ? 18 : 12,
                    spreadRadius: _isSliderDragging ? 1 : 0,
                  ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Single integrated bar that morphs smoothly between VOL & SPD
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final isIncomingSpeed =
                          child.key == const ValueKey('deck_speed');
                      final offsetTween = Tween<Offset>(
                        begin: Offset(isIncomingSpeed ? 0.08 : -0.08, 0),
                        end: Offset.zero,
                      );
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: offsetTween.animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: isSpeedMode
                        ? NothingDotSlider(
                            key: const ValueKey('deck_speed'),
                            embedded: true,
                            enableHaptics: caps.supportsHaptics,
                            height: 46,
                            value: state.playbackRate.clamp(0.5, 3.0),
                            min: 0.5,
                            max: 3.0,
                            detentValue: 1.0,
                            wheelStep: 0.05,
                            leadingIcon: Icons.speed_rounded,
                            leadingTooltip: 'Reset tốc độ về 1.0x',
                            onLeadingTap: () =>
                                hapticTap(() => controller.setPlaybackRate(1.0)),
                            valueLabel:
                                _formatRate(state.playbackRate).toUpperCase(),
                            activeColor: EvalColors.hiResGold,
                            onDragStateChanged: (d) =>
                                setState(() => _isSliderDragging = d),
                            onChanged: controller.setPlaybackRate,
                            trailing: _ModeSwitchPill(
                              icon: volumeIcon,
                              label: '${(state.volume * 100).round()}%',
                              accentColor: EvalColors.accent,
                              isHighlighted: false,
                              tooltip: 'Quay lại chỉnh Âm lượng',
                              onTap: () => _toggleDeckMode(caps.supportsHaptics),
                            ),
                          )
                        : NothingDotSlider(
                            key: const ValueKey('deck_volume'),
                            embedded: true,
                            enableHaptics: caps.supportsHaptics,
                            height: 46,
                            value: state.volume,
                            min: 0.0,
                            max: 1.0,
                            wheelStep: 0.03,
                            leadingIcon: volumeIcon,
                            leadingTooltip:
                                state.volume <= 0.005 ? 'Bật tiếng' : 'Tắt tiếng',
                            onLeadingTap: () => hapticTap(
                              () => _toggleMute(state.volume, controller),
                            ),
                            valueLabel: '${(state.volume * 100).round()}%',
                            activeColor: EvalColors.accent,
                            onDragStateChanged: (d) =>
                                setState(() => _isSliderDragging = d),
                            onChanged: controller.setVolume,
                            trailing: _ModeSwitchPill(
                              icon: Icons.speed_rounded,
                              label:
                                  _formatRate(state.playbackRate).toUpperCase(),
                              accentColor: EvalColors.hiResGold,
                              isHighlighted: isCustomSpeed,
                              tooltip:
                                  'Chuyển sang chỉnh tốc độ 0.5x–3.0x (Chuột phải/Giữ để về 1.0x)',
                              onTap: () => _toggleDeckMode(caps.supportsHaptics),
                              onReset: () =>
                                  hapticTap(() => controller.setPlaybackRate(1.0)),
                            ),
                          ),
                  ),
                  // Quick-tap speed numbers glide open seamlessly in Speed Mode
                  AnimatedSize(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutQuart,
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, -0.14),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: isSpeedMode
                          ? Column(
                              key: const ValueKey('speed_numbers_open'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const _NothingDottedDivider(),
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(10, 8, 10, 10),
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.center,
                                    children: _speedPresets.map((preset) {
                                      final active =
                                          (state.playbackRate - preset).abs() <
                                              0.02;
                                      return _SpeedNumberChip(
                                        label:
                                            _formatRate(preset).toUpperCase(),
                                        isSelected: active,
                                        isDefault: preset == 1.0,
                                        onTap: () => hapticTap(
                                          () => controller
                                              .setPlaybackRate(preset),
                                        ),
                                      );
                                    }).toList(growable: false),
                                  ),
                                ),
                              ],
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('speed_numbers_closed'),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: widget.includeWaveform ? 10 : 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _AudioModePill(
                tooltip: 'Toggle Gapless vs Smooth Mood Fade (2s / 4s)',
                label: fadeLabel,
                isHighlighted: state.crossfadeSeconds > 0,
                onTap: controller.cycleCrossfade,
              ),
              _AudioModePill(
                tooltip:
                    'ReplayGain loudness normalization (prevents volume jumps)',
                label: rgLabel,
                isHighlighted: state.replayGainMode != EvalReplayGainMode.off,
                onTap: controller.cycleReplayGain,
              ),
              if (caps.supportsWasapiExclusive)
                _AudioModePill(
                  tooltip: 'Windows WASAPI Exclusive bit-perfect audio mode',
                  label: exclusiveLabel,
                  isHighlighted: state.exclusiveAudio,
                  goldAccent: true,
                  onTap: controller.toggleExclusiveAudio,
                )
              else
                const _AudioModePill(
                  tooltip:
                      'Android Foreground MediaSession & Background Playback active',
                  label: 'BG AUDIO: ON',
                  isHighlighted: true,
                  goldAccent: true,
                  onTap: _noopCallback,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModeSwitchPill extends StatelessWidget {
  const _ModeSwitchPill({
    required this.icon,
    required this.label,
    required this.accentColor,
    required this.isHighlighted,
    required this.tooltip,
    required this.onTap,
    this.onReset,
  });

  final IconData icon;
  final String label;
  final Color accentColor;
  final bool isHighlighted;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onReset,
          onSecondaryTap: onReset,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: isHighlighted
                  ? accentColor.withAlpha(30)
                  : EvalColors.surfaceElevated.withAlpha(190),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isHighlighted
                    ? accentColor.withAlpha(165)
                    : EvalColors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13,
                  color: isHighlighted ? accentColor : EvalColors.textSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color:
                        isHighlighted ? accentColor : EvalColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedNumberChip extends StatelessWidget {
  const _SpeedNumberChip({
    required this.label,
    required this.isSelected,
    required this.isDefault,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = isDefault ? EvalColors.textPrimary : EvalColors.hiResGold;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedScale(
          scale: isSelected ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isSelected
                  ? activeColor.withAlpha(32)
                  : const Color(0xFF141418),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected
                    ? activeColor.withAlpha(190)
                    : EvalColors.border,
              ),
            ),
            child: Text(
              label,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: isSelected ? activeColor : EvalColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NothingDottedDivider extends StatelessWidget {
  const _NothingDottedDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        height: 4,
        width: double.infinity,
        child: CustomPaint(painter: _DottedLinePainter()),
      ),
    );
  }
}

class _DottedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = EvalColors.border;
    const spacing = 6.0;
    final y = size.height / 2;
    for (double x = 2; x < size.width - 2; x += spacing) {
      canvas.drawCircle(Offset(x, y), 0.9, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _AudioModePill extends StatelessWidget {
  const _AudioModePill({
    required this.tooltip,
    required this.label,
    required this.isHighlighted,
    required this.onTap,
    this.goldAccent = false,
  });

  final String tooltip;
  final String label;
  final bool isHighlighted;
  final VoidCallback onTap;
  final bool goldAccent;

  @override
  Widget build(BuildContext context) {
    final activeColor = goldAccent ? EvalColors.hiResGold : EvalColors.accent;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: isHighlighted
                ? activeColor.withAlpha(28)
                : EvalColors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isHighlighted
                  ? activeColor.withAlpha(145)
                  : EvalColors.border,
            ),
          ),
          child: Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: isHighlighted ? activeColor : EvalColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryPlayButton extends StatelessWidget {
  const _PrimaryPlayButton({
    required this.isPlaying,
    required this.onPressed,
  });

  final bool isPlaying;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: enabled ? EvalColors.accent : EvalColors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: 60,
            height: 52,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (child, anim) =>
                  ScaleTransition(scale: anim, child: child),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(isPlaying),
                size: 30,
                color: enabled ? Colors.white : EvalColors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HardwareButton extends StatelessWidget {
  const _HardwareButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.isToggled = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isToggled;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final foreground = !enabled
        ? EvalColors.textMuted
        : (isToggled ? EvalColors.accent : EvalColors.textPrimary);

    return Tooltip(
      message: tooltip,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isToggled ? EvalColors.accentSoft : EvalColors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isToggled
                ? EvalColors.accent.withAlpha(140)
                : EvalColors.border,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 42,
              height: 42,
              child: Icon(icon, size: 20, color: foreground),
            ),
          ),
        ),
      ),
    );
  }
}
