import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../theme/bodock_design_system.dart';
import '../services/bodock_error_sanitizer.dart';
import 'bodock_integrated_module_view.dart';

class _SearchProvider {
  const _SearchProvider({
    required this.id,
    required this.label,
    required this.urlTemplate,
  });

  final String id;
  final String label;
  final String urlTemplate;

  String buildUrl(String query) =>
      urlTemplate.replaceAll('{q}', Uri.encodeQueryComponent(query));
}

/// Native Flutter UI for SearchDock (교실 통합 검색).
class BodockSearchPanel extends StatefulWidget {
  const BodockSearchPanel({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BodockSearchPanel> createState() => _BodockSearchPanelState();
}

class _BodockSearchPanelState extends State<BodockSearchPanel> {
  static const String _historyPrefsKey = 'bodock_search_history_v1';
  static const int _maxQueryLength = 200;
  static const int _maxHistoryItems = 10;

  static const List<_SearchProvider> _providers = <_SearchProvider>[
    _SearchProvider(
      id: 'google',
      label: 'Google',
      urlTemplate: 'https://www.google.com/search?q={q}',
    ),
    _SearchProvider(
      id: 'naver',
      label: 'Naver',
      urlTemplate: 'https://search.naver.com/search.naver?query={q}',
    ),
    _SearchProvider(
      id: 'wiki',
      label: '위키백과',
      urlTemplate: 'https://ko.wikipedia.org/w/index.php?search={q}',
    ),
    _SearchProvider(
      id: 'ebs',
      label: 'EBS',
      urlTemplate: 'https://www.ebsi.co.kr/ebs/pot/potg/searchTotal.ebs?searchWord={q}',
    ),
  ];

  final TextEditingController _queryController = TextEditingController();
  String _selectedProviderId = 'google';
  String _query = '';
  List<String> _recentQueries = <String>[];

  /// True once the user records or clears history, so a slow initial
  /// [SharedPreferences] load can never discard that newer state.
  bool _historyMutated = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  String _boundQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= _maxQueryLength) return trimmed;
    return trimmed.substring(0, _maxQueryLength).trim();
  }

