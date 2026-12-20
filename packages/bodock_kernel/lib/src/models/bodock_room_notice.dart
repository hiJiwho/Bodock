/// Structured notice model for dedicated rooms (전용실 공지) and classroom
/// notices stored under KV namespace `sys-school`, key
/// `special_room_notices_<roomId|default>`.
///
/// Backward compatibility (v1 -> v2):
/// - Legacy v1 entries stored `{text, sender, time}` (or plain strings).
/// - v2 structured entries store `{id, title, content, text, target, period,
///   sender, time, createdAt, updatedAt, schemaVersion: 2}`.
/// - `text` is always mirrored on serialization so legacy readers continue to
///   display the notice without migration breakage.
class BodockRoomNotice {
  const BodockRoomNotice({
    required this.id,
    this.title = '',
    this.content = '',
    this.target = '',
    this.period = '',
    this.sender = '전용실 관리자',
    this.time = '',
    this.createdAt = '',
    this.updatedAt = '',
    this.schemaVersion = currentSchemaVersion,
  });

  static const int currentSchemaVersion = 2;

  final String id;
  final String title;
  final String content;
  final String target;
  final String period;
  final String sender;
  final String time;
  final String createdAt;
  final String updatedAt;
  final int schemaVersion;

  static int _idSeq = 0;

  static String generateId({DateTime? now}) {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    _idSeq = (_idSeq + 1) % 100000;
    return 'notice-$ts-$_idSeq';
  }

  /// Legacy single-line representation preserved in the `text` JSON field.
  String get legacyText {
    final t = title.trim();
    final c = content.trim();
    if (t.isNotEmpty && c.isNotEmpty) return '$t — $c';
    if (c.isNotEmpty) return c;
    return t;
  }

  /// Primary display headline (title when present, otherwise content).
  String get displayHeading {
    final t = title.trim();
    return t.isNotEmpty ? t : content.trim();
  }

  bool get isStructured =>
      schemaVersion >= currentSchemaVersion ||
      title.trim().isNotEmpty ||
      target.trim().isNotEmpty ||
      period.trim().isNotEmpty;

  BodockRoomNotice copyWith({
    String? id,
    String? title,
    String? content,
    String? target,
    String? period,
    String? sender,
    String? time,
    String? createdAt,
    String? updatedAt,
    int? schemaVersion,
  }) {
    return BodockRoomNotice(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      target: target ?? this.target,
      period: period ?? this.period,
      sender: sender ?? this.sender,
      time: time ?? this.time,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'content': content,
      'text': legacyText,
      'target': target,
      'period': period,
      'sender': sender,
      'time': time,
      if (createdAt.isNotEmpty) 'createdAt': createdAt,
      if (updatedAt.isNotEmpty) 'updatedAt': updatedAt,
      'schemaVersion': currentSchemaVersion,
    };
  }

  /// Parses either a v2 structured map, a legacy v1 `{text, sender, time}` map,
  /// or a raw string. Returns `null` if the entry contains no usable text.
  static BodockRoomNotice? fromDynamic(
    dynamic raw, {
    int fallbackIndex = 0,
  }) {
    if (raw == null) return null;
    if (raw is BodockRoomNotice) {
      return raw.legacyText.isEmpty ? null : raw;
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      return BodockRoomNotice(
        id: 'legacy-$fallbackIndex-${trimmed.hashCode}',
        content: trimmed,
        schemaVersion: 1,
      );
    }
    if (raw is Map) {
      final title = (raw['title'] ?? '').toString().trim();
      final explicitContent =
          (raw['content'] ?? raw['body'] ?? raw['message'] ?? '')
              .toString()
              .trim();
      final rawText = (raw['text'] ?? '').toString().trim();
      final content = explicitContent.isNotEmpty
          ? explicitContent
          : (title.isEmpty ? rawText : '');
      if (title.isEmpty && content.isEmpty) return null;

      final target = (raw['target'] ?? '').toString().trim();
      final period = (raw['period'] ?? '').toString().trim();
      final senderRaw = (raw['sender'] ?? '').toString().trim();
      final sender = senderRaw.isNotEmpty ? senderRaw : '전용실 관리자';
      final time = (raw['time'] ?? '').toString().trim();
      final createdAt = (raw['createdAt'] ?? '').toString().trim();
      final updatedAt = (raw['updatedAt'] ?? '').toString().trim();

      final rawSchema = raw['schemaVersion'];
      final schemaVersion = rawSchema is int
          ? rawSchema
          : (int.tryParse(rawSchema?.toString() ?? '') ??
              ((title.isNotEmpty || target.isNotEmpty || period.isNotEmpty)
                  ? currentSchemaVersion
                  : 1));

      final rawId = (raw['id'] ?? '').toString().trim();
      final id = rawId.isNotEmpty
          ? rawId
          : 'legacy-$fallbackIndex-${'$title|$content|$time'.hashCode}';

      return BodockRoomNotice(
        id: id,
        title: title,
        content: content,
        target: target,
        period: period,
        sender: sender,
        time: time,
        createdAt: createdAt,
        updatedAt: updatedAt,
        schemaVersion: schemaVersion,
      );
    }
    return null;
  }

  /// Safely parses a KV payload (list or single entry) into structured notices.
  static List<BodockRoomNotice> parseList(dynamic raw) {
    if (raw == null) return const <BodockRoomNotice>[];
    if (raw is List) {
      final result = <BodockRoomNotice>[];
      for (var i = 0; i < raw.length; i++) {
        final parsed = fromDynamic(raw[i], fallbackIndex: i);
        if (parsed != null) {
          result.add(parsed);
        }
      }
      return result;
    }
    final single = fromDynamic(raw, fallbackIndex: 0);
    return single == null ? const <BodockRoomNotice>[] : <BodockRoomNotice>[single];
  }
}
