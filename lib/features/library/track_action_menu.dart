import 'dart:async';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/library/album_editor_dialogs.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/widgets/tag_editor_dialog.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shows a tactile dark dialog to create a new custom playlist.
Future<String?> showCreatePlaylistDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      title: Text(
        'NEW PLAYLIST',
        style: EvalTheme.monoStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        style: const TextStyle(color: EvalColors.textPrimary),
        onSubmitted: (val) => Navigator.of(ctx).pop(val.trim()),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: EvalColors.background,
          hintText: 'Late Night Piano, Lossless Favorites...',
          hintStyle: const TextStyle(color: EvalColors.textMuted),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: EvalColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: EvalColors.accent),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: EvalColors.accent,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: Text(
            'CREATE',
            style: EvalTheme.monoStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (name == null || name.isEmpty) return null;
  return name;
}

/// Shows a quick picker dialog to add [track] to an existing or brand-new playlist.
Future<void> showAddToPlaylistDialog(
  BuildContext context,
  WidgetRef ref,
  AudioTrack track,
) async {
  final state = ref.read(playerControllerProvider);
  final controller = ref.read(playerControllerProvider.notifier);

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      title: Text(
        'ADD TO PLAYLIST',
        style: EvalTheme.monoStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                color: EvalColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            if (state.playlists.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'No playlists yet. Create one below!',
                  style: TextStyle(color: EvalColors.textMuted, fontSize: 12.5),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: state.playlists.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: EvalColors.border),
                  itemBuilder: (_, idx) {
                    final pl = state.playlists[idx];
                    final alreadyIn = pl.trackIds.contains(track.id);
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        alreadyIn
                            ? Icons.playlist_add_check_rounded
                            : Icons.queue_music_rounded,
                        size: 18,
                        color: alreadyIn
                            ? EvalColors.hiResGold
                            : EvalColors.textSecondary,
                      ),
                      title: Text(
                        pl.name,
                        style: const TextStyle(
                          fontSize: 13,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '${pl.trackIds.length} tracks',
                        style: const TextStyle(
                          fontSize: 11,
                          color: EvalColors.textMuted,
                        ),
                      ),
                      onTap: () async {
                        await controller.addTrackToPlaylist(pl.id, track.id);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            Navigator.of(ctx).pop();
            final newName = await showCreatePlaylistDialog(context);
            if (newName != null) {
              final created = await controller.createPlaylist(newName);
              await controller.addTrackToPlaylist(created.id, track.id);
            }
          },
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('New Playlist'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Unified `⋮` track action menu shared across Songs, Albums, Artists & Playlists.
class TrackActionMenuButton extends ConsumerWidget {
  const TrackActionMenuButton({
    super.key,
    required this.track,
    this.onOpenLyrics,
    this.onRemoveFromPlaylist,
    this.onRemoveFromAlbum,
  });

  final AudioTrack track;
  final VoidCallback? onOpenLyrics;
  final VoidCallback? onRemoveFromPlaylist;
  final VoidCallback? onRemoveFromAlbum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);

    return PopupMenuButton<String>(
      tooltip: 'Track Actions',
      color: EvalColors.surfaceElevated,
      padding: EdgeInsets.zero,
      icon: const Icon(
        Icons.more_vert_rounded,
        size: 16,
        color: EvalColors.textSecondary,
      ),
      onSelected: (action) {
        switch (action) {
          case 'play_next':
            unawaited(controller.playNext(track));
          case 'add_queue':
            unawaited(controller.addToQueue(track));
          case 'favorite':
            unawaited(controller.toggleFavorite(track));
          case 'playlist':
            unawaited(showAddToPlaylistDialog(context, ref, track));
          case 'album':
            unawaited(showMoveTrackToAlbumDialog(context, ref, track));
          case 'remove_from_album':
            onRemoveFromAlbum?.call();
          case 'lyrics':
            onOpenLyrics?.call();
          case 'tag':
            unawaited(QuickTagEditorDialog.show(context, track));
          case 'remove_from_pl':
            onRemoveFromPlaylist?.call();
          case 'delete':
            unawaited(controller.removeTrackFromLibrary(track.id));
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'play_next',
          child: Row(
            children: [
              Icon(Icons.playlist_play_rounded, size: 16),
              SizedBox(width: 8),
              Text('Play Next'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'add_queue',
          child: Row(
            children: [
              Icon(Icons.add_to_queue_rounded, size: 16),
              SizedBox(width: 8),
              Text('Add to Queue'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'favorite',
          child: Row(
            children: [
              Icon(
                track.isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 16,
                color: track.isFavorite ? EvalColors.accent : null,
              ),
              const SizedBox(width: 8),
              Text(track.isFavorite ? 'Remove Favorite' : 'Mark Favorite'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'playlist',
          child: Row(
            children: [
              Icon(Icons.playlist_add_rounded, size: 16),
              SizedBox(width: 8),
              Text('Add to Playlist...'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'album',
          child: Row(
            children: [
              Icon(Icons.album_outlined, size: 16),
              SizedBox(width: 8),
              Text('Move to Album...'),
            ],
          ),
        ),
        if (onRemoveFromAlbum != null)
          const PopupMenuItem(
            value: 'remove_from_album',
            child: Row(
              children: [
                Icon(Icons.eject_rounded, size: 16),
                SizedBox(width: 8),
                Text('Remove from Album'),
              ],
            ),
          ),
        if (onOpenLyrics != null)
          const PopupMenuItem(
            value: 'lyrics',
            child: Row(
              children: [
                Icon(Icons.lyrics_outlined, size: 16),
                SizedBox(width: 8),
                Text('View Synced Lyrics'),
              ],
            ),
          ),
        if (!track.isRemoteStream)
          const PopupMenuItem(
            value: 'tag',
            child: Row(
              children: [
                Icon(Icons.auto_fix_high_rounded, size: 16),
                SizedBox(width: 8),
                Text('Edit Tag & Cover Art'),
              ],
            ),
          ),
        if (onRemoveFromPlaylist != null)
          const PopupMenuItem(
            value: 'remove_from_pl',
            child: Row(
              children: [
                Icon(Icons.remove_circle_outline_rounded, size: 16),
                SizedBox(width: 8),
                Text('Remove from Playlist'),
              ],
            ),
          ),
        const PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(
                Icons.delete_outline_rounded,
                size: 16,
                color: EvalColors.accent,
              ),
              SizedBox(width: 8),
              Text(
                'Remove from Library',
                style: TextStyle(color: EvalColors.accent),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
