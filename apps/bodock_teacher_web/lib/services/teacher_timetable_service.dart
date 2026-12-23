import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:http/http.dart' as http;

import '../models/teacher_console_models.dart';

/// Result returned by [TeacherTimetableService] for the dashboard timetable card.
class TeacherTimetableFetchResult {
  const TeacherTimetableFetchResult({
    this.myTeachingSlots = const [],
    this.homeroomSlots = const [],
    this.sourceLabel = '',
    this.errorMessage,
  });

  final List<TeacherScheduleSlot> myTeachingSlots;
  final List<TeacherScheduleSlot> homeroomSlots;
  final String sourceLabel;
  final String? errorMessage;

  bool get hasError => errorMessage != null && errorMessage!.trim().isNotEmpty;
}

/// Fetches real-time timetable data for the Teacher Web Console dashboard using
/// Comcigan proxy (NEIS code / school name / lookup) with graceful fallback and
/// structured error reporting — never falling back to hardcoded dummy subjects.
class TeacherTimetableService {
  TeacherTimetableService({http.Client? httpClient})
      : _client = httpClient ?? http.Client(),
        _ownsClient = httpClient == null;

  static const int maxCacheEntries = 64;

  final http.Client _client;
  final bool _ownsClient;
  final Map<String, List<TeacherScheduleSlot>> _homeroomCache = {};
  final Map<String, List<TeacherScheduleSlot>> _teachingCache = {};

  static void _putBoundedCache(
    Map<String, List<TeacherScheduleSlot>> cache,
    String key,
    List<TeacherScheduleSlot> value,
  ) {
    // Re-insert so recently used keys move to the tail (LRU eviction).
    cache.remove(key);
    cache[key] = List<TeacherScheduleSlot>.unmodifiable(value);
    while (cache.length > maxCacheEntries) {
      cache.remove(cache.keys.first);
    }
  }

  static bool _isJsonResponse(http.Response response) {
    final ct = (response.headers['content-type'] ?? '').toLowerCase();
    final trimmed = response.body.trimLeft();
    if (ct.contains('application/json') || ct.contains('+json')) {
      return true;
    }
    if (ct.contains('text/html') ||
        trimmed.startsWith('<!DOCTYPE') ||
        trimmed.startsWith('<!doctype') ||
        trimmed.startsWith('<html')) {
      return false;
    }
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }

  static const List<String> _defaultPeriodTimes = [
    '08:50 - 09:40',
    '09:50 - 10:40',
    '10:50 - 11:40',
    '11:50 - 12:40',
    '13:30 - 14:20',
    '14:30 - 15:20',
    '15:30 - 16:20',
    '16:30 - 17:20',
  ];

  static String periodTimeRange(int period) {
    if (period >= 1 && period <= _defaultPeriodTimes.length) {
      return _defaultPeriodTimes[period - 1];
    }
    return '$period교시';
  }

