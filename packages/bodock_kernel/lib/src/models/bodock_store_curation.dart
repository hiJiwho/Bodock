import 'package:flutter/material.dart';

import '../theme/bodock_design_system.dart';
import '../ui/bodock_module_launcher.dart';
import 'bodock_module.dart';

/// A classroom-purpose curation tag for the Bo-dock Module Store.
class BodockStoreTag {
  const BodockStoreTag({
    required this.id,
    required this.label,
    required this.icon,
    required this.synonyms,
  });

  final String id;
  final String label;
  final IconData icon;
  final List<String> synonyms;
}

/// A quick-explore shelf shown in the Store when no active filter/query is set.
class BodockStoreQuickSection {
  const BodockStoreQuickSection({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.moduleIds,
    this.tagId,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<String> moduleIds;
  final String? tagId;
}

/// Code-side classroom-purpose curation, tag matching, and search ranking engine
/// shared by `bodock_class` and `boteach` via [BodockStoreView].
///
/// Keeps Bo-dock and Codock strictly separated (Codock entries are never
/// surfaced in Bo-dock Store curation or search results).
class BodockStoreCuration {
  const BodockStoreCuration._();


  /// Subject curation tags (교과).
  static const List<BodockStoreTag> subjectTags = <BodockStoreTag>[
    BodockStoreTag(
      id: 'all_subjects',
      label: '전과목',
      icon: Icons.apps_rounded,
      synonyms: <String>['전과목', '공통', '전체'],
    ),
    BodockStoreTag(
      id: 'korean_english',
      label: '국어·영어',
      icon: Icons.menu_book_rounded,
      synonyms: <String>['국어', '영어', '읽기', '문서', '한글'],
    ),
    BodockStoreTag(
      id: 'math_science',
      label: '수학·과학',
      icon: Icons.calculate_rounded,
      synonyms: <String>['수학', '과학', '계산', '주사위', '점수'],
    ),
    BodockStoreTag(
      id: 'creative_homeroom',
      label: '창체·학급',
      icon: Icons.groups_rounded,
      synonyms: <String>['창체', '학급', '담임', '모둠', '급식', '자리'],
    ),
  ];

  /// Grade-band curation tags (학년).
  static const List<BodockStoreTag> gradeBandTags = <BodockStoreTag>[
    BodockStoreTag(
      id: 'all_grades',
      label: '전학년',
      icon: Icons.school_rounded,
      synonyms: <String>['전학년', '전체'],
    ),
    BodockStoreTag(
      id: 'elementary',
      label: '초등',
      icon: Icons.child_care_rounded,
      synonyms: <String>['초등', '초등학교'],
    ),
    BodockStoreTag(
      id: 'middle',
      label: '중등',
      icon: Icons.menu_book_outlined,
      synonyms: <String>['중등', '중학교'],
    ),
    BodockStoreTag(
      id: 'high',
      label: '고등',
      icon: Icons.workspace_premium_rounded,
      synonyms: <String>['고등', '고등학교'],
    ),
  ];

  /// Lesson-phase curation tags (차시·용도).
  static const List<BodockStoreTag> lessonPhaseTags = <BodockStoreTag>[
    BodockStoreTag(
      id: 'intro',
      label: '도입',
      icon: Icons.play_circle_outline_rounded,
      synonyms: <String>['도입', '출석', '시작', '발표자'],
    ),
    BodockStoreTag(
      id: 'activity',
      label: '전개·활동',
      icon: Icons.bolt_rounded,
      synonyms: <String>['전개', '활동', '수업', '타이머', '판서', '모둠'],
    ),
    BodockStoreTag(
      id: 'wrap_up',
      label: '정리·과제',
      icon: Icons.checklist_rounded,
      synonyms: <String>['정리', '과제', '수행평가', '메모'],
    ),
    BodockStoreTag(
      id: 'always_on',
      label: '상시·학급',
      icon: Icons.dashboard_rounded,
      synonyms: <String>['상시', '시간표', '급식', '시계'],
    ),
  ];

  /// Returns subject IDs for [m], falling back to module-ID heuristics when
  /// manifest JSON omits `subjects`.
  static List<String> subjectsForModule(BodockModuleManifest m) {
    if (m.subjects.isNotEmpty) return m.subjects;
    final id = normalizeId(m.id);
    if (id.contains('random') || id.contains('meal') || id.contains('noise') || id.contains('assessment')) {
      return const <String>['all_subjects', 'creative_homeroom'];
    }
    if (id.contains('hwp') || id.contains('pdf') || id.contains('textbook')) {
      return const <String>['all_subjects', 'korean_english'];
    }
    if (id.contains('scoreboard')) {
      return const <String>['all_subjects', 'math_science'];
    }
    return const <String>['all_subjects'];
  }

  /// Returns grade-band IDs for [m].
  static List<String> gradeBandsForModule(BodockModuleManifest m) {
    if (m.gradeBands.isNotEmpty) return m.gradeBands;
    final id = normalizeId(m.id);
    if (id.contains('noise') || id.contains('random') || id.contains('scoreboard')) {
      return const <String>['all_grades', 'elementary', 'middle'];
    }
    if (id.contains('pomodoro') || id.contains('assessment') || id.contains('hwp')) {
      return const <String>['all_grades', 'middle', 'high'];
    }
    return const <String>['all_grades', 'elementary', 'middle', 'high'];
  }

  /// Returns lesson-phase IDs for [m].
  static List<String> lessonPhasesForModule(BodockModuleManifest m) {
    if (m.lessonPhases.isNotEmpty) return m.lessonPhases;
    final id = normalizeId(m.id);
    if (id.contains('clock') || id.contains('timetable') || id.contains('meal')) {
      return const <String>['always_on'];
    }
    if (id.contains('random')) return const <String>['intro', 'activity'];
    if (id.contains('assessment') || id.contains('memo')) return const <String>['wrap_up'];
    return const <String>['activity'];
  }

  /// Curated classroom-purpose tags in teacher-friendly priority order.
  static const List<BodockStoreTag> purposeTags = <BodockStoreTag>[
    BodockStoreTag(
      id: 'timer',
      label: '타이머',
      icon: Icons.timer_rounded,
      synonyms: <String>[
        '타이머',
        'timer',
        '포모도로',
        'pomodoro',
        '루틴',
        'routine',
        '스톱워치',
        'stopwatch',
        '카운트다운',
        'countdown',
        '집중',
      ],
    ),
    BodockStoreTag(
      id: 'picker',
      label: '뽑기',
      icon: Icons.casino_rounded,
      synonyms: <String>[
        '뽑기',
        '랜덤',
        'random',
        '발표자',
        'presenter',
        '주사위',
        'dice',
        '추첨',
      ],
    ),
    BodockStoreTag(
      id: 'noise',
      label: '소음계',
      icon: Icons.graphic_eq_rounded,
      synonyms: <String>[
        '소음',
        '소음계',
        'noise',
        '데시벨',
        'decibel',
        'db',
        '측정기',
        '조용',
      ],
    ),
    BodockStoreTag(
      id: 'board',
      label: '판서',
      icon: Icons.draw_rounded,
      synonyms: <String>[
        '판서',
        '전자칠판',
        'whiteboard',
        'pen',
        'pendock',
        'pdf',
        '필기',
        '주석',
        'annotation',
        '칠판',
      ],
    ),
    BodockStoreTag(
      id: 'meal',
      label: '급식',
      icon: Icons.restaurant_rounded,
      synonyms: <String>[
        '급식',
        '식단',
        'meal',
        'eat',
        'eatdock',
        'eatcall',
        '알레르기',
        'allergy',
        '칼로리',
        '호출',
      ],
    ),
    BodockStoreTag(
      id: 'timetable',
      label: '시간표',
      icon: Icons.view_week_rounded,
      synonyms: <String>[
        '시간표',
        'timetable',
        '컴시간',
        'comcigan',
        '시정표',
      ],
    ),
    BodockStoreTag(
      id: 'calendar',
      label: '학사일정',
      icon: Icons.calendar_month_rounded,
      synonyms: <String>[
        '학사일정',
        '일정',
        'calendar',
        '공지',
        'notice',
        '월간',
        'd-day',
        '행사',
      ],
    ),
    BodockStoreTag(
      id: 'group',
      label: '모둠',
      icon: Icons.groups_rounded,
      synonyms: <String>[
        '모둠',
        '그룹',
        'group',
        'team',
        '점수판',
        'scoreboard',
        '보상',
        '편성',
        '팀',
      ],
    ),
    BodockStoreTag(
      id: 'memo',
      label: '메모',
      icon: Icons.sticky_note_2_rounded,
      synonyms: <String>[
        '메모',
        'memo',
        '알림보드',
        '포스트잇',
        'sticky',
        'noticeboard',
        '준비물',
        '당번',
      ],
    ),
    BodockStoreTag(
      id: 'clock',
      label: '시계',
      icon: Icons.schedule_rounded,
      synonyms: <String>[
        '시계',
        'clock',
        'ntp',
        '현재 시각',
        '종소리',
      ],
    ),
    BodockStoreTag(
      id: 'cloud_files',
      label: '클라우드/파일',
      icon: Icons.cloud_outlined,
      synonyms: <String>[
        '클라우드',
        'cloud',
        '파일',
        'file',
        'files',
        '드라이브',
        'drive',
        'usb',
        '업로드',
        'pptx',
        'hwp',
      ],
    ),
    BodockStoreTag(
      id: 'assessment',
      label: '수행평가',
      icon: Icons.task_alt_rounded,
      synonyms: <String>[
        '수행평가',
        '과제',
        'task',
        'taskdock',
        'assessment',
        '할일',
        '숙제',
      ],
    ),
    BodockStoreTag(
      id: 'message',
      label: '알림/메시지',
      icon: Icons.campaign_rounded,
      synonyms: <String>[
        '메시지',
        '쪽지',
        '알림',
        'msg',
        'classmsg',
        'broadcast',
        '긴급',
      ],
    ),
    BodockStoreTag(
      id: 'calc',
      label: '계산기',
      icon: Icons.calculate_rounded,
      synonyms: <String>[
        '계산기',
        'calculator',
        'calc',
        '공학',
        '단위',
        '변환',
        '수학',
      ],
    ),
    BodockStoreTag(
      id: 'media_search',
      label: '검색/영상',
      icon: Icons.play_circle_outline_rounded,
      synonyms: <String>[
        '검색',
        'search',
        '브라우저',
        '영상',
        'video',
        '유튜브',
        'youtube',
      ],
    ),
  ];

  static final Map<String, BodockStoreTag> _tagById = <String, BodockStoreTag>{
    for (final tag in purposeTags) tag.id: tag,
  };

  /// Explicit canonical-ID -> purpose-tag IDs table.
  static const Map<String, List<String>> _explicitTagsByCanonicalId =
      <String, List<String>>{
    'timer-web': <String>['timer', 'clock'],
    'pomodoro-timer': <String>['timer', 'clock'],
    'class-routine-timer': <String>['timer', 'clock'],
    'clock': <String>['clock', 'timer'],
    'random': <String>['picker', 'group'],
    'team-scoreboard': <String>['group'],
    'noise': <String>['noise'],
    'pendock': <String>['board'],
    'pdf-pen': <String>['board', 'cloud_files'],
    'meal': <String>['meal'],
    'meal-call': <String>['meal', 'message'],
    'calendar': <String>['calendar', 'message'],
    'assessment': <String>['assessment', 'calendar'],
    'memo': <String>['memo'],
    'cloud': <String>['cloud_files'],
    'drive-manager': <String>['cloud_files'],
    'files': <String>['cloud_files'],
    'class-msg': <String>['message'],
    'calculator': <String>['calc'],
    'search': <String>['media_search'],
    'video': <String>['media_search'],
    'teacher-hub': <String>['message'],
    'timetable': <String>['timetable'],
    'neis': <String>['meal', 'calendar'],
    'scheduler': <String>['timetable', 'clock'],
    'school': <String>['timetable'],
    'class-messaging': <String>['message', 'meal'],
    'cloud-core': <String>['cloud_files', 'assessment'],
    'files-core': <String>['cloud_files'],
    'pen-tools': <String>['board'],
    'pdf-viewer': <String>['board', 'cloud_files'],
    'office-overlay': <String>['board', 'cloud_files'],
    'tbp-viewer': <String>['board', 'cloud_files'],
    'webview': <String>['media_search'],
  };

  /// Popular & classroom-purpose quick-explore sections.
  static const List<BodockStoreQuickSection> quickExploreSections =
      <BodockStoreQuickSection>[
    BodockStoreQuickSection(
      id: 'popular',
      title: '인기 교실 도구',
      subtitle: '매일 수업에서 가장 많이 쓰는 핵심 모듈',
      icon: Icons.auto_awesome_rounded,
      moduleIds: <String>['clock', 'random', 'pendock', 'meal', 'memo', 'noise'],
    ),
    BodockStoreQuickSection(
      id: 'timer_focus',
      title: '타이머 · 집중 루틴',
      subtitle: '포모도로, 단계별 수업 타이머, 시계',
      icon: Icons.timer_rounded,
      tagId: 'timer',
      moduleIds: <String>[
        'pomodoro-timer',
        'class-routine-timer',
        'timer-web',
        'clock',
      ],
    ),
    BodockStoreQuickSection(
      id: 'group_activity',
      title: '수업 참여 · 모둠 활동',
      subtitle: '랜덤 발표자 뽑기, 모둠 점수판, 소음계',
      icon: Icons.groups_rounded,
      tagId: 'group',
      moduleIds: <String>['random', 'team-scoreboard', 'noise', 'pendock'],
    ),
    BodockStoreQuickSection(
      id: 'school_life',
      title: '학교 생활 · 자료 관리',
      subtitle: '급식, 학사일정, 수행평가, 메모, 클라우드',
      icon: Icons.school_rounded,
      moduleIds: <String>['meal', 'calendar', 'assessment', 'memo', 'cloud'],
    ),
  ];

  static BodockStoreTag? tagById(String id) => _tagById[id];

  /// Normalizes a raw module ID into canonical store form.
  static String normalizeId(String rawId) {
    final canonical = BodockModuleLauncher.normalizeModuleId(rawId);
    final normalized = canonical
        .trim()
        .toLowerCase()
        .replaceAll('_', '-')
        .replaceFirst(RegExp(r'^(mod-|sys-|first-|second-|third-)'), '')
        .replaceAll(RegExp(r'-(teacher|student|class)$'), '');
    return switch (normalized) {
      'taskdock' => 'assessment',
      'eatdock' => 'meal',
      'eatcall' || 'mealcall' => 'meal-call',
      'msgdock' || 'classmsg' => 'class-msg',
      'clockdock' => 'clock',
      'clouddock' => 'cloud',
      'filesdock' => 'files',
      'calcdock' => 'calculator',
      'randomdock' => 'random',
      'board-tools' => 'pendock',
      _ => normalized,
    };
  }

  /// Defensive check: Bo-dock and Codock must remain strictly separated.
  static bool isExcludedCodockModule(BodockModuleManifest m) {
    final displayName = bodockDisplayName(m.id, fallback: m.name);
    final displayDesc = bodockDisplayDescription(m.id, fallback: m.description);
    final hay =
        '${m.id} ${m.name} $displayName ${m.description} $displayDesc '
        '${m.resolvedDeveloperName} ${m.category}'.toLowerCase();
    return hay.contains('codock') ||
        hay.contains('co-dock') ||
        hay.contains('co_dock') ||
        hay.contains('코독');
  }

  static final RegExp _shortAsciiSynPattern = RegExp(r'^[a-z0-9]{1,3}$');

  static bool _matchesSynonym(String haystack, String rawSyn) {
    final syn = rawSyn.toLowerCase().trim();
    if (syn.isEmpty) return false;
    if (syn == '시간') {
      // Avoid false-tagging '시간표' (timetable) as '시계' (clock).
      final withoutTimetable = haystack.replaceAll('시간표', '');
      return withoutTimetable.contains('시간');
    }
    if (_shortAsciiSynPattern.hasMatch(syn)) {
      return RegExp(
        '(^|[^a-z0-9])${RegExp.escape(syn)}([^a-z0-9]|\$)',
      ).hasMatch(haystack);
    }
    return haystack.contains(syn);
  }

  /// Returns all curated classroom-purpose tags for [m], combining the
  /// explicit canonical-ID table with metadata-based matching for dynamic or
  /// third-party modules.
  static List<BodockStoreTag> tagsForModule(BodockModuleManifest m) {
    final canonical = normalizeId(m.id);
    final matchedIds = <String>{};

    final explicit = _explicitTagsByCanonicalId[canonical];
    if (explicit != null) {
      matchedIds.addAll(explicit);
    }

    final displayName = bodockDisplayName(m.id, fallback: m.name).toLowerCase();
    final displayDesc =
        bodockDisplayDescription(m.id, fallback: m.description).toLowerCase();
    final haystack =
        '${m.id.toLowerCase()} $canonical ${m.name.toLowerCase()} $displayName '
        '${m.description.toLowerCase()} $displayDesc ${m.category.toLowerCase()}';

    for (final tag in purposeTags) {
      if (matchedIds.contains(tag.id)) continue;
      for (final syn in tag.synonyms) {
        if (_matchesSynonym(haystack, syn)) {
          matchedIds.add(tag.id);
          break;
        }
      }
    }

    // Preserve canonical tag order.
    return purposeTags
        .where((tag) => matchedIds.contains(tag.id))
        .toList(growable: false);
  }

  /// Returns whether [m] matches the curated tag with [tagId].
  static bool moduleHasTag(BodockModuleManifest m, String tagId) {
    return tagsForModule(m).any((t) => t.id == tagId);
  }

  /// Computes a deterministic search relevance score for [m] given [rawQuery].
  ///
  /// Hierarchy (higher is better; `0` means no match):
  /// 1. Exact name / ID match (1000)
  /// 2. Prefix name / ID match (700)
  /// 3. Substring name / ID match (500)
  /// 4. Exact tag label / synonym match (350) or partial tag match (260)
  /// 5. Description / category / developer match (120)
  /// Small tie-breakers (+15 widget, +10 first-party, +5 role match) never
  /// override the primary match tier.
  static int searchScore(
    BodockModuleManifest m,
    String rawQuery, {
    String? currentRole,
  }) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return 0;

    final tokens =
        q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return 0;

    final displayName = bodockDisplayName(m.id, fallback: m.name).toLowerCase();
    final rawName = m.name.toLowerCase();
    final canonicalId = normalizeId(m.id);
    final rawId = m.id.toLowerCase();
    final displayDesc =
        bodockDisplayDescription(m.id, fallback: m.description).toLowerCase();
    final rawDesc = m.description.toLowerCase();
    final category = m.category.toLowerCase();
    final developer = m.resolvedDeveloperName.toLowerCase();
    final tags = tagsForModule(m);

    int totalScore = 0;
    for (final token in tokens) {
      int tokenScore = 0;

      // Tier 1a: Exact name or ID match.
      if (displayName == token ||
          rawName == token ||
          canonicalId == token ||
          rawId == token) {
        tokenScore = 1000;
      } else if (displayName.startsWith(token) ||
          rawName.startsWith(token) ||
          canonicalId.startsWith(token) ||
          rawId.startsWith(token)) {
        // Tier 1b: Prefix name or ID match.
        tokenScore = 700;
      } else if (displayName.contains(token) ||
          rawName.contains(token) ||
          canonicalId.contains(token) ||
          rawId.contains(token)) {
        // Tier 2: Substring name or ID match.
        tokenScore = 500;
      }

      // Tier 3: Tag label / synonym match.
      int tagScore = 0;
      for (final tag in tags) {
        final label = tag.label.toLowerCase();
        if (label == token ||
            tag.synonyms.any((s) => s.toLowerCase() == token)) {
          tagScore = 350;
          break;
        }
        if (label.contains(token) ||
            tag.synonyms.any((s) => s.toLowerCase().contains(token))) {
          if (tagScore < 260) tagScore = 260;
        }
      }
      if (tagScore > tokenScore) {
        tokenScore = tagScore;
      }

      // Tier 4: Description / category / developer match.
      if (tokenScore == 0 &&
          (displayDesc.contains(token) ||
              rawDesc.contains(token) ||
              category.contains(token) ||
              developer.contains(token))) {
        tokenScore = 120;
      }

      // Multi-token AND semantics: every token must match something.
      if (tokenScore == 0) return 0;
      totalScore += tokenScore;
    }

    // Small tie-breakers (max +30, strictly below tier gaps).
    if (m.hasWidget) totalScore += 15;
    if (m.layer == BodockLayer.firstmod) totalScore += 10;
    if (currentRole != null && m.supportsRole(currentRole)) totalScore += 5;

    return totalScore;
  }

  /// Filters [modules] by optional [selectedTagId] and [query], excludes any
  /// Codock entries, and sorts matches by descending [searchScore] when [query]
  /// is non-empty.
  static List<BodockModuleManifest> filterAndRank(
    List<BodockModuleManifest> modules, {
    String query = '',
    String? selectedTagId,
    String? selectedSubjectId,
    String? selectedGradeBandId,
    String? selectedLessonPhaseId,
    String? currentRole,
    Set<String> keepExcludedIds = const {},
  }) {
    final trimmedQuery = query.trim();
    final scored = <({BodockModuleManifest module, int score})>[];

    for (final m in modules) {
      if (isExcludedCodockModule(m) && !keepExcludedIds.contains(m.id)) continue;
      if (selectedTagId != null &&
          selectedTagId.isNotEmpty &&
          !moduleHasTag(m, selectedTagId)) {
        continue;
      }
      if (selectedSubjectId != null &&
          selectedSubjectId.isNotEmpty &&
          !subjectsForModule(m).contains(selectedSubjectId)) {
        continue;
      }
      if (selectedGradeBandId != null &&
          selectedGradeBandId.isNotEmpty &&
          !gradeBandsForModule(m).contains(selectedGradeBandId)) {
        continue;
      }
      if (selectedLessonPhaseId != null &&
          selectedLessonPhaseId.isNotEmpty &&
          !lessonPhasesForModule(m).contains(selectedLessonPhaseId)) {
        continue;
      }
      if (trimmedQuery.isNotEmpty) {
        final score = searchScore(m, trimmedQuery, currentRole: currentRole);
        if (score <= 0) continue;
        scored.add((module: m, score: score));
      } else {
        scored.add((module: m, score: 0));
      }
    }

    if (trimmedQuery.isNotEmpty) {
      scored.sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        final byLayer =
            _layerPriority(b.module.layer).compareTo(_layerPriority(a.module.layer));
        if (byLayer != 0) return byLayer;
        final nameA = bodockDisplayName(a.module.id, fallback: a.module.name);
        final nameB = bodockDisplayName(b.module.id, fallback: b.module.name);
        return nameA.compareTo(nameB);
      });
    }

    return scored.map((e) => e.module).toList(growable: false);
  }

  static int _layerPriority(BodockLayer layer) => switch (layer) {
        BodockLayer.firstmod => 3,
        BodockLayer.secondmod => 2,
        BodockLayer.thirdmod => 1,
        BodockLayer.sysmod => 0,
      };
}
