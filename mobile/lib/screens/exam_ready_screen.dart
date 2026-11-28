// ===========================
// DOSMAN UJIAN - Exam Ready Screen
// Informasi ujian + aturan lockdown sebelum mulai
// ===========================

import 'package:flutter/material.dart';
import '../models/quiz.dart';
import '../services/auth_service.dart';
import '../services/exam_service.dart';
import '../services/kiosk_controller.dart';
import '../services/offline_quiz_service.dart';
import '../theme/exam_theme.dart';
import '../widgets/proctor_rescue_dialog.dart';
import 'offline_quiz_screen.dart';

class ExamReadyScreen extends StatefulWidget {
  final Quiz quiz;
  final int  courseId;

  const ExamReadyScreen({
    super.key,
    required this.quiz,
    required this.courseId,
  });

  @override
  State<ExamReadyScreen> createState() => _ExamReadyScreenState();
}

class _ExamReadyScreenState extends State<ExamReadyScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  late Animation<double>   _fadeAnim;
  late Animation<Offset>   _slideAnim;

  bool   _rulesAccepted = false;
  bool   _isStarting    = false;
  String _username      = '';
  int    _userId        = 0;

  @override
  void initState() {
    super.initState();

    _animCtrl = AnimationController(
      vsync:    this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end:   Offset.zero,
    ).animate(CurvedAnimation(parent: _animCtrl, curve: Curves.easeOut));

    _animCtrl.forward();
    _loadUserInfo();
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUserInfo() async {
    final fullname = await AuthService.getFullname();
    final userId   = await AuthService.getUserId();
    if (mounted) {
      setState(() {
        _username = fullname;
        _userId   = userId;
      });
    }
  }

  // ─── Mulai Ujian ─────────────────────────────────────────────────────────────

  Future<void> _startExam() async {
    if (!_rulesAccepted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Centang persetujuan aturan ujian terlebih dahulu.',
          ),
          backgroundColor: const Color(0xFFDC2626),
          behavior:        SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      );
      return;
    }

    final confirmed = await _showStartConfirmDialog();
    if (confirmed != true || !mounted) return;

    final securityOk = await _verifyPreExamSecurity();
    if (!securityOk || !mounted) return;

    setState(() => _isStarting = true);

    final userId = _userId > 0 ? _userId : await AuthService.getUserId();
    if (userId == 0) {
      if (!mounted) return;
      setState(() => _isStarting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal memulai ujian: data pengguna tidak tersedia.')),
      );
      return;
    }

    // Tolak pembukaan kuis ke-2 jika masih ada kuis lain yang sedang aktif dikerjakan.
    final activePkg = await OfflineQuizService.findActiveInProgressPackage(userId);
    if (!mounted) return;
    if (activePkg != null && activePkg.quizId != widget.quiz.id) {
      setState(() => _isStarting = false);
      final goResume = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: ExamTheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Row(
            children: [
              Icon(Icons.lock_clock_rounded, color: ExamTheme.primaryDeep, size: 22),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Selesaikan Ujian Aktif Terlebih Dahulu',
                  style: TextStyle(
                    color: ExamTheme.darkerText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'Anda sedang mengerjakan "${activePkg.quizName}". '
            'Siswa tidak diizinkan membuka atau mengerjakan dua ujian sekaligus.\n\n'
            'Selesaikan ujian yang sedang berlangsung terlebih dahulu.',
            style: const TextStyle(color: ExamTheme.darkText, fontSize: 13, height: 1.5),
          ),
          actions: [
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: ExamTheme.primaryDeep,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Lanjutkan Ujian Aktif'),
            ),
          ],
        ),
      );
      if (goResume == true && mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          OfflineQuizScreen.routeForPackage(activePkg, fallbackUserId: userId),
          (route) => false,
        );
      }
      return;
    }

    // Cek status sesi — apakah siswa masih terblokir dari sesi sebelumnya
    try {
      final sessionInfo = await ExamService.registerSession(
        userId:   userId,
        quizId:   widget.quiz.id,
        courseId: widget.courseId,
      );
      if (sessionInfo.isBlocked) {
        if (!mounted) return;
        setState(() => _isStarting = false);
        _showBlockedDialog(sessionInfo.message);
        return;
      }
    } catch (_) {
      // Jika gagal cek, biarkan lanjut (jangan blokir tanpa sebab)
    }

    if (!mounted) return;

    setState(() => _isStarting = false);

    // Cek apakah sudah ada jawaban tersimpan permanen di HP untuk kuis ini.
    // Jawaban tidak pernah dihapus otomatis kecuali siswa memilih "Hapus Jawaban Lama".
    var discardSavedAnswers = false;
    final existing = await OfflineQuizService.loadSavedPackage(
      userId: userId,
      quizId: widget.quiz.id,
    );
    if (!mounted) return;
    if (existing != null && existing.questions.isNotEmpty) {
      final choice = await _showExistingPackageDialog(existing);
      if (!mounted || choice == null) return;
      if (choice == 'rescue') {
        await ProctorRescueDialog.show(context, pkg: existing);
        return;
      }
      if (choice == 'discard') {
        final confirmDelete = await _confirmDiscardSavedAnswers();
        if (!mounted || confirmDelete != true) return;
        discardSavedAnswers = true;
      }
    }

    // Navigasi ke OfflineQuizScreen (Semi-Offline untuk Android & iOS)
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OfflineQuizScreen(
          quiz:     widget.quiz,
          courseId: widget.courseId,
          userId:   userId,
          discardSavedAnswers: discardSavedAnswers,
        ),
      ),
    );
  }

  Future<String?> _showExistingPackageDialog(OfflineQuizPackage existing) {
    final answered = existing.answeredCount;
    final total = existing.questions.length;
    final isExpired = OfflineQuizService.isPackageTimeExpired(existing);
    final isReadyToSubmit =
        existing.submissionStatus == OfflineSubmissionStatus.lockedPending ||
        existing.submissionStatus == OfflineSubmissionStatus.serverEmptyWarning ||
        isExpired;
    final String statusLabel;
    switch (existing.submissionStatus) {
      case OfflineSubmissionStatus.lockedPending:
        statusLabel = 'Terkunci & belum terkirim ke server';
        break;
      case OfflineSubmissionStatus.serverEmptyWarning:
        statusLabel = 'Arsip tersimpan (belum masuk ke server)';
        break;
      case OfflineSubmissionStatus.submittedVerified:
        statusLabel = 'Arsip jawaban sudah terkirim ke server';
        break;
      case OfflineSubmissionStatus.inProgress:
        statusLabel = isExpired
            ? 'Waktu habis & belum terkirim ke server'
            : 'Sesi sedang berlangsung';
        break;
    }

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ExamTheme.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.save_rounded,
                color: ExamTheme.primaryDeep,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Jawaban Tersimpan Ditemukan',
                style: TextStyle(
                  color: ExamTheme.darkerText,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Terdapat jawaban tersimpan di HP untuk "${existing.quizName}" '
          '($answered / $total soal).\nStatus: $statusLabel.\n\n'
          'Jawaban lokal tetap disimpan permanen selama aplikasi tidak di-uninstall, '
          'kecuali Anda memilih menghapusnya untuk mengerjakan ulang kuis ini.',
          style: const TextStyle(color: ExamTheme.darkText, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(
              existing.isArchived ? 'Batal (Pertahankan Jawaban Lama)' : 'Batal',
              style: const TextStyle(color: ExamTheme.lightText),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text(
              'Hapus Jawaban Lama & Kerjakan Baru',
              style: TextStyle(color: ExamTheme.danger, fontWeight: FontWeight.w700),
            ),
          ),
          if (existing.answeredCount > 0 && isReadyToSubmit)
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'rescue'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
              icon: const Icon(Icons.shield_rounded, color: Colors.white, size: 17),
              label: const Text(
                'Kirim Darurat (Kode Proktor)',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
          if (existing.needsSubmission)
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, 'resume'),
              style: ElevatedButton.styleFrom(
                backgroundColor: isReadyToSubmit
                    ? const Color(0xFF16A34A)
                    : ExamTheme.primaryDeep,
                foregroundColor: Colors.white,
              ),
              child: Text(isReadyToSubmit ? 'Kirim Jawaban' : 'Lanjutkan'),
            ),
        ],
      ),
    );
  }

  Future<bool?> _confirmDiscardSavedAnswers() {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.2),
        ),
        title: const Text(
          'Hapus Jawaban Lama?',
          style: TextStyle(
            color: ExamTheme.danger,
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: const Text(
          'Jawaban lokal yang tersimpan untuk kuis ini akan dihapus permanen agar Anda bisa mengerjakan kuis dari awal. Yakin lanjutkan?',
          style: TextStyle(color: ExamTheme.darkText, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal', style: TextStyle(color: ExamTheme.lightText)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: ExamTheme.danger),
            child: const Text('Ya, Hapus Jawaban Lama'),
          ),
        ],
      ),
    );
  }

  Future<bool> _verifyPreExamSecurity() async {
    final username = (await AuthService.getUsername()).toLowerCase().trim();
    final isReviewer = KioskController.instance.isReviewer || KioskController.isReviewerUsername(username);

    if (!isReviewer) {
      // 1. Virtual Machine (VMOS, VPhone, dll.)
      final isVm = await KioskController.instance.checkVirtualEnvironment();
      if (isVm) {
        final detail = await KioskController.instance.getVirtualEnvironmentDetail();
        if (!mounted) return false;
        _showSecurityWarningDialog(
          title: 'Virtual Machine Terdeteksi',
          message: 'Aplikasi terdeteksi berjalan di dalam Virtual Machine / Emulator (VMOS, VPhone, dll).\n\n'
              'Ujian WAJIB dikerjakan langsung di sistem HP fisik utama Anda.'
              '${detail.isNotEmpty ? '\n\nKode: $detail' : ''}',
          icon: Icons.warning_amber_rounded,
        );
        return false;
      }

      // 2. Ruang Ganda / Aplikasi Kloning (Dual Apps, Parallel Space, dll.)
      final isCloned = await KioskController.instance.checkClonedApp();
      if (isCloned && mounted) {
        _showSecurityWarningDialog(
          title: 'Aplikasi Kloning Terdeteksi',
          message: 'Aplikasi terdeteksi berjalan di Ruang Ganda / Aplikasi Kloning (Dual App, Parallel Space, Island, dll).\n\n'
              'Buka aplikasi di profil/ruang utama HP Anda.',
          icon: Icons.content_copy,
        );
        return false;
      }
    }

    // 3. Split Screen / Floating Window
    final isSplit = await KioskController.instance.isSplitScreenActive();
    if (isSplit && mounted) {
      _showSecurityWarningDialog(
        title: 'Layar Terbagi Terdeteksi',
        message: 'Tampilan layar belah (Split Screen) atau jendela mengambang aktif. Ubah ke layar penuh (Full Screen) sebelum memulai ujian.',
        icon: Icons.splitscreen,
      );
      return false;
    }

    // 4. Bluetooth Audio
    final hasBtAudio = await KioskController.instance.checkBluetoothAudio();
    if (hasBtAudio && mounted) {
      _showSecurityWarningDialog(
        title: 'Audio Bluetooth Terdeteksi',
        message: 'Perangkat kamu terhubung ke earphone / headset Bluetooth. Harap lepaskan dan matikan koneksi Bluetooth sebelum memulai ujian.',
        icon: Icons.headset_off,
      );
      return false;
    }

    return true;
  }

  void _showSecurityWarningDialog({
    required String title,
    required String message,
    required IconData icon,
  }) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFFECACA), width: 1.2),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ExamTheme.dangerSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: ExamTheme.danger, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: ExamTheme.darkerText,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(
            color: ExamTheme.darkText,
            fontSize: 13,
            height: 1.55,
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: ExamTheme.danger,
              foregroundColor: Colors.white,
            ),
            child: const Text('Saya Mengerti'),
          ),
        ],
      ),
    );
  }

  void _showBlockedDialog(String reason) {
    final body = reason.isNotEmpty
        ? reason
        : 'Sesi ujian Anda diblokir karena aplikasi terdeteksi keluar saat ujian berlangsung.\n\n'
          'Anda tidak dapat mengikuti ujian sampai guru pengawas membuka blokir sesi Anda.';

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ExamTheme.dangerSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.block_rounded, color: ExamTheme.danger, size: 22),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Sesi Diblokir',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ExamTheme.danger,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          body,
          style: const TextStyle(fontSize: 13, color: ExamTheme.darkText, height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup', style: TextStyle(color: ExamTheme.lightText)),
          ),
        ],
      ),
    );
  }

  Future<bool?> _showStartConfirmDialog() {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ExamTheme.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.lock_outline_rounded,
                color: ExamTheme.primaryDeep,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Masuk Mode Lockdown',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: ExamTheme.darkerText,
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          'Setelah masuk, aplikasi akan:\n\n'
          '• Mencegah screenshot dan rekaman layar\n'
          '• Memblokir salin/tempel teks\n'
          '• Melaporkan jika aplikasi ditinggalkan\n'
          '• Memantau sesi ujian secara real-time\n\n'
          'Pastikan Anda siap sebelum memulai.',
          style: TextStyle(
            fontSize: 13,
            color: ExamTheme.darkText,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(
              'Batal',
              style: TextStyle(color: ExamTheme.lightText),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: ExamTheme.primaryDeep,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Mulai Sekarang',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ExamTheme.canvas,
      appBar: _buildAppBar(),
      body: FadeTransition(
        opacity: _fadeAnim,
        child: SlideTransition(
          position: _slideAnim,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_username.isNotEmpty) ...[
                  _buildStudentInfo(),
                  const SizedBox(height: 14),
                ],
                _buildQuizHeroCard(),
                const SizedBox(height: 14),
                _buildQuickStatsRow(),
                const SizedBox(height: 16),
                _buildLockdownRules(),
                const SizedBox(height: 18),
                _buildAgreementCheckbox(),
                const SizedBox(height: 20),
                _buildStartButton(),
                const SizedBox(height: 12),
                const Center(
                  child: Text(
                    'Semua aktivitas selama ujian dipantau secara real-time.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: ExamTheme.mutedText,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── AppBar ───────────────────────────────────────────────────────────────────

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: ExamTheme.surface,
      foregroundColor: ExamTheme.darkerText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: const Text(
        'Persiapan Ujian',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: ExamTheme.darkerText,
        ),
      ),
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: ExamTheme.divider),
      ),
    );
  }

  // ─── Student Info ─────────────────────────────────────────────────────────────

  Widget _buildStudentInfo() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: ExamTheme.cardDecoration(
        color: ExamTheme.primarySoft,
        radius: 14,
        shadows: ExamTheme.softShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.person_outline_rounded,
              color: ExamTheme.primaryDeep,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Peserta Ujian',
                  style: TextStyle(
                    fontSize: 11,
                    color: ExamTheme.primaryDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _username,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ExamTheme.darkerText,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Hero Card (CourseInfoScreen Style) ──────────────────────────────────────

  Widget _buildQuizHeroCard() {
    return Container(
      width: double.infinity,
      decoration: ExamTheme.cardDecoration(radius: 20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 122,
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFE0F4FD), Color(0xFFF3F8FC)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'Paket Ujian Terkunci',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: ExamTheme.primaryDeep,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Baca instruksi & siapkan koneksi sebelum memulai',
                        style: TextStyle(
                          fontSize: 12,
                          color: ExamTheme.lightText,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Image.asset(
                  'assets/design_course/webInterFace.png',
                  width: 104,
                  height: 98,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.quiz_outlined,
                    size: 48,
                    color: ExamTheme.primaryDeep,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.quiz.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ExamTheme.darkerText,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 14,
                      color: ExamTheme.lightText,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.quiz.scheduleLabel,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ExamTheme.lightText,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                if (widget.quiz.intro.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: ExamTheme.divider),
                  const SizedBox(height: 12),
                  Text(
                    widget.quiz.intro,
                    style: const TextStyle(
                      fontSize: 13,
                      color: ExamTheme.darkText,
                      height: 1.55,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── 3-Tile Quick Stats Row (DesignCourse getTimeBoxUI Style) ────────────────

  Widget _buildQuickStatsRow() {
    final attemptsText = widget.quiz.attempts > 0 ? '${widget.quiz.attempts}x' : '1x';
    return Row(
      children: [
        Expanded(
          child: _buildStatTile(
            icon: Icons.timer_outlined,
            value: widget.quiz.timeLimitLabel,
            label: 'Durasi',
            accent: ExamTheme.primaryDeep,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildStatTile(
            icon: Icons.replay_rounded,
            value: attemptsText,
            label: 'Percobaan',
            accent: const Color(0xFF6D28D9),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildStatTile(
            icon: Icons.shield_outlined,
            value: 'Aktif',
            label: 'Lockdown',
            accent: ExamTheme.success,
          ),
        ),
      ],
    );
  }

  Widget _buildStatTile({
    required IconData icon,
    required String value,
    required String label,
    required Color accent,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      decoration: ExamTheme.cardDecoration(
        radius: 16,
        shadows: ExamTheme.softShadow,
      ),
      child: Column(
        children: [
          Icon(icon, size: 19, color: accent),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: ExamTheme.lightText,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Lockdown Rules ───────────────────────────────────────────────────────────

  Widget _buildLockdownRules() {
    const rules = [
      (
        icon: Icons.screenshot_monitor_outlined,
        title: 'Screenshot Diblokir',
        desc: 'Layar dilindungi — tidak bisa di-screenshot atau direkam.',
      ),
      (
        icon: Icons.content_paste_off_rounded,
        title: 'Copy/Paste Dinonaktifkan',
        desc: 'Menyalin teks soal atau jawaban tidak diperbolehkan.',
      ),
      (
        icon: Icons.stay_current_portrait_rounded,
        title: 'Jangan Minimize Aplikasi',
        desc: 'Membuka aplikasi lain atau melepas sematan layar akan tercatat.',
      ),
      (
        icon: Icons.wifi_tethering_rounded,
        title: 'Pemantauan Koneksi',
        desc: 'Jawaban tetap tersimpan aman di HP dan dikirim saat sinyal stabil.',
      ),
      (
        icon: Icons.visibility_outlined,
        title: 'Dipantau Real-Time',
        desc: 'Status sesi ujian terhubung ke panel pengawas ruangan.',
      ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: ExamTheme.cardDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ExamTheme.warningSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.gpp_good_outlined,
                  color: ExamTheme.warning,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'Aturan Mode Lockdown',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: ExamTheme.darkerText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...rules.map(
            (rule) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: ExamTheme.softCard,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      rule.icon,
                      size: 16,
                      color: ExamTheme.primaryDeep,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rule.title,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: ExamTheme.darkerText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rule.desc,
                          style: const TextStyle(
                            fontSize: 12,
                            color: ExamTheme.lightText,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Agreement Checkbox ───────────────────────────────────────────────────────

  Widget _buildAgreementCheckbox() {
    return GestureDetector(
      onTap: () => setState(() => _rulesAccepted = !_rulesAccepted),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(15),
        decoration: ExamTheme.cardDecoration(
          color: _rulesAccepted ? ExamTheme.successSoft : ExamTheme.surface,
          radius: 16,
          shadows: ExamTheme.softShadow,
          border: Border.all(
            color: _rulesAccepted ? const Color(0xFF86EFAC) : ExamTheme.divider,
            width: 1.4,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: _rulesAccepted
                    ? const Color(0xFF16A34A)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: _rulesAccepted
                      ? const Color(0xFF16A34A)
                      : ExamTheme.mutedText,
                  width: 1.8,
                ),
              ),
              child: _rulesAccepted
                  ? const Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: Colors.white,
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Saya memahami dan menyetujui aturan ujian di atas. '
                'Saya siap mengerjakan ujian dengan jujur dan tidak akan '
                'mencoba melakukan kecurangan.',
                style: TextStyle(
                  fontSize: 13,
                  color: ExamTheme.darkText,
                  fontWeight: FontWeight.w500,
                  height: 1.55,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Start Button ─────────────────────────────────────────────────────────────

  Widget _buildStartButton() {
    return Container(
      width: double.infinity,
      height: 54,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow:
            (!_isStarting && _rulesAccepted) ? ExamTheme.primaryButtonShadow : null,
      ),
      child: ElevatedButton(
        onPressed: (_isStarting || !_rulesAccepted) ? null : _startExam,
        style: ElevatedButton.styleFrom(
          backgroundColor: ExamTheme.primaryDeep,
          disabledBackgroundColor: ExamTheme.chipBg,
          foregroundColor: Colors.white,
          disabledForegroundColor: ExamTheme.mutedText,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: _isStarting
            ? const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Memuat Ujian...',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              )
            : const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 19),
                  SizedBox(width: 8),
                  Text(
                    'Mulai Ujian (Mode Lockdown)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
