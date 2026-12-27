import 'package:flutter/material.dart';

import '../evc/bodock_bdm_spec.dart' show BodockModuleIds;
import 'bodock_accessibility_theme.dart';

/// Bodock Design System — Obsidian Carbon + Electric Cobalt / Cyan / Indigo.
/// Distinct visual identity engineered specifically for Bodock microkernel apps.
abstract final class BodockColors {
  static const Color background = Color(0xFF0A0D14);
  static const Color surface = Color(0xFF111726);
  static const Color card = Color(0xFF151E30);
  static const Color elevated = Color(0xFF192236);
  static const Color border = Color(0xFF26334D);

  static const Color primary = Color(0xFF3B82F6);
  static const Color primaryDeep = Color(0xFF2563EB);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color indigo = Color(0xFF818CF8);

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);

  static const Color success = Color(0xFF10B981);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFF43F5E);
  static const Color orange = Color(0xFFF97316);
  static const Color purple = Color(0xFFA855F7);
  static const Color pink = Color(0xFFEC4899);
}

/// Unified dark surface tokens shared by modules, store, timetable, and shell chrome.
/// All body text colors maintain WCAG AA (>= 4.5:1) contrast on [surface] and [bg].
abstract final class BodockSurfaceTokens {
  static const Color bg = BodockColors.background;
  static const Color surface = BodockColors.surface;
  static const Color surfaceAlt = BodockColors.card;
  static const Color outline = BodockColors.border;
  static const Color textPrimary = BodockColors.textPrimary;
  static const Color textSecondary = BodockColors.textSecondary;
  static const Color accent = BodockColors.cyan;
  static const Color accentSoft = BodockColors.elevated;
  static const Color success = BodockColors.success;
  static const Color warning = BodockColors.warning;
  static const Color danger = BodockColors.danger;
  static const Color onAccent = BodockColors.background;
}

/// Offline-bundled Korean font family registered in `bodock_kernel` (`NotoSansKR-Regular.otf`).
/// Prevents CanvasKit on web from lazily fetching 121 Noto Sans KR chunks from `fonts.gstatic.com`,
/// which caused first-frame tofu (`□`) or permanent tofu behind school firewalls.
const String bodockKoreanFontFamily = 'packages/bodock_kernel/BodockNotoSansKR';

/// Ordered Korean-capable fallback chain used by both kernel and app themes.
const List<String> bodockKoreanFontFallback = <String>[
  'packages/bodock_kernel/BodockNotoSansKR',
  'SiwonhanSeolreim',
  'Noto Sans KR',
  'Malgun Gothic',
  'Apple SD Gothic Neo',
  'sans-serif',
];

/// Shared typography scale tailored for classroom interactive displays and tablets.
abstract final class BodockTextStyles {
  static const TextStyle titleLarge = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textPrimary,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );
  static const TextStyle title = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textPrimary,
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );
  static const TextStyle sectionTitle = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textPrimary,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );
  static const TextStyle body = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textPrimary,
    fontSize: 18,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );
  static const TextStyle bodyMuted = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textSecondary,
    fontSize: 18,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );
  static const TextStyle subtitle = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textSecondary,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.35,
  );
  static const TextStyle label = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textPrimary,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );
  static const TextStyle caption = TextStyle(
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    color: BodockSurfaceTokens.textSecondary,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );
}

/// Returns the shared Material 3 ThemeData for Bodock kernel screens.
ThemeData bodockThemeData({
  bool highContrast = false,
  bool boldText = false,
}) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: bodockKoreanFontFamily,
    fontFamilyFallback: bodockKoreanFontFallback,
    colorScheme: ColorScheme.fromSeed(
      seedColor: BodockColors.primary,
      brightness: Brightness.dark,
      primary: BodockColors.primary,
      secondary: BodockColors.cyan,
      tertiary: BodockColors.indigo,
      surface: BodockColors.surface,
    ),
    scaffoldBackgroundColor: BodockColors.background,
    cardColor: BodockColors.card,
    dividerColor: BodockColors.border,
  );
  return bodockApplyAccessibility(
    base,
    highContrast: highContrast,
    boldText: boldText,
    accentColor: BodockColors.cyan,
  );
}

