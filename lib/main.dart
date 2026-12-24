import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'screens/profile_screen.dart';
import 'services/auth_service.dart';
import 'services/pip_service.dart';
import 'services/video_session.dart';
import 'theme/app_theme.dart';
import 'widgets/player_overlay.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  try {
    await AuthService().signInSilently();
  } catch (error) {
    debugPrint('Google session restore failed: $error');
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'dPlayer',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: const MainScreen(),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _idx = 0;
  DateTime? _lastBackPress;
  final _session = VideoSession.instance;
  final _pip = PipService.instance;

  static const _screens = [
    HomeScreen(),
    ProfileScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _session.addListener(_refresh);
    _pip.isInPip.addListener(_refresh);
  }

  @override
  void dispose() {
    _session.removeListener(_refresh);
    _pip.isInPip.removeListener(_refresh);
    _session.close();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final inPip = _pip.isInPip.value;
    final expanded = _session.isActive && _session.expanded;
    // In PiP only the video is visible: no header, no navigation.
    final hideChrome = expanded || inPip;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_session.isActive && _session.expanded) {
          _lastBackPress = null;
          _idx = 0;
          _session.minimize();
          return;
        }
        if (_idx != 0) {
          _lastBackPress = null;
          setState(() => _idx = 0);
          return;
        }

        final now = DateTime.now();
        final lastPress = _lastBackPress;
        if (lastPress != null &&
            now.difference(lastPress) <= const Duration(seconds: 2)) {
          _lastBackPress = null;
          // Back 2x di Beranda saat video sedang diputar masuk ke PiP,
          // bukan menutup aplikasi. Hanya keluar bila tidak ada video aktif.
          if (_session.hasPlayingVideo) {
            unawaited(_pip.enterPip());
            return;
          }
          SystemNavigator.pop();
          return;
        }

        _lastBackPress = now;
        final playing = _session.hasPlayingVideo;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                playing
                    ? 'Tekan kembali sekali lagi untuk masuk PiP'
                    : 'Tekan kembali sekali lagi untuk keluar',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              // Keep the lists alive but out of the PiP window.
              child: Offstage(
                offstage: inPip,
                child: IndexedStack(index: _idx, children: _screens),
              ),
            ),
            const Positioned.fill(child: PlayerOverlay()),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: hideChrome,
                child: AnimatedSlide(
                  offset: hideChrome ? const Offset(0, 1) : Offset.zero,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _GlassNavBar(
                    index: _idx,
                    onTap: (i) {
                      _lastBackPress = null;
                      setState(() => _idx = i);
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Translucent bottom navigation: the GUI stays a thin wash, only the
/// icons and labels are solid.
class _GlassNavBar extends StatelessWidget {
  const _GlassNavBar({required this.index, required this.onTap});

  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0x4D000000), Color(0x14000000)],
            ),
            border: Border(
              top: BorderSide(color: AppTheme.glassBorder, width: 0.5),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 58,
              child: Row(
                children: [
                  _NavItem(
                    icon: Icons.home_rounded,
                    label: 'Beranda',
                    active: index == 0,
                    onTap: () => onTap(0),
                  ),
                  _NavItem(
                    icon: Icons.account_circle_rounded,
                    label: 'Profil',
                    active: index == 1,
                    onTap: () => onTap(1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppTheme.textPrimary : AppTheme.textTertiary;
    return Expanded(
      child: InkResponse(
        radius: 34,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 10,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
