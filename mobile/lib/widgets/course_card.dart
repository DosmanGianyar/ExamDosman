import 'package:flutter/material.dart';
import '../models/course.dart';
import '../theme/exam_theme.dart';

class CourseCard extends StatelessWidget {
  final Course course;
  final VoidCallback onTap;
  final int colorIndex;
  final int? finishedAttempts;
  final int? inProgressCount;

  const CourseCard({
    super.key,
    required this.course,
    required this.onTap,
    required this.colorIndex,
    this.finishedAttempts,
    this.inProgressCount,
  });

  @override
  Widget build(BuildContext context) {
    final tint = ExamTheme.illustrationTint(colorIndex);
    final artPath = ExamTheme.courseIllustration(colorIndex);

    return Container(
      decoration: ExamTheme.cardDecoration(radius: 18),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                // Thumbnail Ilustrasi Design Course
                Container(
                  width: 72,
                  height: 72,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Image.asset(
                    artPath,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.menu_book_rounded,
                      color: ExamTheme.primaryDeep,
                      size: 30,
                    ),
                  ),
                ),
                const SizedBox(width: 14),

                // Detail Mata Pelajaran
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course.fullname,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: ExamTheme.darkerText,
                          height: 1.3,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: ExamTheme.chipBg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              course.categoryname.isNotEmpty
                                  ? course.categoryname
                                  : course.shortname,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: ExamTheme.lightText,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (finishedAttempts != null) _buildAttemptBadge(),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Aksi masuk halus bergaya Design Course
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: ExamTheme.primarySoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_forward_rounded,
                    color: ExamTheme.primaryDeep,
                    size: 18,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAttemptBadge() {
    final fin = finishedAttempts ?? 0;
    final inp = inProgressCount ?? 0;

    final Color bg;
    final Color fg;
    final IconData icon;
    final String text;

    if (fin > 0) {
      bg = ExamTheme.successSoft;
      fg = ExamTheme.success;
      icon = Icons.check_circle_rounded;
      text = 'Nilai Terkirim • ${fin}x Dikerjakan';
    } else if (inp > 0) {
      bg = ExamTheme.warningSoft;
      fg = ExamTheme.warning;
      icon = Icons.pending_rounded;
      text = 'Belum Dikirim';
    } else {
      bg = ExamTheme.chipBg;
      fg = ExamTheme.lightText;
      icon = Icons.radio_button_unchecked_rounded;
      text = '0x Dikerjakan';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
