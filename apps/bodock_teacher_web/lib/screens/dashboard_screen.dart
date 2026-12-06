import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 1: 대시보드
/// - 오늘 교사 시간표 요약
/// - Cloud Connect OAuth/QR 바로가기 (https://boardest-cloud-connect.web.app)
/// - 빠른 작업 카드 (나머지 6개 탭 바로가기)
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    required this.session,
    required this.onNavigateTab,
  });

  final TeacherSession session;
  final ValueChanged<int> onNavigateTab;

  static const List<TeacherScheduleSlot> _todaySchedule = [
    TeacherScheduleSlot(
      period: 1,
      timeRange: '08:50 - 09:40',
      classLabel: '2학년 3반',
      subject: '공통수학 1',
      room: '2-3 교실',
      isHighlight: true,
    ),
    TeacherScheduleSlot(
      period: 2,
      timeRange: '09:50 - 10:40',
      classLabel: '2학년 5반',
      subject: '공통수학 1',
      room: '2-5 교실',
    ),
    TeacherScheduleSlot(
      period: 4,
      timeRange: '11:50 - 12:40',
      classLabel: '1학년 2반',
      subject: '통합과학',
      room: '과학실 A',
    ),
    TeacherScheduleSlot(
      period: 6,
      timeRange: '14:30 - 15:20',
      classLabel: '2학년 3반',
      subject: '정보',
      room: 'AI 정보실',
    ),
  ];

  void _openCloudConnectDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: BodockColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: BodockColors.border),
          ),
          title: const Row(
            children: [
              Icon(Icons.qr_code_2_rounded, color: BodockColors.cyan),
              SizedBox(width: 8),
              Text(
                'Cloud Connect OAuth / QR',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '교실 전자칠판(Bo-dock Class)과 Google Drive · 교사 계정을 즉시 페어링합니다.',
                style: TextStyle(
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
                  border: Border.all(
                    color: BodockColors.cyan.withValues(alpha: 0.45),
                  ),
                ),
                child: const SelectableText(
                  TeacherConsoleConstants.cloudConnectUrl,
                  style: TextStyle(
                    color: BodockColors.cyan,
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
                await Clipboard.setData(
                  const ClipboardData(
                    text: TeacherConsoleConstants.cloudConnectUrl,
                  ),
                );
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Cloud Connect 주소가 클립보드에 복사되었습니다.'),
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
        '${now.year}년 ${now.month}월 ${now.day}일 · ${session.schoolName}';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConsolePageHeader(
            icon: Icons.dashboard_rounded,
            title: '교사 대시보드',
            subtitle:
                '${session.teacherName} (${session.homeroomGrade}학년 ${session.homeroomClass}반 담임) · $dateHeader',
            accentColor: BodockColors.primary,
            trailing: const ConsoleBadge(
              label: 'ONLINE',
              color: BodockColors.success,
              icon: Icons.circle,
            ),
          ),
          const SizedBox(height: 18),
          _buildCloudConnectBanner(context),
          const SizedBox(height: 18),
          _buildQuickActionsGrid(),
          const SizedBox(height: 18),
          _buildTodayTimetableSummary(),
        ],
      ),
    );
  }

  Widget _buildCloudConnectBanner(BuildContext context) {
    return ConsoleCard(
      borderColor: BodockColors.cyan.withValues(alpha: 0.45),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 560;
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  ConsoleBadge(
                    label: 'CLOUD CONNECT',
                    color: BodockColors.cyan,
                    icon: Icons.cloud_done_rounded,
                  ),
                  SizedBox(width: 8),
                  ConsoleBadge(
                    label: 'OAuth · QR',
                    color: BodockColors.indigo,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Cloud Connect OAuth / QR 바로가기',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '전자칠판 QR 스캔 및 Google OAuth 연동으로 수업 자료와 교실 화면을 실시간 동기화합니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                TeacherConsoleConstants.cloudConnectUrl,
                style: TextStyle(
                  color: BodockColors.cyan.withValues(alpha: 0.92),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _openCloudConnectDialog(context),
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text(
                  'Cloud Connect 열기',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    const ClipboardData(
                      text: TeacherConsoleConstants.cloudConnectUrl,
                    ),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('URL 복사 완료: ${TeacherConsoleConstants.cloudConnectUrl}'),
                      backgroundColor: BodockColors.primaryDeep,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: BodockColors.cyan,
                  side: BorderSide(
                    color: BodockColors.cyan.withValues(alpha: 0.55),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.link_rounded, size: 17),
                label: const Text('링크 복사'),
              ),
            ],
          );

          if (isWide) {
            return Row(
              children: [
                Expanded(child: info),
                const SizedBox(width: 16),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              info,
              const SizedBox(height: 14),
              actions,
            ],
          );
        },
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
        desc: 'D-Day 일정 및 학교 행사 등록',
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
                onTap: () => onNavigateTab(item.tabIndex),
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
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.view_week_rounded,
                color: BodockColors.indigo,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '오늘 교사 시간표 요약',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => onNavigateTab(4),
                icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                label: const Text('시간표 조정'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ..._todaySchedule.map((slot) {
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
                    width: 48,
                    height: 36,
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
                    const ConsoleBadge(
                      label: '다음 수업',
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
