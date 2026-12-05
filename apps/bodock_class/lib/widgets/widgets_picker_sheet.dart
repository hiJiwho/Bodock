import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';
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
    required this.colorValue,
    required this.description,
  });

  final String id;
  final String title;
  final String url;
  final int spanX;
  final int spanY;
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
  });

  final String id;
  final String appTitle;
  final IconData icon;
  final Color accentColor;
  final List<_AospWidgetTemplate> widgets;
}

/// Authentic AOSP `WidgetsFullSheet` (`res/layout/widgets_full_sheet.xml`,
/// `widgets_bottom_sheet.xml`, `widget_cell.xml`):
/// - `26dp` top-rounded sheet (`widgetPickerPrimarySurface`)
/// - `32dp × 4dp` collapse handle + `24sp` `"Widgets"` title + `24dp` pill Search bar
/// - Expandable app groups (`48dp` icon, `16sp` title, `14sp` `"N widgets"` subtitle)
///   inside `28dp` outer / `4dp` inner rounded `widgetPickerSecondarySurface` cards
/// - `WidgetCell` mini-previews of clean Android AOSP widget placeholder shapes
///   with span badges (`2 × 2`, `4 × 1`, `4 × 2`), tap-to-reveal `"+ Add"` pill
///   (`48dp`), and optional long-press drag directly onto the Workspace.
class WidgetsPickerSheet extends StatefulWidget {
  const WidgetsPickerSheet({
    super.key,
    required this.settings,
    required this.onAddWidget,
    this.onStartDragWidgetToHome,
    this.onClose,
    this.isTwoPaneLayout,
  });

  final LauncherVisualSettings settings;
  final AddWebWidgetCallback onAddWidget;
  final StartDragWidgetToHomeCallback? onStartDragWidgetToHome;
  final VoidCallback? onClose;
  final bool? isTwoPaneLayout;

  @override
  State<WidgetsPickerSheet> createState() => _WidgetsPickerSheetState();
}

