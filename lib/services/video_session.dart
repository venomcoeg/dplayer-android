import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';

import '../models/video_model.dart';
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
  }
  static final VideoSession instance = VideoSession._();

  final _history = HistoryService();
  final _pip = PipService.instance;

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
        _pendingInitialPositionMs > 0) {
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
    if (isActive) {
      play();
      return;
    }

    final videoId = state?['lastVideoId']?.toString() ?? '';
    if (videoId.isEmpty) return;
    final title = state?['lastTitle']?.toString().trim();
    final artist = state?['lastArtist']?.toString().trim();
    final rawPosition = state?['lastPositionMs'];
    final positionMs = rawPosition is num
        ? rawPosition.toInt().clamp(0, 1 << 62).toInt()
        : int.tryParse(rawPosition?.toString() ?? '') ?? 0;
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
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isReady) {
      controller.playVideo();
      return;
    }
    _playWhenReady(controller);
  }

  void pause() => _controller?.pauseVideo();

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
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (_pip.isInPip.value) {
          // Do NOT call pauseVideo() while the activity is in PiP mode.
          resumePlaybackIfNeeded();
          return;
        }
        _wasPlayingBeforeLifecycle = isPlaying;
        break;
      case AppLifecycleState.resumed:
        if (_pip.isInPip.value || _wasPlayingBeforeLifecycle) {
          resumePlaybackIfNeeded();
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
