import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/metadata/metadata_lookup_service.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Tactile Dark Hardware dialog for changing cover art independently (from
/// local image or catalog) and editing/auto-tagging track metadata.
class QuickTagEditorDialog extends ConsumerStatefulWidget {
  const QuickTagEditorDialog({super.key, required this.track});

  final AudioTrack track;

  static Future<void> show(BuildContext context, AudioTrack track) {
    return showDialog<void>(
      context: context,
      builder: (_) => QuickTagEditorDialog(track: track),
    );
  }

  @override
  ConsumerState<QuickTagEditorDialog> createState() =>
      _QuickTagEditorDialogState();
}

class _QuickTagEditorDialogState extends ConsumerState<QuickTagEditorDialog> {
  late final TextEditingController _searchCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  late final TextEditingController _albumCtrl;
  late final TextEditingController _genreCtrl;

  String? _selectedCoverPath;
  bool _coverCleared = false;
  bool _writeToFile = true;
  bool _isSearching = false;
  bool _isDownloadingCover = false;
  bool _isSaving = false;
  String? _statusMessage;
  List<MetadataSuggestion> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    final t = widget.track;
    final initialQuery = t.artist.toLowerCase() == 'unknown artist'
        ? FilenameCleaner.cleanTitleOrName(t.title)
        : '${t.artist} ${FilenameCleaner.cleanTitleOrName(t.title)}';

    _searchCtrl = TextEditingController(text: initialQuery);
    _titleCtrl = TextEditingController(text: t.title);
    _artistCtrl = TextEditingController(text: t.artist);
    _albumCtrl = TextEditingController(text: t.album);
    _genreCtrl = TextEditingController(text: t.genre ?? '');
    _selectedCoverPath = t.coverArtPath;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    _genreCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickLocalCoverImage() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select Cover Art Image',
        type: FileType.image,
      );
      if (files.isEmpty) return;
      final sourcePath = files.first.path;
      if (sourcePath == null || sourcePath.isEmpty) return;

      final sourceFile = File(sourcePath);
      if (!sourceFile.existsSync()) return;

      var finalPath = sourcePath;
      final repo = ref.read(libraryRepositoryProvider);
      final cacheDir = await repo.getCoverCacheDirectory();
      if (cacheDir != null) {
        final bytes = await sourceFile.readAsBytes();
        final hash = sha1.convert(bytes).toString();
        final rawExt = p.extension(sourcePath).toLowerCase();
        final ext = (rawExt == '.png' || rawExt == '.webp' || rawExt == '.jpg' || rawExt == '.jpeg')
            ? rawExt
            : '.jpg';
        final dir = Directory(cacheDir);
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        final cachedFile = File(p.join(cacheDir, 'local_$hash$ext'));
        if (!cachedFile.existsSync()) {
          await cachedFile.writeAsBytes(bytes, flush: true);
        }
        finalPath = cachedFile.path;
      }

      if (!mounted) return;
      setState(() {
        _selectedCoverPath = finalPath;
        _coverCleared = false;
        _statusMessage = 'Updated cover image only (title & tags preserved).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Could not load image: $e';
      });
    }
  }

  void _clearCoverImage() {
    setState(() {
      _selectedCoverPath = null;
      _coverCleared = true;
      _statusMessage = 'Cleared cover art (title & tags preserved).';
    });
  }

  Future<void> _runAutoTagSearch() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _isSearching = true;
      _statusMessage = null;
    });

    try {
      final lookup = ref.read(metadataLookupProvider);
      final results = await lookup.searchSuggestions(query);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _isSearching = false;
        if (results.isEmpty) {
          _statusMessage = 'No matches found. Try simplifying the search query.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _statusMessage = 'Lookup failed (check internet connection).';
      });
    }
  }

  /// Downloads and applies ONLY the cover art from a catalog suggestion.
  /// Never modifies Title, Artist, Album, or Genre fields.
  Future<void> _applyCoverOnly(MetadataSuggestion suggestion) async {
    final artworkUrl = suggestion.artworkUrl;
    if (artworkUrl == null || artworkUrl.isEmpty) {
      setState(() {
        _statusMessage = 'Selected item has no cover image available.';
      });
      return;
    }

    setState(() {
      _isDownloadingCover = true;
      _statusMessage = 'Downloading 600x600 cover art...';
    });

    try {
      final repo = ref.read(libraryRepositoryProvider);
      final cacheDir = await repo.getCoverCacheDirectory();
      final lookup = ref.read(metadataLookupProvider);
      String? cachedPath;
      if (cacheDir != null) {
        cachedPath = await lookup.downloadCoverArt(artworkUrl, cacheDir);
      }
      if (!mounted) return;
      setState(() {
        _isDownloadingCover = false;
        if (cachedPath != null) {
          _selectedCoverPath = cachedPath;
          _coverCleared = false;
          _statusMessage =
              'Updated cover art only (kept original title & tags)!';
        } else {
          _selectedCoverPath = artworkUrl;
          _coverCleared = false;
          _statusMessage =
              'Updated cover art URL only (kept original title & tags)!';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isDownloadingCover = false;
        _statusMessage = 'Failed to download cover art.';
      });
    }
  }

  /// Applies BOTH catalog metadata (Title/Artist/Album/Genre) AND cover art.
  Future<void> _applyAllSuggestion(MetadataSuggestion suggestion) async {
    setState(() {
      _titleCtrl.text = suggestion.title;
      _artistCtrl.text = suggestion.artist;
      _albumCtrl.text = suggestion.album;
      if (suggestion.genre != null && suggestion.genre!.isNotEmpty) {
        _genreCtrl.text = suggestion.genre!;
      }
      _statusMessage = 'Applied metadata from catalog.';
    });

    if (suggestion.artworkUrl != null) {
      await _applyCoverOnly(suggestion);
      if (mounted) {
        setState(() {
          _statusMessage = 'Applied full metadata + 600x600 Cover Art!';
        });
      }
    }
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    final updated = widget.track.copyWith(
      title: _titleCtrl.text.trim().isEmpty
          ? widget.track.title
          : _titleCtrl.text.trim(),
      artist: _artistCtrl.text.trim().isEmpty
          ? 'Unknown Artist'
          : _artistCtrl.text.trim(),
      album: _albumCtrl.text.trim().isEmpty
          ? 'Single / Local'
          : _albumCtrl.text.trim(),
      genre: _genreCtrl.text.trim().isEmpty ? null : _genreCtrl.text.trim(),
      coverArtPath: _coverCleared ? null : _selectedCoverPath,
      clearCoverArt: _coverCleared,
    );

    final controller = ref.read(playerControllerProvider.notifier);
    await controller.updateTrackMetadata(updated, writeToFile: _writeToFile);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasLocalCover = _selectedCoverPath != null &&
        _selectedCoverPath!.isNotEmpty &&
        !_selectedCoverPath!.startsWith('http') &&
        File(_selectedCoverPath!).existsSync();
    final hasRemoteCover = _selectedCoverPath != null &&
        _selectedCoverPath!.startsWith('http');

    return Dialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.auto_fix_high_rounded,
                      size: 18,
                      color: EvalColors.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'SMART TAG & COVER EDITOR',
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
                // Tier-2: Free 1-Click Auto-Tag & Cover Lookup
                Row(
                  children: [
                    Expanded(
                      child: _DarkField(
                        controller: _searchCtrl,
                        label: 'SEARCH COVER / AUTO-TAG (FREE CATALOG)',
                        onSubmitted: (_) => _runAutoTagSearch(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: FilledButton.icon(
                        onPressed: _isSearching ? null : _runAutoTagSearch,
                        style: FilledButton.styleFrom(
                          backgroundColor: EvalColors.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: _isSearching
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.search_rounded, size: 16),
                        label: Text(
                          'SEARCH',
                          style: EvalTheme.monoStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _statusMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: EvalColors.hiResGold,
                    ),
                  ),
                ],
                if (_suggestions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 185),
                    decoration: BoxDecoration(
                      color: EvalColors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: EvalColors.border),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: EvalColors.border),
                      itemBuilder: (context, index) {
                        final item = _suggestions[index];
                        return ListTile(
                          dense: true,
                          leading: Tooltip(
                            message: 'Apply Cover Art Only (keep song title)',
                            child: InkWell(
                              onTap: _isDownloadingCover
                                  ? null
                                  : () => _applyCoverOnly(item),
                              borderRadius: BorderRadius.circular(6),
                              child: item.artworkUrl != null
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: Image.network(
                                        item.artworkUrl!,
                                        width: 38,
                                        height: 38,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.album_rounded,
                                          size: 28,
                                        ),
                                      ),
                                    )
                                  : const Icon(Icons.album_rounded, size: 28),
                            ),
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${item.artist} • ${item.album}${item.genre != null ? ' • ${item.genre}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: EvalColors.textSecondary,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _SuggestionActionPill(
                                label: 'COVER',
                                tooltip: 'Change cover art ONLY (keep title)',
                                color: EvalColors.hiResGold,
                                onTap: _isDownloadingCover
                                    ? null
                                    : () => _applyCoverOnly(item),
                              ),
                              const SizedBox(width: 6),
                              _SuggestionActionPill(
                                label: 'ALL',
                                tooltip: 'Apply title, artist, album + cover',
                                color: EvalColors.accent,
                                onTap: _isDownloadingCover
                                    ? null
                                    : () => _applyAllSuggestion(item),
                              ),
                            ],
                          ),
                          onTap: _isDownloadingCover
                              ? null
                              : () => _applyCoverOnly(item),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        Tooltip(
                          message:
                              'Pick local cover image (keeps title & tags unchanged)',
                          child: InkWell(
                            onTap: _pickLocalCoverImage,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 88,
                              height: 88,
                              decoration: BoxDecoration(
                                color: EvalColors.background,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: EvalColors.borderActive,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hasLocalCover)
                                    Image.file(
                                      File(_selectedCoverPath!),
                                      fit: BoxFit.cover,
                                    )
                                  else if (hasRemoteCover)
                                    Image.network(
                                      _selectedCoverPath!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.album_outlined,
                                        size: 36,
                                        color: EvalColors.textMuted,
                                      ),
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
                                      color: Colors.black.withAlpha(165),
                                      child: Text(
                                        'PICK IMAGE',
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
                        ),
                        if (hasLocalCover || hasRemoteCover) ...[
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: _clearCoverImage,
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                'REMOVE COVER',
                                style: EvalTheme.monoStyle(
                                  fontSize: 8.5,
                                  color: EvalColors.textSecondary,
                                ),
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
                          _DarkField(controller: _titleCtrl, label: 'TITLE'),
                          const SizedBox(height: 10),
                          _DarkField(controller: _artistCtrl, label: 'ARTIST'),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _DarkField(controller: _albumCtrl, label: 'ALBUM'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _DarkField(
                        controller: _genreCtrl,
                        label: 'GENRE (FOR SMART SHUFFLE)',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: _writeToFile,
                  onChanged: (v) => setState(() => _writeToFile = v ?? false),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: EvalColors.accent,
                  title: const Text(
                    'Write updated tags & cover back into audio file (MP3/FLAC/M4A)',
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
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _isSaving ? null : _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: EvalColors.accent,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(
                        _isSaving ? 'SAVING...' : 'SAVE METADATA',
                        style: EvalTheme.monoStyle(
                          fontSize: 11,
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

class _SuggestionActionPill extends StatelessWidget {
  const _SuggestionActionPill({
    required this.label,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: color.withAlpha(28),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: color.withAlpha(155)),
          ),
          child: Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _DarkField extends StatelessWidget {
  const _DarkField({
    required this.controller,
    required this.label,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: EvalTheme.monoStyle(
            fontSize: 9.5,
            color: EvalColors.textSecondary,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          onSubmitted: onSubmitted,
          style: const TextStyle(fontSize: 13, color: EvalColors.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: EvalColors.background,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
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
