import 'dart:io';

/// Bell schedule and assembly time settings compatible with all 13 Boardest fields.
class BodockTimeSettings {
  const BodockTimeSettings({
    this.firstPeriodStart = '08:40',
    this.lessonDuration = 45,
    this.breakDuration = 10,
    this.lunchDuration = 50,
    this.lunchAfterPeriod = 4,
    this.periodStartTimes = const <String>[],
    this.morningAssemblyStart = '08:25',
    this.morningAssemblyEnd = '08:40',
    this.morningAssemblyBeforeMinutes,
    this.afternoonAssemblyStart = '16:10',
    this.afternoonAssemblyEnd = '16:30',
    this.afternoonAssemblyAfterMinutes,
    this.afternoonAssemblyDuration,
  });

  final String firstPeriodStart;
  final int lessonDuration;
  final int breakDuration;
  final int lunchDuration;
  final int lunchAfterPeriod;
  final List<String> periodStartTimes;
  final String morningAssemblyStart;
  final String morningAssemblyEnd;
  final int? morningAssemblyBeforeMinutes;
  final String afternoonAssemblyStart;
  final String afternoonAssemblyEnd;
  final int? afternoonAssemblyAfterMinutes;
  final int? afternoonAssemblyDuration;

  factory BodockTimeSettings.fromJson(Map<dynamic, dynamic>? json) {
    if (json == null) {
      return const BodockTimeSettings();
    }

    final rawStarts = json['periodStartTimes'];
    final List<String> parsedStarts;
    if (rawStarts is List) {
      parsedStarts = rawStarts
          .map((e) => e == null ? '' : e.toString().trim())
          .toList(growable: false);
    } else if (rawStarts is Map) {
      var maxPeriod = 0;
      final byPeriod = <int, String>{};
      for (final entry in rawStarts.entries) {
        final p = int.tryParse(entry.key.toString().trim());
        if (p != null && p >= 1 && p <= 12) {
          final v = entry.value == null ? '' : entry.value.toString().trim();
          if (v.isNotEmpty) {
            byPeriod[p] = v;
            if (p > maxPeriod) maxPeriod = p;
          }
        }
      }
      parsedStarts = maxPeriod == 0
          ? const <String>[]
          : List<String>.generate(
              maxPeriod,
              (i) => byPeriod[i + 1] ?? '',
              growable: false,
            );
    } else {
      parsedStarts = const <String>[];
    }

    return BodockTimeSettings(
      firstPeriodStart: _readString(json['firstPeriodStart'], '08:40'),
      lessonDuration: _readInt(json['lessonDuration'], 45),
      breakDuration: _readInt(json['breakDuration'], 10),
      lunchDuration: _readInt(json['lunchDuration'], 50),
      lunchAfterPeriod: _readInt(json['lunchAfterPeriod'], 4),
      periodStartTimes: parsedStarts,
      morningAssemblyStart: _readString(json['morningAssemblyStart'], '08:25'),
      morningAssemblyEnd: _readString(json['morningAssemblyEnd'], '08:40'),
      morningAssemblyBeforeMinutes:
          _readNullableInt(json['morningAssemblyBeforeMinutes']),
      afternoonAssemblyStart:
          _readString(json['afternoonAssemblyStart'], '16:10'),
      afternoonAssemblyEnd: _readString(json['afternoonAssemblyEnd'], '16:30'),
      afternoonAssemblyAfterMinutes:
          _readNullableInt(json['afternoonAssemblyAfterMinutes']),
      afternoonAssemblyDuration:
          _readNullableInt(json['afternoonAssemblyDuration']),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'firstPeriodStart': firstPeriodStart,
      'lessonDuration': lessonDuration,
      'breakDuration': breakDuration,
      'lunchDuration': lunchDuration,
      'lunchAfterPeriod': lunchAfterPeriod,
      'periodStartTimes': List<String>.from(periodStartTimes),
      'morningAssemblyStart': morningAssemblyStart,
      'morningAssemblyEnd': morningAssemblyEnd,
      'morningAssemblyBeforeMinutes': morningAssemblyBeforeMinutes,
      'afternoonAssemblyStart': afternoonAssemblyStart,
      'afternoonAssemblyEnd': afternoonAssemblyEnd,
      'afternoonAssemblyAfterMinutes': afternoonAssemblyAfterMinutes,
      'afternoonAssemblyDuration': afternoonAssemblyDuration,
    };
  }

