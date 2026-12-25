import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../evc/bodock_ab_slot_store.dart';
import '../runtime/bodock_picked_file.dart';
import 'bodock_bdm_package_reader.dart';

/// Reads raw bytes from a local filesystem `.BDM` file after checking size cap.
Future<Uint8List> bodockReadLocalBdmFileBytes(
  String filePath, {
  int maxBytes = BodockBdmPackageReader.maxCompressedArchiveBytes,
}) async {
  final file = File(filePath);
  if (!await file.exists()) {
    throw FileSystemException('BDM 파일을 찾을 수 없습니다', filePath);
  }
  final fileSize = await file.length();
  if (fileSize > maxBytes) {
    throw BodockBdmPackageException(
      code: BodockBdmPackageErrorCodes.tooLarge,
      message:
          '로컬 BDM 파일 크기 상한($maxBytes바이트)을 초과했습니다 ($fileSize바이트).',
    );
  }
  return file.readAsBytes();
}

/// Creates a persistent [BodockAbSlotStore] backed by
/// `<ApplicationSupport>/bodock_standalone/ab_slots` on native/desktop
/// platforms. Falls back to [BodockAbSlotStore.web] if ApplicationSupport is
/// unavailable (for example in headless unit tests without plugin bindings).
Future<BodockAbSlotStore> bodockCreateDefaultStandaloneAbSlotStore({
  Future<String> Function()? supportDirPathProvider,
}) async {
  try {
    final basePath = supportDirPathProvider != null
        ? await supportDirPathProvider()
        : (await getApplicationSupportDirectory()).path;
    final trimmed = basePath.trim();
    if (trimmed.isEmpty) {
      return BodockAbSlotStore.web();
    }
    final abDir = Directory(
      '$trimmed${Platform.pathSeparator}bodock_standalone${Platform.pathSeparator}ab_slots',
    );
    if (!await abDir.exists()) {
      await abDir.create(recursive: true);
    }
    return BodockAbSlotStore(abDir);
  } catch (_) {
    return BodockAbSlotStore.web();
  }
}

