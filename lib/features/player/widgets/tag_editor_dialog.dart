import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/metadata/metadata_lookup_service.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tactile Dark Hardware dialog for 1-click Auto-Tag & Cover lookup (iTunes
/// Search API) plus quick inline metadata editing.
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
  bool _writeToFile = true;
  bool _isSearching = false;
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

  Future<void> _applySuggestion(MetadataSuggestion suggestion) async {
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
      try {
        final repo = ref.read(libraryRepositoryProvider);
        final cacheDir = await repo.getCoverCacheDirectory();
        if (cacheDir != null) {
          final lookup = ref.read(metadataLookupProvider);
          final cachedPath = await lookup.downloadCoverArt(
            suggestion.artworkUrl!,
            cacheDir,
          );
          if (mounted && cachedPath != null) {
            setState(() {
              _selectedCoverPath = cachedPath;
              _statusMessage = 'Applied metadata + 600x600 Cover Art!';
            });
          }
        }
      } catch (_) {
        // Keep metadata even if artwork download fails.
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
      coverArtPath: _selectedCoverPath,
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

    return Dialog(
      backgroundColor: EvalColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EvalColors.borderActive),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 650),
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
                // Tier-2: Free 1-Click Auto-Tag Lookup
                Row(
                  children: [
                    Expanded(
                      child: _DarkField(
                        controller: _searchCtrl,
                        label: 'AUTO-TAG QUERY (FREE CATALOG)',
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
                          'AUTO-TAG',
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
                    constraints: const BoxConstraints(maxHeight: 170),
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
                          leading: item.artworkUrl != null
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    item.artworkUrl!,
                                    width: 36,
                                    height: 36,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.album_rounded,
                                      size: 28,
                                    ),
                                  ),
                                )
                              : const Icon(Icons.album_rounded, size: 28),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${item.artist} • ${item.album}${item.genre != null ? ' • ${item.genre}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: EvalColors.textSecondary,
                            ),
                          ),
                          trailing: Text(
                            'APPLY',
                            style: EvalTheme.monoStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: EvalColors.accent,
                            ),
                          ),
                          onTap: () => _applySuggestion(item),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: EvalColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: EvalColors.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: hasLocalCover
                          ? Image.file(
                              File(_selectedCoverPath!),
                              fit: BoxFit.cover,
                            )
                          : const Icon(
                              Icons.album_outlined,
                              size: 36,
                              color: EvalColors.textMuted,
                            ),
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
