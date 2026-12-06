import 'package:flutter/material.dart';

/// Shared endpoints and constants for Bo-dock Teacher Web Console.
abstract final class TeacherConsoleConstants {
  static const String appTitle = 'Bo-dock Teacher — 교사용 통합 웹 콘솔';
  static const String cloudConnectUrl = 'https://boardest-cloud-connect.web.app';
  static const String rtdbBaseUrl =
      'https://jiwhosboardest-default-rtdb.firebaseio.com';
  static const double desktopBreakpoint = 800;

  static const List<String> weekdayLabels = ['월', '화', '수', '목', '금'];
}

/// Active teacher session profile shared across all 7 console tabs.
class TeacherSession {
  const TeacherSession({
    this.teacherName = '김지호 선생님',
    this.schoolName = '보독고등학교',
    this.schoolCode = 'bodock_demo',
    this.homeroomGrade = 2,
    this.homeroomClass = 3,
    this.enableRemoteSync = true,
  });

  final String teacherName;
  final String schoolName;
  final String schoolCode;
  final int homeroomGrade;
  final int homeroomClass;
  final bool enableRemoteSync;

  TeacherSession copyWith({
    String? teacherName,
    String? schoolName,
    String? schoolCode,
    int? homeroomGrade,
    int? homeroomClass,
    bool? enableRemoteSync,
  }) {
    return TeacherSession(
      teacherName: teacherName ?? this.teacherName,
      schoolName: schoolName ?? this.schoolName,
      schoolCode: schoolCode ?? this.schoolCode,
      homeroomGrade: homeroomGrade ?? this.homeroomGrade,
      homeroomClass: homeroomClass ?? this.homeroomClass,
      enableRemoteSync: enableRemoteSync ?? this.enableRemoteSync,
    );
  }
}

/// Navigation metadata for each of the 7 non-modular teacher console tabs.
class TeacherNavTab {
  const TeacherNavTab({
    required this.index,
    required this.label,
    required this.shortLabel,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  final int index;
  final String label;
  final String shortLabel;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
}

/// Single period slot in the teacher's daily schedule summary.
class TeacherScheduleSlot {
  const TeacherScheduleSlot({
    required this.period,
    required this.timeRange,
    required this.classLabel,
    required this.subject,
    required this.room,
    this.isHighlight = false,
  });

  final int period;
  final String timeRange;
  final String classLabel;
  final String subject;
  final String room;
  final bool isHighlight;
}

/// Persisted classroom message record for Tab 2 (쪽지).
class TeacherMessageRecord {
  const TeacherMessageRecord({
    required this.id,
    required this.targetLabel,
    required this.targetKey,
    required this.title,
    required this.body,
    required this.priority,
    required this.sender,
    required this.timeLabel,
    this.synced = false,
  });

  final String id;
  final String targetLabel;
  final String targetKey;
  final String title;
  final String body;
  final String priority; // 'normal' | 'urgent'
  final String sender;
  final String timeLabel;
  final bool synced;

  bool get isUrgent => priority == 'urgent';

  Map<String, dynamic> toJson() => {
        'id': id,
        'targetLabel': targetLabel,
        'targetKey': targetKey,
        'title': title,
        'body': body,
        'priority': priority,
        'sender': sender,
        'timeLabel': timeLabel,
        'synced': synced,
      };

  factory TeacherMessageRecord.fromJson(Map<String, dynamic> json) {
    return TeacherMessageRecord(
      id: json['id']?.toString() ?? '',
      targetLabel: json['targetLabel']?.toString() ?? '전체 학급',
      targetKey: json['targetKey']?.toString() ?? 'ALL',
      title: json['title']?.toString() ?? '교실 안내 쪽지',
      body: json['body']?.toString() ?? '',
      priority: json['priority']?.toString() ?? 'normal',
      sender: json['sender']?.toString() ?? '교사',
      timeLabel: json['timeLabel']?.toString() ?? '',
      synced: json['synced'] == true,
    );
  }
}

/// Persisted performance assessment item for Tab 4 (수행평가 · 공지).
class AssessmentItem {
  const AssessmentItem({
    required this.id,
    required this.subject,
    required this.title,
    required this.targetClass,
    required this.dueDate,
    this.note = '',
  });

  final String id;
  final String subject;
  final String title;
  final String targetClass;
  final String dueDate; // YYYY-MM-DD
  final String note;

  /// Computes D-Day label relative to [referenceDate] (defaults to today).
  String dDayLabel([DateTime? referenceDate]) {
    final parsed = DateTime.tryParse(dueDate);
    if (parsed == null) return '일정 미정';
    final now = referenceDate ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = due.difference(today).inDays;
    if (diff == 0) return 'D-Day';
    if (diff > 0) return 'D-$diff';
    return 'D+${diff.abs()}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'subject': subject,
        'title': title,
        'targetClass': targetClass,
        'dueDate': dueDate,
        'note': note,
      };

  factory AssessmentItem.fromJson(Map<String, dynamic> json) {
    return AssessmentItem(
      id: json['id']?.toString() ?? '',
      subject: json['subject']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      targetClass: json['targetClass']?.toString() ?? '전체',
      dueDate: json['dueDate']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
    );
  }
}

/// Persisted school announcement / event card for Tab 4 (수행평가 · 공지).
class SchoolNoticeItem {
  const SchoolNoticeItem({
    required this.id,
    required this.category,
    required this.title,
    required this.content,
    required this.dateLabel,
  });

  final String id;
  final String category; // '공지' | '행사' | '긴급'
  final String title;
  final String content;
  final String dateLabel;

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'title': title,
        'content': content,
        'dateLabel': dateLabel,
      };

  factory SchoolNoticeItem.fromJson(Map<String, dynamic> json) {
    return SchoolNoticeItem(
      id: json['id']?.toString() ?? '',
      category: json['category']?.toString() ?? '공지',
      title: json['title']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      dateLabel: json['dateLabel']?.toString() ?? '',
    );
  }
}
