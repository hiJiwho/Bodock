import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

/// Interactive hotspot overlay entry inside a TBP (Textbook Pro) document.
class TbpHotspot {
  final String id;
  final int page;
  final double x;
  final double y;
  final double width;
  final double height;

  /// Canonical hotspot type: `'url'`, `'note'`, `'quiz'`, or `'video'`.
  final String type;
  final String title;
  final String targetUrl;
  final String content;

  const TbpHotspot({
    required this.id,
    this.page = 1,
    this.x = 0.0,
    this.y = 0.0,
    this.width = 0.08,
    this.height = 0.08,
    this.type = 'url',
    this.title = '',
    this.targetUrl = '',
    this.content = '',
  });

  /// Normalizes Boardest / TBP hotspot type strings to `'url'`, `'note'`, `'quiz'`, or `'video'`.
  static String normalizeType(Object? raw) {
    final value = (raw ?? '').toString().trim().toLowerCase();
    switch (value) {
      case 'note':
      case 'memo':
      case 'text':
      case 'sticky':
        return 'note';
      case 'quiz':
      case 'question':
      case 'poll':
        return 'quiz';
      case 'video':
      case 'vid':
      case 'youtube':
      case 'mp4':
        return 'video';
      case 'url':
      case 'link':
      case 'web':
      default:
        return 'url';
    }
  }

  factory TbpHotspot.fromJson(
    Map<String, dynamic> json, {
    int defaultPage = 1,
    String fallbackId = '',
  }) {
    final normalizedType = normalizeType(json['type']);
    final rawValue = (json['value'] ?? '').toString().trim();

    final rawTargetUrl =
        (json['targetUrl'] ?? json['url'] ?? json['href'] ?? '').toString().trim();
    final rawContent =
        (json['content'] ?? json['memo'] ?? json['body'] ?? json['text'] ?? '')
            .toString()
            .trim();

    final isUrlLike = normalizedType == 'url' || normalizedType == 'video';
    final resolvedTargetUrl =
        rawTargetUrl.isNotEmpty ? rawTargetUrl : (isUrlLike ? rawValue : '');
    final resolvedContent =
        rawContent.isNotEmpty ? rawContent : (!isUrlLike ? rawValue : '');

    return TbpHotspot(
      id: (json['id'] ?? fallbackId).toString().trim(),
      page: _parseInt(json['page'] ?? json['pageIndex'], defaultPage),
      x: _parseDouble(json['x'] ?? json['rx'] ?? json['left'], 0.0),
      y: _parseDouble(json['y'] ?? json['ry'] ?? json['top'], 0.0),
      width: _parseDouble(json['width'] ?? json['w'], 0.08),
      height: _parseDouble(json['height'] ?? json['h'], 0.08),
      type: normalizedType,
      title: (json['title'] ?? json['name'] ?? json['label'] ?? '').toString().trim(),
      targetUrl: resolvedTargetUrl,
      content: resolvedContent,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'page': page,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'type': type,
        'title': title,
        'targetUrl': targetUrl,
        'content': content,
      };

  TbpHotspot copyWith({
    String? id,
    int? page,
    double? x,
    double? y,
    double? width,
    double? height,
    String? type,
    String? title,
    String? targetUrl,
    String? content,
  }) {
    return TbpHotspot(
      id: id ?? this.id,
      page: page ?? this.page,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      type: type ?? this.type,
      title: title ?? this.title,
      targetUrl: targetUrl ?? this.targetUrl,
      content: content ?? this.content,
    );
  }

  static int _parseInt(Object? value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value == null) return fallback;
    return int.tryParse(value.toString().trim()) ?? fallback;
  }

  static double _parseDouble(Object? value, double fallback) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value == null) return fallback;
    return double.tryParse(value.toString().trim()) ?? fallback;
  }
}

/// Resolved TBP (Textbook Pro) document containing metadata, presentable URL,
/// hotspots, and per-page raw pen overlay payloads.
class TbpDocument {
  final String id;
  final String title;
  final String publisher;
  final String subject;
  final String grade;
  final bool isPointerShell;
  final String sourcePath;
  final String webUrl;
  final int totalPages;
  final List<TbpHotspot> hotspots;
  final Map<int, String> penPages;
  final Map<String, dynamic> rawMeta;

