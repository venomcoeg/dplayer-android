import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';

import '../models/video_model.dart';
import 'background_audio_service.dart';
import 'history_service.dart';
import 'pip_service.dart';

/// Keeps a single YouTube player alive across the app.
///
/// Because the player widget never leaves the tree, pressing back can shrink
/// it into the in-app mini player without interrupting playback.
class VideoSession extends ChangeNotifier {
  VideoSession._() {
    // Native PiP and system media actions are routed through PipService.
    _pip.onPlaybackToggle = togglePlayback;
    _pip.onPlaybackPlay = resumeFromMediaControl;
    _pip.onPlaybackPause = pause;
    _pip.onPlaybackNext = next;
    _pip.onPlaybackPrevious = previous;
    _pip.onPlaybackStop = close;
    _pip.onRemotePlay = _handleRemotePlay;
    _pip.onRemotePause = _handleRemotePause;
    _pip.onRemoteStop = _handleRemoteStop;
    _pip.onRemoteNext = next;
    _pip.onRemotePrevious = previous;
  }
  static final VideoSession instance = VideoSession._();

  final _history = HistoryService();
  final _pip = PipService.instance;
  final _backgroundAudio = BackgroundAudioService.instance;

  VideoModel? _video;
  YoutubePlayerController? _controller;
  StreamSubscription<YoutubePlayerValue>? _readySubscription;
  StreamSubscription<YoutubePlayerValue>? _playbackSubscription;
  Timer? _positionTimer;
  int _pendingInitialPositionMs = 0;
  List<VideoModel> _queue = const [];
  int _index = 0;
  bool _expanded = false;
  bool _wasPlayingBeforeLifecycle = false;
  bool _usingBackgroundAudio = false;
  bool _isAppInBackground = false;
  int _handoffGeneration = 0;

  VideoModel? get video => _video;
  YoutubePlayerController? get controller => _controller;
  List<VideoModel> get queue => _queue;
  int get index => _index;
  bool get expanded => _expanded;
  bool get isActive => _video != null && _controller != null;

  /// True only when a video is loaded and actually playing (not paused).
  bool get isPlaying => _controller?.value.playerState == PlayerState.playing;
  bool get hasPlayingVideo => isActive && isPlaying;

  /// Opens [video]; [queue] is the playlist used by next/previous.
  void open(
    VideoModel video, {
    List<VideoModel>? queue,
    int startAtMs = 0,
  }) {
    if (queue != null) _queue = queue;

    if (_usingBackgroundAudio) {
      _handoffGeneration++;
      _usingBackgroundAudio = false;
      unawaited(_backgroundAudio.stop());
    }

    if (_video?.id == video.id && _controller != null) {
      _expanded = true;
      play();
      notifyListeners();
      return;
    }

    _cancelReadySubscription();
    _cancelPlaybackSubscription();
    _positionTimer?.cancel();
    _positionTimer = null;
    _controller?.close();
    _video = video;
    _pendingInitialPositionMs = startAtMs < 0 ? 0 : startAtMs;
    _index = _queue.indexWhere((v) => v.id == video.id);
    if (_index < 0) _index = 0;
    final controller = YoutubePlayerController.fromVideoId(
      videoId: video.id,
      autoPlay: true,
      params: const YoutubePlayerParams(
        mute: false,
        enableCaption: false,
        strictRelatedVideos: true,
        showControls: true,
        showFullscreenButton: true,
        interfaceLanguage: 'id',
        color: ProgressBarColor.white,
      ),
    );
    _controller = controller;
    _bindPlaybackStream(controller);
    _pip.syncPlaying(
      false,
      videoId: video.id,
      title: video.title,
      artist: video.channelName,
      positionMs: _pendingInitialPositionMs,
    );
    _startPositionPersistence(controller);
    _playWhenReady(controller);
    _expanded = true;
    _history.addToHistory(video);
    notifyListeners();
  }

