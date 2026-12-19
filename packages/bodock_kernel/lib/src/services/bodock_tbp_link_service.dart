import 'dart:convert';

/// Represents a `.tbp` (TextbookPro) link descriptor stored in Google Drive
/// `appDataFolder` (or local fallback cache) and opened in Classroom CloudDock.
class BodockTbpLink {
  const BodockTbpLink({
    required this.id,
    required this.title,
    required this.url,
    required this.createdAtMs,
  });

  final String id;
  final String title;
  final String url;
  final int createdAtMs;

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

  Map<String, dynamic> toFileEntry() => <String, dynamic>{
        'id': id,
        'name': fileName,
        'mimeType': 'application/vnd.bodock.tbp',
        'tbpUrl': url,
        'url': url,
        'space': 'appDataFolder',
        'createdAt': createdAtMs,
      };

  String toTbpJsonString() => jsonEncode(<String, dynamic>{
        'schema': 'bodock.tbp.v1',
        'title': title.trim(),
        'url': url.trim(),
        'createdAt': createdAtMs,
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
      return BodockTbpLink(
        id: fallbackId,
        title: title.isEmpty ? fallbackTitle : title,
        url: url,
        createdAtMs: createdAt,
      );
    } catch (_) {
      return null;
    }
  }
}
