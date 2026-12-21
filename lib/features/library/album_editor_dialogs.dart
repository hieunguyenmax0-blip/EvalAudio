import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Picks a local cover image and copies it safely into EvalAudio's SHA-1 cover cache.
Future<String?> _pickAndCacheCoverImage(WidgetRef ref) async {
  final files = await FilePicker.pickFiles(
    dialogTitle: 'Select Album Cover Image',
    type: FileType.image,
  );
  if (files.isEmpty) return null;
  final sourcePath = files.first.path;
  if (sourcePath == null || sourcePath.isEmpty) return null;
  final sourceFile = File(sourcePath);
  if (!sourceFile.existsSync()) return null;

  final repo = ref.read(libraryRepositoryProvider);
  final cacheDir = await repo.getCoverCacheDirectory();
  if (cacheDir == null) return sourcePath;

  final bytes = await sourceFile.readAsBytes();
  final hash = sha1.convert(bytes).toString();
  final rawExt = p.extension(sourcePath).toLowerCase();
  final ext = (rawExt == '.png' ||
          rawExt == '.webp' ||
          rawExt == '.jpg' ||
          rawExt == '.jpeg')
      ? rawExt
      : '.jpg';
  final dir = Directory(cacheDir);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final cached = File(p.join(cacheDir, 'album_$hash$ext'));
  if (!cached.existsSync()) {
    await cached.writeAsBytes(bytes, flush: true);
  }
  return cached.path;
}

/// Dialog to **Edit an Album** (rename album, change album cover across all
/// tracks, optionally update artist for all tracks — preserving song titles).
/// Returns the new normalized album key if saved, or `null` if canceled.
Future<String?> showEditAlbumDialog(
  BuildContext context,
  AlbumCollection album,
) {
  return showDialog<String>(
    context: context,
    builder: (_) => _EditAlbumDialog(album: album),
  );
}

class _EditAlbumDialog extends ConsumerStatefulWidget {
  const _EditAlbumDialog({required this.album});

  final AlbumCollection album;

  @override
  ConsumerState<_EditAlbumDialog> createState() => _EditAlbumDialogState();
}

