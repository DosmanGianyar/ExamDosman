import 'package:flutter/material.dart';
import '../models/quiz.dart';
import '../theme/exam_theme.dart';

class QuizCard extends StatelessWidget {
  final Quiz quiz;
  final VoidCallback onTap;
  final int? finishedAttempts;
  final int? inProgressCount;

  const QuizCard({
    super.key,
    required this.quiz,
    required this.onTap,
    this.finishedAttempts,
    this.inProgressCount,
  });

  @override
  Widget build(BuildContext context) {
    final isOpen = quiz.isOpen;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: ExamTheme.cardDecoration(radius: 18),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isOpen ? onTap : null,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Nama quiz + status pill
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: isOpen ? ExamTheme.primarySoft : ExamTheme.chipBg,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        isOpen
                            ? Icons.assignment_turned_in_rounded
                            : Icons.schedule_rounded,
                        color: isOpen ? ExamTheme.primaryDeep : ExamTheme.mutedText,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            quiz.name,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: isOpen
                                  ? ExamTheme.darkerText
                                  : ExamTheme.mutedText,
                              height: 1.35,
                            ),
                          ),
                          if (quiz.intro.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              quiz.intro,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: ExamTheme.lightText,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusBadge(isOpen: isOpen),
                  ],
                ),

                const SizedBox(height: 14),
                const Divider(height: 1, color: ExamTheme.divider),
                const SizedBox(height: 12),

                // Info chips (durasi, maks percobaan, status, jadwal)
                Wrap(
                  spacing: 8,
                  runSpacing: 7,
                  children: [
                    _InfoChip(
                      icon: Icons.timer_outlined,
                      label: quiz.timeLimitLabel,
                      color: ExamTheme.primaryDeep,
                    ),
                    if (quiz.attempts > 0)
                      _InfoChip(
                        icon: Icons.replay_rounded,
                        label: '${quiz.attempts}x maks',
                        color: const Color(0xFF6D28D9),
                      ),
                    if (finishedAttempts != null)
                      _InfoChip(
                        icon: (finishedAttempts ?? 0) > 0
                            ? Icons.check_circle_rounded
                            : ((inProgressCount ?? 0) > 0
                                ? Icons.pending_rounded
                                : Icons.radio_button_unchecked_rounded),
                        label: (finishedAttempts ?? 0) > 0
                            ? 'Nilai Terkirim (${finishedAttempts}x)'
                            : ((inProgressCount ?? 0) > 0
                                ? 'Belum Dikirim'
                                : 'Belum Dikerjakan (0x)'),
                        color: (finishedAttempts ?? 0) > 0
                            ? ExamTheme.success
                            : ((inProgressCount ?? 0) > 0
                                ? ExamTheme.warning
                                : ExamTheme.lightText),
                      ),
                    if (quiz.scheduleLabel != 'Selalu tersedia')
                      _InfoChip(
                        icon: Icons.calendar_today_outlined,
                        label: quiz.scheduleLabel,
                        color: const Color(0xFF059669),
                      ),
                  ],
                ),

                const SizedBox(height: 14),

                // Tombol Mulai
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: isOpen ? onTap : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          isOpen ? ExamTheme.primaryDeep : ExamTheme.chipBg,
                      disabledBackgroundColor: ExamTheme.chipBg,
                      foregroundColor:
                          isOpen ? Colors.white : ExamTheme.mutedText,
                      disabledForegroundColor: ExamTheme.mutedText,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    icon: Icon(
                      isOpen ? Icons.play_arrow_rounded : Icons.lock_clock_rounded,
                      size: 19,
                    ),
                    label: Text(
                      isOpen ? 'Masuk Mode Ujian' : 'Belum Tersedia',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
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
}

class _StatusBadge extends StatelessWidget {
  final bool isOpen;
  const _StatusBadge({required this.isOpen});

  @override
  Widget build(BuildContext context) {
    final bg = isOpen ? ExamTheme.successSoft : ExamTheme.chipBg;
    final fg = isOpen ? ExamTheme.success : ExamTheme.mutedText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: fg,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isOpen ? 'Tersedia' : 'Tutup',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _InfoChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
