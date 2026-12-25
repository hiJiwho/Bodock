import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 6: 교과서 사진 검색
/// - `BodockTextbookLookupService` & `BodockTextbookCoverService` 연동
/// - 과목/출판사 검색, 표지 미리보기, 커스텀 이미지 URL 바인딩
class TextbookLookupScreen extends StatefulWidget {
  const TextbookLookupScreen({
    super.key,
    required this.session,
  });

  final TeacherSession session;

  @override
  State<TextbookLookupScreen> createState() => _TextbookLookupScreenState();
}

class _TextbookLookupScreenState extends State<TextbookLookupScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _customUrlCtrl = TextEditingController();

  List<BodockTextbookCatalogEntry> _results =
      BodockTextbookLookupService.builtInCatalog;
  BodockTextbookCatalogEntry _selected =
      BodockTextbookLookupService.builtInCatalog.first;
  Map<String, String> _boundCovers = {};
  bool _binding = false;

  @override
  void initState() {
    super.initState();
    _loadBoundCovers();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBoundCovers() async {
    final all = await BodockTextbookCoverService.loadAll();
    if (!mounted) return;
    setState(() => _boundCovers = all);
  }

  void _onSearchChanged(String query) {
    final matched = BodockTextbookLookupService.search(query);
    setState(() {
      _results = matched;
      if (matched.isNotEmpty && !matched.any((e) => e.id == _selected.id)) {
        _selected = matched.first;
      }
    });
  }

  static bool isAllowedCoverUrl(String raw) {
    if (raw.isEmpty) return true;
    if (RegExp(r'[\x00-\x1F\x7F\s]').hasMatch(raw)) return false;
    final uri = Uri.tryParse(raw);
    return uri != null &&
        uri.isScheme('https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  Future<void> _bindSelectedCover() async {
    final customUrl = _customUrlCtrl.text.trim();
    if (!isAllowedCoverUrl(customUrl)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('유효한 https:// 이미지 URL만 입력할 수 있습니다.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    setState(() => _binding = true);
    await BodockTextbookLookupService.bindCatalogEntry(
      _selected,
      customImageUrlOrPath: customUrl.isEmpty ? null : customUrl,
    );
    final updated = await BodockTextbookCoverService.loadAll();
    if (!mounted) return;
    setState(() {
      _boundCovers = updated;
      _binding = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_selected.subject} (${_selected.publisher}) 교과서 표지 바인딩 완료',
        ),
        backgroundColor: BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boundForSelected = BodockTextbookCoverService.matchFromMap(
      _boundCovers,
      _selected.subject,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ConsolePageHeader(
            icon: Icons.menu_book_rounded,
            title: '교과서 사진 검색',
            subtitle:
                'BodockTextbookLookupService 연동 · 과목/출판사 검색, 표지 미리보기, 커스텀 이미지 URL 바인딩',
            accentColor: BodockColors.cyan,
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('textbook_search_field'),
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  decoration: consoleInputDecoration(
                    label: '과목 · 교과서명 · 출판사 검색',
                    hint: '예: 수학, 비상교육, 미래엔, 정보',
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: BodockColors.cyan,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '검색 결과 ${_results.length}권',
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                if (_results.isEmpty)
                  const Text(
                    '일치하는 교과서가 없습니다. 다른 과목이나 출판사를 입력해 주세요.',
                    style: TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 13,
                    ),
                  )
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: _results.map((entry) {
                      final isSelected = entry.id == _selected.id;
                      final accent = Color(entry.accentColorArgb);
                      final isBound = BodockTextbookCoverService.matchFromMap(
                            _boundCovers,
                            entry.subject,
                          ) !=
                          null;
                      return InkWell(
                        key: Key('textbook_card_${entry.id}'),
                        onTap: () => setState(() => _selected = entry),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          width: 210,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: BodockColors.card,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected ? BodockColors.cyan : BodockColors.border,
                              width: isSelected ? 1.6 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${entry.schoolLevel} · ${entry.publisher}',
                                    style: const TextStyle(
                                      color: BodockColors.textSecondary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (isBound)
                                    const Icon(
                                      Icons.check_circle_rounded,
                                      color: BodockColors.success,
                                      size: 16,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                entry.title,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '과목: ${entry.subject}',
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            borderColor: BodockColors.cyan.withValues(alpha: 0.42),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 560;
                final preview = _buildCoverPreview(_selected, boundForSelected);
                final controls = _buildBindControls(boundForSelected);

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      preview,
                      const SizedBox(width: 20),
                      Expanded(child: controls),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: preview),
                    const SizedBox(height: 16),
                    controls,
                  ],
                );
              },
            ),
          ),
          if (_boundCovers.isNotEmpty) ...[
            const SizedBox(height: 16),
            ConsoleCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        '바인딩된 교과서 표지 목록',
                        style: TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 8),
                      ConsoleBadge(
                        label: '${_boundCovers.length}과목',
                        color: BodockColors.success,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ..._boundCovers.entries.map((e) {
                    final isGenerated = e.value.startsWith('data:image/svg+xml');
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: BodockColors.card,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: BodockColors.border),
                      ),
                      child: Row(
                        children: [
                          ConsoleBadge(
                            label: e.key,
                            color: BodockColors.cyan,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isGenerated
                                  ? '기본 생성 SVG 표지 바인딩됨'
                                  : e.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCoverPreview(
    BodockTextbookCatalogEntry entry,
    String? boundValue,
  ) {
    final accent = Color(entry.accentColorArgb);
    return Container(
      width: 180,
      height: 240,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [BodockColors.background, accent],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.28),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${entry.schoolLevel} · ${entry.publisher}',
            style: const TextStyle(
              color: BodockColors.cyan,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            entry.subject,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            entry.title,
            style: const TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          ConsoleBadge(
            label: boundValue != null ? '바인딩됨' : '표지 미리보기',
            color: boundValue != null ? BodockColors.success : BodockColors.cyan,
          ),
        ],
      ),
    );
  }

  Widget _buildBindControls(String? boundValue) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_selected.title} 표지 바인딩',
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '과목: ${_selected.subject} · 출판사: ${_selected.publisher} (${_selected.schoolLevel})',
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 12.5,
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('textbook_custom_url_field'),
          controller: _customUrlCtrl,
          decoration: consoleInputDecoration(
            label: '커스텀 이미지 URL (선택)',
            hint: 'https://example.com/textbook_cover.png (비우면 자동 표지 생성)',
          ),
        ),
        const SizedBox(height: 12),
        if (boundValue != null) ...[
          Text(
            boundValue.startsWith('data:image/svg+xml')
                ? '현재 바인딩: 자동 생성 Bo-dock SVG 표지'
                : '현재 바인딩 URL: $boundValue',
            style: const TextStyle(
              color: BodockColors.success,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
        ],
        FilledButton.icon(
          key: const Key('textbook_bind_button'),
          onPressed: _binding ? null : _bindSelectedCover,
          style: FilledButton.styleFrom(
            backgroundColor: BodockColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          icon: const Icon(Icons.bookmark_added_rounded, size: 18),
          label: Text(
            _binding ? '바인딩 중...' : '교과서 표지 바인딩',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}
