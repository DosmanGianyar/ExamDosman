// ===========================
// DOSMAN UJIAN - Quiz List Screen
// Daftar quiz dalam satu course
// ===========================

import 'package:flutter/material.dart';
import '../models/quiz.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/kiosk_controller.dart';
import '../services/offline_quiz_service.dart';
import '../theme/exam_theme.dart';
import '../widgets/quiz_card.dart';
import 'exam_ready_screen.dart';
import 'login_screen.dart';
import 'offline_quiz_screen.dart';

class QuizListScreen extends StatefulWidget {
  final int    courseId;
  final String courseName;

  const QuizListScreen({
    super.key,
    required this.courseId,
    required this.courseName,
  });

  @override
  State<QuizListScreen> createState() => _QuizListScreenState();
}

class _QuizListScreenState extends State<QuizListScreen> {
  List<Quiz> _quizzes     = [];
  bool       _isLoading   = true;
  String     _errorMsg    = '';
  String     _searchQuery = '';
  final Map<int, ({int finished, int inProgress})> _quizStats = {};

  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadQuizzes();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ─── Load Quizzes ────────────────────────────────────────────────────────────

  Future<void> _loadQuizzes() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMsg  = '';
    });

    try {
      final raw    = await ApiService.getQuizzes(widget.courseId);
      final quizzes = raw
          .map((q) => Quiz.fromJson(q as Map<String, dynamic>))
          .where((q) => q.visible)
          .toList();

      // Urutkan: tersedia dulu, lalu berdasarkan nama
      quizzes.sort((a, b) {
        if (a.isOpen && !b.isOpen) return -1;
        if (!a.isOpen && b.isOpen) return 1;
        return a.name.compareTo(b.name);
      });

      if (!mounted) return;
      setState(() {
        _quizzes   = quizzes;
        _isLoading = false;
      });
      _loadQuizStats(quizzes);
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
        _errorMsg  = 'Gagal memuat daftar ujian: $e';
        _isLoading = false;
      });
    }
  }

  // ─── Filter ──────────────────────────────────────────────────────────────────

  List<Quiz> get _filteredQuizzes {
    if (_searchQuery.isEmpty) return _quizzes;
    final q = _searchQuery.toLowerCase();
    return _quizzes.where((quiz) {
      return quiz.name.toLowerCase().contains(q) ||
             quiz.intro.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _loadQuizStats(List<Quiz> quizzes) async {
    final userId = await AuthService.getUserId();
    if (userId <= 0 || quizzes.isEmpty) return;
    await Future.wait(quizzes.map((q) async {
      try {
        final attempts = await ApiService.getUserQuizAttempts(q.id, userId);
        int fin = 0;
        int inp = 0;
        for (final a in attempts) {
          final st = (a['state'] as String? ?? '').toLowerCase();
          if (st == 'finished' || st == 'overdue') {
            fin++;
          } else if (st == 'inprogress') {
            inp++;
          }
        }
        if (mounted) {
          setState(() {
            _quizStats[q.id] = (finished: fin, inProgress: inp);
          });
        }
      } catch (_) {}
    }));
  }

  // ─── Navigate ke ExamReady ────────────────────────────────────────────────────

  Future<void> _openQuiz(Quiz quiz) async {
    if (!quiz.isOpen) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Ujian "${quiz.name}" belum tersedia.\n${quiz.scheduleLabel}'),
          backgroundColor: const Color(0xFF374151),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
      return;
    }

    final userId = await AuthService.getUserId();
    final activePkg = await OfflineQuizService.findActiveInProgressPackage(userId);
    if (!mounted) return;

    if (activePkg != null) {
      if (activePkg.quizId == quiz.id) {
        Navigator.of(context).pushAndRemoveUntil(
          OfflineQuizScreen.routeForPackage(activePkg, fallbackUserId: userId),
          (route) => false,
        );
        return;
      }
      await _showActiveQuizBlockedDialog(
        activeQuizName: activePkg.quizName,
        onContinue: () {
          Navigator.of(context).pushAndRemoveUntil(
            OfflineQuizScreen.routeForPackage(activePkg, fallbackUserId: userId),
            (route) => false,
          );
        },
      );
      return;
    }

    // Fallback server stats: jika siswa punya kuis lain yang masih inprogress di server
    for (final otherQuiz in _quizzes) {
      if (otherQuiz.id == quiz.id) continue;
      if ((_quizStats[otherQuiz.id]?.inProgress ?? 0) > 0) {
        final localPkg = await OfflineQuizService.loadSavedPackage(
          userId: userId,
          quizId: otherQuiz.id,
        );
        if (!mounted) return;
        if (localPkg?.isLocked != true) {
          await _showActiveQuizBlockedDialog(
            activeQuizName: otherQuiz.name,
            onContinue: () {
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => OfflineQuizScreen(
                    quiz: otherQuiz,
                    courseId: widget.courseId,
                    userId: userId,
                  ),
                ),
                (route) => false,
              );
            },
          );
          return;
        }
      }
    }

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExamReadyScreen(
          quiz:     quiz,
          courseId: widget.courseId,
        ),
      ),
    );
  }

  Future<void> _showActiveQuizBlockedDialog({
    required String activeQuizName,
    required VoidCallback onContinue,
  }) async {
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
          'Anda sedang mengerjakan "$activeQuizName". '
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
      onContinue();
    }
  }

  // ─── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ExamTheme.canvas,
      appBar: _buildAppBar(),
      body: RefreshIndicator(
        onRefresh: _loadQuizzes,
        color: ExamTheme.primaryDeep,
        child: _buildBody(),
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
      titleSpacing: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Pilih Ujian',
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              color: ExamTheme.darkerText,
            ),
          ),
          Text(
            widget.courseName,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: ExamTheme.lightText,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded, size: 22),
          color: ExamTheme.primaryDeep,
          onPressed: _isLoading ? null : _loadQuizzes,
          tooltip: 'Muat Ulang',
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
    if (_isLoading) return _buildLoading();
    if (_errorMsg.isNotEmpty) return _buildError();
    if (_quizzes.isEmpty) return _buildEmpty();
    return _buildQuizList();
  }

  // ─── Loading Skeleton ────────────────────────────────────────────────────────

  Widget _buildLoading() {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 4,
      itemBuilder: (_, __) => _SkeletonCard(),
    );
  }

  // ─── Error State ─────────────────────────────────────────────────────────────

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
              onPressed: _loadQuizzes,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Empty State ─────────────────────────────────────────────────────────────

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
                Icons.assignment_outlined,
                size: 36,
                color: ExamTheme.primaryDeep,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Tidak Ada Ujian',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ExamTheme.darkerText,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Belum ada ujian yang tersedia\ndi mata pelajaran ini.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: ExamTheme.lightText,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 22),
            OutlinedButton.icon(
              onPressed: _loadQuizzes,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Muat Ulang'),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Quiz List ────────────────────────────────────────────────────────────────

  Widget _buildQuizList() {
    final filtered = _filteredQuizzes;
    final openCount = _quizzes.where((q) => q.isOpen).length;

    return Column(
      children: [
        Container(
          color: ExamTheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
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
                hintText: 'Cari nama ujian...',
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
                  vertical: 12,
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
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  filtered.isEmpty && _searchQuery.isNotEmpty
                      ? 'Tidak ditemukan'
                      : '${filtered.length} Ujian Tersedia',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    color: ExamTheme.darkerText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (openCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: ExamTheme.successSoft,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: ExamTheme.success,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '$openCount aktif',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: ExamTheme.success,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? _buildNoResult()
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final quiz = filtered[index];
                    final stat = _quizStats[quiz.id];
                    return QuizCard(
                      quiz: quiz,
                      onTap: () => _openQuiz(quiz),
                      finishedAttempts: stat?.finished,
                      inProgressCount: stat?.inProgress,
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ─── No search result ────────────────────────────────────────────────────────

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
            'Tidak ada ujian yang cocok\ndengan "$_searchQuery"',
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

// ─── Skeleton Card (loading placeholder) ─────────────────────────────────────

class _SkeletonCard extends StatefulWidget {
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
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: ExamTheme.cardDecoration(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: ExamTheme.chipBg,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 15,
                        decoration: BoxDecoration(
                          color: ExamTheme.chipBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Container(
                        height: 12,
                        width: 140,
                        decoration: BoxDecoration(
                          color: ExamTheme.chipBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              height: 42,
              width: double.infinity,
              decoration: BoxDecoration(
                color: ExamTheme.chipBg,
                borderRadius: BorderRadius.circular(13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
