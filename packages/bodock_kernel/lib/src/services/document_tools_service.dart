import 'bodock_error_sanitizer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

/// Defensive numeric parsers for persisted `.file.pen` sidecar JSON (BDK-R55-02).
/// Accept finite numbers and numeric strings; return `null` for anything else.
double? _bodockPdfAsDouble(dynamic raw) {
  if (raw is num) return raw.isFinite ? raw.toDouble() : null;
  if (raw is String) {
    final parsed = double.tryParse(raw.trim());
    return (parsed != null && parsed.isFinite) ? parsed : null;
  }
  return null;
}

int? _bodockPdfAsInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.isFinite ? raw.toInt() : null;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    return (asDouble != null && asDouble.isFinite) ? asDouble.toInt() : null;
  }
  return null;
}

/// Represents a single normalized stroke on a PDF document page (`.file.pen` compatible).
class BodockPdfStroke {
  const BodockPdfStroke({
    required this.points,
    required this.colorArgb,
    required this.strokeWidth,
    this.isHighlighter = false,
  });

  final List<List<double>> points;
  final int colorArgb;
  final double strokeWidth;
  final bool isHighlighter;

  Map<String, dynamic> toJson() => {
        'points': points,
        'color': colorArgb,
        'width': strokeWidth,
        'highlighter': isHighlighter,
      };

  factory BodockPdfStroke.fromJson(Map<String, dynamic> json) {
    final rawPts = json['points'];
    final pts = <List<double>>[];
    if (rawPts is List) {
      for (final p in rawPts) {
        double? dx;
        double? dy;
        if (p is List && p.length >= 2) {
          dx = _bodockPdfAsDouble(p[0]);
          dy = _bodockPdfAsDouble(p[1]);
        } else if (p is Map) {
          dx = _bodockPdfAsDouble(p['x'] ?? 0);
          dy = _bodockPdfAsDouble(p['y'] ?? 0);
        }
        if (dx != null && dy != null) {
          pts.add(<double>[dx, dy]);
        }
      }
    }
    return BodockPdfStroke(
      points: pts,
      colorArgb: _bodockPdfAsInt(json['color']) ?? 0xFFEF4444,
      strokeWidth: _bodockPdfAsDouble(json['width']) ?? 3.5,
      isHighlighter: json['highlighter'] == true,
    );
  }
}

/// Manages page-indexed PDF annotations stored in Boardest-compatible `.file.pen` sidecars
/// plus `pdf_completed_<hash>` completion markers.
class BodockPdfAnnotatorService {
  BodockPdfAnnotatorService._();

  static String sidecarPathFor(String pdfPath) => '$pdfPath.file.pen';

  static String completionKeyFor(String pdfPath) {
    final digest = sha256.convert(utf8.encode(pdfPath.trim())).toString();
    return 'pdf_completed_${digest.substring(0, 16)}';
  }

