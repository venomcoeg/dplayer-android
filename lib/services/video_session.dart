import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';

import '../models/video_model.dart';
import 'history_service.dart';

/// Keeps a single YouTube player alive across the app.
///
/// Because the player widget never leaves the tree, pressing back can shrink
/// it into the in-app mini player without interrupting playback.
class VideoSession extends ChangeNotifier {
  VideoSession._();
  static final VideoSession instance = VideoSession._();

  final _history = HistoryService();

  VideoModel? _video;
  YoutubePlayerController? _controller;
  StreamSubscription<YoutubePlayerValue>? _controllerSubscription;
  List<VideoModel> _queue = const [];
  int _index = 0;
  bool _expanded = false;

  VideoModel? get video => _video;
  YoutubePlayerController? get controller => _controller;
  List<VideoModel> get queue => _queue;
  int get index => _index;
  bool get expanded => _expanded;
  bool get isActive => _video != null && _controller != null;

  /// Opens [video]; [queue] is the playlist used by next/previous.
  void open(VideoModel video, {List<VideoModel>? queue}) {
    if (queue != null) _queue = queue;

    if (_video?.id == video.id && _controller != null) {
      _expanded = true;
      _playWhenReady(_controller!);
      notifyListeners();
      return;
    }

    _cancelControllerSubscription();
    _controller?.close();
    _video = video;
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
    _playWhenReady(controller);
    _expanded = true;
    _history.addToHistory(video);
    notifyListeners();
  }

  void _playWhenReady(YoutubePlayerController controller) {
    if (controller.value.isReady) {
      controller.playVideo();
      return;
    }

    _cancelControllerSubscription();
    _controllerSubscription = controller.stream.listen((value) {
      if (!value.isReady || !identical(_controller, controller)) return;
      _cancelControllerSubscription();
      controller.playVideo();
    });
  }

  void _cancelControllerSubscription() {
    final subscription = _controllerSubscription;
    _controllerSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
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
    _cancelControllerSubscription();
    _controller?.close();
    _controller = null;
    _video = null;
    _expanded = false;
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
