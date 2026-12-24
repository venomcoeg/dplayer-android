import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tracks the Android Picture-in-Picture state and commands the PiP window.
///
/// MainActivity reports every PiP transition and native RemoteAction tap over
/// the `com.trexz.dplayer/pip` method channel.
class PipService {
  PipService._() {
    _channel.setMethodCallHandler(_handleCall);
  }

  static final PipService instance = PipService._();

  static const _channel = MethodChannel('com.trexz.dplayer/pip');

  /// True while the activity is shown inside the PiP window.
  final ValueNotifier<bool> isInPip = ValueNotifier<bool>(false);

  /// Called when the user taps the native PiP Play/Pause RemoteAction.
  /// VideoSession handles it by toggling playVideo() / pauseVideo().
  VoidCallback? onPlaybackToggle;

  bool _isPlaying = false;

  Future<void> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'pipModeChanged':
        isInPip.value = call.arguments == true;
        break;
      case 'pipTogglePlayback':
        onPlaybackToggle?.call();
        break;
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

  /// Keeps the native PiP RemoteAction icon (Play <-> Pause) in sync.
  Future<void> setPlaying(bool playing) async {
    if (_isPlaying == playing) return;
    _isPlaying = playing;
    try {
      await _channel.invokeMethod('updatePipPlayback', {'playing': playing});
    } on PlatformException {
      // PiP not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }

  /// Forces a playback-state sync to native, e.g. when entering PiP.
  Future<void> syncPlaying(bool playing) async {
    _isPlaying = playing;
    try {
      await _channel.invokeMethod('updatePipPlayback', {'playing': playing});
    } on PlatformException {
      // PiP not available on this device/platform.
    } on MissingPluginException {
      // Not running on Android.
    }
  }
}
