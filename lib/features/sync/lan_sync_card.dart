import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/core/sync/sync_models.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum _SyncViewRole { host, client }

/// Bento Grid UI for Weeks 7-8 Wi-Fi LAN Sync (Windows <-> Android).
///
/// - **Host Mode**: Opens PIN-protected local HTTP server with copyable pairing
///   URI, streaming lossless audio + cover art + SQLite metadata/lyrics while
///   blocking raw heavy video files (`.mp4/.mkv/.webm`).
/// - **Client Mode**: Connects via Pairing URI or IP/Port/PIN for bidirectional
///   UTC Last-Write-Wins metadata/lyrics/resume sync & lossless album pull.
class LanSyncCard extends ConsumerStatefulWidget {
  const LanSyncCard({
    super.key,
    this.maxHeight = 510,
    this.expandHeight = false,
  });

  final double maxHeight;
  final bool expandHeight;

  @override
  ConsumerState<LanSyncCard> createState() => _LanSyncCardState();
}

class _LanSyncCardState extends ConsumerState<LanSyncCard> {
  final TextEditingController _pairingUriCtrl = TextEditingController();
  final TextEditingController _hostIpCtrl = TextEditingController();
  final TextEditingController _portCtrl =
      TextEditingController(text: kDefaultLanSyncPort.toString());
  final TextEditingController _pinCtrl = TextEditingController();

  late _SyncViewRole _role;
  bool _roleInitialized = false;
  bool _downloadAudioFiles = true;
  bool _isBusy = false;
  bool _isStartingHost = false;
  String? _statusMessage;
  String? _errorMessage;
  LanSyncPingResult? _lastPing;
  LanSyncProgress? _progress;
  LanSyncSummary? _summary;

  @override
  void dispose() {
    _pairingUriCtrl.dispose();
    _hostIpCtrl.dispose();
    _portCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  void _ensureInitialRole(PlatformCapabilities caps) {
    if (_roleInitialized) return;
    _roleInitialized = true;
    _role = caps.isAndroid ? _SyncViewRole.client : _SyncViewRole.host;
  }

  void _applyPairingUri(String raw) {
    final parsed = LanSyncPairingTarget.tryParse(raw);
    if (parsed == null) return;
    setState(() {
      _hostIpCtrl.text = parsed.host;
      _portCtrl.text = parsed.port.toString();
      if (parsed.pin.isNotEmpty) {
        _pinCtrl.text = parsed.pin;
      }
      _errorMessage = null;
      _statusMessage = 'Loaded pairing target ${parsed.host}:${parsed.port}';
    });
  }

  LanSyncPairingTarget? _resolveTarget() {
    if (_pairingUriCtrl.text.trim().startsWith('evalaudio://')) {
      final parsed = LanSyncPairingTarget.tryParse(_pairingUriCtrl.text.trim());
      if (parsed != null && parsed.pin.isNotEmpty) return parsed;
    }
    final host = _hostIpCtrl.text.trim();
    final port =
        int.tryParse(_portCtrl.text.trim()) ?? kDefaultLanSyncPort;
    final pin = _pinCtrl.text.trim();
    if (host.isEmpty || pin.isEmpty) {
      setState(() {
        _errorMessage =
            'Enter Host IP and 6-digit PIN (or paste evalaudio://sync link).';
      });
      return null;
    }
    return LanSyncPairingTarget(host: host, port: port, pin: pin);
  }

  Future<void> _toggleHostServer() async {
    final server = ref.read(lanSyncServerProvider);
    setState(() {
      _isStartingHost = true;
      _errorMessage = null;
    });

    try {
      if (server.isRunning) {
        await server.stop();
        if (mounted) {
          setState(() {
            _isStartingHost = false;
            _statusMessage = 'LAN Sync Host stopped.';
          });
        }
      } else {
        final info = await server.start();
        if (mounted) {
          setState(() {
            _isStartingHost = false;
            _statusMessage =
                'Host active at ${info.primaryAddress}:${info.port}';
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isStartingHost = false;
          _errorMessage = 'Unable to start LAN Host: $e';
        });
      }
    }
  }

  Future<void> _testConnection() async {
    final target = _resolveTarget();
    if (target == null) return;

    setState(() {
      _isBusy = true;
      _errorMessage = null;
      _statusMessage = 'Connecting to ${target.host}:${target.port}...';
    });

    try {
      final client = ref.read(lanSyncClientProvider);
      final ping = await client.pingHost(target);
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _lastPing = ping;
        _statusMessage =
            'Connected to ${ping.deviceName} (${ping.trackCount} tracks, ${ping.lyricsCount} lyrics)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _lastPing = null;
        _errorMessage = 'Connection failed: $e';
      });
    }
  }

