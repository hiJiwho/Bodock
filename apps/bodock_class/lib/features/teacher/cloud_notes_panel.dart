import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';

/// Teacher Cloud Notes & Quick Drive panel (migrated from bodock_class / boteach).
///
/// R36 hardening (BDK-R36-N1, N3, N4, N5, N7, N9):
/// - Uses `value` (not `data`) for `sys-rtdb` `set` so RTDB nodes are never wiped.
/// - Scopes local SharedPreferences cache by sanitized `roomKey` to prevent cross-room leakage.
/// - Tracks deletion tombstones and compares `updatedAt` timestamps on merge (LWW).
/// - Surfaces `sys-rtdb` `ok: false` / `authBlocked` / `queued` states to the user.
/// - Guards async `_load()` with a generation counter and deletes by note ID.
class CloudNotesPanel extends StatefulWidget {
  const CloudNotesPanel({super.key, required this.manager});
  final BodockModuleManager manager;

  @override
  State<CloudNotesPanel> createState() => _CloudNotesPanelState();
}

enum _CloudNotesSyncStatus { synced, pending, authRequired, error }

class _CloudNotesPanelState extends State<CloudNotesPanel> {
  static const _legacyPrefKey = 'bodock_teacher_cloud_notes_v1';
  static const _prefPrefix = 'bodock_teacher_cloud_notes_v2_';
  static const _tombstonePrefix = 'bodock_teacher_cloud_notes_tombstones_v2_';

  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  List<Map<String, String>> _notes = [];
  Map<String, String> _tombstones = {};
  bool _loading = true;
  int _loadGeneration = 0;
  String _activeRoomKey = '';
  _CloudNotesSyncStatus _syncStatus = _CloudNotesSyncStatus.synced;
  String? _syncMessage;

  @override
  void initState() {
    super.initState();
    _activeRoomKey = _cloudNotesRoomKey();
    widget.manager.addListener(_onManagerChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant CloudNotesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerChanged);
      widget.manager.addListener(_onManagerChanged);
      _activeRoomKey = _cloudNotesRoomKey();
      _load();
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    final nextKey = _cloudNotesRoomKey();
    if (nextKey != _activeRoomKey) {
      _activeRoomKey = nextKey;
      _notes = [];
      _tombstones = {};
      _load();
    }
  }

