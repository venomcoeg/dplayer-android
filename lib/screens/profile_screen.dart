import 'package:material_ui/material_ui.dart';
import '../services/auth_service.dart';
import '../services/history_service.dart';
import '../models/video_model.dart';
import '../widgets/video_card.dart';
import 'player_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _auth = AuthService();
  final _history = HistoryService();
  List<VideoModel> _historyList = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    setState(() => _loading = true);
    final list = await _history.getHistory();
    setState(() {
      _historyList = list;
      _loading = false;
    });
  }

  Future<void> _signIn() async {
    final account = await _auth.signIn();
    if (account != null) setState(() {});
  }

  Future<void> _signOut() async {
    await _auth.signOut();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        title: Row(
          children: [
            Image.asset('assets/logo.png', width: 28, height: 28),
            const SizedBox(width: 8),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('dPlayer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                Text('By Dadung Kawuk', style: TextStyle(fontSize: 10, color: Color(0xFF888888))),
              ],
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Profile card
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(16),
              ),
              child: user == null ? _buildSignInCard() : _buildUserCard(user),
            ),

            if (user != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Text(
                      'Riwayat Tonton',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    if (_historyList.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await _history.clearHistory();
                          _loadHistory();
                        },
                        child: const Text('Hapus Semua', style: TextStyle(color: Color(0xFFFF0000))),
                      ),
                  ],
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(color: Color(0xFFFF0000)),
                )
              else if (_historyList.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('Belum ada riwayat tonton', style: TextStyle(color: Colors.grey)),
                )
              else
                ...(_historyList.map((v) => VideoCard(
                  video: v,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => PlayerScreen(video: v)),
                  ),
                ))),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSignInCard() {
    return Column(
      children: [
        const Icon(Icons.account_circle_rounded, color: Color(0xFF444444), size: 72),
        const SizedBox(height: 16),
        const Text(
          'Login untuk menyimpan history\ndan like/subscribe channel',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 14),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _signIn,
            icon: const Icon(Icons.login_rounded),
            label: const Text('Login dengan Google'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF0000),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUserCard(dynamic user) {
    return Row(
      children: [
        CircleAvatar(
          radius: 32,
          backgroundImage: user.photoUrl != null ? NetworkImage(user.photoUrl!) : null,
          backgroundColor: const Color(0xFFFF0000),
          child: user.photoUrl == null
              ? Text(user.displayName?[0] ?? 'U',
                  style: const TextStyle(color: Colors.white, fontSize: 24))
              : null,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user.displayName ?? 'Pengguna',
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              Text(
                user.email ?? '',
                style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 13),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.logout_rounded, color: Color(0xFF888888)),
          onPressed: _signOut,
          tooltip: 'Logout',
        ),
      ],
    );
  }
}
