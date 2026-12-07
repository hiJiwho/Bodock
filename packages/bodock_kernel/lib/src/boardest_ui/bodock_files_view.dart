import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../runtime/bodock_module_manager.dart';
import '../services/document_tools_service.dart';
import '../theme/bodock_design_system.dart';

enum _FileSource { local, usb, cloud }

/// Unified file/directory entry displayed across Local, USB, and CloudDock sources.
class _BrowserEntry {
  const _BrowserEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.fileType,
    required this.source,
    this.sizeBytes,
    this.modifiedAt,
    this.mimeType = '',
    this.cloudId,
    this.subtitle,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final String fileType; // dir, pdf, tbp, ppt, hwp, office, image, text, media, pen, other
  final _FileSource source;
  final int? sizeBytes;
  final DateTime? modifiedAt;
  final String mimeType;
  final String? cloudId;
  final String? subtitle;
}

/// Detected removable USB volume with optional `BoardestUSB.json` metadata.
class _UsbDriveInfo {
  const _UsbDriveInfo({
    required this.rootPath,
    required this.initialPath,
    required this.label,
    required this.hasBoardestMeta,
    required this.hasBstFolder,
    this.metaDescription,
  });

  final String rootPath;
  final String initialPath;
  final String label;
  final bool hasBoardestMeta;
  final bool hasBstFolder;
  final String? metaDescription;
}

/// Parsed `.tbp` / `.tbp.bst` / `.bsttbp` / `.htmlp` / `.canva` metadata.
class _TbpResolution {
  const _TbpResolution({
    required this.title,
    required this.formatLabel,
    required this.localPath,
    this.normalizedUrl,
    this.pointerId,
    this.publisher,
    this.description,
    this.hotspots = const [],
    this.attachments = const [],
    this.rawPreview,
  });

  final String title;
  final String formatLabel;
  final String localPath;
  final String? normalizedUrl;
  final String? pointerId;
  final String? publisher;
  final String? description;
  final List<_TbpItem> hotspots;
  final List<_TbpItem> attachments;
  final String? rawPreview;
}

class _TbpItem {
  const _TbpItem({
    required this.label,
    required this.kind,
    this.detail,
    this.url,
  });

  final String label;
  final String kind;
  final String? detail;
  final String? url;
}

