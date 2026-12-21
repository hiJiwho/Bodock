import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';

/// Teacher Cloud Notes & Quick Drive panel (migrated from bodock_class / boteach).
class CloudNotesPanel extends StatefulWidget {
  const CloudNotesPanel({super.key, required this.manager});
  final BodockModuleManager manager;

  @override
  State<CloudNotesPanel> createState() => _CloudNotesPanelState();
}

class _CloudNotesPanelState extends State<CloudNotesPanel> {
  static const _prefKey = 'bodock_teacher_cloud_notes_v1';
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  List<Map<String, String>> _notes = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _notes = decoded
              .whereType<Map>()
              .map((m) => m.map((k, v) => MapEntry(k.toString(), v.toString())))
              .toList();
        }
      }
    } catch (_) {
      _notes = [];
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(_notes));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('클라우드 메모 저장 중 오류가 발생했습니다. 다시 시도해 주세요.')),
        );
      }
    }
  }

  Future<void> _addNote() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) return;
    setState(() {
      _notes.insert(0, {
        'id': DateTime.now().microsecondsSinceEpoch.toString(),
        'title': title.isEmpty ? '빠른 메모' : title,
        'body': body,
        'updatedAt': DateTime.now().toIso8601String(),
      });
    });
    _titleCtrl.clear();
    _bodyCtrl.clear();
    await _save();
  }

  Future<void> _deleteNote(int index) async {
    if (index < 0 || index >= _notes.length) return;
    setState(() => _notes.removeAt(index));
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        BoardestCard(
          padding: const EdgeInsets.all(14),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('수업 메모 (이 기기에 저장)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 10),
                TextField(
                  controller: _titleCtrl,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  decoration: const InputDecoration(
                    hintText: '제목 (예: 3학년 2반 4교시 준비물)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _bodyCtrl,
                  maxLines: 3,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  decoration: const InputDecoration(
                    hintText: '내용을 입력하세요...',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, kMinTouchTarget),
                    ),
                    onPressed: _addNote,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('메모 저장'),
                  ),
                ),
              ],
            ),
        ),
        const SizedBox(height: 14),
        if (_notes.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('저장된 수업 메모가 없습니다.'),
            ),
          )
        else
          for (var i = 0; i < _notes.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: BoardestCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text(_notes[i]['title'] ?? ''),
                  subtitle: Text(_notes[i]['body'] ?? '',
                      maxLines: 3, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: '메모 삭제',
                    constraints: minTouchConstraints(),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _deleteNote(i),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