  const TbpDocument({
    required this.id,
    required this.title,
    this.publisher = '',
    this.subject = '',
    this.grade = '',
    this.isPointerShell = false,
    this.sourcePath = '',
    this.webUrl = '',
    this.totalPages = 1,
    this.hotspots = const <TbpHotspot>[],
    this.penPages = const <int, String>{},
    this.rawMeta = const <String, dynamic>{},
  });

  bool get hasError => rawMeta.containsKey('error');

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'publisher': publisher,
        'subject': subject,
        'grade': grade,
        'isPointerShell': isPointerShell,
        'sourcePath': sourcePath,
        'webUrl': webUrl,
        'totalPages': totalPages,
        'hotspots': hotspots.map((h) => h.toJson()).toList(),
        'penPages': penPages.map((k, v) => MapEntry(k.toString(), v)),
        'rawMeta': rawMeta,
      };
}

/// Pure-Dart resolver for Boardest / Bo-dock TBP (Textbook Pro) files.
///
/// Supports:
/// - Pointer Shell JSON (`.tbp`, `.tbp.bst`)
/// - Store-0 / standard ZIP archives (`.bsttbp`, `.tbp`, `.tbs`)
/// - Unpacked local TBP directories
class TbpResolver {
  TbpResolver._();

  static const List<String> _supportedExtensions = <String>[
    '.tbp.bst',
    '.bsttbp',
    '.tbp',
    '.tbs',
  ];

  static const List<String> _metaFileNames = <String>[
    'meta.bstsave',
    'manifest.json',
    'info.json',
  ];

  /// Returns `true` if [path] ends with a recognized TBP extension
  /// (`.tbp`, `.tbp.bst`, `.bsttbp`, `.tbs`), case-insensitively.
  static bool isTbpPath(String path) {
    final lower = path.trim().toLowerCase();
    if (lower.isEmpty) return false;
    for (final ext in _supportedExtensions) {
      if (lower.endsWith(ext)) return true;
    }
    return false;
  }

