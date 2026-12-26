import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_module_crypto.dart';
import '../models/bodock_module.dart';
import 'bodock_standalone_file_stub.dart'
    if (dart.library.io) 'bodock_standalone_file_io.dart';
import 'bodock_standalone_policy.dart';

/// Standard exception codes thrown by [BodockBdmPackageReader] when a local
/// `.BDM` ZIP package is malformed or missing required entries.
class BodockBdmPackageErrorCodes {
  static const String emptyPayload = 'E_BDM_EMPTY_PAYLOAD';
  static const String invalidZip = 'E_BDM_INVALID_ZIP';
  static const String missingManifest = 'E_BDM_MISSING_MANIFEST';
  static const String invalidManifest = 'E_BDM_INVALID_MANIFEST';
  static const String missingEvc = 'E_BDM_MISSING_EVC';
  static const String missingWebEntry = 'E_BDM_MISSING_WEB_ENTRY';
  static const String tooLarge = 'E_BDM_TOO_LARGE';
  static const String invalidUrl = 'E_BDM_INVALID_URL';
  static const String fetchFailed = 'E_BDM_FETCH_FAILED';
  static const String payloadTooLarge = 'E_BDM_PAYLOAD_TOO_LARGE';
  static const String invalidMime = 'E_BDM_INVALID_MIME';
  static const String unsafeEntryPath = 'E_BDM_UNSAFE_ENTRY_PATH';
}

/// Exception thrown when parsing a `.flutter.BDM` or `.web.BDM` package fails.
class BodockBdmPackageException implements Exception {
  const BodockBdmPackageException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => 'BodockBdmPackageException($code): $message';
}

/// Result of reading and validating a local `.BDM` ZIP archive.
class BodockParsedBdmPackage {
  const BodockParsedBdmPackage({
    required this.manifest,
    required this.modKind,
    required this.entryNames,
    this.evcBytes,
    this.mainDartSource,
    this.webHtml,
    this.webUrl,
    this.fromZip = true,
  });

  final BodockModuleManifest manifest;
  final BodockModKind modKind;
  final List<String> entryNames;
  final Uint8List? evcBytes;
  final String? mainDartSource;
  final String? webHtml;
  final String? webUrl;
  final bool fromZip;

  bool get isWebModule => modKind == BodockModKind.web;
}

/// Reads and validates local `.flutter.BDM` (manifest.json + module.evc +
/// optional lib/main.dart) and `.web.BDM` (manifest.json + index.html) ZIP
/// packages.
class BodockBdmPackageReader {
  const BodockBdmPackageReader._();

  static const int maxCompressedArchiveBytes = 64 * 1024 * 1024;
  static const int maxEntryCount = 2048;
  static const int maxSingleEntryBytes = 16 * 1024 * 1024;
  static const int maxManifestBytes = 256 * 1024;
  static const int maxWebAssetBytes = 4 * 1024 * 1024;
  static const int maxTotalUncompressedBytes = 64 * 1024 * 1024;
  static const int maxInlinedHtmlBytes = 8 * 1024 * 1024;

