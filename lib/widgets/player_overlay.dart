import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';

import '../models/video_model.dart';
import '../services/auth_service.dart';
import '../services/pip_service.dart';
import '../services/video_session.dart';
import '../services/youtube_service.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// Hosts the single YouTube player of the app and lays it out either as the
/// full player page (sticky video on top + details/recommendations below) or
/// as the in-app mini player.
///
/// The player widget itself never leaves the tree, so shrinking it into the
/// mini player keeps the playback running.
class PlayerOverlay extends StatefulWidget {
  const PlayerOverlay({super.key});

  @override
  State<PlayerOverlay> createState() => _PlayerOverlayState();
}

class _PlayerOverlayState extends State<PlayerOverlay>
    with WidgetsBindingObserver {
  static const _system = MethodChannel('com.trexz.dplayer/system');

  final _session = VideoSession.instance;
  final _pipService = PipService.instance;
  final _ytService = YouTubeService();
  final _auth = AuthService();

  List<VideoModel> _related = const [];
  bool _relatedLoading = false;
  String? _relatedFor;

  bool _isLiked = false;
  bool _likeLoading = false;
  bool _subscribeLoading = false;
  String _selectedQuality = 'hd1080';

  final List<Map<String, String>> _qualities = [
    {'label': '1080p', 'value': 'hd1080'},
    {'label': '720p', 'value': 'hd720'},
    {'label': '480p', 'value': 'large'},
    {'label': '360p', 'value': 'medium'},
    {'label': '240p', 'value': 'small'},
    {'label': '144p', 'value': 'tiny'},
  ];

  // Gesture state (double-tap seek, vertical drag for volume/brightness).
  double _playerWidth = 0;
  Offset _doubleTapPosition = Offset.zero;
  double? _dragStartDy;
  bool _dragIsVolume = true;
  double _levelStart = 0.5;
  IconData? _hudIcon;
  String _hudText = '';
  Timer? _hudTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_onSession);
    _pipService.isInPip.addListener(_onPipChanged);
    _pipService.setAllowed(_session.isActive);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hudTimer?.cancel();
    _session.removeListener(_onSession);
    _pipService.isInPip.removeListener(_onPipChanged);
    super.dispose();
  }

  /// In PiP only the video is shown; the rest of the GUI is hidden.
  void _onPipChanged() {
    if (_pipService.isInPip.value) {
      // Keep playback alive through the PiP transition and sync the icon.
      _session.resumePlaybackIfNeeded();
      final video = _session.video;
      _pipService.syncPlaying(
        _session.isPlaying,
        videoId: video?.id,
        title: video?.title,
        artist: video?.channelName,
        positionMs: ((_session.controller?.currentTime ?? 0) * 1000).round(),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // While in PiP the Android activity can still report inactive/paused.
    // Never call pauseVideo() then; resume playback if it was playing.
    if (_pipService.isInPip.value &&
        (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _session.resumePlaybackIfNeeded();
      return;
    }
    _session.handleAppLifecycleState(state);
  }

  void _onSession() {
    if (!mounted) return;
    _pipService.setAllowed(_session.isActive);
    setState(() {});
    final video = _session.video;
    if (video != null && _session.expanded && video.id != _relatedFor) {
      _relatedFor = video.id;
      _isLiked = false;
      _loadRelated(video);
      if (_auth.isSignedIn) _checkLikeStatus(video);
    }
  }

  Future<void> _loadRelated(VideoModel video) async {
    setState(() => _relatedLoading = true);
    // Trending is already fetched for region ID (Indonesia).
    final videos = await _ytService.getTrending();
    if (!mounted || _relatedFor != video.id) return;
    setState(() {
      _related = videos.where((v) => v.id != video.id).toList();
      _relatedLoading = false;
    });
  }

  Future<void> _checkLikeStatus(VideoModel video) async {
    final liked = await _ytService.isVideoLiked(video.id);
    if (mounted) setState(() => _isLiked = liked);
  }

  Future<void> _toggleLike(VideoModel video) async {
    if (!_auth.isSignedIn) {
      _snack('Login dulu di tab Profil');
      return;
    }
    setState(() => _likeLoading = true);
    final ok = _isLiked
        ? await _ytService.unlikeVideo(video.id)
        : await _ytService.likeVideo(video.id);
    if (!mounted) return;
    setState(() {
      if (ok) _isLiked = !_isLiked;
      _likeLoading = false;
    });
  }

  Future<void> _subscribe(VideoModel video) async {
    if (!_auth.isSignedIn) {
      _snack('Login dulu di tab Profil');
      return;
    }
    setState(() => _subscribeLoading = true);
    final channelId = await _ytService.getChannelId(video.channelName);
    if (channelId != null) {
      await _ytService.subscribeChannel(channelId);
    }
    if (!mounted) return;
    setState(() => _subscribeLoading = false);
    _snack('Subscribe ke ${video.channelName}');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _enterPip() async {
    final ok = await _pipService.enterPip();
    if (!ok) _snack('PiP tidak didukung perangkat ini');
  }

  void _share(VideoModel video) {
    Clipboard.setData(ClipboardData(text: 'https://youtu.be/${video.id}'));
    _snack('Link video disalin');
  }

  void _showQualityPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => GlassPanel(
        radius: 20,
        blur: 24,
        margin: const EdgeInsets.all(6),
        color: const Color(0xE60A0A0A),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 3,
              decoration: BoxDecoration(
                color: const Color(0x33FFFFFF),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Pilih Kualitas',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            ..._qualities.map((q) {
              final active = _selectedQuality == q['value'];
              return ListTile(
                dense: true,
                leading: Icon(
                  Icons.hd_rounded,
                  color: active ? AppTheme.accent : AppTheme.textTertiary,
                ),
                title: Text(
                  q['label']!,
                  style: TextStyle(
                    color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
                    fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                trailing: active
                    ? const Icon(Icons.check_rounded, color: AppTheme.accent)
                    : null,
                onTap: () {
                  setState(() => _selectedQuality = q['value']!);
                  Navigator.pop(sheetContext);
                  _snack('Kualitas: ${q['label']}');
                },
              );
            }),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  // ── Gestures ────────────────────────────────────────────────
  void _handleDoubleTap() {
    final controller = _session.controller;
    if (controller == null) return;
    final forward = _doubleTapPosition.dx >= _playerWidth / 2;
    var target = controller.currentTime + (forward ? 10 : -10);
    if (target < 0) target = 0;
    if (controller.duration > 0 && target > controller.duration) {
      target = controller.duration;
    }
    controller.seekTo(seconds: target, allowSeekAhead: true);
    _showHud(
      forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
      forward ? '+10 detik' : '-10 detik',
    );
  }

  Future<void> _onVerticalDragStart(DragStartDetails details) async {
    _dragStartDy = details.localPosition.dy;
    _dragIsVolume = details.localPosition.dx >= _playerWidth / 2;
    if (_dragIsVolume) {
      final v = await _invokeSystem<double>('getVolume');
      _levelStart = (v ?? 50) / 100;
    } else {
      final b = await _invokeSystem<double>('getBrightness');
      _levelStart = (b != null && b >= 0) ? b : 0.5;
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    final start = _dragStartDy;
    if (start == null) return;
    final height = MediaQuery.sizeOf(context).height;
    final delta = (start - details.localPosition.dy) / (height * 0.6);
    final value = (_levelStart + delta).clamp(0.0, 1.0);
    final percent = '${(value * 100).round()}%';
    if (_dragIsVolume) {
      _invokeSystem<bool>('setVolume', {'volume': (value * 100).round()});
      _showHud(value > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded, percent);
    } else {
      _invokeSystem<bool>('setBrightness', {'brightness': value});
      _showHud(Icons.brightness_6_rounded, percent);
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    _dragStartDy = null;
  }

  Future<T?> _invokeSystem<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _system.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  void _showHud(IconData icon, String text) {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hudIcon = null);
    });
    setState(() {
      _hudIcon = icon;
      _hudText = text;
    });
  }

  // ── Build ──────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (!_session.isActive) return const SizedBox.shrink();

    final pip = _pipService.isInPip.value;
    final expanded = _session.expanded;
    final showFullPlayer = expanded || pip;
    final controller = _session.controller!;
    final video = _session.video!;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final navSpace = 58 + bottomInset;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        _playerWidth = width;
        final topInset = pip ? 0.0 : MediaQuery.paddingOf(context).top;
        // In PiP the player fills the whole (16:9) PiP window.
        final playerHeight = pip ? constraints.maxHeight : width * 9 / 16;
        const miniWidth = 148.0;
        const miniHeight = miniWidth * 9 / 16;
        final miniBottom = navSpace + 8;

        return Stack(
          children: [
            // Solid backdrop: on the full player only the video matters.
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !showFullPlayer,
                child: AnimatedOpacity(
                  opacity: showFullPlayer ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: const ColoredBox(color: AppTheme.background),
                ),
              ),
            ),

            // Details + recommendations under the sticky player.
            Positioned(
              top: topInset + playerHeight,
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !(expanded && !pip),
                child: Offstage(
                  offstage: !(expanded && !pip),
                  child: _buildDetails(video),
                ),
              ),
            ),

            // Mini player chrome (the video itself is painted on top).
            Positioned(
              left: 8,
              right: 8,
              bottom: miniBottom,
              child: IgnorePointer(
                ignoring: expanded || pip,
                child: Offstage(
                  offstage: expanded || pip,
                  child: _buildMiniBar(video, controller, miniHeight),
                ),
              ),
            ),

            // The player: stays mounted in both modes. It is always laid
            // out at full width (so the YouTube controls never overflow)
            // and is only scaled down into the mini player.
            Positioned(
              left: 0,
              right: 0,
              top: topInset,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                height: playerHeight,
                transformAlignment: Alignment.topLeft,
                transform: expanded || pip
                    ? Matrix4.identity()
                    : (Matrix4.identity()
                        ..translateByDouble(
                          8.0,
                          constraints.maxHeight -
                              miniBottom -
                              miniHeight -
                              topInset,
                          0,
                          1,
                        )
                        ..scaleByDouble(
                          miniWidth / width,
                          miniWidth / width,
                          1,
                          1,
                        )),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    expanded || pip ? 0 : 20,
                  ),
                  child: _buildPlayer(
                    controller,
                    expanded: expanded && !pip,
                    mini: !expanded && !pip,
                  ),
                ),
              ),
            ),

            // Back button over the video (top-left, Vanced style).
            if (expanded && !pip)
              Positioned(
                top: topInset + 2,
                left: 2,
                child: GlassPanel(
                  radius: 22,
                  color: const Color(0x33000000),
                  child: IconButton(
                    tooltip: 'Kecilkan pemutar',
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                    onPressed: _session.minimize,
                  ),
                ),
              ),

            // Volume / brightness / seek feedback.
            if (_hudIcon != null && !pip)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: GlassPanel(
                      radius: 14,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      color: const Color(0x66000000),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_hudIcon, color: Colors.white, size: 26),
                          const SizedBox(height: 6),
                          Text(
                            _hudText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPlayer(
    YoutubePlayerController controller, {
    required bool expanded,
    required bool mini,
  }) {
    return GestureDetector(
      onDoubleTapDown: expanded
          ? (details) => _doubleTapPosition = details.localPosition
          : null,
      onDoubleTap: expanded ? _handleDoubleTap : null,
      onVerticalDragStart: expanded ? _onVerticalDragStart : null,
      onVerticalDragUpdate: expanded ? _onVerticalDragUpdate : null,
      onVerticalDragEnd: expanded ? _onVerticalDragEnd : null,
      child: YoutubePlayer(
        key: ValueKey(controller),
        controller: controller,
        aspectRatio: 16 / 9,
        autoPlayWhenVisible: false,
        autoFullScreen: true,
        enableFullScreenOnVerticalDrag: false,
        backgroundColor: Colors.black,
        builder: mini
            ? (context, player, ctrl) => Stack(
                fit: StackFit.expand,
                children: [
                  player,
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _session.expand,
                  ),
                ],
              )
            : null,
      ),
    );
  }

  // ── Mini player ───────────────────────────────────────────
  Widget _buildMiniBar(
    VideoModel video,
    YoutubePlayerController controller,
    double height,
  ) {
    return GlassPanel(
      radius: 12,
      blur: 18,
      padding: EdgeInsets.zero,
      color: AppTheme.glassMid,
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Row(
              children: [
                const SizedBox(width: 156), // room for the mini video
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _session.expand,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          video.channelName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                StreamBuilder<YoutubePlayerValue>(
                  stream: controller.stream,
                  initialData: controller.value,
                  builder: (context, snapshot) {
                    final playing =
                        snapshot.data?.playerState == PlayerState.playing;
                    return IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: () => playing
                          ? controller.pauseVideo()
                          : controller.playVideo(),
                    );
                  },
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.close_rounded,
                    color: AppTheme.textSecondary,
                    size: 18,
                  ),
                  onPressed: _session.close,
                ),
                const SizedBox(width: 2),
              ],
            ),
            // Thin playback progress line.
            Positioned(
              left: 156,
              right: 0,
              bottom: 0,
              child: StreamBuilder<YoutubeVideoState>(
                stream: controller.videoStateStream,
                builder: (context, snapshot) {
                  final state = snapshot.data;
                  final duration = controller.duration;
                  final value = (state != null && duration > 0)
                      ? (state.position.inMilliseconds / (duration * 1000))
                          .clamp(0.0, 1.0)
                      : 0.0;
                  return LinearProgressIndicator(
                    value: value,
                    minHeight: 1.5,
                    backgroundColor: Colors.transparent,
                    valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Details / recommendations ────────────────────────────
  Widget _buildDetails(VideoModel video) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Text(
          video.title,
          style: const TextStyle(
            color: AppTheme.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: AppTheme.accent,
              child: Text(
                video.channelName.isNotEmpty
                    ? video.channelName[0].toUpperCase()
                    : 'D',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    video.viewCount,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            _subscribeLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.accent,
                    ),
                  )
                : TextButton(
                    onPressed: () => _subscribe(video),
                    style: TextButton.styleFrom(
                      backgroundColor: AppTheme.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: const Text(
                      'Subscribe',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _likeLoading
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.accent,
                        ),
                      ),
                    )
                  : GlassPill(
                      icon: _isLiked
                          ? Icons.thumb_up_rounded
                          : Icons.thumb_up_outlined,
                      label: _isLiked ? 'Disukai' : 'Suka',
                      active: _isLiked,
                      onTap: () => _toggleLike(video),
                    ),
              const SizedBox(width: 8),
              GlassPill(
                icon: Icons.share_rounded,
                label: 'Bagikan',
                onTap: () => _share(video),
              ),
              const SizedBox(width: 8),
              GlassPill(
                icon: Icons.hd_rounded,
                label: _qualities
                    .firstWhere((q) => q['value'] == _selectedQuality)['label']!,
                onTap: _showQualityPicker,
              ),
              const SizedBox(width: 8),
              GlassPill(
                icon: Icons.picture_in_picture_alt_rounded,
                label: 'PiP',
                onTap: _enterPip,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Icon(
              Icons.visibility_rounded,
              color: AppTheme.textTertiary,
              size: 14,
            ),
            const SizedBox(width: 6),
            Text(
              video.viewCount,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 14),
            const Icon(
              Icons.access_time_rounded,
              color: AppTheme.textTertiary,
              size: 14,
            ),
            const SizedBox(width: 6),
            Text(
              'Durasi: ${video.duration}',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
        const Divider(height: 26),
        Row(
          children: [
            const Text(
              'Berikutnya',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Muat ulang rekomendasi',
              icon: const Icon(
                Icons.refresh_rounded,
                color: AppTheme.textSecondary,
                size: 18,
              ),
              onPressed: () {
                final current = _session.video;
                if (current != null) _loadRelated(current);
              },
            ),
          ],
        ),
        if (_relatedLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.accent,
              ),
            ),
          )
        else if (_related.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Tidak ada rekomendasi',
                style: TextStyle(color: AppTheme.textTertiary, fontSize: 12),
              ),
            ),
          )
        else
          ..._related.map(_buildRelatedTile),
      ],
    );
  }

  Widget _buildRelatedTile(VideoModel video) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _session.open(video, queue: _related),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  CachedNetworkImage(
                    imageUrl: video.thumbnail,
                    width: 132,
                    height: 74,
                    fit: BoxFit.cover,
                    errorWidget: (ctx, url, err) => Container(
                      width: 132,
                      height: 74,
                      color: AppTheme.glassWhite,
                      child: const Icon(
                        Icons.broken_image,
                        color: AppTheme.textTertiary,
                        size: 18,
                      ),
                    ),
                  ),
                  if (video.duration.isNotEmpty)
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          video.duration,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    video.channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    video.viewCount,
                    style: const TextStyle(
                      color: AppTheme.textTertiary,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.more_vert_rounded,
              color: AppTheme.textTertiary,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }
}
