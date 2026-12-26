import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';

/// Teacher Cloud Notes & Quick Drive panel (migrated from bodock_class / boteach).
///
/// R36/R37 hardening (BDK-R36-N1..N9, BDK-R37-02):
/// - Uses `value` (not `data`) for `sys-rtdb` `set` so RTDB nodes are never wiped.
/// - Scopes local SharedPreferences cache by sanitized `roomKey` to prevent cross-room leakage.
/// - Tracks deletion tombstones and compares UTC monotonic `updatedAt` timestamps on merge (LWW)
///   with deterministic tie-breaking so clock reversal/equal timestamps never resurrect deleted notes.
/// - Snapshots roomKey/generation/data before async awaits in `_save()` so room switches or logout
///   never cross-contaminate another room's cache or RTDB node.
/// - Isolates notes vs tombstones JSON parsing so corrupted notes JSON never drops tombstones.
/// - Surfaces `sys-rtdb` errors/queued/authBlocked states with a working Retry button.
class CloudNotesPanel extends StatefulWidget {
  const CloudNotesPanel({super.key, required this.manager});
  final BodockModuleManager manager;

  /// Matches database.rules.json cloud_notes/$room_key/items/$idx limits.
  static const int maxTitleLength = 200;
  static const int maxBodyLength = 8000;

  static String sanitizeRoomKey(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  static int parseIsoMs(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
    return int.tryParse(raw) ?? 0;
  }

  /// Generates a monotonic UTC ISO-8601 timestamp strictly greater than any known
  /// note/tombstone timestamp in the current room so local device clock reversal
  /// cannot drop edits or deletes during LWW merge.
  static String nextMonotonicUtcIso({
    required List<Map<String, String>> notes,
    required Map<String, String> tombstones,
    DateTime? now,
  }) {
    var maxKnownMs = 0;
    for (final n in notes) {
      final ms = parseIsoMs(n['updatedAt']);
      if (ms > maxKnownMs) maxKnownMs = ms;
    }
    for (final t in tombstones.values) {
      final ms = parseIsoMs(t);
      if (ms > maxKnownMs) maxKnownMs = ms;
    }
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final nextMs = nowMs > maxKnownMs ? nowMs : maxKnownMs + 1;
    return DateTime.fromMillisecondsSinceEpoch(nextMs, isUtc: true)
        .toIso8601String();
  }

  static int _compareNotesTieBreak(Map<String, String> a, Map<String, String> b) {
    final byId = (a['id'] ?? '').compareTo(b['id'] ?? '');
    if (byId != 0) return byId;
    final byTitle = (a['title'] ?? '').compareTo(b['title'] ?? '');
    if (byTitle != 0) return byTitle;
    return (a['body'] ?? '').compareTo(b['body'] ?? '');
  }

  /// Deterministic, order-independent LWW merge with tombstone suppression.
  static ({
    List<Map<String, String>> notes,
    Map<String, String> tombstones,
  }) mergeNotesWithRemote({
    required List<Map<String, String>> localNotes,
    required Map<String, String> localTombstones,
    required List<Map<String, String>> remoteNotes,
    required Map<String, String> remoteTombstones,
  }) {
    final mergedTombstones = <String, String>{};
    void absorbTombstone(String key, String rawTs) {
      final id = key.trim();
      if (id.isEmpty) return;
      final nextMs = parseIsoMs(rawTs);
      if (nextMs <= 0) return;
      final prevRaw = mergedTombstones[id];
      final prevMs = parseIsoMs(prevRaw);
      if (prevRaw == null ||
          nextMs > prevMs ||
          (nextMs == prevMs && rawTs.compareTo(prevRaw) > 0)) {
        mergedTombstones[id] = rawTs;
      }
    }

    for (final entry in localTombstones.entries) {
      absorbTombstone(entry.key, entry.value);
    }
    for (final entry in remoteTombstones.entries) {
      absorbTombstone(entry.key, entry.value);
    }

    final mergedById = <String, Map<String, String>>{};
    void absorb(Map<String, String> note) {
      final id = (note['id'] ?? '').trim();
      if (id.isEmpty) return;
      final noteMs = parseIsoMs(note['updatedAt']);
      final tombMs = parseIsoMs(mergedTombstones[id]);
      // Tombstone wins on >= timestamp to prevent deleted-note resurrection.
      if (tombMs > 0 && tombMs >= noteMs) return;
      final existing = mergedById[id];
      if (existing == null) {
        mergedById[id] = Map<String, String>.from(note);
        return;
      }
      final existingMs = parseIsoMs(existing['updatedAt']);
      if (noteMs > existingMs ||
          (noteMs == existingMs && _compareNotesTieBreak(note, existing) > 0)) {
        mergedById[id] = Map<String, String>.from(note);
      }
    }

    for (final n in localNotes) {
      absorb(n);
    }
    for (final n in remoteNotes) {
      absorb(n);
    }

    final sorted = mergedById.values.toList()
      ..sort((a, b) {
        final byTime =
            parseIsoMs(b['updatedAt']).compareTo(parseIsoMs(a['updatedAt']));
        if (byTime != 0) return byTime;
        return (b['id'] ?? '').compareTo(a['id'] ?? '');
      });
    return (notes: sorted, tombstones: mergedTombstones);
  }

  @override
  State<CloudNotesPanel> createState() => _CloudNotesPanelState();
}

enum _CloudNotesSyncStatus { synced, pending, authRequired, error }

class _CloudNotesSaveSnapshot {
  const _CloudNotesSaveSnapshot({
    required this.roomKey,
    required this.gen,
    required this.authGen,
    required this.notes,
    required this.tombstones,
  });

