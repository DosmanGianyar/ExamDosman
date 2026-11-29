import 'package:flutter_test/flutter_test.dart';
import 'package:dosman_ujian/services/kiosk_controller.dart';

void main() {
  group('Dual Exit Password (Master + Terjadwal)', () {
    test('parseExitPasswordResponse supports dual master + scheduled passwords', () {
      final parsed = KioskController.parseExitPasswordResponse({
        'password': 'MASTER01',
        'master_password': 'MASTER01',
        'passwords': ['MASTER01', '482910', '991122'],
        'scheduled_passwords': ['482910', '991122'],
      });

      expect(parsed.success, isTrue);
      expect(parsed.password, 'MASTER01');
      expect(parsed.validPasswords, ['MASTER01', '482910', '991122']);
      expect(parsed.requiresPassword, isTrue);
      expect(parsed.matches('MASTER01'), isTrue);
      expect(parsed.matches('  482910  '), isTrue);
      expect(parsed.matches('991122'), isTrue);
      expect(parsed.matches('WRONG'), isFalse);
      expect(parsed.matches(''), isFalse);
    });

    test('parseExitPasswordResponse stays backward-compatible with legacy server JSON', () {
      final parsed = KioskController.parseExitPasswordResponse({
        'password': '  OLD999  ',
      });

      expect(parsed.success, isTrue);
      expect(parsed.password, 'OLD999');
      expect(parsed.validPasswords, ['OLD999']);
      expect(parsed.requiresPassword, isTrue);
      expect(parsed.matches('OLD999'), isTrue);
      expect(parsed.matches('OTHER'), isFalse);
    });

    test('parseExitPasswordResponse allows empty master when scheduled password is active', () {
      final parsed = KioskController.parseExitPasswordResponse({
        'password': '',
        'master_password': '',
        'passwords': ['778899'],
        'scheduled_passwords': ['778899'],
      });

      expect(parsed.success, isTrue);
      expect(parsed.password, '');
      expect(parsed.validPasswords, ['778899']);
      expect(parsed.requiresPassword, isTrue);
      expect(parsed.matches('778899'), isTrue);
      expect(parsed.matches(''), isFalse);
    });

    test('parseExitPasswordResponse detects free-exit when both master and schedules are empty', () {
      final parsed = KioskController.parseExitPasswordResponse({
        'password': '',
        'master_password': '',
        'passwords': <String>[],
        'scheduled_passwords': <String>[],
      });

      expect(parsed.success, isTrue);
      expect(parsed.password, '');
      expect(parsed.validPasswords, isEmpty);
      expect(parsed.requiresPassword, isFalse);
    });

    test('parseExitPasswordResponse rejects malformed payloads safely', () {
      final parsed = KioskController.parseExitPasswordResponse({
        'error': 'Server error',
      });

      expect(parsed.success, isFalse);
    });
  });
}