  BodockTimeSettings copyWith({
    String? firstPeriodStart,
    int? lessonDuration,
    int? breakDuration,
    int? lunchDuration,
    int? lunchAfterPeriod,
    List<String>? periodStartTimes,
    String? morningAssemblyStart,
    String? morningAssemblyEnd,
    int? morningAssemblyBeforeMinutes,
    bool clearMorningAssemblyBeforeMinutes = false,
    String? afternoonAssemblyStart,
    String? afternoonAssemblyEnd,
    int? afternoonAssemblyAfterMinutes,
    bool clearAfternoonAssemblyAfterMinutes = false,
    int? afternoonAssemblyDuration,
    bool clearAfternoonAssemblyDuration = false,
  }) {
    return BodockTimeSettings(
      firstPeriodStart: firstPeriodStart ?? this.firstPeriodStart,
      lessonDuration: lessonDuration ?? this.lessonDuration,
      breakDuration: breakDuration ?? this.breakDuration,
      lunchDuration: lunchDuration ?? this.lunchDuration,
      lunchAfterPeriod: lunchAfterPeriod ?? this.lunchAfterPeriod,
      periodStartTimes: periodStartTimes ?? this.periodStartTimes,
      morningAssemblyStart: morningAssemblyStart ?? this.morningAssemblyStart,
      morningAssemblyEnd: morningAssemblyEnd ?? this.morningAssemblyEnd,
      morningAssemblyBeforeMinutes: clearMorningAssemblyBeforeMinutes
          ? null
          : (morningAssemblyBeforeMinutes ?? this.morningAssemblyBeforeMinutes),
      afternoonAssemblyStart:
          afternoonAssemblyStart ?? this.afternoonAssemblyStart,
      afternoonAssemblyEnd: afternoonAssemblyEnd ?? this.afternoonAssemblyEnd,
      afternoonAssemblyAfterMinutes: clearAfternoonAssemblyAfterMinutes
          ? null
          : (afternoonAssemblyAfterMinutes ??
              this.afternoonAssemblyAfterMinutes),
      afternoonAssemblyDuration: clearAfternoonAssemblyDuration
          ? null
          : (afternoonAssemblyDuration ?? this.afternoonAssemblyDuration),
    );
  }

  static String _readString(dynamic value, String fallback) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }

  static int _readInt(dynamic value, int fallback) {
    final parsed = _readNullableInt(value);
    return parsed ?? fallback;
  }

  static int? _readNullableInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString().trim());
  }
}

/// A single slot in the daily bell schedule.
///
/// [period] encoding:
/// - `1..10`: regular class periods
/// - `0`: lunch (`점심시간`)
/// - `-1`: morning assembly (`조회`)
/// - `-2`: afternoon assembly (`종례`)
/// - `-3`: before school (`등교 전`)
/// - `-4`: after school (`방과 후`)
/// - `-5`: break (`쉬는 시간` / `수업 준비`)
class BodockPeriodSlot {
  const BodockPeriodSlot({
    required this.period,
    required this.label,
    required this.startMinutes,
    required this.endMinutes,
    required this.startText,
    required this.endText,
    this.isLunchPrepBreak = false,
  });

  static const int lunchPeriod = 0;
  static const int morningAssemblyPeriod = -1;
  static const int afternoonAssemblyPeriod = -2;
  static const int beforeSchoolPeriod = -3;
  static const int afterSchoolPeriod = -4;
  static const int breakPeriod = -5;

