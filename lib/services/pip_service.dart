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
  VoidCallback? onPlaybackPlay;
  VoidCallback? onPlaybackPause;
  VoidCallback? onPlaybackNext;
  VoidCallback? onPlaybackPrevious;
  VoidCallback? onPlaybackStop;

  bool _isPlaying = false;
  String? _videoTitle;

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
          switch (call.arguments as String?) {
            case 'play':
              onPlaybackPlay?.call();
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

  /// Keeps the native PiP action and Android media session in sync.
  Future<void> setPlaying(bool playing, {String? title}) async {
    if (_isPlaying == playing && (title == null || _videoTitle == title)) return;
    _isPlaying = playing;
    if (title != null) _videoTitle = title;
    try {
      await _channel.invokeMethod('updatePipPlayback', {
        'playing': playing,
        'title': _videoTitle,
      });
    } on PlatformException {
      // PiP/media session not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Forces a playback/title sync to native, e.g. when opening a video.
  Future<void> syncPlaying(bool playing, {String? title}) async {
    _isPlaying = playing;
    if (title != null) _videoTitle = title;
    try {
      await _channel.invokeMethod('updatePipPlayback', {
        'playing': playing,
        'title': _videoTitle,
      });
    } on PlatformException {
      // PiP/media session not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }
}
