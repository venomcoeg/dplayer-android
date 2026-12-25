import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges PiP and Android system media controls to the Flutter player.
///
/// MainActivity reports PiP transitions and media actions over the
/// `com.trexz.dplayer/pip` method channel.
class PipService {
  PipService._() {
    _channel.setMethodCallHandler(_handleCall);
  }

  static final PipService instance = PipService._();

  static const _channel = MethodChannel('com.trexz.dplayer/pip');

  /// True while the activity is shown inside the PiP window.
  final ValueNotifier<bool> isInPip = ValueNotifier<bool>(false);

  /// Native PiP action toggles playback; system media actions are routed
  /// individually so Play and Pause keep their intended semantics.
  VoidCallback? onPlaybackToggle;
  Future<void> Function(Map<String, dynamic>? state)? onPlaybackPlay;
  VoidCallback? onPlaybackPause;
  VoidCallback? onPlaybackNext;
  VoidCallback? onPlaybackPrevious;
  VoidCallback? onPlaybackStop;

  /// Explicit remote commands from the Android media notification / Control
  /// Center. These are mapped to `remotePlay`, `remotePause`, `remoteStop`,
  /// etc. by MainActivity so background audio can handle them directly.
  Future<void> Function(Map<String, dynamic>? state)? onRemotePlay;
  Future<void> Function(Map<String, dynamic>? state)? onRemotePause;
  Future<void> Function(Map<String, dynamic>? state)? onRemoteStop;
  VoidCallback? onRemoteNext;
  VoidCallback? onRemotePrevious;

  bool _isPlaying = false;
  bool _isEnteringPip = false;
  Timer? _pipEnterFallback;
  String? _videoId;
  String? _videoTitle;
  String? _artist;
  int _positionMs = 0;

  /// True while the Dart side is waiting for Android to enter PiP.
  bool get isEnteringPip => _isEnteringPip;

  Future<void> _handleCall(MethodCall call) async {
    try {
      switch (call.method) {
        case 'pipModeChanged':
          _clearEnteringPip();
          isInPip.value = call.arguments == true;
          break;
        case 'pipTogglePlayback':
          onPlaybackToggle?.call();
          break;
        case 'remotePlay':
          final playState = _parsePlaybackState(call.arguments);
          if (onRemotePlay != null) {
            await onRemotePlay!(playState);
          } else {
            await onPlaybackPlay?.call(playState);
          }
          break;
        case 'remotePause':
          final pauseState = _parsePlaybackState(call.arguments);
          if (onRemotePause != null) {
            await onRemotePause!(pauseState);
          } else {
            onPlaybackPause?.call();
          }
          break;
        case 'remoteStop':
          final stopState = _parsePlaybackState(call.arguments);
          if (onRemoteStop != null) {
            await onRemoteStop!(stopState);
          } else {
            onPlaybackStop?.call();
          }
          break;
        case 'remoteNext':
          if (onRemoteNext != null) {
            onRemoteNext!();
          } else {
            onPlaybackNext?.call();
          }
          break;
        case 'remotePrevious':
          if (onRemotePrevious != null) {
            onRemotePrevious!();
          } else {
            onPlaybackPrevious?.call();
          }
          break;
        case 'mediaPlaybackAction':
          final legacyRaw = call.arguments;
          final legacyState = _parsePlaybackState(legacyRaw);
          final legacyCommand =
              legacyState?['command'] as String? ??
              (legacyRaw is String ? legacyRaw : null);
          switch (legacyCommand) {
            case 'play':
              if (onRemotePlay != null) {
                await onRemotePlay!(legacyState);
              } else {
                await onPlaybackPlay?.call(legacyState);
              }
              break;
            case 'pause':
              if (onRemotePause != null) {
                await onRemotePause!(legacyState);
              } else {
                onPlaybackPause?.call();
              }
              break;
            case 'next':
              onPlaybackNext?.call();
              break;
            case 'previous':
              onPlaybackPrevious?.call();
              break;
            case 'stop':
              if (onRemoteStop != null) {
                await onRemoteStop!(legacyState);
              } else {
                onPlaybackStop?.call();
              }
              break;
          }
          break;
      }
    } catch (_) {
      // Player controller may be closing while a system media action arrives.
    }
  }

