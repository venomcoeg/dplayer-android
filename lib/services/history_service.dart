import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../models/video_model.dart';

class HistoryService {
  static final HistoryService _instance = HistoryService._internal();
  factory HistoryService() => _instance;
  HistoryService._internal();

  Database? _db;

  Future<Database> get db async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'dplayer.db');
    return openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE history (
            id TEXT PRIMARY KEY,
            title TEXT,
            channelName TEXT,
            thumbnail TEXT,
            viewCount TEXT,
            publishedAt TEXT,
            duration TEXT,
            watchedAt INTEGER
          )
        ''');
      },
    );
  }

  Future<void> addToHistory(VideoModel video) async {
    final database = await db;
    await database.insert(
      'history',
      {
        'id': video.id,
        'title': video.title,
        'channelName': video.channelName,
        'thumbnail': video.thumbnail,
        'viewCount': video.viewCount,
        'publishedAt': video.publishedAt,
        'duration': video.duration,
        'watchedAt': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<VideoModel>> getHistory() async {
    final database = await db;
    final rows = await database.query(
      'history',
      orderBy: 'watchedAt DESC',
      limit: 50,
    );
    return rows.map((r) => VideoModel(
      id: r['id'] as String,
      title: r['title'] as String,
      channelName: r['channelName'] as String,
      thumbnail: r['thumbnail'] as String,
      viewCount: r['viewCount'] as String,
      publishedAt: r['publishedAt'] as String,
      duration: r['duration'] as String,
    )).toList();
  }

  Future<void> clearHistory() async {
    final database = await db;
    await database.delete('history');
  }
}