/// Sanitizes a native dialog title before passing it to an OS command line
/// (strips quotes, PowerShell/AppleScript/shell metacharacters, and control chars).
String _sanitizePickerTitle(String title) {
  final cleaned = title
      .replaceAll(RegExp('["\'`\$\\\\;|<>\\x00-\\x1F\\x7F\\u2018-\\u201F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isEmpty ? 'BDM 파일 선택' : cleaned;
}

/// Builds `(executable, arguments)` for opening a native desktop file picker
/// filtered to `.BDM` (`.flutter.BDM`, `.web.BDM`) module files.
@visibleForTesting
(String, List<String>)? bodockBuildStandaloneFilePickerCommand({
  required String operatingSystem,
  required String dialogTitle,
}) {
  final safeTitle = _sanitizePickerTitle(dialogTitle);
  switch (operatingSystem.toLowerCase()) {
    case 'windows':
      return (
        'powershell',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-STA',
          '-Command',
          '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; '
              'Add-Type -AssemblyName System.Windows.Forms; '
              '\$owner = New-Object System.Windows.Forms.Form; '
              '\$owner.TopMost = \$true; '
              '\$owner.ShowInTaskbar = \$false; '
              '\$owner.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None; '
              '\$owner.Opacity = 0; '
              '\$owner.Width = 1; \$owner.Height = 1; '
              '\$owner.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen; '
              '\$d = New-Object System.Windows.Forms.OpenFileDialog; '
              "\$d.Filter = 'Bo-dock Module (*.BDM;*.flutter.BDM;*.web.BDM)|*.BDM;*.bdm|All Files (*.*)|*.*'; "
              "\$d.Title = '$safeTitle'; "
              'try { '
              '\$owner.Show(); \$owner.Activate(); '
              'if (\$d.ShowDialog(\$owner) -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.FileName) } '
              '} finally { \$d.Dispose(); \$owner.Dispose() }',
        ],
      );
    case 'macos':
      return (
        'osascript',
        <String>[
          '-e',
          'tell application "System Events" to activate',
          '-e',
          'POSIX path of (choose file with prompt "$safeTitle")',
        ],
      );
    case 'linux':
      return (
        'zenity',
        <String>[
          '--file-selection',
          '--modal',
          '--title=$safeTitle',
          '--file-filter=Bo-dock Module (*.BDM) | *.BDM *.bdm *.flutter.BDM *.web.BDM',
          '--file-filter=All Files | *',
        ],
      );
    default:
      return null;
  }
}

/// Opens a native desktop file picker for `.flutter.BDM` / `.web.BDM` packages
/// and returns the selected file's basename, filesystem path, and raw bytes,
/// or `null` if cancelled or unsupported.
Future<BodockPickedFile?> bodockPickStandaloneBdmFile({
  String dialogTitle = 'BDM 파일 선택',
}) async {
  if (kIsWeb) return null;
  final command = bodockBuildStandaloneFilePickerCommand(
    operatingSystem: Platform.operatingSystem,
    dialogTitle: dialogTitle,
  );
  if (command == null) return null;

  final (executable, args) = command;
  String? pickedPath;
  try {
    final proc = await Process.start(executable, args);
    final stdoutFuture = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    unawaited(proc.stderr.drain<void>().catchError((_) {}));
    final exitCode = await proc.exitCode.timeout(
      const Duration(minutes: 2),
      onTimeout: () {
        proc.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    if (exitCode == 0) {
      final out = (await stdoutFuture).trim();
      if (out.isNotEmpty) {
        pickedPath = out;
      }
    }
  } catch (_) {
    return null;
  }

  if (pickedPath == null || pickedPath.isEmpty) return null;
  final file = File(pickedPath);
  if (!await file.exists()) return null;
  final bytes = await bodockReadLocalBdmFileBytes(pickedPath);
  final normalized = pickedPath.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  final name = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  return BodockPickedFile(name: name, bytes: bytes, path: pickedPath);
}

bool _isSafeAdjacentBdmName(String name) {
  if (name.isEmpty ||
      name.contains('\u0000') ||
      name.contains('/') ||
      name.contains('\\') ||
      name.contains('..')) {
    return false;
  }
  return name.toLowerCase().endsWith('.bdm');
}

/// Discovers a bundled `.BDM` module placed directly next to the executable.
///
/// Checks `standalone_bundle.json` (`bdmFile`, optional `title`, `moduleId`)
/// first. If absent, returns the `.BDM` file when **exactly one** `.BDM` file
/// sits beside the executable. Returns `null` when none or multiple exist.
({String path, String? moduleId, String? title})? bodockDiscoverBundledBdm({
  String? executableDir,
}) {
  if (kIsWeb) return null;
  final dirPath = (executableDir?.trim().isNotEmpty ?? false)
      ? executableDir!.trim()
      : File(Platform.resolvedExecutable).parent.path;
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return null;

  final manifestFile = File(
    '$dirPath${Platform.pathSeparator}standalone_bundle.json',
  );
  if (manifestFile.existsSync()) {
    try {
      final decoded = jsonDecode(manifestFile.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        final bdmFile = (decoded['bdmFile'] ?? '').toString().trim();
        if (_isSafeAdjacentBdmName(bdmFile)) {
          final target = File('$dirPath${Platform.pathSeparator}$bdmFile');
          if (target.existsSync()) {
            final rawModuleId = decoded['moduleId']?.toString().trim();
            final rawTitle = decoded['title']?.toString().trim();
            return (
              path: target.path,
              moduleId: (rawModuleId != null && rawModuleId.isNotEmpty)
                  ? rawModuleId
                  : null,
              title:
                  (rawTitle != null && rawTitle.isNotEmpty) ? rawTitle : null,
            );
          }
        }
      }
    } catch (_) {
      // Fail closed: do not fall back to directory scan when an explicit
      // standalone_bundle.json exists but is malformed/unreadable.
    }
    return null;
  }

  try {
    final matches = dir
        .listSync(followLinks: false)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.bdm'))
        .toList();
    if (matches.length == 1) {
      return (path: matches.single.path, moduleId: null, title: null);
    }
  } catch (_) {
    return null;
  }
  return null;
}
