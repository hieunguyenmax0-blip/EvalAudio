import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/player/widgets/tag_editor_dialog.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class QueueLibraryCard extends ConsumerStatefulWidget {
  const QueueLibraryCard({super.key, this.maxListHeight});

  final double? maxListHeight;

  @override
  ConsumerState<QueueLibraryCard> createState() => _QueueLibraryCardState();
}

class _QueueLibraryCardState extends ConsumerState<QueueLibraryCard> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final visibleTracks = state.filteredLibraryTracks;

    return BentoCard(
      label: 'Local Library (${visibleTracks.length}/${state.libraryTracks.length})',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.watchedFolders.isNotEmpty) ...[
            _IconPill(
              tooltip: 'Rescan watched folders (Isolate)',
              icon: Icons.refresh_rounded,
              onPressed: state.isScanning ? null : controller.rescanWatchedFolders,
            ),
            const SizedBox(width: 6),
          ],
          _ActionPill(
            icon: Icons.audio_file_rounded,
            label: 'FILES',
            onPressed: state.isScanning ? null : controller.pickLocalFiles,
          ),
          const SizedBox(width: 6),
          _ActionPill(
            icon: Icons.folder_open_rounded,
            label: 'FOLDER',
            isAccent: true,
            onPressed: state.isScanning ? null : controller.pickMusicFolder,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.libraryTracks.isNotEmpty) ...[
            _SearchAndFilterBar(
              controller: _searchController,
              state: state,
              onSearchChanged: controller.setSearchQuery,
              onClearSearch: () {
                _searchController.clear();
                controller.setSearchQuery('');
              },
              onFilterChanged: controller.setFilterMode,
              onClearLibrary: controller.clearLibrary,
            ),
            const SizedBox(height: 12),
          ],
          if (state.isScanning)
            const Padding(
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
                      'Scanning metadata & covers in background Isolate...',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: EvalColors.textSecondary),
                    ),
                  ],
                ),
              ),
            )
          else if (state.libraryTracks.isEmpty)
            _EmptyLibraryState(
              onPickFiles: controller.pickLocalFiles,
              onPickFolder: controller.pickMusicFolder,
            )
          else if (visibleTracks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'NO TRACKS MATCH "${state.searchQuery.toUpperCase()}"',
                  style: EvalTheme.monoStyle(
                    fontSize: 11,
                    color: EvalColors.textSecondary,
                  ),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: widget.maxListHeight ?? 340,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: visibleTracks.length,
                separatorBuilder: (_, _) => const Divider(
                  height: 1,
                  color: EvalColors.border,
                ),
                itemBuilder: (context, index) {
                  final track = visibleTracks[index];
                  final isSelected = state.currentTrack?.id == track.id;
                  return _QueueRow(
                    index: index,
                    track: track,
                    isSelected: isSelected,
                    isPlaying: isSelected && state.isPlaying,
                    onTap: () => controller.playFromFilteredLibrary(index),
                    onEditTag: () => QuickTagEditorDialog.show(context, track),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchAndFilterBar extends StatelessWidget {
  const _SearchAndFilterBar({
    required this.controller,
    required this.state,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onFilterChanged,
    required this.onClearLibrary,
  });

  final TextEditingController controller;
  final EvalPlayerState state;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ValueChanged<LibraryFilterMode> onFilterChanged;
  final VoidCallback onClearLibrary;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: controller,
          onChanged: onSearchChanged,
          style: const TextStyle(fontSize: 13, color: EvalColors.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: EvalColors.background,
            hintText: 'Search title, artist, album, FLAC...',
            hintStyle: const TextStyle(
              fontSize: 12.5,
              color: EvalColors.textMuted,
            ),
            prefixIcon: const Icon(
              Icons.search_rounded,
              size: 18,
              color: EvalColors.textSecondary,
            ),
            suffixIcon: state.searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: onClearSearch,
                  )
                : null,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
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
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _FilterChip(
              label: 'ALL (${state.libraryTracks.length})',
              selected: state.filterMode == LibraryFilterMode.all,
              onTap: () => onFilterChanged(LibraryFilterMode.all),
            ),
            _FilterChip(
              label: 'LOSSLESS (${state.losslessCount})',
              selected: state.filterMode == LibraryFilterMode.lossless,
              goldHighlight: true,
              onTap: () => onFilterChanged(LibraryFilterMode.lossless),
            ),
            _FilterChip(
              label: 'STANDARD',
              selected: state.filterMode == LibraryFilterMode.standard,
              onTap: () => onFilterChanged(LibraryFilterMode.standard),
            ),
            if (state.lastScanElapsedMs != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: EvalColors.background,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: EvalColors.border),
                ),
                child: Text(
                  'SCAN ${state.lastScanElapsedMs}MS',
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    color: EvalColors.textSecondary,
                  ),
                ),
              ),
            _IconPill(
              tooltip: 'Clear saved library',
              icon: Icons.delete_outline_rounded,
              onPressed: onClearLibrary,
            ),
          ],
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.goldHighlight = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool goldHighlight;

  @override
  Widget build(BuildContext context) {
    final activeColor = goldHighlight ? EvalColors.hiResGold : EvalColors.accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? activeColor.withAlpha(30) : EvalColors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? activeColor.withAlpha(150) : EvalColors.border,
          ),
        ),
        child: Text(
          label,
          style: EvalTheme.monoStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: selected ? activeColor : EvalColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _IconPill extends StatelessWidget {
  const _IconPill({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: EvalColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: const BorderSide(color: EvalColors.border),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(9),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, size: 15, color: EvalColors.textSecondary),
          ),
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
            'SQLite persistence • Background Isolate tag & cover scanner\nFLAC, WAV, ALAC, AIFF, Opus, M4A, MP3 & DSD',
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
    required this.onEditTag,
  });

  final int index;
  final AudioTrack track;
  final bool isSelected;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onEditTag;

  @override
  Widget build(BuildContext context) {
    final coverPath = track.coverArtPath;
    final hasCover =
        coverPath != null && coverPath.isNotEmpty && File(coverPath).existsSync();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: isSelected ? EvalColors.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            if (hasCover)
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: isSelected ? EvalColors.accent : EvalColors.border,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(File(coverPath), fit: BoxFit.cover),
              )
            else
              SizedBox(
                width: 30,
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
            const SizedBox(width: 8),
            if (track.duration != null) ...[
              Text(
                track.formattedDuration,
                style: EvalTheme.monoStyle(
                  fontSize: 10.5,
                  color: EvalColors.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
            ],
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
            if (!track.isRemoteStream) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: 'Auto-Tag / Edit Metadata',
                child: InkWell(
                  onTap: onEditTag,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.all(5),
                    child: Icon(
                      Icons.edit_outlined,
                      size: 14,
                      color: EvalColors.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