  static String sanitizeRoomKey(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  String _cloudNotesRoomKey() {
    final rid = widget.manager.roomId.trim();
    if (rid.isNotEmpty) return sanitizeRoomKey(rid);
    final sid = widget.manager.schoolId.trim();
    if (sid.isNotEmpty) {
      return sanitizeRoomKey(
        '${sid}_${widget.manager.grade}_${widget.manager.classNo}',
      );
    }
    return '';
  }

  String _scopedPrefKey(String roomKey) =>
      roomKey.isEmpty ? _legacyPrefKey : '$_prefPrefix$roomKey';

  String _scopedTombstoneKey(String roomKey) =>
      '$_tombstonePrefix${roomKey.isEmpty ? 'default' : roomKey}';

  static int _parseIsoMs(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.millisecondsSinceEpoch;
    return int.tryParse(raw) ?? 0;
  }

  /// Deterministic LWW merge with tombstone suppression (exposed for unit tests).
  static ({
    List<Map<String, String>> notes,
    Map<String, String> tombstones,
  }) mergeNotesWithRemote({
    required List<Map<String, String>> localNotes,
    required Map<String, String> localTombstones,
    required List<Map<String, String>> remoteNotes,
    required Map<String, String> remoteTombstones,
  }) {
    final mergedTombstones = <String, String>{...localTombstones};
    for (final entry in remoteTombstones.entries) {
      final prev = _parseIsoMs(mergedTombstones[entry.key]);
      final next = _parseIsoMs(entry.value);
      if (next >= prev) {
        mergedTombstones[entry.key] = entry.value;
      }
    }

    final mergedById = <String, Map<String, String>>{};
    void absorb(Map<String, String> note) {
      final id = (note['id'] ?? '').trim();
      if (id.isEmpty) return;
      final noteMs = _parseIsoMs(note['updatedAt']);
      final tombMs = _parseIsoMs(mergedTombstones[id]);
      if (tombMs > 0 && tombMs >= noteMs) return;
      final existing = mergedById[id];
      if (existing == null || noteMs >= _parseIsoMs(existing['updatedAt'])) {
        mergedById[id] = note;
      }
    }

    for (final n in localNotes) {
      absorb(n);
    }
    for (final n in remoteNotes) {
      absorb(n);
    }

    final sorted = mergedById.values.toList()
      ..sort(
        (a, b) => _parseIsoMs(b['updatedAt']).compareTo(_parseIsoMs(a['updatedAt'])),
      );
    return (notes: sorted, tombstones: mergedTombstones);
  }

  Future<void> _load() async {
    final gen = ++_loadGeneration;
    final roomKey = _cloudNotesRoomKey();
    final localNotes = <Map<String, String>>[];
    final localTombstones = <String, String>{};

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_scopedPrefKey(roomKey));
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          localNotes.addAll(
            decoded
                .whereType<Map>()
                .map((m) => m.map((k, v) => MapEntry(k.toString(), v.toString()))),
          );
        }
      }
      final rawTomb = prefs.getString(_scopedTombstoneKey(roomKey));
      if (rawTomb != null && rawTomb.isNotEmpty) {
        final decoded = jsonDecode(rawTomb);
        if (decoded is Map) {
          for (final e in decoded.entries) {
            localTombstones[e.key.toString()] = e.value.toString();
          }
        }
      }
    } catch (_) {}

    var nextNotes = localNotes;
    var nextTombstones = localTombstones;

    // R35/R36: Sync teacher <-> classroom notes from RTDB `cloud_notes/{roomKey}`
    if (roomKey.isNotEmpty && widget.manager.syscalls.hasService('sys-rtdb')) {
      try {
        final remote = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'get',
          {'path': 'cloud_notes/$roomKey'},
        );
        final remoteItems = remote is Map ? remote['items'] : remote;
        final remoteTombRaw = remote is Map ? remote['tombstones'] : null;
        final remoteTombstones = <String, String>{};
        if (remoteTombRaw is Map) {
          for (final e in remoteTombRaw.entries) {
            remoteTombstones[e.key.toString()] = e.value.toString();
          }
        }
        final remoteNotes = <Map<String, String>>[];
        if (remoteItems is List) {
          for (final item in remoteItems.whereType<Map>()) {
            remoteNotes.add(
              item.map((k, v) => MapEntry(k.toString(), v.toString())),
            );
          }
        } else if (remoteItems is Map) {
          for (final entry in remoteItems.entries) {
            final v = entry.value;
            if (v is Map) {
              final mapped =
                  v.map((k, val) => MapEntry(k.toString(), val.toString()));
              mapped.putIfAbsent('id', () => entry.key.toString());
              remoteNotes.add(mapped);
            }
          }
        }
        if (remoteNotes.isNotEmpty || remoteTombstones.isNotEmpty) {
          final merged = mergeNotesWithRemote(
            localNotes: localNotes,
            localTombstones: localTombstones,
            remoteNotes: remoteNotes,
            remoteTombstones: remoteTombstones,
          );
          nextNotes = merged.notes;
          nextTombstones = merged.tombstones;
        }
      } catch (_) {
        nextNotes = localNotes;
      }
    }

    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _notes = nextNotes;
      _tombstones = nextTombstones;
      _loading = false;
    });
  }

  Future<void> _save() async {
    final roomKey = _cloudNotesRoomKey();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scopedPrefKey(roomKey), jsonEncode(_notes));
      await prefs.setString(
        _scopedTombstoneKey(roomKey),
        jsonEncode(_tombstones),
      );
      if (roomKey.isNotEmpty && widget.manager.syscalls.hasService('sys-rtdb')) {
        final res = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'set',
          {
            'path': 'cloud_notes/$roomKey',
            'value': {
              'items': _notes,
              if (_tombstones.isNotEmpty) 'tombstones': _tombstones,
              'updatedAt': DateTime.now().toIso8601String(),
            },
          },
        );
        if (res is Map && res['ok'] == false) {
          final authBlocked = res['authBlocked'] == true ||
              res['status'] == 401 ||
              res['status'] == 403;
          final queued = res['queued'] == true;
          if (mounted) {
            setState(() {
              if (authBlocked) {
                _syncStatus = _CloudNotesSyncStatus.authRequired;
                _syncMessage = '교사 로그인 후 클라우드에 동기화됩니다. (로컬에 안전하게 보관됨)';
              } else if (queued) {
                _syncStatus = _CloudNotesSyncStatus.pending;
                _syncMessage = '오프라인 대기 중 — 네트워크 복구 시 자동 동기화됩니다.';
              } else {
                _syncStatus = _CloudNotesSyncStatus.error;
                _syncMessage = '클라우드 동기화 실패 (HTTP ${res['status'] ?? 'error'})';
              }
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_syncMessage!)),
            );
          }
          return;
        }
        if (mounted) {
          setState(() {
            _syncStatus = _CloudNotesSyncStatus.synced;
            _syncMessage = null;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _syncStatus = _CloudNotesSyncStatus.error;
          _syncMessage = '클라우드 메모 저장 중 오류가 발생했습니다. 다시 시도해 주세요.';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('클라우드 메모 저장 중 오류가 발생했습니다. 다시 시도해 주세요.'),
          ),
        );
      }
    }
  }

  Future<void> _addNote() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('제목이나 내용을 입력한 뒤 저장해 주세요.')),
        );
      }
      return;
    }
    _loadGeneration++;
    final nowIso = DateTime.now().toIso8601String();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    setState(() {
      _tombstones.remove(id);
      _notes.insert(0, {
        'id': id,
        'title': title.isEmpty ? '빠른 메모' : title,
        'body': body,
        'updatedAt': nowIso,
      });
    });
    _titleCtrl.clear();
    _bodyCtrl.clear();
    await _save();
  }

  Future<void> _deleteNoteById(String id) async {
    if (id.isEmpty) return;
    _loadGeneration++;
    final nowIso = DateTime.now().toIso8601String();
    setState(() {
      _notes.removeWhere((n) => n['id'] == id);
      _tombstones[id] = nowIso;
    });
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
        if (_syncStatus != _CloudNotesSyncStatus.synced &&
            (_syncMessage ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: BoardestCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _syncStatus == _CloudNotesSyncStatus.pending
                        ? Icons.cloud_upload_outlined
                        : Icons.warning_amber_rounded,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _syncMessage!,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        BoardestCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '수업 메모 (교사 · 교실 자동 동기화)',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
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
          for (final note in _notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: BoardestCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text(note['title'] ?? ''),
                  subtitle: Text(
                    note['body'] ?? '',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: '메모 삭제',
                    constraints: minTouchConstraints(),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _deleteNoteById(note['id'] ?? ''),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
