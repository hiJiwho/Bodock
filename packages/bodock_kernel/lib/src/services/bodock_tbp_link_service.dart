import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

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

  static final RegExp _kWhitespaceOrControlRe = RegExp(r'[\s\x00-\x1F\x7F]');
  static final RegExp _kDnsLabelRe =
      RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
  static final RegExp _kNumericDottedRe = RegExp(r'^\d+(?:\.\d+)*$');
  static final RegExp _kTldRe =
      RegExp(r'^(?:[a-zA-Z]{2,63}|xn--[a-zA-Z0-9-]{2,59})$');
  static final RegExp _kPortDigitsRe = RegExp(r'^\d{1,5}$');

  static bool isValidTbpUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    if (_kWhitespaceOrControlRe.hasMatch(trimmed)) return false;

    final lower = trimmed.toLowerCase();
    final int schemeEnd;
    if (lower.startsWith('https://')) {
      schemeEnd = 8;
    } else if (lower.startsWith('http://')) {
      schemeEnd = 7;
    } else {
      return false;
    }

    // Extract raw authority before first '/', '?' or '#' so valid paths
    // containing embedded URLs (e.g. "/redirect/https://www.neis.go.kr") are
    // allowed while double-pasted authorities remain rejected.
    final rest = trimmed.substring(schemeEnd);
    final queryOrFragIdx = rest.indexOf(RegExp(r'[?#]'));
    final authorityAndPath =
        queryOrFragIdx >= 0 ? rest.substring(0, queryOrFragIdx) : rest;
    final slashIdx = authorityAndPath.indexOf('/');
    final authority =
        slashIdx >= 0 ? authorityAndPath.substring(0, slashIdx) : authorityAndPath;
    if (authority.isEmpty ||
        authority.contains('@') ||
        authority.contains('://')) {
      return false;
    }

    // Validate host & optional port directly on raw authority so empty ports
    // (e.g. "host:") and malformed IPv6 brackets are rejected.
    String hostPart;
    String? portPart;
    if (authority.startsWith('[')) {
      final closeBracket = authority.indexOf(']');
      if (closeBracket <= 1) return false;
      hostPart = authority.substring(1, closeBracket);
      final afterBracket = authority.substring(closeBracket + 1);
      if (afterBracket.isNotEmpty) {
        if (!afterBracket.startsWith(':')) return false;
        portPart = afterBracket.substring(1);
      }
      try {
        Uri.parseIPv6Address(hostPart);
      } catch (_) {
        return false;
      }
    } else {
      final colonIdx = authority.indexOf(':');
      if (colonIdx >= 0) {
        // Multiple colons outside brackets is invalid.
        if (authority.indexOf(':', colonIdx + 1) >= 0) return false;
        hostPart = authority.substring(0, colonIdx);
        portPart = authority.substring(colonIdx + 1);
      } else {
        hostPart = authority;
      }
      if (!_isValidHostOrIpv4(hostPart)) return false;
    }

    if (portPart != null) {
      if (!_kPortDigitsRe.hasMatch(portPart)) return false;
      final port = int.tryParse(portPart);
      if (port == null || port <= 0 || port > 65535) return false;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.trim().isNotEmpty;
  }

  static bool _isValidHostOrIpv4(String host) {
    if (host.isEmpty || host.length > 253) return false;
    if (host.startsWith('.') || host.endsWith('.')) return false;
    final lower = host.toLowerCase();
    if (lower == 'localhost') return true;
    if (_kNumericDottedRe.hasMatch(lower)) {
      try {
        Uri.parseIPv4Address(lower);
        return true;
      } catch (_) {
        return false;
      }
    }
    final labels = lower.split('.');
    if (labels.length < 2) return false;
    for (final label in labels) {
      if (!_kDnsLabelRe.hasMatch(label)) return false;
    }
    return _kTldRe.hasMatch(labels.last);
  }

  static String _fallbackId({
    required String url,
    required String title,
    required int createdAt,
  }) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    final seed = '$url\u0000$title\u0000$createdAt';
    for (final unit in seed.codeUnits) {
      h1 = ((h1 ^ unit) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ (unit + 17)) * 0x01000193) & 0xffffffff;
    }
    final hex = h1.toRadixString(16).padLeft(8, '0') +
        h2.toRadixString(16).padLeft(8, '0');
    return createdAt > 0 ? 'tbp_${createdAt}_$hex' : 'tbp_$hex';
  }

  BodockTbpLink copyWith({
    String? id,
    String? title,
    String? url,
    int? createdAtMs,
    String? localPath,
    bool clearLocalPath = false,
    String? pageTurnMode,
    bool clearPageTurnMode = false,
  }) =>
      BodockTbpLink(
        id: id ?? this.id,
        title: title ?? this.title,
        url: url ?? this.url,
        createdAtMs: createdAtMs ?? this.createdAtMs,
        localPath: clearLocalPath ? null : (localPath ?? this.localPath),
        pageTurnMode:
            clearPageTurnMode ? null : (pageTurnMode ?? this.pageTurnMode),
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
      id: id.isEmpty
          ? _fallbackId(url: url, title: title, createdAt: createdAt)
          : id,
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
    } catch (e) {
      debugPrint('[BodockTbpLink] decodeList failed: $e');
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
    } catch (e) {
      debugPrint('[BodockTbpLink] fromTbpJsonString failed: $e');
      return null;
    }
  }
}