  Future<void> _runSyncNow() async {
    final target = _resolveTarget();
    if (target == null) return;

    setState(() {
      _isBusy = true;
      _errorMessage = null;
      _summary = null;
      _progress = const LanSyncProgress(
        phase: 'CONNECT',
        current: 0,
        total: 1,
        message: 'Starting 2-way LAN Sync...',
      );
    });

    try {
      final client = ref.read(lanSyncClientProvider);
      final repo = ref.read(libraryRepositoryProvider);
      final settingsStore = ref.read(settingsStoreProvider);
      final summary = await client.syncWithHost(
        target: target,
        repository: repo,
        settingsStore: settingsStore,
        downloadAudioFiles: _downloadAudioFiles,
        onProgress: (p) {
          if (mounted) {
            setState(() => _progress = p);
          }
        },
      );

      // Reload live UI library & shared settings so newly synced tracks, covers,
      // lyrics, EQ & appearance appear immediately.
      final ctrl = ref.read(playerControllerProvider.notifier);
      await ctrl.reloadLibraryFromDatabase();
      await ctrl.reloadSharedSettingsFromStore();

      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _summary = summary;
        _statusMessage =
            'Synced with ${summary.hostDeviceName} in ${summary.elapsedMs}ms';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _errorMessage = 'LAN Sync failed: $e';
      });
    }
  }

  Future<void> _resumeSyncedPosition() async {
    final ok = await ref
        .read(playerControllerProvider.notifier)
        .resumeFromSyncedPosition();
    if (!mounted) return;
    setState(() {
      _statusMessage = ok
          ? 'Resumed playback from synced position!'
          : 'No matching local track found for synced resume position.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final caps = ref.watch(platformCapabilitiesProvider);
    _ensureInitialRole(caps);

    final server = ref.watch(lanSyncServerProvider);
    final hostInfo = server.hostInfo;
    final isHostRunning = server.isRunning && hostInfo != null;

    return BentoCard(
      label: 'LAN SYNC • WI-FI P2P',
      isActive: isHostRunning || _isBusy,
      expandChild: widget.expandHeight,
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isHostRunning
              ? EvalColors.hiResGold.withAlpha(28)
              : EvalColors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isHostRunning
                ? EvalColors.hiResGold.withAlpha(155)
                : EvalColors.border,
          ),
        ),
        child: Text(
          isHostRunning ? 'HOST ONLINE' : 'UTC LWW',
          style: EvalTheme.monoStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color:
                isHostRunning ? EvalColors.hiResGold : EvalColors.textSecondary,
          ),
        ),
      ),
      child: widget.expandHeight
          ? SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Role switcher: HOST (Share from PC) vs CLIENT (Pull on Android/PC)
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: EvalColors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: EvalColors.border),
                    ),
                    child: Row(
                      children: [
                        _RoleSegment(
                          icon: Icons.wifi_tethering_rounded,
                          label: 'HOST (SHARE)',
                          selected: _role == _SyncViewRole.host,
                          onTap: () =>
                              setState(() => _role = _SyncViewRole.host),
                        ),
                        _RoleSegment(
                          icon: Icons.download_for_offline_rounded,
                          label: 'CLIENT (SYNC)',
                          selected: _role == _SyncViewRole.client,
                          onTap: () =>
                              setState(() => _role = _SyncViewRole.client),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (_errorMessage != null) ...[
                    _BannerBox(
                      message: _errorMessage!,
                      isError: true,
                    ),
                    const SizedBox(height: 10),
                  ] else if (_statusMessage != null) ...[
                    _BannerBox(
                      message: _statusMessage!,
                      isError: false,
                    ),
                    const SizedBox(height: 10),
                  ],

                  if (_role == _SyncViewRole.host)
                    _buildHostSection(
                      isHostRunning,
                      hostInfo,
                      server.lastActivity,
                    )
                  else
                    _buildClientSection(),
                ],
              ),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxHeight),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Role switcher: HOST (Share from PC) vs CLIENT (Pull on Android/PC)
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: EvalColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: EvalColors.border),
                      ),
                      child: Row(
                        children: [
                          _RoleSegment(
                            icon: Icons.wifi_tethering_rounded,
                            label: 'HOST (SHARE)',
                            selected: _role == _SyncViewRole.host,
                            onTap: () =>
                                setState(() => _role = _SyncViewRole.host),
                          ),
                          _RoleSegment(
                            icon: Icons.download_for_offline_rounded,
                            label: 'CLIENT (SYNC)',
                            selected: _role == _SyncViewRole.client,
                            onTap: () =>
                                setState(() => _role = _SyncViewRole.client),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (_errorMessage != null) ...[
                      _BannerBox(
                        message: _errorMessage!,
                        isError: true,
                      ),
                      const SizedBox(height: 10),
                    ] else if (_statusMessage != null) ...[
                      _BannerBox(
                        message: _statusMessage!,
                        isError: false,
                      ),
                      const SizedBox(height: 10),
                    ],

                    if (_role == _SyncViewRole.host)
                      _buildHostSection(
                        isHostRunning,
                        hostInfo,
                        server.lastActivity,
                      )
                    else
                      _buildClientSection(),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildHostSection(
    bool isRunning,
    LanSyncHostInfo? info,
    String? lastActivity,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: EvalColors.background,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isRunning
                  ? EvalColors.hiResGold.withAlpha(140)
                  : EvalColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    isRunning
                        ? Icons.sensors_rounded
                        : Icons.sensors_off_rounded,
                    size: 18,
                    color: isRunning
                        ? EvalColors.hiResGold
                        : EvalColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isRunning
                          ? 'HOST BROADCASTING ON LOCAL WI-FI'
                          : 'SHARE LIBRARY OVER LOCAL WI-FI',
                      style: EvalTheme.monoStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: isRunning
                            ? EvalColors.hiResGold
                            : EvalColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Streams split lossless albums, cleaned tags, covers, synced .lrc lyrics & favorites directly to Android over Wi-Fi. Heavy raw videos (.mp4/.mkv) are automatically blocked.',
                style: TextStyle(
                  fontSize: 12,
                  color: EvalColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _isStartingHost ? null : _toggleHostServer,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      isRunning ? EvalColors.surfaceElevated : EvalColors.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: Icon(
                  isRunning ? Icons.stop_rounded : Icons.wifi_tethering_rounded,
                  size: 18,
                ),
                label: Text(
                  isRunning ? 'STOP LAN SYNC HOST' : 'START LAN SYNC HOST',
                  style: EvalTheme.monoStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isRunning && info != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0A0A0D),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: EvalColors.borderActive),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'PAIRING CREDENTIALS (SAME WI-FI)',
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    color: EvalColors.textSecondary,
                    letterSpacing: 1.3,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    _CredentialTile(
                      label: 'HOST IP',
                      value: info.primaryAddress,
                    ),
                    _CredentialTile(
                      label: 'PORT',
                      value: info.port.toString(),
                    ),
                    _CredentialTile(
                      label: 'PAIRING PIN',
                      value: info.pin,
                      highlight: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: EvalColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: EvalColors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          info.pairingUri,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: EvalTheme.monoStyle(
                            fontSize: 10,
                            color: EvalColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(text: info.pairingUri),
                          );
                          setState(() {
                            _statusMessage = 'Copied pairing link to clipboard!';
                          });
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            'COPY LINK',
                            style: EvalTheme.monoStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: EvalColors.accent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (lastActivity != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'ACTIVITY: $lastActivity',
                    style: EvalTheme.monoStyle(
                      fontSize: 9.5,
                      color: EvalColors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildClientSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SyncField(
          controller: _pairingUriCtrl,
          label: 'QUICK PASTE PAIRING LINK (OPTIONAL)',
          hint: 'evalaudio://sync?host=192.168.1.5&port=48731&pin=123456',
          onChanged: _applyPairingUri,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 5,
              child: _SyncField(
                controller: _hostIpCtrl,
                label: 'HOST IP',
                hint: '192.168.1.10',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _SyncField(
                controller: _portCtrl,
                label: 'PORT',
                hint: '48731',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: _SyncField(
                controller: _pinCtrl,
                label: '6-DIGIT PIN',
                hint: '123456',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          value: _downloadAudioFiles,
          onChanged: _isBusy
              ? null
              : (v) => setState(() => _downloadAudioFiles = v ?? true),
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeColor: EvalColors.accent,
          title: const Text(
            'Download missing lossless audio & cover art (skip existing files)',
            style: TextStyle(fontSize: 12, color: EvalColors.textSecondary),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isBusy ? null : _testConnection,
                style: OutlinedButton.styleFrom(
                  foregroundColor: EvalColors.textPrimary,
                  side: const BorderSide(color: EvalColors.borderActive),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.radar_rounded, size: 16),
                label: Text(
                  'PING HOST',
                  style: EvalTheme.monoStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _isBusy ? null : _runSyncNow,
                style: FilledButton.styleFrom(
                  backgroundColor: EvalColors.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: _isBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 16),
                label: Text(
                  _isBusy ? 'SYNCING...' : 'SYNC NOW (2-WAY)',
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
        if (_lastPing != null) ...[
          const SizedBox(height: 10),
          Text(
            'HOST READY: ${_lastPing!.deviceName} (${_lastPing!.platform.toUpperCase()}) • ${_lastPing!.trackCount} tracks • ${_lastPing!.lyricsCount} lyrics',
            style: EvalTheme.monoStyle(
              fontSize: 10,
              color: EvalColors.hiResGold,
            ),
          ),
        ],
        if (_isBusy && _progress != null) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: _progress!.total > 0 ? _progress!.fraction : null,
              backgroundColor: EvalColors.surfaceElevated,
              color: EvalColors.accent,
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${_progress!.phase}: ${_progress!.message}',
            style: EvalTheme.monoStyle(
              fontSize: 10,
              color: EvalColors.textSecondary,
            ),
          ),
        ],
        if (_summary != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: EvalColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: EvalColors.hiResGold.withAlpha(120)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'SYNC REPORT • ${_summary!.elapsedMs}MS',
                  style: EvalTheme.monoStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: EvalColors.hiResGold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '• Pulled metadata: ${_summary!.metadataMergedFromHost}  • Pushed edits: ${_summary!.metadataPushedToHost}\n'
                  '• Synced lyrics: ${_summary!.lyricsSynced}  • Audio downloaded: ${_summary!.audioFilesDownloaded}  • Covers: ${_summary!.coversDownloaded}\n'
                  '• Skipped existing: ${_summary!.skippedExistingFiles}  • Raw videos blocked: ${_summary!.blockedVideoCount}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: EvalColors.textSecondary,
                    height: 1.45,
                  ),
                ),
                if (_summary!.resumeApplied) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _resumeSyncedPosition,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: EvalColors.hiResGold,
                      side: BorderSide(
                        color: EvalColors.hiResGold.withAlpha(150),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text(
                      'RESUME SYNCED PLAYBACK POSITION',
                      style: EvalTheme.monoStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: EvalColors.hiResGold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _RoleSegment extends StatelessWidget {
  const _RoleSegment({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? EvalColors.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? EvalColors.accent.withAlpha(140)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? EvalColors.accent : EvalColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EvalTheme.monoStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color:
                        selected ? EvalColors.accent : EvalColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CredentialTile extends StatelessWidget {
  const _CredentialTile({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: highlight ? EvalColors.accentSoft : EvalColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlight
              ? EvalColors.accent.withAlpha(155)
              : EvalColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 8.5,
              color: EvalColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: EvalTheme.monoStyle(
              fontSize: highlight ? 14 : 12,
              fontWeight: FontWeight.w700,
              color: highlight ? EvalColors.accent : EvalColors.textPrimary,
              letterSpacing: highlight ? 2.2 : 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

class _BannerBox extends StatelessWidget {
  const _BannerBox({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? EvalColors.accent : EvalColors.hiResGold;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withAlpha(135)),
      ),
      child: Text(
        message,
        style: TextStyle(fontSize: 11.5, color: color),
      ),
    );
  }
}

class _SyncField extends StatelessWidget {
  const _SyncField({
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
          style: EvalTheme.monoStyle(
            fontSize: 11.5,
            color: EvalColors.textPrimary,
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: EvalTheme.monoStyle(
              fontSize: 10.5,
              color: EvalColors.textMuted,
            ),
            filled: true,
            fillColor: EvalColors.background,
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
