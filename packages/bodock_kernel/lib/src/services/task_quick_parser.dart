/// Rule-based Korean natural-language quick input parser for TaskDock.
///
/// Parses shorthand classroom task inputs such as:
/// - `"내일 수학 시험 준비"` -> subject: `'수학'`, dday: `'D-1'`, title: `'시험 준비'`
/// - `"금요일 3교시 영어 발표"` -> subject: `'영어'`, dday: `'D-N'`, title: `'3교시 발표'`
/// - `"오늘 과학 숙제"` -> subject: `'과학'`, dday: `'D-Day'`, title: `'숙제'`
/// - `"4월 20일 역사 수행평가"` -> subject: `'역사'`, dday: `'D-N'`, title: `'수행평가'`
/// - `"D-2 정보 코딩 과제"` -> subject: `'정보'`, dday: `'D-2'`, title: `'코딩 과제'`
library;

class BodockParsedTaskInput {
  const BodockParsedTaskInput({
    required this.title,
    this.subject,
    this.dday,
    this.priority,
  });

  final String title;
  final String? subject;
  final String? dday;
  final String? priority;

  bool get hasDetectedFields =>
      subject != null || dday != null || priority != null;
}

class BodockTaskQuickParser {
  BodockTaskQuickParser._();

  /// Common Korean K-12 school subjects sorted longest-first so compound names
  /// (e.g. `화법과 작문`, `확률과 통계`, `기술가정`) match before shorter stems.
  static const List<String> _knownSubjects = <String>[
    '화법과 작문',
    '확률과 통계',
    '생활과 윤리',
    '윤리와 사상',
    '통합과학',
    '통합사회',
    '생명과학',
    '지구과학',
    '기술가정',
    '제2외국어',
    '한국지리',
    '세계지리',
    '동아시아사',
    '정치와 법',
    '사회문화',
    '미적분',
    '물리학',
    '한국사',
    '세계사',
    '일본어',
    '중국어',
    '동아리',
    '국어',
    '문학',
    '독서',
    '수학',
    '기하',
    '영어',
    '과학',
    '물리',
    '화학',
    '사회',
    '역사',
    '도덕',
    '윤리',
    '기술',
    '가정',
    '정보',
    '체육',
    '음악',
    '미술',
    '한문',
    '진로',
    '창체',
    '자율',
    '경제',
  ];

  static const Map<String, int> _weekdayMap = <String, int>{
    '월': DateTime.monday,
    '화': DateTime.tuesday,
    '수': DateTime.wednesday,
    '목': DateTime.thursday,
    '금': DateTime.friday,
    '토': DateTime.saturday,
    '일': DateTime.sunday,
  };

  static final RegExp _ddayExplicitRe = RegExp(
    r'(?:^|\s)(D-(?:day|\d+))(?=\s|$)',
    caseSensitive: false,
  );

  static final RegExp _relativeDayRe = RegExp(
    r'(?:^|\s)(오늘|내일|모레|글피)(?:까지)?(?=\s|$)',
  );

  static final RegExp _weekdayRe = RegExp(
    r'(?:^|\s)(?:(이번\s*주|다음\s*주)\s*)?([월화수목금토일])요일(?:까지)?(?=\s|$)',
  );

  static final RegExp _monthDayRe = RegExp(
    r'(?:^|\s)(\d{1,2})\s*월\s*(\d{1,2})\s*일(?:까지)?(?=\s|$)',
  );

  static final RegExp _slashDateRe = RegExp(
    r'(?:^|\s)(\d{1,2})/(\d{1,2})(?=\s|$)',
  );

  static final RegExp _urgentRe = RegExp(
    r'(?:^|\s)(?:\[?(?:긴급|중요)\]?)(?=\s|$)',
  );

  static BodockParsedTaskInput parse(String raw, {DateTime? now}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const BodockParsedTaskInput(title: '');
    }

    final anchor = now ?? DateTime.now();
    final today = DateTime(anchor.year, anchor.month, anchor.day);

    var working = trimmed;
    String? detectedDday;
    String? detectedSubject;
    String? detectedPriority;

    // 1. Priority keyword (긴급 / 중요)
    final urgentMatch = _urgentRe.firstMatch(working);
    if (urgentMatch != null) {
      detectedPriority = '높음';
      working = _removeSpan(working, urgentMatch.start, urgentMatch.end);
    }

