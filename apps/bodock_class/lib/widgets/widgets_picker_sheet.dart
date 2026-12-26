import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'web_widget_card.dart';

typedef AddWebWidgetCallback = void Function({
  required String title,
  required String url,
  required int spanX,
  required int spanY,
  required int colorValue,
});

typedef StartDragWidgetToHomeCallback = void Function({
  required String title,
  required String url,
  required int spanX,
  required int spanY,
  required int colorValue,
  required Offset globalPosition,
});

class _AospWidgetTemplate {
  const _AospWidgetTemplate({
    required this.id,
    required this.title,
    required this.url,
    required this.spanX,
    required this.spanY,
    this.minSpanX = 2,
    this.minSpanY = 2,
    required this.colorValue,
    required this.description,
  });

  final String id;
  final String title;
  final String url;
  final int spanX;
  final int spanY;
  final int minSpanX;
  final int minSpanY;
  final int colorValue;
  final String description;

  String get spanBadge => '$spanX × $spanY';

  LauncherItem toPreviewItem() {
    return LauncherItem(
      id: id.hashCode,
      title: title,
      itemType: AospFavorites.itemTypeCustomAppWidget,
      spanX: spanX,
      spanY: spanY,
      minSpanX: minSpanX,
      minSpanY: minSpanY,
      url: url,
      colorValue: colorValue,
    );
  }
}

class _AospWidgetAppGroup {
  const _AospWidgetAppGroup({
    required this.id,
    required this.appTitle,
    required this.icon,
    required this.accentColor,
    required this.widgets,
    this.moduleId,
  });

  final String id;
  final String appTitle;
  final IconData icon;
  final Color accentColor;
  final List<_AospWidgetTemplate> widgets;
  final String? moduleId;
}

/// Authentic AOSP `WidgetsFullSheet` (`res/layout/widgets_full_sheet.xml`,
/// `widgets_bottom_sheet.xml`, `widget_cell.xml`) with Bodock live school
/// widgets and optional Android System AppWidget picker section.
class WidgetsPickerSheet extends StatefulWidget {
  const WidgetsPickerSheet({
    super.key,
    required this.settings,
    required this.onAddWidget,
    this.onStartDragWidgetToHome,
    this.onClose,
    this.isTwoPaneLayout,
    this.onLoadAndroidWidgets,
    this.onPickAndroidWidget,
    this.bodockManager,
  });

  final LauncherVisualSettings settings;
  final AddWebWidgetCallback onAddWidget;
  final StartDragWidgetToHomeCallback? onStartDragWidgetToHome;
  final VoidCallback? onClose;
  final bool? isTwoPaneLayout;
  final Future<List<Map<String, dynamic>>> Function()? onLoadAndroidWidgets;
  final Future<void> Function(Map<String, dynamic> info)? onPickAndroidWidget;
  final BodockModuleManager? bodockManager;

  @override
  State<WidgetsPickerSheet> createState() => _WidgetsPickerSheetState();
}

class _WidgetsPickerSheetState extends State<WidgetsPickerSheet> {
  static const String _androidGroupId = 'android_system_widgets';

