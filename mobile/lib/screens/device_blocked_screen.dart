import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/auth_service.dart';
import '../services/device_service.dart';
import '../services/exam_service.dart';
import '../services/kiosk_controller.dart';
import '../theme/exam_theme.dart';
import 'offline_quiz_screen.dart';

class DeviceBlockedScreen extends StatefulWidget {
  const DeviceBlockedScreen({
    super.key,
    required this.reason,
    this.blockedAt = 0,
  });
  final String reason;
  final int blockedAt;

  @override
  State<DeviceBlockedScreen> createState() => _DeviceBlockedScreenState();
}

class _DeviceBlockedScreenState extends State<DeviceBlockedScreen> {
  Timer? _pollTimer;
  String _deviceId = '';
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _deviceId = await DeviceService.getDeviceId();
    _pollTimer = Timer.periodic(const Duration(seconds: 15), (_) => _poll());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    _pollTimer?.cancel();
    _pollTimer = null;
    _deviceId = '';
    await _init();
    if (!mounted) return;
    // Cek langsung tanpa menunggu interval berikutnya
    await _poll();
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_deviceId.isEmpty || !mounted) return;
    final result = await ExamService.checkDevice(_deviceId);
    if (!mounted) return;
    if (!result.blocked) {
      await AuthService.saveBlockedStatus(false);
      await AuthService.saveSuspendedByAdmin(false);
      await ExamService.clearActiveExamSessionMarker();
      final recovery = await AuthService.ensureValidSessionAfterUnblock();
      if (!mounted) return;
      if (recovery == SessionRecoveryOutcome.transientError) {
        return;
      }
      if (recovery == SessionRecoveryOutcome.restored) {
        ExamService.pingAppLogin().ignore();
        await OfflineQuizScreen.navigateAfterAuth(context);
        return;
      }
      Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: ExamTheme.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 36, 24, 88),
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
                        child: const Center(
                          child: Icon(
                            Icons.phonelink_lock_rounded,
                            color: ExamTheme.danger,
                            size: 40,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'AKSES DIBLOKIR',
                        style: TextStyle(
                          color: ExamTheme.danger,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.reason.isNotEmpty
                            ? widget.reason
                            : 'Perangkat ini telah diblokir karena terdeteksi pelanggaran ujian.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: ExamTheme.darkText,
                          fontSize: 13.5,
                          height: 1.55,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: ExamTheme.softCard,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: ExamTheme.divider),
                        ),
                        child: const Column(
                          children: [
                            Icon(
                              Icons.support_agent_rounded,
                              color: ExamTheme.primaryDeep,
                              size: 24,
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Hubungi pengawas ujian untuk informasi lebih lanjut.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: ExamTheme.darkerText,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.45,
                              ),
                            ),
                            SizedBox(height: 6),
                            Text(
                              'Jika blokir sudah dibuka oleh pengawas, aplikasi akan otomatis diarahkan ke halaman utama.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: ExamTheme.lightText,
                                fontSize: 11.5,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: ExamTheme.primaryDeep,
                            ),
                          ),
                          SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              'Memantau status dari server...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ExamTheme.lightText,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Tombol Keluar — pojok kiri bawah
          Positioned(
            bottom: bottomPad + 16,
            left: 16,
            child: FloatingActionButton.extended(
              heroTag: 'btn_keluar',
              onPressed: () async {
                if (defaultTargetPlatform == TargetPlatform.iOS) {
                  await AuthService.logout();
                  await KioskController.instance.unlock();
                  if (!context.mounted) return;
                  Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
                } else {
                  await SystemNavigator.pop();
                }
              },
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
          ),
          // Tombol Muat Ulang — pojok kanan bawah
          Positioned(
            bottom: bottomPad + 16,
            right: 16,
            child: FloatingActionButton.extended(
              heroTag: 'btn_refresh',
              onPressed: _refreshing ? null : _refresh,
              backgroundColor: ExamTheme.surface,
              foregroundColor: ExamTheme.primaryDeep,
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: ExamTheme.divider),
              ),
              icon: _refreshing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ExamTheme.primaryDeep,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded, size: 18),
              label: Text(
                _refreshing ? 'Memuat...' : 'Muat Ulang',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
