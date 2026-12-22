import 'dart:async';
import 'dart:io';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Adaptive 6-section Settings Studio:
/// - **Desktop (`>= 760px`)**: 2-pane Master-Detail (left root menu, right details)
/// - **Mobile (`< 760px`)**: Stack Navigation (6 root categories -> push sub-page)
/// - Platform-aware visibility via [PlatformCapabilities] (no fake/dead toggles).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.onOpenLanSync,
  });

  final VoidCallback? onOpenLanSync;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  SettingsCategory _desktopCategory = SettingsCategory.audio;
  SettingsCategory? _mobileActiveCategory;

  EvalCacheStats _cacheStats = const EvalCacheStats();
  bool _loadingCache = false;
  String? _bannerMessage;
  String? _androidAudioInfo;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshCacheStats());
    unawaited(_loadPlatformAudioInfo());
  }

  Future<void> _refreshCacheStats() async {
    if (!mounted) return;
    setState(() => _loadingCache = true);
    final stats =
        await ref.read(playerControllerProvider.notifier).computeCacheStats();
    if (!mounted) return;
    setState(() {
      _cacheStats = stats;
      _loadingCache = false;
    });
  }

  Future<void> _loadPlatformAudioInfo() async {
    final caps = ref.read(platformCapabilitiesProvider);
    if (!caps.isAndroid) return;
    final bridge = ref.read(platformMediaBridgeProvider);
    final info = await bridge.getBluetoothAudioInfo();
    if (mounted && info != null && info.isNotEmpty) {
      setState(() => _androidAudioInfo = info);
    }
  }

  void _showStatus(String msg) {
    if (!mounted) return;
    setState(() => _bannerMessage = msg);
  }

  Future<void> _exportBackup() async {
    final jsonText =
        ref.read(playerControllerProvider.notifier).exportBackupJson();
    try {
      final dirUri = await FilePicker.pickDirectory(
        dialogTitle: 'Choose Folder to Save evalaudio_backup.json',
      );
      if (dirUri != null) {
        final dirPath =
            dirUri.scheme == 'file' ? dirUri.toFilePath() : dirUri.path;
        final file = File(
          '$dirPath${Platform.pathSeparator}evalaudio_backup.json',
        );
        await file.writeAsString(jsonText);
        _showStatus('Backup saved to ${file.path}');
        return;
      }
    } catch (_) {
      // Fallback to clipboard copy if folder picker is unavailable.
    }
    await Clipboard.setData(ClipboardData(text: jsonText));
    _showStatus('Backup JSON copied to clipboard.');
  }

  Future<void> _importBackup() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Import EvalAudio Backup (.json)',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (files.isEmpty) return;
      final path = files.first.path;
      if (path == null || path.isEmpty) return;

      final raw = await File(path).readAsString();
      final summary =
          await ref.read(playerControllerProvider.notifier).importBackupJson(raw);
      _showStatus(summary);
    } catch (e) {
      _showStatus('Import failed: $e');
    }
  }

  Future<void> _confirmResetSettings() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EvalColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: EvalColors.borderActive),
        ),
        title: Text(
          'RESET ALL SETTINGS?',
          style: EvalTheme.monoStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: EvalColors.accent,
            letterSpacing: 1.4,
          ),
        ),
        content: const Text(
          'Resets Audio EQ, Crossfade, Output Device, Appearance, and Privacy preferences to factory defaults. Your local music files and library tracks will NOT be deleted.',
          style: TextStyle(fontSize: 13, color: EvalColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: EvalColors.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset Settings'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(playerControllerProvider.notifier).resetAllSettings();
      _showStatus('All settings restored to factory defaults.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final caps = ref.watch(platformCapabilitiesProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTwoPane = constraints.maxWidth >= 760;

        if (isTwoPane) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 248,
                child: BentoCard(
                  label: 'Settings',
                  expandChild: true,
                  padding: const EdgeInsets.all(14),
                  child: _CategoryList(
                    activeCategory: _desktopCategory,
                    state: state,
                    caps: caps,
                    isMobileStack: false,
                    onSelect: (cat) => setState(() => _desktopCategory = cat),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: BentoCard(
                  label: _categoryMeta(_desktopCategory).title,
                  expandChild: true,
                  trailing: _PlatformTag(caps: caps),
                  child: _buildCategoryDetail(
                    category: _desktopCategory,
                    state: state,
                    controller: controller,
                    caps: caps,
                  ),
                ),
              ),
            ],
          );
        }

        // Mobile Stack Navigation: 6 Root Categories -> Push Detail Sub-page
        final mobileCat = _mobileActiveCategory;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: mobileCat == null
              ? BentoCard(
                  key: const ValueKey('settings_mobile_root'),
                  label: 'Settings',
                  expandChild: true,
                  trailing: _PlatformTag(caps: caps),
                  child: _CategoryList(
                    activeCategory: null,
                    state: state,
                    caps: caps,
                    isMobileStack: true,
                    onSelect: (cat) {
                      if (caps.supportsHaptics && state.hapticsEnabled) {
                        HapticFeedback.selectionClick();
                      }
                      setState(() => _mobileActiveCategory = cat);
                    },
                  ),
                )
              : BentoCard(
                  key: ValueKey('settings_mobile_${mobileCat.name}'),
                  label: _categoryMeta(mobileCat).title,
                  expandChild: true,
                  trailing: InkWell(
                    onTap: () => setState(() => _mobileActiveCategory = null),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: EvalColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: EvalColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.arrow_back_rounded,
                            size: 13,
                            color: EvalColors.textPrimary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'BACK',
                            style: EvalTheme.monoStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: EvalColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: _buildCategoryDetail(
                    category: mobileCat,
                    state: state,
                    controller: controller,
                    caps: caps,
                  ),
                ),
        );
      },
    );
  }

  Widget _buildCategoryDetail({
    required SettingsCategory category,
    required EvalPlayerState state,
    required PlayerController controller,
    required PlatformCapabilities caps,
  }) {
    final content = switch (category) {
      SettingsCategory.audio => _AudioPlaybackSection(
          state: state,
          controller: controller,
          caps: caps,
          androidAudioInfo: _androidAudioInfo,
        ),
      SettingsCategory.appearance => _AppearanceSection(
          state: state,
          controller: controller,
          caps: caps,
        ),
      SettingsCategory.library => _LibraryStorageSection(
          state: state,
          controller: controller,
          cacheStats: _cacheStats,
          loadingCache: _loadingCache,
          onRefreshCache: _refreshCacheStats,
          onClearCoverCache: () async {
            final count = await controller.clearCoverArtCache();
            await _refreshCacheStats();
            _showStatus('Cleared $count cached cover image files.');
          },
        ),
      SettingsCategory.sync => _SyncDevicesSection(
          state: state,
          controller: controller,
          caps: caps,
          onOpenLanSync: widget.onOpenLanSync,
          onOpenBatteryPrompt: () async {
            await ref
                .read(platformMediaBridgeProvider)
                .requestBatteryOptimizationExemption();
            _showStatus('Opened Android Battery Optimization settings.');
          },
        ),
      SettingsCategory.privacy => _PrivacyDataSection(
          state: state,
          controller: controller,
          onExportBackup: _exportBackup,
          onImportBackup: _importBackup,
          onClearHistory: () async {
            await controller.clearListeningHistory();
            _showStatus('Listening history cleared.');
          },
        ),
      SettingsCategory.about => _AboutAdvancedSection(
          state: state,
          caps: caps,
          onResetAll: _confirmResetSettings,
        ),
    };

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_bannerMessage != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: EvalColors.hiResGold.withAlpha(24),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: EvalColors.hiResGold.withAlpha(115)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_outline_rounded,
                    size: 16,
                    color: EvalColors.hiResGold,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _bannerMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: EvalColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() => _bannerMessage = null),
                    icon: const Icon(Icons.close_rounded, size: 15),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
          ],
          content,
        ],
      ),
    );
  }
}

