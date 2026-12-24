import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video_model.dart';
import '../services/auth_service.dart';
import '../services/history_service.dart';
import '../services/video_session.dart';
import '../theme/app_theme.dart';
import '../widgets/glass.dart';
import '../widgets/video_card.dart';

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
  bool _signInLoading = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    setState(() => _loading = true);
    final list = await _history.getHistory();
    if (!mounted) return;
    setState(() {
      _historyList = list;
      _loading = false;
    });
  }

  Future<void> _signIn() async {
    if (_signInLoading) return;
    setState(() => _signInLoading = true);

    try {
      final account = await _auth.signIn();
      if (!mounted) return;
      if (account == null) {
        _showMessage('Login Google dibatalkan. Silakan coba lagi.');
      } else {
        setState(() {});
      }
    } on AuthServiceException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage(
          'Login Google gagal. Periksa koneksi dan konfigurasi Google Sign-In, lalu coba lagi.',
        );
      }
    } finally {
      if (mounted) setState(() => _signInLoading = false);
    }
  }

  Future<void> _checkForUpdates() async {
    final releasesUri = Uri.parse(
      'https://github.com/venomcoeg/dplayer-android/releases',
    );
    try {
      final opened = await launchUrl(
        releasesUri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        _showMessage('Tidak dapat membuka halaman GitHub Releases.');
      }
    } catch (_) {
      if (mounted) {
        _showMessage('Tidak dapat membuka halaman GitHub Releases.');
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _signOut() async {
    await _auth.signOut();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset('assets/logo.png', width: 28, height: 28),
            const SizedBox(width: 8),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'dPlayer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'By Dadung Kawuk',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Cek Update',
            onPressed: _checkForUpdates,
            icon: const Icon(Icons.system_update_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 96),
        child: Column(
          children: [
            GlassPanel(
              margin: const EdgeInsets.all(16),
              radius: 16,
              blur: 14,
              padding: const EdgeInsets.all(20),
              gradient: AppTheme.cardGradient,
              child: user == null ? _buildSignInCard() : _buildUserCard(user),
            ),
            if (user != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Text(
                      'Riwayat Tonton',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (_historyList.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await _history.clearHistory();
                          _loadHistory();
                        },
                        child: const Text(
                          'Hapus Semua',
                          style: TextStyle(color: AppTheme.accent, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.accent,
                  ),
                )
              else if (_historyList.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Belum ada riwayat tonton',
                    style: TextStyle(color: AppTheme.textTertiary),
                  ),
                )
              else
                ..._historyList.map(
                  (v) => VideoCard(
                    video: v,
                    onTap: () => VideoSession.instance.open(v),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSignInCard() {
    return Column(
      children: [
        const Icon(
          Icons.account_circle_rounded,
          color: AppTheme.textTertiary,
          size: 72,
        ),
        const SizedBox(height: 16),
        const Text(
          'Login untuk menyimpan history\ndan like/subscribe channel',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _signInLoading ? null : _signIn,
            icon: _signInLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.login_rounded),
            label: Text(
              _signInLoading
                  ? 'Menghubungkan ke Google...'
                  : 'Login dengan Google',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accent,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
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
          backgroundImage:
              user.photoUrl != null ? NetworkImage(user.photoUrl!) : null,
          backgroundColor: AppTheme.accent,
          child: user.photoUrl == null
              ? Text(
                  user.displayName?[0] ?? 'U',
                  style: const TextStyle(color: Colors.white, fontSize: 24),
                )
              : null,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user.displayName ?? 'Pengguna',
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                user.email ?? '',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.logout_rounded, color: AppTheme.textTertiary),
          onPressed: _signOut,
          tooltip: 'Logout',
        ),
      ],
    );
  }
}