    // 2. Date / D-Day extraction (explicit D-N > relative > weekday > M월 D일 > M/D)
    final ddayMatch = _ddayExplicitRe.firstMatch(working);
    if (ddayMatch != null) {
      final token = ddayMatch.group(1)!;
      detectedDday = token.toLowerCase() == 'd-day'
          ? 'D-Day'
          : token.toUpperCase();
      working = _removeSpan(working, ddayMatch.start, ddayMatch.end);
    } else {
      final relMatch = _relativeDayRe.firstMatch(working);
      if (relMatch != null) {
        final word = relMatch.group(1)!;
        detectedDday = switch (word) {
          '오늘' => 'D-Day',
          '내일' => 'D-1',
          '모레' => 'D-2',
          '글피' => 'D-3',
          _ => null,
        };
        working = _removeSpan(working, relMatch.start, relMatch.end);
      } else {
        final wdMatch = _weekdayRe.firstMatch(working);
        if (wdMatch != null) {
          final weekPrefix = wdMatch.group(1)?.replaceAll(' ', '');
          final dayChar = wdMatch.group(2)!;
          final targetWeekday = _weekdayMap[dayChar]!;
          final diff = _daysUntilWeekday(
            today.weekday,
            targetWeekday,
            nextWeek: weekPrefix == '다음주',
          );
          detectedDday = diff == 0 ? 'D-Day' : 'D-$diff';
          working = _removeSpan(working, wdMatch.start, wdMatch.end);
        } else {
          final mdMatch = _monthDayRe.firstMatch(working);
          if (mdMatch != null) {
            final month = int.tryParse(mdMatch.group(1)!);
            final day = int.tryParse(mdMatch.group(2)!);
            final dday = _ddayForMonthDay(today, month, day);
            if (dday != null) {
              detectedDday = dday;
              working = _removeSpan(working, mdMatch.start, mdMatch.end);
            }
          } else {
            final slashMatch = _slashDateRe.firstMatch(working);
            if (slashMatch != null) {
              final month = int.tryParse(slashMatch.group(1)!);
              final day = int.tryParse(slashMatch.group(2)!);
              final dday = _ddayForMonthDay(today, month, day);
              if (dday != null) {
                detectedDday = dday;
                working = _removeSpan(working, slashMatch.start, slashMatch.end);
              }
            }
          }
        }
      }
    }

    // 3. Subject extraction (standalone token match)
    for (final subj in _knownSubjects) {
      final re = RegExp(
        '(?:^|\\s)${RegExp.escape(subj)}(?=\\s|\$)',
      );
      final m = re.firstMatch(working);
      if (m != null) {
        detectedSubject = subj;
        working = _removeSpan(working, m.start, m.end);
        break;
      }
    }

    final cleanedTitle = working.replaceAll(RegExp(r'\s+'), ' ').trim();
    return BodockParsedTaskInput(
      title: cleanedTitle.isNotEmpty ? cleanedTitle : trimmed,
      subject: detectedSubject,
      dday: detectedDday,
      priority: detectedPriority,
    );
  }

  static String _removeSpan(String input, int start, int end) {
    final before = input.substring(0, start);
    final after = input.substring(end);
    return '$before $after'.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int _daysUntilWeekday(
    int currentWeekday,
    int targetWeekday, {
    required bool nextWeek,
  }) {
    if (nextWeek) {
      final daysToNextMonday = 8 - currentWeekday;
      return daysToNextMonday + (targetWeekday - DateTime.monday);
    }
    var diff = targetWeekday - currentWeekday;
    if (diff < 0) diff += 7;
    return diff;
  }

  static String? _ddayForMonthDay(DateTime today, int? month, int? day) {
    if (month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    var candidate = DateTime(today.year, month, day);
    // Reject invalid calendar dates like 2월 30일 that overflowed.
    if (candidate.month != month || candidate.day != day) return null;
    if (candidate.isBefore(today)) {
      candidate = DateTime(today.year + 1, month, day);
      if (candidate.month != month || candidate.day != day) return null;
    }
    final diff = candidate.difference(today).inDays;
    return diff == 0 ? 'D-Day' : 'D-$diff';
  }
}
