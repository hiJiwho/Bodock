import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../services/wallpaper_luminance_service.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';

/// Authentic Android 15 Material You AOSP widgets, Translucent Wallpaper-Aware
/// Glass Bodock live school widgets, and native Android System AppWidget hosting.
class WebWidgetCard extends StatelessWidget {
  const WebWidgetCard({
    super.key,
    required this.item,
    required this.settings,
    required this.isResizing,
    required this.onOpen,
    required this.onSecondaryTap,
    required this.onResizeDelta,
    required this.onExitResize,
    this.now,
    this.cellWidth = 84.0,
    this.cellHeight = 96.0,
    this.manager,
    this.wallpaperStyle,
    this.onOpenModule,
    this.onRefresh,
  });

  final LauncherItem item;
  final LauncherVisualSettings settings;
  final bool isResizing;
  final VoidCallback onOpen;
  final GestureTapDownCallback? onSecondaryTap;
  final void Function(int deltaX, int deltaY) onResizeDelta;
  final VoidCallback onExitResize;
  final DateTime? now;
  final double cellWidth;
  final double cellHeight;
  final BodockModuleManager? manager;
  final WallpaperAdaptiveStyle? wallpaperStyle;
  final ValueChanged<String>? onOpenModule;
  final VoidCallback? onRefresh;

  WallpaperAdaptiveStyle get _style =>
      wallpaperStyle ?? WallpaperAdaptiveStyle.darkDefault;

  bool get _isAndroidAppWidget {
    final wk = item.widgetKind?.toLowerCase();
    if (wk == 'android_app_widget' ||
        (wk != null && wk.startsWith('android_app_widget'))) {
      return true;
    }
    final u = item.url?.toLowerCase() ?? '';
    if (u.startsWith('android-widget://') ||
        u.startsWith('widget://android_app_widget')) {
      return true;
    }
    return false;
  }