  Future<TeacherTimetableFetchResult> fetchTodayTimetable({
    required TeacherSession session,
    DateTime? now,
  }) async {
    if (!session.hasSchoolProfile) {
      return const TeacherTimetableFetchResult();
    }

    final targetDate = now ?? DateTime.now();
    // Monday=0 .. Friday=4; weekend defaults to Monday (0) for preview
    final weekdayIndex =
        (targetDate.weekday >= DateTime.monday && targetDate.weekday <= DateTime.friday)
            ? targetDate.weekday - 1
            : 0;

    final homeroomSlots = <TeacherScheduleSlot>[];
    final myTeachingSlots = <TeacherScheduleSlot>[];
    String sourceLabel = '';
    String? errorMessage;

    final cacheKey =
        '${session.officeCode}_${session.normalizedSchoolCode}_${session.schoolName}_${session.homeroomGrade}_${session.homeroomClass}_$weekdayIndex';

    // 1. Homeroom class timetable via Comcigan by-neis / by-school proxy
    try {
      final uri = _buildHomeroomUri(session);
      if (uri != null) {
        final response = await _client
            .get(uri)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200 && _isJsonResponse(response)) {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            final parsed = _parseHomeroomResponse(
              Map<String, dynamic>.from(decoded),
              session: session,
              weekdayIndex: weekdayIndex,
            );
            homeroomSlots.addAll(parsed);
            if (homeroomSlots.isNotEmpty) {
              _putBoundedCache(_homeroomCache, cacheKey, homeroomSlots);
              sourceLabel = '컴시간 실시간 연동';
            }
          }
        } else if (response.statusCode == 404 || !_isJsonResponse(response)) {
          final cached = _homeroomCache[cacheKey];
          if (cached != null && cached.isNotEmpty) {
            homeroomSlots.addAll(cached);
            sourceLabel = '오프라인 캐시 시간표';
          }
          errorMessage =
              '실시간 시간표 API가 현재 점검 중이거나 배포 대기 중입니다 (HTTP ${response.statusCode}). 잠시 후 다시 시도해 주세요.';
        } else {
          final cached = _homeroomCache[cacheKey];
          if (cached != null && cached.isNotEmpty) {
            homeroomSlots.addAll(cached);
            sourceLabel = '오프라인 캐시 시간표';
          }
          errorMessage = '시간표 서버 응답 오류 (HTTP ${response.statusCode})';
        }
      }
    } catch (e) {
      final cached = _homeroomCache[cacheKey];
      if (cached != null && cached.isNotEmpty) {
        homeroomSlots.addAll(cached);
        sourceLabel = '오프라인 캐시 시간표';
      }
      errorMessage = '시간표를 불러오지 못했습니다. 네트워크 연결을 확인해 주세요.';
    }

    // 2. Teacher personal teaching timetable via Comcigan lookup (if school code exists)
    final comciganCode = session.comciganCode.trim();
    if (comciganCode.isNotEmpty) {
      try {
        final lookupUri = Uri.parse(
          '${BodockDomains.comciganProxyBaseUrl}/api/comcigan/lookup'
          '?code=${Uri.encodeQueryComponent(comciganCode)}&offset=0',
        );
        final response = await _client
            .get(lookupUri)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200 && _isJsonResponse(response)) {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            final parsed = _parseTeacherLookupResponse(
              Map<String, dynamic>.from(decoded),
              teacherName: session.teacherName,
              weekdayIndex: weekdayIndex,
            );
            myTeachingSlots.addAll(parsed);
            if (myTeachingSlots.isNotEmpty) {
              _putBoundedCache(_teachingCache, cacheKey, myTeachingSlots);
              if (sourceLabel.isEmpty) {
                sourceLabel = '컴시간 교사 시간표';
              }
            }
          }
        } else {
          final cached = _teachingCache[cacheKey];
          if (cached != null && cached.isNotEmpty) {
            myTeachingSlots.addAll(cached);
            if (sourceLabel.isEmpty) {
              sourceLabel = '오프라인 캐시 시간표';
            }
          }
        }
      } catch (_) {
        final cached = _teachingCache[cacheKey];
        if (cached != null && cached.isNotEmpty) {
          myTeachingSlots.addAll(cached);
          if (sourceLabel.isEmpty) {
            sourceLabel = '오프라인 캐시 시간표';
          }
        }
      }
    }

    // If teacher personal lookup is unavailable, filter homeroom slots matching teacher name
    if (myTeachingSlots.isEmpty && homeroomSlots.isNotEmpty) {
      final cleanTeacher = session.teacherName.trim();
      if (cleanTeacher.isNotEmpty && cleanTeacher != '선생님') {
        final shortName = cleanTeacher.length >= 2
            ? cleanTeacher.substring(0, 2)
            : cleanTeacher;
        for (final slot in homeroomSlots) {
          if (slot.room.contains(cleanTeacher) ||
              slot.room.contains(shortName) ||
              slot.subject.contains(cleanTeacher)) {
            myTeachingSlots.add(slot);
          }
        }
      }
    }

    return TeacherTimetableFetchResult(
      myTeachingSlots: myTeachingSlots,
      homeroomSlots: homeroomSlots,
      sourceLabel: sourceLabel,
      errorMessage:
          (homeroomSlots.isEmpty && myTeachingSlots.isEmpty) ? errorMessage : null,
    );
  }

  Uri? _buildHomeroomUri(TeacherSession session) {
    final base = BodockDomains.comciganProxyBaseUrl;
    final schoolCode = session.normalizedSchoolCode;
    final officeCode = session.officeCode.trim();
    if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
      return Uri.parse('$base/api/comcigan/by-neis').replace(
        queryParameters: {
          'office': officeCode,
          'neisCode': schoolCode,
          'grade': '${session.homeroomGrade}',
          'class': '${session.homeroomClass}',
        },
      );
    }
    final schoolName = session.schoolName.trim();
    if (schoolName.isNotEmpty && schoolName != '우리학교') {
      return Uri.parse('$base/api/comcigan/by-school').replace(
        queryParameters: {
          'school': schoolName,
          'grade': '${session.homeroomGrade}',
          'class': '${session.homeroomClass}',
        },
      );
    }
    return null;
  }

  List<TeacherScheduleSlot> _parseHomeroomResponse(
    Map<String, dynamic> data, {
    required TeacherSession session,
    required int weekdayIndex,
  }) {
    final classLabel = '${session.homeroomGrade}학년 ${session.homeroomClass}반';
    final defaultRoom =
        '${session.homeroomGrade}-${session.homeroomClass} 교실';
    final result = <TeacherScheduleSlot>[];

    // Format A: { "timetable": [ [ {subject, teacher}, ... ], ... ] } (5 days x N periods)
    final tt = data['timetable'] ?? data['days'] ?? data['schedule'];
    if (tt is List && weekdayIndex < tt.length) {
      final dayList = tt[weekdayIndex];
      if (dayList is List) {
        for (var i = 0; i < dayList.length; i++) {
          final cell = dayList[i];
          final slot = _cellToSlot(
            cell,
            period: i + 1,
            classLabel: classLabel,
            defaultRoom: defaultRoom,
          );
          if (slot != null) result.add(slot);
        }
        return result;
      }
    }

    // Format B: { "items": [ { period, subject, teacher, room }, ... ] }
    final items = data['items'] ?? data['periods'];
    if (items is List) {
      for (var i = 0; i < items.length; i++) {
        final cell = items[i];
        final slot = _cellToSlot(
          cell,
          period: i + 1,
          classLabel: classLabel,
          defaultRoom: defaultRoom,
        );
        if (slot != null) result.add(slot);
      }
    }
    return result;
  }

  List<TeacherScheduleSlot> _parseTeacherLookupResponse(
    Map<String, dynamic> data, {
    required String teacherName,
    required int weekdayIndex,
  }) {
    final cleanTeacher = teacherName.trim();
    if (cleanTeacher.isEmpty || cleanTeacher == '선생님') return const [];
    final shortName =
        cleanTeacher.length >= 2 ? cleanTeacher.substring(0, 2) : cleanTeacher;
    final result = <TeacherScheduleSlot>[];

    final classes = data['classes'] ?? data['timetable'];
    if (classes is Map) {
      classes.forEach((classKey, days) {
        if (days is! List || weekdayIndex >= days.length) return;
        final dayList = days[weekdayIndex];
        if (dayList is! List) return;
        for (var i = 0; i < dayList.length; i++) {
          final cell = dayList[i];
          if (cell is! Map) continue;
          final teacher = (cell['teacher'] ?? '').toString().trim();
          final subject = (cell['subject'] ?? '').toString().trim();
          if (subject.isEmpty) continue;
          if (teacher.contains(cleanTeacher) || teacher.contains(shortName)) {
            final period = (cell['period'] is int)
                ? cell['period'] as int
                : i + 1;
            result.add(
              TeacherScheduleSlot(
                period: period,
                timeRange: periodTimeRange(period),
                classLabel: classKey.toString(),
                subject: subject,
                room: (cell['room'] ?? teacher).toString().trim(),
                isHighlight: period == 1,
              ),
            );
          }
        }
      });
    }
    result.sort((a, b) => a.period.compareTo(b.period));
    return result;
  }

  TeacherScheduleSlot? _cellToSlot(
    dynamic cell, {
    required int period,
    required String classLabel,
    required String defaultRoom,
  }) {
    if (cell is String) {
      final trimmed = cell.trim();
      if (trimmed.isEmpty || trimmed == '-') return null;
      return TeacherScheduleSlot(
        period: period,
        timeRange: periodTimeRange(period),
        classLabel: classLabel,
        subject: trimmed,
        room: defaultRoom,
        isHighlight: period == 1,
      );
    }
    if (cell is Map) {
      final subject =
          (cell['subject'] ?? cell['ITRT_CNTNT'] ?? cell['name'] ?? '')
              .toString()
              .trim();
      if (subject.isEmpty || subject == '-') return null;
      final resolvedPeriod = int.tryParse('${cell['period'] ?? cell['PERIO'] ?? ''}') ?? period;
      final teacher = (cell['teacher'] ?? '').toString().trim();
      final room = (cell['room'] ?? '').toString().trim();
      final displayRoom = room.isNotEmpty
          ? room
          : (teacher.isNotEmpty ? '$defaultRoom · $teacher' : defaultRoom);
      return TeacherScheduleSlot(
        period: resolvedPeriod,
        timeRange: periodTimeRange(resolvedPeriod),
        classLabel: (cell['classLabel'] ?? classLabel).toString(),
        subject: subject,
        room: displayRoom,
        isHighlight: resolvedPeriod == 1,
      );
    }
    return null;
  }

  void dispose() {
    _homeroomCache.clear();
    _teachingCache.clear();
    if (_ownsClient) {
      _client.close();
    }
  }
}
