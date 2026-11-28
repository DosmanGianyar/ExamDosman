import 'package:dosman_ujian/services/api_service.dart';
import 'package:dosman_ujian/services/exam_service.dart';
import 'package:dosman_ujian/services/kiosk_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  group('ApiService server clock synchronization', () {
    setUp(() {
      ApiService.resetServerClockForTesting();
    });

    tearDown(() {
      ApiService.resetServerClockForTesting();
    });

    test('updateServerClockFromEpoch handles +3h and -3h phone clock drift', () {
      // Server UTC = 1770000000, HP terlambat 3 jam (1770000000 - 10800)
      final slowPhoneUtc =
          DateTime.fromMillisecondsSinceEpoch((1770000000 - 10800) * 1000, isUtc: true);
      ApiService.updateServerClockFromEpoch(1770000000, nowOverride: slowPhoneUtc);
      expect(ApiService.hasServerClockSync, isTrue);
      expect(ApiService.serverClockOffsetSec, 10800);

      // HP lebih cepat 3 jam (1770000000 + 10800)
      final fastPhoneUtc =
          DateTime.fromMillisecondsSinceEpoch((1770000000 + 10800) * 1000, isUtc: true);
      ApiService.updateServerClockFromEpoch(1770000000, nowOverride: fastPhoneUtc);
      expect(ApiService.serverClockOffsetSec, -10800);

      // Mendukung epoch milidetik (13 digit)
      ApiService.updateServerClockFromEpoch(
        1770000000 * 1000,
        nowOverride: slowPhoneUtc,
      );
      expect(ApiService.serverClockOffsetSec, 10800);
    });

    test('updateServerClockFromEpoch ignores non-positive timestamps', () {
      ApiService.updateServerClockFromEpoch(0);
      expect(ApiService.hasServerClockSync, isFalse);
      ApiService.updateServerClockFromEpoch(-123);
      expect(ApiService.hasServerClockSync, isFalse);
    });

    test('extractClockSkewServerEpoch parses server epoch and rejects normal errors', () {
      expect(
        ApiService.extractClockSkewServerEpoch(
          '⛔ Akses Ditolak — Waktu perangkat tidak sinkron dengan server (DOSMAN_SIG_TS_EXPIRED:1770000123).',
        ),
        1770000123,
      );
      expect(
        ApiService.extractClockSkewServerEpoch(
          'Error (DOSMAN_SIG_TS_EXPIRED:1770000123456)',
        ),
        1770000123,
      );
      expect(
        ApiService.extractClockSkewServerEpoch(
          'HTTP Error: 502 Bad Gateway',
        ),
        isNull,
      );
      expect(
        ApiService.extractClockSkewServerEpoch(
          'This attempt has already been finished.',
        ),
        isNull,
      );
    });
  });

  group('ExamService.markActiveExamSession reviewer guard', () {
    final storageStore = <String, String>{};

    setUp(() {
      storageStore.clear();
      KioskController.instance.resetForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureStorageChannel, (call) async {
        final args = (call.arguments as Map?)?.cast<Object?, Object?>() ?? {};
        final key = args['key'] as String?;
        switch (call.method) {
          case 'read':
            return key == null ? null : storageStore[key];
          case 'write':
            if (key != null && args['value'] is String) {
              storageStore[key] = args['value'] as String;
            }
            return null;
          case 'delete':
            if (key != null) storageStore.remove(key);
            return null;
          case 'deleteAll':
            storageStore.clear();
            return null;
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureStorageChannel, null);
      KioskController.instance.resetForTesting();
    });

    test('skips marker for reviewer username even before KioskController.lock sets isReviewer', () async {
      storageStore['dosman_username'] = 'appstore.review';
      expect(KioskController.instance.isReviewer, isFalse);

      await ExamService.markActiveExamSession(
        userId: 580,
        quizId: 12,
        attemptId: 99,
      );
      expect(await ExamService.getActiveExamSessionMarker(), isNull);

      storageStore['dosman_username'] = 'playstore.review';
      await ExamService.markActiveExamSession(
        userId: 581,
        quizId: 12,
        attemptId: 100,
      );
      expect(await ExamService.getActiveExamSessionMarker(), isNull);
    });

    test('persists marker for regular student username', () async {
      storageStore['dosman_username'] = '2024001';

      await ExamService.markActiveExamSession(
        userId: 123,
        quizId: 45,
        attemptId: 678,
      );
      final marker = await ExamService.getActiveExamSessionMarker();
      expect(marker, isNotNull);
      expect(marker!['userId'], 123);
      expect(marker['quizId'], 45);
      expect(marker['attemptId'], 678);
    });
  });
}
