import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/teacher_console_models.dart';
import 'screens/assessment_notice_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/files_archive_screen.dart';
import 'screens/meal_call_screen.dart';
import 'screens/message_screen.dart';
import 'screens/special_room_screen.dart';
import 'screens/textbook_lookup_screen.dart';
import 'screens/timetable_adjustment_screen.dart';

const String _kTeacherWebProfilePrefKey = 'bodock_teacher_web_profile_v1';

/// Hydrates a [TeacherSession] from OAuth callback parameters (if present) and
/// persisted `SharedPreferences` profile data, wiring [TeacherAuthRefreshCoordinator]
/// and [BodockClassroomIdentityService.refreshAuthToken] without demo hardcoding.
Future<TeacherSession> bootstrapTeacherWebSession({
  Map<String, String>? oauthCallbackOverride,
  BodockClassroomIdentityService? identityService,
  String? firebaseApiKeyOverride,
}) async {
  final oauth = oauthCallbackOverride ?? bodockWebConsumeOAuthCallbackParams();
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (e) {
    debugPrint('[TeacherWeb] Failed to load SharedPreferences: ${BodockErrorSanitizer.sanitize(e)}');
  }

  Map<String, dynamic> stored = <String, dynamic>{};
  final rawStored = prefs?.getString(_kTeacherWebProfilePrefKey);
  if (rawStored != null && rawStored.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rawStored);
      if (decoded is Map) {
        stored = Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('[TeacherWeb] Failed to parse stored profile: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  String pick(String oauthKey, String storedKey, {String fallback = ''}) {
    final fromOAuth = oauth?[oauthKey]?.trim() ?? '';
    if (fromOAuth.isNotEmpty) return fromOAuth;
    final fromStored = (stored[storedKey] ?? '').toString().trim();
    if (fromStored.isNotEmpty) return fromStored;
    return fallback;
  }

  final teacherName = pick('name', 'teacherName', fallback: '선생님');
  final schoolName = pick('schoolName', 'schoolName', fallback: '우리학교');
  final schoolCode = pick(
    'schoolCode',
    'schoolCode',
    fallback: pick('schoolId', 'schoolId'),
  );
  final officeCode = pick('officeCode', 'officeCode');
  final comciganCode = pick('comciganCode', 'comciganCode');
  final grade = int.tryParse(pick('grade', 'homeroomGrade')) ?? 2;
  final classNo = int.tryParse(pick('classNum', 'homeroomClass')) ?? 3;
  var activeIdToken = pick(
    'firebaseIdToken',
    'rtdbAuthToken',
    fallback: pick('idToken', 'rtdbAuthToken'),
  );
  var activeRefreshToken = pick('refreshToken', 'refreshToken');
  final email = pick('email', 'email');

  Future<void> persistProfile() async {
    if (prefs == null) return;
    try {
      await prefs.setString(
        _kTeacherWebProfilePrefKey,
        jsonEncode({
          'teacherName': teacherName,
          'schoolName': schoolName,
          'schoolCode': schoolCode,
          'officeCode': officeCode,
          'comciganCode': comciganCode,
          'homeroomGrade': grade,
          'homeroomClass': classNo,
          if (email.isNotEmpty) 'email': email,
          if (activeIdToken.isNotEmpty) 'rtdbAuthToken': activeIdToken,
          if (activeRefreshToken.isNotEmpty) 'refreshToken': activeRefreshToken,
        }),
      );
    } catch (e) {
      debugPrint('[TeacherWeb] Failed to persist profile: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  if (oauth != null && oauth.isNotEmpty) {
    await persistProfile();
  }

  final coordinator = TeacherAuthRefreshCoordinator(
    initialToken: activeIdToken.isNotEmpty ? activeIdToken : null,
  );
  final apiKey = firebaseApiKeyOverride ?? kBodockFirebaseApiKey;
  final service = identityService ?? BodockClassroomIdentityService();

  Future<String?> refreshAuthToken() async {
    if (activeRefreshToken.isEmpty || apiKey.trim().isEmpty) return null;
    try {
      final refreshed = await service.refreshAuthToken(
        refreshToken: activeRefreshToken,
        firebaseApiKey: apiKey,
        fallbackEmail: email,
      );
      if (refreshed == null) return null;
      final newIdToken = refreshed.idToken.trim();
      final newRefreshToken = refreshed.refreshToken.trim();
      var changed = false;
      if (newIdToken.isNotEmpty && newIdToken != activeIdToken) {
        activeIdToken = newIdToken;
        changed = true;
      }
      if (newRefreshToken.isNotEmpty && newRefreshToken != activeRefreshToken) {
        activeRefreshToken = newRefreshToken;
        changed = true;
      }
      if (changed) {
        await persistProfile();
      }
      return newIdToken.isNotEmpty ? newIdToken : null;
    } catch (e) {
      debugPrint('[TeacherWeb] Token refresh failed: ${BodockErrorSanitizer.sanitize(e)}');
      return null;
    }
  }

  return TeacherSession(
    teacherName: teacherName,
    schoolName: schoolName,
    schoolCode: schoolCode,
    officeCode: officeCode,
    comciganCode: comciganCode,
    homeroomGrade: grade,
    homeroomClass: classNo,
    enableRemoteSync: true,
    rtdbAuthToken: activeIdToken.isNotEmpty ? activeIdToken : null,
    authCoordinator: coordinator,
    onRefreshAuthToken:
        (activeRefreshToken.isNotEmpty && apiKey.trim().isNotEmpty)
            ? refreshAuthToken
            : null,
    onAuthExpired: () => coordinator.markReauthRequired(),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockGlobalErrorHandlers(appTag: 'Bo-dock Teacher Web');
  final session = await bootstrapTeacherWebSession();
  runApp(BodockTeacherWebApp(session: session));
}

/// Standalone Flutter Web Console inheriting the non-modular `boardest_teacher`
/// Korean UX with Bo-dock Obsidian Carbon + Electric Cobalt / Cyan / Indigo theme.
class BodockTeacherWebApp extends StatelessWidget {
  const BodockTeacherWebApp({
    super.key,
    this.session = const TeacherSession(),
  });

  final TeacherSession session;

  @override
  Widget build(BuildContext context) {
    final baseTheme = bodockThemeData();
    return MaterialApp(
      title: TeacherConsoleConstants.appTitle,
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        scaffoldBackgroundColor: BodockColors.background,
        colorScheme: baseTheme.colorScheme.copyWith(
          primary: BodockColors.primary,
          secondary: BodockColors.cyan,
          tertiary: BodockColors.indigo,
          surface: BodockColors.surface,
        ),
      ),
      highContrastTheme: bodockThemeData(highContrast: true),
      home: TeacherConsoleShell(session: session),
    );
  }
}

/// Responsive 8-tab Teacher Console Shell:
/// - Desktop/Web (`>= 800px`): persistent left sidebar
/// - Mobile (`< 800px`): bottom navigation bar covering all 8 tabs
class TeacherConsoleShell extends StatefulWidget {
  const TeacherConsoleShell({
    super.key,
    this.session = const TeacherSession(),
    this.initialIndex = 0,
  });

  final TeacherSession session;
  final int initialIndex;

  static const List<TeacherNavTab> tabs = [
    TeacherNavTab(
      index: 0,
      label: '대시보드',
      shortLabel: '대시보드',
      subtitle: '시간표 · OAuth · Cloud',
      icon: Icons.dashboard_rounded,
      accentColor: BodockColors.primary,
    ),
    TeacherNavTab(
      index: 1,
      label: '쪽지',
      shortLabel: '쪽지',
      subtitle: '교실 알림 · RTDB',
      icon: Icons.mark_chat_unread_rounded,
      accentColor: BodockColors.primary,
    ),
    TeacherNavTab(
      index: 2,
      label: '급식 · 호출',
      shortLabel: '급식',
      subtitle: '식단 · 투표 · 1~3급식실',
      icon: Icons.restaurant_rounded,
      accentColor: BodockColors.orange,
    ),
    TeacherNavTab(
      index: 3,
      label: '수행평가 · 공지',
      shortLabel: '수행평가',
      subtitle: 'D-Day · 48h 만료 공지',
      icon: Icons.assignment_turned_in_rounded,
      accentColor: BodockColors.pink,
    ),
    TeacherNavTab(
      index: 4,
      label: '시간표 조정',
      shortLabel: '시간표',
      subtitle: '보강 · 교체 · 자습 · 단축',
      icon: Icons.swap_horiz_rounded,
      accentColor: BodockColors.indigo,
    ),
    TeacherNavTab(
      index: 5,
      label: '교과서 사진 검색',
      shortLabel: '교과서',
      subtitle: '표지 미리보기 · 바인딩',
      icon: Icons.menu_book_rounded,
      accentColor: BodockColors.cyan,
    ),
    TeacherNavTab(
      index: 6,
      label: '특별실 관리',
      shortLabel: '특별실',
      subtitle: '유형 0~3 · 예약 관리',
      icon: Icons.meeting_room_rounded,
      accentColor: BodockColors.success,
    ),
    TeacherNavTab(
      index: 7,
      label: '파일 · 판서함',
      shortLabel: '파일함',
      subtitle: 'Drive · TBP · 판서 보관함',
      icon: Icons.folder_copy_rounded,
      accentColor: BodockColors.purple,
    ),
  ];

  @override
  State<TeacherConsoleShell> createState() => _TeacherConsoleShellState();
}

class _TeacherConsoleShellState extends State<TeacherConsoleShell> {
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex =
        widget.initialIndex.clamp(0, TeacherConsoleShell.tabs.length - 1);
  }

  void _selectTab(int index) {
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
  }

  Widget _buildActiveScreen() {
    switch (_selectedIndex) {
      case 0:
        return DashboardScreen(
          session: widget.session,
          onNavigateTab: _selectTab,
        );
      case 1:
        return MessageScreen(session: widget.session);
      case 2:
        return MealCallScreen(session: widget.session);
      case 3:
        return AssessmentNoticeScreen(session: widget.session);
      case 4:
        return TimetableAdjustmentScreen(session: widget.session);
      case 5:
        return TextbookLookupScreen(session: widget.session);
      case 6:
        return SpecialRoomScreen(session: widget.session);
      case 7:
        return FilesArchiveScreen(session: widget.session);
      default:
        return DashboardScreen(
          session: widget.session,
          onNavigateTab: _selectTab,
        );
    }
  }

  Widget _wrapWithReauthBanner(Widget child) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.session.needsReauthListenable,
      builder: (context, needsReauth, _) {
        if (!needsReauth) return child;
        return Column(
          children: [
            Material(
              color: BodockColors.warning.withValues(alpha: 0.16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.lock_clock_rounded,
                      color: BodockColors.warning,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '인증 세션이 만료되어 원격 동기화가 중지되었습니다. 다시 로그인해 주세요.',
                        style: TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.session.onRefreshAuthToken != null)
                      TextButton(
                        onPressed: () {
                          widget.session.effectiveAuthCoordinator
                              .refreshSingleFlight(
                            widget.session.onRefreshAuthToken!,
                          );
                        },
                        child: const Text('세션 갱신'),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop =
            constraints.maxWidth >= TeacherConsoleConstants.desktopBreakpoint;

        if (isDesktop) {
          return Scaffold(
            backgroundColor: BodockColors.background,
            body: Row(
              children: [
                _buildDesktopSidebar(),
                Expanded(
                  child: SafeArea(
                    child: _wrapWithReauthBanner(_buildActiveScreen()),
                  ),
                ),
              ],
            ),
          );
        }

        return Scaffold(
          backgroundColor: BodockColors.background,
          appBar: AppBar(
            backgroundColor: BodockColors.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            titleSpacing: 16,
            title: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [BodockColors.primary, BodockColors.cyan],
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.school_rounded,
                    color: Colors.white,
                    size: 17,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    BodockDomains.teacherConsoleHost,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(height: 1, color: BodockColors.border),
            ),
          ),
          body: SafeArea(child: _wrapWithReauthBanner(_buildActiveScreen())),
          bottomNavigationBar: _buildMobileBottomBar(),
        );
      },
    );
  }

  Widget _buildDesktopSidebar() {
    return Container(
      key: const Key('desktop_sidebar'),
      width: 260,
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(
          right: BorderSide(color: BodockColors.border, width: 1),
        ),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [BodockColors.primary, BodockColors.cyan],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: BodockColors.primary.withValues(alpha: 0.35),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.school_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Bodock-Teacher',
                          style: TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '교사용 통합 웹 콘솔 (${TeacherConsoleConstants.appVersion})',
                          style: TextStyle(
                            color: BodockColors.cyan,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: BodockColors.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                children: TeacherConsoleShell.tabs.map((tab) {
                  final selected = _selectedIndex == tab.index;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InkWell(
                      key: Key('sidebar_tab_${tab.index}'),
                      onTap: () => _selectTab(tab.index),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? BodockColors.primary.withValues(alpha: 0.18)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: selected
                                ? BodockColors.primary.withValues(alpha: 0.65)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              tab.icon,
                              size: 20,
                              color: selected
                                  ? BodockColors.cyan
                                  : BodockColors.textSecondary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tab.label,
                                    style: TextStyle(
                                      color: selected
                                          ? BodockColors.textPrimary
                                          : BodockColors.textSecondary,
                                      fontSize: 13.5,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    tab.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: selected
                                          ? BodockColors.cyan
                                              .withValues(alpha: 0.85)
                                          : BodockColors.textSecondary
                                              .withValues(alpha: 0.72),
                                      fontSize: 11,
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
                }).toList(),
              ),
            ),
            const Divider(height: 1, color: BodockColors.border),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: BodockColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.session.teacherName,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${widget.session.schoolName} · ${widget.session.homeroomGrade}-${widget.session.homeroomClass}',
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileBottomBar() {
    return Container(
      key: const Key('mobile_bottom_nav'),
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(top: BorderSide(color: BodockColors.border, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: TeacherConsoleShell.tabs.map((tab) {
                final selected = _selectedIndex == tab.index;
                return InkWell(
                  key: Key('mobile_tab_${tab.index}'),
                  onTap: () => _selectTab(tab.index),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 68),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? BodockColors.primary.withValues(alpha: 0.18)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          tab.icon,
                          size: 20,
                          color: selected
                              ? BodockColors.cyan
                              : BodockColors.textSecondary,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          tab.shortLabel,
                          style: TextStyle(
                            color: selected
                                ? BodockColors.textPrimary
                                : BodockColors.textSecondary,
                            fontSize: 10.5,
                            fontWeight:
                                selected ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }
}
