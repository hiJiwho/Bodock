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

  group('RTDB passkey/sessions ownerUid & teacherEmail access guard (BDK-R2-02)', () {
    test('database.rules.json restricts passkey/sessions read/delete to ownerUid or teacherEmail and guards accessToken writes', () {
      final raw = File('${repoRoot.path}/database.rules.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rules = decoded['rules'] as Map<String, dynamic>;
      final passkey = rules['passkey'] as Map<String, dynamic>;
      final sessions = passkey['sessions'] as Map<String, dynamic>;
      final sessionRule = sessions[r'$session_id'] as Map<String, dynamic>;

      final readRule = sessionRule['.read'] as String;
      final writeRule = sessionRule['.write'] as String;

      expect(readRule, isNot('auth != null'));
      expect(readRule, contains("data.child('ownerUid').val() == auth.uid"));
      expect(readRule, contains("data.child('teacherEmail').val() == auth.token.email"));

      expect(writeRule, contains("data.child('ownerUid').val() == auth.uid"));
      expect(writeRule, contains("newData.child('ownerUid').val() == auth.uid"));
      expect(writeRule, contains("newData.child('ownerUid').val() == data.child('ownerUid').val()"));
      expect(writeRule, contains("newData.hasChild('accessToken')"));
      expect(writeRule, contains("newData.child('teacherEmail').val() == auth.token.email"));

      final ownerUidRule = sessionRule['ownerUid'] as Map<String, dynamic>?;
      expect(ownerUidRule, isNotNull);
      expect(ownerUidRule!['.validate'], contains('newData.isString()'));
    });

    test('bodock_module_manager.dart attaches ownerUid on passkey session creation PUT', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      ).readAsStringSync();

      expect(src, contains("if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,"));
    });

    test('hosting/clouddock/connect/index.html uses PATCH in writeRtdbSession to preserve ownerUid', () {
      final html = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();

      expect(
        RegExp(r'async function writeRtdbSession\(targetKey, payload\)[\s\S]*?method:\s*"PATCH"')
            .hasMatch(html),
        isTrue,
      );
    });
  });
}
