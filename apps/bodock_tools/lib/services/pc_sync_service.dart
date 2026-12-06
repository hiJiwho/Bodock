import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Represents a synchronized file record in [PcSyncService].
class PcSyncRecord {
  const PcSyncRecord({
    required this.localPath,
    required this.fileName,
    required this.lastModifiedMs,
    required this.sizeBytes,
    this.driveFileId,
  });

  final String localPath;
  final String fileName;
  final int lastModifiedMs;
  final int sizeBytes;
  final String? driveFileId;

  Map<String, dynamic> toJson() => {
        'localPath': localPath,
        'fileName': fileName,
        'lastModifiedMs': lastModifiedMs,
        'sizeBytes': sizeBytes,
        if (driveFileId != null) 'driveFileId': driveFileId,
      };

  factory PcSyncRecord.fromJson(Map<String, dynamic> json) => PcSyncRecord(
        localPath: json['localPath']?.toString() ?? '',
        fileName: json['fileName']?.toString() ?? '',
        lastModifiedMs: (json['lastModifiedMs'] as num?)?.toInt() ?? 0,
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        driveFileId: json['driveFileId']?.toString(),
      );
}

/// Background PC folder auto-sync service for `bodock_tools` (`pc_sync_service` parity).
/// Monitors a teacher's local lesson folder and uploads changed `.pdf`, `.pptx`,
/// `.hwp`, `.hwpx`, `.tbp`, `.pen`, `.bstpen` files to Google Drive.
class PcSyncService extends ChangeNotifier {
  PcSyncService({
    BodockDriveWriteService? driveWriteService,
  }) : _driveWrite = driveWriteService ?? BodockDriveWriteService();

  static const String _prefFolderPath = 'bodock_pc_sync_folder_v1';
  static const String _prefEnabled = 'bodock_pc_sync_enabled_v1';
  static const String _prefIndex = 'bodock_pc_sync_index_v1';

  static const Set<String> syncableExtensions = {
    '.pdf',
    '.pptx',
    '.ppt',
    '.hwp',
    '.hwpx',
    '.tbp',
    '.pen',
    '.bstpen',
    '.bst',
    '.png',
    '.jpg',
    '.jpeg',
  };

  final BodockDriveWriteService _driveWrite;

  String _watchFolderPath = '';
  bool _enabled = false;
  bool _syncing = false;
  DateTime? _lastSyncAt;
  String _lastStatus = '대기 중';
  int _syncedCount = 0;
  final Map<String, PcSyncRecord> _index = {};
  Timer? _pollTimer;
  StreamSubscription<FileSystemEvent>? _fsWatchSub;

  String get watchFolderPath => _watchFolderPath;
  bool get enabled => _enabled;
  bool get syncing => _syncing;
  DateTime? get lastSyncAt => _lastSyncAt;
  String get lastStatus => _lastStatus;
  int get syncedCount => _syncedCount;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _watchFolderPath = prefs.getString(_prefFolderPath) ?? '';
      _enabled = prefs.getBool(_prefEnabled) ?? false;
      final rawIndex = prefs.getString(_prefIndex);
      if (rawIndex != null && rawIndex.isNotEmpty) {
        final decoded = jsonDecode(rawIndex);
        if (decoded is Map) {
          _index
            ..clear()
            ..addEntries(
              decoded.entries.where((e) => e.value is Map).map(
                    (e) => MapEntry(
                      e.key.toString(),
                      PcSyncRecord.fromJson(
                        Map<String, dynamic>.from(e.value as Map),
                      ),
                    ),
                  ),
            );
          _syncedCount = _index.length;
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> configure({
    required String folderPath,
    required bool enabled,
    String? accessToken,
    String? refreshToken,
  }) async {
    _watchFolderPath = folderPath.trim();
    _enabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefFolderPath, _watchFolderPath);
      await prefs.setBool(_prefEnabled, _enabled);
    } catch (_) {}

    if (_enabled && _watchFolderPath.isNotEmpty) {
      startWatching(accessToken: accessToken, refreshToken: refreshToken);
    } else {
      stopWatching();
    }
    notifyListeners();
  }

