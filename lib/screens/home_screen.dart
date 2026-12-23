import 'package:material_ui/material_ui.dart';

import '../models/video_model.dart';
import '../services/video_session.dart';
import '../services/youtube_service.dart';
import '../theme/app_theme.dart';
import '../widgets/video_card.dart';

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

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTrending() async {
    setState(() => _loading = true);
    final videos = await _service.getTrending();
    if (!mounted) return;
    setState(() {
      _videos = videos;
      _loading = false;
      _tab = 'trending';
    });
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) return;
    setState(() {
      _loading = true;
      _searching = true;
    });
    final videos = await _service.searchVideos(q.trim());
    if (!mounted) return;
    setState(() {
      _videos = videos;
      _loading = false;
      _tab = 'search';
    });
  }

  void _open(VideoModel video) {
    VideoSession.instance.open(video, queue: _videos);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CustomScrollView(
        slivers: [
          _buildAppBar(),
          _buildSearchBar(),
          _buildTabChips(),
          if (_loading)
            const SliverFillRemaining(
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.accent,
                ),
              ),
            )
          else if (_videos.isEmpty)
            const SliverFillRemaining(
              child: Center(
                child: Text(
                  'Tidak ada video',
                  style: TextStyle(color: AppTheme.textTertiary),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 96),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => VideoCard(
                    video: _videos[i],
                    onTap: () => _open(_videos[i]),
                  ),
                  childCount: _videos.length,
                ),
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
      elevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      flexibleSpace: const IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: AppTheme.topScrim),
        ),
      ),
      title: Row(
        children: [
          Image.asset('assets/logo.png', width: 30, height: 30),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: const [
              Text(
                'dPlayer',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              Text(
                'By Dadung Kawuk',
                style: TextStyle(
                  color: AppTheme.textSecondary,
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
          tooltip: 'Muat ulang',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: () {
            _searchCtrl.clear();
            _loadTrending();
          },
        ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          controller: _searchCtrl,
          style: const TextStyle(color: AppTheme.textPrimary),
          decoration: InputDecoration(
            hintText: 'Cari video...',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _searching
                ? IconButton(
                    icon: const Icon(Icons.close, size: 18),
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

  Widget _buildTabChips() {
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
          color: active ? const Color(0x33FFFFFF) : AppTheme.glassLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? AppTheme.glassBorderStrong : AppTheme.glassBorder,
            width: 0.6,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? AppTheme.accent : AppTheme.textTertiary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
                fontSize: 12,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
