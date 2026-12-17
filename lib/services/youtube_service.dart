import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/video_model.dart';
import 'auth_service.dart';

class YouTubeService {
  static const String _apiKey = 'AIzaSyDSLrGnNlNxnFiM5Xtd7JQo2NDIuNfm4y0';
  static const String _baseUrl = 'https://www.googleapis.com/youtube/v3';

  final _auth = AuthService();

  Future<List<VideoModel>> getTrending() async {
    final url = Uri.parse(
      '$_baseUrl/videos?part=snippet,statistics,contentDetails'
      '&chart=mostPopular&regionCode=ID&maxResults=20&key=$_apiKey',
    );
    return _fetchVideos(url);
  }

  Future<List<VideoModel>> searchVideos(String query) async {
    final url = Uri.parse(
      '$_baseUrl/search?part=snippet&q=${Uri.encodeComponent(query)}'
      '&type=video&maxResults=20&key=$_apiKey',
    );
    final response = await http.get(url);
    if (response.statusCode != 200) return [];

    final data = json.decode(response.body);
    final items = data['items'] as List;
    final ids = items.map((e) => e['id']['videoId'] as String).join(',');
    if (ids.isEmpty) return [];

    final detailUrl = Uri.parse(
      '$_baseUrl/videos?part=snippet,statistics,contentDetails'
      '&id=$ids&key=$_apiKey',
    );
    return _fetchVideos(detailUrl);
  }

  Future<List<VideoModel>> _fetchVideos(Uri url) async {
    final response = await http.get(url);
    if (response.statusCode != 200) return [];
    final data = json.decode(response.body);
    final items = data['items'] as List;
    return items.map((e) => VideoModel.fromJson(e)).toList();
  }

  // ── Like / Unlike ──────────────────────────────────────────
  Future<bool> likeVideo(String videoId) async {
    final token = await _auth.getAccessToken();
    if (token == null) return false;
    final url = Uri.parse('$_baseUrl/videos/rate?id=$videoId&rating=like');
    final res = await http.post(url, headers: {'Authorization': 'Bearer $token'});
    return res.statusCode == 204;
  }

  Future<bool> unlikeVideo(String videoId) async {
    final token = await _auth.getAccessToken();
    if (token == null) return false;
    final url = Uri.parse('$_baseUrl/videos/rate?id=$videoId&rating=none');
    final res = await http.post(url, headers: {'Authorization': 'Bearer $token'});
    return res.statusCode == 204;
  }

  Future<bool> isVideoLiked(String videoId) async {
    final token = await _auth.getAccessToken();
    if (token == null) return false;
    final url = Uri.parse(
      '$_baseUrl/videos/getRating?id=$videoId',
    );
    final res = await http.get(url, headers: {'Authorization': 'Bearer $token'});
    if (res.statusCode != 200) return false;
    final data = json.decode(res.body);
    final items = data['items'] as List;
    if (items.isEmpty) return false;
    return items[0]['rating'] == 'like';
  }

  // ── Subscribe / Unsubscribe ─────────────────────────────────
  Future<bool> subscribeChannel(String channelId) async {
    final token = await _auth.getAccessToken();
    if (token == null) return false;
    final url = Uri.parse('$_baseUrl/subscriptions?part=snippet');
    final body = json.encode({
      'snippet': {
        'resourceId': {'kind': 'youtube#channel', 'channelId': channelId},
      },
    });
    final res = await http.post(
      url,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: body,
    );
    return res.statusCode == 200;
  }

  Future<String?> getChannelId(String channelName) async {
    final url = Uri.parse(
      '$_baseUrl/search?part=snippet&type=channel'
      '&q=${Uri.encodeComponent(channelName)}&key=$_apiKey',
    );
    final res = await http.get(url);
    if (res.statusCode != 200) return null;
    final data = json.decode(res.body);
    final items = data['items'] as List;
    if (items.isEmpty) return null;
    return items[0]['id']['channelId'] as String?;
  }
}
