import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'blocked_screen.dart';
import 'dnd_permission_screen.dart';
import 'offline_quiz_screen.dart';
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../services/exam_service.dart';
import '../services/kiosk_controller.dart';
import '../services/offline_quiz_service.dart';
import '../theme/exam_theme.dart';
import '../utils/app_version.dart';


class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double>   _fadeAnim;
  late Animation<double>   _scaleAnim;

  @override
  void initState() {
    super.initState();

    // Animasi fade + scale logo
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _fadeAnim = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeIn,
    );
    _scaleAnim = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
    );

    _animController.forward();

    // Cek auth setelah animasi selesai
    Future.delayed(const Duration(milliseconds: 1400), _checkAuth);
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  // ─── Cek apakah user sudah login ────────────────────────────────────────────

  Future<void> _checkAuth() async {
    if (!mounted) return;

    try {
      // Restore token ke ApiService dari secure storage
      final hasSession = await AuthService.restoreSession();

      if (!hasSession) {
        // Belum login → ke halaman login
        _navigate('/login');
        return;
      }

      // Verifikasi token masih valid dengan call get_site_info
      try {
        await ApiService.getSiteInfo();
        // Token valid → lanjutkan ke daftar course (semi-offline Android & iOS)
        ExamService.pingAppLogin();
        _navigate('/courses');
      } on TokenExpiredException {
        // Token dicabut saat suspend → cek apakah masih terblokir (arah ke BlockedScreen
        // tanpa menghapus kredensial), atau pulihkan sesi otomatis ke /courses jika sudah dibuka.
        final userId = await AuthService.getUserId();
        if (userId > 0) {
          try {
            final blocked = await ExamService.checkBlocked(userId: userId);
            if (blocked.reachable && blocked.blocked && mounted) {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => BlockedScreen(
                    userId: userId,
                    reason: blocked.reason,
                  ),
                ),
              );
              return;
            }
          } catch (_) {}
        }

        final recovery = await AuthService.ensureValidSessionAfterUnblock();
        if (!mounted) return;
        if (recovery == SessionRecoveryOutcome.restored) {
          ExamService.pingAppLogin();
          _navigate('/courses');
          return;
        }
        if (recovery == SessionRecoveryOutcome.transientError && userId > 0) {
          final pending = await OfflineQuizService.findPendingPackages(userId);
          if (pending.isNotEmpty) {
            _navigate('/courses');
            return;
          }
          _navigate('/login');
          return;
        }
        await AuthService.logout();
        _navigate('/login');
      } on NetworkException {
        // Jika Wi-Fi sedang putus saat app dibuka ulang tetapi ada jawaban ujian lokal
        // yang belum terkirim, arahkan ke /courses agar dialog pemulihan muncul.
        final userId = await AuthService.getUserId();
        if (userId > 0) {
          final pending = await OfflineQuizService.findPendingPackages(userId);
          if (pending.isNotEmpty) {
            _navigate('/courses');
            return;
          }
        }
        _navigate('/login');
      }
    } catch (_) {
      // getSiteInfo bisa gagal saat akun di-suspend (ApiException, bukan TokenExpiredException).
      // Cek status blokir terlebih dahulu agar siswa ter-suspend+terblokir
      // diarahkan ke BlockedScreen, bukan terjebak di halaman login.
      final userId = await AuthService.getUserId();
      if (userId > 0) {
        try {
          final blocked = await ExamService.checkBlocked(userId: userId);
          if (blocked.reachable && blocked.blocked && mounted) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => BlockedScreen(
                  userId: userId,
                  reason: blocked.reason,
                ),
              ),
            );
            return;
          }
        } catch (_) {}
      }
      _navigate('/login');
    }
  }

  Future<void> _navigate(String route) async {
    if (!mounted) return;
    // Cek izin DND di Android sebelum masuk ke login/home.
    // DndPermissionScreen akan navigate ke [route] setelah izin diberikan.
    if (defaultTargetPlatform == TargetPlatform.android) {
      final granted = await KioskController.instance.isDndPermissionGranted();
      if (!granted && mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => DndPermissionScreen(nextRoute: route),
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    if (route == '/courses') {
      await OfflineQuizScreen.navigateAfterAuth(context, replaceAll: true);
    } else {
      Navigator.of(context).pushReplacementNamed(route);
    }
  }

  // ─── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ExamTheme.surface,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFFFFFFF),
              Color(0xFFF3F8FC),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: FadeTransition(
                    opacity: _fadeAnim,
                    child: ScaleTransition(
                      scale: _scaleAnim,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 124,
                              height: 124,
                              decoration: ExamTheme.cardDecoration(
                                radius: 28,
                                shadows: [
                                  BoxShadow(
                                    color: ExamTheme.primary.withValues(alpha: 0.14),
                                    blurRadius: 28,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                              ),
                              padding: const EdgeInsets.all(14),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Image.asset(
                                  'assets/logo_sekolah.png',
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            const SizedBox(height: 26),
                            const Text(
                              'EXAM DOSMAN',
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                color: ExamTheme.darkerText,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Sistem Ujian Anti-Kecurangan',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: ExamTheme.lightText,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: ExamTheme.primarySoft,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'SMA Negeri 1 Gianyar',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: ExamTheme.primaryDeep,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 38),
                child: FadeTransition(
                  opacity: _fadeAnim,
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: ExamTheme.primary,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'v$kAppVersion',
                        style: const TextStyle(
                          fontSize: 12,
                          color: ExamTheme.mutedText,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