  final int period;
  final String label;
  final int startMinutes;
  final int endMinutes;
  final String startText;
  final String endText;
  final bool isLunchPrepBreak;

  int get durationMinutes => endMinutes - startMinutes;
  bool get isClassPeriod => period >= 1;

  @override
  String toString() {
    return 'BodockPeriodSlot(period: $period, label: $label, '
        '$startText-$endText, isLunchPrepBreak: $isLunchPrepBreak)';
  }
}

/// Evaluated live status of the bell schedule at a specific [DateTime].
class BodockLivePeriodState {
  const BodockLivePeriodState({
    required this.period,
    required this.label,
    required this.status,
    required this.isWeekend,
    required this.remainingSeconds,
    required this.remainingLabel,
    required this.progress,
    this.isLunchPrepBreak = false,
    this.currentSlot,
    this.nextSlot,
  });

  final int period;
  final String label;

  /// Machine-readable status:
  /// `period`, `break`, `lunch`, `lunch_prep_break`, `morning_assembly`,
  /// `afternoon_assembly`, `before_school`, `after_school`, or `weekend`.
  final String status;

  final bool isWeekend;
  final bool isLunchPrepBreak;
  final int remainingSeconds;
  final String remainingLabel;
  final double progress;
  final BodockPeriodSlot? currentSlot;
  final BodockPeriodSlot? nextSlot;

  bool get isClassActive => !isWeekend && period >= 1;
  bool get isBreak => !isWeekend && period == BodockPeriodSlot.breakPeriod;
  bool get isLunch => !isWeekend && period == BodockPeriodSlot.lunchPeriod;
}

/// Summary of the next upcoming class period for today's timetable.
class BodockNextClassSummary {
  const BodockNextClassSummary({
    required this.period,
    required this.subject,
    required this.startText,
    required this.endText,
    required this.minutesUntilStart,
    this.teacher = '',
  });

  final int period;
  final String subject;
  final String teacher;
  final String startText;
  final String endText;
  final int minutesUntilStart;
}

/// Pure-Dart bell schedule range generator and live period evaluator.
class BodockBellScheduleCalculator {
  const BodockBellScheduleCalculator._();

  static const int _defaultFirstPeriodMinutes = 8 * 60 + 40;
  static const int _lunchGapHeuristicMinutes = 35;
  static const int _lunchPrepBreakMinutes = 10;
  static const int _lunchPrepSplitThresholdMinutes = 15;

  /// Parses an `HH:mm` (or `H:mm`) string into minutes since midnight.
  static int? parseTimeToMinutes(String? text) {
    if (text == null) return null;
    final trimmed = text.trim();
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(trimmed);
    if (match == null) return null;
    final hour = int.tryParse(match.group(1) ?? '');
    final minute = int.tryParse(match.group(2) ?? '');
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return hour * 60 + minute;
  }