  int? _extractAppWidgetId() {
    final u = item.url?.trim() ?? '';
    if (u.startsWith('android-widget://')) {
      final raw = u.substring('android-widget://'.length).split('?').first;
      final parsed = int.tryParse(raw);
      if (parsed != null && parsed > 0) return parsed;
    }
    final uri = Uri.tryParse(u);
    if (uri != null) {
      final fromParam = int.tryParse(
        uri.queryParameters['appWidgetId'] ?? uri.queryParameters['id'] ?? '',
      );
      if (fromParam != null && fromParam > 0) return fromParam;
      if (uri.host.isNotEmpty) {
        final fromHost = int.tryParse(uri.host);
        if (fromHost != null && fromHost > 0) return fromHost;
      }
      if (uri.pathSegments.isNotEmpty) {
        final fromPath = int.tryParse(uri.pathSegments.first);
        if (fromPath != null && fromPath > 0) return fromPath;
      }
    }
    final pkg = item.packageName ?? '';
    final match = RegExp(r'(\d+)$').firstMatch(pkg);
    if (match != null) {
      final parsed = int.tryParse(match.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  _WidgetShapeKind _resolveKind() {
    final kind = item.widgetKind?.toLowerCase();
    if (kind != null) {
      if (kind == 'clock_weather' || kind == 'at_a_glance') {
        return item.spanY >= 2
            ? _WidgetShapeKind.weatherForecast
            : _WidgetShapeKind.clockWeather;
      }
      if (kind == 'analog_clock') return _WidgetShapeKind.analogClock;
      if (kind == 'digital_clock') return _WidgetShapeKind.digitalClock;
      if (kind == 'weather_forecast' || kind == 'forecast') {
        return _WidgetShapeKind.weatherForecast;
      }
      if (kind == 'weather') {
        return item.spanY >= 2
            ? _WidgetShapeKind.weatherForecast
            : _WidgetShapeKind.weatherCompact;
      }
      if (kind == 'calendar_agenda' || kind == 'calendar') {
        return _WidgetShapeKind.calendar;
      }
      if (kind == 'search_bar' || kind == 'search') {
        return _WidgetShapeKind.searchBar;
      }
      if (kind == 'quick_note' || kind == 'notes') {
        return _WidgetShapeKind.quickNote;
      }
    }

    final key = '${item.title} ${item.url ?? ''} ${item.packageName ?? ''}'
        .toLowerCase();
    if (key.contains('analog')) return _WidgetShapeKind.analogClock;
    if (key.contains('clock') && key.contains('weather')) {
      return item.spanY >= 2
          ? _WidgetShapeKind.weatherForecast
          : _WidgetShapeKind.clockWeather;
    }
    if (key.contains('glance')) return _WidgetShapeKind.clockWeather;
    if (key.contains('digital') || key.contains('clock')) {
      return _WidgetShapeKind.digitalClock;
    }
    if (key.contains('forecast')) return _WidgetShapeKind.weatherForecast;
    if (key.contains('weather')) {
      return item.spanY >= 2
          ? _WidgetShapeKind.weatherForecast
          : _WidgetShapeKind.weatherCompact;
    }
    if (key.contains('calendar') || key.contains('agenda')) {
      return _WidgetShapeKind.calendar;
    }
    if (key.contains('search') || key.contains('qsb')) {
      return _WidgetShapeKind.searchBar;
    }
    if (key.contains('note') || key.contains('keep')) {
      return _WidgetShapeKind.quickNote;
    }
    return _WidgetShapeKind.generic;
  }

  static const Set<String> _interactiveBodockWidgetKinds = {
    'bodock_random_picker',
    'bodock_cloud_storage',
    'bodock_teacher_otp',
    'bodock_teacher_mealcall',
    'bodock_teacher_msg',
  };

  @override
  Widget build(BuildContext context) {
    final kind = _resolveKind();
    final time = now ?? DateTime.now().toUtc().add(const Duration(hours: 9));
    final isInteractiveWidget =
        _interactiveBodockWidgetKinds.contains(item.widgetKind) ||
        (item.widgetKind?.startsWith('bodock_mod/') ?? false);

    Widget buildContent() {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown: onSecondaryTap,
              onTap: isResizing
                  ? onExitResize
                  : (isInteractiveWidget
                      ? null
                      : () => _openBodockOrDefault(
                            _resolveBodockModuleId(item.widgetKind),
                          )),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return _buildShape(kind, constraints, time);
                },
              ),
            ),
          ),
          if (isResizing)
            _AospResizeFrameOverlay(
              settings: settings,
              cellWidth: cellWidth,
              cellHeight: cellHeight,
              onResizeDelta: onResizeDelta,
              onExitResize: onExitResize,
            ),
        ],
      );
    }

    final m = manager;
    if (m != null) {
      return RepaintBoundary(
        child: AnimatedBuilder(
          animation: m,
          builder: (context, _) => buildContent(),
        ),
      );
    }

    return RepaintBoundary(child: buildContent());
  }

  String? _resolveBodockModuleId(String? kind) {
    return switch (kind) {
      'bodock_big_clock' ||
      'bodock_clock_giant' ||
      'bodock_remaining_time' =>
        'mod-clock',
      'bodock_daily_timetable' ||
      'bodock_timetable_today' ||
      'bodock_current_class' =>
        'mod-timetable',
      'bodock_meal_today' ||
      'bodock_meal_daily' ||
      'bodock_meal_tomorrow' =>
        'mod-meal',
      'bodock_cloud_storage' || 'bodock_teacher_otp' => 'mod-cloud',
      'bodock_random_picker' => 'mod-randomdock',
      'bodock_pendock_shortcut' => 'mod-pendock',
      'bodock_assessment_list' => 'mod-assessment',
      'bodock_teacher_timetable' => 'mod-teacher',
      'bodock_teacher_mealcall' => 'mod-mealcall-teacher',
      'bodock_teacher_msg' => 'mod-msgdock-teacher',
      _ => null,
    };
  }

  void _openBodockOrDefault(String? moduleId) {
    if (moduleId != null && onOpenModule != null) {
      onOpenModule!(moduleId);
    } else {
      onOpen();
    }
  }

  static const Set<String> _refreshableBodockWidgetKinds = {
    'bodock_daily_timetable',
    'bodock_timetable_today',
    'bodock_current_class',
    'bodock_meal_today',
    'bodock_meal_daily',
    'bodock_meal_tomorrow',
    'bodock_cloud_storage',
    'bodock_assessment_list',
    'bodock_teacher_timetable',
    'bodock_teacher_otp',
  };

  void _triggerBodockRefresh(String kind) {
    if (isResizing) return;
    if (onRefresh != null) {
      onRefresh!();
      return;
    }
    final m = manager;
    if (m == null) return;
    switch (kind) {
      case 'bodock_daily_timetable':
      case 'bodock_timetable_today':
      case 'bodock_current_class':
        unawaited(m.fetchTimetable().catchError((_) => <String, dynamic>{}));
        break;
      case 'bodock_meal_today':
      case 'bodock_meal_daily':
        unawaited(
          m.fetchMeal(offsetDays: 0).catchError((_) => <String, dynamic>{}),
        );
        break;
      case 'bodock_meal_tomorrow':
        unawaited(
          m.fetchMeal(offsetDays: 1).catchError((_) => <String, dynamic>{}),
        );
        break;
      case 'bodock_cloud_storage':
        if (m.cloudConnected) {
          unawaited(
            m
                .refreshCloudDriveFiles(folder: m.cloudSelectedFolder)
                .catchError((_) {}),
          );
        } else {
          unawaited(m.refreshCloudQrSession().catchError((_) {}));
        }
        break;
      case 'bodock_teacher_otp':
        unawaited(m.refreshCloudQrSession().catchError((_) {}));
        break;
      case 'bodock_teacher_timetable':
        unawaited(
          m.fetchTeacherTimetable().catchError((_) => <String, dynamic>{}),
        );
        break;
      case 'bodock_assessment_list':
        unawaited(m.refreshSchoolWidgets().catchError((_) {}));
        break;
    }
  }

  Widget _buildShape(
    _WidgetShapeKind kind,
    BoxConstraints constraints,
    DateTime time,
  ) {
    if (_isAndroidAppWidget) {
      return _buildAndroidAppWidget(constraints);
    }
    final wk = item.widgetKind;
    if (wk != null && wk.startsWith('bodock_mod/')) {
      return _buildInstalledBdmModuleWidget(
        wk.substring('bodock_mod/'.length).trim(),
        constraints,
      );
    }
    if (wk != null && wk.startsWith('bodock_')) {
      return Builder(builder: (context) => _buildBodockWidget(context, wk, constraints, time));
    }
    switch (kind) {
      case _WidgetShapeKind.clockWeather:
        return _buildClockWeatherGlance(constraints, time);
      case _WidgetShapeKind.analogClock:
        return _buildAnalogClock(constraints, time);
      case _WidgetShapeKind.digitalClock:
        return _buildDigitalClock(constraints, time);
      case _WidgetShapeKind.weatherCompact:
        return _buildWeatherCompact(constraints, time);
      case _WidgetShapeKind.weatherForecast:
        return _buildWeatherForecast(constraints, time);
      case _WidgetShapeKind.calendar:
        return _buildCalendarAgenda(constraints, time);
      case _WidgetShapeKind.searchBar:
        return _buildSearchWidget(constraints);
      case _WidgetShapeKind.quickNote:
        return _buildQuickNote(constraints);
      case _WidgetShapeKind.generic:
        return _buildGenericMaterialWidget(constraints);
    }
  }

  Widget _buildInstalledBdmModuleWidget(
    String moduleId,
    BoxConstraints constraints,
  ) {
    final radius = constraints.maxHeight < 76 ? 14.0 : 22.0;
    final m = manager;
    final mod = (m != null && moduleId.isNotEmpty)
        ? m.findModuleById(moduleId)
        : null;
    if (m != null && mod != null && mod.hasWidget) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BodockModuleView(
          key: ValueKey('bodock_home_mod_widget_${mod.id}'),
          manager: m,
          module: mod,
          isWidgetMode: true,
          spanX: item.spanX,
          spanY: item.spanY,
          evcRuntime: m.evcRuntime,
          hideHeader: true,
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: Color(item.colorValue).withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Color(item.colorValue).withValues(alpha: 0.4),
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.widgets_rounded,
              color: Color(item.colorValue),
              size: 26,
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAndroidAppWidget(BoxConstraints constraints) {
    final style = _style;
    final appWidgetId = _extractAppWidgetId();
    final radius = constraints.maxHeight < 76 ? 14.0 : 22.0;

    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        appWidgetId != null &&
        appWidgetId > 0) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: AndroidView(
          viewType: 'com.launcher3.flutter/app_widget_view',
          creationParams: {'appWidgetId': appWidgetId},
          creationParamsCodec: const StandardMessageCodec(),
        ),
      );
    }

    // Graceful frosted-glass placeholder on non-Android platforms or when unbound.
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: EdgeInsets.all(constraints.maxHeight < 76 ? 6 : 12),
          decoration: BoxDecoration(
            color: style.glassFill,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: style.glassBorder, width: 1.0),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.widgets_rounded,
                    color: style.accentColor,
                    size: 24,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.title.isNotEmpty ? item.title : 'Android 위젯',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: style.primaryTextColor,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      shadows: style.textShadows,
                    ),
                  ),
                  if (constraints.maxHeight >= 72) ...[
                    const SizedBox(height: 2),
                    Text(
                      appWidgetId != null
                          ? 'Android 시스템 위젯 #$appWidgetId'
                          : 'Android 기기에서 실시간 표시',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: style.secondaryTextColor,
                        fontSize: 10.5,
                        shadows: style.textShadows,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Computes live schedule state from [BodockModuleManager.timeSettings] and
  /// [BodockModuleManager.cachedTodayTimetable].
  _LiveScheduleSnapshot _computeLiveSchedule(DateTime time) {
    final ts = manager?.timeSettings ?? const <String, dynamic>{};
    final bellSettings = BodockTimeSettings.fromJson(ts);

    final rawTimetable = manager?.cachedTodayTimetable;
    final rawPeriods = rawTimetable?['periods'];
    final parsedPeriods = <_LivePeriodEntry>[];

    if (rawPeriods is List) {
      for (final entry in rawPeriods) {
        if (entry is Map) {
          final pNum = (entry['period'] as num?)?.toInt() ??
              (parsedPeriods.length + 1);
          final subj = (entry['subject']?.toString() ?? '').trim();
          final teacher = (entry['teacher']?.toString() ?? '').trim();
          if (subj.isNotEmpty) {
            parsedPeriods.add(
              _LivePeriodEntry(
                period: pNum,
                subject: subj,
                teacher: teacher,
              ),
            );
          }
        }
      }
    }

    final hasLivePeriods = parsedPeriods.isNotEmpty;
    final effectivePeriods = hasLivePeriods
        ? parsedPeriods
        : const <_LivePeriodEntry>[];

    final maxPeriod = effectivePeriods.fold<int>(
      7,
      (acc, e) => e.period > acc ? e.period : acc,
    );

    // Delegate to BodockBellScheduleCalculator so board ClockDock matches
    // ClockDock module logic and avoids DateTime.utc vs local drift.
    final live = BodockBellScheduleCalculator.evaluateNow(
      time,
      bellSettings,
      periodCount: maxPeriod,
    );
    final isWeekend = live.isWeekend;

    int? activePeriod;
    int? nextPeriodNum;
    bool isInClass = false;
    bool isLunch = false;
    bool isBreak = false;
    int remainSecTotal = live.remainingSeconds;
    double progress = live.progress;
    String statusText = live.label;
    String shortRemain = live.label;

    if (live.isWeekend) {
      final dayLabel = time.weekday == DateTime.saturday ? '토요일' : '일요일';
      statusText = '주말 ($dayLabel) · 정규 수업 없음';
      shortRemain = '주말';
      progress = 0.0;
    } else if (live.status == 'before_school') {
      nextPeriodNum = 1;
      statusText = '등교 전 · ${live.remainingLabel}';
      shortRemain = '등교 전';
      progress = 0.0;
    } else if (live.status == 'after_school') {
      statusText = '오늘 정규 수업 종료';
      shortRemain = '방과 후';
      progress = 1.0;
    } else if (live.isClassActive) {
      activePeriod = live.period;
      isInClass = true;
      final rm = remainSecTotal ~/ 60;
      final rs = remainSecTotal % 60;
      statusText =
          '${live.period}교시 종료까지 $rm분 ${rs.toString().padLeft(2, '0')}초';
      shortRemain = '$rm분 남음';
      if (live.period < maxPeriod) {
        nextPeriodNum = live.period + 1;
      }
    } else if (live.status == 'lunch') {
      isLunch = true;
      final rm = remainSecTotal ~/ 60;
      final rs = remainSecTotal % 60;
      nextPeriodNum = live.nextSlot?.period ?? (bellSettings.lunchAfterPeriod + 1);
      statusText = '점심시간 종료까지 $rm분 ${rs.toString().padLeft(2, '0')}초';
      shortRemain = '점심 $rm분';
    } else if (live.status == 'break' || live.status == 'lunch_prep_break') {
      isBreak = true;
      final rm = remainSecTotal ~/ 60;
      final rs = remainSecTotal % 60;
      nextPeriodNum = live.nextSlot?.period;
      final nextLabel = nextPeriodNum != null && nextPeriodNum >= 1
          ? '$nextPeriodNum교시'
          : (live.nextSlot?.label ?? '다음 수업');
      statusText = '$nextLabel 시작까지 $rm분 ${rs.toString().padLeft(2, '0')}초';
      shortRemain = '쉬는시간 $rm분';
    } else if (live.status == 'morning_assembly') {
      final rm = remainSecTotal ~/ 60;
      final rs = remainSecTotal % 60;
      nextPeriodNum = 1;
      statusText = '조회 종료까지 $rm분 ${rs.toString().padLeft(2, '0')}초';
      shortRemain = '조회 $rm분';
    } else if (live.status == 'afternoon_assembly') {
      final rm = remainSecTotal ~/ 60;
      final rs = remainSecTotal % 60;
      statusText = '종례 종료까지 $rm분 ${rs.toString().padLeft(2, '0')}초';
      shortRemain = '종례 $rm분';
    }

    _LivePeriodEntry? findPeriod(int? p) {
      if (p == null) return null;
      for (final e in effectivePeriods) {
        if (e.period == p) return e;
      }
      return null;
    }

    final activeEntry = isWeekend ? null : findPeriod(activePeriod);
    final nextEntry = isWeekend ? null : findPeriod(nextPeriodNum);
    final displayEntry = isWeekend
        ? const _LivePeriodEntry(period: 0, subject: '주말 휴무', teacher: '')
        : (activeEntry ??
            nextEntry ??
            (effectivePeriods.isNotEmpty
                ? effectivePeriods.first
                : _LivePeriodEntry(
                    period: 0,
                    subject: (manager != null && manager!.isOffline)
                        ? '오프라인'
                        : '시간표 미연결',
                    teacher: '',
                  )));

    final timeRangeByPeriod = <int, String>{};
    for (final s in BodockBellScheduleCalculator.generatePeriodRanges(
      bellSettings,
      periodCount: maxPeriod,
    )) {
      if (s.period >= 1) {
        timeRangeByPeriod[s.period] = s.startText;
      }
    }

    final schoolName = (manager?.schoolName ?? '').trim();
    final grade = manager?.grade ?? 0;
    final classNo = manager?.classNo ?? 0;
    final classBadge = (grade > 0 && classNo > 0) ? '$grade학년 $classNo반' : '';

    return _LiveScheduleSnapshot(
      periods: effectivePeriods,
      timeRangeByPeriod: timeRangeByPeriod,
      hasLiveData: hasLivePeriods,
      activePeriod: activePeriod,
      nextPeriod: nextPeriodNum,
      isInClass: isInClass,
      isBreak: isBreak,
      isLunch: isLunch,
      remainMinutes: (remainSecTotal / 60).ceil().clamp(0, 999),
      remainSecondsTotal: remainSecTotal,
      progress: progress,
      statusText: statusText,
      shortRemainText: shortRemain,
      currentEntry: displayEntry,
      nextEntry: nextEntry,
      schoolName: schoolName,
      classBadge: classBadge,
    );
  }

  /// Formats a KST calendar date as `yyyyMMdd` for meal cache freshness checks.
  static String _ymdOf(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';

  /// BDK-R48-S1: returns true when a cached meal payload cannot be shown as the
  /// target day's meal because it belongs to a different (older) request day.
  static bool _isStaleMealPayload(
    Map<String, dynamic> raw, {
    required String targetYmd,
  }) {
    final requestedYmd = raw['requestedYmd']?.toString().trim() ?? '';
    if (requestedYmd.length == 8 && requestedYmd != targetYmd) return true;
    final rawYmd = raw['ymd']?.toString().trim() ?? '';
    // Never render a previous school day's meal under today's widget.
    if (rawYmd.length == 8 && rawYmd.compareTo(targetYmd) < 0) return true;
    return false;
  }

  _LiveMealSnapshot _resolveLiveMeal({required bool isTomorrow, required DateTime now}) {
    final raw = isTomorrow ? manager?.cachedTomorrowMeal : manager?.cachedTodayMeal;
    final targetDate =
        isTomorrow ? now.add(const Duration(days: 1)) : DateTime(now.year, now.month, now.day);
    final targetYmd = _ymdOf(targetDate);
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    var dateBadge =
        '${targetDate.month}/${targetDate.day} (${weekdays[(targetDate.weekday - 1).clamp(0, 6)]})';

    if (raw != null && !_isStaleMealPayload(raw, targetYmd: targetYmd)) {
      final rawYmd = raw['ymd']?.toString().trim() ?? '';
      if (rawYmd.length == 8) {
        final y = int.tryParse(rawYmd.substring(0, 4));
        final m = int.tryParse(rawYmd.substring(4, 6));
        final d = int.tryParse(rawYmd.substring(6, 8));
        if (y != null && m != null && d != null) {
          final dt = DateTime(y, m, d);
          dateBadge =
              '${dt.month}/${dt.day} (${weekdays[(dt.weekday - 1).clamp(0, 6)]})';
        }
      }
      final rawDishes = raw['dishes'];
      final dishes = <String>[];
      if (rawDishes is List) {
        for (final item in rawDishes) {
          final s = item.toString().trim();
          if (s.isNotEmpty) dishes.add(s);
        }
      }
      final calories = (raw['calories']?.toString() ?? '').trim();
      final origin = (raw['origin']?.toString() ?? '').trim().toLowerCase();
      final cachedAt = BodockConnectivityService.extractCacheTimestamp(raw);
      final isFromCache = raw['fromCache'] == true ||
          origin == 'cache' ||
          origin == 'offline' ||
          (manager?.isOffline == true);
      if (dishes.isNotEmpty) {
        return _LiveMealSnapshot(
          dishes: dishes,
          calories: calories,
          dateBadge: dateBadge,
          isLive: origin == 'neis' && !isFromCache,
          cachedAt: cachedAt,
          isFromCache: isFromCache,
        );
      }
    }

    if (manager != null && manager!.isOffline) {
      return _LiveMealSnapshot(
        dishes: const <String>[],
        calories: '',
        dateBadge: dateBadge,
        isLive: false,
        isOfflineNoCache: true,
      );
    }

    // BDK-R48-S1: never invent a sample menu/calorie figure when NEIS has no
    // row for the target day — show the empty state instead.
    return _LiveMealSnapshot(
      dishes: const <String>[],
      calories: '',
      dateBadge: dateBadge,
      isLive: false,
    );
  }

  Widget _buildBodockWidget(
    BuildContext context,
    String kind,
    BoxConstraints constraints,
    DateTime time,
  ) {
    final style = _style;
    final schedule = _computeLiveSchedule(time);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final ss = time.second.toString().padLeft(2, '0');
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final weekday = weekdays[(time.weekday - 1).clamp(0, 6)];
    final dateStr = '${time.month}월 ${time.day}일 ($weekday)';

    Color accent = style.accentColor;
    IconData badgeIcon = Icons.widgets_rounded;
    String title = item.title;
    String? trailingBadge;
    final headerModuleId = _resolveBodockModuleId(kind);

    final maxH = constraints.maxHeight;
    final maxW = constraints.maxWidth;
    final veryCompact = maxH < 76 || maxW < 96;
    final compact = maxH < 116 || maxW < 136;
    final spacious = maxH >= 142 && maxW >= 164;
    final radius = veryCompact ? 14.0 : 22.0;
    final pad = veryCompact ? 6.0 : (compact ? 9.0 : 13.0);

    switch (kind) {
      case 'bodock_big_clock':
      case 'bodock_clock_giant':
        accent = const Color(0xFF22D3EE);
        badgeIcon = Icons.schedule_rounded;
        title = veryCompact ? 'ClockDock' : 'ClockDock · $dateStr';
        trailingBadge = schedule.schoolName.isNotEmpty
            ? schedule.schoolName
            : (schedule.activePeriod != null
                ? '${schedule.activePeriod}교시'
                : 'Bodock');
        break;
      case 'bodock_remaining_time':
        accent = const Color(0xFF38BDF8);
        badgeIcon = Icons.timer_rounded;
        title = veryCompact ? 'ClockDock' : 'ClockDock · 남은 시간';
        trailingBadge = schedule.activePeriod != null
            ? '${schedule.activePeriod}교시'
            : null;
        break;
      case 'bodock_daily_timetable':
      case 'bodock_timetable_today':
        accent = const Color(0xFF818CF8);
        badgeIcon = Icons.calendar_view_week_rounded;
        title = 'TimetableDock';
        trailingBadge = schedule.classBadge.isNotEmpty
            ? schedule.classBadge
            : (schedule.schoolName.isNotEmpty ? schedule.schoolName : null);
        break;
      case 'bodock_current_class':
        accent = const Color(0xFF3B82F6);
        badgeIcon = Icons.school_rounded;
        title = veryCompact ? 'TimetableDock' : 'TimetableDock · 지금 수업';
        trailingBadge = schedule.shortRemainText.isNotEmpty
            ? schedule.shortRemainText
            : null;
        break;
      case 'bodock_meal_today':
      case 'bodock_meal_daily':
        accent = const Color(0xFFFBBF24);
        badgeIcon = Icons.restaurant_rounded;
        title = veryCompact ? 'EatDock' : 'EatDock · 오늘 급식';
        break;
      case 'bodock_meal_tomorrow':
        accent = const Color(0xFFFB923C);
        badgeIcon = Icons.restaurant_menu_rounded;
        title = veryCompact ? 'EatDock' : 'EatDock · 내일 급식';
        break;
      case 'bodock_cloud_storage':
        final connected = manager?.cloudConnected ?? false;
        accent = connected
            ? const Color(0xFF10B981)
            : const Color(0xFF38BDF8);
        badgeIcon = Icons.cloud_done_rounded;
        title = 'CloudDock';
        final teacherLabel = (manager?.cloudTeacherName ?? '').trim();
        trailingBadge = connected
            ? (teacherLabel.isNotEmpty ? teacherLabel : 'Drive 연결됨')
            : 'QR 대기';
        break;
      case 'bodock_random_picker':
        final brand = BodockPluginBrand.registry['mod-randomdock'];
        accent = brand?.gradientStart ?? const Color(0xFFA855F7);
        badgeIcon = brand?.icon ?? Icons.casino_rounded;
        title = veryCompact ? 'RandomDock' : 'RandomDock · 뽑기';
        trailingBadge = '1~40';
        break;
      case 'bodock_pendock_shortcut':
        accent = const Color(0xFF10B981);
        badgeIcon = Icons.draw_rounded;
        title = veryCompact ? 'PenDock' : 'PenDock · 칠판 판서';
        trailingBadge = '1·2·4분할';
        break;
      case 'bodock_assessment_list':
        final brand = BodockPluginBrand.registry['mod-assessment'];
        accent = brand?.gradientStart ?? const Color(0xFFEC4899);
        badgeIcon = brand?.icon ?? Icons.task_alt_rounded;
        title = veryCompact ? 'TaskDock' : 'TaskDock · 수행평가';
        trailingBadge = 'D-Day';
        break;
      case 'bodock_teacher_timetable':
        final brand = BodockPluginBrand.registry['mod-teacher'];
        accent = const Color(0xFF818CF8);
        badgeIcon = brand?.icon ?? Icons.school_rounded;
        final isWeekend = time.weekday >= DateTime.saturday;
        title = veryCompact
            ? '교사 시간표'
            : (isWeekend
                ? 'TeacherDock · 오늘 시간표 (주말)'
                : 'TeacherDock · 오늘 시간표');
        final tName = (manager?.teacherName ?? '').trim();
        trailingBadge = tName.isNotEmpty
            ? '$tName 선생님'
            : (isWeekend ? '$weekday요일 (주말)' : '$weekday요일');
        break;
      case 'bodock_teacher_otp':
        accent = const Color(0xFF22D3EE);
        badgeIcon = Icons.pin_rounded;
        title = veryCompact ? '60초 OTP' : 'CloudDock · 전자칠판 OTP';
        trailingBadge = '60s';
        break;
      case 'bodock_teacher_mealcall':
        final brand = BodockPluginBrand.registry['mod-mealcall-teacher'];
        accent = brand?.gradientStart ?? const Color(0xFFF97316);
        badgeIcon = brand?.icon ?? Icons.campaign_rounded;
        title = veryCompact ? '급식 호출' : 'MealCallDock · 급식 호출';
        trailingBadge = schedule.classBadge.isNotEmpty
            ? schedule.classBadge
            : '원탭';
        break;
      case 'bodock_teacher_msg':
        final brand = BodockPluginBrand.registry['mod-msgdock-teacher'];
        accent = brand?.gradientStart ?? const Color(0xFF3B82F6);
        badgeIcon = brand?.icon ?? Icons.mark_chat_unread_rounded;
        title = veryCompact ? '교실 쪽지' : 'MsgDock · 원탭 쪽지';
        trailingBadge = schedule.classBadge.isNotEmpty
            ? schedule.classBadge
            : '빠른전송';
        break;
    }

    Widget body;
    switch (kind) {
      case 'bodock_big_clock':
      case 'bodock_clock_giant':
        body = _buildBodockBigClockBody(
          clockText: veryCompact ? '$hh:$mm' : '$hh:$mm:$ss',
          schedule: schedule,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_remaining_time':
        body = _buildBodockRemainingTimeBody(
          schedule: schedule,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_daily_timetable':
      case 'bodock_timetable_today':
        body = _buildBodockTimetableBody(
          schedule: schedule,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_current_class':
        body = _buildBodockCurrentClassBody(
          schedule: schedule,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_meal_today':
      case 'bodock_meal_daily':
        final meal = _resolveLiveMeal(isTomorrow: false, now: time);
        trailingBadge = meal.calories.isNotEmpty ? meal.calories : meal.dateBadge;
        body = _buildBodockMealBody(
          meal: meal,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          spacious: spacious,
          maxH: maxH,
        );
        break;
      case 'bodock_meal_tomorrow':
        final meal = _resolveLiveMeal(isTomorrow: true, now: time);
        trailingBadge = meal.calories.isNotEmpty ? meal.calories : meal.dateBadge;
        body = _buildBodockMealBody(
          meal: meal,
          accent: accent,
          style: style,
          veryCompact: veryCompact,
          compact: compact,
          spacious: spacious,
          maxH: maxH,
        );
        break;
      case 'bodock_cloud_storage':
        body = _BodockCloudLiveBody(
          manager: manager,
          accent: accent,
          style: style,
          isResizing: isResizing,
          onOpenCloud: () => _openBodockOrDefault('mod-cloud'),
        );
        break;
      case 'bodock_random_picker':
        body = _BodockRandomPickerBody(
          manager: manager,
          accent: accent,
          style: style,
          isResizing: isResizing,
        );
        break;
      case 'bodock_pendock_shortcut':
        body = LayoutBuilder(
          builder: (context, c) {
            final bh = c.maxHeight;
            final bw = c.maxWidth;
            final tight = veryCompact || bh < 64 || bw < 104;
            final showSubtitle = !tight && bh >= 74 && bw >= 120;
            return InkWell(
              onTap: () => _openBodockOrDefault('mod-pendock'),
              borderRadius: BorderRadius.circular(14),
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tight ? 4 : 8,
                    vertical: tight ? 2 : 4,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.draw_rounded,
                          size: tight ? 22 : 28,
                          color: accent,
                        ),
                        SizedBox(height: tight ? 3 : 5),
                        Text(
                          '판서 바로 열기',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: style.primaryTextColor,
                            fontWeight: FontWeight.w800,
                            fontSize: tight ? 11.5 : 13.5,
                            shadows: style.textShadows,
                          ),
                        ),
                        if (showSubtitle) ...[
                          const SizedBox(height: 2),
                          Text(
                            '멀티페이지 · 1·2·4분할',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: style.secondaryTextColor,
                              fontSize: 10.5,
                              shadows: style.textShadows,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
        break;
      case 'bodock_assessment_list':
        body = _BodockAssessmentListBody(
          manager: manager,
          accent: accent,
          style: style,
          isResizing: isResizing,
        );
        break;
      case 'bodock_teacher_timetable':
        body = _BodockTeacherTimetableBody(
          manager: manager,
          schedule: schedule,
          now: time,
          accent: accent,
          style: style,
          isResizing: isResizing,
        );
        break;
      case 'bodock_teacher_otp':
        body = _BodockTeacherOtpBody(
          now: time,
          manager: manager,
          accent: accent,
          style: style,
          isResizing: isResizing,
          onOpenCloud: () => _openBodockOrDefault('mod-cloud'),
        );
        break;
      case 'bodock_teacher_mealcall':
        body = _BodockTeacherMealCallBody(
          manager: manager,
          schedule: schedule,
          accent: accent,
          style: style,
          isResizing: isResizing,
        );
        break;
      case 'bodock_teacher_msg':
        body = _BodockTeacherMsgBody(
          manager: manager,
          schedule: schedule,
          accent: accent,
          style: style,
          isResizing: isResizing,
        );
        break;
      default:
        body = Center(
          child: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: style.primaryTextColor,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              shadows: style.textShadows,
            ),
          ),
        );
    }

    final showHeader = maxH >= 58;

    final lowSpec = bodockLowSpecModeOf(context) || (manager?.lowSpecMode ?? false);
    final highContrast = bodockHighContrastOf(context);
    final cardSurface = Container(
      decoration: BoxDecoration(
        color: lowSpec
            ? (style.isLightWallpaper
                ? const Color(0xFFF1F5F9)
                : const Color(0xFF111827))
            : style.glassFill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: highContrast ? style.primaryTextColor : style.glassBorder,
          width: highContrast ? 1.8 : 1.0,
        ),
        boxShadow: lowSpec
            ? const <BoxShadow>[]
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: style.isLightWallpaper ? 0.22 : 0.28,
                  ),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!lowSpec)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 2,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      accent.withValues(alpha: 0.85),
                      accent.withValues(alpha: 0.18),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
              Padding(
                padding: EdgeInsets.all(
                  (pad * (maxH > 220 ? 1.15 : 1.0)).clamp(5.0, 16.0),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showHeader) ...[
                      Row(
                        children: [
                          Flexible(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: isResizing
                                  ? onExitResize
                                  : () => _openBodockOrDefault(headerModuleId),
                              child: _buildBodockCategoryPill(
                                icon: badgeIcon,
                                label: title,
                                accent: accent,
                                style: style,
                                veryCompact: veryCompact,
                                compact: compact,
                              ),
                            ),
                          ),
                          if (trailingBadge != null &&
                              trailingBadge.isNotEmpty &&
                              !veryCompact &&
                              maxW >= 150) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compact ? 6 : 8,
                                    vertical: compact ? 2 : 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(
                                      alpha: style.isLightWallpaper
                                          ? 0.34
                                          : 0.24,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.16),
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    trailingBadge,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: style.secondaryTextColor,
                                      fontSize: compact ? 9.0 : 10.5,
                                      fontWeight: FontWeight.w700,
                                      shadows: style.textShadows,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (_refreshableBodockWidgetKinds.contains(kind) &&
                              !veryCompact &&
                              maxW >= 120 &&
                              !isResizing &&
                              (onRefresh != null || manager != null)) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: '새로고침',
                              child: GestureDetector(
                                key: Key('widget_refresh_$kind'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _triggerBodockRefresh(kind),
                                child: Container(
                                  padding: EdgeInsets.all(compact ? 3 : 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(
                                      alpha: style.isLightWallpaper
                                          ? 0.34
                                          : 0.24,
                                    ),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.16),
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.refresh_rounded,
                                    size: compact ? 11.0 : 12.5,
                                    color: style.secondaryTextColor,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      SizedBox(height: veryCompact ? 3 : (compact ? 5 : 7)),
                    ],
                    Expanded(child: ClipRect(child: body)),
                  ],
                ),
              ),
            ],
          ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: lowSpec
          ? cardSurface
          : BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: cardSurface,
            ),
    );
  }

  Widget _buildBodockCategoryPill({
    required IconData icon,
    required String label,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
  }) {
    final fontSize = veryCompact ? 8.5 : (compact ? 9.5 : 11.0);
    final iconSize = veryCompact ? 10.0 : (compact ? 11.5 : 13.0);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: veryCompact ? 5 : (compact ? 7 : 9),
          vertical: veryCompact ? 2 : 3,
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: style.isLightWallpaper ? 0.22 : 0.16),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: accent.withValues(alpha: 0.42),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: iconSize, color: accent),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: accent,
                fontSize: fontSize,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.1,
                height: 1.1,
                shadows: style.textShadows,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Boardest `bst_giant_clock.dart` inspired giant tabular digital clock +
  /// live remaining class countdown & progress gauge.
  Widget _buildBodockBigClockBody({
    required String clockText,
    required _LiveScheduleSnapshot schedule,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final pct = (schedule.progress * 100).round().clamp(0, 100);

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final showRemainLabel = bh >= 66 && bw >= 96;
        final showProgressBar = bh >= 42;
        final barHeight = bh < 60
            ? 3.5
            : (compact ? 5.0 : (bh * 0.04).clamp(4.5, 8.0));

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.contain,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    clockText,
                    maxLines: 1,
                    style: TextStyle(
                      color: style.primaryTextColor,
                      fontSize: veryCompact
                          ? 22
                          : (compact ? 32 : (maxH * 0.38).clamp(42.0, 112.0)),
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1.2,
                      height: 1.0,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      shadows: style.textShadows,
                    ),
                  ),
                ),
              ),
            ),
            if (showRemainLabel || showProgressBar)
              Padding(
                padding: EdgeInsets.only(top: compact ? 2 : 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (showRemainLabel) ...[
                      Row(
                        children: [
                          Icon(
                            Icons.hourglass_bottom_rounded,
                            size: compact
                                ? 11
                                : (bh * 0.11).clamp(11.0, 16.0),
                            color: accent,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                compact
                                    ? (schedule.shortRemainText.isNotEmpty
                                        ? schedule.shortRemainText
                                        : schedule.statusText)
                                    : schedule.statusText,
                                maxLines: 1,
                                style: TextStyle(
                                  color: style.primaryTextColor,
                                  fontSize: compact
                                      ? 10.5
                                      : (bh * 0.11).clamp(11.0, 16.0),
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  shadows: style.textShadows,
                                ),
                              ),
                            ),
                          ),
                          if (!compact && bw >= 165) ...[
                            const SizedBox(width: 6),
                            Text(
                              '$pct%',
                              style: TextStyle(
                                color: accent,
                                fontSize: (bh * 0.10).clamp(10.5, 14.0),
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                shadows: style.textShadows,
                              ),
                            ),
                          ],
                        ],
                      ),
                      SizedBox(height: compact ? 2 : 4),
                    ],
                    if (showProgressBar)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: SizedBox(
                          height: barHeight,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                color: Colors.white.withValues(alpha: 0.14),
                              ),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: schedule.progress.clamp(0.0, 1.0),
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        accent.withValues(alpha: 0.72),
                                        accent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBodockRemainingTimeBody({
    required _LiveScheduleSnapshot schedule,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final headline = schedule.shortRemainText.isNotEmpty
        ? schedule.shortRemainText
        : schedule.statusText;
    final subLabel = schedule.nextEntry != null
        ? '다음: ${schedule.nextEntry!.period}교시 ${schedule.nextEntry!.subject}'
        : schedule.statusText;

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final showBar = bh >= 36;
        final showSub = bh >= 66 && bw >= 110;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              flex: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  headline,
                  maxLines: 1,
                  style: TextStyle(
                    color: style.primaryTextColor,
                    fontSize: veryCompact
                        ? 15
                        : (compact ? 18 : (maxH * 0.20).clamp(22.0, 44.0)),
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    shadows: style.textShadows,
                  ),
                ),
              ),
            ),
            if (showBar) ...[
              SizedBox(height: bh < 52 ? 3 : 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: veryCompact ? 4 : 6,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: Colors.white.withValues(alpha: 0.14)),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: schedule.progress.clamp(0.02, 1.0),
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [accent, style.accentColor],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (showSub) ...[
              const SizedBox(height: 4),
              Flexible(
                flex: 1,
                child: Text(
                  subLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: style.secondaryTextColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    shadows: style.textShadows,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// Boardest `bst_today_timetable_panel.dart` inspired vertical 1~7교시
  /// real subjects list with glowing active-period card & inline progress bar.
  Widget _buildBodockTimetableBody({
    required _LiveScheduleSnapshot schedule,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final periods = schedule.periods;
    if (periods.isEmpty) {
      if (manager != null && manager!.isOffline) {
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_off_rounded,
                  size: 18,
                  color: style.secondaryTextColor,
                ),
                const SizedBox(height: 4),
                Text(
                  BodockConnectivityService.offlineNoCacheLabel,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: style.secondaryTextColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    shadows: style.textShadows,
                  ),
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  key: const Key('bodock_timetable_offline_retry_button'),
                  onPressed: () {
                    onRefresh?.call();
                    manager?.connectivity.checkNow();
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 28),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 13),
                  label: const Text(
                    '다시 시도',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final needsSchoolConfig = manager == null ||
          (manager!.schoolName.trim().isEmpty &&
              manager!.schoolId.trim().isEmpty);
      return Center(
        key: const Key('bodock_timetable_empty_widget_state'),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: veryCompact ? 16 : 20,
                color: style.secondaryTextColor,
              ),
              const SizedBox(height: 4),
              Text(
                '시간표 미연결',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: style.primaryTextColor,
                  fontSize: veryCompact ? 11 : 12.5,
                  fontWeight: FontWeight.w700,
                  shadows: style.textShadows,
                ),
              ),
              if (!veryCompact) ...[
                const SizedBox(height: 2),
                Text(
                  needsSchoolConfig
                      ? '학교 설정이 필요합니다'
                      : '학교 설정을 확인하거나 다시 시도해 주세요',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: style.secondaryTextColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    shadows: style.textShadows,
                  ),
                ),
              ],
              if (onRefresh != null) ...[
                const SizedBox(height: 4),
                TextButton.icon(
                  key: const Key('bodock_timetable_empty_retry_button'),
                  onPressed: onRefresh,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 28),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 13),
                  label: const Text(
                    '다시 시도',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final rowGap = bh < 80 ? 2.0 : (compact ? 3.5 : 4.5);
        final minRowH = bh < 80 ? 18.0 : 24.0;
        final maxFit = ((bh + rowGap) / (minRowH + rowGap))
            .floor()
            .clamp(1, periods.length.clamp(1, 10));
        final visibleCount = math.min(periods.length, maxFit);
        final visibleRows = periods.take(visibleCount).toList();
        final showPeriodSuffix = bw >= 115 && !veryCompact;
        final showTimeRange = bw >= 185 && !compact;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < visibleRows.length; i++) ...[
              if (i > 0) SizedBox(height: rowGap),
              Expanded(
                child: _buildTimetablePeriodRow(
                  entry: visibleRows[i],
                  timeStart:
                      schedule.timeRangeByPeriod[visibleRows[i].period] ?? '',
                  isCurrent: schedule.isInClass &&
                      schedule.activePeriod == visibleRows[i].period,
                  isNextInBreak: !schedule.isInClass &&
                      schedule.nextPeriod == visibleRows[i].period,
                  progress: schedule.progress,
                  accent: accent,
                  style: style,
                  veryCompact: veryCompact || bh < 80,
                  compact: compact,
                  showPeriodSuffix: showPeriodSuffix,
                  showTimeRange: showTimeRange,
                  maxW: bw,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildTimetablePeriodRow({
    required _LivePeriodEntry entry,
    required String timeStart,
    required bool isCurrent,
    required bool isNextInBreak,
    required double progress,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required bool showPeriodSuffix,
    required bool showTimeRange,
    required double maxW,
  }) {
    final rowBg = isCurrent
        ? const Color(0xFF1E3A8A).withValues(alpha: 0.74)
        : (isNextInBreak
            ? const Color(0xFF0F172A).withValues(alpha: 0.62)
            : const Color(0xFF0A0D14).withValues(
                alpha: style.isLightWallpaper ? 0.34 : 0.28,
              ));
    final borderColor = isCurrent
        ? accent
        : (isNextInBreak
            ? accent.withValues(alpha: 0.55)
            : Colors.white.withValues(alpha: 0.14));
    final radius = veryCompact ? 6.0 : 10.0;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: rowBg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor,
          width: isCurrent ? 1.5 : 0.75,
        ),
        boxShadow: isCurrent
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: 0.32),
                  blurRadius: 8,
                ),
              ]
            : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: veryCompact ? 5 : (compact ? 7 : 10),
              vertical: 1.5,
            ),
            child: Row(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: veryCompact ? 4 : 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? accent
                          : Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      showPeriodSuffix ? '${entry.period}교시' : '${entry.period}',
                      style: TextStyle(
                        color: isCurrent
                            ? const Color(0xFF0A0D14)
                            : style.primaryTextColor,
                        fontSize: veryCompact ? 8.5 : (compact ? 10.0 : 11.5),
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                SizedBox(width: veryCompact ? 5 : 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        entry.subject,
                        maxLines: 1,
                        style: TextStyle(
                          color: isCurrent ? accent : style.primaryTextColor,
                          fontSize:
                              veryCompact ? 10.0 : (compact ? 12.0 : 14.5),
                          fontWeight:
                              isCurrent ? FontWeight.w900 : FontWeight.w700,
                          shadows: style.textShadows,
                        ),
                      ),
                    ),
                  ),
                ),
                if (showTimeRange && timeStart.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      timeStart,
                      style: TextStyle(
                        color: style.secondaryTextColor,
                        fontSize: 10.0,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ] else if (isCurrent && maxW >= 84) ...[
                  const SizedBox(width: 4),
                  Container(
                    width: veryCompact ? 5 : 6,
                    height: veryCompact ? 5 : 6,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (isCurrent || isNextInBreak)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SizedBox(
                height: isCurrent ? 2.5 : 2.0,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: Colors.white.withValues(alpha: 0.12)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress.clamp(0.02, 1.0),
                      child: Container(color: accent),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Boardest `bst_lesson_info_card.dart` inspired layout:
  /// left `1:1.45` textbook cover + right giant real current subject name.
  Widget _buildBodockCurrentClassBody({
    required _LiveScheduleSnapshot schedule,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final current = schedule.currentEntry;
    final subjectName = current.subject;
    final visual = _subjectVisualFor(subjectName);

    final periodStatusLabel = schedule.isInClass && schedule.activePeriod != null
        ? '${schedule.activePeriod}교시 · 수업 중'
        : (schedule.isLunch
            ? '점심시간'
            : (schedule.nextEntry != null
                ? '다음 · ${schedule.nextEntry!.period}교시'
                : '수업 준비'));

    final subtitleParts = <String>[];
    if (current.teacher.isNotEmpty) {
      subtitleParts.add('담당: ${current.teacher}');
    }
    if (schedule.nextEntry != null &&
        schedule.nextEntry!.period != current.period) {
      subtitleParts.add(
        '다음: ${schedule.nextEntry!.period}교시 ${schedule.nextEntry!.subject}',
      );
    }
    final subtitleText = subtitleParts.isNotEmpty
        ? subtitleParts.join(' · ')
        : schedule.statusText;

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final showCover = bw >= 92 && bh >= 36;
        final showPeriodBadge = bh >= 48;
        final showSubStatus = bh >= 74 && bw >= 120;

        final maxCoverW = (bw * 0.30).clamp(14.0, 128.0);
        final coverH = math.min(bh, maxCoverW * 1.45).clamp(12.0, 190.0);

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (showCover) ...[
              GestureDetector(
                key: const Key('bodock_current_class_textbook_cover'),
                behavior: HitTestBehavior.opaque,
                onTap: isResizing
                    ? onExitResize
                    : () {
                        final openMod = onOpenModule;
                        if (openMod != null) {
                          final hasFilesDock =
                              manager?.getInstalled('mod-filesdock') != null;
                          openMod(hasFilesDock ? 'mod-filesdock' : 'mod-cloud');
                        } else {
                          onOpen();
                        }
                      },
                child: SizedBox(
                  height: coverH,
                  child: AspectRatio(
                    aspectRatio: 1 / 1.45,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [visual.$2, visual.$3],
                        ),
                        borderRadius:
                            BorderRadius.circular(veryCompact ? 5 : 11),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.34),
                          width: veryCompact ? 0.8 : 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.44),
                            blurRadius: veryCompact ? 4 : 10,
                            offset: const Offset(2, 3),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (manager?.getTextbookCoverForSubject(subjectName) !=
                              null)
                            _buildBoundTextbookCoverImage(
                              manager!.getTextbookCoverForSubject(subjectName)!,
                            ),
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: veryCompact ? 2.5 : 5.5,
                            child: Container(
                              color: Colors.white.withValues(alpha: 0.36),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              veryCompact ? 3 : 8,
                              veryCompact ? 2 : 7,
                              veryCompact ? 2 : 5,
                              veryCompact ? 2 : 7,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    visual.$1,
                                    color: Colors.white,
                                    size: veryCompact ? 14 : 26,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    subjectName,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.96),
                                      fontSize: veryCompact ? 7.5 : 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    '교과서',
                                    maxLines: 1,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.72),
                                      fontSize: veryCompact ? 6.5 : 8.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: veryCompact ? 5 : (compact ? 10 : 14)),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (showPeriodBadge) ...[
                    Flexible(
                      flex: 1,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 6 : 8,
                                vertical: compact ? 1.5 : 2.5,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    style.accentColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: style.accentColor
                                      .withValues(alpha: 0.42),
                                  width: 0.85,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 5,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      color: style.accentColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    periodStatusLabel,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: style.accentColor,
                                      fontSize: compact ? 9.5 : 11.5,
                                      fontWeight: FontWeight.w800,
                                      shadows: style.textShadows,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _SpecialRoomModePill(
                              compact: compact,
                              style: style,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 2 : 4),
                  ],
                  Expanded(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          subjectName,
                          maxLines: 1,
                          style: TextStyle(
                            color: style.primaryTextColor,
                            fontSize: veryCompact
                                ? 20
                                : (compact
                                    ? 28
                                    : (maxH * 0.36).clamp(36.0, 96.0)),
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.0,
                            height: 1.0,
                            shadows: style.textShadows,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showSubStatus) ...[
                    const SizedBox(height: 3),
                    Flexible(
                      flex: 1,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          subtitleText,
                          maxLines: 1,
                          style: TextStyle(
                            color: style.secondaryTextColor,
                            fontSize: (bh * 0.12).clamp(10.5, 15.0),
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                            shadows: style.textShadows,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBoundTextbookCoverImage(String coverRef) {
    final trimmed = coverRef.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    if (!kIsWeb && trimmed.isNotEmpty) {
      final file = File(trimmed);
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    }
    return const SizedBox.shrink();
  }

  (IconData, Color, Color) _subjectVisualFor(String subject) {
    final s = subject.toLowerCase();
    if (s.contains('수학') || s.contains('확률') || s.contains('기하') || s.contains('미적')) {
      return (Icons.calculate_rounded, const Color(0xFF4338CA), const Color(0xFF1E1B4B));
    }
    if (s.contains('국어') || s.contains('문학') || s.contains('독서')) {
      return (Icons.menu_book_rounded, const Color(0xFFBE123C), const Color(0xFF4C0519));
    }
    if (s.contains('영어') || s.contains('english')) {
      return (Icons.translate_rounded, const Color(0xFF0369A1), const Color(0xFF0C4A6E));
    }
    if (s.contains('과학') || s.contains('물리') || s.contains('화학') || s.contains('생명')) {
      return (Icons.science_rounded, const Color(0xFF047857), const Color(0xFF064E3B));
    }
    if (s.contains('정보') || s.contains('코딩') || s.contains('컴퓨터')) {
      return (Icons.code_rounded, const Color(0xFF0F766E), const Color(0xFF134E4A));
    }
    if (s.contains('체육') || s.contains('운동')) {
      return (Icons.sports_basketball_rounded, const Color(0xFFC2410C), const Color(0xFF7C2D12));
    }
    if (s.contains('사회') || s.contains('역사') || s.contains('도덕')) {
      return (Icons.public_rounded, const Color(0xFFB45309), const Color(0xFF78350F));
    }
    if (s.contains('음악')) {
      return (Icons.music_note_rounded, const Color(0xFF7E22CE), const Color(0xFF3B0764));
    }
    if (s.contains('미술')) {
      return (Icons.palette_rounded, const Color(0xFFDB2777), const Color(0xFF831843));
    }
    return (Icons.auto_stories_rounded, const Color(0xFF3730A3), const Color(0xFF1E1B4B));
  }

  /// Strips trailing NEIS allergy codes like `(1.2.5.6)` for clean title display
  /// while optionally returning the mapped Korean allergen names separately.
  (String, String?) _splitDishAllergy(String raw) {
    final parsed = BodockMealDishParser.parse(raw);
    final name = parsed.name.isNotEmpty ? parsed.name : raw.trim();
    if (!parsed.hasAllergens) return (name, null);
    final names = parsed.allergyCodes
        .map((c) => BodockAllergenCatalog.nameOf(c) ?? '$c')
        .join('·');
    return (name, names.isNotEmpty ? names : null);
  }

  Widget _buildBodockMealBody({
    required _LiveMealSnapshot meal,
    required Color accent,
    required WallpaperAdaptiveStyle style,
    required bool veryCompact,
    required bool compact,
    required bool spacious,
    required double maxH,
  }) {
    final items = meal.dishes;
    if (meal.isOfflineNoCache) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 20,
                color: style.secondaryTextColor,
              ),
              const SizedBox(height: 6),
              Text(
                BodockConnectivityService.offlineNoCacheLabel,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: style.secondaryTextColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: style.textShadows,
                ),
              ),
              const SizedBox(height: 6),
              TextButton.icon(
                key: const Key('bodock_widget_offline_retry_button'),
                onPressed: () {
                  onRefresh?.call();
                  manager?.connectivity.checkNow();
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 28),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 13),
                label: const Text(
                  '다시 시도',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '급식 정보가 없습니다',
            style: TextStyle(
              color: style.secondaryTextColor,
              fontSize: 12,
              shadows: style.textShadows,
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;

        if (!spacious || bh < 96 || bw < 130) {
          final first = _splitDishAllergy(items[0]).$1;
          final second = items.length > 1 ? _splitDishAllergy(items[1]).$1 : '';
          final third = items.length > 2 ? _splitDishAllergy(items[2]).$1 : '';
          final fourth = items.length > 3 ? _splitDishAllergy(items[3]).$1 : '';
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  second.isNotEmpty ? '$first · $second' : first,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: style.primaryTextColor,
                    fontSize: veryCompact ? 10.5 : (compact ? 12 : 13.5),
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    shadows: style.textShadows,
                  ),
                ),
              ),
              if (bh >= 44 && third.isNotEmpty) ...[
                const SizedBox(height: 3),
                Flexible(
                  child: Text(
                    fourth.isNotEmpty ? '$third · $fourth' : third,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: style.secondaryTextColor,
                      fontSize: compact ? 10.5 : 12,
                      height: 1.2,
                      shadows: style.textShadows,
                    ),
                  ),
                ),
              ],
            ],
          );
        }

        final showFooter = bh >= 118;
        final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.8);
        final usableH = bh - (showFooter ? 20.0 * textScale : 0.0);
        final maxLinesToShow =
            (usableH / (21.0 * textScale)).floor().clamp(1, 6);
        final visibleItems = items.take(maxLinesToShow).toList();
        return Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < visibleItems.length; i++) ...[
                    if (i > 0) const SizedBox(height: 3),
                    Builder(
                      builder: (_) {
                        final parsed = _splitDishAllergy(visibleItems[i]);
                        return Flexible(
                          child: Row(
                            children: [
                              Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: accent.withValues(
                                    alpha: i == 0 ? 0.95 : 0.60,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  parsed.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: i == 0
                                        ? style.primaryTextColor
                                        : style.secondaryTextColor,
                                    fontSize: 12.5,
                                    fontWeight: i == 0
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    height: 1.15,
                                    shadows: style.textShadows,
                                  ),
                                ),
                              ),
                              if (bw >= 150 &&
                                  parsed.$2 != null &&
                                  parsed.$2!.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Flexible(
                                  flex: 0,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: bw * 0.42),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accent.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        parsed.$2!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: accent,
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (showFooter) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    Icons.calendar_today_rounded,
                    size: 10,
                    color: style.secondaryTextColor,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      meal.dateBadge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: style.secondaryTextColor,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        shadows: style.textShadows,
                      ),
                    ),
                  ),
                  if (meal.isFromCache)
                    Flexible(
                      flex: 0,
                      child: Text(
                        BodockConnectivityService.formatCacheLabel(
                          meal.cachedAt,
                        ),
                        key: const Key('bodock_meal_widget_cache_label'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFF59E0B),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else if (meal.isLive)
                    Flexible(
                      flex: 0,
                      child: Text(
                        'NEIS 실시간',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: accent,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  /// Authentic Android AOSP / Pixel At a Glance (Row 0 4x1 / 6x1):
  /// Clean date on top, weather icon + temperature below, direct on wallpaper.
  Widget _buildClockWeatherGlance(BoxConstraints constraints, DateTime time) {
    final s = settings.displayScale;
    final compact = constraints.maxHeight < 78 * s;
    final dateStr = _formatShortDate(time);

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 4 * s),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Text(
              dateStr,
              key: const Key('at_a_glance_date'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: (compact ? 18 : 22) * s,
                fontWeight: FontWeight.w400,
                letterSpacing: -0.2,
                height: 1.15,
                shadows: AospThemeTokens.workspaceLabelShadows,
              ),
            ),
            SizedBox(height: 4 * s),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.wb_sunny_rounded,
                    color: const Color(0xFFFBBF24),
                    size: 16 * s,
                  ),
                  SizedBox(width: 6 * s),
                  Text(
                    '21°',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.94),
                      fontSize: (compact ? 13 : 15) * s,
                      fontWeight: FontWeight.w400,
                      shadows: AospThemeTokens.workspaceLabelShadows,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Color _tonalSurface(Color tint, double blend) {
    final base = settings.isDarkSurface
        ? AospThemeTokens.systemSurfaceContainerHighDark
        : AospThemeTokens.systemSurfaceContainerLight;
    return Color.lerp(base, tint, blend)!.withValues(alpha: 0.94);
  }

  Widget _buildAnalogClock(BoxConstraints constraints, DateTime time) {
    final s = settings.displayScale;
    final inset = (isResizing ? 14.0 : 10.0) * s;
    final availableW =
        (constraints.maxWidth - inset * 2).clamp(48.0, double.infinity);
    final availableH =
        (constraints.maxHeight - inset * 2).clamp(48.0, double.infinity);
    final diameter = math.min(availableW, availableH);

    final faceColor = settings.isDarkSurface
        ? const Color(0xFF28344B)
        : const Color(0xFFD9E2FF);
    final handHourColor = settings.isDarkSurface
        ? const Color(0xFFE8EEF8)
        : const Color(0xFF1A1B20);
    final handMinuteColor = settings.isDarkSurface
        ? AospThemeTokens.systemPrimaryDark
        : AospThemeTokens.systemPrimaryLight;
    final centerDotColor = settings.isDarkSurface
        ? AospThemeTokens.notificationDotDark
        : const Color(0xFF0B57D0);

    return Center(
      child: SizedBox(
        width: diameter,
        height: diameter,
        child: CustomPaint(
          painter: _MaterialAnalogClockPainter(
            time: time,
            faceColor: faceColor,
            hourHandColor: handHourColor,
            minuteHandColor: handMinuteColor,
            accentColor: centerDotColor,
          ),
        ),
      ),
    );
  }

  Widget _buildDigitalClock(BoxConstraints constraints, DateTime time) {
    final s = settings.displayScale;
    final compact = constraints.maxHeight < 90 * s;
    final tightW = constraints.maxWidth < 130 * s;
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final dateStr = _formatShortDate(time);

    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(settings.primaryColor, 0.14),
        borderRadius:
            BorderRadius.circular(AospThemeTokens.widgetCornerRadius * s),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: (tightW ? 8 : 20) * s,
        vertical: (compact ? 6 : 14) * s,
      ),
      child: tightW
          ? Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$hh:$mm',
                      style: TextStyle(
                        color: settings.primaryColor,
                        fontSize: 26 * s,
                        fontWeight: FontWeight.w600,
                        height: 1.0,
                      ),
                    ),
                    SizedBox(height: 2 * s),
                    Text(
                      dateStr,
                      maxLines: 1,
                      style: TextStyle(
                        color: settings.onSurface,
                        fontSize: 11 * s,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : Row(
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$hh:$mm',
                      style: TextStyle(
                        color: settings.primaryColor,
                        fontSize: (compact ? 30 : 38) * s,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -1.0 * s,
                        height: 1.0,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: 12 * s),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dateStr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.onSurface,
                            fontSize: (compact ? 13 : 15) * s,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (!compact) ...[
                          SizedBox(height: 2 * s),
                          Text(
                            '현재 시각',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: settings.onSurfaceVariant,
                              fontSize: 12 * s,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildWeatherCompact(BoxConstraints constraints, DateTime time) {
    final s = settings.displayScale;
    final compact = constraints.maxHeight < 90 * s;
    final tight = constraints.maxWidth < 140 * s || constraints.maxHeight < 68 * s;
    final dateStr = _formatShortDate(time);

    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(const Color(0xFF4285F4), 0.16),
        borderRadius:
            BorderRadius.circular(AospThemeTokens.widgetCornerRadius * s),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: (tight ? 8 : 18) * s,
        vertical: (tight ? 6 : (compact ? 8 : 14)) * s,
      ),
      child: tight
          ? Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.wb_sunny_rounded,
                      color: const Color(0xFFFBBF24),
                      size: 20 * s,
                    ),
                    SizedBox(width: 6 * s),
                    Text(
                      '21°',
                      style: TextStyle(
                        color: settings.onSurface,
                        fontSize: 22 * s,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dateStr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.onSurface,
                            fontSize: (compact ? 14 : 16) * s,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        SizedBox(height: 2 * s),
                        Text(
                          '대체로 맑음',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.onSurfaceVariant,
                            fontSize: 12 * s,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: 6 * s),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.wb_sunny_rounded,
                        color: const Color(0xFFFBBF24),
                        size: 24 * s,
                      ),
                      SizedBox(width: 8 * s),
                      Text(
                        '21°',
                        style: TextStyle(
                          color: settings.onSurface,
                          fontSize: (compact ? 24 : 28) * s,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildWeatherForecast(BoxConstraints constraints, DateTime time) {
    final veryCompact =
        constraints.maxHeight < 130 || constraints.maxWidth < 180;
    if (veryCompact) {
      return _buildWeatherCompact(constraints, time);
    }

    const hours = [
      ('지금', Icons.wb_sunny_rounded, '21°'),
      ('14:00', Icons.wb_sunny_rounded, '23°'),
      ('17:00', Icons.wb_cloudy_rounded, '19°'),
      ('20:00', Icons.nights_stay_rounded, '16°'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(const Color(0xFF3B82F6), 0.18),
        borderRadius: BorderRadius.circular(AospThemeTokens.widgetCornerRadius),
      ),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.wb_sunny_rounded,
                color: Color(0xFFFBBF24),
                size: 28,
              ),
              const SizedBox(width: 10),
              Text(
                '21°',
                style: TextStyle(
                  color: settings.onSurface,
                  fontSize: 30,
                  fontWeight: FontWeight.w400,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '대체로 맑음',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          '최고 24° · 최저 14°',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Row(
            children: [
              for (final slot in hours)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          slot.$1,
                          maxLines: 1,
                          style: TextStyle(
                            color: settings.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Icon(
                          slot.$2,
                          size: 16,
                          color: slot.$2 == Icons.wb_sunny_rounded
                              ? const Color(0xFFFBBF24)
                              : settings.primaryColor,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          slot.$3,
                          maxLines: 1,
                          style: TextStyle(
                            color: settings.onSurface,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarAgenda(BoxConstraints constraints, DateTime time) {
    final tight = constraints.maxHeight < 96 || constraints.maxWidth < 130;
    final compact = constraints.maxHeight < 140;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final monthName = months[(time.month - 1).clamp(0, 11)];

    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(const Color(0xFF1A73E8), 0.14),
        borderRadius: BorderRadius.circular(AospThemeTokens.widgetCornerRadius),
      ),
      padding: EdgeInsets.all(tight ? 8 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$monthName ${time.day}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: settings.primaryColor,
                    fontSize: tight ? 12 : 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                Icons.calendar_today_rounded,
                size: tight ? 13 : 16,
                color: settings.onSurfaceVariant,
              ),
            ],
          ),
          if (constraints.maxHeight >= 66) ...[
            SizedBox(height: tight ? 4 : 8),
            Flexible(
              child: _agendaRow(
                color: settings.primaryColor,
                title: '학급 회의',
                timeLabel: constraints.maxWidth < 115
                    ? ''
                    : (tight ? '10:00' : '오전 10:00'),
                compact: tight,
              ),
            ),
          ],
          if (!compact && !tight) ...[
            const SizedBox(height: 6),
            Flexible(
              child: _agendaRow(
                color: const Color(0xFF34A853),
                title: '수업 준비 점검',
                timeLabel: '오후 2:30',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _agendaRow({
    required Color color,
    required String title,
    required String timeLabel,
    bool compact = false,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 10,
        vertical: compact ? 3 : 6,
      ),
      decoration: BoxDecoration(
        color: settings.surfaceContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(compact ? 8 : 12),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: compact ? 14 : 20,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(width: compact ? 5 : 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: settings.onSurface,
                fontSize: compact ? 10.5 : 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (timeLabel.isNotEmpty)
            Flexible(
              flex: 0,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  timeLabel,
                  maxLines: 1,
                  style: TextStyle(
                    color: settings.onSurfaceVariant,
                    fontSize: compact ? 10 : 11,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchWidget(BoxConstraints constraints) {
    final tight = constraints.maxWidth < 110 || constraints.maxHeight < 52;
    return Center(
      child: Container(
        height: math.min(AospThemeTokens.qsbBarHeight, constraints.maxHeight),
        decoration: BoxDecoration(
          color: settings.surfaceContainerHigh.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(24),
        ),
        padding: EdgeInsets.symmetric(horizontal: tight ? 10 : 16),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              color: settings.primaryColor,
              size: tight ? 18 : 22,
            ),
            if (constraints.maxWidth >= 72) ...[
              SizedBox(width: tight ? 6 : 12),
              Expanded(
                child: Text(
                  '검색',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: settings.onSurfaceVariant,
                    fontSize: tight ? 13 : 15,
                  ),
                ),
              ),
            ],
            if (!tight)
              Icon(
                Icons.mic_none_rounded,
                color: settings.onSurfaceVariant,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickNote(BoxConstraints constraints) {
    final tight = constraints.maxHeight < 76 || constraints.maxWidth < 100;
    final compact = constraints.maxHeight < 120;
    final noteBg = settings.isDarkSurface
        ? const Color(0xFF332D1E)
        : const Color(0xFFFFF3CC);
    final accent = settings.isDarkSurface
        ? const Color(0xFFFDE293)
        : const Color(0xFF795500);

    return Container(
      decoration: BoxDecoration(
        color: noteBg.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(AospThemeTokens.widgetCornerRadius),
      ),
      padding: EdgeInsets.all(tight ? 8 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(Icons.edit_note_rounded, size: tight ? 15 : 18, color: accent),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: settings.onSurface,
                    fontSize: tight ? 12 : 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (!tight) ...[
            const SizedBox(height: 10),
            _placeholderLine(0.88, accent),
          ],
          if (!compact && !tight) ...[
            const SizedBox(height: 8),
            _placeholderLine(0.68, accent),
            const SizedBox(height: 8),
            _placeholderLine(0.52, accent),
          ],
        ],
      ),
    );
  }

  Widget _placeholderLine(double widthFactor, Color color) {
    return FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: 6,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }

  Widget _buildGenericMaterialWidget(BoxConstraints constraints) {
    final tight = constraints.maxWidth < 100 || constraints.maxHeight < 72;
    final compact = constraints.maxHeight < 92;
    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(item.accentColor, 0.16),
        borderRadius: BorderRadius.circular(AospThemeTokens.widgetCornerRadius),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: tight ? 8 : 18,
        vertical: tight ? 6 : (compact ? 8 : 14),
      ),
      child: Row(
        children: [
          Container(
            width: tight ? 24 : (compact ? 32 : 40),
            height: tight ? 24 : (compact ? 32 : 40),
            decoration: BoxDecoration(
              color: item.accentColor.withValues(alpha: 0.22),
              shape: BoxShape.circle,
            ),
            child: Icon(
              item.resolvedIcon,
              color: item.accentColor,
              size: tight ? 14 : (compact ? 18 : 22),
            ),
          ),
          SizedBox(width: tight ? 6 : 12),
          Expanded(
            child: Text(
              item.title,
              maxLines: tight ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: settings.onSurface,
                fontSize: tight ? 12 : 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatShortDate(DateTime time) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final wd = weekdays[(time.weekday - 1).clamp(0, 6)];
    final mo = months[(time.month - 1).clamp(0, 11)];
    return '$wd, $mo ${time.day}';
  }
}

class _LivePeriodEntry {
  const _LivePeriodEntry({
    required this.period,
    required this.subject,
    required this.teacher,
  });

  final int period;
  final String subject;
  final String teacher;
}

class _LiveScheduleSnapshot {
  const _LiveScheduleSnapshot({
    required this.periods,
    required this.timeRangeByPeriod,
    required this.hasLiveData,
    required this.activePeriod,
    required this.nextPeriod,
    required this.isInClass,
    required this.isBreak,
    required this.isLunch,
    required this.remainMinutes,
    required this.remainSecondsTotal,
    required this.progress,
    required this.statusText,
    required this.shortRemainText,
    required this.currentEntry,
    required this.nextEntry,
    required this.schoolName,
    required this.classBadge,
  });

  final List<_LivePeriodEntry> periods;
  final Map<int, String> timeRangeByPeriod;
  final bool hasLiveData;
  final int? activePeriod;
  final int? nextPeriod;
  final bool isInClass;
  final bool isBreak;
  final bool isLunch;
  final int remainMinutes;
  final int remainSecondsTotal;
  final double progress;
  final String statusText;
  final String shortRemainText;
  final _LivePeriodEntry currentEntry;
  final _LivePeriodEntry? nextEntry;
  final String schoolName;
  final String classBadge;
}

class _LiveMealSnapshot {
  const _LiveMealSnapshot({
    required this.dishes,
    required this.calories,
    required this.dateBadge,
    required this.isLive,
    this.cachedAt,
    this.isFromCache = false,
    this.isOfflineNoCache = false,
  });

  final List<String> dishes;
  final String calories;
  final String dateBadge;
  final bool isLive;
  final DateTime? cachedAt;
  final bool isFromCache;
  final bool isOfflineNoCache;
}

enum _WidgetShapeKind {
  clockWeather,
  analogClock,
  digitalClock,
  weatherCompact,
  weatherForecast,
  calendar,
  searchBar,
  quickNote,
  generic,
}

class _MaterialAnalogClockPainter extends CustomPainter {
  _MaterialAnalogClockPainter({
    required this.time,
    required this.faceColor,
    required this.hourHandColor,
    required this.minuteHandColor,
    required this.accentColor,
  });

  final DateTime time;
  final Color faceColor;
  final Color hourHandColor;
  final Color minuteHandColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;

    final path = Path();
    const lobes = 12;
    const steps = 144;
    for (var i = 0; i <= steps; i++) {
      final t = (i / steps) * 2 * math.pi;
      final r = radius * (0.915 + 0.055 * math.cos(lobes * t));
      final pt =
          Offset(center.dx + r * math.cos(t), center.dy + r * math.sin(t));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..color = faceColor.withValues(alpha: 0.96)
        ..isAntiAlias = true,
    );

    final pipPaint = Paint()
      ..color = hourHandColor.withValues(alpha: 0.24)
      ..isAntiAlias = true;
    final pipDist = radius * 0.72;
    final pipRadius = (radius * 0.035).clamp(1.5, 3.0);
    for (var i = 0; i < 4; i++) {
      final a = i * math.pi / 2;
      canvas.drawCircle(
        Offset(center.dx + pipDist * math.cos(a),
            center.dy + pipDist * math.sin(a)),
        pipRadius,
        pipPaint,
      );
    }

    final hourAngle =
        (((time.hour % 12) + time.minute / 60.0) / 12.0) * 2 * math.pi -
            math.pi / 2;
    final hourLen = radius * 0.42;
    canvas.drawLine(
      center,
      Offset(
        center.dx + hourLen * math.cos(hourAngle),
        center.dy + hourLen * math.sin(hourAngle),
      ),
      Paint()
        ..color = hourHandColor
        ..strokeWidth = (radius * 0.145).clamp(5.0, 11.0)
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    final minAngle = (time.minute / 60.0) * 2 * math.pi - math.pi / 2;
    final minLen = radius * 0.62;
    canvas.drawLine(
      center,
      Offset(
        center.dx + minLen * math.cos(minAngle),
        center.dy + minLen * math.sin(minAngle),
      ),
      Paint()
        ..color = minuteHandColor
        ..strokeWidth = (radius * 0.105).clamp(4.0, 8.0)
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    canvas.drawCircle(
      center,
      (radius * 0.095).clamp(3.5, 7.0),
      Paint()
        ..color = accentColor
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _MaterialAnalogClockPainter oldDelegate) {
    return oldDelegate.time.minute != time.minute ||
        oldDelegate.time.hour != time.hour ||
        oldDelegate.faceColor != faceColor;
  }
}

/// Glowing `#00F5D4` interactive 4-edge resize frame with smooth per-cell drag
/// accumulation and compact "완료" button.
class _AospResizeFrameOverlay extends StatefulWidget {
  const _AospResizeFrameOverlay({
    required this.settings,
    required this.cellWidth,
    required this.cellHeight,
    required this.onResizeDelta,
    required this.onExitResize,
  });

  final LauncherVisualSettings settings;
  final double cellWidth;
  final double cellHeight;
  final void Function(int deltaX, int deltaY) onResizeDelta;
  final VoidCallback onExitResize;

  @override
  State<_AospResizeFrameOverlay> createState() =>
      _AospResizeFrameOverlayState();
}

class _AospResizeFrameOverlayState extends State<_AospResizeFrameOverlay> {
  double _accumX = 0;
  double _accumY = 0;

  void _handleDrag(Offset delta, {required bool horizontal, required int sign}) {
    if (horizontal) {
      _accumX += delta.dx * sign;
      final threshold = (widget.cellWidth * 0.55).clamp(28.0, 140.0);
      while (_accumX.abs() >= threshold) {
        final step = _accumX > 0 ? 1 : -1;
        _accumX -= step * threshold;
        widget.onResizeDelta(step, 0);
      }
    } else {
      _accumY += delta.dy * sign;
      final threshold = (widget.cellHeight * 0.55).clamp(28.0, 140.0);
      while (_accumY.abs() >= threshold) {
        final step = _accumY > 0 ? 1 : -1;
        _accumY -= step * threshold;
        widget.onResizeDelta(0, step);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF00F5D4);
    const ringColor = Color(0xFF04241F);
    final s = widget.settings.displayScale.clamp(0.85, 1.35);

    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22 * s),
                border: Border.all(color: accent, width: 2.2 * s),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.42),
                    blurRadius: 14 * s,
                    spreadRadius: 1 * s,
                  ),
                ],
              ),
            ),
          ),
          // Right edge handle
          Align(
            alignment: Alignment.centerRight,
            child: Transform.translate(
              offset: Offset(9 * s, 0),
              child: _ResizeDotHandle(
                key: const Key('resize_handle_right'),
                color: accent,
                ringColor: ringColor,
                scale: s,
                onTap: () => widget.onResizeDelta(1, 0),
                onDragUpdate: (d) => _handleDrag(d, horizontal: true, sign: 1),
                onDragEnd: () => _accumX = 0,
              ),
            ),
          ),
          // Left edge handle
          Align(
            alignment: Alignment.centerLeft,
            child: Transform.translate(
              offset: Offset(-9 * s, 0),
              child: _ResizeDotHandle(
                key: const Key('resize_handle_left'),
                color: accent,
                ringColor: ringColor,
                scale: s,
                onTap: () => widget.onResizeDelta(-1, 0),
                onDragUpdate: (d) => _handleDrag(d, horizontal: true, sign: -1),
                onDragEnd: () => _accumX = 0,
              ),
            ),
          ),
          // Bottom edge handle
          Align(
            alignment: Alignment.bottomCenter,
            child: Transform.translate(
              offset: Offset(0, 9 * s),
              child: _ResizeDotHandle(
                key: const Key('resize_handle_bottom'),
                color: accent,
                ringColor: ringColor,
                scale: s,
                onTap: () => widget.onResizeDelta(0, 1),
                onDragUpdate: (d) => _handleDrag(d, horizontal: false, sign: 1),
                onDragEnd: () => _accumY = 0,
              ),
            ),
          ),
          // Top edge handle
          Align(
            alignment: Alignment.topCenter,
            child: Transform.translate(
              offset: Offset(0, -9 * s),
              child: _ResizeDotHandle(
                key: const Key('resize_handle_top'),
                color: accent,
                ringColor: ringColor,
                scale: s,
                onTap: () => widget.onResizeDelta(0, -1),
                onDragUpdate: (d) =>
                    _handleDrag(d, horizontal: false, sign: -1),
                onDragEnd: () => _accumY = 0,
              ),
            ),
          ),
          // Compact "완료" button
          Positioned(
            top: -14 * s,
            right: 8 * s,
            child: Material(
              color: accent,
              elevation: 4,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                key: const Key('resize_done_button'),
                onTap: widget.onExitResize,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10 * s,
                    vertical: 4 * s,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 13 * s,
                        color: ringColor,
                      ),
                      SizedBox(width: 3 * s),
                      Text(
                        '완료',
                        style: TextStyle(
                          color: ringColor,
                          fontSize: 11 * s,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResizeDotHandle extends StatelessWidget {
  const _ResizeDotHandle({
    super.key,
    required this.color,
    required this.ringColor,
    required this.scale,
    required this.onTap,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final Color color;
  final Color ringColor;
  final double scale;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final keyStr = key?.toString() ?? '';
    final handleLabel = keyStr.contains('right')
        ? '오른쪽 크기 조절 핸들'
        : keyStr.contains('left')
            ? '왼쪽 크기 조절 핸들'
            : keyStr.contains('bottom')
                ? '아래쪽 크기 조절 핸들'
                : keyStr.contains('top')
                    ? '위쪽 크기 조절 핸들'
                    : '위젯 크기 조절 핸들';
    return Tooltip(
      message: handleLabel,
      child: Semantics(
        label: handleLabel,
        button: true,
        child: FocusableActionDetector(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: (details) => onDragUpdate(details.delta),
      onPanEnd: (_) => onDragEnd(),
      onPanCancel: onDragEnd,
      child: SizedBox(
        width: math.max(kMinTouchTarget, 36 * scale),
        height: math.max(kMinTouchTarget, 36 * scale),
        child: Center(
          child: Container(
            width: 18 * scale,
            height: 18 * scale,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: ringColor, width: 2.0 * scale),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.55),
                  blurRadius: 8 * scale,
                ),
                const BoxShadow(
                  color: Colors.black45,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
        ),
      ),
    );
  }
}

// =============================================================================
// Wave 3B-2 Interactive & Fluid Bodock Home Widgets
// =============================================================================

/// Interactive `RandomDock` (`bodock_random_picker`) Home Widget:
/// - Non-duplicate student number spinner (`1.._maxStudent`, default 35, 1..40)
///   with `Timer.periodic(55ms)` x 11 ticks + history chips
/// - `Random.secure()` dice roller (`1..6`) with `Timer.periodic(70ms)` x 10
///   ticks (never pollutes student history)
/// - Bi-directional KV sync (`mod-randomdock` / `widget_state_v1`)
/// - 4 fluid responsive layouts: Micro, Compact, Wide Strip, Spacious
class _BodockRandomPickerBody extends StatefulWidget {
  const _BodockRandomPickerBody({
    required this.manager,
    required this.accent,
    required this.style,
    required this.isResizing,
  });

  final BodockModuleManager? manager;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;

  @override
  State<_BodockRandomPickerBody> createState() =>
      _BodockRandomPickerBodyState();
}

class _BodockRandomPickerBodyState extends State<_BodockRandomPickerBody> {
  static const String _kvNamespace = 'mod-randomdock';
  static const String _kvKey = 'widget_state_v1';
  static const Color _cyan = Color(0xFF22D3EE);

  final math.Random _secureRandom = math.Random.secure();
  Timer? _spinTimer;

  int _maxStudent = 35;
  final List<int> _history = <int>[];
  int? _currentResult;
  bool _isDiceMode = false;
  bool _isSpinning = false;
  String? _statusHint;
  // BDK-R50-03: once the user draws/rolls/resets, a late SharedPreferences
  // load must never overwrite the newer in-memory result.
  bool _stateMutated = false;

  static int? _asIntValue(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    _spinTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadState() async {
    try {
      // 1) Prefer shared canonical RandomDock state key so home widget & module stay synced.
      final prefs = await SharedPreferences.getInstance();
      final sharedRaw = prefs.getString(kBodockRandomDockStateKey);
      if (sharedRaw != null && sharedRaw.trim().isNotEmpty) {
        final decoded = jsonDecode(sharedRaw);
        if (mounted && !_stateMutated && decoded is Map) {
          final savedMax = _asIntValue(decoded['maxNumber']);
          final rawPickHistory = decoded['pickHistory'];
          final parsedHistory = <int>[];
          if (rawPickHistory is List) {
            for (final item in rawPickHistory) {
              final match = RegExp(r'^(\d+)').firstMatch(item.toString().trim());
              if (match != null) {
                final numVal = int.tryParse(match.group(1)!);
                if (numVal != null) parsedHistory.add(numVal);
              }
            }
          }
          final rawMode = decoded['mode']?.toString();
          final rawDice = decoded['diceValues'];
          int? restoredDice;
          if (rawDice is List && rawDice.isNotEmpty) {
            restoredDice = _asIntValue(rawDice.first)?.clamp(1, 6);
          }
          setState(() {
            if (savedMax != null) {
              _maxStudent = savedMax.clamp(1, 50);
            }
            _history
              ..clear()
              ..addAll(parsedHistory);
            _isDiceMode = rawMode == 'dice';
            if (_isDiceMode && restoredDice != null) {
              _currentResult = restoredDice;
            } else if (_history.isNotEmpty) {
              _currentResult = _history.first;
            }
          });
          return;
        }
      }

      // 2) Legacy fallback via syscall KV.
      final m = widget.manager;
      if (m == null) return;
      final raw = await m.syscalls.kvGet(_kvNamespace, _kvKey);
      if (!mounted || _stateMutated || raw is! Map) return;
      final savedMax = _asIntValue(raw['maxStudent'] ?? raw['maxNumber']);
      final savedHistoryRaw = raw['drawHistory'] ?? raw['history'];
      final savedHistory = savedHistoryRaw is List ? savedHistoryRaw : null;
      setState(() {
        if (savedMax != null) {
          _maxStudent = savedMax.clamp(1, 50);
        }
        if (savedHistory != null) {
          _history
            ..clear()
            ..addAll(
              savedHistory
                  .map(_asIntValue)
                  .whereType<int>()
                  .where((n) => n >= 1 && n <= 50),
            );
          if (_history.isNotEmpty && !_isDiceMode) {
            _currentResult = _history.first;
          }
        }
      });
    } catch (e) {
      debugPrint('[Class] load random dock state failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  Future<void> _persistState() async {
    _stateMutated = true;
    try {
      // Merge into shared kBodockRandomDockStateKey without clobbering roster/groups.
      final prefs = await SharedPreferences.getInstance();
      final existingRaw = prefs.getString(kBodockRandomDockStateKey);
      final payload = <String, dynamic>{};
      if (existingRaw != null && existingRaw.trim().isNotEmpty) {
        final decoded = jsonDecode(existingRaw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            if (key is String) payload[key] = entry.value;
          }
        }
      }
      final historyStrings = _history.map((n) => '$n번').toList(growable: false);
      payload['maxNumber'] = _maxStudent;
      payload['pickHistory'] = historyStrings;
      payload['currentPicks'] = _history.isNotEmpty
          ? <String>['${_history.first}번']
          : const <String>[];
      payload['mode'] = _isDiceMode ? 'dice' : 'picker';
      if (_isDiceMode && _currentResult != null) {
        payload['diceCount'] = 1;
        payload['diceValues'] = <int>[_currentResult!.clamp(1, 6)];
      }
      await prefs.setString(kBodockRandomDockStateKey, jsonEncode(payload));
    } catch (e) {
      debugPrint('[Class] persist SharedPreferences state failed: ${BodockErrorSanitizer.sanitize(e)}');
    }

    final m = widget.manager;
    if (m == null) return;
    try {
      await m.syscalls.kvSet(_kvNamespace, _kvKey, {
        'maxStudent': _maxStudent,
        'drawHistory': List<int>.from(_history),
        'diceCount': 1,
        'lastResult': _history.isNotEmpty ? _history.first : _currentResult,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (e) {
      debugPrint('[Class] persist KV state failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  void _adjustMaxStudent(int delta) {
    if (widget.isResizing || _isSpinning) return;
    final next = (_maxStudent + delta).clamp(1, 50);
    if (next == _maxStudent) return;
    _stateMutated = true;
    setState(() {
      _maxStudent = next;
      _history.removeWhere((n) => n > _maxStudent);
      _statusHint = null;
    });
    unawaited(_persistState());
  }

  Future<void> _confirmResetHistory() async {
    if (widget.isResizing) return;
    if (_history.isNotEmpty || _currentResult != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('뽑기 기록 초기화'),
          content: const Text('홈 위젯과 뽑기 모듈의 최근 뽑기 기록을 모두 초기화할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_widget_random_reset_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('초기화'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _resetHistory();
  }

  void _resetHistory() {
    if (widget.isResizing) return;
    _stateMutated = true;
    _spinTimer?.cancel();
    setState(() {
      _isSpinning = false;
      _history.clear();
      _currentResult = null;
      _isDiceMode = false;
      _statusHint = '초기화됨';
    });
    unawaited(_persistState());
  }

  void _drawStudent() {
    if (widget.isResizing || _isSpinning) return;
    _stateMutated = true;
    final pool = <int>[];
    for (var i = 1; i <= _maxStudent; i++) {
      if (!_history.contains(i)) pool.add(i);
    }
    if (pool.isEmpty) {
      setState(() {
        _isDiceMode = false;
        _statusHint = '전원 완료 · 초기화';
      });
      return;
    }

    final finalPick = pool[_secureRandom.nextInt(pool.length)];
    if (bodockDisableAnimationsOf(context)) {
      setState(() {
        _isDiceMode = false;
        _isSpinning = false;
        _statusHint = null;
        _currentResult = finalPick;
        _history.insert(0, finalPick);
      });
      unawaited(_persistState());
      return;
    }
    setState(() {
      _isDiceMode = false;
      _isSpinning = true;
      _statusHint = null;
    });

    var ticks = 0;
    _spinTimer?.cancel();
    _spinTimer = Timer.periodic(const Duration(milliseconds: 55), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks++;
      if (ticks < 11) {
        setState(() {
          _currentResult = _secureRandom.nextInt(_maxStudent) + 1;
        });
      } else {
        timer.cancel();
        setState(() {
          _currentResult = finalPick;
          _isSpinning = false;
          _history.insert(0, finalPick);
        });
        unawaited(_persistState());
      }
    });
  }

  void _rollDice() {
    if (widget.isResizing || _isSpinning) return;
    _stateMutated = true;
    final finalRoll = _secureRandom.nextInt(6) + 1;
    if (bodockDisableAnimationsOf(context)) {
      setState(() {
        _isDiceMode = true;
        _isSpinning = false;
        _statusHint = null;
        _currentResult = finalRoll;
      });
      unawaited(_persistState());
      return;
    }
    setState(() {
      _isDiceMode = true;
      _isSpinning = true;
      _statusHint = null;
    });

    var ticks = 0;
    _spinTimer?.cancel();
    _spinTimer = Timer.periodic(const Duration(milliseconds: 70), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks++;
      if (ticks < 10) {
        setState(() {
          _currentResult = _secureRandom.nextInt(6) + 1;
        });
      } else {
        timer.cancel();
        setState(() {
          _currentResult = finalRoll;
          _isSpinning = false;
        });
        unawaited(_persistState());
      }
    });
  }

  Color get _activeAccent => _isDiceMode ? _cyan : widget.accent;

  String get _displayNumber =>
      _currentResult != null ? '$_currentResult' : '?';

  String get _modeLabel {
    if (_statusHint != null) return _statusHint!;
    if (_isDiceMode) return '주사위';
    return _currentResult != null ? '발표자' : '1~$_maxStudent';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final maxW = c.maxWidth;
        final maxH = c.maxHeight;

        // 1. Micro
        if (maxH < 84 || maxW < 104) {
          return _buildMicro(maxW, maxH);
        }
        // 2. Wide Strip
        if (maxW >= 220 && maxH < 130) {
          return _buildWideStrip(maxW, maxH);
        }
        // 3. Compact
        if (maxH < 130 || maxW < 170) {
          return _buildCompact(maxW, maxH);
        }
        // 4. Spacious
        return _buildSpacious(maxW, maxH);
      },
    );
  }

  Widget _buildMicro(double maxW, double maxH) {
    final accent = _activeAccent;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.isResizing ? null : _drawStudent,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _displayNumber,
                      style: TextStyle(
                        color: widget.style.primaryTextColor,
                        fontSize: 34,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        shadows: widget.style.textShadows,
                      ),
                    ),
                    Text(
                      _modeLabel,
                      style: TextStyle(
                        color: accent,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Align(
          alignment: Alignment.topRight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.isResizing ? null : _rollDice,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: _cyan.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _cyan.withValues(alpha: 0.55),
                  width: 0.8,
                ),
              ),
              child: const Icon(
                Icons.casino_rounded,
                size: 13,
                color: _cyan,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompact(double maxW, double maxH) {
    final accent = _activeAccent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.isResizing ? null : _drawStudent,
            child: Container(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: accent.withValues(alpha: _isSpinning ? 0.85 : 0.4),
                  width: 1.1,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _displayNumber,
                      style: TextStyle(
                        color: widget.style.primaryTextColor,
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        shadows: widget.style.textShadows,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _modeLabel,
                      style: TextStyle(
                        color: accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Expanded(
                child: _actionPill(
                  icon: Icons.person_search_rounded,
                  label: '뽑기',
                  color: widget.accent,
                  onTap: _drawStudent,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _actionPill(
                  icon: Icons.casino_rounded,
                  label: '주사위',
                  color: _cyan,
                  onTap: _rollDice,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWideStrip(double maxW, double maxH) {
    final accent = _activeAccent;
    final circleSize = math.min(maxH - 4, maxW * 0.28).clamp(44.0, 96.0);
    final gap = maxW >= 260 ? 10.0 : 6.0;
    final trailingGap = maxW >= 260 ? 8.0 : 6.0;
    final actionWidth = maxW >= 320 ? 92.0 : (maxW >= 250 ? 74.0 : 64.0);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Zone 1: Glowing result circle
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.isResizing ? null : _drawStudent,
          child: Container(
            width: circleSize,
            height: circleSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  accent.withValues(alpha: 0.34),
                  accent.withValues(alpha: 0.10),
                ],
              ),
              border: Border.all(
                color: accent.withValues(alpha: _isSpinning ? 0.95 : 0.65),
                width: 1.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.28),
                  blurRadius: 12,
                ),
              ],
            ),
            padding: const EdgeInsets.all(6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _displayNumber,
                    style: TextStyle(
                      color: widget.style.primaryTextColor,
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    _modeLabel,
                    style: TextStyle(
                      color: accent,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SizedBox(width: gap),
        // Zone 2: Horizontal history chips + range info
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _rangeStepButton(Icons.remove_rounded, -1),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(
                        '1~$_maxStudent',
                        style: TextStyle(
                          color: widget.style.secondaryTextColor,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    _rangeStepButton(Icons.add_rounded, 1),
                    if (_history.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.isResizing ? null : () => unawaited(_confirmResetHistory()),
                        child: const Text(
                          '초기화',
                          style: TextStyle(
                            color: _cyan,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 5),
              SizedBox(
                height: 24,
                child: _buildHistoryRow(),
              ),
            ],
          ),
        ),
        SizedBox(width: trailingGap),
        // Zone 3: Stacked action buttons
        SizedBox(
          width: actionWidth,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 28,
                child: _actionPill(
                  icon: Icons.person_search_rounded,
                  label: '뽑기',
                  color: widget.accent,
                  onTap: _drawStudent,
                ),
              ),
              const SizedBox(height: 5),
              SizedBox(
                height: 28,
                child: _actionPill(
                  icon: Icons.casino_rounded,
                  label: '주사위',
                  color: _cyan,
                  onTap: _rollDice,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSpacious(double maxW, double maxH) {
    final accent = _activeAccent;
    final showHistory = maxH >= 152;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Range control + reset bar
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _rangeStepButton(Icons.remove_rounded, -1),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          '$_maxStudent명',
                          style: TextStyle(
                            color: widget.style.primaryTextColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      _rangeStepButton(Icons.add_rounded, 1),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.isResizing ? null : () => unawaited(_confirmResetHistory()),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                      width: 0.7,
                    ),
                  ),
                  child: Text(
                    '초기화',
                    style: TextStyle(
                      color: widget.style.secondaryTextColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // Fluid glowing circular stage
        Expanded(
          child: Center(
            child: LayoutBuilder(
              builder: (context, stageC) {
                final diameter = math
                    .min(stageC.maxWidth, stageC.maxHeight)
                    .clamp(44.0, 148.0);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.isResizing ? null : _drawStudent,
                  child: Container(
                    width: diameter,
                    height: diameter,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          accent.withValues(alpha: 0.36),
                          accent.withValues(alpha: 0.08),
                        ],
                      ),
                      border: Border.all(
                        color:
                            accent.withValues(alpha: _isSpinning ? 0.95 : 0.65),
                        width: 2.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.30),
                          blurRadius: 16,
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _displayNumber,
                            style: TextStyle(
                              color: widget.style.primaryTextColor,
                              fontSize: 42,
                              fontWeight: FontWeight.w900,
                              height: 1.0,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              shadows: widget.style.textShadows,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _modeLabel,
                            style: TextStyle(
                              color: accent,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 7),
        // Action buttons
        SizedBox(
          height: 30,
          child: Row(
            children: [
              Expanded(
                child: _actionPill(
                  icon: Icons.person_search_rounded,
                  label: maxW >= 200 ? '발표자 뽑기' : '뽑기',
                  color: widget.accent,
                  onTap: _drawStudent,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _actionPill(
                  icon: Icons.casino_rounded,
                  label: maxW >= 200 ? '주사위 1~6' : '주사위',
                  color: _cyan,
                  onTap: _rollDice,
                ),
              ),
            ],
          ),
        ),
        if (showHistory) ...[
          const SizedBox(height: 6),
          SizedBox(
            height: 22,
            child: _buildHistoryRow(),
          ),
        ],
      ],
    );
  }

  Widget _buildHistoryRow() {
    if (_history.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          '중복 없이 뽑은 번호가 여기에 표시됩니다',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: widget.style.secondaryTextColor.withValues(alpha: 0.78),
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < _history.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: i == 0
                    ? widget.accent.withValues(alpha: 0.30)
                    : Colors.white.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: i == 0
                      ? widget.accent.withValues(alpha: 0.75)
                      : Colors.white.withValues(alpha: 0.16),
                  width: 0.8,
                ),
              ),
              child: Text(
                '${_history[i]}번',
                style: TextStyle(
                  color: i == 0
                      ? widget.style.primaryTextColor
                      : widget.style.secondaryTextColor,
                  fontSize: 10,
                  fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _rangeStepButton(IconData icon, int delta) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.isResizing ? null : () => _adjustMaxStudent(delta),
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 0.7,
          ),
        ),
        child: Icon(
          icon,
          size: 13,
          color: widget.style.primaryTextColor,
        ),
      ),
    );
  }

  Widget _actionPill({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.isResizing ? null : onTap,
      child: Container(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.24),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: color.withValues(alpha: 0.65),
            width: 1.0,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: widget.style.primaryTextColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Live reactive `CloudDock` (`bodock_cloud_storage`) Home Widget:
/// - State A (Disconnected): 100% local offline QR code (`BodockLocalQrView`) +
///   6-digit Stegano OTP + 1-tap refresh QR button
/// - State B (Connected): Folder switcher chips (`bst-save`, `bst-pen`,
///   `bst-textbookpro`) + live Google Drive file list with 1-tap open
class _BodockCloudLiveBody extends StatefulWidget {
  const _BodockCloudLiveBody({
    required this.manager,
    required this.accent,
    required this.style,
    required this.isResizing,
    required this.onOpenCloud,
  });

  final BodockModuleManager? manager;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;
  final VoidCallback onOpenCloud;

  @override
  State<_BodockCloudLiveBody> createState() => _BodockCloudLiveBodyState();
}

class _BodockCloudLiveBodyState extends State<_BodockCloudLiveBody> {
  static const List<String> _folders = [
    'bst-save',
    'bst-pen',
    'bst-textbookpro',
  ];

  bool _sessionKickstarted = false;
  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    widget.manager?.ensureCloudCrossTabSync();
  }

  @override
  void didUpdateWidget(covariant _BodockCloudLiveBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _sessionKickstarted = false;
      _wasConnected = false;
      widget.manager?.ensureCloudCrossTabSync();
    }
  }

  void _ensureSessionStartedIfNeeded(BodockModuleManager m) {
    if (_sessionKickstarted ||
        m.cloudConnected ||
        m.cloudQrUrl != null ||
        m.cloudCreatingQr) {
      return;
    }
    _sessionKickstarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!m.cloudConnected && m.cloudQrUrl == null && !m.cloudCreatingQr) {
        unawaited(m.ensureCloudSessionStarted());
      }
    });
  }

  IconData _iconForDriveFile(Map<String, dynamic> file) {
    final name = (file['name']?.toString() ?? '').toLowerCase();
    final mime = (file['mimeType']?.toString() ?? '').toLowerCase();
    if (name.endsWith('.tbp')) return Icons.menu_book_rounded;
    if (name.endsWith('.pdf') || mime.contains('pdf')) {
      return Icons.picture_as_pdf_rounded;
    }
    if (name.endsWith('.ppt') ||
        name.endsWith('.pptx') ||
        mime.contains('presentation')) {
      return Icons.slideshow_rounded;
    }
    if (name.endsWith('.png') ||
        name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        mime.startsWith('image/')) {
      return Icons.image_rounded;
    }
    if (name.endsWith('.mp4') || mime.startsWith('video/')) {
      return Icons.play_circle_outline_rounded;
    }
    if (name.endsWith('.hwp') ||
        name.endsWith('.hwpx') ||
        name.endsWith('.doc') ||
        name.endsWith('.docx') ||
        mime.contains('document')) {
      return Icons.description_rounded;
    }
    return Icons.insert_drive_file_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    if (m == null) {
      return _buildDisconnectedView(
        qrUrl: BodockDomains.cloudConnectPreviewQrUrl,
        otp: '------',
        creatingQr: false,
        statusText: 'QR 스캔 또는 OTP 연결',
        onRefreshQr: () {},
      );
    }

    return AnimatedBuilder(
      animation: m,
      builder: (context, _) {
        if (m.cloudConnected) {
          _wasConnected = true;
          _sessionKickstarted = false;
          return _buildConnectedView(m);
        }

        if (_wasConnected && m.cloudQrUrl == null) {
          _wasConnected = false;
          _sessionKickstarted = false;
        }
        _ensureSessionStartedIfNeeded(m);
        return _buildDisconnectedView(
          qrUrl: m.cloudQrUrl,
          otp: m.cloudOtp ?? '------',
          creatingQr: m.cloudCreatingQr,
          statusText: m.cloudQrStatusText,
          onRefreshQr: () {
            if (!widget.isResizing) {
              unawaited(m.refreshCloudQrSession());
            }
          },
        );
      },
    );
  }

  Widget _buildDisconnectedView({
    required String? qrUrl,
    required String otp,
    required bool creatingQr,
    required String statusText,
    required VoidCallback onRefreshQr,
  }) {
    const cyan = Color(0xFF38BDF8);
    return GestureDetector(
      key: const Key('clouddock_disconnected_body_tap'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.isResizing ? null : widget.onOpenCloud,
      child: LayoutBuilder(
      builder: (context, c) {
        final bw = c.maxWidth;
        final bh = c.maxHeight;

        if (bh < 76 || bw < 110) {
          final compactQrSize = (math.min(bw, bh) - 8).clamp(16.0, 56.0);
          return Row(
            children: [
              _buildQrFrame(
                qrUrl: qrUrl,
                creatingQr: creatingQr,
                size: compactQrSize,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        otp,
                        style: TextStyle(
                          color: widget.style.primaryTextColor,
                          fontFamily: 'monospace',
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.8,
                        ),
                      ),
                      const Text(
                        'QR 연결',
                        style: TextStyle(
                          color: cyan,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }

        final sideBySide = bw >= 175;
        if (sideBySide) {
          final qrSize = math.min(bh - 4, bw * 0.44).clamp(56.0, 128.0);
          final rightMaxW = math.max(60.0, bw - qrSize - 10);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildQrFrame(
                qrUrl: qrUrl,
                creatingQr: creatingQr,
                size: qrSize,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Stegano OTP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: cyan,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          otp,
                          style: TextStyle(
                            color: widget.style.primaryTextColor,
                            fontFamily: 'monospace',
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2.6,
                            shadows: widget.style.textShadows,
                          ),
                        ),
                        if (bh >= 98 && statusText.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: rightMaxW),
                            child: Text(
                              statusText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: widget.style.secondaryTextColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: (creatingQr && !widget.isResizing) ? () {} : null,
                          child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const Key('clouddock_qr_refresh_button'),
                            mouseCursor: SystemMouseCursors.click,
                            borderRadius: BorderRadius.circular(8),
                            onTap: (widget.isResizing || creatingQr)
                                ? null
                                : onRefreshQr,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: 36,
                                minWidth: 88,
                              ),
                              child: Center(
                                widthFactor: 1.0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cyan.withValues(
                                      alpha: creatingQr ? 0.10 : 0.20,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: cyan.withValues(
                                        alpha: creatingQr ? 0.30 : 0.55,
                                      ),
                                      width: 0.9,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (creatingQr)
                                        const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.8,
                                            color: cyan,
                                          ),
                                        )
                                      else
                                        const Icon(
                                          Icons.refresh_rounded,
                                          size: 13,
                                          color: cyan,
                                        ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'QR 새로고침',
                                        style: TextStyle(
                                          color: widget.style.primaryTextColor,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final qrSize = (bh * 0.48).clamp(24.0, 96.0);
        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildQrFrame(
                  qrUrl: qrUrl,
                  creatingQr: creatingQr,
                  size: qrSize,
                ),
                const SizedBox(height: 6),
                Text(
                  otp,
                  style: TextStyle(
                    color: widget.style.primaryTextColor,
                    fontFamily: 'monospace',
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.4,
                  ),
                ),
                if (bh >= 132) ...[
                  const SizedBox(height: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: (creatingQr && !widget.isResizing) ? () {} : null,
                    child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const Key('clouddock_qr_refresh_button'),
                      mouseCursor: SystemMouseCursors.click,
                      borderRadius: BorderRadius.circular(999),
                      onTap: (widget.isResizing || creatingQr)
                          ? null
                          : onRefreshQr,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: 34,
                          minWidth: 84,
                        ),
                        child: Center(
                          widthFactor: 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: cyan.withValues(
                                alpha: creatingQr ? 0.10 : 0.18,
                              ),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: cyan.withValues(
                                  alpha: creatingQr ? 0.28 : 0.5,
                                ),
                              ),
                            ),
                            child: const Text(
                              'QR 새로고침',
                              style: TextStyle(
                                color: cyan,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
    );
  }

  Widget _buildQrFrame({
    required String? qrUrl,
    required bool creatingQr,
    required double size,
  }) {
    const cyan = Color(0xFF38BDF8);
    final trimmedUrl = qrUrl?.trim() ?? '';
    final spinnerSize = (size * 0.4).clamp(10.0, 20.0);
    final iconSize = (size * 0.45).clamp(10.0, 32.0);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cyan, width: 1.6),
        boxShadow: [
          BoxShadow(
            color: cyan.withValues(alpha: 0.25),
            blurRadius: 10,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: creatingQr
          ? Center(
              child: SizedBox(
                width: spinnerSize,
                height: spinnerSize,
                child: const CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cyan,
                ),
              ),
            )
          : (trimmedUrl.isNotEmpty
              ? FittedBox(
                  fit: BoxFit.contain,
                  child: BodockLocalQrView(
                    data: trimmedUrl,
                    size: size,
                    padding: (size * 0.06).clamp(3.0, 8.0),
                  ),
                )
              : Center(
                  child: Icon(
                    Icons.qr_code_2_rounded,
                    color: const Color(0xFF0F172A),
                    size: iconSize,
                  ),
                )),
    );
  }

  Widget _buildConnectedView(BodockModuleManager m) {
    const emerald = Color(0xFF10B981);
    final selected = m.cloudSelectedFolder;
    final files = m.currentCloudFolderFiles;
    final allDriveFiles = m.cloudDriveFiles;

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final showFolderBar = bh >= 56;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showFolderBar) ...[
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (24.0 *
                          MediaQuery.textScalerOf(context)
                              .scale(1.0)
                              .clamp(1.0, 1.8))
                      .roundToDouble(),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _folders.length; i++) ...[
                        if (i > 0) const SizedBox(width: 5),
                        Builder(
                          builder: (_) {
                            final folder = _folders[i];
                            final active = selected == folder;
                            final count = allDriveFiles[folder]?.length ?? 0;
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.isResizing
                                  ? null
                                  : () => m.selectCloudFolder(folder),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? emerald.withValues(alpha: 0.28)
                                      : Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: active
                                        ? emerald
                                        : Colors.white.withValues(alpha: 0.16),
                                    width: active ? 1.1 : 0.7,
                                  ),
                                ),
                                child: Text(
                                  count > 0 ? '$folder ($count)' : folder,
                                  style: TextStyle(
                                    color: active
                                        ? widget.style.primaryTextColor
                                        : widget.style.secondaryTextColor,
                                    fontSize: 10,
                                    fontWeight: active
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Expanded(
              child: m.cloudLoadingFiles && files.isEmpty
                  ? const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: emerald,
                        ),
                      ),
                    )
                  : (files.isEmpty
                      ? Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$selected 폴더가 비어 있습니다',
                                  style: TextStyle(
                                    color: widget.style.secondaryTextColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.isResizing
                                      ? null
                                      : () => unawaited(
                                            m.refreshCloudDriveFiles(
                                              folder: selected,
                                            ),
                                          ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: emerald.withValues(alpha: 0.20),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: emerald.withValues(alpha: 0.6),
                                      ),
                                    ),
                                    child: const Text(
                                      '새로고침',
                                      style: TextStyle(
                                        color: emerald,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.zero,
                          itemCount: files.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 4),
                          itemBuilder: (context, index) {
                            final file = files[index];
                            final name =
                                (file['name']?.toString() ?? '수업 자료').trim();
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.isResizing
                                  ? null
                                  : () => unawaited(m.openCloudFile(file)),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.24),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    width: 0.7,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      _iconForDriveFile(file),
                                      size: 14,
                                      color: emerald,
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: widget.style.primaryTextColor,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          shadows: widget.style.textShadows,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.open_in_new_rounded,
                                      size: 12,
                                      color: widget.style.secondaryTextColor,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        )),
            ),
          ],
        );
      },
    );
  }
}

/// Fluid `TaskDock` (`bodock_assessment_list`) Home Widget.
class _BodockAssessmentListBody extends StatefulWidget {
  const _BodockAssessmentListBody({
    required this.manager,
    required this.accent,
    required this.style,
    required this.isResizing,
  });

  final BodockModuleManager? manager;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;

  @override
  State<_BodockAssessmentListBody> createState() =>
      _BodockAssessmentListBodyState();
}

class _BodockAssessmentListBodyState extends State<_BodockAssessmentListBody> {
  List<Map<String, dynamic>> _items = const [];
  bool _loading = false;
  int _lastTasksVersion = -1;

  /// BDK-R52-08: monotonically increasing load token. Every `_loadItems` call
  /// takes a new token and a stale in-flight response stops before setState.
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    widget.manager?.addListener(_onManagerChanged);
    widget.manager?.ensureClassTasksCrossTabSync();
    _loadItems();
  }

  @override
  void didUpdateWidget(covariant _BodockAssessmentListBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager?.removeListener(_onManagerChanged);
      widget.manager?.addListener(_onManagerChanged);
      _lastTasksVersion = -1;
      _loadItems();
    }
  }

  @override
  void dispose() {
    widget.manager?.removeListener(_onManagerChanged);
    super.dispose();
  }

  void _onManagerChanged() {
    final m = widget.manager;
    if (!mounted || m == null) return;
    final ver = m.classroomTasksVersion;
    if (ver != _lastTasksVersion && ver > 0) {
      _lastTasksVersion = ver;
      setState(() {
        _items = m.classroomTasks;
        _loading = false;
      });
    }
  }

  String? _loadError;

  Future<void> _loadItems() async {
    final seq = ++_loadSeq;
    final m = widget.manager;
    if (m == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final loaded = await m.loadClassroomTasks(syncRemote: true);
      if (!mounted || seq != _loadSeq) return;
      _lastTasksVersion = m.classroomTasksVersion;
      setState(() {
        _items = loaded;
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      debugPrint(
        '[Class] load classroom tasks failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loading = false;
          _loadError = '수행평가 · 과제를 불러오지 못했습니다.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _items.isEmpty) {
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: widget.accent,
          ),
        ),
      );
    }
    final now = DateTime.now();
    final sortedItems = _items.isNotEmpty
        ? (List<Map<String, dynamic>>.from(_items)
          ..sort((a, b) {
            final aDone = a['done'] == true ? 1 : 0;
            final bDone = b['done'] == true ? 1 : 0;
            if (aDone != bDone) return aDone.compareTo(bDone);
            return BodockTaskQuickParser.compareByImminence(a, b, now: now);
          }))
        : const <Map<String, dynamic>>[];
    if (sortedItems.isEmpty) {
      if (_loadError != null) {
        return Center(
          key: const Key('bodock_assessment_widget_error_state'),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: widget.style.secondaryTextColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    shadows: widget.style.textShadows,
                  ),
                ),
                const SizedBox(height: 6),
                TextButton.icon(
                  key: const Key('bodock_assessment_widget_retry_button'),
                  onPressed: _loading ? null : _loadItems,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 14),
                  label: const Text('다시 시도', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        key: const Key('bodock_assessment_widget_empty_state'),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '등록된 수행평가 · 과제가 없습니다',
            style: TextStyle(
              color: widget.style.secondaryTextColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              shadows: widget.style.textShadows,
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final ultraTight = bw < 92;
        final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.8);
        final maxRows = (bh / (26.0 * textScale)).floor().clamp(1, 5);
        final visible = sortedItems.take(maxRows).toList();
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < visible.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Expanded(
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: ultraTight ? 4 : 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: i == 0
                          ? widget.accent.withValues(alpha: 0.55)
                          : Colors.white.withValues(alpha: 0.12),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      Flexible(
                        flex: ultraTight ? 0 : 0,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: ultraTight ? 3 : 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: widget.accent.withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              () {
                                if (visible[i]['done'] == true) return '완료';
                                final live =
                                    BodockTaskQuickParser.computeDdayForItem(
                                  visible[i],
                                  now: now,
                                ).label;
                                if (live.isNotEmpty) return live;
                                final rawDday =
                                    (visible[i]['dday'] ?? '').toString().trim();
                                if (rawDday.isNotEmpty) return rawDday;
                                final subj =
                                    (visible[i]['subject'] ?? '').toString().trim();
                                return subj.isNotEmpty ? subj : '일정';
                              }(),
                              style: TextStyle(
                                color: widget.accent,
                                fontSize: ultraTight ? 8.0 : 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (!ultraTight) ...[
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            (visible[i]['title'] ??
                                    visible[i]['name'] ??
                                    '수행평가')
                                .toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: visible[i]['done'] == true
                                  ? widget.style.primaryTextColor
                                      .withValues(alpha: 0.55)
                                  : widget.style.primaryTextColor,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              decoration: visible[i]['done'] == true
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              shadows: widget.style.textShadows,
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            (visible[i]['subject'] ??
                                    visible[i]['title'] ??
                                    '평가')
                                .toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: widget.style.primaryTextColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              shadows: widget.style.textShadows,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Teacher Mode Widget 1: `bodock_teacher_timetable` (교사 오늘 시간표)
class _BodockTeacherTimetableBody extends StatefulWidget {
  const _BodockTeacherTimetableBody({
    required this.manager,
    required this.schedule,
    required this.now,
    required this.accent,
    required this.style,
    required this.isResizing,
  });

  final BodockModuleManager? manager;
  final _LiveScheduleSnapshot schedule;
  final DateTime now;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;

  @override
  State<_BodockTeacherTimetableBody> createState() =>
      _BodockTeacherTimetableBodyState();
}

class _BodockTeacherTimetableBodyState
    extends State<_BodockTeacherTimetableBody> {
  bool _fetchRequested = false;

  @override
  void initState() {
    super.initState();
    _triggerFetchIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _BodockTeacherTimetableBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _fetchRequested = false;
      _triggerFetchIfNeeded();
    }
  }

  void _triggerFetchIfNeeded() {
    final m = widget.manager;
    if (m == null || _fetchRequested || m.cachedTeacherTimetable != null) {
      return;
    }
    _fetchRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (m.cachedTeacherTimetable == null) {
        unawaited(
          m.fetchTeacherTimetable().catchError((_) => <String, dynamic>{}),
        );
      }
    });
  }

  List<Map<String, dynamic>?> _extractTodayPeriods(Object? raw) {
    final result = List<Map<String, dynamic>?>.filled(7, null);
    if (raw is! Map) return result;
    const dayLabels = ['월', '화', '수', '목', '금'];
    final todayIdx = (widget.now.weekday - 1).clamp(0, 4);

    final weeklyRaw = raw['weekly'] ?? raw['days'] ?? raw['grid'];
    if (weeklyRaw is List && todayIdx < weeklyRaw.length) {
      final dayEntry = weeklyRaw[todayIdx];
      final periods = dayEntry is List
          ? dayEntry
          : (dayEntry is Map ? dayEntry['periods'] : null);
      if (periods is List) {
        for (var i = 0; i < periods.length; i++) {
          final cell = periods[i];
          if (cell is Map) {
            final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
            final pNum = (mapped['period'] as num?)?.toInt() ?? (i + 1);
            if (pNum >= 1 && pNum <= 7) result[pNum - 1] = mapped;
          }
        }
        return result;
      }
    }

    final sched = raw['schedule'];
    if (sched is Map) {
      final dayList =
          sched['$todayIdx'] ?? sched[todayIdx] ?? sched[dayLabels[todayIdx]];
      if (dayList is List) {
        for (var i = 0; i < dayList.length; i++) {
          final cell = dayList[i];
          if (cell is Map) {
            final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
            final pNum = (mapped['period'] as num?)?.toInt() ?? (i + 1);
            if (pNum >= 1 && pNum <= 7) result[pNum - 1] = mapped;
          }
        }
        return result;
      }
    }

    final periods = raw['periods'] ?? raw['today'];
    if (periods is List) {
      for (var i = 0; i < periods.length; i++) {
        final cell = periods[i];
        if (cell is Map) {
          final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
          final pNum = (mapped['period'] as num?)?.toInt() ?? (i + 1);
          if (pNum >= 1 && pNum <= 7) result[pNum - 1] = mapped;
        }
      }
    }
    return result;
  }

  String _formatSlotLabel(Map<String, dynamic>? cell) {
    if (cell == null) return '공강';
    final grade = (cell['grade']?.toString() ?? '').trim();
    final classNum =
        ((cell['classNum'] ?? cell['classNo'])?.toString() ?? '').trim();
    final subject = (cell['subject']?.toString() ?? '').trim();
    final hasClass = grade.isNotEmpty && classNum.isNotEmpty;
    if (hasClass && subject.isNotEmpty) return '$grade-$classNum반 · $subject';
    if (hasClass) return '$grade-$classNum반';
    if (subject.isNotEmpty) return subject;
    return '공강';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final raw = m?.cachedTeacherTimetable;
    final todayCells = raw != null
        ? _extractTodayPeriods(raw)
        : const <Map<String, dynamic>?>[
            {'period': 1, 'grade': 2, 'classNum': 1, 'subject': '수학'},
            {'period': 2, 'grade': 2, 'classNum': 3, 'subject': '수학'},
            null,
            {'period': 4, 'grade': 3, 'classNum': 2, 'subject': '수학'},
            {'period': 5, 'grade': 2, 'classNum': 5, 'subject': '수학'},
            null,
            {'period': 7, 'grade': 3, 'classNum': 1, 'subject': '창체'},
          ];

    final activeP = widget.schedule.activePeriod;
    final nextP = widget.schedule.nextPeriod;

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;

        if (bh < 68 || bw < 105) {
          final focusPeriod = (activeP ?? nextP ?? 1).clamp(1, 7);
          final label = _formatSlotLabel(todayCells[focusPeriod - 1]);
          final isWeekend = widget.now.weekday >= DateTime.saturday;
          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isWeekend ? '$focusPeriod교시 (주말)' : '$focusPeriod교시',
                    style: TextStyle(
                      color: widget.accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    label,
                    style: TextStyle(
                      color: widget.style.primaryTextColor,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      shadows: widget.style.textShadows,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final rowGap = bh < 110 ? 3.0 : 4.0;
        final maxRows = ((bh + rowGap) / (24.0 + rowGap)).floor().clamp(2, 7);
        final startIdx = (maxRows < 7 && (activeP ?? nextP ?? 1) > maxRows)
            ? ((activeP ?? nextP ?? 1) - 1).clamp(0, 7 - maxRows)
            : 0;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < maxRows; i++) ...[
              if (i > 0) SizedBox(height: rowGap),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final period = startIdx + i + 1;
                    final cell = todayCells[period - 1];
                    final isCurrent = activeP == period;
                    final isNext = !isCurrent && nextP == period;
                    final label = _formatSlotLabel(cell);
                    final isFree = label == '공강';

                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? widget.accent.withValues(alpha: 0.28)
                            : (isNext
                                ? widget.accent.withValues(alpha: 0.14)
                                : Colors.black.withValues(alpha: 0.24)),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isCurrent
                              ? widget.accent
                              : (isNext
                                  ? widget.accent.withValues(alpha: 0.5)
                                  : Colors.white.withValues(alpha: 0.12)),
                          width: isCurrent ? 1.3 : 0.7,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: isCurrent
                                  ? widget.accent
                                  : Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              bw >= 130 ? '$period교시' : '$period',
                              style: TextStyle(
                                color: isCurrent
                                    ? const Color(0xFF0A0D14)
                                    : widget.style.primaryTextColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isFree
                                    ? widget.style.secondaryTextColor
                                        .withValues(alpha: 0.65)
                                    : (isCurrent
                                        ? widget.accent
                                        : widget.style.primaryTextColor),
                                fontSize: 11.5,
                                fontWeight: isCurrent
                                    ? FontWeight.w900
                                    : FontWeight.w700,
                                shadows: widget.style.textShadows,
                              ),
                            ),
                          ),
                          if (isCurrent || isNext)
                            Text(
                              isCurrent ? 'NOW' : 'NEXT',
                              style: TextStyle(
                                color: widget.accent,
                                fontSize: 8.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Teacher Mode Widget 2: `bodock_teacher_otp` (전자칠판 60초 OTP)
class _BodockTeacherOtpBody extends StatefulWidget {
  const _BodockTeacherOtpBody({
    this.now,
    required this.manager,
    required this.accent,
    required this.style,
    required this.isResizing,
    required this.onOpenCloud,
  });

  final DateTime? now;
  final BodockModuleManager? manager;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;
  final VoidCallback onOpenCloud;

  @override
  State<_BodockTeacherOtpBody> createState() => _BodockTeacherOtpBodyState();
}

class _BodockTeacherOtpBodyState extends State<_BodockTeacherOtpBody> {
  Timer? _tickTimer;
  Timer? _copyFeedbackTimer;
  bool _copied = false;
  bool _kickstarted = false;

  @override
  void initState() {
    super.initState();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _kickstartOtpIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _BodockTeacherOtpBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      // BDK-R50-03: a new manager must be allowed to kickstart the OTP session.
      _kickstarted = false;
      _kickstartOtpIfNeeded();
    }
  }

  void _kickstartOtpIfNeeded() {
    final m = widget.manager;
    if (m == null || _kickstarted || m.cloudOtp != null || m.cloudCreatingQr) {
      return;
    }
    _kickstarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (m.cloudOtp == null && !m.cloudCreatingQr) {
        unawaited(m.ensureCloudSessionStarted());
      }
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _copyFeedbackTimer?.cancel();
    super.dispose();
  }

  void _copyOtp(String otp) {
    if (widget.isResizing || otp.contains('-')) return;
    unawaited(_copyOtpToClipboard(otp));
  }

  Future<void> _copyOtpToClipboard(String otp) async {
    try {
      await Clipboard.setData(ClipboardData(text: otp));
    } catch (e) {
      // BDK-R50-03: never claim "복사됨" when the clipboard write failed.
      debugPrint(
        '[Class] copy OTP to clipboard failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    _copyFeedbackTimer?.cancel();
    _copyFeedbackTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final rawOtp = m != null ? (m.cloudOtp ?? '------') : '------';
    final hasLiveOtp = m != null && !rawOtp.contains('-');
    final displayOtp = rawOtp.length == 6
        ? '${rawOtp.substring(0, 3)} ${rawOtp.substring(3)}'
        : rawOtp;
    final remaining = (60 - (widget.now ?? DateTime.now()).second).clamp(1, 60);
    final progress = (remaining / 60.0).clamp(0.02, 1.0);
    final urgentColor =
        remaining <= 10 ? const Color(0xFFF59E0B) : widget.accent;

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final showButtons = bh >= 62 && bw >= 115;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          displayOtp,
                          maxLines: 1,
                          style: TextStyle(
                            color: widget.style.primaryTextColor,
                            fontFamily: 'monospace',
                            fontSize: 34,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2.2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            shadows: widget.style.textShadows,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (bw >= 135) ...[
                    const SizedBox(width: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: urgentColor.withValues(alpha: 0.20),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: urgentColor.withValues(alpha: 0.55),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '$remaining초',
                          style: TextStyle(
                            color: urgentColor,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 4.5,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: Colors.white.withValues(alpha: 0.14)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress,
                      child: Container(color: urgentColor),
                    ),
                  ],
                ),
              ),
            ),
            if (showButtons) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 26,
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: (widget.isResizing || !hasLiveOtp)
                            ? null
                            : () => _copyOtp(rawOtp),
                        child: Container(
                          decoration: BoxDecoration(
                            color: (_copied
                                    ? const Color(0xFF10B981)
                                    : widget.accent)
                                .withValues(alpha: hasLiveOtp ? 0.22 : 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: (_copied
                                      ? const Color(0xFF10B981)
                                      : widget.accent)
                                  .withValues(alpha: 0.6),
                              width: 0.9,
                            ),
                          ),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _copied
                                        ? Icons.check_rounded
                                        : Icons.copy_rounded,
                                    size: 12,
                                    color: _copied
                                        ? const Color(0xFF10B981)
                                        : widget.accent,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _copied ? '복사됨' : 'OTP 복사',
                                    style: TextStyle(
                                      color: widget.style.primaryTextColor,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.isResizing ? null : widget.onOpenCloud,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                              width: 0.9,
                            ),
                          ),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.qr_code_scanner_rounded,
                                    size: 12,
                                    color: widget.style.primaryTextColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'QR 연결',
                                    style: TextStyle(
                                      color: widget.style.primaryTextColor,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Teacher Mode Widget 3: `bodock_teacher_mealcall` (원탭 급식 호출)
class _BodockTeacherMealCallBody extends StatefulWidget {
  const _BodockTeacherMealCallBody({
    required this.manager,
    required this.schedule,
    required this.accent,
    required this.style,
    required this.isResizing,
  });

  final BodockModuleManager? manager;
  final _LiveScheduleSnapshot schedule;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;

  @override
  State<_BodockTeacherMealCallBody> createState() =>
      _BodockTeacherMealCallBodyState();
}

class _BodockTeacherMealCallBodyState
    extends State<_BodockTeacherMealCallBody> {
  static const String _defaultMessage = '급식실로 이동해 주세요!';
  bool _sending = false;
  bool _cancelling = false;
  bool _sentSuccess = false;
  bool _cancelledSuccess = false;
  bool _sendFailed = false;
  bool _hasActiveCall = false;
  String? _lastSentAt;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    super.dispose();
  }

  Future<String> _resolveCallMessage(BodockModuleManager m) async {
    try {
      final saved = await m.syscalls.kvGet('sys-school', 'meal_call_message');
      if (saved is String && saved.trim().isNotEmpty) {
        return saved.trim();
      }
    } catch (e) {
      debugPrint('[Class] resolve meal call message failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return _defaultMessage;
  }

  Future<void> _dispatchMealCall() async {
    if (widget.isResizing || _sending || _cancelling) return;
    setState(() {
      _sending = true;
      _sentSuccess = false;
      _cancelledSuccess = false;
      _sendFailed = false;
    });
    final m = widget.manager;
    var ok = false;
    if (m != null) {
      final schoolCode =
          m.schoolId.trim().isNotEmpty ? m.schoolId.trim() : 'default';
      final grade = m.grade;
      final classNo = m.classNo;
      final targetClass =
          (grade > 0 && classNo > 0) ? '$grade-$classNo' : 'ALL';
      final message = await _resolveCallMessage(m);
      final sender =
          m.teacherName.trim().isNotEmpty ? m.teacherName.trim() : '교사';

      try {
        final res = await m.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': schoolCode,
          'schoolId': schoolCode,
          if (grade > 0) 'grade': grade,
          if (classNo > 0) 'classNum': classNo,
          if (classNo > 0) 'classNo': classNo,
          'targetClass': targetClass,
          'mealMessage': message,
          'message': message,
          'sender': sender,
        });
        ok = res is Map && res['ok'] == true;
      } catch (e) {
        ok = false;
        debugPrint(
          '[Class] dispatch meal call failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }

    if (!mounted) return;
    final now = DateTime.now().toUtc().add(const Duration(hours: 9));
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    setState(() {
      _sending = false;
      _sentSuccess = ok;
      _sendFailed = !ok;
      if (ok) {
        _hasActiveCall = true;
        _lastSentAt = hhmm;
      }
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) {
        setState(() {
          _sentSuccess = false;
          _cancelledSuccess = false;
          _sendFailed = false;
        });
      }
    });
  }

  Future<void> _cancelActiveMealCall() async {
    if (widget.isResizing || _sending || _cancelling) return;
    setState(() {
      _cancelling = true;
      _sentSuccess = false;
      _cancelledSuccess = false;
      _sendFailed = false;
    });
    final m = widget.manager;
    var ok = false;
    if (m != null) {
      final schoolCode =
          m.schoolId.trim().isNotEmpty ? m.schoolId.trim() : 'default';
      final grade = m.grade;
      final classNo = m.classNo;
      final targetClass =
          (grade > 0 && classNo > 0) ? '$grade-$classNo' : 'ALL';
      final sender =
          m.teacherName.trim().isNotEmpty ? m.teacherName.trim() : '교사';

      try {
        final res = await m.syscalls.ipcCall('sys-rtdb', 'cancelMealCall', {
          'schoolCode': schoolCode,
          'schoolId': schoolCode,
          if (grade > 0) 'grade': grade,
          if (classNo > 0) 'classNum': classNo,
          if (classNo > 0) 'classNo': classNo,
          'targetClass': targetClass,
          'sender': sender,
        });
        ok = res is Map && res['ok'] == true;
      } catch (e) {
        ok = false;
        debugPrint(
          '[Class] cancel meal call failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _cancelling = false;
      _cancelledSuccess = ok;
      _sendFailed = !ok;
      _hasActiveCall = false;
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) {
        setState(() {
          _sentSuccess = false;
          _cancelledSuccess = false;
          _sendFailed = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final school = widget.schedule.schoolName.isNotEmpty
        ? widget.schedule.schoolName
        : '우리 학교';
    final target = widget.schedule.classBadge.isNotEmpty
        ? widget.schedule.classBadge
        : '전체 학급';
    const emerald = Color(0xFF10B981);
    const errorRed = Color(0xFFEF4444);
    final btnColor = _sentSuccess
        ? emerald
        : (_sendFailed ? errorRed : widget.accent);

    return LayoutBuilder(
      builder: (context, c) {
        final bh = c.maxHeight;
        final bw = c.maxWidth;
        final sideBySide = bw >= 180 && bh < 96;

        final callButton = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.isResizing ? null : () => unawaited(_dispatchMealCall()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  btnColor,
                  btnColor.withValues(alpha: 0.78),
                ],
              ),
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: btnColor.withValues(alpha: 0.35),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_sending)
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    else
                      Icon(
                        _sentSuccess
                            ? Icons.check_circle_rounded
                            : (_sendFailed
                                ? Icons.error_outline_rounded
                                : Icons.campaign_rounded),
                        size: 16,
                        color: Colors.white,
                      ),
                    const SizedBox(width: 5),
                    Text(
                      _sentSuccess
                          ? '호출 완료!'
                          : (_cancelledSuccess
                              ? '호출 취소됨'
                              : (_sendFailed ? '전송 실패' : '급식 호출')),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        final cancelButton = GestureDetector(
          key: const Key('bodock_teacher_mealcall_widget_cancel_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.isResizing
              ? null
              : () => unawaited(_cancelActiveMealCall()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: errorRed.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: errorRed.withValues(alpha: 0.65)),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_cancelling)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: errorRed,
                        ),
                      )
                    else
                      const Icon(
                        Icons.undo_rounded,
                        size: 14,
                        color: errorRed,
                      ),
                    const SizedBox(width: 4),
                    const Text(
                      '취소',
                      style: TextStyle(
                        color: errorRed,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        if (bh < 52) {
          return callButton;
        }

        if (sideBySide) {
          return Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      target,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.style.primaryTextColor,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                        shadows: widget.style.textShadows,
                      ),
                    ),
                    Text(
                      _lastSentAt != null
                          ? '$school · $_lastSentAt ${_hasActiveCall ? '전송' : '취소'}'
                          : school,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.style.secondaryTextColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (_hasActiveCall) ...[
                SizedBox(
                  width: bw >= 250 ? 62 : 48,
                  height: 38,
                  child: cancelButton,
                ),
                const SizedBox(width: 6),
              ],
              SizedBox(width: bw >= 250 ? 104 : 88, height: 38, child: callButton),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  _lastSentAt != null
                      ? '$school · $target ($_lastSentAt)'
                      : '$school · $target',
                  maxLines: 1,
                  style: TextStyle(
                    color: widget.style.secondaryTextColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    shadows: widget.style.textShadows,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: bh >= 90 ? 38 : 32,
              child: _hasActiveCall
                  ? Row(
                      children: [
                        Expanded(child: callButton),
                        const SizedBox(width: 6),
                        SizedBox(width: bw >= 145 ? 60 : 46, child: cancelButton),
                      ],
                    )
                  : callButton,
            ),
          ],
        );
      },
    );
  }
}

/// Teacher Mode Widget 4: `bodock_teacher_msg` (원탭 교실 쪽지)
class _BodockTeacherMsgBody extends StatefulWidget {
  const _BodockTeacherMsgBody({
    required this.manager,
    required this.schedule,
    required this.accent,
    required this.style,
    required this.isResizing,
  });

  final BodockModuleManager? manager;
  final _LiveScheduleSnapshot schedule;
  final Color accent;
  final WallpaperAdaptiveStyle style;
  final bool isResizing;

  @override
  State<_BodockTeacherMsgBody> createState() => _BodockTeacherMsgBodyState();
}

class _BodockTeacherMsgBodyState extends State<_BodockTeacherMsgBody> {
  static const List<(String, IconData)> _phrases = [
    ('교무실로 오세요', Icons.meeting_room_rounded),
    ('조례/종례 준비', Icons.notifications_active_rounded),
    ('급식실 이동', Icons.restaurant_rounded),
  ];

  int? _sentIndex;
  int? _failedIndex;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    super.dispose();
  }

  Future<void> _sendQuickPhrase(int index) async {
    if (widget.isResizing) return;
    final phrase = _phrases[index].$1;
    final m = widget.manager;
    var ok = false;
    if (m != null) {
      final schoolCode =
          m.schoolId.trim().isNotEmpty ? m.schoolId.trim() : 'default';
      final grade = m.grade;
      final classNo = m.classNo;
      final targetClass =
          (grade > 0 && classNo > 0) ? '$grade-$classNo' : 'ALL';
      final sender =
          m.teacherName.trim().isNotEmpty ? m.teacherName.trim() : '교사';

      try {
        final res = await m.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
          'schoolCode': schoolCode,
          'targetClass': targetClass,
          'message': phrase,
          'sender': sender,
          'priority': 'normal',
        });
        ok = res is Map && res['ok'] == true;
      } catch (e) {
        ok = false;
        debugPrint(
          '[Class] send quick phrase failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      if (ok) {
        _sentIndex = index;
        _failedIndex = null;
      } else {
        _failedIndex = index;
        _sentIndex = null;
      }
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 2000), () {
      if (mounted) {
        setState(() {
          _sentIndex = null;
          _failedIndex = null;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final bw = c.maxWidth;
        final bh = c.maxHeight;
        final horizontal = bw >= 220 && bh < 105;

        if (horizontal) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _phrases.length; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                Expanded(child: _buildPhraseButton(i, compact: true)),
              ],
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _phrases.length; i++) ...[
              if (i > 0) SizedBox(height: bh < 84 ? 3 : 5),
              Expanded(child: _buildPhraseButton(i, compact: bh < 84)),
            ],
          ],
        );
      },
    );
  }

  Widget _buildPhraseButton(int index, {required bool compact}) {
    final isSent = _sentIndex == index;
    final isFailed = _failedIndex == index;
    const emerald = Color(0xFF10B981);
    const errorAmber = Color(0xFFF59E0B);
    final color = isSent ? emerald : (isFailed ? errorAmber : widget.accent);
    final phrase = _phrases[index];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.isResizing ? null : () => unawaited(_sendQuickPhrase(index)),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 9,
          vertical: 2,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: (isSent || isFailed) ? 0.28 : 0.16),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: color.withValues(alpha: (isSent || isFailed) ? 0.85 : 0.45),
            width: 0.9,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isSent
                    ? Icons.check_rounded
                    : (isFailed ? Icons.error_outline_rounded : phrase.$2),
                size: compact ? 12 : 14,
                color: color,
              ),
              const SizedBox(width: 5),
              Text(
                isSent ? '전송됨!' : (isFailed ? '전송 실패' : phrase.$1),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.style.primaryTextColor,
                  fontSize: compact ? 10.5 : 11.5,
                  fontWeight: FontWeight.w800,
                  shadows: widget.style.textShadows,
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Icon(
                  Icons.send_rounded,
                  size: 11,
                  color: color.withValues(alpha: 0.85),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Reads [BodockSpecialRoomService.loadSettings] and displays a crisp
/// `[특별실 · <방이름>]` pill when Special Classroom mode is active.
class _SpecialRoomModePill extends StatefulWidget {
  const _SpecialRoomModePill({
    required this.compact,
    required this.style,
  });

  final bool compact;
  final WallpaperAdaptiveStyle style;

  @override
  State<_SpecialRoomModePill> createState() => _SpecialRoomModePillState();
}

class _SpecialRoomModePillState extends State<_SpecialRoomModePill> {
  ({BodockSpecialRoomType type, String roomName, String teacherAbbr})?
      _settings;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final loaded = await BodockSpecialRoomService.loadSettings();
      if (!mounted) return;
      setState(() => _settings = loaded);
    } catch (e) {
      debugPrint(
        '[Class] special room pill settings load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    if (s == null || s.type == BodockSpecialRoomType.regularClassroom) {
      return const SizedBox.shrink();
    }
    final roomLabel =
        s.roomName.trim().isNotEmpty ? s.roomName.trim() : s.type.label;
    const pillColor = Color(0xFFF59E0B);

    return Padding(
      padding: EdgeInsets.only(left: widget.compact ? 4 : 6),
      child: Container(
        key: const Key('bodock_current_class_special_room_pill'),
        padding: EdgeInsets.symmetric(
          horizontal: widget.compact ? 6 : 8,
          vertical: widget.compact ? 1.5 : 2.5,
        ),
        decoration: BoxDecoration(
          color: pillColor.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: pillColor.withValues(alpha: 0.52),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.meeting_room_rounded,
              size: widget.compact ? 10 : 12,
              color: pillColor,
            ),
            const SizedBox(width: 3),
            Text(
              '특별실 · $roomLabel',
              maxLines: 1,
              style: TextStyle(
                color: pillColor,
                fontSize: widget.compact ? 9.5 : 11.5,
                fontWeight: FontWeight.w800,
                shadows: widget.style.textShadows,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
