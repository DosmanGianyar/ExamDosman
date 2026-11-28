// ===========================
// DOSMAN UJIAN - Course List Screen
// Daftar course yang diikuti siswa
// ===========================

import 'dart:async';
import 'package:flutter/material.dart';
import '../models/course.dart';
import '../models/quiz.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/exam_service.dart';
import '../services/kiosk_controller.dart';
import '../services/offline_quiz_service.dart';
import '../theme/exam_theme.dart';
import '../widgets/course_card.dart';
import '../widgets/exit_password_dialog.dart';
import '../widgets/proctor_rescue_dialog.dart';
import 'blocked_screen.dart';
import 'quiz_list_screen.dart';
import 'offline_quiz_screen.dart';
import 'login_screen.dart';

class CourseListScreen extends StatefulWidget {
  const CourseListScreen({super.key});

  @override
  State<CourseListScreen> createState() => _CourseListScreenState();
}

class _CourseListScreenState extends State<CourseListScreen> {
  List<Course> _courses     = [];
  bool         _isLoading   = true;
  String       _errorMsg    = '';
  String       _searchQuery = '';
  String       _fullname    = 'Siswa';
  String       _department  = '';
  int          _userId      = 0;
  final Map<int, ({int finished, int inProgress})> _courseStats = {};
  List<OfflineQuizPackage> _unsentPackages = [];
  bool _autoResumingActiveQuiz = false;

  final _searchCtrl = TextEditingController();
  Timer? _pingTimer;

  @override
  void initState() {
    super.initState();
    _init();
    // Perbarui status di dashboard setiap 60 detik selama siswa di layar ini
    _pingTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) async {
        final alive = await ExamService.pingAppLogin();
        if (alive || !mounted) return;

        final uid = _userId > 0 ? _userId : await AuthService.getUserId();
        if (uid > 0) {
          final blockRes = await ExamService.checkBlocked(userId: uid);
          if (!mounted) return;
          if (blockRes.reachable && blockRes.blocked) {
            _pingTimer?.cancel();
            await AuthService.saveBlockedStatus(true);
            await AuthService.saveSuspendedByAdmin(true);
            await KioskController.instance.unlock();
            if (!mounted) return;
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(
                builder: (_) => BlockedScreen(userId: uid, reason: blockRes.reason),
              ),
              (route) => false,
            );
            return;
          }
        }

        final recovery = await AuthService.ensureValidSessionAfterUnblock();
        if (!mounted) return;
        if (recovery == SessionRecoveryOutcome.restored) {
          ExamService.pingAppLogin().ignore();
          return;
        }
        if (recovery == SessionRecoveryOutcome.transientError) {
          return;
        }