class _CategoryMeta {
  const _CategoryMeta({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;
}

_CategoryMeta _categoryMeta(SettingsCategory category) {
  return switch (category) {
    SettingsCategory.audio => const _CategoryMeta(
        icon: Icons.graphic_eq_rounded,
        title: 'Audio & Playback',
        subtitle: 'Output Device, EQ, ReplayGain, Sleep',
      ),
    SettingsCategory.appearance => const _CategoryMeta(
        icon: Icons.palette_outlined,
        title: 'Appearance & UI',
        subtitle: 'Ambient Blur, OLED, Vinyl, Lyrics',
      ),
    SettingsCategory.library => const _CategoryMeta(
        icon: Icons.folder_copy_outlined,
        title: 'Library & Storage',
        subtitle: 'Watched Folders, Scan, Cache MB',
      ),
    SettingsCategory.sync => const _CategoryMeta(
        icon: Icons.wifi_tethering_rounded,
        title: 'Sync & Devices',
        subtitle: 'LAN Sync P2P, Resume, OS Hooks',
      ),
    SettingsCategory.privacy => const _CategoryMeta(
        icon: Icons.shield_outlined,
        title: 'Privacy & Data',
        subtitle: 'History, Private Session, JSON Backup',
      ),
    SettingsCategory.about => const _CategoryMeta(
        icon: Icons.memory_rounded,
        title: 'About & Diagnostics',
        subtitle: 'Live Audio Pipeline, Reset Defaults',
      ),
  };
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.activeCategory,
    required this.state,
    required this.caps,
    required this.isMobileStack,
    required this.onSelect,
  });

