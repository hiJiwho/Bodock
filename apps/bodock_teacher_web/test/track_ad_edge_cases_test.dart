import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_teacher_web/models/teacher_console_models.dart';

void main() {
  group('Track AD-2: Teacher Web Edge Cases (48h Expiry, AssessmentItem, Ack Safety)', () {
    test('SchoolNoticeItem tracks 48h expiry accurately across active, boundary, expired, and invalid ISO states', () {
      final base = DateTime(2026, 12, 20, 9, 0);
      final notice = SchoolNoticeItem(
        id: 'n1',
        category: '공지',
        title: '겨울방학 안내',
        content: '방학식 일정 확인',
        dateLabel: '12/20',
        createdAtIso: base.toIso8601String(),
      );

      // 10 hours later -> active (38h remaining)
      final t10 = base.add(const Duration(hours: 10));
      expect(notice.isExpired(t10), isFalse);
      expect(notice.remainingUntilExpiry(t10).inHours, 38);
      expect(notice.expiryBadgeLabel(t10), contains('38시간'));

      // 45 hours later -> expiring soon (3h remaining)
      final t45 = base.add(const Duration(hours: 45));
      expect(notice.isExpired(t45), isFalse);
      expect(notice.expiryBadgeLabel(t45), contains('만료 임박'));

      // Exactly 48 hours -> expired
      final t48 = base.add(const Duration(hours: 48));
      expect(notice.isExpired(t48), isTrue);
      expect(notice.remainingUntilExpiry(t48), Duration.zero);
      expect(notice.expiryBadgeLabel(t48), '48시간 만료됨');

      // Invalid ISO strings fail gracefully without throwing
      const malformed = SchoolNoticeItem(
        id: 'n2',
        category: '긴급',
        title: '잘못된 날짜',
        content: '본문',
        dateLabel: '',
        createdAtIso: 'not-a-date',
        expiresAtIso: 'also-invalid',
      );
      expect(malformed.resolvedExpiresAt(), isNull);
      expect(malformed.isExpired(t48), isFalse);
    });

    test('AssessmentItem preserves done and updatedAt across JSON serialization and handles legacy JSON', () {
      const item = AssessmentItem(
        id: 'asmt_1',
        subject: '수학',
        title: '단원평가',
        targetClass: '2-3',
        dueDate: '2026-12-24',
        done: true,
        updatedAt: 1766280000000,
      );
      final roundTrip = AssessmentItem.fromJson(item.toJson());
      expect(roundTrip.done, isTrue);
      expect(roundTrip.updatedAt, 1766280000000);

      // Legacy JSON without done/updatedAt defaults cleanly
      final legacy = AssessmentItem.fromJson({
        'id': 'asmt_legacy',
        'subject': '국어',
        'title': '독후감',
        'targetClass': '전체',
        'dueDate': '2026-12-28',
      });
      expect(legacy.done, isFalse);
      expect(legacy.updatedAt, 0);
    });

    test('MessageAckEntry guards far-future timestamps and enforces schoolCode isolation', () {
      const farFuture = MessageAckEntry(
        classKey: '1-1',
        classLabel: '1-1',
        response: 'confirmed',
        responseText: '',
        respondedAtMs: 99999999999999999,
        schoolCode: '7010057',
      );
      expect(farFuture.formattedTime, '');

      final entries = MessageAckEntry.parseFromRtdb(
        {
          'byClass': {
            '1-1': {
              'classLabel': '1-1',
              'respondedAt': 1766280000000,
              'schoolCode': 'other_school',
            },
            '2-1': {
              'classLabel': '02-01',
              'respondedAt': 1766280000000,
              'schoolCode': '7010057',
            },
          },
        },
        expectedSchoolCode: '7010057',
      );
      expect(entries.length, 1);
      expect(entries.first.classKey, '2-1');
    });
  });
}
