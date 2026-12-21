import 'package:bodock_kernel/bodock_kernel.dart';

/// Unified RTDB payload schema (shared with Boardest class/teacher apps).
///  - eat_calls/{school}_{g}_{c}
///  - messages/{school}/{g}-{c}/latest
class RtdbPayloads {
  static String school(BodockModuleManager m) {
    final raw = m.schoolCode.trim().isNotEmpty
        ? m.schoolCode.trim()
        : (m.schoolId.trim().isNotEmpty ? m.schoolId.trim() : 'demo');
    return raw.toLowerCase();
  }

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
    await m.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
      'schoolCode': s,
      'grade': grade,
      'classNum': classNum,
      'mealMessage': text,
      'message': text,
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
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await m.syscalls.ipcCall('sys-rtdb', 'set', {
      'path': 'messages/$s/$grade-$classNum/latest',
      'value': {
        ..._base(s, grade, classNum, text),
        'id': 'msg_$nowMs',
        'messageId': 'msg_$nowMs',
        'title': urgent ? '[긴급] 선생님 메시지' : '선생님 메시지',
        'body': text,
        'message': text,
        'from': sender,
        'sender': sender,
        'urgent': urgent,
        'priority': urgent ? '긴급' : '일반',
        'pinned': false,
      },
    });
  }
}