  /// Formats web presentation URLs for embedded/present mode:
  /// - Canva edit/view URLs -> `/view?embed`
  /// - Google Slides `/edit` (or bare deck URLs) -> `/present`
  /// - MiriCanvas design/view links -> `/v/{id}?mode=presentation`
  /// - Leaves other valid HTTP(S) URLs intact.
  static String formatPresentUrl(String rawUrl) {
    var url = rawUrl.trim();
    if (url.isEmpty) return '';

    // Unwrap iframe snippet if pasted directly.
    if (url.contains('<iframe') || url.contains('src=')) {
      final srcMatch = RegExp(
        r'''src\s*=\s*["']([^"']+)["']''',
        caseSensitive: false,
      ).firstMatch(url);
      final extracted = srcMatch?.group(1)?.trim();
      if (extracted != null && extracted.isNotEmpty) {
        url = extracted;
      }
    }

    final hasHttpScheme =
        url.startsWith('http://') || url.startsWith('https://');
    final hasOtherScheme = !hasHttpScheme &&
        RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(url);
    if (hasOtherScheme) {
      return url;
    }

    final normalizedUrl = hasHttpScheme ? url : 'https://$url';
    final uri = Uri.tryParse(normalizedUrl);
    if (uri == null || uri.host.isEmpty) {
      return rawUrl.trim();
    }

    final host = uri.host.toLowerCase();
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    // 1. Canva
    if (host == 'canva.com' || host.endsWith('.canva.com')) {
      final designIdx = segs.indexOf('design');
      if (designIdx >= 0 && segs.length >= designIdx + 3) {
        final designId = segs[designIdx + 1];
        final third = segs[designIdx + 2];
        final isAction = third == 'edit' ||
            third == 'view' ||
            third == 'watch' ||
            third == 'present';
        if (isAction) {
          return 'https://www.canva.com/design/$designId/view?embed';
        }
        return 'https://www.canva.com/design/$designId/$third/view?embed';
      }
      if (designIdx >= 0 && segs.length == designIdx + 2) {
        return 'https://www.canva.com/design/${segs[designIdx + 1]}/view?embed';
      }
      if (!normalizedUrl.contains('embed')) {
        return normalizedUrl.contains('?')
            ? '$normalizedUrl&embed'
            : '$normalizedUrl?embed';
      }
      return normalizedUrl;
    }

    // 2. Google Slides / Docs
    if (host == 'docs.google.com') {
      final slidesMatch =
          RegExp(r'/presentation/d/([a-zA-Z0-9_-]+)').firstMatch(normalizedUrl);
      if (slidesMatch != null) {
        if (RegExp(r'/(?:present|embed|pubembed)(?:[/?#]|$)').hasMatch(normalizedUrl)) {
          return normalizedUrl;
        }
        final deckId = slidesMatch.group(1)!;
        final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
        return 'https://docs.google.com/presentation/d/$deckId/present$fragment';
      }
      if (normalizedUrl.contains('/document/d/') &&
          normalizedUrl.contains('/edit')) {
        return normalizedUrl.replaceFirst(RegExp(r'/edit.*$'), '/preview');
      }
      return normalizedUrl;
    }

    // 3. MiriCanvas
    if (host == 'miricanvas.com' || host.endsWith('.miricanvas.com')) {
      final vIdx = segs.indexOf('v');
      if (vIdx >= 0 && segs.length > vIdx + 1) {
        return 'https://www.miricanvas.com/v/${segs[vIdx + 1]}?mode=presentation';
      }
      final designIdx = segs.indexOf('design');
      if (designIdx >= 0 && segs.length > designIdx + 1) {
        return 'https://www.miricanvas.com/v/${segs[designIdx + 1]}?mode=presentation';
      }
      final sIdx = segs.indexOf('s');
      if (sIdx >= 0 && segs.length > sIdx + 1) {
        return 'https://www.miricanvas.com/v/${segs[sIdx + 1]}?mode=presentation';
      }
      return normalizedUrl;
    }

    // Leave all other valid HTTP(S) URLs intact.
    return hasHttpScheme ? url : normalizedUrl;
  }

  /// Resolves a local TBP file (or unpacked TBP directory) into a [TbpDocument].
  /// Never throws; returns a fallback [TbpDocument] with `rawMeta['error']` on failure.
  static Future<TbpDocument> resolveFile(String localPath) async {
    final fallbackTitle = _basenameWithoutTbpExt(localPath);
    try {
      final entityType = await FileSystemEntity.type(localPath);
      if (entityType == FileSystemEntityType.directory) {
        return await _resolveDirectory(Directory(localPath), fallbackTitle);
      }
      if (entityType == FileSystemEntityType.file) {
        final bytes = await File(localPath).readAsBytes();
        return resolveBytes(
          bytes,
          fallbackTitle: fallbackTitle,
          sourcePath: localPath,
        );
      }
      return _errorDocument(
        title: fallbackTitle,
        sourcePath: localPath,
        error: 'File not found: $localPath',
      );
    } catch (e) {
      return _errorDocument(
        title: fallbackTitle,
        sourcePath: localPath,
        error: 'Failed to read TBP file: $e',
      );
    }
  }