  /// Serializes page-indexed strokes into `.file.pen` JSON string.
  static String encodeFilePen({
    required String sourcePath,
    required Map<int, List<BodockPdfStroke>> pageStrokes,
    int currentPage = 1,
  }) {
    final pagesMap = <String, dynamic>{};
    for (final entry in pageStrokes.entries) {
      pagesMap['${entry.key}'] = entry.value.map((s) => s.toJson()).toList();
    }
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'boardest.file.pen',
      'version': 2,
      'source': sourcePath,
      'currentPage': currentPage,
      'updatedAt': DateTime.now().toIso8601String(),
      'pages': pagesMap,
    });
  }

  /// Parses `.file.pen` JSON string back into page-indexed strokes.
  static Map<int, List<BodockPdfStroke>> decodeFilePen(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return {};
    final pages = decoded['pages'];
    if (pages is! Map) return {};
    final result = <int, List<BodockPdfStroke>>{};
    for (final entry in pages.entries) {
      final pageIndex = int.tryParse(entry.key.toString());
      if (pageIndex == null) continue;
      final rawPage = entry.value;
      if (rawPage != null && rawPage is! List) {
        debugPrint(
          '[BodockPdfAnnotation] Skipping malformed page $pageIndex entry: ${rawPage.runtimeType}',
        );
        continue;
      }
      final strokes = <BodockPdfStroke>[];
      if (rawPage is List) {
        for (final m in rawPage) {
          if (m is! Map) continue;
          try {
            strokes.add(
              BodockPdfStroke.fromJson(Map<String, dynamic>.from(m)),
            );
          } catch (err) {
            debugPrint(
              '[BodockPdfAnnotation] Skipping malformed stroke on page $pageIndex: ${BodockErrorSanitizer.sanitize(err)}',
            );
          }
        }
      }
      result[pageIndex] = strokes;
    }
    return result;
  }

  static int _tmpWriteSeq = 0;

  /// Saves annotations atomically to `<pdfPath>.file.pen`.
  static Future<File> saveSidecar({
    required String pdfPath,
    required Map<int, List<BodockPdfStroke>> pageStrokes,
    int currentPage = 1,
  }) async {
    final file = File(sidecarPathFor(pdfPath));
    await file.parent.create(recursive: true);
    final payload = encodeFilePen(
      sourcePath: pdfPath,
      pageStrokes: pageStrokes,
      currentPage: currentPage,
    );
    final seq = ++_tmpWriteSeq;
    final tmp = File(
      '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq',
    );
    try {
      if (FileSystemEntity.isLinkSync(file.path)) {
        throw const FileSystemException('Refusing to overwrite symlink sidecar');
      }
      await tmp.writeAsString(payload, flush: true);
      try {
        await tmp.rename(file.path);
      } on FileSystemException {
        if (FileSystemEntity.isLinkSync(file.path)) {
          throw const FileSystemException('Refusing to overwrite symlink sidecar');
        }
        await tmp.copy(file.path);
        try {
          await tmp.delete();
        } catch (cleanupErr) {
          debugPrint('[BodockPdfAnnotation] Failed to delete temp sidecar after copy: ${BodockErrorSanitizer.sanitize(cleanupErr)}');
        }
      }
    } catch (_) {
      try {
        if (await tmp.exists()) {
          await tmp.delete();
        }
      } catch (e) {
        debugPrint('[BodockPdfAnnotation] Failed to delete temp sidecar ${tmp.path}: ${BodockErrorSanitizer.sanitize(e)}');
      }
      rethrow;
    }
    return file;
  }

  /// Loads annotations from `<pdfPath>.file.pen` if present.
  static Future<Map<int, List<BodockPdfStroke>>> loadSidecar(
    String pdfPath,
  ) async {
    final file = File(sidecarPathFor(pdfPath));
    if (!await file.exists() || FileSystemEntity.isLinkSync(file.path)) return {};
    try {
      final stat = await file.stat();
      if (stat.size > 16 * 1024 * 1024) return {};
      final raw = await file.readAsString();
      return decodeFilePen(raw);
    } catch (e) {
      debugPrint('[BodockPenSidecar] loadSidecar failed: ${BodockErrorSanitizer.sanitize(e)}');
      return {};
    }
  }

  static Future<void> setPdfCompleted(String pdfPath, bool completed) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(completionKeyFor(pdfPath), completed);
  }

  static Future<bool> isPdfCompleted(String pdfPath) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(completionKeyFor(pdfPath)) ?? false;
  }
}

/// Snapshot of an active PowerPoint slide show retrieved via Windows COM.
class BodockPptSlideState {
  const BodockPptSlideState({
    required this.isRunning,
    this.presentationName = '',
    this.currentSlide = 0,
    this.totalSlides = 0,
    this.animationClickIndex = 0,
    this.animationClickCount = 0,
    this.error,
  });

  final bool isRunning;
  final String presentationName;
  final int currentSlide;
  final int totalSlides;
  final int animationClickIndex;
  final int animationClickCount;
  final String? error;

  factory BodockPptSlideState.fromJson(Map<String, dynamic> json) {
    return BodockPptSlideState(
      isRunning: json['isRunning'] == true,
      presentationName: json['presentationName']?.toString() ?? '',
      currentSlide: _bodockPdfAsInt(json['currentSlide']) ?? 0,
      totalSlides: _bodockPdfAsInt(json['totalSlides']) ?? 0,
      animationClickIndex: _bodockPdfAsInt(json['animationClickIndex']) ?? 0,
      animationClickCount: _bodockPdfAsInt(json['animationClickCount']) ?? 0,
      error: json['error']?.toString(),
    );
  }
}

/// Process runner signature for testable OS bridge calls.
typedef BodockProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Injectable process starter that returns a killable [Process] handle.
typedef BodockDocProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

