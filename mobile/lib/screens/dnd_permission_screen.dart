import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/kiosk_controller.dart';
import '../theme/exam_theme.dart';

class DndPermissionScreen extends StatefulWidget {
  final String nextRoute;
  const DndPermissionScreen({super.key, required this.nextRoute});

  @override
  State<DndPermissionScreen> createState() => _DndPermissionScreenState();
}

class _DndPermissionScreenState extends State<DndPermissionScreen>
    with WidgetsBindingObserver {
  bool _opening  = false;
  // true setelah user setidaknya sekali mencoba buka Settings.
  // Dipakai untuk memunculkan tombol bypass jika deteksi izin gagal (mis. Vivo FuntouchOS).
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Jika DND sudah granted (misal: dibuka ulang), langsung lanjut tanpa tampil UI.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAndProceed());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _attempted) {
      _checkAndProceed();
      // Setelah kembali dari Settings, tampilkan tombol bypass
      // agar HP yang API-nya broken (mis. Vivo) tetap bisa lanjut.
      if (mounted) setState(() {});
    }
  }

  Future<void> _checkAndProceed() async {
    final granted = await KioskController.instance.isDndPermissionGranted();
    if (granted && mounted) {
      Navigator.of(context).pushReplacementNamed(widget.nextRoute);
    }
  }

  Future<void> _requestPermission() async {
    setState(() => _opening = true);
    final opened = await KioskController.instance.openDndSettings();
    if (!mounted) return;
    setState(() {
      _opening  = false;
      _attempted = true;
    });
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Tidak bisa membuka Pengaturan secara otomatis.\n'
            'Buka Pengaturan HP → Notifikasi → Akses DND → aktifkan Dosman Exam.',
          ),
          duration: Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    // Lifecycle observer memanggil _checkAndProceed() saat user kembali.
  }

  void _forceproceed() {
    if (mounted) Navigator.of(context).pushReplacementNamed(widget.nextRoute);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: ExamTheme.canvas,
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => SystemNavigator.pop(),
          backgroundColor: ExamTheme.dangerSoft,
          foregroundColor: ExamTheme.danger,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFFCA5A5)),
          ),
          icon: const Icon(Icons.exit_to_app_rounded, size: 16),
          label: const Text(
            'Keluar',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 88),
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                decoration: ExamTheme.cardDecoration(radius: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: const BoxDecoration(
                        color: ExamTheme.dangerSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.do_not_disturb_on_rounded,
                        size: 42,
                        color: ExamTheme.danger,
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      'Izin Diperlukan',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                        color: ExamTheme.darkerText,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Aplikasi membutuhkan izin Do Not Disturb (Jangan Ganggu) untuk memblokir panggilan masuk dan notifikasi selama ujian berlangsung.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: ExamTheme.lightText,
                        height: 1.55,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: ExamTheme.softCard,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: ExamTheme.divider),
                      ),
                      child: Column(
                        children: [
                          _step('1', 'Ketuk tombol Izinkan Akses DND di bawah'),
                          const SizedBox(height: 10),
                          _step('2', 'Cari "Dosman Exam" di halaman yang terbuka'),
                          const SizedBox(height: 10),
                          _step('3', 'Aktifkan izin, lalu kembali ke aplikasi'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    Container(
                      width: double.infinity,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        boxShadow: ExamTheme.primaryButtonShadow,
                      ),
                      child: ElevatedButton.icon(
                        onPressed: _opening ? null : _requestPermission,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: ExamTheme.primaryDeep,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: ExamTheme.primarySoft,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                        icon: _opening
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.settings_rounded, size: 20),
                        label: Text(
                          _opening ? 'Membuka Pengaturan...' : 'Izinkan Akses DND',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (_attempted) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: OutlinedButton(
                          onPressed: _forceproceed,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: ExamTheme.primaryDeep,
                            side: const BorderSide(color: ExamTheme.divider, width: 1.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Sudah Diizinkan, Lanjutkan',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _step(String num, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: const BoxDecoration(
            color: ExamTheme.primarySoft,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            num,
            style: const TextStyle(
              color: ExamTheme.primaryDeep,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: ExamTheme.darkText,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}
