import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import '../models/video_model.dart';
import '../services/auth_service.dart';
import '../services/youtube_service.dart';
import '../services/history_service.dart';

class PlayerScreen extends StatefulWidget {
  final VideoModel video;
  const PlayerScreen({super.key, required this.video});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  late final YoutubePlayerController _controller;
  static const _pip = MethodChannel('com.trexz.dplayer/pip');

  final _auth = AuthService();
  final _ytService = YouTubeService();
  final _history = HistoryService();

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = YoutubePlayerController.fromVideoId(
      videoId: widget.video.id,
      autoPlay: true,
      params: const YoutubePlayerParams(
        mute: false,
        enableCaption: false,
        strictRelatedVideos: true,
        showControls: true,
        showFullscreenButton: true,
      ),
    );
    _history.addToHistory(widget.video);
    if (_auth.isSignedIn) _checkLikeStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.close();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {}

  Future<void> _checkLikeStatus() async {
    final liked = await _ytService.isVideoLiked(widget.video.id);
    if (mounted) setState(() => _isLiked = liked);
  }

  Future<void> _toggleLike() async {
    if (!_auth.isSignedIn) {
      _showLoginSnack();
      return;
    }
    setState(() => _likeLoading = true);
    bool ok;
    if (_isLiked) {
      ok = await _ytService.unlikeVideo(widget.video.id);
    } else {
      ok = await _ytService.likeVideo(widget.video.id);
    }
    if (mounted) {
      setState(() {
        if (ok) _isLiked = !_isLiked;
        _likeLoading = false;
      });
    }
  }

  Future<void> _subscribe() async {
    if (!_auth.isSignedIn) {
      _showLoginSnack();
      return;
    }
    setState(() => _subscribeLoading = true);
    final channelId = await _ytService.getChannelId(widget.video.channelName);
    if (channelId != null) {
      await _ytService.subscribeChannel(channelId);
    }
    if (mounted) {
      setState(() => _subscribeLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Subscribe ke ${widget.video.channelName}'),
          backgroundColor: const Color(0xFF1A1A1A),
        ),
      );
    }
  }

  void _showLoginSnack() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Login dulu di tab Profil'),
        backgroundColor: Color(0xFF1A1A1A),
      ),
    );
  }

  Future<void> _enterPip() async {
    try {
      await _pip.invokeMethod('enterPip');
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('PiP tidak didukung perangkat ini'),
          backgroundColor: Color(0xFF1A1A1A),
        ),
      );
    }
  }

  void _showQualityPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFF444444),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Pilih Kualitas',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ..._qualities.map((q) {
            final active = _selectedQuality == q['value'];
            return ListTile(
              leading: Icon(Icons.hd_rounded,
                  color: active ? const Color(0xFFFF0000) : const Color(0xFF888888)),
              title: Text(q['label']!,
                  style: TextStyle(
                    color: active ? Colors.white : const Color(0xFFAAAAAA),
                    fontWeight: active ? FontWeight.bold : FontWeight.normal,
                  )),
              trailing: active
                  ? const Icon(Icons.check_rounded, color: Color(0xFFFF0000))
                  : null,
              onTap: () {
                setState(() => _selectedQuality = q['value']!);
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Kualitas: ${q['label']}'),
                    backgroundColor: const Color(0xFF1A1A1A),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            );
          }),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Image.asset('assets/logo.png', width: 24, height: 24),
            const SizedBox(width: 8),
            const Text('dPlayer'),
          ],
        ),
        backgroundColor: const Color(0xFF0F0F0F),
        actions: [
          IconButton(
            tooltip: 'Kualitas video',
            icon: const Icon(Icons.hd_rounded),
            onPressed: _showQualityPicker,
          ),
          IconButton(
            tooltip: 'Picture-in-Picture',
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            onPressed: _enterPip,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          YoutubePlayer(controller: _controller),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.video.title,
                    style: const TextStyle(
                      color: Colors.white, fontSize: 17,
                      fontWeight: FontWeight.bold, height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Channel row + action buttons
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: const Color(0xFFFF0000),
                        child: Text(
                          widget.video.channelName.isNotEmpty
                              ? widget.video.channelName[0].toUpperCase()
                              : 'D',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.video.channelName,
                                style: const TextStyle(
                                    color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                            Text(widget.video.viewCount,
                                style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 12)),
                          ],
                        ),
                      ),
                      // Subscribe
                      _subscribeLoading
                          ? const SizedBox(
                              width: 24, height: 24,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Color(0xFFFF0000)))
                          : TextButton(
                              onPressed: _subscribe,
                              style: TextButton.styleFrom(
                                backgroundColor: const Color(0xFFFF0000),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                              child: const Text('Subscribe', style: TextStyle(fontSize: 12)),
                            ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Like / Share row
                  Row(
                    children: [
                      _likeLoading
                          ? const SizedBox(
                              width: 48, height: 48,
                              child: Center(
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Color(0xFFFF0000))))
                          : IconButton(
                              onPressed: _toggleLike,
                              icon: Icon(
                                _isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                                color: _isLiked ? const Color(0xFFFF0000) : Colors.white,
                              ),
                            ),
                      Text(
                        _isLiked ? 'Disukai' : 'Suka',
                        style: TextStyle(
                          color: _isLiked ? const Color(0xFFFF0000) : const Color(0xFFAAAAAA),
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        onPressed: () {},
                        icon: const Icon(Icons.share_rounded, color: Colors.white),
                      ),
                      const Text('Bagikan',
                          style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 12)),
                    ],
                  ),

                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1A1A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.hd_rounded, color: Color(0xFFFF0000), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'Kualitas: ${_qualities.firstWhere((q) => q['value'] == _selectedQuality)['label']}',
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: _showQualityPicker,
                          child: const Text('Ubah',
                              style: TextStyle(color: Color(0xFFFF0000), fontSize: 13)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  _infoRow(Icons.visibility_rounded, widget.video.viewCount),
                  const SizedBox(height: 6),
                  _infoRow(Icons.access_time_rounded, 'Durasi: ${widget.video.duration}'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF888888), size: 16),
        const SizedBox(width: 8),
        Text(text, style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 13)),
      ],
    );
  }
}
