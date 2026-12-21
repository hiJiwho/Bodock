import 'dart:async';
import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 2: 쪽지
/// - 교실 선택 / 전체 발송
/// - RTDB `eat_calls` (온라인 교실 조회) & `teacher_inbox` (교실 쪽지 송신) 연동
/// - 로컬 히스토리 영구 저장 (SharedPreferences)
class MessageScreen extends StatefulWidget {
  /// Clears the in-memory send history fallback cache (for widget tests).
  @visibleForTesting
  static void resetMemoryHistoryForTest() {
    _MessageScreenState._memoryHistoryByKey.clear();
  }

  const MessageScreen({
    super.key,
    required this.session,
    this.httpClient,
    this.pollInterval = const Duration(seconds: 4),
  });

  final TeacherSession session;
  final http.Client? httpClient;
  final Duration pollInterval;

  @override
  State<MessageScreen> createState() => _MessageScreenState();
}

class _MessageScreenState extends State<MessageScreen> {
  static const String _historyPrefKey = 'bodock_teacher_web_messages_v1';
  static final Map<String, List<TeacherMessageRecord>> _memoryHistoryByKey =
      <String, List<TeacherMessageRecord>>{};
  String _inferredSchoolCode = '';

  String get _effectiveSchoolCode {
    final configured = widget.session.normalizedSchoolCode;
    if (configured.isNotEmpty) return configured;
    return _inferredSchoolCode;
  }

  String get _memoryCacheKey =>
      _effectiveSchoolCode.isNotEmpty ? _effectiveSchoolCode : '__default__';

  static const List<String> _quickPhrases = [
    '지금 교무실로 잠시 와 주세요.',
    '체육관으로 질서 있게 이동해 주세요.',
    '조례/종례 준비해 주세요.',
    '교실 정리 정돈 후 하교해 주세요.',
    '안내방송에 집중해 주세요.',
  ];

  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  bool _allClasses = false;
  int _grade = 2;
  int _classNo = 3;
  String _priority = 'normal';
  bool _sending = false;
  bool _loadingOnline = false;

  final List<String> _onlineRooms = [];
  final List<TeacherMessageRecord> _history = [];
  final Map<String, List<MessageAckEntry>> _acksByMessageId = {};
  Timer? _ackPollTimer;
  bool _pollingAcks = false;

  @override
  void initState() {
    super.initState();
    _grade = widget.session.homeroomGrade;
    _classNo = widget.session.homeroomClass;
    final cached = _memoryHistoryByKey[_memoryCacheKey];
    if (cached != null && cached.isNotEmpty) {
      _history.addAll(cached);
    }
    _loadHistory().then((_) {
      if (mounted && widget.session.enableRemoteSync) {
        unawaited(_pollMessageAcks());
      }
    });
    if (widget.session.enableRemoteSync) {
      _fetchOnlineRoomsFromEatCalls();
      if (widget.pollInterval > Duration.zero) {
        _ackPollTimer = Timer.periodic(widget.pollInterval, (_) {
          unawaited(_pollMessageAcks());
        });
      }
    }
  }