/// Brand specification for every Bodock module and system plugin.
class BodockPluginBrand {
  const BodockPluginBrand({
    required this.id,
    required this.displayName,
    required this.tagline,
    required this.gradientStart,
    required this.gradientEnd,
    required this.icon,
    this.badgeText,
  });

  final String id;
  final String displayName;
  final String tagline;
  final Color gradientStart;
  final Color gradientEnd;
  final IconData icon;
  final String? badgeText;

  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [gradientStart, gradientEnd],
      );

  /// BDK-R52-06: single source of truth for the cloud-core alias subtitle so
  /// `cloud-core`/`sys-rtdb`/`sys-drive` can never drift apart again (R48/R49).
  static const String cloudCoreAliasTagline =
      'Google Drive · RTDB 실시간 클라우드 동기화 코어';

  static const Map<String, BodockPluginBrand> registry = {
    'mod-clock': BodockPluginBrand(
      id: 'mod-clock',
      displayName: 'ClockDock',
      tagline: '실시간 시계 · 교시 진행 · 타이머',
      gradientStart: Color(0xFF06B6D4),
      gradientEnd: Color(0xFF3B82F6),
      icon: Icons.schedule_rounded,
    ),
    'mod-timetable': BodockPluginBrand(
      id: 'mod-timetable',
      displayName: 'TimetableDock',
      tagline: '실시간 컴시간 · 나이스 시간표',
      gradientStart: Color(0xFF6366F1),
      gradientEnd: Color(0xFF8B5CF6),
      icon: Icons.view_week_rounded,
    ),
    'mod-meal': BodockPluginBrand(
      id: 'mod-meal',
      displayName: 'EatDock',
      tagline: '오늘·내일 급식 · 알레르기 필터',
      gradientStart: Color(0xFFF59E0B),
      gradientEnd: Color(0xFFEF4444),
      icon: Icons.restaurant_rounded,
    ),
    'cloud': BodockPluginBrand(
      id: 'cloud',
      displayName: 'CloudDock',
      tagline: 'QR 클라우드 · 교과서 · 수업 자료',
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF22D3EE),
      icon: Icons.cloud_done_rounded,
    ),
    'mod-cloud': BodockPluginBrand(
      id: 'mod-cloud',
      displayName: 'CloudDock',
      tagline: 'QR 클라우드 · 교과서 · 수업 자료',
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF22D3EE),
      icon: Icons.cloud_done_rounded,
    ),
    'mod-mealcall-teacher': BodockPluginBrand(
      id: 'mod-mealcall-teacher',
      displayName: 'MealCallDock',
      tagline: '교사용 실시간 급식 호출 · RTDB 연동',
      gradientStart: Color(0xFFF97316),
      gradientEnd: Color(0xFFEF4444),
      icon: Icons.campaign_rounded,
      badgeText: 'CALL',
    ),
    'mod-msgdock-teacher': BodockPluginBrand(
      id: 'mod-msgdock-teacher',
      displayName: 'MsgDock',
      tagline: '교사용 교실 쪽지 · 긴급 알림 전송',
      gradientStart: Color(0xFF3B82F6),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.mark_chat_unread_rounded,
      badgeText: 'MSG',
    ),
    'mod-assessment-teacher': BodockPluginBrand(
      id: 'mod-assessment-teacher',
      displayName: 'TaskDock · 교사',
      tagline: '교사용 수행평가 출제 · 학급 RTDB 동기화',
      gradientStart: Color(0xFFEC4899),
      gradientEnd: Color(0xFF8B5CF6),
      icon: Icons.assignment_add,
      badgeText: 'TASK',
    ),
    'mod-assessment': BodockPluginBrand(
      id: 'mod-assessment',
      displayName: 'TaskDock',
      tagline: '수행평가 D-Day · 학급 알림장',
      gradientStart: Color(0xFFEC4899),
      gradientEnd: Color(0xFFF43F5E),
      icon: Icons.task_alt_rounded,
    ),
    'mod-pendock': BodockPluginBrand(
      id: 'mod-pendock',
      displayName: 'PenDock',
      tagline: '전자칠판 판서 · 1·2·4분할 · 도형·레이저',
      gradientStart: Color(0xFF10B981),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.draw_rounded,
    ),
    'mod-board-tools': BodockPluginBrand(
      id: 'mod-board-tools',
      displayName: '판서 도구 (구버전)',
      tagline: '전자칠판 판서 · 형광펜 · 다중 페이지',
      gradientStart: Color(0xFF10B981),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.draw_rounded,
    ),
    'mod-randomdock': BodockPluginBrand(
      id: 'mod-randomdock',
      displayName: 'RandomDock',
      tagline: '랜덤 발표자 뽑기 · 수업 주사위',
      gradientStart: Color(0xFFA855F7),
      gradientEnd: Color(0xFF6366F1),
      icon: Icons.casino_rounded,
    ),
    'mod-filesdock': BodockPluginBrand(
      id: 'mod-filesdock',
      displayName: 'FilesDock',
      tagline: 'PDF · TBP · PPT · HWP 통합 문서 허브',
      gradientStart: Color(0xFF0EA5E9),
      gradientEnd: Color(0xFF64748B),
      icon: Icons.folder_open_rounded,
    ),
    'mod-teacher': BodockPluginBrand(
      id: 'mod-teacher',
      displayName: 'TeacherDock',
      tagline: '교사 컨트롤 센터 · 학교 관리 플러그인',
      gradientStart: Color(0xFF3B82F6),
      gradientEnd: Color(0xFF4F46E5),
      icon: Icons.school_rounded,
    ),
    'mod-student': BodockPluginBrand(
      id: 'mod-student',
      displayName: 'StudentDock',
      tagline: '학생 대시보드 · 집중 포모도로',
      gradientStart: Color(0xFF14B8A6),
      gradientEnd: Color(0xFF0EA5E9),
      icon: Icons.backpack_rounded,
    ),
    'sys-pdf': BodockPluginBrand(
      id: 'sys-pdf',
      displayName: 'PDF 판서 뷰어',
      tagline: 'Bodock 시스템 PDF 판서 뷰어',
      gradientStart: Color(0xFFEF4444),
      gradientEnd: Color(0xFFB91C1C),
      icon: Icons.picture_as_pdf_rounded,
      badgeText: 'PDF',
    ),
    'pdf-pen': BodockPluginBrand(
      id: 'pdf-pen',
      displayName: 'PDF 판서 (구버전)',
      tagline: 'Bodock 시스템 PDF 판서 뷰어',
      gradientStart: Color(0xFFEF4444),
      gradientEnd: Color(0xFFB91C1C),
      icon: Icons.picture_as_pdf_rounded,
      badgeText: 'PDF',
    ),
    'sys-tbp': BodockPluginBrand(
      id: 'sys-tbp',
      displayName: 'TBP 교과서 뷰어',
      tagline: 'TextBook Pro 스마트 교과서 엔진',
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF3B82F6),
      icon: Icons.menu_book_rounded,
      badgeText: 'TBP',
    ),
    'sys-ppt-overlay': BodockPluginBrand(
      id: 'sys-ppt-overlay',
      displayName: 'PPT 판서 오버레이',
      tagline: '슬라이드 · 프레젠테이션 판서 오버레이',
      gradientStart: Color(0xFFF97316),
      gradientEnd: Color(0xFFEA580C),
      icon: Icons.slideshow_rounded,
      badgeText: 'PPT',
    ),
    'sys-hwp': BodockPluginBrand(
      id: 'sys-hwp',
      displayName: '한글(HWP) 문서 뷰어',
      tagline: '한글(HWP/HWPX) 문서 뷰어 엔진',
      gradientStart: Color(0xFF0EA5E9),
      gradientEnd: Color(0xFF0284C7),
      icon: Icons.description_rounded,
      badgeText: 'HWP',
    ),
    'second-layer': BodockPluginBrand(
      id: 'second-layer',
      displayName: 'WebDock 웹 컨테이너',
      tagline: '인앱 임베디드 웹뷰 엔진',
      gradientStart: Color(0xFF6366F1),
      gradientEnd: Color(0xFF4F46E5),
      icon: Icons.language_rounded,
      badgeText: 'WEB',
    ),
    'sys-store': BodockPluginBrand(
      id: 'sys-store',
      displayName: 'Bodock 스토어',
      tagline: '모듈 스토어 & 자동 업데이트',
      gradientStart: Color(0xFF3B82F6),
      gradientEnd: Color(0xFF22D3EE),
      icon: Icons.storefront_rounded,
      badgeText: 'SYS',
    ),
    'sys-auth': BodockPluginBrand(
      id: 'sys-auth',
      displayName: '인증 엔진',
      tagline: 'Stegano OTP & OAuth 인증',
      gradientStart: Color(0xFF4F46E5),
      gradientEnd: Color(0xFF6366F1),
      icon: Icons.verified_user_rounded,
      badgeText: 'SYS',
    ),
    'cloud-core': BodockPluginBrand(
      id: 'cloud-core',
      displayName: '클라우드 코어',
      tagline: cloudCoreAliasTagline,
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.cloud_sync_rounded,
      badgeText: 'SYS',
    ),
    'sys-rtdb': BodockPluginBrand(
      id: 'sys-rtdb',
      // BDK-R48-01 (slot3 14차): legacy sys-rtdb is canonicalized to cloud-core;
      // show the unified cloud-core display name on every store/drawer card.
      // BDK-R51-01 (slot3 16·17차): the catalog merge can pick any of the three
      // cloud-core aliases (`cloud-core`/`sys-rtdb`/`sys-drive`) depending on
      // registry load order and installed manifests, so every alias carries the
      // same canonical subtitle and gradient/icon — the store card never flips
      // its subtitle between rounds.
      displayName: '클라우드 코어',
      tagline: cloudCoreAliasTagline,
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.cloud_sync_rounded,
      badgeText: 'SYS',
    ),
    'sys-drive': BodockPluginBrand(
      id: 'sys-drive',
      // BDK-R51-01: same canonical cloud-core subtitle/visuals as `cloud-core`
      // and `sys-rtdb` so alias merge order cannot change the card subtitle.
      displayName: '클라우드 코어',
      tagline: cloudCoreAliasTagline,
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF06B6D4),
      icon: Icons.cloud_sync_rounded,
      badgeText: 'SYS',
    ),
    'sys-neis': BodockPluginBrand(
      id: 'sys-neis',
      displayName: 'NEIS · 컴시간 연동',
      tagline: '급식 · 시간표 실시간 엔진',
      gradientStart: Color(0xFF3B82F6),
      gradientEnd: Color(0xFF818CF8),
      icon: Icons.calendar_month_rounded,
      badgeText: 'SYS',
    ),
    'sys-school': BodockPluginBrand(
      id: 'sys-school',
      displayName: '학교 프로필 관리',
      tagline: '학교 설정 · 시정표 관리 엔진',
      gradientStart: Color(0xFF4F46E5),
      gradientEnd: Color(0xFF3B82F6),
      icon: Icons.account_balance_rounded,
      badgeText: 'SYS',
    ),
    'store': BodockPluginBrand(
      id: 'store',
      displayName: 'Bodock 스토어',
      tagline: '모듈 스토어 & 자동 업데이트',
      gradientStart: Color(0xFF0EA5E9),
      gradientEnd: Color(0xFF2563EB),
      icon: Icons.storefront_rounded,
    ),
    'drive-manager': BodockPluginBrand(
      id: 'drive-manager',
      displayName: 'DriveManager',
      tagline: '교사용 드라이브 관리',
      gradientStart: Color(0xFF0284C7),
      gradientEnd: Color(0xFF0D9488),
      icon: Icons.drive_folder_upload_rounded,
    ),
    'memo': BodockPluginBrand(
      id: 'memo',
      displayName: 'MemoDock',
      tagline: '교실 대형 알림 메모보드',
      gradientStart: Color(0xFFF59E0B),
      gradientEnd: Color(0xFFD97706),
      icon: Icons.sticky_note_2_rounded,
    ),
    'noise': BodockPluginBrand(
      id: 'noise',
      displayName: 'NoiseDock',
      tagline: '교실 소음 측정기',
      gradientStart: Color(0xFFEC4899),
      gradientEnd: Color(0xFFDB2777),
      icon: Icons.graphic_eq_rounded,
    ),
    'otp-passkey': BodockPluginBrand(
      id: 'otp-passkey',
      displayName: 'OtpPasskey',
      tagline: 'OTP & 패스키 인증',
      gradientStart: Color(0xFF4F46E5),
      gradientEnd: Color(0xFF0EA5E9),
      icon: Icons.key_rounded,
    ),
    'pc-sync': BodockPluginBrand(
      id: 'pc-sync',
      displayName: 'PC 연동',
      tagline: 'PC 화면 · 파일 연동',
      gradientStart: Color(0xFF0891B2),
      gradientEnd: Color(0xFF2563EB),
      icon: Icons.desktop_windows_rounded,
    ),
    'search': BodockPluginBrand(
      id: 'search',
      displayName: 'SearchDock',
      tagline: '교실 통합 검색 브라우저',
      gradientStart: Color(0xFF2563EB),
      gradientEnd: Color(0xFF7C3AED),
      icon: Icons.travel_explore_rounded,
    ),
    'video': BodockPluginBrand(
      id: 'video',
      displayName: 'VideoDock',
      tagline: '수업 영상 플레이어',
      gradientStart: Color(0xFFE11D48),
      gradientEnd: Color(0xFFF97316),
      icon: Icons.play_circle_fill_rounded,
    ),
    'class-monitor': BodockPluginBrand(
      id: 'class-monitor',
      displayName: '교실 모니터',
      tagline: '실시간 학급 상태 모니터링',
      gradientStart: Color(0xFF0D9488),
      gradientEnd: Color(0xFF22C55E),
      icon: Icons.monitor_heart_rounded,
    ),
    'dday': BodockPluginBrand(
      id: 'dday',
      displayName: '디데이',
      tagline: '시험 · 행사 D-Day 카운트다운',
      gradientStart: Color(0xFFF43F5E),
      gradientEnd: Color(0xFFEC4899),
      icon: Icons.event_available_rounded,
    ),
    'dictionary': BodockPluginBrand(
      id: 'dictionary',
      displayName: '사전',
      tagline: '국어 · 영어 통합 사전',
      gradientStart: Color(0xFF7C3AED),
      gradientEnd: Color(0xFF6366F1),
      icon: Icons.menu_book_rounded,
    ),
    'poll': BodockPluginBrand(
      id: 'poll',
      displayName: '실시간 투표',
      tagline: '학급 즉석 투표 · 의견 수집',
      gradientStart: Color(0xFF10B981),
      gradientEnd: Color(0xFF0EA5E9),
      icon: Icons.poll_rounded,
    ),
    'seat-chart': BodockPluginBrand(
      id: 'seat-chart',
      displayName: '자리배치',
      tagline: '교실 자리 배치 · 랜덤 변경',
      gradientStart: Color(0xFF6366F1),
      gradientEnd: Color(0xFFA855F7),
      icon: Icons.event_seat_rounded,
    ),
    'scoreboard': BodockPluginBrand(
      id: 'scoreboard',
      displayName: '점수판',
      tagline: '모둠별 점수 · 보드 게임판',
      gradientStart: Color(0xFFEA580C),
      gradientEnd: Color(0xFFF59E0B),
      icon: Icons.scoreboard_rounded,
    ),
    'calendar': BodockPluginBrand(
      id: 'calendar',
      displayName: '학사일정',
      tagline: '학사일정 · 교내 공지',
      gradientStart: Color(0xFF14B8A6),
      gradientEnd: Color(0xFF3B82F6),
      icon: Icons.calendar_month_rounded,
    ),
  };

  /// Deprecated hidden legacy aliases (old DriveManager name) that must never
  /// resolve to the canonical `cloud` (CloudDock) brand.
  static bool isDeprecatedBrandAlias(String lowerAlias) {
    return lowerAlias == 'drive-manager' ||
        lowerAlias == 'mod-drive-manager' ||
        lowerAlias == 'drive_manager' ||
        lowerAlias == 'mod_drive_manager' ||
        lowerAlias == 'drivemanager' ||
        lowerAlias == 'mod-drivemanager';
  }

  /// Resolves the brand for [moduleId], with a clean Cobalt/Indigo fallback.
  static BodockPluginBrand of(String moduleId, {String? fallbackName}) {
    final normalized = moduleId.trim().toLowerCase();
    var direct = registry[normalized];
    if (direct == null) {
      final canonical = BodockModuleIds.canonicalize(normalized).toLowerCase();
      direct = registry[canonical];
    }
    if (direct == null) {
      // v3 canonical IDs (e.g. `clock`) resolve through legacy aliases (`mod-clock`),
      // skipping deprecated hidden legacy aliases like `drive-manager` so canonical
      // `cloud` never resolves to `DriveManager`.
      for (final alias in BodockModuleIds.aliasesFor(normalized)) {
        final lower = alias.toLowerCase();
        if (isDeprecatedBrandAlias(lower)) continue;
        direct = registry[lower];
        if (direct != null) break;
      }
    }
    if (direct != null) return direct;

    if (normalized.startsWith('sys-')) {
      return BodockPluginBrand(
        id: moduleId,
        displayName: fallbackName ?? moduleId,
        tagline: 'Bodock 시스템 플러그인',
        gradientStart: BodockColors.primaryDeep,
        gradientEnd: BodockColors.indigo,
        icon: Icons.settings_suggest_rounded,
        badgeText: 'SYS',
      );
    }

    if (normalized.contains('web') ||
        normalized.contains('canva') ||
        normalized.contains('youtube') ||
        normalized.startsWith('second-')) {
      return BodockPluginBrand(
        id: moduleId,
        displayName: fallbackName ?? moduleId,
        tagline: 'Bodock 웹 컨테이너 모듈',
        gradientStart: const Color(0xFF6366F1),
        gradientEnd: const Color(0xFF4F46E5),
        icon: Icons.language_rounded,
        badgeText: 'WEB',
      );
    }

    // 브랜드 미등록 모듈은 정규 ID 해시로 고유 색상 배정 (동일 파란 4칸 반복 방지)
    final canonical = BodockModuleIds.canonicalize(normalized);
    const palettes = <(Color, Color)>[
      (Color(0xFF0EA5E9), Color(0xFF2563EB)),
      (Color(0xFF6366F1), Color(0xFFA855F7)),
      (Color(0xFF10B981), Color(0xFF0D9488)),
      (Color(0xFFF59E0B), Color(0xFFEA580C)),
      (Color(0xFFEC4899), Color(0xFFF43F5E)),
      (Color(0xFF0891B2), Color(0xFF14B8A6)),
      (Color(0xFF7C3AED), Color(0xFF4F46E5)),
      (Color(0xFF22C55E), Color(0xFF0EA5E9)),
    ];
    final hash = canonical.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7FFFFFFF);
    final pair = palettes[hash % palettes.length];
    return BodockPluginBrand(
      id: moduleId,
      displayName: fallbackName ?? moduleId,
      tagline: 'Bodock 모듈',
      gradientStart: pair.$1,
      gradientEnd: pair.$2,
      icon: Icons.widgets_rounded,
    );
  }
}

