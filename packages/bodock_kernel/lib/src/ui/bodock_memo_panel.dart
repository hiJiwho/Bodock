import 'dart:async';
import 'package:flutter/material.dart';
import '../runtime/bodock_module_manager.dart';
import '../syscalls/bodock_syscalls.dart';
import '../theme/bodock_design_system.dart';

class _BodockMemoItem {
  const _BodockMemoItem({
    required this.id,
    required this.title,
    required this.body,
    required this.pinned,
    required this.colorKey,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String body;
  final bool pinned;
  final String colorKey;
  final String updatedAt;

  _BodockMemoItem copyWith({
    String? title,
    String? body,
    bool? pinned,
    String? colorKey,
    String? updatedAt,
  }) {
    return _BodockMemoItem(
      id: id,
      title: title ?? this.title,
      body: body ?? this.body,
      pinned: pinned ?? this.pinned,
      colorKey: colorKey ?? this.colorKey,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'body': body,
        'pinned': pinned,
        'colorKey': colorKey,
        'updatedAt': updatedAt,
      };

  static _BodockMemoItem? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    final title = (raw['title'] ?? '').toString().trim();
    final body = (raw['body'] ?? '').toString().trim();
    if (title.isEmpty && body.isEmpty) return null;
    return _BodockMemoItem(
      id: id,
      title: title.isEmpty ? '제목 없음' : title,
      body: body,
      pinned: raw['pinned'] == true,
      colorKey: (raw['colorKey'] ?? 'amber').toString(),
      updatedAt: (raw['updatedAt'] ?? '').toString(),
    );
  }
}

/// Native Flutter UI for MemoDock (수업 메모장).
class BodockMemoPanel extends StatefulWidget {
  const BodockMemoPanel({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BodockMemoPanel> createState() => _BodockMemoPanelState();
}

class _BodockMemoPanelState extends State<BodockMemoPanel> {
  static const String _kvNamespace = 'mod-memo';
  static const String _kvKey = 'notes_v1';

  static const Map<String, Color> _palette = <String, Color>{
    'amber': Color(0xFFF59E0B),
    'cyan': Color(0xFF06B6D4),
    'emerald': Color(0xFF10B981),
    'indigo': Color(0xFF6366F1),
    'rose': Color(0xFFF43F5E),
  };

  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<BodockKvChange>? _kvSub;
  Future<void> _persistQueue = Future<void>.value();
  int _loadGen = 0;
  List<_BodockMemoItem> _notes = <_BodockMemoItem>[];
  bool _loading = true;
  bool _pinnedOnly = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _subscribeKvChanges();
    unawaited(_loadNotes());
  }

  @override
  void didUpdateWidget(covariant BodockMemoPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _kvSub?.cancel();
      _subscribeKvChanges();
      unawaited(_loadNotes());
    }
  }

  void _subscribeKvChanges() {
    _kvSub = widget.manager.syscalls.kvChanges.listen((change) {
      if (change.namespace == _kvNamespace && change.key == _kvKey) {
        unawaited(_loadNotes());
      }
    });
  }

  @override
  void dispose() {
    _kvSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadNotes() async {
    final gen = ++_loadGen;
    try {
      final raw = await widget.manager.syscalls.kvGet(_kvNamespace, _kvKey);
      final parsed = <_BodockMemoItem>[];
      if (raw is List) {
        for (final entry in raw) {
          final item = _BodockMemoItem.fromJson(entry);
          if (item != null) parsed.add(item);
        }
      }
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _notes = parsed;
        _loading = false;
      });
    } catch (err) {
      debugPrint('[BodockMemoPanel] loadNotes failed: $err');
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
      });
    }
  }

  Future<void> _persistNotes({List<_BodockMemoItem>? rollbackSnapshot}) {
    final payload = _notes.map((e) => e.toJson()).toList(growable: false);
    _persistQueue = _persistQueue.then((_) async {
      try {
        await widget.manager.syscalls.kvSet(_kvNamespace, _kvKey, payload);
      } catch (err) {
        debugPrint('[BodockMemoPanel] persistNotes failed: $err');
        if (!mounted) return;
        if (rollbackSnapshot != null) {
          setState(() => _notes = rollbackSnapshot);
        }
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('메모를 저장하지 못했습니다. 저장 공간을 확인한 뒤 다시 시도해 주세요.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    });
    return _persistQueue;
  }

  Future<void> _openEditor({_BodockMemoItem? existing}) async {
    final initialTitle =
        existing?.title == '제목 없음' ? '' : (existing?.title ?? '');
    final result = await showDialog<_BodockMemoEditorResult>(
      context: context,
      builder: (ctx) => _BodockMemoEditorDialog(
        isEditing: existing != null,
        initialTitle: initialTitle,
        initialBody: existing?.body ?? '',
        initialPinned: existing?.pinned ?? false,
        initialColorKey: existing?.colorKey ?? 'amber',
        palette: _palette,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    final title = result.title;
    final body = result.body;
    final pinned = result.pinned;
    final colorKey = result.colorKey;
    if (title.isEmpty && body.isEmpty) return;

    final prevNotes = List<_BodockMemoItem>.from(_notes);
    final nowIso = DateTime.now().toIso8601String();
    setState(() {
      if (existing == null) {
        _notes = <_BodockMemoItem>[
          _BodockMemoItem(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            title: title.isEmpty ? '제목 없음' : title,
            body: body,
            pinned: pinned,
            colorKey: colorKey,
            updatedAt: nowIso,
          ),
          ..._notes,
        ];
      } else {
        _notes = _notes
            .map(
              (n) => n.id == existing.id
                  ? n.copyWith(
                      title: title.isEmpty ? '제목 없음' : title,
                      body: body,
                      pinned: pinned,
                      colorKey: colorKey,
                      updatedAt: nowIso,
                    )
                  : n,
            )
            .toList();
      }
    });
    unawaited(_persistNotes(rollbackSnapshot: prevNotes));
  }

  void _togglePin(_BodockMemoItem note) {
    final prevNotes = List<_BodockMemoItem>.from(_notes);
    setState(() {
      _notes = _notes
          .map((n) => n.id == note.id ? n.copyWith(pinned: !n.pinned) : n)
          .toList();
    });
    unawaited(_persistNotes(rollbackSnapshot: prevNotes));
  }

  void _deleteNote(_BodockMemoItem note) {
    final prevNotes = List<_BodockMemoItem>.from(_notes);
    setState(() {
      _notes = _notes.where((n) => n.id != note.id).toList();
    });
    unawaited(_persistNotes(rollbackSnapshot: prevNotes));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('메모를 삭제했습니다.'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '실행 취소',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                if (_notes.every((n) => n.id != note.id)) {
                  _notes = [note, ..._notes];
                }
              });
              unawaited(_persistNotes());
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = _query.trim().toLowerCase();
    final filtered = _notes.where((n) {
      if (_pinnedOnly && !n.pinned) return false;
      if (normalizedQuery.isEmpty) return true;
      return n.title.toLowerCase().contains(normalizedQuery) ||
          n.body.toLowerCase().contains(normalizedQuery);
    }).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });

    return ListView(
      key: const Key('bodock_memo_panel'),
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
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sticky_note_2_rounded,
                        color: Color(0xFFF59E0B),
                        size: 22,
                      ),
                      SizedBox(width: 8),
                      Text('수업 메모장', style: BodockTextStyles.title),
                    ],
                  ),
                  FilledButton.icon(
                    key: const Key('bodock_memo_add_button'),
                    onPressed: () => _openEditor(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('새 메모'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('bodock_memo_search_input'),
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 13.5,
                      ),
                      decoration: InputDecoration(
                        hintText: '메모 제목·내용 검색',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        filled: true,
                        fillColor: BodockSurfaceTokens.surfaceAlt,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    key: const Key('bodock_memo_pinned_filter'),
                    label: const Text('고정됨'),
                    selected: _pinnedOnly,
                    onSelected: (v) => setState(() => _pinnedOnly = v),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (filtered.isEmpty)
                Padding(
                  key: const Key('bodock_memo_empty_state'),
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.note_alt_outlined,
                        size: 36,
                        color: BodockSurfaceTokens.textSecondary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _notes.isEmpty
                            ? '작성된 수업 메모가 없습니다.'
                            : '검색 조건에 맞는 메모가 없습니다.',
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '상단의 [새 메모] 버튼으로 수업 안내와 체크리스트를 기록해 보세요.',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Column(
                  children: [
                    for (final note in filtered)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: (_palette[note.colorKey] ??
                                    const Color(0xFFF59E0B))
                                .withValues(alpha: 0.45),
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
                                    color: _palette[note.colorKey] ??
                                        const Color(0xFFF59E0B),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    note.title,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: note.pinned ? '고정 해제' : '상단 고정',
                                  onPressed: () => _togglePin(note),
                                  icon: Icon(
                                    note.pinned
                                        ? Icons.push_pin_rounded
                                        : Icons.push_pin_outlined,
                                    size: 18,
                                    color: note.pinned
                                        ? const Color(0xFFF59E0B)
                                        : BodockSurfaceTokens.textSecondary,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '편집',
                                  onPressed: () => _openEditor(existing: note),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                    color: BodockSurfaceTokens.textSecondary,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '삭제',
                                  onPressed: () => _deleteNote(note),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: BodockSurfaceTokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            if (note.body.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                note.body,
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}


/// Compact native home-screen widget for MemoDock (`isWidgetMode: true`).
/// Reads the same `mod-memo / notes_v1` KV store as [BodockMemoPanel] so
/// routine presets like `수업중` never fail on missing EVC `buildWidget` exports.
class BodockMemoHomeWidget extends StatefulWidget {
  const BodockMemoHomeWidget({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BodockMemoHomeWidget> createState() => _BodockMemoHomeWidgetState();
}

class _BodockMemoHomeWidgetState extends State<BodockMemoHomeWidget> {
  static const String _kvNamespace = 'mod-memo';
  static const String _kvKey = 'notes_v1';

  List<_BodockMemoItem> _notes = const <_BodockMemoItem>[];
  bool _loading = true;
  int _loadGen = 0;
  StreamSubscription<BodockKvChange>? _kvSub;

  @override
  void initState() {
    super.initState();
    _subscribeKvChanges();
    unawaited(_loadNotes());
  }

  @override
  void didUpdateWidget(covariant BodockMemoHomeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      _kvSub?.cancel();
      _subscribeKvChanges();
      unawaited(_loadNotes());
    }
  }

  void _subscribeKvChanges() {
    _kvSub = widget.manager.syscalls.kvChanges.listen((event) {
      if (event.namespace == _kvNamespace && event.key == _kvKey) {
        unawaited(_loadNotes());
      }
    });
  }

  @override
  void dispose() {
    _kvSub?.cancel();
    super.dispose();
  }

  Future<void> _loadNotes() async {
    final gen = ++_loadGen;
    try {
      final raw = await widget.manager.syscalls.kvGet(_kvNamespace, _kvKey);
      if (!mounted || gen != _loadGen) return;
      final parsed = <_BodockMemoItem>[];
      if (raw is List) {
        for (final entry in raw) {
          final item = _BodockMemoItem.fromJson(entry);
          if (item != null) parsed.add(item);
        }
      }
      parsed.sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _notes = parsed;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || gen != _loadGen) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _notes.take(3).toList(growable: false);
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        label: 'MemoDock 수업 메모 열기, ${_notes.length}개',
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => widget.manager.syscalls.openModule('memo'),
        child: Padding(
      key: const Key('bodock_memo_home_widget'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.sticky_note_2_rounded,
                size: 16,
                color: const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'MemoDock · 수업 메모',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              if (_notes.isNotEmpty)
                Text(
                  '${_notes.length}개',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : visible.isEmpty
                    ? Center(
                        child: Text(
                          '고정된 교실 메모가 없습니다.\n눌러서 새 메모를 작성해 보세요.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      )
                    : ListView.separated(
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: visible.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final note = visible[index];
                          final accent = _BodockMemoPanelState._palette[note.colorKey] ??
                              const Color(0xFFF59E0B);
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                if (note.pinned) ...[
                                  Icon(
                                    Icons.push_pin_rounded,
                                    size: 12,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    note.body.trim().isEmpty
                                        ? note.title
                                        : '${note.title} · ${note.body.replaceAll(RegExp(r'\s+'), ' ').trim()}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
        ),
        ),
      ),
    );
  }
}


class _BodockMemoEditorResult {
  const _BodockMemoEditorResult({
    required this.title,
    required this.body,
    required this.pinned,
    required this.colorKey,
  });

  final String title;
  final String body;
  final bool pinned;
  final String colorKey;
}

class _BodockMemoEditorDialog extends StatefulWidget {
  const _BodockMemoEditorDialog({
    required this.isEditing,
    required this.initialTitle,
    required this.initialBody,
    required this.initialPinned,
    required this.initialColorKey,
    required this.palette,
  });

  final bool isEditing;
  final String initialTitle;
  final String initialBody;
  final bool initialPinned;
  final String initialColorKey;
  final Map<String, Color> palette;

  @override
  State<_BodockMemoEditorDialog> createState() =>
      _BodockMemoEditorDialogState();
}

class _BodockMemoEditorDialogState extends State<_BodockMemoEditorDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _bodyCtrl;
  late bool _pinned;
  late String _colorKey;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initialTitle);
    _bodyCtrl = TextEditingController(text: widget.initialBody);
    _pinned = widget.initialPinned;
    _colorKey = widget.initialColorKey;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: BodockSurfaceTokens.surface,
      title: Text(
        widget.isEditing ? '수업 메모 수정' : '새 수업 메모',
        style: BodockTextStyles.title,
      ),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('bodock_memo_editor_title'),
                controller: _titleCtrl,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: '제목',
                  hintText: '예: 3교시 수학 준비물 안내',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('bodock_memo_editor_body'),
                controller: _bodyCtrl,
                maxLines: 5,
                maxLength: 5000,
                decoration: const InputDecoration(
                  labelText: '내용',
                  hintText: '수업 중 전달 사항이나 메모를 자유롭게 적어 주세요.',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final entry in widget.palette.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => setState(() => _colorKey = entry.key),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: entry.value,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _colorKey == entry.key
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  FilterChip(
                    label: const Text('상단 고정'),
                    selected: _pinned,
                    onSelected: (v) => setState(() => _pinned = v),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_memo_editor_save'),
          onPressed: () => Navigator.of(context).pop(
            _BodockMemoEditorResult(
              title: _titleCtrl.text.trim(),
              body: _bodyCtrl.text.trim(),
              pinned: _pinned,
              colorKey: _colorKey,
            ),
          ),
          child: const Text('저장'),
        ),
      ],
    );
  }
}
