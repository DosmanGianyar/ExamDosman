// ===========================
// DOSMAN UJIAN - Dialog Kirim Darurat Proktor
// Digunakan proktor/pengawas untuk mengimpor paksa jawaban terkunci di HP siswa
// ke attempt kosong (0 terjawab) di Moodle ketika terlambat kirim > 30 menit.
// ===========================

import 'package:flutter/material.dart';
import '../services/exam_service.dart';
import '../services/offline_quiz_service.dart';
import '../theme/exam_theme.dart';

class ProctorRescueDialog {
  ProctorRescueDialog._();

  static Future<bool> show(
    BuildContext context, {
    required OfflineQuizPackage pkg,
  }) async {
    final codeCtrl = TextEditingController();
    var obscure = true;
    var isSending = false;
    String? errorMsg;

    final savedRes = await showDialog<({int totalSlots, int answeredSlots})?>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: ExamTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0xFFFCD34D), width: 1.3),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ExamTheme.warningSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.shield_rounded,
                  color: ExamTheme.warning,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Kirim Darurat (Kode Proktor)',
                  style: TextStyle(
                    color: ExamTheme.darkerText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: ExamTheme.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${pkg.quizName} • ID #${pkg.attemptId}\n'
                    'Jawaban terkunci di HP: ${pkg.answeredCount} / ${pkg.questions.length} soal.',
                    style: const TextStyle(
                      color: ExamTheme.primaryDeep,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Masukkan Kode Kirim Darurat Proktor dari Dashboard Monitor Proktor (Tab Password Keluar & Keamanan):',
                  style: TextStyle(
                    color: ExamTheme.darkText,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  obscureText: obscure,
                  enabled: !isSending,
                  style: const TextStyle(
                    color: ExamTheme.darkerText,
                    letterSpacing: 1.2,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Kode Kirim Darurat Proktor',
                    hintStyle: const TextStyle(
                      color: ExamTheme.mutedText,
                      fontSize: 13,
                    ),
                    filled: true,
                    fillColor: ExamTheme.softCard,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: IconButton(
                      onPressed: isSending
                          ? null
                          : () => setDlgState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        color: ExamTheme.lightText,
                        size: 20,
                      ),
                    ),
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ExamTheme.dangerSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      errorMsg!,
                      style: const TextStyle(
                        color: ExamTheme.danger,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSending ? null : () => Navigator.pop(ctx, null),
              child: const Text(
                'Batal',
                style: TextStyle(color: ExamTheme.lightText),
              ),
            ),
            ElevatedButton.icon(
              onPressed: isSending
                  ? null
                  : () async {
                      final code = codeCtrl.text.trim();
                      if (code.length < 4) {
                        setDlgState(
                          () => errorMsg = 'Masukkan minimal 4 karakter kode proktor.',
                        );
                        return;
                      }
                      setDlgState(() {
                        isSending = true;
                        errorMsg = null;
                      });
                      final res = await ExamService.rescueSubmitAttempt(
                        attemptId: pkg.attemptId,
                        proctorCode: code,
                        answerData: OfflineQuizService.buildSubmitPayload(pkg),
                        lockedAtEpochSec: pkg.lockedAtEpochSec,
                      );
                      if (!ctx.mounted) return;
                      if (res.success) {
                        await OfflineQuizService.archiveSubmittedPackage(
                          pkg,
                          serverVerifiedOk: true,
                          serverConfirmedAnswered: res.answeredSlots,
                        );
                        if (ctx.mounted) {
                          Navigator.pop(ctx, (
                            totalSlots: res.totalSlots,
                            answeredSlots: res.answeredSlots,
                          ));
                        }
                      } else {
                        setDlgState(() {
                          isSending = false;
                          errorMsg = res.message;
                        });
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFD97706),
              ),
              icon: isSending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.upload_rounded, size: 18),
              label: Text(isSending ? 'Mengirim...' : 'Proses Kirim Darurat'),
            ),
          ],
        ),
      ),
    );

    if (savedRes == null || !context.mounted) return false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExamTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFF86EFAC), width: 1.5),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ExamTheme.successSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.verified_rounded,
                color: ExamTheme.success,
                size: 24,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'BUKTI KIRIM DARURAT BERHASIL',
                style: TextStyle(
                  color: ExamTheme.success,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Terkonfirmasi Server: ${savedRes.answeredSlots} / ${savedRes.totalSlots} soal berhasil disimpan dan dinilai di Moodle.\n\n'
          'Ujian: ${pkg.quizName} (ID #${pkg.attemptId})\n'
          'Salinan jawaban tetap tersimpan permanen di HP ini selama aplikasi tidak dihapus.',
          style: const TextStyle(
            color: ExamTheme.darkText,
            fontSize: 13,
            height: 1.5,
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
              ),
              child: const Text(
                'Selesai',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return true;
  }
}
