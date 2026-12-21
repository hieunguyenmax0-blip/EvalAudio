import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Commands emitted from Android Lock Screen, Media Notification, Bluetooth
/// AVRCP buttons, headphone unplug (`ACTION_AUDIO_BECOMING_NOISY`), or Audio Focus.
enum NativeMediaActionType {
  play,
  pause,
  next,
  previous,
  stop,
  seek,
  duck,
}

class NativeMediaAction {
  const NativeMediaAction(this.type, {this.seekPosition, this.ducking});

  final NativeMediaActionType type;
  final Duration? seekPosition;
  final bool? ducking;
}

/// Platform-agnostic bridge for OS media session notifications & audio permissions.
abstract class PlatformMediaBridge {
  Stream<NativeMediaAction> get actions;

  Future<void> updateMediaState({
    required String title,
    required String artist,
    required String album,
    String? coverPath,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required double playbackRate,
  });

  Future<void> stopMediaService();

  /// Requests Android storage/media permissions (`READ_MEDIA_AUDIO` /
  /// `READ_EXTERNAL_STORAGE` + `POST_NOTIFICATIONS`). Always `true` on Desktop.
  Future<bool> requestAudioPermission();

  /// Queries active Android audio output endpoint (Bluetooth A2DP / USB DAC /
  /// Wired Headphones / Speaker). Returns `null` on Desktop.
  Future<String?> getBluetoothAudioInfo();

  /// Opens Android Battery Optimization settings so background Hi-Res audio
  /// isn't killed when the screen turns off. No-op on Desktop.
  Future<void> requestBatteryOptimizationExemption();

  void dispose();
}

/// Concrete MethodChannel bridge connecting Flutter to `EvalAudioMediaService.kt`
/// on Android, while remaining a zero-cost no-op on Windows/Desktop.
class AndroidPlatformMediaBridge implements PlatformMediaBridge {
  AndroidPlatformMediaBridge({MethodChannel? channel})
      : _channel = channel ??
            const MethodChannel('com.evalaudio.eval_audio/android_platform') {
    if (_isAndroid) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  final MethodChannel _channel;
  final _actionController = StreamController<NativeMediaAction>.broadcast();
  bool _disposed = false;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Stream<NativeMediaAction> get actions => _actionController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (_disposed || call.method != 'onMediaAction') return null;
    final args = call.arguments;
    if (args is! Map) return null;

    final action = args['action']?.toString();
    final value = args['value'];

    switch (action) {
      case 'play':
        _actionController.add(const NativeMediaAction(NativeMediaActionType.play));
      case 'pause':
        _actionController.add(const NativeMediaAction(NativeMediaActionType.pause));
      case 'next':
        _actionController.add(const NativeMediaAction(NativeMediaActionType.next));
      case 'previous':
        _actionController.add(const NativeMediaAction(NativeMediaActionType.previous));
      case 'stop':
        _actionController.add(const NativeMediaAction(NativeMediaActionType.stop));
      case 'seek':
        final ms = (value is num) ? value.toInt() : 0;
        _actionController.add(
          NativeMediaAction(
            NativeMediaActionType.seek,
            seekPosition: Duration(milliseconds: ms < 0 ? 0 : ms),
          ),
        );
      case 'duck':
        _actionController.add(
          NativeMediaAction(
            NativeMediaActionType.duck,
            ducking: value == true,
          ),
        );
    }
    return null;
  }

  @override
  Future<void> updateMediaState({
    required String title,
    required String artist,
    required String album,
    String? coverPath,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required double playbackRate,
  }) async {
    if (!_isAndroid || _disposed) return;
    try {
      await _channel.invokeMethod<bool>('updateMediaState', {
        'title': title,
        'artist': artist,
        'album': album,
        'coverPath': coverPath,
        'isPlaying': isPlaying,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'playbackRate': playbackRate,
      });
    } catch (_) {
      // Keep audio playback resilient even if notification channel is restricted.
    }
  }

  @override
  Future<void> stopMediaService() async {
    if (!_isAndroid || _disposed) return;
    try {
      await _channel.invokeMethod<bool>('stopMediaService');
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  @override
  Future<bool> requestAudioPermission() async {
    if (!_isAndroid || _disposed) return true;
    try {
      final granted =
          await _channel.invokeMethod<bool>('requestAudioPermission');
      return granted ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<String?> getBluetoothAudioInfo() async {
    if (!_isAndroid || _disposed) return null;
    try {
      return await _channel.invokeMethod<String>('getBluetoothAudioInfo');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> requestBatteryOptimizationExemption() async {
    if (!_isAndroid || _disposed) return;
    try {
      await _channel.invokeMethod<bool>('requestBatteryOptimizationExemption');
    } catch (_) {
      // Ignore if OEM blocks battery settings intent.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_isAndroid) {
      _channel.setMethodCallHandler(null);
    }
    unawaited(_actionController.close());
  }
}

/// No-op implementation useful in unit/widget tests.
class NoopPlatformMediaBridge implements PlatformMediaBridge {
  final _controller = StreamController<NativeMediaAction>.broadcast();
  final List<Map<String, Object?>> updates = [];
  int stopCalls = 0;
  int permissionRequests = 0;

  void emitAction(NativeMediaAction action) => _controller.add(action);

  @override
  Stream<NativeMediaAction> get actions => _controller.stream;

  @override
  Future<void> updateMediaState({
    required String title,
    required String artist,
    required String album,
    String? coverPath,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required double playbackRate,
  }) async {
    updates.add({
      'title': title,
      'artist': artist,
      'album': album,
      'coverPath': coverPath,
      'isPlaying': isPlaying,
      'positionMs': position.inMilliseconds,
      'durationMs': duration.inMilliseconds,
      'playbackRate': playbackRate,
    });
  }

  @override
  Future<void> stopMediaService() async {
    stopCalls++;
  }

  @override
  Future<bool> requestAudioPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<String?> getBluetoothAudioInfo() async => 'Bluetooth A2DP (Simulated)';

  @override
  Future<void> requestBatteryOptimizationExemption() async {}

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}
