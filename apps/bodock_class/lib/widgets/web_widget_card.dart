import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';

/// Authentic Android 15 Material You AOSP widget placeholder shapes with
/// AOSP AppWidgetResizeFrame (res/layout/app_widget_resize_frame.xml).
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

  @override
  Widget build(BuildContext context) {
    final kind = _resolveKind();
    final time = now ?? DateTime.now();

    return RepaintBoundary(
      child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: onSecondaryTap,
            onTap: isResizing ? onExitResize : onOpen,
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
          ),
        ],
      ),
    );
  }

  Widget _buildShape(
    _WidgetShapeKind kind,
    BoxConstraints constraints,
    DateTime time,
  ) {
    final wk = item.widgetKind;
    if (wk != null && wk.startsWith('bodock_')) {
      return _buildBodockWidget(wk, constraints, time);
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
        return _buildSearchWidget();
      case _WidgetShapeKind.quickNote:
        return _buildQuickNote(constraints);
      case _WidgetShapeKind.generic:
        return _buildGenericMaterialWidget(constraints);
    }
  }


  Widget _buildBodockWidget(
    String kind,
    BoxConstraints constraints,
    DateTime time,
  ) {
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final ss = time.second.toString().padLeft(2, '0');
    final remainMin = (50 - time.minute).clamp(1, 50);
    final elapsedFraction = ((50 - remainMin) / 50.0).clamp(0.08, 1.0);
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final weekday = weekdays[(time.weekday - 1).clamp(0, 6)];
    final dateStr =
        '${time.year}.${time.month.toString().padLeft(2, '0')}.${time.day.toString().padLeft(2, '0')} ($weekday)';

    Color accent = const Color(0xFF00F5D4);
    IconData badgeIcon = Icons.widgets_rounded;
    String title = item.title;

    switch (kind) {
      case 'bodock_big_clock':
        accent = const Color(0xFF00F5D4);
        badgeIcon = Icons.schedule_rounded;
        title = '큰 시계 · 남은 수업';
        break;
      case 'bodock_remaining_time':
        accent = const Color(0xFF34D399);
        badgeIcon = Icons.timer_rounded;
        title = '남은 시간';
        break;
      case 'bodock_daily_timetable':
        accent = const Color(0xFF00F5D4);
        badgeIcon = Icons.view_agenda_rounded;
        title = '일간 시간표';
        break;
      case 'bodock_current_class':
        accent = const Color(0xFFA78BFA);
        badgeIcon = Icons.play_circle_outline_rounded;
        title = '지금 수업';
        break;
      case 'bodock_meal_today':
        accent = const Color(0xFFFBBF24);
        badgeIcon = Icons.restaurant_rounded;
        title = '오늘 급식';
        break;
      case 'bodock_meal_tomorrow':
        accent = const Color(0xFFFB923C);
        badgeIcon = Icons.restaurant_menu_rounded;
        title = '내일 급식';
        break;
      case 'bodock_cloud_storage':
        accent = const Color(0xFF38BDF8);
        badgeIcon = Icons.cloud_queue_rounded;
        title = 'Cloud 저장소';
        break;
    }

    final maxH = constraints.maxHeight;
    final maxW = constraints.maxWidth;
    final veryCompact = maxH < 76 || maxW < 96;
    final compact = maxH < 116 || maxW < 136;
    final spacious = maxH >= 142 && maxW >= 164;
    final radius = veryCompact ? 14.0 : 22.0;
    final pad = veryCompact ? 7.0 : (compact ? 10.0 : 14.0);

    final isBoardestTimetable = kind == 'bodock_daily_timetable';
    final topTint = isBoardestTimetable
        ? const Color(0xFF0B221D)
        : Color.lerp(const Color(0xFF0F172A), accent, 0.14)!;
    final bottomBase = isBoardestTimetable
        ? const Color(0xFF081714)
        : const Color(0xFF090D16);

    Widget body;
    switch (kind) {
      case 'bodock_big_clock':
        body = _buildBodockBigClockBody(
          clockText: veryCompact ? '$hh:$mm' : '$hh:$mm:$ss',
          dateStr: dateStr,
          remainMin: remainMin,
          progress: elapsedFraction,
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_remaining_time':
        body = _buildBodockRemainingTimeBody(
          remainMin: remainMin,
          progress: elapsedFraction,
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_daily_timetable':
        body = _buildBodockTimetableBody(
          accent: accent,
          progress: elapsedFraction,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_current_class':
        body = _buildBodockCurrentClassBody(
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          maxH: maxH,
          maxW: maxW,
        );
        break;
      case 'bodock_meal_today':
        body = _buildBodockMealBody(
          items: const ['현미밥', '쇠고기미역국', '돈육김치볶음', '계란말이'],
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          spacious: spacious,
          maxH: maxH,
        );
        break;
      case 'bodock_meal_tomorrow':
        body = _buildBodockMealBody(
          items: const ['잡곡밥', '된장찌개', '치즈돈까스', '그린샐러드'],
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          spacious: spacious,
          maxH: maxH,
        );
        break;
      case 'bodock_cloud_storage':
        body = _buildBodockCloudBody(
          accent: accent,
          veryCompact: veryCompact,
          compact: compact,
          spacious: spacious,
          maxH: maxH,
        );
        break;
      default:
        body = Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        );
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topTint, bottomBase],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: accent.withValues(alpha: 0.30),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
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
                    accent.withValues(alpha: 0.15),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Builder(
            builder: (ctx) {
              final largeScale = (maxH > 190 &&
                      maxW > 240 &&
                      kind != 'bodock_big_clock' &&
                      kind != 'bodock_remaining_time' &&
                      kind != 'bodock_daily_timetable' &&
                      kind != 'bodock_current_class')
                  ? math.min(maxW / 260.0, maxH / 200.0).clamp(1.0, 1.85)
                  : 1.0;
              final scaledPad = (pad * (maxH > 220 ? 1.35 : 1.0)).clamp(7.0, 24.0);
              return MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: TextScaler.linear(largeScale),
                ),
                child: Padding(
                  padding: EdgeInsets.all(scaledPad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                _buildBodockCategoryPill(
                  icon: badgeIcon,
                  label: title,
                  accent: accent,
                  veryCompact: veryCompact,
                  compact: compact,
                ),
                SizedBox(height: veryCompact ? 3 : (compact ? 5 : 8)),
                      Expanded(child: body),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBodockCategoryPill({
    required IconData icon,
    required String label,
    required Color accent,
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
          horizontal: veryCompact ? 5 : (compact ? 7 : 8),
          vertical: veryCompact ? 2 : 3,
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: accent.withValues(alpha: 0.30),
            width: 0.8,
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
                fontWeight: FontWeight.w700,
                letterSpacing: 0.1,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBodockBigClockBody({
    required String clockText,
    required String dateStr,
    required int remainMin,
    required double progress,
    required Color accent,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final showDate = maxH >= 104 && maxW >= 116;
    final showRemainLabel = maxH >= 88 && maxW >= 104;
    final showProgressBar = maxH >= 64;
    final barHeight = veryCompact ? 3.5 : (compact ? 5.0 : (maxH * 0.036).clamp(5.0, 10.0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    clockText,
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: veryCompact
                          ? 20
                          : (compact ? 28 : (maxH * 0.34).clamp(38.0, 112.0)),
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                      height: 1.0,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (showDate) ...[
                SizedBox(height: compact ? 2 : 4),
                Flexible(
                  flex: 1,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      dateStr,
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize:
                            compact ? 10.5 : (maxH * 0.08).clamp(12.0, 22.0),
                        fontWeight: FontWeight.w500,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showRemainLabel || showProgressBar)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showRemainLabel) ...[
                Row(
                  children: [
                    Icon(
                      Icons.timer_rounded,
                      size: compact ? 11 : (maxH * 0.075).clamp(12.0, 18.0),
                      color: accent,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          compact
                              ? '$remainMin분 남음'
                              : '수업 종료까지 $remainMin분 남음',
                          maxLines: 1,
                          style: TextStyle(
                            color: accent,
                            fontSize: compact
                                ? 10.5
                                : (maxH * 0.078).clamp(12.0, 20.0),
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 3 : 5),
              ],
              if (showProgressBar)
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: SizedBox(
                    height: barHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(color: Colors.white.withValues(alpha: 0.12)),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress,
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Color(0xFF00F5D4),
                                  Color(0xFF34D399),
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
      ],
    );
  }

  Widget _buildBodockRemainingTimeBody({
    required int remainMin,
    required double progress,
    required Color accent,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final showBar = maxH >= 68;
    final showSub = maxH >= 112 && maxW >= 126;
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
              veryCompact ? '$remainMin분' : '종료까지 $remainMin분',
              maxLines: 1,
              style: TextStyle(
                color: Colors.white,
                fontSize: veryCompact ? 15 : (compact ? 18 : (maxH * 0.20).clamp(22.0, 48.0)),
                fontWeight: FontWeight.w800,
                height: 1.1,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        if (showBar) ...[
          SizedBox(height: veryCompact ? 4 : 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: veryCompact ? 4 : 6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: Colors.white.withValues(alpha: 0.10)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [accent, const Color(0xFF00F5D4)],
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
          const SizedBox(height: 5),
          Flexible(
            flex: 1,
            child: Text(
              '다음 쉬는시간 대기 중',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.62),
                fontSize: 11,
                height: 1.15,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBodockTimetableBody({
    required Color accent,
    required double progress,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    const allPeriods = [
      ('1', '국어', false),
      ('2', '수학', true),
      ('3', '영어', false),
      ('4', '정보', false),
      ('5', '과학', false),
      ('6', '체육', false),
      ('7', '창체', false),
    ];

    final visibleCount = maxH >= 236
        ? 7
        : (maxH >= 184 ? 6 : (maxH >= 134 ? 4 : (maxH >= 92 ? 3 : 2)));
    final visibleRows = allPeriods.take(visibleCount).toList();
    final showBottomBar = maxH >= 72;
    final rowGap = veryCompact ? 2.0 : (compact ? 3.0 : 4.0);
    final showPeriodSuffix = maxW >= 120 && !veryCompact;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              for (var i = 0; i < visibleRows.length; i++) ...[
                if (i > 0) SizedBox(height: rowGap),
                Expanded(
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: veryCompact ? 4 : (compact ? 6 : 8),
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: visibleRows[i].$3
                          ? const Color(0xFF004D40)
                          : const Color(0xFF0D2420),
                      borderRadius: BorderRadius.circular(veryCompact ? 5 : 8),
                      border: Border.all(
                        color: visibleRows[i].$3
                            ? const Color(0xFF00F5D4)
                            : const Color(0xFF00F5D4).withValues(alpha: 0.14),
                        width: visibleRows[i].$3 ? 1.1 : 0.6,
                      ),
                      boxShadow: visibleRows[i].$3
                          ? [
                              BoxShadow(
                                color: const Color(0xFF00F5D4)
                                    .withValues(alpha: 0.30),
                                blurRadius: 8,
                                spreadRadius: 0,
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            showPeriodSuffix
                                ? '${visibleRows[i].$1}교시'
                                : visibleRows[i].$1,
                            style: TextStyle(
                              color: visibleRows[i].$3
                                  ? const Color(0xFF00F5D4)
                                  : const Color(0xFF00F5D4)
                                      .withValues(alpha: 0.62),
                              fontSize: veryCompact
                                  ? 8.5
                                  : (compact ? 10.0 : 12.0),
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(width: veryCompact ? 4 : 7),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                visibleRows[i].$2,
                                maxLines: 1,
                                style: TextStyle(
                                  color: visibleRows[i].$3
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.86),
                                  fontSize: veryCompact
                                      ? 9.5
                                      : (compact ? 11.5 : 14.0),
                                  fontWeight: visibleRows[i].$3
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (visibleRows[i].$3 && maxW >= 80)
                          Container(
                            width: veryCompact ? 4 : 6,
                            height: veryCompact ? 4 : 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFF00F5D4),
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showBottomBar) ...[
          SizedBox(height: veryCompact ? 3 : 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: veryCompact ? 3 : 4.5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: const Color(0xFF004D40).withValues(alpha: 0.55)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [accent, const Color(0xFF34D399)],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBodockCurrentClassBody({
    required Color accent,
    required bool veryCompact,
    required bool compact,
    required double maxH,
    required double maxW,
  }) {
    final showCover = maxW >= 78;
    final showPeriodBadge = maxH >= 74;
    final showSubStatus = maxH >= 110 && maxW >= 148;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showCover) ...[
          LayoutBuilder(
            builder: (context, coverConstraints) {
              final availH = coverConstraints.maxHeight.isFinite
                  ? coverConstraints.maxHeight
                  : (maxH * 0.58);
              final maxCoverW = (maxW * 0.34).clamp(18.0, 120.0);
              final coverH = math.min(availH, maxCoverW * 1.45).clamp(22.0, 180.0);
              return SizedBox(
                height: coverH,
                child: AspectRatio(
                  aspectRatio: 1 / 1.45,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF4338CA),
                          Color(0xFF1E1B4B),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(veryCompact ? 5 : 9),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.55),
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Left textbook spine stripe
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: veryCompact ? 3 : 5,
                          child: Container(
                            color: accent.withValues(alpha: 0.65),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            veryCompact ? 4 : 7,
                            veryCompact ? 3 : 6,
                            veryCompact ? 2 : 4,
                            veryCompact ? 3 : 6,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.calculate_rounded,
                                  color: Colors.white,
                                  size: veryCompact ? 14 : 22,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '교과서',
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.90),
                                    fontSize: veryCompact ? 7.5 : 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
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
              );
            },
          ),
          SizedBox(width: veryCompact ? 6 : (compact ? 9 : 14)),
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
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 6 : 8,
                        vertical: compact ? 1.5 : 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00F5D4).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: const Color(0xFF00F5D4).withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: const BoxDecoration(
                              color: Color(0xFF00F5D4),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            compact ? '2교시 · 수업 중' : '2교시 · 진행 중',
                            maxLines: 1,
                            style: TextStyle(
                              color: const Color(0xFF00F5D4),
                              fontSize: compact ? 9.5 : 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: compact ? 2 : 5),
              ],
              Expanded(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '수학',
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: veryCompact
                            ? 18
                            : (compact ? 26 : (maxH * 0.34).clamp(32.0, 88.0)),
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                        height: 1.05,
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
                      '담당: 이교사 · 다음: 3교시 영어',
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.68),
                        fontSize: (maxH * 0.075).clamp(11.0, 18.0),
                        fontWeight: FontWeight.w500,
                        height: 1.15,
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
  }

  Widget _buildBodockMealBody({
    required List<String> items,
    required Color accent,
    required bool veryCompact,
    required bool compact,
    required bool spacious,
    required double maxH,
  }) {
    if (!spacious) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              '${items[0]} · ${items[1]}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: veryCompact ? 10.5 : (compact ? 12 : 13.5),
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ),
          if (maxH >= 90 && items.length >= 4) ...[
            const SizedBox(height: 3),
            Flexible(
              child: Text(
                '${items[2]} · ${items[3]}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: compact ? 10.5 : 12,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ],
      );
    }

    final visibleItems = maxH >= 184 ? items : items.take(3).toList();
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < visibleItems.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          Flexible(
            child: Row(
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: i == 0 ? 0.95 : 0.55),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    visibleItems[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: i == 0
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.84),
                      fontSize: 12,
                      fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBodockCloudBody({
    required Color accent,
    required bool veryCompact,
    required bool compact,
    required bool spacious,
    required double maxH,
  }) {
    if (!spacious) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              'bst-save · bst-pen',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: veryCompact ? 10.5 : (compact ? 12 : 13.5),
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ),
          if (maxH >= 90) ...[
            const SizedBox(height: 3),
            Flexible(
              child: Text(
                'TBP 스마트 교과서',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: compact ? 10.5 : 12,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ],
      );
    }

    const entries = [
      (Icons.folder_outlined, 'bst-save', '수업 저장소'),
      (Icons.draw_outlined, 'bst-pen', '판서 노트'),
      (Icons.menu_book_outlined, 'TBP 교과서', '스마트 교재'),
    ];
    final visible = maxH >= 170 ? entries : entries.take(2).toList();
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < visible.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(visible[i].$1, size: 13, color: accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      visible[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    visible[i].$3,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.52),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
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
    // Inset cleanly so the scalloped clock face never clips or touches
    // the 4 circular handles of AppWidgetResizeFrame.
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
        horizontal: 20 * s,
        vertical: (compact ? 8 : 14) * s,
      ),
      child: Row(
        children: [
          FittedBox(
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
          SizedBox(width: 14 * s),
          Expanded(
            child: Column(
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
                    'Local time',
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
        ],
      ),
    );
  }

  Widget _buildWeatherCompact(BoxConstraints constraints, DateTime time) {
    final s = settings.displayScale;
    final compact = constraints.maxHeight < 90 * s;
    final dateStr = _formatShortDate(time);

    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(const Color(0xFF4285F4), 0.16),
        borderRadius:
            BorderRadius.circular(AospThemeTokens.widgetCornerRadius * s),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: 18 * s,
        vertical: (compact ? 8 : 14) * s,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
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
                  'Mostly sunny',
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
          Row(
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
        ],
      ),
    );
  }

  Widget _buildWeatherForecast(BoxConstraints constraints, DateTime time) {
    final veryCompact = constraints.maxHeight < 120;
    if (veryCompact) {
      return _buildWeatherCompact(constraints, time);
    }

    const hours = [
      ('Now', Icons.wb_sunny_rounded, '21°'),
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
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Mostly sunny',
                    style: TextStyle(
                      color: settings.onSurface,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    'H:24°  L:14°',
                    style: TextStyle(
                      color: settings.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final slot in hours)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      slot.$1,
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
                      style: TextStyle(
                        color: settings.onSurface,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarAgenda(BoxConstraints constraints, DateTime time) {
    final compact = constraints.maxHeight < 120;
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
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '$monthName ${time.day}',
                style: TextStyle(
                  color: settings.primaryColor,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Icon(
                Icons.calendar_today_rounded,
                size: 16,
                color: settings.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 10),
          _agendaRow(
            color: settings.primaryColor,
            title: 'Team sync',
            timeLabel: '10:00 AM',
          ),
          if (!compact) ...[
            const SizedBox(height: 8),
            _agendaRow(
              color: const Color(0xFF34A853),
              title: 'Design review',
              timeLabel: '2:30 PM',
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
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: settings.surfaceContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 20,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: settings.onSurface,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            timeLabel,
            style: TextStyle(
              color: settings.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchWidget() {
    return Center(
      child: Container(
        height: AospThemeTokens.qsbBarHeight,
        decoration: BoxDecoration(
          color: settings.surfaceContainerHigh.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(24),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              color: settings.primaryColor,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Search',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: settings.onSurfaceVariant,
                  fontSize: 15,
                ),
              ),
            ),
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
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.edit_note_rounded, size: 18, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: settings.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _placeholderLine(0.88, accent),
          if (!compact) ...[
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
    final compact = constraints.maxHeight < 92;
    return Container(
      decoration: BoxDecoration(
        color: _tonalSurface(item.accentColor, 0.16),
        borderRadius: BorderRadius.circular(AospThemeTokens.widgetCornerRadius),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: 18,
        vertical: compact ? 8 : 14,
      ),
      child: Row(
        children: [
          Container(
            width: compact ? 32 : 40,
            height: compact ? 32 : 40,
            decoration: BoxDecoration(
              color: item.accentColor.withValues(alpha: 0.22),
              shape: BoxShape.circle,
            ),
            child: Icon(
              item.resolvedIcon,
              color: item.accentColor,
              size: compact ? 18 : 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: settings.onSurface,
                fontSize: 15,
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

    // Material You 12-lobe scalloped clock face silhouette (inset slightly for clean edges)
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

    // Subtle 12/3/6/9 cardinal hour pips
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

    // Material You rounded-pill hour hand (short, bold)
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

    // Material You rounded-pill minute hand (longer, contrasting primary)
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

    // Crisp center pivot dot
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

/// Exact AOSP AppWidgetResizeFrame (res/layout/app_widget_resize_frame.xml):
/// 2dp rounded workspaceAccentColor stroke + 4 circular edge handles supporting
/// both drag-snapping (0.66 cell threshold) and tap step-resizing.
class _AospResizeFrameOverlay extends StatefulWidget {
  const _AospResizeFrameOverlay({
    required this.settings,
    required this.cellWidth,
    required this.cellHeight,
    required this.onResizeDelta,
  });

  final LauncherVisualSettings settings;
  final double cellWidth;
  final double cellHeight;
  final void Function(int deltaX, int deltaY) onResizeDelta;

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
      final threshold = widget.cellWidth * 0.66;
      if (_accumX.abs() >= threshold) {
        final step = _accumX > 0 ? 1 : -1;
        _accumX = 0;
        widget.onResizeDelta(step, 0);
      }
    } else {
      _accumY += delta.dy * sign;
      final threshold = widget.cellHeight * 0.66;
      if (_accumY.abs() >= threshold) {
        final step = _accumY > 0 ? 1 : -1;
        _accumY = 0;
        widget.onResizeDelta(0, step);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Workspace sits over the tonal wallpaper, so workspaceAccentLight (#D3E3FD)
    // stays crisp in both dark and light themes; add a subtle primary ring on handles.
    const accent = AospThemeTokens.workspaceAccentLight;
    final handleRing = widget.settings.isDarkSurface
        ? AospThemeTokens.systemPrimaryContainerDark
        : AospThemeTokens.systemPrimaryLight;
    final s = widget.settings.displayScale;

    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  AospThemeTokens.widgetCornerRadius * s,
                ),
                border: Border.all(color: accent, width: 2 * s),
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
                ringColor: handleRing,
                scale: s,
                onTap: () => widget.onResizeDelta(1, 0),
                onDragUpdate: (d) =>
                    _handleDrag(d, horizontal: true, sign: 1),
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
                ringColor: handleRing,
                scale: s,
                onTap: () => widget.onResizeDelta(-1, 0),
                onDragUpdate: (d) =>
                    _handleDrag(d, horizontal: true, sign: -1),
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
                ringColor: handleRing,
                scale: s,
                onTap: () => widget.onResizeDelta(0, 1),
                onDragUpdate: (d) =>
                    _handleDrag(d, horizontal: false, sign: 1),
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
                ringColor: handleRing,
                scale: s,
                onTap: () => widget.onResizeDelta(0, -1),
                onDragUpdate: (d) =>
                    _handleDrag(d, horizontal: false, sign: -1),
                onDragEnd: () => _accumY = 0,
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: (details) => onDragUpdate(details.delta),
      onPanEnd: (_) => onDragEnd(),
      child: SizedBox(
        width: 32 * scale,
        height: 32 * scale,
        child: Center(
          child: Container(
            width: 16 * scale,
            height: 16 * scale,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: ringColor, width: 1.5 * scale),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
