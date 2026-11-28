// ===========================
// DOSMAN UJIAN - Main Entry Point
// Aplikasi Ujian Online Anti-Kecurangan
// SMAN 1 GIANYAR, Bali
// ===========================

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/login_screen.dart';
import 'screens/course_list_screen.dart';
import 'screens/splash_screen.dart';
import 'services/exam_service.dart';
import 'services/kiosk_controller.dart';
import 'theme/exam_theme.dart';
import 'widgets/pin_reminder_layer.dart';

class DosmanHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (X509Certificate cert, String host, int port) {
        return host == '36.93.15.146' || host == 'lms.sman1-gianyar.sch.id';
      };
  }
}

void main() async {
  HttpOverrides.global = DosmanHttpOverrides();
  WidgetsFlutterBinding.ensureInitialized();

  // Kirim ulang suspend yang gagal saat offline pada sesi ujian sebelumnya.
  ExamService.flushPendingSuspend().catchError((_) {});

  // Kunci orientasi ke portrait saja selama ujian
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: ExamTheme.surface,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const DosmanUjianApp());
}

class DosmanUjianApp extends StatefulWidget {
  const DosmanUjianApp({super.key});

  @override
  State<DosmanUjianApp> createState() => _DosmanUjianAppState();
}

class _DosmanUjianAppState extends State<DosmanUjianApp> {
  final GlobalKey<NavigatorState> _rootNavKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    KioskController.instance.initKioskBridge(
      rootNavigatorKey: _rootNavKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _rootNavKey,
      title: 'EXAM DOSMAN',
      debugShowCheckedModeBanner: false,
      theme: ExamTheme.lightTheme,
      builder: (context, child) =>
          PinReminderLayer(child: child ?? const SizedBox.shrink()),
      routes: {
        '/login': (context) => const LoginScreen(),
        '/courses': (context) => const CourseListScreen(),
      },
      home: const SplashScreen(),
    );
  }
}
