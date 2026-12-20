import 'dart:convert';

/// Represents a `.tbp` (TextbookPro) link descriptor stored in Google Drive
/// `appDataFolder` (or local fallback cache) and opened in Classroom CloudDock.
class BodockTbpLink {
  const BodockTbpLink({
    required this.id,
    required this.title,
    required this.url,
    required this.createdAtMs,
    this.localPath,
    this.pageTurnMode,
  });

  final String id;
  final String title;
  final String url;
  final int createdAtMs;
  final String? localPath;
  final String? pageTurnMode;

  String get fileName {
    final clean = title.trim().isEmpty ? '스마트_교과서' : title.trim();
    return clean.toLowerCase().endsWith('.tbp') ? clean : '$clean.tbp';
  }

  static bool isValidTbpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.trim().isNotEmpty;
  }

  BodockTbpLink copyWith({
    String? id,
    String? title,
    String? url,
    int? createdAtMs,
    String? localPath,
    String? pageTurnMode,
  }) =>
      BodockTbpLink(
        id: id ?? this.id,
        title: title ?? this.title,
        url: url ?? this.url,
        createdAtMs: createdAtMs ?? this.createdAtMs,
        localPath: localPath ?? this.localPath,
        pageTurnMode: pageTurnMode ?? this.pageTurnMode,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'url': url,
        'createdAtMs': createdAtMs,
        if (localPath != null && localPath!.trim().isNotEmpty)
          'localPath': localPath!.trim(),
        if (pageTurnMode != null && pageTurnMode!.trim().isNotEmpty)
          'pageTurnMode': pageTurnMode!.trim(),
      };

  static BodockTbpLink? fromJson(Map<String, dynamic> json) {
    final url = (json['url'] ?? json['tbpUrl'] ?? '').toString().trim();
    if (!isValidTbpUrl(url)) return null;
    final id = (json['id'] ?? '').toString().trim();
    final title = (json['title'] ?? '').toString().trim();
    final createdAt = json['createdAtMs'] is num
        ? (json['createdAtMs'] as num).toInt()
        : (json['createdAt'] is num ? (json['createdAt'] as num).toInt() : 0);
    final localPath = (json['localPath'] ?? '').toString().trim();
    final pageTurnMode = (json['pageTurnMode'] ?? '').toString().trim();
    return BodockTbpLink(
      id: id.isEmpty ? 'tbp_${createdAt > 0 ? createdAt : 0}' : id,
      title: title.isEmpty ? '스마트 교과서' : title,
      url: url,
      createdAtMs: createdAt,
      localPath: localPath.isEmpty ? null : localPath,
      pageTurnMode: pageTurnMode.isEmpty ? null : pageTurnMode,
    );
  }

  static String encodeList(List<BodockTbpLink> links) =>
      jsonEncode(links.map((e) => e.toJson()).toList(growable: false));

  static List<BodockTbpLink> decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <BodockTbpLink>[];
      final out = <BodockTbpLink>[];
      for (final item in decoded) {
        if (item is Map) {
          final parsed = fromJson(Map<String, dynamic>.from(item));
          if (parsed != null) out.add(parsed);
        }
      }
      return out;
    } catch (_) {
      return const <BodockTbpLink>[];
    }
  }

  Map<String, dynamic> toFileEntry() => <String, dynamic>{
        'id': id,
        'name': fileName,
        'mimeType': 'application/vnd.bodock.tbp',
        'tbpUrl': url,
        'url': url,
        'space': 'appDataFolder',
        'createdAt': createdAtMs,
        if (localPath != null && localPath!.trim().isNotEmpty)
          'localPath': localPath!.trim(),
        if (pageTurnMode != null && pageTurnMode!.trim().isNotEmpty)
          'pageTurnMode': pageTurnMode!.trim(),
      };

  String toTbpJsonString() => jsonEncode(<String, dynamic>{
        'schema': 'bodock.tbp.v1',
        'title': title.trim(),
        'url': url.trim(),
        'createdAt': createdAtMs,
        if (pageTurnMode != null && pageTurnMode!.trim().isNotEmpty)
          'pageTurnMode': pageTurnMode!.trim(),
      });

  static BodockTbpLink? fromTbpJsonString(
    String raw, {
    String fallbackId = 'tbp_item',
    String fallbackTitle = '스마트 교과서',
  }) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final url = (decoded['url'] ?? decoded['tbpUrl'] ?? '').toString().trim();
      if (!isValidTbpUrl(url)) return null;
      final title = (decoded['title'] ?? decoded['name'] ?? fallbackTitle)
          .toString()
          .trim();
      final createdAt = decoded['createdAt'] is num
          ? (decoded['createdAt'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch;
      final pageTurnMode = (decoded['pageTurnMode'] ?? '').toString().trim();
      return BodockTbpLink(
        id: fallbackId,
        title: title.isEmpty ? fallbackTitle : title,
        url: url,
        createdAtMs: createdAt,
        pageTurnMode: pageTurnMode.isEmpty ? null : pageTurnMode,
      );
    } catch (_) {
      return null;
    }
  }
}