  List<String> _mergeHistory(List<String> primary, List<String> secondary) {
    final seen = <String>{};
    final merged = <String>[];
    for (final candidate in <String>[...primary, ...secondary]) {
      final clean = bodockSanitizeDisplayText(candidate, fallback: '').trim();
      if (clean.isEmpty) continue;
      if (!seen.add(clean.toLowerCase())) continue;
      merged.add(clean);
      if (merged.length >= _maxHistoryItems) break;
    }
    return merged;
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        debugPrint(
          '[BodockSearchPanel] Ignoring search history with unexpected shape: ${decoded.runtimeType}',
        );
        return;
      }
      final stored = decoded
          .map((e) => bodockSanitizeDisplayText(e?.toString(), fallback: ''))
          .map(_boundQuery)
          .where((e) => e.isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() {
        _recentQueries = _historyMutated
            ? _mergeHistory(_recentQueries, stored)
            : _mergeHistory(stored, const <String>[]);
      });
    } catch (err) {
      debugPrint(
        '[BodockSearchPanel] Failed to load search history: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_historyPrefsKey, jsonEncode(_recentQueries));
    } catch (err) {
      debugPrint(
        '[BodockSearchPanel] Failed to save search history: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  void _recordQuery(String q) {
    final bounded = _boundQuery(q);
    if (bounded.isEmpty) return;
    final lower = bounded.toLowerCase();
    setState(() {
      _historyMutated = true;
      _recentQueries = <String>[
        bounded,
        ..._recentQueries.where((e) => e.toLowerCase() != lower),
      ].take(_maxHistoryItems).toList();
    });
    unawaited(_saveHistory());
  }

  void _clearHistory() {
    setState(() {
      _historyMutated = true;
      _recentQueries = <String>[];
    });
    unawaited(_saveHistory());
  }

  void _applyRecentQuery(String q) {
    final bounded = _boundQuery(q);
    _queryController.value = TextEditingValue(
      text: bounded,
      selection: TextSelection.collapsed(offset: bounded.length),
    );
    setState(() => _query = bounded);
  }

  void _launchWebSearch([String? providerId]) {
    final q = _boundQuery(_queryController.text);
    if (q.isEmpty) return;
    _recordQuery(q);
    final targetId = providerId ?? _selectedProviderId;
    final provider = _providers.firstWhere(
      (p) => p.id == targetId,
      orElse: () => _providers.first,
    );
    final url = provider.buildUrl(q);
    bool opened = false;
    try {
      opened = bodockWebOpenExternalUrl(url);
    } catch (err) {
      debugPrint(
        '[BodockSearchPanel] Failed to open search URL: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
    if (!opened && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('${provider.label} 검색 링크 준비됨: $q'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  List<BodockModuleManifest> _matchingModules(String q) {
    final normalized = q.trim().toLowerCase();
    final source = widget.manager.installedAppsForCurrentRole.isNotEmpty
        ? widget.manager.installedAppsForCurrentRole
        : widget.manager.allCatalogModules
            .where((m) => !m.isService && m.supportsRole(widget.manager.userRole))
            .toList();
    if (normalized.isEmpty) return source.take(8).toList();
    return source.where((m) {
      final brand = BodockPluginBrand.of(m.id, fallbackName: m.name);
      final name = bodockDisplayName(m.id, fallback: m.name).toLowerCase();
      final desc = bodockSanitizeDisplayText(m.description, fallback: '')
          .toLowerCase();
      return name.contains(normalized) ||
          m.id.toLowerCase().contains(normalized) ||
          brand.tagline.toLowerCase().contains(normalized) ||
          desc.contains(normalized);
    }).take(12).toList();
  }

  List<Map<String, dynamic>> _matchingTasks(String q) {
    final normalized = q.trim().toLowerCase();
    final tasks = widget.manager.classroomTasks;
    if (normalized.isEmpty) return const <Map<String, dynamic>>[];
    return tasks.where((t) {
      final title = bodockSanitizeDisplayText(t['title']?.toString(), fallback: '')
          .toLowerCase();
      final subject =
          bodockSanitizeDisplayText(t['subject']?.toString(), fallback: '')
              .toLowerCase();
      return title.contains(normalized) || subject.contains(normalized);
    }).take(8).toList();
  }

  @override
  Widget build(BuildContext context) {
    final modules = _matchingModules(_query);
    final tasks = _matchingTasks(_query);

    return ListView(
      key: const Key('bodock_search_panel'),
      padding: const EdgeInsets.only(top: 24, bottom: 28),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.travel_explore_rounded,
                    color: Color(0xFF3B82F6),
                    size: 22,
                  ),
                  SizedBox(width: 8),
                  Text('교실 통합 검색', style: BodockTextStyles.title),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('bodock_search_input'),
                      controller: _queryController,
                      maxLength: _maxQueryLength,
                      onChanged: (v) => setState(() => _query = v),
                      onSubmitted: (_) => _launchWebSearch(),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: '앱 · 수행평가 · 웹 검색어를 입력하세요',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                tooltip: '검색어 지우기',
                                onPressed: () {
                                  _queryController.clear();
                                  setState(() => _query = '');
                                },
                                icon: const Icon(Icons.close_rounded, size: 18),
                              )
                            : null,
                        filled: true,
                        fillColor: BodockSurfaceTokens.surfaceAlt,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: BodockSurfaceTokens.accent,
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('bodock_search_submit_button'),
                    onPressed: _query.trim().isEmpty ? null : _launchWebSearch,
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('웹 검색'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final provider in _providers)
                    ChoiceChip(
                      key: Key('bodock_search_provider_${provider.id}'),
                      label: Text(provider.label),
                      selected: _selectedProviderId == provider.id,
                      onSelected: (_) {
                        setState(() => _selectedProviderId = provider.id);
                        if (_query.trim().isNotEmpty) {
                          _launchWebSearch(provider.id);
                        }
                      },
                    ),
                ],
              ),
              if (_recentQueries.isNotEmpty) ...[
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '최근 검색어',
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextButton(
                      key: const Key('bodock_search_clear_history'),
                      onPressed: _clearHistory,
                      child: const Text('지우기'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in _recentQueries)
                      ActionChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(
                            q,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        onPressed: () => _applyRecentQuery(q),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  _query.trim().isEmpty
                      ? '빠른 앱 실행'
                      : '앱 · 모듈 검색 결과 (${modules.length})',
                  style: BodockTextStyles.sectionTitle,
                ),
              ),
              const SizedBox(height: 10),
              if (modules.isEmpty)
                const Text(
                  '일치하는 교실 앱이 없습니다. 상단의 Google · Naver · 위키백과 · EBS로 웹 검색을 실행할 수 있습니다.',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 13,
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mod in modules)
                      ActionChip(
                        avatar: Icon(
                          BodockPluginBrand.of(mod.id, fallbackName: mod.name)
                              .icon,
                          size: 16,
                        ),
                        label: Text(
                          bodockDisplayName(mod.id, fallback: mod.name),
                        ),
                        onPressed: () =>
                            unawaited(widget.manager.syscalls.openModule(mod.id)),
                      ),
                  ],
                ),
              if (tasks.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  '수행평가 · 과제 (${tasks.length})',
                  style: BodockTextStyles.sectionTitle,
                ),
                const SizedBox(height: 8),
                for (final task in tasks)
                  Material(
                    color: Colors.transparent,
                    child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.assignment_outlined,
                      size: 18,
                      color: BodockSurfaceTokens.accent,
                    ),
                    title: Text(
                      bodockSanitizeDisplayText(
                        task['title']?.toString(),
                        fallback: '과제',
                      ),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: bodockSanitizeDisplayText(
                              task['subject']?.toString(),
                              fallback: '',
                            ).isNotEmpty
                        ? Text(
                            bodockSanitizeDisplayText(
                              task['subject']?.toString(),
                              fallback: '',
                            ),
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 12,
                            ),
                          )
                        : null,
                    onTap: () => unawaited(
                      widget.manager.syscalls.openModule('assessment'),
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
}
