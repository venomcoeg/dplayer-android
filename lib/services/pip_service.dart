import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tracks the Android Picture-in-Picture state and commands the PiP window.
///
/// MainActivity reports every PiP transition over the
/// `com.trexz.dplayer/pip` method channel.
class PipService {
  PipService._() {
    _channel.setMethodCallHandler(_handleCall);
  }

  static final PipService instance = PipService._();

  static const _channel = MethodChannel('com.trexz.dplayer/pip');

  /// True while the activity is shown inside the PiP window.
  final ValueNotifier<bool> isInPip = ValueNotifier<bool>(false);

  Future<void> _handleCall(MethodCall call) async {
    if (call.method == 'pipModeChanged') {
      isInPip.value = call.arguments == true;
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
}
