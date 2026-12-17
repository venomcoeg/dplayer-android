import 'package:material_ui/material_ui.dart';
import '../models/video_model.dart';
import '../services/youtube_service.dart';
import '../widgets/video_card.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _service = YouTubeService();
  final _searchCtrl = TextEditingController();
  List<VideoModel> _videos = [];
  bool _loading = true;
  bool _searching = false;
  String _tab = 'trending';

  @override
  void initState() {
    super.initState();
    _loadTrending();
  }

  Future<void> _loadTrending() async {
    setState(() { _loading = true; });
    final videos = await _service.getTrending();
    setState(() {
      _videos = videos;
      _loading = false;
      _tab = 'trending';
    });
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) return;
    setState(() { _loading = true; _searching = true; });
    final videos = await _service.searchVideos(q.trim());
    setState(() {
      _videos = videos;
      _loading = false;
      _tab = 'search';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          _buildAppBar(),
          _buildSearchBar(),
          _buildTabChips(),
          if (_loading)
            const SliverFillRemaining(child: Center(
              child: CircularProgressIndicator(color: Color(0xFFFF0000)),
            ))
          else if (_videos.isEmpty)
            const SliverFillRemaining(child: Center(
              child: Text('Tidak ada video', style: TextStyle(color: Colors.grey)),
            ))
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (_, i) => VideoCard(
                  video: _videos[i],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PlayerScreen(video: _videos[i]),
                    ),
                  ),
                ),
                childCount: _videos.length,
              ),
            ),
        ],
      ),
    );
  }

  SliverAppBar _buildAppBar() {
    return SliverAppBar(
      floating: true,
      snap: true,
      backgroundColor: const Color(0xFF0F0F0F),
      title: Row(
        children: [
          Image.asset('assets/logo.png', width: 32, height: 32),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'dPlayer',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              const Text(
                'By Dadung Kawuk',
                style: TextStyle(
                  color: Color(0xFF888888),
                  fontSize: 10,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          onPressed: () {
            _searchCtrl.clear();
            _loadTrending();
          },
        ),
      ],
    );
  }

  SliverToBoxAdapter _buildSearchBar() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          controller: _searchCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Cari video...',
            prefixIcon: const Icon(Icons.search, color: Color(0xFF888888)),
            suffixIcon: _searching
                ? IconButton(
                    icon: const Icon(Icons.close, color: Color(0xFF888888)),
                    onPressed: () {
                      _searchCtrl.clear();
                      _searching = false;
                      _loadTrending();
                    },
                  )
                : null,
          ),
          onSubmitted: _search,
          textInputAction: TextInputAction.search,
        ),
      ),
    );
  }

  SliverToBoxAdapter _buildTabChips() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            _chip('trending', Icons.local_fire_department_rounded, 'Trending'),
            const SizedBox(width: 8),
            if (_tab == 'search')
              _chip('search', Icons.search, 'Hasil Cari'),
          ],
        ),
      ),
    );
  }

  Widget _chip(String val, IconData icon, String label) {
    final active = _tab == val;
    return GestureDetector(
      onTap: val == 'trending' ? _loadTrending : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFF0000) : const Color(0xFF1A1A1A),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? Colors.white : const Color(0xFF888888)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : const Color(0xFF888888),
                fontSize: 13,
                fontWeight: active ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