        await KioskController.instance.unlock();
        await AuthService.logout();
        await AuthService.saveSuspendedByAdmin(true);
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      },
    );
  }

  @override
  void dispose() {
    _pingTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ─── Init: load nama user + courses ─────────────────────────────────────────

  Future<void> _init() async {
    final fullname = await AuthService.getFullname();
    final department = await AuthService.getDepartment();
    final userId = await AuthService.getUserId();
    if (mounted) {
      setState(() {
        _fullname = fullname;
        _department = department;
      });
    }
    _fetchUserDepartmentIfNeeded(userId);
    if (!mounted) return;
    if (userId > 0) {
      final suspended = await OfflineQuizScreen.handleUncleanExamExitIfAny(
        context,
        userId: userId,
      );
      if (suspended || !mounted) return;
      final activePkg =
          await OfflineQuizService.findActiveInProgressPackage(userId);
      if (!mounted) return;
      if (activePkg != null) {
        _autoResumingActiveQuiz = true;
        Navigator.of(context).pushAndRemoveUntil(
          OfflineQuizScreen.routeForPackage(activePkg, fallbackUserId: userId),
          (route) => false,
        );
        return;
      }
    }
    await KioskController.instance.lock(userId: userId);
    await _loadCourses();
    await _checkPendingOfflineSubmissions(userId);
  }

  Future<void> _fetchUserDepartmentIfNeeded(int userId) async {
    if (userId <= 0) return;
    try {
      final res = await ApiService.call('core_user_get_users_by_field', {
        'field': 'id',
        'values[0]': userId,
      });
      if (res is List && res.isNotEmpty && res.first is Map<String, dynamic>) {
        final u = res.first as Map<String, dynamic>;
        final dept = (u['department'] as String? ?? '').trim();
        final full = (u['fullname'] as String? ?? '').trim();
        if (dept.isNotEmpty) {
          await AuthService.saveDepartment(dept);
        }
        if (mounted && (dept.isNotEmpty || full.isNotEmpty)) {
          setState(() {
            if (dept.isNotEmpty) _department = dept;
            if (full.isNotEmpty) _fullname = full;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _refreshUnsentPackages([int? uid]) async {
    final effectiveId = (uid != null && uid > 0)
        ? uid
        : (_userId > 0 ? _userId : await AuthService.getUserId());
    if (effectiveId <= 0) return;
    final unsent = await OfflineQuizService.findUnsentPackages(effectiveId);
    if (!mounted) return;
    setState(() => _unsentPackages = unsent);
  }

  Future<void> _openOfflineQuizForPackage(OfflineQuizPackage pkg) async {
    final dummyQuiz = Quiz(
      id: pkg.quizId,
      coursemodule: 0,
      course: pkg.courseId,
      name: pkg.quizName,
      intro: '',
      timeopen: 0,
      timeclose: pkg.endTimeEpochSec,
      timelimit: 0,
      attempts: 1,
      gradepass: 0,
      grade: 100,
      visible: true,
    );
    final effectiveId = pkg.userId > 0 ? pkg.userId : _userId;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OfflineQuizScreen(
          quiz: dummyQuiz,
          courseId: pkg.courseId,
          userId: effectiveId,
        ),
      ),
    );
    await _refreshUnsentPackages(effectiveId);
  }

  Future<void> _checkPendingOfflineSubmissions(int userId) async {
    if (!mounted || userId <= 0 || _autoResumingActiveQuiz) return;
    final unsent = await OfflineQuizService.findUnsentPackages(userId);
    if (!mounted || _autoResumingActiveQuiz) return;

    // Jika masih ada paket inProgress yang waktunya belum habis, langsung lanjutkan ke layar kuis.
    final activeIdx = unsent.indexWhere(
      (p) =>
          p.submissionStatus == OfflineSubmissionStatus.inProgress &&
          !OfflineQuizService.isPackageTimeExpired(p),
    );
    if (activeIdx != -1) {
      final activePkg = unsent[activeIdx];
      _autoResumingActiveQuiz = true;
      Navigator.of(context).pushAndRemoveUntil(
        OfflineQuizScreen.routeForPackage(activePkg, fallbackUserId: userId),
        (route) => false,
      );
      return;
    }

    setState(() => _unsentPackages = unsent);
    if (unsent.isEmpty) return;

    final pkg = unsent.first;
    final answered = pkg.answeredCount;
    final isLockedPending = pkg.submissionStatus == OfflineSubmissionStatus.lockedPending;
    final isServerWarning = pkg.submissionStatus == OfflineSubmissionStatus.serverEmptyWarning;
    final isExpired = OfflineQuizService.isPackageTimeExpired(pkg);
    final isReadyToSubmit = isLockedPending || isServerWarning || isExpired;

    final actionChoice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: isServerWarning
                ? const Color(0xFFFCA5A5)
                : isReadyToSubmit
                    ? const Color(0xFFFDE68A)
                    : const Color(0xFFBFDBFE),
            width: 1.4,
          ),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isServerWarning
                    ? ExamTheme.dangerSoft
                    : isReadyToSubmit
                        ? ExamTheme.warningSoft
                        : ExamTheme.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                isLockedPending || isServerWarning
                    ? Icons.lock_clock_rounded
                    : isExpired
                        ? Icons.timer_off_rounded
                        : Icons.play_circle_outline_rounded,
                color: isServerWarning
                    ? ExamTheme.danger
                    : isReadyToSubmit
                        ? ExamTheme.warning
                        : ExamTheme.primaryDeep,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isLockedPending || isServerWarning
                    ? 'Jawaban Terkunci Belum Terkirim'
                    : isExpired
                        ? 'Waktu Ujian Habis — Kirim Jawaban'
                        : 'Ujian Sedang Berlangsung',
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
          isServerWarning
              ? 'Jawaban "${pkg.quizName}" ($answered/${pkg.questions.length} soal) tersimpan di HP ini, namun server Moodle mencatat 0 jawaban masuk.\n\n'
                  'Gunakan "Kode Proktor" untuk mengirim jawaban darurat ke server.'
              : isLockedPending
                  ? 'Ditemukan jawaban ujian "${pkg.quizName}" ($answered/${pkg.questions.length} soal) yang sudah dikunci dan tersimpan permanen di HP ini.\n\n'
                      'Anda dapat mengirim langsung atau memakai Kode Kirim Darurat Proktor.'
                  : isExpired
                      ? 'Waktu ujian "${pkg.quizName}" ($answered/${pkg.questions.length} soal tersimpan) sudah habis.\n\n'
                          'Tekan "Kirim Jawaban" untuk mengirim jawaban ke server, atau gunakan "Kode Proktor" jika mengalami kendala jaringan.'
                      : 'Sesi ujian "${pkg.quizName}" ($answered/${pkg.questions.length} soal tersimpan) masih berlangsung.\n\n'
                          'Tekan "Lanjutkan" untuk melanjutkan pengerjaan ujian.',
          style: const TextStyle(color: ExamTheme.darkText, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Nanti', style: TextStyle(color: ExamTheme.lightText)),
          ),
          if (answered > 0 && isReadyToSubmit)
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'rescue'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
              icon: const Icon(Icons.shield_rounded, color: Colors.white, size: 17),
              label: const Text('Kode Proktor', style: TextStyle(color: Colors.white)),
            ),
          if (pkg.needsSubmission)
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'direct'),
              style: ElevatedButton.styleFrom(
                backgroundColor: isReadyToSubmit
                    ? const Color(0xFF16A34A)
                    : ExamTheme.primaryDeep,
                foregroundColor: Colors.white,
              ),
              icon: Icon(
                isReadyToSubmit ? Icons.send_rounded : Icons.play_arrow_rounded,
                size: 18,
              ),
              label: Text(isReadyToSubmit ? 'Kirim Jawaban' : 'Lanjutkan'),
            ),
        ],
      ),
    );

    if (!mounted) return;
    if (actionChoice == 'direct') {
      await _openOfflineQuizForPackage(pkg);
    } else if (actionChoice == 'rescue') {
      await ProctorRescueDialog.show(context, pkg: pkg);
      await _refreshUnsentPackages(userId);
    }
  }

  // ─── Load Courses ─────────────────────────────────────────────────────────────

  Future<void> _loadCourses() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMsg  = '';
    });

    try {
      final userId  = await AuthService.getUserId();
      final raw     = await ApiService.getCourses(userId);
      final courses = raw
          .map((c) => Course.fromJson(c as Map<String, dynamic>))
          .where((c) => c.visible)
          .toList();

      // Urutkan berdasarkan nama
      courses.sort((a, b) => a.fullname.compareTo(b.fullname));

      if (!mounted) return;
      setState(() {
        _userId    = userId;
        _courses   = courses;
        _isLoading = false;
      });
      _loadCourseStats(userId, courses);
      _refreshUnsentPackages(userId);
    } on TokenExpiredException {
      await KioskController.instance.unlock();
      await AuthService.logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg  = e.message;
        _isLoading = false;
      });
    } on NetworkException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg  = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg  = 'Gagal memuat daftar course: $e';
        _isLoading = false;
      });
    }
  }

  // ─── Filter ───────────────────────────────────────────────────────────────────

  List<Course> get _filteredCourses {
    if (_searchQuery.isEmpty) return _courses;
    final q = _searchQuery.toLowerCase();
    return _courses.where((c) {
      return c.fullname.toLowerCase().contains(q) ||
             c.shortname.toLowerCase().contains(q) ||
             c.categoryname.toLowerCase().contains(q);
    }).toList();
  }

  // ─── Logout ───────────────────────────────────────────────────────────────────

  Future<void> _logout() async {
    final fetch = await KioskController.instance.fetchExitPassword();
    if (!fetch.success) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tidak dapat memverifikasi password keluar. Periksa sinyal Wi-Fi.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }

    if (!mounted) return;
    bool? confirmed;
    if (fetch.password.isNotEmpty) {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const ExitPasswordDialog(),
      );
    } else {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Keluar',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          content: const Text('Yakin ingin keluar dari aplikasi?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text(
                'Batal',
                style: TextStyle(color: Color(0xFF6B7280)),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text('Keluar'),
            ),
          ],
        ),
      );
    }

    if (confirmed == true) {
      await KioskController.instance.unlock();
      await AuthService.logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  Future<void> _loadCourseStats(int userId, List<Course> courses) async {
    if (userId <= 0 || courses.isEmpty) return;
    try {
      final rawQuizzes = await ApiService.getQuizzesForCourses(
        courses.map((c) => c.id).toList(),
      );
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      const daySec = 86400;

      final relevantQuizzes = <({int quizId, int courseId})>[];
      final quizById = <int, Map<String, dynamic>>{};
      final statsByCourse = <int, ({int finished, int inProgress})>{};
      final checkedCourseIds = <int>{};
      Quiz? serverActiveQuiz;

      for (final q in rawQuizzes) {
        final visible = q['visible'] == 1 || q['visible'] == true;
        if (!visible) continue;
        final qid = (q['id'] as num?)?.toInt() ?? 0;
        final cid = (q['course'] as num?)?.toInt() ?? 0;
        if (qid <= 0 || cid <= 0) continue;

        final timeOpen = (q['timeopen'] as num?)?.toInt() ?? 0;
        final timeClose = (q['timeclose'] as num?)?.toInt() ?? 0;
        final openOk = timeOpen == 0 || nowSec >= timeOpen;
        final closeRecentOrOpen = timeClose == 0 || nowSec <= (timeClose + daySec);
        if (openOk && closeRecentOrOpen) {
          relevantQuizzes.add((quizId: qid, courseId: cid));
          quizById[qid] = q;
        }
      }

      if (relevantQuizzes.isNotEmpty) {
        var nextIdx = 0;
        final workerCount = relevantQuizzes.length < 2 ? relevantQuizzes.length : 2;
        Future<void> worker() async {
          while (true) {
            if (nextIdx >= relevantQuizzes.length) break;
            final item = relevantQuizzes[nextIdx++];
            try {
              final attempts = await ApiService.getUserQuizAttempts(item.quizId, userId);
              checkedCourseIds.add(item.courseId);
              int fin = 0;
              int inp = 0;
              for (final a in attempts) {
                final st = (a['state'] as String? ?? '').toLowerCase();
                if (st == 'finished' || st == 'overdue') {
                  fin++;
                } else if (st == 'inprogress') {
                  inp++;
                  if (serverActiveQuiz == null) {
                    final quizMap = quizById[item.quizId];
                    if (quizMap != null) {
                      final timeStart = (a['timestart'] as num?)?.toInt() ?? 0;
                      final timeLimit = (quizMap['timelimit'] as num?)?.toInt() ?? 0;
                      final timeClose = (quizMap['timeclose'] as num?)?.toInt() ?? 0;
                      int endEpoch = 0;
                      if (timeStart > 0 && timeLimit > 0) {
                        final limitEnd = timeStart + timeLimit;
                        endEpoch = (timeClose > 0 && timeClose < limitEnd)
                            ? timeClose
                            : limitEnd;
                      } else if (timeClose > 0) {
                        endEpoch = timeClose;
                      }
                      final nowServer = ApiService.hasServerClockSync
                          ? ApiService.serverNowEpochSec
                          : nowSec;
                      final aliveOnServer = endEpoch == 0 ||
                          OfflineQuizService.computeEffectiveRemainingSec(
                                endTimeEpochSec: endEpoch,
                                nowServerEpochSec: nowServer,
                              ) >
                              0;
                      if (aliveOnServer) {
                        final localPkg =
                            await OfflineQuizService.loadSavedPackage(
                          userId: userId,
                          quizId: item.quizId,
                        );
                        if (localPkg?.isLocked != true) {
                          serverActiveQuiz ??= Quiz.fromJson(quizMap);
                        }
                      }
                    }
                  }
                }
              }
              final prev = statsByCourse[item.courseId] ?? (finished: 0, inProgress: 0);
              statsByCourse[item.courseId] = (
                finished: prev.finished + fin,
                inProgress: prev.inProgress + inp,
              );
            } catch (_) {}
          }
        }
        await Future.wait(List.generate(workerCount, (_) => worker()));
      }

      if (serverActiveQuiz != null && mounted && !_autoResumingActiveQuiz) {
        _autoResumingActiveQuiz = true;
        final resumeQuiz = serverActiveQuiz!;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => OfflineQuizScreen(
              quiz: resumeQuiz,
              courseId: resumeQuiz.course,
              userId: userId,
            ),
          ),
          (route) => false,
        );
        return;
      }

      if (mounted) {
        setState(() {
          for (final c in courses) {
            if (checkedCourseIds.contains(c.id)) {
              _courseStats[c.id] = statsByCourse[c.id] ?? (finished: 0, inProgress: 0);
            } else {
              // Jangan tampilkan badge palsu "0x Dikerjakan" untuk mapel lama (>24 jam)
              // atau saat pengecekan attempt gagal.
              _courseStats.remove(c.id);
            }
          }
        });
      }
    } catch (_) {}
  }

  // ─── Navigate ke QuizList ─────────────────────────────────────────────────────

  Future<void> _openCourse(Course course) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => QuizListScreen(
          courseId:   course.id,
          courseName: course.fullname,
        ),
      ),
    );
    if (_userId > 0 && _courses.isNotEmpty) {
      _loadCourseStats(_userId, _courses);
    }
    _refreshUnsentPackages();
  }

  // ─── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: ExamTheme.canvas,
        appBar: _buildAppBar(),
        body: RefreshIndicator(
          onRefresh: _loadCourses,
          color: ExamTheme.primaryDeep,
          child: _buildBody(),
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: ExamTheme.surface,
            border: Border(
              top: BorderSide(color: ExamTheme.divider, width: 1),
            ),
          ),
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            16,
            10 + MediaQuery.of(context).padding.bottom,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ClipOval(
                child: Image.asset(
                  'assets/icon/app_icon_1024.png',
                  width: 18,
                  height: 18,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  'EXAM DOSMAN  •  SMA Negeri 1 Gianyar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ExamTheme.lightText,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── AppBar ───────────────────────────────────────────────────────────────────

  PreferredSizeWidget _buildAppBar() {
    final parsed = AuthService.parseNameAndClass(_fullname, _department);
    return AppBar(
      backgroundColor: ExamTheme.surface,
      foregroundColor: ExamTheme.darkerText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      automaticallyImplyLeading: false,
      toolbarHeight: 74,
      titleSpacing: 18,
      title: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            padding: const EdgeInsets.all(6),
            decoration: ExamTheme.cardDecoration(
              color: ExamTheme.softCard,
              radius: 13,
              shadows: ExamTheme.softShadow,
            ),
            child: Image.asset(
              'assets/logo_sekolah.png',
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.school_rounded,
                color: ExamTheme.primaryDeep,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Selamat Datang,',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: ExamTheme.lightText,
                  ),
                ),
                Text(
                  parsed.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: ExamTheme.darkerText,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (parsed.studentClass.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    'Kelas ${parsed.studentClass}  •  SMAN 1 Gianyar',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ExamTheme.primaryDeep,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: TextButton.icon(
            onPressed: _logout,
            style: TextButton.styleFrom(
              backgroundColor: ExamTheme.dangerSoft,
              foregroundColor: ExamTheme.danger,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.logout_rounded, size: 17),
            label: const Text(
              'Keluar',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: ExamTheme.divider),
      ),
    );
  }

  // ─── Body ─────────────────────────────────────────────────────────────────────

  Widget _buildBody() {
    final Widget mainContent;
    if (_isLoading) {
      mainContent = _buildLoading();
    } else if (_errorMsg.isNotEmpty) {
      mainContent = _buildError();
    } else if (_courses.isEmpty) {
      mainContent = _buildEmpty();
    } else {
      mainContent = _buildCourseList();
    }

    if (_unsentPackages.isEmpty) {
      return mainContent;
    }

    return Column(
      children: [
        _buildUnsentAnswersBanner(),
        Expanded(child: mainContent),
      ],
    );
  }

  Widget _buildUnsentAnswersBanner() {
    final hasSubmitPending = _unsentPackages.any(
      (p) =>
          p.submissionStatus == OfflineSubmissionStatus.lockedPending ||
          p.submissionStatus == OfflineSubmissionStatus.serverEmptyWarning ||
          OfflineQuizService.isPackageTimeExpired(p),
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      color: hasSubmitPending ? ExamTheme.warningSoft : ExamTheme.primarySoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _unsentPackages.map((pkg) {
          final answered = pkg.answeredCount;
          final total = pkg.questions.length;
          final isWarning =
              pkg.submissionStatus == OfflineSubmissionStatus.serverEmptyWarning;
          final isLockedPending =
              pkg.submissionStatus == OfflineSubmissionStatus.lockedPending;
          final isExpired = OfflineQuizService.isPackageTimeExpired(pkg);
          final isReadyToSubmit = isLockedPending || isWarning || isExpired;
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(12),
            decoration: ExamTheme.cardDecoration(
              radius: 14,
              shadows: ExamTheme.softShadow,
              border: Border.all(
                color: isWarning
                    ? const Color(0xFFFCA5A5)
                    : isReadyToSubmit
                        ? const Color(0xFFFCD34D)
                        : const Color(0xFF93C5FD),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isWarning || isLockedPending
                          ? Icons.warning_amber_rounded
                          : isExpired
                              ? Icons.timer_off_rounded
                              : Icons.play_circle_rounded,
                      size: 18,
                      color: isWarning
                          ? ExamTheme.danger
                          : isReadyToSubmit
                              ? ExamTheme.warning
                              : ExamTheme.primaryDeep,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${pkg.quizName} ($answered/$total soal tersimpan)',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ExamTheme.darkerText,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (pkg.needsSubmission)
                      ElevatedButton.icon(
                        onPressed: () => _openOfflineQuizForPackage(pkg),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isReadyToSubmit
                              ? const Color(0xFF16A34A)
                              : ExamTheme.primaryDeep,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: Icon(
                          isReadyToSubmit
                              ? Icons.send_rounded
                              : Icons.play_arrow_rounded,
                          size: isReadyToSubmit ? 14 : 16,
                        ),
                        label: Text(
                          isReadyToSubmit ? 'Kirim Jawaban' : 'Lanjutkan',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (answered > 0 && isReadyToSubmit)
                      ElevatedButton.icon(
                        onPressed: () async {
                          await ProctorRescueDialog.show(context, pkg: pkg);
                          await _refreshUnsentPackages();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD97706),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.shield_rounded, size: 14),
                        label: const Text(
                          'Kirim Kode Proktor',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  // ─── Loading Skeleton ────────────────────────────────────────────────────────

  Widget _buildLoading() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: 5,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, __) => const _SkeletonCard(),
    );
  }

  // ─── Error State ──────────────────────────────────────────────────────────────

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: ExamTheme.warningSoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.wifi_off_rounded,
                size: 34,
                color: ExamTheme.warning,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _errorMsg,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: ExamTheme.lightText,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 22),
            ElevatedButton.icon(
              onPressed: _loadCourses,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Empty State ──────────────────────────────────────────────────────────────

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: const BoxDecoration(
                color: ExamTheme.primarySoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.menu_book_rounded,
                size: 36,
                color: ExamTheme.primaryDeep,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Belum Ada Mata Pelajaran',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ExamTheme.darkerText,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Kamu belum terdaftar di mata pelajaran manapun.\nHubungi guru atau proktor untuk mendaftarkan akunmu.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: ExamTheme.lightText,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 22),
            OutlinedButton.icon(
              onPressed: _loadCourses,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Muat Ulang'),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Course List (Design Course Style) ───────────────────────────────────────

  Widget _buildCourseList() {
    final filtered = _filteredCourses;

    return Column(
      children: [
        // ── Search Bar Pill Halus + Mode Status ─────────────────────────────
        Container(
          color: ExamTheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Container(
            decoration: ExamTheme.cardDecoration(
              color: ExamTheme.softCard,
              radius: 16,
              shadows: ExamTheme.softShadow,
            ),
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(fontSize: 14, color: ExamTheme.darkerText),
              decoration: InputDecoration(
                hintText: 'Cari mata pelajaran ujian...',
                hintStyle: const TextStyle(
                  fontSize: 13.5,
                  color: ExamTheme.mutedText,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: ExamTheme.lightText,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        color: ExamTheme.lightText,
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: ExamTheme.softCard,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: ExamTheme.primary, width: 1.5),
                ),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),
        ),

        // ── Section Header ───────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Flexible(
                      child: Text(
                        'Daftar Mata Pelajaran',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: ExamTheme.darkerText,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: ExamTheme.chipBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _searchQuery.isEmpty
                            ? '${_courses.length}'
                            : '${filtered.length}/${_courses.length}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: ExamTheme.lightText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: ExamTheme.primarySoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_user_rounded,
                      color: ExamTheme.primaryDeep,
                      size: 13,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Mode Ujian',
                      style: TextStyle(
                        color: ExamTheme.primaryDeep,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── Daftar Course ────────────────────────────────────────────────────
        Expanded(
          child: filtered.isEmpty
              ? _buildNoResult()
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final course = filtered[index];
                    final stat = _courseStats[course.id];
                    return CourseCard(
                      course: course,
                      onTap: () => _openCourse(course),
                      colorIndex: _courses.indexOf(course),
                      finishedAttempts: stat?.finished,
                      inProgressCount: stat?.inProgress,
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ─── No Result ────────────────────────────────────────────────────────────────

  Widget _buildNoResult() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: ExamTheme.chipBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.search_off_rounded,
              size: 30,
              color: ExamTheme.lightText,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Tidak ada mata pelajaran\nyang cocok dengan "$_searchQuery"',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: ExamTheme.lightText,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 14),
          TextButton(
            onPressed: () {
              _searchCtrl.clear();
              setState(() => _searchQuery = '');
            },
            child: const Text('Hapus Pencarian'),
          ),
        ],
      ),
    );
  }
}

// ─── Skeleton Card ────────────────────────────────────────────────────────────

class _SkeletonCard extends StatefulWidget {
  const _SkeletonCard();

  @override
  State<_SkeletonCard> createState() => _SkeletonCardState();
}

class _SkeletonCardState extends State<_SkeletonCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.45, end: 0.9).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: ExamTheme.cardDecoration(radius: 18),
        child: Row(
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: ExamTheme.chipBg,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 14,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: ExamTheme.chipBg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 14,
                    width: 140,
                    decoration: BoxDecoration(
                      color: ExamTheme.chipBg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 18,
                    width: 90,
                    decoration: BoxDecoration(
                      color: ExamTheme.chipBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