Future<ProcessResult> _runProcessWithTimeout({
  required String executable,
  required List<String> arguments,
  required Duration timeout,
  BodockProcessRunner? processRunner,
  BodockDocProcessStarter? processStarter,
}) async {
  if (processRunner != null) {
    return processRunner(executable, arguments).timeout(timeout);
  }
  final starter = processStarter ?? Process.start;
  final proc = await starter(executable, arguments);
  final stdoutFuture =
      proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
  final stderrFuture =
      proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  try {
    final code = await proc.exitCode.timeout(timeout);
    final stdoutText = await stdoutFuture;
    final stderrText = await stderrFuture;
    return ProcessResult(proc.pid, code, stdoutText, stderrText);
  } on TimeoutException {
    try {
      proc.kill(ProcessSignal.sigkill);
    } catch (e) {
      debugPrint(
        '[BodockDocumentTools] kill timed-out process failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
    unawaited(stdoutFuture.catchError((_) => ''));
    unawaited(stderrFuture.catchError((_) => ''));
    rethrow;
  }
}

/// Windows COM PowerPoint automation bridge (`PowerPoint.Application`)
/// supporting slide show state polling, slide navigation, and animation step tracking.
class BodockPowerPointBridge {
  BodockPowerPointBridge({
    BodockProcessRunner? processRunner,
    BodockDocProcessStarter? processStarter,
    bool? isWindowsOverride,
    Duration commandTimeout = const Duration(seconds: 10),
  })  : _processRunner = processRunner,
        _processStarter = processStarter,
        _isWindowsOverride = isWindowsOverride,
        _commandTimeout = commandTimeout;

  final BodockProcessRunner? _processRunner;
  final BodockDocProcessStarter? _processStarter;
  final bool? _isWindowsOverride;
  final Duration _commandTimeout;

  bool get isSupported => _isWindowsOverride ?? Platform.isWindows;

  Future<BodockPptSlideState> getSlideShowState() async {
    if (!isSupported) {
      return const BodockPptSlideState(
        isRunning: false,
        error: 'PowerPoint COM 브리지는 Windows에서만 지원됩니다.',
      );
    }
    const script = r'''
try {
  $ppt = [Runtime.InteropServices.Marshal]::GetActiveObject("PowerPoint.Application")
  if ($ppt.SlideShowWindows.Count -gt 0) {
    $view = $ppt.SlideShowWindows.Item(1).View
    $pres = $ppt.SlideShowWindows.Item(1).Presentation
    $obj = @{
      isRunning = $true
      presentationName = $pres.Name
      currentSlide = $view.CurrentShowPosition
      totalSlides = $pres.Slides.Count
      animationClickIndex = $view.GetClickIndex()
      animationClickCount = $view.GetClickCount()
    }
    $obj | ConvertTo-Json -Compress
  } else {
    @{ isRunning = $false } | ConvertTo-Json -Compress
  }
} catch {
  @{ isRunning = $false; error = $_.Exception.Message } | ConvertTo-Json -Compress
}
''';
    try {
      final res = await _runProcessWithTimeout(
        executable: 'powershell',
        arguments: [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          script,
        ],
        timeout: _commandTimeout,
        processRunner: _processRunner,
        processStarter: _processStarter,
      );
      final out = res.stdout.toString().trim();
      if (out.isEmpty) {
        return const BodockPptSlideState(isRunning: false);
      }
      final decoded = jsonDecode(out) as Map<String, dynamic>;
      return BodockPptSlideState.fromJson(decoded);
    } catch (e) {
      return BodockPptSlideState(
        isRunning: false,
        error: BodockErrorSanitizer.sanitize(e),
      );
    }
  }

  Future<bool> nextSlide() => _invokeViewCommand(r'$view.Next()');

  Future<bool> previousSlide() => _invokeViewCommand(r'$view.Previous()');

  Future<bool> gotoSlide(int slideNumber) {
    final safe = slideNumber < 1 ? 1 : slideNumber;
    return _invokeViewCommand('\$view.GotoSlide($safe)');
  }

  Future<bool> _invokeViewCommand(String command) async {
    if (!isSupported) return false;
    final script = '''
try {
  \$ppt = [Runtime.InteropServices.Marshal]::GetActiveObject("PowerPoint.Application")
  if (\$ppt.SlideShowWindows.Count -gt 0) {
    \$view = \$ppt.SlideShowWindows.Item(1).View
    $command
    Write-Output "OK"
  }
} catch {
  Write-Verbose ("PowerPoint COM command failed: " + \$_.Exception.Message)
}
''';
    try {
      final res = await _runProcessWithTimeout(
        executable: 'powershell',
        arguments: [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          script,
        ],
        timeout: _commandTimeout,
        processRunner: _processRunner,
        processStarter: _processStarter,
      );
      return res.exitCode == 0 && res.stdout.toString().contains('OK');
    } catch (e) {
      debugPrint(
        '[BodockPowerPointBridge] command failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    }
  }
}

/// Offline HWP / HWPX → PDF converter using Hancom HWP COM on Windows or
/// LibreOffice headless (`soffice --headless --convert-to pdf`) cross-platform,
/// plus `hwp_completed_<hash>` completion persistence.
class BodockDocumentConverter {
  BodockDocumentConverter({
    BodockProcessRunner? processRunner,
    BodockDocProcessStarter? processStarter,
    bool? isWindowsOverride,
    Duration commandTimeout = const Duration(seconds: 45),
  })  : _processRunner = processRunner,
        _processStarter = processStarter,
        _isWindowsOverride = isWindowsOverride,
        _commandTimeout = commandTimeout;

  final BodockProcessRunner? _processRunner;
  final BodockDocProcessStarter? _processStarter;
  final bool? _isWindowsOverride;
  final Duration _commandTimeout;

  bool get _isWindows => _isWindowsOverride ?? Platform.isWindows;

  static String hwpCompletionKeyFor(String hwpPath) {
    final digest = sha256.convert(utf8.encode(hwpPath.trim())).toString();
    return 'hwp_completed_${digest.substring(0, 16)}';
  }

  static Future<void> setHwpCompleted(String hwpPath, bool completed) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(hwpCompletionKeyFor(hwpPath), completed);
  }

  static Future<bool> isHwpCompleted(String hwpPath) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(hwpCompletionKeyFor(hwpPath)) ?? false;
  }

  /// Converts an offline `.hwp` or `.hwpx` file at [hwpPath] to PDF in [outputDir].
  /// Returns the generated PDF path on success, or `null` if no offline converter is available.
  Future<String?> convertHwpToPdf({
    required String hwpPath,
    required String outputDir,
  }) async {
    final input = File(hwpPath);
    if (!await input.exists() || FileSystemEntity.isLinkSync(hwpPath)) {
      return null;
    }

    final normalizedOutPath =
        outputDir.replaceFirst(RegExp(r'[\\/]+$'), '');
    final outDir =
        Directory(normalizedOutPath.isEmpty ? outputDir : normalizedOutPath);
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }

    final lastSegment = input.uri.pathSegments.isNotEmpty
        ? input.uri.pathSegments.last
        : '';
    final baseName = lastSegment.replaceAll(
      RegExp(r'\.(hwpx|hwp)$', caseSensitive: false),
      '',
    );
    if (baseName.isEmpty) return null;

    final safeHwpPath = input.absolute.path;
    final expectedPdf =
        '${outDir.path}${Platform.pathSeparator}$baseName.pdf';
    final expectedAbsPdf = File(expectedPdf).absolute.path;
    if (FileSystemEntity.isLinkSync(expectedPdf)) {
      return null;
    }

    // 1. On Windows, try Hancom HWP COM automation first.
    if (_isWindows) {
      final inB64 = base64Encode(utf8.encode(safeHwpPath));
      final outB64 = base64Encode(utf8.encode(expectedAbsPdf));
      final comScript = '''
\$hwp = \$null
try {
  \$inPath = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('$inB64'))
  \$outPath = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('$outB64'))
  \$hwp = New-Object -ComObject HWPFrame.HwpObject
  \$hwp.RegisterModule("FilePathCheckDLL", "FilePathCheckerModule") | Out-Null
  \$hwp.Open(\$inPath) | Out-Null
  \$hwp.SaveAs(\$outPath, 'PDF') | Out-Null
  Write-Output "OK"
} catch {
  Write-Verbose ("HWP COM conversion failed: " + \$_.Exception.Message)
} finally {
  if (\$hwp -ne \$null) {
    try { \$hwp.Quit() } catch { Write-Verbose ("HWP Quit failed: " + \$_.Exception.Message) }
  }
}
''';
      try {
        final res = await _runProcessWithTimeout(
          executable: 'powershell',
          arguments: [
            '-NoProfile',
            '-NonInteractive',
            '-ExecutionPolicy',
            'Bypass',
            '-Command',
            comScript,
          ],
          timeout: _commandTimeout,
          processRunner: _processRunner,
          processStarter: _processStarter,
        );
        if (res.exitCode == 0 &&
            res.stdout.toString().contains('OK') &&
            !FileSystemEntity.isLinkSync(expectedPdf) &&
            await File(expectedPdf).exists()) {
          return expectedPdf;
        }
      } catch (e) {
        debugPrint('[BodockDocumentConverter] HWP COM fallback failed: ${BodockErrorSanitizer.sanitize(e)}');
      }
    }

    // 2. Fallback to LibreOffice headless (`soffice`) using isolated temp dirs.
    Directory? stageDir;
    Directory? profileDir;
    try {
      stageDir = await Directory.systemTemp.createTemp('bodock_hwp_stage_');
      profileDir = await Directory.systemTemp.createTemp('bodock_lo_profile_');
      final res = await _runProcessWithTimeout(
        executable: 'soffice',
        arguments: [
          '--headless',
          '-env:UserInstallation=${profileDir.uri}',
          '--convert-to',
          'pdf',
          '--outdir',
          stageDir.path,
          safeHwpPath,
        ],
        timeout: _commandTimeout,
        processRunner: _processRunner,
        processStarter: _processStarter,
      );
      final stagedPdf =
          File('${stageDir.path}${Platform.pathSeparator}$baseName.pdf');
      if (res.exitCode == 0 &&
          !FileSystemEntity.isLinkSync(stagedPdf.path) &&
          await stagedPdf.exists()) {
        if (FileSystemEntity.isLinkSync(expectedPdf)) {
          return null;
        }
        await stagedPdf.copy(expectedPdf);
        return expectedPdf;
      }
    } catch (e) {
      debugPrint('[BodockDocumentConverter] soffice conversion failed: ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      for (final dir in [stageDir, profileDir]) {
        if (dir == null) continue;
        try {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        } catch (e) {
          debugPrint(
            '[BodockDocumentConverter] temp cleanup failed: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }
    }

    return null;
  }
}

/// Binds subjects (e.g. `수학`, `영어`, `통합과학`) to textbook cover image paths or URLs
/// for the `bodock_current_class` textbook card widget.
class BodockTextbookCoverService {
  BodockTextbookCoverService._();

  static const String _prefKey = 'bodock_textbook_covers_v1';

  static String _normalizeSubject(String subject) => subject
      .replaceAll(RegExp(r'^[A-Za-z0-9]{1,3}\s*[_/\-·]\s*'), '')
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();

  static Future<Map<String, String>> loadAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
    } catch (e) {
      debugPrint('[BodockTextbookCoverService] loadAll failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return {};
  }

  static Future<void> bindCover({
    required String subject,
    required String coverPathOrUrl,
  }) async {
    final norm = _normalizeSubject(subject);
    if (norm.isEmpty) return;
    final map = await loadAll();
    map[norm] = coverPathOrUrl.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, jsonEncode(map));
  }

  static Future<String?> resolveCoverForSubject(String subject) async {
    final norm = _normalizeSubject(subject);
    if (norm.isEmpty) return null;
    final map = await loadAll();
    if (map.containsKey(norm)) return map[norm];
    for (final entry in map.entries) {
      if (norm.contains(entry.key) || entry.key.contains(norm)) {
        return entry.value;
      }
    }
    return null;
  }

  /// Synchronously resolves a cover from an in-memory map (used inside widgets).
  static String? matchFromMap(
    Map<String, String> covers,
    String subject,
  ) {
    final norm = _normalizeSubject(subject);
    if (norm.isEmpty || covers.isEmpty) return null;
    if (covers.containsKey(norm)) return covers[norm];
    for (final entry in covers.entries) {
      final k = _normalizeSubject(entry.key);
      if (k.isNotEmpty && (norm.contains(k) || k.contains(norm))) {
        return entry.value;
      }
    }
    return null;
  }
}
