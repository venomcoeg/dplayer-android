class VideoModel {
  final String id;
  final String title;
  final String channelName;
  final String thumbnail;
  final String viewCount;
  final String publishedAt;
  final String duration;

  VideoModel({
    required this.id,
    required this.title,
    required this.channelName,
    required this.thumbnail,
    required this.viewCount,
    required this.publishedAt,
    required this.duration,
  });

  factory VideoModel.fromJson(Map<String, dynamic> json) {
    final snippet = json['snippet'] ?? {};
    final stats = json['statistics'] ?? {};
    final content = json['contentDetails'] ?? {};

    final views = int.tryParse(stats['viewCount'] ?? '0') ?? 0;
    String viewStr;
    if (views >= 1000000) {
      viewStr = '${(views / 1000000).toStringAsFixed(1)}M views';
    } else if (views >= 1000) {
      viewStr = '${(views / 1000).toStringAsFixed(0)}K views';
    } else {
      viewStr = '$views views';
    }

    return VideoModel(
      id: json['id'] is String ? json['id'] : (json['id']?['videoId'] ?? ''),
      title: snippet['title'] ?? '',
      channelName: snippet['channelTitle'] ?? '',
      thumbnail: snippet['thumbnails']?['high']?['url'] ??
          snippet['thumbnails']?['medium']?['url'] ?? '',
      viewCount: viewStr,
      publishedAt: snippet['publishedAt'] ?? '',
      duration: _parseDuration(content['duration'] ?? ''),
    );
  }

  static String _parseDuration(String iso) {
    if (iso.isEmpty) return '';
    final regex = RegExp(r'PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?');
    final match = regex.firstMatch(iso);
    if (match == null) return '';
    final h = match.group(1);
    final m = match.group(2) ?? '0';
    final s = match.group(3) ?? '0';
    final mm = m.padLeft(2, '0');
    final ss = s.padLeft(2, '0');
    return h != null ? '$h:$mm:$ss' : '$mm:$ss';
  }
}
