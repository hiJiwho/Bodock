import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('G7 join code hardening (6..8 digits)', () {
    test('generateJoinCode defaults to 6 digits and supports 8 digits', () {
      final service = BodockClassSessionService(random: Random(42));
      final code6 = service.generateJoinCode();
      final code8 = service.generateJoinCode(length: 8);
      final codeClampedLow = service.generateJoinCode(length: 4);
      final codeClampedHigh = service.generateJoinCode(length: 12);

      expect(RegExp(r'^[0-9]{6}$').hasMatch(code6), isTrue);
      expect(RegExp(r'^[0-9]{8}$').hasMatch(code8), isTrue);
      expect(RegExp(r'^[0-9]{6}$').hasMatch(codeClampedLow), isTrue);
      expect(RegExp(r'^[0-9]{8}$').hasMatch(codeClampedHigh), isTrue);
    });

    test('sanitizeJoinCode accepts 6 to 8 digits and rejects others', () {
      expect(BodockClassSessionService.sanitizeJoinCode('123456'), '123456');
      expect(BodockClassSessionService.sanitizeJoinCode('123-456-7'), '1234567');
      expect(BodockClassSessionService.sanitizeJoinCode('1234 5678'), '12345678');
      expect(BodockClassSessionService.sanitizeJoinCode('12345'), '');
      expect(BodockClassSessionService.sanitizeJoinCode('123456789'), '');
    });
  });
}