/// Returns the canonical Bodock display name for [moduleId].
String bodockDisplayName(String moduleId, {String? fallback}) {
  final normalized = moduleId.trim().toLowerCase();
  BodockPluginBrand? brand = BodockPluginBrand.registry[normalized];
  if (brand == null) {
    final canonical = BodockModuleIds.canonicalize(normalized).toLowerCase();
    brand = BodockPluginBrand.registry[canonical];
  }
  if (brand == null) {
    for (final alias in BodockModuleIds.aliasesFor(normalized)) {
      final lower = alias.toLowerCase();
      if (BodockPluginBrand.isDeprecatedBrandAlias(lower)) continue;
      brand = BodockPluginBrand.registry[lower];
      if (brand != null) break;
    }
  }
  if (brand != null) return brand.displayName;
  if (fallback != null && fallback.trim().isNotEmpty) return fallback.trim();
  return moduleId;
}

/// Distinctive Bodock colorful gradient squircle logo with crisp vector icon
/// and optional plugin badge (PDF / TBP / PPT / HWP / WEB).
class BodockPluginLogo extends StatelessWidget {
  const BodockPluginLogo({
    super.key,
    required this.moduleId,
    this.size = 44,
    this.showBadge = true,
  });

  final String moduleId;
  final double size;
  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    final brand = BodockPluginBrand.of(moduleId);
    final radius = size * 0.28;
    final badgeText = brand.badgeText;
    final hasBadge = showBadge && badgeText != null && badgeText.isNotEmpty;
    final displayBadge = hasBadge ? badgeText : null;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: brand.gradient,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.24),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: brand.gradientStart.withValues(alpha: 0.34),
                  blurRadius: size * 0.28,
                  offset: Offset(0, size * 0.1),
                ),
              ],
            ),
            child: Center(
              child: Icon(
                brand.icon,
                size: size * (hasBadge ? 0.48 : 0.56),
                color: Colors.white,
              ),
            ),
          ),
          if (displayBadge != null)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: size >= 40 ? 5 : 3.5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: BodockColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: brand.gradientStart.withValues(alpha: 0.85),
                    width: 1,
                  ),
                ),
                child: Text(
                  displayBadge,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: size >= 40 ? 8.5 : 7.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                    height: 1.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Crisp Bodock top bar used across every module view with explicit Back button,
/// branded [BodockPluginLogo], module title/subtitle, and trailing actions.
class BodockModuleHeader extends StatelessWidget {
  const BodockModuleHeader({
    super.key,
    required this.moduleId,
    this.title,
    this.subtitle,
    this.onBack,
    this.trailing = const [],
    this.badge,
  });

  final String moduleId;
  final String? title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> trailing;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final brand = BodockPluginBrand.of(moduleId, fallbackName: title);
    final rawTitle = title?.trim() ?? '';
    final effectiveTitle =
        rawTitle.isNotEmpty ? rawTitle : brand.displayName;
    final rawSubtitle = subtitle?.trim() ?? '';
    final effectiveSubtitle =
        rawSubtitle.isNotEmpty ? rawSubtitle : brand.tagline;

    final badgeWidget = badge;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: brand.gradientStart.withValues(alpha: 0.34),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Tooltip(
            message: '뒤로가기',
            child: InkWell(
              onTap: onBack ?? () => Navigator.of(context).maybePop(),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: BodockColors.elevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BodockColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: BodockColors.textPrimary,
                      size: 16,
                    ),
                    SizedBox(width: 4),
                    Text(
                      '뒤로',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          BodockPluginLogo(moduleId: moduleId, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        effectiveTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    if (badgeWidget != null) ...[
                      const SizedBox(width: 8),
                      badgeWidget,
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  effectiveSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (trailing.isNotEmpty) ...[
            const SizedBox(width: 8),
            ...trailing,
          ],
        ],
      ),
    );
  }
}

/// Returns a localized Korean description for [moduleId] when registered in
/// [BodockPluginBrand.registry] (preventing stale English descriptions on
/// installed module cards), falling back to [fallback] for custom modules.
String bodockDisplayDescription(String moduleId, {String fallback = ''}) {
  final normalized = moduleId.trim().toLowerCase();
  // BDK-R51-01: a legacy alias (e.g. `sys-rtdb`/`sys-drive`) resolves through
  // its canonical brand first (`cloud-core`) so the representative subtitle is
  // identical regardless of which alias id won the catalog merge. Deprecated
  // hidden aliases (`drive-manager` …) keep their own legacy brand entry.
  BodockPluginBrand? direct;
  if (normalized.isNotEmpty &&
      !BodockPluginBrand.isDeprecatedBrandAlias(normalized)) {
    final canonicalLower =
        BodockModuleIds.canonicalize(normalized).toLowerCase();
    if (canonicalLower != normalized) {
      direct = BodockPluginBrand.registry[canonicalLower];
    }
  }
  direct ??= BodockPluginBrand.registry[normalized];
  if (direct == null) {
    for (final alias in BodockModuleIds.aliasesFor(normalized)) {
      final lower = alias.toLowerCase();
      if (BodockPluginBrand.isDeprecatedBrandAlias(lower)) continue;
      direct = BodockPluginBrand.registry[lower];
      if (direct != null) break;
    }
  }
  if (direct != null && direct.tagline.trim().isNotEmpty) {
    return direct.tagline;
  }
  final cleanFallback = fallback.trim();
  if (cleanFallback.isNotEmpty) {
    final hasKorean = RegExp(r'[가-힣]').hasMatch(cleanFallback);
    if (hasKorean) return cleanFallback;
  }
  final resolved = BodockPluginBrand.of(moduleId).tagline.trim();
  return resolved.isNotEmpty ? resolved : cleanFallback;
}
