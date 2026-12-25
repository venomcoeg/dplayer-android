import 'dart:convert';

import 'package:http/http.dart' as http;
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
    await showDialog<void>(
      context: context,
      builder: (_) => const _UpdateDialog(),
    );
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
            icon: const Icon(
              Icons.system_update_rounded,
              color: AppTheme.accent,
            ),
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

/// Dark-themed update checker: fetches the latest GitHub Release, compares it
/// against the app version, and only opens the release page on user action.
class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({super.key});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  // Keep in sync with `version:` in pubspec.yaml.
  static const _appVersion = '1.1.8';
  static const _releasesApi =
      'https://api.github.com/repos/venomcoeg/dplayer-android/releases/latest';
  static const _releasesFallback =
      'https://github.com/venomcoeg/dplayer-android/releases';

  bool _loading = true;
  bool _hasUpdate = false;
  String? _latestVersion;
  String? _releaseUrl;

  @override
  void initState() {
    super.initState();
    _checkForUpdates();
  }

  Future<void> _checkForUpdates() async {
    try {
      final response = await http
          .get(
            Uri.parse(_releasesApi),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'dPlayer-Android',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        throw StateError('GitHub API: ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = (data['tag_name'] as String?)?.trim() ?? '';
      final latest = tag.startsWith(RegExp(r'^[vV]')) ? tag.substring(1) : tag;
      if (latest.isEmpty) throw const FormatException('Empty tag_name');

      final htmlUrl = data['html_url'] as String?;
      if (!mounted) return;
      setState(() {
        _latestVersion = latest;
        _releaseUrl = (htmlUrl != null && htmlUrl.isNotEmpty)
            ? htmlUrl
            : _releasesFallback;
        _hasUpdate = _compareVersions(latest, _appVersion) > 0;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Compares dotted numeric versions after stripping an optional `v` prefix
  /// and any pre-release/build suffix.
  static int _compareVersions(String a, String b) {
    List<int> parts(String version) {
      final core = version
          .replaceFirst(RegExp(r'^[vV]'), '')
          .split(RegExp(r'[-+]'))
          .first;
      return core.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    }

    final left = parts(a);
    final right = parts(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  Future<void> _openRelease(String url) async {
    final uri = Uri.tryParse(url) ?? Uri.parse(_releasesFallback);
    try {
      final opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('launchUrl returned false');
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Tidak dapat membuka halaman rilis.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xF2111111),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppTheme.glassBorder, width: 0.6),
      ),
      title: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: AppTheme.accent),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Cek Pembaruan',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: _buildContent(),
      actions: _buildActions(),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppTheme.accent,
            ),
          ),
          SizedBox(width: 12),
          Text(
            'Memeriksa pembaruan...',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
          ),
        ],
      );
    }

    if (_hasUpdate) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pembaruan tersedia!',
            style: TextStyle(
              color: AppTheme.accent,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Versi saat ini: $_appVersion → Versi terbaru: $_latestVersion',
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 13,
            ),
          ),
        ],
      );
    }

    if (_latestVersion != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Aplikasi sudah versi terbaru',
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Versi $_appVersion',
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 13,
            ),
          ),
        ],
      );
    }

    return const Text(
      'Gagal memeriksa pembaruan. Pastikan koneksi internet aktif.',
      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
    );
  }

  List<Widget> _buildActions() {
    if (_loading) return const [];

    if (_hasUpdate) {
      return [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Nanti',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
        ElevatedButton.icon(
          onPressed: () => _openRelease(_releaseUrl ?? _releasesFallback),
          icon: const Icon(Icons.system_update_rounded, size: 18),
          label: const Text('Update Sekarang'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
      ];
    }

    if (_latestVersion == null) {
      return [
        TextButton(
          onPressed: () => _openRelease(_releasesFallback),
          child: const Text(
            'Buka GitHub',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            'Tutup',
            style: TextStyle(color: AppTheme.textPrimary),
          ),
        ),
      ];
    }

    return [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text(
          'Tutup',
          style: TextStyle(color: AppTheme.textPrimary),
        ),
      ),
    ];
  }
}
