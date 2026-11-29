// ===========================
// Dialog password keluar / lepas semat — terpisah dari overlay agar tidak siklus impor.
// ===========================

import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/kiosk_controller.dart';
import '../theme/exam_theme.dart';

class ExitPasswordDialog extends StatefulWidget {
  /// true = teks untuk siswa yang baru melepas screen pin (Recent+Back).
  final bool forUnpinScreen;

  const ExitPasswordDialog({super.key, this.forUnpinScreen = false});

  @override
  State<ExitPasswordDialog> createState() => _ExitPasswordDialogState();
}

class _ExitPasswordDialogState extends State<ExitPasswordDialog> {
  final _ctrl   = TextEditingController();
  bool _obscure = true;
  bool _loading = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final username = (await AuthService.getUsername()).toLowerCase().trim();
      final isReviewer = KioskController.instance.isReviewer || KioskController.isReviewerUsername(username);
      final entered = _ctrl.text.trim();

      // Akun reviewer (Play Store & App Store) selalu dapat keluar dengan PIN 123456
      if (isReviewer && entered == '123456') {
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      final fetch = await KioskController.instance.fetchExitPassword();
      if (!mounted) return;
      if (!fetch.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Tidak dapat memverifikasi — periksa koneksi lalu coba lagi.',
            ),
            backgroundColor: Color(0xFFD97706),
          ),
        );
        return;
      }
      final isOk = fetch.matches(entered) || (isReviewer && entered == '123456');
      Navigator.of(context).pop(isOk);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bodyText = widget.forUnpinScreen
        ? 'Anda melepas semat layar. Masukkan kata sandi keluar (terjadwal / proktor) untuk melanjutkan — jika salah, aplikasi akan disematkan lagi.'
        : 'Masukkan kata sandi keluar (terjadwal / proktor) untuk keluar dari mode ujian.';

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 0,
      backgroundColor: Colors.transparent,
      child: Container(
        width: 330,
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
        decoration: ExamTheme.cardDecoration(radius: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: ExamTheme.dangerSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  color: ExamTheme.danger,
                  size: 28,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.forUnpinScreen
                  ? 'Konfirmasi Lepas Semat'
                  : 'Keluar Aplikasi',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: ExamTheme.darkerText,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              bodyText,
              style: const TextStyle(
                fontSize: 13,
                color: ExamTheme.lightText,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              obscureText: _obscure,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: ExamTheme.darkerText,
              ),
              decoration: InputDecoration(
                hintText: 'Kata sandi keluar',
                filled: true,
                fillColor: ExamTheme.softCard,
                prefixIcon: const Icon(
                  Icons.key_outlined,
                  color: ExamTheme.lightText,
                  size: 20,
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    color: ExamTheme.lightText,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                  tooltip: _obscure ? 'Tampilkan' : 'Sembunyikan',
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: ExamTheme.divider),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: ExamTheme.divider,
                    width: 1.3,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: ExamTheme.danger,
                    width: 1.6,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _loading ? null : () => Navigator.of(context).pop(null),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      foregroundColor: ExamTheme.lightText,
                      side: const BorderSide(color: ExamTheme.divider, width: 1.4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Batal',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _loading ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      backgroundColor: ExamTheme.danger,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.forUnpinScreen ? 'Lanjutkan' : 'Keluar',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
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
}