  void startWatching({
    String? accessToken,
    String? refreshToken,
    Duration pollInterval = const Duration(minutes: 2),
  }) {
    stopWatching();
    if (!_enabled || _watchFolderPath.isEmpty || kIsWeb) return;

    final dir = Directory(_watchFolderPath);
    if (dir.existsSync()) {
      try {
        _fsWatchSub = dir.watch(recursive: true).listen((event) {
          if (accessToken != null && accessToken.isNotEmpty) {
            unawaited(
              syncNow(accessToken: accessToken, refreshToken: refreshToken),
            );
          }
        });
      } catch (_) {}
    }

    _pollTimer = Timer.periodic(pollInterval, (_) {
      if (accessToken != null && accessToken.isNotEmpty) {
        unawaited(
          syncNow(accessToken: accessToken, refreshToken: refreshToken),
        );
      }
    });
  }

  void stopWatching() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _fsWatchSub?.cancel();
    _fsWatchSub = null;
  }

  static String targetDriveFolderFor(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.tbp')) return 'bst-textbookpro';
    if (lower.endsWith('.pen') || lower.endsWith('.bstpen')) return 'bst-pen';
    return 'bst-save';
  }

  static bool isSyncableFile(String path) {
    final lower = path.toLowerCase();
    return syncableExtensions.any(lower.endsWith);
  }

  /// Scans [_watchFolderPath] and uploads any new or modified syncable files.
  Future<int> syncNow({
    required String accessToken,
    String? refreshToken,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    if (_syncing || _watchFolderPath.isEmpty || accessToken.trim().isEmpty) {
      return 0;
    }
    final dir = Directory(_watchFolderPath);
    if (!await dir.exists()) {
      _lastStatus = '동기화 폴더를 찾을 수 없습니다.';
      notifyListeners();
      return 0;
    }

    _syncing = true;
    _lastStatus = '폴더 변경 사항 스캔 중...';
    notifyListeners();

    var uploaded = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        if (!isSyncableFile(entity.path)) continue;

        final stat = await entity.stat();
        final mtimeMs = stat.modified.millisecondsSinceEpoch;
        final existing = _index[entity.path];
        if (existing != null &&
            existing.lastModifiedMs == mtimeMs &&
            existing.sizeBytes == stat.size) {
          continue;
        }

        final fileName = entity.uri.pathSegments.last;
        final bytes = await entity.readAsBytes();
        final res = await _driveWrite.uploadFile(
          fileName: fileName,
          bytes: bytes,
          accessToken: accessToken,
          refreshToken: refreshToken,
          folderName: targetDriveFolderFor(fileName),
          existingFileId: existing?.driveFileId,
          onTokenRefreshed: onTokenRefreshed,
        );
        if (res.ok) {
          _index[entity.path] = PcSyncRecord(
            localPath: entity.path,
            fileName: fileName,
            lastModifiedMs: mtimeMs,
            sizeBytes: stat.size,
            driveFileId: res.fileId,
          );
          uploaded++;
        }
      }

      _syncedCount = _index.length;
      _lastSyncAt = DateTime.now();
      _lastStatus = uploaded > 0
          ? '$uploaded개 파일 Drive 동기화 완료'
          : '모든 파일이 최신 상태입니다.';
      await _persistIndex();
    } catch (e) {
      _lastStatus = '동기화 오류: $e';
    } finally {
      _syncing = false;
      notifyListeners();
    }
    return uploaded;
  }

  Future<void> _persistIndex() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = _index.map((k, v) => MapEntry(k, v.toJson()));
      await prefs.setString(_prefIndex, jsonEncode(map));
    } catch (_) {}
  }

  @override
  void dispose() {
    stopWatching();
    super.dispose();
  }
}