  /// Resolves raw bytes of a TBP file (Pointer Shell JSON or ZIP archive).
  /// Never throws; returns a fallback [TbpDocument] with `rawMeta['error']` on failure.
  static TbpDocument resolveBytes(
    List<int> bytes, {
    String? fallbackTitle,
    String? sourcePath,
  }) {
    final safeSource = sourcePath ?? '';
    final resolvedFallbackTitle = (fallbackTitle != null && fallbackTitle.trim().isNotEmpty)
        ? fallbackTitle.trim()
        : (safeSource.isNotEmpty ? _basenameWithoutTbpExt(safeSource) : 'Untitled TBP');

    if (bytes.isEmpty) {
      return _errorDocument(
        title: resolvedFallbackTitle,
        sourcePath: safeSource,
        error: 'Empty TBP payload',
      );
    }

    try {
      // Case 1: Pointer Shell JSON (UTF-8 JSON starting with '{')
      final firstNonWs = _firstNonWhitespaceByte(bytes);
      if (firstNonWs == 0x7B) {
        final jsonDoc = _tryResolvePointerShell(
          bytes,
          fallbackTitle: resolvedFallbackTitle,
          sourcePath: safeSource,
        );
        if (jsonDoc != null) return jsonDoc;
      }

      // Case 2: Store-0 / Standard ZIP archive via package:archive
      final zipDoc = _tryResolveZipArchive(
        bytes,
        fallbackTitle: resolvedFallbackTitle,
        sourcePath: safeSource,
      );
      if (zipDoc != null) return zipDoc;

      return _errorDocument(
        title: resolvedFallbackTitle,
        sourcePath: safeSource,
        error: 'Unsupported or corrupt TBP format',
      );
    } catch (e) {
      return _errorDocument(
        title: resolvedFallbackTitle,
        sourcePath: safeSource,
        error: 'Failed to parse TBP bytes: $e',
      );
    }
  }

  static TbpDocument? _tryResolvePointerShell(
    List<int> bytes, {
    required String fallbackTitle,
    required String sourcePath,
  }) {
    try {
      var text = utf8.decode(bytes, allowMalformed: true).trim();
      if (text.startsWith('\uFEFF')) {
        text = text.substring(1).trim();
      }
      if (!text.startsWith('{')) return null;

      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;

      final meta = Map<String, dynamic>.from(decoded);
      final typeVal = (meta['type'] ?? '').toString().trim().toUpperCase();
      final hasKnownKey = typeVal == 'TBP' ||
          typeVal == 'HTMLP' ||
          meta.containsKey('id') ||
          meta.containsKey('ID') ||
          meta.containsKey('folderId') ||
          meta.containsKey('webUrl') ||
          meta.containsKey('targetUrl') ||
          meta.containsKey('url') ||
          meta.containsKey('embedUrl');
      if (!hasKnownKey) return null;

      final hotspots = _extractHotspotsFromDynamic(
        meta['hotspots'],
        defaultPage: 1,
        idPrefix: 'shell_hs',
      );
      final penPages = _extractInlinePenPages(meta['penPages']);

      return _buildDocumentFromMeta(
        meta: meta,
        isPointerShell: true,
        fallbackTitle: fallbackTitle,
        sourcePath: sourcePath,
        hotspots: hotspots,
        penPages: penPages,
      );
    } catch (_) {
      return null;
    }
  }