  final String roomKey;
  final int gen;
  final int authGen;
  final List<Map<String, String>> notes;
  final Map<String, String> tombstones;
}

class _CloudNotesPanelState extends State<CloudNotesPanel> {
  static const _legacyPrefKey = 'bodock_teacher_cloud_notes_v1';
  static const _prefPrefix = 'bodock_teacher_cloud_notes_v2_';
  static const _tombstonePrefix = 'bodock_teacher_cloud_notes_tombstones_v2_';

  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  List<Map<String, String>> _notes = [];
  Map<String, String> _tombstones = {};
  bool _loading = true;
  bool _retrying = false;
  int _retryEpoch = 0;
  int _noteIdCounter = 0;
  final Set<String> _activeRoomSaves = <String>{};
  final Map<String, _CloudNotesSaveSnapshot> _pendingRoomSnapshots =
      <String, _CloudNotesSaveSnapshot>{};
  int _loadGeneration = 0;
  String _activeRoomKey = '';
  int _activeAuthGen = 0;
  _CloudNotesSyncStatus _syncStatus = _CloudNotesSyncStatus.synced;
  String? _syncMessage;
  bool _lastFailureWasSave = false;

  @override
  void initState() {
    super.initState();
    _activeRoomKey = _cloudNotesRoomKey();
    _activeAuthGen = widget.manager.classroomAuthGeneration;
    widget.manager.addListener(_onManagerChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant CloudNotesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerChanged);
      widget.manager.addListener(_onManagerChanged);
      _resetForRoomChange(_cloudNotesRoomKey());
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    widget.manager.removeListener(_onManagerChanged);
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  void _resetForRoomChange(String nextKey) {
    _loadGeneration++;
    _retryEpoch++;
    _activeRoomKey = nextKey;
    _activeAuthGen = widget.manager.classroomAuthGeneration;
    _titleCtrl.clear();
    _bodyCtrl.clear();
    if (mounted) {
      setState(() {
        _notes = [];
        _tombstones = {};
        _loading = true;
        _syncStatus = _CloudNotesSyncStatus.synced;
        _syncMessage = null;
        _lastFailureWasSave = false;
        _retrying = false;
      });
    } else {
      _notes = [];
      _tombstones = {};
      _loading = true;
      _syncStatus = _CloudNotesSyncStatus.synced;
      _syncMessage = null;
      _lastFailureWasSave = false;
      _retrying = false;
    }
    _load();
  }

  void _onManagerChanged() {
    final nextKey = _cloudNotesRoomKey();
    final nextAuthGen = widget.manager.classroomAuthGeneration;
    if (nextKey != _activeRoomKey || nextAuthGen != _activeAuthGen) {
      _resetForRoomChange(nextKey);
    }
  }

  String _cloudNotesRoomKey() {
    final rid = widget.manager.roomId.trim();
    if (rid.isNotEmpty) return CloudNotesPanel.sanitizeRoomKey(rid);
    final sid = widget.manager.schoolId.trim();
    if (sid.isNotEmpty) {
      return CloudNotesPanel.sanitizeRoomKey(
        '${sid}_${widget.manager.grade}_${widget.manager.classNo}',
      );
    }
    return '';
  }

  String _scopedPrefKey(String roomKey) =>
      roomKey.isEmpty ? _legacyPrefKey : '$_prefPrefix$roomKey';

  String _scopedTombstoneKey(String roomKey) =>
      '$_tombstonePrefix${roomKey.isEmpty ? 'default' : roomKey}';

  static Map<String, String> _sanitizeNoteMap(Map raw) {
    final out = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.value == null) continue;
      out[entry.key.toString()] = entry.value.toString();
    }
    return out;
  }

