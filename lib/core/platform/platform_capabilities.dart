import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Platform capability flags supporting "One Core, Adaptive Skins" across
/// Windows Desktop and Android Mobile without scattering `Platform.is*` checks.
class PlatformCapabilities {
  const PlatformCapabilities({
    required this.isAndroid,
    required this.isWindows,
    required this.supportsWasapiExclusive,
    required this.supportsLocalFfmpegSplit,
    required this.supportsDragAndDrop,
    required this.supportsHaptics,
    required this.platformBadge,
  });

  factory PlatformCapabilities.detect() {
    if (kIsWeb) {
      return const PlatformCapabilities(
        isAndroid: false,
        isWindows: false,
        supportsWasapiExclusive: false,
        supportsLocalFfmpegSplit: false,
        supportsDragAndDrop: false,
        supportsHaptics: false,
        platformBadge: 'WEB // BENTO GRID',
      );
    }

    final isAndroid = Platform.isAndroid;
    final isWindows = Platform.isWindows;
    return PlatformCapabilities(
      isAndroid: isAndroid,
      isWindows: isWindows,
      supportsWasapiExclusive: isWindows,
      supportsLocalFfmpegSplit: isWindows || Platform.isLinux || Platform.isMacOS,
      supportsDragAndDrop: isWindows || Platform.isLinux || Platform.isMacOS,
      supportsHaptics: isAndroid || Platform.isIOS,
      platformBadge: isAndroid
          ? 'ANDROID // HI-RES MOBILE'
          : (isWindows ? 'WINDOWS // BENTO GRID' : 'DESKTOP // BENTO GRID'),
    );
  }

  /// Preset used in widget tests to verify Android Mobile skin behavior.
  const PlatformCapabilities.androidMobile()
      : isAndroid = true,
        isWindows = false,
        supportsWasapiExclusive = false,
        supportsLocalFfmpegSplit = false,
        supportsDragAndDrop = false,
        supportsHaptics = true,
        platformBadge = 'ANDROID // HI-RES MOBILE';

  final bool isAndroid;
  final bool isWindows;
  final bool supportsWasapiExclusive;
  final bool supportsLocalFfmpegSplit;
  final bool supportsDragAndDrop;
  final bool supportsHaptics;
  final String platformBadge;
}

final platformCapabilitiesProvider = Provider<PlatformCapabilities>((ref) {
  return PlatformCapabilities.detect();
});