  static TbpDocument? _tryResolveZipArchive(
    List<int> bytes, {
    required String fallbackTitle,
    required String sourcePath,
  }) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      return null;
    }

    if (archive.isEmpty) return null;

    Map<String, dynamic>? meta;
    int bestMetaPriority = _metaFileNames.length + 1;
    final hotspots = <TbpHotspot>[];
    final penPages = <int, String>{};
    int nextFallbackPenPage = 1;

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final normalizedPath = entry.name.replaceAll('\\', '/');
      final lowerPath = normalizedPath.toLowerCase();
      final fileName = _basename(normalizedPath);
      final lowerName = fileName.toLowerCase();

      // 1. Metadata file (meta.bstsave > manifest.json > info.json)
      final metaPriority = _metaFileNames.indexOf(lowerName);
      if (metaPriority >= 0 && metaPriority < bestMetaPriority) {
        final parsed = _decodeJsonMap(_entryBytes(entry));
        if (parsed != null) {
          meta = parsed;
          bestMetaPriority = metaPriority;
        }
        continue;
      }

      // 2. Hotspot files (HOTspot/*.bstsave, HOTspot/*/*.bstsave, hotspots/*.json, BBplus/*.json, hotspot_*.bstsave)
      if (_isHotspotEntry(lowerPath, lowerName)) {
        final entryText = _decodeUtf8(_entryBytes(entry));
        if (entryText != null && entryText.trim().isNotEmpty) {
          final inferredPage = _inferPageNumber(normalizedPath) ?? 1;
          try {
            final decoded = jsonDecode(entryText);
            hotspots.addAll(
              _extractHotspotsFromDynamic(
                decoded,
                defaultPage: inferredPage,
                idPrefix: _stripExtension(fileName),
              ),
            );
          } catch (_) {
            // Skip malformed hotspot entry without failing the whole archive.
          }
        }
        continue;
      }

      // 3. Pen overlay files (PEN/*.pen, PEN/*.svg, PEN/*.bstpen, PEN/*.json, pen_*.bstpen)
      if (_isPenEntry(lowerPath, lowerName)) {
        final entryText = _decodeUtf8(_entryBytes(entry));
        if (entryText != null && entryText.trim().isNotEmpty) {
          var pageNum = _inferPageNumber(normalizedPath);
          if (pageNum == null || penPages.containsKey(pageNum)) {
            while (penPages.containsKey(nextFallbackPenPage)) {
              nextFallbackPenPage++;
            }
            pageNum = nextFallbackPenPage;
          }
          penPages[pageNum] = entryText;
        }
      }
    }

    // If archive had no recognized metadata, hotspots, or pen overlays, still return
    // a valid archive document if it was a readable ZIP, or error if completely empty.
    if (meta == null && hotspots.isEmpty && penPages.isEmpty) {
      return _errorDocument(
        title: fallbackTitle,
        sourcePath: sourcePath,
        error: 'ZIP archive contains no TBP metadata, hotspots, or pen overlays',
      );
    }

    final resolvedMeta = meta ?? <String, dynamic>{};
    if (hotspots.isEmpty && resolvedMeta['hotspots'] != null) {
      hotspots.addAll(
        _extractHotspotsFromDynamic(
          resolvedMeta['hotspots'],
          defaultPage: 1,
          idPrefix: 'meta_hs',
        ),
      );
    }

    return _buildDocumentFromMeta(
      meta: resolvedMeta,
      isPointerShell: false,
      fallbackTitle: fallbackTitle,
      sourcePath: sourcePath,
      hotspots: hotspots,
      penPages: penPages,
    );
  }

  static Future<TbpDocument> _resolveDirectory(
    Directory dir,
    String fallbackTitle,
  ) async {
    Map<String, dynamic>? meta;
    for (final name in _metaFileNames) {
      final candidate = File('${dir.path}${Platform.pathSeparator}$name');
      if (await candidate.exists()) {
        final parsed = _decodeJsonMap(await candidate.readAsBytes());
        if (parsed != null) {
          meta = parsed;
          break;
        }
      }
    }

    final hotspots = <TbpHotspot>[];
    final penPages = <int, String>{};
    int nextFallbackPenPage = 1;

    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relPath = entity.path
          .substring(dir.path.length)
          .replaceAll('\\', '/')
          .replaceFirst(RegExp(r'^/'), '');
      final lowerPath = relPath.toLowerCase();
      final fileName = _basename(relPath);
      final lowerName = fileName.toLowerCase();

      if (_isHotspotEntry(lowerPath, lowerName)) {
        try {
          final text = await entity.readAsString();
          final decoded = jsonDecode(text);
          hotspots.addAll(
            _extractHotspotsFromDynamic(
              decoded,
              defaultPage: _inferPageNumber(relPath) ?? 1,
              idPrefix: _stripExtension(fileName),
            ),
          );
        } catch (_) {}
      } else if (_isPenEntry(lowerPath, lowerName)) {
        try {
          final text = await entity.readAsString();
          if (text.trim().isNotEmpty) {
            var pageNum = _inferPageNumber(relPath);
            if (pageNum == null || penPages.containsKey(pageNum)) {
              while (penPages.containsKey(nextFallbackPenPage)) {
                nextFallbackPenPage++;
              }
              pageNum = nextFallbackPenPage;
            }
            penPages[pageNum] = text;
          }
        } catch (_) {}
      }
    }

    if (meta == null && hotspots.isEmpty && penPages.isEmpty) {
      return _errorDocument(
        title: fallbackTitle,
        sourcePath: dir.path,
        error: 'Directory contains no TBP metadata, hotspots, or pen overlays',
      );
    }

    return _buildDocumentFromMeta(
      meta: meta ?? <String, dynamic>{},
      isPointerShell: false,
      fallbackTitle: fallbackTitle,
      sourcePath: dir.path,
      hotspots: hotspots,
      penPages: penPages,
    );
  }

  static TbpDocument _buildDocumentFromMeta({
    required Map<String, dynamic> meta,
    required bool isPointerShell,
    required String fallbackTitle,
    required String sourcePath,
    required List<TbpHotspot> hotspots,
    required Map<int, String> penPages,
  }) {
    final id = (meta['id'] ?? meta['ID'] ?? meta['folderId'] ?? '').toString().trim();
    final rawTitle = (meta['title'] ?? meta['name'] ?? '').toString().trim();
    final title = rawTitle.isNotEmpty ? rawTitle : fallbackTitle;
    final publisher = (meta['publisher'] ?? meta['author'] ?? '').toString().trim();
    final subject = (meta['subject'] ?? meta['course'] ?? '').toString().trim();
    final grade = (meta['grade'] ?? '').toString().trim();

    final rawUrl = (meta['webUrl'] ??
            meta['targetUrl'] ??
            meta['url'] ??
            meta['embedUrl'] ??
            '')
        .toString()
        .trim();
    final formattedUrl = rawUrl.isNotEmpty ? formatPresentUrl(rawUrl) : '';

    int totalPages = _parsePositiveInt(
      meta['totalPages'] ?? meta['pageCount'] ?? meta['pages'],
    );
    for (final h in hotspots) {
      if (h.page > totalPages) totalPages = h.page;
    }
    for (final p in penPages.keys) {
      if (p > totalPages) totalPages = p;
    }
    if (totalPages < 1) totalPages = 1;

    return TbpDocument(
      id: id,
      title: title,
      publisher: publisher,
      subject: subject,
      grade: grade,
      isPointerShell: isPointerShell,
      sourcePath: sourcePath,
      webUrl: formattedUrl,
      totalPages: totalPages,
      hotspots: List<TbpHotspot>.unmodifiable(hotspots),
      penPages: Map<int, String>.unmodifiable(penPages),
      rawMeta: Map<String, dynamic>.unmodifiable(meta),
    );
  }

  static TbpDocument _errorDocument({
    required String title,
    required String sourcePath,
    required String error,
  }) {
    return TbpDocument(
      id: '',
      title: title,
      sourcePath: sourcePath,
      rawMeta: Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'error': error,
      }),
    );
  }

  static bool _isHotspotEntry(String lowerPath, String lowerName) {
    final inHotspotDir = lowerPath.startsWith('hotspot/') ||
        lowerPath.contains('/hotspot/') ||
        lowerPath.startsWith('hotspots/') ||
        lowerPath.contains('/hotspots/') ||
        lowerPath.startsWith('bbplus/') ||
        lowerPath.contains('/bbplus/');
    if (inHotspotDir &&
        (lowerName.endsWith('.bstsave') || lowerName.endsWith('.json'))) {
      return true;
    }
    if (lowerName.startsWith('hotspot_') &&
        (lowerName.endsWith('.bstsave') || lowerName.endsWith('.json'))) {
      return true;
    }
    return false;
  }

  static bool _isPenEntry(String lowerPath, String lowerName) {
    final inPenDir = lowerPath.startsWith('pen/') || lowerPath.contains('/pen/');
    if (inPenDir &&
        (lowerName.endsWith('.pen') ||
            lowerName.endsWith('.svg') ||
            lowerName.endsWith('.bstpen') ||
            lowerName.endsWith('.json'))) {
      return true;
    }
    if (lowerName.startsWith('pen_') &&
        (lowerName.endsWith('.pen') ||
            lowerName.endsWith('.svg') ||
            lowerName.endsWith('.bstpen'))) {
      return true;
    }
    return false;
  }

  static List<TbpHotspot> _extractHotspotsFromDynamic(
    Object? decoded, {
    required int defaultPage,
    required String idPrefix,
  }) {
    final results = <TbpHotspot>[];
    if (decoded is List) {
      for (var i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is Map) {
          results.add(
            TbpHotspot.fromJson(
              Map<String, dynamic>.from(item),
              defaultPage: defaultPage,
              fallbackId: '${idPrefix}_$i',
            ),
          );
        }
      }
    } else if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      if (map['hotspots'] is List) {
        return _extractHotspotsFromDynamic(
          map['hotspots'],
          defaultPage: defaultPage,
          idPrefix: idPrefix,
        );
      }
      if (map.containsKey('x') ||
          map.containsKey('rx') ||
          map.containsKey('type') ||
          map.containsKey('title') ||
          map.containsKey('targetUrl') ||
          map.containsKey('url')) {
        results.add(
          TbpHotspot.fromJson(
            map,
            defaultPage: defaultPage,
            fallbackId: idPrefix,
          ),
        );
      }
    }
    return results;
  }

  static Map<int, String> _extractInlinePenPages(Object? raw) {
    final result = <int, String>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        final pageNum = int.tryParse(key.toString().trim());
        if (pageNum != null && pageNum > 0 && value != null) {
          result[pageNum] = value is String ? value : jsonEncode(value);
        }
      });
    }
    return result;
  }

  static List<int> _entryBytes(ArchiveFile entry) {
    return entry.content;
  }

  static String? _decodeUtf8(List<int> bytes) {
    if (bytes.isEmpty) return null;
    try {
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('\uFEFF')) {
        text = text.substring(1);
      }
      return text;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _decodeJsonMap(List<int> bytes) {
    final text = _decodeUtf8(bytes);
    if (text == null || text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  static int? _firstNonWhitespaceByte(List<int> bytes) {
    var i = 0;
    // Skip UTF-8 BOM if present.
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      i = 3;
    }
    while (i < bytes.length) {
      final b = bytes[i];
      if (b != 0x20 && b != 0x09 && b != 0x0A && b != 0x0D) {
        return b;
      }
      i++;
    }
    return null;
  }

  static int? _inferPageNumber(String path) {
    final name = _stripExtension(_basename(path));
    final direct = int.tryParse(name);
    if (direct != null && direct > 0) return direct;

    final pagePattern = RegExp(r'(?:page|p)[_-]?(\d+)', caseSensitive: false)
        .firstMatch(path);
    if (pagePattern != null) {
      final parsed = int.tryParse(pagePattern.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }

    final trailingDigits = RegExp(r'(\d+)$').firstMatch(name);
    if (trailingDigits != null) {
      final parsed = int.tryParse(trailingDigits.group(1)!);
      if (parsed != null && parsed > 0 && parsed <= 9999) return parsed;
    }
    return null;
  }

  static int _parsePositiveInt(Object? value) {
    if (value is int) return value > 0 ? value : 0;
    if (value is num) return value > 0 ? value.toInt() : 0;
    if (value == null) return 0;
    final parsed = int.tryParse(value.toString().trim()) ?? 0;
    return parsed > 0 ? parsed : 0;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final trimmed = normalized.endsWith('/') && normalized.length > 1
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    final idx = trimmed.lastIndexOf('/');
    return idx >= 0 ? trimmed.substring(idx + 1) : trimmed;
  }

  static String _stripExtension(String filename) {
    final idx = filename.lastIndexOf('.');
    return idx > 0 ? filename.substring(0, idx) : filename;
  }

  static String _basenameWithoutTbpExt(String path) {
    final base = _basename(path);
    final lower = base.toLowerCase();
    for (final ext in _supportedExtensions) {
      if (lower.endsWith(ext) && base.length > ext.length) {
        return base.substring(0, base.length - ext.length);
      }
    }
    return _stripExtension(base);
  }
}
