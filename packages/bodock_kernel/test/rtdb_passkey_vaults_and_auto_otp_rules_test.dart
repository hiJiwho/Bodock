import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  test('database.rules.json restricts passkey/vaults and passkey/auto_otp to ownerUid or teacherEmail', () {
    final raw = File('${repoRoot.path}/database.rules.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final rules = decoded['rules'] as Map<String, dynamic>;
    final passkey = rules['passkey'] as Map<String, dynamic>;

    final vaultRule = (passkey['vaults'] as Map)[r'$teacher_key'] as Map<String, dynamic>;
    final vaultRead = vaultRule['.read'] as String;
    final vaultWrite = vaultRule['.write'] as String;
    expect(vaultRead, isNot('auth != null'));
    expect(vaultWrite, isNot('auth != null'));
    expect(vaultRead, contains(r'$teacher_key == auth.uid'));
    expect(vaultRead, contains("data.child('ownerUid').val() == auth.uid"));
    expect(vaultRead, contains("data.child('teacherEmail').val() == auth.token.email"));
    expect(vaultWrite, contains("newData.child('ownerUid').val() == auth.uid"));
    expect(vaultWrite, contains("data.child('ownerUid').val() == auth.uid"));

    final otpRule = (passkey['auto_otp'] as Map)[r'$token'] as Map<String, dynamic>;
    final otpRead = otpRule['.read'] as String;
    final otpWrite = otpRule['.write'] as String;
    expect(otpRead, isNot('auth != null'));
    expect(otpWrite, isNot('auth != null'));
    expect(otpRead, contains("data.child('ownerUid').val() == auth.uid"));
    expect(otpRead, contains("data.child('teacherEmail').val() == auth.token.email"));
    expect(otpWrite, contains("newData.child('ownerUid').val() == auth.uid"));
    expect(otpWrite, contains("data.child('ownerUid').val() == auth.uid"));
  });
}
