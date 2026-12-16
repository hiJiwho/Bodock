import 'package:bodock_kernel/bodock_kernel.dart';

/// Unified RTDB payload schema (shared with Boardest class/teacher apps).
///  - eat_calls/{school}_{g}_{c}
///  - messages/{school}/{g}-{c}/latest
class RtdbPayloads {
  static String school(BodockModuleManager m) =>
      m.schoolCode.isNotEmpty
          ? m.schoolCode
          : (m.schoolId.isNotEmpty ? m.schoolId : 'demo');

  static Map<String, dynamic> _base(
      String schoolCode, int grade, int classNum, String text) {
    return {
      'schoolCode': schoolCode,
      'classId': '$grade-$classNum',
      'text': text,
      'grade': grade,
      'classNum': classNum,
      'sentAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  static Future<void> sendEatCall(
      BodockModuleManager m, int grade, int classNum, String text) async {
    final s = school(m);
    await m.syscalls.ipcCall('sys-rtdb', 'set', {
      'path': 'eat_calls/${s}_${grade}_$classNum',
      'value': _base(s, grade, classNum, text),
    });
  }

  static Future<void> sendMessage(
    BodockModuleManager m,
    int grade,
    int classNum,
    String text, {
    String sender = '교사',
    bool urgent = false,
  }) async {
    final s = school(m);
    await m.syscalls.ipcCall('sys-rtdb', 'set', {
      'path': 'messages/$s/$grade-$classNum/latest',
      'value': {
        ..._base(s, grade, classNum, text),
        'sender': sender,
        'urgent': urgent,
      },
    });
  }
}
