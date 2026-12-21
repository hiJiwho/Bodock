import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/teacher_console_models.dart';
import '../services/teacher_timetable_service.dart';
import '../widgets/backup_export_dialog.dart';
import '../widgets/console_widgets.dart';
import '../widgets/student_join_session_dialog.dart';

/// Timetable view mode on Tab 1 (대시보드).
enum DashboardTimetableMode {
  myTeaching,
  homeroomClass,
}

/// Tab 1: 대시보드
/// - Firebase OAuth (BodockDomains.loginPortalBaseUrl) &
///   Cloud Connect (BodockDomains.cloudConnectPortalUrl) 퀵런치 카드
/// - 빠른 작업 카드 (나머지 7개 탭 바로가기)
/// - `내 수업 시간표` / `담임 학급 시간표` 전환 토글 (실시간 컴시간/프로필 연동)
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.session,
    required this.onNavigateTab,
    this.timetableService,
    this.onOpenExternalUrl,
  });

  final TeacherSession session;
  final ValueChanged<int> onNavigateTab;
  final TeacherTimetableService? timetableService;
  final bool Function(String url)? onOpenExternalUrl;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashboardTimetableMode _timetableMode = DashboardTimetableMode.myTeaching;
  late final TeacherTimetableService _timetableService;
  late final bool _ownsTimetableService;
  List<TeacherScheduleSlot> _myTeachingSchedule = const [];
  List<TeacherScheduleSlot> _homeroomSchedule = const [];
  bool _timetableLoading = false;
  String? _timetableError;
  String _timetableSourceLabel = '';

  @override
  void initState() {
    super.initState();
    _ownsTimetableService = widget.timetableService == null;
    _timetableService = widget.timetableService ?? TeacherTimetableService();
    if (widget.session.hasSchoolProfile) {
      _loadTimetable();
    }
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.schoolCode != widget.session.schoolCode ||
        oldWidget.session.homeroomGrade != widget.session.homeroomGrade ||
        oldWidget.session.homeroomClass != widget.session.homeroomClass) {
      if (widget.session.hasSchoolProfile) {
        _loadTimetable();
      } else {
        setState(() {
          _myTeachingSchedule = const [];
          _homeroomSchedule = const [];
          _timetableError = null;
          _timetableLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    if (_ownsTimetableService) {
      _timetableService.dispose();
    }
    super.dispose();
  }

  Future<void> _loadTimetable() async {
    if (!widget.session.hasSchoolProfile) return;
    setState(() {
      _timetableLoading = true;
      _timetableError = null;
    });
    final res = await _timetableService.fetchTodayTimetable(
      session: widget.session,
    );
    if (!mounted) return;
    setState(() {
      _timetableLoading = false;
      _myTeachingSchedule = res.myTeachingSlots;
      _homeroomSchedule = res.homeroomSlots;
      _timetableSourceLabel = res.sourceLabel;
      _timetableError = res.errorMessage;
    });
  }

  void _launchQuickUrl(
    BuildContext context, {
    required String title,
    required String description,
    required String url,
    required IconData icon,
    required Color accent,
  }) {
    final opener = widget.onOpenExternalUrl ?? bodockWebOpenExternalUrl;
    final opened = opener(url);
    if (opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$title 페이지를 새 창에서 열었습니다.'),
          backgroundColor: BodockColors.primaryDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _openQuickLaunchDialog(
      context,
      title: title,
      description: description,
      url: url,
      icon: icon,
      accent: accent,
    );
  }

  void _openQuickLaunchDialog(
    BuildContext context, {
    required String title,
    required String description,
    required String url,
    required IconData icon,
    required Color accent,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: BodockColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: BodockColors.border),
          ),
          title: Row(
            children: [
              Icon(icon, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                style: const TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: SelectableText(
                  url,
                  style: TextStyle(
                    color: accent,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('닫기'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('$title 주소가 클립보드에 복사되었습니다.'),
                    backgroundColor: BodockColors.primary,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('주소 복사'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dateHeader =
        '${now.year}년 ${now.month}월 ${now.day}일 · ${widget.session.schoolName}';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConsolePageHeader(
            icon: Icons.dashboard_rounded,
            title: '교사 대시보드',
            subtitle:
                '${widget.session.teacherName} (${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반 담임) · $dateHeader',
            accentColor: BodockColors.primary,
            trailing: const ConsoleBadge(
              label: 'ONLINE · ${TeacherConsoleConstants.appVersion}',
              color: BodockColors.success,
              icon: Icons.circle,
            ),
          ),
          const SizedBox(height: 18),
          _buildAuthAndConnectQuickLaunchRow(context),
          const SizedBox(height: 18),
          _buildStudentJoinSessionCard(context),
          const SizedBox(height: 18),
          _buildQuickActionsGrid(),
          const SizedBox(height: 18),
          _buildTodayTimetableSummary(),
        ],
      ),
    );
  }

  Widget _buildAuthAndConnectQuickLaunchRow(BuildContext context) {
    final oauthCard = _buildQuickLaunchCard(
      context,
      cardKey: const Key('firebase_oauth_card'),
      badgeLabel: 'FIREBASE OAUTH',
      secondaryBadgeLabel: 'Google 인증',
      title: 'Firebase OAuth 교사 로그인',
      description: '교사용 Google 계정 · Drive 쓰기 권한 및 토큰 갱신을 안전하게 인증합니다. (도메인 오류 시 ${Uri.parse(BodockDomains.loginPortalFallbackUrl).host}로 자동 폴백됩니다.)',
      url: TeacherConsoleConstants.teacherOAuthUrl,
      accentColor: BodockColors.indigo,
      icon: Icons.verified_user_rounded,
      actionLabel: 'OAuth 열기',
    );

    final cloudConnectCard = _buildQuickLaunchCard(
      context,
      cardKey: const Key('cloud_connect_card'),
      badgeLabel: 'TEACHER · CLOUDDOCK',
      secondaryBadgeLabel: '교사 전용 · OTP/QR 발급',
      title: 'CloudDock 교사 모드 (OTP / QR 발급·제어)',
      description:
          '교사 전용 (Teacher Only): OTP·QR 세션을 발급·관리하고 교실 화면과 Google Drive를 제어합니다. (학생·학급은 코드 입력으로 참여·수신)',
      url: TeacherConsoleConstants.cloudConnectUrl,
      accentColor: BodockColors.cyan,
      icon: Icons.qr_code_scanner_rounded,
      actionLabel: 'Cloud Connect 열기',
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: oauthCard),
              const SizedBox(width: 14),
              Expanded(child: cloudConnectCard),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            oauthCard,
            const SizedBox(height: 14),
            cloudConnectCard,
          ],
        );
      },
    );
  }

  Widget _buildQuickLaunchCard(
    BuildContext context, {
    required Key cardKey,
    required String badgeLabel,
    required String secondaryBadgeLabel,
    required String title,
    required String description,
    required String url,
    required Color accentColor,
    required IconData icon,
    required String actionLabel,
  }) {
    return ConsoleCard(
      key: cardKey,
      borderColor: accentColor.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ConsoleBadge(
                label: badgeLabel,
                color: accentColor,
                icon: icon,
              ),
              ConsoleBadge(
                label: secondaryBadgeLabel,
                color: BodockColors.primary,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            url,
            style: TextStyle(
              color: accentColor.withValues(alpha: 0.92),
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _launchQuickUrl(
                  context,
                  title: title,
                  description: description,
                  url: url,
                  icon: icon,
                  accent: accentColor,
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: accentColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(icon, size: 17),
                label: Text(
                  actionLabel,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('URL 복사 완료: $url'),
                      backgroundColor: BodockColors.primaryDeep,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: accentColor,
                  side: BorderSide(color: accentColor.withValues(alpha: 0.55)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.link_rounded, size: 16),
                label: const Text('링크 복사'),
              ),
            ],
          ),
        ],
      ),
    );
  }


  Widget _buildStudentJoinSessionCard(BuildContext context) {
    return ConsoleCard(
      key: const Key('student_join_session_card'),
      borderColor: BodockColors.success.withValues(alpha: 0.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: BodockColors.success.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.qr_code_2_rounded,
              color: BodockColors.success,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ConsoleBadge(
                      label: 'STUDENT JOIN · 무가입',
                      color: BodockColors.success,
                      icon: Icons.groups_2_rounded,
                    ),
                    ConsoleBadge(
                      label: '6자리 코드 · QR',
                      color: BodockColors.primary,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  '학생 무가입 코드 · QR 실시간 참여 세션',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '개인 Google 계정·실명 수집 없이 6자리 코드와 닉네임만으로 OX·객관식·단답형 투표와 손들기에 참여합니다. (${BodockDomains.studentJoinBaseUrl})',
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            key: const Key('open_student_join_session_button'),
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => StudentJoinSessionDialog(
                  session: widget.session,
                ),
              );
            },
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.success,
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text(
              '참여 세션 열기',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsGrid() {
    final items = <({
      int tabIndex,
      String title,
      String desc,
      IconData icon,
      Color color,
    })>[
      (
        tabIndex: 1,
        title: '교실 쪽지 발송',
        desc: '학급별·전체 긴급 알림 전송',
        icon: Icons.mark_chat_unread_rounded,
        color: BodockColors.primary,
      ),
      (
        tabIndex: 2,
        title: '급식 호출 콘솔',
        desc: '1~3급식실 실시간 배식 호출',
        icon: Icons.campaign_rounded,
        color: BodockColors.orange,
      ),
      (
        tabIndex: 3,
        title: '수행평가 · 공지',
        desc: 'D-Day 일정 및 48시간 만료 공지',
        icon: Icons.assignment_turned_in_rounded,
        color: BodockColors.pink,
      ),
      (
        tabIndex: 4,
        title: '시간표 조정',
        desc: '보강 · 교체 · 자습 · 단축 반영',
        icon: Icons.swap_horiz_rounded,
        color: BodockColors.indigo,
      ),
      (
        tabIndex: 5,
        title: '교과서 사진 검색',
        desc: '과목·출판사 표지 바인딩',
        icon: Icons.menu_book_rounded,
        color: BodockColors.cyan,
      ),
      (
        tabIndex: 6,
        title: '특별실 관리',
        desc: '유형 0~3 설정 및 교실 예약',
        icon: Icons.meeting_room_rounded,
        color: BodockColors.success,
      ),
      (
        tabIndex: 7,
        title: '파일 · 판서함',
        desc: 'Drive · 32-hex TBP · 판서 관리',
        icon: Icons.folder_copy_rounded,
        color: BodockColors.purple,
      ),
      (
        tabIndex: -1,
        title: '데이터 백업 내보내기',
        desc: '설정·평가·쪽지·보강 JSON/CSV',
        icon: Icons.download_for_offline_rounded,
        color: BodockColors.cyan,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '빠른 작업',
          style: TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: items.map((item) {
            return SizedBox(
              width: 240,
              child: InkWell(
                key: item.tabIndex == -1
                    ? const Key('backup_export_action_card')
                    : null,
                onTap: () {
                  if (item.tabIndex == -1) {
                    showDialog<void>(
                      context: context,
                      builder: (_) => const BackupExportDialog(),
                    );
                  } else {
                    widget.onNavigateTab(item.tabIndex);
                  }
                },
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: BodockColors.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: item.color.withValues(alpha: 0.38),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: item.color.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(item.icon, color: item.color, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: const TextStyle(
                                color: BodockColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.desc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: BodockColors.textSecondary,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildTodayTimetableSummary() {
    final isMyTeaching = _timetableMode == DashboardTimetableMode.myTeaching;
    final activeSlots = isMyTeaching ? _myTeachingSchedule : _homeroomSchedule;
    final headerTitle = isMyTeaching
        ? '내 수업 시간표 요약'
        : '${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반 담임 학급 시간표';

    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.view_week_rounded,
                    color: BodockColors.indigo,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    headerTitle,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    key: const Key('timetable_mode_my_teaching'),
                    selected: isMyTeaching,
                    onSelected: (_) => setState(
                      () => _timetableMode = DashboardTimetableMode.myTeaching,
                    ),
                    label: const Text('내 수업 시간표'),
                    backgroundColor: BodockColors.card,
                    selectedColor: BodockColors.primary.withValues(alpha: 0.25),
                  ),
                  ChoiceChip(
                    key: const Key('timetable_mode_homeroom'),
                    selected: !isMyTeaching,
                    onSelected: (_) => setState(
                      () =>
                          _timetableMode = DashboardTimetableMode.homeroomClass,
                    ),
                    label: const Text('담임 학급 시간표'),
                    backgroundColor: BodockColors.card,
                    selectedColor: BodockColors.cyan.withValues(alpha: 0.25),
                  ),
                  TextButton.icon(
                    onPressed: () => widget.onNavigateTab(4),
                    icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                    label: const Text('시간표 조정'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_timetableSourceLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _timetableSourceLabel,
                style: const TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (_timetableLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                    SizedBox(height: 8),
                    Text(
                      '시간표를 불러오는 중입니다...',
                      style: TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_timetableError != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: BodockColors.danger.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: BodockColors.danger,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _timetableError!,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('timetable_retry_button'),
                    onPressed: _loadTimetable,
                    child: const Text('다시 시도'),
                  ),
                ],
              ),
            )
          else if (!widget.session.hasSchoolProfile)
            Container(
              key: const Key('timetable_unconfigured_banner'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BodockColors.border),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.school_outlined,
                    color: BodockColors.cyan,
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '학교·학급 프로필이 설정되지 않았습니다. 상단 Firebase OAuth 로그인 후 실시간 시간표가 표시됩니다.',
                      style: TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (activeSlots.isEmpty)
            Container(
              key: const Key('timetable_empty_banner'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BodockColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.event_available_rounded,
                    color: BodockColors.textSecondary,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isMyTeaching
                          ? '오늘 등록된 내 수업 시간표가 없습니다.'
                          : '${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반 시간표 데이터가 없습니다.',
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _loadTimetable,
                    child: const Text('새로고침'),
                  ),
                ],
              ),
            )
          else ...activeSlots.map((slot) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: slot.isHighlight
                      ? BodockColors.cyan.withValues(alpha: 0.7)
                      : BodockColors.border,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 36,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: (slot.isHighlight
                              ? BodockColors.cyan
                              : BodockColors.primary)
                          .withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${slot.period}교시',
                      style: TextStyle(
                        color: slot.isHighlight
                            ? BodockColors.cyan
                            : BodockColors.primary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${slot.subject} · ${slot.classLabel}',
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${slot.timeRange} · ${slot.room}',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (slot.isHighlight)
                    ConsoleBadge(
                      label: isMyTeaching ? '다음 수업' : '1교시 시작',
                      color: BodockColors.cyan,
                    ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
