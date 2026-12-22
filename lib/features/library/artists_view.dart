import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/library/track_action_menu.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Nothing OS / Rune-inspired **Artists Grid** + **Artist Detail View**
/// showing the artist's albums & tracks cleanly grouped together.
class ArtistsLibraryView extends ConsumerStatefulWidget {
  const ArtistsLibraryView({
    super.key,
    this.onOpenNowPlaying,
  });

  final VoidCallback? onOpenNowPlaying;

  @override
  ConsumerState<ArtistsLibraryView> createState() => _ArtistsLibraryViewState();
}

class _ArtistsLibraryViewState extends ConsumerState<ArtistsLibraryView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedArtistKey;
  String _search = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final allArtists = state.artists;

    final selectedArtist = _selectedArtistKey == null
        ? null
        : allArtists.where((a) => a.key == _selectedArtistKey).firstOrNull;

    if (selectedArtist != null) {
      return _buildArtistDetail(selectedArtist, state, controller);
    }

    final foldedQuery = AudioTrack.foldForSearch(_search).trim();
    final tokens = foldedQuery
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final filtered = tokens.isEmpty
        ? allArtists
        : allArtists.where((a) {
            final hay = AudioTrack.foldForSearch(a.name);
            return tokens.every(hay.contains);
          }).toList(growable: false);

    return BentoCard(
      label: 'Artists (${filtered.length})',
      expandChild: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (allArtists.isNotEmpty) ...[
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _search = v),
              style:
                  const TextStyle(fontSize: 12.5, color: EvalColors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: EvalColors.background,
                hintText: 'Filter artists...',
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
                          Icons.person_outline_rounded,
                          size: 40,
                          color: EvalColors.textMuted,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          allArtists.isEmpty
                              ? 'NO ARTISTS YET — ADD MUSIC TO ORGANIZE'
                              : 'NO ARTISTS MATCH "$_search"',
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
                      maxCrossAxisExtent: 200,
                      childAspectRatio: 0.88,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final artist = filtered[index];
                      final isActive = state.currentTrack != null &&
                          artist.tracks
                              .any((t) => t.id == state.currentTrack!.id);
                      return _ArtistGridCard(
                        artist: artist,
                        isActive: isActive,
                        onTap: () =>
                            setState(() => _selectedArtistKey = artist.key),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildArtistDetail(
    ArtistCollection artist,
    EvalPlayerState state,
    PlayerController controller,
  ) {
    final coverPath = artist.coverArtPath;
    final hasCover = coverPath != null &&
        coverPath.isNotEmpty &&
        !coverPath.startsWith('http') &&
        File(coverPath).existsSync();

    return BentoCard(
      label: 'Artist Profile',
      isActive: true,
      expandChild: true,
      trailing: InkWell(
        onTap: () => setState(() => _selectedArtistKey = null),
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
                'ALL ARTISTS',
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
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: EvalColors.background,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: EvalColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: EvalColors.surface,
                    border: hasCover
                        ? null
                        : Border.all(color: EvalColors.accent.withAlpha(120)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(135),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: hasCover
                        ? Image.file(File(coverPath), fit: BoxFit.cover)
                        : Center(
                            child: Text(
                              artist.name.isNotEmpty
                                  ? artist.name.characters.first.toUpperCase()
                                  : '?',
                              style: EvalTheme.monoStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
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
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${artist.albums.length} ALBUMS • ${artist.tracks.length} TRACKS',
                        style: EvalTheme.monoStyle(
                          fontSize: 10,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: () => controller.playTrackList(
                              artist.tracks,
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
                              'PLAY ALL',
                              style: EvalTheme.monoStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => controller.playTrackList(
                              artist.tracks,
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
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (artist.albums.length > 1) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: artist.albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final alb = artist.albums[idx];
                  return InkWell(
                    onTap: () => controller.playTrackList(alb.tracks),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: EvalColors.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: EvalColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.album_rounded,
                            size: 14,
                            color: EvalColors.hiResGold,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${alb.name} (${alb.tracks.length})',
                            style: EvalTheme.monoStyle(
                              fontSize: 10,
                              color: EvalColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              itemCount: artist.tracks.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: EvalColors.border),
              itemBuilder: (context, idx) {
                final track = artist.tracks[idx];
                final isSelected = state.currentTrack?.id == track.id;
                return InkWell(
                  onTap: () => controller.playTrackList(
                    artist.tracks,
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
                          width: 26,
                          child: isSelected
                              ? Icon(
                                  state.isPlaying
                                      ? Icons.equalizer_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 16,
                                  color: EvalColors.accent,
                                )
                              : Text(
                                  (idx + 1).toString().padLeft(2, '0'),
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
                                track.album,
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

class _ArtistGridCard extends StatelessWidget {
  const _ArtistGridCard({
    required this.artist,
    required this.isActive,
    required this.onTap,
  });

  final ArtistCollection artist;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final coverPath = artist.coverArtPath;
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
        padding: const EdgeInsets.all(12),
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
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: AspectRatio(
                aspectRatio: 1,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: EvalColors.surface,
                    border: hasCover
                        ? null
                        : Border.all(
                            color: isActive
                                ? EvalColors.accent
                                : EvalColors.borderActive,
                            width: 1.2,
                          ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(125),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: hasCover
                        ? Image.file(File(coverPath), fit: BoxFit.cover)
                        : Center(
                            child: Text(
                              artist.name.isNotEmpty
                                  ? artist.name.characters.first.toUpperCase()
                                  : '?',
                              style: EvalTheme.monoStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                color: EvalColors.accent,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${artist.albums.length} alb • ${artist.tracks.length} tracks',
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
