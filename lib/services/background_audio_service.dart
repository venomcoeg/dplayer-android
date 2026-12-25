import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'pip_service.dart';

/// Native audio playback used while the app is in the background or the
/// screen is off. Audio is streamed directly with `just_audio` instead of
/// relying on the YouTube WebView, which Android pauses in the background.
///
/// The player position is persisted periodically to [SharedPreferences]
/// under [lastPositionMsKey] and mirrored to the Android media service so
/// control-center Play can resume from the right spot.
class BackgroundAudioService {
  BackgroundAudioService._() {
    _processingSubscription = _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        unawaited(_handleCompleted());
      }
    });
    _errorSubscription = _player.errorStream.listen(_handlePlayerError);
  }

  static final BackgroundAudioService instance = BackgroundAudioService._();

  /// SharedPreferences key read by the Dart side (and used by tests).
  static const String lastPositionMsKey = 'lastPositionMs';

  static const Duration _syncInterval = Duration(seconds: 2);

  final YoutubeExplode _youtube = YoutubeExplode();
  final AudioPlayer _player = AudioPlayer(
    // Android MediaPlaybackService owns audio focus and wake lock.
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  );

  StreamSubscription<ProcessingState>? _processingSubscription;
  StreamSubscription<PlayerException>? _errorSubscription;
  Timer? _positionTimer;

  String? _videoId;
  String? _loadedVideoId;
  String? _title;
  String? _artist;
  Duration _lastPosition = Duration.zero;
  bool _hasSource = false;
  bool _recovering = false;
  bool _disposed = false;
  int _operationToken = 0;

  /// Whether a stream is currently loaded in the native player.
  bool get isActive => _hasSource;

  /// Whether the native player is actively producing audio.
  bool get isPlaying {
    if (_disposed) return false;
    try {
      return _player.playing &&
          _player.processingState != ProcessingState.completed;
    } catch (_) {
      return false;
    }
  }

  /// Last known playback position of the native player.
  Duration get position {
    if (_hasSource) {
      try {
        return _player.position;
      } catch (_) {
        // Fall back to the cached position below.
      }
    }
    return _lastPosition;
  }

  String? get currentVideoId => _loadedVideoId ?? _videoId;

  /// Resolves the best audio-only stream and plays it natively.
  ///
  /// Without [videoId] the previously loaded video is resumed. [position]
  /// seeks before playback starts (used for WebView <-> native handoff and
  /// control-center Play).
  Future<bool> play({
    String? videoId,
    Duration? position,
    String? title,
    String? artist,
  }) async {
    if (_disposed) return false;

    final targetVideoId = (videoId ?? _videoId)?.trim();
    if (targetVideoId == null || targetVideoId.isEmpty) return false;

    if (title != null && title.trim().isNotEmpty) _title = title.trim();
    if (artist != null && artist.trim().isNotEmpty) _artist = artist.trim();
    _videoId = targetVideoId;

    final token = ++_operationToken;
    final requestedPosition =
        _clampDuration(position ?? (_hasSource ? _player.position : _lastPosition));

    try {
      final sameSource = _hasSource && _loadedVideoId == targetVideoId;
      if (!sameSource) {
        final loaded = await _loadSource(targetVideoId, requestedPosition);
        if (!loaded || token != _operationToken) return false;
      } else if (position != null) {
        await _player.seek(requestedPosition);
        if (token != _operationToken) return false;
        _lastPosition = requestedPosition;
      }

      if (token != _operationToken) return false;
      _startPositionSync();
      await _player.play();
      if (token != _operationToken) return false;
      _lastPosition = _clampDuration(_player.position);
      await _persistPosition(force: true);
      return true;
    } catch (error) {
      debugPrint('BackgroundAudioService.play failed: $error');
      if (token == _operationToken) {
        _stopPositionSync();
        await _safePause();
        await _persistPosition(force: true);
      }
      return false;
    }
  }

  /// Pauses native playback and saves the exact current position.
  Future<void> pause() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    try {
      await _persistPosition(force: true);
      await _player.pause();
    } catch (error) {
      debugPrint('BackgroundAudioService.pause failed: $error');
    }
  }

  /// Stops native playback and releases the loaded stream.
  Future<void> stop() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    try {
      await _persistPosition(force: true);
      await _player.stop();
    } catch (error) {
      debugPrint('BackgroundAudioService.stop failed: $error');
    } finally {
      _hasSource = false;
      _loadedVideoId = null;
    }
  }

  /// Seeks the native player and persists the new position.
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final target = _clampDuration(position);
    try {
      if (!_hasSource) {
        _lastPosition = target;
        await _persistPosition(force: true);
        return;
      }
      await _player.seek(target);
      _lastPosition = target;
      await _persistPosition(force: true);
    } catch (error) {
      debugPrint('BackgroundAudioService.seek failed: $error');
    }
  }

  /// Releases all resources. Mainly useful when the app is shutting down.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _operationToken++;
    _stopPositionSync();
    try {
      await _processingSubscription?.cancel();
    } catch (_) {}
    try {
      await _errorSubscription?.cancel();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (_) {}
    try {
      _youtube.close();
    } catch (_) {}
  }

  Future<bool> _loadSource(String videoId, Duration position) async {
    // Try twice: a stream URL can expire between resolution and loading.
    for (var attempt = 0; attempt < 2; attempt++) {
      final url = await _resolveAudioUrl(videoId);
      if (url == null) continue;
      try {
        await _player.setUrl(url, initialPosition: _clampDuration(position));
        _hasSource = true;
        _loadedVideoId = videoId;
        return true;
      } catch (error) {
        debugPrint(
          'BackgroundAudioService stream load failed (attempt ${attempt + 1}): $error',
        );
        _hasSource = false;
        _loadedVideoId = null;
      }
    }
    return false;
  }

  Future<String?> _resolveAudioUrl(String videoId) async {
    try {
      final manifest = await _youtube.videos.streamsClient.getManifest(videoId);
      final audio = manifest.audioOnly.withHighestBitrate();
      return audio.url.toString();
    } catch (error) {
      debugPrint('BackgroundAudioService stream resolve failed: $error');
      return null;
    }
  }

  void _handlePlayerError(PlayerException error) {
    debugPrint('BackgroundAudioService player error: $error');
    final videoId = _videoId;
    if (_disposed || videoId == null || videoId.isEmpty || !_hasSource) {
      return;
    }
    unawaited(_recoverFromError(videoId));
  }

  Future<void> _recoverFromError(String videoId) async {
    if (_recovering || _disposed) return;
    _recovering = true;
    final token = ++_operationToken;
    final resumePosition = position;
    final wasPlaying = isPlaying;
    try {
      // Expired URLs need a fresh manifest resolution.
      _hasSource = false;
      _loadedVideoId = null;
      final loaded = await _loadSource(videoId, resumePosition);
      if (!loaded || token != _operationToken) return;
      if (wasPlaying) {
        _startPositionSync();
        await _player.play();
      } else {
        await _player.pause();
      }
    } catch (error) {
      debugPrint('BackgroundAudioService recovery failed: $error');
    } finally {
      _recovering = false;
    }
  }

  Future<void> _handleCompleted() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    try {
      await _persistPosition(force: true);
      await _player.pause();
    } catch (_) {
      // Completion handling must never crash the app.
    }
    final videoId = _videoId;
    if (videoId == null || videoId.isEmpty) return;
    try {
      await PipService.instance.setPlaying(
        false,
        videoId: videoId,
        title: _title,
        artist: _artist,
        positionMs: _lastPosition.inMilliseconds,
      );
    } catch (_) {
      // Media controls may already be released.
    }
  }

  Future<void> _safePause() async {
    try {
      await _player.pause();
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  void _startPositionSync() {
    _positionTimer?.cancel();
    _positionTimer = Timer.periodic(_syncInterval, (_) {
      unawaited(_persistPosition(force: true));
    });
  }

  void _stopPositionSync() {
    _positionTimer?.cancel();
    _positionTimer = null;
  }

  Future<void> _persistPosition({bool force = false}) async {
    if (_disposed) return;
    if (_hasSource) {
      try {
        _lastPosition = _clampDuration(_player.position);
      } catch (_) {
        // Keep the cached position.
      }
    }
    if (!force && !_hasSource) return;

    final positionMs = _lastPosition.inMilliseconds.clamp(0, 1 << 62).toInt();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(lastPositionMsKey, positionMs);
    } catch (error) {
      debugPrint('BackgroundAudioService position persistence failed: $error');
    }

    final videoId = _videoId;
    if (videoId == null || videoId.isEmpty) return;
    try {
      // Keeps the Android media service's SharedPreferences in sync so
      // control-center Play resumes from the native audio position.
      await PipService.instance.saveAudioPosition(positionMs);
    } catch (_) {
      // Platform channel may be unavailable during teardown.
    }
  }

  Duration _clampDuration(Duration value) {
    if (value.isNegative) return Duration.zero;
    return value;
  }
}
