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

  bool _isPlaying = false;
  String? _videoId;
  String? _videoTitle;
  String? _artist;
  int _positionMs = 0;

  Future<void> _handleCall(MethodCall call) async {
    try {
      switch (call.method) {
        case 'pipModeChanged':
          isInPip.value = call.arguments == true;
          break;
        case 'pipTogglePlayback':
          onPlaybackToggle?.call();
          break;
        case 'mediaPlaybackAction':
          final raw = call.arguments;
          final state = raw is Map ? Map<String, dynamic>.from(raw) : null;
          final command = state?['command'] as String? ?? (raw is String ? raw : null);
          switch (command) {
            case 'play':
              await onPlaybackPlay?.call(state);
              break;
            case 'pause':
              onPlaybackPause?.call();
              break;
            case 'next':
              onPlaybackNext?.call();
              break;
            case 'previous':
              onPlaybackPrevious?.call();
              break;
            case 'stop':
              onPlaybackStop?.call();
              break;
          }
          break;
      }
    } catch (_) {
      // Player controller may be closing while a system media action arrives.
    }
  }

  /// Asks Android to enter PiP. Returns false when unsupported.
  Future<bool> enterPip() async {
    try {
      final result = await _channel.invokeMethod<bool>('enterPip');
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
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
}