  @override
  void dispose() {
    _ackPollTimer?.cancel();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _pollMessageAcks() async {
    if (_pollingAcks || !widget.session.enableRemoteSync || _history.isEmpty) {
      return;
    }
    _pollingAcks = true;
    final targetIds = _history
        .where((m) => m.id.trim().isNotEmpty)
        .take(10)
        .map((m) => m.id.trim())
        .toList(growable: false);
    if (targetIds.isEmpty) {
      _pollingAcks = false;
      return;
    }
    final client = widget.httpClient ?? http.Client();
    final ownsClient = widget.httpClient == null;
    try {
      final results = await Future.wait(
        targetIds.map((msgId) async {
          try {
            final res = await widget.session.rtdbRequestWithRetry(
              client,
              method: 'GET',
              relativePath: BodockMessageAck.responsePathForMessageId(msgId),
            );
            if (res.statusCode >= 200 && res.statusCode < 300) {
              final decoded = jsonDecode(res.body);
              final acks = MessageAckEntry.parseFromRtdb(
                decoded,
                expectedSchoolCode: widget.session.normalizedSchoolCode,
              );
              return MapEntry<String, List<MessageAckEntry>>(msgId, acks);
            }
          } catch (_) {}
          return null;
        }),
      );
      if (!mounted) return;
      var changed = false;
      for (final entry in results) {
        if (entry == null) continue;
        final prev = _acksByMessageId[entry.key];
        final next = entry.value;
        final sameLength = prev != null && prev.length == next.length;
        final identical = sameLength &&
            List.generate(
              next.length,
              (i) =>
                  prev[i].classKey == next[i].classKey &&
                  prev[i].respondedAtMs == next[i].respondedAtMs &&
                  prev[i].response == next[i].response &&
                  prev[i].responseText == next[i].responseText &&
                  prev[i].responderName == next[i].responderName,
            ).every((v) => v);
        if (!identical) {
          _acksByMessageId[entry.key] = next;
          changed = true;
        }
      }
      if (changed) {
        setState(() {});
      }
    } finally {
      if (ownsClient) client.close();
      _pollingAcks = false;
    }
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List && mounted) {
        final loaded = decoded
            .whereType<Map>()
            .map(
              (e) => TeacherMessageRecord.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList();
        setState(() {
          final seen = <String>{for (final r in _history) r.id};
          for (final item in loaded) {
            if (seen.add(item.id)) {
              _history.add(item);
            }
          }
          if (_history.length > 30) {
            _history.removeRange(30, _history.length);
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        _historyPrefKey,
        jsonEncode(_history.map((e) => e.toJson()).toList()),
      );
      if (saved) {
        _memoryHistoryByKey.remove(_memoryCacheKey);
        return;
      }
    } catch (_) {}
    _memoryHistoryByKey[_memoryCacheKey] =
        List<TeacherMessageRecord>.from(_history);
  }

  Future<void> _fetchOnlineRoomsFromEatCalls() async {
    if (mounted) setState(() => _loadingOnline = true);
    final found = <String>[];
    final discoveredSchools = <String>{};
    final client = widget.httpClient ?? http.Client();
    final targetSchool = widget.session.normalizedSchoolCode;
    try {
      final resp = await widget.session.rtdbRequestWithRetry(
        client,
        method: 'GET',
        relativePath: 'eat_calls.json',
      );
      if (resp.statusCode >= 200 &&
          resp.statusCode < 300 &&
          resp.body.isNotEmpty &&
          resp.body != 'null') {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          decoded.forEach((_, value) {
            if (value is Map) {
              final entrySchool = BodockRtdbPaths.normalizeSchoolCode(
                (value['schoolCode'] ?? value['schoolId'] ?? '').toString(),
              );
              if (targetSchool.isNotEmpty &&
                  entrySchool.isNotEmpty &&
                  entrySchool != targetSchool) {
                return;
              }
              if (entrySchool.isNotEmpty) {
                discoveredSchools.add(entrySchool);
              }
              final g = (value['grade'] as num?)?.toInt();
              final c = (value['classNo'] as num?)?.toInt() ??
                  (value['classNum'] as num?)?.toInt();
              if (g != null && c != null && g > 0 && c > 0) {
                final label = '$g학년 $c반';
                if (!found.contains(label)) found.add(label);
              }
            }
          });
        }
      }
    } catch (_) {
    } finally {
      if (widget.httpClient == null) client.close();
    }

    if (!mounted) return;
    setState(() {
      if (targetSchool.isEmpty && discoveredSchools.length == 1) {
        _inferredSchoolCode = discoveredSchools.first;
      }
      _onlineRooms
        ..clear()
        ..addAll(found);
      _loadingOnline = false;
    });
  }

  Future<void> _sendMessage() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('쪽지 제목 또는 내용을 입력해 주세요.'),
          backgroundColor: BodockColors.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final schoolCode = _effectiveSchoolCode;
    if (schoolCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '학교 코드가 설정되지 않아 쪽지를 발송할 수 없습니다. 로그인/학교 설정을 먼저 확인해 주세요.',
          ),
          backgroundColor: BodockColors.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _sending = true);
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final targetKey = _allClasses ? 'ALL' : '${_grade}_$_classNo';
    final canonicalClassId = _allClasses ? 'ALL' : '$_grade-$_classNo';
    final targetLabel = _allClasses ? '전체 학급' : '$_grade학년 $_classNo반';
    final msgId = 'msg_${now.millisecondsSinceEpoch}';
    final resolvedTitle = title.isNotEmpty ? title : '교실 안내 쪽지';
    final resolvedText = body.isNotEmpty ? body : resolvedTitle;
    final isUrgent = _priority == 'urgent' || _priority == '긴급';

    final payload = <String, dynamic>{
      'id': msgId,
      'messageId': msgId,
      'schoolId': schoolCode,
      'schoolCode': schoolCode,
      'classId': canonicalClassId,
      'target': targetKey,
      'targetLabel': targetLabel,
      'title': resolvedTitle,
      'body': body,
      'text': resolvedText,
      'message': resolvedText,
      'priority': isUrgent ? '긴급' : '일반',
      'urgent': isUrgent,
      'pinned': false,
      'sender': widget.session.teacherName,
      'from': widget.session.teacherName,
      'sentAt': now.millisecondsSinceEpoch,
      'timeLabel': hhmm,
    };

    var synced = false;
    var authFailed = false;
    if (widget.session.enableRemoteSync) {
      final client = widget.httpClient ?? http.Client();
      try {
        // 1. Canonical classroom message path read by BodockModuleManager
        final latestPath = BodockRtdbPaths.messageLatestPath(
          schoolCode,
          classKey: canonicalClassId,
          withJsonSuffix: true,
        );
        final latestResp = await widget.session.rtdbRequestWithRetry(
          client,
          method: 'PUT',
          relativePath: latestPath,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        );

        // 2. Teacher inbox audit log (best-effort)
        try {
          await widget.session.rtdbRequestWithRetry(
            client,
            method: 'POST',
            relativePath:
                'teacher_inbox/${Uri.encodeComponent(schoolCode)}/$targetKey.json',
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          );
        } catch (_) {}

        // 3. Legacy eat_calls lastNote mirror (best-effort)
        http.Response? eatResp;
        try {
          eatResp = await widget.session.rtdbRequestWithRetry(
            client,
            method: 'PUT',
            relativePath:
                'eat_calls/${Uri.encodeComponent('${schoolCode}_$targetKey')}/lastNote.json',
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          );
        } catch (_) {}

        authFailed = latestResp.statusCode == 401 ||
            latestResp.statusCode == 403 ||
            eatResp?.statusCode == 401 ||
            eatResp?.statusCode == 403;
        // Require canonical classroom path write success so classrooms actually
        // receive the banner before clearing the form.
        synced = latestResp.statusCode >= 200 && latestResp.statusCode < 300;
      } catch (_) {
        synced = false;
      } finally {
        if (widget.httpClient == null) client.close();
      }
    }

    final record = TeacherMessageRecord(
      id: payload['id'] as String,
      targetLabel: targetLabel,
      targetKey: targetKey,
      title: payload['title'] as String,
      body: body,
      priority: _priority,
      sender: widget.session.teacherName,
      timeLabel: hhmm,
      synced: synced,
    );

    if (!mounted) return;
    setState(() {
      _sending = false;
      _history.insert(0, record);
      if (_history.length > 30) _history.removeLast();
      if (synced || !widget.session.enableRemoteSync) {
        _titleCtrl.clear();
        _bodyCtrl.clear();
      }
    });
    await _saveHistory();
    if (widget.session.enableRemoteSync) {
      unawaited(_pollMessageAcks());
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          synced
              ? '$targetLabel 쪽지 전송 완료 (교실 홈 실시간 동기화)'
              : (authFailed
                  ? '$targetLabel 쪽지 동기화 실패 (인증 만료 — 입력 내용 유지됨)'
                  : '$targetLabel 쪽지 로컬 기록 완료 (오프라인 저장 — 재전송 가능)'),
        ),
        backgroundColor: synced
            ? BodockColors.primary
            : (authFailed ? BodockColors.danger : BodockColors.indigo),
        behavior: SnackBarBehavior.floating,
        action: (!synced && widget.session.enableRemoteSync)
            ? SnackBarAction(
                label: '재시도',
                textColor: Colors.white,
                onPressed: _sendMessage,
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveSchool = _effectiveSchoolCode;
    final canonicalClassId = _allClasses ? 'ALL' : '$_grade-$_classNo';
    final targetPath = effectiveSchool.isEmpty
        ? '학교 코드 미설정 (발송 전 학교 선택 필요)'
        : BodockRtdbPaths.messageLatestPath(
            effectiveSchool,
            classKey: canonicalClassId,
            withJsonSuffix: true,
          );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConsolePageHeader(
            icon: Icons.mark_chat_unread_rounded,
            title: '교실 쪽지 발송',
            subtitle:
                'RTDB 온라인 교실 조회 및 교실 홈 실시간 쪽지 전달 (messages/.../latest)',
            accentColor: BodockColors.primary,
            trailing: IconButton(
              onPressed: _loadingOnline ? null : _fetchOnlineRoomsFromEatCalls,
              tooltip: '온라인 교실 새로고침',
              icon: _loadingOnline
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: BodockColors.cyan,
                      ),
                    )
                  : const Icon(
                      Icons.refresh_rounded,
                      color: BodockColors.cyan,
                    ),
            ),
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '수신 교실 선택',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    ConsoleBadge(
                      label: _onlineRooms.isEmpty
                          ? '수동 선택 모드'
                          : '온라인 ${_onlineRooms.length}개 교실',
                      color: _onlineRooms.isEmpty
                          ? BodockColors.indigo
                          : BodockColors.success,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      selected: _allClasses,
                      onSelected: (v) => setState(() => _allClasses = v),
                      backgroundColor: BodockColors.card,
                      selectedColor:
                          BodockColors.primary.withValues(alpha: 0.25),
                      side: BorderSide(
                        color: _allClasses
                            ? BodockColors.primary
                            : BodockColors.border,
                      ),
                      label: Text(
                        '전체 학급 발송',
                        style: TextStyle(
                          color: _allClasses
                              ? BodockColors.cyan
                              : BodockColors.textSecondary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (!_allClasses) ...[
                      ConsoleNumberStepper(
                        label: '학년',
                        value: _grade,
                        min: 1,
                        max: 6,
                        onChanged: (v) => setState(() => _grade = v),
                      ),
                      ConsoleNumberStepper(
                        label: '반',
                        value: _classNo,
                        min: 1,
                        max: 15,
                        onChanged: (v) => setState(() => _classNo = v),
                      ),
                    ],
                    ChoiceChip(
                      selected: _priority == 'normal',
                      onSelected: (_) => setState(() => _priority = 'normal'),
                      label: const Text('일반'),
                      backgroundColor: BodockColors.card,
                      selectedColor:
                          BodockColors.primary.withValues(alpha: 0.25),
                    ),
                    ChoiceChip(
                      selected: _priority == 'urgent',
                      onSelected: (_) => setState(() => _priority = 'urgent'),
                      label: const Text('긴급'),
                      backgroundColor: BodockColors.card,
                      selectedColor:
                          BodockColors.danger.withValues(alpha: 0.25),
                    ),
                  ],
                ),
                if (_onlineRooms.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _onlineRooms
                        .map(
                          (label) => ConsoleBadge(
                            label: label,
                            color: BodockColors.success,
                            icon: Icons.sensors_rounded,
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: _titleCtrl,
                  decoration: consoleInputDecoration(
                    label: '쪽지 제목',
                    hint: '예: 종례 시간 변경 안내',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bodyCtrl,
                  maxLines: 3,
                  decoration: consoleInputDecoration(
                    label: '전달 내용',
                    hint: '교실 전자칠판에 표시할 안내 문구를 입력하세요.',
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _quickPhrases.map((phrase) {
                    return ActionChip(
                      backgroundColor: BodockColors.card,
                      side: const BorderSide(color: BodockColors.border),
                      label: Text(
                        phrase,
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          _bodyCtrl.text = phrase;
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'RTDB 경로: $targetPath',
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _sending ? null : _sendMessage,
                      style: FilledButton.styleFrom(
                        backgroundColor: _priority == 'urgent'
                            ? BodockColors.danger
                            : BodockColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.send_rounded, size: 17),
                      label: Text(
                        _sending ? '전송 중...' : '쪽지 보내기',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '로컬 발송 히스토리',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConsoleBadge(
                      label: '${_history.length}건',
                      color: BodockColors.cyan,
                    ),
                    const Spacer(),
                    IconButton(
                      key: const Key('teacher_msg_ack_refresh_btn'),
                      tooltip: '확인 상태 새로고침',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.session.enableRemoteSync
                          ? () => unawaited(_pollMessageAcks())
                          : null,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_history.isEmpty)
                  const Text(
                    '아직 발송된 쪽지가 없습니다. 위에서 대상 교실과 내용을 입력해 전송하세요.',
                    style: TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 13,
                    ),
                  )
                else
                  ..._history.map((item) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: BodockColors.card,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: item.isUrgent
                              ? BodockColors.danger.withValues(alpha: 0.6)
                              : BodockColors.border,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ConsoleBadge(
                                label: item.targetLabel,
                                color: BodockColors.primary,
                              ),
                              const SizedBox(width: 6),
                              ConsoleBadge(
                                label: item.isUrgent ? '긴급' : '일반',
                                color: item.isUrgent
                                    ? BodockColors.danger
                                    : BodockColors.textSecondary,
                              ),
                              const Spacer(),
                              Text(
                                item.timeLabel,
                                style: const TextStyle(
                                  color: BodockColors.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            item.title,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (item.body.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              item.body,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          _buildAckStatusSection(
                            item,
                            _acksByMessageId[item.id] ?? const <MessageAckEntry>[],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAckStatusSection(
    TeacherMessageRecord item,
    List<MessageAckEntry> acks,
  ) {
    final hasAcks = acks.isNotEmpty;
    return Container(
      key: Key('teacher_msg_ack_${item.id}'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: hasAcks
            ? BodockColors.success.withValues(alpha: 0.08)
            : BodockColors.surface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: hasAcks
              ? BodockColors.success.withValues(alpha: 0.35)
              : BodockColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ConsoleBadge(
                label: hasAcks ? '확인 ${acks.length}개 교실' : '확인 대기',
                color: hasAcks
                    ? BodockColors.success
                    : BodockColors.textSecondary,
                icon: hasAcks
                    ? Icons.done_all_rounded
                    : Icons.schedule_rounded,
              ),
              if (hasAcks && acks.first.formattedTime.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  '최근 확인 ${acks.first.formattedTime}',
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
          if (hasAcks) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: acks.map((ack) {
                final parts = <String>[
                  ack.displayLabel,
                  if (ack.responderName.isNotEmpty) ack.responderName,
                  if (ack.formattedTime.isNotEmpty) ack.formattedTime,
                ];
                final label = parts.join(' · ');
                return Tooltip(
                  message: ack.responseText.isNotEmpty
                      ? '${ack.displayLabel}: ${ack.responseText}'
                      : label,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: BodockColors.success.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }
}