  Future<void> _load() async {
    final gen = ++_loadGeneration;
    final roomKey = _cloudNotesRoomKey();
    final localNotes = <Map<String, String>>[];
    final localTombstones = <String, String>{};

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[CloudNotesPanel] SharedPreferences init failed: $e');
    }
    if (!mounted || gen != _loadGeneration || roomKey != _activeRoomKey) {
      return;
    }

    if (prefs != null) {
      // Isolated try/catch so corrupted notes JSON never drops local tombstones.
      try {
        final raw = prefs.getString(_scopedPrefKey(roomKey));
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final item in decoded.whereType<Map>()) {
              final mapped = _sanitizeNoteMap(item);
              if ((mapped['id'] ?? '').trim().isNotEmpty) {
                localNotes.add(mapped);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[CloudNotesPanel] local notes parse failed: $e');
      }

      try {
        final rawTomb = prefs.getString(_scopedTombstoneKey(roomKey));
        if (rawTomb != null && rawTomb.isNotEmpty) {
          final decoded = jsonDecode(rawTomb);
          if (decoded is Map) {
            for (final e in decoded.entries) {
              if (e.value == null) continue;
              final ts = e.value.toString();
              if (CloudNotesPanel.parseIsoMs(ts) > 0) {
                localTombstones[e.key.toString()] = ts;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[CloudNotesPanel] local tombstones parse failed: $e');
      }
    }

    var nextNotes = localNotes;
    var nextTombstones = localTombstones;
    var nextSyncStatus = _CloudNotesSyncStatus.synced;
    String? nextSyncMessage;

    final loadAuthGen = widget.manager.classroomAuthGeneration;
    // R35/R36/R37: Sync teacher <-> classroom notes from RTDB `cloud_notes/{roomKey}`
    if (roomKey.isNotEmpty && widget.manager.syscalls.hasService('sys-rtdb')) {
      try {
        final remote = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'get',
          {'path': 'cloud_notes/$roomKey'},
        );
        if (!mounted ||
            gen != _loadGeneration ||
            roomKey != _activeRoomKey ||
            loadAuthGen != widget.manager.classroomAuthGeneration) {
          return;
        }
        if (remote is Map && remote['ok'] == false) {
          final authBlocked = remote['authBlocked'] == true ||
              remote['status'] == 401 ||
              remote['status'] == 403;
          nextSyncStatus = authBlocked
              ? _CloudNotesSyncStatus.authRequired
              : _CloudNotesSyncStatus.error;
          nextSyncMessage = authBlocked
              ? '교사 로그인 후 클라우드 메모를 불러올 수 있습니다. (로컬 메모 표시 중)'
              : '클라우드 메모를 불러오지 못했습니다. (HTTP ${remote['status'] ?? 'error'})';
        } else {
          final remoteItems = remote is Map ? remote['items'] : remote;
          final remoteTombRaw = remote is Map ? remote['tombstones'] : null;
          final remoteTombstones = <String, String>{};
          if (remoteTombRaw is Map) {
            for (final e in remoteTombRaw.entries) {
              if (e.value == null) continue;
              final ts = e.value.toString();
              if (CloudNotesPanel.parseIsoMs(ts) > 0) {
                remoteTombstones[e.key.toString()] = ts;
              }
            }
          }
          final remoteNotes = <Map<String, String>>[];
          if (remoteItems is List) {
            for (final item in remoteItems.whereType<Map>()) {
              final mapped = _sanitizeNoteMap(item);
              if ((mapped['id'] ?? '').trim().isNotEmpty) {
                remoteNotes.add(mapped);
              }
            }
          } else if (remoteItems is Map) {
            for (final entry in remoteItems.entries) {
              final v = entry.value;
              if (v is Map) {
                final mapped = _sanitizeNoteMap(v);
                mapped.putIfAbsent('id', () => entry.key.toString());
                if ((mapped['id'] ?? '').trim().isNotEmpty) {
                  remoteNotes.add(mapped);
                }
              }
            }
          }
          if (remoteNotes.isNotEmpty || remoteTombstones.isNotEmpty) {
            final merged = CloudNotesPanel.mergeNotesWithRemote(
              localNotes: localNotes,
              localTombstones: localTombstones,
              remoteNotes: remoteNotes,
              remoteTombstones: remoteTombstones,
            );
            nextNotes = merged.notes;
            nextTombstones = merged.tombstones;
            if (mounted &&
                prefs != null &&
                gen == _loadGeneration &&
                roomKey == _activeRoomKey &&
                loadAuthGen == widget.manager.classroomAuthGeneration) {
              try {
                await prefs.setString(
                  _scopedPrefKey(roomKey),
                  jsonEncode(nextNotes),
                );
                if (!mounted ||
                    gen != _loadGeneration ||
                    roomKey != _activeRoomKey ||
                    loadAuthGen != widget.manager.classroomAuthGeneration) {
                  return;
                }
                await prefs.setString(
                  _scopedTombstoneKey(roomKey),
                  jsonEncode(nextTombstones),
                );
              } catch (e) {
                debugPrint('[CloudNotesPanel] merged notes persist failed: $e');
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[CloudNotesPanel] load remote notes failed ($roomKey): $e');
        nextNotes = localNotes;
        nextSyncStatus = _CloudNotesSyncStatus.error;
        nextSyncMessage = '클라우드 메모를 불러오지 못했습니다. 네트워크를 확인한 뒤 다시 시도해 주세요.';
      }
    }

    if (!mounted ||
        gen != _loadGeneration ||
        roomKey != _activeRoomKey ||
        loadAuthGen != widget.manager.classroomAuthGeneration) {
      return;
    }
    setState(() {
      _notes = nextNotes;
      _tombstones = nextTombstones;
      _loading = false;
      _syncStatus = nextSyncStatus;
      _syncMessage = nextSyncMessage;
      _lastFailureWasSave = false;
    });
  }

  Future<void> _save() async {
    // BDK-R38-02 / BDK-R39-02: Snapshot synchronously per room and drain even
    // across unmount/room-switch so queued writes are never lost and room B is
    // never head-of-line blocked by room A's in-flight request.
    final roomKey = _activeRoomKey;
    _pendingRoomSnapshots[roomKey] = _CloudNotesSaveSnapshot(
      roomKey: roomKey,
      gen: _loadGeneration,
      authGen: widget.manager.classroomAuthGeneration,
      notes: _notes.map((n) => Map<String, String>.from(n)).toList(growable: false),
      tombstones: Map<String, String>.from(_tombstones),
    );
    if (_activeRoomSaves.contains(roomKey)) {
      return;
    }
    _activeRoomSaves.add(roomKey);
    try {
      while (_pendingRoomSnapshots.containsKey(roomKey)) {
        final snapshot = _pendingRoomSnapshots.remove(roomKey)!;
        await _performSaveSnapshot(snapshot);
      }
    } finally {
      _activeRoomSaves.remove(roomKey);
    }
  }

  Future<void> _performSaveSnapshot(_CloudNotesSaveSnapshot snapshot) async {
    final roomKey = snapshot.roomKey;
    final gen = snapshot.gen;
    final notesSnapshot = snapshot.notes;
    final tombstonesSnapshot = snapshot.tombstones;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (snapshot.authGen != widget.manager.classroomAuthGeneration) {
        debugPrint('[CloudNotesPanel] skipping local+RTDB save for stale auth session ($roomKey)');
        return;
      }
      await prefs.setString(_scopedPrefKey(roomKey), jsonEncode(notesSnapshot));
      if (snapshot.authGen != widget.manager.classroomAuthGeneration) {
        debugPrint('[CloudNotesPanel] skipping tombstone+RTDB save for stale auth session ($roomKey)');
        return;
      }
      await prefs.setString(
        _scopedTombstoneKey(roomKey),
        jsonEncode(tombstonesSnapshot),
      );
      if (snapshot.authGen != widget.manager.classroomAuthGeneration) {
        debugPrint('[CloudNotesPanel] skipping RTDB save for stale auth session ($roomKey)');
        return;
      }
      if (roomKey.isNotEmpty && widget.manager.syscalls.hasService('sys-rtdb')) {
        final Object? payload = (notesSnapshot.isEmpty && tombstonesSnapshot.isEmpty)
            ? null
            : {
                'items': notesSnapshot,
                if (tombstonesSnapshot.isNotEmpty)
                  'tombstones': tombstonesSnapshot,
                'updatedAt': CloudNotesPanel.nextMonotonicUtcIso(
                  notes: notesSnapshot,
                  tombstones: tombstonesSnapshot,
                ),
              };
        final res = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'set',
          {
            'path': 'cloud_notes/$roomKey',
            'value': payload,
          },
        );
        if (!mounted ||
            gen != _loadGeneration ||
            roomKey != _activeRoomKey ||
            snapshot.authGen != widget.manager.classroomAuthGeneration) {
          return;
        }
        final isOfflineQueued = res is Map &&
            (res['queued'] == true || res['offlineCached'] == true);
        final isFailed = res is Map && res['ok'] == false;
        if (isFailed || isOfflineQueued) {
          final authBlocked = res['authBlocked'] == true ||
              res['status'] == 401 ||
              res['status'] == 403;
          setState(() {
            _lastFailureWasSave = true;
            if (authBlocked) {
              _syncStatus = _CloudNotesSyncStatus.authRequired;
              _syncMessage = '교사 로그인 후 클라우드에 동기화됩니다. (로컬에 안전하게 보관됨)';
            } else if (isOfflineQueued) {
              _syncStatus = _CloudNotesSyncStatus.pending;
              _syncMessage = '오프라인 대기 중 — 네트워크 복구 시 자동 동기화됩니다.';
            } else {
              _syncStatus = _CloudNotesSyncStatus.error;
              _syncMessage = '클라우드 동기화 실패 (HTTP ${res['status'] ?? 'error'})';
            }
          });
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(_syncMessage!)),
          );
          return;
        }
        if (!_pendingRoomSnapshots.containsKey(roomKey)) {
          setState(() {
            _syncStatus = _CloudNotesSyncStatus.synced;
            _syncMessage = null;
            _lastFailureWasSave = false;
          });
        }
      }
    } catch (e) {
      debugPrint('[CloudNotesPanel] save snapshot failed ($roomKey): $e');
      if (!mounted ||
          gen != _loadGeneration ||
          roomKey != _activeRoomKey ||
          snapshot.authGen != widget.manager.classroomAuthGeneration) {
        return;
      }
      setState(() {
        _syncStatus = _CloudNotesSyncStatus.error;
        _syncMessage = '클라우드 메모 저장 중 오류가 발생했습니다. 다시 시도해 주세요.';
        _lastFailureWasSave = true;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('클라우드 메모 저장 중 오류가 발생했습니다. 다시 시도해 주세요.'),
        ),
      );
    }
  }

  Future<void> _retrySync() async {
    if (_retrying) return;
    final roomKey = _activeRoomKey;
    final retryEpoch = ++_retryEpoch;
    setState(() => _retrying = true);
    try {
      if (_lastFailureWasSave) {
        await _save();
      } else {
        await _load();
      }
    } finally {
      if (mounted && roomKey == _activeRoomKey && retryEpoch == _retryEpoch) {
        setState(() => _retrying = false);
      }
    }
  }

  Future<void> _addNote() async {
    final rawTitle = _titleCtrl.text.trim();
    final rawBody = _bodyCtrl.text.trim();
    if (rawTitle.isEmpty && rawBody.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('제목이나 내용을 입력한 뒤 저장해 주세요.')),
        );
      }
      return;
    }
    final title = rawTitle.length > CloudNotesPanel.maxTitleLength
        ? rawTitle.substring(0, CloudNotesPanel.maxTitleLength)
        : rawTitle;
    final body = rawBody.length > CloudNotesPanel.maxBodyLength
        ? rawBody.substring(0, CloudNotesPanel.maxBodyLength)
        : rawBody;
    _loadGeneration++;
    final nowIso = CloudNotesPanel.nextMonotonicUtcIso(
      notes: _notes,
      tombstones: _tombstones,
    );
    final monoMs = CloudNotesPanel.parseIsoMs(nowIso);
    final id = '${monoMs}_${++_noteIdCounter}';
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
    final nowIso = CloudNotesPanel.nextMonotonicUtcIso(
      notes: _notes,
      tombstones: _tombstones,
    );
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
                  const SizedBox(width: 8),
                  TextButton(
                    key: const Key('cloud_notes_retry_button'),
                    onPressed: _retrying ? null : _retrySync,
                    child: Text(_retrying ? '재시도 중...' : '다시 시도'),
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
                maxLength: CloudNotesPanel.maxTitleLength,
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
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
                maxLength: CloudNotesPanel.maxBodyLength,
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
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
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _syncStatus == _CloudNotesSyncStatus.error
                        ? '클라우드 메모를 불러오지 못했습니다.'
                        : '저장된 수업 메모가 없습니다.',
                  ),
                  if (_syncStatus == _CloudNotesSyncStatus.error) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _retrying ? null : _retrySync,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('다시 불러오기'),
                    ),
                  ],
                ],
              ),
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