  /// Formats minutes since midnight as `HH:mm` (wrapping across midnight).
  static String formatMinutes(int minutes) {
    final normalized = ((minutes % (24 * 60)) + (24 * 60)) % (24 * 60);
    final h = normalized ~/ 60;
    final m = normalized % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  /// Formats remaining seconds into `MM:SS` or `H:MM:SS`.
  static String formatRemainingSeconds(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final hours = safe ~/ 3600;
    final minutes = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${secs.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  /// Generates ordered daily [BodockPeriodSlot] entries for [settings].
  ///
  /// Supports both per-period `periodStartTimes` overrides (using a
  /// `gap >= 35` minute heuristic to detect lunch) and sequential calculation
  /// from `firstPeriodStart`. Includes `조회` (morning assembly), `종례`
  /// (afternoon assembly), and splits lunch into lunch + a 10-minute pre-class
  /// prep break when lunch duration exceeds 15 minutes.
  static List<BodockPeriodSlot> generatePeriodRanges(
    BodockTimeSettings settings, {
    int periodCount = 7,
  }) {
    final count = periodCount.clamp(1, 10);
    final lessonDuration =
        settings.lessonDuration > 0 ? settings.lessonDuration : 45;
    final breakDuration =
        settings.breakDuration >= 0 ? settings.breakDuration : 10;
    final lunchDuration =
        settings.lunchDuration >= 0 ? settings.lunchDuration : 50;
    final firstStart = parseTimeToMinutes(settings.firstPeriodStart) ??
        _defaultFirstPeriodMinutes;

    final parsedOverrides = settings.periodStartTimes
        .map(parseTimeToMinutes)
        .toList(growable: false);
    final hasAnyOverride = parsedOverrides.any((m) => m != null);

    // 1. Build class period slots (1..count).
    final classSlots = <BodockPeriodSlot>[];
    var cursor = firstStart;

    for (var period = 1; period <= count; period++) {
      final overrideStart =
          (period - 1 < parsedOverrides.length) ? parsedOverrides[period - 1] : null;
      final start = overrideStart ?? cursor;
      final end = start + lessonDuration;

      classSlots.add(
        BodockPeriodSlot(
          period: period,
          label: '$period교시',
          startMinutes: start,
          endMinutes: end,
          startText: formatMinutes(start),
          endText: formatMinutes(end),
        ),
      );

      final nextGap =
          (period == settings.lunchAfterPeriod) ? lunchDuration : breakDuration;
      cursor = end + nextGap;
    }

    final slots = <BodockPeriodSlot>[];

    // 2. Morning assembly (조회).
    final firstPeriodSlot = classSlots.first;
    int? morningStart;
    int? morningEnd;
    if (settings.morningAssemblyBeforeMinutes != null &&
        settings.morningAssemblyBeforeMinutes! > 0) {
      morningEnd = firstPeriodSlot.startMinutes;
      morningStart =
          (morningEnd - settings.morningAssemblyBeforeMinutes!).clamp(0, 1440);
    } else {
      morningStart = parseTimeToMinutes(settings.morningAssemblyStart);
      morningEnd = parseTimeToMinutes(settings.morningAssemblyEnd);
    }
    if (morningStart != null &&
        morningEnd != null &&
        morningEnd > morningStart) {
      slots.add(
        BodockPeriodSlot(
          period: BodockPeriodSlot.morningAssemblyPeriod,
          label: '조회',
          startMinutes: morningStart,
          endMinutes: morningEnd,
          startText: formatMinutes(morningStart),
          endText: formatMinutes(morningEnd),
        ),
      );
    }

    // 3. Interleave class periods with breaks and lunch (plus 10m prep break).
    for (var i = 0; i < classSlots.length; i++) {
      final current = classSlots[i];
      slots.add(current);

      if (i + 1 >= classSlots.length) continue;
      final next = classSlots[i + 1];
      final gap = next.startMinutes - current.endMinutes;
      if (gap <= 0) continue;

      final bool isLunchGap;
      if (hasAnyOverride) {
        isLunchGap = gap >= _lunchGapHeuristicMinutes;
      } else {
        isLunchGap =
            current.period == settings.lunchAfterPeriod && lunchDuration > 0;
      }

      if (isLunchGap) {
        final effectiveLunchDuration = hasAnyOverride ? gap : lunchDuration;
        if (effectiveLunchDuration > _lunchPrepSplitThresholdMinutes &&
            gap > _lunchPrepBreakMinutes) {
          final lunchEnd = next.startMinutes - _lunchPrepBreakMinutes;
          slots.add(
            BodockPeriodSlot(
              period: BodockPeriodSlot.lunchPeriod,
              label: '점심시간',
              startMinutes: current.endMinutes,
              endMinutes: lunchEnd,
              startText: formatMinutes(current.endMinutes),
              endText: formatMinutes(lunchEnd),
            ),
          );
          slots.add(
            BodockPeriodSlot(
              period: BodockPeriodSlot.breakPeriod,
              label: '수업 준비',
              startMinutes: lunchEnd,
              endMinutes: next.startMinutes,
              startText: formatMinutes(lunchEnd),
              endText: formatMinutes(next.startMinutes),
              isLunchPrepBreak: true,
            ),
          );
        } else {
          slots.add(
            BodockPeriodSlot(
              period: BodockPeriodSlot.lunchPeriod,
              label: '점심시간',
              startMinutes: current.endMinutes,
              endMinutes: next.startMinutes,
              startText: formatMinutes(current.endMinutes),
              endText: formatMinutes(next.startMinutes),
            ),
          );
        }
      } else {
        slots.add(
          BodockPeriodSlot(
            period: BodockPeriodSlot.breakPeriod,
            label: '쉬는 시간',
            startMinutes: current.endMinutes,
            endMinutes: next.startMinutes,
            startText: formatMinutes(current.endMinutes),
            endText: formatMinutes(next.startMinutes),
          ),
        );
      }
    }

    // 4. Afternoon assembly (종례).
    final lastPeriodSlot = classSlots.last;
    int? afternoonStart;
    int? afternoonEnd;
    if (settings.afternoonAssemblyAfterMinutes != null ||
        settings.afternoonAssemblyDuration != null) {
      final afterMinutes = (settings.afternoonAssemblyAfterMinutes ?? 0) < 0
          ? 0
          : (settings.afternoonAssemblyAfterMinutes ?? 0);
      final durationMinutes = settings.afternoonAssemblyDuration ?? 15;
      if (durationMinutes > 0) {
        afternoonStart = lastPeriodSlot.endMinutes + afterMinutes;
        afternoonEnd = afternoonStart + durationMinutes;
      }
    } else {
      afternoonStart = parseTimeToMinutes(settings.afternoonAssemblyStart);
      afternoonEnd = parseTimeToMinutes(settings.afternoonAssemblyEnd);
    }
    if (afternoonStart != null &&
        afternoonEnd != null &&
        afternoonEnd > afternoonStart) {
      slots.add(
        BodockPeriodSlot(
          period: BodockPeriodSlot.afternoonAssemblyPeriod,
          label: '종례',
          startMinutes: afternoonStart,
          endMinutes: afternoonEnd,
          startText: formatMinutes(afternoonStart),
          endText: formatMinutes(afternoonEnd),
        ),
      );
    }

    slots.sort((a, b) {
      final cmp = a.startMinutes.compareTo(b.startMinutes);
      if (cmp != 0) return cmp;
      return a.endMinutes.compareTo(b.endMinutes);
    });

    return slots;
  }

  /// Evaluates the live bell schedule status at [now].
  static BodockLivePeriodState evaluateNow(
    DateTime now,
    BodockTimeSettings settings, {
    int periodCount = 7,
  }) {
    if (now.weekday >= DateTime.saturday) {
      return const BodockLivePeriodState(
        period: BodockPeriodSlot.afterSchoolPeriod,
        label: '주말',
        status: 'weekend',
        isWeekend: true,
        remainingSeconds: 0,
        remainingLabel: '00:00',
        progress: 0.0,
      );
    }

    final slots = generatePeriodRanges(settings, periodCount: periodCount);
    if (slots.isEmpty) {
      return const BodockLivePeriodState(
        period: BodockPeriodSlot.afterSchoolPeriod,
        label: '방과 후',
        status: 'after_school',
        isWeekend: false,
        remainingSeconds: 0,
        remainingLabel: '00:00',
        progress: 1.0,
      );
    }

    final nowSeconds = now.hour * 3600 + now.minute * 60 + now.second;

    // Active slot match.
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final startSec = slot.startMinutes * 60;
      final endSec = slot.endMinutes * 60;
      if (nowSeconds >= startSec && nowSeconds < endSec) {
        final totalSec = endSec - startSec;
        final elapsedSec = nowSeconds - startSec;
        final remainingSec = endSec - nowSeconds;
        final progress =
            totalSec > 0 ? (elapsedSec / totalSec).clamp(0.0, 1.0) : 0.0;
        final nextSlot = (i + 1 < slots.length) ? slots[i + 1] : null;
        return BodockLivePeriodState(
          period: slot.period,
          label: slot.label,
          status: _statusForSlot(slot),
          isWeekend: false,
          isLunchPrepBreak: slot.isLunchPrepBreak,
          remainingSeconds: remainingSec,
          remainingLabel: formatRemainingSeconds(remainingSec),
          progress: progress,
          currentSlot: slot,
          nextSlot: nextSlot,
        );
      }
    }

    // Before first slot.
    final firstSlot = slots.first;
    final firstStartSec = firstSlot.startMinutes * 60;
    if (nowSeconds < firstStartSec) {
      final remainingSec = firstStartSec - nowSeconds;
      return BodockLivePeriodState(
        period: BodockPeriodSlot.beforeSchoolPeriod,
        label: '등교 전',
        status: 'before_school',
        isWeekend: false,
        remainingSeconds: remainingSec,
        remainingLabel: formatRemainingSeconds(remainingSec),
        progress: 0.0,
        nextSlot: firstSlot,
      );
    }

    // Inter-slot gap (e.g., between morning assembly and 1st period, or
    // between last period and afternoon assembly).
    for (var i = 0; i < slots.length - 1; i++) {
      final prev = slots[i];
      final next = slots[i + 1];
      final gapStartSec = prev.endMinutes * 60;
      final gapEndSec = next.startMinutes * 60;
      if (nowSeconds >= gapStartSec && nowSeconds < gapEndSec) {
        final totalSec = gapEndSec - gapStartSec;
        final elapsedSec = nowSeconds - gapStartSec;
        final remainingSec = gapEndSec - nowSeconds;
        final progress =
            totalSec > 0 ? (elapsedSec / totalSec).clamp(0.0, 1.0) : 0.0;
        return BodockLivePeriodState(
          period: BodockPeriodSlot.breakPeriod,
          label: '쉬는 시간',
          status: 'break',
          isWeekend: false,
          remainingSeconds: remainingSec,
          remainingLabel: formatRemainingSeconds(remainingSec),
          progress: progress,
          nextSlot: next,
        );
      }
    }

    // After last slot.
    return const BodockLivePeriodState(
      period: BodockPeriodSlot.afterSchoolPeriod,
      label: '방과 후',
      status: 'after_school',
      isWeekend: false,
      remainingSeconds: 0,
      remainingLabel: '00:00',
      progress: 1.0,
    );
  }

  static String _statusForSlot(BodockPeriodSlot slot) {
    if (slot.period >= 1) return 'period';
    if (slot.period == BodockPeriodSlot.lunchPeriod) return 'lunch';
    if (slot.period == BodockPeriodSlot.morningAssemblyPeriod) {
      return 'morning_assembly';
    }
    if (slot.period == BodockPeriodSlot.afternoonAssemblyPeriod) {
      return 'afternoon_assembly';
    }
    if (slot.period == BodockPeriodSlot.breakPeriod) {
      return slot.isLunchPrepBreak ? 'lunch_prep_break' : 'break';
    }
    if (slot.period == BodockPeriodSlot.beforeSchoolPeriod) {
      return 'before_school';
    }
    return 'after_school';
  }

  /// Computes the next upcoming class period from [todayPeriods] relative to [now].
  ///
  /// Returns `null` when [todayPeriods] is empty, on weekends (unless
  /// [includeWeekends] is `true`), or when all classes for the day have already
  /// started or finished.
  static BodockNextClassSummary? computeNextClass({
    required DateTime now,
    required List<dynamic> todayPeriods,
    BodockTimeSettings settings = const BodockTimeSettings(),
    bool includeWeekends = false,
  }) {
    if (todayPeriods.isEmpty) return null;
    if (!includeWeekends && now.weekday >= DateTime.saturday) return null;

    final periodCount = todayPeriods.length.clamp(1, 10);
    final classSlots = generatePeriodRanges(
      settings,
      periodCount: periodCount,
    ).where((s) => s.isClassPeriod);

    final nowSeconds = now.hour * 3600 + now.minute * 60 + now.second;

    for (final slot in classSlots) {
      final startSeconds = slot.startMinutes * 60;
      if (startSeconds <= nowSeconds) continue;

      final idx = slot.period - 1;
      if (idx < 0 || idx >= todayPeriods.length) continue;

      final parsed = _extractSubjectAndTeacher(todayPeriods[idx]);
      if (parsed == null) continue;

      final diffSeconds = startSeconds - nowSeconds;
      final minutesUntilStart = ((diffSeconds + 59) ~/ 60).clamp(1, 1440);
      return BodockNextClassSummary(
        period: slot.period,
        subject: parsed.$1,
        teacher: parsed.$2,
        startText: slot.startText,
        endText: slot.endText,
        minutesUntilStart: minutesUntilStart,
      );
    }
    return null;
  }

  static (String, String)? _extractSubjectAndTeacher(dynamic raw) {
    if (raw == null) return null;
    String subject = '';
    String teacher = '';
    if (raw is Map) {
      subject = (raw['subject'] ??
              raw['ITRT_CNTNT'] ??
              raw['name'] ??
              raw['title'] ??
              '')
          .toString()
          .trim();
      teacher = (raw['teacher'] ?? '').toString().trim();
    } else {
      subject = raw.toString().trim();
    }
    if (subject.isEmpty ||
        subject == '-' ||
        subject.startsWith('{') ||
        subject.startsWith('[')) {
      return null;
    }
    if (teacher == '-' || teacher.startsWith('{') || teacher.startsWith('[')) {
      teacher = '';
    }
    return (subject, teacher);
  }
}

/// Singleton network time synchronizer using HTTP `Date` header with RTT/2
/// compensation.
class BodockNetworkTimeService {
  BodockNetworkTimeService._();

  static final BodockNetworkTimeService instance = BodockNetworkTimeService._();

  factory BodockNetworkTimeService() => instance;

  static const bool _isWeb = bool.fromEnvironment('dart.library.js_util');
  static final Uri _syncUri =
      Uri.parse('https://clients3.google.com/generate_204');

  Duration _offset = Duration.zero;
  bool _synced = false;
  DateTime? _lastSyncAt;

  /// Current local time adjusted by the latest network offset.
  DateTime get now => DateTime.now().add(_offset);

  /// Latest computed clock offset (`serverTime - localTime`).
  Duration get offset => _offset;

  /// Whether at least one sync has succeeded.
  bool get isSynced => _synced;

  /// Timestamp of the last successful sync in UTC.
  DateTime? get lastSyncAt => _lastSyncAt;

  /// Synchronizes clock offset using Google's `generate_204` HTTP `Date`
  /// header with `RTT/2` compensation. Safe no-op on failure or on web.
  Future<void> sync({Duration timeout = const Duration(seconds: 4)}) async {
    if (_isWeb) return;

    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = timeout;
      final t0 = DateTime.now().toUtc();
      final request = await client.headUrl(_syncUri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      final t1 = DateTime.now().toUtc();

      final dateHeader = response.headers.value(HttpHeaders.dateHeader);
      await response.drain<void>().timeout(timeout);

      if (dateHeader == null || dateHeader.trim().isEmpty) return;
      final serverDate = HttpDate.parse(dateHeader).toUtc();
      final rttMicros = t1.difference(t0).inMicroseconds;
      final halfRtt =
          Duration(microseconds: rttMicros > 0 ? rttMicros ~/ 2 : 0);
      final compensatedServerTime = serverDate.add(halfRtt);

      _offset = compensatedServerTime.difference(t1);
      _synced = true;
      _lastSyncAt = t1;
    } catch (_) {
      // Safe no-op on network, TLS, timeout, or platform failure.
    } finally {
      client?.close(force: true);
    }
  }
}