  /// Returns `true` if [bytes] start with the ZIP local file header (`PK\x03\x04`).
  static bool looksLikeZip(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  /// Validates that an optional `manifest.url` uses only `http` or `https`
  /// with a non-empty host. Returns `null` when [rawUrl] is null or blank,
  /// and throws [BodockBdmPackageException] (`E_BDM_INVALID_URL`) for unsafe
  /// schemes such as `javascript:`, `data:`, `file:`, or `blob:`.
  static String? validateManifestUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    final scheme = parsed?.scheme.toLowerCase() ?? '';
    if (parsed == null ||
        (scheme != 'http' && scheme != 'https') ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidUrl,
        message: 'manifest.url은 http 또는 https 스킴만 허용합니다: $trimmed',
      );
    }
    return trimmed;
  }

  /// Validates that a ZIP archive entry name is a safe relative path without
  /// NUL bytes, drive letters, leading slashes, or `..` traversal segments.
  ///
  /// Throws [BodockBdmPackageException] (`E_BDM_UNSAFE_ENTRY_PATH`) on unsafe
  /// paths so Zip Slip payloads are rejected before extraction or lookup.
  static void validateEntryPath(String rawName) {
    if (rawName.contains('\u0000')) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.unsafeEntryPath,
        message: 'BDM ZIP 항목 경로에 허용되지 않은 NUL 문자가 포함되어 있습니다.',
      );
    }
    if (rawName.isEmpty) return;
    if (rawName.trim().isEmpty) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.unsafeEntryPath,
        message: 'BDM ZIP 항목 경로가 공백만으로 구성되어 있습니다: $rawName',
      );
    }
    final normalized = rawName.replaceAll('\\', '/');
    if (normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized)) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.unsafeEntryPath,
        message: 'BDM ZIP 항목에 절대 경로는 허용되지 않습니다: $rawName',
      );
    }
    final windowsReserved = RegExp(
      r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
      caseSensitive: false,
    );
    final unsafeControlOrBidi = RegExp(
      r'[\x01-\x1F\x7F-\x9F\u061C\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
    );
    if (unsafeControlOrBidi.hasMatch(rawName)) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.unsafeEntryPath,
        message: 'BDM ZIP 항목 경로에 허용되지 않은 제어/양방향 문자가 포함되어 있습니다: $rawName',
      );
    }
    for (final segment in normalized.split('/')) {
      if (segment.isEmpty) continue;
      if (segment == '..' || segment.contains(':')) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.unsafeEntryPath,
          message: 'BDM ZIP 항목에 허용되지 않은 경로 세그먼트가 포함되어 있습니다: $rawName',
        );
      }
      if (segment != '.' && (segment.endsWith('.') || segment.endsWith(' '))) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.unsafeEntryPath,
          message: 'BDM ZIP 항목 세그먼트 끝에 마침표 또는 공백은 허용되지 않습니다: $rawName',
        );
      }
      final trimmedSeg = segment.replaceFirst(RegExp(r'[. ]+$'), '');
      if (trimmedSeg.isNotEmpty && windowsReserved.hasMatch(trimmedSeg)) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.unsafeEntryPath,
          message: 'BDM ZIP 항목에 Windows 예약 장치명은 허용되지 않습니다: $rawName',
        );
      }
    }
  }

  /// Returns `true` if [bytes] start with the `BDEC` encrypted envelope header.
  static bool looksLikeBdec(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x42 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x45 &&
        bytes[3] == 0x43;
  }

  /// Reads a local `.BDM` ZIP file from [filePath] and parses its manifest and
  /// runtime payload (`module.evc` or `index.html`).
  static Future<BodockParsedBdmPackage> readZipFile(
    String filePath, {
    String? moduleIdHint,
    String? masterKey,
  }) async {
    final trimmed = filePath.trim();
    final bytes = await bodockReadLocalBdmFileBytes(trimmed);
    return readZipBytes(
      bytes,
      fileName: trimmed,
      moduleIdHint: moduleIdHint,
      masterKey: masterKey,
    );
  }

  /// Parses a `.BDM` ZIP archive from [bytes].
  ///
  /// Throws [BodockBdmPackageException] with explicit error codes when:
  /// - [bytes] is empty (`E_BDM_EMPTY_PAYLOAD`)
  /// - [bytes] is not a valid ZIP archive (`E_BDM_INVALID_ZIP`)
  /// - `manifest.json` is missing (`E_BDM_MISSING_MANIFEST`) or invalid (`E_BDM_INVALID_MANIFEST`)
  /// - `module.evc` is missing in a Flutter `.BDM` (`E_BDM_MISSING_EVC`)
  /// - `index.html` (and `manifest.url`) is missing in a Web `.BDM` (`E_BDM_MISSING_WEB_ENTRY`)
  static BodockParsedBdmPackage readZipBytes(
    Uint8List bytes, {
    String? fileName,
    String? moduleIdHint,
    String? masterKey,
  }) {
    if (bytes.isEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.emptyPayload,
        message: 'BDM 패키지 데이터가 비어 있습니다.',
      );
    }
    if (bytes.length > maxCompressedArchiveBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message:
            'BDM 압축 패키지 크기 상한($maxCompressedArchiveBytes바이트)을 초과했습니다 (${bytes.length}바이트).',
      );
    }

    var payload = bytes;
    if (looksLikeBdec(payload)) {
      final decryptId = _inferHintModuleId(fileName, moduleIdHint);
      if (decryptId.isEmpty) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidZip,
          message: '암호화된 BDEC 패키지를 복호화하려면 moduleIdHint 또는 파일명이 필요합니다.',
        );
      }
      try {
        payload = BodockModuleCrypto.decrypt(
          envelope: payload,
          moduleId: decryptId,
          masterKey: masterKey,
        );
      } on FormatException catch (e) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidZip,
          message: 'BDEC 패키지 복호화 또는 무결성 검증에 실패했습니다: ${e.message}',
        );
      }
    }

    if (!looksLikeZip(payload)) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: '유효한 ZIP 기반 .BDM 패키지가 아닙니다.',
      );
    }

    _preflightZipCentralDirectory(payload);

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(payload);
    } catch (e) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: 'ZIP 압축 해제 실패: $e',
      );
    }

    if (archive.files.length > maxEntryCount) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message:
            'BDM ZIP 항목 수가 상한($maxEntryCount개)을 초과했습니다 (${archive.files.length}개).',
      );
    }

    for (final entry in archive.files) {
      validateEntryPath(entry.name);
    }
    final files = archive.files.where((f) => f.isFile).toList(growable: false);
    var totalDeclaredBytes = 0;
    for (final file in files) {
      if (file.size < 0 || file.size > maxSingleEntryBytes) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message:
              'BDM ZIP 단일 항목 크기 상한($maxSingleEntryBytes바이트)을 초과했습니다: ${file.name}',
        );
      }
      totalDeclaredBytes += file.size;
      if (totalDeclaredBytes > maxTotalUncompressedBytes) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message:
              'BDM ZIP 총 비압축 크기 상한($maxTotalUncompressedBytes바이트)을 초과했습니다.',
        );
      }
    }
    final entryNames = files.map((f) => f.name).toList(growable: false);

    final manifestFile = _findManifestEntry(files);
    if (manifestFile == null) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.missingManifest,
        message: 'BDM ZIP 패키지 안에 manifest.json이 없습니다.',
      );
    }

    final manifestBytes = _fileBytes(
      manifestFile,
      maxBytes: maxManifestBytes,
      label: 'manifest.json',
    );

    final BodockModuleManifest manifest;
    try {
      final rawManifest = utf8.decode(
        manifestBytes,
        allowMalformed: false,
      );
      final decoded = jsonDecode(rawManifest);
      if (decoded is! Map) {
        throw const FormatException('manifest.json root must be a JSON object');
      }
      final map = Map<String, dynamic>.from(decoded);
      final id = (map['id'] ?? '').toString().trim();
      if (id.isEmpty ||
          id.contains('..') ||
          !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(id)) {
        throw const FormatException('manifest.json has invalid or missing "id"');
      }
      manifest = BodockModuleManifest.fromJson(map);
    } catch (e) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidManifest,
        message: 'manifest.json 파싱 실패: $e',
      );
    }

    final manifestDir = _entryDirPrefix(manifestFile.name);
    final evcFile = _findEntry(files, 'module.evc', baseDir: manifestDir);
    final mainDartFile = _findEntry(files, 'lib/main.dart', baseDir: manifestDir) ??
        _findEntry(files, 'main.dart', baseDir: manifestDir);
    final indexHtmlFile = _findEntry(files, 'index.html', baseDir: manifestDir);

    final modKind = _resolveModKind(
      manifest: manifest,
      fileName: fileName,
      hasEvc: evcFile != null,
      hasIndexHtml: indexHtmlFile != null,
    );

    if (modKind == BodockModKind.web) {
      final html = _extractAndInlineWebHtml(files, baseDir: manifestDir);
      final url = validateManifestUrl(manifest.url);
      if ((html == null || html.trim().isEmpty) &&
          (url == null || url.isEmpty)) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.missingWebEntry,
          message: 'Web BDM ZIP 패키지에 index.html 또는 manifest.url이 없습니다.',
        );
      }
      return BodockParsedBdmPackage(
        manifest: manifest,
        modKind: modKind,
        entryNames: entryNames,
        webHtml: html,
        webUrl: url,
      );
    }

    if (evcFile == null) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.missingEvc,
        message: 'Flutter BDM ZIP 패키지 안에 module.evc가 없습니다.',
      );
    }
    final evcBytes = _fileBytes(evcFile);
    if (evcBytes.isEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.missingEvc,
        message: 'Flutter BDM ZIP 패키지의 module.evc가 비어 있습니다.',
      );
    }

    String? mainDartSource;
    if (mainDartFile != null) {
      try {
        mainDartSource =
            utf8.decode(_fileBytes(mainDartFile), allowMalformed: false);
      } on FormatException {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidZip,
          message: 'Flutter BDM 패키지의 main.dart UTF-8 인코딩이 손상되었습니다.',
        );
      }
    }

    return BodockParsedBdmPackage(
      manifest: manifest,
      modKind: modKind,
      entryNames: entryNames,
      evcBytes: evcBytes,
      mainDartSource: mainDartSource,
    );
  }

  static String? _extractAndInlineWebHtml(
    List<ArchiveFile> files, {
    required String baseDir,
  }) {
    ArchiveFile? rootIndex;
    ArchiveFile? nestedIndex;
    var nestedIndexNorm = '';
    final lowerBaseDir = baseDir.toLowerCase();
    final textAssets = <String, String>{};
    final lowerTextAssets = <String, String>{};

    for (final file in files) {
      final normName = _normalizeZipPath(file.name);
      final lower = normName.toLowerCase();
      if (lowerBaseDir.isNotEmpty && !lower.startsWith(lowerBaseDir)) {
        continue;
      }
      final relName =
          baseDir.isEmpty ? normName : normName.substring(baseDir.length);
      final relLower = relName.toLowerCase();
      if (relLower == 'index.html') {
        rootIndex = file;
      } else if (baseDir.isEmpty &&
          nestedIndex == null &&
          relLower.endsWith('/index.html')) {
        nestedIndex = file;
        nestedIndexNorm = normName;
      } else if (relLower.endsWith('.css') ||
          relLower.endsWith('.js') ||
          relLower.endsWith('.mjs')) {
        final assetBytes = _fileBytes(
          file,
          maxBytes: maxWebAssetBytes,
          label: normName,
        );
        final String decoded;
        try {
          decoded = utf8.decode(assetBytes, allowMalformed: false);
        } on FormatException {
          throw BodockBdmPackageException(
            code: BodockBdmPackageErrorCodes.invalidZip,
            message: 'Web BDM 텍스트 자산의 UTF-8 인코딩이 손상되었습니다: $normName',
          );
        }
        textAssets[normName] = decoded;
        lowerTextAssets[lower] = decoded;
      }
    }

    final chosenIndex = rootIndex ?? nestedIndex;
    if (chosenIndex == null) return null;

    String html;
    try {
      html = utf8.decode(_fileBytes(chosenIndex), allowMalformed: false);
    } on FormatException {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: 'Web BDM index.html의 UTF-8 인코딩이 손상되었습니다.',
      );
    }
    var htmlDir = baseDir;
    if (rootIndex == null && nestedIndexNorm.contains('/')) {
      htmlDir = nestedIndexNorm.substring(
        0,
        nestedIndexNorm.lastIndexOf('/') + 1,
      );
    }

    if (textAssets.isEmpty) {
      _assertInlinedHtmlLimit(html);
      return html;
    }

    html = html.replaceAllMapped(
      RegExp(r'<link\b[^>]*>', caseSensitive: false),
      (m) {
        final tag = m.group(0)!;
        final isStylesheet = RegExp(
          r'''\brel\s*=\s*["']stylesheet["']''',
          caseSensitive: false,
        ).hasMatch(tag);
        if (!isStylesheet) return tag;
        final hrefMatch = RegExp(
          r'''\bhref\s*=\s*["']([^"']+)["']''',
          caseSensitive: false,
        ).firstMatch(tag);
        if (hrefMatch == null) return tag;
        final css = _resolveZipTextAsset(
          hrefMatch.group(1) ?? '',
          htmlDir,
          textAssets,
          lowerTextAssets,
        );
        if (css == null) return tag;
        final safeCss = css.replaceAll(
          RegExp(r'</style', caseSensitive: false),
          '<\\/style',
        );
        return '<style>\n$safeCss\n</style>';
      },
    );

    html = html.replaceAllMapped(
      RegExp(
        r'<script\b([^>]*)src=["\x27]([^"\x27]+)["\x27]([^>]*)>\s*</script>',
        caseSensitive: false,
      ),
      (m) {
        final attrs = '${m.group(1) ?? ''} ${m.group(3) ?? ''}';
        final js = _resolveZipTextAsset(
          m.group(2) ?? '',
          htmlDir,
          textAssets,
          lowerTextAssets,
        );
        if (js == null) return m.group(0)!;
        final isModule = RegExp(
          r'type=["\x27]module["\x27]',
          caseSensitive: false,
        ).hasMatch(attrs);
        final safeJs = js.replaceAll(
          RegExp(r'</script', caseSensitive: false),
          '<\\/script',
        );
        return isModule
            ? '<script type="module">\n$safeJs\n</script>'
            : '<script>\n$safeJs\n</script>';
      },
    );

    _assertInlinedHtmlLimit(html);
    return html;
  }

  /// Inspects ZIP End-of-Central-Directory and Central Directory headers
  /// *before* invoking [ZipDecoder.decodeBytes] so ZIP bombs declaring huge
  /// entry counts or uncompressed sizes are rejected without allocating
  /// decompression buffers.
  static void _preflightZipCentralDirectory(Uint8List payload) {
    if (payload.length > maxCompressedArchiveBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message:
            'BDM 압축 패키지 크기 상한($maxCompressedArchiveBytes바이트)을 초과했습니다 (${payload.length}바이트).',
      );
    }
    if (payload.length < 22) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: '유효한 ZIP End-of-Central-Directory 헤더가 없습니다.',
      );
    }
    final view = ByteData.sublistView(payload);
    final minEocdOffset =
        payload.length > 65557 ? payload.length - 65557 : 0;
    var eocdOffset = -1;
    for (var i = payload.length - 22; i >= minEocdOffset; i--) {
      if (view.getUint32(i, Endian.little) == 0x06054b50) {
        final commentLen = view.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == payload.length) {
          eocdOffset = i;
          break;
        }
      }
    }
    if (eocdOffset < 0) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: 'ZIP End-of-Central-Directory 위치가 유효하지 않거나 EOCD 뒤에 잉여 바이트가 있습니다.',
      );
    }

    final totalEntries = view.getUint16(eocdOffset + 10, Endian.little);
    final cdSize = view.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = view.getUint32(eocdOffset + 16, Endian.little);
    if (totalEntries == 0xFFFF ||
        cdSize == 0xFFFFFFFF ||
        cdOffset == 0xFFFFFFFF) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message: 'ZIP64 초대용량 아카이브는 지원하지 않습니다.',
      );
    }
    if (totalEntries > maxEntryCount) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message:
            'BDM ZIP 항목 수가 상한($maxEntryCount개)을 초과했습니다 ($totalEntries개).',
      );
    }
    if (cdOffset + cdSize != eocdOffset) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: 'ZIP Central Directory 범위가 EOCD를 벗어납니다.',
      );
    }

    var pos = cdOffset;
    var totalUncompressed = 0;
    var parsedEntries = 0;
    final seenCanonicalNames = <String>{};
    for (var i = 0; i < totalEntries && pos + 46 <= cdOffset + cdSize; i++) {
      if (view.getUint32(pos, Endian.little) != 0x02014b50) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidZip,
          message: 'ZIP Central Directory 헤더 시그니처가 손상되었습니다.',
        );
      }
      final compressedSize = view.getUint32(pos + 20, Endian.little);
      final uncompressedSize = view.getUint32(pos + 24, Endian.little);
      if (compressedSize == 0xFFFFFFFF) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message: 'ZIP64 대용량 항목은 허용되지 않습니다.',
        );
      }
      if ((compressedSize == 0 && uncompressedSize > 0) ||
          (uncompressedSize > 64 * 1024 &&
              uncompressedSize > compressedSize * 100)) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message: '비정상적인 압축률(ZIP 폭탄 의심)이 감지되어 차단되었습니다.',
        );
      }
      final nameLen = view.getUint16(pos + 28, Endian.little);
      final extraLen = view.getUint16(pos + 30, Endian.little);
      final commentLen = view.getUint16(pos + 32, Endian.little);
      final extAttr = view.getUint32(pos + 38, Endian.little);
      if (((extAttr >> 16) & 0xF000) == 0xA000) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.unsafeEntryPath,
          message: 'ZIP 심볼릭 링크 항목은 허용되지 않습니다.',
        );
      }
      if (uncompressedSize == 0xFFFFFFFF ||
          uncompressedSize > maxSingleEntryBytes) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message:
              'BDM ZIP 단일 항목 비압축 크기 상한($maxSingleEntryBytes바이트)을 초과했습니다.',
        );
      }
      totalUncompressed += uncompressedSize;
      if (totalUncompressed > maxTotalUncompressedBytes) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message:
              'BDM ZIP 총 비압축 크기 상한($maxTotalUncompressedBytes바이트)을 초과했습니다.',
        );
      }
      if (pos + 46 + nameLen + extraLen + commentLen > cdOffset + cdSize) {
        throw const BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidZip,
          message: 'ZIP Central Directory 항목이 손상되었거나 잘렸습니다.',
        );
      }
      if (nameLen > 0) {
        final String rawEntryName;
        try {
          rawEntryName = utf8.decode(
            Uint8List.sublistView(payload, pos + 46, pos + 46 + nameLen),
            allowMalformed: false,
          );
        } on FormatException {
          throw const BodockBdmPackageException(
            code: BodockBdmPackageErrorCodes.unsafeEntryPath,
            message: 'ZIP 항목 경로의 UTF-8 인코딩이 손상되었습니다.',
          );
        }
        validateEntryPath(rawEntryName);
        final isDirEntry = rawEntryName.endsWith('/') || rawEntryName.endsWith('\\');
        final canonicalParts = rawEntryName
            .replaceAll('\\', '/')
            .split('/')
            .where((seg) => seg.isNotEmpty && seg != '.')
            .toList();
        final canonicalName = canonicalParts.join('/').toLowerCase();
        if (!isDirEntry && canonicalName.isNotEmpty && !seenCanonicalNames.add(canonicalName)) {
          throw BodockBdmPackageException(
            code: BodockBdmPackageErrorCodes.unsafeEntryPath,
            message: '중복 ZIP 항목 경로가 감지되었습니다: $rawEntryName',
          );
        }
      }
      parsedEntries++;
      pos += 46 + nameLen + extraLen + commentLen;
    }
    if (parsedEntries != totalEntries) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: 'ZIP Central Directory 항목 수가 EOCD 선언과 일치하지 않습니다.',
      );
    }
  }

  static void _assertInlinedHtmlLimit(String html) {
    if (html.length > maxInlinedHtmlBytes ||
        utf8.encode(html).length > maxInlinedHtmlBytes) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message: '인라인된 Web BDM HTML 크기가 상한($maxInlinedHtmlBytes바이트)을 초과했습니다.',
      );
    }
  }

  static String? _resolveZipTextAsset(
    String rawRef,
    String htmlDir,
    Map<String, String> textAssets,
    Map<String, String> lowerTextAssets,
  ) {
    final trimmed = rawRef.trim();
    if (trimmed.isEmpty || trimmed.contains('\u0000')) return null;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('//') ||
        lower.startsWith('data:') ||
        lower.startsWith('blob:') ||
        lower.startsWith('javascript:')) {
      return null;
    }
    final withoutFragment = trimmed.split('#').first;
    final withoutQuery = withoutFragment.split('?').first.replaceAll('\\', '/');
    final isRootRelative = withoutQuery.startsWith('/');
    final stripped = withoutQuery.replaceFirst(RegExp(r'^(\./|/)+'), '');
    if (stripped.isEmpty) return null;

    final candidates = <String>[];
    if (!isRootRelative && htmlDir.isNotEmpty) {
      final joined = Uri(path: '$htmlDir$stripped')
          .normalizePath()
          .path
          .replaceFirst(RegExp(r'^/+'), '');
      if (joined.isNotEmpty) candidates.add(joined);
      candidates.add('$htmlDir$stripped');
    }
    final normalizedRoot = Uri(path: stripped)
        .normalizePath()
        .path
        .replaceFirst(RegExp(r'^/+'), '');
    if (normalizedRoot.isNotEmpty) candidates.add(normalizedRoot);
    candidates.add(stripped);

    for (final key in candidates) {
      final hit = textAssets[key] ?? lowerTextAssets[key.toLowerCase()];
      if (hit != null) return hit;
    }
    return null;
  }

  static String _normalizeZipPath(String rawName) {
    return rawName
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^(\./|/)+'), '');
  }

  static String _entryDirPrefix(String rawName) {
    final norm = _normalizeZipPath(rawName);
    final idx = norm.lastIndexOf('/');
    if (idx < 0) return '';
    return norm.substring(0, idx + 1);
  }

  static ArchiveFile? _findManifestEntry(List<ArchiveFile> files) {
    ArchiveFile? nested;
    for (final file in files) {
      final norm = _normalizeZipPath(file.name).toLowerCase();
      if (norm == 'manifest.json') {
        return file;
      }
      if (nested == null && norm.endsWith('/manifest.json')) {
        nested = file;
      }
    }
    return nested;
  }

  static ArchiveFile? _findEntry(
    List<ArchiveFile> files,
    String targetPath, {
    required String baseDir,
  }) {
    final lowerBase = baseDir.toLowerCase();
    final lowerTarget = targetPath.toLowerCase();
    final expected = '$lowerBase$lowerTarget';
    ArchiveFile? nestedMatch;
    for (final file in files) {
      final normalized = _normalizeZipPath(file.name).toLowerCase();
      if (normalized == expected) {
        return file;
      }
      if (lowerBase.isEmpty &&
          nestedMatch == null &&
          normalized.endsWith('/$lowerTarget')) {
        nestedMatch = file;
      }
    }
    return nestedMatch;
  }

  static Uint8List _fileBytes(
    ArchiveFile file, {
    int maxBytes = maxSingleEntryBytes,
    String? label,
  }) {
    final entryLabel = label ?? file.name;
    if (file.size > maxBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message: 'BDM ZIP 항목 크기 상한($maxBytes바이트)을 초과했습니다: $entryLabel',
      );
    }
    final bounded = _BoundedOutputStream(
      maxBytes: maxBytes,
      label: entryLabel,
    );
    file.writeContent(bounded, freeMemory: false);
    return bounded.getBytes();
  }

  static BodockModKind _resolveModKind({
    required BodockModuleManifest manifest,
    String? fileName,
    required bool hasEvc,
    required bool hasIndexHtml,
  }) {
    if (fileName != null && fileName.trim().isNotEmpty) {
      final fromName = BodockModKind.parseFileName(fileName);
      if (fromName != null) return fromName;
    }
    final fmt = manifest.format?.trim().toLowerCase() ?? '';
    if (fmt.contains('web')) return BodockModKind.web;
    if (fmt.contains('sys')) return BodockModKind.sys;
    if (fmt.contains('flutter') || fmt.contains('evc')) {
      return BodockModKind.flutter;
    }
    if (manifest.resolvedTier == BodockTier.third) return BodockModKind.web;
    if (!hasEvc && hasIndexHtml) return BodockModKind.web;
    return BodockModKind.flutter;
  }

  static String _inferHintModuleId(String? fileName, String? moduleIdHint) {
    if (moduleIdHint != null && moduleIdHint.trim().isNotEmpty) {
      return BodockStandalonePolicy.normalizeId(moduleIdHint);
    }
    if (fileName == null || fileName.trim().isEmpty) return '';
    final normalized = fileName.trim().replaceAll('\\', '/');
    final base = normalized.contains('/')
        ? normalized.substring(normalized.lastIndexOf('/') + 1)
        : normalized;
    final lower = base.toLowerCase();
    for (final suffix in const [
      '.sys.bdm',
      '.flutter.bdm',
      '.web.bdm',
      '.bdec',
      '.bdm',
      '.zip',
    ]) {
      if (lower.endsWith(suffix)) {
        return BodockStandalonePolicy.normalizeId(
          base.substring(0, base.length - suffix.length),
        );
      }
    }
    return BodockStandalonePolicy.normalizeId(base);
  }
}

