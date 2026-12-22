import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/library/album_editor_dialogs.dart';
import 'package:eval_audio/features/library/track_action_menu.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Nothing OS / Rune-inspired Bento **Albums Grid** + **Album Detail View**.
class AlbumsLibraryView extends ConsumerStatefulWidget {
  const AlbumsLibraryView({
    super.key,
    this.onOpenNowPlaying,
  });

  final VoidCallback? onOpenNowPlaying;

  @override
  ConsumerState<AlbumsLibraryView> createState() => _AlbumsLibraryViewState();
}

class _AlbumsLibraryViewState extends ConsumerState<AlbumsLibraryView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedAlbumKey;
  String _search = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatTotalDuration(Duration d) {
    final mins = d.inMinutes;
    if (mins <= 0) return '';
    return '$mins MIN';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final allAlbums = state.albums;

    final selectedAlbum = _selectedAlbumKey == null
        ? null
        : allAlbums.where((a) => a.key == _selectedAlbumKey).firstOrNull;

    if (selectedAlbum != null) {
      return _buildAlbumDetail(selectedAlbum, state, controller);
    }

    final foldedQuery = AudioTrack.foldForSearch(_search).trim();
    final tokens = foldedQuery
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final filtered = tokens.isEmpty
        ? allAlbums
        : allAlbums.where((a) {
            final hay = AudioTrack.foldForSearch('${a.name} ${a.artist}');
            return tokens.every(hay.contains);
          }).toList(growable: false);

    return BentoCard(
      label: 'Albums (${filtered.length})',
      expandChild: true,
      trailing: FilledButton.icon(
        onPressed: () async {
          final createdKey = await showCreateAlbumDialog(context);
          if (createdKey != null && mounted) {
            setState(() => _selectedAlbumKey = createdKey);
          }
        },
        style: FilledButton.styleFrom(
          backgroundColor: EvalColors.accent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          minimumSize: Size.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
        icon: const Icon(Icons.add_rounded, size: 15),
        label: Text(
          'NEW ALBUM',
          style: EvalTheme.monoStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (allAlbums.isNotEmpty) ...[
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _search = v),
              style:
                  const TextStyle(fontSize: 12.5, color: EvalColors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: EvalColors.background,
                hintText: 'Filter albums or artists...',
                hintStyle: const TextStyle(
                  fontSize: 12,
                  color: EvalColors.textMuted,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 16,
                  color: EvalColors.textSecondary,
                ),
                suffixIcon: _search.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 15),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _search = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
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
            const SizedBox(height: 12),
          ],
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.album_outlined,
                          size: 40,
                          color: EvalColors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          allAlbums.isEmpty
                              ? 'NO ALBUMS YET — ADD MUSIC FILES OR FOLDERS'
                              : 'NO ALBUMS MATCH "$_search"',
                          textAlign: TextAlign.center,
                          style: EvalTheme.monoStyle(
                            fontSize: 11,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.only(bottom: 12),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 205,
                      childAspectRatio: 0.77,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final album = filtered[index];
                      final isActiveAlbum = state.currentTrack != null &&
                          album.tracks
                              .any((t) => t.id == state.currentTrack!.id);
                      return _AlbumGridCard(
                        album: album,
                        isActive: isActiveAlbum,
                        onTap: () =>
                            setState(() => _selectedAlbumKey = album.key),
                        onQuickPlay: () async {
                          await controller.playTrackList(
                            album.tracks,
                            startIndex: 0,
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlbumDetail(
    AlbumCollection album,
    EvalPlayerState state,
    PlayerController controller,
  ) {
    final coverPath = album.coverArtPath;
    final hasCover = coverPath != null &&
        coverPath.isNotEmpty &&
        !coverPath.startsWith('http') &&
        File(coverPath).existsSync();
    final durLabel = _formatTotalDuration(album.totalDuration);

    return BentoCard(
      label: 'Album Detail',
      isActive: true,
      expandChild: true,
      trailing: InkWell(
        onTap: () => setState(() => _selectedAlbumKey = null),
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
                'ALL ALBUMS',
                style: EvalTheme.monoStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (ctx) {
              final ambient = AmbientSurfaceScope.maybeOf(ctx);
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ambient?.enabled == true
                      ? Colors.black.withAlpha(78)
                      : EvalColors.background,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: ambient?.borderColor() ?? EvalColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        color: EvalColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(145),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: hasCover
                            ? Image.file(File(coverPath), fit: BoxFit.cover)
                            : const Center(
                                child: Icon(
                                  Icons.album_rounded,
                                  size: 40,
                                  color: EvalColors.textMuted,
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
                        album.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        album.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${album.tracks.length} TRACKS${durLabel.isNotEmpty ? ' • $durLabel' : ''}${album.hasLossless ? ' • LOSSLESS' : ''}',
                        style: EvalTheme.monoStyle(
                          fontSize: 10,
                          color: album.hasLossless
                              ? EvalColors.hiResGold
                              : EvalColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: () => controller.playTrackList(
                              album.tracks,
                              startIndex: 0,
                            ),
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
                            icon: const Icon(Icons.play_arrow_rounded, size: 16),
                            label: Text(
                              'PLAY ALBUM',
                              style: EvalTheme.monoStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => controller.playTrackList(
                              album.tracks,
                              startIndex: 0,
                              shuffle: true,
                            ),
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
                          OutlinedButton.icon(
                            onPressed: () =>
                                showAddTracksToAlbumDialog(context, album),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: EvalColors.hiResGold,
                              side: BorderSide(
                                color: EvalColors.hiResGold.withAlpha(155),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            icon: const Icon(Icons.library_add_rounded, size: 14),
                            label: Text(
                              'ADD SONGS',
                              style: EvalTheme.monoStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: EvalColors.hiResGold,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              final nextKey =
                                  await showEditAlbumDialog(context, album);
                              if (nextKey != null && mounted) {
                                setState(() => _selectedAlbumKey = nextKey);
                              }
                            },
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
                            icon: const Icon(Icons.edit_outlined, size: 14),
                            label: Text(
                              'EDIT ALBUM',
                              style: EvalTheme.monoStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: album.tracks.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: EvalColors.border),
              itemBuilder: (context, idx) {
                final track = album.tracks[idx];
                final isSelected = state.currentTrack?.id == track.id;
                return InkWell(
                  onTap: () => controller.playTrackList(
                    album.tracks,
                    startIndex: idx,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? EvalColors.accentSoft
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 28,
                          child: isSelected
                              ? Icon(
                                  state.isPlaying
                                      ? Icons.equalizer_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 16,
                                  color: EvalColors.accent,
                                )
                              : Text(
                                  (track.trackNumber ?? (idx + 1))
                                      .toString()
                                      .padLeft(2, '0'),
                                  style: EvalTheme.monoStyle(
                                    fontSize: 11,
                                    color: EvalColors.textMuted,
                                  ),
                                ),
                        ),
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
                                track.artist,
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
                        if (track.isFavorite) ...[
                          const Icon(
                            Icons.favorite_rounded,
                            size: 12,
                            color: EvalColors.accent,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          track.formattedDuration,
                          style: EvalTheme.monoStyle(
                            fontSize: 10.5,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        TrackActionMenuButton(
                          track: track,
                          onOpenLyrics: widget.onOpenNowPlaying,
                          onRemoveFromAlbum:
                              album.name.toLowerCase() != 'single / local'
                                  ? () => controller.removeTrackFromAlbum(track)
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

class _AlbumGridCard extends StatelessWidget {
  const _AlbumGridCard({
    required this.album,
    required this.isActive,
    required this.onTap,
    required this.onQuickPlay,
  });

  final AlbumCollection album;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onQuickPlay;

  @override
  Widget build(BuildContext context) {
    final coverPath = album.coverArtPath;
    final hasCover = coverPath != null &&
        coverPath.isNotEmpty &&
        !coverPath.startsWith('http') &&
        File(coverPath).existsSync();

    final ambient = AmbientSurfaceScope.maybeOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isActive
              ? EvalColors.accentSoft
              : (ambient?.enabled == true
                  ? Colors.black.withAlpha(72)
                  : EvalColors.background),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isActive
                ? EvalColors.accent.withAlpha(165)
                : (ambient?.borderColor() ?? EvalColors.border),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: EvalColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(125),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: hasCover
                          ? Image.file(File(coverPath), fit: BoxFit.cover)
                          : const Center(
                              child: Icon(
                                Icons.album_rounded,
                                size: 40,
                                color: EvalColors.textMuted,
                              ),
                            ),
                    ),
                  ),
                  if (album.hasLossless)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(160),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: Colors.white.withAlpha(28),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          'HI-RES',
                          style: EvalTheme.monoStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w700,
                            color: EvalColors.hiResGold,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Material(
                      color: EvalColors.accent,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        onTap: onQuickPlay,
                        borderRadius: BorderRadius.circular(10),
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              album.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${album.artist} • ${album.tracks.length}',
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
    );
  }
}