class _WidgetsPickerSheetState extends State<WidgetsPickerSheet> {
  static const List<_AospWidgetAppGroup> _groups = [
    _AospWidgetAppGroup(
      id: 'bodock_timetable',
      appTitle: 'Bo-dock 시간표 · 수업',
      icon: Icons.calendar_view_week_rounded,
      accentColor: Color(0xFF6366F1),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_daily_timetable',
          title: '일간 시간표',
          url: 'widget://bodock_daily_timetable',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFF6366F1,
          description: '오늘 1~7교시 학급·전용교실 시간표',
        ),
        _AospWidgetTemplate(
          id: 'bodock_current_class',
          title: '지금 수업',
          url: 'widget://bodock_current_class',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF7F5AF0,
          description: '현재 교시 과목 · 담당 교사 · 다음 수업',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_clock',
      appTitle: 'Bo-dock 시계 · 타이머',
      icon: Icons.timer_rounded,
      accentColor: Color(0xFF00C2A8),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_big_clock',
          title: '큰 시계',
          url: 'widget://bodock_big_clock',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF00C2A8,
          description: '전자칠판용 초대형 디지털 시계 & 날짜',
        ),
        _AospWidgetTemplate(
          id: 'bodock_remaining_time',
          title: '남은 시간',
          url: 'widget://bodock_remaining_time',
          spanX: 2,
          spanY: 1,
          colorValue: 0xFF10B981,
          description: '수업 종료 / 쉬는시간까지 남은 시간 카운트다운',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_meal',
      appTitle: 'Bo-dock 급식',
      icon: Icons.restaurant_rounded,
      accentColor: Color(0xFFF59E0B),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_meal_today',
          title: '오늘 급식',
          url: 'widget://bodock_meal_today',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFFF59E0B,
          description: 'NEIS 오늘 급식 메뉴 · 알레르기 · 급식 호출 상태',
        ),
        _AospWidgetTemplate(
          id: 'bodock_meal_tomorrow',
          title: '내일 급식',
          url: 'widget://bodock_meal_tomorrow',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFFEA580C,
          description: 'NEIS 내일 급식 미리보기',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'bodock_cloud',
      appTitle: 'Bo-dock Cloud 저장소',
      icon: Icons.cloud_queue_rounded,
      accentColor: Color(0xFF3B82F6),
      widgets: [
        _AospWidgetTemplate(
          id: 'bodock_cloud_storage',
          title: 'Cloud 저장소',
          url: 'widget://bodock_cloud_storage',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFF3B82F6,
          description: 'Google Drive bst-save · bst-pen · TBP 바로 열기',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'clock',
      appTitle: 'Clock',
      icon: Icons.access_time_rounded,
      accentColor: Color(0xFF4285F4),
      widgets: [
        _AospWidgetTemplate(
          id: 'analog_clock',
          title: 'Analog Clock',
          url: 'widget://analog_clock',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFF4285F4,
          description: 'Material You scalloped analog clock face',
        ),
        _AospWidgetTemplate(
          id: 'digital_clock',
          title: 'Digital Clock',
          url: 'widget://digital_clock',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF4285F4,
          description: 'Local time and date pill',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'weather',
      appTitle: 'Weather',
      icon: Icons.wb_sunny_rounded,
      accentColor: Color(0xFF3B82F6),
      widgets: [
        _AospWidgetTemplate(
          id: 'weather_compact',
          title: 'At a Glance',
          url: 'widget://clock_weather',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF3B82F6,
          description: 'Current date and weather conditions',
        ),
        _AospWidgetTemplate(
          id: 'weather_forecast',
          title: 'Weather Forecast',
          url: 'widget://weather_forecast',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF3B82F6,
          description: 'Hourly temperature and conditions',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'calendar',
      appTitle: 'Calendar',
      icon: Icons.calendar_today_rounded,
      accentColor: Color(0xFF1A73E8),
      widgets: [
        _AospWidgetTemplate(
          id: 'calendar_agenda',
          title: 'Agenda',
          url: 'widget://calendar_agenda',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF1A73E8,
          description: 'Upcoming schedule events',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'search',
      appTitle: 'Search',
      icon: Icons.search_rounded,
      accentColor: Color(0xFF4285F4),
      widgets: [
        _AospWidgetTemplate(
          id: 'search_bar',
          title: 'Search Bar',
          url: 'widget://search_bar',
          spanX: 4,
          spanY: 1,
          colorValue: 0xFF4285F4,
          description: 'Quick search bar with voice shortcut',
        ),
      ],
    ),
    _AospWidgetAppGroup(
      id: 'notes',
      appTitle: 'Notes',
      icon: Icons.note_alt_rounded,
      accentColor: Color(0xFFFBBC04),
      widgets: [
        _AospWidgetTemplate(
          id: 'quick_note',
          title: 'Quick Note',
          url: 'widget://quick_note',
          spanX: 2,
          spanY: 2,
          colorValue: 0xFFFBBC04,
          description: 'Pinned note card placeholder',
        ),
      ],
    ),
  ];

  final TextEditingController _searchController = TextEditingController();
  final Set<String> _expandedGroupIds = {'bodock_timetable', 'bodock_clock', 'bodock_meal'};
  String _selectedTwoPaneGroupId = 'bodock_timetable';
  String? _selectedWidgetId = 'bodock_daily_timetable';
  String _query = '';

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

  List<_AospWidgetAppGroup> _filteredGroups() {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _groups;
    final matched = <_AospWidgetAppGroup>[];
    for (final group in _groups) {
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

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final s = AospThemeTokens.computeDisplayScale(screenSize);
    final isTwoPane = widget.isTwoPaneLayout ?? (screenSize.width >= 600);
    final groups = _filteredGroups();
    final isSearching = _query.trim().isNotEmpty;
    final localTheme = ThemeData(
      useMaterial3: true,
      brightness:
          widget.settings.isDarkSurface ? Brightness.dark : Brightness.light,
      colorSchemeSeed: widget.settings.primaryColor,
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
                  ? _buildTwoPaneBody(groups, s)
                  : _buildSinglePaneBody(groups, isSearching),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSinglePaneBody(
    List<_AospWidgetAppGroup> groups,
    bool isSearching,
  ) {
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
        const SizedBox(height: 14),
        Text(
          'Widgets',
          style: TextStyle(
            color: widget.settings.widgetPickerTitle,
            fontSize: 24,
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildSearchField(),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: groups.isEmpty
              ? Center(
                  child: Text(
                    'No widgets available',
                    style: TextStyle(
                      color: widget.settings.widgetPickerSubtitle,
                      fontSize: 16,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: groups.length,
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    final isFirst = index == 0;
                    final isLast = index == groups.length - 1;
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
  /// `widgets_list_row_header_two_pane.xml`:
  /// - Left pane (`weight=0.33`): Search bar + non-collapsible app list
  ///   (`48dp` icon, no chevron, selected header `#C2E7FF` light / `#004A77` dark)
  /// - Right pane (`weight=0.67`): `28dp` rounded `widgetPickerSecondarySurface`
  ///   container displaying the selected app's widget cells.
  Widget _buildTwoPaneBody(List<_AospWidgetAppGroup> groups, double s) {
    final activeGroup = groups.isEmpty
        ? null
        : groups.firstWhere(
            (g) => g.id == _selectedTwoPaneGroupId,
            orElse: () => groups.first,
          );
    final selectedHeaderBg = widget.settings.isDarkSurface
        ? AospThemeTokens.twoPaneSelectedHeaderDark
        : AospThemeTokens.twoPaneSelectedHeaderLight;
    final selectedHeaderTitle = widget.settings.isDarkSurface
        ? const Color(0xFFC2E7FF)
        : const Color(0xFF001D35);

    return Column(
      key: const Key('widgets_two_pane_layout'),
      children: [
        SizedBox(height: 16 * s),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismissSheet,
          child: Container(
            width: AospThemeTokens.sheetHandleWidth * s,
            height: AospThemeTokens.sheetHandleHeight * s,
            decoration: BoxDecoration(
              color: widget.settings.widgetPickerCollapseHandle,
              borderRadius: BorderRadius.circular(2 * s),
            ),
          ),
        ),
        SizedBox(height: 16 * s),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 24 * s),
          child: Text(
            'Widgets',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: widget.settings.widgetPickerTitle,
              fontSize: 24 * s,
              fontWeight: FontWeight.w400,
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
                      child: groups.isEmpty
                          ? Center(
                              child: Text(
                                'No widgets available',
                                style: TextStyle(
                                  color: widget.settings.widgetPickerSubtitle,
                                  fontSize: 15 * s,
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding:
                                  EdgeInsets.fromLTRB(20 * s, 0, 12 * s, 24 * s),
                              itemCount: groups.length,
                              separatorBuilder: (_, _) =>
                                  SizedBox(height: 4 * s),
                              itemBuilder: (context, index) {
                                final group = groups[index];
                                final isSelected = activeGroup?.id == group.id;
                                final countLabel = group.widgets.length == 1
                                    ? '1 widget'
                                    : '${group.widgets.length} widgets';
                                return Material(
                                  color: isSelected
                                      ? selectedHeaderBg
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(28 * s),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    key: Key('widget_group_${group.id}'),
                                    onTap: () {
                                      setState(() {
                                        _selectedTwoPaneGroupId = group.id;
                                        if (group.widgets.isNotEmpty) {
                                          _selectedWidgetId =
                                              group.widgets.first.id;
                                        }
                                      });
                                    },
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 14 * s,
                                        vertical: 12 * s,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 48 * s,
                                            height: 48 * s,
                                            decoration: BoxDecoration(
                                              color: group.accentColor,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              group.icon,
                                              color: Colors.white,
                                              size: 24 * s,
                                            ),
                                          ),
                                          SizedBox(width: 14 * s),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  group.appTitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: isSelected
                                                        ? selectedHeaderTitle
                                                        : widget.settings
                                                            .widgetPickerTitle,
                                                    fontSize: 16 * s,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                SizedBox(height: 2 * s),
                                                Text(
                                                  countLabel,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: isSelected
                                                        ? selectedHeaderTitle
                                                            .withValues(
                                                                alpha: 0.8)
                                                        : widget.settings
                                                            .widgetPickerSubtitle,
                                                    fontSize: 13 * s,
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
                    child: activeGroup == null
                        ? Center(
                            child: Text(
                              'No widgets available',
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
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField({double scale = 1.0}) {
    return SizedBox(
      height: 48 * scale,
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
            hintText: 'Search',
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
    final outerRadius = const Radius.circular(28);
    final innerRadius = const Radius.circular(4);
    final cardRadius = BorderRadius.vertical(
      top: isFirst ? outerRadius : innerRadius,
      bottom: isLast ? outerRadius : innerRadius,
    );
    final widgetCountLabel = group.widgets.length == 1
        ? '1 widget'
        : '${group.widgets.length} widgets';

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
                    duration: const Duration(milliseconds: 180),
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
      (4, 2) => 148.0 * scale,
      (2, 2) => 136.0 * scale,
      _ => 104.0 * scale,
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
            // Widget name + exact AOSP span badge ("%d × %d")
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
            // Real mini-preview of the clean Android AOSP widget placeholder shape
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
                child: SizedBox(
                  height: 44 * scale,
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
                      'Add',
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
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}