class _BoundedOutputStream extends OutputStream {
  _BoundedOutputStream({
    required this.maxBytes,
    required this.label,
  })  : _inner = OutputMemoryStream(),
        super(byteOrder: ByteOrder.littleEndian);

  final int maxBytes;
  final String label;
  final OutputMemoryStream _inner;

  void _checkAdd(int additional) {
    if (additional < 0 || _inner.length + additional > maxBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message: 'BDM ZIP 항목 압축 해제 크기 상한($maxBytes바이트)을 초과했습니다: $label',
      );
    }
  }

  @override
  int get length => _inner.length;

  @override
  void clear() => _inner.clear();

  @override
  void flush() => _inner.flush();

  @override
  void reserve(int total) {
    if (total > maxBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.tooLarge,
        message: 'BDM ZIP 항목 압축 해제 크기 상한($maxBytes바이트)을 초과했습니다: $label',
      );
    }
    _inner.reserve(total);
  }

  @override
  void writeByte(int value) {
    _checkAdd(1);
    _inner.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final len = length ?? bytes.length;
    _checkAdd(len);
    _inner.writeBytes(bytes, length: len);
  }

  @override
  void writeRange(Uint8List bytes, int start, int end) {
    _checkAdd(end - start);
    _inner.writeRange(bytes, start, end);
  }

  @override
  void writeStream(InputStream stream) {
    _checkAdd(stream.length);
    _inner.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _checkAdd(count);
    _inner.writeBackReference(distance, count);
  }

  @override
  Uint8List subset(int start, [int? end]) => _inner.subset(start, end);

  Uint8List getBytes() => _inner.getBytes();
}