  static const List<_AospWidgetAppGroup> _groups = [
    _AospWidgetAppGroup(
      id: 'bodock_timetable',
      moduleId: 'mod-timetable',
      appTitle: 'TimetableDock',
      icon: Icons.calendar_view_week_rounded,
      accentColor: Color(0xFF818CF8),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_daily_timetable',
          title: 'TimetableDock · 일간 시간표',
          url: 'widget://bodock_daily_timetable',
          spanX: 4,
          spanY: 5,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF818CF8,
          description: 'Bodock 세로형 1~7교시 시간표 · 현재 교시 코발트 하이라이트',
        ),
        _AospWidgetTemplate(
          id: 'bodock_current_class',
          title: 'TimetableDock · 지금 수업',
          url: 'widget://bodock_current_class',
          spanX: 5,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF3B82F6,
          description: '교과서 표지(FilesDock/CloudDock 바로 열기) · 초대형 과목명',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_clock',
      moduleId: 'mod-clock',
      appTitle: 'ClockDock',
      icon: Icons.schedule_rounded,
      accentColor: Color(0xFF22D3EE),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_big_clock',
          title: 'ClockDock · 큰 시계',
          url: 'widget://bodock_big_clock',
          spanX: 6,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF22D3EE,
          description: 'Bodock 초대형 디지털 시계 · 날짜 · 남은 수업 카운트다운 & 진행률 바',
        ),
        _AospWidgetTemplate(
          id: 'bodock_remaining_time',
          title: 'ClockDock · 남은 시간',
          url: 'widget://bodock_remaining_time',
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF38BDF8,
          description: '현재 교시/쉬는시간 실시간 카운트다운 게이지',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_meal',
      moduleId: 'mod-meal',
      appTitle: 'EatDock',
      icon: Icons.restaurant_rounded,
      accentColor: Color(0xFFF59E0B),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_meal_today',
          title: 'EatDock · 오늘 급식',
          url: 'widget://bodock_meal_today',
          spanX: 4,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFFF59E0B,
          description: 'NEIS 오늘 급식 메뉴 · 알레르기 · 칼로리 표시',
        ),
        _AospWidgetTemplate(
          id: 'bodock_meal_tomorrow',
          title: 'EatDock · 내일 급식',
          url: 'widget://bodock_meal_tomorrow',
          spanX: 4,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFFEA580C,
          description: 'NEIS 내일 급식 미리보기',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_pendock',
      moduleId: 'mod-pendock',
      appTitle: 'PenDock',
      icon: Icons.draw_rounded,
      accentColor: Color(0xFF10B981),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_pendock_shortcut',
          title: 'PenDock · 칠판 판서',
          url: 'widget://bodock_pendock_shortcut',
          spanX: 3,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF10B981,
          description: '멀티페이지(01/01) · 1·2·4분할 판서 바로 열기',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_cloud',
      moduleId: 'mod-cloud',
      appTitle: 'CloudDock',
      icon: Icons.cloud_done_rounded,
      accentColor: Color(0xFF38BDF8),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_cloud_storage',
          title: 'CloudDock · 라이브 QR & Drive',
          url: 'widget://bodock_cloud_storage',
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF38BDF8,
          description: '실시간 QR/OTP 연결 · 연결 후 Google Drive 폴더 전환 & 원탭 파일 열기',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_random',
      moduleId: 'mod-randomdock',
      appTitle: 'RandomDock',
      icon: Icons.casino_rounded,
      accentColor: Color(0xFFA855F7),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_random_picker',
          title: 'RandomDock · 발표자 & 주사위',
          url: 'widget://bodock_random_picker',
          spanX: 4,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFFA855F7,
          description: '중복 없는 1~40 발표자 추첨 · 주사위 1~6 · 홈 화면에서 바로 실행',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_task',
      moduleId: 'mod-assessment',
      appTitle: 'TaskDock',
      icon: Icons.task_alt_rounded,
      accentColor: Color(0xFFEC4899),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_assessment_list',
          title: 'TaskDock · 수행평가 & 알림장',
          url: 'widget://bodock_assessment_list',
          spanX: 4,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFFEC4899,
          description: '다가오는 수행평가 D-Day와 학급 알림장을 한눈에 확인',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_teacher',
      moduleId: 'mod-teacher',
      appTitle: 'TeacherDock · 교사 모드',
      icon: Icons.school_rounded,
      accentColor: Color(0xFF6366F1),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_teacher_timetable',
          title: 'TeacherDock · 교사 오늘 시간표',
          url: 'widget://bodock_teacher_timetable',
          spanX: 4,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF818CF8,
          description: '오늘의 교사 개인 시간표 · 현재/다음 교시 학급(학년-반) & 과목 표시',
        ),
        _AospWidgetTemplate(
          id: 'bodock_teacher_otp',
          title: 'CloudDock · 전자칠판 60초 OTP',
          url: 'widget://bodock_teacher_otp',
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF22D3EE,
          description: '실시간 60초 카운트다운 Stegano OTP · 원탭 복사 & QR 연결',
        ),
        _AospWidgetTemplate(
          id: 'bodock_teacher_mealcall',
          title: 'MealCallDock · 원탭 급식 호출',
          url: 'widget://bodock_teacher_mealcall',
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFFF97316,
          description: '홈 화면에서 원탭으로 대상 학급에 실시간 급식 호출 발송',
        ),
        _AospWidgetTemplate(
          id: 'bodock_teacher_msg',
          title: 'MsgDock · 원탭 교실 쪽지',
          url: 'widget://bodock_teacher_msg',
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          colorValue: 0xFF3B82F6,
          description: '자주 쓰는 교실 쪽지 3종(교무실/조례/급식실) 원탭 즉시 전송',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'clock',
      appTitle: '시계',
      icon: Icons.access_time_rounded,
      accentColor: Color(0xFF4285F4),
      widgets: [
        _AospWidgetTemplate(
          id: 'analog_clock',
          title: '아날로그 시계',
          url: 'widget://analog_clock',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFF4285F4,
          description: 'Material You 스타일 아날로그 시계',
        ),
        _AospWidgetTemplate(
          id: 'digital_clock',
          title: '디지털 시계',
          url: 'widget://digital_clock',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF4285F4,
          description: '현재 시각 및 날짜 표시',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'weather',
      appTitle: '날씨',
      icon: Icons.wb_sunny_rounded,
      accentColor: Color(0xFF3B82F6),
      widgets: [
        _AospWidgetTemplate(
          id: 'weather_compact',
          title: '한눈에 보기',
          url: 'widget://clock_weather',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF3B82F6,
          description: '오늘 날짜와 날씨 정보',
        ),
        _AospWidgetTemplate(
          id: 'weather_forecast',
          title: '날씨 예보',
          url: 'widget://weather_forecast',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF3B82F6,
          description: '시간별 기온 및 날씨 예보',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'calendar',
      appTitle: '일정',
      icon: Icons.calendar_today_rounded,
      accentColor: Color(0xFF1A73E8),
      widgets: [
        _AospWidgetTemplate(
          id: 'calendar_agenda',
          title: '다가오는 일정',
          url: 'widget://calendar_agenda',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF1A73E8,
          description: '예정된 학급·학교 일정',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'search',
      appTitle: '검색',
      icon: Icons.search_rounded,
      accentColor: Color(0xFF4285F4),
      widgets: [
        _AospWidgetTemplate(
          id: 'search_bar',
          title: '검색창',
          url: 'widget://search_bar',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF4285F4,
          description: '음성 바로가기가 포함된 빠른 검색창',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'notes',
      appTitle: '메모',
      icon: Icons.note_alt_rounded,
      accentColor: Color(0xFFFBBC04),
      widgets: [
        _AospWidgetTemplate(
          id: 'quick_note',
          title: '빠른 메모',
          url: 'widget://quick_note',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFFFBBC04,
          description: '홈 화면 고정 메모 카드',
        ),
      ],
    ),
  ];

  final TextEditingController _searchController = TextEditingController();
  final Set<String> _expandedGroupIds = {
    'bodock_timetable',
    'bodock_clock',
    'bodock_meal',
    'bodock_pendock',
    'bodock_cloud',
    'bodock_random',
    'bodock_task',
    'bodock_teacher',
    _androidGroupId,
  };
  String _selectedTwoPaneGroupId = 'bodock_timetable';
  String? _selectedWidgetId = 'bodock_daily_timetable';
  String _query = '';

  List<Map<String, dynamic>> _androidWidgets = const [];
  bool _loadingAndroidWidgets = false;
  bool _pickingAndroidWidget = false;

  @override
  void initState() {
    super.initState();
    _loadAndroidWidgetsIfAvailable();
  }

  @override
  void didUpdateWidget(covariant WidgetsPickerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onLoadAndroidWidgets != widget.onLoadAndroidWidgets) {
      _loadAndroidWidgetsIfAvailable();
    }
  }

  int _androidLoadGen = 0;

  Future<void> _loadAndroidWidgetsIfAvailable() async {
    final loader = widget.onLoadAndroidWidgets;
    if (loader == null) return;
    final gen = ++_androidLoadGen;
    setState(() => _loadingAndroidWidgets = true);
    try {
      final list = await loader();
      if (!mounted || gen != _androidLoadGen) return;
      setState(() {
        _androidWidgets = list;
        _loadingAndroidWidgets = false;
      });
    } catch (e) {
      debugPrint('[WidgetsPickerSheet] Android widget load failed: ${BodockErrorSanitizer.sanitize(e)}');
      if (!mounted || gen != _androidLoadGen) return;
      setState(() {
        _androidWidgets = const [];
        _loadingAndroidWidgets = false;
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _dismissSheet() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _commitAddWidget(_AospWidgetTemplate tpl) {
    widget.onAddWidget(
      title: tpl.title,
      url: tpl.url,
      spanX: tpl.spanX,
      spanY: tpl.spanY,
      colorValue: tpl.colorValue,
    );
    _dismissSheet();
  }

  Future<void> _commitPickAndroidWidget(Map<String, dynamic> info) async {
    if (_pickingAndroidWidget) return;
    final picker = widget.onPickAndroidWidget;
    if (picker == null) return;
    setState(() => _pickingAndroidWidget = true);
    try {
      await picker(info);
      if (mounted) _dismissSheet();
    } catch (e) {
      debugPrint('[WidgetsPickerSheet] Android widget pick failed: ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      if (mounted) {
        setState(() => _pickingAndroidWidget = false);
      }
    }
  }

  static int _parseAccentColor(String? hex, {int fallback = 0xFF00B894}) {
    final raw = (hex ?? '').trim().replaceFirst('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)) {
      return int.tryParse('FF$raw', radix: 16) ?? fallback;
    }
    if (RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(raw)) {
      return int.tryParse(raw, radix: 16) ?? fallback;
    }
    return fallback;
  }

  List<_AospWidgetAppGroup> _installedBdmGroups() {
    final manager = widget.bodockManager;
    if (manager == null) return const <_AospWidgetAppGroup>[];
    final staticCanonicalIds = _groups
        .map((g) => BodockModuleLauncher.normalizeModuleId(g.moduleId ?? ''))
        .toSet();
    final dynamicGroups = <_AospWidgetAppGroup>[];
    for (final m in manager.installedModules) {
      if (!m.hasWidget ||
          m.isService ||
          m.resolvedTier == BodockTier.system ||
          !m.supportsRole(manager.userRole)) {
        continue;
      }
      final canonical = BodockModuleLauncher.normalizeModuleId(m.id);
      if (staticCanonicalIds.contains(canonical)) continue;
      final accent = _parseAccentColor(m.accentColor);
      final spanX = m.widget?.defaultSpanX ?? m.ui?.defaultSpanX ?? 2;
      final spanY = m.widget?.defaultSpanY ?? m.ui?.defaultSpanY ?? 2;
      final minSpanX = m.widget?.minSpanX ?? 1;
      final minSpanY = m.widget?.minSpanY ?? 1;
      dynamicGroups.add(
        _AospWidgetAppGroup(
          id: 'bodock_bdm_${m.id}',
          moduleId: m.id,
          appTitle: m.name,
          icon: Icons.widgets_rounded,
          accentColor: Color(accent),
          widgets: [
            _AospWidgetTemplate(
              id: 'bodock_mod_${m.id}',
              title: m.name,
              description: m.description.trim().isNotEmpty
                  ? m.description.trim()
                  : '${m.name} 홈 위젯',
              url: 'widget://bodock_mod/${m.id}',
              spanX: spanX,
              spanY: spanY,
              minSpanX: minSpanX,
              minSpanY: minSpanY,
              colorValue: accent,
            ),
          ],
        ),
      );
    }
    return dynamicGroups;
  }

  List<_AospWidgetAppGroup> _filteredGroups() {
    final isTeacher = widget.bodockManager == null ||
        widget.bodockManager!.userRole == 'teacher';
    final allGroups = <_AospWidgetAppGroup>[
      ..._groups.where((g) => isTeacher || g.id != 'bodock_teacher'),
      ..._installedBdmGroups(),
    ];
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return allGroups;
    final matched = <_AospWidgetAppGroup>[];
    for (final group in allGroups) {
      final groupMatches = group.appTitle.toLowerCase().contains(q);
      final widgets = groupMatches
          ? group.widgets
          : group.widgets
              .where(
                (w) =>
                    w.title.toLowerCase().contains(q) ||
                    w.description.toLowerCase().contains(q),
              )
              .toList();
      if (widgets.isNotEmpty) {
        matched.add(
          _AospWidgetAppGroup(
            id: group.id,
            moduleId: group.moduleId,
            appTitle: group.appTitle,
            icon: group.icon,
            accentColor: group.accentColor,
            widgets: widgets,
          ),
        );
      }
    }
    return matched;
  }

  List<Map<String, dynamic>> _filteredAndroidWidgets() {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _androidWidgets;
    if ('android 시스템 앱 위젯'.contains(q)) return _androidWidgets;
    return _androidWidgets.where((info) {
      final label =
          (info['label'] ?? info['title'] ?? info['appName'] ?? '')
              .toString()
              .toLowerCase();
      final pkg = (info['packageName'] ?? '').toString().toLowerCase();
      final cls = (info['className'] ?? '').toString().toLowerCase();
      return label.contains(q) || pkg.contains(q) || cls.contains(q);
    }).toList();
  }

  String _androidWidgetTitle(Map<String, dynamic> info) {
    final label = (info['label'] ?? info['title'] ?? '').toString().trim();
    if (label.isNotEmpty) return label;
    final cls = (info['className'] ?? '').toString().trim();
    if (cls.isNotEmpty) {
      final parts = cls.split('.');
      return parts.isNotEmpty ? parts.last : cls;
    }
    return 'Android 위젯';
  }

  String _androidWidgetSubtitle(Map<String, dynamic> info) {
    final appName = (info['appName'] ?? '').toString().trim();
    final pkg = (info['packageName'] ?? '').toString().trim();
    if (appName.isNotEmpty && pkg.isNotEmpty) return '$appName · $pkg';
    if (appName.isNotEmpty) return appName;
    return pkg;
  }

  static int? _safeFinitePositiveInt(dynamic raw) {
    if (raw is! num || !raw.isFinite) return null;
    final v = raw.toInt();
    return v > 0 ? v : null;
  }

  String _androidWidgetSpanBadge(Map<String, dynamic> info) {
    final sx = _safeFinitePositiveInt(info['spanX']);
    final sy = _safeFinitePositiveInt(info['spanY']);
    if (sx != null && sy != null) {
      return '$sx × $sy';
    }
    final minW = _safeFinitePositiveInt(info['minWidth']);
    final minH = _safeFinitePositiveInt(info['minHeight']);
    if (minW != null && minH != null && minW > 0 && minH > 0) {
      final cols = ((minW + 30) / 70).ceil().clamp(1, 4);
      final rows = ((minH + 30) / 70).ceil().clamp(1, 4);
      return '$cols × $rows';
    }
    return '2 × 2';
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final s = AospThemeTokens.computeDisplayScale(screenSize);
    final isTwoPane = widget.isTwoPaneLayout ?? (screenSize.width >= 600);
    final groups = _filteredGroups();
    final androidWidgets = _filteredAndroidWidgets();
    final showAndroidSection = widget.onLoadAndroidWidgets != null;
    final isSearching = _query.trim().isNotEmpty;
    final localTheme = ThemeData(
      useMaterial3: true,
      brightness:
          widget.settings.isDarkSurface ? Brightness.dark : Brightness.light,
      colorSchemeSeed: widget.settings.primaryColor,
      fontFamily: bodockKoreanFontFamily,
      fontFamilyFallback: bodockKoreanFontFallback,
    );

    final sheetMaxWidth = isTwoPane
        ? (920.0 * s).clamp(
            560.0,
            (screenSize.width - 48.0 * s).clamp(560.0, 2400.0),
          )
        : AospThemeTokens.desktopWorkspaceMaxWidth;

    return Theme(
      data: localTheme,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: sheetMaxWidth),
          child: Material(
            color: widget.settings.widgetPickerPrimarySurface,
            elevation: isTwoPane ? 8 : 0,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AospThemeTokens.dialogCornerRadius * s),
            ),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: isTwoPane
                  ? _buildTwoPaneBody(
                      groups,
                      androidWidgets,
                      showAndroidSection: showAndroidSection,
                      s: s,
                    )
                  : _buildSinglePaneBody(
                      groups,
                      androidWidgets,
                      showAndroidSection: showAndroidSection,
                      isSearching: isSearching,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSinglePaneBody(
    List<_AospWidgetAppGroup> groups,
    List<Map<String, dynamic>> androidWidgets, {
    required bool showAndroidSection,
    required bool isSearching,
  }) {
    final hasAny = groups.isNotEmpty ||
        (showAndroidSection &&
            (_loadingAndroidWidgets || androidWidgets.isNotEmpty));
    final totalItems = groups.length + (showAndroidSection ? 1 : 0);

    return Column(
      children: [
        const SizedBox(height: 16),
        Container(
          width: AospThemeTokens.sheetHandleWidth,
          height: AospThemeTokens.sheetHandleHeight,
          decoration: BoxDecoration(
            color: widget.settings.widgetPickerCollapseHandle,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 48,
            child: NavigationToolbar(
              leading: _buildBackPill(scale: 1.0),
              middle: Text(
                '위젯',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.settings.widgetPickerTitle,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildSearchField(),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: !hasAny
              ? Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      16,
                      24,
                      24 + MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    child: Text(
                      '사용 가능한 위젯이 없습니다',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: widget.settings.widgetPickerSubtitle,
                        fontSize: 16,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    24 + MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  itemCount: totalItems,
                  itemBuilder: (context, index) {
                    final isFirst = index == 0;
                    final isLast = index == totalItems - 1;
                    if (showAndroidSection && index == groups.length) {
                      final isExpanded = isSearching ||
                          _expandedGroupIds.contains(_androidGroupId);
                      return _buildAndroidSystemGroupCard(
                        androidWidgets: androidWidgets,
                        isFirst: isFirst,
                        isLast: isLast,
                        isExpanded: isExpanded,
                      );
                    }
                    final group = groups[index];
                    final isExpanded =
                        isSearching || _expandedGroupIds.contains(group.id);
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: isLast ? 0 : 2,
                      ),
                      child: _buildGroupCard(
                        group: group,
                        isFirst: isFirst,
                        isLast: isLast,
                        isExpanded: isExpanded,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// Exact AOSP `res/layout/widgets_two_pane_sheet.xml` &
  /// `widgets_list_row_header_two_pane.xml` with optional Android System
  /// AppWidgets group in the left pane.
  Widget _buildTwoPaneBody(
    List<_AospWidgetAppGroup> groups,
    List<Map<String, dynamic>> androidWidgets, {
    required bool showAndroidSection,
    required double s,
  }) {
    final isAndroidSelected =
        showAndroidSection && _selectedTwoPaneGroupId == _androidGroupId;
    final activeGroup = isAndroidSelected
        ? null
        : (groups.isEmpty
            ? null
            : groups.firstWhere(
                (g) => g.id == _selectedTwoPaneGroupId,
                orElse: () => groups.first,
              ));
    final selectedHeaderBg = widget.settings.isDarkSurface
        ? AospThemeTokens.twoPaneSelectedHeaderDark
        : AospThemeTokens.twoPaneSelectedHeaderLight;
    final selectedHeaderTitle = widget.settings.isDarkSurface
        ? const Color(0xFFC2E7FF)
        : const Color(0xFF001D35);

    final leftCount = groups.length + (showAndroidSection ? 1 : 0);

    return Column(
      key: const Key('widgets_two_pane_layout'),
      children: [
        SizedBox(height: 16 * s),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismissSheet,
          child: ConstrainedBox(
            constraints: minTouchConstraints(),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Container(
                width: AospThemeTokens.sheetHandleWidth * s,
                height: AospThemeTokens.sheetHandleHeight * s,
                decoration: BoxDecoration(
                  color: widget.settings.widgetPickerCollapseHandle,
                  borderRadius: BorderRadius.circular(2 * s),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: 12 * s),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 24 * s),
          child: SizedBox(
            height: math.max(44.0, 48.0 * s),
            child: NavigationToolbar(
              leading: _buildBackPill(scale: s),
              middle: Text(
                '위젯',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: widget.settings.widgetPickerTitle,
                  fontSize: 22 * s,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: 18 * s),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Left pane (weight = 0.33)
              Expanded(
                key: const Key('widgets_left_pane'),
                flex: 33,
                child: Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(24 * s, 0, 12 * s, 14 * s),
                      child: _buildSearchField(scale: s),
                    ),
                    Expanded(
                      child: leftCount == 0
                          ? Center(
                              child: Text(
                                '사용 가능한 위젯이 없습니다',
                                style: TextStyle(
                                  color: widget.settings.widgetPickerSubtitle,
                                  fontSize: 15 * s,
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: EdgeInsets.fromLTRB(
                                  20 * s, 0, 12 * s, 24 * s),
                              itemCount: leftCount,
                              separatorBuilder: (_, _) =>
                                  SizedBox(height: 4 * s),
                              itemBuilder: (context, index) {
                                if (showAndroidSection &&
                                    index == groups.length) {
                                  final countLabel = _loadingAndroidWidgets
                                      ? '불러오는 중...'
                                      : '${androidWidgets.length}개 위젯';
                                  return _buildTwoPaneLeftItem(
                                    key: const Key(
                                        'widget_group_android_system_widgets'),
                                    title: 'Android 시스템 앱 위젯',
                                    subtitle: countLabel,
                                    icon: Icons.android_rounded,
                                    accentColor: const Color(0xFF10B981),
                                    isSelected: isAndroidSelected,
                                    selectedHeaderBg: selectedHeaderBg,
                                    selectedHeaderTitle: selectedHeaderTitle,
                                    scale: s,
                                    onTap: () {
                                      setState(() {
                                        _selectedTwoPaneGroupId =
                                            _androidGroupId;
                                      });
                                    },
                                  );
                                }
                                final group = groups[index];
                                final isSelected = !isAndroidSelected &&
                                    activeGroup?.id == group.id;
                                final countLabel = '위젯 ${group.widgets.length}개';
                                return _buildTwoPaneLeftItem(
                                  key: Key('widget_group_${group.id}'),
                                  title: group.appTitle,
                                  subtitle: countLabel,
                                  icon: group.icon,
                                  accentColor: group.accentColor,
                                  moduleId: group.moduleId,
                                  isSelected: isSelected,
                                  selectedHeaderBg: selectedHeaderBg,
                                  selectedHeaderTitle: selectedHeaderTitle,
                                  scale: s,
                                  onTap: () {
                                    setState(() {
                                      _selectedTwoPaneGroupId = group.id;
                                      if (group.widgets.isNotEmpty) {
                                        _selectedWidgetId =
                                            group.widgets.first.id;
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              // Right pane (weight = 0.67)
              Expanded(
                key: const Key('widgets_right_pane'),
                flex: 67,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(8 * s, 0, 24 * s, 24 * s),
                  child: Material(
                    color: widget.settings.widgetPickerSecondarySurface,
                    borderRadius: BorderRadius.circular(28 * s),
                    clipBehavior: Clip.antiAlias,
                    child: isAndroidSelected
                        ? _buildAndroidWidgetsRightPane(
                            androidWidgets,
                            scale: s,
                          )
                        : (activeGroup == null
                            ? Center(
                                child: Text(
                                  '사용 가능한 위젯이 없습니다',
                                  style: TextStyle(
                                    color: widget.settings.widgetPickerSubtitle,
                                    fontSize: 16 * s,
                                  ),
                                ),
                              )
                            : ListView(
                                padding: EdgeInsets.fromLTRB(
                                  24 * s,
                                  24 * s,
                                  24 * s,
                                  36 * s,
                                ),
                                children: [
                                  for (var i = 0;
                                      i < activeGroup.widgets.length;
                                      i++) ...[
                                    if (i > 0) SizedBox(height: 16 * s),
                                    _buildWidgetCell(
                                      activeGroup.widgets[i],
                                      scale: s,
                                    ),
                                  ],
                                ],
                              )),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBackPill({required double scale}) {
    return Tooltip(
      message: '뒤로가기',
      child: Material(
        color: widget.settings.widgetPickerSecondarySurface,
        shape: StadiumBorder(
          side: BorderSide(
            color: const Color(0xFF22D3EE).withValues(alpha: 0.42),
            width: 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('widgets_picker_back_button'),
          onTap: _dismissSheet,
          child: ConstrainedBox(
            constraints: minTouchConstraints(),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12 * scale,
                vertical: 8 * scale,
              ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.arrow_back_rounded,
                  size: 18 * scale,
                  color: const Color(0xFF22D3EE),
                ),
                SizedBox(width: 4 * scale),
                Text(
                  '뒤로가기',
                  style: TextStyle(
                    color: widget.settings.widgetPickerTitle,
                    fontSize: 12.5 * scale,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTwoPaneLeftItem({
    required Key key,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
    String? moduleId,
    required bool isSelected,
    required Color selectedHeaderBg,
    required Color selectedHeaderTitle,
    required double scale,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected ? selectedHeaderBg : Colors.transparent,
      borderRadius: BorderRadius.circular(28 * scale),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 14 * scale,
            vertical: 12 * scale,
          ),
          child: Row(
            children: [
              if (moduleId != null)
                BodockPluginLogo(
                  moduleId: moduleId,
                  size: 48 * scale,
                )
              else
                Container(
                  width: 48 * scale,
                  height: 48 * scale,
                  decoration: BoxDecoration(
                    color: accentColor,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    color: Colors.white,
                    size: 24 * scale,
                  ),
                ),
              SizedBox(width: 14 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isSelected
                            ? selectedHeaderTitle
                            : widget.settings.widgetPickerTitle,
                        fontSize: 16 * scale,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    SizedBox(height: 2 * scale),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isSelected
                            ? selectedHeaderTitle.withValues(alpha: 0.8)
                            : widget.settings.widgetPickerSubtitle,
                        fontSize: 13 * scale,
                        fontWeight: FontWeight.w400,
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

  Widget _buildAndroidWidgetsRightPane(
    List<Map<String, dynamic>> androidWidgets, {
    required double scale,
  }) {
    if (_loadingAndroidWidgets) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            SizedBox(height: 12 * scale),
            Text(
              'Android 시스템 앱 위젯 불러오는 중...',
              style: TextStyle(
                color: widget.settings.widgetPickerSubtitle,
                fontSize: 14 * scale,
              ),
            ),
          ],
        ),
      );
    }

    if (androidWidgets.isEmpty) {
      return Center(
        child: Text(
          '설치된 Android 시스템 앱 위젯이 없습니다.',
          style: TextStyle(
            color: widget.settings.widgetPickerSubtitle,
            fontSize: 15 * scale,
          ),
        ),
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(20 * scale, 20 * scale, 20 * scale, 32 * scale),
      itemCount: androidWidgets.length,
      separatorBuilder: (_, _) => SizedBox(height: 10 * scale),
      itemBuilder: (context, index) => _buildAndroidWidgetTile(
        androidWidgets[index],
        scale: scale,
      ),
    );
  }

  Widget _buildAndroidSystemGroupCard({
    required List<Map<String, dynamic>> androidWidgets,
    required bool isFirst,
    required bool isLast,
    required bool isExpanded,
  }) {
    const outerRadius = Radius.circular(28);
    const innerRadius = Radius.circular(4);
    final cardRadius = BorderRadius.vertical(
      top: isFirst ? outerRadius : innerRadius,
      bottom: isLast ? outerRadius : innerRadius,
    );
    final subtitle = _loadingAndroidWidgets
        ? '불러오는 중...'
        : '${androidWidgets.length}개 위젯';

    return Material(
      color: widget.settings.widgetPickerSecondarySurface,
      borderRadius: cardRadius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('widget_group_android_system_widgets'),
            onTap: () {
              setState(() {
                if (_expandedGroupIds.contains(_androidGroupId)) {
                  _expandedGroupIds.remove(_androidGroupId);
                } else {
                  _expandedGroupIds.add(_androidGroupId);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                      color: Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.android_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Android 시스템 앱 위젯',
                          style: TextStyle(
                            color: widget.settings.widgetPickerTitle,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            color: widget.settings.widgetPickerSubtitle,
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0.0,
                    duration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
                    child: Icon(
                      Icons.expand_more_rounded,
                      color: widget.settings.widgetPickerSubtitle,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: _loadingAndroidWidgets
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : (androidWidgets.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            '설치된 Android 시스템 앱 위젯이 없습니다.',
                            style: TextStyle(
                              color: widget.settings.widgetPickerSubtitle,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            for (var i = 0; i < androidWidgets.length; i++) ...[
                              if (i > 0) const SizedBox(height: 10),
                              _buildAndroidWidgetTile(androidWidgets[i]),
                            ],
                          ],
                        )),
            ),
        ],
      ),
    );
  }

  Widget _buildAndroidWidgetTile(
    Map<String, dynamic> info, {
    double scale = 1.0,
  }) {
    final title = _androidWidgetTitle(info);
    final subtitle = _androidWidgetSubtitle(info);
    final spanBadge = _androidWidgetSpanBadge(info);
    final iconBase64 = info['iconBase64']?.toString();
    Widget leadingIcon;

    if (iconBase64 != null && iconBase64.isNotEmpty) {
      try {
        leadingIcon = ClipRRect(
          borderRadius: BorderRadius.circular(10 * scale),
          child: Image.memory(
            base64Decode(iconBase64),
            width: 40 * scale,
            height: 40 * scale,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _defaultAndroidWidgetIcon(scale),
          ),
        );
      } catch (_) {
        leadingIcon = _defaultAndroidWidgetIcon(scale);
      }
    } else {
      leadingIcon = _defaultAndroidWidgetIcon(scale);
    }

    return Material(
      color: widget.settings.widgetPickerPrimarySurface.withValues(
        alpha: widget.settings.isDarkSurface ? 0.65 : 0.85,
      ),
      borderRadius: BorderRadius.circular(18 * scale),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _pickingAndroidWidget
            ? null
            : () => _commitPickAndroidWidget(info),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 14 * scale,
            vertical: 12 * scale,
          ),
          child: Row(
            children: [
              leadingIcon,
              SizedBox(width: 12 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.settings.widgetPickerTitle,
                        fontSize: 14.5 * scale,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      SizedBox(height: 2 * scale),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.settings.widgetPickerSubtitle,
                          fontSize: 11.5 * scale,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: 10 * scale),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 8 * scale,
                  vertical: 4 * scale,
                ),
                decoration: BoxDecoration(
                  color: widget.settings.primaryColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  spanBadge,
                  style: TextStyle(
                    color: widget.settings.primaryColor,
                    fontSize: 12 * scale,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(width: 8 * scale),
              Icon(
                Icons.add_circle_outline_rounded,
                size: 20 * scale,
                color: widget.settings.primaryColor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _defaultAndroidWidgetIcon(double scale) {
    return Container(
      width: 40 * scale,
      height: 40 * scale,
      decoration: BoxDecoration(
        color: const Color(0xFF10B981).withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10 * scale),
      ),
      child: Icon(
        Icons.widgets_rounded,
        color: const Color(0xFF10B981),
        size: 22 * scale,
      ),
    );
  }

  Widget _buildSearchField({double scale = 1.0}) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: math.max(kMinTouchTarget, 48 * scale)),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.settings.widgetPickerSecondarySurface,
          borderRadius: BorderRadius.circular(24 * scale),
        ),
        child: TextField(
          key: const Key('widgets_search_field'),
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          textAlignVertical: TextAlignVertical.center,
          style: TextStyle(
            color: widget.settings.widgetPickerTitle,
            fontSize: 16 * scale,
          ),
          decoration: InputDecoration(
            hintText: '위젯 검색',
            hintStyle: TextStyle(
              color: widget.settings.widgetPickerSubtitle,
              fontSize: 16 * scale,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 20 * scale,
              color: widget.settings.widgetPickerSubtitle,
            ),
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                        tooltip: '검색어 지우기',
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20 * scale,
                      color: widget.settings.widgetPickerSubtitle,
                    ),
                  )
                : null,
            border: InputBorder.none,
            isCollapsed: true,
            contentPadding: EdgeInsets.symmetric(
              horizontal: 16 * scale,
              vertical: 12 * scale,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupCard({
    required _AospWidgetAppGroup group,
    required bool isFirst,
    required bool isLast,
    required bool isExpanded,
  }) {
    const outerRadius = Radius.circular(28);
    const innerRadius = Radius.circular(4);
    final cardRadius = BorderRadius.vertical(
      top: isFirst ? outerRadius : innerRadius,
      bottom: isLast ? outerRadius : innerRadius,
    );
    final widgetCountLabel = '위젯 ${group.widgets.length}개';

    return Material(
      color: widget.settings.widgetPickerSecondarySurface,
      borderRadius: cardRadius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('widget_group_${group.id}'),
            onTap: () {
              setState(() {
                if (_expandedGroupIds.contains(group.id)) {
                  _expandedGroupIds.remove(group.id);
                } else {
                  _expandedGroupIds.add(group.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  if (group.moduleId != null)
                    BodockPluginLogo(
                      moduleId: group.moduleId!,
                      size: 48,
                    )
                  else
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: group.accentColor,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        group.icon,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.appTitle,
                          style: TextStyle(
                            color: widget.settings.widgetPickerTitle,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widgetCountLabel,
                          style: TextStyle(
                            color: widget.settings.widgetPickerSubtitle,
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0.0,
                    duration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
                    child: Icon(
                      Icons.expand_more_rounded,
                      color: widget.settings.widgetPickerSubtitle,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                children: [
                  for (var i = 0; i < group.widgets.length; i++) ...[
                    if (i > 0) const SizedBox(height: 16),
                    _buildWidgetCell(group.widgets[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWidgetCell(_AospWidgetTemplate tpl, {double scale = 1.0}) {
    final isSelected = _selectedWidgetId == tpl.id;
    final previewHeight = switch ((tpl.spanX, tpl.spanY)) {
      (4, 1) => 76.0 * scale,
      (4, 2) => 132.0 * scale,
      (4, 3) => 176.0 * scale,
      (5, 3) || (6, 3) => 164.0 * scale,
      (4, 4) || (5, 4) => 196.0 * scale,
      (4, 5) => 224.0 * scale,
      (2, 3) => 188.0 * scale,
      (2, 2) => 136.0 * scale,
      _ => (tpl.spanY * 46.0).clamp(96.0, 224.0) * scale,
    };
    final previewWidth = tpl.spanX <= 2 ? 156.0 * scale : double.infinity;

    return _DraggableWidgetCell(
      key: Key('widget_cell_${tpl.id}'),
      onTap: () {
        setState(() {
          _selectedWidgetId = isSelected ? null : tpl.id;
        });
      },
      onDragThresholdReached: widget.onStartDragWidgetToHome == null
          ? null
          : (globalPos) {
              widget.onStartDragWidgetToHome!(
                title: tpl.title,
                url: tpl.url,
                spanX: tpl.spanX,
                spanY: tpl.spanY,
                colorValue: tpl.colorValue,
                globalPosition: globalPos,
              );
            },
      child: Container(
        padding: EdgeInsets.all(12 * scale),
        decoration: BoxDecoration(
          color: widget.settings.widgetPickerPrimarySurface.withValues(
            alpha: widget.settings.isDarkSurface ? 0.65 : 0.85,
          ),
          borderRadius: BorderRadius.circular(20 * scale),
          border: isSelected
              ? Border.all(
                  color: widget.settings.primaryColor.withValues(alpha: 0.6),
                  width: 1.5 * scale,
                )
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tpl.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.settings.widgetPickerTitle,
                      fontSize: 14 * scale,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                SizedBox(width: 8 * scale),
                Text(
                  tpl.spanBadge,
                  style: TextStyle(
                    color: widget.settings.widgetPickerSubtitle,
                    fontSize: 14 * scale,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
            SizedBox(height: 10 * scale),
            ClipRRect(
              borderRadius: BorderRadius.circular(
                AospThemeTokens.enforcedRoundedCornerMaxRadius * scale,
              ),
              child: SizedBox(
                width: previewWidth,
                height: previewHeight,
                child: IgnorePointer(
                  child: WebWidgetCard(
                    item: tpl.toPreviewItem(),
                    settings: widget.settings,
                    isResizing: false,
                    onOpen: () {},
                    onSecondaryTap: null,
                    onResizeDelta: (_, _) {},
                    onExitResize: () {},
                    now: DateTime(2026, 5, 14, 10, 10),
                  ),
                ),
              ),
            ),
            SizedBox(height: 8 * scale),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tpl.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.settings.widgetPickerSubtitle,
                  fontSize: 12 * scale,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            if (isSelected) ...[
              SizedBox(height: 12 * scale),
              Align(
                alignment: Alignment.centerRight,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(kMinTouchTarget, 44 * scale),
                  ),
                  child: FilledButton.icon(
                    key: Key('widget_add_${tpl.id}'),
                    style: FilledButton.styleFrom(
                      backgroundColor: widget.settings.widgetPickerAddButtonBg,
                      foregroundColor:
                          widget.settings.widgetPickerAddButtonText,
                      shape: const StadiumBorder(),
                      padding: EdgeInsets.symmetric(horizontal: 20 * scale),
                    ),
                    onPressed: () => _commitAddWidget(tpl),
                    icon: Icon(Icons.add_rounded, size: 18 * scale),
                    label: Text(
                      '추가',
                      style: TextStyle(
                        fontSize: 14 * scale,
                        fontWeight: FontWeight.w600,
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
  }
}

class _DraggableWidgetCell extends StatefulWidget {
  const _DraggableWidgetCell({
    super.key,
    required this.onTap,
    required this.onDragThresholdReached,
    required this.child,
  });

  final VoidCallback onTap;
  final ValueChanged<Offset>? onDragThresholdReached;
  final Widget child;

  @override
  State<_DraggableWidgetCell> createState() => _DraggableWidgetCellState();
}

class _DraggableWidgetCellState extends State<_DraggableWidgetCell> {
  static const Duration _holdDuration = Duration(milliseconds: 250);
  static const double _preHoldScrollSlop = 12.0;
  static const double _dragThreshold = 16.0;

  int? _activePointer;
  Offset? _downPos;
  Timer? _holdTimer;
  bool _holdActivated = false;
  bool _handedOff = false;
  bool _suppressNextTap = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _resetTracking() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _activePointer = null;
    _downPos = null;
    if (_holdActivated && mounted) {
      setState(() => _holdActivated = false);
    } else {
      _holdActivated = false;
    }
    _handedOff = false;
  }

  void _onPointerDown(PointerDownEvent event) {
    if ((event.buttons & kSecondaryMouseButton) != 0) {
      return;
    }
    _holdTimer?.cancel();
    _activePointer = event.pointer;
    _downPos = event.position;
    _holdActivated = false;
    _handedOff = false;
    _suppressNextTap = false;

    _holdTimer = Timer(_holdDuration, () {
      if (!mounted || _activePointer != event.pointer) return;
      setState(() {
        _holdActivated = true;
        _suppressNextTap = true;
      });
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _downPos == null) return;
    final distance = (event.position - _downPos!).distance;
    if (!_holdActivated) {
      if (distance > _preHoldScrollSlop) {
        _resetTracking();
      }
      return;
    }
    if (!_handedOff &&
        distance >= _dragThreshold &&
        widget.onDragThresholdReached != null) {
      _handedOff = true;
      _suppressNextTap = false;
      _holdTimer?.cancel();
      _holdTimer = null;
      _activePointer = null;
      _downPos = null;
      setState(() => _holdActivated = false);
      widget.onDragThresholdReached!(event.position);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    final wasHold = _holdActivated;
    _resetTracking();
    if (wasHold) {
      scheduleMicrotask(() {
        if (mounted) _suppressNextTap = false;
      });
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _resetTracking();
    _suppressNextTap = false;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_suppressNextTap) {
            _suppressNextTap = false;
            return;
          }
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _holdActivated ? 1.03 : 1.0,
          duration: bodockMotionDuration(context, const Duration(milliseconds: 110)),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}