class _EditAlbumDialogState extends ConsumerState<_EditAlbumDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _artistCtrl;
  String? _coverPath;
  bool _coverChanged = false;
  bool _clearCover = false;
  bool _applyArtistToAll = false;
  bool _writeToFiles = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.album.name);
    _artistCtrl = TextEditingController(
      text: widget.album.artist == 'Various Artists' ? '' : widget.album.artist,
    );
    _coverPath = widget.album.coverArtPath;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _artistCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    try {
      final path = await _pickAndCacheCoverImage(ref);
      if (path != null && mounted) {
        setState(() {
          _coverPath = path;
          _coverChanged = true;
          _clearCover = false;
        });
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    final newName = _nameCtrl.text.trim();
    if (newName.isEmpty) return;

    setState(() => _isSaving = true);
    await ref.read(playerControllerProvider.notifier).updateAlbumDetails(
          album: widget.album,
          newAlbumName: newName,
          newArtist: _artistCtrl.text.trim(),
          applyArtistToAll: _applyArtistToAll,
          newCoverArtPath: _coverPath,
          clearCoverArt: _clearCover,
          coverChanged: _coverChanged,
          writeToFiles: _writeToFiles,
        );
    if (mounted) {
      Navigator.of(context).pop(newName.toLowerCase());
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasCover = _coverPath != null &&
        _coverPath!.isNotEmpty &&
        !_coverPath!.startsWith('http') &&
        File(_coverPath!).existsSync();

    return Dialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.album_rounded,
                      size: 18,
                      color: EvalColors.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'EDIT ALBUM (${widget.album.tracks.length} TRACKS)',
                      style: EvalTheme.monoStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        InkWell(
                          onTap: _pickCover,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 86,
                            height: 86,
                            decoration: BoxDecoration(
                              color: EvalColors.background,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: EvalColors.borderActive),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (hasCover)
                                  Image.file(
                                    File(_coverPath!),
                                    fit: BoxFit.cover,
                                  )
                                else
                                  const Icon(
                                    Icons.album_outlined,
                                    size: 36,
                                    color: EvalColors.textMuted,
                                  ),
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 3,
                                    ),
                                    color: Colors.black.withAlpha(170),
                                    child: Text(
                                      'PICK COVER',
                                      textAlign: TextAlign.center,
                                      style: EvalTheme.monoStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (hasCover) ...[
                          const SizedBox(height: 4),
                          InkWell(
                            onTap: () => setState(() {
                              _coverPath = null;
                              _coverChanged = true;
                              _clearCover = true;
                            }),
                            child: Text(
                              'REMOVE',
                              style: EvalTheme.monoStyle(
                                fontSize: 8.5,
                                color: EvalColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        children: [
                          _AlbumInputField(
                            controller: _nameCtrl,
                            label: 'ALBUM NAME',
                            hint: 'Enter album name...',
                          ),
                          const SizedBox(height: 10),
                          _AlbumInputField(
                            controller: _artistCtrl,
                            label: 'ALBUM ARTIST (OPTIONAL)',
                            hint: 'Artist name...',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  value: _applyArtistToAll,
                  onChanged: (v) =>
                      setState(() => _applyArtistToAll = v ?? false),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: EvalColors.accent,
                  title: const Text(
                    'Apply Album Artist above to all tracks in this album',
                    style: TextStyle(
                      fontSize: 12,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ),
                CheckboxListTile(
                  value: _writeToFiles,
                  onChanged: (v) => setState(() => _writeToFiles = v ?? false),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: EvalColors.accent,
                  title: const Text(
                    'Also write updated album tags & cover back to audio files',
                    style: TextStyle(
                      fontSize: 12,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _isSaving ? null : _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: EvalColors.accent,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(
                        _isSaving ? 'SAVING...' : 'SAVE ALBUM',
                        style: EvalTheme.monoStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Multi-select song picker to **Add Songs into an existing Album** in 1 click.
Future<void> showAddTracksToAlbumDialog(
  BuildContext context,
  AlbumCollection album,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => _AddTracksToAlbumDialog(album: album),
  );
}

class _AddTracksToAlbumDialog extends ConsumerStatefulWidget {
  const _AddTracksToAlbumDialog({required this.album});

  final AlbumCollection album;

  @override
  ConsumerState<_AddTracksToAlbumDialog> createState() =>
      _AddTracksToAlbumDialogState();
}

class _AddTracksToAlbumDialogState
    extends ConsumerState<_AddTracksToAlbumDialog> {
  final Set<String> _selectedIds = {};
  String _query = '';
  bool _applyAlbumCover = true;
  bool _isSaving = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final existingIds = widget.album.tracks.map((t) => t.id).toSet();
    final q = _query.trim().toLowerCase();

    final candidates = state.libraryTracks.where((t) {
      if (existingIds.contains(t.id)) return false;
      if (q.isEmpty) return true;
      return t.matchesQuery(q);
    }).toList(growable: false);

    return Dialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.library_add_rounded,
                    size: 18,
                    color: EvalColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'ADD SONGS TO "${widget.album.name.toUpperCase()}"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: EvalTheme.monoStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: EvalColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: EvalColors.background,
                  hintText: 'Search songs to add...',
                  hintStyle: const TextStyle(
                    fontSize: 12,
                    color: EvalColors.textMuted,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 16,
                    color: EvalColors.textSecondary,
                  ),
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
              const SizedBox(height: 10),
              Expanded(
                child: candidates.isEmpty
                    ? Center(
                        child: Text(
                          'All library songs are already in this album (or none match).',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: EvalColors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: EvalColors.border),
                        ),
                        child: ListView.separated(
                          itemCount: candidates.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            color: EvalColors.border,
                          ),
                          itemBuilder: (_, idx) {
                            final track = candidates[idx];
                            final checked = _selectedIds.contains(track.id);
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              activeColor: EvalColors.accent,
                              controlAffinity: ListTileControlAffinity.leading,
                              onChanged: (val) {
                                setState(() {
                                  if (val == true) {
                                    _selectedIds.add(track.id);
                                  } else {
                                    _selectedIds.remove(track.id);
                                  }
                                });
                              },
                              title: Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: EvalColors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '${track.artist} • Current: ${track.album}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: EvalColors.textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
              if (widget.album.coverArtPath != null) ...[
                const SizedBox(height: 6),
                CheckboxListTile(
                  value: _applyAlbumCover,
                  onChanged: (v) =>
                      setState(() => _applyAlbumCover = v ?? true),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: EvalColors.accent,
                  title: const Text(
                    'Apply this album cover to added songs missing cover art',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: (_selectedIds.isEmpty || _isSaving)
                        ? null
                        : () async {
                            setState(() => _isSaving = true);
                            await ref
                                .read(playerControllerProvider.notifier)
                                .assignTracksToAlbum(
                                  trackIds: _selectedIds.toList(),
                                  albumName: widget.album.name,
                                  coverArtPath: _applyAlbumCover
                                      ? widget.album.coverArtPath
                                      : null,
                                );
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: EvalColors.accent,
                      foregroundColor: Colors.white,
                    ),
                    child: Text(
                      'ADD (${_selectedIds.length}) SONGS',
                      style: EvalTheme.monoStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dialog to **Create a New Album** from existing songs (pick name, optional
/// cover image, and check songs to group together). Returns the new album key.
Future<String?> showCreateAlbumDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const _CreateAlbumDialog(),
  );
}

class _CreateAlbumDialog extends ConsumerStatefulWidget {
  const _CreateAlbumDialog();

  @override
  ConsumerState<_CreateAlbumDialog> createState() => _CreateAlbumDialogState();
}

class _CreateAlbumDialogState extends ConsumerState<_CreateAlbumDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _artistCtrl = TextEditingController();
  final Set<String> _selectedIds = {};
  String _query = '';
  String? _coverPath;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _artistCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    try {
      final path = await _pickAndCacheCoverImage(ref);
      if (path != null && mounted) {
        setState(() => _coverPath = path);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final q = _query.trim().toLowerCase();
    final tracks = q.isEmpty
        ? state.libraryTracks
        : state.libraryTracks
            .where((t) => t.matchesQuery(q))
            .toList(growable: false);
    final hasCover = _coverPath != null && File(_coverPath!).existsSync();

    return Dialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.album_rounded,
                    size: 18,
                    color: EvalColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'CREATE NEW ALBUM',
                    style: EvalTheme.monoStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: _pickCover,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 78,
                      height: 78,
                      decoration: BoxDecoration(
                        color: EvalColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: EvalColors.borderActive),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (hasCover)
                            Image.file(File(_coverPath!), fit: BoxFit.cover)
                          else
                            const Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 28,
                              color: EvalColors.textMuted,
                            ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              color: Colors.black.withAlpha(165),
                              child: Text(
                                'COVER',
                                textAlign: TextAlign.center,
                                style: EvalTheme.monoStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        _AlbumInputField(
                          controller: _nameCtrl,
                          label: 'ALBUM NAME',
                          hint: 'e.g. Playing the Piano',
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 8),
                        _AlbumInputField(
                          controller: _artistCtrl,
                          label: 'ARTIST OVERRIDE (OPTIONAL)',
                          hint: 'Leave empty to keep each song artist',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(
                  fontSize: 12,
                  color: EvalColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: EvalColors.background,
                  hintText: 'Select songs to include in this album...',
                  hintStyle: const TextStyle(
                    fontSize: 11.5,
                    color: EvalColors.textMuted,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 15,
                    color: EvalColors.textSecondary,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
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
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: EvalColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: EvalColors.border),
                  ),
                  child: tracks.isEmpty
                      ? const Center(
                          child: Text(
                            'Add music files first to group them into an Album.',
                            style: TextStyle(
                              fontSize: 12,
                              color: EvalColors.textSecondary,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: tracks.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            color: EvalColors.border,
                          ),
                          itemBuilder: (_, idx) {
                            final t = tracks[idx];
                            final checked = _selectedIds.contains(t.id);
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              activeColor: EvalColors.accent,
                              controlAffinity: ListTileControlAffinity.leading,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selectedIds.add(t.id);
                                  } else {
                                    _selectedIds.remove(t.id);
                                  }
                                });
                              },
                              title: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: EvalColors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '${t.artist} • ${t.album}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: EvalColors.textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: (_nameCtrl.text.trim().isEmpty ||
                            _selectedIds.isEmpty ||
                            _isSaving)
                        ? null
                        : () async {
                            final cleanName = _nameCtrl.text.trim();
                            setState(() => _isSaving = true);
                            await ref
                                .read(playerControllerProvider.notifier)
                                .assignTracksToAlbum(
                                  trackIds: _selectedIds.toList(),
                                  albumName: cleanName,
                                  artistOverride: _artistCtrl.text.trim(),
                                  coverArtPath: _coverPath,
                                  overwriteExistingCover: _coverPath != null,
                                );
                            if (context.mounted) {
                              Navigator.of(context)
                                  .pop(cleanName.toLowerCase());
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: EvalColors.accent,
                      foregroundColor: Colors.white,
                    ),
                    child: Text(
                      'CREATE ALBUM (${_selectedIds.length})',
                      style: EvalTheme.monoStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quick picker from any song's `⋮` menu to **Move a Song into an existing or
/// brand-new Album** in 1 tap.
Future<void> showMoveTrackToAlbumDialog(
  BuildContext context,
  WidgetRef ref,
  AudioTrack track,
) async {
  final state = ref.read(playerControllerProvider);
  final controller = ref.read(playerControllerProvider.notifier);
  final newAlbumCtrl = TextEditingController();

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      title: Text(
        'MOVE TO ALBUM',
        style: EvalTheme.monoStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      content: SizedBox(
        width: 360,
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
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: newAlbumCtrl,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: EvalColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: EvalColors.background,
                      hintText: 'Or type a new album name...',
                      hintStyle: const TextStyle(
                        fontSize: 11.5,
                        color: EvalColors.textMuted,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: EvalColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: EvalColors.accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: EvalColors.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    minimumSize: Size.zero,
                  ),
                  onPressed: () async {
                    final name = newAlbumCtrl.text.trim();
                    if (name.isEmpty) return;
                    await controller.assignTracksToAlbum(
                      trackIds: [track.id],
                      albumName: name,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: Text(
                    'ADD',
                    style: EvalTheme.monoStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (state.albums.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 230),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: state.albums.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: EvalColors.border),
                  itemBuilder: (_, idx) {
                    final alb = state.albums[idx];
                    final isCurrent =
                        alb.name.toLowerCase() == track.album.toLowerCase();
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isCurrent
                            ? Icons.check_circle_rounded
                            : Icons.album_outlined,
                        size: 18,
                        color: isCurrent
                            ? EvalColors.hiResGold
                            : EvalColors.textSecondary,
                      ),
                      title: Text(
                        alb.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: EvalColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '${alb.artist} • ${alb.tracks.length} tracks',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: EvalColors.textMuted,
                        ),
                      ),
                      onTap: () async {
                        await controller.assignTracksToAlbum(
                          trackIds: [track.id],
                          albumName: alb.name,
                          coverArtPath: alb.coverArtPath,
                        );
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
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  newAlbumCtrl.dispose();
}

class _AlbumInputField extends StatelessWidget {
  const _AlbumInputField({
    required this.controller,
    required this.label,
    required this.hint,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: EvalTheme.monoStyle(
            fontSize: 9,
            color: EvalColors.textSecondary,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 12.5, color: EvalColors.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: EvalColors.background,
            hintText: hint,
            hintStyle: const TextStyle(
              fontSize: 11.5,
              color: EvalColors.textMuted,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(9),
              borderSide: const BorderSide(color: EvalColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(9),
              borderSide: const BorderSide(color: EvalColors.accent),
            ),
          ),
        ),
      ],
    );
  }
}