/// Self-contained OS native opener for local files, folders, or external URLs.
/// Uses `dart:io` `Process.start` directly and NEVER traps users in a WebView.
Future<bool> _openWithOsNative(String target) async {
  try {
    if (!kIsWeb && Platform.isWindows) {
      await Process.start(
        'cmd',
        ['/c', 'start', '', target],
        runInShell: true,
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (!kIsWeb && Platform.isMacOS) {
      await Process.start(
        'open',
        [target],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (!kIsWeb && Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [target],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    return false;
  } catch (_) {
    return false;
  }
}

String _formatBytes(int? bytes) {
  if (bytes == null || bytes < 0) return '';
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)}GB';
}

String _formatDateTime(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String _baseName(String path) {
  final normalized = path.replaceAll('\\', '/');
  final trimmed = normalized.endsWith('/') && normalized.length > 1
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  final idx = trimmed.lastIndexOf('/');
  if (idx < 0 || idx == trimmed.length - 1) return trimmed;
  return trimmed.substring(idx + 1);
}

String _joinPath(String dir, String child) {
  final sep = kIsWeb ? '/' : Platform.pathSeparator;
  if (dir.endsWith('/') || dir.endsWith('\\')) {
    return '$dir$child';
  }
  return '$dir$sep$child';
}

/// FilesDock (`mod-filesdock`) — Wave 3A-3 Native 3-Source File Browser.
/// Supports Local folders, removable USB drives (with `BoardestUSB.json`),
/// and live CloudDock Google Drive folders with native in-app viewers and OS launcher.
class BodockFilesView extends StatefulWidget {
  const BodockFilesView({
    super.key,
    required this.manager,
    this.initialFilter = 'all',
  });

  final BodockModuleManager manager;
  final String initialFilter;

  @override
  State<BodockFilesView> createState() => _BodockFilesViewState();
}

class _BodockFilesViewState extends State<BodockFilesView> {
  static const String _driveFilesEndpoint =
      'https://www.googleapis.com/drive/v3/files';
  static const List<String> _cloudFolders = [
    'bst-save',
    'bst-pen',
    'bst-textbookpro',
  ];
  static const int _maxTextPreviewBytes = 512 * 1024;

  final TextEditingController _pathInputCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();

  _FileSource _source = _FileSource.local;
  late String _categoryFilter;
  String _searchQuery = '';
  bool _showHidden = false;
  bool _loading = false;
  bool _downloadingCloud = false;
  String? _statusError;

  // Local navigation state
  String _currentLocalPath = '';
  List<({String label, String path, IconData icon})> _quickRoots = const [];

  // USB navigation state
  List<_UsbDriveInfo> _usbDrives = const [];
  _UsbDriveInfo? _selectedUsb;
  String _currentUsbPath = '';

  // CloudDock navigation state
  String _selectedCloudFolder = 'bst-save';
  String? _driveAccessToken;
  bool _cloudConnected = false;
  String? _cloudStatusNote;

  // Active directory / folder entries
  List<_BrowserEntry> _entries = const [];

  // Quick action services & per-file status caches
  final BodockDocumentConverter _docConverter = BodockDocumentConverter();
  final BodockPowerPointBridge _pptBridge = BodockPowerPointBridge();
  final Map<String, bool> _pdfCompletedMap = {};
  final Map<String, bool> _pdfHasPenSidecarMap = {};
  final Set<String> _convertingPaths = {};

  @override
  void initState() {
    super.initState();
    _categoryFilter = _normalizeInitialFilter(widget.initialFilter);
    _initQuickRoots();
    _loadCurrentSource();
  }

  @override
  void dispose() {
    _pathInputCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  String _normalizeInitialFilter(String raw) {
    const allowed = {'all', 'pdf', 'tbp', 'ppt', 'hwp', 'image', 'text'};
    return allowed.contains(raw) ? raw : 'all';
  }

  // ─────────────────────────────────────────────────────────────
  // Extension & MIME Classification (Never defaults unknown to 'pdf')
  // ─────────────────────────────────────────────────────────────

  String _classifyFileType(String name, {String mimeType = ''}) {
    final lower = name.toLowerCase();
    final mime = mimeType.toLowerCase();

    // Compound Boardest / TBP extensions first
    if (lower.endsWith('.tbp.bst') ||
        lower.endsWith('.htmlp.bst') ||
        lower.endsWith('.canva.bst') ||
        lower.endsWith('.tbp') ||
        lower.endsWith('.tbs') ||
        lower.endsWith('.bsttbp') ||
        lower.endsWith('.htmlp') ||
        lower.endsWith('.canva') ||
        mime.contains('bodock.tbp')) {
      return 'tbp';
    }
    if (lower.endsWith('.pen') ||
        lower.endsWith('.bstpen') ||
        mime.contains('bstpen')) {
      return 'pen';
    }
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp') ||
        mime.startsWith('image/')) {
      return 'image';
    }
    if (lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.json') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.log') ||
        lower.endsWith('.xml') ||
        lower.endsWith('.dart') ||
        lower.endsWith('.js') ||
        mime == 'text/plain' ||
        mime == 'text/markdown' ||
        mime == 'text/csv' ||
        mime == 'text/xml' ||
        mime == 'application/json') {
      return 'text';
    }
    if (lower.endsWith('.pdf') || mime.contains('pdf')) {
      return 'pdf';
    }
    if (lower.endsWith('.ppt') ||
        lower.endsWith('.pptx') ||
        mime.contains('presentation') ||
        mime.contains('powerpoint')) {
      return 'ppt';
    }
    if (lower.endsWith('.hwp') ||
        lower.endsWith('.hwpx') ||
        mime.contains('hwp') ||
        mime.contains('hancom')) {
      return 'hwp';
    }
    if (lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.xls') ||
        lower.endsWith('.xlsx') ||
        mime.contains('wordprocessing') ||
        mime.contains('msword') ||
        mime.contains('spreadsheet') ||
        mime.contains('excel')) {
      return 'office';
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        mime.startsWith('video/') ||
        mime.startsWith('audio/')) {
      return 'media';
    }
    return 'other';
  }

  bool _matchesCategoryFilter(_BrowserEntry entry) {
    if (entry.isDirectory) return true;
    switch (_categoryFilter) {
      case 'all':
        return true;
      case 'pdf':
        return entry.fileType == 'pdf' || entry.fileType == 'office';
      case 'tbp':
        return entry.fileType == 'tbp';
      case 'ppt':
        return entry.fileType == 'ppt';
      case 'hwp':
        return entry.fileType == 'hwp';
      case 'image':
        return entry.fileType == 'image';
      case 'text':
        return entry.fileType == 'text';
      default:
        return true;
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Local Quick Roots & Directory Traversal
  // ─────────────────────────────────────────────────────────────

  void _initQuickRoots() {
    if (kIsWeb) {
      _quickRoots = const [];
      _currentLocalPath = '';
      return;
    }
    final env = Platform.environment;
    final home = (env['USERPROFILE']?.trim().isNotEmpty ?? false)
        ? env['USERPROFILE']!.trim()
        : (env['HOME']?.trim().isNotEmpty ?? false)
            ? env['HOME']!.trim()
            : Directory.current.path;

    String? pickExisting(List<String> candidates) {
      for (final c in candidates) {
        try {
          if (Directory(c).existsSync()) return c;
        } catch (_) {}
      }
      return null;
    }

    final roots = <({String label, String path, IconData icon})>[];
    final homeDir = pickExisting([home, Directory.current.path]);
    if (homeDir != null) {
      roots.add((label: '홈', path: homeDir, icon: Icons.home_rounded));
    }

    final desktop = pickExisting([
      _joinPath(home, 'Desktop'),
      _joinPath(home, '바탕 화면'),
      _joinPath(home, '바탕화면'),
    ]);
    if (desktop != null) {
      roots.add((
        label: '바탕화면',
        path: desktop,
        icon: Icons.desktop_windows_rounded,
      ));
    }

    final docs = pickExisting([
      _joinPath(home, 'Documents'),
      _joinPath(home, '문서'),
    ]);
    if (docs != null) {
      roots.add((label: '문서', path: docs, icon: Icons.description_rounded));
    }

    final downloads = pickExisting([
      _joinPath(home, 'Downloads'),
      _joinPath(home, '다운로드'),
    ]);
    if (downloads != null) {
      roots.add((label: '다운로드', path: downloads, icon: Icons.download_rounded));
    }

    _quickRoots = roots;
    _currentLocalPath =
        homeDir ?? (roots.isNotEmpty ? roots.first.path : Directory.current.path);
  }

  Future<void> _loadCurrentSource() async {
    switch (_source) {
      case _FileSource.local:
        await _loadDirectory(_currentLocalPath, source: _FileSource.local);
        break;
      case _FileSource.usb:
        await _scanUsbDrives(preserveSelection: _selectedUsb != null);
        break;
      case _FileSource.cloud:
        await _loadCloudFolder(_selectedCloudFolder);
        break;
    }
  }

  Future<void> _loadDirectory(
    String dirPath, {
    required _FileSource source,
  }) async {
    if (kIsWeb || dirPath.isEmpty) return;
    setState(() {
      _loading = true;
      _statusError = null;
      if (source == _FileSource.local) {
        _currentLocalPath = dirPath;
      } else if (source == _FileSource.usb) {
        _currentUsbPath = dirPath;
      }
    });

    final dir = Directory(dirPath);
    try {
      if (!await dir.exists()) {
        if (!mounted) return;
        setState(() {
          _entries = const [];
          _loading = false;
          _statusError = '폴더를 찾을 수 없습니다: $dirPath';
        });
        return;
      }

      final dirs = <_BrowserEntry>[];
      final files = <_BrowserEntry>[];

      await for (final entity in dir.list(followLinks: false)) {
        final name = _baseName(entity.path);
        if (name.isEmpty) continue;
        if (!_showHidden && name.startsWith('.')) continue;

        FileStat? stat;
        try {
          stat = await entity.stat();
        } catch (_) {}

        final isDir = entity is Directory ||
            stat?.type == FileSystemEntityType.directory;

        if (isDir) {
          dirs.add(
            _BrowserEntry(
              name: name,
              path: entity.path,
              isDirectory: true,
              fileType: 'dir',
              source: source,
              modifiedAt: stat?.modified,
              subtitle: '폴더',
            ),
          );
        } else {
          final type = _classifyFileType(name);
          files.add(
            _BrowserEntry(
              name: name,
              path: entity.path,
              isDirectory: false,
              fileType: type,
              source: source,
              sizeBytes: stat?.size,
              modifiedAt: stat?.modified,
              subtitle: _labelForFileType(type),
            ),
          );
        }
      }

      dirs.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      files.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      final loaded = [...dirs, ...files];
      if (!mounted) return;
      setState(() {
        _entries = loaded;
        _loading = false;
      });
      _refreshPdfQuickStates(loaded);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _loading = false;
        _statusError = '폴더를 읽을 수 없습니다 (권한 또는 경로 확인): $e';
      });
    }
  }

  // ─────────────────────────────────────────────────────────────
  // USB Removable Drive Scanning + BoardestUSB.json Detection
  // ─────────────────────────────────────────────────────────────

  Future<void> _scanUsbDrives({bool preserveSelection = false}) async {
    setState(() {
      _loading = true;
      _statusError = null;
    });

    final candidateRoots = <String>[];

    if (!kIsWeb && Platform.isWindows) {
      for (var code = 68; code <= 90; code++) {
        // D:\ through Z:\
        final letter = String.fromCharCode(code);
        final root = '$letter:\\';
        try {
          if (Directory(root).existsSync()) {
            candidateRoots.add(root);
          }
        } catch (_) {}
      }
    } else if (!kIsWeb && Platform.isMacOS) {
      await _collectMountChildren(
        '/Volumes',
        candidateRoots,
        skipNames: const {'Macintosh HD', 'Preboot', 'Recovery', 'VM'},
      );
    } else if (!kIsWeb && Platform.isLinux) {
      await _collectLinuxMediaMounts('/media', candidateRoots);
      await _collectLinuxMediaMounts('/run/media', candidateRoots);
    } else if (!kIsWeb && Platform.isAndroid) {
      await _collectMountChildren(
        '/storage',
        candidateRoots,
        skipNames: const {'emulated', 'self'},
      );
    }

    final discovered = <_UsbDriveInfo>[];
    final seen = <String>{};
    for (final root in candidateRoots) {
      if (!seen.add(root)) continue;
      final info = await _inspectUsbVolume(root);
      if (info != null) discovered.add(info);
    }

    if (!mounted) return;

    _UsbDriveInfo? nextSelected;
    if (preserveSelection && _selectedUsb != null) {
      for (final d in discovered) {
        if (d.rootPath == _selectedUsb!.rootPath) {
          nextSelected = d;
          break;
        }
      }
    }
    nextSelected ??= discovered.isNotEmpty ? discovered.first : null;

    setState(() {
      _usbDrives = discovered;
      _selectedUsb = nextSelected;
      if (nextSelected == null) {
        _currentUsbPath = '';
        _entries = const [];
        _loading = false;
      }
    });

    if (nextSelected != null) {
      final targetPath = preserveSelection &&
              _currentUsbPath.startsWith(nextSelected.rootPath) &&
              Directory(_currentUsbPath).existsSync()
          ? _currentUsbPath
          : nextSelected.initialPath;
      await _loadDirectory(targetPath, source: _FileSource.usb);
    }
  }

  Future<void> _collectMountChildren(
    String mountRoot,
    List<String> out, {
    Set<String> skipNames = const {},
  }) async {
    final dir = Directory(mountRoot);
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is Directory) {
          final name = _baseName(entity.path);
          if (name.isEmpty || name.startsWith('.') || skipNames.contains(name)) {
            continue;
          }
          out.add(entity.path);
        }
      }
    } catch (_) {}
  }

  Future<void> _collectLinuxMediaMounts(
    String mountRoot,
    List<String> out,
  ) async {
    final dir = Directory(mountRoot);
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = _baseName(entity.path);
        if (name.isEmpty || name.startsWith('.')) continue;

        // Linux distros often mount under /media/<user>/<drive> or /run/media/<user>/<drive>
        var addedNested = false;
        try {
          await for (final sub in entity.list(followLinks: false)) {
            if (sub is Directory) {
              final subName = _baseName(sub.path);
              if (subName.isNotEmpty && !subName.startsWith('.')) {
                out.add(sub.path);
                addedNested = true;
              }
            }
          }
        } catch (_) {}
        if (!addedNested) {
          out.add(entity.path);
        }
      }
    } catch (_) {}
  }

  Future<_UsbDriveInfo?> _inspectUsbVolume(String rootPath) async {
    try {
      final rootDir = Directory(rootPath);
      if (!await rootDir.exists()) return null;

      var label = (!kIsWeb && Platform.isWindows)
          ? 'USB (${rootPath.substring(0, 2)})'
          : _baseName(rootPath);
      var hasBoardestMeta = false;
      String? metaDescription;

      final metaFile = File(_joinPath(rootPath, 'BoardestUSB.json'));
      if (await metaFile.exists()) {
        hasBoardestMeta = true;
        try {
          final text = await metaFile.readAsString();
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            final customName = decoded['name']?.toString().trim() ??
                decoded['label']?.toString().trim() ??
                decoded['title']?.toString().trim();
            if (customName != null && customName.isNotEmpty) {
              label = customName;
            }
            final school = decoded['school']?.toString().trim() ??
                decoded['schoolName']?.toString().trim();
            final owner = decoded['owner']?.toString().trim() ??
                decoded['teacher']?.toString().trim();
            final parts = [
              if (school != null && school.isNotEmpty) school,
              if (owner != null && owner.isNotEmpty) owner,
            ];
            if (parts.isNotEmpty) {
              metaDescription = parts.join(' · ');
            }
          }
        } catch (_) {}
      }

      final bstDir = Directory(_joinPath(rootPath, 'bst'));
      final hasBst = await bstDir.exists();
      final initialPath = hasBst ? bstDir.path : rootPath;

      return _UsbDriveInfo(
        rootPath: rootPath,
        initialPath: initialPath,
        label: label,
        hasBoardestMeta: hasBoardestMeta,
        hasBstFolder: hasBst,
        metaDescription: metaDescription,
      );
    } catch (_) {
      return null;
    }
  }

  // ─────────────────────────────────────────────────────────────
  // CloudDock Live Google Drive Integration + Temp Cache Download
  // ─────────────────────────────────────────────────────────────

  String? _extractTokenString(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          return _extractTokenString(decoded);
        } catch (_) {}
      }
      return trimmed;
    }
    if (raw is Map) {
      for (final key in const ['accessToken', 'access_token', 'token']) {
        final v = raw[key]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
      if (raw['session'] is Map) {
        return _extractTokenString(raw['session']);
      }
    }
    return null;
  }

  Future<String?> _resolveDriveAccessToken() async {
    if (widget.manager.teacherDriveToken.trim().isNotEmpty) {
      return widget.manager.teacherDriveToken.trim();
    }
    try {
      final sessionRes =
          await widget.manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      final fromSession = _extractTokenString(sessionRes);
      if (fromSession != null && fromSession.isNotEmpty) return fromSession;
    } catch (_) {}
    try {
      final kvToken = await widget.manager.syscalls
          .kvGet('sys-auth', 'teacher_drive_token');
      final extracted = _extractTokenString(kvToken);
      if (extracted != null && extracted.isNotEmpty) return extracted;
    } catch (_) {}
    try {
      final kvSession =
          await widget.manager.syscalls.kvGet('sys-auth', 'session_v1');
      final extracted = _extractTokenString(kvSession);
      if (extracted != null && extracted.isNotEmpty) return extracted;
    } catch (_) {}
    return null;
  }

  Future<void> _loadCloudFolder(String folder) async {
    setState(() {
      _selectedCloudFolder = folder;
      _loading = true;
      _statusError = null;
      _cloudStatusNote = null;
    });

    final token = await _resolveDriveAccessToken();
    _driveAccessToken = token;

    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _cloudConnected = false;
        _entries = const [];
        _cloudStatusNote = 'CloudDock Google Drive 계정이 아직 연결되지 않았습니다.';
        _loading = false;
      });
      return;
    }

    try {
      final files = await _fetchLiveDriveFolder(folder, token);
      if (!mounted) return;
      final mapped = files.map((f) {
        final id = f['id']?.toString() ?? '';
        final name = f['name']?.toString() ?? '이름 없는 파일';
        final mime = f['mimeType']?.toString() ?? '';
        final size = int.tryParse(f['size']?.toString() ?? '');
        final mod = DateTime.tryParse(f['modifiedTime']?.toString() ?? '');
        final type = _classifyFileType(name, mimeType: mime);
        return _BrowserEntry(
          name: name,
          path: 'clouddock://$folder/$id',
          isDirectory: false,
          fileType: type,
          source: _FileSource.cloud,
          sizeBytes: size,
          modifiedAt: mod,
          mimeType: mime,
          cloudId: id,
          subtitle: 'CloudDock · $folder',
        );
      }).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      setState(() {
        _cloudConnected = true;
        _entries = mapped;
        _cloudStatusNote =
            'Google Drive 실시간 연동됨 · $folder (${mapped.length}개)';
        _loading = false;
      });
    } catch (e) {
      // Fallback to sys-drive IPC only if it returns live Drive items
      try {
        final res = await widget.manager.syscalls
            .ipcCall('sys-drive', 'listFiles', {'folder': folder});
        if (res is Map &&
            res['origin'] == 'drive' &&
            res['files'] is List) {
          final mapped = <_BrowserEntry>[];
          for (final raw in res['files'] as List) {
            if (raw is! Map) continue;
            final id = raw['id']?.toString() ?? '';
            final name = raw['name']?.toString() ?? '';
            if (name.isEmpty) continue;
            final mime = raw['mimeType']?.toString() ?? '';
            final mod = DateTime.tryParse(raw['modifiedTime']?.toString() ?? '');
            final type = _classifyFileType(name, mimeType: mime);
            mapped.add(
              _BrowserEntry(
                name: name,
                path: 'clouddock://$folder/$id',
                isDirectory: false,
                fileType: type,
                source: _FileSource.cloud,
                modifiedAt: mod,
                mimeType: mime,
                cloudId: id,
                subtitle: 'CloudDock · $folder',
              ),
            );
          }
          if (!mounted) return;
          setState(() {
            _cloudConnected = true;
            _entries = mapped;
            _cloudStatusNote = 'sys-drive 실시간 연동됨 · $folder (${mapped.length}개)';
            _loading = false;
          });
          return;
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _cloudConnected = false;
        _entries = const [];
        _statusError = 'CloudDock Drive 조회 실패: $e';
        _loading = false;
      });
    }
  }

  Future<List<Map<String, dynamic>>> _fetchLiveDriveFolder(
    String folderName,
    String accessToken,
  ) async {
    final headers = <String, String>{
      'Authorization': 'Bearer $accessToken',
      'Accept': 'application/json',
    };

    final escaped = folderName.replaceAll("'", "\\'");
    final folderQuery =
        "name='$escaped' and mimeType='application/vnd.google-apps.folder' and trashed=false";
    final folderUri = Uri.parse(
      '$_driveFilesEndpoint?q=${Uri.encodeQueryComponent(folderQuery)}&fields=files(id,name)&pageSize=5',
    );
    final folderResp = await http
        .get(folderUri, headers: headers)
        .timeout(const Duration(seconds: 10));

    if (folderResp.statusCode == 401 || folderResp.statusCode == 403) {
      throw StateError('Drive 인증 토큰이 만료되었거나 권한이 없습니다 (${folderResp.statusCode}).');
    }

    final folderIds = <String>[];
    if (folderResp.statusCode == 200) {
      final decoded = jsonDecode(folderResp.body);
      if (decoded is Map && decoded['files'] is List) {
        for (final item in decoded['files'] as List) {
          if (item is Map && item['id'] != null) {
            folderIds.add(item['id'].toString());
          }
        }
      }
    }

    if (folderIds.isEmpty) {
      return const [];
    }

    final parentExpr = folderIds.map((id) => "'$id' in parents").join(' or ');
    final fileQuery =
        "($parentExpr) and mimeType!='application/vnd.google-apps.folder' and trashed=false";
    final filesUri = Uri.parse(
      '$_driveFilesEndpoint?q=${Uri.encodeQueryComponent(fileQuery)}&fields=files(id,name,mimeType,size,modifiedTime)&pageSize=100&orderBy=modifiedTime%20desc',
    );
    final filesResp = await http
        .get(filesUri, headers: headers)
        .timeout(const Duration(seconds: 12));

    if (filesResp.statusCode != 200) {
      throw StateError('Google Drive API 오류 (HTTP ${filesResp.statusCode})');
    }

    final decoded = jsonDecode(filesResp.body);
    final rawFiles = decoded is Map ? decoded['files'] : null;
    if (rawFiles is! List) return const [];
    return rawFiles
        .whereType<Map>()
        .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
  }

  Future<String?> _downloadDriveFileToTemp(
    String fileId,
    String fileName, {
    String mimeType = '',
  }) async {
    final token = _driveAccessToken ?? await _resolveDriveAccessToken();
    if (token == null || token.isEmpty) return null;

    final safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final cacheDir = Directory(
      _joinPath(Directory.systemTemp.path, 'bodock_filesdock_cache'),
    );
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }

    final isGoogleWorkspaceDoc =
        mimeType.startsWith('application/vnd.google-apps.');
    late final Uri downloadUri;
    var outName = safeName;

    if (isGoogleWorkspaceDoc) {
      final exportMime = mimeType.contains('presentation')
          ? 'application/vnd.openxmlformats-officedocument.presentationml.presentation'
          : mimeType.contains('spreadsheet')
              ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
              : 'application/pdf';
      if (!outName.contains('.')) {
        outName = mimeType.contains('presentation')
            ? '$outName.pptx'
            : mimeType.contains('spreadsheet')
                ? '$outName.xlsx'
                : '$outName.pdf';
      }
      downloadUri = Uri.parse(
        '$_driveFilesEndpoint/$fileId/export?mimeType=${Uri.encodeQueryComponent(exportMime)}',
      );
    } else {
      downloadUri = Uri.parse('$_driveFilesEndpoint/$fileId?alt=media');
    }

    final resp = await http
        .get(
          downloadUri,
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 30));

    if (resp.statusCode != 200) {
      throw StateError('CloudDock 다운로드 실패 (HTTP ${resp.statusCode})');
    }

    final outFile = File(_joinPath(cacheDir.path, '${fileId}_$outName'));
    await outFile.writeAsBytes(resp.bodyBytes, flush: true);
    return outFile.path;
  }

  // ─────────────────────────────────────────────────────────────
  // Unified Native Opening Pipeline (ZERO WebView Redirects)
  // ─────────────────────────────────────────────────────────────

  Future<void> _onEntryTap(_BrowserEntry entry) async {
    if (entry.isDirectory) {
      await _loadDirectory(entry.path, source: entry.source);
      return;
    }

    if (entry.source == _FileSource.cloud) {
      final id = entry.cloudId;
      if (id == null || id.isEmpty) {
        _toast('클라우드 파일 ID를 확인할 수 없습니다.', BodockColors.danger);
        return;
      }
      setState(() => _downloadingCloud = true);
      try {
        final localTempPath = await _downloadDriveFileToTemp(
          id,
          entry.name,
          mimeType: entry.mimeType,
        );
        if (!mounted) return;
        setState(() => _downloadingCloud = false);
        if (localTempPath == null) {
          _toast('CloudDock Drive 인증 토큰이 필요합니다.', BodockColors.warning);
          return;
        }
        await _openLocalFile(localTempPath, displayName: entry.name);
      } catch (e) {
        if (!mounted) return;
        setState(() => _downloadingCloud = false);
        _toast('CloudDock 파일 다운로드 실패: $e', BodockColors.danger);
      }
      return;
    }

    await _openLocalFile(entry.path, displayName: entry.name);
  }

  Future<void> _openLocalFile(
    String localPath, {
    String? displayName,
  }) async {
    final file = File(localPath);
    if (!await file.exists()) {
      _toast('파일을 찾을 수 없습니다: $localPath', BodockColors.danger);
      return;
    }

    final fileName = displayName ?? _baseName(localPath);
    final type = _classifyFileType(fileName);

    switch (type) {
      case 'image':
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _BodockImageViewerPage(
              filePath: localPath,
              fileName: fileName,
            ),
          ),
        );
        return;

      case 'text':
        await _openTextViewer(localPath, fileName);
        return;

      case 'tbp':
        await _openTbpInspector(localPath, fileName);
        return;

      case 'pen':
        await widget.manager.syscalls.openModule('mod-pendock', {
          'filePath': localPath,
          'fileName': fileName,
          'source': 'mod-filesdock',
        });
        _toast('PenDock으로 열었습니다: $fileName', BodockColors.success);
        return;

      case 'pdf':
      case 'ppt':
      case 'hwp':
      case 'office':
      case 'media':
      case 'other':
      default:
        final ok = await _openWithOsNative(localPath);
        if (ok) {
          _toast('기본 앱으로 열었습니다: $fileName', BodockColors.primary);
        } else {
          _toast('이 플랫폼에서 기본 앱 실행을 지원하지 않습니다: $fileName', BodockColors.warning);
        }
        return;
    }
  }

  Future<void> _openTextViewer(String localPath, String fileName) async {
    try {
      final file = File(localPath);
      final totalBytes = await file.length();
      final truncated = totalBytes > _maxTextPreviewBytes;
      final chunks = <int>[];
      await for (final part in file.openRead(
        0,
        truncated ? _maxTextPreviewBytes : totalBytes,
      )) {
        chunks.addAll(part);
      }
      final content = utf8.decode(chunks, allowMalformed: true);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _BodockTextViewerPage(
            filePath: localPath,
            fileName: fileName,
            content: content,
            totalBytes: totalBytes,
            truncated: truncated,
          ),
        ),
      );
    } catch (e) {
      _toast('텍스트 파일 읽기 실패: $e', BodockColors.danger);
    }
  }

  Future<void> _openTbpInspector(String localPath, String fileName) async {
    try {
      final resolution = await _resolveTbpFile(localPath, fileName);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _BodockTbpInspectorPage(resolution: resolution),
        ),
      );
    } catch (e) {
      _toast('TBP 파일 해석 실패: $e', BodockColors.danger);
    }
  }

  /// Parses `.tbp` / `.tbp.bst` / `.bsttbp` / `.htmlp` / `.canva` natively:
  /// 1) `.bsttbp` / ZIP archive (`meta.bstsave`, `manifest.json`, `info.json` + `HOTspot`/`BBplus`)
  /// 2) Direct metadata JSON (`webUrl` / `targetUrl` / `url` / `embedUrl`)
  /// 3) Pointer shell JSON / text (`32-hex id`)
  Future<_TbpResolution> _resolveTbpFile(
    String localPath,
    String fileName,
  ) async {
    final file = File(localPath);
    final bytes = await file.readAsBytes();
    final isZipMagic = bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    final lower = fileName.toLowerCase();

    if (isZipMagic || lower.endsWith('.bsttbp')) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        Map<String, dynamic>? metaJson;
        final hotspots = <_TbpItem>[];
        final attachments = <_TbpItem>[];

        for (final entry in archive.files) {
          if (!entry.isFile) continue;
          final entryName = entry.name;
          final entryLower = entryName.toLowerCase();

          if (entryLower.endsWith('meta.bstsave') ||
              entryLower.endsWith('manifest.json') ||
              entryLower.endsWith('info.json') ||
              (metaJson == null && entryLower.endsWith('.json'))) {
            try {
              final raw = utf8.decode(
                entry.content as List<int>,
                allowMalformed: true,
              );
              final decoded = jsonDecode(raw);
              if (decoded is Map) {
                metaJson = decoded.map((k, v) => MapEntry(k.toString(), v));
              }
            } catch (_) {}
          }

          if (entryLower.contains('hotspot') || entryLower.contains('bbplus')) {
            hotspots.add(
              _TbpItem(
                label: _baseName(entryName),
                kind: entryLower.contains('bbplus') ? 'BBplus' : 'HOTspot',
                detail: '${entry.name} (${_formatBytes(entry.size)})',
              ),
            );
          } else if (!entryLower.endsWith('.json') &&
              !entryLower.endsWith('meta.bstsave')) {
            attachments.add(
              _TbpItem(
                label: _baseName(entryName),
                kind: _labelForFileType(_classifyFileType(entryName)),
                detail: '${entry.name} (${_formatBytes(entry.size)})',
              ),
            );
          }
        }

        if (metaJson != null) {
          _extractJsonHotspots(metaJson, hotspots);
        }

        final url = _normalizeTbpUrl(_extractTbpUrl(metaJson));
        final title = _extractTbpTitle(metaJson, fallback: fileName);
        final pointerId = _extract32HexId(metaJson);

        return _TbpResolution(
          title: title,
          formatLabel: 'ZIP 패키지 (.bsttbp)',
          localPath: localPath,
          normalizedUrl: url,
          pointerId: pointerId,
          publisher: metaJson?['publisher']?.toString() ??
              metaJson?['subject']?.toString(),
          description: metaJson?['description']?.toString() ??
              metaJson?['subtitle']?.toString(),
          hotspots: hotspots,
          attachments: attachments,
          rawPreview: metaJson != null
              ? const JsonEncoder.withIndent('  ').convert(metaJson)
              : null,
        );
      } catch (_) {
        // Fall through to text/JSON parser if not a valid ZIP
      }
    }

    final text = utf8.decode(bytes, allowMalformed: true).trim();
    final hex32 = RegExp(r'^[a-fA-F0-9]{32}$');

    // Attempt JSON parse (direct metadata JSON or pointer shell JSON)
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final map = decoded.map((k, v) => MapEntry(k.toString(), v));
        final hotspots = <_TbpItem>[];
        _extractJsonHotspots(map, hotspots);

        final url = _normalizeTbpUrl(_extractTbpUrl(map));
        final pointerId = _extract32HexId(map);
        final title = _extractTbpTitle(map, fallback: fileName);
        final isPointer = pointerId != null && url == null;

        return _TbpResolution(
          title: title,
          formatLabel: isPointer ? '32-Hex 포인터 셸 JSON' : 'TBP 메타데이터 JSON',
          localPath: localPath,
          normalizedUrl: url,
          pointerId: pointerId,
          publisher:
              map['publisher']?.toString() ?? map['subject']?.toString(),
          description:
              map['description']?.toString() ?? map['subtitle']?.toString(),
          hotspots: hotspots,
          rawPreview: const JsonEncoder.withIndent('  ').convert(map),
        );
      }
    } catch (_) {}

    // Raw 32-hex pointer or raw URL text
    if (hex32.hasMatch(text)) {
      return _TbpResolution(
        title: fileName,
        formatLabel: '32-Hex 포인터 ID',
        localPath: localPath,
        pointerId: text,
        rawPreview: text,
      );
    }

    final urlMatch = RegExp(r'https?://[^\s"<>]+').firstMatch(text);
    return _TbpResolution(
      title: fileName,
      formatLabel: 'TBP / HTMLP 텍스트 파일',
      localPath: localPath,
      normalizedUrl: _normalizeTbpUrl(urlMatch?.group(0)),
      rawPreview: text.length > 4000 ? '${text.substring(0, 4000)}…' : text,
    );
  }

  String _extractTbpTitle(Map<String, dynamic>? map, {required String fallback}) {
    if (map == null) return fallback;
    for (final key in const ['title', 'name', 'bookTitle', 'subjectTitle']) {
      final v = map[key]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return fallback;
  }

  String? _extractTbpUrl(Map<String, dynamic>? map) {
    if (map == null) return null;
    for (final key in const [
      'webUrl',
      'targetUrl',
      'url',
      'embedUrl',
      'href',
      'link',
    ]) {
      final v = map[key]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    if (map['meta'] is Map) {
      return _extractTbpUrl(
        (map['meta'] as Map).map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  String? _extract32HexId(Map<String, dynamic>? map) {
    if (map == null) return null;
    final hex32 = RegExp(r'^[a-fA-F0-9]{32}$');
    for (final key in const ['id', 'tbpId', 'bookId', 'pointerId', 'hash']) {
      final v = map[key]?.toString().trim();
      if (v != null && hex32.hasMatch(v)) return v;
    }
    return null;
  }

  String? _normalizeTbpUrl(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (trimmed.contains('.') && !trimmed.contains(' ')) {
      return 'https://$trimmed';
    }
    return null;
  }

  void _extractJsonHotspots(Map<String, dynamic> map, List<_TbpItem> out) {
    for (final key in const ['HOTspot', 'hotspots', 'BBplus', 'bbplus']) {
      final raw = map[key];
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            final label = item['title']?.toString() ??
                item['name']?.toString() ??
                item['label']?.toString() ??
                key;
            final url = _normalizeTbpUrl(
              item['url']?.toString() ??
                  item['webUrl']?.toString() ??
                  item['targetUrl']?.toString(),
            );
            final page = item['page']?.toString();
            out.add(
              _TbpItem(
                label: label,
                kind: key,
                detail: page != null ? 'p.$page' : url,
                url: url,
              ),
            );
          } else if (item != null) {
            out.add(_TbpItem(label: item.toString(), kind: key));
          }
        }
      }
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Custom Path / Folder / URL Input Bar
  // ─────────────────────────────────────────────────────────────

  Future<void> _submitCustomPath() async {
    final raw = _pathInputCtrl.text.trim();
    if (raw.isEmpty) return;

    // Strip surrounding quotes pasted from Windows Explorer "Copy as path"
    final cleaned = (raw.startsWith('"') && raw.endsWith('"') && raw.length >= 2)
        ? raw.substring(1, raw.length - 1)
        : raw;

    if (cleaned.startsWith('http://') || cleaned.startsWith('https://')) {
      final ok = await _openWithOsNative(cleaned);
      if (!mounted) return;
      _toast(
        ok ? '기본 브라우저로 열었습니다: $cleaned' : '브라우저를 실행할 수 없습니다.',
        ok ? BodockColors.primary : BodockColors.danger,
      );
      _pathInputCtrl.clear();
      return;
    }

    try {
      if (Directory(cleaned).existsSync()) {
        setState(() => _source = _FileSource.local);
        await _loadDirectory(cleaned, source: _FileSource.local);
        if (!mounted) return;
        _pathInputCtrl.clear();
        return;
      }
      if (File(cleaned).existsSync()) {
        await _openLocalFile(cleaned);
        if (!mounted) return;
        _pathInputCtrl.clear();
        return;
      }
    } catch (_) {}

    _toast('경로를 찾을 수 없습니다: $cleaned', BodockColors.warning);
  }

  // ─────────────────────────────────────────────────────────────
  // Helpers & Styling Metadata
  // ─────────────────────────────────────────────────────────────

  String _activePath() {
    switch (_source) {
      case _FileSource.local:
        return _currentLocalPath;
      case _FileSource.usb:
        return _currentUsbPath;
      case _FileSource.cloud:
        return 'CloudDock / $_selectedCloudFolder';
    }
  }

  bool _canGoUp() {
    if (_source == _FileSource.cloud) return false;
    final current = _source == _FileSource.local
        ? _currentLocalPath
        : _currentUsbPath;
    if (current.isEmpty) return false;
    if (_source == _FileSource.usb && _selectedUsb != null) {
      if (current == _selectedUsb!.rootPath) return false;
    }
    final parent = Directory(current).parent.path;
    return parent != current;
  }

  Future<void> _goUp() async {
    if (!_canGoUp()) return;
    final current = _source == _FileSource.local
        ? _currentLocalPath
        : _currentUsbPath;
    final parent = Directory(current).parent.path;
    await _loadDirectory(parent, source: _source);
  }

  List<({String label, String fullPath})> _buildBreadcrumbs(String path) {
    if (path.isEmpty) return const [];
    final isWin = !kIsWeb && Platform.isWindows;
    final normalized = path.replaceAll('\\', '/');
    final segments = <({String label, String fullPath})>[];

    if (isWin && normalized.length >= 2 && normalized[1] == ':') {
      final drive = '${normalized.substring(0, 2)}\\';
      segments.add((label: normalized.substring(0, 2), fullPath: drive));
      final rest = normalized.substring(2).split('/').where((s) => s.isNotEmpty);
      var acc = drive;
      for (final part in rest) {
        acc = _joinPath(acc, part);
        segments.add((label: part, fullPath: acc));
      }
      return segments;
    }

    segments.add((label: '/', fullPath: '/'));
    final parts = normalized.split('/').where((s) => s.isNotEmpty);
    var acc = '';
    for (final part in parts) {
      acc = '$acc/$part';
      segments.add((label: part, fullPath: acc));
    }
    return segments;
  }

  String _labelForFileType(String type) {
    switch (type) {
      case 'dir':
        return '폴더';
      case 'pdf':
        return 'PDF 문서';
      case 'tbp':
        return 'TBP 스마트 교과서';
      case 'ppt':
        return 'PPT 프레젠테이션';
      case 'hwp':
        return '한글(HWP) 문서';
      case 'office':
        return '오피스 문서';
      case 'image':
        return '이미지 (인앱 뷰어)';
      case 'text':
        return '텍스트/코드 (인앱 뷰어)';
      case 'media':
        return '미디어';
      case 'pen':
        return 'PenDock 판서 파일';
      default:
        return '일반 파일';
    }
  }

  ({IconData icon, Color color, String actionLabel}) _styleForEntry(
    _BrowserEntry entry,
  ) {
    if (entry.isDirectory) {
      return (
        icon: Icons.folder_rounded,
        color: BodockColors.cyan,
        actionLabel: '열기',
      );
    }
    switch (entry.fileType) {
      case 'pdf':
        return (
          icon: Icons.picture_as_pdf_rounded,
          color: BodockColors.danger,
          actionLabel: '기본 앱',
        );
      case 'tbp':
        return (
          icon: Icons.menu_book_rounded,
          color: BodockColors.primary,
          actionLabel: 'TBP 열기',
        );
      case 'ppt':
        return (
          icon: Icons.slideshow_rounded,
          color: BodockColors.orange,
          actionLabel: '기본 앱',
        );
      case 'hwp':
        return (
          icon: Icons.description_rounded,
          color: BodockColors.cyan,
          actionLabel: '기본 앱',
        );
      case 'office':
        return (
          icon: Icons.article_rounded,
          color: BodockColors.indigo,
          actionLabel: '기본 앱',
        );
      case 'image':
        return (
          icon: Icons.image_rounded,
          color: BodockColors.success,
          actionLabel: '이미지 보기',
        );
      case 'text':
        return (
          icon: Icons.code_rounded,
          color: BodockColors.purple,
          actionLabel: '텍스트 보기',
        );
      case 'pen':
        return (
          icon: Icons.draw_rounded,
          color: BodockColors.success,
          actionLabel: 'PenDock',
        );
      case 'media':
        return (
          icon: Icons.play_circle_fill_rounded,
          color: BodockColors.pink,
          actionLabel: '기본 앱',
        );
      default:
        return (
          icon: Icons.insert_drive_file_rounded,
          color: BodockColors.textSecondary,
          actionLabel: '기본 앱',
        );
    }
  }

  void _toast(String msg, Color accent) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: accent,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _ensureLocalizations(BuildContext context, Widget child) {
    final themed = Theme(
      data: bodockThemeData(),
      child: child,
    );
    if (Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        ) !=
        null) {
      return themed;
    }
    return Localizations(
      locale: const Locale('ko', 'KR'),
      delegates: const <LocalizationsDelegate<dynamic>>[
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: themed,
    );
  }

  // ─────────────────────────────────────────────────────────────
  // UI Build
  // ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final queryLower = _searchQuery.trim().toLowerCase();
    final visibleEntries = _entries.where((e) {
      if (!_matchesCategoryFilter(e)) return false;
      if (queryLower.isNotEmpty &&
          !e.name.toLowerCase().contains(queryLower)) {
        return false;
      }
      return true;
    }).toList();

    return _ensureLocalizations(
      context,
      Container(
        color: BodockColors.background,
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BodockModuleHeader(
                    moduleId: 'mod-filesdock',
                    title: 'FilesDock',
                    subtitle: '로컬 폴더 · USB 드라이브 · CloudDock 네이티브 파일 탐색기',
                    trailing: [
                      if (_source != _FileSource.cloud)
                        Tooltip(
                          message: _showHidden ? '숨김 파일 숨기기' : '숨김 파일 표시',
                          child: IconButton(
                            onPressed: () {
                              setState(() => _showHidden = !_showHidden);
                              _loadCurrentSource();
                            },
                            icon: Icon(
                              _showHidden
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              color: _showHidden
                                  ? BodockColors.cyan
                                  : BodockColors.textSecondary,
                            ),
                          ),
                        ),
                      IconButton(
                        tooltip: '새로고침',
                        onPressed: _loading ? null : _loadCurrentSource,
                        icon: const Icon(
                          Icons.refresh_rounded,
                          color: BodockColors.cyan,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildSourceTabs(),
                  const SizedBox(height: 14),
                  if (_source == _FileSource.local) _buildLocalQuickRoots(),
                  if (_source == _FileSource.usb) _buildUsbHeader(),
                  if (_source == _FileSource.cloud) _buildCloudHeader(),
                  const SizedBox(height: 12),
                  if (_source != _FileSource.cloud) ...[
                    _buildBreadcrumbBar(),
                    const SizedBox(height: 12),
                  ],
                  _buildPathAndSearchBar(),
                  const SizedBox(height: 12),
                  _buildCategoryFilterBar(),
                  const SizedBox(height: 14),
                  _buildBodyContent(visibleEntries),
                ],
              ),
            ),
            if (_downloadingCloud)
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.55),
                  child: const Center(
                    child: Card(
                      color: BodockColors.surface,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 18,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: BodockColors.cyan,
                              ),
                            ),
                            SizedBox(width: 14),
                            Text(
                              'CloudDock 파일을 로컬 캐시로 다운로드하는 중...',
                              style: TextStyle(
                                color: BodockColors.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceTabs() {
    const tabs = [
      (
        source: _FileSource.local,
        label: '로컬 폴더 (Local)',
        icon: Icons.folder_copy_rounded,
      ),
      (
        source: _FileSource.usb,
        label: 'USB 드라이브',
        icon: Icons.usb_rounded,
      ),
      (
        source: _FileSource.cloud,
        label: 'CloudDock 드라이브',
        icon: Icons.cloud_done_rounded,
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BodockColors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 540;
          return Row(
            children: tabs.map((tab) {
              final selected = _source == tab.source;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: InkWell(
                    onTap: () {
                      if (_source == tab.source) return;
                      setState(() {
                        _source = tab.source;
                        _searchQuery = '';
                        _searchCtrl.clear();
                      });
                      _loadCurrentSource();
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 8 : 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        gradient: selected
                            ? const LinearGradient(
                                colors: [
                                  BodockColors.primaryDeep,
                                  BodockColors.primary,
                                ],
                              )
                            : null,
                        color: selected ? null : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected
                              ? BodockColors.cyan.withValues(alpha: 0.7)
                              : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            tab.icon,
                            size: 18,
                            color: selected
                                ? Colors.white
                                : BodockColors.textSecondary,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              tab.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : BodockColors.textSecondary,
                                fontSize: compact ? 12 : 13.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        },
      ),
    );
  }

  Widget _buildLocalQuickRoots() {
    if (_quickRoots.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _quickRoots.map((root) {
        final active = _currentLocalPath == root.path;
        return ActionChip(
          onPressed: () =>
              _loadDirectory(root.path, source: _FileSource.local),
          avatar: Icon(
            root.icon,
            size: 16,
            color: active ? BodockColors.cyan : BodockColors.textSecondary,
          ),
          backgroundColor: active
              ? BodockColors.primary.withValues(alpha: 0.22)
              : BodockColors.surface,
          side: BorderSide(
            color: active ? BodockColors.cyan : BodockColors.border,
          ),
          label: Text(
            root.label,
            style: TextStyle(
              color: active ? BodockColors.cyan : BodockColors.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildUsbHeader() {
    if (_usbDrives.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: BodockColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BodockColors.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.usb_off_rounded, color: BodockColors.warning),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                '연결된 이동식 USB 드라이브가 감지되지 않았습니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: _loading ? null : () => _scanUsbDrives(),
              icon: const Icon(Icons.radar_rounded, size: 16),
              label: const Text('USB 스캔'),
            ),
          ],
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ..._usbDrives.map((drive) {
          final selected = _selectedUsb?.rootPath == drive.rootPath;
          return ChoiceChip(
            selected: selected,
            onSelected: (_) {
              setState(() => _selectedUsb = drive);
              _loadDirectory(drive.initialPath, source: _FileSource.usb);
            },
            avatar: Icon(
              drive.hasBoardestMeta
                  ? Icons.verified_rounded
                  : Icons.usb_rounded,
              size: 16,
              color: drive.hasBoardestMeta
                  ? BodockColors.cyan
                  : BodockColors.textSecondary,
            ),
            backgroundColor: BodockColors.surface,
            selectedColor: BodockColors.primary.withValues(alpha: 0.24),
            side: BorderSide(
              color: selected ? BodockColors.cyan : BodockColors.border,
            ),
            label: Text(
              drive.hasBoardestMeta
                  ? '${drive.label} (BoardestUSB)'
                  : drive.label,
              style: TextStyle(
                color: selected ? BodockColors.cyan : BodockColors.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          );
        }),
        if (_selectedUsb?.metaDescription != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: BodockColors.cyan.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: BodockColors.cyan.withValues(alpha: 0.4),
              ),
            ),
            child: Text(
              _selectedUsb!.metaDescription!,
              style: const TextStyle(
                color: BodockColors.cyan,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ActionChip(
          onPressed: _loading ? null : () => _scanUsbDrives(),
          avatar: const Icon(
            Icons.refresh_rounded,
            size: 15,
            color: BodockColors.cyan,
          ),
          backgroundColor: BodockColors.surface,
          side: const BorderSide(color: BodockColors.border),
          label: const Text(
            '다시 스캔',
            style: TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCloudHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: _cloudFolders.map((folder) {
            final selected = _selectedCloudFolder == folder;
            return ChoiceChip(
              selected: selected,
              onSelected: (_) => _loadCloudFolder(folder),
              avatar: Icon(
                Icons.cloud_queue_rounded,
                size: 16,
                color: selected ? BodockColors.cyan : BodockColors.textSecondary,
              ),
              backgroundColor: BodockColors.surface,
              selectedColor: BodockColors.primary.withValues(alpha: 0.24),
              side: BorderSide(
                color: selected ? BodockColors.cyan : BodockColors.border,
              ),
              label: Text(
                folder,
                style: TextStyle(
                  color:
                      selected ? BodockColors.cyan : BodockColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
            );
          }).toList(),
        ),
        if (_cloudStatusNote != null) ...[
          const SizedBox(height: 8),
          Text(
            _cloudStatusNote!,
            style: TextStyle(
              color: _cloudConnected
                  ? BodockColors.cyan
                  : BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBreadcrumbBar() {
    final activePath = _activePath();
    final crumbs = _buildBreadcrumbs(activePath);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        children: [
          Tooltip(
            message: '상위 폴더 (..)',
            child: IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _canGoUp() ? _goUp : null,
              icon: Icon(
                Icons.arrow_upward_rounded,
                size: 18,
                color: _canGoUp()
                    ? BodockColors.cyan
                    : BodockColors.textSecondary.withValues(alpha: 0.4),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: BodockColors.textSecondary,
                        ),
                      ),
                    InkWell(
                      onTap: () => _loadDirectory(
                        crumbs[i].fullPath,
                        source: _source,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          crumbs[i].label,
                          style: TextStyle(
                            color: i == crumbs.length - 1
                                ? BodockColors.cyan
                                : BodockColors.textSecondary,
                            fontSize: 12.5,
                            fontWeight: i == crumbs.length - 1
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPathAndSearchBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final searchBox = Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BodockColors.border),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.search_rounded,
                size: 18,
                color: BodockColors.cyan,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: const InputDecoration(
                    hintText: '현재 폴더 내 파일/폴더 검색...',
                    hintStyle: TextStyle(color: BodockColors.textSecondary),
                    isDense: true,
                    border: InputBorder.none,
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
              ),
              if (_searchQuery.isNotEmpty)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: BodockColors.textSecondary,
                  ),
                ),
            ],
          ),
        );

        final pathBox = Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BodockColors.border),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.folder_open_rounded,
                size: 18,
                color: BodockColors.indigo,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _pathInputCtrl,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: const InputDecoration(
                    hintText: '직접 경로 입력 (폴더 이동 또는 파일 바로 열기)...',
                    hintStyle: TextStyle(color: BodockColors.textSecondary),
                    isDense: true,
                    border: InputBorder.none,
                  ),
                  onSubmitted: (_) => _submitCustomPath(),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: _submitCustomPath,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 34),
                ),
                child: const Text(
                  '이동/열기',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        );

        if (wide) {
          return Row(
            children: [
              Expanded(flex: 5, child: searchBox),
              const SizedBox(width: 10),
              Expanded(flex: 6, child: pathBox),
            ],
          );
        }
        return Column(
          children: [
            searchBox,
            const SizedBox(height: 8),
            pathBox,
          ],
        );
      },
    );
  }

  Widget _buildCategoryFilterBar() {
    const filters = [
      (id: 'all', label: '전체'),
      (id: 'pdf', label: '문서/PDF'),
      (id: 'tbp', label: '교과서/TBP'),
      (id: 'ppt', label: '발표/PPT'),
      (id: 'hwp', label: '한글/HWP'),
      (id: 'image', label: '이미지'),
      (id: 'text', label: '텍스트'),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: filters.map((f) {
        final selected = _categoryFilter == f.id;
        return ChoiceChip(
          selected: selected,
          onSelected: (_) => setState(() => _categoryFilter = f.id),
          backgroundColor: BodockColors.surface,
          selectedColor: BodockColors.primary.withValues(alpha: 0.24),
          side: BorderSide(
            color: selected ? BodockColors.cyan : BodockColors.border,
          ),
          label: Text(
            f.label,
            style: TextStyle(
              color: selected ? BodockColors.cyan : BodockColors.textSecondary,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildBodyContent(List<_BrowserEntry> visibleEntries) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: CircularProgressIndicator(color: BodockColors.cyan),
        ),
      );
    }

    if (_source == _FileSource.cloud && !_cloudConnected) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: BodockColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: BodockColors.primary.withValues(alpha: 0.4),
          ),
        ),
        child: Column(
          children: [
            const BodockPluginLogo(moduleId: 'mod-cloud', size: 54),
            const SizedBox(height: 14),
            const Text(
              'CloudDock Google Drive가 연결되어 있지 않습니다',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: BodockColors.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _statusError ??
                  'CloudDock에서 Google 계정을 연결하면 bst-save, bst-pen, bst-textbookpro 파일을 바로 다운로드해 네이티브로 열 수 있습니다.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                await widget.manager.syscalls.openModule('mod-cloud', {
                  'source': 'mod-filesdock',
                });
              },
              style: FilledButton.styleFrom(
                backgroundColor: BodockColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
              ),
              icon: const Icon(Icons.cloud_sync_rounded, size: 18),
              label: const Text(
                'CloudDock 열어서 연결하기',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
    }

    if (_statusError != null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: BodockColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: BodockColors.danger.withValues(alpha: 0.5)),
        ),
        child: Text(
          _statusError!,
          style: const TextStyle(
            color: BodockColors.danger,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    if (visibleEntries.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: BodockColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: BodockColors.border),
        ),
        child: Text(
          _searchQuery.isNotEmpty
              ? '"$_searchQuery"와 일치하는 파일이나 폴더가 없습니다.'
              : '표시할 파일이나 폴더가 없습니다.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 13.5,
          ),
        ),
      );
    }

    return Column(
      children: visibleEntries.map(_buildEntryTile).toList(),
    );
  }

  bool _isPdfEntry(_BrowserEntry entry) {
    if (entry.isDirectory) return false;
    final lower = entry.name.toLowerCase();
    return lower.endsWith('.pdf') || entry.fileType == 'pdf';
  }

  bool _isHwpEntry(_BrowserEntry entry) {
    if (entry.isDirectory) return false;
    final lower = entry.name.toLowerCase();
    return lower.endsWith('.hwp') ||
        lower.endsWith('.hwpx') ||
        entry.fileType == 'hwp';
  }

  bool _isPptEntry(_BrowserEntry entry) {
    if (entry.isDirectory) return false;
    final lower = entry.name.toLowerCase();
    return lower.endsWith('.pptx') ||
        lower.endsWith('.ppt') ||
        entry.fileType == 'ppt';
  }

  Future<void> _refreshPdfQuickStates(List<_BrowserEntry> entries) async {
    final pdfEntries = entries.where(_isPdfEntry).toList();
    if (pdfEntries.isEmpty) return;

    final completedUpdates = <String, bool>{};
    final sidecarUpdates = <String, bool>{};
    for (final entry in pdfEntries) {
      try {
        completedUpdates[entry.path] =
            await BodockPdfAnnotatorService.isPdfCompleted(entry.path);
        if (entry.source != _FileSource.cloud) {
          sidecarUpdates[entry.path] = await File(
            BodockPdfAnnotatorService.sidecarPathFor(entry.path),
          ).exists();
        }
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _pdfCompletedMap.addAll(completedUpdates);
      _pdfHasPenSidecarMap.addAll(sidecarUpdates);
    });
  }

  Future<void> _togglePdfCompleted(_BrowserEntry entry) async {
    final current = _pdfCompletedMap[entry.path] ??
        await BodockPdfAnnotatorService.isPdfCompleted(entry.path);
    final next = !current;
    await BodockPdfAnnotatorService.setPdfCompleted(entry.path, next);
    if (!mounted) return;
    setState(() {
      _pdfCompletedMap[entry.path] = next;
    });
    _toast(
      next
          ? 'PDF 학습 완료로 표시했습니다: ${entry.name}'
          : 'PDF 완료 표시를 해제했습니다: ${entry.name}',
      next ? BodockColors.success : BodockColors.textSecondary,
    );
  }

  Future<void> _openPdfAnnotatorStatusDialog(_BrowserEntry entry) async {
    var isCompleted = _pdfCompletedMap[entry.path] ??
        await BodockPdfAnnotatorService.isPdfCompleted(entry.path);
    final isLocalOrUsb = entry.source != _FileSource.cloud;
    final sidecarPath = BodockPdfAnnotatorService.sidecarPathFor(entry.path);
    var sidecarExists = isLocalOrUsb && await File(sidecarPath).exists();
    var pageStrokes = sidecarExists
        ? await BodockPdfAnnotatorService.loadSidecar(entry.path)
        : <int, List<BodockPdfStroke>>{};

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final pageCount = pageStrokes.length;
            final strokeCount = pageStrokes.values
                .fold<int>(0, (sum, list) => sum + list.length);

            return AlertDialog(
              backgroundColor: BodockColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: BodockColors.cyan.withValues(alpha: 0.35),
                ),
              ),
              title: Row(
                children: [
                  const Icon(
                    Icons.draw_rounded,
                    color: BodockColors.cyan,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'PDF 필기 (.file.pen) 상태',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    entry.name,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isLocalOrUsb
                              ? (sidecarExists
                                  ? '필기 사이드카(.file.pen) 감지됨'
                                  : '필기 사이드카(.file.pen) 없음')
                              : '클라우드 파일은 로컬 다운로드 후 .file.pen 필기를 지원합니다.',
                          style: TextStyle(
                            color: sidecarExists
                                ? BodockColors.success
                                : BodockColors.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (isLocalOrUsb) ...[
                          const SizedBox(height: 4),
                          Text(
                            '필기 페이지: $pageCount쪽 · 총 획 수: $strokeCount개',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: BodockColors.success,
                    title: const Text(
                      'PDF 완료 상태',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      isCompleted ? '완료됨 (pdf_completed 저장됨)' : '미완료',
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    value: isCompleted,
                    onChanged: (val) async {
                      await BodockPdfAnnotatorService.setPdfCompleted(
                        entry.path,
                        val,
                      );
                      setDialogState(() => isCompleted = val);
                      if (mounted) {
                        setState(() => _pdfCompletedMap[entry.path] = val);
                      }
                    },
                  ),
                ],
              ),
              actions: [
                if (isLocalOrUsb && !sidecarExists)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await BodockPdfAnnotatorService.saveSidecar(
                          pdfPath: entry.path,
                          pageStrokes: const {},
                          currentPage: 1,
                        );
                        setDialogState(() {
                          sidecarExists = true;
                          pageStrokes = {};
                        });
                        if (mounted) {
                          setState(() {
                            _pdfHasPenSidecarMap[entry.path] = true;
                          });
                        }
                      } catch (e) {
                        if (mounted) {
                          _toast('.file.pen 생성 실패: $e', BodockColors.danger);
                        }
                      }
                    },
                    icon: const Icon(Icons.note_add_rounded, size: 16),
                    label: const Text('.file.pen 초기화'),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text(
                    '닫기',
                    style: TextStyle(color: BodockColors.textSecondary),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogCtx).pop();
                    _onEntryTap(entry);
                  },
                  child: const Text('PDF 열기'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _convertHwpEntryToPdf(_BrowserEntry entry) async {
    if (_convertingPaths.contains(entry.path)) return;
    setState(() => _convertingPaths.add(entry.path));
    try {
      String? localPath = entry.path;
      if (entry.source == _FileSource.cloud) {
        final id = entry.cloudId;
        if (id == null || id.isEmpty) {
          _toast('클라우드 파일 ID를 확인할 수 없습니다.', BodockColors.danger);
          return;
        }
        localPath = await _downloadDriveFileToTemp(
          id,
          entry.name,
          mimeType: entry.mimeType,
        );
        if (localPath == null) {
          _toast('CloudDock Drive 인증 토큰이 필요합니다.', BodockColors.warning);
          return;
        }
      }

      final outputDir = File(localPath).parent.path;
      final convertedPdfPath = await _docConverter.convertHwpToPdf(
        hwpPath: localPath,
        outputDir: outputDir,
      );

      if (!mounted) return;
      if (convertedPdfPath != null) {
        await BodockDocumentConverter.setHwpCompleted(localPath, true);
        _toast(
          'HWP→PDF 변환 완료: ${_baseName(convertedPdfPath)}',
          BodockColors.success,
        );
        if (entry.source == _FileSource.local) {
          await _loadDirectory(_currentLocalPath, source: _FileSource.local);
        } else if (entry.source == _FileSource.usb && _currentUsbPath.isNotEmpty) {
          await _loadDirectory(_currentUsbPath, source: _FileSource.usb);
        }
      } else {
        _toast(
          '오프라인 HWP→PDF 변환 실패 (Windows 한컴 HWP COM 또는 LibreOffice 필요)',
          BodockColors.warning,
        );
      }
    } catch (e) {
      if (mounted) {
        _toast('HWP→PDF 변환 오류: $e', BodockColors.danger);
      }
    } finally {
      if (mounted) {
        setState(() => _convertingPaths.remove(entry.path));
      }
    }
  }

  Future<void> _openPptControlDialog(_BrowserEntry entry) async {
    var slideState = await _pptBridge.getSlideShowState();
    var busy = false;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> refreshState() async {
              setDialogState(() => busy = true);
              final next = await _pptBridge.getSlideShowState();
              if (ctx.mounted) {
                setDialogState(() {
                  slideState = next;
                  busy = false;
                });
              }
            }

            Future<void> runStep(Future<bool> Function() action) async {
              setDialogState(() => busy = true);
              await action();
              final next = await _pptBridge.getSlideShowState();
              if (ctx.mounted) {
                setDialogState(() {
                  slideState = next;
                  busy = false;
                });
              }
            }

            return AlertDialog(
              backgroundColor: BodockColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: BodockColors.warning.withValues(alpha: 0.4),
                ),
              ),
              title: Row(
                children: [
                  const Icon(
                    Icons.slideshow_rounded,
                    color: BodockColors.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'PowerPoint 슬라이드 제어',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (busy)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: BodockColors.warning,
                      ),
                    ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    entry.name,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              slideState.isRunning
                                  ? Icons.play_circle_filled_rounded
                                  : Icons.pause_circle_outline_rounded,
                              size: 16,
                              color: slideState.isRunning
                                  ? BodockColors.success
                                  : BodockColors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              slideState.isRunning
                                  ? '슬라이드 쇼 진행 중'
                                  : (_pptBridge.isSupported
                                      ? '실행 중인 슬라이드 쇼 없음'
                                      : 'Windows COM 전용'),
                              style: TextStyle(
                                color: slideState.isRunning
                                    ? BodockColors.success
                                    : BodockColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        if (slideState.presentationName.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            '발표 파일: ${slideState.presentationName}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (slideState.isRunning) ...[
                          const SizedBox(height: 4),
                          Text(
                            '슬라이드: ${slideState.currentSlide} / ${slideState.totalSlides} · 애니메이션: ${slideState.animationClickIndex}/${slideState.animationClickCount}',
                            style: const TextStyle(
                              color: BodockColors.cyan,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                        if (slideState.error != null &&
                            slideState.error!.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            slideState.error!,
                            style: const TextStyle(
                              color: BodockColors.warning,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: !busy && slideState.isRunning
                              ? () => runStep(_pptBridge.previousSlide)
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                          label: const Text('이전'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: !busy && slideState.isRunning
                              ? () => runStep(_pptBridge.nextSlide)
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded, size: 18),
                          label: const Text('다음'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton.icon(
                  onPressed: busy ? null : refreshState,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('상태 새로고침'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text(
                    '닫기',
                    style: TextStyle(color: BodockColors.textSecondary),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogCtx).pop();
                    _onEntryTap(entry);
                  },
                  child: const Text('PPT 열기'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  List<Widget> _buildQuickActionButtons(_BrowserEntry entry) {
    if (_isPdfEntry(entry)) {
      final isCompleted = _pdfCompletedMap[entry.path] == true;
      final hasPen = _pdfHasPenSidecarMap[entry.path] == true;
      return [
        Tooltip(
          message: hasPen ? 'PDF 필기(.file.pen) 있음 · 상태 보기' : 'PDF 필기(.file.pen) 상태',
          child: FilledButton.tonalIcon(
            onPressed: () => _openPdfAnnotatorStatusDialog(entry),
            style: FilledButton.styleFrom(
              backgroundColor: (hasPen ? BodockColors.cyan : BodockColors.surface)
                  .withValues(alpha: hasPen ? 0.2 : 0.9),
              foregroundColor:
                  hasPen ? BodockColors.cyan : BodockColors.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.draw_rounded, size: 14),
            label: Text(
              hasPen ? '필기됨' : '필기',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: isCompleted ? 'PDF 완료 해제' : 'PDF 완료 표시',
          visualDensity: VisualDensity.compact,
          onPressed: () => _togglePdfCompleted(entry),
          icon: Icon(
            isCompleted
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 20,
            color: isCompleted ? BodockColors.success : BodockColors.textSecondary,
          ),
        ),
        const SizedBox(width: 4),
      ];
    }

    if (_isHwpEntry(entry)) {
      final isConverting = _convertingPaths.contains(entry.path);
      return [
        Tooltip(
          message: '오프라인 HWP→PDF 변환',
          child: FilledButton.tonalIcon(
            onPressed: isConverting ? null : () => _convertHwpEntryToPdf(entry),
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.cyan.withValues(alpha: 0.16),
              foregroundColor: BodockColors.cyan,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            icon: isConverting
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: BodockColors.cyan,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded, size: 14),
            label: Text(
              isConverting ? '변환 중' : 'PDF 변환',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(width: 6),
      ];
    }

    if (_isPptEntry(entry)) {
      return [
        Tooltip(
          message: 'Windows PowerPoint 슬라이드 제어 상태',
          child: FilledButton.tonalIcon(
            onPressed: () => _openPptControlDialog(entry),
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.warning.withValues(alpha: 0.16),
              foregroundColor: BodockColors.warning,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.slideshow_rounded, size: 14),
            label: const Text(
              '슬라이드 제어',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(width: 6),
      ];
    }

    return const [];
  }

  Widget _buildEntryTile(_BrowserEntry entry) {
    final style = _styleForEntry(entry);
    final metaParts = <String>[
      entry.subtitle ?? _labelForFileType(entry.fileType),
      if (!entry.isDirectory && entry.sizeBytes != null)
        _formatBytes(entry.sizeBytes),
      if (entry.modifiedAt != null) _formatDateTime(entry.modifiedAt),
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: ListTile(
        onTap: () => _onEntryTap(entry),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: style.color.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: style.color.withValues(alpha: 0.42)),
          ),
          child: Icon(style.icon, color: style.color, size: 22),
        ),
        title: Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          metaParts.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 12,
          ),
        ),
        trailing: entry.isDirectory
            ? const Icon(
                Icons.chevron_right_rounded,
                color: BodockColors.textSecondary,
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ..._buildQuickActionButtons(entry),
                  FilledButton.tonal(
                    onPressed: () => _onEntryTap(entry),
                    style: FilledButton.styleFrom(
                      backgroundColor: style.color.withValues(alpha: 0.16),
                      foregroundColor: style.color,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: Text(
                      style.actionLabel,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Native In-App Image Viewer (InteractiveViewer 0.5x ~ 6.0x + Zoom Reset + OS Open)
// ─────────────────────────────────────────────────────────────────────────────

class _BodockImageViewerPage extends StatefulWidget {
  const _BodockImageViewerPage({
    required this.filePath,
    required this.fileName,
  });

  final String filePath;
  final String fileName;

  @override
  State<_BodockImageViewerPage> createState() => _BodockImageViewerPageState();
}

class _BodockImageViewerPageState extends State<_BodockImageViewerPage> {
  final TransformationController _transformCtrl = TransformationController();

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  void _resetZoom() {
    _transformCtrl.value = Matrix4.identity();
  }

  Future<void> _openExternally() async {
    final ok = await _openWithOsNative(widget.filePath);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '기본 앱으로 열었습니다: ${widget.fileName}'
              : '기본 앱 실행을 지원하지 않는 플랫폼입니다.',
        ),
        backgroundColor: ok ? BodockColors.primary : BodockColors.warning,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: bodockThemeData(),
      child: Scaffold(
        backgroundColor: const Color(0xFF06080E),
        appBar: AppBar(
          backgroundColor: BodockColors.surface,
          foregroundColor: BodockColors.textPrimary,
          title: Text(
            widget.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          actions: [
            IconButton(
              tooltip: '확대/축소 초기화',
              onPressed: _resetZoom,
              icon: const Icon(
                Icons.center_focus_strong_rounded,
                color: BodockColors.cyan,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.tonalIcon(
                onPressed: _openExternally,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary.withValues(alpha: 0.2),
                  foregroundColor: BodockColors.cyan,
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text(
                  '기본 앱으로 열기',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
        body: InteractiveViewer(
          transformationController: _transformCtrl,
          minScale: 0.5,
          maxScale: 6.0,
          child: Center(
            child: Image.file(
              File(widget.filePath),
              fit: BoxFit.contain,
              errorBuilder: (_, error, _) => Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '이미지를 불러올 수 없습니다: $error',
                  style: const TextStyle(color: BodockColors.danger),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Native In-App Text / Code / Markdown Viewer (512KB cap + Copy + OS Open)
// ─────────────────────────────────────────────────────────────────────────────

class _BodockTextViewerPage extends StatelessWidget {
  const _BodockTextViewerPage({
    required this.filePath,
    required this.fileName,
    required this.content,
    required this.totalBytes,
    required this.truncated,
  });

  final String filePath;
  final String fileName;
  final String content;
  final int totalBytes;
  final bool truncated;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: bodockThemeData(),
      child: Scaffold(
        backgroundColor: BodockColors.background,
        appBar: AppBar(
          backgroundColor: BodockColors.surface,
          foregroundColor: BodockColors.textPrimary,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                _formatBytes(totalBytes),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: BodockColors.textSecondary,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '내용 복사',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: content));
                if (!context.mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('텍스트가 클립보드에 복사되었습니다.'),
                    backgroundColor: BodockColors.success,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              icon: const Icon(Icons.copy_rounded, color: BodockColors.cyan),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.tonalIcon(
                onPressed: () async {
                  final ok = await _openWithOsNative(filePath);
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? '기본 앱으로 열었습니다: $fileName'
                            : '기본 앱 실행을 지원하지 않는 플랫폼입니다.',
                      ),
                      backgroundColor:
                          ok ? BodockColors.primary : BodockColors.warning,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary.withValues(alpha: 0.2),
                  foregroundColor: BodockColors.cyan,
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text(
                  '기본 앱으로 열기',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (truncated)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: BodockColors.warning.withValues(alpha: 0.16),
                child: const Text(
                  '파일 크기가 512KB를 초과하여 앞부분 512KB만 표시합니다. 전체 내용을 보려면 "기본 앱으로 열기"를 누르세요.',
                  style: TextStyle(
                    color: BodockColors.warning,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: BodockColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: BodockColors.border),
                  ),
                  child: SelectableText(
                    content.isEmpty ? '(빈 파일)' : content,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Native TBP / .bsttbp / .htmlp Inspector & OS Browser Launcher (NEVER WebView)
// ─────────────────────────────────────────────────────────────────────────────

class _BodockTbpInspectorPage extends StatelessWidget {
  const _BodockTbpInspectorPage({required this.resolution});

  final _TbpResolution resolution;

  Future<void> _launchTarget(
    BuildContext context,
    String target,
    String successMessage,
  ) async {
    final ok = await _openWithOsNative(target);
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(ok ? successMessage : '기본 앱/브라우저를 실행할 수 없습니다.'),
        backgroundColor: ok ? BodockColors.primary : BodockColors.warning,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = resolution.normalizedUrl;

    return Theme(
      data: bodockThemeData(),
      child: Scaffold(
        backgroundColor: BodockColors.background,
        appBar: AppBar(
          backgroundColor: BodockColors.surface,
          foregroundColor: BodockColors.textPrimary,
          title: const Text(
            'TBP 교과서 인스펙터',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: BodockColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: BodockColors.primary.withValues(alpha: 0.45),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const BodockPluginLogo(moduleId: 'sys-tbp', size: 46),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                resolution.title,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  resolution.formatLabel,
                                  if (resolution.publisher != null &&
                                      resolution.publisher!.isNotEmpty)
                                    resolution.publisher!,
                                ].join(' · '),
                                style: const TextStyle(
                                  color: BodockColors.cyan,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (resolution.description != null &&
                        resolution.description!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        resolution.description!,
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                    if (resolution.pointerId != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.card,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: BodockColors.border),
                        ),
                        child: Text(
                          'Pointer ID (32-hex): ${resolution.pointerId}',
                          style: const TextStyle(
                            color: BodockColors.indigo,
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (url != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.card,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: BodockColors.border),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.link_rounded,
                              size: 18,
                              color: BodockColors.cyan,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SelectableText(
                                url,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 12.5,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'URL 복사',
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: url),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                  const SnackBar(
                                    content: Text('교재 URL이 복사되었습니다.'),
                                    backgroundColor: BodockColors.success,
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.copy_rounded,
                                size: 16,
                                color: BodockColors.cyan,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (url != null)
                          FilledButton.icon(
                            onPressed: () => _launchTarget(
                              context,
                              url,
                              '기본 브라우저로 교재를 열었습니다.',
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: BodockColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                            ),
                            icon: const Icon(Icons.public_rounded, size: 18),
                            label: const Text(
                              '기본 브라우저로 교재 열기',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        FilledButton.tonalIcon(
                          onPressed: () => _launchTarget(
                            context,
                            resolution.localPath,
                            '기본 앱으로 열었습니다: ${_baseName(resolution.localPath)}',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                BodockColors.cyan.withValues(alpha: 0.16),
                            foregroundColor: BodockColors.cyan,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text(
                            '기본 앱으로 파일 열기',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (resolution.hotspots.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  '포함된 핫스팟 (HOTspot / BBplus)',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                ...resolution.hotspots.map(
                  (h) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockColors.border),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.touch_app_rounded,
                        color: BodockColors.cyan,
                      ),
                      title: Text(
                        h.label,
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      subtitle: Text(
                        [h.kind, if (h.detail != null) h.detail!].join(' · '),
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      trailing: h.url != null
                          ? IconButton(
                              tooltip: '기본 브라우저로 열기',
                              onPressed: () => _launchTarget(
                                context,
                                h.url!,
                                '기본 브라우저로 핫스팟을 열었습니다.',
                              ),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                color: BodockColors.cyan,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
              ],
              if (resolution.attachments.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  '패키지 첨부 리소스',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                ...resolution.attachments.map(
                  (a) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockColors.border),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.attach_file_rounded,
                        color: BodockColors.indigo,
                      ),
                      title: Text(
                        a.label,
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      subtitle: Text(
                        [a.kind, if (a.detail != null) a.detail!].join(' · '),
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (resolution.rawPreview != null &&
                  resolution.rawPreview!.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  '메타데이터 원본 미리보기',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: BodockColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: BodockColors.border),
                  ),
                  child: SelectableText(
                    resolution.rawPreview!,
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
