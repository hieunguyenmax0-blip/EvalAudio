import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class QueueLibraryCard extends ConsumerWidget {
  const QueueLibraryCard({super.key, this.maxListHeight});

  final double? maxListHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    return BentoCard(
      label: 'Local Library & Queue (${state.queue.length})',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ActionPill(
            icon: Icons.audio_file_rounded,
            label: 'FILES',
            onPressed: state.isScanning ? null : controller.pickLocalFiles,
          ),
          const SizedBox(width: 8),
          _ActionPill(
            icon: Icons.folder_open_rounded,
            label: 'FOLDER',
            isAccent: true,
            onPressed: state.isScanning ? null : controller.pickMusicFolder,
          ),
        ],
      ),
      child: state.isScanning
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      strokeWidth: 2,
                      color: EvalColors.accent,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'Scanning local audio library...',
                      style: TextStyle(color: EvalColors.textSecondary),
                    ),
                  ],
                ),
              ),
            )
          : state.queue.isEmpty
              ? _EmptyLibraryState(
                  onPickFiles: controller.pickLocalFiles,
                  onPickFolder: controller.pickMusicFolder,
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: maxListHeight ?? 340,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: state.queue.length,
                    separatorBuilder: (_, _) => const Divider(
                      height: 1,
                      color: EvalColors.border,
                    ),
                    itemBuilder: (context, index) {
                      final track = state.queue[index];
                      final isSelected = index == state.currentIndex;
                      return _QueueRow(
                        index: index,
                        track: track,
                        isSelected: isSelected,
                        isPlaying: isSelected && state.isPlaying,
                        onTap: () => controller.playIndex(index),
                      );
                    },
                  ),
                ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isAccent = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isAccent;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isAccent ? EvalColors.accentSoft : EvalColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: isAccent
              ? EvalColors.accent.withAlpha(140)
              : EvalColors.border,
        ),
      ),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: isAccent ? EvalColors.accent : EvalColors.textPrimary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: EvalTheme.monoStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: isAccent ? EvalColors.accent : EvalColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyLibraryState extends StatelessWidget {
  const _EmptyLibraryState({
    required this.onPickFiles,
    required this.onPickFolder,
  });

  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: EvalColors.border),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.library_music_outlined,
            size: 36,
            color: EvalColors.textMuted,
          ),
          const SizedBox(height: 12),
          Text(
            'LOCAL-FIRST LOSSLESS LIBRARY',
            style: EvalTheme.monoStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: EvalColors.textPrimary,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Supports FLAC, WAV, ALAC, AIFF, Opus, M4A, MP3 & DSD',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: EvalColors.textSecondary),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _ActionPill(
                icon: Icons.add_rounded,
                label: 'ADD AUDIO FILES',
                onPressed: onPickFiles,
              ),
              _ActionPill(
                icon: Icons.folder_open_rounded,
                label: 'SCAN MUSIC FOLDER',
                isAccent: true,
                onPressed: onPickFolder,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.index,
    required this.track,
    required this.isSelected,
    required this.isPlaying,
    required this.onTap,
  });

  final int index;
  final AudioTrack track;
  final bool isSelected;
  final bool isPlaying;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? EvalColors.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 28,
              child: isSelected
                  ? Icon(
                      isPlaying
                          ? Icons.equalizer_rounded
                          : Icons.play_arrow_rounded,
                      size: 16,
                      color: EvalColors.accent,
                    )
                  : Text(
                      (index + 1).toString().padLeft(2, '0'),
                      style: EvalTheme.monoStyle(
                        fontSize: 11,
                        color: EvalColors.textMuted,
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected
                          ? EvalColors.textPrimary
                          : EvalColors.textPrimary.withAlpha(225),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${track.artist}  •  ${track.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: EvalColors.background,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: track.isLossless
                      ? EvalColors.hiResGold.withAlpha(110)
                      : EvalColors.border,
                ),
              ),
              child: Text(
                track.extension,
                style: EvalTheme.monoStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: track.isLossless
                      ? EvalColors.hiResGold
                      : EvalColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
