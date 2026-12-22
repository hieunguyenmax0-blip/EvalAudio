import 'dart:io';

import 'package:eval_audio/features/library/track_action_menu.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Draggable **Up Next** active playback queue card (lives right beside Lyrics
/// on the Now Playing stage so users can inspect & reorder upcoming tracks).
class UpNextQueueCard extends ConsumerWidget {
  const UpNextQueueCard({
    super.key,
    this.expandHeight = false,
    this.maxHeight = 380,
    this.onOpenSongs,
  });

  final bool expandHeight;
  final double maxHeight;
  final VoidCallback? onOpenSongs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final queue = state.queue;

    final body = queue.isEmpty
        ? Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.queue_music_rounded,
                    size: 30,
                    color: EvalColors.textMuted,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'UP NEXT QUEUE IS EMPTY',
                    style: EvalTheme.monoStyle(
                      fontSize: 11,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                  if (onOpenSongs != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: onOpenSongs,
                      child: const Text('Browse Songs'),
                    ),
                  ],
                ],
              ),
            ),
          )
        : ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: queue.length,
            onReorder: controller.reorderQueue,
            itemBuilder: (context, index) {
              final track = queue[index];
              final isSelected = index == state.currentIndex;
              final coverPath = track.coverArtPath;
              final hasCover = coverPath != null &&
                  coverPath.isNotEmpty &&
                  !coverPath.startsWith('http') &&
                  File(coverPath).existsSync();

              return Container(
                key: ValueKey('queue_${track.id}_$index'),
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(
                  color: isSelected
                      ? EvalColors.accentSoft
                      : EvalColors.background.withAlpha(140),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected
                        ? EvalColors.accent.withAlpha(150)
                        : EvalColors.border,
                  ),
                ),
                child: InkWell(
                  onTap: () => controller.playIndex(index),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              size: 16,
                              color: EvalColors.textMuted,
                            ),
                          ),
                        ),
                        if (hasCover)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(coverPath),
                              width: 32,
                              height: 32,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          SizedBox(
                            width: 24,
                            child: isSelected
                                ? Icon(
                                    state.isPlaying
                                        ? Icons.equalizer_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 15,
                                    color: EvalColors.accent,
                                  )
                                : Text(
                                    (index + 1).toString().padLeft(2, '0'),
                                    style: EvalTheme.monoStyle(
                                      fontSize: 10.5,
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
                                  fontSize: 12.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: EvalColors.textPrimary,
                                ),
                              ),
                              Text(
                                '${track.artist} • ${track.album}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: EvalColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TrackActionMenuButton(track: track),
                      ],
                    ),
                  ),
                ),
              );
            },
          );

    return BentoCard(
      label: state.isShuffle
          ? 'Up Next • Smart Shuffle (${queue.length})'
          : 'Up Next Queue (${queue.length})',
      isActive: state.isPlaying && queue.isNotEmpty,
      expandChild: expandHeight,
      trailing: Text(
        'DRAG TO REORDER',
        style: EvalTheme.monoStyle(
          fontSize: 9,
          color: EvalColors.textMuted,
        ),
      ),
      child: expandHeight ? body : SizedBox(height: maxHeight, child: body),
    );
  }
}