  final SettingsCategory? activeCategory;
  final EvalPlayerState state;
  final PlatformCapabilities caps;
  final bool isMobileStack;
  final ValueChanged<SettingsCategory> onSelect;

  @override
  Widget build(BuildContext context) {
    final ambient = AmbientSurfaceScope.maybeOf(context);
    return ListView.separated(
      itemCount: SettingsCategory.values.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final category = SettingsCategory.values[index];
        final meta = _categoryMeta(category);
        final selected = activeCategory == category;

        return InkWell(
          onTap: () => onSelect(category),
          borderRadius: BorderRadius.circular(13),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: selected
                  ? EvalColors.accent.withAlpha(30)
                  : (ambient?.enabled == true
                      ? Colors.white.withAlpha(10)
                      : EvalColors.background.withAlpha(170)),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected
                    ? EvalColors.accent.withAlpha(155)
                    : (ambient?.borderColor() ?? EvalColors.border),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  meta.icon,
                  size: 18,
                  color: selected ? EvalColors.accent : EvalColors.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meta.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? EvalColors.textPrimary
                              : EvalColors.textPrimary.withAlpha(230),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        meta.subtitle,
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
                if (isMobileStack)
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: EvalColors.textMuted,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PlatformTag extends StatelessWidget {
  const _PlatformTag({required this.caps});

  final PlatformCapabilities caps;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: EvalColors.surfaceElevated,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: EvalColors.border),
      ),
      child: Text(
        caps.isAndroid ? 'ANDROID' : (caps.isWindows ? 'WINDOWS' : 'DESKTOP'),
        style: EvalTheme.monoStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: EvalColors.hiResGold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

// =============================================================================
// 1. AUDIO & PLAYBACK
// =============================================================================
class _AudioPlaybackSection extends StatelessWidget {
  const _AudioPlaybackSection({
    required this.state,
    required this.controller,
    required this.caps,
    required this.androidAudioInfo,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final PlatformCapabilities caps;
  final String? androidAudioInfo;

  @override
  Widget build(BuildContext context) {
    final devices = state.audioDevices.isNotEmpty
        ? state.audioDevices
        : const [EvalAudioDevice.auto];
    final currentDevName = devices.any((d) => d.name == state.selectedAudioDeviceName)
        ? state.selectedAudioDeviceName
        : 'auto';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('OUTPUT DEVICE & BACKEND'),
        _SettingGroupCard(
          children: [
            // Output Device Dropdown (Windows & external DACs)
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Output Audio Device',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Route audio directly to System Default, USB DAC, or Headphones',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: EvalColors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: EvalColors.borderActive),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: currentDevName,
                        isExpanded: true,
                        dropdownColor: EvalColors.surfaceElevated,
                        style: const TextStyle(
                          fontSize: 12,
                          color: EvalColors.textPrimary,
                        ),
                        items: devices
                            .map(
                              (d) => DropdownMenuItem<String>(
                                value: d.name,
                                child: Text(
                                  d.displayLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (val) {
                          if (val == null) return;
                          final chosen = devices.firstWhere(
                            (d) => d.name == val,
                            orElse: () => EvalAudioDevice.auto,
                          );
                          controller.selectAudioDevice(chosen);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (caps.supportsWasapiExclusive) ...[
              const _SettingDivider(),
              _ToggleRow(
                title: 'WASAPI Exclusive Mode (Bit-Perfect)',
                subtitle:
                    'Bypass Windows OS mixer for direct Hi-Res DAC output (locks device)',
                value: state.exclusiveAudio,
                onChanged: controller.setExclusiveAudio,
              ),
            ],
            if (caps.isAndroid) ...[
              const _SettingDivider(),
              _InfoBadgeRow(
                icon: Icons.bluetooth_audio_rounded,
                title: 'Android Audio Pipeline & Bluetooth',
                value: androidAudioInfo ?? 'Hi-Res AudioTrack / AAudio (Active)',
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),

        // 10-Band Graphic Equalizer + DSP
        const _GroupHeading('DSP & 10-BAND GRAPHIC EQUALIZER'),
        _SettingGroupCard(
          children: [
            _ToggleRow(
              title: '10-Band Graphic Equalizer',
              subtitle: state.eqEnabled
                  ? 'Active preset: ${state.eqPresetId.toUpperCase()} (libmpv real-time filter)'
                  : 'Bypassed for pure flat reference playback',
              value: state.eqEnabled,
              onChanged: controller.setEqEnabled,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in EqPreset.presets)
                  _ChoiceChipPill(
                    label: preset.name,
                    selected:
                        state.eqEnabled && state.eqPresetId == preset.id,
                    onTap: () => controller.applyEqPreset(preset.id),
                  ),
                _ChoiceChipPill(
                  label: 'RESET',
                  selected: false,
                  onTap: controller.resetEq,
                ),
              ],
            ),
            const SizedBox(height: 14),
            _TenBandEqDeck(
              enabled: state.eqEnabled,
              bandsDb: state.eqBandsDb,
              onChanged: controller.setEqBand,
            ),
            const _SettingDivider(),
            _SegmentedRow<EvalReplayGainMode>(
              title: 'Volume Normalization (ReplayGain)',
              subtitle: 'Matches perceived loudness across quiet & loud masters',
              value: state.replayGainMode,
              options: const [
                (EvalReplayGainMode.off, 'OFF'),
                (EvalReplayGainMode.track, 'TRACK'),
                (EvalReplayGainMode.album, 'ALBUM'),
              ],
              onChanged: controller.setReplayGainMode,
            ),
            const _SettingDivider(),
            _ToggleRow(
              title: 'Mono Audio Downmix',
              subtitle: 'Combine Left & Right channels for single-earbud listening',
              value: state.monoAudio,
              onChanged: controller.setMonoAudio,
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Playback Behavior & Sleep Timer
        const _GroupHeading('PLAYBACK BEHAVIOR & SLEEP TIMER'),
        _SettingGroupCard(
          children: [
            _ToggleRow(
              title: 'Gapless Playback',
              subtitle: 'Zero silence gap between continuous live/classical tracks',
              value: state.gaplessPlayback,
              onChanged: controller.setGaplessPlayback,
            ),
            const _SettingDivider(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Crossfade Duration',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      state.crossfadeSeconds == 0
                          ? 'GAPLESS (0s)'
                          : '${state.crossfadeSeconds}s SMOOTH',
                      style: EvalTheme.monoStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: state.crossfadeSeconds > 0
                            ? EvalColors.accent
                            : EvalColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: state.crossfadeSeconds.toDouble(),
                  min: 0,
                  max: 12,
                  divisions: 12,
                  activeColor: EvalColors.accent,
                  onChanged: (v) => controller.setCrossfadeSeconds(v.round()),
                ),
              ],
            ),
            const _SettingDivider(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Sleep Timer (Smooth Fade-Out)',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      _sleepStatusLabel(state),
                      style: EvalTheme.monoStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: state.isSleepTimerActive
                            ? EvalColors.hiResGold
                            : EvalColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _ChoiceChipPill(
                      label: 'OFF',
                      selected: !state.isSleepTimerActive,
                      onTap: () => controller.setSleepTimerMinutes(null),
                    ),
                    for (final mins in const [15, 30, 60])
                      _ChoiceChipPill(
                        label: '${mins}M',
                        selected: false,
                        onTap: () => controller.setSleepTimerMinutes(mins),
                      ),
                    _ChoiceChipPill(
                      label: 'END OF TRACK',
                      selected: state.sleepTimerStopAfterTrack,
                      onTap: controller.setSleepTimerEndOfTrack,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  String _sleepStatusLabel(EvalPlayerState state) {
    if (state.sleepTimerStopAfterTrack) return 'AFTER CURRENT TRACK';
    final end = state.sleepTimerEndAt;
    if (end == null) return 'OFF';
    final remaining = end.difference(DateTime.now());
    if (remaining.isNegative) return 'OFF';
    final mins = remaining.inMinutes + 1;
    return 'PAUSES IN ~${mins}M';
  }
}

class _TenBandEqDeck extends StatelessWidget {
  const _TenBandEqDeck({
    required this.enabled,
    required this.bandsDb,
    required this.onChanged,
  });

  final bool enabled;
  final List<double> bandsDb;
  final void Function(int index, double db) onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: EvalColors.background.withAlpha(185),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: EvalColors.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List<Widget>.generate(kEqBandFrequenciesHz.length, (i) {
            final db = i < bandsDb.length ? bandsDb[i].clamp(-12.0, 12.0) : 0.0;
            return SizedBox(
              width: 48,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${db >= 0 ? '+' : ''}${db.toStringAsFixed(0)}',
                    style: EvalTheme.monoStyle(
                      fontSize: 9,
                      color: enabled && db.abs() > 0.1
                          ? EvalColors.accent
                          : EvalColors.textMuted,
                    ),
                  ),
                  SizedBox(
                    height: 118,
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 11,
                          ),
                        ),
                        child: Slider(
                          value: db,
                          min: -12.0,
                          max: 12.0,
                          activeColor: enabled
                              ? EvalColors.accent
                              : EvalColors.textMuted,
                          inactiveColor: EvalColors.borderActive,
                          onChanged: (val) => onChanged(i, val),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    kEqBandLabels[i],
                    style: EvalTheme.monoStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }
}

// =============================================================================
// 2. APPEARANCE & UI
// =============================================================================
class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({
    required this.state,
    required this.controller,
    required this.caps,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final PlatformCapabilities caps;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('THEME & BACKDROP ENGINE'),
        _SettingGroupCard(
          children: [
            _SegmentedRow<EvalThemeSurfaceMode>(
              title: 'Surface Backdrop Mode',
              subtitle:
                  'Choose full-bleed blurred album art, matte Nothing Dark, or Pure OLED Black',
              value: state.themeSurfaceMode,
              options: const [
                (EvalThemeSurfaceMode.ambientBlur, 'AMBIENT BLUR'),
                (EvalThemeSurfaceMode.nothingDark, 'NOTHING DARK'),
                (EvalThemeSurfaceMode.oledBlack, 'OLED BLACK'),
              ],
              onChanged: controller.setThemeSurfaceMode,
            ),
            const _SettingDivider(),
            _SegmentedRow<EvalAlbumArtStyle>(
              title: 'Now Playing Artwork Style',
              subtitle:
                  'Switch between Half-Open Vinyl Disc, Frameless Square Cover, or Minimal Deck',
              value: state.albumArtStyle,
              options: const [
                (EvalAlbumArtStyle.vinylDisc, 'VINYL DISC'),
                (EvalAlbumArtStyle.staticCover, 'STATIC ART'),
                (EvalAlbumArtStyle.minimal, 'MINIMAL'),
              ],
              onChanged: controller.setAlbumArtStyle,
            ),
          ],
        ),
        const SizedBox(height: 16),

        const _GroupHeading('LYRICS TYPOGRAPHY'),
        _SettingGroupCard(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Synced Lyrics Font Size',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: EvalColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '${(state.lyricsFontScale * 100).round()}%',
                  style: EvalTheme.monoStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: EvalColors.accent,
                  ),
                ),
              ],
            ),
            Slider(
              value: state.lyricsFontScale,
              min: 0.85,
              max: 1.35,
              divisions: 10,
              activeColor: EvalColors.accent,
              onChanged: controller.setLyricsFontScale,
            ),
            Text(
              'Preview: It was just two lovers...',
              textAlign: state.lyricsAlignment == EvalLyricsAlignment.center
                  ? TextAlign.center
                  : TextAlign.left,
              style: TextStyle(
                fontSize: 15 * state.lyricsFontScale,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
              ),
            ),
            const _SettingDivider(),
            _SegmentedRow<EvalLyricsAlignment>(
              title: 'Lyrics Margin & Alignment',
              subtitle:
                  'AUTO centers on narrow screens and aligns left with balanced margins on wide Desktop',
              value: state.lyricsAlignment,
              options: const [
                (EvalLyricsAlignment.auto, 'AUTO'),
                (EvalLyricsAlignment.left, 'LEFT'),
                (EvalLyricsAlignment.center, 'CENTER'),
              ],
              onChanged: controller.setLyricsAlignment,
            ),
          ],
        ),
        const SizedBox(height: 16),

        _GroupHeading(
          caps.isAndroid ? 'MOBILE GESTURES & HAPTICS' : 'DESKTOP HOTKEYS',
        ),
        _SettingGroupCard(
          children: [
            if (caps.isAndroid || caps.supportsHaptics)
              _ToggleRow(
                title: 'Tactile Haptic Feedback',
                subtitle: 'Subtle vibration clicks when switching tabs or sliders',
                value: state.hapticsEnabled,
                onChanged: controller.setHapticsEnabled,
              )
            else
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HotkeyRow(keys: 'SPACE', action: 'Play / Pause'),
                  _HotkeyRow(keys: 'CTRL + ← / →', action: 'Previous / Next Track'),
                  _HotkeyRow(keys: 'CTRL + ↑ / ↓', action: 'Volume ±5%'),
                  _HotkeyRow(keys: 'CTRL + S / L', action: 'Shuffle / Loop Mode'),
                  _HotkeyRow(keys: 'ESC', action: 'Exit Fullscreen Lyrics'),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _HotkeyRow extends StatelessWidget {
  const _HotkeyRow({required this.keys, required this.action});

  final String keys;
  final String action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: EvalColors.background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: EvalColors.borderActive),
            ),
            child: Text(
              keys,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: EvalColors.hiResGold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              action,
              style: const TextStyle(
                fontSize: 12.5,
                color: EvalColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 3. LIBRARY & STORAGE
// =============================================================================
class _LibraryStorageSection extends StatelessWidget {
  const _LibraryStorageSection({
    required this.state,
    required this.controller,
    required this.cacheStats,
    required this.loadingCache,
    required this.onRefreshCache,
    required this.onClearCoverCache,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final EvalCacheStats cacheStats;
  final bool loadingCache;
  final VoidCallback onRefreshCache;
  final VoidCallback onClearCoverCache;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('LOCAL MUSIC FOLDERS'),
        _SettingGroupCard(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Watched Folders (${state.watchedFolders.length})',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: EvalColors.textPrimary,
                    ),
                  ),
                ),
                _ActionPillButton(
                  icon: Icons.create_new_folder_outlined,
                  label: 'ADD FOLDER',
                  onTap: controller.pickMusicFolder,
                ),
                const SizedBox(width: 6),
                _ActionPillButton(
                  icon: Icons.refresh_rounded,
                  label: state.isScanning ? 'SCANNING...' : 'RESCAN',
                  onTap: state.isScanning ? null : controller.rescanWatchedFolders,
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (state.watchedFolders.isEmpty)
              const Text(
                'No watched folders yet. Add a folder to scan FLAC/WAV/MP3 in a background Isolate.',
                style: TextStyle(fontSize: 12, color: EvalColors.textMuted),
              )
            else
              for (final folder in state.watchedFolders)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: EvalColors.background,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: EvalColors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.folder_outlined,
                          size: 15,
                          color: EvalColors.hiResGold,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            folder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: EvalTheme.monoStyle(
                              fontSize: 11,
                              color: EvalColors.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove watched folder',
                          onPressed: () => controller.removeWatchedFolder(folder),
                          icon: const Icon(Icons.close_rounded, size: 15),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                  ),
                ),
            const _SettingDivider(),
            _ToggleRow(
              title: 'Auto-Scan Library on Startup',
              subtitle: 'Check watched folders automatically when EvalAudio launches',
              value: state.autoScanOnStartup,
              onChanged: controller.setAutoScanOnStartup,
            ),
            const _SettingDivider(),
            _ToggleRow(
              title: 'Preload Next Track in Queue',
              subtitle: 'Keeps next lossless file buffered for instant transitions',
              value: state.preloadNextTrack,
              onChanged: controller.setPreloadNextTrack,
            ),
          ],
        ),
        const SizedBox(height: 16),

        const _GroupHeading('CACHE & STORAGE FOOTPRINT'),
        _SettingGroupCard(
          children: [
            _InfoBadgeRow(
              icon: Icons.image_outlined,
              title: 'Cover Art Cache (${cacheStats.coverFileCount} files)',
              value: loadingCache
                  ? 'Measuring...'
                  : EvalCacheStats.formatBytes(cacheStats.coverCacheBytes),
            ),
            const SizedBox(height: 8),
            _InfoBadgeRow(
              icon: Icons.wifi_tethering_rounded,
              title: 'LAN Synced Audio Storage',
              value: loadingCache
                  ? 'Measuring...'
                  : EvalCacheStats.formatBytes(cacheStats.syncedAudioBytes),
            ),
            const SizedBox(height: 8),
            _InfoBadgeRow(
              icon: Icons.lyrics_outlined,
              title: 'Offline SQLite Lyrics Cache',
              value: '${cacheStats.cachedLyricsCount} tracks',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ActionPillButton(
                  icon: Icons.refresh_rounded,
                  label: 'RECALCULATE',
                  onTap: onRefreshCache,
                ),
                _ActionPillButton(
                  icon: Icons.cleaning_services_outlined,
                  label: 'CLEAR COVER CACHE',
                  accent: true,
                  onTap: onClearCoverCache,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 4. SYNC & DEVICES
// =============================================================================
class _SyncDevicesSection extends StatelessWidget {
  const _SyncDevicesSection({
    required this.state,
    required this.controller,
    required this.caps,
    this.onOpenLanSync,
    required this.onOpenBatteryPrompt,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final PlatformCapabilities caps;
  final VoidCallback? onOpenLanSync;
  final VoidCallback onOpenBatteryPrompt;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('CROSS-DEVICE LAN SYNC (WINDOWS ⇄ ANDROID)'),
        _SettingGroupCard(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Local Wi-Fi P2P Engine',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        '6-digit PIN auth • UTC Last-Write-Wins conflict resolution • Raw video blocked',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onOpenLanSync != null) ...[
                  const SizedBox(width: 10),
                  _ActionPillButton(
                    icon: Icons.wifi_tethering_rounded,
                    label: 'OPEN SYNC',
                    accent: true,
                    onTap: onOpenLanSync,
                  ),
                ],
              ],
            ),
            const _SettingDivider(),
            _ToggleRow(
              title: 'Resume Playback Across Devices',
              subtitle: 'Sync last track & timestamp so you can continue seamlessly',
              value: state.resumeAcrossDevices,
              onChanged: controller.setResumeAcrossDevices,
            ),
            if (caps.isAndroid) ...[
              const _SettingDivider(),
              _ToggleRow(
                title: 'Wi-Fi Only Sync & Cover Downloads',
                subtitle: 'Prevent cellular mobile data usage during LAN transfers',
                value: state.wifiOnlySync,
                onChanged: controller.setWifiOnlySync,
              ),
              const _SettingDivider(),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Background Playback Protection',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: EvalColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Exclude EvalAudio from Android battery killer for uninterrupted screen-off playback',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _ActionPillButton(
                    icon: Icons.battery_saver_rounded,
                    label: 'OPTIMIZE',
                    onTap: onOpenBatteryPrompt,
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 5. PRIVACY & DATA
// =============================================================================
class _PrivacyDataSection extends StatelessWidget {
  const _PrivacyDataSection({
    required this.state,
    required this.controller,
    required this.onExportBackup,
    required this.onImportBackup,
    required this.onClearHistory,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final VoidCallback onExportBackup;
  final VoidCallback onImportBackup;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('LISTENING HISTORY & PRIVACY'),
        _SettingGroupCard(
          children: [
            _ToggleRow(
              title: 'Private Session',
              subtitle:
                  'Temporarily disables history logging & resume position sync until restart',
              value: state.privateSession,
              onChanged: controller.setPrivateSession,
            ),
            const _SettingDivider(),
            _ToggleRow(
              title: 'Pause Listening History',
              subtitle: 'Permanently stop recording recently played tracks',
              value: state.pauseHistory,
              onChanged: controller.setPauseHistory,
            ),
            const _SettingDivider(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recorded History (${state.recentTrackIds.length} tracks)',
                    style: const TextStyle(
                      fontSize: 13,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ),
                _ActionPillButton(
                  icon: Icons.delete_sweep_outlined,
                  label: 'CLEAR HISTORY',
                  onTap: state.recentTrackIds.isEmpty ? null : onClearHistory,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),

        const _GroupHeading('PORTABLE BACKUP & RESTORE (.JSON)'),
        _SettingGroupCard(
          children: [
            const Text(
              'Export all Audio EQ curves, Appearance preferences, Favorites, and Custom Playlists into a single portable JSON file.',
              style: TextStyle(fontSize: 12, color: EvalColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ActionPillButton(
                  icon: Icons.upload_file_rounded,
                  label: 'EXPORT BACKUP (.JSON)',
                  accent: true,
                  onTap: onExportBackup,
                ),
                _ActionPillButton(
                  icon: Icons.download_rounded,
                  label: 'IMPORT BACKUP (.JSON)',
                  onTap: onImportBackup,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 6. ABOUT & DIAGNOSTICS
// =============================================================================
class _AboutAdvancedSection extends StatelessWidget {
  const _AboutAdvancedSection({
    required this.state,
    required this.caps,
    required this.onResetAll,
  });

  final EvalPlayerState state;
  final PlatformCapabilities caps;
  final VoidCallback onResetAll;

  @override
  Widget build(BuildContext context) {
    final specs = state.techSpecs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _GroupHeading('EVALAUDIO ENGINE IDENTITY'),
        _SettingGroupCard(
          children: [
            Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(150),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.asset(
                      'assets/images/evalaudio_logo.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFF15191D),
                        child: Icon(
                          Icons.album_rounded,
                          color: EvalColors.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'EVALAUDIO',
                        style: EvalTheme.monoStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: EvalColors.textPrimary,
                          letterSpacing: 2.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'One Core, Adaptive Skins • Hi-Res Local-First Player',
                        style: TextStyle(
                          fontSize: 12,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'v0.95 • Flutter + libmpv + SQLite WAL',
                        style: EvalTheme.monoStyle(
                          fontSize: 10,
                          color: EvalColors.hiResGold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const _SettingDivider(),
            _InfoBadgeRow(
              icon: Icons.developer_board_rounded,
              title: 'Runtime Platform',
              value: caps.platformBadge,
            ),
            const SizedBox(height: 8),
            const _InfoBadgeRow(
              icon: Icons.storage_rounded,
              title: 'Settings Persistence',
              value:
                  'Schema v$kCurrentSettingsSchemaVersion • shared_settings + local_settings JSON',
            ),
          ],
        ),
        const SizedBox(height: 16),

        const _GroupHeading('LIVE AUDIO ENGINE DIAGNOSTICS'),
        _SettingGroupCard(
          children: [
            _InfoBadgeRow(
              icon: Icons.speaker_rounded,
              title: 'Selected Output Device',
              value: state.selectedAudioDevice.displayLabel,
            ),
            const SizedBox(height: 8),
            _InfoBadgeRow(
              icon: Icons.settings_input_component_rounded,
              title: 'Audio Pipeline Mode',
              value: caps.supportsWasapiExclusive
                  ? (state.exclusiveAudio
                      ? 'WASAPI Exclusive (Bit-Perfect)'
                      : 'WASAPI Shared')
                  : 'Android Hi-Res AudioTrack',
            ),
            const SizedBox(height: 8),
            _InfoBadgeRow(
              icon: Icons.waves_rounded,
              title: 'Active Signal',
              value:
                  '${specs.formattedCodec} • ${specs.formattedSampleRate} • ${specs.formattedBitrate}',
            ),
            const SizedBox(height: 8),
            _InfoBadgeRow(
              icon: Icons.equalizer_rounded,
              title: 'DSP Chain',
              value:
                  'EQ: ${state.eqEnabled ? state.eqPresetId.toUpperCase() : 'BYPASS'} • RG: ${state.replayGainMode.name.toUpperCase()} • ${state.monoAudio ? 'MONO' : 'STEREO'}',
            ),
          ],
        ),
        const SizedBox(height: 16),

        const _GroupHeading('DANGER ZONE'),
        _SettingGroupCard(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reset All Settings to Default',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Restores Audio, EQ, UI, and Privacy settings cleanly without touching your music library',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _ActionPillButton(
                  icon: Icons.restart_alt_rounded,
                  label: 'RESET ALL',
                  accent: true,
                  onTap: onResetAll,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// REUSABLE NOTHING-OS SETTINGS PRIMITIVES
// =============================================================================
class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: EvalTheme.monoStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: EvalColors.textMuted,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

class _SettingGroupCard extends StatelessWidget {
  const _SettingGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ambient = AmbientSurfaceScope.maybeOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ambient?.enabled == true
            ? Colors.black.withAlpha(78)
            : EvalColors.background.withAlpha(185),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ambient?.borderColor() ?? EvalColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _SettingDivider extends StatelessWidget {
  const _SettingDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Divider(height: 1, color: Colors.white.withAlpha(20)),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: EvalColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: EvalColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Switch(
          value: value,
          activeThumbColor: EvalColors.accent,
          activeTrackColor: EvalColors.accent.withAlpha(80),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _SegmentedRow<T> extends StatelessWidget {
  const _SegmentedRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: EvalColors.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 11.5,
            color: EvalColors.textSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: options
              .map(
                (opt) => _ChoiceChipPill(
                  label: opt.$2,
                  selected: opt.$1 == value,
                  onTap: () => onChanged(opt.$1),
                ),
              )
              .toList(growable: false),
        ),
      ],
    );
  }
}

class _ChoiceChipPill extends StatelessWidget {
  const _ChoiceChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? EvalColors.accent.withAlpha(36)
              : EvalColors.surfaceElevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected
                ? EvalColors.accent.withAlpha(175)
                : EvalColors.border,
          ),
        ),
        child: Text(
          label,
          style: EvalTheme.monoStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: selected ? EvalColors.accent : EvalColors.textPrimary,
            letterSpacing: 0.9,
          ),
        ),
      ),
    );
  }
}

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.accent = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ? EvalColors.accent : EvalColors.textPrimary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: accent ? EvalColors.accentSoft : EvalColors.surfaceElevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: accent ? EvalColors.accent.withAlpha(160) : EvalColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: color,
                letterSpacing: 0.9,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoBadgeRow extends StatelessWidget {
  const _InfoBadgeRow({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: EvalColors.textSecondary),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              color: EvalColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: EvalTheme.monoStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: EvalColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