  Map<String, dynamic>? _parsePlaybackState(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  /// Asks Android to enter PiP. Returns false when unsupported.
  Future<bool> enterPip() async {
    _isEnteringPip = true;
    _pipEnterFallback?.cancel();
    try {
      final result = await _channel.invokeMethod<bool>('enterPip');
      if (result != true) {
        _clearEnteringPip();
        return false;
      }
      // Native clears its own entering flag on the PiP callback or after a
      // short fallback, so mirror that timeout for lifecycle logging.
      _pipEnterFallback = Timer(
        const Duration(milliseconds: 1200),
        _clearEnteringPip,
      );
      return true;
    } on PlatformException {
      _clearEnteringPip();
      return false;
    } on MissingPluginException {
      _clearEnteringPip();
      return false;
    }
  }

  void _clearEnteringPip() {
    _pipEnterFallback?.cancel();
    _pipEnterFallback = null;
    _isEnteringPip = false;
  }

  /// Allows or blocks the automatic PiP when the user presses Home.
  Future<void> setAllowed(bool allowed) async {
    try {
      await _channel.invokeMethod('setPipAllowed', {'allowed': allowed});
    } on PlatformException {
      // PiP not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  Map<String, Object?> _playbackState({String? command}) => {
    'playing': _isPlaying,
    'videoId': _videoId,
    'title': _videoTitle,
    'artist': _artist,
    'positionMs': _positionMs,
    if (command != null) 'command': command,
  };

  void _cachePlaybackState({
    String? videoId,
    String? title,
    String? artist,
    int? positionMs,
    bool? playing,
  }) {
    if (videoId != null) _videoId = videoId;
    if (title != null) _videoTitle = title;
    if (artist != null) _artist = artist;
    if (positionMs != null) _positionMs = positionMs < 0 ? 0 : positionMs;
    if (playing != null) _isPlaying = playing;
  }

  /// Keeps the native PiP action, media session and saved state in sync.
  Future<void> setPlaying(
    bool playing, {
    String? videoId,
    String? title,
    String? artist,
    int? positionMs,
  }) async {
    final changed = _isPlaying != playing ||
        (videoId != null && videoId != _videoId) ||
        (title != null && title != _videoTitle) ||
        (artist != null && artist != _artist) ||
        (positionMs != null && positionMs != _positionMs);
    _cachePlaybackState(
      videoId: videoId,
      title: title,
      artist: artist,
      positionMs: positionMs,
      playing: playing,
    );
    if (!changed) return;
    try {
      await _channel.invokeMethod('updatePipPlayback', _playbackState());
    } on PlatformException {
      // PiP/media session not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Forces a playback/title sync to native, e.g. when opening a video.
  Future<void> syncPlaying(
    bool playing, {
    String? videoId,
    String? title,
    String? artist,
    int? positionMs,
  }) async {
    _cachePlaybackState(
      videoId: videoId,
      title: title,
      artist: artist,
      positionMs: positionMs,
      playing: playing,
    );
    try {
      await _channel.invokeMethod('updatePipPlayback', _playbackState());
    } on PlatformException {
      // PiP/media session not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Periodically persists position so a later Play action can resume it.
  Future<void> savePlaybackState({
    required String videoId,
    required String title,
    required String artist,
    required int positionMs,
  }) async {
    _cachePlaybackState(
      videoId: videoId,
      title: title,
      artist: artist,
      positionMs: positionMs,
    );
    try {
      await _channel.invokeMethod('savePlaybackState', _playbackState());
    } on PlatformException {
      // Persistence can be retried on the next position tick.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Mirrors the native background-audio position to Android SharedPreferences
  /// without changing the WebView's play/pause state.
  Future<void> saveAudioPosition(int positionMs) async {
    _positionMs = positionMs < 0 ? 0 : positionMs;
    try {
      await _channel.invokeMethod('saveAudioPosition', {
        'positionMs': _positionMs,
      });
    } on PlatformException {
      // Native prefs can lag by one tick; the next tick will retry.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Explicitly asks Android to start/update the foreground
  /// MediaPlaybackService before native stream resolution begins. Returns true
  /// when the native side accepted the request.
  Future<bool> startBackgroundPlaybackService({
    bool? playing,
    String? videoId,
    String? title,
    String? artist,
    int? positionMs,
    String? status,
  }) async {
    _cachePlaybackState(
      playing: playing,
      videoId: videoId,
      title: title,
      artist: artist,
      positionMs: positionMs,
    );
    try {
      final started = await _channel.invokeMethod<bool>(
        'startBackgroundPlaybackService',
        <String, Object?>{
          ..._playbackState(),
          if (status != null) 'status': status,
        },
      );
      return started == true;
    } on PlatformException {
      // Service start can be rejected by OS background-start restrictions.
      return false;
    } on MissingPluginException {
      // Not running on Android.
      return false;
    }
  }

  /// Reports the actual Dart/just_audio playback state to the native media
  /// service so PlaybackState only becomes STATE_PLAYING when audio really runs.
  Future<void> reportBackgroundPlaybackState({
    required bool playing,
    String? processingState,
    int? positionMs,
    String? error,
  }) async {
    try {
      await _channel.invokeMethod('reportBackgroundPlaybackState', {
        'playing': playing,
        if (processingState != null) 'processingState': processingState,
        if (positionMs != null) 'positionMs': positionMs,
        if (error != null) 'error': error,
      });
    } on PlatformException {
      // Native media service may not be running anymore.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Shows a short background-audio status/error line in the media
  /// notification (e.g. "BG: Resolving..." or "BG Error: 403").
  Future<void> updateBackgroundAudioStatus(String status) async {
    try {
      await _channel.invokeMethod('updateBackgroundAudioStatus', {
        'status': status,
      });
    } on PlatformException {
      // Notification may not be attached to a running service yet.
    } on MissingPluginException {
      // Not running on Android.
    }
  }
}