  /// Mirrors playback state and current title to Android media controls.
  void _bindPlaybackStream(YoutubePlayerController controller) {
    _cancelPlaybackSubscription();
    var previousPlaying = false;
    _playbackSubscription = controller.stream.listen((value) {
      if (!identical(_controller, controller)) return;
      final playing = value.playerState == PlayerState.playing;
      // While native background audio owns playback the WebView is paused on
      // purpose; don't overwrite the media session/notification with that.
      if (_usingBackgroundAudio) return;
      final video = _video;
      if (video != null) {
        _pip.setPlaying(
          playing,
          videoId: video.id,
          title: video.title,
          artist: video.channelName,
        );
      }
      if (previousPlaying && !playing) _persistCurrentPosition(controller);
      previousPlaying = playing;
      if (playing) _wasPlayingBeforeLifecycle = false;
    });
  }

  void _startPositionPersistence(YoutubePlayerController controller) {
    _positionTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _persistCurrentPosition(controller);
    });
  }

  void _persistCurrentPosition(YoutubePlayerController controller) {
    final video = _video;
    if (video == null ||
        !identical(_controller, controller) ||
        !controller.value.isReady ||
        _pendingInitialPositionMs > 0 ||
        _usingBackgroundAudio) {
      return;
    }
    final positionMs = (controller.currentTime * 1000).round().clamp(0, 1 << 62).toInt();
    unawaited(
      _pip.savePlaybackState(
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: positionMs,
      ),
    );
  }

  Future<void> resumeFromMediaControl(Map<String, dynamic>? state) async {
    // Control-center Play while the app is in the background must resume the
    // native audio player directly, without reopening/bringing back WebView.
    // PiP keeps the WebView player alive, so never hand off to background audio
    // while the PiP window is visible.
    if (_usingBackgroundAudio ||
        (_isAppInBackground && !_pip.isInPip.value)) {
      await _resumeBackgroundFromMediaControl(state);
      return;
    }
    if (isActive) {
      play();
      return;
    }

    final videoId = state?['lastVideoId']?.toString().trim() ?? '';
    if (videoId.isEmpty) return;
    final title = state?['lastTitle']?.toString().trim();
    final artist = state?['lastArtist']?.toString().trim();
    final positionMs = _statePositionMs(state);
    final video = VideoModel(
      id: videoId,
      title: title == null || title.isEmpty ? 'Video terakhir' : title,
      channelName: artist == null || artist.isEmpty ? 'Background Play' : artist,
      thumbnail: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      viewCount: '',
      publishedAt: '',
      duration: '',
    );
    open(video, queue: [video], startAtMs: positionMs);
  }

  int _statePositionMs(Map<String, dynamic>? state) {
    final rawPosition = state?['lastPositionMs'];
    if (rawPosition is num) {
      return rawPosition.toInt().clamp(0, 1 << 62).toInt();
    }
    return int.tryParse(rawPosition?.toString() ?? '')?.clamp(0, 1 << 62).toInt() ?? 0;
  }

  Future<void> _resumeBackgroundFromMediaControl(
    Map<String, dynamic>? state,
  ) async {
    final video = _video;
    final videoId =
        state?['lastVideoId']?.toString().trim().isNotEmpty == true
            ? state!['lastVideoId'].toString().trim()
            : (video?.id ?? _backgroundAudio.currentVideoId ?? '');
    if (videoId.isEmpty) return;

    final rawTitle = state?['lastTitle']?.toString().trim();
    final rawArtist = state?['lastArtist']?.toString().trim();
    final title = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (video?.title ?? 'dPlayer');
    final artist = (rawArtist != null && rawArtist.isNotEmpty)
        ? rawArtist
        : (video?.channelName ?? 'Background Play');
    final position = state != null && state.containsKey('lastPositionMs')
        ? _statePositionMs(state)
        : _backgroundAudio.position.inMilliseconds;

    final generation = ++_handoffGeneration;
    _usingBackgroundAudio = true;
    final started = await _backgroundAudio.play(
      videoId: videoId,
      position: Duration(milliseconds: position),
      title: title,
      artist: artist,
    );
    if (generation != _handoffGeneration) return;
    if (!started) {
      _usingBackgroundAudio = false;
    }
    await _pip.setPlaying(
      started,
      videoId: videoId,
      title: title,
      artist: artist,
      positionMs: position,
    );
  }

  Future<void> _handleRemotePlay(Map<String, dynamic>? state) async {
    final lastVideoId = state?['lastVideoId']?.toString().trim() ?? '';
    debugPrint(
      '[BG_AUDIO] REMOTE_PLAY received from native channel '
      'lastVideoId=$lastVideoId background=$_isAppInBackground '
      'usingBackgroundAudio=$_usingBackgroundAudio '
      'backgroundAudioActive=${_backgroundAudio.isActive} '
      'hasWebViewVideo=${isActive}',
    );
    final inPip = _pip.isInPip.value;
    if (!_usingBackgroundAudio &&
        !_backgroundAudio.isActive &&
        (!_isAppInBackground || inPip) &&
        isActive) {
      await resumeFromMediaControl(state);
      return;
    }
    await _playBackgroundFromRemote(state);
  }

  Future<void> _playBackgroundFromRemote(Map<String, dynamic>? state) async {
    final video = _video;
    final rawVideoId = state?['lastVideoId']?.toString().trim() ?? '';
    final videoId = rawVideoId.isNotEmpty
        ? rawVideoId
        : (video?.id ?? _backgroundAudio.currentVideoId ?? '').trim();
    if (videoId.isEmpty) {
      debugPrint('[BG_AUDIO] REMOTE_PLAY ignored reason=noVideoId');
      await _backgroundAudio.handleRemotePlay();
      return;
    }

    final rawTitle = state?['lastTitle']?.toString().trim() ?? '';
    final rawArtist = state?['lastArtist']?.toString().trim() ?? '';
    final title = rawTitle.isNotEmpty ? rawTitle : (video?.title ?? 'dPlayer');
    final artist = rawArtist.isNotEmpty
        ? rawArtist
        : (video?.channelName ?? 'Background Play');
    final position = state != null && state.containsKey('lastPositionMs')
        ? _statePositionMs(state)
        : _backgroundAudio.position.inMilliseconds;

    final generation = ++_handoffGeneration;
    _usingBackgroundAudio = true;
    debugPrint(
      '[BG_AUDIO] REMOTE_PLAY delegate BackgroundAudioService '
      'videoId=$videoId positionMs=$position title="$title"',
    );
    final started = await _backgroundAudio.handleRemotePlay(
      videoId: videoId,
      position: Duration(milliseconds: position),
      title: title,
      artist: artist,
    );
    if (generation != _handoffGeneration) return;
    if (started) {
      await _pip.setPlaying(
        true,
        videoId: videoId,
        title: title,
        artist: artist,
        positionMs: position,
      );
    } else {
      debugPrint(
        '[BG_AUDIO] REMOTE_PLAY failed videoId=$videoId',
      );
      _usingBackgroundAudio = false;
      await _pip.setPlaying(
        false,
        videoId: videoId,
        title: title,
        artist: artist,
        positionMs: position,
      );
    }
  }

  Future<void> _handleRemotePause(Map<String, dynamic>? state) async {
    debugPrint(
      '[BG_AUDIO] REMOTE_PAUSE received from native channel '
      'background=$_isAppInBackground usingBackgroundAudio=$_usingBackgroundAudio '
      'backgroundAudioActive=${_backgroundAudio.isActive}',
    );
    if (_usingBackgroundAudio || _backgroundAudio.isActive) {
      await _backgroundAudio.handleRemotePause();
      final video = _video;
      final rawVideoId = state?['lastVideoId']?.toString().trim() ?? '';
      final videoId = rawVideoId.isNotEmpty
          ? rawVideoId
          : (video?.id ?? _backgroundAudio.currentVideoId ?? '').trim();
      final rawTitle = state?['lastTitle']?.toString().trim() ?? '';
      final rawArtist = state?['lastArtist']?.toString().trim() ?? '';
      await _pip.setPlaying(
        false,
        videoId: videoId.isEmpty ? null : videoId,
        title: rawTitle.isNotEmpty ? rawTitle : video?.title,
        artist: rawArtist.isNotEmpty ? rawArtist : video?.channelName,
        positionMs: _backgroundAudio.position.inMilliseconds,
      );
      return;
    }
    pause();
  }

  Future<void> _handleRemoteStop(Map<String, dynamic>? state) async {
    debugPrint(
      '[BG_AUDIO] REMOTE_STOP received from native channel '
      'background=$_isAppInBackground usingBackgroundAudio=$_usingBackgroundAudio '
      'backgroundAudioActive=${_backgroundAudio.isActive}',
    );
    if (_usingBackgroundAudio || _backgroundAudio.isActive) {
      _usingBackgroundAudio = false;
      await _backgroundAudio.handleRemoteStop();
    }
    close();
  }

  void _restoreWebViewAudio(YoutubePlayerController? controller) {
    if (controller == null) return;
    try {
      controller.unMute();
    } catch (_) {
      // WebView may already be closing.
    }
  }

  /// Hands playback from the WebView to native audio when the app goes to the
  /// background / screen turns off (but not while entering PiP).
  Future<void> _enterBackgroundAudio() async {
    if (_usingBackgroundAudio) {
      debugPrint('[BG_AUDIO] HANDOFF_SKIP reason=alreadyUsingBackgroundAudio');
      return;
    }
    final video = _video;
    final controller = _controller;
    if (video == null || controller == null) {
      debugPrint('[BG_AUDIO] HANDOFF_SKIP reason=noActiveVideo');
      return;
    }
    if (_pip.isInPip.value || _pip.isEnteringPip) {
      debugPrint(
        '[BG_AUDIO] HANDOFF_SKIP reason=pipTransition '
        'inPip=${_pip.isInPip.value} isEnteringPip=${_pip.isEnteringPip}',
      );
      return;
    }
    if (!isPlaying && !_wasPlayingBeforeLifecycle) {
      debugPrint('[BG_AUDIO] HANDOFF_SKIP reason=notPlaying');
      return;
    }

    final positionMs =
        (controller.currentTime * 1000).round().clamp(0, 1 << 62).toInt();
    final generation = ++_handoffGeneration;
    _usingBackgroundAudio = true;
    _wasPlayingBeforeLifecycle = true;
    debugPrint(
      '[BG_AUDIO] HANDOFF_START videoId=${video.id} '
      'positionMs=$positionMs isEnteringPip=${_pip.isEnteringPip}',
    );

    try {
      // Start the native foreground MediaPlaybackService FIRST, before
      // BackgroundAudioService.play() calls getManifest(), so the foreground
      // notification is already showing "BG: Resolving..." while the stream
      // URL is being resolved.
      final nativeStarted = await _pip.startBackgroundPlaybackService(
        playing: true,
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: positionMs,
        status: 'BG: Resolving...',
      );
      debugPrint(
        '[BG_AUDIO] NATIVE_SERVICE_START_REQUESTED ok=$nativeStarted '
        'videoId=${video.id} status="BG: Resolving..."',
      );
      if (generation != _handoffGeneration) {
        debugPrint('[BG_AUDIO] HANDOFF_CANCELLED stage=afterNativeStart');
        return;
      }

      // Persist the exact WebView position before pausing it.
      await _pip.savePlaybackState(
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: positionMs,
      );
      if (generation != _handoffGeneration) {
        debugPrint('[BG_AUDIO] HANDOFF_CANCELLED stage=afterSavePosition');
        return;
      }

      // Pause and mute the WebView so it releases audio focus and can never
      // double-play or mute the native just_audio stream in the background.
      try {
        controller.pauseVideo();
        controller.mute();
        debugPrint(
          '[BG_AUDIO] WEBVIEW_PAUSED_MUTED videoId=${video.id} '
          'isMuted=${controller.value.isMuted}',
        );
      } catch (_) {
        // WebView may already be paused/closing.
      }

      final started = await _backgroundAudio.play(
        videoId: video.id,
        position: Duration(milliseconds: positionMs),
        title: video.title,
        artist: video.channelName,
      );
      if (generation != _handoffGeneration) {
        debugPrint('[BG_AUDIO] HANDOFF_CANCELLED stage=afterPlay');
        return;
      }
      if (started) {
        debugPrint('[BG_AUDIO] HANDOFF_OK videoId=${video.id}');
        await _pip.setPlaying(
          true,
          videoId: video.id,
          title: video.title,
          artist: video.channelName,
          positionMs: positionMs,
        );
      } else {
        debugPrint(
          '[BG_AUDIO] HANDOFF_FAILED videoId=${video.id} '
          'reason=backgroundAudioPlayReturnedFalse',
        );
        _usingBackgroundAudio = false;
        _restoreWebViewAudio(controller);
        await _pip.setPlaying(
          false,
          videoId: video.id,
          title: video.title,
          artist: video.channelName,
          positionMs: positionMs,
        );
      }
    } catch (error) {
      debugPrint('[BG_AUDIO] BG_ERROR: handoff failed: $error');
      if (generation == _handoffGeneration) {
        _usingBackgroundAudio = false;
        _restoreWebViewAudio(controller);
      }
    }
  }

  /// Moves playback from native audio back into the WebView when the app
  /// returns to the foreground.
  Future<void> _restoreFromBackgroundAudio() async {
    if (!_usingBackgroundAudio && !_backgroundAudio.isActive) return;
    final generation = ++_handoffGeneration;
    final wasPlaying = _backgroundAudio.isPlaying;
    final position = _backgroundAudio.position;
    final video = _video;
    final controller = _controller;

    await _backgroundAudio.stop();
    if (generation != _handoffGeneration) return;
    _usingBackgroundAudio = false;
    _wasPlayingBeforeLifecycle = false;
    if (video == null || controller == null) return;

    final positionMs = position.inMilliseconds.clamp(0, 1 << 62).toInt();
    _restoreWebViewAudio(controller);
    try {
      await _pip.savePlaybackState(
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: positionMs,
      );
    } catch (_) {
      // Continue restoring WebView even if persistence fails.
    }
    if (generation != _handoffGeneration) return;

    if (controller.value.isReady) {
      controller.seekTo(
        seconds: positionMs / 1000,
        allowSeekAhead: true,
      );
      if (wasPlaying) {
        controller.playVideo();
      } else {
        controller.pauseVideo();
      }
    } else if (wasPlaying) {
      _pendingInitialPositionMs = positionMs;
      _playWhenReady(controller);
    } else {
      _pendingInitialPositionMs = positionMs;
    }

    await _pip.setPlaying(
      wasPlaying,
      videoId: video.id,
      title: video.title,
      artist: video.channelName,
      positionMs: positionMs,
    );
  }

  void _playWhenReady(YoutubePlayerController controller) {
    if (controller.value.isReady) {
      _beginPlayback(controller);
      return;
    }

    _cancelReadySubscription();
    _readySubscription = controller.stream.listen((value) {
      if (!value.isReady || !identical(_controller, controller)) return;
      _cancelReadySubscription();
      _beginPlayback(controller);
    });
  }

  void _beginPlayback(YoutubePlayerController controller) {
    final startAtMs = _pendingInitialPositionMs;
    _pendingInitialPositionMs = 0;
    if (startAtMs > 0) {
      controller.seekTo(
        seconds: startAtMs / 1000,
        allowSeekAhead: true,
      );
    }
    controller.playVideo();
  }

  void _cancelReadySubscription() {
    final subscription = _readySubscription;
    _readySubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _cancelPlaybackSubscription() {
    final subscription = _playbackSubscription;
    _playbackSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  /// Starts/resumes playback; waits for the player to be ready if needed.
  void play() {
    if (_usingBackgroundAudio) {
      unawaited(_resumeBackgroundAudio());
      return;
    }
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isReady) {
      controller.playVideo();
      return;
    }
    _playWhenReady(controller);
  }

  void pause() {
    if (_usingBackgroundAudio) {
      unawaited(_pauseBackgroundAudio());
      return;
    }
    _controller?.pauseVideo();
  }

  Future<void> _resumeBackgroundAudio() async {
    final video = _video;
    final started = await _backgroundAudio.play(
      title: video?.title,
      artist: video?.channelName,
    );
    if (video != null) {
      await _pip.setPlaying(
        started,
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: _backgroundAudio.position.inMilliseconds,
      );
    }
  }

  Future<void> _pauseBackgroundAudio() async {
    await _backgroundAudio.pause();
    final video = _video;
    if (video != null) {
      await _pip.setPlaying(
        false,
        videoId: video.id,
        title: video.title,
        artist: video.channelName,
        positionMs: _backgroundAudio.position.inMilliseconds,
      );
    }
  }

  /// Entry point for the native PiP Play/Pause RemoteAction.
  void togglePlayback() {
    if (isPlaying) {
      pause();
    } else {
      play();
    }
  }

  /// In PiP never pauses playback; resumes it if it was playing before the
  /// lifecycle/PiP transition briefly paused the WebView.
  void resumePlaybackIfNeeded() {
    if (_wasPlayingBeforeLifecycle || isPlaying) {
      play();
      _wasPlayingBeforeLifecycle = false;
    }
  }

  /// Handles activity lifecycle events reported by PlayerOverlay.
  void handleAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        if (_pip.isInPip.value) {
          // Do NOT call pauseVideo() while the activity is in PiP mode.
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_INACTIVE reason=inPip delivery=resumePlayback',
          );
          resumePlaybackIfNeeded();
          return;
        }
        _wasPlayingBeforeLifecycle = isPlaying;
        debugPrint(
          '[BG_AUDIO] LIFECYCLE_INACTIVE isPlaying=$isPlaying '
          'isEnteringPip=${_pip.isEnteringPip}',
        );
        break;
      case AppLifecycleState.paused:
        _isAppInBackground = true;
        final logVideo = _video;
        final logController = _controller;
        final logPositionMs = logController == null
            ? 0
            : (logController.currentTime * 1000)
                .round()
                .clamp(0, 1 << 62)
                .toInt();
        final playingNow = isPlaying;
        final inPip = _pip.isInPip.value;
        final enteringPip = _pip.isEnteringPip;
        debugPrint(
          '[BG_AUDIO] LIFECYCLE_PAUSED isPlaying=$playingNow '
          'isEnteringPip=$enteringPip inPip=$inPip '
          'lastVideoId=${logVideo?.id ?? _backgroundAudio.currentVideoId ?? ''} '
          'lastPositionMs=$logPositionMs',
        );
        if (inPip) {
          // Do NOT switch to native audio while in PiP mode.
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_PAUSED skip background audio reason=inPip',
          );
          resumePlaybackIfNeeded();
          return;
        }
        if (enteringPip) {
          // Back 2x / explicit PiP transition: keep WebView playback for PiP.
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_PAUSED skip background audio '
            'reason=enteringPip',
          );
          if (playingNow) _wasPlayingBeforeLifecycle = true;
          return;
        }
        if (playingNow || _wasPlayingBeforeLifecycle) {
          _wasPlayingBeforeLifecycle = true;
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_PAUSED handoff -> native background audio',
          );
          unawaited(_enterBackgroundAudio());
        } else {
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_PAUSED skip background audio '
            'reason=notPlaying',
          );
          _wasPlayingBeforeLifecycle = false;
        }
        break;
      case AppLifecycleState.hidden:
        // `hidden` is synthesized both when leaving and returning to the app.
        // Handoff happens on `paused`; never toggle playback from here.
        if (_pip.isInPip.value) {
          resumePlaybackIfNeeded();
        }
        break;
      case AppLifecycleState.resumed:
        _isAppInBackground = false;
        if (_usingBackgroundAudio || _backgroundAudio.isActive) {
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_RESUMED restore WebView from native audio',
          );
          _wasPlayingBeforeLifecycle = false;
          unawaited(_restoreFromBackgroundAudio());
          return;
        }
        if (_pip.isInPip.value || _wasPlayingBeforeLifecycle) {
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_RESUMED resume WebView playback '
            'inPip=${_pip.isInPip.value} '
            'wasPlaying=${_wasPlayingBeforeLifecycle}',
          );
          resumePlaybackIfNeeded();
        } else {
          debugPrint(
            '[BG_AUDIO] LIFECYCLE_RESUMED no background handoff active',
          );
        }
        _wasPlayingBeforeLifecycle = false;
        break;
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Back from the full player: keep playing in the mini player.
  void minimize() {
    if (!_expanded) return;
    _expanded = false;
    notifyListeners();
  }

  void expand() {
    if (_expanded || !isActive) return;
    _expanded = true;
    notifyListeners();
  }

  void close() {
    _cancelReadySubscription();
    _cancelPlaybackSubscription();
    _positionTimer?.cancel();
    _positionTimer = null;
    _pendingInitialPositionMs = 0;
    _handoffGeneration++;
    _usingBackgroundAudio = false;
    unawaited(_backgroundAudio.stop());
    _controller?.close();
    _controller = null;
    _video = null;
    _expanded = false;
    _wasPlayingBeforeLifecycle = false;
    _pip.setAllowed(false);
    _pip.syncPlaying(false);
    notifyListeners();
  }

  void next() {
    if (_queue.isEmpty) return;
    _index = (_index + 1) % _queue.length;
    open(_queue[_index], queue: _queue);
  }

  void previous() {
    if (_queue.isEmpty) return;
    _index = (_index - 1 + _queue.length) % _queue.length;
    open(_queue[_index], queue: _queue);
  }
}
