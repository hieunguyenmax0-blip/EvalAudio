import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/features/library/track_action_menu.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Playlists & Smart Collections view (♥ Favorites + Custom SQLite Playlists).
class PlaylistsLibraryView extends ConsumerStatefulWidget {
  const PlaylistsLibraryView({
    super.key,
    this.onOpenNowPlaying,
  });

  final VoidCallback? onOpenNowPlaying;

  @override
  ConsumerState<PlaylistsLibraryView> createState() =>
      _PlaylistsLibraryViewState();
}

class _PlaylistsLibraryViewState extends ConsumerState<PlaylistsLibraryView> {
  static const _kFavoritesId = '__smart_favorites__';
  String? _selectedPlaylistId;

  Future<void> _createNewPlaylist() async {
    final name = await showCreatePlaylistDialog(context);
    if (name == null) return;
    final created =
        await ref.read(playerControllerProvider.notifier).createPlaylist(name);
    if (mounted) {
      setState(() => _selectedPlaylistId = created.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    if (_selectedPlaylistId == _kFavoritesId) {
      return _buildTrackCollectionDetail(
        title: 'Favorites ♥',
        subtitle: 'All tracks you hearted (synced across LAN)',
        tracks: state.favoriteTracks,
        state: state,
        controller: controller,
        accentGold: false,
      );
    }

    final selectedCustom = _selectedPlaylistId == null
        ? null
        : state.playlists
            .where((p) => p.id == _selectedPlaylistId)
            .firstOrNull;
    if (selectedCustom != null) {
      return _buildTrackCollectionDetail(
        title: selectedCustom.name,
        subtitle: 'Custom Playlist',
        tracks: state.resolvePlaylistTracks(selectedCustom),
        state: state,
        controller: controller,
        customPlaylist: selectedCustom,
      );
    }

    return BentoCard(
      label: 'Playlists (${state.playlists.length + 1})',
      expandChild: true,
      trailing: FilledButton.icon(
        onPressed: _createNewPlaylist,
        style: FilledButton.styleFrom(
          backgroundColor: EvalColors.accent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        icon: const Icon(Icons.add_rounded, size: 15),
        label: Text(
          'NEW PLAYLIST',
          style: EvalTheme.monoStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      child: GridView.builder(
        padding: const EdgeInsets.only(bottom: 12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 230,
          childAspectRatio: 1.45,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: state.playlists.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _PlaylistCard(
              title: 'Favorites',
              subtitle: '${state.favoritesCount} hearted tracks',
              icon: Icons.favorite_rounded,
              accentColor: EvalColors.accent,
              onTap: () => setState(() => _selectedPlaylistId = _kFavoritesId),
              onPlay: state.favoriteTracks.isEmpty
                  ? null
                  : () => controller.playTrackList(state.favoriteTracks),
            );
          }
          final pl = state.playlists[index - 1];
          final tracks = state.resolvePlaylistTracks(pl);
          return _PlaylistCard(
            title: pl.name,
            subtitle: '${tracks.length} tracks',
            icon: Icons.queue_music_rounded,
            accentColor: EvalColors.hiResGold,
            onTap: () => setState(() => _selectedPlaylistId = pl.id),
            onPlay: tracks.isEmpty
                ? null
                : () => controller.playTrackList(tracks),
          );
        },
      ),
    );
  }

  Widget _buildTrackCollectionDetail({
    required String title,
    required String subtitle,
    required List<AudioTrack> tracks,
    required EvalPlayerState state,
    required PlayerController controller,
    PlaylistRecord? customPlaylist,
    bool accentGold = true,
  }) {
    return BentoCard(
      label: title,
      isActive: true,
      expandChild: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (customPlaylist != null) ...[
            Tooltip(
              message: 'Delete Playlist',
              child: InkWell(
                onTap: () async {
                  await controller.deletePlaylist(customPlaylist.id);
                  if (mounted) setState(() => _selectedPlaylistId = null);
                },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: EvalColors.accentSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.delete_outline_rounded,
                    size: 14,
                    color: EvalColors.accent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          InkWell(
            onTap: () => setState(() => _selectedPlaylistId = null),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: EvalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: EvalColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.arrow_back_rounded, size: 13),
                  const SizedBox(width: 4),
                  Text(
                    'ALL PLAYLISTS',
                    style: EvalTheme.monoStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$subtitle • ${tracks.length} TRACKS',
                  style: EvalTheme.monoStyle(
                    fontSize: 10,
                    color: accentGold
                        ? EvalColors.hiResGold
                        : EvalColors.accent,
                  ),
                ),
              ),
              if (tracks.isNotEmpty) ...[
                FilledButton.icon(
                  onPressed: () => controller.playTrackList(tracks),
                  style: FilledButton.styleFrom(
                    backgroundColor: EvalColors.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 15),
                  label: Text(
                    'PLAY',
                    style: EvalTheme.monoStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: () =>
                      controller.playTrackList(tracks, shuffle: true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: EvalColors.textPrimary,
                    side: const BorderSide(color: EvalColors.borderActive),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.shuffle_rounded, size: 14),
                  label: Text(
                    'SHUFFLE',
                    style: EvalTheme.monoStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: tracks.isEmpty
                ? Center(
                    child: Text(
                      customPlaylist != null
                          ? 'Empty playlist — tap ⋮ on any track in Songs/Albums to add it here.'
                          : 'No favorites yet — tap ♥ on Now Playing or ⋮ on any song.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: EvalColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: tracks.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: EvalColors.border),
                    itemBuilder: (context, idx) {
                      final track = tracks[idx];
                      final isSelected = state.currentTrack?.id == track.id;
                      final coverPath = track.coverArtPath;
                      final hasCover = coverPath != null &&
                          coverPath.isNotEmpty &&
                          !coverPath.startsWith('http') &&
                          File(coverPath).existsSync();

                      return InkWell(
                        onTap: () => controller.playTrackList(
                          tracks,
                          startIndex: idx,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? EvalColors.accentSoft
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              if (hasCover)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.file(
                                    File(coverPath),
                                    width: 34,
                                    height: 34,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                SizedBox(
                                  width: 28,
                                  child: Text(
                                    (idx + 1).toString().padLeft(2, '0'),
                                    style: EvalTheme.monoStyle(
                                      fontSize: 11,
                                      color: EvalColors.textMuted,
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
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
                                        fontSize: 11,
                                        color: EvalColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                track.formattedDuration,
                                style: EvalTheme.monoStyle(
                                  fontSize: 10.5,
                                  color: EvalColors.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              TrackActionMenuButton(
                                track: track,
                                onOpenLyrics: widget.onOpenNowPlaying,
                                onRemoveFromPlaylist: customPlaylist != null
                                    ? () => controller.removeTrackFromPlaylist(
                                          customPlaylist.id,
                                          track.id,
                                        )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
    this.onPlay,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: EvalColors.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accentColor.withAlpha(110)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: accentColor.withAlpha(28),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: accentColor),
                ),
                const Spacer(),
                if (onPlay != null)
                  Material(
                    color: EvalColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      onTap: onPlay,
                      borderRadius: BorderRadius.circular(9),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 16,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const Spacer(),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                color: EvalColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
