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
    this.dueDate,
    this.priority,
  });

  final String title;
  final String? subject;
  final String? dday;
  final DateTime? dueDate;
  final String? priority;

  bool get hasDetectedFields =>
      subject != null || dday != null || priority != null;
}

class BodockTaskDdayInfo {
  const BodockTaskDdayInfo({
    required this.label,
    this.dueDate,
    this.daysDiff,
  });

  final String label;
  final DateTime? dueDate;
  final int? daysDiff;

  bool get isOverdue => daysDiff != null && daysDiff! < 0;
  bool get isToday => daysDiff != null && daysDiff == 0;
  bool get hasDday => label.isNotEmpty;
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
    r'(?:^|\s)(D-(?:day|\d+)|D\+\d+)(?=\s|$)',
    caseSensitive: false,
  );

  static final RegExp _isoDateTokenRe = RegExp(
    r'(?:^|\s)(\d{4})[-./](\d{1,2})[-./](\d{1,2})(?=\s|$)',
  );

  static final RegExp _exactIsoDateRe = RegExp(
    r'^(\d{4})[-./](\d{1,2})[-./](\d{1,2})(?:[T\s].*)?$',
  );

  static final RegExp _exactDdayRe = RegExp(
    r'^D([+-])(day|\d+)$',
    caseSensitive: false,
  );

  static final RegExp _exactMonthDayRe = RegExp(
    r'^(\d{1,2})\s*월\s*(\d{1,2})\s*일$',
  );

  static final RegExp _exactSlashDateRe = RegExp(
    r'^(\d{1,2})/(\d{1,2})$',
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
    DateTime? detectedDueDate;
    String? detectedSubject;
    String? detectedPriority;

    // 1. Priority keyword (긴급 / 중요)
    final urgentMatch = _urgentRe.firstMatch(working);
    if (urgentMatch != null) {
      detectedPriority = '높음';
      working = _removeSpan(working, urgentMatch.start, urgentMatch.end);
    }

    // 2. Date / D-Day extraction (explicit D-N/D+N > YYYY-MM-DD > relative > weekday > M월 D일 > M/D)
    final ddayMatch = _ddayExplicitRe.firstMatch(working);
    if (ddayMatch != null) {
      final token = ddayMatch.group(1)!;
      final resolved = parseDueDate(token, now: today);
      if (resolved != null) {
        detectedDueDate = resolved;
        detectedDday = formatDdayLabel(resolved.difference(today).inDays);
        working = _removeSpan(working, ddayMatch.start, ddayMatch.end);
      } else if (token.toLowerCase() == 'd-day') {
        detectedDday = 'D-Day';
        working = _removeSpan(working, ddayMatch.start, ddayMatch.end);
      }
    } else {
      final isoMatch = _isoDateTokenRe.firstMatch(working);
      if (isoMatch != null) {
        final year = int.tryParse(isoMatch.group(1)!);
        final month = int.tryParse(isoMatch.group(2)!);
        final day = int.tryParse(isoMatch.group(3)!);
        final candidate = _validDate(year, month, day);
        if (candidate != null) {
          detectedDueDate = candidate;
          detectedDday = formatDdayLabel(candidate.difference(today).inDays);
          working = _removeSpan(working, isoMatch.start, isoMatch.end);
        }
      }
    }
    if (detectedDday == null) {
      final relMatch = _relativeDayRe.firstMatch(working);
      if (relMatch != null) {
        final word = relMatch.group(1)!;
        final offset = switch (word) {
          '오늘' => 0,
          '내일' => 1,
          '모레' => 2,
          '글피' => 3,
          _ => null,
        };
        if (offset != null) {
          detectedDueDate = today.add(Duration(days: offset));
          detectedDday = formatDdayLabel(offset);
        }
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
          detectedDueDate = today.add(Duration(days: diff));
          detectedDday = formatDdayLabel(diff);
          working = _removeSpan(working, wdMatch.start, wdMatch.end);
        } else {
          final mdMatch = _monthDayRe.firstMatch(working);
          if (mdMatch != null) {
            final month = int.tryParse(mdMatch.group(1)!);
            final day = int.tryParse(mdMatch.group(2)!);
            final due = _dateForMonthDay(today, month, day);
            if (due != null) {
              detectedDueDate = due;
              detectedDday = formatDdayLabel(due.difference(today).inDays);
              working = _removeSpan(working, mdMatch.start, mdMatch.end);
            }
          } else {
            final slashMatch = _slashDateRe.firstMatch(working);
            if (slashMatch != null) {
              final month = int.tryParse(slashMatch.group(1)!);
              final day = int.tryParse(slashMatch.group(2)!);
              final due = _dateForMonthDay(today, month, day);
              if (due != null) {
                detectedDueDate = due;
                detectedDday = formatDdayLabel(due.difference(today).inDays);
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
      dueDate: detectedDueDate,
      priority: detectedPriority,
    );
  }

  static String _removeSpan(String input, int start, int end) {
    if (start < 0 || end < start || end > input.length) {
      return input.trim();
    }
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

  /// Formats a day difference (`dueDate - today`) into `D-N`, `D-Day`, or `D+N`.
  static String formatDdayLabel(int daysDiff) {
    if (daysDiff == 0) return 'D-Day';
    if (daysDiff > 0) return 'D-$daysDiff';
    return 'D+${-daysDiff}';
  }

  /// Formats a [DateTime] into `YYYY-MM-DD`.
  static String formatDueDateIso(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parses an explicit date or D-Day string (`YYYY-MM-DD`, `YYYY.MM.DD`,
  /// `M월 D일`, `M/D`, `D-3`, `D-Day`, `D+2`, `오늘`/`내일`/`모레`/`글피`)
  /// into a local calendar [DateTime] relative to [now].
  static DateTime? parseDueDate(
    String? raw, {
    DateTime? now,
    bool rollPastMonthDayToNextYear = true,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final anchor = now ?? DateTime.now();
    final today = DateTime(anchor.year, anchor.month, anchor.day);

    final isoMatch = _exactIsoDateRe.firstMatch(trimmed);
    if (isoMatch != null) {
      return _validDate(
        int.tryParse(isoMatch.group(1)!),
        int.tryParse(isoMatch.group(2)!),
        int.tryParse(isoMatch.group(3)!),
      );
    }

    final ddayMatch = _exactDdayRe.firstMatch(trimmed);
    if (ddayMatch != null) {
      final sign = ddayMatch.group(1)!;
      final token = ddayMatch.group(2)!.toLowerCase();
      if (token == 'day') {
        return sign == '-' ? today : null;
      }
      final n = int.tryParse(token);
      if (n == null || n > 36500) return null;
      return sign == '-'
          ? today.add(Duration(days: n))
          : today.subtract(Duration(days: n));
    }

    switch (trimmed) {
      case '오늘':
        return today;
      case '내일':
        return today.add(const Duration(days: 1));
      case '모레':
        return today.add(const Duration(days: 2));
      case '글피':
        return today.add(const Duration(days: 3));
    }

    final mdMatch = _exactMonthDayRe.firstMatch(trimmed);
    if (mdMatch != null) {
      return _dateForMonthDay(
        today,
        int.tryParse(mdMatch.group(1)!),
        int.tryParse(mdMatch.group(2)!),
        rollPastToNextYear: rollPastMonthDayToNextYear,
      );
    }

    final slashMatch = _exactSlashDateRe.firstMatch(trimmed);
    if (slashMatch != null) {
      return _dateForMonthDay(
        today,
        int.tryParse(slashMatch.group(1)!),
        int.tryParse(slashMatch.group(2)!),
        rollPastToNextYear: rollPastMonthDayToNextYear,
      );
    }

    return null;
  }

  /// Resolves the live D-Day display label and day delta for a stored task item
  /// against [now].
  ///
  /// Priority:
  /// 1. Explicit stored `dueDate` / `due_date` / `date` (`YYYY-MM-DD` / ISO).
  /// 2. Explicit date string stored in `dday` (`YYYY-MM-DD`, `M월 D일`, `M/D`).
  /// 3. Legacy `D-N` / `D-Day` / `D+N` string stored in `dday` (anchored to
  ///    `createdAt`/`savedAt` if present, otherwise relative to [now]).
  /// 4. Arbitrary non-date text stored in `dday` (returned as-is, `daysDiff: null`).
  /// 5. Empty / missing -> empty label, `daysDiff: null`.
  static BodockTaskDdayInfo computeDdayForItem(
    Map<String, dynamic> item, {
    DateTime? now,
  }) {
    final anchor = now ?? DateTime.now();
    final today = DateTime(anchor.year, anchor.month, anchor.day);

    final rawDue =
        (item['dueDate'] ?? item['due_date'] ?? item['date'])?.toString().trim() ??
            '';
    if (rawDue.isNotEmpty) {
      final parsedDue = parseDueDate(
        rawDue,
        now: today,
        rollPastMonthDayToNextYear: false,
      );
      if (parsedDue != null) {
        final diff = parsedDue.difference(today).inDays;
        return BodockTaskDdayInfo(
          label: formatDdayLabel(diff),
          dueDate: parsedDue,
          daysDiff: diff,
        );
      }
    }

    final rawDday = (item['dday'] ?? '').toString().trim();
    if (rawDday.isEmpty) {
      return const BodockTaskDdayInfo(label: '');
    }

    // Explicit calendar date stored in dday field (e.g., '2026-12-15', '12/15')
    if (_exactIsoDateRe.hasMatch(rawDday) ||
        _exactMonthDayRe.hasMatch(rawDday) ||
        _exactSlashDateRe.hasMatch(rawDday)) {
      final parsedDue = parseDueDate(
        rawDday,
        now: today,
        rollPastMonthDayToNextYear: false,
      );
      if (parsedDue != null) {
        final diff = parsedDue.difference(today).inDays;
        return BodockTaskDdayInfo(
          label: formatDdayLabel(diff),
          dueDate: parsedDue,
          daysDiff: diff,
        );
      }
    }

    // Legacy D-N / D-Day / D+N string
    final ddayMatch = _exactDdayRe.firstMatch(rawDday);
    if (ddayMatch != null) {
      final createdAnchor = _parseAnchorDate(
        item['createdAt'] ?? item['savedAt'],
      );
      final baseDay = createdAnchor ?? today;
      final due = parseDueDate(rawDday, now: baseDay);
      if (due != null) {
        final diff = due.difference(today).inDays;
        return BodockTaskDdayInfo(
          label: formatDdayLabel(diff),
          dueDate: due,
          daysDiff: diff,
        );
      }
    }

    // Fallback: arbitrary custom text (e.g., '상시')
    return BodockTaskDdayInfo(label: rawDday);
  }

  /// Compares two tasks for imminence sorting:
  /// 1. Active (`done != true`) before completed (`done == true`).
  /// 2. Tasks with a calculable D-Day before tasks without a date.
  /// 3. Ascending by `daysDiff` (`D+n` overdue -> `D-Day` -> `D-1` -> `D-N`).
  static int compareByImminence(
    Map<String, dynamic> a,
    Map<String, dynamic> b, {
    DateTime? now,
  }) {
    final aDone = a['done'] == true;
    final bDone = b['done'] == true;
    if (aDone != bDone) return aDone ? 1 : -1;

    final aInfo = computeDdayForItem(a, now: now);
    final bInfo = computeDdayForItem(b, now: now);
    final aDiff = aInfo.daysDiff;
    final bDiff = bInfo.daysDiff;

    if (aDiff != null && bDiff != null) {
      return aDiff.compareTo(bDiff);
    }
    if (aDiff != null) return -1;
    if (bDiff != null) return 1;
    return 0;
  }

  static DateTime? _parseAnchorDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) {
      final dt = DateTime.fromMillisecondsSinceEpoch(raw);
      return DateTime(dt.year, dt.month, dt.day);
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final asInt = int.tryParse(s);
    if (asInt != null && asInt > 100000000000) {
      final dt = DateTime.fromMillisecondsSinceEpoch(asInt);
      return DateTime(dt.year, dt.month, dt.day);
    }
    final isoMatch = _exactIsoDateRe.firstMatch(s);
    if (isoMatch != null) {
      return _validDate(
        int.tryParse(isoMatch.group(1)!),
        int.tryParse(isoMatch.group(2)!),
        int.tryParse(isoMatch.group(3)!),
      );
    }
    return null;
  }

  static DateTime? _validDate(int? year, int? month, int? day) {
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    return candidate;
  }

  static DateTime? _dateForMonthDay(
    DateTime today,
    int? month,
    int? day, {
    bool rollPastToNextYear = true,
  }) {
    var candidate = _validDate(today.year, month, day);
    if (candidate == null) return null;
    if (rollPastToNextYear && candidate.isBefore(today)) {
      candidate = _validDate(today.year + 1, month, day);
    }
    return candidate;
  }
}
