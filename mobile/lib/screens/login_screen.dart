// ===========================
// DOSMAN UJIAN - Login Screen
// ===========================

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../services/exam_service.dart';
import '../services/kiosk_controller.dart';
import '../services/device_service.dart';
import '../config/app_config.dart';
import '../theme/exam_theme.dart';
import '../utils/app_version.dart';

import 'device_blocked_screen.dart';
import 'offline_quiz_screen.dart';
import '../widgets/qr_login_scanner_dialog.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
  with SingleTickerProviderStateMixin {
  final _formKey   = GlobalKey<FormState>();
  final _userCtrl  = TextEditingController();
  final _passCtrl  = TextEditingController();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();

  bool   _isLoading    = false;
  bool   _obscurePass  = true;
  String _errorMsg     = '';
  bool   _isSuspended  = false;

  late AnimationController _animCtrl;
  late Animation<double>   _fadeAnim;
  late Animation<Offset>   _slideAnim;

  // ─── Lifecycle ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end:   Offset.zero,
    ).animate(CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic));
    _animCtrl.forward();
    _checkSuspendedByAdminFlag();
  }

  Future<void> _checkSuspendedByAdminFlag() async {
    final username = (await AuthService.getUsername()).toLowerCase().trim();
    if (KioskController.isReviewerUsername(username)) {
      await AuthService.saveSuspendedByAdmin(false);
      return;
    }
    final wasSuspended = await AuthService.getSuspendedByAdmin();
    if (wasSuspended && mounted) {
      await AuthService.saveSuspendedByAdmin(false);
      setState(() => _isSuspended = true);
    }
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  // ─── Login Logic ──────────────────────────────────────────────────────────

  Future<void> _doLogin() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    setState(() { _isLoading = true; _errorMsg = ''; });

    try {
      final rawUsername = _userCtrl.text.trim();
      if (!KioskController.isReviewerUsername(rawUsername)) {
        final isVm = await KioskController.instance.checkVirtualEnvironment();
        if (isVm) {
          final detail = await KioskController.instance.getVirtualEnvironmentDetail();
          _showError(
            'Virtual Machine / Emulator terdeteksi (Virtual Master, VMOS, VPhone, dll). '
            'Aplikasi ujian wajib dijalankan langsung di sistem utama HP Anda.'
            '${detail.isNotEmpty ? '\n\nKode: $detail' : ''}',
          );
          return;
        }
        final isCloned = await KioskController.instance.checkClonedApp();
        if (isCloned) {
          _showError(
            'Ruang Ganda / Aplikasi Kloning terdeteksi (Dual App, Parallel Space, Island, dll). '
            'Buka aplikasi langsung di ruang utama HP Anda.',
          );
          return;
        }
      }

      await AuthService.login(rawUsername, _passCtrl.text);
      if (!mounted) return;

      // Device Binding: daftarkan perangkat ke server.
      // Dibungkus try-catch tersendiri — kegagalan registrasi (timeout / server error)
      // TIDAK boleh memblokir login karena token Moodle sudah berhasil didapat.
      // Hanya redirect ke blocked screen jika server secara eksplisit mengembalikan deviceBlocked=true.
      try {
        final deviceId = await DeviceService.getDeviceId();
        final token = await AuthService.getToken() ?? '';
        if (token.isNotEmpty) {
          final model = await DeviceService.getDeviceModel();
          final regResult = await ExamService.registerDevice(
            deviceId: deviceId,
            token: token,
            platform: DeviceService.platform,
            model: model,
          );
          if (regResult.updateRequired && mounted) {
            await AuthService.logout();
            KioskController.instance.unlock();
            if (!mounted) return;
            _showError(
              regResult.reason.isNotEmpty
                  ? regResult.reason
                  : 'Aplikasi versi lama tidak didukung. Wajib update ke EXAM DOSMAN versi terbaru.',
            );
            return;
          }
          if (regResult.deviceBlocked && mounted) {
            await AuthService.saveBlockedStatus(true);
            await KioskController.instance.unlock();
            if (!mounted) return;
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(
                builder: (_) => DeviceBlockedScreen(reason: regResult.reason, blockedAt: regResult.blockedAt),
              ),
              (route) => false,
            );
            return;
          }
        }
      } catch (_) {
        // Gagal registrasi perangkat (jaringan lambat, server error) →
        // abaikan dan lanjut login. Siswa tetap bisa masuk.
      }

      ExamService.pingAppLogin(); // daftarkan ke dashboard segera
      if (!mounted) return;
      await OfflineQuizScreen.navigateAfterAuth(context);
    } on TokenExpiredException catch (e) {
      _showError(e.message);
    } on ApiException catch (e) {
      _showError(e.message);
      // Cek apakah akun di-suspend (menyebabkan "Invalid login")
      await _checkSuspendStatus(_userCtrl.text.trim());
    } on NetworkException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Terjadi kesalahan: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Buka modal scanner kamera untuk memindai kartu login siswa.
  Future<void> _scanQrCard() async {
    FocusScope.of(context).unfocus();
    final creds = await QrLoginScannerDialog.show(context);
    if (creds == null || !mounted) return;

    final u = (creds['username'] ?? '').trim();
    final p = (creds['password'] ?? '').trim();
    final rawName = (creds['name'] ?? '').trim();
    final displayName = rawName.isNotEmpty ? rawName : u;

    if (u.isEmpty || p.isEmpty) {
      _showError('Format barcode kartu ujian tidak valid');
      return;
    }

    // Tampilkan dialog konfirmasi:
    // "Anda akan login dengan user [nama siswa]. Jika benar maka next jika salah maka back"
    final bool? isConfirmed = await _showScanConfirmDialog(displayName, u);

    if (isConfirmed == true && mounted) {
      _userCtrl.text = u;
      _passCtrl.text = p;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Login sebagai $displayName...',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: const Color(0xFF16A34A),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      _doLogin();
    } else {
      // Siswa memilih 'Back' / Batal
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Login dibatalkan. Silakan scan ulang kartu atau masukkan manual.'),
            duration: const Duration(seconds: 2),
            backgroundColor: const Color(0xFF475569),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    }
  }

  /// Dialog konfirmasi setelah scan barcode:
  /// Menampilkan "Anda akan login dengan user [nama siswa]. Jika benar maka next jika salah maka back"
  Future<bool?> _showScanConfirmDialog(String displayName, String username) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(
                color: ExamTheme.primarySoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.person_rounded,
                color: ExamTheme.primaryDeep,
                size: 30,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Konfirmasi Akun Peserta',
              style: TextStyle(
                color: ExamTheme.darkerText,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: ExamTheme.softCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ExamTheme.divider),
              ),
              child: Column(
                children: [
                  const Text(
                    'Anda akan login dengan user:',
                    style: TextStyle(
                      color: ExamTheme.lightText,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    displayName,
                    style: const TextStyle(
                      color: ExamTheme.darkerText,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (displayName != username && username.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '@$username',
                      style: const TextStyle(
                        color: ExamTheme.mutedText,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Apakah data peserta di atas sudah benar?',
              style: TextStyle(
                color: ExamTheme.lightText,
                fontSize: 12.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Back'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ExamTheme.lightText,
                      side: const BorderSide(color: ExamTheme.divider, width: 1.5),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    icon: const Text(
                      'Next',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    label: const Icon(Icons.arrow_forward_rounded, size: 16),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ExamTheme.primaryDeep,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showError(String msg) {
    if (!mounted) return;
    setState(() {
      _errorMsg = msg;
      _isSuspended = false;
    });
  }

  Future<void> _checkSuspendStatus(String username) async {
    final u = username.toLowerCase().trim();
    if (KioskController.isReviewerUsername(u)) {
      return;
    }
    try {
      final uri = Uri.parse(
        '${AppConfig.moodleUrl}/local/dosman_ujian/check_suspend_status.php',
      ).replace(queryParameters: {'username': username});
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        if (data['suspended'] == true && mounted) {
          setState(() => _isSuspended = true);
        }
      }
    } catch (_) {}
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ExamTheme.canvas,
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 290,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFE6F5FC),
                    ExamTheme.canvas,
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                child: FadeTransition(
                  opacity: _fadeAnim,
                  child: SlideTransition(
                    position: _slideAnim,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildHeader(),
                          const SizedBox(height: 22),
                          _buildLoginCard(),
                          const SizedBox(height: 22),
                          _buildFooter(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Header ───────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    return Column(
      children: [
        Container(
          width: 78,
          height: 78,
          decoration: ExamTheme.cardDecoration(
            radius: 22,
            shadows: [
              BoxShadow(
                color: ExamTheme.primary.withValues(alpha: 0.14),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          padding: const EdgeInsets.all(10),
          child: Image.asset(
            'assets/logo_sekolah.png',
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.school_rounded,
              size: 38,
              color: ExamTheme.primaryDeep,
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'SMA NEGERI 1 GIANYAR',
          style: TextStyle(
            color: ExamTheme.darkerText,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: ExamTheme.primarySoft,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_user_rounded, color: ExamTheme.primaryDeep, size: 14),
              SizedBox(width: 6),
              Text(
                'EXAM DOSMAN',
                style: TextStyle(
                  color: ExamTheme.primaryDeep,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Sistem Pengawasan Ujian Online',
          style: TextStyle(
            color: ExamTheme.lightText,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  // ─── Login Card ───────────────────────────────────────────────────────────

  Widget _buildLoginCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
      decoration: ExamTheme.cardDecoration(radius: 24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Masuk Peserta',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: ExamTheme.darkerText,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Gunakan barcode kartu ujian atau akun Moodle Anda',
              style: TextStyle(
                fontSize: 12.5,
                color: ExamTheme.lightText,
              ),
            ),
            const SizedBox(height: 18),
            if (_errorMsg.isNotEmpty) ...[
              _buildErrorAlert(),
              const SizedBox(height: 16),
            ],
            _buildCameraScanHeroButton(),
            const SizedBox(height: 18),
            _buildOrDivider(),
            const SizedBox(height: 18),
            _buildFieldLabel('Username', Icons.person_outline_rounded),
            const SizedBox(height: 7),
            _buildUsernameField(),
            const SizedBox(height: 15),
            _buildFieldLabel('Password', Icons.lock_outline_rounded),
            const SizedBox(height: 7),
            _buildPasswordField(),
            const SizedBox(height: 22),
            _buildLoginButton(),
          ],
        ),
      ),
    );
  }

  /// Tombol utama akses kamera untuk memindai barcode / QR kartu ujian
  Widget _buildCameraScanHeroButton() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [ExamTheme.primaryDeep, ExamTheme.primary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: ExamTheme.primaryButtonShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _isLoading ? null : _scanQrCard,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 13),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Scan Barcode Kartu Ujian',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Buka kamera & arahkan ke kartu ujian',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: Colors.white,
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOrDivider() {
    return const Row(
      children: [
        Expanded(child: Divider(color: ExamTheme.divider, thickness: 1)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'atau masuk manual',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: ExamTheme.mutedText,
            ),
          ),
        ),
        Expanded(child: Divider(color: ExamTheme.divider, thickness: 1)),
      ],
    );
  }

  // ─── Sub-widgets ──────────────────────────────────────────────────────────

  Widget _buildFieldLabel(String text, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 14, color: ExamTheme.lightText),
        const SizedBox(width: 6),
        Text(
          text,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: ExamTheme.darkText,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorAlert() {
    if (_isSuspended) return _buildSuspendedBanner();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: ExamTheme.dangerSoft,
        border: Border.all(color: const Color(0xFFFECACA)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, color: ExamTheme.danger, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _errorMsg,
              style: const TextStyle(
                fontSize: 12.5,
                color: ExamTheme.danger,
                height: 1.45,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuspendedBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ExamTheme.dangerSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.2),
      ),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: ExamTheme.danger.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.block_rounded, color: ExamTheme.danger, size: 24),
          ),
          const SizedBox(height: 10),
          const Text(
            'AKUN ANDA DI-SUSPEND',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF991B1B),
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Akun Anda sedang dinonaktifkan oleh pengawas ujian.\nAnda tidak dapat login sementara akun masih di-suspend.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFB91C1C),
              fontSize: 12,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.support_agent_rounded, color: ExamTheme.danger, size: 16),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Hubungi pengawas ruangan atau tim IT kelas untuk membuka akun Anda.',
                    style: TextStyle(
                      color: Color(0xFF7F1D1D),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsernameField() {
    return TextFormField(
      controller: _userCtrl,
      focusNode: _userFocus,
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.next,
      // emailAddress di-nonaktifkan: banyak keyboard Android auto-capitalize
      // atau auto-correct username sehingga login gagal meski password benar.
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.none,
      autofillHints: const [AutofillHints.username],
      enabled: !_isLoading,
      style: const TextStyle(fontSize: 14, color: ExamTheme.darkerText),
      decoration: _inputDeco(
        hint: 'username atau email Moodle',
        icon: Icons.person_outline_rounded,
      ).copyWith(
        suffixIcon: IconButton(
          icon: const Icon(
            Icons.qr_code_scanner_rounded,
            color: ExamTheme.primaryDeep,
            size: 20,
          ),
          tooltip: 'Scan Barcode Kartu Ujian',
          onPressed: _isLoading ? null : _scanQrCard,
        ),
      ),
      onFieldSubmitted: (_) => _passFocus.requestFocus(),
      validator: (v) => (v == null || v.trim().isEmpty) ? 'Username wajib diisi' : null,
    );
  }

  Widget _buildPasswordField() {
    return TextFormField(
      controller: _passCtrl,
      focusNode: _passFocus,
      obscureText: _obscurePass,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.password],
      enabled: !_isLoading,
      style: const TextStyle(fontSize: 14, color: ExamTheme.darkerText),
      decoration: _inputDeco(
        hint: 'password akun Moodle',
        icon: Icons.lock_outline_rounded,
      ).copyWith(
        suffixIcon: IconButton(
          icon: Icon(
            _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            color: ExamTheme.mutedText,
            size: 19,
          ),
          onPressed: () => setState(() => _obscurePass = !_obscurePass),
        ),
      ),
      onFieldSubmitted: (_) => _doLogin(),
      validator: (v) => (v == null || v.isEmpty) ? 'Password wajib diisi' : null,
    );
  }

  InputDecoration _inputDeco({required String hint, required IconData icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: ExamTheme.mutedText, fontSize: 13),
      prefixIcon: Icon(icon, color: ExamTheme.lightText, size: 18),
      filled: true,
      fillColor: ExamTheme.softCard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ExamTheme.divider, width: 1.2),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ExamTheme.divider, width: 1.2),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ExamTheme.primary, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ExamTheme.danger, width: 1.4),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ExamTheme.danger, width: 1.8),
      ),
      errorStyle: const TextStyle(fontSize: 11, color: ExamTheme.danger),
    );
  }

  Widget _buildLoginButton() {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _doLogin,
        style: ElevatedButton.styleFrom(
          backgroundColor: ExamTheme.navy,
          disabledBackgroundColor: ExamTheme.navy.withValues(alpha: 0.55),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _isLoading
            ? const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Memproses...',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ],
              )
            : const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.login_rounded, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Masuk ke Ujian',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ─── Footer ───────────────────────────────────────────────────────────────

  Widget _buildFooter() {
    return Column(
      children: [
        const Text(
          'EXAM DOSMAN • SMA Negeri 1 Gianyar',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: ExamTheme.lightText,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$kAppVersionFull — Sistem Ujian Terkelola',
          style: const TextStyle(
            fontSize: 10.5,
            color: ExamTheme.mutedText,
          ),
        ),
      ],
    );
  }
}
