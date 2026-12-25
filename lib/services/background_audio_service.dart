import 'dart:async';

import 'package:audio_session/audio_session.dart';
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
      debugPrint(
        '[BG_AUDIO] PROCESSING_STATE state=${state.name} '
        'playing=${_player.playing} volume=${_safeVolume()}',
      );
      if (state == ProcessingState.completed) {
        unawaited(_handleCompleted());
      }
    });
    _playerStateSubscription = _player.playerStateStream.listen(_onPlayerState);
    _positionSubscription = _player.positionStream.listen(_onPosition);
    _playbackEventSubscription = _player.playbackEventStream.listen(
      _onPlaybackEvent,
      onError: (Object error, StackTrace stackTrace) {
        debugPrint(
          '[BG_AUDIO] BG_ERROR: playbackEventStream error: '
          '${_formatError(error)}\n$stackTrace',
        );
      },
    );
    _errorSubscription = _player.errorStream.listen(_handlePlayerError);
  }

  static final BackgroundAudioService instance = BackgroundAudioService._();

  /// SharedPreferences key read by the Dart side (and used by tests).
  static const String lastPositionMsKey = 'lastPositionMs';

  static const Duration _syncInterval = Duration(seconds: 2);

  /// Standard headers for YouTube CDN streams. Some URLs reject ExoPlayer's
  /// default user agent with HTTP 403.
  static const Map<String, String> _streamHeaders = {
    'User-Agent':
        'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  /// Primary clients requested by the background-audio resolver. `ios` is
  /// intentionally kept as a fallback alongside Android clients because
  /// YouTube frequently blocks one client with 403 at a time.
  static final List<YoutubeApiClient> _primaryYtClients = [
    YoutubeApiClient.androidVr,
    YoutubeApiClient.ios,
    YoutubeApiClient.android,
  ];

  static final List<YoutubeApiClient> _fallbackYtClients = [
    YoutubeApiClient.androidSdkless,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.ios,
    YoutubeApiClient.tv,
  ];

  final YoutubeExplode _youtube = YoutubeExplode();
  final AudioPlayer _player = AudioPlayer(
    // Android MediaPlaybackService owns audio focus and wake lock.
    handleInterruptions: false,
    handleAudioSessionActivation: false,
    // Send YouTube CDN headers directly through ExoPlayer instead of the
    // cleartext localhost proxy used by just_audio by default.
    useProxyForRequestHeaders: false,
  );

  StreamSubscription<ProcessingState>? _processingSubscription;
  StreamSubscription<PlayerState>? _playerStateSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<PlaybackEvent>? _playbackEventSubscription;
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
  bool _audioSessionConfigured = false;
  bool _lastReportedPlaying = false;
  String _lastReportedProcessingState = '';
  String? _lastReportedError;
  String? _lastPlaybackError;
  DateTime _lastPositionLogAt = DateTime.fromMillisecondsSinceEpoch(0);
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
    _lastPlaybackError = null;
    final requestedPosition =
        _clampDuration(position ?? (_hasSource ? _player.position : _lastPosition));

    try {
      await _prepareForPlayback('play');
      if (token != _operationToken) return false;

      final sameSource = _hasSource && _loadedVideoId == targetVideoId;
      if (!sameSource) {
        final loaded = await _loadSource(
          targetVideoId,
          requestedPosition,
          token: token,
        );
        if (!loaded || token != _operationToken) {
          if (!loaded) _reportPlaybackState(force: true);
          return false;
        }
      } else if (position != null) {
        await _player.seek(requestedPosition);
        if (token != _operationToken) return false;
        _lastPosition = requestedPosition;
      }

      if (token != _operationToken) return false;
      _startPositionSync();
      _logPlaybackDiagnostics('before_play videoId=$targetVideoId');
      debugPrint(
        '[BG_AUDIO] PLAYER_PLAY_CALLED videoId=$targetVideoId '
        'positionMs=${requestedPosition.inMilliseconds}',
      );
      _notifyStatus('BG: Playing');
      // `just_audio`'s play() future completes only when playback pauses or
      // finishes, so do not await it here.
      _startPlayback(token);
      debugPrint('[BG_AUDIO] PLAYER_PLAY_OK videoId=$targetVideoId');
      _lastPosition = requestedPosition;
      await _persistPosition(force: true);
      _schedulePlaybackProbe(token);
      return true;
    } on PlayerException catch (error) {
      return _failPlay(error, token);
    } on PlayerInterruptedException catch (error) {
      return _failPlay(error, token);
    } catch (error) {
      return _failPlay(error, token);
    }
  }

  /// Explicitly configures the Android audio session/attributes and volume
  /// before every playback attempt. Native MediaPlaybackService owns focus,
  /// so just_audio only needs the music/media attributes and volume 1.0.
  Future<void> _prepareForPlayback(String reason) async {
    if (!_audioSessionConfigured) {
      try {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.music());
        await _player.setAndroidAudioAttributes(
          const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            usage: AndroidAudioUsage.media,
            flags: AndroidAudioFlags.none,
          ),
        );
        _audioSessionConfigured = true;
        debugPrint(
          '[BG_AUDIO] AUDIO_SESSION_CONFIGURED category=playback '
          'contentType=music usage=media gain=AUDIOFOCUS_GAIN',
        );
      } catch (error) {
        debugPrint(
          '[BG_AUDIO] BG_ERROR: audio session configure failed: '
          '${_formatError(error)}',
        );
      }
    }
    try {
      await _player.setVolume(1.0);
      debugPrint(
        '[BG_AUDIO] PLAYER_VOLUME_SET volume=${_safeVolume()} reason=$reason',
      );
    } catch (error) {
      debugPrint(
        '[BG_AUDIO] BG_ERROR: setVolume failed: ${_formatError(error)}',
      );
    }
  }

  void _startPlayback(int token) {
    unawaited(
      _player.play().then<void>((_) {
        debugPrint(
          '[BG_AUDIO] PLAYER_PLAY_FUTURE_DONE token=$token videoId=$_videoId',
        );
        if (_disposed || token != _operationToken) return;
        _reportPlaybackState(force: true);
      }).catchError((Object error, StackTrace stackTrace) {
        if (_disposed || token != _operationToken) return;
        _lastPlaybackError = _shortError(error);
        debugPrint(
          '[BG_AUDIO] BG_ERROR: play() failed: ${_formatError(error)}\n'
          '$stackTrace',
        );
        _notifyStatus('BG Error: ${_shortError(error)}');
        _stopPositionSync();
        _hasSource = false;
        _loadedVideoId = null;
        unawaited(_safePause());
        _reportPlaybackState(force: true);
      }),
    );
  }

  void _schedulePlaybackProbe(int token) {
    Timer(const Duration(seconds: 1), () {
      if (_disposed || token != _operationToken) return;
      _logPlaybackDiagnostics('probe_1s');
      _reportPlaybackState(force: true);
    });
  }

  /// Handles the native media notification / Control Center Play action.
  ///
  /// If a valid source is still loaded it reuses it immediately; otherwise it
  /// resolves the stream again for the last video and position, then plays.
  Future<bool> handleRemotePlay({
    String? videoId,
    Duration? position,
    String? title,
    String? artist,
  }) async {
    if (_disposed) return false;
    final targetId = (videoId ?? _videoId ?? _loadedVideoId)?.trim();
    final reuseSource = targetId != null &&
        targetId.isNotEmpty &&
        _hasSource &&
        _loadedVideoId == targetId &&
        _player.processingState != ProcessingState.idle &&
        _lastPlaybackError == null;
    debugPrint(
      '[BG_AUDIO] REMOTE_PLAY received from native '
      'videoId=${targetId ?? ''} '
      'positionMs=${position?.inMilliseconds} reuseSource=$reuseSource '
      'hasSource=$_hasSource loadedVideoId=${_loadedVideoId ?? ''} '
      'processingState=${_player.processingState.name} '
      'playing=${_player.playing} volume=${_safeVolume()}',
    );
    if (targetId == null || targetId.isEmpty) {
      debugPrint('[BG_AUDIO] BG_ERROR: remotePlay missing videoId');
      _notifyStatus('BG Error: No video');
      _reportPlaybackState(force: true);
      return false;
    }

    if (reuseSource) {
      debugPrint(
        '[BG_AUDIO] REMOTE_PLAY reuse_loaded_source videoId=$targetId',
      );
    } else {
      debugPrint(
        '[BG_AUDIO] REMOTE_PLAY resolve_or_recover videoId=$targetId '
        'positionMs=${(position ?? _lastPosition).inMilliseconds}',
      );
    }

    var targetPosition = position;
    if (targetPosition == null &&
        reuseSource &&
        _player.processingState == ProcessingState.completed) {
      targetPosition = Duration.zero;
    }
    _notifyStatus('BG: Playing');
    final started = await play(
      videoId: targetId,
      position: targetPosition ?? (reuseSource ? null : _lastPosition),
      title: title,
      artist: artist,
    );
    debugPrint(
      '[BG_AUDIO] REMOTE_PLAY result started=$started videoId=$targetId '
      'processingState=${_player.processingState.name} '
      'playing=${_player.playing} volume=${_safeVolume()}',
    );
    // Always report the player's real state after a remote play attempt:
    // unchanged deduped state (e.g. repeated Play while already playing)
    // must still confirm STATE_PLAYING for the freshly reset native state.
    _reportPlaybackState(force: true);
    return started;
  }

  /// Handles the native media notification / Control Center Pause action.
  Future<void> handleRemotePause() async {
    debugPrint(
      '[BG_AUDIO] REMOTE_PAUSE received from native '
      'playing=${_player.playing} '
      'processingState=${_player.processingState.name} '
      'volume=${_safeVolume()}',
    );
    await pause();
    _reportPlaybackState(force: true);
  }

  /// Handles the native media notification Stop action.
  Future<void> handleRemoteStop() async {
    debugPrint(
      '[BG_AUDIO] REMOTE_STOP received from native '
      'playing=${_player.playing} '
      'processingState=${_player.processingState.name}',
    );
    await stop();
    _reportPlaybackState(force: true);
  }

  /// Pauses native playback and saves the exact current position.
  Future<void> pause() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    _lastPlaybackError = null;
    try {
      await _persistPosition(force: true);
      await _player.pause();
      _notifyStatus('');
    } catch (error) {
      _lastPlaybackError = _shortError(error);
      debugPrint('[BG_AUDIO] BG_ERROR: pause failed: ${_formatError(error)}');
      _notifyStatus('BG Error: ${_shortError(error)}');
    } finally {
      _logPlaybackDiagnostics('after_pause');
      _reportPlaybackState(force: true);
    }
  }

  /// Stops native playback and releases the loaded stream.
  Future<void> stop() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    _lastPlaybackError = null;
    try {
      await _persistPosition(force: true);
      await _player.stop();
      _notifyStatus('');
    } catch (error) {
      debugPrint('[BG_AUDIO] BG_ERROR: stop failed: ${_formatError(error)}');
      _notifyStatus('BG Error: ${_shortError(error)}');
    } finally {
      _hasSource = false;
      _loadedVideoId = null;
      _reportPlaybackState(force: true);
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
      debugPrint('[BG_AUDIO] BG_ERROR: seek failed: ${_formatError(error)}');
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
      await _playerStateSubscription?.cancel();
    } catch (_) {}
    try {
      await _positionSubscription?.cancel();
    } catch (_) {}
    try {
      await _playbackEventSubscription?.cancel();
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

  Future<bool> _loadSource(
    String videoId,
    Duration position, {
    int? token,
  }) async {
    // Try twice: a stream URL can expire between resolution and loading.
    for (var attempt = 0; attempt < 2; attempt++) {
      if (token != null && token != _operationToken) return false;
      final resolved = await _resolveAudioUrl(videoId);
      if (resolved == null) {
        _lastPlaybackError ??= 'resolve failed';
        continue;
      }
      if (token != null && token != _operationToken) return false;
      try {
        debugPrint(
          '[BG_AUDIO] PLAYER_SET_URL_START container=${resolved.container} '
          'bitrate=${resolved.bitrate}',
        );
        await _player.setUrl(
          resolved.url,
          headers: _streamHeaders,
          initialPosition: _clampDuration(position),
        );
        if (token != null && token != _operationToken) return false;
        _hasSource = true;
        _loadedVideoId = videoId;
        _lastPlaybackError = null;
        debugPrint(
          '[BG_AUDIO] PLAYER_SET_URL_OK container=${resolved.container} '
          'bitrate=${resolved.bitrate} durationMs=${_safeDurationMs()}',
        );
        _notifyStatus('BG: Stream ready');
        return true;
      } on PlayerException catch (error) {
        _lastPlaybackError = _shortError(error);
        debugPrint(
          '[BG_AUDIO] BG_ERROR: setUrl PlayerException '
          '(attempt ${attempt + 1}): ${_formatError(error)}',
        );
        _notifyStatus('BG Error: ${_shortError(error)}');
        _hasSource = false;
        _loadedVideoId = null;
      } on PlayerInterruptedException catch (error) {
        _lastPlaybackError = _shortError(error);
        debugPrint(
          '[BG_AUDIO] BG_ERROR: setUrl interrupted '
          '(attempt ${attempt + 1}): ${_formatError(error)}',
        );
        _notifyStatus('BG Error: ${_shortError(error)}');
        _hasSource = false;
        _loadedVideoId = null;
      } catch (error) {
        _lastPlaybackError = _shortError(error);
        debugPrint(
          '[BG_AUDIO] BG_ERROR: setUrl failed '
          '(attempt ${attempt + 1}): ${_formatError(error)}',
        );
        _notifyStatus('BG Error: ${_shortError(error)}');
        _hasSource = false;
        _loadedVideoId = null;
      }
    }
    return false;
  }

  Future<({String url, String container, int bitrate})?> _resolveAudioUrl(
    String videoId,
  ) async {
    debugPrint('[BG_AUDIO] START_RESOLVE videoId=$videoId');
    _notifyStatus('BG: Resolving...');
    try {
      final manifest = await _fetchManifest(videoId);
      final audioStreams = manifest.audioOnly;
      if (audioStreams.isEmpty) {
        const message = 'audioOnly stream list is empty';
        debugPrint('[BG_AUDIO] BG_ERROR: $message videoId=$videoId');
        _notifyStatus('BG Error: No audio stream');
        return null;
      }

      final compatibleMp4 = audioStreams.where((stream) {
        final name = stream.container.name.toLowerCase();
        final isDefaultTrack =
            stream.audioTrack == null || stream.audioTrack!.audioIsDefault;
        return (name == 'mp4' || name == 'm4a') && isDefaultTrack;
      }).toList()
        ..sort((a, b) => b.bitrate.compareTo(a.bitrate));

      final selected = compatibleMp4.isNotEmpty
          ? compatibleMp4.first
          : audioStreams.withHighestBitrate();
      final url = selected.url.toString();
      debugPrint(
        '[BG_AUDIO] STREAM_URL_OK container=${selected.container.name} '
        'bitrate=${selected.bitrate.bitsPerSecond} url=$url',
      );
      return (
        url: url,
        container: selected.container.name,
        bitrate: selected.bitrate.bitsPerSecond,
      );
    } on YoutubeExplodeException catch (error) {
      debugPrint('[BG_AUDIO] BG_ERROR: resolve YoutubeExplodeException: ${_formatError(error)}');
      _notifyStatus('BG Error: ${_shortError(error)}');
      return null;
    } catch (error) {
      debugPrint('[BG_AUDIO] BG_ERROR: resolve failed: ${_formatError(error)}');
      _notifyStatus('BG Error: ${_shortError(error)}');
      return null;
    }
  }

  Future<StreamManifest> _fetchManifest(String videoId) async {
    try {
      debugPrint('[BG_AUDIO] GET_MANIFEST primaryClients=$_primaryYtClients');
      return await _youtube.videos.streamsClient.getManifest(
        videoId,
        ytClients: _primaryYtClients,
      );
    } catch (error) {
      debugPrint(
        '[BG_AUDIO] BG_ERROR: primary ytClients failed: ${_formatError(error)}',
      );
    }
    debugPrint('[BG_AUDIO] RETRY_FALLBACK_CLIENTS ytClients=$_fallbackYtClients');
    return _youtube.videos.streamsClient.getManifest(
      videoId,
      ytClients: _fallbackYtClients,
    );
  }

  void _handlePlayerError(PlayerException error) {
    _lastPlaybackError = _shortError(error);
    debugPrint(
      '[BG_AUDIO] BG_ERROR: playerEvent: ${_formatError(error)}',
    );
    _notifyStatus('BG Error: ${_shortError(error)}');
    _reportPlaybackState(force: true);
    final videoId = _videoId;
    if (_disposed || videoId == null || videoId.isEmpty || !_hasSource) {
      return;
    }
    unawaited(_recoverFromError(videoId));
  }

  void _onPlayerState(PlayerState state) {
    final actuallyPlaying =
        state.playing && state.processingState == ProcessingState.ready;
    debugPrint(
      '[BG_AUDIO] PLAYER_STATE playing=${state.playing} '
      'processingState=${state.processingState.name} '
      'actuallyPlaying=$actuallyPlaying '
      'volume=${_safeVolume()} durationMs=${_safeDurationMs()} '
      'positionMs=${_safePositionMs()}',
    );
    if (actuallyPlaying) _lastPlaybackError = null;
    _reportPlaybackState();
  }

  void _onPosition(Duration position) {
    final now = DateTime.now();
    if (now.difference(_lastPositionLogAt) < const Duration(seconds: 1)) {
      return;
    }
    _lastPositionLogAt = now;
    debugPrint(
      '[BG_AUDIO] POSITION posMs=${position.inMilliseconds} '
      'durationMs=${_safeDurationMs()} '
      'playing=${_player.playing} '
      'processingState=${_player.processingState.name} '
      'volume=${_safeVolume()}',
    );
  }

  void _onPlaybackEvent(PlaybackEvent event) {
    if (event.errorCode != null ||
        (event.errorMessage != null && event.errorMessage!.isNotEmpty)) {
      debugPrint(
        '[BG_AUDIO] PLAYBACK_EVENT_ERROR code=${event.errorCode} '
        'message=${event.errorMessage} '
        'processingState=${event.processingState.name} '
        'playing=${_player.playing}',
      );
    }
  }

  void _reportPlaybackState({bool force = false}) {
    if (_disposed) return;
    final state = _player.playerState;
    final playing =
        state.playing && state.processingState == ProcessingState.ready;
    final processingState = state.processingState.name;
    final error = playing ? null : _lastPlaybackError;
    if (!force &&
        playing == _lastReportedPlaying &&
        processingState == _lastReportedProcessingState &&
        error == _lastReportedError) {
      return;
    }
    _lastReportedPlaying = playing;
    _lastReportedProcessingState = processingState;
    _lastReportedError = error;
    debugPrint(
      '[BG_AUDIO] REPORT_PLAYBACK_STATE playing=$playing '
      'processingState=$processingState error=${error ?? ''}',
    );
    unawaited(
      PipService.instance.reportBackgroundPlaybackState(
        playing: playing,
        processingState: processingState,
        positionMs: _safePositionMs(),
        error: error,
      ),
    );
  }

  void _logPlaybackDiagnostics(String tag) {
    debugPrint(
      '[BG_AUDIO] PLAYBACK_DIAGNOSTICS tag=$tag '
      'volume=${_safeVolume()} '
      'processingState=${_player.processingState.name} '
      'playing=${_player.playing} '
      'durationMs=${_safeDurationMs()} '
      'positionMs=${_safePositionMs()} '
      'hasSource=$_hasSource loadedVideoId=${_loadedVideoId ?? ''} '
      'androidAudioSessionId=${_safeAudioSessionId()}',
    );
  }

  double _safeVolume() {
    try {
      return _player.volume;
    } catch (_) {
      return -1;
    }
  }

  int _safeDurationMs() {
    try {
      return _player.duration?.inMilliseconds ?? -1;
    } catch (_) {
      return -1;
    }
  }

  int _safePositionMs() {
    try {
      return _player.position.inMilliseconds;
    } catch (_) {
      return -1;
    }
  }

  int? _safeAudioSessionId() {
    try {
      return _player.androidAudioSessionId;
    } catch (_) {
      return null;
    }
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
      debugPrint(
        '[BG_AUDIO] RECOVER_START videoId=$videoId '
        'positionMs=${resumePosition.inMilliseconds} wasPlaying=$wasPlaying',
      );
      final loaded = await _loadSource(
        videoId,
        resumePosition,
        token: token,
      );
      if (!loaded || token != _operationToken) return;
      if (wasPlaying) {
        _startPositionSync();
        _logPlaybackDiagnostics('recover_before_play videoId=$videoId');
        _notifyStatus('BG: Playing');
        debugPrint('[BG_AUDIO] PLAYER_PLAY_CALLED videoId=$videoId (recover)');
        _startPlayback(token);
        debugPrint('[BG_AUDIO] PLAYER_PLAY_OK videoId=$videoId (recover)');
        _lastPosition = resumePosition;
        await _persistPosition(force: true);
      } else {
        await _player.pause();
      }
    } catch (error) {
      _lastPlaybackError = _shortError(error);
      debugPrint(
        '[BG_AUDIO] BG_ERROR: recovery failed: ${_formatError(error)}',
      );
      _notifyStatus('BG Error: ${_shortError(error)}');
    } finally {
      _recovering = false;
      _reportPlaybackState(force: true);
    }
  }

  Future<bool> _failPlay(Object error, int token) async {
    if (token != _operationToken) {
      debugPrint('[BG_AUDIO] PLAY_CANCELLED token=$token current=$_operationToken');
      return false;
    }
    _lastPlaybackError = _shortError(error);
    debugPrint('[BG_AUDIO] BG_ERROR: play failed: ${_formatError(error)}');
    _notifyStatus('BG Error: ${_shortError(error)}');
    _stopPositionSync();
    _hasSource = false;
    _loadedVideoId = null;
    await _safePause();
    await _persistPosition(force: true);
    _reportPlaybackState(force: true);
    return false;
  }

  void _notifyStatus(String status) {
    debugPrint('[BG_AUDIO] STATUS=$status');
    unawaited(PipService.instance.updateBackgroundAudioStatus(status));
  }

  String _formatError(Object error) {
    if (error is PlayerException) {
      return 'PlayerException(code=${error.code}, message=${error.message})';
    }
    if (error is PlayerInterruptedException) {
      return 'PlayerInterruptedException(message=${error.message})';
    }
    return '${error.runtimeType}: $error';
  }

  String _shortError(Object error) {
    final text = error is PlayerException
        ? (error.message ?? error.toString())
        : error.toString();
    final statusMatch = RegExp(r'\b([45]\d{2})\b').firstMatch(text);
    if (statusMatch != null) return statusMatch.group(1)!;
    final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.isEmpty) return error.runtimeType.toString();
    if (singleLine.length <= 48) return singleLine;
    return '${singleLine.substring(0, 45)}...';
  }

  Future<void> _handleCompleted() async {
    if (_disposed) return;
    _operationToken++;
    _stopPositionSync();
    try {
      await _persistPosition(force: true);
      await _player.pause();
      _notifyStatus('');
    } catch (_) {
      // Completion handling must never crash the app.
    }
    _reportPlaybackState(force: true);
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
      debugPrint(
        '[BG_AUDIO] BG_ERROR: position persistence failed: '
        '${_formatError(error)}',
      );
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
