import 'dart:async';
import 'dart:convert';
import '../services/bodock_tbp_link_service.dart';
import '../services/bodock_tbp_link_store.dart';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bodock_cloud_session_signal_stub.dart'
    if (dart.library.io) 'bodock_cloud_session_signal_io.dart';
import 'bodock_web_platform_stub.dart'
    if (dart.library.html) 'bodock_web_platform_web.dart';
import '../evc/bodock_ab_slot_store.dart';
import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_module_crypto.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../evc/bodock_root_bridge.dart';
import '../models/bodock_module.dart';
import '../models/bodock_native_modules.dart';
import '../standalone/bodock_bdm_package_reader.dart';
import '../services/bodock_classroom_identity_service.dart';
import '../services/bodock_class_task_sync.dart';
import '../services/bodock_url_policy.dart';
import '../services/bodock_external_browser_launcher.dart';
import '../services/bodock_connectivity_service.dart';
import '../services/bodock_error_sanitizer.dart';
import '../services/bodock_safe_prefs.dart';
import 'bodock_root_module_manifest.dart';
import 'bodock_domains.dart';
import 'bodock_rtdb_config.dart';
import '../theme/bodock_design_system.dart';
import '../syscalls/bodock_syscalls.dart';
import 'bodock_kernel_update_service.dart';
import '../services/boardest_migration_loader.dart';
import '../services/cp949_decoder.dart';
import '../services/document_tools_service.dart';
import '../services/drive_write_service.dart';
import '../models/bodock_message_ack.dart';
import '../standalone/bodock_host_api.dart';
import '../standalone/bodock_kernel_host_api.dart';
import '../standalone/bodock_standalone_host_api.dart';

/// Result of looking up a school in Boardest Control Firestore (`control_configs/{schoolId}`)
/// and resolving its NEIS & Comcigan identifiers.
class BodockSchoolLookupResult {
  const BodockSchoolLookupResult({
    required this.found,
    required this.schoolId,
    this.schoolName = '',
    this.comciganCode = 0,
    this.atptCode = '',
    this.sdSchulCode = '',
    this.schoolKind = '',
    this.officeName = '',
    this.timeSettings = const {},
    this.error,
  });

  final bool found;
  final String schoolId;
  final String schoolName;
  final int comciganCode;
  final String atptCode;
  final String sdSchulCode;
  final String schoolKind;
  final String officeName;
  final Map<String, dynamic> timeSettings;
  final String? error;

  Map<String, dynamic> toJson() => {
        'found': found,
        'schoolId': schoolId,
        'schoolName': schoolName,
        'comciganCode': comciganCode,
        'atptCode': atptCode,
        'sdSchulCode': sdSchulCode,
        'schoolKind': schoolKind,
        'officeName': officeName,
        'timeSettings': timeSettings,
        if (error != null) 'error': error,
      };
}

/// Result of Teacher Google OAuth via `https://boardest-teacher-oauth.web.app`.
class BodockTeacherAuthResult {
  const BodockTeacherAuthResult({
    required this.success,
    this.token = '',
    this.idToken = '',
    this.uid = '',
    this.email = '',
    this.teacherName = '',
    this.schoolId = '',
    this.schoolName = '',
    this.teacherId = '',
    this.schoolCode = '',
    this.grade,
    this.classNum,
    this.cafeteriaNum = '',
    this.roomId = '',
    this.schoolLookup,
    this.error,
  });

  final bool success;
  final String token;

  /// Firebase ID token of the teacher's real Google account (BDK-R61-01).
  /// Distinct from [token], which is the Google Drive OAuth access token.
  final String idToken;

  /// Firebase Auth uid of the teacher's real Google account (BDK-R61-01).
  final String uid;
  final String email;
  final String teacherName;
  final String schoolId;
  final String schoolName;
  final String teacherId;
  final String schoolCode;
  final int? grade;
  final int? classNum;
  final String cafeteriaNum;
  final String roomId;
  final BodockSchoolLookupResult? schoolLookup;
  final String? error;

  Map<String, dynamic> toJson() => {
        'success': success,
        'token': token,
        if (idToken.isNotEmpty) 'idToken': idToken,
        if (uid.isNotEmpty) 'uid': uid,
        'email': email,
        'teacherName': teacherName,
        'schoolId': schoolId,
        'schoolName': schoolName,
        if (teacherId.isNotEmpty) 'teacherId': teacherId,
        if (schoolCode.isNotEmpty) 'schoolCode': schoolCode,
        if (grade != null) 'grade': grade,
        if (classNum != null) 'classNum': classNum,
        if (cafeteriaNum.isNotEmpty) 'cafeteriaNum': cafeteriaNum,
        if (roomId.isNotEmpty) 'roomId': roomId,
        if (schoolLookup != null) 'schoolLookup': schoolLookup!.toJson(),
        if (error != null) 'error': error,
      };
}

/// Bodock Layer 0 Hot-Swap Module Manager.
/// Downloads, verifies (SHA-256), unpacks, and updates `.bodock` bundles
/// from both the Layer 1A system module registry (`https://bdo.web.app/sysmod/registry.json`)
/// and the public store registry (`https://bodock.web.app/store/registry.json`,
/// with fallback to `https://hijiwho.github.io/Bodock-store/registry.json`)
/// without reinstalling the Bodock binary.
/// Lightweight immutable alert pushed from Firebase RTDB to a classroom Bodock client
/// (e.g. meal call or teacher message).
class BodockClassroomAlert {
  const BodockClassroomAlert({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    this.from = '',
    required this.sentAtMs,
    this.urgent = false,
    this.docId = '',
    this.messageId,
  });

  final String id;
  final String type; // 'meal_call' | 'message'
  final String title;
  final String body;
  final String from;
  final int sentAtMs;
  final bool urgent;
  final String docId;
  final String? messageId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'body': body,
        'from': from,
        'sentAtMs': sentAtMs,
        'urgent': urgent,
        'docId': docId,
        if (messageId != null) 'messageId': messageId,
      };
}

/// Raised when a transactional module install fails AND the storage rollback
/// (web IndexedDB/localStorage restore/delete or native backup directory
/// restore/cleanup) also fails, leaving the module explicitly marked as
/// requiring recovery rather than silently reporting a clean rollback.
class BodockModuleRecoveryRequiredException extends StateError {
  final String moduleId;
  final Object cause;
  final Object? rollbackError;
  final String action;

  BodockModuleRecoveryRequiredException({
    required this.moduleId,
    required this.cause,
    required this.action,
    this.rollbackError,
  }) : super(
          'Module $moduleId rollback failed ($action); recovery required. '
          'cause=$cause${rollbackError != null ? ', rollbackError=$rollbackError' : ''}',
        );
}

class BodockModuleManager extends ChangeNotifier {
  static const String _savedTbpLinksPrefKey = 'bodock_saved_tbp_links_v1';
  final List<BodockTbpLink> _savedTbpLinks = <BodockTbpLink>[];
  int _tbpLinkIdSeq = 0;
  bool _tbpLinksLoaded = false;

  /// BDK-R60-07: concurrent `saveTbpLink` calls used to share the same
  /// millisecond id (`tbp_<ms>`), so one `deleteTbpLink`/`updateTbpLink` could
  /// hit several links. A monotonic sequence suffix keeps the `tbp_` prefix
  /// and guarantees uniqueness inside the process.
  String _nextTbpLinkId() {
    _tbpLinkIdSeq = (_tbpLinkIdSeq + 1) % 100000;
    final seq = _tbpLinkIdSeq.toString().padLeft(5, '0');
    return 'tbp_${DateTime.now().millisecondsSinceEpoch}_$seq';
  }
  Future<void>? _tbpLinksLoadFuture;
  String? _tbpLinksLoadError;
  String? _tbpLinksPersistError;
  BodockTbpLinkStore _tbpLinkStore = BodockTbpLinkStore();

  @visibleForTesting
  Future<SharedPreferences> Function()? tbpPrefsLoaderOverride;

  String? get tbpLinksLoadError => _tbpLinksLoadError;
  String? get tbpLinksPersistError => _tbpLinksPersistError;

  /// Overrides the dedicated TBP link store (used by tests or custom host paths).
  void configureTbpLinkStore(BodockTbpLinkStore store) {
    _tbpLinkStore = store;
    _tbpLinksLoaded = false;
    _tbpLinksLoadFuture = null;
    _tbpLinksLoadError = null;
    _tbpLinksPersistError = null;
    _savedTbpLinks.clear();
  }

  Future<SharedPreferences> _getTbpPrefs([SharedPreferences? existingPrefs]) {
    if (existingPrefs != null) {
      return Future<SharedPreferences>.value(existingPrefs);
    }
    final loader = tbpPrefsLoaderOverride;
    if (loader != null) return loader();
    return SharedPreferences.getInstance();
  }

  void _mergeRestoredTbpLinks(List<BodockTbpLink> restored) {
    if (restored.isEmpty) return;
    final existingIds = _savedTbpLinks.map((e) => e.id).toSet();
    for (final item in restored) {
      if (existingIds.add(item.id)) {
        _savedTbpLinks.add(item);
      }
    }
  }

  Future<void> _ensureTbpLinksLoaded(
    SharedPreferences? existingPrefs, {
    bool allowMigrationWrite = true,
  }) async {
    if (_tbpLinksLoaded) return;
    final inFlight = _tbpLinksLoadFuture;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final future = () async {
      try {
        if (tbpPrefsLoaderOverride == null && _tbpLinkStore.isFileBacked) {
          if (await _tbpLinkStore.hasStoredFile()) {
            final restored = await _tbpLinkStore.loadLinks();
            _mergeRestoredTbpLinks(restored);
          } else {
            // One-time migration from legacy SharedPreferences key into dedicated file.
            final prefs = await _getTbpPrefs(existingPrefs);
            final raw = prefs.getString(_savedTbpLinksPrefKey);
            if (raw != null && raw.isNotEmpty) {
              final restored = BodockTbpLink.decodeList(raw);
              _mergeRestoredTbpLinks(restored);
              if (allowMigrationWrite && _savedTbpLinks.isNotEmpty) {
                await _tbpLinkStore.saveAll(_savedTbpLinks);
              }
            }
          }
        } else {
          final prefs = await _getTbpPrefs(existingPrefs);
          final raw = prefs.getString(_savedTbpLinksPrefKey);
          if (raw != null && raw.isNotEmpty) {
            _mergeRestoredTbpLinks(BodockTbpLink.decodeList(raw));
          }
        }
        _tbpLinksLoadError = null;
        _tbpLinksLoaded = true;
      } catch (e) {
        _tbpLinksLoaded = false;
        _tbpLinksLoadError = e.toString();
      } finally {
        _tbpLinksLoadFuture = null;
      }
    }();
    _tbpLinksLoadFuture = future;
    await future;
  }

  /// Ensures existing TBP links are loaded (with 1 automatic retry) before any
  /// mutating operation (`saveTbpLink`, `updateTbpLink`, `deleteTbpLink`) so a
  /// transient load error on SharedPreferences platforms never overwrites or
  /// wipes previously saved links.
  Future<bool> _ensureTbpLinksLoadedForMutation() async {
    await _ensureTbpLinksLoaded(null);
    if (!_tbpLinksLoaded) {
      await _ensureTbpLinksLoaded(null);
    }
    return _tbpLinksLoaded;
  }

  Future<bool> _persistTbpLinks({
    BodockTbpLink? upserted,
    String? deletedId,
  }) async {
    try {
      if (tbpPrefsLoaderOverride == null && _tbpLinkStore.isFileBacked) {
        List<BodockTbpLink> merged;
        if (upserted != null) {
          merged = await _tbpLinkStore.upsertLink(upserted);
        } else if (deletedId != null) {
          merged = await _tbpLinkStore.deleteLink(deletedId);
        } else {
          await _tbpLinkStore.saveAll(_savedTbpLinks);
          merged = List<BodockTbpLink>.of(_savedTbpLinks);
        }
        _savedTbpLinks
          ..clear()
          ..addAll(merged);
        _tbpLinksPersistError = null;
        return true;
      }
      final prefs = await _getTbpPrefs();
      final ok = await prefs.setString(
        _savedTbpLinksPrefKey,
        BodockTbpLink.encodeList(_savedTbpLinks),
      );
      if (!ok) {
        _tbpLinksPersistError = 'SharedPreferences.setString returned false';
        return false;
      }
      _tbpLinksPersistError = null;
      return true;
    } catch (e) {
      _tbpLinksPersistError = e.toString();
      return false;
    }
  }

  /// Returns locally persisted TBP links as file-entry maps without
  /// triggering a `sys-drive` / `sys-cloud` IPC call.
  Future<List<Map<String, dynamic>>> loadSavedTbpLinkEntries() async {
    await _ensureTbpLinksLoaded(null);
    return _savedTbpLinks
        .map((e) => e.toFileEntry())
        .toList(growable: false);
  }
  BodockEvcRuntime? _evcRuntime;
  bool _ownsEvcRuntime = false;

  /// Optional live BoDockMod (`.sys.BDM` / `.flutter.BDM` / `.web.BDM`) EVC runtime.
  /// When attached, installed `.BDM` modules take priority over built-in fallbacks.
  BodockEvcRuntime? get evcRuntime => _evcRuntime;

  BodockHostApi? _hostApi;
  BodockHostApiDispatcher? _hostApiDispatcher;

  /// Unified [BodockHostApi] adapter exposing Bodock Host services
  /// (school, timetable, cloud, TBP, PDF) under the same contract as
  /// [BodockStandaloneHostApi].
  BodockHostApi get hostApi => _hostApi ??=
      isStandalone ? BodockStandaloneHostApi() : BodockKernelHostApi(this);

  void attachEvcRuntime(BodockEvcRuntime? runtime, {bool owned = false}) {
    _evcRuntime = runtime;
    _ownsEvcRuntime = owned && runtime != null;
    syscalls.attachEvcRuntime(runtime);
    if (runtime != null) {
      runtime.bridge.onOpenModuleApp ??= (moduleId, params) async {
        await syscalls.openModule(moduleId, params);
      };
    }
    notifyListeners();
  }

  /// Auto-creates and attaches a persistent [BodockAbSlotStore] +
  /// [BodockRootBridge] + [BodockEvcRuntime] on both Web (memory + IndexedDB)
  /// and native platforms.
  Future<BodockEvcRuntime?> _ensureEvcRuntimeAttached({
    bool readOnly = false,
  }) async {
    if (_disposed) return null;
    if (_evcRuntime != null) return _evcRuntime;
    try {
      final BodockAbSlotStore abStore;
      if (kIsWeb) {
        abStore = BodockAbSlotStore.web();
      } else {
        final root = await _modulesRootDir(createIfMissing: !readOnly);
        if (_disposed) return null;
        final abDir = Directory(
          '${root.path}${Platform.pathSeparator}ab_slots',
        );
        abStore = BodockAbSlotStore(abDir);
      }
      await abStore.init(createDirIfMissing: !readOnly);
      if (_disposed) return null;
      final bridge = BodockRootBridge(
        hostMode: hostMode,
        kernelVersion: kernelVersion,
        onOpenModuleApp: (moduleId, params) async {
          await syscalls.openModule(moduleId, params);
        },
        onFallbackIpc: (channel, payloadJson) async {
          return _handleEvcFallbackIpc(channel, payloadJson);
        },
      );
      await bridge.init();
      if (_disposed) {
        unawaited(bridge.dispose());
        return null;
      }
      final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
      if (_disposed) {
        runtime.dispose();
        unawaited(bridge.dispose());
        return null;
      }
      attachEvcRuntime(runtime, owned: true);
      return runtime;
    } catch (e) {
      debugPrint('[BodockModuleManager] Auto EVC runtime init skipped: $e');
      return null;
    }
  }

  /// Routes unregistered EVC `ipc.call` channels (e.g. `class-messaging.getMessages`,
  /// `neis.getMeal`, `school.getProfile`) to the kernel syscall services so
  /// first-party `.BDM` modules work seamlessly on both Web and native platforms.
  Future<String?> _handleEvcFallbackIpc(
    String channel,
    String payloadJson,
  ) async {
    Map<String, dynamic> params = const {};
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map) {
        params = Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('[BodockModuleManager] _handleEvcFallbackIpc payload decode error ($channel): $e');
    }

    final parts = channel.split('.');
    final service = parts.isNotEmpty ? parts.first.toLowerCase() : '';
    final method = parts.length > 1 ? parts.sublist(1).join('.') : channel;

    try {
      switch (service) {
        case 'neis':
          final res = await syscalls.ipcCall('sys-neis', method, params);
          return jsonEncode({'ok': true, 'data': res});
        case 'school':
          final res = await syscalls.ipcCall('sys-school', method, params);
          return jsonEncode({'ok': true, 'data': res});
        case 'auth':
          final res = await syscalls.ipcCall('sys-auth', method, params);
          return jsonEncode({'ok': true, 'data': res});
        case 'cloud-core':
          // BDK-R59-05: the canonical `cloud-core` channel exposes BOTH the
          // RTDB (13) and Drive (18) method sets. Drive methods must reach the
          // built-in `sys-drive` L0 handler instead of the `sys-rtdb` default
          // echo, and `listFiles` must surface `files` from the L0 map.
          if (_cloudDriveMethodNames.contains(method)) {
            final res = await syscalls.ipcCall('sys-drive', method, params);
            if (method == 'listFiles') {
              final files = res is List
                  ? res
                  : (res is Map && res['files'] is List
                      ? res['files'] as List
                      : const <dynamic>[]);
              return jsonEncode({'ok': true, 'files': files, 'data': res});
            }
            return jsonEncode({'ok': true, 'data': res});
          }
          final res = await syscalls.ipcCall('sys-rtdb', method, params);
          return jsonEncode({'ok': true, 'data': res});
        case 'class-messaging':
          if (method == 'sendMealCall') {
            final res = await syscalls.ipcCall('sys-rtdb', 'sendMealCall', params);
            return jsonEncode({'ok': true, 'data': res});
          }
          if (method == 'cancelMealCall') {
            final res = await syscalls.ipcCall('sys-rtdb', 'cancelMealCall', params);
            return jsonEncode({'ok': true, 'data': res});
          }
          if (method == 'sendMessage' || method == 'sendClassMessage') {
            final res = await syscalls.ipcCall('sys-rtdb', 'sendClassMessage', params);
            return jsonEncode({'ok': true, 'data': res});
          }
          // getMessages / setMessages: read or write classroom messages via sys-rtdb
          final rawSchool = params['schoolCode']?.toString().trim() ?? '';
          final school = (rawSchool.isNotEmpty
                  ? rawSchool
                  : (_schoolId.trim().isNotEmpty ? _schoolId.trim() : 'demo'))
              .toLowerCase();
          final classId = params['classId']?.toString().trim().isNotEmpty == true
              ? params['classId'].toString().trim()
              : '$_grade-$_classNo';
          final encodedSchool = Uri.encodeComponent(school);
          final encodedClass = Uri.encodeComponent(classId);
          if (method == 'setMessages') {
            final res = await syscalls.ipcCall('sys-rtdb', 'set', {
              'path': 'messages/$encodedSchool/$encodedClass/latest',
              'value': params['messages'] ?? params['value'] ?? const [],
            });
            return jsonEncode({'ok': true, 'data': res});
          }
          final raw = await syscalls.ipcCall('sys-rtdb', 'get', {
            'path': 'messages/$encodedSchool/$encodedClass/latest',
          });
          final List<dynamic> messages;
          if (raw is List) {
            messages = raw;
          } else if (raw is Map) {
            messages = raw.values.toList();
          } else {
            messages = const [];
          }
          return jsonEncode({'ok': true, 'messages': messages, 'items': messages});
        case 'scheduler':
          return jsonEncode({
            'ok': true,
            'slot': null,
            'period': 0,
            'now': DateTime.now().toIso8601String(),
          });
        case 'files-core':
          return jsonEncode({'ok': true, 'entries': const []});
        case 'timetable':
        case 'sys-timetable':
        case 'comcigan':
        case 'tbp-viewer':
        case 'sys-tbp':
        case 'tbp':
        case 'pdf-viewer':
        case 'sys-pdf':
        case 'pdf':
        case 'host':
          final dispatcher =
              _hostApiDispatcher ??= BodockHostApiDispatcher(hostApi);
          return await dispatcher.handleBridgeIpc(channel, payloadJson);
      }
    } catch (e) {
      // BDK-R59-04: an L0 handler exception is a failure, not an empty success.
      // Never return `ok:true` with raw exception text (`note`) — it can carry
      // request URLs/tokens. Use the same stable envelope as the host API
      // dispatcher and log only the sanitized error.
      debugPrint(
        '[BodockModuleManager] _handleEvcFallbackIpc failed ($channel): ${BodockErrorSanitizer.sanitize(e)}',
      );
      return jsonEncode({
        'ok': false,
        'hostMode': hostMode.id,
        'error': 'ipc_dispatch_failed',
        'message': '호스트 IPC 처리 중 오류가 발생했습니다.',
      });
    }
    return null;
  }

  /// BDK-R59-05: Drive (`sys-drive`) method names reachable through the
  /// canonical `cloud-core` EVC channel (the remaining methods belong to
  /// `sys-rtdb`).
  static const Set<String> _cloudDriveMethodNames = <String>{
    'ensureStandardFolders',
    'saveTbpLink',
    'saveTbpState',
    'loadTbpState',
    'updateTbpLink',
    'deleteTbpLink',
    'listSavedTbpLinks',
    'listFolder',
    'listFiles',
    'downloadFile',
    'refreshToken',
    'uploadFile',
    'uploadPen',
    'uploadTbp',
    'deleteFile',
    'deleteTbpCascade',
    'renameFile',
    'createMirroredFolder',
  };

  /// Returns true when [bytes] is an unencrypted ZIP-packaged `.web.BDM`
  /// (e.g. third-party Codock Studio modules).
  static bool isPlainZipWebBdmBytes(
    BodockModuleManifest manifest,
    Uint8List bytes,
  ) {
    return _hasZipMagic(bytes) &&
        (manifest.resolvedTier == BodockTier.third ||
            (manifest.format ?? '').toLowerCase().contains('web'));
  }

  /// R43 (R4-01): If an intermediary proxy/CDN ignored `Accept-Encoding: identity`
  /// and still returned raw gzip bytes (`0x1F 0x8B`), decompress safely up to
  /// [maxThirdPartyArchiveBytes] before magic-byte and HTML guards run.
  static Uint8List _maybeDecompressGzipBinaryPackage(
    http.Response resp, {
    int maxDecompressedBytes = maxThirdPartyArchiveBytes,
  }) {
    final raw = resp.bodyBytes;
    final encoding = (resp.headers['content-encoding'] ?? '').toLowerCase();
    if (!encoding.contains('gzip') ||
        raw.length < 2 ||
        raw[0] != 0x1F ||
        raw[1] != 0x8B) {
      return raw;
    }
    try {
      final builder = BytesBuilder(copy: false);
      var total = 0;
      final boundedSink = _BoundedGzipByteSink(
        maxBytes: maxDecompressedBytes,
        onChunk: (chunk) {
          total += chunk.length;
          if (total > maxDecompressedBytes) {
            throw FormatException(
              'gzip 압축 해제 크기($total바이트)가 허용 한도($maxDecompressedBytes바이트)를 초과했습니다.',
            );
          }
          builder.add(chunk);
        },
      );
      final inSink = gzip.decoder.startChunkedConversion(boundedSink);
      inSink.add(raw);
      inSink.close();
      return builder.takeBytes();
    } on FormatException {
      rethrow;
    } catch (e) {
      debugPrint('[BodockModuleManager] gzip binary decompression failed: $e');
      throw FormatException('손상되거나 잘린 gzip 바이너리 응답입니다: $e');
    }
  }

  static String? _resolveZipTextAsset(
    String rawRef,
    String htmlDir,
    Map<String, String> textAssets,
  ) {
    final trimmed = rawRef.trim();
    if (trimmed.isEmpty) return null;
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
      final hit = textAssets[key];
      if (hit != null) return hit;
    }
    return null;
  }

  /// Extracts `index.html` from a `.web.BDM` / `.zip` archive and inlines linked
  /// local CSS/JS assets (`./styles.css`, `./app.js`, `./assets/*`, root-relative,
  /// or subdirectory-relative paths) into a self-contained HTML document.
  static String? extractInlineHtmlFromWebBdmBytes(
    Uint8List bytes, {
    String targetEntry = 'index.html',
  }) {
    String? extractedHtml;
    var htmlDir = '';
    final targetNorm = targetEntry
        .trim()
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^(\./|/)+'), '')
        .toLowerCase();
    final effectiveTarget = targetNorm.isNotEmpty ? targetNorm : 'index.html';
    try {
      final zip = (() { preflightBdmZipCentralDirectory(bytes); return ZipDecoder().decodeBytes(bytes); })();
      final textAssets = <String, String>{};
      ArchiveFile? rootIndex;
      ArchiveFile? nestedIndex;
      String nestedIndexNorm = '';
      for (final f in zip) {
        if (!f.isFile) continue;
        final normName = f.name
            .replaceAll('\\', '/')
            .replaceFirst(RegExp(r'^(\./|/)+'), '');
        final lower = normName.toLowerCase();
        if (lower == effectiveTarget) {
          rootIndex = f;
        } else if (nestedIndex == null && lower.endsWith('/$effectiveTarget')) {
          nestedIndex = f;
          nestedIndexNorm = normName;
        } else if (lower.endsWith('.css') ||
            lower.endsWith('.js') ||
            lower.endsWith('.mjs')) {
          textAssets[normName] =
              utf8.decode(f.content as List<int>, allowMalformed: true);
        }
      }
      final chosenIndex = rootIndex ?? nestedIndex;
      if (chosenIndex != null) {
        extractedHtml =
            utf8.decode(chosenIndex.content as List<int>, allowMalformed: true);
        if (rootIndex == null && nestedIndexNorm.contains('/')) {
          htmlDir = nestedIndexNorm.substring(
            0,
            nestedIndexNorm.lastIndexOf('/') + 1,
          );
        }
      }
      if (extractedHtml != null && textAssets.isNotEmpty) {
        extractedHtml = extractedHtml.replaceAllMapped(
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
            );
            if (css == null) return tag;
            final safeCss = css.replaceAll(
              RegExp(r'</style', caseSensitive: false),
              '<\\/style',
            );
            return '<style>\n$safeCss\n</style>';
          },
        );
        extractedHtml = extractedHtml.replaceAllMapped(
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
      }
    } catch (_) {
      // BDK-R36-Z8: Never fall through to raw HTML/JSON parsing when input has ZIP magic.
      if (bytes.length >= 4 &&
          bytes[0] == 0x50 &&
          bytes[1] == 0x4b &&
          ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
              (bytes[2] == 0x05 && bytes[3] == 0x06) ||
              (bytes[2] == 0x07 && bytes[3] == 0x08))) {
        return null;
      }
      // Fall through to plain-JSON / raw-HTML check below for non-ZIP payloads.
    }
    if (extractedHtml == null) {
      final asText = utf8.decode(bytes, allowMalformed: true).trim();
      if (asText.startsWith('{')) {
        try {
          final decoded = jsonDecode(asText);
          if (decoded is Map) {
            final isWidgetTarget =
                targetEntry.toLowerCase() != 'index.html' &&
                targetEntry.toLowerCase().contains('widget');
            final candidate = isWidgetTarget
                ? (decoded['widgetHtml'] ?? decoded['html'])
                : decoded['html'];
            if (candidate != null && candidate.toString().trim().isNotEmpty) {
              extractedHtml = candidate.toString();
            }
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      } else if (asText.contains('<html') || asText.contains('<!DOCTYPE')) {
        extractedHtml = asText;
      }
    }
    return extractedHtml;
  }

  /// Builds the UTF-8 JSON runtime payload stored in the `web` tier A/B slot
  /// so [BodockModuleView] can execute plain-zip `.web.BDM` modules on all
  /// platforms (Windows/Android/Web).
  /// Extracts dedicated widget HTML (`widget.html` or custom `manifest.widget.entry`)
  /// from a `.web.BDM` archive when `manifest.hasWidget` is true and the entry
  /// is not `index.html`.
  static String? extractWidgetHtmlFromWebBdmBytes(
    BodockModuleManifest manifest,
    Uint8List bytes,
  ) {
    if (!manifest.hasWidget) return null;
    final rawWidgetEntry = manifest.widget?.entry?.trim() ?? '';
    final widgetTarget =
        rawWidgetEntry.isNotEmpty && rawWidgetEntry.endsWith('.html')
            ? rawWidgetEntry
            : 'widget.html';
    if (widgetTarget.toLowerCase() == 'index.html') return null;
    return extractInlineHtmlFromWebBdmBytes(
      bytes,
      targetEntry: widgetTarget,
    );
  }

  static bool isWebBdmArchiveUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim().toLowerCase() ?? '';
    if (trimmed.isEmpty) return false;
    final pathOnly = trimmed.split('?').first.split('#').first;
    return pathOnly.endsWith('.web.bdm') ||
        pathOnly.endsWith('.bdm') ||
        pathOnly.endsWith('.bodock');
  }

  static String _resolvedWebEntry(BodockModuleManifest manifest) {
    final raw = manifest.entry.trim();
    if (raw.isNotEmpty && raw.toLowerCase().endsWith('.html')) return raw;
    return 'index.html';
  }

  static Uint8List buildWebBdmRuntimePayloadBytes(
    BodockModuleManifest manifest,
    Uint8List bytes, {
    String? extractedHtml,
    String? extractedWidgetHtml,
  }) {
    final entryTarget = _resolvedWebEntry(manifest);
    final html = extractedHtml ??
        extractInlineHtmlFromWebBdmBytes(bytes, targetEntry: entryTarget);
    final rawWidgetEntry = manifest.widget?.entry?.trim() ?? '';
    final widgetHtml =
        extractedWidgetHtml ?? extractWidgetHtmlFromWebBdmBytes(manifest, bytes);
    String? runtimeUrl;
    final manifestUrl = manifest.url?.trim() ?? '';
    if (manifestUrl.isNotEmpty && !isWebBdmArchiveUrl(manifestUrl)) {
      runtimeUrl = manifestUrl;
    }
    // Also honor an explicit web app `url` inside a plain-JSON `.web.BDM`.
    if (runtimeUrl == null) {
      try {
        final asText = utf8.decode(bytes, allowMalformed: true).trim();
        if (asText.startsWith('{')) {
          final decoded = jsonDecode(asText);
          if (decoded is Map && decoded['url'] != null) {
            final candidate = decoded['url'].toString().trim();
            final parsedCandidate = Uri.tryParse(candidate);
            final validScheme = parsedCandidate != null &&
                (parsedCandidate.scheme == 'https' ||
                    parsedCandidate.scheme == 'http') &&
                parsedCandidate.host.isNotEmpty &&
                parsedCandidate.userInfo.isEmpty &&
                !candidate.contains('\x00');
            if (validScheme && !isWebBdmArchiveUrl(candidate)) {
              runtimeUrl = candidate;
            }
          }
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }
    final payload = <String, Object?>{
      'id': manifest.id,
      'version': manifest.version,
      'format': manifest.format ?? 'web.BDM',
      'title': manifest.name,
      if (runtimeUrl != null) 'url': runtimeUrl,
      if (rawWidgetEntry.isNotEmpty) 'widgetEntry': rawWidgetEntry,
      if (html != null && html.isNotEmpty) 'html': html,
      if (widgetHtml != null && widgetHtml.isNotEmpty) 'widgetHtml': widgetHtml,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  }

  bool _attemptedAutoInstallRequiredSysMods = false;
  Future<void>? _autoInstallRequiredSysModsInFlight;
  Future<void>? _ensureWebViewBdmInFlight;

  BodockModuleManifest? _findInstalledByCanonicalId(String canonicalId) {
    final direct = _installed[canonicalId];
    if (direct != null) return direct;
    for (final m in _installed.values) {
      if (BodockModuleIds.canonicalize(m.id) == canonicalId) {
        return m;
      }
    }
    return null;
  }

  /// BDK-R42-01: Unified Single Source of Truth (SSoT) for whether any module
  /// (system, first-party, second-party, or third-party) is genuinely runnable
  /// on the current host, verifying `ab_slots` and `localPath` on non-Web hosts
  /// rather than trusting `flutter.bodock_installed_modules_v1` metadata alone.
  bool isModuleRunnable(
    String moduleId, {
    BodockModuleManifest? manifest,
  }) {
    final canonical = BodockModuleIds.canonicalize(moduleId);
    if (isModuleNeedingRecovery(canonical)) {
      return false;
    }
    final installed = _findInstalledByCanonicalId(canonical);
    final effective = manifest ?? installed;

    if (effective?.isService == true ||
        BodockModuleIds.isSystemModule(canonical)) {
      return isSystemModuleRunnable(moduleId, manifest: effective);
    }

    // Native Flutter integrated Dock modules (clock, timetable, random, meal,
    // pendock, etc.) render natively in app mode on both Web and non-Web.
    if (bodockIsNativeIntegratedModule(canonical) ||
        bodockIsNativeIntegratedModule(moduleId)) {
      return installed != null;
    }

    if (installed == null) return false;

    final isBdm = effective?.isBdmPackage ?? false;
    if (!kIsWeb && isBdm) {
      if (_evcRuntime != null) {
        return _evcRuntime!.resolveInstalledModuleId(canonical) != null;
      }
      return false;
    }

    final localPath = installed.localPath;
    if (!kIsWeb && localPath != null && localPath.isNotEmpty) {
      try {
        if (!Directory(localPath).existsSync()) {
          return false;
        }
      } catch (e) {
        debugPrint('[BodockModuleManager] localPath check failed for $canonical: $e');
        return false;
      }
    }

    return true;
  }

  /// Single source of truth for whether a system module is truly runnable.
  /// On non-Web platforms, `.sys.BDM` modules (including `webview` / `second-layer`)
  /// require an enabled record in the EVC A/B slot store (`abStore`) and legacy
  /// ZIP system modules require an existing `localPath` directory, not merely a
  /// stale `_installed` metadata entry in `SharedPreferences`.
  bool isSystemModuleRunnable(
    String moduleId, {
    BodockModuleManifest? manifest,
  }) {
    final canonical = BodockModuleIds.canonicalize(moduleId);
    final installed = _findInstalledByCanonicalId(canonical);
    final effective = manifest ?? installed;
    final requiresAbSlot = !kIsWeb &&
        (canonical == 'webview' ||
            (effective?.isBdmPackage ?? false) ||
            (manifest?.isBdmPackage ?? false));
    if (requiresAbSlot && _evcRuntime != null) {
      return _evcRuntime!.resolveInstalledModuleId(canonical) != null;
    }
    if (installed == null) return false;
    final localPath = installed.localPath;
    if (!kIsWeb && localPath != null && localPath.isNotEmpty) {
      try {
        if (!Directory(localPath).existsSync()) {
          return false;
        }
      } catch (e) {
        debugPrint('[BodockModuleManager] sysmod localPath check failed for $canonical: $e');
        return false;
      }
    }
    return true;
  }

  /// BDK-R42-01: Audits `_installed` metadata against `abStore` slot files and
  /// `localPath` directories on disk. Returns module IDs whose backing artifacts
  /// are missing. When [pruneMissing] is true, removes stale non-native entries
  /// from `_installed` and persists the reconciled state.
  Future<List<String>>? _reconcileInFlight;

  Future<List<String>> reconcileInstalledStateWithDisk({
    bool pruneMissing = false,
  }) {
    final active = _reconcileInFlight;
    if (active != null && !pruneMissing) return active;
    final future = _runReconcileInstalledStateWithDisk(
      pruneMissing: pruneMissing,
    );
    _reconcileInFlight = future;
    future.whenComplete(() {
      if (identical(_reconcileInFlight, future)) {
        _reconcileInFlight = null;
      }
    });
    return future;
  }

  Future<List<String>> _runReconcileInstalledStateWithDisk({
    bool pruneMissing = false,
  }) async {
    if (kIsWeb) return const <String>[];
    final missingIds = <String>[];
    final entries = List<MapEntry<String, BodockModuleManifest>>.from(
      _installed.entries,
    );
    final checkedEntries = <String, BodockModuleManifest>{};
    for (final entry in entries) {
      final mod = entry.value;
      final canonical = BodockModuleIds.canonicalize(mod.id);
      if (_inFlightModuleOps.containsKey(canonical)) {
        continue;
      }
      if (bodockIsNativeIntegratedModule(canonical) && !mod.isService) {
        continue;
      }
      var missing = false;
      if (canonical == 'webview' || mod.isBdmPackage) {
        if (_evcRuntime != null) {
          final hasDiskSlot = await _evcRuntime!.hasRunnableSlotOnDisk(canonical);
          if (!hasDiskSlot) missing = true;
        }
      } else if (mod.localPath != null && mod.localPath!.isNotEmpty) {
        try {
          if (!Directory(mod.localPath!).existsSync()) {
            missing = true;
          }
        } catch (e) {
          debugPrint('[BodockModuleManager] reconcile localPath check failed for ${mod.id}: $e');
          missing = true;
        }
      }
      if (missing) {
        if (!_inFlightModuleOps.containsKey(canonical) &&
            identical(_installed[entry.key], entry.value)) {
          missingIds.add(entry.key);
          checkedEntries[entry.key] = entry.value;
        }
      }
    }
    if (pruneMissing && missingIds.isNotEmpty) {
      var prunedAny = false;
      for (final id in missingIds) {
        final canonical = BodockModuleIds.canonicalize(id);
        if (_inFlightModuleOps.containsKey(canonical)) continue;
        if (identical(_installed[id], checkedEntries[id])) {
          _installed.remove(id);
          prunedAny = true;
        }
      }
      if (prunedAny) {
        _installedModulesVersion++;
        await _persistInstalled();
        _safeNotifyListeners();
      }
    }
    return missingIds;
  }

  /// Ensures `.sys.BDM` system modules (starting with `webview.sys.BDM`) from
  /// the store registry are installed into EVC `abStore` on non-Web hosts when
  /// the legacy `sysmod/registry.json` only ships `.bodock` ZIP bundles.
  /// Deduplicated via `_ensureWebViewBdmInFlight` so concurrent OOBE and
  /// `BodockModuleView` calls never double-fetch the registry or double-install.
  Future<void> _ensureWebViewBdmFromStoreRegistry() {
    if (kIsWeb || _evcRuntime == null) return Future<void>.value();
    if (_ensureWebViewBdmInFlight != null) return _ensureWebViewBdmInFlight!;
    final future = _runEnsureWebViewBdmFromStoreRegistry();
    _ensureWebViewBdmInFlight = future;
    return future.whenComplete(() {
      if (identical(_ensureWebViewBdmInFlight, future)) {
        _ensureWebViewBdmInFlight = null;
      }
    });
  }

  Future<void> _runEnsureWebViewBdmFromStoreRegistry() async {
    if (kIsWeb || _evcRuntime == null) return;
    try {
      final storeReg = await fetchRegistry();
      final missingSysBdms = <BodockModuleManifest>[];
      for (final m in storeReg.modules) {
        if (!m.isService || !m.isBdmPackage || m.shouldSkipBootstrapDownload) {
          continue;
        }
        final canonical = BodockModuleIds.canonicalize(m.id);
        if (_evcRuntime!.resolveInstalledModuleId(canonical) == null) {
          missingSysBdms.add(m);
        }
      }
      if (missingSysBdms.isEmpty) return;
      // Install `webview` first so .tbp / WebDock delegation recovers immediately.
      missingSysBdms.sort((a, b) {
        final aWv = BodockModuleIds.canonicalize(a.id) == 'webview' ? 0 : 1;
        final bWv = BodockModuleIds.canonicalize(b.id) == 'webview' ? 0 : 1;
        return aWv.compareTo(bWv);
      });
      for (final sysBdm in missingSysBdms) {
        try {
          await installModule(sysBdm);
          _availableUpdates.remove(sysBdm.id);
        } catch (e) {
          debugPrint(
            '[BodockModuleManager] sys.BDM bootstrap failed for ${sysBdm.id}: $e',
          );
        }
      }
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] _ensureWebViewBdmFromStoreRegistry skipped: $e',
      );
    }
  }

  /// Non-Web helper: attempts [installRequiredSystemModules] at most once per
  /// manager instance when the `webview` (`second-layer`) host sysmod is missing.
  /// Errors are caught so callers can fall back safely to [BodockNativeWebView].
  Future<bool> ensureWebViewHostSystemModuleOnce() async {
    if (isStandalone) return false;
    if (kIsWeb) return false;
    // BDK-R36-16 / BDK-R37-01: Always register core Layer 1A system services (including
    // `timetable`) even on upgraded installs where `webview` is already present so Store
    // and Bento 8x6 TimetableDock stay consistent without overwriting existing installs.
    ensureCoreSystemServicesRegistered();
    if (_evcRuntime?.resolveInstalledModuleId('webview') != null) return true;
    if (_autoInstallRequiredSysModsInFlight != null) {
      await _autoInstallRequiredSysModsInFlight;
      return _evcRuntime?.resolveInstalledModuleId('webview') != null;
    }
    if (_attemptedAutoInstallRequiredSysMods) {
      return false;
    }
    _attemptedAutoInstallRequiredSysMods = true;
    final future = () async {
      try {
        await installRequiredSystemModules();
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] Auto installRequiredSystemModules failed: $e',
        );
      }
    }();
    _autoInstallRequiredSysModsInFlight = future;
    try {
      await future;
    } finally {
      _autoInstallRequiredSysModsInFlight = null;
    }
    return _evcRuntime?.resolveInstalledModuleId('webview') != null;
  }

  /// Ensures a `.BDM` package for [manifest] is staged in [evcRuntime]
  /// (checking Web cache first when on Web, then fetching from [packageUrl]).
  Future<bool> ensureBdmStagedForExecution(BodockModuleManifest manifest) async {
    final rt = _evcRuntime ?? await _ensureEvcRuntimeAttached();
    if (rt == null) return false;
    if (rt.resolveInstalledModuleId(manifest.id) != null) return true;

    Uint8List? bytes;
    if (kIsWeb) {
      final stored = await bodockWebLoadModulePackage(manifest.id);
      if (stored != null && stored.isNotEmpty) {
        try {
          final parsed = jsonDecode(stored);
          if (parsed is Map && parsed['base64'] is String) {
            bytes = Uint8List.fromList(base64Decode(parsed['base64'] as String));
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
    }

    if (bytes == null) {
      final bdmUrl = manifest.packageUrl;
      if (bdmUrl == null || bdmUrl.isEmpty) return false;
      final parsedUri = Uri.tryParse(bdmUrl);
      if (parsedUri == null) return false;
      final resp = await bodockHttpGet(
        parsedUri,
        headers: _binaryDownloadHeaders,
        timeout: const Duration(seconds: 20),
        client: _moduleHttpClientOverride,
        maxBytes: maxThirdPartyArchiveBytes,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          '모듈(${manifest.id}) .BDM 다운로드 실패 (HTTP ${resp.statusCode})',
          uri: parsedUri,
        );
      }
      bytes = _maybeDecompressGzipBinaryPackage(resp);
      if (bytes.isEmpty) {
        throw FormatException('모듈(${manifest.id}) 다운로드 응답이 비어 있습니다.');
      }
      final stageContentType =
          (resp.headers['content-type'] ?? '').toLowerCase();
      if (!_hasValidBinaryPackageMagic(bytes) &&
          (stageContentType.contains('text/html') ||
              _looksLikeHtmlBytes(bytes))) {
        throw FormatException(
          '모듈(${manifest.id}) 다운로드 응답이 HTML 페이지입니다 (${stageContentType.isEmpty ? 'content-type 없음' : stageContentType}).',
        );
      }
      final expectedSha = manifest.sha256?.trim();
      if (expectedSha != null && expectedSha.isNotEmpty) {
        if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha)) {
          throw StateError(
            '모듈(${manifest.id}) 무결성(SHA-256) 형식이 올바르지 않습니다.',
          );
        }
        final actualSha = BodockModuleCrypto.sha256Hex(bytes);
        if (actualSha.toLowerCase() != expectedSha.toLowerCase()) {
          throw StateError(
            '모듈(${manifest.id}) 무결성(SHA-256) 검증에 실패했습니다 (예상 $expectedSha, 실제 $actualSha).',
          );
        }
      }
      final extractedHtml =
          isPlainZipWebBdmBytes(manifest, bytes) || kIsWeb
              ? extractInlineHtmlFromWebBdmBytes(
                  bytes,
                  targetEntry: _resolvedWebEntry(manifest),
                )
              : null;
      if (kIsWeb) {
        final extractedWidgetHtml =
            extractWidgetHtmlFromWebBdmBytes(manifest, bytes);
        final widgetEntry = manifest.widget?.entry?.trim() ?? '';
        final savedWeb = await bodockWebSaveModulePackage(
          manifest.id,
          jsonEncode({
            'id': manifest.id,
            'version': manifest.version,
            'format': manifest.format,
            'savedAt': DateTime.now().millisecondsSinceEpoch,
            'base64': base64Encode(bytes),
            if (widgetEntry.isNotEmpty) 'widgetEntry': widgetEntry,
            if (extractedHtml != null) 'html': extractedHtml,
            if (extractedWidgetHtml != null && extractedWidgetHtml.isNotEmpty)
              'widgetHtml': extractedWidgetHtml,
          }),
        );
        if (!savedWeb) {
          throw StateError(
            '웹 저장소(IndexedDB/localStorage)에 모듈(${manifest.id})을 저장하지 못했습니다.',
          );
        }
      }
    } else {
      final expectedSha = manifest.sha256?.trim();
      if (expectedSha != null && expectedSha.isNotEmpty) {
        if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha)) {
          throw StateError(
            '모듈(${manifest.id}) 무결성(SHA-256) 형식이 올바르지 않습니다.',
          );
        }
        final actualSha = BodockModuleCrypto.sha256Hex(bytes);
        if (actualSha.toLowerCase() != expectedSha.toLowerCase()) {
          throw StateError(
            '모듈(${manifest.id}) 무결성(SHA-256) 검증에 실패했습니다 (예상 $expectedSha, 실제 $actualSha).',
          );
        }
      }
    }

    if (isPlainZipWebBdmBytes(manifest, bytes)) {
      final payloadBytes = buildWebBdmRuntimePayloadBytes(manifest, bytes);
      final payloadSha = BodockModuleCrypto.sha256Hex(payloadBytes);
      await rt.abStore.silentAbUpdate(
        moduleId: manifest.id,
        tier: BodockModKind.web.tier,
        version: manifest.version,
        encryptedBytes: payloadBytes,
        expectedSha256: payloadSha,
        masterKey: rt.masterKey,
        skipIfInUse: false,
      );
      return rt.resolveInstalledModuleId(manifest.id) != null;
    }

    if (bytes.length < BodockModuleCrypto.magic.length ||
        !BodockModuleCrypto.isEncryptedEnvelope(bytes)) {
      return false;
    }

    await rt.abStore.silentAbUpdate(
      moduleId: manifest.id,
      tier: manifest.resolvedTier.name,
      version: manifest.version,
      encryptedBytes: bytes,
      expectedSha256: manifest.sha256,
      masterKey: rt.masterKey,
      skipIfInUse: false,
    );
    return rt.resolveInstalledModuleId(manifest.id) != null;
  }
  /// Primary store registry served directly from `main` on GitHub Raw because
  /// `bodock.web.app` is hosted on manually deployed Firebase Hosting and can
  /// lag behind `main` commits. Fallback chain:
  /// 1) raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bodock/store/registry.json
  /// 2) bodock.web.app/store/registry.json
  /// 3) hijiwho.github.io/Bodock-store/registry.json
  static const String defaultStoreRegistryUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bodock/store/registry.json';
  static const String storeRepoRegistryUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/registry.json';
  static const String secondaryStoreRegistryUrl =
      BodockDomains.storeRegistryMirrorUrl;
  static const String fallbackStoreRegistryUrl =
      'https://hijiwho.github.io/Bodock-store/registry.json';
  static const String fallbackSysmodRegistryUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bdo/sysmod/registry.json';
  static const Duration registryFetchTimeout = Duration(seconds: 25);
  static const Duration registryRetryDelay = Duration(milliseconds: 800);

  final BodockHostMode hostMode;

  bool get isStandalone => hostMode == BodockHostMode.standalone;

  BodockModuleManager({
    this.registryUrl = defaultStoreRegistryUrl,
    String? fallbackRegistryUrl,
    this.sysmodRegistryUrl = BodockDomains.sysmodRegistryUrl,
    BodockSyscalls? syscalls,
    BodockDriveWriteService? driveWriteService,
    String? initialUserRole,
    this.hostMode = BodockHostMode.bodockHost,
  })  : fallbackRegistryUrl = fallbackRegistryUrl ??
            (registryUrl == defaultStoreRegistryUrl
                ? fallbackStoreRegistryUrl
                : null),
        syscalls = syscalls ?? BodockSyscalls(),
        _driveWriteService = driveWriteService ?? BodockDriveWriteService(),
        _defaultUserRole = _normalizeInitialRole(initialUserRole),
        _userRole = _normalizeInitialRole(initialUserRole) {
    if (!kIsWeb && HttpOverrides.current == null) {
      installBodockHttpOverrides();
    }
    _registerBuiltInBridgeServices();
    connectivity.addListener(_onConnectivityChanged);
    connectivity.addOnRecoveredListener(_onConnectivityRecovered);
  }

  static const String kBodockAppVersion = '0.9.8';
  static const String kernelVersion = '0.9.8';

  static const String _installedPrefKey = 'bodock_installed_modules_v1';
  static const String _uninstalledPrefKey = 'bodock_uninstalled_modules_v1';
  static const String _recoveryJournalPrefKey =
      'bodock_modules_needing_recovery_v1';
  final Set<String> _userUninstalledIds = <String>{};
  final Map<String, Map<String, dynamic>> _recoveryJournal =
      <String, Map<String, dynamic>>{};

  /// Canonical IDs of modules whose storage rollback failed and require
  /// explicit recovery (retry install, uninstall, or restart reconciliation).
  Set<String> get modulesNeedingRecovery =>
      Set<String>.unmodifiable(_recoveryJournal.keys);

  bool isModuleNeedingRecovery(String id) =>
      _recoveryJournal.containsKey(BodockModuleIds.canonicalize(id));

  Map<String, Map<String, dynamic>> get recoveryJournal =>
      Map<String, Map<String, dynamic>>.unmodifiable(
        _recoveryJournal.map(
          (k, v) => MapEntry(k, Map<String, dynamic>.unmodifiable(v)),
        ),
      );

  Future<bool> _persistRecoveryJournalChain = Future<bool>.value(true);

  Future<bool> _persistRecoveryJournal({bool strict = false}) {
    final encoded = _recoveryJournal.isEmpty ? null : jsonEncode(_recoveryJournal);
    final prev = _persistRecoveryJournalChain;
    final current = prev.catchError((_) => false).then((_) async {
      try {
        final override = persistRecoveryJournalOverride;
        if (override != null) {
          final ok = await override(_recoveryJournalPrefKey, encoded);
          if (!ok) {
            if (strict) {
              throw StateError('Failed to persist recovery journal');
            }
            return false;
          }
          return true;
        }
        final prefs = await BodockSafePrefsGuard.safeGetInstance();
        if (prefs == null) {
          if (strict) {
            throw StateError(
              'Preferences storage unavailable while persisting recovery journal',
            );
          }
          return false;
        }
        final ok = encoded == null
            ? await prefs.remove(_recoveryJournalPrefKey)
            : await prefs.setString(_recoveryJournalPrefKey, encoded);
        if (!ok) {
          if (strict) {
            throw StateError('Failed to persist recovery journal');
          }
          return false;
        }
        return true;
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] persist recovery journal failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
        if (strict) rethrow;
        return false;
      }
    });
    _persistRecoveryJournalChain = current.catchError((_) => false);
    return current;
  }

  /// Write-ahead durable intent recorded BEFORE mutating disk or web storage.
  /// Fails closed if preferences cannot durably persist the intent, preventing
  /// unrecoverable mutations when storage is unavailable.
  Future<void> _beginInstallIntent(
    String moduleId, {
    required String platform,
    required bool hadPriorInstall,
    String? priorVersion,
    required String candidateVersion,
    String? backupPath,
    String? targetPath,
  }) {
    return _runSerializedStateCommit(() async {
      final canonical = BodockModuleIds.canonicalize(moduleId);
      final prevEntry = _recoveryJournal[canonical] == null
          ? null
          : Map<String, dynamic>.from(_recoveryJournal[canonical]!);
      _recoveryJournal[canonical] = <String, dynamic>{
        'moduleId': moduleId,
        'canonicalId': canonical,
        'action': 'pending_install',
        'platform': platform,
        'hadPriorInstall': hadPriorInstall,
        if (priorVersion != null) 'priorVersion': priorVersion,
        'candidateVersion': candidateVersion,
        if (backupPath != null) 'backupPath': backupPath,
        if (targetPath != null) 'targetPath': targetPath,
        'recordedAt': DateTime.now().toUtc().toIso8601String(),
      };
      try {
        await _persistRecoveryJournal(strict: true);
      } on Object {
        if (prevEntry != null) {
          _recoveryJournal[canonical] = prevEntry;
        } else {
          _recoveryJournal.remove(canonical);
        }
        rethrow;
      }
    });
  }

  Future<bool> _recordModuleRecoveryRequired(
    String moduleId, {
    required String action,
    String? platform,
    bool? hadPriorInstall,
    String? priorVersion,
    String? candidateVersion,
    String? backupPath,
    String? targetPath,
    bool? candidatePresent,
    String? reason,
  }) async {
    final canonical = BodockModuleIds.canonicalize(moduleId);
    _recoveryJournal[canonical] = <String, dynamic>{
      'moduleId': moduleId,
      'canonicalId': canonical,
      'action': action,
      if (platform != null) 'platform': platform,
      if (hadPriorInstall != null) 'hadPriorInstall': hadPriorInstall,
      if (priorVersion != null) 'priorVersion': priorVersion,
      if (candidateVersion != null) 'candidateVersion': candidateVersion,
      if (backupPath != null) 'backupPath': backupPath,
      if (targetPath != null) 'targetPath': targetPath,
      if (candidatePresent != null) 'candidatePresent': candidatePresent,
      if (reason != null) 'reason': reason,
      'recordedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final persisted = await _persistRecoveryJournal(strict: false);
    notifyListeners();
    return persisted;
  }

  Future<bool> _clearModuleRecoveryRequired(
    String moduleId, {
    bool strict = false,
  }) async {
    final canonical = BodockModuleIds.canonicalize(moduleId);
    if (!_recoveryJournal.containsKey(canonical)) return true;
    final prevEntry = Map<String, dynamic>.from(_recoveryJournal[canonical]!);
    _recoveryJournal.remove(canonical);
    try {
      final ok = await _persistRecoveryJournal(strict: strict);
      if (!ok) {
        _recoveryJournal[canonical] = prevEntry;
        return false;
      }
      return true;
    } on Object {
      _recoveryJournal[canonical] = prevEntry;
      rethrow;
    }
  }
  static const String _favoriteModulesPrefKey = 'bodock_favorite_modules_v1';
  static const String _recentModulesPrefKey = 'bodock_recent_modules_v1';
  static const String _customIconsPrefKey = 'bodock_custom_icons_v1';
  static const String _oobeProfilePrefKey = 'bodock_oobe_profile_v1';

  /// S3-03: Parses legacy/mixed OOBE completion flags (`bool`, `1`, `'true'`).
  @visibleForTesting
  static bool? parseOobeCompletedFlag(dynamic raw) {
    if (raw == null) return null;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final norm = raw.trim().toLowerCase();
      if (norm == 'true' || norm == '1' || norm == 'yes') return true;
      if (norm == 'false' || norm == '0' || norm == 'no') return false;
    }
    return null;
  }

  static bool _resolveLegacyOobeFallback(SharedPreferences prefs) {
    for (final key in const <String>[
      'oobeCompleted',
      'bodock_oobe_completed',
      'oobe_completed',
    ]) {
      final parsed = parseOobeCompletedFlag(prefs.get(key));
      if (parsed == true) return true;
    }
    return false;
  }
  static const String _lowSpecModePrefKey = 'bodock_low_spec_mode_v1';
  static const String _sysSchoolProfileKvKey = 'sys_school_profile_v1';
  static const String _sysAuthSessionMirrorKey = 'sys_auth_session_v1';
  static const String _firestoreUsersBaseUrl =
      'https://firestore.googleapis.com/v1/projects/jiwhosboardest/databases/(default)/documents/users';
  static const List<String> _allTimeSettingsKeys = [
    'firstPeriodStart',
    'lessonDuration',
    'breakDuration',
    'lunchDuration',
    'lunchAfterPeriod',
    'periodStartTimes',
    'morningAssemblyStart',
    'morningAssemblyEnd',
    'morningAssemblyBeforeMinutes',
    'afternoonAssemblyStart',
    'afternoonAssemblyEnd',
    'afternoonAssemblyAfterMinutes',
    'afternoonAssemblyDuration',
  ];
  Future<void> _clearTimetableDiskCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheTodayTimetablePrefKey);
    } catch (e) {
      debugPrint('[BodockModuleManager] _clearTimetableDiskCache error: $e');
    }
  }

  static const String _cacheTodayTimetablePrefKey =
      'bodock_cache_today_timetable_v1';
  static const String _cacheTodayMealPrefKey = 'bodock_cache_today_meal_v1';
  static const String _cacheTomorrowMealPrefKey =
      'bodock_cache_tomorrow_meal_v1';

  static const String _firestoreControlConfigsBaseUrl =
      'https://firestore.googleapis.com/v1/projects/jiwhosboardest/databases/(default)/documents/control_configs';
  static const String _rtdbBaseUrl = kBodockDefaultRtdbBaseUrl;
  static const String _neisBaseUrl = 'https://open.neis.go.kr/hub';
  static const String _neisApiKey = '821179541cf54b6288d51741f30e1c90';
  static const String _comciganBaseUrl = BodockDomains.comciganProxyBaseUrl;
  static const Duration _defaultComciganTimeout = Duration(seconds: 8);

  http.Client? _comciganHttpClientOverride;
  http.Client? _moduleHttpClientOverride;
  Duration _comciganTimeout = _defaultComciganTimeout;

  static const Duration _defaultMealCacheTtl = Duration(hours: 6);
  DateTime Function()? _mealClockOverride;
  Duration _mealCacheTtl = _defaultMealCacheTtl;
  final List<String> _favoriteModuleIds = <String>[];
  final List<String> _recentModuleIds = <String>[];

  List<String> get favoriteModuleIds =>
      List<String>.unmodifiable(_favoriteModuleIds);

  List<String> get recentModuleIds =>
      List<String>.unmodifiable(_recentModuleIds);

  bool isFavoriteModule(String moduleId) {
    final norm = _normalizeCurationId(moduleId);
    return _favoriteModuleIds.contains(norm);
  }

  Future<void> toggleFavoriteModule(String moduleId) async {
    final norm = _normalizeCurationId(moduleId);
    if (norm.isEmpty) return;
    if (_favoriteModuleIds.contains(norm)) {
      _favoriteModuleIds.remove(norm);
    } else {
      _favoriteModuleIds.insert(0, norm);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_favoriteModulesPrefKey, _favoriteModuleIds);
    } catch (e) {
      debugPrint('[BodockModuleManager] Failed to persist favorite modules: $e');
    }
  }

  Future<void> recordRecentModule(String moduleId) async {
    final norm = _normalizeCurationId(moduleId);
    if (norm.isEmpty) return;
    _recentModuleIds.remove(norm);
    _recentModuleIds.insert(0, norm);
    if (_recentModuleIds.length > 12) {
      _recentModuleIds.removeRange(12, _recentModuleIds.length);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentModulesPrefKey, _recentModuleIds);
    } catch (e) {
      debugPrint('[BodockModuleManager] Failed to persist recent modules: $e');
    }
  }

  Future<void> _loadCurationPrefs(SharedPreferences prefs) async {
    final favs = prefs.getStringList(_favoriteModulesPrefKey);
    if (favs != null) {
      _favoriteModuleIds
        ..clear()
        ..addAll(favs.map(_normalizeCurationId).where((e) => e.isNotEmpty));
    }
    final recents = prefs.getStringList(_recentModulesPrefKey);
    if (recents != null) {
      _recentModuleIds
        ..clear()
        ..addAll(recents.map(_normalizeCurationId).where((e) => e.isNotEmpty));
    }
  }

  static String _normalizeCurationId(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll('_', '-')
        .replaceFirst(RegExp(r'^(mod-|sys-|first-|second-|third-)'), '');
  }

  final Map<String, Future<Map<String, dynamic>>> _inFlightMealFetches =
      <String, Future<Map<String, dynamic>>>{};
  final Map<String, Future<Map<String, dynamic>>> _inFlightMonthMealFetches =
      <String, Future<Map<String, dynamic>>>{};

  DateTime _nowUtc() => _mealClockOverride?.call() ?? DateTime.now();

  /// Test hook to inject a deterministic clock and/or cache TTL for meal &
  /// nutrition cache testing.
  @visibleForTesting
  void configureMealForTest({
    DateTime Function()? now,
    Duration? cacheTtl,
  }) {
    _mealClockOverride = now;
    _mealCacheTtl = cacheTtl ?? _defaultMealCacheTtl;
  }

  /// Test hook to inject a mock [http.Client] for `.BDM` module downloads.
  @visibleForTesting
  void configureModuleHttpClientForTest(http.Client? httpClient) {
    _moduleHttpClientOverride = httpClient;
  }

  /// Test hook to seed store registries and installed modules without network I/O.
  @visibleForTesting
  void seedStoreStateForTest({
    List<BodockModuleManifest>? registryModules,
    List<BodockModuleManifest>? sysmodRegistryModules,
    List<BodockModuleManifest>? installedModules,
  }) {
    if (registryModules != null) {
      _registry = BodockRegistry(
        portalUrl: '',
        cdnBaseUrl: '',
        presets: const {},
        modules: registryModules,
      );
    }
    if (sysmodRegistryModules != null) {
      _sysmodRegistry = BodockRegistry(
        portalUrl: '',
        cdnBaseUrl: '',
        presets: const {},
        modules: sysmodRegistryModules,
      );
    }
    if (installedModules != null) {
      _installed
        ..clear()
        ..addEntries(installedModules.map((m) => MapEntry(m.id, m)));
    }
    notifyListeners();
  }

  /// Test hook to inject a mock [http.Client] and strict timeout for Comcigan calls.
  @visibleForTesting
  void configureComciganForTest({
    http.Client? httpClient,
    Duration? timeout,
    Map<String, dynamic>? cachedTodayTimetable,
    Map<String, dynamic>? cachedTeacherTimetable,
  }) {
    _comciganHttpClientOverride = httpClient;
    _comciganTimeout = timeout ?? _defaultComciganTimeout;
    _comciganClient.configureForTest(
      httpClient: httpClient,
      timeout: _comciganTimeout,
    );
    if (cachedTodayTimetable != null) {
      _cachedTodayTimetable = cachedTodayTimetable;
    }
    if (cachedTeacherTimetable != null) {
      _cachedTeacherTimetable = cachedTeacherTimetable;
    }
  }

  /// Builds a standardized zero-crash fallback payload when Comcigan is unavailable.
  static Map<String, dynamic> buildComciganFallbackPayload({
    String warning = 'Comcigan upstream unavailable; using safe fallback.',
    Map<String, dynamic>? cachedFallback,
    Map<String, dynamic> extra = const {},
  }) {
    if (cachedFallback != null && cachedFallback.isNotEmpty) {
      return <String, dynamic>{
        ...cachedFallback,
        'ok': true,
        'fallback': true,
        'degraded': true,
        'source': 'comcigan-cache-fallback',
        'warning': warning,
        ...extra,
      };
    }
    return <String, dynamic>{
      'ok': true,
      'fallback': true,
      'degraded': true,
      'source': 'comcigan-fallback',
      'periods': const <Map<String, dynamic>>[],
      'timetable': const <dynamic>[],
      'days': List<List<Map<String, dynamic>>>.generate(
        5,
        (_) => const <Map<String, dynamic>>[],
      ),
      'warning': warning,
      ...extra,
    };
  }

  String _comciganProxyStatus = 'unknown';
  int? _comciganProxyLastHttpStatus;
  bool _comciganProxyDegradedWarned = false;

  /// Latest Comcigan proxy health status (`unknown`, `ok`, `http_404`, `non_json_http_<code>`, `http_<code>`).
  String get comciganProxyStatus => _comciganProxyStatus;

  /// Last HTTP status code returned by the Comcigan proxy, if any.
  int? get comciganProxyLastHttpStatus => _comciganProxyLastHttpStatus;

  /// True when the Comcigan proxy recently returned HTTP 404, non-2xx, or HTML/non-JSON.
  bool get isComciganProxyDegraded =>
      _comciganProxyStatus != 'unknown' && _comciganProxyStatus != 'ok';

  /// Returns `true` only when [resp] is HTTP 2xx with a JSON-compatible
  /// content-type (when present) and a body whose first non-whitespace
  /// character is `{` or `[`. Rejects HTML 404/error pages before `jsonDecode`.
  @visibleForTesting
  static bool isComciganJsonResponse(http.Response resp) {
    if (resp.statusCode < 200 || resp.statusCode >= 300) return false;
    final contentType =
        (resp.headers['content-type'] ?? resp.headers['Content-Type'] ?? '')
            .trim()
            .toLowerCase();
    if (contentType.isNotEmpty) {
      final isHtmlOrText = contentType.contains('text/html') ||
          contentType.contains('application/xhtml') ||
          contentType.contains('text/plain');
      if (isHtmlOrText && !contentType.contains('json')) {
        return false;
      }
    }
    final trimmed = resp.body.trimLeft();
    if (trimmed.isEmpty) return false;
    final first = trimmed.codeUnitAt(0);
    return first == 0x7B /* { */ || first == 0x5B /* [ */;
  }

  void _recordComciganProxyResponse(Uri uri, http.Response resp) {
    _comciganProxyLastHttpStatus = resp.statusCode;
    if (isComciganJsonResponse(resp)) {
      _comciganProxyStatus = 'ok';
      _comciganProxyDegradedWarned = false;
      return;
    }
    final trimmed = resp.body.trimLeft().toLowerCase();
    final looksHtml = trimmed.startsWith('<!doctype') ||
        trimmed.startsWith('<html') ||
        trimmed.startsWith('<');
    if (resp.statusCode == 404) {
      _comciganProxyStatus = 'http_404';
    } else if (looksHtml) {
      _comciganProxyStatus = 'non_json_http_${resp.statusCode}';
    } else {
      _comciganProxyStatus = 'http_${resp.statusCode}';
    }
    if (!_comciganProxyDegradedWarned) {
      _comciganProxyDegradedWarned = true;
      debugPrint(
        '[BodockModuleManager] Comcigan proxy degraded (${uri.path}): '
        'HTTP ${resp.statusCode}, nonJson=$looksHtml — falling back to NEIS timetable.',
      );
    }
  }

  Future<http.Response> _comciganHttpGet(Uri uri) async {
    final overrideClient = _comciganHttpClientOverride;
    final resp = overrideClient != null
        ? await overrideClient.get(uri).timeout(_comciganTimeout)
        : await bodockHttpGet(uri, timeout: _comciganTimeout);
    _recordComciganProxyResponse(uri, resp);
    return resp;
  }

  /// Testable entry point for direct Comcigan fetch with cache/empty fallback.
  @visibleForTesting
  Future<Map<String, dynamic>> fetchDirectComciganWithFallback({
    required int schoolCode,
    required int grade,
    required int classNo,
    int weekOffset = 0,
    Map<String, dynamic>? cachedFallback,
  }) {
    return _comciganClient.fetchTimetableSafe(
      schoolCode,
      grade: grade,
      classNo: classNo,
      weekOffset: weekOffset,
      cachedFallback: cachedFallback ?? _cachedTodayTimetable,
    );
  }

  /// Fetches timetable via `comcigan.753210.xyz/api/comcigan/by-neis`
  /// (NEIS office+school code -> region+school name -> Comcigan timetable).
  /// Never throws; falls back to cached timetable or structured empty payload (`fallback: true`).
  Future<Map<String, dynamic>?> fetchComciganByNeis({
    required String officeCode,
    required String schoolCode,
    required int grade,
    required int classNo,
    int offset = 0,
  }) async {
    try {
      final uri = Uri.parse(
        '$_comciganBaseUrl/api/comcigan/by-neis'
        '?office=${Uri.encodeQueryComponent(officeCode)}'
        '&neisCode=${Uri.encodeQueryComponent(schoolCode)}'
        '&grade=$grade&class=$classNo&offset=$offset',
      );
      final resp = await _comciganHttpGet(uri);
      if (isComciganJsonResponse(resp)) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['fallback'] == true && _cachedTodayTimetable != null) {
            return buildComciganFallbackPayload(
              warning: decoded['warning']?.toString() ?? 'Comcigan worker degraded; using cached timetable.',
              cachedFallback: _cachedTodayTimetable,
            );
          }
          return decoded;
        }
      }
      return buildComciganFallbackPayload(
        warning: resp.statusCode == 404
            ? '컴시간 서버 응답 없음(HTTP 404)'
            : 'Comcigan by-neis HTTP ${resp.statusCode} (non-JSON or error)',
        cachedFallback: _cachedTodayTimetable,
      );
    } on Object catch (e) {
      return buildComciganFallbackPayload(
        warning: 'Comcigan by-neis failed: $e',
        cachedFallback: _cachedTodayTimetable,
      );
    }
  }

  /// Fetches timetable via `comcigan.753210.xyz/api/comcigan/by-school`
  /// (region + schoolName -> single Comcigan match -> timetable).
  /// Never throws; falls back to cached timetable or structured empty payload (`fallback: true`).
  Future<Map<String, dynamic>?> fetchComciganBySchool({
    required String region,
    required String schoolName,
    required int grade,
    required int classNo,
    int offset = 0,
  }) async {
    try {
      final uri = Uri.parse(
        '$_comciganBaseUrl/api/comcigan/by-school'
        '?region=${Uri.encodeQueryComponent(region)}'
        '&school=${Uri.encodeQueryComponent(schoolName)}'
        '&grade=$grade&class=$classNo&offset=$offset',
      );
      final resp = await _comciganHttpGet(uri);
      if (isComciganJsonResponse(resp)) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['fallback'] == true && _cachedTodayTimetable != null) {
            return buildComciganFallbackPayload(
              warning: decoded['warning']?.toString() ?? 'Comcigan worker degraded; using cached timetable.',
              cachedFallback: _cachedTodayTimetable,
            );
          }
          return decoded;
        }
      }
      return buildComciganFallbackPayload(
        warning: resp.statusCode == 404
            ? '컴시간 서버 응답 없음(HTTP 404)'
            : 'Comcigan by-school HTTP ${resp.statusCode} (non-JSON or error)',
        cachedFallback: _cachedTodayTimetable,
      );
    } on Object catch (e) {
      return buildComciganFallbackPayload(
        warning: 'Comcigan by-school failed: $e',
        cachedFallback: _cachedTodayTimetable,
      );
    }
  }
  static const String _teacherOAuthBaseUrl = BodockDomains.loginPortalBaseUrl;
  static const String _driveApiBase = 'https://www.googleapis.com/drive/v3';

  static const List<String> validRoles = ['teacher', 'class'];
  static const List<String> activeRoles = ['teacher', 'class'];

  /// Resolves the default initial user role from [uri] (defaults to `Uri.base`
  /// on web) via [BodockDomains.resolveDefaultRoleForUri].
  /// Returns `'class'` on non-web platforms unless [isWeb] is explicitly `true`.
  static String resolveInitialRole({
    Uri? uri,
    bool isWeb = kIsWeb,
  }) {
    if (!isWeb) return 'class';
    final resolved = BodockDomains.resolveDefaultRoleForUri(
      uri ?? Uri.base,
      fallback: 'class',
    );
    return validRoles.contains(resolved) ? resolved : 'class';
  }

  static String _normalizeInitialRole(String? role) {
    if (role != null) {
      final normalized = role.trim().toLowerCase();
      if (validRoles.contains(normalized)) return normalized;
    }
    return resolveInitialRole();
  }
  static const Set<String> hiddenStudentModuleIds = {
    'mod-student',
    'mod-timetable-student',
  };

  /// Deprecated legacy module IDs hidden from drawers/store to prevent duplicates
  /// (e.g. `mod-board-tools` duplicated `PenDock` alongside `mod-pendock`).
  static const Set<String> hiddenLegacyModuleIds = {
    'mod-board-tools',
    // CloudDock 하나로 통합 노출 (DriveManager · FilesDock는 라우팅·설치 기록 유지)
    'drive-manager',
    'mod-drive-manager',
    'drive_manager',
    'mod_drive_manager',
    'drivemanager',
    'mod-drivemanager',
    'files',
    'mod-files',
    'filesdock',
    'mod-filesdock',
    // 미구현 플레이스홀더 모듈 (스토어 카탈로그에는 레지스트리 정식 퍼스트파티/세컨드파티 모두 노출)
    'pc-sync',
    'mod-pc-sync',
    'class-monitor',
    'mod-class-monitor',
    'dday',
    'mod-dday',
    'dictionary',
    'mod-dictionary',
    'poll',
    'mod-poll',
    'seat-chart',
    'mod-seat-chart',
    'scoreboard',
    'mod-scoreboard',
  };

  /// Baseline semantic version aligned with v2.0.0 store registry for Layer 1A
  /// bootstrap system modules so freshly-completed OOBE sessions do not show
  /// spurious "업데이트 가능" banners.
  static const String bootstrapSystemModuleVersion = '2.0.0';

  /// Mandatory Layer 1A System Modules downloaded automatically on first boot.
  static const List<String> requiredSystemModuleIds = [
    'sys-store',
    'sys-auth',
    'sys-rtdb',
    'sys-drive',
    'sys-neis',
    'sys-school',
    'sys-pdf',
    'second-layer',
    'timetable',
  ];

  /// Built-in Bodock first-party & system module catalog ensuring split modules
  /// (ClockDock, TimetableDock, EatDock, CloudDock, TaskDock, PenDock, RandomDock,
  /// FilesDock, TeacherDock, StudentDock, sys-hwp) are always registered.
  static const List<BodockModuleManifest> builtInCatalogModules = [
    BodockModuleManifest(
      id: 'mod-clock',
      name: 'ClockDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'classroom',
      description: '실시간 시계 · 교시 진행률 · 카운트다운 타이머 & 스톱워치',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'schedule',
      accentColor: '#3B82F6',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-timetable',
      name: 'TimetableDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'classroom',
      description: '컴시간 · 나이스 실시간 주간/오늘 시간표',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'view_week',
      accentColor: '#6366F1',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-meal',
      name: 'EatDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'classroom',
      description: '오늘·내일 NEIS 급식 식단, 칼로리, 알레르기 필터 & 급식 호출',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'restaurant',
      accentColor: '#F59E0B',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-cloud',
      name: 'CloudDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'cloud',
      description: 'Google Drive 연동, ${BodockDomains.cloudConnectPortalDisplay} QR 1초 페어링, Stegano OTP, 교과서 & 수업 자료',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'cloud_done',
      accentColor: '#2563EB',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-assessment',
      name: 'TaskDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'study',
      description: '수행평가 D-Day 보드 & 학급 알림장 실시간 동기화',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'task_alt',
      accentColor: '#EC4899',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-pendock',
      name: 'PenDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'tools',
      description: '전자칠판 판서 · 1·2·4분할 · 펜/도형/레이저 · 다중 슬롯 저장 · PNG/SVG 내보내기',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'draw',
      accentColor: '#10B981',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-randomdock',
      name: 'RandomDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'tools',
      description: '랜덤 발표자 뽑기 · 중복 방지 추첨 & 수업 주사위',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'casino',
      accentColor: '#A855F7',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-filesdock',
      name: 'FilesDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'files',
      description: 'PDF · TBP 교과서 · PPT 오버레이 · HWP 통합 문서 허브',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'folder_open',
      accentColor: '#0EA5E9',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-teacher',
      name: 'TeacherDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'portal',
      description: '교사 컨트롤 센터 & 학교 관리 도구(시정표·학교 ID·급식 호출)',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'school',
      accentColor: '#3B82F6',
      roles: ['teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-mealcall-teacher',
      name: 'MealCallDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'portal',
      description: '교사용 실시간 급식 호출 · RTDB EatDock 즉시 연동',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'campaign',
      accentColor: '#F97316',
      roles: ['teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-msgdock-teacher',
      name: 'MsgDock',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'portal',
      description: '교사용 교실 쪽지 · 긴급/일반 알림 실시간 전송 및 내역',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'mark_chat_unread',
      accentColor: '#3B82F6',
      roles: ['class', 'teacher'],
    ),
    BodockModuleManifest(
      id: 'mod-assessment-teacher',
      name: 'TaskDock · 교사',
      version: '0.7.3.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
      category: 'study',
      description: '교사용 수행평가 출제 · 학급 TaskDock RTDB 실시간 동기화',
      ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      icon: 'assignment_add',
      accentColor: '#EC4899',
      roles: ['teacher'],
    ),
    BodockModuleManifest(
      id: 'sys-hwp',
      name: '한글(HWP) 문서 뷰어',
      version: '2.0.0',
      layer: BodockLayer.sysmod,
      entry: 'logic.js',
      category: 'system',
      description: '한글(HWP / HWPX) 문서 뷰어 시스템 플러그인',
      icon: 'description',
      accentColor: '#0EA5E9',
      roles: ['class', 'teacher'],
    ),
  ];

  final String registryUrl;
  final String? fallbackRegistryUrl;
  final String sysmodRegistryUrl;
  final BodockSyscalls syscalls;
  final _DirectComciganClient _comciganClient = _DirectComciganClient();
  final BodockDriveWriteService _driveWriteService;
  Map<String, String> _textbookCovers = {};

  Map<String, String> get textbookCovers => Map.unmodifiable(_textbookCovers);

  String? getTextbookCoverForSubject(String subject) =>
      BodockTextbookCoverService.matchFromMap(_textbookCovers, subject);

  Future<void> bindTextbookCover(String subject, String pathOrUrl) async {
    await BodockTextbookCoverService.bindCover(
      subject: subject,
      coverPathOrUrl: pathOrUrl,
    );
    _textbookCovers = await BodockTextbookCoverService.loadAll();
    notifyListeners();
  }

  BodockRegistry? _registry;
  BodockRegistry? _sysmodRegistry;
  final Map<String, BodockModuleManifest> _installed = {};
  final Map<String, BodockModuleManifest> _availableUpdates = {};
  final Map<String, String> _customIconPaths = {};
  bool _bootstrapped = false;
  bool _pptOverlayActive = false;
  String _pptOverlayTarget = 'ppt';

  // Persisted Boardest-style OOBE / school & teacher profile state
  final String _defaultUserRole;
  String _userRole;
  String _schoolId = '';
  String _schoolName = '';
  int _comciganCode = 0;
  String _atptCode = '';
  String _sdSchulCode = '';
  String _schoolKind = '';
  Map<String, dynamic> _timeSettings = {};
  bool _bootRefreshTriggered = false;
  int _grade = 1;
  int _classNo = 1;
  String _teacherDriveToken = '';
  String _teacherEmail = '';
  String _teacherName = '';
  bool _dedicatedRoom = false;
  String _roomId = '';
  String _cafeteriaNum = '1';
  String _teacherId = '';
  String _schoolCode = '';
  bool _oobeCompleted = false;

  // BDK-R61-01 (G1 B-1): real-account Firebase credentials from the teacher
  // Google login portal. Kept separate from _teacherDriveToken (Drive OAuth).
  String _teacherAuthIdToken = '';
  String _teacherAuthUid = '';

  /// BDK-R61-01: lets tests intercept the external-browser launch and drive
  /// the real loopback OAuth callback server.
  @visibleForTesting
  Future<bool> Function(String url)? teacherOAuthBrowserLauncherOverride;

  static const String _passkeyProofSalt = 'bst_passkey_v2_hmac_guard';
  static const List<String> _cloudStandardFolders = [
    'bst-save',
    'bst-pen',
    'bst-textbookpro',
  ];

  @visibleForTesting
  DateTime Function()? nowOverride;

  DateTime _currentNow() => (nowOverride ?? DateTime.now)();

  // Cached live school widget payloads (persisted in memory + SharedPreferences)
  Map<String, dynamic>? _cachedTodayTimetable;
  Map<String, dynamic>? _cachedTodayMeal;
  Map<String, dynamic>? _cachedTomorrowMeal;
  Map<String, dynamic>? _cachedTeacherTimetable;

  // Shared reactive CloudDock state & background RTDB polling
  bool _cloudConnected = false;
  bool _cloudCreatingQr = false;
  int _cloudQrRequestGen = 0;
  bool _cloudLoadingFiles = false;
  bool _cloudUsingLiveDrive = false;
  String? _cloudTeacherName;
  String? _cloudTeacherEmail;
  String? _cloudId;
  String? _cloudDriveToken;
  String? _cloudRefreshToken;
  String? _cloudFolderId;
  String? _cloudQrUrl;
  String? _cloudSessionId;
  String _cloudQrStatusText = 'QR 1초 페어링 세션 준비 중...';
  String? _cloudOtp;
  String? _cloudOtpSessionKey;
  String? _cloudOtpWaitingOwnerUid;
  String? _cloudOtpSyncInFlightKey;
  String _cloudSelectedFolder = 'bst-save';
  final Map<String, List<Map<String, dynamic>>> _cloudDriveFiles = {};
  Timer? _cloudQrPollTimer;
  DateTime? _cloudQrStartedAt;
  bool _isCloudPolling = false;

  // Classroom RTDB real-time alert listener state
  BodockClassroomAlert? _activeClassroomAlert;
  final List<BodockClassroomAlert> _classroomAlertHistory = [];
  Timer? _classroomAlertTimer;
  http.Client? _classroomAlertHttpClientOverride;
  http.Client? _ownedClassroomSseClient;
  StreamSubscription<BodockRtdbSseEvent>? _classroomSseSubscription;
  Timer? _classroomSseReconnectTimer;
  int _classroomSseGeneration = 0;
  static const int _maxPendingRtdbWrites = 100;
  static const int _maxPendingRtdbAttempts = 5;
  static const int _maxSseReconnectRetries = 10;

  String? _classroomAuthIdToken;
  BodockClassroomAuthSession? _classroomAuthSession;
  String? _classroomAuthIdentityKey;
  Future<String?>? _classroomAuthInFlight;
  int _classroomAuthGeneration = 0;
  String? _classroomAuthErrorCode;
  bool _lastRefreshTransientNetworkError = false;
  bool _classroomAuthNeedsRelogin = false;
  bool _rootBootstrapExecuted = false;
  DateTime? _lastClassroomCheckInAt;
  final Map<String, Map<String, dynamic>> _pendingRtdbWrites = {};
  bool _flushingPendingRtdbWrites = false;
  final Set<int> _seenLatestMessageSlots = {};
  int _installedModulesVersion = 0;
  int _classTasksSseRetryCount = 0;
  int _classroomSseRetryCount = 0;
  bool _classroomAlertDesired = false;
  final Map<String, Future<void>> _inFlightModuleOps = {};
  Future<void>? _persistInstalledChain;

  String? get classroomAuthIdToken => _classroomAuthIdToken;
  BodockClassroomAuthSession? get classroomAuthSession => _classroomAuthSession;
  String? get classroomAuthErrorCode => _classroomAuthErrorCode;
  bool get classroomAuthNeedsRelogin => _classroomAuthNeedsRelogin;
  bool get rootBootstrapExecuted => _rootBootstrapExecuted;
  int get pendingRtdbWriteCount => _pendingRtdbWrites.length;
  int get installedModulesVersion => _installedModulesVersion;

  void _enqueuePendingRtdbWrite(String path, String method, dynamic value) {
    if (path.isEmpty) return;
    // Remove first so re-insertion preserves causal tail order in LinkedHashMap.
    _pendingRtdbWrites.remove(path);
    while (_pendingRtdbWrites.length >= _maxPendingRtdbWrites) {
      _pendingRtdbWrites.remove(_pendingRtdbWrites.keys.first);
    }
    _pendingRtdbWrites[path] = {
      'method': method,
      'value': value,
      'attempts': 0,
      'queuedAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  Future<T> _runSerializedModuleOp<T>(
    String moduleId,
    Future<T> Function() action,
  ) async {
    final key = BodockModuleIds.canonicalize(moduleId);
    final prev = _inFlightModuleOps[key];
    final completer = Completer<void>();
    _inFlightModuleOps[key] = completer.future;
    if (prev != null) {
      try {
        await prev;
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }
    try {
      return await action();
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_inFlightModuleOps[key], completer.future)) {
        _inFlightModuleOps.remove(key);
      }
    }
  }

  Future<void>? _inFlightStateCommit;

  /// Serializes shared metadata commit/persist/rollback critical sections
  /// (`_installed`, `_availableUpdates`, `_userUninstalledIds`) across
  /// concurrent module workers. Lock hierarchy is strictly:
  ///   `_runSerializedModuleOp(moduleId)` -> `_runSerializedStateCommit()`
  /// so this inner mutex must never invoke `_runSerializedModuleOp` or nest.
  Future<T> _runSerializedStateCommit<T>(Future<T> Function() action) async {
    final prev = _inFlightStateCommit;
    final completer = Completer<void>();
    _inFlightStateCommit = completer.future;
    if (prev != null) {
      onStateCommitQueuedForTest?.call();
      try {
        await prev;
      } catch (err) {
        debugPrint('[BodockModuleManager] state commit wait suppressed: $err');
      }
    }
    try {
      return await action();
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_inFlightStateCommit, completer.future)) {
        _inFlightStateCommit = null;
      }
    }
  }

  /// BDK-R59-03: resolves an explicit RTDB `idToken` from IPC params.
  ///
  /// Accepts the first non-empty String among `idToken` and `auth`. An
  /// empty-string `idToken` no longer masks a valid `auth` token, and
  /// non-String values (e.g. a Map) are ignored instead of being stringified
  /// into the `?auth=` query parameter.
  static String? _explicitAuthToken(Map<String, dynamic> params) {
    for (final key in const <String>['idToken', 'auth']) {
      final raw = params[key];
      if (raw is String) {
        final trimmed = raw.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return null;
  }

  /// BDK-R61-01 (G1 B-1): normalizes a teacher Firebase credential field.
  /// Only a non-empty trimmed String is accepted; empty/whitespace strings and
  /// non-String values (Map/num/List/bool) are rejected as `''` instead of
  /// being stringified into the stored auth session.
  static String _cleanTeacherAuthCredential(dynamic raw) {
    if (raw is! String) return '';
    final trimmed = raw.trim();
    return trimmed.isEmpty ? '' : trimmed;
  }

  /// BDK-R61-01: extracts `idToken` and `uid` from a teacher OAuth
  /// callback/popup payload without touching the Drive OAuth `token`.
  static ({String idToken, String uid}) _parseTeacherAuthCredentials(
    Map<String, dynamic> payload,
  ) {
    return (
      idToken: _cleanTeacherAuthCredential(payload['idToken']),
      uid: _cleanTeacherAuthCredential(payload['uid']),
    );
  }

  /// Exposed for unit tests (BDK-R61-01): same normalization as callback paths.
  @visibleForTesting
  static ({String idToken, String uid}) parseTeacherAuthCredentialsForTest(
    Map<String, dynamic> payload,
  ) =>
      _parseTeacherAuthCredentials(payload);

  void setClassroomAuthIdToken(
    String? idToken, {
    BodockClassroomAuthSession? session,
  }) {
    final cleaned = idToken?.trim();
    final nextToken = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    final tokenChanged = nextToken != _classroomAuthIdToken;
    _classroomAuthIdToken = nextToken;
    if (nextToken == null) {
      _classroomAuthSession = null;
      _classroomAuthIdentityKey = null;
    } else {
      if (session != null) {
        _classroomAuthSession = session;
        final cleanSchool = _schoolId.trim().toLowerCase();
        if (cleanSchool.isNotEmpty) {
          _classroomAuthIdentityKey = '$cleanSchool|$_grade|$_classNo';
        }
      }
      _sysRtdbAuthBlocked = false;
      _rtdbAuthErrorLogged = false;
      _classroomAuthErrorCode = null;
      _classroomAuthNeedsRelogin = false;
      _rtdbUnauthorizedPaths.clear();
      if (tokenChanged && !_disposed) {
        if (_classroomAlertTimer != null) {
          startClassroomAlertSse();
        } else if (_classroomAlertDesired && _userRole == 'class') {
          startClassroomAlertPolling();
        }
        if (_classTasksPollTimer != null) {
          startClassTasksSse();
        }
        if (_pendingRtdbWrites.isNotEmpty) {
          unawaited(flushPendingRtdbWrites());
        }
      }
    }
  }

  /// Ensures a fresh Firebase Auth ID token is available in
  /// [_classroomAuthIdToken] for the current `(schoolId, grade, classNo)`
  /// identity. Automatically exchanges `refreshToken` when expiring soon or
  /// when [forceRefresh] is true, falling back to `signInOrSignUp`.
  Future<String?> ensureClassroomAuthIdToken({
    String? firebaseApiKey,
    BodockClassroomIdentityService? identityService,
    bool forceRefresh = false,
  }) async {
    final cleanSchoolId = _schoolId.trim().toLowerCase();
    final identityKey = '$cleanSchoolId|$_grade|$_classNo';
    final existing = _classroomAuthIdToken;
    final sameIdentity = _classroomAuthIdentityKey == null ||
        _classroomAuthIdentityKey == identityKey;
    final notExpiring = _classroomAuthSession == null ||
        !_classroomAuthSession!.isExpiringSoon();

    if (!forceRefresh &&
        existing != null &&
        existing.isNotEmpty &&
        sameIdentity &&
        notExpiring) {
      return existing;
    }

    final apiKey = (firebaseApiKey ??
            classroomAuthFirebaseApiKeyOverride ??
            kBodockFirebaseApiKey)
        .trim();
    if (_disposed || apiKey.isEmpty || cleanSchoolId.isEmpty) return null;

    if (identityService == null && _classroomAuthInFlight != null) {
      return _classroomAuthInFlight;
    }

    final authGen = _classroomAuthGeneration;
    Future<String?> run() async {
      final identity = BodockClassroomIdentity(
        schoolId: cleanSchoolId,
        grade: _grade,
        classNum: _classNo,
      );
      final svc = identityService ??
          BodockClassroomIdentityService(
            client: _classroomAlertHttpClientOverride,
          );
      final ownsSvc = identityService == null;
      try {
        BodockClassroomAuthSession? session;
        final cached = _classroomAuthSession;
        var skipSignInFallback = false;
        if (cached != null &&
            cached.refreshToken.isNotEmpty &&
            sameIdentity) {
          session = await svc.refreshAuthToken(
            refreshToken: cached.refreshToken,
            firebaseApiKey: apiKey,
            fallbackEmail: cached.email.isNotEmpty
                ? cached.email
                : identity.hiddenEmail,
            fallbackUid: cached.uid,
          );
          if (session == null && svc.isNonRetryableAuthFailure) {
            skipSignInFallback = true;
          }
        }
        if (session == null && !skipSignInFallback) {
          session = await svc.signInOrSignUp(
            identity,
            firebaseApiKey: apiKey,
          );
        }
        // Discard stale result if identity changed or logged out while in-flight.
        final currentKey = '${_schoolId.trim().toLowerCase()}|$_grade|$_classNo';
        if (_disposed || authGen != _classroomAuthGeneration || currentKey != identityKey) {
          return null;
        }
        if (session != null && session.idToken.isNotEmpty) {
          _lastRefreshTransientNetworkError = false;
          _classroomAuthIdentityKey = identityKey;
          setClassroomAuthIdToken(session.idToken, session: session);
          return session.idToken;
        }
        final errCode = svc.lastAuthErrorCode;
        _lastRefreshTransientNetworkError = errCode == 'NETWORK_ERROR';
        if (errCode != null && errCode != 'NETWORK_ERROR') {
          _classroomAuthErrorCode = errCode;
          if (svc.isNonRetryableAuthFailure ||
              errCode == 'INVALID_REFRESH_TOKEN' ||
              errCode == 'TOKEN_EXPIRED') {
            _classroomAuthNeedsRelogin = true;
            _safeNotifyListeners();
          }
        }
        return null;
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] classroom auth session acquire failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
        return null;
      } finally {
        if (ownsSvc) svc.dispose();
      }
    }

    if (identityService != null) {
      return run();
    }
    final inFlight = run();
    _classroomAuthInFlight = inFlight;
    try {
      return await inFlight;
    } finally {
      if (identical(_classroomAuthInFlight, inFlight)) {
        _classroomAuthInFlight = null;
      }
    }
  }

  /// Replays queued offline RTDB writes (last-write-wins per path) after
  /// network or auth recovery. Returns the number of flushed writes.
  Future<int> flushPendingRtdbWrites() async {
    if (_disposed || _pendingRtdbWrites.isEmpty || _flushingPendingRtdbWrites) {
      return 0;
    }
    _flushingPendingRtdbWrites = true;
    final authGenAtStart = _classroomAuthGeneration;
    var flushed = 0;
    try {
      final snapshot = Map<String, Map<String, dynamic>>.from(_pendingRtdbWrites);
      for (final entry in snapshot.entries) {
        if (_disposed || authGenAtStart != _classroomAuthGeneration) break;
        final path = entry.key;
        final op = entry.value;
        final method = (op['method'] ?? 'PUT').toString();
        final value = op['value'];
        try {
          final token = _classroomAuthIdToken;
          if (path.startsWith('class_tasks/') && method == 'PUT') {
            await loadClassroomTasks(syncRemote: true);
            if (_disposed || authGenAtStart != _classroomAuthGeneration) break;
            if (!_classTasksOfflineFallback) {
              if (identical(_pendingRtdbWrites[path], op)) {
                _pendingRtdbWrites.remove(path);
              }
              flushed++;
            } else {
              final attempts = (op['attempts'] as int? ?? 0) + 1;
              op['attempts'] = attempts;
              if (attempts >= _maxPendingRtdbAttempts &&
                  identical(_pendingRtdbWrites[path], op)) {
                _pendingRtdbWrites.remove(path);
              }
            }
            continue;
          }
          var url = buildBodockRtdbUrl(_rtdbBaseUrl, path, idToken: token);
          var resp = await syscalls.netFetch(
            url,
            method: method,
            headers: method == 'DELETE'
                ? null
                : const {'Content-Type': 'application/json'},
            body: method == 'DELETE' ? null : jsonEncode(value),
          );
          if (_disposed || authGenAtStart != _classroomAuthGeneration) break;
          var status = resp['status'] as int? ?? 500;
          if (status == 401 || status == 403) {
            final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
            if (_disposed || authGenAtStart != _classroomAuthGeneration) break;
            if (refreshed != null && refreshed.isNotEmpty) {
              url = buildBodockRtdbUrl(_rtdbBaseUrl, path, idToken: refreshed);
              resp = await syscalls.netFetch(
                url,
                method: method,
                headers: method == 'DELETE'
                    ? null
                    : const {'Content-Type': 'application/json'},
                body: method == 'DELETE' ? null : jsonEncode(value),
              );
              if (_disposed || authGenAtStart != _classroomAuthGeneration) break;
              status = resp['status'] as int? ?? 500;
            } else {
              // Transient NETWORK_ERROR must not lock authBlocked/needsRelogin.
              if (_classroomAuthErrorCode != null &&
                  _classroomAuthErrorCode != 'NETWORK_ERROR') {
                _sysRtdbAuthBlocked = true;
                _classroomAuthNeedsRelogin = true;
                _safeNotifyListeners();
              }
              break;
            }
          }
          if (status >= 200 && status < 300) {
            if (identical(_pendingRtdbWrites[path], op)) {
              _pendingRtdbWrites.remove(path);
            }
            connectivity.reportSuccess(source: 'rtdb');
            flushed++;
          } else if (status == 400 ||
              status == 403 ||
              status == 404 ||
              status == 422) {
            // Non-retryable permission/schema error: drop to avoid infinite retries.
            if (identical(_pendingRtdbWrites[path], op)) {
              _pendingRtdbWrites.remove(path);
            }
          } else {
            final attempts = ((op['attempts'] as num?)?.toInt() ?? 0) + 1;
            op['attempts'] = attempts;
            if (attempts >= _maxPendingRtdbAttempts &&
                identical(_pendingRtdbWrites[path], op)) {
              _pendingRtdbWrites.remove(path);
            }
          }
        } catch (e) {
          connectivity.reportFailure(source: 'rtdb', error: e);
          final attempts = ((op['attempts'] as num?)?.toInt() ?? 0) + 1;
          op['attempts'] = attempts;
          if (attempts >= _maxPendingRtdbAttempts &&
              identical(_pendingRtdbWrites[path], op)) {
            _pendingRtdbWrites.remove(path);
          }
        }
      }
    } finally {
      _flushingPendingRtdbWrites = false;
    }
    return flushed;
  }

  /// Monotonic counter incremented on classroom logout or identity switch.
  int get classroomAuthGeneration => _classroomAuthGeneration;

  void _onClassroomIdentityChanged({bool clearAlerts = true}) {
    _cachedTodayTimetable = null;
    _cachedTeacherTimetable = null;
    _cachedTodayMeal = null;
    _cachedTomorrowMeal = null;
    unawaited(_clearTimetableDiskCache());
    _classroomAuthGeneration++;
    _classroomAuthInFlight = null;
    _classroomAuthIdToken = null;
    _classroomAuthSession = null;
    _classroomAuthIdentityKey = null;
    _classroomAuthErrorCode = null;
    _classroomAuthNeedsRelogin = false;
    _sysRtdbAuthBlocked = false;
    _rtdbAuthErrorLogged = false;
    _rtdbUnauthorizedPaths.clear();
    _pendingRtdbWrites.clear();
    _classroomTasks.clear();
    _classroomTaskTombstones.clear();
    _lastClassroomCheckInAt = null;
    _seenLatestMessageSlots.clear();
    if (clearAlerts) {
      _seenClassroomAlertIds.clear();
      _dismissedClassroomAlertIds.clear();
      _activeClassroomAlert = null;
    }
    final alertWasRunning = _classroomAlertTimer != null;
    final tasksWasRunning = _classTasksPollTimer != null;
    if (alertWasRunning) {
      stopClassroomAlertPolling();
      if (_userRole == 'class' && _schoolId.trim().isNotEmpty) {
        startClassroomAlertPolling();
      }
    }
    if (tasksWasRunning) {
      stopClassTasksSync();
      if (isClassTasksSyncConfigured) {
        startClassTasksSync();
      }
    }
  }

  @visibleForTesting
  void configureClassroomAlertHttpClientForTest(http.Client? client) {
    _classroomAlertHttpClientOverride = client;
  }

  /// BDK-R57C-03: test-only Firebase Web API key override for
  /// [ensureClassroomAuthIdToken] (compile-time `kBodockFirebaseApiKey` is empty
  /// under plain `flutter test`).
  @visibleForTesting
  String? classroomAuthFirebaseApiKeyOverride;
  final Set<String> _rtdbUnauthorizedPaths = {};
  bool _rtdbAuthErrorLogged = false;
  bool _sysRtdbAuthBlocked = false;
  bool get isRtdbAuthBlocked => _sysRtdbAuthBlocked;
  final Set<String> _seenClassroomAlertIds = {};
  final Set<String> _dismissedClassroomAlertIds = {};

  // Classroom TaskDock RTDB real-time shared sync state
  final List<Map<String, dynamic>> _classroomTasks = [];
  final Map<String, int> _classroomTaskTombstones = {};
  int _classroomTasksVersion = 0;
  bool _classTasksOfflineFallback = false;
  Timer? _classTasksPollTimer;
  http.Client? _ownedClassTasksSseClient;
  StreamSubscription<BodockRtdbSseEvent>? _classTasksSseSubscription;
  Timer? _classTasksSseReconnectTimer;
  int _classTasksSseGeneration = 0;

  List<Map<String, dynamic>> get classroomTasks => _classroomTasks
      .map((e) => Map<String, dynamic>.from(e))
      .toList(growable: false);
  int get classroomTasksVersion => _classroomTasksVersion;
  String? get classTasksRtdbPath => BodockClassTaskSync.buildRtdbPath(
        schoolId: _schoolId,
        grade: _grade,
        classNo: _classNo,
      );
  bool get isClassTasksSyncConfigured => classTasksRtdbPath != null;
  bool get classTasksOfflineFallback => _classTasksOfflineFallback;
  bool get isClassTasksSyncRunning => _classTasksPollTimer != null;
  bool _disposed = false;

  /// Lightweight online/offline connectivity tracker (signal-driven + gentle backoff probe).
  final BodockConnectivityService connectivity = BodockConnectivityService();

  DateTime? _registryFetchedAt;
  DateTime? _lastRecoveryRefreshAt;

  bool _lowSpecMode = false;

  /// Whether Bodock low-spec / performance mode is enabled (persisted).
  bool get lowSpecMode => _lowSpecMode;

  /// Polling fallback interval for RTDB sync timers (SSE remains real-time).
  Duration get rtdbPollInterval =>
      _lowSpecMode ? const Duration(seconds: 20) : const Duration(seconds: 6);

  /// Updates and persists low-spec / performance mode.
  Future<void> setLowSpecMode(bool enabled) async {
    if (_lowSpecMode == enabled) return;
    _lowSpecMode = enabled;
    if (!_disposed) {
      if (_classTasksPollTimer != null) {
        _classTasksPollTimer?.cancel();
        _classTasksPollTimer = Timer.periodic(
          rtdbPollInterval,
          (_) => unawaited(_pollClassTasks()),
        );
      }
      if (_classroomAlertTimer != null) {
        _classroomAlertTimer?.cancel();
        _classroomAlertTimer = Timer.periodic(
          rtdbPollInterval,
          (_) => unawaited(_pollClassroomAlerts()),
        );
      }
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_lowSpecMode != enabled) return;
      await prefs.setBool(_lowSpecModePrefKey, enabled);
    } catch (e) {
      debugPrint('[BodockModuleManager] Failed to persist lowSpecMode: $e');
    }
  }

  static DateTime? _extractCacheUpdatedAt(Map<String, dynamic>? payload) {
    final raw = payload?['updatedAt'];
    if (raw is num && raw > 0) {
      return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    }
    return null;
  }

  bool get isOffline => connectivity.isOffline;
  DateTime? get registryFetchedAt => _registryFetchedAt;
  DateTime? get todayTimetableLastSyncAt =>
      _extractCacheUpdatedAt(_cachedTodayTimetable);
  DateTime? get todayMealLastSyncAt =>
      _extractCacheUpdatedAt(_cachedTodayMeal);
  DateTime? get tomorrowMealLastSyncAt =>
      _extractCacheUpdatedAt(_cachedTomorrowMeal);

  /// Most recent cached sync timestamp across registry, timetable, and meal.
  DateTime? get lastSyncAt {
    final candidates = <DateTime>[
      if (_registryFetchedAt != null) _registryFetchedAt!,
      if (todayTimetableLastSyncAt != null) todayTimetableLastSyncAt!,
      if (todayMealLastSyncAt != null) todayMealLastSyncAt!,
    ];
    if (candidates.isEmpty) return null;
    candidates.sort();
    return candidates.last;
  }

  void _onConnectivityChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onConnectivityRecovered() {
    _classTasksSseRetryCount = 0;
    _classroomSseRetryCount = 0;
    if (_disposed) return;
    final now = DateTime.now();
    if (_lastRecoveryRefreshAt != null &&
        now.difference(_lastRecoveryRefreshAt!) < const Duration(seconds: 10)) {
      notifyListeners();
      return;
    }
    _lastRecoveryRefreshAt = now;
    if (!kIsWeb && _evcRuntime != null && !hasAllRequiredSystemModules) {
      _attemptedAutoInstallRequiredSysMods = false;
    }
    if (_pendingRtdbWrites.isNotEmpty) {
      unawaited(flushPendingRtdbWrites());
    }
    if (_installedPersistDirty) {
      unawaited(
        flushPendingInstalledPersist().catchError((Object e) {
          debugPrint('[BodockModuleManager] deferred persist flush failed: $e');
        }),
      );
    }
    if (_userRole == 'class' && _schoolId.trim().isNotEmpty) {
      if (_classroomAlertTimer != null) {
        unawaited(_pollClassroomAlerts());
        startClassroomAlertSse();
      }
    }
    if (isClassTasksSyncConfigured) {
      unawaited(_pollClassTasks());
      if (_classTasksPollTimer != null) {
        startClassTasksSse();
      }
    }
    if (_atptCode.isNotEmpty && _sdSchulCode.isNotEmpty) {
      unawaited(fetchMeal(offsetDays: 0, forceRefresh: true).catchError((_) => <String, dynamic>{}));
    }
    notifyListeners();
  }

  BodockRegistry? get registry => _registry;
  BodockRegistry? get sysmodRegistry => _sysmodRegistry;
  bool get bootstrapped => _bootstrapped;

  String get userRole => _userRole;

  /// Switches the active runtime role (`'class'` or `'teacher'`) without wiping
  /// OOBE school/class setup or requiring a full reset.
  Future<void> switchUserRole(String role) async {
    final normalized = role.trim().toLowerCase();
    if (normalized != 'class' && normalized != 'teacher') return;
    if (_userRole == normalized) return;
    _userRole = normalized;
    if (_userRole == 'teacher') {
      stopClassroomAlertPolling();
    }
    try {
      await syscalls.kvSet('sys-school', 'user_role', _userRole);
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    try {
      await _persistProfile();
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    notifyListeners();
  }
  String get schoolId => _schoolId;
  String get schoolName => _schoolName;
  int get comciganCode => _comciganCode;
  String get atptCode => _atptCode;
  String get sdSchulCode => _sdSchulCode;
  String get schoolKind => _schoolKind;
  Map<String, dynamic> get timeSettings => Map.unmodifiable(_timeSettings);
  int get grade => _grade;
  int get classNo => _classNo;
  String get teacherDriveToken => _teacherDriveToken;

  /// BDK-R61-01 (G1 B-1): Firebase ID token of the teacher's real Google
  /// account. Use this for RTDB `class_sessions` `?auth=`; it is NOT the
  /// Google Drive OAuth token ([teacherDriveToken]).
  String get teacherAuthIdToken => _teacherAuthIdToken;

  /// BDK-R61-01 (G1 B-1): Firebase Auth uid of the teacher's real Google
  /// account (`teacherUid` in `class_sessions`).
  String get teacherAuthUid => _teacherAuthUid;
  String get teacherEmail => _teacherEmail;
  String get teacherName => _teacherName;
  bool get dedicatedRoom => _dedicatedRoom;
  String get roomId => _roomId;
  String get cafeteriaNum => _cafeteriaNum;
  String get teacherId => _teacherId;
  String get schoolCode => _schoolCode;
  bool get isTeacherSignedIn =>
      _teacherEmail.isNotEmpty || _teacherDriveToken.isNotEmpty;
  bool get oobeCompleted => _oobeCompleted;

  /// Returns `true` when [cached] carries explicit week bounds (`weekFromYmd`/
  /// `weekToYmd` or legacy `weekFromMd`/`weekToMd`) that do NOT match the
  /// Mon–Fri school week of [now].
  static DateTime _normalizeToKst(DateTime dt) =>
      dt.toUtc().add(const Duration(hours: 9));

  static DateTime? _parseUpdatedAtToKst(dynamic updatedVal) {
    if (updatedVal == null) return null;
    if (updatedVal is num && updatedVal > 0) {
      return DateTime.fromMillisecondsSinceEpoch(
        updatedVal.toInt(),
        isUtc: true,
      ).add(const Duration(hours: 9));
    }
    final raw = updatedVal.toString().trim();
    if (raw.isEmpty) return null;
    final asInt = int.tryParse(raw);
    if (asInt != null && asInt > 0 && RegExp(r'^\d{10,}$').hasMatch(raw)) {
      return DateTime.fromMillisecondsSinceEpoch(asInt, isUtc: true)
          .add(const Duration(hours: 9));
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    return _normalizeToKst(parsed);
  }

  static bool isTimetableCacheWeekStale(
    Map<String, dynamic>? cached,
    DateTime now,
  ) {
    if (cached == null || cached.isEmpty) return true;
    // Normalize UTC timestamps to KST (UTC+9) so overseas/UTC hosts roll over
    // on Korean midnight/Monday boundaries while preserving local DateTime inputs.
    final kstNow = _normalizeToKst(now);
    final base = DateTime.utc(kstNow.year, kstNow.month, kstNow.day);
    final monday = DateTime.utc(base.year, base.month, base.day - (base.weekday - 1));
    final friday = DateTime.utc(monday.year, monday.month, monday.day + 4);
    final expectedFrom = _formatYmd(monday);
    final expectedTo = _formatYmd(friday);

    final fromRaw =
        (cached['weekFromYmd'] ?? cached['weekFromMd'])?.toString().trim() ??
            '';
    final toRaw =
        (cached['weekToYmd'] ?? cached['weekToMd'])?.toString().trim() ?? '';
    if (fromRaw.isEmpty && toRaw.isEmpty) {
      final updatedKst = _parseUpdatedAtToKst(cached['updatedAt']);
      if (updatedKst != null) {
        final updatedDay =
            DateTime.utc(updatedKst.year, updatedKst.month, updatedKst.day);
        if (updatedDay.isBefore(monday)) return true;
      }
      return false;
    }

    if (fromRaw.isNotEmpty && fromRaw != expectedFrom) return true;
    if (toRaw.isNotEmpty && toRaw != expectedTo) return true;
    return false;
  }

  /// Reconciles a cached timetable map for [now]:
  /// - Returns `null` if its explicit week bounds belong to a different week.
  /// - If `weekday` or `isWeekend` rolled over within the same week and a
  ///   5-day `days` matrix is present, re-slices `periods` for today's weekday.
  Map<String, dynamic>? _reconcileTimetableCacheForDate(
    Map<String, dynamic>? cached,
    DateTime now,
  ) {
    if (cached == null || cached.isEmpty) return null;
    if (isTimetableCacheWeekStale(cached, now)) return null;

    final kstNow = _normalizeToKst(now);
    final isWeekend =
        kstNow.weekday == DateTime.saturday || kstNow.weekday == DateTime.sunday;
    final expectedWeekday = isWeekend ? 1 : kstNow.weekday.clamp(1, 5);
    // BDK-R56-01: persisted timetable cache fields may be numeric strings or
    // corrupt values; never raw-cast them (loadLocalState / getter would throw).
    final cachedWeekday = _parseNullableIntValue(cached['weekday']);
    final rawIsWeekend = cached['isWeekend'];
    final cachedIsWeekend = rawIsWeekend is bool ? rawIsWeekend : null;
    final rawDays = cached['days'];
    final hasDaysMatrix = rawDays is List && rawDays.length >= 5;
    final hasCorruptWeekday = cached.containsKey('weekday') &&
        cached['weekday'] != null &&
        cachedWeekday == null;
    final hasCorruptIsWeekend = cached.containsKey('isWeekend') &&
        cached['isWeekend'] != null &&
        cachedIsWeekend == null;
    final needsDaySync =
        (cachedWeekday != null && cachedWeekday != expectedWeekday) ||
            (cachedIsWeekend != null && cachedIsWeekend != isWeekend) ||
            (hasDaysMatrix && (hasCorruptWeekday || hasCorruptIsWeekend));
    if (!needsDaySync) return cached;

    if (rawDays is List && rawDays.length >= 5) {
      final parsedDays = List<List<Map<String, dynamic>>>.generate(5, (i) {
        final day = rawDays[i];
        if (day is List) {
          return day
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        return const <Map<String, dynamic>>[];
      });
      final resliced = _pickDisplayPeriods(
        parsedDays,
        weekday: expectedWeekday,
        isWeekend: isWeekend,
      );
      return <String, dynamic>{
        ...cached,
        'weekday': expectedWeekday,
        'isWeekend': isWeekend,
        'periods': resliced,
      };
    }
    return cached;
  }

  Map<String, dynamic>? get cachedTodayTimetable =>
      _reconcileTimetableCacheForDate(_cachedTodayTimetable, _currentNow());
  Map<String, dynamic>? get cachedTodayMeal => _cachedTodayMeal;
  Map<String, dynamic>? get cachedTomorrowMeal => _cachedTomorrowMeal;
  Map<String, dynamic>? get cachedTeacherTimetable => _cachedTeacherTimetable;

  // Shared Reactive CloudDock getters
  bool get cloudConnected => _cloudConnected;
  bool get cloudCreatingQr => _cloudCreatingQr;
  bool get cloudLoadingFiles => _cloudLoadingFiles;
  bool get cloudUsingLiveDrive => _cloudUsingLiveDrive;
  String? get cloudTeacherName => _cloudTeacherName;
  String? get cloudTeacherEmail => _cloudTeacherEmail;
  String? get cloudId => _cloudId;
  String? get cloudDriveToken => _cloudDriveToken;
  String? get cloudRefreshToken => _cloudRefreshToken;
  String? get cloudFolderId => _cloudFolderId;
  String? get cloudQrUrl => _cloudQrUrl;
  String? get cloudSessionId => _cloudSessionId;
  String get cloudQrStatusText => _cloudQrStatusText;
  String? get cloudOtp => _cloudOtp;
  @visibleForTesting
  String? get cloudOtpSessionKeyForTest => _cloudOtpSessionKey;
  int get cloudOtpRemainingSeconds => 60 - DateTime.now().second;
  String get cloudSelectedFolder => _cloudSelectedFolder;
  Map<String, List<Map<String, dynamic>>> get cloudDriveFiles =>
      Map.unmodifiable(_cloudDriveFiles);
  List<Map<String, dynamic>> get currentCloudFolderFiles =>
      _cloudDriveFiles[_cloudSelectedFolder] ?? const [];

  // Classroom real-time alert getters
  BodockClassroomAlert? get activeClassroomAlert => _activeClassroomAlert;
  List<BodockClassroomAlert> get classroomAlertHistory =>
      List.unmodifiable(_classroomAlertHistory);

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _webStorageSyncDispose?.call();
    _webStorageSyncDispose = null;
    _cloudWebStorageSyncDispose?.call();
    _cloudWebStorageSyncDispose = null;
    _cloudBroadcastSyncDispose?.call();
    _cloudBroadcastSyncDispose = null;
    _cloudSignalPollTimer?.cancel();
    _cloudSignalPollTimer = null;
    final activeSid = _cloudSessionId;
    _stopCloudQrPolling();
    if (activeSid != null && activeSid.isNotEmpty) {
      unawaited(_deleteCloudRtdbSession(activeSid));
    }
    _clearCloudOtpWaitingSession();
    stopClassroomAlertPolling();
    stopClassTasksSync();
    connectivity.removeListener(_onConnectivityChanged);
    connectivity.removeOnRecoveredListener(_onConnectivityRecovered);
    connectivity.dispose();
    if (_ownsEvcRuntime) {
      final ownedRuntime = _evcRuntime;
      final ownedBridge = ownedRuntime?.bridge;
      _ownsEvcRuntime = false;
      ownedRuntime?.dispose();
      if (ownedBridge != null) {
        unawaited(ownedBridge.dispose());
      }
    }
    super.dispose();
  }

  static String roleLabel(String role) {
    switch (role) {
      case 'teacher':
        return '교사';
      case 'student':
        return '학생';
      case 'class':
      default:
        return '교실';
    }
  }

  static String roleAudienceLabel(String role) {
    switch (role) {
      case 'teacher':
        return '교사용';
      case 'student':
        return '학생용';
      case 'class':
      default:
        return '교실용';
    }
  }

  bool get hasAllRequiredSystemModules => requiredSystemModuleIds.every(
        (id) => isSystemModuleRunnable(id),
      );

  List<BodockModuleManifest> get installedModules =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  static bool isHiddenModuleId(String id) {
    final normalized = id.trim().toLowerCase();
    final normalizedDash = normalized.replaceAll('_', '-');
    final compact = normalizedDash.replaceAll('-', '');
    final canonical = BodockModuleIds.canonicalize(normalizedDash);
    return hiddenStudentModuleIds.contains(id) ||
        hiddenLegacyModuleIds.contains(id) ||
        hiddenStudentModuleIds.contains(normalized) ||
        hiddenLegacyModuleIds.contains(normalized) ||
        hiddenStudentModuleIds.contains(normalizedDash) ||
        hiddenLegacyModuleIds.contains(normalizedDash) ||
        hiddenStudentModuleIds.contains(compact) ||
        hiddenLegacyModuleIds.contains(compact) ||
        hiddenStudentModuleIds.contains(canonical) ||
        hiddenLegacyModuleIds.contains(canonical);
  }

  static bool _isHiddenModuleId(String id) => isHiddenModuleId(id);

  static List<BodockModuleManifest> _dedupeByCanonical(
    Iterable<BodockModuleManifest> source, {
    required bool Function(BodockModuleManifest) isInstalled,
  }) {
    final byCanonical = <String, BodockModuleManifest>{};
    for (final m in source) {
      if (_isHiddenModuleId(m.id)) continue;
      final key = BodockModuleIds.canonicalize(m.id);
      final existing = byCanonical[key];
      if (existing == null ||
          shouldPreferModuleCandidate(
            m,
            existing,
            candidateInstalled: isInstalled(m),
            existingInstalled: isInstalled(existing),
          )) {
        byCanonical[key] = m;
      }
    }
    return byCanonical.values.toList();
  }

  bool _isExactInstalled(BodockModuleManifest m) {
    final inst = _installed[m.id];
    return inst != null && inst.layer == m.layer;
  }

  List<BodockModuleManifest> get installedFirstPartyApps => _dedupeByCanonical(
        _installed.values.where(
          (m) => m.layer == BodockLayer.firstmod && !_isHiddenModuleId(m.id),
        ),
        isInstalled: (_) => true,
      )..sort((a, b) => a.name.compareTo(b.name));

  /// Installed non-service modules (First-Party & Second-Party) matching [userRole].
  List<BodockModuleManifest> get installedAppsForCurrentRole =>
      _dedupeByCanonical(
        _installed.values.where(
          (m) =>
              !m.isService &&
              !_isHiddenModuleId(m.id) &&
              m.supportsRole(_userRole),
        ),
        isInstalled: (_) => true,
      )..sort((a, b) => a.name.compareTo(b.name));

  List<BodockModuleManifest> get installedServices => _installed.values
      .where((m) => m.layer == BodockLayer.sysmod)
      .toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  /// Installed modules that have a newer version available in either registry.
  List<BodockModuleManifest> get availableUpdates =>
      _availableUpdates.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  BodockModuleManifest? getAvailableUpdate(String id) => _availableUpdates[id];

  /// Combined deduplicated catalog of both public store and system registries.
  BodockModuleManifest _withBodockBrandName(BodockModuleManifest m) {
    final brandedName = bodockDisplayName(m.id, fallback: m.name);
    final brandedDesc = bodockDisplayDescription(m.id, fallback: m.description);
    if (brandedName == m.name && brandedDesc == m.description) return m;
    return m.copyWith(name: brandedName, description: brandedDesc);
  }

  static int moduleLayerTrustRank(BodockLayer layer) {
    switch (layer) {
      case BodockLayer.sysmod:
        return 4;
      case BodockLayer.firstmod:
        return 3;
      case BodockLayer.secondmod:
        return 2;
      case BodockLayer.thirdmod:
        return 1;
    }
  }

  /// Deterministic precedence rule when multiple manifests share an ID/canonical ID:
  /// 1. Installed manifest wins over uninstalled.
  /// 2. Higher-trust layer (`sysmod` > `firstmod` > `secondmod` > `thirdmod`) wins.
  /// 3. Higher semantic version wins.
  /// 4. Canonical prefix-free ID wins, then lexicographical `id` tie-breaker.
  static bool shouldPreferModuleCandidate(
    BodockModuleManifest candidate,
    BodockModuleManifest existing, {
    bool candidateInstalled = false,
    bool existingInstalled = false,
  }) {
    final candidateRank = moduleLayerTrustRank(candidate.layer);
    final existingRank = moduleLayerTrustRank(existing.layer);
    if (candidateRank == existingRank) {
      // Same layer (e.g. legacy `mod-clock 0.7.3.0` vs canonical `clock 2.0.0`):
      // always prefer the newer version so installed legacy aliases never hide
      // newer canonical catalog entries or cause duplicate version cards.
      if (isNewerVersion(candidate.version, existing.version)) return true;
      if (isNewerVersion(existing.version, candidate.version)) return false;
      if (candidateInstalled != existingInstalled) {
        return candidateInstalled;
      }
    } else {
      if (candidateInstalled != existingInstalled) {
        return candidateInstalled;
      }
      return candidateRank > existingRank;
    }
    final candidateCanonical =
        candidate.id == BodockModuleIds.canonicalize(candidate.id);
    final existingCanonical =
        existing.id == BodockModuleIds.canonicalize(existing.id);
    if (candidateCanonical != existingCanonical) {
      return candidateCanonical;
    }
    return candidate.id.compareTo(existing.id) < 0;
  }

  List<BodockModuleManifest> get allCatalogModules {
    final map = <String, BodockModuleManifest>{};
    void merge(BodockModuleManifest raw) {
      if (_isHiddenModuleId(raw.id)) return;
      final branded = _withBodockBrandName(raw);
      final key = BodockModuleIds.canonicalize(branded.id);
      final existing = map[key];
      if (existing == null ||
          shouldPreferModuleCandidate(
            branded,
            existing,
            candidateInstalled: _isExactInstalled(branded),
            existingInstalled: _isExactInstalled(existing),
          )) {
        map[key] = branded;
      }
    }

    for (final m in builtInCatalogModules) {
      merge(m);
    }
    for (final m
        in _sysmodRegistry?.modules ?? const <BodockModuleManifest>[]) {
      if (m.isPending) continue;
      merge(m);
    }
    for (final m in _registry?.modules ?? const <BodockModuleManifest>[]) {
      merge(m);
    }
    for (final m in _installed.values) {
      merge(m);
    }
    // BDK-R51-01: the cloud-core aliases (`cloud-core`/`sys-rtdb`/`sys-drive`)
    // sort at the same canonical position so the store card keeps a stable
    // slot regardless of which alias id won the merge. Other modules keep
    // their existing raw-id ordering.
    String _stableSortKey(BodockModuleManifest m) {
      final canonical = BodockModuleIds.canonicalize(m.id).toLowerCase();
      if (canonical == 'cloud-core') return 'cloud-core';
      return m.id;
    }

    final list = map.values.toList()
      ..sort((a, b) {
        final byKey = _stableSortKey(a).compareTo(_stableSortKey(b));
        return byKey != 0 ? byKey : a.id.compareTo(b.id);
      });
    return list;
  }

  BodockModuleManifest? getInstalled(String id) => _installed[id];

  static const Set<String> _knownBuiltInNativeModuleIds = {
    'mod-clock',
    'mod-timetable',
    'mod-meal',
    'mod-cloud',
    'mod-assessment',
    'mod-pendock',
    'mod-randomdock',
    'mod-filesdock',
    'mod-noisedock',
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-msgdock-teacher',
    'mod-assessment-teacher',
    'second-layer',
  };

  /// Version-agnostic module lookup:
  /// 1. Searches [installedModules] by exact `m.id == id`, then canonical/alias match.
  /// 2. Falls back to [allCatalogModules] by exact `m.id == id`, then canonical/alias match
  ///    using [shouldPreferModuleCandidate] for deterministic duplicate resolution.
  /// 3. Synthesizes a clean fallback manifest for known built-in native Dock modules
  ///    so launching never fails due to version mismatch.
  BodockModuleManifest? findModuleById(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    final lookupId = trimmed == 'mod-board-tools' ? 'mod-pendock' : trimmed;
    final exactInstalled = _installed[lookupId];
    if (exactInstalled != null) return exactInstalled;

    final canonical = BodockModuleIds.canonicalize(lookupId);
    final aliases = BodockModuleIds.aliasesFor(lookupId).toSet();

    BodockModuleManifest? bestInstalled;
    for (final m in _installed.values) {
      // Never return a hidden legacy alias (e.g. `drive-manager`) when looking up
      // a non-hidden module like `mod-cloud` or `cloud`.
      if (_isHiddenModuleId(m.id) &&
          m.id.trim().toLowerCase() != lookupId.toLowerCase()) {
        continue;
      }
      if (aliases.contains(m.id) ||
          BodockModuleIds.canonicalize(m.id) == canonical) {
        if (bestInstalled == null ||
            shouldPreferModuleCandidate(
              m,
              bestInstalled,
              candidateInstalled: true,
              existingInstalled: true,
            )) {
          bestInstalled = m;
        }
      }
    }
    if (bestInstalled != null) return bestInstalled;

    final catalog = allCatalogModules;
    for (final m in catalog) {
      if (m.id == lookupId) return m;
    }

    BodockModuleManifest? bestCatalog;
    for (final m in catalog) {
      if (aliases.contains(m.id) ||
          BodockModuleIds.canonicalize(m.id) == canonical) {
        if (bestCatalog == null ||
            shouldPreferModuleCandidate(
              m,
              bestCatalog,
              candidateInstalled: _installed.containsKey(m.id),
              existingInstalled: _installed.containsKey(bestCatalog.id),
            )) {
          bestCatalog = m;
        }
      }
    }
    if (bestCatalog != null) return bestCatalog;

    final matchedBuiltInId = _knownBuiltInNativeModuleIds.contains(lookupId)
        ? lookupId
        : aliases.cast<String?>().firstWhere(
              (a) => a != null && _knownBuiltInNativeModuleIds.contains(a),
              orElse: () => null,
            );

    if (matchedBuiltInId != null) {
      for (final builtIn in builtInCatalogModules) {
        if (builtIn.id == matchedBuiltInId) return builtIn;
      }
      if (matchedBuiltInId == 'mod-noisedock') {
        return const BodockModuleManifest(
          id: 'mod-noisedock',
          name: 'NoiseDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'tools',
          description: '실시간 교실 소음 측정기 · 데시벨 경고',
          ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
          icon: 'graphic_eq',
          accentColor: '#14B8A6',
          roles: ['class', 'teacher'],
        );
      }
      if (matchedBuiltInId == 'second-layer') {
        return const BodockModuleManifest(
          id: 'second-layer',
          name: '웹 뷰어',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
          category: 'system',
          description: 'Bodock 세컨드/서드파티 인앱 웹 컨테이너',
          icon: 'language',
          accentColor: '#00F5D4',
        );
      }
      return BodockModuleManifest(
        id: matchedBuiltInId,
        name: bodockDisplayName(matchedBuiltInId, fallback: matchedBuiltInId),
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: const BodockUiSpec(
          widgetFile: 'buildWidget',
          appFile: 'buildRoot',
        ),
      );
    }

    return null;
  }

  String? getCustomIconPath(String targetId) => _customIconPaths[targetId];

  Map<String, dynamic> _buildProfilePayload() {
    final effectiveSchoolCode =
        _schoolCode.isNotEmpty ? _schoolCode : _sdSchulCode;
    return {
      'role': _userRole,
      'schoolId': _schoolId,
      'schoolName': _schoolName,
      'comciganCode': _comciganCode,
      'atptCode': _atptCode,
      'officeCode': _atptCode,
      'sdSchulCode': _sdSchulCode,
      'schoolCode': effectiveSchoolCode,
      'schoolKind': _schoolKind,
      'timeSettings': _timeSettings,
      'bellSchedule': _timeSettings,
      'grade': _grade,
      'classNo': _classNo,
      'teacherDriveToken': _teacherDriveToken,
      'teacherEmail': _teacherEmail,
      'teacherName': _teacherName,
      'teacherId': _teacherId,
      'teacherAuthIdToken': _teacherAuthIdToken,
      'teacherAuthUid': _teacherAuthUid,
      'dedicatedRoom': _dedicatedRoom,
      'roomId': _roomId,
      'cafeteriaNum': _cafeteriaNum,
      'oobeCompleted': _oobeCompleted,
    };
  }

  Future<void> _setAuthSessionKv(Map<String, dynamic> session) async {
    await syscalls.kvSet('sys-auth', 'session_v1', session);
    await syscalls.kvSet('sys-auth', _sysAuthSessionMirrorKey, session);
  }

  Future<dynamic> _getAuthSessionKv() async {
    final primary = await syscalls.kvGet('sys-auth', 'session_v1');
    if (primary != null) return primary;
    return syscalls.kvGet('sys-auth', _sysAuthSessionMirrorKey);
  }

  Future<void> _removeAuthSessionKv() async {
    await syscalls.kvRemove('sys-auth', 'session_v1');
    await syscalls.kvRemove('sys-auth', _sysAuthSessionMirrorKey);
  }

  Future<void> _persistProfile() async {
    final payload = _buildProfilePayload();
    await BoardestLegacyMigrationLoader.runOnce();
    _textbookCovers = await BodockTextbookCoverService.loadAll();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_oobeProfilePrefKey, jsonEncode(payload));
    await syscalls.kvSet('sys-school', _sysSchoolProfileKvKey, payload);
  }

  /// Searches NEIS `schoolInfo` (`pSize=10`) by school name (or 6~10 digit NEIS code)
  /// and returns all matching candidates so duplicate school names can be disambiguated.
  Future<List<BodockSchoolLookupResult>> lookupSchoolsByName(
    String query,
  ) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final isNumericCode = RegExp(r'^\d{6,10}$').hasMatch(trimmed);
    final neisParam = isNumericCode
        ? 'SD_SCHUL_CODE=${Uri.encodeComponent(trimmed)}'
        : 'SCHUL_NM=${Uri.encodeComponent(trimmed)}';
    final neisUri = Uri.parse(
      'https://open.neis.go.kr/hub/schoolInfo?Type=json&pIndex=1&pSize=10&$neisParam',
    );
    final resp = await bodockHttpGet(
      neisUri,
      timeout: const Duration(seconds: 12),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return const [];
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final infoList = decoded['schoolInfo'];
    if (infoList is! List || infoList.length < 2) return const [];
    final rows = (infoList[1] as Map<String, dynamic>)['row'];
    if (rows is! List || rows.isEmpty) return const [];
    final results = <BodockSchoolLookupResult>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final neisCode =
          (row['SD_SCHUL_CODE'] ?? trimmed.toLowerCase()).toString().trim();
      final neisOffice = (row['ATPT_OFCDC_SC_CODE'] ?? '').toString().trim();
      final neisName = (row['SCHUL_NM'] ?? trimmed).toString().trim();
      final schoolKind = (row['SCHUL_KND_SC_NM'] ?? '').toString().trim();
      final officeName = (row['ATPT_OFCDC_SC_NM'] ?? '').toString().trim();
      if (neisCode.isEmpty) continue;
      results.add(
        BodockSchoolLookupResult(
          found: true,
          schoolId: neisCode,
          schoolName: neisName,
          atptCode: neisOffice,
          sdSchulCode: neisCode,
          schoolKind: schoolKind,
          officeName: officeName,
        ),
      );
    }
    return results;
  }

  /// Looks up a school via NEIS `schoolInfo` (`pSize=10`) and returns the first match.
  /// Resolves NEIS office/school codes (`atptCode`, `sdSchulCode`).
  Future<BodockSchoolLookupResult> lookupSchoolById(String schoolId) async {
    final normalizedId = schoolId.trim().toLowerCase();
    if (normalizedId.isEmpty) {
      return const BodockSchoolLookupResult(
        found: false,
        schoolId: '',
        error: '학교 이름을 입력해 주세요.',
      );
    }

    try {
      final candidates = await lookupSchoolsByName(schoolId);
      if (candidates.isNotEmpty) {
        return candidates.first;
      }
      return BodockSchoolLookupResult(
        found: false,
        schoolId: normalizedId,
        error: 'NEIS에서 학교를 찾을 수 없습니다 ($schoolId). 학교 이름을 정확히 입력해 주세요.',
      );
    } catch (e) {
      return BodockSchoolLookupResult(
        found: false,
        schoolId: normalizedId,
        error: 'NEIS 학교 조회 중 오류: $e',
      );
    }
  }

  /// Legacy Firestore lookup helper (kept unused for backward compatibility).
  // ignore: unused_element
  Future<BodockSchoolLookupResult> _legacyLookupSchoolById(String schoolId) async {
    final normalizedId = schoolId.trim().toLowerCase();
    try {
      final firestoreUri = Uri.parse(
        '$_firestoreControlConfigsBaseUrl/${Uri.encodeComponent(normalizedId)}',
      );
      final resp = await bodockHttpGet(
        firestoreUri,
        timeout: const Duration(seconds: 12),
      );

      if (resp.statusCode == 404) {
        return BodockSchoolLookupResult(
          found: false,
          schoolId: normalizedId,
          error: 'Boardest Control에 등록되지 않은 학교 ID입니다 ($normalizedId).',
        );
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return BodockSchoolLookupResult(
          found: false,
          schoolId: normalizedId,
          error: '학교 서버 조회 실패 (HTTP ${resp.statusCode})',
        );
      }

      final doc = jsonDecode(resp.body) as Map<String, dynamic>;
      final fields = doc['fields'] as Map<String, dynamic>? ?? const {};

      final schoolName =
          (_extractFirestoreValue(fields['schoolName'])?.toString() ?? '')
              .trim();
      var parsedComcigan = _parseIntValue(
        _extractFirestoreValue(fields['comciganCode']),
      );

      final rawTimeSettings = _extractFirestoreValue(fields['timeSettings']);
      final timeSettings = <String, dynamic>{};
      if (rawTimeSettings is Map) {
        for (final key in _allTimeSettingsKeys) {
          if (rawTimeSettings.containsKey(key) &&
              rawTimeSettings[key] != null) {
            timeSettings[key] = rawTimeSettings[key];
          }
        }
      }

      // Resolve NEIS atptCode, sdSchulCode & schoolKind from schoolName
      var resolvedAtpt = '';
      var resolvedSdSchul = '';
      var resolvedSchoolKind = '';
      if (schoolName.isNotEmpty) {
        final neisCodes = await _resolveNeisSchoolCodes(schoolName);
        if (neisCodes != null) {
          resolvedAtpt = neisCodes.$1;
          resolvedSdSchul = neisCodes.$2;
          resolvedSchoolKind = neisCodes.$3;
        }
        if (parsedComcigan == 0) {
          final searchedCode = await _searchComciganSchoolCode(schoolName);
          if (searchedCode > 0) {
            parsedComcigan = searchedCode;
          }
        }
      }

      final schoolChanged =
          resolvedAtpt != _atptCode || resolvedSdSchul != _sdSchulCode;
      _schoolId = normalizedId;
      if (schoolName.isNotEmpty) _schoolName = schoolName;
      _comciganCode = parsedComcigan;
      _atptCode = resolvedAtpt;
      _sdSchulCode = resolvedSdSchul;
      _schoolKind = resolvedSchoolKind;
      _timeSettings = timeSettings;

      if (schoolChanged) {
        _cachedTodayMeal = null;
        _cachedTomorrowMeal = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_cacheTodayMealPrefKey);
        await prefs.remove(_cacheTomorrowMealPrefKey);
      }

      await _persistProfile();
      notifyListeners();

      // Immediately refresh live NEIS meals & timetable in the background.
      unawaited(refreshSchoolWidgets());

      return BodockSchoolLookupResult(
        found: true,
        schoolId: normalizedId,
        schoolName: _schoolName,
        comciganCode: _comciganCode,
        atptCode: _atptCode,
        sdSchulCode: _sdSchulCode,
        schoolKind: _schoolKind,
        timeSettings: Map<String, dynamic>.from(_timeSettings),
      );
    } catch (e) {
      return BodockSchoolLookupResult(
        found: false,
        schoolId: normalizedId,
        error: '학교 정보 조회 중 네트워크 오류가 발생했습니다: $e',
      );
    }
  }

  /// Optional HTTP client override for NEIS `schoolInfo` / timetable tests.
  @visibleForTesting
  http.Client? neisHttpClientOverride;

  static final RegExp _numericNeisSchoolCodeRe = RegExp(r'^\d{6,10}$');

  /// Test-visible wrapper around [_resolveNeisSchoolCodes].
  @visibleForTesting
  Future<(String, String, String)?> resolveNeisSchoolCodesForTest(
    String schoolName, {
    String? schoolCodeHint,
  }) =>
      _resolveNeisSchoolCodes(schoolName, schoolCodeHint: schoolCodeHint);

  Future<(String, String, String)?> _queryNeisSchoolInfo(
    Uri uri, {
    String? preferredSchoolName,
  }) async {
    try {
      final resp = await bodockHttpGet(
        uri,
        timeout: const Duration(seconds: 10),
        client: neisHttpClientOverride,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      final schoolInfo = decoded['schoolInfo'] as List<dynamic>?;
      if (schoolInfo == null || schoolInfo.length < 2) return null;
      final rows =
          (schoolInfo[1] as Map<String, dynamic>)['row'] as List<dynamic>?;
      if (rows == null || rows.isEmpty) return null;

      Map<String, dynamic>? chosen;
      final pref = (preferredSchoolName ?? '').trim();
      if (pref.isNotEmpty) {
        for (final r in rows.whereType<Map<String, dynamic>>()) {
          if ((r['SCHUL_NM']?.toString().trim() ?? '') == pref) {
            chosen = r;
            break;
          }
        }
      }
      chosen ??= rows.first as Map<String, dynamic>;

      final atpt = chosen['ATPT_OFCDC_SC_CODE']?.toString().trim() ?? '';
      final sdSchul = chosen['SD_SCHUL_CODE']?.toString().trim() ?? '';
      final schoolKind = chosen['SCHUL_KND_SC_NM']?.toString().trim() ?? '';
      if (atpt.isEmpty || sdSchul.isEmpty) return null;
      return (atpt, sdSchul, schoolKind);
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] school code lookup parse failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  /// Resolves NEIS `ATPT_OFCDC_SC_CODE`, `SD_SCHUL_CODE`, and `SCHUL_KND_SC_NM`
  /// for [schoolName], falling back to a direct `SD_SCHUL_CODE` query when the
  /// name lookup fails (e.g. dummy display name) or is empty and a 6~10 digit
  /// numeric school code (`schoolCodeHint`, `_sdSchulCode`, or `_schoolId`) is available.
  Future<(String, String, String)?> _resolveNeisSchoolCodes(
    String schoolName, {
    String? schoolCodeHint,
  }) async {
    final trimmed = schoolName.trim();
    if (trimmed.isNotEmpty) {
      final byNameUri = Uri.parse(
        '$_neisBaseUrl/schoolInfo?KEY=$_neisApiKey&Type=json&pIndex=1&pSize=5'
        '&SCHUL_NM=${Uri.encodeQueryComponent(trimmed)}',
      );
      final byName = await _queryNeisSchoolInfo(
        byNameUri,
        preferredSchoolName: trimmed,
      );
      if (byName != null) return byName;
    }

    // Fallback: direct SD_SCHUL_CODE lookup using numeric 6~10 digit code.
    final codeCandidates = <String>[
      if ((schoolCodeHint ?? '').trim().isNotEmpty) schoolCodeHint!.trim(),
      if (_sdSchulCode.trim().isNotEmpty) _sdSchulCode.trim(),
      if (_schoolId.trim().isNotEmpty) _schoolId.trim(),
      if (_numericNeisSchoolCodeRe.hasMatch(trimmed)) trimmed,
    ];
    final seen = <String>{};
    for (final code in codeCandidates) {
      if (!_numericNeisSchoolCodeRe.hasMatch(code) || !seen.add(code)) continue;
      final byCodeUri = Uri.parse(
        '$_neisBaseUrl/schoolInfo?KEY=$_neisApiKey&Type=json&pIndex=1&pSize=5'
        '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(code)}',
      );
      final byCode = await _queryNeisSchoolInfo(byCodeUri);
      if (byCode != null) {
        _atptCode = byCode.$1;
        _sdSchulCode = byCode.$2;
        if (byCode.$3.isNotEmpty) _schoolKind = byCode.$3;
        await _persistProfile();
        return byCode;
      }
    }
    return null;
  }

  /// Searches Direct Comcigan (`comci.net:4082/st`) FIRST, then Comcigan worker proxy,
  /// for a school code given [schoolName].
  Future<int> _searchComciganSchoolCode(String schoolName) async {
    final trimmed = schoolName.trim();
    if (trimmed.isEmpty) return 0;
    // 1. Direct Comcigan (PRIMARY on native; skip on Web due to CORS)
    if (!kIsWeb) {
      final directCode = await _comciganClient.searchSchoolCode(trimmed);
      if (directCode > 0) return directCode;
    }
    // 2. Cloudflare Worker proxy (Secondary)
    try {
      final uri = Uri.parse(
        '$_comciganBaseUrl/api/comcigan/search?school=${Uri.encodeQueryComponent(trimmed)}',
      );
      final resp = await _comciganHttpGet(uri);
      if (!isComciganJsonResponse(resp)) return 0;
      final decoded = jsonDecode(resp.body);

      List<dynamic> candidates = const [];
      if (decoded is List) {
        candidates = decoded;
      } else if (decoded is Map<String, dynamic>) {
        final rawList = decoded['schools'] ??
            decoded['results'] ??
            decoded['학교검색'] ??
            decoded['data'];
        if (rawList is List) {
          candidates = rawList;
        } else if (decoded['code'] != null) {
          return _parseIntValue(decoded['code']);
        }
      }

      for (final item in candidates) {
        if (item is Map) {
          final code = _parseIntValue(item['code'] ?? item['schoolCode'] ?? item['id']);
          if (code > 0) return code;
        } else if (item is List && item.length >= 4) {
          final code = _parseIntValue(item[3]);
          if (code > 0) return code;
        }
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return 0;
  }

  /// Launches Bodock Teacher Google OAuth (defaults to [BodockDomains.loginPortalBaseUrl];
  /// callers such as `apps/bodock_class` may pass [BodockDomains.loginPortalFallbackUrl])
  /// with a local loopback callback server (`127.0.0.1:1217`, fallback ephemeral port),
  /// persists teacher credentials, and auto-runs [lookupSchoolById] when `schoolId` is returned.
  Future<BodockTeacherAuthResult> startTeacherGoogleLogin({
    Duration timeout = const Duration(minutes: 3),
    String? loginPortalBaseUrl,
  }) async {
    final oauthBaseUrl = (loginPortalBaseUrl ?? '').trim().isNotEmpty
        ? loginPortalBaseUrl!.trim().replaceFirst(RegExp(r'/+$'), '')
        : _teacherOAuthBaseUrl;
    if (kIsWeb) {
      final baseUri = Uri.base;
      final cleanRedirectUri = Uri(
        scheme: baseUri.scheme,
        userInfo: baseUri.userInfo,
        host: baseUri.host,
        port: baseUri.hasPort ? baseUri.port : null,
        path: baseUri.path,
      );
      final redirect = Uri.encodeComponent(cleanRedirectUri.toString());
      final webLoginUrl =
          '$oauthBaseUrl/?role=teacher&target=web&redirect=$redirect';
      final payload = await bodockWebStartGoogleOAuth(
        webLoginUrl,
        timeout: timeout,
        usePopup: true,
      );
      if (payload == null) {
        return const BodockTeacherAuthResult(
          success: false,
          error: 'Google 로그인이 취소되었거나 완료되지 않았습니다.',
        );
      }
      if (payload['redirecting'] == 'true') {
        return const BodockTeacherAuthResult(
          success: false,
          error: 'Google 로그인 페이지로 이동 중입니다. 로그인을 완료해 주세요.',
        );
      }
      if ((payload['error'] ?? '').isNotEmpty) {
        return BodockTeacherAuthResult(
          success: false,
          error: payload['error'],
        );
      }
      final email = (payload['email'] ?? '').trim();
      final token = (payload['token'] ?? payload['access_token'] ?? '').trim();
      final authCreds = _parseTeacherAuthCredentials(payload);
      if (email.isEmpty || token.isEmpty) {
        return const BodockTeacherAuthResult(
          success: false,
          error: 'Google 계정 이메일 또는 Drive 인증 토큰을 받지 못했습니다. 다시 로그인해 주세요.',
        );
      }
      return _applyTeacherOAuthPayload(
        token: token,
        email: email,
        idToken: authCreds.idToken,
        uid: authCreds.uid,
        teacherName: (payload['name'] ?? payload['teacherName'] ?? '').trim(),
        schoolId: (payload['schoolId'] ?? '').trim().toLowerCase(),
        schoolName: (payload['schoolName'] ?? '').trim(),
        teacherId: (payload['teacherId'] ?? '').trim(),
        schoolCode: (payload['schoolCode'] ?? '').trim(),
        grade: int.tryParse((payload['grade'] ?? '').trim()),
        classNum: int.tryParse(
          (payload['classNum'] ?? payload['classNo'] ?? '').trim(),
        ),
        cafeteriaNum: (payload['cafeteriaNum'] ?? '').trim(),
        roomId: (payload['roomId'] ?? '').trim(),
      );
    }

    HttpServer? server;
    try {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 1217);
      } catch (_) {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      }

      final oauthState = _randomHex(16);
      final authUrl =
          '$oauthBaseUrl/?target=win&port=${server.port}&state=$oauthState';
      final launcher = teacherOAuthBrowserLauncherOverride;
      bool launched;
      String? launchError;
      if (launcher != null) {
        launched = await launcher(authUrl);
        launchError = kBodockExternalBrowserUnavailableMessage;
      } else {
        final launchRes = await BodockExternalBrowserLauncher.launchUrl(authUrl);
        launched = launchRes.launched;
        launchError = launchRes.errorMessage ?? kBodockExternalBrowserUnavailableMessage;
      }
      if (!launched) {
        return BodockTeacherAuthResult(
          success: false,
          error: launchError,
        );
      }

      final completer = Completer<BodockTeacherAuthResult>();
      final boundPort = server.port;
      final sub = server.listen((HttpRequest req) async {
        final reqHost = (req.headers.value(HttpHeaders.hostHeader) ?? '').trim().toLowerCase();
        final validLoopbackHost = reqHost == '127.0.0.1:$boundPort' ||
            reqHost == 'localhost:$boundPort';
        final reqOrigin = (req.headers.value('origin') ?? '').trim();
        final allowedLoopbackOrigin = reqOrigin.isEmpty ||
            reqOrigin == BodockDomains.loginPortalBaseUrl ||
            BodockDomains.legacyExternalAliases.entries.any(
              (entry) =>
                  entry.value == BodockDomains.loginPortalBaseUrl &&
                  reqOrigin == 'https://${entry.key}',
            ) ||
            reqOrigin == 'http://127.0.0.1:$boundPort' ||
            reqOrigin == 'http://localhost:$boundPort';
        if (!validLoopbackHost || !allowedLoopbackOrigin) {
          req.response
            ..statusCode = HttpStatus.forbidden
            ..headers.set('X-Content-Type-Options', 'nosniff')
            ..headers.set('Cache-Control', 'no-store');
          await req.response.close();
          return;
        }
        if (reqOrigin.isNotEmpty) {
          req.response.headers.set('Access-Control-Allow-Origin', reqOrigin);
          req.response.headers.set('Vary', 'Origin');
        }
        req.response.headers
            .set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
        req.response.headers
            .set('Access-Control-Allow-Headers', 'Content-Type');
        req.response.headers.set('X-Content-Type-Options', 'nosniff');
        req.response.headers.set('Cache-Control', 'no-store');

        if (req.method.toUpperCase() == 'OPTIONS') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          return;
        }

        final path = req.uri.path;
        if (!path.endsWith('/oauth-callback') && !path.endsWith('/callback')) {
          req.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.text
            ..write('Bodock OAuth listener active.');
          await req.response.close();
          return;
        }

        final q = req.uri.queryParameters;
        final returnedState = (q['state'] ?? '').trim();
        if (!BodockRootBridge.constantTimeEquals(returnedState, oauthState)) {
          req.response
            ..statusCode = HttpStatus.forbidden
            ..headers.contentType = ContentType.text
            ..write('Invalid OAuth state.');
          await req.response.close();
          return;
        }
        final authStatus = (q['auth'] ?? '').trim().toLowerCase();
        final token = (q['token'] ?? q['access_token'] ?? '').trim();
        final authCreds = _parseTeacherAuthCredentials(q);
        final email = (q['email'] ?? '').trim();
        final teacherName = (q['teacherName'] ?? q['name'] ?? '').trim();
        final schoolId = (q['schoolId'] ?? '').trim().toLowerCase();
        final schoolName = (q['schoolName'] ?? '').trim();
        final teacherId = (q['teacherId'] ?? '').trim();
        final schoolCode = (q['schoolCode'] ?? '').trim();
        final grade = int.tryParse((q['grade'] ?? '').trim());
        final classNum =
            int.tryParse((q['classNum'] ?? q['classNo'] ?? '').trim());
        final cafeteriaNum = (q['cafeteriaNum'] ?? '').trim();
        final roomId = (q['roomId'] ?? '').trim();

        final ok = email.isNotEmpty &&
            (authStatus == 'success' ||
                (authStatus.isEmpty && token.isNotEmpty));

        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(_buildOAuthCallbackHtml(
            success: ok,
            teacherName: teacherName.isNotEmpty ? teacherName : email,
            schoolName: schoolName.isNotEmpty ? schoolName : schoolId,
          ));
        await req.response.close();

        if (!completer.isCompleted) {
          if (ok) {
            completer.complete(
              BodockTeacherAuthResult(
                success: true,
                token: token,
                idToken: authCreds.idToken,
                uid: authCreds.uid,
                email: email,
                teacherName: teacherName,
                schoolId: schoolId,
                schoolName: schoolName,
                teacherId: teacherId,
                schoolCode: schoolCode,
                grade: grade,
                classNum: classNum,
                cafeteriaNum: cafeteriaNum,
                roomId: roomId,
              ),
            );
          } else {
            completer.complete(
              BodockTeacherAuthResult(
                success: false,
                error: q['error'] ?? '교사 Google 로그인이 취소되었거나 실패했습니다.',
              ),
            );
          }
        }
      });

      BodockTeacherAuthResult result;
      try {
        result = await completer.future.timeout(timeout);
      } on TimeoutException {
        result = const BodockTeacherAuthResult(
          success: false,
          error: 'Google 로그인 응답 시간이 초과되었습니다. 다시 시도해 주세요.',
        );
      } finally {
        await sub.cancel();
      }

      if (!result.success) {
        return result;
      }

      return await _applyTeacherOAuthPayload(
        token: result.token,
        email: result.email,
        idToken: result.idToken,
        uid: result.uid,
        teacherName: result.teacherName,
        schoolId: result.schoolId,
        schoolName: result.schoolName,
        teacherId: result.teacherId,
        schoolCode: result.schoolCode,
        grade: result.grade,
        classNum: result.classNum,
        cafeteriaNum: result.cafeteriaNum,
        roomId: result.roomId,
      );
    } catch (e) {
      return BodockTeacherAuthResult(
        success: false,
        error: '교사 Google 로그인 중 오류가 발생했습니다: $e',
      );
    } finally {
      try {
        await server?.close(force: true);
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }
  }

  Future<BodockTeacherAuthResult> _applyTeacherOAuthPayload({
    required String token,
    required String email,
    dynamic idToken = '',
    dynamic uid = '',
    String teacherName = '',
    String schoolId = '',
    String schoolName = '',
    String teacherId = '',
    String schoolCode = '',
    int? grade,
    int? classNum,
    String cafeteriaNum = '',
    String roomId = '',
  }) async {
    _userRole = 'teacher';
    _teacherDriveToken = token;
    final authCreds = _parseTeacherAuthCredentials(<String, dynamic>{
      'idToken': idToken,
      'uid': uid,
    });
    _teacherAuthIdToken = authCreds.idToken;
    _teacherAuthUid = authCreds.uid;
    _teacherEmail = email;
    _teacherName = teacherName;
    // Propagate teacher Google OAuth credentials directly to Google Drive sync.
    if (token.isNotEmpty) {
      _cloudDriveToken = token;
    }
    if (email.isNotEmpty) {
      _cloudTeacherEmail = email;
    }
    if (schoolId.isNotEmpty) _schoolId = schoolId;
    if (schoolName.isNotEmpty) _schoolName = schoolName;
    if (teacherId.isNotEmpty) _teacherId = teacherId;
    if (schoolCode.isNotEmpty) {
      _schoolCode = schoolCode;
      if (_sdSchulCode.isEmpty) _sdSchulCode = schoolCode;
    }
    if (grade != null && grade > 0) _grade = grade;
    if (classNum != null && classNum > 0) {
      _classNo = classNum;
    }
    if (cafeteriaNum.isNotEmpty) _cafeteriaNum = cafeteriaNum;
    if (roomId.isNotEmpty) {
      _roomId = roomId;
      _dedicatedRoom = true;
    }

    await _setAuthSessionKv({
      'accessToken': _teacherDriveToken,
      'idToken': _teacherAuthIdToken,
      'teacherUid': _teacherAuthUid,
      'email': _teacherEmail,
      'teacherName': _teacherName,
      'teacherId': _teacherId,
      'schoolId': _schoolId,
      'schoolName': _schoolName,
      'schoolCode': _schoolCode,
      'grade': _grade,
      'classNum': _classNo,
      'cafeteriaNum': _cafeteriaNum,
      'roomId': _roomId,
      'provider': 'bodock-teacher-oauth',
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });

    BodockSchoolLookupResult? lookup;
    if (schoolId.isNotEmpty) {
      lookup = await lookupSchoolById(schoolId);
      if (_schoolName.isEmpty && schoolName.isNotEmpty) {
        _schoolName = schoolName;
      }
    }

    await _persistProfile();
    notifyListeners();

    return BodockTeacherAuthResult(
      success: true,
      token: _teacherDriveToken,
      idToken: _teacherAuthIdToken,
      uid: _teacherAuthUid,
      email: _teacherEmail,
      teacherName: _teacherName,
      schoolId: _schoolId,
      schoolName: _schoolName,
      teacherId: _teacherId,
      schoolCode: _schoolCode,
      grade: _grade,
      classNum: _classNo,
      cafeteriaNum: _cafeteriaNum,
      roomId: _roomId,
      schoolLookup: lookup,
    );
  }

  /// Test seam for BDK-R61-01: applies a teacher OAuth payload with the same
  /// credential normalization as the loopback/web callback paths.
  @visibleForTesting
  Future<BodockTeacherAuthResult> applyTeacherOAuthPayloadForTest({
    required String token,
    required String email,
    dynamic idToken = '',
    dynamic uid = '',
  }) =>
      _applyTeacherOAuthPayload(
        token: token,
        email: email,
        idToken: idToken,
        uid: uid,
      );

  /// Opens an external allowed URL in the OS default browser (Windows/Android/macOS/Linux).
  Future<bool> openExternalUrl(String url) => _launchExternalBrowser(url);

  /// Relays a `bodock://` / `boardest://` deep link or falls back to [openExternalUrl]
  /// after enforcing [BodockUrlPolicy].
  Future<bool> openDeepLink(String url, {String? fallbackUrl}) async {
    final sanitizedPrimary = BodockUrlPolicy.sanitizeExternalUrl(url);
    final sanitizedFallback = fallbackUrl == null
        ? null
        : BodockUrlPolicy.sanitizeExternalUrl(fallbackUrl);
    if (sanitizedPrimary != null &&
        BodockUrlPolicy.isDeepLinkUrl(sanitizedPrimary)) {
      final relay = syscalls.onOpenDeepLink;
      if (relay != null) {
        final handled = await relay(
          sanitizedPrimary,
          fallbackUrl: sanitizedFallback,
        );
        if (handled) return true;
      }
      if (sanitizedFallback != null) {
        return openExternalUrl(sanitizedFallback);
      }
      return openExternalUrl(sanitizedPrimary);
    }
    final resolved = BodockUrlPolicy.resolveDeepLinkUrl(
      url,
      fallbackUrl: fallbackUrl,
    );
    if (resolved == null) return false;
    return openExternalUrl(resolved);
  }

  static Future<bool> _launchExternalBrowser(String url) async {
    final res = await BodockExternalBrowserLauncher.launchUrl(url);
    if (!res.launched && res.errorMessage != null) {
      debugPrint('[BodockModuleManager] external browser launch failed: ${res.errorMessage}');
    }
    return res.launched;
  }

  static String _buildOAuthCallbackHtml({
    required bool success,
    required String teacherName,
    required String schoolName,
  }) {
    final safeTeacher = const HtmlEscape().convert(teacherName);
    final safeSchool = const HtmlEscape().convert(schoolName);
    final title = success ? 'Boardest 교사 로그인 완료' : '로그인 실패';
    final desc = success
        ? '${safeTeacher.isNotEmpty ? '$safeTeacher 선생님, ' : ''}Bodock 연결이 완료되었습니다'
            '${safeSchool.isNotEmpty ? ' ($safeSchool)' : ''}. 이 창을 닫고 Bodock으로 돌아가세요.'
        : '교사 계정 인증에 실패했습니다. Bodock 앱에서 다시 시도해 주세요.';
    return '''
<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <title>$title</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #090d16; color: #f8fafc; display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; }
    .card { background: #111827; border: 1px solid #1f2937; border-radius: 16px; padding: 32px; max-width: 440px; text-align: center; }
    h1 { color: ${success ? '#00f5d4' : '#f87171'}; font-size: 20px; margin: 0 0 12px; }
    p { color: #cbd5e1; font-size: 14px; line-height: 1.6; margin: 0; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$desc</p>
  </div>
</body>
</html>
''';
  }

  /// Convenience helper for Home Widgets to fetch & cache today/tomorrow NEIS meal.
  Future<Map<String, dynamic>> fetchMeal({
    int offsetDays = 0,
    String? ymd,
    String? mealCode,
    bool forceRefresh = false,
  }) async {
    final res = await syscalls.ipcCall('sys-neis', 'getMeal', {
      'offsetDays': offsetDays,
      'ymd': ?ymd,
      'mealCode': ?mealCode,
      if (forceRefresh) 'forceRefresh': true,
    });
    if (res is Map<String, dynamic>) return res;
    if (res is Map) return Map<String, dynamic>.from(res);
    return <String, dynamic>{};
  }

  /// Convenience helper for Home Widgets to fetch & cache Comcigan timetable.
  Future<Map<String, dynamic>> fetchTimetable({
    int? grade,
    int? classNo,
    int offset = 0,
    int? weekday,
    bool forceRefresh = false,
  }) async {
    final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {
      'grade': ?grade,
      'classNo': ?classNo,
      'offset': offset,
      'weekday': ?weekday,
      if (forceRefresh) 'forceRefresh': true,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Refreshes today's timetable, today's meal, and tomorrow's meal caches in parallel.
  Future<void> refreshSchoolWidgets({bool forceRefresh = true}) async {
    await Future.wait([
      fetchTimetable(forceRefresh: forceRefresh),
      fetchMeal(offsetDays: 0),
      fetchMeal(offsetDays: 1),
    ]);
  }

  /// Fetches Boardest user settings from Firestore (`users/{email}`) and hydrates
  /// compatible local fields (`timeSettings`, `cafeteriaNum`, `teacherId`, `dedicatedRoom`, `roomId`).
  /// Fails gracefully (returns `null`) when offline or when the document does not exist (404).
  Future<Map<String, dynamic>?> restoreBoardestUserSettings() async {
    final sid = _schoolId.trim().toLowerCase();
    if (sid.isEmpty) return null;

    final prefix = (_dedicatedRoom && _roomId.trim().isNotEmpty)
        ? _roomId.trim()
        : '$_grade${_classNo.toString().padLeft(2, '0')}';
    final email = '$prefix@$sid.boardest.local';

    try {
      final uri = Uri.parse(
        '$_firestoreUsersBaseUrl/${Uri.encodeComponent(email)}',
      );
      final resp = await bodockHttpGet(uri, timeout: const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;

      final doc = jsonDecode(resp.body);
      if (doc is! Map<String, dynamic>) return null;
      final fields = doc['fields'] as Map<String, dynamic>? ?? const {};

      Map<String, dynamic>? parsedSettings;
      final rawSettingsJson = _extractFirestoreValue(fields['settingsJson']);
      if (rawSettingsJson is String && rawSettingsJson.trim().isNotEmpty) {
        final decoded = jsonDecode(rawSettingsJson);
        if (decoded is Map) {
          parsedSettings =
              decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } else if (rawSettingsJson is Map) {
        parsedSettings =
            rawSettingsJson.map((k, v) => MapEntry(k.toString(), v));
      } else if (fields.isNotEmpty) {
        parsedSettings = <String, dynamic>{};
        fields.forEach((k, v) {
          parsedSettings![k] = _extractFirestoreValue(v);
        });
      }

      if (parsedSettings == null || parsedSettings.isEmpty) return null;

      var changed = false;
      final rawTs = parsedSettings['timeSettings'];
      if (rawTs is Map) {
        final mergedTs = Map<String, dynamic>.from(_timeSettings);
        for (final key in _allTimeSettingsKeys) {
          if (rawTs.containsKey(key) && rawTs[key] != null) {
            mergedTs[key] = rawTs[key];
            changed = true;
          }
        }
        _timeSettings = mergedTs;
      }

      final caf = parsedSettings['cafeteriaNum']?.toString().trim();
      if (caf != null && caf.isNotEmpty) {
        _cafeteriaNum = caf;
        changed = true;
      }

      final tid = parsedSettings['teacherId']?.toString().trim();
      if (tid != null && tid.isNotEmpty) {
        _teacherId = tid;
        changed = true;
      }

      if (parsedSettings['dedicatedRoom'] is bool) {
        _dedicatedRoom = parsedSettings['dedicatedRoom'] as bool;
        changed = true;
      }

      final rid = parsedSettings['roomId']?.toString().trim();
      if (rid != null && rid.isNotEmpty) {
        _roomId = rid;
        changed = true;
      }

      if (changed) {
        await _persistProfile();
        _safeNotifyListeners();
      }
      return parsedSettings;
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] profile settings parse failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  /// Saves the Boardest-style OOBE profile to SharedPreferences (`bodock_oobe_profile_v1`)
  /// and syncs it with the `sys-school` IPC service.
  Future<void> saveOobeProfile({
    required String role,
    required String schoolId,
    String schoolName = '',
    int grade = 1,
    int classNo = 1,
    int? comciganCode,
    String? atptCode,
    String? sdSchulCode,
    String? schoolCode,
    String? schoolKind,
    Map<String, dynamic>? timeSettings,
    String? teacherDriveToken,
    String? teacherEmail,
    String? teacherName,
    bool? dedicatedRoom,
    String? roomId,
    String? cafeteriaNum,
    String? teacherId,
  }) async {
    final prevRole = _userRole;
    final prevSchoolId = _schoolId;
    final prevGrade = _grade;
    final prevClassNo = _classNo;
    _userRole = validRoles.contains(role) ? role : 'class';
    _schoolId = schoolId.trim().toLowerCase();
    if (schoolName.trim().isNotEmpty || _schoolName.isEmpty) {
      _schoolName = schoolName.trim();
    }
    _grade = grade < 1 ? 1 : grade;
    _classNo = classNo < 1 ? 1 : classNo;
    if (comciganCode != null) _comciganCode = comciganCode;
    if (atptCode != null) _atptCode = atptCode.trim();
    if (sdSchulCode != null) _sdSchulCode = sdSchulCode.trim();
    if (schoolCode != null) _schoolCode = schoolCode.trim();
    if (schoolKind != null) _schoolKind = schoolKind.trim();
    if (timeSettings != null) _timeSettings = Map<String, dynamic>.from(timeSettings);
    if (teacherDriveToken != null) _teacherDriveToken = teacherDriveToken.trim();
    if (teacherEmail != null) _teacherEmail = teacherEmail.trim();
    if (teacherName != null) _teacherName = teacherName.trim();
    if (dedicatedRoom != null) _dedicatedRoom = dedicatedRoom;
    if (roomId != null) _roomId = roomId.trim();
    if (cafeteriaNum != null && cafeteriaNum.trim().isNotEmpty) {
      _cafeteriaNum = cafeteriaNum.trim();
    }
    if (teacherId != null) _teacherId = teacherId.trim();
    _oobeCompleted = true;

    if (prevSchoolId.isNotEmpty &&
        (prevRole != _userRole ||
            prevSchoolId != _schoolId ||
            prevGrade != _grade ||
            prevClassNo != _classNo)) {
      _onClassroomIdentityChanged();
    }
    await _persistProfile();
    notifyListeners();
    unawaited(restoreBoardestUserSettings());
  }

  /// Updates and persists bell schedule ([BodockTimeSettings]) without
  /// modifying school identity or OOBE fields.
  Future<void> saveTimeSettings(Map<String, dynamic> timeSettings) async {
    _timeSettings = Map<String, dynamic>.from(timeSettings);
    await _persistProfile();
    notifyListeners();
  }

  /// Resets the persisted OOBE profile so the OOBE wizard runs again on next boot.
  Future<void> resetOobe() async {
    _userRole = _defaultUserRole;
    _schoolId = '';
    _schoolName = '';
    _comciganCode = 0;
    _atptCode = '';
    _sdSchulCode = '';
    _schoolCode = '';
    _schoolKind = '';
    _timeSettings = {};
    _bootRefreshTriggered = false;
    _grade = 1;
    _classNo = 1;
    _teacherDriveToken = '';
    _teacherEmail = '';
    _teacherName = '';
    _teacherAuthIdToken = '';
    _teacherAuthUid = '';
    _dedicatedRoom = false;
    _roomId = '';
    _cafeteriaNum = '1';
    _teacherId = '';
    _oobeCompleted = false;
    _cachedTodayTimetable = null;
    _cachedTodayMeal = null;
    _cachedTomorrowMeal = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_oobeProfilePrefKey);
    await prefs.remove(_cacheTodayTimetablePrefKey);
    await prefs.remove(_cacheTodayMealPrefKey);
    await prefs.remove(_cacheTomorrowMealPrefKey);
    _onClassroomIdentityChanged();
    stopClassroomAlertPolling();
    stopClassTasksSync();
    await syscalls.kvRemove('sys-school', _sysSchoolProfileKvKey);
    await _removeAuthSessionKv();
    notifyListeners();
  }

  static final RegExp _sha256HexRe = RegExp(r'^[0-9a-fA-F]{64}$');

  static String? _normalizeSha256(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.toLowerCase().startsWith('sha256:')) {
      trimmed = trimmed.substring('sha256:'.length).trim();
    }
    if (!_sha256HexRe.hasMatch(trimmed)) return null;
    return trimmed.toLowerCase();
  }

  static final RegExp _validSemverRe = RegExp(
    r'^[vV]?\d+(?:\.\d+){1,3}(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$',
  );

  /// Returns `true` iff [raw] is a syntactically valid semantic version string.
  static bool isValidSemver(String raw) => _validSemverRe.hasMatch(raw.trim());

  /// Returns `true` iff [remote] and [local] are the same semantic version of a
  /// trusted official module (`sysmod` or `firstmod`, never 3rd-party) AND both
  /// carry valid 64-hex SHA-256 digests that differ.
  static bool isTrustedSameVersionHashUpdate(
    BodockModuleManifest remote,
    BodockModuleManifest local,
  ) {
    if (remote.isThirdParty || local.isThirdParty) return false;
    if (!isValidSemver(remote.version) || !isValidSemver(local.version)) {
      return false;
    }
    final isTrustedLayer = remote.layer == BodockLayer.sysmod ||
        remote.layer == BodockLayer.firstmod ||
        local.layer == BodockLayer.sysmod ||
        local.layer == BodockLayer.firstmod;
    if (!isTrustedLayer) return false;
    if (isNewerVersion(remote.version, local.version) ||
        isNewerVersion(local.version, remote.version)) {
      return false;
    }
    final remoteSha = _normalizeSha256(remote.sha256);
    final localSha = _normalizeSha256(local.sha256);
    if (remoteSha == null || localSha == null) return false;
    return remoteSha != localSha;
  }

  /// Returns `true` iff [manifest] delivers a downloadable binary package
  /// (`.BDM` or legacy `.bodock`/`.zip` archive) that requires a valid 64-hex
  /// SHA-256 digest before update detection or installation.
  static bool requiresVerifiedPackageSha256(BodockModuleManifest manifest) {
    if (manifest.isBdmPackage) {
      return true;
    }
    final downloadUrl = manifest.downloadUrl?.trim() ?? '';
    final webUrl = manifest.url?.trim() ?? '';
    if (downloadUrl.isNotEmpty && webUrl.isEmpty) {
      return true;
    }
    return false;
  }

  /// Returns `true` iff [remote] should be offered as an update over [local]
  /// (either strictly newer semver, or a trusted official same-version SHA-256 change).
  /// Rejects pending entries, malformed remote versions, malformed SHA-256 digests,
  /// and missing/blank SHA-256 digests on downloadable package modules.
  static bool hasAvailableModuleUpdate(
    BodockModuleManifest remote,
    BodockModuleManifest local,
  ) {
    if (remote.isPending) return false;
    if (!isValidSemver(remote.version)) return false;
    final rawRemoteSha = remote.sha256?.trim();
    final normalizedRemoteSha = _normalizeSha256(rawRemoteSha);
    if (rawRemoteSha != null &&
        rawRemoteSha.isNotEmpty &&
        normalizedRemoteSha == null) {
      return false;
    }
    if (requiresVerifiedPackageSha256(remote) && normalizedRemoteSha == null) {
      return false;
    }
    return isNewerVersion(remote.version, local.version) ||
        isTrustedSameVersionHashUpdate(remote, local);
  }

  /// Semantic version comparison: returns `true` iff [remote] is strictly newer than [local].
  static bool isNewerVersion(String remote, String local) {
    final rem = _parseSemver(remote);
    final loc = _parseSemver(local);

    final maxLen =
        rem.core.length > loc.core.length ? rem.core.length : loc.core.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < rem.core.length ? rem.core[i] : 0;
      final l = i < loc.core.length ? loc.core[i] : 0;
      if (r != l) return r > l;
    }

    // Release version (no pre-release tag) is newer than pre-release of same core.
    if (rem.preRelease == null && loc.preRelease != null) return true;
    if (rem.preRelease != null && loc.preRelease == null) return false;
    if (rem.preRelease != null && loc.preRelease != null) {
      final cmp = _comparePreRelease(rem.preRelease!, loc.preRelease!);
      if (cmp != 0) return cmp > 0;
    }

    // Compare optional numeric build metadata (e.g. 1.0.0+2 > 1.0.0+1).
    if (rem.buildNumber != null && loc.buildNumber != null) {
      return rem.buildNumber! > loc.buildNumber!;
    }
    return false;
  }

  static final RegExp _digitsOnlyRe = RegExp(r'^\d+$');

  static int _comparePreRelease(String a, String b) {
    final aParts = a
        .split('.')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final bParts = b
        .split('.')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final minLen =
        aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < minLen; i++) {
      final ap = aParts[i];
      final bp = bParts[i];
      final aNum = _digitsOnlyRe.hasMatch(ap) ? BigInt.tryParse(ap) : null;
      final bNum = _digitsOnlyRe.hasMatch(bp) ? BigInt.tryParse(bp) : null;
      if (aNum != null && bNum != null) {
        if (aNum != bNum) return aNum.compareTo(bNum);
      } else if (aNum != null && bNum == null) {
        return -1;
      } else if (aNum == null && bNum != null) {
        return 1;
      } else {
        final cmp = ap.toLowerCase().compareTo(bp.toLowerCase());
        if (cmp != 0) return cmp;
      }
    }
    return aParts.length.compareTo(bParts.length);
  }

  static _ParsedSemver _parseSemver(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    int? buildNum;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      buildNum = int.tryParse(cleaned.substring(plusIdx + 1).trim());
      cleaned = cleaned.substring(0, plusIdx);
    }
    String? preRelease;
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      final candidate = cleaned.substring(dashIdx + 1).trim();
      preRelease = candidate.isEmpty ? null : candidate;
      cleaned = cleaned.substring(0, dashIdx);
    }
    final core = cleaned.split('.').map((part) {
      final parsed = int.tryParse(part.trim()) ?? 0;
      return parsed < 0 ? 0 : parsed;
    }).toList();
    while (core.length < 3) {
      core.add(0);
    }
    return _ParsedSemver(core, preRelease, buildNum);
  }

  Future<void> setCustomIconPath(String targetId, String? filePath) async {
    if (filePath == null || filePath.isEmpty) {
      _customIconPaths.remove(targetId);
    } else {
      _customIconPaths[targetId] = filePath;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customIconsPrefKey, jsonEncode(_customIconPaths));
    notifyListeners();
  }

  /// Initializes local state from SharedPreferences and triggers background
  /// school widget refresh when school profile data is present.
  Future<void> initialize() => loadLocalState();

  /// Lightweight read-only local state loader for standalone OS module
  /// sub-windows (`--module=<id>`). Reads global `SharedPreferences` keys
  /// without mutating global keys or triggering background widget refreshes,
  /// preventing concurrent write collisions with the main launcher process.
  Future<void> loadLocalStateForSubWindow({String? roleOverride}) async {
    final prefs = await BodockSafePrefsGuard.safeGetInstance();
    if (prefs != null) {
      _lowSpecMode = prefs.getBool(_lowSpecModePrefKey) ?? false;
      final raw = prefs.getString(_installedPrefKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          for (final m in BodockModuleManifest.decodeList(raw)) {
            final existing = _installed[m.id];
            if (existing == null || isNewerVersion(m.version, existing.version)) {
              _installed[m.id] = m;
            }
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] corrupt installed prefs, backing up: $err');
          try {
            await prefs.setString('${_installedPrefKey}_corrupt_bak', raw);
          } catch (bakErr) {
            debugPrint('[BodockModuleManager] corrupt prefs backup failed: $bakErr');
          }
        }
      }
      if (!isStandalone) {
        // Sub-window is read-only for global prefs keys: seed in memory only.
        _ensureCoreSystemServicesRegistered();
      }
      final rawIcons = prefs.getString(_customIconsPrefKey);
      if (rawIcons != null && rawIcons.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawIcons) as Map<String, dynamic>;
          decoded.forEach((k, v) {
            if (v is String) _customIconPaths[k] = v;
          });
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      final rawOobe = prefs.getString(_oobeProfilePrefKey);
      if (rawOobe != null && rawOobe.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawOobe) as Map<String, dynamic>;
          final role = decoded['role']?.toString() ?? _defaultUserRole;
          _userRole = validRoles.contains(role) ? role : _defaultUserRole;
          _schoolId = decoded['schoolId']?.toString() ?? '';
          _schoolName = decoded['schoolName']?.toString() ?? '';
          _comciganCode = _parseIntValue(decoded['comciganCode']);
          _atptCode = decoded['atptCode']?.toString() ?? '';
          _sdSchulCode = decoded['sdSchulCode']?.toString() ?? '';
          _schoolKind = decoded['schoolKind']?.toString() ?? '';
          if (decoded['timeSettings'] is Map) {
            _timeSettings = Map<String, dynamic>.from(
              decoded['timeSettings'] as Map,
            );
          }
          final parsedGrade = _parseIntValue(decoded['grade']);
          final parsedClass = _parseIntValue(decoded['classNo']);
          _grade = parsedGrade > 0 ? parsedGrade : 1;
          _classNo = parsedClass > 0 ? parsedClass : 1;
          _teacherDriveToken = decoded['teacherDriveToken']?.toString() ?? '';
          _teacherEmail = decoded['teacherEmail']?.toString() ?? '';
          _teacherName = decoded['teacherName']?.toString() ?? '';
          _teacherAuthIdToken = _cleanTeacherAuthCredential(
            decoded['teacherAuthIdToken'],
          );
          _teacherAuthUid = _cleanTeacherAuthCredential(
            decoded['teacherAuthUid'],
          );
          _dedicatedRoom = decoded['dedicatedRoom'] == true;
          _roomId = decoded['roomId']?.toString() ?? '';
          final savedCafeteria = decoded['cafeteriaNum']?.toString().trim() ?? '';
          _cafeteriaNum = savedCafeteria.isNotEmpty ? savedCafeteria : '1';
          _teacherId = decoded['teacherId']?.toString() ?? '';
          _schoolCode = decoded['schoolCode']?.toString() ?? '';
          final parsedOobe = parseOobeCompletedFlag(decoded['oobeCompleted']);
          _oobeCompleted = parsedOobe ?? _resolveLegacyOobeFallback(prefs);
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      } else if (_resolveLegacyOobeFallback(prefs)) {
        _oobeCompleted = true;
      }

      final loadedTimetable =
          _decodeCachedMap(prefs.getString(_cacheTodayTimetablePrefKey));
      if (loadedTimetable != null &&
          isTimetableCacheWeekStale(loadedTimetable, _currentNow())) {
        // BDK-R39-01: Read-only sub-window loader must never mutate global prefs.
        _cachedTodayTimetable = null;
      } else {
        _cachedTodayTimetable =
            _reconcileTimetableCacheForDate(loadedTimetable, _currentNow());
      }
      _cachedTodayMeal =
          _decodeCachedMap(prefs.getString(_cacheTodayMealPrefKey));
      _cachedTomorrowMeal =
          _decodeCachedMap(prefs.getString(_cacheTomorrowMealPrefKey));
      await _ensureTbpLinksLoaded(prefs, allowMigrationWrite: false);
    }

    if (roleOverride != null && validRoles.contains(roleOverride)) {
      _userRole = roleOverride;
    }

    if (_teacherDriveToken.isNotEmpty &&
        (_cloudDriveToken == null || _cloudDriveToken!.isEmpty)) {
      _cloudDriveToken = _teacherDriveToken;
    }
    if (_teacherEmail.isNotEmpty &&
        (_cloudTeacherEmail == null || _cloudTeacherEmail!.isEmpty)) {
      _cloudTeacherEmail = _teacherEmail;
    }

    _registerBuiltInBridgeServices();
    await _ensureEvcRuntimeAttached(readOnly: true);
    if (_disposed) return;
    notifyListeners();
  }

  Future<void> loadLocalState() async {
    final prefs = await BodockSafePrefsGuard.safeGetInstance();
    if (prefs != null) {
      await _loadCurationPrefs(prefs);
      _lowSpecMode = prefs.getBool(_lowSpecModePrefKey) ?? false;
      final raw = prefs.getString(_installedPrefKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          for (final m in BodockModuleManifest.decodeList(raw)) {
            final existing = _installed[m.id];
            if (existing == null || isNewerVersion(m.version, existing.version)) {
              _installed[m.id] = m;
            }
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      final rawUninstalled = prefs.getStringList(_uninstalledPrefKey);
      if (rawUninstalled != null) {
        _userUninstalledIds
          ..clear()
          ..addAll(rawUninstalled.map(BodockModuleIds.canonicalize));
      }
      final rawRecovery = prefs.getString(_recoveryJournalPrefKey);
      _recoveryJournal.clear();
      if (rawRecovery != null && rawRecovery.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawRecovery);
          if (decoded is Map) {
            for (final e in decoded.entries) {
              final rawKey = e.key;
              final rawVal = e.value;
              if (rawKey is String &&
                  rawKey.trim().isNotEmpty &&
                  rawVal is Map) {
                final sanitizedEntry = <String, dynamic>{};
                for (final sub in rawVal.entries) {
                  if (sub.key is String) {
                    sanitizedEntry[sub.key as String] = sub.value;
                  }
                }
                _recoveryJournal[BodockModuleIds.canonicalize(rawKey)] =
                    sanitizedEntry;
              }
            }
          }
        } catch (err) {
          debugPrint(
            '[BodockModuleManager] recovery journal parse failed: ${BodockErrorSanitizer.sanitize(err)}',
          );
        }
      }
      if (_recoveryJournal.isNotEmpty) {
        final isWebEnv = forceWebInstallPathForTest ?? kIsWeb;
        Directory? modulesRoot;
        if (!isWebEnv) {
          try {
            modulesRoot = await _modulesRootDir(createIfMissing: false);
          } catch (rootErr) {
            debugPrint(
              '[BodockModuleManager] startup modulesRoot lookup skipped: ${BodockErrorSanitizer.sanitize(rootErr)}',
            );
          }
        }
        bool isSafeModuleSubpath(String? path) {
          if (path == null || path.trim().isEmpty || modulesRoot == null) {
            return false;
          }
          final rootNorm = modulesRoot.path.replaceAll('\\', '/');
          final pathNorm = path.replaceAll('\\', '/');
          if (pathNorm == rootNorm) return false;
          return _isPathWithin(modulesRoot.path, path);
        }

        final resolved = <String>[];
        for (final entry in _recoveryJournal.entries.toList()) {
          final val = entry.value;
          final rawAction = val['action'];
          final action = rawAction is String ? rawAction : null;
          final rawModuleId = val['moduleId'];
          final rawId = (rawModuleId is String && rawModuleId.trim().isNotEmpty)
              ? rawModuleId
              : entry.key;
          final rawBackupPath = val['backupPath'];
          final backupPath =
              (rawBackupPath is String && rawBackupPath.trim().isNotEmpty)
                  ? rawBackupPath
                  : null;
          final rawTargetPath = val['targetPath'];
          final targetPath =
              (rawTargetPath is String && rawTargetPath.trim().isNotEmpty)
                  ? rawTargetPath
                  : null;
          final rawCandVer = val['candidateVersion'];
          final candidateVersion =
              (rawCandVer is String && rawCandVer.trim().isNotEmpty)
                  ? rawCandVer
                  : null;
          final rawHadPrior = val['hadPriorInstall'];
          final hadPriorInstall = rawHadPrior is bool ? rawHadPrior : null;
          final installedRec = _findInstalledByCanonicalId(entry.key);

          if (action == 'delete_candidate') {
            // Never delete a live package if _installed already has a committed record
            // (e.g., a later reinstall succeeded and a stale delete_candidate survived).
            if (installedRec != null) {
              resolved.add(entry.key);
            } else if (isWebEnv) {
              final delFn =
                  webDeleteModulePackageOverride ?? bodockWebDeleteModulePackage;
              try {
                if (await delFn(rawId)) {
                  resolved.add(entry.key);
                }
              } catch (rbErr) {
                debugPrint(
                  '[BodockModuleManager] startup web candidate cleanup failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                );
              }
            } else if (isSafeModuleSubpath(targetPath)) {
              try {
                final tDir = Directory(targetPath!);
                if (await tDir.exists()) {
                  await tDir.delete(recursive: true);
                }
                if (!await tDir.exists()) {
                  resolved.add(entry.key);
                }
              } catch (rbErr) {
                debugPrint(
                  '[BodockModuleManager] startup native candidate cleanup failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                );
              }
            }
          } else if (action == 'restore_backup' && !isWebEnv) {
            if (isSafeModuleSubpath(backupPath) &&
                isSafeModuleSubpath(targetPath)) {
              try {
                final bDir = Directory(backupPath!);
                final tDir = Directory(targetPath!);
                if (installedRec != null &&
                    candidateVersion != null &&
                    installedRec.version == candidateVersion &&
                    await tDir.exists()) {
                  // Candidate was already committed in prefs before crash; keep targetPath.
                  if (await bDir.exists()) {
                    try {
                      await bDir.delete(recursive: true);
                    } catch (delErr) {
                      debugPrint('[BodockModuleManager] startup backup cleanup failed: ${BodockErrorSanitizer.sanitize(delErr)}');
                    }
                  }
                  resolved.add(entry.key);
                } else if (await bDir.exists()) {
                  Directory? discardDir;
                  if (await tDir.exists()) {
                    final ts = DateTime.now().microsecondsSinceEpoch;
                    discardDir = Directory(
                      '${modulesRoot!.path}${Platform.pathSeparator}.rollback_discard_${entry.key}_$ts',
                    );
                    try {
                      await tDir.rename(discardDir.path);
                    } catch (mvErr) {
                      debugPrint('[BodockModuleManager] startup discard move failed: ${BodockErrorSanitizer.sanitize(mvErr)}');
                      discardDir = null;
                      await tDir.delete(recursive: true);
                    }
                  }
                  if (!await tDir.exists()) {
                    await bDir.rename(tDir.path);
                  }
                  if (discardDir != null && await discardDir.exists()) {
                    try {
                      await discardDir.delete(recursive: true);
                    } catch (delErr) {
                      debugPrint('[BodockModuleManager] startup backup cleanup failed: ${BodockErrorSanitizer.sanitize(delErr)}');
                    }
                  }
                  if (await tDir.exists() && !await bDir.exists()) {
                    resolved.add(entry.key);
                  }
                }
              } catch (rbErr) {
                debugPrint(
                  '[BodockModuleManager] startup backup restore failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                );
              }
            }
          } else if (action == 'pending_install') {
            if (!isWebEnv) {
              if (isSafeModuleSubpath(backupPath) &&
                  isSafeModuleSubpath(targetPath)) {
                try {
                  final bDir = Directory(backupPath!);
                  final tDir = Directory(targetPath!);
                  if (await bDir.exists()) {
                    if (installedRec != null &&
                        candidateVersion != null &&
                        installedRec.version == candidateVersion &&
                        await tDir.exists()) {
                      try {
                        await bDir.delete(recursive: true);
                      } catch (delErr) {
                      debugPrint('[BodockModuleManager] startup backup cleanup failed: ${BodockErrorSanitizer.sanitize(delErr)}');
                    }
                      resolved.add(entry.key);
                    } else {
                      Directory? discardDir;
                      if (await tDir.exists()) {
                        final ts = DateTime.now().microsecondsSinceEpoch;
                        discardDir = Directory(
                          '${modulesRoot!.path}${Platform.pathSeparator}.rollback_discard_${entry.key}_$ts',
                        );
                        try {
                          await tDir.rename(discardDir.path);
                        } catch (mvErr) {
                          debugPrint('[BodockModuleManager] startup pending discard move failed: ${BodockErrorSanitizer.sanitize(mvErr)}');
                          discardDir = null;
                          await tDir.delete(recursive: true);
                        }
                      }
                      if (!await tDir.exists()) {
                        await bDir.rename(tDir.path);
                      }
                      if (discardDir != null && await discardDir.exists()) {
                        try {
                          await discardDir.delete(recursive: true);
                        } catch (delErr) {
                      debugPrint('[BodockModuleManager] startup backup cleanup failed: ${BodockErrorSanitizer.sanitize(delErr)}');
                    }
                      }
                      if (await tDir.exists() && !await bDir.exists()) {
                        resolved.add(entry.key);
                      }
                    }
                  } else if (installedRec != null && await tDir.exists()) {
                    resolved.add(entry.key);
                  } else if (hadPriorInstall == false && installedRec == null) {
                    if (await tDir.exists()) {
                      await tDir.delete(recursive: true);
                    }
                    if (!await tDir.exists()) {
                      resolved.add(entry.key);
                    }
                  } else if (installedRec == null && !await tDir.exists()) {
                    resolved.add(entry.key);
                  }
                } catch (rbErr) {
                  debugPrint(
                    '[BodockModuleManager] startup pending_install native reconciliation failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                  );
                }
              } else if (hadPriorInstall == false &&
                  isSafeModuleSubpath(targetPath)) {
                try {
                  final tDir = Directory(targetPath!);
                  if (installedRec != null) {
                    resolved.add(entry.key);
                  } else {
                    if (await tDir.exists()) {
                      await tDir.delete(recursive: true);
                    }
                    if (!await tDir.exists()) {
                      resolved.add(entry.key);
                    }
                  }
                } catch (rbErr) {
                  debugPrint(
                    '[BodockModuleManager] startup pending_install first-install cleanup failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                  );
                }
              }
            } else {
              // Web pending_install reconciliation
              if (hadPriorInstall == false) {
                if (installedRec != null) {
                  resolved.add(entry.key);
                } else {
                  final delFn = webDeleteModulePackageOverride ??
                      bodockWebDeleteModulePackage;
                  try {
                    if (await delFn(rawId)) {
                      resolved.add(entry.key);
                    }
                  } catch (rbErr) {
                    debugPrint(
                      '[BodockModuleManager] startup pending_install web cleanup failed for $rawId: ${BodockErrorSanitizer.sanitize(rbErr)}',
                    );
                  }
                }
              } else if (installedRec != null &&
                  candidateVersion != null &&
                  installedRec.version == candidateVersion) {
                resolved.add(entry.key);
              }
            }
          }
        }
        if (resolved.isNotEmpty) {
          for (final k in resolved) {
            _recoveryJournal.remove(k);
          }
          await _persistRecoveryJournal(strict: false);
        }
      }
      if (!isStandalone && _ensureCoreSystemServicesRegistered()) {
        await _persistInstalled();
      }
      final rawIcons = prefs.getString(_customIconsPrefKey);
      if (rawIcons != null && rawIcons.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawIcons) as Map<String, dynamic>;
          decoded.forEach((k, v) {
            if (v is String) _customIconPaths[k] = v;
          });
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      final rawOobe = prefs.getString(_oobeProfilePrefKey);
      if (rawOobe != null && rawOobe.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawOobe) as Map<String, dynamic>;
          final role = decoded['role']?.toString() ?? _defaultUserRole;
          _userRole = validRoles.contains(role) ? role : _defaultUserRole;
          _schoolId = decoded['schoolId']?.toString() ?? '';
          _schoolName = decoded['schoolName']?.toString() ?? '';
          _comciganCode = _parseIntValue(decoded['comciganCode']);
          _atptCode = decoded['atptCode']?.toString() ?? '';
          _sdSchulCode = decoded['sdSchulCode']?.toString() ?? '';
          _schoolKind = decoded['schoolKind']?.toString() ?? '';
          if (decoded['timeSettings'] is Map) {
            _timeSettings = Map<String, dynamic>.from(
              decoded['timeSettings'] as Map,
            );
          }
          final parsedGrade = _parseIntValue(decoded['grade']);
          final parsedClass = _parseIntValue(decoded['classNo']);
          _grade = parsedGrade > 0 ? parsedGrade : 1;
          _classNo = parsedClass > 0 ? parsedClass : 1;
          _teacherDriveToken = decoded['teacherDriveToken']?.toString() ?? '';
          _teacherEmail = decoded['teacherEmail']?.toString() ?? '';
          _teacherName = decoded['teacherName']?.toString() ?? '';
          _teacherAuthIdToken = _cleanTeacherAuthCredential(
            decoded['teacherAuthIdToken'],
          );
          _teacherAuthUid = _cleanTeacherAuthCredential(
            decoded['teacherAuthUid'],
          );
          _dedicatedRoom = decoded['dedicatedRoom'] == true;
          _roomId = decoded['roomId']?.toString() ?? '';
          final savedCafeteria = decoded['cafeteriaNum']?.toString().trim() ?? '';
          _cafeteriaNum = savedCafeteria.isNotEmpty ? savedCafeteria : '1';
          _teacherId = decoded['teacherId']?.toString() ?? '';
          _schoolCode = decoded['schoolCode']?.toString() ?? '';
          final parsedOobe = parseOobeCompletedFlag(decoded['oobeCompleted']);
          _oobeCompleted = parsedOobe ?? _resolveLegacyOobeFallback(prefs);
          await syscalls.kvSet(
            'sys-school',
            _sysSchoolProfileKvKey,
            _buildProfilePayload(),
          );
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      } else if (_resolveLegacyOobeFallback(prefs)) {
        _oobeCompleted = true;
      }

      final loadedTimetable =
          _decodeCachedMap(prefs.getString(_cacheTodayTimetablePrefKey));
      if (loadedTimetable != null &&
          isTimetableCacheWeekStale(loadedTimetable, _currentNow())) {
        _cachedTodayTimetable = null;
        await prefs.remove(_cacheTodayTimetablePrefKey);
      } else {
        _cachedTodayTimetable =
            _reconcileTimetableCacheForDate(loadedTimetable, _currentNow());
      }
      _cachedTodayMeal =
          _decodeCachedMap(prefs.getString(_cacheTodayMealPrefKey));
      _cachedTomorrowMeal =
          _decodeCachedMap(prefs.getString(_cacheTomorrowMealPrefKey));
      await _ensureTbpLinksLoaded(prefs);
    }

    // Propagate restored teacher OAuth credentials into Drive sync automatically.
    if (_teacherDriveToken.isNotEmpty && (_cloudDriveToken == null || _cloudDriveToken!.isEmpty)) {
      _cloudDriveToken = _teacherDriveToken;
    }
    if (_teacherEmail.isNotEmpty && (_cloudTeacherEmail == null || _cloudTeacherEmail!.isEmpty)) {
      _cloudTeacherEmail = _teacherEmail;
    }

    // Consume real Web Google OAuth redirect callback (?token=...&email=... or hash) if returning from bodock-login.web.app (or alias).
    if (kIsWeb) {
      final oauthCb = bodockWebConsumeOAuthCallbackParams();
      final cbToken = (oauthCb?['token'] ??
              oauthCb?['accessToken'] ??
              oauthCb?['access_token'] ??
              '')
          .trim();
      final cbEmail = (oauthCb?['email'] ?? '').trim();
      if (oauthCb != null && cbEmail.isNotEmpty && cbToken.isNotEmpty) {
        final cbCreds = _parseTeacherAuthCredentials(oauthCb);
        await _applyTeacherOAuthPayload(
          token: cbToken,
          email: cbEmail,
          idToken: cbCreds.idToken,
          uid: cbCreds.uid,
          teacherName: oauthCb['name'] ?? '',
          schoolId: (oauthCb['schoolId'] ?? '').toLowerCase(),
          schoolName: oauthCb['schoolName'] ?? '',
          teacherId: oauthCb['teacherId'] ?? '',
          schoolCode: oauthCb['schoolCode'] ?? '',
          grade: int.tryParse((oauthCb['grade'] ?? '').trim()),
          classNum: int.tryParse((oauthCb['classNum'] ?? '').trim()),
          cafeteriaNum: oauthCb['cafeteriaNum'] ?? '',
          roomId: oauthCb['roomId'] ?? '',
        );
      }
    }

    _registerBuiltInBridgeServices();
    await _ensureEvcRuntimeAttached();
    notifyListeners();

    if (!_bootRefreshTriggered &&
        (_schoolName.isNotEmpty || _atptCode.isNotEmpty)) {
      _bootRefreshTriggered = true;
      unawaited(refreshSchoolWidgets());
    }
  }

  Map<String, dynamic>? _decodeCachedMap(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return null;
  }

  void _registerBuiltInBridgeServices() {
    if (!isStandalone) {
    // 1. sys-store
    syscalls.registerService('sys-store', (method, params) async {
      // BDK-R60-02: `id` arrives over IPC. A non-String id (number/bool/map)
      // used to hit a raw `as String?` cast and throw an uncaught TypeError
      // out of the handler; normalize it to a stable invalid_params envelope.
      String? readModuleId() {
        final raw = params['id'];
        if (raw is! String) return null;
        final trimmed = raw.trim();
        return trimmed.isEmpty ? null : trimmed;
      }

      switch (method) {
        case 'listCatalog':
          final reg = await fetchRegistry(force: params['force'] == true);
          return reg.modules.map((m) {
            final cur = _installed[m.id];
            return {
              ...m.toJson(),
              'installed': cur != null,
              if (cur != null) 'installedVersion': cur.version,
              'hasUpdate': cur != null && hasAvailableModuleUpdate(m, cur),
            };
          }).toList();
        case 'checkUpdates':
          final updates = await checkAllUpdates();
          return {
            'count': updates.length,
            'updates': updates.map((m) => m.toJson()).toList(),
          };
        case 'installModule':
          final id = readModuleId();
          if (id == null) return {'ok': false, 'error': 'invalid_params'};
          final installed = await installById(id);
          return {'ok': true, 'id': installed.id, 'version': installed.version};
        case 'updateModule':
          final id = readModuleId();
          if (id == null) return {'ok': false, 'error': 'invalid_params'};
          final target = _availableUpdates[id] ??
              allCatalogModules.where((m) => m.id == id).firstOrNull;
          if (target == null) {
            throw StateError('Update target not found: $id');
          }
          await updateModule(target);
          return {'ok': true, 'id': target.id, 'version': target.version};
        case 'updateAll':
          final count = await updateAllModules();
          return {'ok': true, 'updatedCount': count};
        case 'uninstallModule':
          final id = readModuleId();
          if (id == null) return {'ok': false, 'error': 'invalid_params'};
          await uninstallModule(id);
          return {'ok': true, 'id': id};
        case 'listInstalled':
          return installedModules.map((m) => m.toJson()).toList();
        default:
          return {'ok': false, 'service': 'sys-store', 'error': 'Unknown sys-store method: $method'};
      }
    });

    // 2. sys-neis (Real live NEIS Meal + Comcigan Timetable + SchoolSchedule with clean offline fallback)
    syscalls.registerService('sys-neis', (method, params) async {
      switch (method) {
        case 'getMeal':
          return _handleGetMeal(params);
        case 'getMonthMeals':
          return _handleGetMonthMeals(params);
        case 'getTimetable':
          return _handleGetTimetable(params);
        case 'getSchedule':
          return _handleGetSchedule(params);
        default:
          return {'ok': true, 'service': 'sys-neis', 'method': method};
      }
    });

    // 3. sys-auth
    syscalls.registerService('sys-auth', (method, params) async {
      const shuffleMap = [
        ['Y1', 'X1', 'X2', 'Y2', 'X3', 'X4'],
        ['X1', 'Y1', 'X2', 'X3', 'Y2', 'X4'],
        ['X1', 'X2', 'Y1', 'X3', 'X4', 'Y2'],
        ['Y1', 'X1', 'X2', 'X3', 'Y2', 'X4'],
        ['X1', 'Y1', 'X2', 'X3', 'X4', 'Y2'],
      ];

      switch (method) {
        case 'getSession':
          final session = await _getAuthSessionKv();
          // BDK-R59-03: a corrupt KV value (string/list) is not a session.
          // It must never be reported as authenticated=true or returned as
          // `session`; treat it exactly like a logged-out state.
          final sessionMap = session is Map ? session : null;
          // BDK-R57A-01: the persisted sys-auth session may carry a numeric-string
          // or corrupt expiresAt; a raw cast threw here and broke every auth check.
          final expiresAt =
              _parseNullableIntValue(sessionMap?['expiresAt']) ?? 0;
          final isExpired =
              expiresAt > 0 && DateTime.now().millisecondsSinceEpoch >= expiresAt;
          if (isExpired) {
            return {
              'authenticated': false,
              'expired': true,
              'session': null,
            };
          }
          return {
            'authenticated': sessionMap != null || isTeacherSignedIn,
            'expired': false,
            'session': sessionMap ??
                (isTeacherSignedIn
                    ? {
                        'accessToken': _teacherDriveToken,
                        'idToken': _teacherAuthIdToken,
                        'teacherUid': _teacherAuthUid,
                        'email': _teacherEmail,
                        'teacherName': _teacherName,
                        'teacherId': _teacherId,
                        'schoolId': _schoolId,
                        'schoolName': _schoolName,
                      }
                    : null),
          };
        case 'setSession':
          await _setAuthSessionKv(params);
          return {'ok': true, 'authenticated': true};
        case 'startTeacherGoogleLogin':
          final auth = await startTeacherGoogleLogin();
          return auth.toJson();
        case 'logout':
          _teacherDriveToken = '';
          _teacherEmail = '';
          _teacherName = '';
          _teacherId = '';
          _teacherAuthIdToken = '';
          _teacherAuthUid = '';
          _cloudDriveToken = null;
          _cloudRefreshToken = null;
          _cloudConnected = false;
          _cloudUsingLiveDrive = false;
          _cloudDriveFiles.clear();
          _classroomAuthGeneration++;
          _classroomAuthInFlight = null;
          _classroomAuthIdToken = null;
          _classroomAuthSession = null;
          _classroomAuthIdentityKey = null;
          _classroomAuthErrorCode = null;
          _classroomAuthNeedsRelogin = false;
          _sysRtdbAuthBlocked = false;
          _rtdbAuthErrorLogged = false;
          _rtdbUnauthorizedPaths.clear();
          _pendingRtdbWrites.clear();
          _classroomTasks.clear();
          _classroomTaskTombstones.clear();
          _lastRefreshTransientNetworkError = false;
          await _removeAuthSessionKv();
          await syscalls.kvRemove('sys-auth', 'class_drive_token');
          await syscalls.kvRemove('sys-auth', 'teacher_drive_token');
          _cloudOtpSessionKey = null;
          _cloudSessionId = null;
          await _persistProfile();
          notifyListeners();
          return {'ok': true, 'authenticated': false};
        case 'encodeOtp':
          final rawCid = (params['cloudId'] ?? '07').toString().padLeft(2, '0');
          final cid = rawCid.substring(rawCid.length - 2);
          final rawTotp = (params['totp'] ?? '4821').toString().padLeft(4, '0');
          final totp = rawTotp.substring(rawTotp.length - 4);
          final m = DateTime.now().minute % 5;
          final tokens = {
            'Y1': cid[0],
            'Y2': cid[1],
            'X1': totp[0],
            'X2': totp[1],
            'X3': totp[2],
            'X4': totp[3],
          };
          final code = shuffleMap[m].map((k) => tokens[k]).join();
          return {'code': code, 'minuteBucket': m};
        case 'decodeOtp':
          final code = (params['code'] ?? '').toString().trim();
          if (code.length != 6) {
            // BDK-R59-03: contract §2.3 — invalid OTP length is a stable
            // `ok:false` envelope, never a thrown ArgumentError that crashes
            // the caller / turns the bridge fallback into a fake `ok:true`.
            return {'ok': false, 'error': 'invalid_params'};
          }
          // BDK-R57B-01: IPC params may carry a numeric string; a raw cast threw.
          final offset = _parseNullableIntValue(params['minuteOffset']) ?? 0;
          final targetTime = DateTime.now().add(Duration(minutes: offset));
          final m = ((targetTime.minute % 5) + 5) % 5;
          final order = shuffleMap[m];
          final extracted = <String, String>{};
          for (var i = 0; i < 6; i++) {
            extracted[order[i]] = code[i];
          }
          return {
            'cloudId': '${extracted['Y1']}${extracted['Y2']}',
            'totp':
                '${extracted['X1']}${extracted['X2']}${extracted['X3']}${extracted['X4']}',
            'minuteBucket': m,
          };
        case 'createQrPairSession':
          final sid = 'qr_${_randomHex(12)}';
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final pairData = {
            'sessionId': sid,
            'pairUrl': '$_teacherOAuthBaseUrl/pair?sid=$sid',
            'status': 'pending',
            'createdAt': nowMs,
            'expiresAt': nowMs + _otpSessionTtlMs,
          };
          final ownerUid = (_classroomAuthSession?.uid ?? '').trim();
          try {
            await http
                .put(
                  _cloudRtdbSessionUri(sid),
                  headers: const {'Content-Type': 'application/json'},
                  body: jsonEncode({
                    ...pairData,
                    'status': 'waiting',
                    if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,
                  }),
                )
                .timeout(const Duration(seconds: 6));
          } catch (err) {
            debugPrint('[BodockModuleManager] suppressed error: $err');
          }
          return pairData;
        case 'pollQrPairSession':
          final sid = params['sessionId']?.toString() ?? '';
          try {
            final r = await http
                .get(_cloudRtdbSessionUri(sid))
                .timeout(const Duration(seconds: 6));
            final d = jsonDecode(r.body);
            if (d is Map) return {...d, 'sessionId': sid};
          } catch (err) {
            debugPrint('[BodockModuleManager] suppressed error: $err');
          }
          return {'sessionId': sid, 'status': 'pending'};
        default:
          return {'authenticated': isTeacherSignedIn, 'service': 'sys-auth'};
      }
    });

    // 4. sys-rtdb
    syscalls.registerService('sys-rtdb', (method, params) async {
      String? resolveAuthToken(Map<String, dynamic> p) {
        // BDK-R59-03: an empty-string `idToken` must not mask a valid `auth`
        // token, and non-String values are ignored instead of being
        // stringified into the `?auth=` query.
        final explicit = _explicitAuthToken(p);
        if (explicit != null) return explicit;
        return _classroomAuthIdToken;
      }

      String rtdbUrl(String path, {String? authToken}) {
        return buildBodockRtdbUrl(
          _rtdbBaseUrl,
          path,
          idToken: authToken ?? resolveAuthToken(params),
        );
      }

      /// BDK-R57C-03: teacher-role and sub-window managers hold no hidden
      /// classroom `idToken` until their first write. Acquire one up-front
      /// (best-effort) so the initial PUT/PATCH/DELETE already carries `?auth=`.
      Future<void> ensureWriteAuthToken() async {
        final existing = resolveAuthToken(params);
        if (existing != null && existing.isNotEmpty) return;
        await ensureClassroomAuthIdToken();
      }

      /// BDK-R57C-03: explicit diagnostic code when an authenticated write is
      /// still rejected with 401/403 after the single forced refresh attempt.
      String authWriteErrorCode({required bool refreshSucceeded}) {
        if (refreshSucceeded) return 'auth_denied';
        final code = (_classroomAuthErrorCode ?? '').trim();
        return 'auth_token_unavailable:${code.isNotEmpty ? code : 'NO_TOKEN'}';
      }

      switch (method) {
        case 'get':
          final path = params['path']?.toString() ?? '';
          final cacheKey = 'rtdb_cache_$path';
          final authGen = _classroomAuthGeneration;
          if (!_sysRtdbAuthBlocked &&
              !_rtdbUnauthorizedPaths.contains('$path.json')) {
            try {
              var resp = await syscalls.netFetch(rtdbUrl(path), method: 'GET');
              if (_disposed || authGen != _classroomAuthGeneration) return null;
              var status = resp['status'] as int? ?? 500;
              if (status == 401 || status == 403) {
                final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
                if (_disposed || authGen != _classroomAuthGeneration) return null;
                if (refreshed != null && refreshed.isNotEmpty) {
                  resp = await syscalls.netFetch(
                    rtdbUrl(path, authToken: refreshed),
                    method: 'GET',
                  );
                  if (_disposed || authGen != _classroomAuthGeneration) return null;
                  status = resp['status'] as int? ?? 500;
                }
              }
              if (status == 401 &&
                  !_lastRefreshTransientNetworkError &&
                  _classroomAuthErrorCode != 'NETWORK_ERROR') {
                _sysRtdbAuthBlocked = true;
                if (!_rtdbAuthErrorLogged) {
                  _rtdbAuthErrorLogged = true;
                  debugPrint(
                    '[BodockModuleManager] RTDB GET $path returned 401; stopping unauthenticated RTDB polling.',
                  );
                }
              } else if (status == 403) {
                _rtdbUnauthorizedPaths.add('$path.json');
                debugPrint(
                  '[BodockModuleManager] RTDB GET $path returned 403 (path-scoped permission denied).',
                );
              } else if (status >= 200 && status < 300) {
                final body = resp['body'] as String? ?? '';
                final data = body.isNotEmpty ? jsonDecode(body) : null;
                await syscalls.kvSet('sys-rtdb', cacheKey, {
                  'ts': DateTime.now().millisecondsSinceEpoch,
                  'data': data,
                });
                return data;
              }
            } catch (err) {
              debugPrint('[BodockModuleManager] suppressed error: $err');
            }
          }
          final cached = await syscalls.kvGet('sys-rtdb', cacheKey);
          return cached is Map ? cached['data'] : null;
        case 'set':
          final path = params['path']?.toString() ?? '';
          final value = params['value'];
          final authGen = _classroomAuthGeneration;
          await ensureWriteAuthToken();
          await syscalls.kvSet('sys-rtdb', 'rtdb_cache_$path', {
            'ts': DateTime.now().millisecondsSinceEpoch,
            'data': value,
          });
          try {
            var resp = await syscalls.netFetch(
              rtdbUrl(path),
              method: 'PUT',
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(value),
            );
            if (_disposed || authGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            var status = resp['status'] as int? ?? 500;
            var authRefreshSucceeded = false;
            if (status == 401 || status == 403) {
              final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
              if (_disposed || authGen != _classroomAuthGeneration) {
                return {'ok': false, 'staleSession': true, 'status': 0};
              }
              if (refreshed != null && refreshed.isNotEmpty) {
                authRefreshSucceeded = true;
                resp = await syscalls.netFetch(
                  rtdbUrl(path, authToken: refreshed),
                  method: 'PUT',
                  headers: const {'Content-Type': 'application/json'},
                  body: jsonEncode(value),
                );
                if (_disposed || authGen != _classroomAuthGeneration) {
                  return {'ok': false, 'staleSession': true, 'status': 0};
                }
                status = resp['status'] as int? ?? 500;
              }
            }
            if (status >= 200 && status < 300) {
              _pendingRtdbWrites.remove(path);
              connectivity.reportSuccess(source: 'rtdb');
              return {'ok': true, 'status': status};
            }
            if (status == 401 || status == 403 || status == 429 || status >= 500) {
              final shouldQueue = status != 403;
              if (shouldQueue) {
                _enqueuePendingRtdbWrite(path, 'PUT', value);
              }
              if (status == 401 &&
                  !_lastRefreshTransientNetworkError &&
                  _classroomAuthErrorCode != 'NETWORK_ERROR') {
                _sysRtdbAuthBlocked = true;
                _classroomAuthNeedsRelogin = true;
                _safeNotifyListeners();
              } else if (status == 403) {
                _rtdbUnauthorizedPaths.add('$path.json');
                _safeNotifyListeners();
              } else {
                connectivity.reportFailure(source: 'rtdb', statusCode: status);
              }
              return {
                'ok': false,
                'status': status,
                'queued': shouldQueue,
                if (status == 401 || status == 403) 'authBlocked': true,
                if (status == 401 || status == 403)
                  'error': authWriteErrorCode(
                    refreshSucceeded: authRefreshSucceeded,
                  ),
              };
            }
            return {'ok': false, 'status': status};
          } catch (e) {
            if (_disposed || authGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            connectivity.reportFailure(source: 'rtdb', error: e);
            _enqueuePendingRtdbWrite(path, 'PUT', value);
            // BDK-R60-04: contract §1.4 offline write ack — `ok:true` must not
            // carry an `error` field or raw exception text; use `reason`.
            debugPrint(
              '[BodockModuleManager] sys-rtdb set queued offline: ${BodockErrorSanitizer.sanitize(e)}',
            );
            return const <String, dynamic>{
              'ok': true,
              'offlineCached': true,
              'queued': true,
              'reason': 'network',
            };
          }
        case 'patch':
          final patchAuthGen = _classroomAuthGeneration;
          final path = params['path']?.toString() ?? '';
          final value = params['value'];
          await ensureWriteAuthToken();
          await syscalls.kvSet('sys-rtdb', 'rtdb_cache_$path', {
            'ts': DateTime.now().millisecondsSinceEpoch,
            'data': value,
          });
          if (_disposed || patchAuthGen != _classroomAuthGeneration) {
            return {'ok': false, 'staleSession': true, 'status': 0};
          }
          try {
            var resp = await syscalls.netFetch(
              rtdbUrl(path),
              method: 'PATCH',
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(value),
            );
            if (_disposed || patchAuthGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            var status = resp['status'] as int? ?? 500;
            var authRefreshSucceeded = false;
            if (status == 401 || status == 403) {
              final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
              if (_disposed || patchAuthGen != _classroomAuthGeneration) {
                return {'ok': false, 'staleSession': true, 'status': 0};
              }
              if (refreshed != null && refreshed.isNotEmpty) {
                authRefreshSucceeded = true;
                resp = await syscalls.netFetch(
                  rtdbUrl(path, authToken: refreshed),
                  method: 'PATCH',
                  headers: const {'Content-Type': 'application/json'},
                  body: jsonEncode(value),
                );
                if (_disposed || patchAuthGen != _classroomAuthGeneration) {
                  return {'ok': false, 'staleSession': true, 'status': 0};
                }
                status = resp['status'] as int? ?? 500;
              }
            }
            if (status >= 200 && status < 300) {
              _pendingRtdbWrites.remove(path);
              connectivity.reportSuccess(source: 'rtdb');
              return {'ok': true, 'status': status};
            }
            if (status == 401 || status == 403 || status == 429 || status >= 500) {
              final shouldQueue = status != 403;
              if (shouldQueue) {
                _enqueuePendingRtdbWrite(path, 'PATCH', value);
              }
              final isEatCallPath =
                  path.startsWith('eat_calls/') || path.startsWith('meal_calls/');
              if (status == 401 &&
                  !_lastRefreshTransientNetworkError &&
                  _classroomAuthErrorCode != 'NETWORK_ERROR') {
                if (!isEatCallPath) {
                  _sysRtdbAuthBlocked = true;
                }
                _classroomAuthNeedsRelogin = true;
                _safeNotifyListeners();
              } else if (status == 403) {
                _rtdbUnauthorizedPaths.add('$path.json');
                _safeNotifyListeners();
              } else {
                connectivity.reportFailure(source: 'rtdb', statusCode: status);
              }
              return {
                'ok': false,
                'status': status,
                'queued': shouldQueue,
                if (status == 401 || status == 403) 'authBlocked': true,
                if (status == 401 || status == 403)
                  'error': authWriteErrorCode(
                    refreshSucceeded: authRefreshSucceeded,
                  ),
              };
            }
            return {'ok': false, 'status': status};
          } catch (e) {
            if (_disposed || patchAuthGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            connectivity.reportFailure(source: 'rtdb', error: e);
            _enqueuePendingRtdbWrite(path, 'PATCH', value);
            // BDK-R60-04: offline write ack carries `reason`, never `error`.
            debugPrint(
              '[BodockModuleManager] sys-rtdb patch queued offline: ${BodockErrorSanitizer.sanitize(e)}',
            );
            return const <String, dynamic>{
              'ok': true,
              'offlineCached': true,
              'queued': true,
              'reason': 'network',
            };
          }
        case 'remove':
          final removeAuthGen = _classroomAuthGeneration;
          final path = params['path']?.toString() ?? '';
          await ensureWriteAuthToken();
          await syscalls.kvRemove('sys-rtdb', 'rtdb_cache_$path');
          if (_disposed || removeAuthGen != _classroomAuthGeneration) {
            return {'ok': false, 'staleSession': true, 'status': 0};
          }
          try {
            var resp =
                await syscalls.netFetch(rtdbUrl(path), method: 'DELETE');
            if (_disposed || removeAuthGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            var status = resp['status'] as int? ?? 500;
            var authRefreshSucceeded = false;
            if (status == 401 || status == 403) {
              final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
              if (_disposed || removeAuthGen != _classroomAuthGeneration) {
                return {'ok': false, 'staleSession': true, 'status': 0};
              }
              if (refreshed != null && refreshed.isNotEmpty) {
                authRefreshSucceeded = true;
                resp = await syscalls.netFetch(
                  rtdbUrl(path, authToken: refreshed),
                  method: 'DELETE',
                );
                if (_disposed || removeAuthGen != _classroomAuthGeneration) {
                  return {'ok': false, 'staleSession': true, 'status': 0};
                }
                status = resp['status'] as int? ?? 500;
              }
            }
            if (status >= 200 && status < 300) {
              _pendingRtdbWrites.remove(path);
              connectivity.reportSuccess(source: 'rtdb');
              return {'ok': true, 'status': status};
            }
            if (status == 401 || status == 403 || status == 429 || status >= 500) {
              final shouldQueue = status != 403;
              if (shouldQueue) {
                _enqueuePendingRtdbWrite(path, 'DELETE', null);
              }
              if (status == 401 &&
                  !_lastRefreshTransientNetworkError &&
                  _classroomAuthErrorCode != 'NETWORK_ERROR') {
                _sysRtdbAuthBlocked = true;
                _classroomAuthNeedsRelogin = true;
                _safeNotifyListeners();
              } else if (status == 403) {
                _rtdbUnauthorizedPaths.add('$path.json');
                _safeNotifyListeners();
              } else {
                connectivity.reportFailure(source: 'rtdb', statusCode: status);
              }
              return {
                'ok': false,
                'status': status,
                'queued': shouldQueue,
                if (status == 401 || status == 403) 'authBlocked': true,
                if (status == 401 || status == 403)
                  'error': authWriteErrorCode(
                    refreshSucceeded: authRefreshSucceeded,
                  ),
              };
            }
            return {'ok': false, 'status': status};
          } catch (e) {
            if (_disposed || removeAuthGen != _classroomAuthGeneration) {
              return {'ok': false, 'staleSession': true, 'status': 0};
            }
            connectivity.reportFailure(source: 'rtdb', error: e);
            _enqueuePendingRtdbWrite(path, 'DELETE', null);
            // BDK-R60-04: offline write ack carries `reason`, never `error`.
            debugPrint(
              '[BodockModuleManager] sys-rtdb remove queued offline: ${BodockErrorSanitizer.sanitize(e)}',
            );
            return const <String, dynamic>{
              'ok': true,
              'offlineCached': true,
              'queued': true,
              'reason': 'network',
            };
          }
        case 'checkInClassroomOnce':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final classId = params['classId']?.toString() ?? '$_grade-$_classNo';
          final payload = {
            'classId': classId,
            'registeredAt': DateTime.now().millisecondsSinceEpoch,
            'status': 'online',
          };
          return await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'classrooms/$school/$classId',
            'value': payload,
          });
        case 'listOnlineClassrooms':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final raw = await syscalls.ipcCall(
            'sys-rtdb',
            'get',
            {'path': 'classrooms/$school'},
          );
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          const ttlMs = 24 * 60 * 60 * 1000;
          final online = <Map<String, dynamic>>[];
          if (raw is Map) {
            for (final entry in raw.entries) {
              final v = entry.value;
              if (v is! Map) continue;
              // BDK-R57A-03: one classroom's corrupt registeredAt must not abort
              // the whole school's online classroom listing.
              final ts = _parseNullableIntValue(v['registeredAt']) ?? 0;
              if (nowMs - ts <= ttlMs) {
                online.add({
                  'classId': entry.key.toString(),
                  ...v.map((ek, ev) => MapEntry(ek.toString(), ev)),
                });
              }
            }
          }
          return {'schoolCode': school, 'online': online};
        case 'sendMealCall':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'])
                      ?.toString()
                      .trim()
                      .toLowerCase() ??
                  '';
          final school = rawSchool.isNotEmpty
              ? rawSchool
              : (_schoolId.trim().isNotEmpty ? _schoolId.trim().toLowerCase() : 'demo');
          var g = params['grade']?.toString().trim() ?? '';
          var c =
              (params['classNum'] ?? params['classNo'])?.toString().trim() ??
                  '';
          final targetClass = params['targetClass']?.toString().trim() ?? '';
          if ((g.isEmpty || c.isEmpty) && targetClass.contains('-')) {
            final parts = targetClass.split('-');
            if (parts.length == 2) {
              if (g.isEmpty) g = parts[0].trim();
              if (c.isEmpty) c = parts[1].trim();
            }
          }
          final rawSender = params['sender']?.toString().trim() ?? '';
          final sender = rawSender.isNotEmpty ? rawSender : '교사';
          final rawMsg =
              (params['mealMessage'] ?? params['message'])?.toString().trim() ??
                  '';
          if ((g.isEmpty || c.isEmpty) && targetClass.contains('_')) {
            final parts = targetClass.split('_');
            if (parts.length == 2) {
              if (g.isEmpty) g = parts[0].trim();
              if (c.isEmpty) c = parts[1].trim();
            }
          }
          final upperTarget = targetClass.toUpperCase();
          final isBroadcastTarget =
              upperTarget == 'ALL' || upperTarget.startsWith('HALL_');
          if ((g.isEmpty || c.isEmpty) && !isBroadcastTarget) {
            return {'ok': false, 'error': 'invalid_target'};
          }
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final rawCallId = params['callId']?.toString().trim() ?? '';
          final callId = rawCallId.isNotEmpty
              ? rawCallId
              : 'call_${school}_${isBroadcastTarget ? upperTarget : '${g}_$c'}_$nowMs';
          final payload = <String, dynamic>{
            'schoolCode': school,
            'grade': int.tryParse(g) ?? g,
            'classNum': int.tryParse(c) ?? c,
            'classNo': int.tryParse(c) ?? c,
            'called': true,
            'cancelled': false,
            'cancelledAt': null,
            'cancelledBy': null,
            'acknowledged': false,
            'acknowledgedAt': null,
            'response': null,
            'callId': callId,
            'mealMessage': rawMsg.isNotEmpty ? rawMsg : '급식실로 이동해 주세요!',
            'message': rawMsg.isNotEmpty ? rawMsg : '급식실로 이동해 주세요!',
            'lastCalledAt': nowMs,
            'calledAt': nowMs,
            'updatedAt': nowMs,
            'calledBy': sender,
          };
          final rtdbPath = (g.isNotEmpty && c.isNotEmpty)
              ? 'eat_calls/${Uri.encodeComponent('${school}_${g}_$c')}'
              : 'meal_calls/${Uri.encodeComponent(school)}/latest';
          final explicitAuth = _explicitAuthToken(params);
          return await syscalls.ipcCall('sys-rtdb', 'patch', {
            'path': rtdbPath,
            'value': payload,
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
        case 'cancelMealCall':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'])
                      ?.toString()
                      .trim()
                      .toLowerCase() ??
                  '';
          final school = rawSchool.isNotEmpty
              ? rawSchool
              : (_schoolId.trim().isNotEmpty ? _schoolId.trim().toLowerCase() : 'demo');
          var g = params['grade']?.toString().trim() ?? '';
          var c =
              (params['classNum'] ?? params['classNo'])?.toString().trim() ??
                  '';
          final targetClass = params['targetClass']?.toString().trim() ?? '';
          if ((g.isEmpty || c.isEmpty) &&
              (targetClass.contains('-') || targetClass.contains('_'))) {
            final parts = targetClass.split(RegExp(r'[-_]'));
            if (parts.length == 2) {
              if (g.isEmpty) g = parts[0].trim();
              if (c.isEmpty) c = parts[1].trim();
            }
          }
          final upperCancelTarget = targetClass.toUpperCase();
          final isCancelBroadcast = upperCancelTarget == 'ALL' ||
              upperCancelTarget.startsWith('HALL_');
          if ((g.isEmpty || c.isEmpty) && !isCancelBroadcast) {
            return {'ok': false, 'error': 'invalid_target'};
          }
          final rawSender = params['sender']?.toString().trim() ?? '';
          final sender = rawSender.isNotEmpty ? rawSender : '교사';
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final payload = <String, dynamic>{
            'schoolCode': school,
            'grade': int.tryParse(g) ?? g,
            'classNum': int.tryParse(c) ?? c,
            'classNo': int.tryParse(c) ?? c,
            'called': false,
            'cancelled': true,
            'cancelledAt': nowMs,
            'cancelledBy': sender,
            'updatedAt': nowMs,
            'mealMessage': '',
            'message': '',
          };
          final rtdbPath = (g.isNotEmpty && c.isNotEmpty)
              ? 'eat_calls/${Uri.encodeComponent('${school}_${g}_$c')}'
              : 'meal_calls/${Uri.encodeComponent(school)}/latest';
          final explicitAuth = _explicitAuthToken(params);
          return await syscalls.ipcCall('sys-rtdb', 'patch', {
            'path': rtdbPath,
            'value': payload,
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
        case 'sendClassMessage':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'] ?? _schoolId)
                  .toString()
                  .trim()
                  .toLowerCase();
          final school = rawSchool.isNotEmpty ? rawSchool : 'demo';
          final rawTarget = params['targetClass']?.toString().trim() ?? '';
          final targetClass = rawTarget.isNotEmpty ? rawTarget : 'ALL';
          final parts = targetClass.split(RegExp(r'[-_/]'));
          final text =
              (params['message'] ?? params['text'] ?? params['body'] ?? '')
                  .toString()
                  .trim();
          final sender =
              (params['sender'] ?? params['from'] ?? '교사').toString().trim();
          final priority = (params['priority'] ?? '일반').toString().trim();
          final urgent = params['urgent'] == true || priority == '긴급';
          final pinned = params['pinned'] == true;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final rawMsgId =
              (params['messageId'] ?? params['id'])?.toString().trim() ?? '';
          final msgId = rawMsgId.isNotEmpty ? rawMsgId : 'msg_$nowMs';
          final rawTitle = params['title']?.toString().trim() ?? '';
          final title = rawTitle.isNotEmpty
              ? rawTitle
              : (priority == '긴급'
                  ? '[긴급] 선생님 메시지'
                  : (priority == '중요' ? '[중요] 선생님 메시지' : '선생님 메시지'));
          final payload = <String, dynamic>{
            'id': msgId,
            'messageId': msgId,
            'schoolCode': school,
            'classId': targetClass,
            'title': title,
            'body': text,
            'text': text,
            'message': text,
            'from': sender.isNotEmpty ? sender : '교사',
            'sender': sender.isNotEmpty ? sender : '교사',
            'priority': priority.isNotEmpty ? priority : '일반',
            'urgent': urgent,
            'pinned': pinned,
            'grade':
                parts.length == 2 ? (int.tryParse(parts[0]) ?? parts[0]) : null,
            'classNum':
                parts.length == 2 ? (int.tryParse(parts[1]) ?? parts[1]) : null,
            'sentAt': nowMs,
          };
          final explicitAuth = _explicitAuthToken(params);
          return await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'messages/$school/$targetClass/latest',
            'value': payload,
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
        case 'updateClassMessagePin':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'] ?? _schoolId)
                  .toString()
                  .trim()
                  .toLowerCase();
          final school = rawSchool.isNotEmpty ? rawSchool : 'demo';
          final rawTarget = params['targetClass']?.toString().trim() ?? '';
          final targetClass = rawTarget.isNotEmpty ? rawTarget : 'ALL';
          final pinned = params['pinned'] == true;
          final msgId =
              (params['messageId'] ?? params['id'])?.toString().trim() ?? '';
          final patchPayload = <String, dynamic>{
            'pinned': pinned,
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
            if (msgId.isNotEmpty) 'id': msgId,
            if (msgId.isNotEmpty) 'messageId': msgId,
          };
          final explicitAuth = _explicitAuthToken(params);
          return await syscalls.ipcCall('sys-rtdb', 'patch', {
            'path': 'messages/$school/$targetClass/latest',
            'value': patchPayload,
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
        case 'deleteClassMessage':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'] ?? _schoolId)
                  .toString()
                  .trim()
                  .toLowerCase();
          final school = rawSchool.isNotEmpty ? rawSchool : 'demo';
          final rawTarget = params['targetClass']?.toString().trim() ?? '';
          final targetClass = rawTarget.isNotEmpty ? rawTarget : 'ALL';
          final explicitAuth = _explicitAuthToken(params);
          return await syscalls.ipcCall('sys-rtdb', 'remove', {
            'path': 'messages/$school/$targetClass/latest',
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
        case 'getClassTasks':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'] ?? _schoolId)
                  .toString()
                  .trim()
                  .toLowerCase();
          final rawClassId = (params['classId'] ??
                  params['targetClass'] ??
                  (_grade > 0 && _classNo > 0 ? '$_grade-$_classNo' : ''))
              .toString()
              .trim();
          if (rawSchool.isEmpty || rawClassId.isEmpty) {
            return {'ok': false, 'unconfigured': true};
          }
          final taskPath = 'class_tasks/$rawSchool/$rawClassId';
          final taskCacheKey = 'rtdb_cache_$taskPath';
          final gctAuthGen = _classroomAuthGeneration;
          if (!_sysRtdbAuthBlocked &&
              !_rtdbUnauthorizedPaths.contains('$taskPath.json')) {
            try {
              var resp =
                  await syscalls.netFetch(rtdbUrl(taskPath), method: 'GET');
              if (_disposed || gctAuthGen != _classroomAuthGeneration) {
                return {'ok': false, 'staleSession': true, 'status': 0};
              }
              var status = resp['status'] as int? ?? 500;
              if (status == 401) {
                final refreshed =
                    await ensureClassroomAuthIdToken(forceRefresh: true);
                if (_disposed || gctAuthGen != _classroomAuthGeneration) {
                  return {'ok': false, 'staleSession': true, 'status': 0};
                }
                if (refreshed != null && refreshed.isNotEmpty) {
                  resp = await syscalls.netFetch(
                    rtdbUrl(taskPath, authToken: refreshed),
                    method: 'GET',
                  );
                  if (_disposed || gctAuthGen != _classroomAuthGeneration) {
                    return {'ok': false, 'staleSession': true, 'status': 0};
                  }
                  status = resp['status'] as int? ?? 500;
                }
              }
              if (status == 401 || status == 403) {
                final isTransientRefreshFailure =
                    status == 401 && _classroomAuthErrorCode == 'NETWORK_ERROR';
                if (!isTransientRefreshFailure) {
                  _rtdbUnauthorizedPaths.add('$taskPath.json');
                  if (status == 401) {
                    _sysRtdbAuthBlocked = true;
                    _classroomAuthNeedsRelogin = true;
                    _safeNotifyListeners();
                  }
                }
                final cached = await syscalls.kvGet('sys-rtdb', taskCacheKey);
                return {
                  'ok': false,
                  'status': status,
                  'authBlocked': !isTransientRefreshFailure,
                  'offlineCached': true,
                  'path': taskPath,
                  'data': cached is Map ? cached['data'] : null,
                };
              } else if (status >= 200 && status < 300) {
                final body = resp['body'] as String? ?? '';
                final data =
                    (body.isNotEmpty && body != 'null') ? jsonDecode(body) : null;
                await syscalls.kvSet('sys-rtdb', taskCacheKey, {
                  'ts': DateTime.now().millisecondsSinceEpoch,
                  'data': data,
                });
                return {
                  'ok': true,
                  'status': status,
                  'path': taskPath,
                  'data': data,
                };
              }
              final cached = await syscalls.kvGet('sys-rtdb', taskCacheKey);
              return {
                'ok': false,
                'status': status,
                'offlineCached': true,
                'path': taskPath,
                'data': cached is Map ? cached['data'] : null,
              };
            } catch (e) {
              // BDK-R60-05: never return or log the raw exception text (it can
              // embed request URLs/tokens). Use the stable `offline` code.
              debugPrint(
                '[BodockModuleManager] getClassTasks error: ${BodockErrorSanitizer.sanitize(e)}',
              );
              if (_disposed || gctAuthGen != _classroomAuthGeneration) {
                return {'ok': false, 'staleSession': true, 'status': 0};
              }
              final cached = await syscalls.kvGet('sys-rtdb', taskCacheKey);
              return {
                'ok': false,
                'offlineCached': true,
                'error': 'offline',
                'path': taskPath,
                'data': cached is Map ? cached['data'] : null,
              };
            }
          }
          final cachedTask = await syscalls.kvGet('sys-rtdb', taskCacheKey);
          return {
            'ok': false,
            'authBlocked': true,
            'offlineCached': true,
            'path': taskPath,
            'data': cachedTask is Map ? cachedTask['data'] : null,
          };
        case 'setClassTasks':
          final rawSchool =
              (params['schoolCode'] ?? params['schoolId'] ?? _schoolId)
                  .toString()
                  .trim()
                  .toLowerCase();
          final rawClassId = (params['classId'] ??
                  params['targetClass'] ??
                  (_grade > 0 && _classNo > 0 ? '$_grade-$_classNo' : ''))
              .toString()
              .trim();
          if (rawSchool.isEmpty || rawClassId.isEmpty) {
            return {'ok': false, 'unconfigured': true};
          }
          final taskPath = 'class_tasks/$rawSchool/$rawClassId';
          final parsedItems = BodockClassTaskSync.parseItems(params['items']);
          final parsedTombstones =
              BodockClassTaskSync.parseTombstones(params['tombstones']);
          final updatedBy =
              (params['updatedBy'] ?? _userRole).toString().trim();
          // BDK-R57B-02: setClassTasks updatedAt arrives over IPC; keep a
          // numeric-string or corrupt value from throwing out of the handler.
          final updatedAt = _parseNullableIntValue(params['updatedAt']);
          final payload = BodockClassTaskSync.buildRtdbPayload(
            schoolCode: rawSchool,
            classId: rawClassId,
            items: parsedItems,
            tombstones: parsedTombstones,
            updatedBy: updatedBy.isNotEmpty ? updatedBy : 'bodock',
            nowMs: updatedAt,
          );
          final explicitAuth = _explicitAuthToken(params);
          final setRes = await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': taskPath,
            'value': payload,
            if (explicitAuth != null && explicitAuth.isNotEmpty) 'idToken': explicitAuth,
          });
          if (setRes is Map) {
            return <String, dynamic>{
              ...setRes.map((k, v) => MapEntry(k.toString(), v)),
              'path': taskPath,
            };
          }
          return {'ok': true, 'path': taskPath};
        default:
          return {'ok': true, 'service': 'sys-rtdb', 'method': method};
      }
    });

    // 5. sys-drive
    syscalls.registerService('sys-drive', (method, params) async {
      const standardFolders = ['bst-save', 'bst-pen', 'bst-textbookpro'];
      final paramToken = params['accessToken']?.toString().trim();
      final sessionRes = await syscalls.ipcCall('sys-auth', 'getSession', {});
      final session = sessionRes is Map ? sessionRes['session'] : null;
      final sessionToken =
          session is Map ? session['accessToken']?.toString().trim() : null;
      final accessToken = (paramToken != null && paramToken.isNotEmpty)
          ? paramToken
          : ((_cloudDriveToken != null && _cloudDriveToken!.isNotEmpty)
              ? _cloudDriveToken
              : ((sessionToken != null && sessionToken.isNotEmpty)
                  ? sessionToken
                  : (_teacherDriveToken.isNotEmpty
                      ? _teacherDriveToken
                      : null)));

      switch (method) {
        case 'ensureStandardFolders':
          if (accessToken != null && accessToken.isNotEmpty) {
            try {
              final ensured = <Map<String, dynamic>>[];
              for (final name in standardFolders) {
                final q = Uri.encodeComponent(
                  "name='$name' and mimeType='application/vnd.google-apps.folder' and trashed=false",
                );
                final resp = await syscalls.netFetch(
                  '$_driveApiBase/files?q=$q&fields=files(id,name)',
                  headers: {'Authorization': 'Bearer $accessToken'},
                );
                if (resp['status'] == 200) {
                  final decoded = jsonDecode(resp['body'] as String)
                      as Map<String, dynamic>;
                  final files = decoded['files'] as List<dynamic>? ?? const [];
                  if (files.isNotEmpty) {
                    ensured.add(files.first as Map<String, dynamic>);
                    continue;
                  }
                }
                ensured.add({'id': 'local_$name', 'name': name});
              }
              return {'ok': true, 'folders': ensured, 'origin': 'drive'};
            } catch (err) {
              debugPrint('[BodockModuleManager] suppressed error: $err');
            }
          }
          return {
            'ok': true,
            'folders': standardFolders
                .map((name) => {'id': 'local_$name', 'name': name})
                .toList(),
            'origin': 'local-fallback',
          };
        case 'saveTbpLink':
          if (!await _ensureTbpLinksLoadedForMutation()) {
            return {
              'ok': false,
              'error': '기존 TBP 링크를 불러오지 못해 작업을 중단했습니다: ${_tbpLinksLoadError ?? 'unknown'}',
            };
          }
          final rawUrl = (params['url'] ?? '').toString().trim();
          final rawTitle = (params['title'] ?? '').toString().trim();
          if (!BodockTbpLink.isValidTbpUrl(rawUrl)) {
            return {
              'ok': false,
              'error': '유효한 http(s) TBP 링크를 입력해 주세요.',
            };
          }
          final rawLocalPath = (params['localPath'] ?? '').toString().trim();
          final rawPageTurnMode = (params['pageTurnMode'] ?? '').toString().trim();
          final link = BodockTbpLink(
            id: _nextTbpLinkId(),
            title: rawTitle.isEmpty ? '스마트 교과서' : rawTitle,
            url: rawUrl,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            localPath: rawLocalPath.isEmpty ? null : rawLocalPath,
            pageTurnMode: rawPageTurnMode.isEmpty ? null : rawPageTurnMode,
          );
          _savedTbpLinks.insert(0, link);
          final savedOk = await _persistTbpLinks(upserted: link);
          if (!savedOk) {
            _savedTbpLinks.removeWhere((e) => e.id == link.id);
            return {
              'ok': false,
              'error': 'TBP 링크 저장 실패: ${_tbpLinksPersistError ?? 'unknown'}',
            };
          }
          String uploadedDriveId = '';
          String storageOrigin = 'local-cache';
          if (accessToken != null && accessToken.isNotEmpty) {
            try {
              final up = await _driveWriteService.uploadFile(
                accessToken: accessToken,
                refreshToken: _cloudRefreshToken,
                fileName: link.fileName,
                bytes: utf8.encode(link.toTbpJsonString()),
                mimeType: 'application/vnd.bodock.tbp',
                parentFolderId: 'appDataFolder',
                onTokenRefreshed: (refreshed) async {
                  _cloudDriveToken = refreshed.accessToken;
                  if (refreshed.refreshToken != null &&
                      refreshed.refreshToken!.trim().isNotEmpty) {
                    _cloudRefreshToken = refreshed.refreshToken!.trim();
                  }
                  notifyListeners();
                },
              );
              uploadedDriveId = up.fileId ?? '';
              storageOrigin = 'drive-appdata';
            } catch (e) {
              debugPrint(
                '[BodockModuleManager] TBP AppData upload failed, keeping local cache: ${BodockErrorSanitizer.sanitize(e)}',
              );
              storageOrigin = 'local-cache';
            }
          }
          return {
            'ok': true,
            'origin': storageOrigin,
            'driveFileId': uploadedDriveId,
            'file': link.toFileEntry(),
          };
        case 'saveTbpState':
          final rawKeyUrl = (params['storageKeyUrl'] ?? '').toString().trim();
          final rawState = params['state'];
          if (rawKeyUrl.isEmpty || rawState is! Map) {
            return {'ok': false, 'error': 'Invalid TBP state payload'};
          }
          final incomingMap = Map<String, dynamic>.from(rawState);
          final stateKeyHash = _tbpStateKeyHash(rawKeyUrl);
          final tbpAccountScope = (_teacherId.trim().isNotEmpty
                  ? _teacherId.trim()
                  : _teacherEmail.trim().toLowerCase())
              .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
          final tbpKvKey = tbpAccountScope.isNotEmpty
              ? 'tbp_state_${tbpAccountScope}_$stateKeyHash'
              : 'tbp_state_$stateKeyHash';
          final stateFileName = 'bodock_tbp_state_v1_$stateKeyHash.json';
          // BDK-R36-C1: Merge disjoint hotspots/bookmarks with existing cached state instead of blind overwrite.
          final existingKv = await syscalls.kvGet('sys-cloud', tbpKvKey);
          final stateMap = Map<String, dynamic>.from(incomingMap);
          if (existingKv is Map) {
            final prevHotspots = existingKv['hotspots'];
            final nextHotspots = stateMap['hotspots'];
            if (prevHotspots is List && nextHotspots is List) {
              final byId = <String, Map<String, dynamic>>{};
              for (final h in prevHotspots.whereType<Map>()) {
                final m = Map<String, dynamic>.from(h);
                final id = (m['id'] ?? '').toString().trim();
                if (id.isNotEmpty) byId[id] = m;
              }
              for (final h in nextHotspots.whereType<Map>()) {
                final m = Map<String, dynamic>.from(h);
                final id = (m['id'] ?? '').toString().trim();
                if (id.isNotEmpty) byId[id] = m;
              }
              stateMap['hotspots'] = byId.values.toList(growable: false);
            }
          }
          await syscalls.kvSet('sys-cloud', tbpKvKey, stateMap);
          final tokenForState = (_cloudDriveToken?.trim().isNotEmpty == true
                  ? _cloudDriveToken!.trim()
                  : (_teacherDriveToken.trim().isNotEmpty
                      ? _teacherDriveToken.trim()
                      : null));
          String stateOrigin = 'local-kv';
          String stateDriveId = '';
          if (tokenForState != null && tokenForState.isNotEmpty) {
            try {
              final existingId = await _findDriveAppDataFileByName(
                accessToken: tokenForState,
                fileName: stateFileName,
              );
              final stateBytes = utf8.encode(jsonEncode(stateMap));
              if (existingId != null &&
                  RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(existingId)) {
                final patchUri = Uri.https(
                  'www.googleapis.com',
                  '/upload/drive/v3/files/${Uri.encodeComponent(existingId)}',
                  {'uploadType': 'media'},
                );
                final patchResp = await http
                    .patch(
                      patchUri,
                      headers: {
                        'Authorization': 'Bearer $tokenForState',
                        'Content-Type': 'application/json; charset=utf-8',
                      },
                      body: stateBytes,
                    )
                    .timeout(const Duration(seconds: 12));
                if (patchResp.statusCode >= 200 && patchResp.statusCode < 300) {
                  stateDriveId = existingId;
                  stateOrigin = 'drive-appdata';
                }
              } else {
                final up = await _driveWriteService.uploadFile(
                  accessToken: tokenForState,
                  refreshToken: _cloudRefreshToken,
                  fileName: stateFileName,
                  bytes: stateBytes,
                  mimeType: 'application/json',
                  parentFolderId: 'appDataFolder',
                  onTokenRefreshed: (refreshed) async {
                    _cloudDriveToken = refreshed.accessToken;
                    if (refreshed.refreshToken != null &&
                        refreshed.refreshToken!.trim().isNotEmpty) {
                      _cloudRefreshToken = refreshed.refreshToken!.trim();
                    }
                    notifyListeners();
                  },
                );
                stateDriveId = up.fileId ?? '';
                if (stateDriveId.isNotEmpty) stateOrigin = 'drive-appdata';
              }
            } catch (err) {
              debugPrint('[BodockModuleManager] saveTbpState Drive fallback: $err');
            }
          }
          return {
            'ok': true,
            'origin': stateOrigin,
            'driveFileId': stateDriveId,
            'fileName': stateFileName,
          };
        case 'loadTbpState':
          final loadKeyUrl = (params['storageKeyUrl'] ?? '').toString().trim();
          if (loadKeyUrl.isEmpty) {
            return {'ok': false, 'error': 'storageKeyUrl is required'};
          }
          final loadHash = _tbpStateKeyHash(loadKeyUrl);
          final loadScope = (_teacherId.trim().isNotEmpty
                  ? _teacherId.trim()
                  : _teacherEmail.trim().toLowerCase())
              .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
          final loadKvKey = loadScope.isNotEmpty
              ? 'tbp_state_${loadScope}_$loadHash'
              : 'tbp_state_$loadHash';
          final loadFileName = 'bodock_tbp_state_v1_$loadHash.json';
          final tokenForLoad = (_cloudDriveToken?.trim().isNotEmpty == true
                  ? _cloudDriveToken!.trim()
                  : (_teacherDriveToken.trim().isNotEmpty
                      ? _teacherDriveToken.trim()
                      : null));
          if (tokenForLoad != null && tokenForLoad.isNotEmpty) {
            try {
              final driveFileId = await _findDriveAppDataFileByName(
                accessToken: tokenForLoad,
                fileName: loadFileName,
              );
              if (driveFileId != null &&
                  RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(driveFileId)) {
                final dlUri = Uri.https(
                  'www.googleapis.com',
                  '/drive/v3/files/${Uri.encodeComponent(driveFileId)}',
                  {'alt': 'media'},
                );
                final dlResp = await http
                    .get(
                      dlUri,
                      headers: {'Authorization': 'Bearer $tokenForLoad'},
                    )
                    .timeout(const Duration(seconds: 12));
                if (dlResp.statusCode >= 200 && dlResp.statusCode < 300) {
                  final decoded = jsonDecode(utf8.decode(dlResp.bodyBytes));
                  if (decoded is Map) {
                    final map = Map<String, dynamic>.from(decoded);
                    await syscalls.kvSet('sys-cloud', loadKvKey, map);
                    return {
                      'ok': true,
                      'origin': 'drive-appdata',
                      'state': map,
                    };
                  }
                }
              }
            } catch (err) {
              debugPrint('[BodockModuleManager] loadTbpState Drive fallback: $err');
            }
          }
          final cachedState = await syscalls.kvGet('sys-cloud', loadKvKey);
          if (cachedState is Map) {
            return {
              'ok': true,
              'origin': 'local-kv',
              'state': Map<String, dynamic>.from(cachedState),
            };
          }
          return {'ok': true, 'origin': 'none', 'state': null};
        case 'updateTbpLink':
          if (!await _ensureTbpLinksLoadedForMutation()) {
            return {
              'ok': false,
              'error': '기존 TBP 링크를 불러오지 못해 작업을 중단했습니다: ${_tbpLinksLoadError ?? 'unknown'}',
            };
          }
          final updateId = (params['id'] ?? '').toString().trim();
          final updateUrl = (params['url'] ?? '').toString().trim();
          final updateTitle = (params['title'] ?? '').toString().trim();
          if (!BodockTbpLink.isValidTbpUrl(updateUrl)) {
            return {
              'ok': false,
              'error': '유효한 http(s) TBP 링크를 입력해 주세요.',
            };
          }
          final hasLocalPathParam = params.containsKey('localPath');
          final hasPageTurnModeParam = params.containsKey('pageTurnMode');
          final updateLocalPath = (params['localPath'] ?? '').toString().trim();
          final updatePageTurnMode = (params['pageTurnMode'] ?? '').toString().trim();
          final existingIdx =
              _savedTbpLinks.indexWhere((e) => e.id == updateId);
          final updatedLink = existingIdx >= 0
              ? _savedTbpLinks[existingIdx].copyWith(
                  title: updateTitle.isEmpty ? '스마트 교과서' : updateTitle,
                  url: updateUrl,
                  localPath: updateLocalPath.isEmpty ? null : updateLocalPath,
                  clearLocalPath: hasLocalPathParam && updateLocalPath.isEmpty,
                  pageTurnMode: updatePageTurnMode.isEmpty ? null : updatePageTurnMode,
                  clearPageTurnMode:
                      hasPageTurnModeParam && updatePageTurnMode.isEmpty,
                )
              : BodockTbpLink(
                  id: updateId.isEmpty ? _nextTbpLinkId() : updateId,
                  title: updateTitle.isEmpty ? '스마트 교과서' : updateTitle,
                  url: updateUrl,
                  createdAtMs: DateTime.now().millisecondsSinceEpoch,
                  localPath: updateLocalPath.isEmpty ? null : updateLocalPath,
                  pageTurnMode: updatePageTurnMode.isEmpty ? null : updatePageTurnMode,
                );
          final prevLink = existingIdx >= 0 ? _savedTbpLinks[existingIdx] : null;
          if (existingIdx >= 0) {
            _savedTbpLinks[existingIdx] = updatedLink;
          } else {
            _savedTbpLinks.insert(0, updatedLink);
          }
          final updatedOk = await _persistTbpLinks(upserted: updatedLink);
          if (!updatedOk) {
            if (prevLink != null && existingIdx >= 0) {
              _savedTbpLinks[existingIdx] = prevLink;
            } else {
              _savedTbpLinks.removeWhere((e) => e.id == updatedLink.id);
            }
            return {
              'ok': false,
              'error': 'TBP 링크 수정 저장 실패: ${_tbpLinksPersistError ?? 'unknown'}',
            };
          }
          return {
            'ok': true,
            'file': updatedLink.toFileEntry(),
          };
        case 'deleteTbpLink':
          if (!await _ensureTbpLinksLoadedForMutation()) {
            return {
              'ok': false,
              'error': '기존 TBP 링크를 불러오지 못해 작업을 중단했습니다: ${_tbpLinksLoadError ?? 'unknown'}',
            };
          }
          final deleteId = (params['id'] ?? '').toString().trim();
          if (deleteId.isEmpty) {
            return {'ok': false, 'error': '삭제할 TBP ID가 필요합니다.'};
          }
          final removedLinks = _savedTbpLinks
              .where((e) => e.id == deleteId)
              .toList(growable: false);
          _savedTbpLinks.removeWhere((e) => e.id == deleteId);
          final deletedOk = await _persistTbpLinks(deletedId: deleteId);
          if (!deletedOk) {
            _savedTbpLinks.insertAll(0, removedLinks);
            return {
              'ok': false,
              'error': 'TBP 링크 삭제 저장 실패: ${_tbpLinksPersistError ?? 'unknown'}',
            };
          }
          if (accessToken != null &&
              accessToken.isNotEmpty &&
              !deleteId.startsWith('tbp_')) {
            try {
              await http
                  .delete(
                    Uri.parse('$_driveApiBase/files/${Uri.encodeComponent(deleteId)}'),
                    headers: {'Authorization': 'Bearer $accessToken'},
                  )
                  .timeout(const Duration(seconds: 8));
            } catch (err) {
              debugPrint('[BodockModuleManager] suppressed error: $err');
            }
          }
          return {'ok': true, 'id': deleteId, 'deletedId': deleteId, 'removed': true};
        case 'listSavedTbpLinks':
          await _ensureTbpLinksLoaded(null);
          return {
            'ok': true,
            'files': _savedTbpLinks
                .map((e) => e.toFileEntry())
                .toList(growable: false),
          };
        case 'listFolder':
        case 'listFiles':
          await _ensureTbpLinksLoaded(null);
          final folder = params['folder']?.toString() ?? 'bst-save';
          String? driveFallbackError;
          if (accessToken != null && accessToken.isNotEmpty) {
            try {
              final driveFiles =
                  await _fetchGoogleDriveFolderFiles(folder, accessToken);
              final mergedDriveFiles = <Map<String, dynamic>>[...driveFiles];
              if (_savedTbpLinks.isNotEmpty) {
                final seenUrls = mergedDriveFiles
                    .map((f) => (f['tbpUrl'] ?? f['url'] ?? '').toString().trim())
                    .where((u) => u.isNotEmpty)
                    .toSet();
                final seenIds = mergedDriveFiles
                    .map((f) => (f['id'] ?? '').toString().trim())
                    .where((id) => id.isNotEmpty)
                    .toSet();
                for (final saved in _savedTbpLinks) {
                  if (!seenIds.contains(saved.id) &&
                      !seenUrls.contains(saved.url)) {
                    mergedDriveFiles.insert(0, saved.toFileEntry());
                  }
                }
              }
              return {
                'ok': true,
                'folder': folder,
                'files': mergedDriveFiles,
                'origin': 'drive',
              };
            } on _DriveAuthExpiredException catch (e) {
              return {
                'ok': false,
                'folder': folder,
                'files': _savedTbpLinks
                    .map((link) => link.toFileEntry())
                    .toList(growable: false),
                'origin': 'auth-expired',
                'error': e.message,
              };
            } catch (e) {
              final errStr = e.toString();
              // BDK-R60-06: log only the sanitized error; never echo raw
              // exception text (a FormatException carries a snippet of the
              // Drive response body) into the UI-facing payload.
              debugPrint(
                '[BodockModuleManager] sys-drive $method Drive fetch failed '
                '($folder): ${BodockErrorSanitizer.sanitize(e)}',
              );
              if (errStr.contains('403')) {
                driveFallbackError =
                    'Google Drive API 접근이 거부되었습니다 (HTTP 403 · API 비활성 또는 권한 부족).';
              } else if (e is TimeoutException ||
                  errStr.contains('SocketException') ||
                  errStr.contains('ClientException')) {
                driveFallbackError = 'Google Drive 네트워크 연결에 실패했습니다.';
              } else {
                driveFallbackError =
                    'Google Drive 조회에 실패했습니다. 잠시 후 다시 시도해 주세요.';
              }
            }
          }
          final fallbackFiles = folder == 'bst-textbookpro'
              ? [
                  {
                    'id': 'tbp_math_1',
                    'name': '중학 수학 1 (스마트 교과서).tbp',
                    'mimeType': 'application/vnd.bodock.tbp',
                  },
                  {
                    'id': 'tbp_science_1',
                    'name': '통합과학 실험 가이드.tbp',
                    'mimeType': 'application/vnd.bodock.tbp',
                  },
                ]
              : [
                  {
                    'id': 'sample_lesson_pdf',
                    'name': '오늘의 수업 자료.pdf',
                    'mimeType': 'application/pdf',
                  },
                  {
                    'id': 'sample_canva_bst',
                    'name': '단원 정리 교안.canva.bst',
                    'mimeType': 'application/json',
                  },
                ];
          final mergedFallback = <Map<String, dynamic>>[
            ..._savedTbpLinks.map((e) => e.toFileEntry()),
            ...fallbackFiles,
          ];
          return {
            'ok': true,
            'folder': folder,
            'files': mergedFallback,
            'origin': 'local-fallback',
            if (driveFallbackError != null) 'error': driveFallbackError,
          };
        case 'downloadFile':
          final fileId =
              params['fileId']?.toString() ?? params['id']?.toString() ?? '';
          final fileName = params['fileName']?.toString() ??
              params['name']?.toString() ??
              'file';
          if (fileId.isEmpty) {
            return {'ok': false, 'error': 'fileId is required'};
          }
          final dl = await downloadDriveFileToTemp(fileId, fileName);
          final downloadedPath = dl['localPath']?.toString();
          return {
            'ok': dl['ok'] == true &&
                downloadedPath != null &&
                downloadedPath.isNotEmpty,
            'localPath': ?downloadedPath,
            'path': ?downloadedPath,
            if (dl['error'] != null) 'error': dl['error'],
          };
        case 'refreshToken':
          final rt = params['refreshToken']?.toString().trim() ??
              _cloudRefreshToken ??
              '';
          if (rt.isEmpty) {
            return {'ok': false, 'error': 'refreshToken is not available'};
          }
          final refreshed = await _driveWriteService.refreshAccessToken(rt);
          if (refreshed == null) {
            return {'ok': false, 'error': 'Failed to refresh access token'};
          }
          _cloudDriveToken = refreshed.accessToken;
          if (refreshed.refreshToken != null &&
              refreshed.refreshToken!.isNotEmpty) {
            _cloudRefreshToken = refreshed.refreshToken;
          }
          notifyListeners();
          return {
            'ok': true,
            'accessToken': refreshed.accessToken,
            'expiresIn': refreshed.expiresInSeconds,
          };
        case 'uploadFile':
        case 'uploadPen':
        case 'uploadTbp':
          if (accessToken == null || accessToken.isEmpty) {
            return {'ok': false, 'error': 'Google Drive access token required'};
          }
          final fileName = params['name']?.toString() ??
              params['fileName']?.toString() ??
              (method == 'uploadPen'
                  ? 'note_${DateTime.now().millisecondsSinceEpoch}.pen'
                  : 'file_${DateTime.now().millisecondsSinceEpoch}.bin');
          final rawContent = params['content']?.toString() ?? '';
          final rawBase64 = params['base64'];
          if (rawBase64 != null && rawBase64 is! String) {
            return {'ok': false, 'error': 'invalid_params'};
          }
          final base64Data = rawBase64 is String ? rawBase64.trim() : '';
          final Uint8List bytes;
          if (base64Data.isNotEmpty) {
            try {
              bytes = base64Decode(base64Data);
            } on FormatException {
              // BDK-R60-03: malformed base64 used to throw an uncaught
              // FormatException whose text echoes the raw payload.
              return {'ok': false, 'error': 'invalid_params'};
            }
          } else {
            bytes = Uint8List.fromList(utf8.encode(rawContent));
          }
          final folder = params['folder']?.toString() ??
              (method == 'uploadPen'
                  ? 'bst-pen'
                  : (method == 'uploadTbp' ? 'bst-textbookpro' : 'bst-save'));
          final mimeType = params['mimeType']?.toString() ??
              (fileName.endsWith('.pen') || fileName.endsWith('.bstpen')
                  ? 'application/json'
                  : 'application/octet-stream');
          final upRes = await _driveWriteService.uploadFile(
            fileName: fileName,
            bytes: bytes,
            accessToken: accessToken,
            refreshToken: _cloudRefreshToken,
            mimeType: mimeType,
            folderName: folder,
            existingFileId: params['fileId']?.toString(),
            onTokenRefreshed: (refreshed) async {
              _cloudDriveToken = refreshed.accessToken;
              if (refreshed.refreshToken != null &&
                  refreshed.refreshToken!.trim().isNotEmpty) {
                _cloudRefreshToken = refreshed.refreshToken!.trim();
              }
              notifyListeners();
            },
          );
          return upRes.toJson();
        case 'deleteFile':
        case 'deleteTbpCascade':
          if (accessToken == null || accessToken.isEmpty) {
            return {'ok': false, 'error': 'Google Drive access token required'};
          }
          final delId =
              params['fileId']?.toString() ?? params['id']?.toString() ?? '';
          if (delId.isEmpty) {
            return {'ok': false, 'error': 'fileId is required'};
          }
          final delName = params['fileName']?.toString() ??
              params['name']?.toString();
          final cascadeRes = await _driveWriteService.deleteWithCascade(
            fileId: delId,
            fileName: delName,
            accessToken: accessToken,
            refreshToken: _cloudRefreshToken,
            pointerJson: params['pointerJson'] is Map
                ? Map<String, dynamic>.from(params['pointerJson'] as Map)
                : null,
            onTokenRefreshed: (refreshed) async {
              _cloudDriveToken = refreshed.accessToken;
              if (refreshed.refreshToken != null &&
                  refreshed.refreshToken!.trim().isNotEmpty) {
                _cloudRefreshToken = refreshed.refreshToken!.trim();
              }
              notifyListeners();
            },
          );
          return cascadeRes.toJson();
        case 'renameFile':
          if (accessToken == null || accessToken.isEmpty) {
            return {'ok': false, 'error': 'Google Drive access token required'};
          }
          final renameId =
              (params['fileId'] ?? params['id'] ?? '').toString().trim();
          final newName =
              (params['newName'] ?? params['name'] ?? '').toString().trim();
          if (renameId.isEmpty) {
            return {'ok': false, 'error': 'fileId is required'};
          }
          if (newName.isEmpty) {
            return {'ok': false, 'error': 'newName is required'};
          }
          final renameRes = await _driveWriteService.renameFile(
            fileId: renameId,
            newName: newName,
            accessToken: accessToken,
            refreshToken: _cloudRefreshToken,
            onTokenRefreshed: (refreshed) async {
              _cloudDriveToken = refreshed.accessToken;
              if (refreshed.refreshToken != null &&
                  refreshed.refreshToken!.trim().isNotEmpty) {
                _cloudRefreshToken = refreshed.refreshToken!.trim();
              }
              notifyListeners();
            },
          );
          return renameRes.toJson();
        case 'createMirroredFolder':
          final name = params['name']?.toString() ?? 'untitled';
          if (accessToken != null && accessToken.isNotEmpty) {
            final folderId = await _driveWriteService.ensureFolder(
              folderName: name,
              accessToken: accessToken,
              refreshToken: _cloudRefreshToken,
              onTokenRefreshed: (refreshed) async {
                _cloudDriveToken = refreshed.accessToken;
                notifyListeners();
              },
            );
            if (folderId != null && folderId.isNotEmpty) {
              return {
                'ok': true,
                'id': folderId,
                'name': name,
                'parent': params['parent'] ?? 'bst-pen',
              };
            }
          }
          return {
            'ok': true,
            'id': 'mirror_${name.hashCode.abs()}',
            'name': name,
            'parent': params['parent'] ?? 'bst-pen',
          };
        default:
          return {'ok': true, 'service': 'sys-drive', 'method': method};
      }
    });

    // 6. sys-school (synced with persisted OOBE profile & Boardest Control lookup)
    syscalls.registerService('sys-school', (method, params) async {
      switch (method) {
        case 'lookupSchool':
          final id = params['schoolId']?.toString() ?? _schoolId;
          final res = await lookupSchoolById(id);
          return res.toJson();
        case 'getProfile':
          final saved =
              await syscalls.kvGet('sys-school', _sysSchoolProfileKvKey);
          if (saved is Map<String, dynamic>) {
            return {
              ..._buildProfilePayload(),
              ...saved,
              'schoolName': (saved['schoolName']?.toString().isNotEmpty ?? false)
                  ? saved['schoolName']
                  : (_schoolName.isNotEmpty ? _schoolName : 'Bodock 스마트 스쿨'),
            };
          }
          return {
            ..._buildProfilePayload(),
            'schoolName':
                _schoolName.isNotEmpty ? _schoolName : 'Bodock 스마트 스쿨',
          };
        case 'getBellSchedule':
          return {
            'ok': true,
            'schoolId': _schoolId,
            'schoolName': _schoolName,
            'timeSettings': Map<String, dynamic>.from(_timeSettings),
            'bellSchedule': Map<String, dynamic>.from(_timeSettings),
            for (final key in _allTimeSettingsKeys)
              if (_timeSettings.containsKey(key)) key: _timeSettings[key],
          };
        case 'setProfile':
          final prevRole = _userRole;
          final prevSchoolId = _schoolId;
          final prevGrade = _grade;
          final prevClassNo = _classNo;
          final roleRaw = params['role']?.toString();
          if (roleRaw != null && validRoles.contains(roleRaw)) {
            _userRole = roleRaw;
          }
          if (params['schoolId'] != null) {
            _schoolId = params['schoolId'].toString().trim().toLowerCase();
          }
          if (params['schoolName'] != null) {
            _schoolName = params['schoolName'].toString().trim();
          }
          if (params['comciganCode'] != null) {
            _comciganCode = _parseIntValue(params['comciganCode']);
          }
          if (params['atptCode'] != null || params['officeCode'] != null) {
            _atptCode =
                (params['atptCode'] ?? params['officeCode']).toString().trim();
          }
          if (params['sdSchulCode'] != null) {
            _sdSchulCode = params['sdSchulCode'].toString().trim();
          }
          if (params['schoolCode'] != null) {
            _schoolCode = params['schoolCode'].toString().trim();
            if (_sdSchulCode.isEmpty) _sdSchulCode = _schoolCode;
            if (_schoolId.isEmpty && _schoolCode.isNotEmpty) {
              _schoolId = _schoolCode.toLowerCase();
            }
          }
          if (params['schoolKind'] != null) {
            _schoolKind = params['schoolKind'].toString().trim();
          }
          if (params['timeSettings'] is Map) {
            _timeSettings =
                Map<String, dynamic>.from(params['timeSettings'] as Map);
          } else if (params['bellSchedule'] is Map) {
            _timeSettings =
                Map<String, dynamic>.from(params['bellSchedule'] as Map);
          }
          if (params['grade'] is num) {
            _grade = (params['grade'] as num).toInt();
          }
          if (params['classNo'] is num) {
            _classNo = (params['classNo'] as num).toInt();
          }
          if (params['teacherDriveToken'] != null) {
            _teacherDriveToken = params['teacherDriveToken'].toString().trim();
          }
          if (params['teacherEmail'] != null) {
            _teacherEmail = params['teacherEmail'].toString().trim();
          }
          if (params['teacherName'] != null) {
            _teacherName = params['teacherName'].toString().trim();
          }
          if (params['teacherId'] != null) {
            _teacherId = params['teacherId'].toString().trim();
          }
          if (params['dedicatedRoom'] is bool) {
            _dedicatedRoom = params['dedicatedRoom'] as bool;
          }
          if (params['roomId'] != null) {
            _roomId = params['roomId'].toString().trim();
          }
          if (params['cafeteriaNum'] != null &&
              params['cafeteriaNum'].toString().trim().isNotEmpty) {
            _cafeteriaNum = params['cafeteriaNum'].toString().trim();
          }
          if (params['oobeCompleted'] is bool) {
            _oobeCompleted = params['oobeCompleted'] as bool;
          }
          if (prevSchoolId.isNotEmpty &&
              (prevRole != _userRole ||
                  prevSchoolId != _schoolId ||
                  prevGrade != _grade ||
                  prevClassNo != _classNo)) {
            _onClassroomIdentityChanged();
          }
          final merged = {
            ..._buildProfilePayload(),
            ...params,
            ..._buildProfilePayload(),
          };
          await syscalls.kvSet('sys-school', _sysSchoolProfileKvKey, merged);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_oobeProfilePrefKey, jsonEncode(merged));
          notifyListeners();
          return {'ok': true, 'profile': merged};
        default:
          return {'ok': true, 'service': 'sys-school', 'method': method};
      }
    });
    } // end if (!isStandalone)

    // 7. sys-pdf
    syscalls.registerService('sys-pdf', (method, params) async {
      switch (method) {
        case 'openPdf':
          final nativeRes = await _tryOpenLocalFileFromParams(params);
          if (nativeRes != null) return nativeRes;
          await syscalls.openModule('second-layer', {
            'url': params['url']?.toString() ?? BodockDomains.pdfPenViewerUrl,
            'title': params['title']?.toString() ?? 'PDF · 판서 뷰어',
            'moduleId': 'pdf-pen',
            if (params['fileId'] != null) 'fileId': params['fileId'],
          });
          return {'ok': true, 'engine': 'sys-pdf'};
        default:
          return {'ok': true, 'ready': true, 'engine': 'sys-pdf'};
      }
    });

    // 8. sys-tbp
    syscalls.registerService('sys-tbp', (method, params) async {
      switch (method) {
        case 'listTextbooks':
          if (isStandalone) {
            return bodockHostApiUnavailableEnvelope(
              feature: 'drive.listFiles',
              method: 'listTextbooks',
              hostMode: hostMode,
            );
          }
          return await syscalls.ipcCall(
            'sys-drive',
            'listFiles',
            {'folder': 'bst-textbookpro'},
          );
        case 'openTextbook':
          final nativeRes = await _tryOpenLocalFileFromParams(params);
          if (nativeRes != null) return nativeRes;
          final textbookId = params['id']?.toString() ?? 'tbp_math_1';
          final title = params['title']?.toString() ?? 'TextBook Pro 스마트 교과서';
          final url =
              params['url']?.toString() ?? BodockDomains.textbookProViewerUrl;
          await syscalls.openModule('second-layer', {
            'url': url,
            'title': title,
            'moduleId': 'sys-tbp',
            'textbookId': textbookId,
          });
          return {'ok': true, 'textbookId': textbookId, 'engine': 'sys-tbp'};
        default:
          return {'ok': true, 'engine': 'sys-tbp', 'method': method};
      }
    });

    // 9. sys-ppt-overlay
    syscalls.registerService('sys-ppt-overlay', (method, params) async {
      final nativeRes = await _tryOpenLocalFileFromParams(params);
      if (nativeRes != null) return nativeRes;
      switch (method) {
        case 'startOverlay':
          _pptOverlayActive = true;
          _pptOverlayTarget = params['type']?.toString() ?? 'ppt';
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        case 'stopOverlay':
          _pptOverlayActive = false;
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        case 'toggleOverlay':
          _pptOverlayActive = !_pptOverlayActive;
          if (params['type'] != null) {
            _pptOverlayTarget = params['type'].toString();
          }
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        default:
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
      }
    });

    // 10. sys-hwp (HWP / HWPX document viewer plugin)
    syscalls.registerService('sys-hwp', (method, params) async {
      switch (method) {
        case 'openHwp':
          final nativeRes = await _tryOpenLocalFileFromParams(params);
          if (nativeRes != null) return nativeRes;
          final url =
              params['url']?.toString() ?? BodockDomains.hwpViewerUrl;
          final title = params['title']?.toString() ?? 'HWPDock 한글 뷰어';
          await syscalls.openModule('second-layer', {
            'url': url,
            'title': title,
            'moduleId': 'sys-hwp',
            if (params['fileId'] != null) 'fileId': params['fileId'],
          });
          return {'ok': true, 'engine': 'sys-hwp', 'url': url};
        case 'listHwpFiles':
          if (isStandalone) {
            return bodockHostApiUnavailableEnvelope(
              feature: 'drive.listFiles',
              method: 'listHwpFiles',
              hostMode: hostMode,
            );
          }
          return await syscalls.ipcCall(
            'sys-drive',
            'listFiles',
            {'folder': 'bst-save'},
          );
        default:
          return {'ok': true, 'ready': true, 'engine': 'sys-hwp'};
      }
    });
  }

  static String _koreanWeekday(int weekday) {
    const names = ['월', '화', '수', '목', '금', '토', '일'];
    return names[(weekday - 1).clamp(0, 6)];
  }

  static DateTime? _tryParseYmd(String? ymd) {
    if (ymd == null) return null;
    final digits = ymd.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 8) return null;
    final y = int.tryParse(digits.substring(0, 4));
    final m = int.tryParse(digits.substring(4, 6));
    final d = int.tryParse(digits.substring(6, 8));
    if (y == null || m == null || d == null) return null;
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return dt;
  }

  /// BDK-R60-01: bounds for NEIS/Comcigan calendar IPC inputs. Out-of-range
  /// years used to reach `DateTime(...)` and throw an uncaught ArgumentError
  /// (or wrap into a negative/garbage date range).
  static const int _minNeisCalendarYear = 1900;
  static const int _maxNeisCalendarYear = 2100;
  static const int _maxMealOffsetDays = 3660;

  static bool _isValidNeisYear(int year) =>
      year >= _minNeisCalendarYear && year <= _maxNeisCalendarYear;

  static String _formatMonthDayWeekday(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$m/$d (${_koreanWeekday(dt.weekday)})';
  }

  static String _normalizeMealCode(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s == '1' || s == '조식') return '1';
    if (s == '3' || s == '석식') return '3';
    return '2';
  }

  static bool _isValidMealCacheEntry(
    dynamic raw, {
    required String expectedOffice,
    required String expectedSchool,
    required String expectedYmd,
    required String expectedMealCode,
  }) {
    if (raw is! Map) return false;
    final map = Map<String, dynamic>.from(raw);
    if (map['ok'] == false) return false;
    if (map['stub'] == true || map['isStub'] == true) return false;
    final err = map['error']?.toString().trim() ?? '';
    if (err.isNotEmpty) return false;
    final origin = (map['origin'] ?? '').toString().trim().toLowerCase();
    if (origin != 'neis') return false;
    final cachedOffice = (map['officeCode'] ?? '').toString().trim();
    if (cachedOffice.isNotEmpty &&
        expectedOffice.isNotEmpty &&
        cachedOffice != expectedOffice) {
      return false;
    }
    final cachedSchool = (map['schoolCode'] ?? '').toString().trim();
    if (cachedSchool.isNotEmpty &&
        expectedSchool.isNotEmpty &&
        cachedSchool != expectedSchool) {
      return false;
    }
    final cachedReqYmd = (map['requestedYmd'] ?? '').toString().trim();
    if (cachedReqYmd.isNotEmpty && cachedReqYmd != expectedYmd) {
      return false;
    }
    final cachedMealCode = (map['mealCode'] ?? '').toString().trim();
    if (cachedMealCode.isNotEmpty && cachedMealCode != expectedMealCode) {
      return false;
    }
    final dishes = map['dishes'];
    final resultCode =
        (map['resultCode'] ?? '').toString().trim().toUpperCase();
    if (dishes is! List) return false;
    if (dishes.isEmpty && resultCode != 'INFO-200') return false;
    // BDK-R57A-04: a corrupt updatedAt (object/bool/non-numeric string) would
    // throw in the TTL age check; reject the cache entry instead.
    if (_parseNullableIntValue(map['updatedAt']) == null) return false;
    return true;
  }

  static bool _isValidMonthMealsCacheEntry(
    dynamic raw, {
    required String expectedYm,
  }) {
    if (raw is! Map) return false;
    final map = Map<String, dynamic>.from(raw);
    if (map['ok'] == false) return false;
    if (map['stub'] == true || map['isStub'] == true) return false;
    final err = map['error']?.toString().trim() ?? '';
    if (err.isNotEmpty) return false;
    final origin = (map['origin'] ?? '').toString().trim().toLowerCase();
    if (origin != 'neis') return false;
    final cachedYm = (map['ym'] ?? '').toString().trim();
    if (cachedYm.isNotEmpty && cachedYm != expectedYm) return false;
    final cachedMeals = map['meals'];
    final cachedDays = map['days'];
    final resultCode =
        (map['resultCode'] ?? '').toString().trim().toUpperCase();
    if (resultCode == 'INFO-200') return true;
    final hasValidMeals = cachedMeals is Map &&
        cachedMeals.values.any((v) => v is Map && v.isNotEmpty);
    final hasValidDays =
        cachedDays is List && cachedDays.any((v) => v is Map && v.isNotEmpty);
    return hasValidMeals || hasValidDays;
  }

  Future<Map<String, dynamic>> _handleGetMeal(
    Map<String, dynamic> params,
  ) async {
    final nowUtc = _nowUtc();
    final now = nowUtc.toUtc().add(const Duration(hours: 9));
    // BDK-R57B-03: getMeal offsetDays arrives over IPC.
    final offsetDays = _parseNullableIntValue(params['offsetDays']) ?? 0;
    // BDK-R60-01: an absurd offsetDays overflowed into a 10-digit year ymd.
    if (offsetDays < -_maxMealOffsetDays || offsetDays > _maxMealOffsetDays) {
      return <String, dynamic>{
        'ok': false,
        'error': 'invalid_params',
        'offsetDays': offsetDays,
        'dishes': const <String>[],
      };
    }
    final targetDate = now.add(Duration(days: offsetDays));
    final todayYmd = _formatYmd(now);
    final tomorrowYmd = _formatYmd(now.add(const Duration(days: 1)));
    final requestedYmd = (params['ymd']?.toString().trim().isNotEmpty ?? false)
        ? params['ymd'].toString().trim()
        : _formatYmd(targetDate);
    final parsedTarget = _tryParseYmd(requestedYmd) ?? targetDate;
    final requestedMealCode =
        _normalizeMealCode(params['mealCode'] ?? params['mealType']);
    final forceRefresh = params['forceRefresh'] == true;

    var officeCode =
        (params['atptCode'] ?? params['officeCode'])?.toString().trim() ?? '';
    var schoolCode =
        (params['sdSchulCode'] ?? params['schoolCode'])?.toString().trim() ??
            '';

    if (officeCode.isEmpty) officeCode = _atptCode;
    if (schoolCode.isEmpty) schoolCode = _sdSchulCode;

    if ((officeCode.isEmpty || schoolCode.isEmpty) && (_schoolName.isNotEmpty || _sdSchulCode.isNotEmpty || _schoolId.isNotEmpty)) {
      final resolved = await _resolveNeisSchoolCodes(_schoolName);
      if (resolved != null) {
        officeCode = resolved.$1;
        schoolCode = resolved.$2;
        _atptCode = officeCode;
        _sdSchulCode = schoolCode;
        if (resolved.$3.isNotEmpty) _schoolKind = resolved.$3;
        await _persistProfile();
      }
    }

    if (officeCode.isEmpty &&
        schoolCode.isEmpty &&
        _schoolName.trim().isEmpty) {
      return <String, dynamic>{
        'ok': true,
        'ymd': requestedYmd,
        'requestedYmd': requestedYmd,
        'isExactDate': true,
        'dateLabel': '${_formatMonthDayWeekday(parsedTarget)} 급식',
        'offsetDays': offsetDays,
        'schoolName': '',
        'officeCode': '',
        'schoolCode': '',
        'mealCode': requestedMealCode,
        'dishes': const <String>[],
        'calories': '',
        'ntrInfo': '',
        'nutrition': '',
        'nutritionItems': const <Map<String, String>>[],
        'origin': 'unconfigured',
        'unconfigured': true,
      };
    }

    final officeKey = officeCode.isNotEmpty ? officeCode : 'demo';
    final schoolKey = schoolCode.isNotEmpty ? schoolCode : 'demo';
    final cacheKey = requestedMealCode == '2'
        ? 'neis_meal_${officeKey}_${schoolKey}_$requestedYmd'
        : 'neis_meal_${officeKey}_${schoolKey}_${requestedMealCode}_$requestedYmd';
    final flightKey = '$cacheKey|${forceRefresh ? 'force' : 'normal'}';

    final existingFlight = _inFlightMealFetches[flightKey];
    if (existingFlight != null) {
      return existingFlight;
    }

    final future = _executeGetMeal(
      params: params,
      nowUtc: nowUtc,
      offsetDays: offsetDays,
      todayYmd: todayYmd,
      tomorrowYmd: tomorrowYmd,
      requestedYmd: requestedYmd,
      parsedTarget: parsedTarget,
      requestedMealCode: requestedMealCode,
      forceRefresh: forceRefresh,
      officeCode: officeCode,
      schoolCode: schoolCode,
      cacheKey: cacheKey,
    );
    _inFlightMealFetches[flightKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightMealFetches[flightKey], future)) {
        _inFlightMealFetches.remove(flightKey);
      }
    }
  }

  Future<Map<String, dynamic>> _executeGetMeal({
    required Map<String, dynamic> params,
    required DateTime nowUtc,
    required int offsetDays,
    required String todayYmd,
    required String tomorrowYmd,
    required String requestedYmd,
    required DateTime parsedTarget,
    required String requestedMealCode,
    required bool forceRefresh,
    required String officeCode,
    required String schoolCode,
    required String cacheKey,
  }) async {
    // 1. Same-day/same-key TTL cache check (also evicts poisoned entries).
    final preCached = await syscalls.kvGet('sys-neis', cacheKey);
    if (preCached != null) {
      final validPreCache = _isValidMealCacheEntry(
        preCached,
        expectedOffice: officeCode,
        expectedSchool: schoolCode,
        expectedYmd: requestedYmd,
        expectedMealCode: requestedMealCode,
      );
      if (!validPreCache) {
        await syscalls.kvRemove('sys-neis', cacheKey);
      } else if (!forceRefresh) {
        final cachedMap = Map<String, dynamic>.from(preCached as Map);
        // BDK-R57A-04: updatedAt may be a numeric string in persisted KV.
        final updatedAt = _parseNullableIntValue(cachedMap['updatedAt']) ?? 0;
        final ageMs = nowUtc.millisecondsSinceEpoch - updatedAt;
        if (updatedAt > 0 &&
            ageMs >= 0 &&
            ageMs < _mealCacheTtl.inMilliseconds) {
          return <String, dynamic>{...cachedMap, 'fromCache': true};
        }
      }
    }

    if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
      try {
        final apiKey = (params['apiKey']?.toString().trim().isNotEmpty ?? false)
            ? params['apiKey'].toString().trim()
            : _neisApiKey;
        final fromYmd = _formatYmd(
          parsedTarget.subtract(const Duration(days: 4)),
        );
        final toYmd = _formatYmd(
          parsedTarget.add(const Duration(days: 6)),
        );
        final uri = Uri.parse(
          '$_neisBaseUrl/mealServiceDietInfo?KEY=${Uri.encodeQueryComponent(apiKey)}'
          '&Type=json&pIndex=1&pSize=50'
          '&ATPT_OFCDC_SC_CODE=${Uri.encodeQueryComponent(officeCode)}'
          '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(schoolCode)}'
          '&MLSV_FROM_YMD=${Uri.encodeQueryComponent(fromYmd)}'
          '&MLSV_TO_YMD=${Uri.encodeQueryComponent(toYmd)}',
        );
        final resp =
            await bodockHttpGet(uri, timeout: const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body);
          if (decoded is Map<String, dynamic>) {
            final info = decoded['mealServiceDietInfo'];
            if (info == null) {
              final resultObj = decoded['RESULT'];
              final code = resultObj is Map
                  ? (resultObj['CODE'] ?? '').toString().trim().toUpperCase()
                  : '';
              if (code == 'INFO-200') {
                final info200Result = <String, dynamic>{
                  'ok': true,
                  'ymd': requestedYmd,
                  'requestedYmd': requestedYmd,
                  'isExactDate': true,
                  'dateLabel': '${_formatMonthDayWeekday(parsedTarget)} 급식',
                  'offsetDays': offsetDays,
                  'schoolName': _schoolName,
                  'officeCode': officeCode,
                  'schoolCode': schoolCode,
                  'mealCode': requestedMealCode,
                  'dishes': const <String>[],
                  'calories': '',
                  'ntrInfo': '',
                  'nutrition': '',
                  'nutritionItems': const <Map<String, String>>[],
                  'origin': 'neis',
                  'resultCode': 'INFO-200',
                  'updatedAt': _nowUtc().millisecondsSinceEpoch,
                };
                await syscalls.kvSet('sys-neis', cacheKey, info200Result);
                return info200Result;
              }
              if (code.startsWith('ERROR-')) {
                final errMsg = resultObj is Map
                    ? (resultObj['MESSAGE'] ?? '').toString().trim()
                    : '';
                debugPrint(
                  '[BodockModuleManager] NEIS meal API error ($code): $errMsg',
                );
              }
            } else if (info is List && info.length > 1 && info[1] is Map) {
              final rows = (info[1] as Map)['row'];
              if (rows is List && rows.isNotEmpty) {
                // Group by MLSV_YMD, preferring requestedMealCode (and also
                // capturing dinner row when fetching default lunch so EatDock
                // can display dinner separately without cross-contamination).
                final byDate = <String, Map<String, dynamic>>{};
                final dinnerByDate = <String, Map<String, dynamic>>{};
                for (final rawRow in rows.whereType<Map>()) {
                  final rowMap = Map<String, dynamic>.from(rawRow);
                  final rowYmd = rowMap['MLSV_YMD']?.toString().trim() ?? '';
                  if (rowYmd.length != 8) continue;
                  final mealCode =
                      rowMap['MMEAL_SC_CODE']?.toString().trim() ?? '';
                  if (mealCode == '3') {
                    dinnerByDate[rowYmd] = rowMap;
                  }
                  if (requestedMealCode == '2') {
                    if (!byDate.containsKey(rowYmd) || mealCode == '2') {
                      byDate[rowYmd] = rowMap;
                    }
                  } else if (mealCode == requestedMealCode) {
                    byDate[rowYmd] = rowMap;
                  }
                }

                if (byDate.isNotEmpty) {
                  String chosenYmd;
                  bool isExactDate = false;
                  if (byDate.containsKey(requestedYmd)) {
                    chosenYmd = requestedYmd;
                    isExactDate = true;
                  } else {
                    final sortedDates = byDate.keys.toList()..sort();
                    final upcoming = sortedDates
                        .where((d) => d.compareTo(requestedYmd) > 0)
                        .toList();
                    final past = sortedDates
                        .where((d) => d.compareTo(requestedYmd) < 0)
                        .toList();
                    if (upcoming.isNotEmpty) {
                      chosenYmd = upcoming.first;
                    } else {
                      chosenYmd = past.last;
                    }
                  }

                  final row = byDate[chosenYmd]!;
                  final dishes = (row['DDISH_NM']?.toString() ?? '')
                      .split(RegExp(r'<br\s*/?>', caseSensitive: false))
                      .map((s) => s.trim())
                      .where((s) => s.isNotEmpty)
                      .toList();

                  final actualDate = _tryParseYmd(chosenYmd) ?? parsedTarget;
                  final isTargetWeekend =
                      parsedTarget.weekday == DateTime.saturday ||
                          parsedTarget.weekday == DateTime.sunday;
                  final String dateLabel;
                  if (isExactDate) {
                    dateLabel = '${_formatMonthDayWeekday(actualDate)} 급식';
                  } else {
                    final reason = isTargetWeekend ? '오늘은 주말' : '휴일 대체';
                    dateLabel =
                        '${_formatMonthDayWeekday(actualDate)} 급식 · $reason';
                  }

                  final rawNtrInfo = row['NTR_INFO']?.toString().trim() ?? '';
                  final nutritionItems = _parseNeisNutritionItems(rawNtrInfo);
                  final nutritionSummary = nutritionItems
                      .map((e) => '${e['label']} ${e['value']}'.trim())
                      .join(' · ');

                  final result = <String, dynamic>{
                    'ymd': chosenYmd,
                    'requestedYmd': requestedYmd,
                    'isExactDate': isExactDate,
                    'dateLabel': dateLabel,
                    'offsetDays': offsetDays,
                    'schoolName': _schoolName,
                    'officeCode': officeCode,
                    'schoolCode': schoolCode,
                    'mealCode': requestedMealCode,
                    'dishes': dishes,
                    'calories': row['CAL_INFO']?.toString().trim() ?? '',
                    'ntrInfo': rawNtrInfo,
                    'nutrition': nutritionSummary,
                    'nutritionItems': nutritionItems,
                    'origin': 'neis',
                    'updatedAt': _nowUtc().millisecondsSinceEpoch,
                  };

                  if (requestedMealCode == '2') {
                    final dinnerRow = dinnerByDate[chosenYmd];
                    if (dinnerRow != null) {
                      final dinnerDishes =
                          (dinnerRow['DDISH_NM']?.toString() ?? '')
                              .split(RegExp(r'<br\s*/?>', caseSensitive: false))
                              .map((s) => s.trim())
                              .where((s) => s.isNotEmpty)
                              .toList();
                      final dinnerRawNtr =
                          dinnerRow['NTR_INFO']?.toString().trim() ?? '';
                      final dinnerNtrItems =
                          _parseNeisNutritionItems(dinnerRawNtr);
                      result['dinnerDishes'] = dinnerDishes;
                      result['dinnerCalories'] =
                          dinnerRow['CAL_INFO']?.toString().trim() ?? '';
                      result['dinnerNtrInfo'] = dinnerRawNtr;
                      result['dinnerNutrition'] = dinnerNtrItems
                          .map((e) => '${e['label']} ${e['value']}'.trim())
                          .join(' · ');
                    }
                  }

                  await syscalls.kvSet('sys-neis', cacheKey, result);
                  if (requestedMealCode == '2') {
                    await _storeMealCache(
                      result,
                      requestedYmd,
                      todayYmd,
                      tomorrowYmd,
                      offsetDays: offsetDays,
                    );
                  }
                  return result;
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[BodockModuleManager] _handleGetMeal error ($requestedYmd): ${BodockErrorSanitizer.sanitize(e)}');
      }
    }

    final cached = await syscalls.kvGet('sys-neis', cacheKey);
    if (_isValidMealCacheEntry(
      cached,
      expectedOffice: officeCode,
      expectedSchool: schoolCode,
      expectedYmd: requestedYmd,
      expectedMealCode: requestedMealCode,
    )) {
      final cachedCopy = <String, dynamic>{
        ...Map<String, dynamic>.from(cached as Map),
        'fromCache': true,
      };
      return cachedCopy;
    } else if (cached != null) {
      await syscalls.kvRemove('sys-neis', cacheKey);
    }

    // BDK-R48-S1: never fabricate a sample menu/calorie figure (785.4 Kcal 등)
    // when NEIS has no row for the requested day. Return the same clean
    // INFO-200 empty payload the NEIS API itself reports for non-school days
    // so EatDock / home widgets show an honest empty state instead of stale
    // placeholder data.
    return <String, dynamic>{
      'ok': true,
      'ymd': requestedYmd,
      'requestedYmd': requestedYmd,
      'isExactDate': true,
      'dateLabel': '${_formatMonthDayWeekday(parsedTarget)} 급식',
      'offsetDays': offsetDays,
      'schoolName': _schoolName,
      'officeCode': officeCode,
      'schoolCode': schoolCode,
      'mealCode': requestedMealCode,
      'dishes': const <String>[],
      'calories': '',
      'ntrInfo': '',
      'nutrition': '',
      'nutritionItems': const <Map<String, String>>[],
      'origin': 'neis',
      'resultCode': 'INFO-200',
      'updatedAt': _nowUtc().millisecondsSinceEpoch,
    };
  }

  static List<Map<String, String>> _parseNeisNutritionItems(String raw) {
    if (raw.trim().isEmpty) return const [];
    final normalized = raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll('·', '\n')
        .replaceAll('：', ':')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
    final items = <Map<String, String>>[];
    for (final line in normalized.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final idx = trimmed.indexOf(':');
      if (idx > 0) {
        final label = trimmed.substring(0, idx).trim();
        final value = trimmed.substring(idx + 1).trim();
        if (label.isNotEmpty) {
          items.add({'label': label, 'value': value});
        }
      } else {
        items.add({'label': trimmed, 'value': ''});
      }
    }
    return items;
  }

  Future<void> _storeMealCache(
    Map<String, dynamic> result,
    String requestedYmd,
    String todayYmd,
    String tomorrowYmd, {
    int? offsetDays,
  }) async {
    // Re-evaluate current KST date at write time so a slow request spanning
    // midnight cannot overwrite the new day's cache with yesterday's meal.
    final liveNowKst = _nowUtc().toUtc().add(const Duration(hours: 9));
    final liveTodayYmd = _formatYmd(liveNowKst);
    final liveTomorrowYmd = _formatYmd(liveNowKst.add(const Duration(days: 1)));

    final prefs = await SharedPreferences.getInstance();
    var changed = false;
    if (requestedYmd == liveTodayYmd) {
      _cachedTodayMeal = result;
      await prefs.setString(_cacheTodayMealPrefKey, jsonEncode(result));
      changed = true;
    } else if (requestedYmd == liveTomorrowYmd) {
      _cachedTomorrowMeal = result;
      await prefs.setString(_cacheTomorrowMealPrefKey, jsonEncode(result));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static int? _parseOptionalInt(dynamic value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  /// Convenience helper to fetch & cache a full month of NEIS meals.
  Future<Map<String, dynamic>> fetchMonthMeals({
    int? year,
    int? month,
    bool forceRefresh = false,
  }) async {
    final res = await syscalls.ipcCall('sys-neis', 'getMonthMeals', {
      'year': ?year,
      'month': ?month,
      if (forceRefresh) 'forceRefresh': true,
    });
    if (res is Map<String, dynamic>) {
      return res;
    }
    if (res is Map) {
      return Map<String, dynamic>.from(res);
    }
    return <String, dynamic>{
      'ok': false,
      'origin': 'error',
      'error': '월간 급식 응답 형식이 올바르지 않습니다.',
      'meals': const <String, dynamic>{},
      'days': const <Map<String, dynamic>>[],
    };
  }

  Future<Map<String, dynamic>> _handleGetMonthMeals(
    Map<String, dynamic> params,
  ) async {
    final nowKst = _nowUtc().toUtc().add(const Duration(hours: 9));
    final year = _parseOptionalInt(params['year']) ?? nowKst.year;
    final month = (_parseOptionalInt(params['month']) ?? nowKst.month).clamp(1, 12);
    // BDK-R60-01: validate the year before DateTime(year, month + 1, 0).
    if (!_isValidNeisYear(year)) {
      return <String, dynamic>{
        'ok': false,
        'error': 'invalid_params',
        'year': year,
        'month': month,
        'meals': const <String, dynamic>{},
        'days': const <Map<String, dynamic>>[],
      };
    }
    final forceRefresh = params['forceRefresh'] == true;
    final ym = '$year${month.toString().padLeft(2, '0')}';
    final lastDay = DateTime(year, month + 1, 0).day;
    final fromYmd = '${ym}01';
    final toYmd = '$ym${lastDay.toString().padLeft(2, '0')}';

    var officeCode =
        (params['atptCode'] ?? params['officeCode'])?.toString().trim() ?? '';
    var schoolCode =
        (params['sdSchulCode'] ?? params['schoolCode'])?.toString().trim() ??
            '';
    if (officeCode.isEmpty) officeCode = _atptCode;
    if (schoolCode.isEmpty) schoolCode = _sdSchulCode;

    if ((officeCode.isEmpty || schoolCode.isEmpty) && (_schoolName.isNotEmpty || _sdSchulCode.isNotEmpty || _schoolId.isNotEmpty)) {
      final resolved = await _resolveNeisSchoolCodes(_schoolName);
      if (resolved != null) {
        officeCode = resolved.$1;
        schoolCode = resolved.$2;
        _atptCode = officeCode;
        _sdSchulCode = schoolCode;
        if (resolved.$3.isNotEmpty) _schoolKind = resolved.$3;
        await _persistProfile();
      }
    }

    final cacheKey =
        'neis_month_meals_${officeCode.isNotEmpty ? officeCode : 'demo'}_${schoolCode.isNotEmpty ? schoolCode : 'demo'}_$ym';
    final flightKey = '$cacheKey|${forceRefresh ? 'force' : 'normal'}';
    final existingFlight = _inFlightMonthMealFetches[flightKey];
    if (existingFlight != null) {
      return existingFlight;
    }

    final future = _executeGetMonthMeals(
      params: params,
      year: year,
      month: month,
      ym: ym,
      fromYmd: fromYmd,
      toYmd: toYmd,
      forceRefresh: forceRefresh,
      officeCode: officeCode,
      schoolCode: schoolCode,
      cacheKey: cacheKey,
    );
    _inFlightMonthMealFetches[flightKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightMonthMealFetches[flightKey], future)) {
        _inFlightMonthMealFetches.remove(flightKey);
      }
    }
  }

  Future<Map<String, dynamic>> _executeGetMonthMeals({
    required Map<String, dynamic> params,
    required int year,
    required int month,
    required String ym,
    required String fromYmd,
    required String toYmd,
    required bool forceRefresh,
    required String officeCode,
    required String schoolCode,
    required String cacheKey,
  }) async {
    String? failureReason;

    if (officeCode.isEmpty || schoolCode.isEmpty) {
      failureReason = '학교 코드가 설정되지 않아 월간 급식을 조회할 수 없습니다.';
    } else {
      try {
        final apiKey = (params['apiKey']?.toString().trim().isNotEmpty ?? false)
            ? params['apiKey'].toString().trim()
            : _neisApiKey;
        final uri = Uri.parse(
          '$_neisBaseUrl/mealServiceDietInfo?KEY=${Uri.encodeQueryComponent(apiKey)}'
          '&Type=json&pIndex=1&pSize=100'
          '&ATPT_OFCDC_SC_CODE=${Uri.encodeQueryComponent(officeCode)}'
          '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(schoolCode)}'
          '&MLSV_FROM_YMD=${Uri.encodeQueryComponent(fromYmd)}'
          '&MLSV_TO_YMD=${Uri.encodeQueryComponent(toYmd)}',
        );
        final resp =
            await bodockHttpGet(uri, timeout: const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body);
          if (decoded is! Map<String, dynamic>) {
            failureReason = 'NEIS 응답 형식이 올바르지 않습니다.';
          } else {
            final rawInfo = decoded['mealServiceDietInfo'];
            final info = rawInfo is List ? rawInfo : null;
            if (info == null) {
              // NEIS returns HTTP 200 with a top-level `RESULT` envelope for
              // both true empty periods (`INFO-200`) and API errors (`ERROR-*`).
              final resultObj = decoded['RESULT'];
              final code = resultObj is Map
                  ? (resultObj['CODE'] ?? '').toString().trim().toUpperCase()
                  : '';
              if (code == 'INFO-200') {
                final emptyMonth = <String, dynamic>{
                  'ok': true,
                  'year': year,
                  'month': month,
                  'ym': ym,
                  'schoolName': _schoolName,
                  'meals': const <String, dynamic>{},
                  'days': const <Map<String, dynamic>>[],
                  'origin': 'neis',
                  'resultCode': 'INFO-200',
                  'updatedAt': _nowUtc().millisecondsSinceEpoch,
                };
                await syscalls.kvSet('sys-neis', cacheKey, emptyMonth);
                return emptyMonth;
              }
              failureReason = code.isNotEmpty
                  ? 'NEIS 응답 오류 ($code)'
                  : '월간 급식 데이터를 파싱하지 못했습니다.';
            } else {
              final byDate = <String, Map<String, dynamic>>{};
              if (info.length > 1 && info[1] is Map) {
                final rows =
                    (info[1] as Map)['row'] as List<dynamic>? ?? const [];
                for (final rawRow in rows.whereType<Map>()) {
                  final rowYmd = rawRow['MLSV_YMD']?.toString().trim() ?? '';
                  if (rowYmd.length != 8) continue;
                  final mealCode =
                      rawRow['MMEAL_SC_CODE']?.toString().trim() ?? '';
                  if (!byDate.containsKey(rowYmd) || mealCode == '2') {
                    final dishes = (rawRow['DDISH_NM']?.toString() ?? '')
                        .split(RegExp(r'<br\s*/?>', caseSensitive: false))
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList();
                    final rawMealType =
                        rawRow['MMEAL_SC_NM']?.toString().trim() ?? '';
                    final effectiveMealType = rawMealType.isNotEmpty
                        ? rawMealType
                        : switch (mealCode) {
                            '1' => '조식',
                            '3' => '석식',
                            _ => '중식',
                          };
                    byDate[rowYmd] = {
                      'ymd': rowYmd,
                      'mealType': effectiveMealType,
                      'mealCode': mealCode,
                      'dishes': dishes,
                      'calories': rawRow['CAL_INFO']?.toString().trim() ?? '',
                      'nutrition': rawRow['NTR_INFO']?.toString().trim() ?? '',
                    };
                  }
                }
              }

              final sortedKeys = byDate.keys.toList()..sort();
              final result = <String, dynamic>{
                'year': year,
                'month': month,
                'ym': ym,
                'schoolName': _schoolName,
                'meals': byDate,
                'days': sortedKeys.map((k) => byDate[k]!).toList(),
                'origin': 'neis',
                'updatedAt': _nowUtc().millisecondsSinceEpoch,
              };
              if (byDate.isNotEmpty) {
                await syscalls.kvSet('sys-neis', cacheKey, result);
              }
              return result;
            }
          }
        } else {
          failureReason = 'NEIS 서버 응답 오류 (HTTP ${resp.statusCode})';
        }
      } catch (e) {
        debugPrint('[BodockModuleManager] _handleGetMonthMeals error ($ym): ${BodockErrorSanitizer.sanitize(e)}');
        failureReason = '월간 급식 정보를 불러오지 못했습니다.';
      }
    }

    if (!forceRefresh) {
      final cached = await syscalls.kvGet('sys-neis', cacheKey);
      if (_isValidMonthMealsCacheEntry(cached, expectedYm: ym)) {
        return <String, dynamic>{
          ...Map<String, dynamic>.from(cached as Map),
          'fromCache': true,
        };
      } else if (cached != null) {
        await syscalls.kvRemove('sys-neis', cacheKey);
      }
    }

    return <String, dynamic>{
      'ok': false,
      'year': year,
      'month': month,
      'ym': ym,
      'schoolName': _schoolName,
      'meals': const <String, dynamic>{},
      'days': const <Map<String, dynamic>>[],
      'origin': 'offline',
      'error': failureReason,
    };
  }

  /// Queries official NEIS `SchoolSchedule` API, filters weekends, and falls back gracefully offline.
  /// Reloads SharedPreferences from disk and notifies MemoDock KV listeners
  /// so cross-window / popup edits appear on the home MemoDock widget.
  Future<void> reloadMemoStorageAndNotify() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    syscalls.notifyKvExternalChange('mod-memo', 'notes_v1');
  }

  Future<Map<String, dynamic>> _handleGetSchedule(
    Map<String, dynamic> params,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rawFrom = params['fromYmd']?.toString().trim() ?? '';
    final rawTo = params['toYmd']?.toString().trim() ?? '';
    // BDK-R57B-04: getSchedule year/month arrive over IPC.
    final paramYear = _parseNullableIntValue(params['year']);
    final paramMonth = _parseNullableIntValue(params['month']);
    // BDK-R60-01: only a real calendar date (YYYYMMDD) is accepted as an
    // explicit range; 'abcdefgh' / '99999999' used to be sent to NEIS as-is.
    final parsedFrom = _tryParseYmd(rawFrom);
    final parsedTo = _tryParseYmd(rawTo);
    final String fromYmd;
    final String toYmd;
    if (parsedFrom != null && parsedTo != null) {
      fromYmd = _formatYmd(parsedFrom);
      toYmd = _formatYmd(parsedTo);
    } else if (paramYear != null && paramMonth != null) {
      if (!_isValidNeisYear(paramYear)) {
        return <String, dynamic>{
          'ok': false,
          'error': 'invalid_params',
          'year': paramYear,
          'month': paramMonth,
          'events': const <Map<String, dynamic>>[],
          'origin': 'offline',
        };
      }
      if (paramMonth >= 1 && paramMonth <= 12) {
        final firstDay = DateTime(paramYear, paramMonth, 1);
        final lastDay = DateTime(paramYear, paramMonth + 1, 0);
        fromYmd = _formatYmd(firstDay);
        toYmd = _formatYmd(lastDay);
      } else {
        fromYmd = _formatYmd(today);
        toYmd = _formatYmd(today.add(const Duration(days: 30)));
      }
    } else {
      fromYmd = _formatYmd(today);
      toYmd = _formatYmd(today.add(const Duration(days: 30)));
    }

    var officeCode =
        (params['atptCode'] ?? params['officeCode'])?.toString().trim() ?? '';
    var schoolCode =
        (params['sdSchulCode'] ?? params['schoolCode'])?.toString().trim() ??
            '';
    if (officeCode.isEmpty) officeCode = _atptCode;
    if (schoolCode.isEmpty) schoolCode = _sdSchulCode;

    if ((officeCode.isEmpty || schoolCode.isEmpty) && (_schoolName.isNotEmpty || _sdSchulCode.isNotEmpty || _schoolId.isNotEmpty)) {
      final resolved = await _resolveNeisSchoolCodes(_schoolName);
      if (resolved != null) {
        officeCode = resolved.$1;
        schoolCode = resolved.$2;
        _atptCode = officeCode;
        _sdSchulCode = schoolCode;
        if (resolved.$3.isNotEmpty) _schoolKind = resolved.$3;
        await _persistProfile();
      }
    }

    final cacheKey =
        'neis_schedule_${officeCode.isNotEmpty ? officeCode : 'demo'}_${schoolCode.isNotEmpty ? schoolCode : 'demo'}_${fromYmd}_$toYmd';

    if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
      try {
        final apiKey = (params['apiKey']?.toString().trim().isNotEmpty ?? false)
            ? params['apiKey'].toString().trim()
            : _neisApiKey;
        final uri = Uri.parse(
          '$_neisBaseUrl/SchoolSchedule?KEY=${Uri.encodeQueryComponent(apiKey)}'
          '&Type=json&pIndex=1&pSize=100'
          '&ATPT_OFCDC_SC_CODE=${Uri.encodeQueryComponent(officeCode)}'
          '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(schoolCode)}'
          '&AA_FROM_YMD=${Uri.encodeQueryComponent(fromYmd)}'
          '&AA_TO_YMD=${Uri.encodeQueryComponent(toYmd)}',
        );
        final resp =
            await bodockHttpGet(uri, timeout: const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
          final topResult = decoded['RESULT'];
          final topCode = topResult is Map
              ? (topResult['CODE']?.toString().trim().toUpperCase() ?? '')
              : '';
          final topMsg = topResult is Map
              ? (topResult['MESSAGE']?.toString().trim() ?? '')
              : '';
          if (topCode.startsWith('ERROR-')) {
            debugPrint(
              '[BodockModuleManager] _handleGetSchedule NEIS error ($fromYmd..$toYmd): $topCode $topMsg',
            );
            final cached = await syscalls.kvGet('sys-neis', cacheKey);
            if (cached is Map<String, dynamic> &&
                cached['events'] is List &&
                (cached['events'] as List).isNotEmpty) {
              return <String, dynamic>{...cached, 'fromCache': true};
            }
            return <String, dynamic>{
              'ok': false,
              'schoolName': _schoolName,
              'fromYmd': fromYmd,
              'toYmd': toYmd,
              'events': const <Map<String, dynamic>>[],
              'origin': 'error',
              'resultCode': topCode,
              'error': topMsg.isNotEmpty
                  ? 'NEIS 학사일정 조회 오류 ($topCode): $topMsg'
                  : 'NEIS 학사일정 조회 오류 ($topCode)',
            };
          }

          final info = decoded['SchoolSchedule'] as List<dynamic>?;
          final events = <Map<String, dynamic>>[];
          String resultCode = topCode.isNotEmpty ? topCode : 'INFO-000';
          if (info != null && info.length > 1) {
            final headList =
                (info[0] as Map<String, dynamic>?)?['head'] as List<dynamic>?;
            if (headList != null) {
              for (final h in headList.whereType<Map<String, dynamic>>()) {
                final hr = h['RESULT'];
                if (hr is Map && hr['CODE'] != null) {
                  resultCode = hr['CODE'].toString().trim().toUpperCase();
                }
              }
            }
            final rows =
                (info[1] as Map<String, dynamic>)['row'] as List<dynamic>? ??
                    const [];
            for (final row in rows.whereType<Map<String, dynamic>>()) {
              final ymd = row['AA_YMD']?.toString().trim() ?? '';
              final dt = _tryParseYmd(ymd);
              if (dt == null) continue;
              if (dt.weekday == DateTime.saturday ||
                  dt.weekday == DateTime.sunday) {
                continue;
              }
              final title = row['EVENT_NM']?.toString().trim() ?? '';
              if (title.isEmpty || title == '토요휴업일') continue;

              final diff = dt.difference(today).inDays;
              final dDay = diff == 0
                  ? 'D-Day'
                  : (diff > 0 ? 'D-$diff' : 'D+${-diff}');
              events.add({
                'ymd': ymd,
                'date':
                    '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}',
                'dDay': dDay,
                'title': title,
                'content': row['EVENT_CNTNT']?.toString().trim() ?? '',
                'eventType': row['SBTR_DD_SC_NM']?.toString().trim() ?? '',
              });
            }
          } else if (topCode == 'INFO-200') {
            resultCode = 'INFO-200';
          }
          events.sort((a, b) =>
              (a['ymd']?.toString() ?? '').compareTo(b['ymd']?.toString() ?? ''));

          final result = <String, dynamic>{
            'ok': true,
            'schoolName': _schoolName,
            'fromYmd': fromYmd,
            'toYmd': toYmd,
            'events': events,
            'origin': 'neis',
            'resultCode': resultCode,
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          };
          if (events.isNotEmpty || resultCode == 'INFO-200') {
            await syscalls.kvSet('sys-neis', cacheKey, result);
          }
          return result;
        }
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] _handleGetSchedule error ($fromYmd..$toYmd): ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }

    final cached = await syscalls.kvGet('sys-neis', cacheKey);
    if (cached is Map<String, dynamic>) {
      final cachedEvents = cached['events'];
      final cachedCode = (cached['resultCode'] ?? '').toString().toUpperCase();
      if (cachedEvents is List &&
          (cachedEvents.isNotEmpty || cachedCode == 'INFO-200')) {
        return cached;
      }
      await syscalls.kvRemove('sys-neis', cacheKey);
    }

    return <String, dynamic>{
      'schoolName': _schoolName,
      'fromYmd': fromYmd,
      'toYmd': toYmd,
      'events': const <Map<String, dynamic>>[],
      'origin': 'offline',
    };
  }

  Future<Map<String, dynamic>> _handleGetTimetable(
    Map<String, dynamic> params,
  ) async {
    // BDK-R57B-05: getTimetable grade/classNo/offset/weekday/comciganCode
    // arrive over IPC; parse before use instead of raw-casting.
    final grade = _parseNullableIntValue(params['grade']) ?? _grade;
    final classNo = _parseNullableIntValue(params['classNo']) ?? _classNo;
    if (grade < 1 || grade > 12 || classNo < 1 || classNo > 60) {
      return buildComciganFallbackPayload(
        warning: '올바르지 않은 학년/반 설정입니다 (학년 1~12, 반 1~60).',
        extra: {
          'ok': false,
          'errorCode': 'INVALID_GRADE_CLASS',
          'grade': grade,
          'classNo': classNo,
          'origin': 'fallback',
        },
      );
    }
    final offset = _parseNullableIntValue(params['offset']) ?? 0;
    final now = _currentNow();
    final kstNow = _normalizeToKst(now);
    final forceRefresh = params['forceRefresh'] == true;
    final rawWeekday = _parseNullableIntValue(params['weekday']) ?? kstNow.weekday;
    final isWeekend =
        rawWeekday == DateTime.saturday || rawWeekday == DateTime.sunday;
    final weekday = isWeekend ? 1 : rawWeekday.clamp(1, 5);
    final todayIsWeekend =
        kstNow.weekday == DateTime.saturday || kstNow.weekday == DateTime.sunday;
    final todayExpectedWeekday =
        todayIsWeekend ? 1 : kstNow.weekday.clamp(1, 5);
    final isOwnCurrentTimetable = offset == 0 &&
        grade == _grade &&
        classNo == _classNo &&
        weekday == todayExpectedWeekday;
    final targetWeekBase = DateTime.utc(kstNow.year, kstNow.month, kstNow.day)
        .add(Duration(days: offset * 7));
    final targetWeekMonday =
        targetWeekBase.subtract(Duration(days: targetWeekBase.weekday - 1));
    final targetWeekFromYmd = _formatYmd(targetWeekMonday);
    final targetWeekToYmd =
        _formatYmd(targetWeekMonday.add(const Duration(days: 4)));
    if (forceRefresh &&
        isOwnCurrentTimetable &&
        _cachedTodayTimetable != null &&
        isTimetableCacheWeekStale(_cachedTodayTimetable, now)) {
      _cachedTodayTimetable = null;
      final prefs = await BodockSafePrefsGuard.safeGetInstance();
      await prefs?.remove(_cacheTodayTimetablePrefKey);
      notifyListeners();
    }

    if (params['mode']?.toString().trim().toLowerCase() == 'teacher') {
      final teacherRes = await fetchTeacherTimetable(
        teacherNameOverride: params['teacher']?.toString() ??
            params['teacherName']?.toString(),
        offset: offset,
      );
      final weeklyMap =
          teacherRes['weekly'] as Map<String, dynamic>? ?? const {};
      final teacherDays = List<List<Map<String, dynamic>>>.generate(5, (i) {
        final rawDay = weeklyMap['${i + 1}'];
        if (rawDay is List) {
          return rawDay
              .whereType<Map>()
              .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
              .toList();
        }
        return const <Map<String, dynamic>>[];
      });
      final teacherPeriods = _pickDisplayPeriods(
        teacherDays,
        weekday: weekday,
        isWeekend: isWeekend,
      );
      return <String, dynamic>{
        ...teacherRes,
        'mode': 'teacher',
        'weekday': weekday,
        'isWeekend': isWeekend,
        'days': teacherDays,
        'periods': teacherPeriods,
        'origin': 'comcigan',
      };
    }

    var code = _parseNullableIntValue(params['comciganCode']) ?? _comciganCode;
    if (code == 0 && _schoolName.isNotEmpty) {
      code = await _searchComciganSchoolCode(_schoolName);
      if (code > 0) {
        _comciganCode = code;
        await _persistProfile();
      }
    }

    final schoolKey = _sdSchulCode.isNotEmpty
        ? _sdSchulCode
        : (code > 0 ? '$code' : 'demo');
    final cacheKey = offset == 0
        ? 'neis_tt_${schoolKey}_${grade}_${classNo}_d$weekday'
        : 'neis_tt_${schoolKey}_${grade}_${classNo}_d${weekday}_w$offset';

    // 1. PRIMARY: Direct Comcigan (`comci.net:4082/st`) using exact Boardest protocol
    if (code > 0 && !kIsWeb) {
      try {
        final rawDirect = await _comciganClient.fetchTimetableRaw(
          code,
          weekOffset: offset,
        );
        if (rawDirect != null) {
          final days = _comciganClient.parseWeeklyDays(
            rawDirect,
            grade: grade,
            classNo: classNo,
          );
          final periods = _pickDisplayPeriods(
            days,
            weekday: weekday,
            isWeekend: isWeekend,
          );
          if (periods.isNotEmpty) {
            final periodStartTimes =
                _DirectComciganClient.parsePeriodStartTimes(rawDirect);
            if (periodStartTimes.isNotEmpty &&
                _timeSettings['periodStartTimes'] == null) {
              _timeSettings = {
                ..._timeSettings,
                'periodStartTimes': periodStartTimes,
              };
              unawaited(_persistProfile());
            }
            final result = <String, dynamic>{
              'grade': grade,
              'classNo': classNo,
              'weekday': weekday,
              'isWeekend': isWeekend,
              'weekFromYmd': targetWeekFromYmd,
              'weekToYmd': targetWeekToYmd,
              'comciganCode': code,
              'schoolName': _schoolName.isNotEmpty
                  ? _schoolName
                  : _DirectComciganClient._fixMojibake(
                      rawDirect['학교명']?.toString() ?? '',
                    ),
              'schoolKind': _schoolKind,
              'days': days,
              'periods': periods,
              if (periodStartTimes.isNotEmpty)
                'periodStartTimes': periodStartTimes,
              'origin': 'comcigan',
              'source': 'comcigan-direct',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            };
            await syscalls.kvSet('sys-neis', cacheKey, result);
            if (isOwnCurrentTimetable) {
              await _storeTimetableCache(result);
            }
            return result;
          }
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }

    // 2. SECONDARY FALLBACK: Comcigan Cloudflare Worker proxy
    if (code > 0) {
      try {
        final uri = Uri.parse(
          '$_comciganBaseUrl/api/comcigan/lookup?code=$code&offset=$offset&grade=$grade&class=$classNo',
        );
        final resp = await _comciganHttpGet(uri);
        if (isComciganJsonResponse(resp)) {
          final decoded = jsonDecode(resp.body);
          final workerIsDegraded = decoded is Map &&
              (decoded['fallback'] == true ||
                  decoded['degraded'] == true ||
                  decoded['ok'] == false);
          List<List<Map<String, dynamic>>> days = List.generate(5, (_) => []);

          // Try rawJson inside worker payload using full Boardest Comcigan decoder first
          if (!workerIsDegraded && decoded is Map<String, dynamic>) {
            final workerData = decoded['data'];
            if (workerData is Map && workerData['rawJson'] is Map) {
              days = _comciganClient.parseWeeklyDays(
                Map<String, dynamic>.from(workerData['rawJson'] as Map),
                grade: grade,
                classNo: classNo,
              );
            }
          }

          if (!workerIsDegraded && !days.any((d) => d.isNotEmpty)) {
            days = List<List<Map<String, dynamic>>>.generate(
              5,
              (d) => _parseComciganTimetable(
                decoded,
                grade: grade,
                classNo: classNo,
                weekday: d + 1,
              ),
            );
          }

          final periods = _pickDisplayPeriods(
            days,
            weekday: weekday,
            isWeekend: isWeekend,
          );
          if (periods.isNotEmpty) {
            final result = <String, dynamic>{
              'grade': grade,
              'classNo': classNo,
              'weekday': weekday,
              'isWeekend': isWeekend,
              'weekFromYmd': targetWeekFromYmd,
              'weekToYmd': targetWeekToYmd,
              'comciganCode': code,
              'schoolName': _schoolName,
              'schoolKind': _schoolKind,
              'days': days,
              'periods': periods,
              'origin': 'comcigan',
              'source': 'comcigan-worker',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            };
            await syscalls.kvSet('sys-neis', cacheKey, result);
            if (isOwnCurrentTimetable) {
              await _storeTimetableCache(result);
            }
            return result;
          }
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }

    // 2.5. COMCIGAN PROXY BY-NEIS / BY-SCHOOL (before NEIS fallback so elective subjects like 수Ⅱ stay intact)
    var officeCode =
        (params['atptCode'] ?? params['officeCode'])?.toString().trim() ?? '';
    var schoolCode =
        (params['sdSchulCode'] ?? params['schoolCode'])?.toString().trim() ??
            '';
    if (officeCode.isEmpty) officeCode = _atptCode;
    if (schoolCode.isEmpty) schoolCode = _sdSchulCode;

    // BDK-R40-04c: Also try by-neis / by-school when a previously cached
    // comciganCode became stale and steps 1 & 2 failed to return a timetable.
    {
      Map<String, dynamic>? proxyRes;
      if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
        proxyRes = await fetchComciganByNeis(
          officeCode: officeCode,
          schoolCode: schoolCode,
          grade: grade,
          classNo: classNo,
          offset: offset,
        );
      }
      bool isFreshProxy(Map<String, dynamic>? res) =>
          res != null &&
          res['ok'] == true &&
          res['fallback'] != true &&
          res['degraded'] != true;
      if (!isFreshProxy(proxyRes) && _schoolName.isNotEmpty) {
        proxyRes = await fetchComciganBySchool(
          region: _atptCode,
          schoolName: _schoolName,
          grade: grade,
          classNo: classNo,
          offset: offset,
        );
      }
      if (isFreshProxy(proxyRes)) {
        final days = List<List<Map<String, dynamic>>>.generate(
          5,
          (d) => _parseComciganTimetable(
            proxyRes,
            grade: grade,
            classNo: classNo,
            weekday: d + 1,
          ),
        );
        final periods = _pickDisplayPeriods(
          days,
          weekday: weekday,
          isWeekend: isWeekend,
        );
        if (periods.isNotEmpty) {
          final resolvedCode = _parseIntValue(
            proxyRes?['comciganCode'] ?? proxyRes?['code'],
          );
          if (resolvedCode > 0 && _comciganCode != resolvedCode) {
            _comciganCode = resolvedCode;
            unawaited(_persistProfile());
          }
          final result = <String, dynamic>{
            'grade': grade,
            'classNo': classNo,
            'weekday': weekday,
            'isWeekend': isWeekend,
            'weekFromYmd': targetWeekFromYmd,
            'weekToYmd': targetWeekToYmd,
            'comciganCode': resolvedCode > 0 ? resolvedCode : code,
            'schoolName': _schoolName,
            'schoolKind': _schoolKind,
            'days': days,
            'periods': periods,
            'origin': 'comcigan',
            'source': 'comcigan-worker-by-school',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          };
          await syscalls.kvSet('sys-neis', cacheKey, result);
          if (isOwnCurrentTimetable) {
            await _storeTimetableCache(result);
          }
          return result;
        }
      }
    }

    // 3. FINAL FALLBACK: Official NEIS Timetable API (hisTimetable / misTimetable / elsTimetable)

    if ((officeCode.isEmpty || schoolCode.isEmpty) && (_schoolName.isNotEmpty || _sdSchulCode.isNotEmpty || _schoolId.isNotEmpty)) {
      final resolved = await _resolveNeisSchoolCodes(_schoolName);
      if (resolved != null) {
        officeCode = resolved.$1;
        schoolCode = resolved.$2;
        _atptCode = officeCode;
        _sdSchulCode = schoolCode;
        if (resolved.$3.isNotEmpty) _schoolKind = resolved.$3;
        await _persistProfile();
      }
    }

    if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
      final neisResult = await _fetchNeisTimetable(
        officeCode: officeCode,
        schoolCode: schoolCode,
        schoolKind: _schoolKind,
        grade: grade,
        classNo: classNo,
        weekday: weekday,
        isWeekend: isWeekend,
        offset: offset,
      );
      if (neisResult != null) {
        final enrichedNeis = <String, dynamic>{
          ...neisResult,
          if (isComciganProxyDegraded) 'comciganProxyStatus': _comciganProxyStatus,
          if (isComciganProxyDegraded && _comciganProxyLastHttpStatus != null)
            'comciganProxyHttpStatus': _comciganProxyLastHttpStatus,
        };
        await syscalls.kvSet('sys-neis', cacheKey, enrichedNeis);
        if (isOwnCurrentTimetable) {
          await _storeTimetableCache(enrichedNeis);
        }
        return enrichedNeis;
      }
    }

    // 3. Cached fallback (KV store or in-memory cache — reject stale-week entries)
    try {
      final cachedRaw = await syscalls.kvGet('sys-neis', cacheKey);
      if (cachedRaw is Map) {
        final cached = Map<String, dynamic>.from(cachedRaw);
        final cachedOrigin = (cached['origin'] ?? '').toString().trim().toLowerCase();
        final originValid = cachedOrigin.isEmpty ||
            cachedOrigin == 'comcigan' ||
            cachedOrigin == 'neis';
        final periodsRaw = cached['periods'];
        final daysRaw = cached['days'];
        final schemaValid = periodsRaw is List &&
            periodsRaw.isNotEmpty &&
            daysRaw is List &&
            daysRaw.length >= 5;
        final identityMatches =
            cached['ok'] != false &&
            cached['fallback'] != true &&
            originValid &&
            schemaValid &&
            (cached['grade'] == null ||
                _parseIntValue(cached['grade']) == grade) &&
            (cached['classNo'] == null ||
                _parseIntValue(cached['classNo']) == classNo);
        final isWeekValid =
            identityMatches && !isTimetableCacheWeekStale(cached, targetWeekMonday);
        final reconciled = !isWeekValid
            ? null
            : (isOwnCurrentTimetable
                ? _reconcileTimetableCacheForDate(cached, now)
                : cached);
        if (reconciled != null) {
          final fallbackCached = buildComciganFallbackPayload(
            warning: 'Comcigan/NEIS unavailable; using cached timetable.',
            cachedFallback: reconciled,
          );
          return fallbackCached;
        } else {
          await syscalls.kvRemove('sys-neis', cacheKey);
        }
      } else if (cachedRaw != null) {
        await syscalls.kvRemove('sys-neis', cacheKey);
      }
    } on Object catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }

    if (isOwnCurrentTimetable && _cachedTodayTimetable != null) {
      final reconciledMem =
          _reconcileTimetableCacheForDate(_cachedTodayTimetable, now);
      if (reconciledMem != null) {
        final memGrade = _parseNullableIntValue(reconciledMem['grade']);
        final memClass = _parseNullableIntValue(reconciledMem['classNo']);
        final memSchool = (reconciledMem['schoolName'] ?? '').toString().trim();
        final identityMatches = (memGrade == null || memGrade == grade) &&
            (memClass == null || memClass == classNo) &&
            (memSchool.isEmpty || _schoolName.isEmpty || memSchool == _schoolName);
        if (identityMatches) {
          final fallbackMem = buildComciganFallbackPayload(
            warning:
                'Comcigan/NEIS unavailable; using in-memory cached timetable.',
            cachedFallback: reconciledMem,
          );
          return fallbackMem;
        }
      } else {
        _cachedTodayTimetable = null;
        final prefs = await BodockSafePrefsGuard.safeGetInstance();
        await prefs?.remove(_cacheTodayTimetablePrefKey);
        notifyListeners();
      }
    }

    return buildComciganFallbackPayload(
      warning: 'Comcigan/NEIS unavailable; returning empty fallback timetable.',
      extra: {
        'grade': grade,
        'classNo': classNo,
        'weekday': weekday,
        'isWeekend': isWeekend,
        'comciganCode': code,
        'schoolName': _schoolName,
        'origin': 'fallback',
      },
    );
  }


  /// Deterministic hex hash matching BodockTbpAnnotationStore key normalization.
  static String _tbpStateKeyHash(String url) {
    final normalized = url.trim().toLowerCase();
    var h = 2166136261;
    for (final unit in normalized.codeUnits) {
      h ^= unit;
      h = (h * 16777619) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  Future<String?> _findDriveAppDataFileByName({
    required String accessToken,
    required String fileName,
  }) async {
    final escaped = fileName.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final q = "name = '$escaped' and trashed = false";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'spaces': 'appDataFolder',
      'q': q,
      'fields': 'files(id,name,modifiedTime)',
      'orderBy': 'modifiedTime desc',
      'pageSize': '1',
    });
    final resp = await http
        .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
    final decoded = jsonDecode(resp.body);
    if (decoded is Map && decoded['files'] is List) {
      final files = decoded['files'] as List;
      if (files.isNotEmpty && files.first is Map) {
        return (files.first as Map)['id']?.toString().trim();
      }
    }
    return null;
  }

  /// ZIP Central Directory preflight guard (R35 BDK-R35-05):
  /// Validates EOCD, entry count, total uncompressed size, compression ratio,
  /// path traversal, and Unix symlink mode bits before inflating `.BDM` archives.
  static final Set<String> _windowsReservedBaseNames = <String>{
    'con', 'prn', 'aux', 'nul',
    'com1', 'com2', 'com3', 'com4', 'com5', 'com6', 'com7', 'com8', 'com9',
    'lpt1', 'lpt2', 'lpt3', 'lpt4', 'lpt5', 'lpt6', 'lpt7', 'lpt8', 'lpt9',
  };

  static void preflightBdmZipCentralDirectory(
    List<int> bytes, {
    int maxEntries = 2000,
    int maxTotalUncompressedBytes = 128 * 1024 * 1024,
    int maxCompressionRatio = 100,
  }) {
    if (bytes.length < 22) {
      throw const FormatException('Invalid ZIP archive: too short');
    }
    int u16(int o) => bytes[o] | (bytes[o + 1] << 8);
    int u32(int o) =>
        bytes[o] |
        (bytes[o + 1] << 8) |
        (bytes[o + 2] << 16) |
        (bytes[o + 3] << 24);

    bool hasZip64ExtraField(int start, int length) {
      var cursor = start;
      final end = start + length;
      while (cursor + 4 <= end) {
        final headerId = u16(cursor);
        final dataSize = u16(cursor + 2);
        if (headerId == 0x0001) return true;
        if (cursor + 4 + dataSize > end) {
          throw const FormatException('Malformed ZIP extra field');
        }
        cursor += 4 + dataSize;
      }
      return false;
    }

    int eocdOffset = -1;
    final searchStart = (bytes.length - 65557).clamp(0, bytes.length - 22);
    for (var i = bytes.length - 22; i >= searchStart; i--) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 0x05 &&
          bytes[i + 3] == 0x06) {
        final commentLen = u16(i + 20);
        if (i + 22 + commentLen == bytes.length) {
          eocdOffset = i;
          break;
        }
      }
    }
    if (eocdOffset < 0) {
      throw const FormatException('Invalid ZIP archive: EOCD not found or trailing data present');
    }
    if (u16(eocdOffset + 20) != 0) {
      throw const FormatException('ZIP EOCD comments are not supported');
    }
    if (eocdOffset >= 20 && u32(eocdOffset - 20) == 0x07064b50) {
      throw const FormatException('ZIP64 EOCD locator is not supported');
    }

    final diskNum = u16(eocdOffset + 4);
    final cdStartDisk = u16(eocdOffset + 6);
    final diskEntries = u16(eocdOffset + 8);
    final totalEntries = u16(eocdOffset + 10);
    final cdSize = u32(eocdOffset + 12);
    final cdOffset = u32(eocdOffset + 16);

    if (diskNum != 0 || cdStartDisk != 0 || diskEntries != totalEntries) {
      throw const FormatException('Multi-disk ZIP archives are not supported');
    }
    if (totalEntries == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
      throw const FormatException('ZIP64 archives are not supported');
    }
    if (totalEntries > maxEntries) {
      throw FormatException('ZIP exceeds max entries ($totalEntries > $maxEntries)');
    }
    if (cdOffset > eocdOffset || cdSize != eocdOffset - cdOffset) {
      throw const FormatException('Invalid ZIP Central Directory bounds');
    }

    var pos = cdOffset;
    var totalUncompressed = 0;
    final seenLowerNames = <String>{};
    final entrySpans = <(int start, int end)>[];
    for (var idx = 0; idx < totalEntries; idx++) {
      if (pos + 46 > cdOffset + cdSize) {
        throw const FormatException('Truncated ZIP Central Directory entry');
      }
      if (u32(pos) != 0x02014b50) {
        throw const FormatException('Invalid ZIP Central Directory signature');
      }
      final gpbf = u16(pos + 8);
      final method = u16(pos + 10);
      final crc32 = u32(pos + 16);
      final compSize = u32(pos + 20);
      final uncompSize = u32(pos + 24);
      final nameLen = u16(pos + 28);
      final extraLen = u16(pos + 30);
      final commentLen = u16(pos + 32);
      final extAttr = u32(pos + 38);
      final lfhOffset = u32(pos + 42);

      if ((gpbf & 0x0001) != 0 || (gpbf & 0x0040) != 0 || method == 99) {
        throw const FormatException('Encrypted ZIP entries are not supported');
      }
      if (method != 0 && method != 8) {
        throw FormatException('Unsupported ZIP compression method: $method');
      }
      if (compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF || lfhOffset == 0xFFFFFFFF) {
        throw const FormatException('ZIP64 entry sizes/offsets are not supported');
      }
      if (pos + 46 + nameLen + extraLen + commentLen > cdOffset + cdSize) {
        throw const FormatException('Truncated ZIP entry metadata');
      }
      if (hasZip64ExtraField(pos + 46 + nameLen, extraLen)) {
        throw const FormatException('ZIP64 extra field is not supported');
      }
      final nameBytes = bytes.sublist(pos + 46, pos + 46 + nameLen);
      if (nameBytes.contains(0)) {
        throw const FormatException('Unsafe ZIP entry path: null byte');
      }
      final String name;
      try {
        name = utf8.decode(nameBytes, allowMalformed: false);
      } catch (_) {
        throw const FormatException('Unsafe ZIP entry path: invalid UTF-8');
      }
      if (RegExp(r'[\x01-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(name)) {
        throw FormatException('Unsafe ZIP entry path: control/bidi character in $name');
      }
      if (name.startsWith('/') ||
          name.startsWith('\\') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(name)) {
        throw FormatException('Unsafe ZIP entry path: $name');
      }
      final normalized = name.replaceAll('\\', '/');
      final segments = normalized.split('/');
      final canonicalParts = <String>[];
      for (final seg in segments) {
        if (seg.isEmpty || seg == '.') continue;
        if (seg == '..' || seg.contains(':')) {
          throw FormatException('Unsafe ZIP entry path: $name');
        }
        final trimmed = seg.replaceAll(RegExp(r'[. ]+$'), '');
        if (trimmed != seg) {
          throw FormatException('Unsafe ZIP entry path: trailing dot/space in $name');
        }
        final base = trimmed.split('.').first.toLowerCase();
        if (_windowsReservedBaseNames.contains(base)) {
          throw FormatException('Unsafe ZIP Windows reserved path: $name');
        }
        canonicalParts.add(trimmed);
      }
      final canonicalKey = canonicalParts.join('/').toLowerCase();
      if (canonicalKey.isNotEmpty) {
        if (canonicalKey.endsWith('.zip') ||
            canonicalKey.endsWith('.bdm') ||
            canonicalKey.endsWith('.bodock')) {
          throw FormatException('Nested archive entry rejected in ZIP: $name');
        }
        if (!seenLowerNames.add(canonicalKey)) {
          throw FormatException('Duplicate ZIP entry name rejected: $name');
        }
      }

      final unixMode = (extAttr >> 16) & 0xF000;
      if (unixMode == 0xA000) {
        throw FormatException('ZIP symlink entry rejected: $name');
      }
      if (method == 0 && compSize != uncompSize) {
        throw FormatException('ZIP STORE entry size mismatch: $name');
      }
      if (compSize == 0 && uncompSize > 0) {
        throw FormatException('ZIP compression ratio limit exceeded: $name');
      }
      if (compSize > maxTotalUncompressedBytes ||
          (uncompSize > 64 * 1024 &&
              compSize > 0 &&
              uncompSize > compSize * maxCompressionRatio)) {
        throw FormatException('ZIP compression ratio limit exceeded: $name');
      }
      totalUncompressed += uncompSize;
      if (totalUncompressed > maxTotalUncompressedBytes) {
        throw const FormatException('ZIP uncompressed size limit exceeded');
      }

      // BDK-R36-Z4 / BDK-R37-04: Verify Local File Header matches Central Directory
      if (lfhOffset + 30 > cdOffset || u32(lfhOffset) != 0x04034b50) {
        throw FormatException('Invalid ZIP Local File Header for: $name');
      }
      final lfhGpbf = u16(lfhOffset + 6);
      final lfhMethod = u16(lfhOffset + 8);
      final lfhCrc32 = u32(lfhOffset + 14);
      final lfhCompSize = u32(lfhOffset + 18);
      final lfhUncompSize = u32(lfhOffset + 22);
      final lfhNameLen = u16(lfhOffset + 26);
      final lfhExtraLen = u16(lfhOffset + 28);
      if ((lfhGpbf & 0x0001) != 0 || (lfhGpbf & 0x0040) != 0) {
        throw const FormatException('Encrypted ZIP LFH entry rejected');
      }
      if (lfhGpbf != gpbf || lfhMethod != method || lfhNameLen != nameLen) {
        throw FormatException('ZIP LFH/CD mismatch for: $name');
      }
      if (lfhCompSize == 0xFFFFFFFF || lfhUncompSize == 0xFFFFFFFF) {
        throw const FormatException('ZIP64 LFH sizes are not supported');
      }
      final lfhDataStart = lfhOffset + 30 + lfhNameLen + lfhExtraLen;
      if (lfhDataStart > cdOffset || lfhDataStart + compSize > cdOffset) {
        throw FormatException('Truncated ZIP LFH for: $name');
      }
      if (hasZip64ExtraField(lfhOffset + 30 + lfhNameLen, lfhExtraLen)) {
        throw const FormatException('ZIP64 LFH extra field is not supported');
      }
      for (var k = 0; k < nameLen; k++) {
        if (bytes[lfhOffset + 30 + k] != nameBytes[k]) {
          throw FormatException('ZIP LFH/CD filename mismatch for: $name');
        }
      }
      if ((lfhGpbf & 0x0008) == 0) {
        if (lfhCompSize != compSize ||
            lfhUncompSize != uncompSize ||
            lfhCrc32 != crc32) {
          throw FormatException('ZIP LFH/CD size or CRC mismatch for: $name');
        }
      } else {
        if (lfhCompSize != 0 || lfhUncompSize != 0) {
          throw FormatException('ZIP data descriptor LFH must declare zero sizes: $name');
        }
      }
      entrySpans.add((lfhOffset, lfhDataStart + compSize));

      pos += 46 + nameLen + extraLen + commentLen;
    }
    if (pos != cdOffset + cdSize) {
      throw const FormatException('Trailing unparsed bytes in ZIP Central Directory');
    }
    if (entrySpans.isNotEmpty) {
      entrySpans.sort((a, b) => a.$1.compareTo(b.$1));
      if (entrySpans.first.$1 != 0) {
        throw const FormatException('Invalid ZIP archive: unexpected data before first entry');
      }
      for (var i = 1; i < entrySpans.length; i++) {
        if (entrySpans[i].$1 < entrySpans[i - 1].$2) {
          throw const FormatException('Overlapping ZIP entry ranges rejected');
        }
      }
    }
  }

  /// Public idempotent entrypoint to guarantee core Layer 1A system services
  /// (`files-core`, `pen-tools`, `scheduler`, `class-messaging`, `tbp-viewer`,
  /// `office-overlay`, `timetable`) are registered regardless of whether
  /// `webview` (`second-layer`) is already installed (BDK-R37-01 / Sp11).
  bool ensureCoreSystemServicesRegistered() {
    if (isStandalone) return false;
    final added = _ensureCoreSystemServicesRegistered();
    if (added) {
      unawaited(
        _persistInstalled().catchError((Object err) {
          debugPrint('[BodockModuleManager] persist core services skipped: $err');
        }),
      );
      _safeNotifyListeners();
    }
    return added;
  }

  /// Ensures all canonical Layer 1A system services (including `timetable`) are
  /// registered as installed so clean installs and upgrades never display core
  /// system services as "미설치" in Store or omit TimetableDock from Bento (R35/R37).
  /// Returns `true` if at least one missing core service was registered.
  bool _ensureCoreSystemServicesRegistered() {
    const coreServices = <(String id, String name, String desc)>[
      ('class-messaging', '교실 메시징 서비스', '실시간 학급 메시지 및 공지 전송 서비스'),
      ('files-core', '파일 코어', '로컬·클라우드 수업 파일 입출력 코어'),
      ('scheduler', '스케줄러 서비스', '교시·일정·자동 절전 스케줄러'),
      ('pen-tools', '판서 도구 코어', '전자칠판 오버레이 판서 엔진'),
      ('tbp-viewer', 'TBP 교안 뷰어', '스마트 교과서 TBP 뷰어 및 핫스팟 엔진'),
      ('office-overlay', '오피스 오버레이', 'PPT/HWP 문서 오버레이 연동 서비스'),
      ('timetable', '컴시간 시간표', '컴시간 · 나이스 실시간 주간/오늘 시간표 서비스'),
    ];
    var addedAny = false;
    for (final svc in coreServices) {
      final hasAny = _installed.values.any(
        (m) => BodockModuleIds.canonicalize(m.id) == svc.$1,
      );
      if (!hasAny) {
        _installed[svc.$1] = BodockModuleManifest(
          id: svc.$1,
          name: svc.$2,
          version: bootstrapSystemModuleVersion,
          layer: BodockLayer.sysmod,
          entry: 'native',
          category: 'system',
          description: svc.$3,
          ui: const BodockUiSpec(),
          roles: const ['class', 'teacher'],
        );
        addedAny = true;
      }
    }
    if (addedAny) {
      _installedModulesVersion++;
    }
    return addedAny;
  }

  Future<void> _storeTimetableCache(Map<String, dynamic> result) async {
    if (_disposed) return;
    _cachedTodayTimetable = result;
    final prefs = await BodockSafePrefsGuard.safeGetInstance();
    if (_disposed) return;
    await prefs?.setString(_cacheTodayTimetablePrefKey, jsonEncode(result));
    notifyListeners();
  }

  List<Map<String, dynamic>> _pickDisplayPeriods(
    List<List<Map<String, dynamic>>> days, {
    required int weekday,
    required bool isWeekend,
  }) {
    if (!isWeekend) {
      final idx = (weekday - 1).clamp(0, 4);
      if (days[idx].isNotEmpty) return days[idx];
    } else {
      // On weekend, prefer Monday's timetable, then Friday's
      if (days[0].isNotEmpty) return days[0];
      if (days[4].isNotEmpty) return days[4];
    }
    for (final day in days) {
      if (day.isNotEmpty) return day;
    }
    return const [];
  }

  static String? _detectVacationOnlyLabel(List<String> subjects) {
    if (subjects.isEmpty) return null;
    const keywords = <String>[
      '겨울방학',
      '여름방학',
      '봄방학',
      '방학',
      '재량휴업일',
      '개교기념일',
      '공휴일',
      '휴업일',
    ];
    String? detected;
    for (final subj in subjects) {
      final matched = keywords.any((k) => subj.contains(k));
      if (!matched) return null;
      detected ??= subj;
    }
    return detected;
  }

  /// Queries official NEIS Timetable API (`hisTimetable` / `misTimetable` / `elsTimetable`)
  /// for the full Mon–Fri school week and returns normalized `days` (5-day list) and `periods`.
  Future<Map<String, dynamic>?> _fetchNeisTimetable({
    required String officeCode,
    required String schoolCode,
    required String schoolKind,
    required int grade,
    required int classNo,
    required int weekday,
    required bool isWeekend,
    required int offset,
  }) async {
    final endpoints = <String>[];
    if (schoolKind.contains('고등')) {
      endpoints.addAll(const ['hisTimetable', 'misTimetable', 'elsTimetable']);
    } else if (schoolKind.contains('중학')) {
      endpoints.addAll(const ['misTimetable', 'hisTimetable', 'elsTimetable']);
    } else if (schoolKind.contains('초등')) {
      endpoints.addAll(const ['elsTimetable', 'misTimetable', 'hisTimetable']);
    } else {
      endpoints.addAll(const ['hisTimetable', 'misTimetable', 'elsTimetable']);
    }

    final now = _currentNow();
    final base = DateTime(now.year, now.month, now.day)
        .add(Duration(days: offset * 7));
    // Monday of the current week (on Sat/Sun this is the just-finished Mon-Fri week)
    final currentMonday = base.subtract(Duration(days: base.weekday - 1));
    final candidateMondays = isWeekend
        ? [
            currentMonday,
            currentMonday.add(const Duration(days: 7)),
            currentMonday.subtract(const Duration(days: 7)),
          ]
        : [
            currentMonday,
            currentMonday.subtract(const Duration(days: 7)),
            currentMonday.add(const Duration(days: 7)),
          ];

    for (final endpoint in endpoints) {
      for (final monday in candidateMondays) {
        final friday = monday.add(const Duration(days: 4));
        final fromYmd = _formatYmd(monday);
        final toYmd = _formatYmd(friday);

        try {
          final uri = Uri.parse(
            '$_neisBaseUrl/$endpoint?KEY=${Uri.encodeQueryComponent(_neisApiKey)}'
            '&Type=json&pIndex=1&pSize=100'
            '&ATPT_OFCDC_SC_CODE=${Uri.encodeQueryComponent(officeCode)}'
            '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(schoolCode)}'
            '&GRADE=$grade&CLASS_NM=$classNo'
            '&TI_FROM_YMD=$fromYmd&TI_TO_YMD=$toYmd',
          );
          final resp = await bodockHttpGet(
            uri,
            timeout: const Duration(seconds: 12),
            client: neisHttpClientOverride,
          );
          if (resp.statusCode < 200 || resp.statusCode >= 300) continue;

          final decodedRaw = jsonDecode(resp.body);
          if (decodedRaw is! Map<String, dynamic>) continue;
          final resultObj = decodedRaw['RESULT'];
          if (resultObj is Map) {
            final code = resultObj['CODE']?.toString().trim() ?? '';
            if (code.startsWith('ERROR-')) {
              debugPrint('[BodockModuleManager] NEIS timetable API error ($code): ${resultObj['MESSAGE']}');
              return null;
            }
          }
          final section = decodedRaw[endpoint] as List<dynamic>?;
          if (section == null || section.length < 2) continue;
          final rowContainer = section[1];
          if (rowContainer is! Map<String, dynamic>) continue;
          final rows = rowContainer['row'] as List<dynamic>?;
          if (rows == null || rows.isEmpty) continue;

          final dayMaps = List<Map<int, Map<String, dynamic>>>.generate(
            5,
            (_) => <int, Map<String, dynamic>>{},
          );

          for (final rawRow in rows.whereType<Map<String, dynamic>>()) {
            final rowYmd = rawRow['ALL_TI_YMD']?.toString().trim() ?? '';
            final dt = _tryParseYmd(rowYmd);
            if (dt == null || dt.weekday < 1 || dt.weekday > 5) continue;
            final period = _parseIntValue(rawRow['PERIO']);
            if (period <= 0) continue;
            var subject = (rawRow['ITRT_CNTNT']?.toString() ?? '').trim();
            if (subject.startsWith('-')) {
              subject = subject.substring(1).trim();
            }
            if (subject.isEmpty) continue;
            final classroom = (rawRow['CLRM_NM']?.toString() ?? '').trim();

            dayMaps[dt.weekday - 1][period] = {
              'period': period,
              'subject': subject,
              'teacher': classroom,
              if (classroom.isNotEmpty) 'classroom': classroom,
            };
          }

          final days = dayMaps.map((periodMap) {
            final sortedKeys = periodMap.keys.toList()..sort();
            return sortedKeys.map((k) => periodMap[k]!).toList();
          }).toList();

          final periods = _pickDisplayPeriods(
            days,
            weekday: weekday,
            isWeekend: isWeekend,
          );

          if (periods.isNotEmpty) {
            final allSubjects = <String>[
              for (final d in days)
                for (final p in d) (p['subject']?.toString().trim() ?? ''),
            ].where((s) => s.isNotEmpty).toList();
            final vacationLabel = _detectVacationOnlyLabel(allSubjects);
            return <String, dynamic>{
              'grade': grade,
              'classNo': classNo,
              'weekday': weekday,
              'isWeekend': isWeekend,
              'comciganCode': _comciganCode,
              'schoolName': _schoolName,
              'schoolKind': _schoolKind,
              'endpoint': endpoint,
              'weekFromYmd': fromYmd,
              'weekToYmd': toYmd,
              'days': days,
              'periods': periods,
              'origin': 'neis',
              if (vacationLabel != null) 'isVacation': true,
              if (vacationLabel != null) 'vacationLabel': vacationLabel,
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            };
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] NEIS timetable week/endpoint attempt failed: ${BodockErrorSanitizer.sanitize(err)}');
        }
      }
    }

    return null;
  }

  /// Parses Comcigan worker `comcigan-v2` `timetable.{월~금}` maps, `__parsed__` structures,
  /// or raw Comcigan numeric arrays into normalized `[{period, subject, teacher}]` entries
  /// for [grade], [classNo], [weekday] (1=Mon..5=Fri).
  List<Map<String, dynamic>> _parseComciganTimetable(
    dynamic decoded, {
    required int grade,
    required int classNo,
    required int weekday,
  }) {
    if (decoded is! Map<String, dynamic>) return const [];

    // 1. Worker `comcigan-v2` top-level `timetable` map (keys: 월/화/수/목/금 -> [{period, subject, teacher, teacherKey}])
    if (decoded['fallback'] != true && decoded['timetable'] is Map) {
      const dayNames = ['', '월', '화', '수', '목', '금'];
      if (weekday >= 1 && weekday <= 5) {
        final dayList = (decoded['timetable'] as Map)[dayNames[weekday]];
        if (dayList is List) {
          final periods = <Map<String, dynamic>>[];
          for (var i = 0; i < dayList.length; i++) {
            final entry = dayList[i];
            if (entry is! Map) continue;
            final subject = (entry['subject'] ?? '').toString().trim();
            if (subject.isEmpty) continue;
            final teacher = (entry['teacher'] ?? '').toString().trim();
            final parsedPeriod = _parseIntValue(entry['period']);
            periods.add({
              'period': parsedPeriod > 0 ? parsedPeriod : (i + 1),
              'subject': subject,
              'teacher': teacher,
            });
          }
          if (periods.isNotEmpty) {
            periods.sort(
              (a, b) => (a['period'] as int).compareTo(b['period'] as int),
            );
            return periods;
          }
        }
      }
    }

    // 2. Worker `__parsed__` / `data.parsed` format (supports map or list nesting)
    final parsed = decoded['__parsed__'] ??
        (decoded['data'] is Map ? (decoded['data'] as Map)['parsed'] : null);
    if (parsed != null) {
      final fromParsed = _extractFromParsedComcigan(
        parsed,
        grade: grade,
        classNo: classNo,
        weekday: weekday,
      );
      if (fromParsed.isNotEmpty) return fromParsed;
    }

    // 3. Raw Comcigan arrays (`자료492` subjects, `자료446` teachers, `자료147` / `자료481` grid)
    final subjects = (decoded['자료492'] as List<dynamic>? ?? const [])
        .map((e) => e?.toString() ?? '')
        .toList();
    final teachers = (decoded['자료446'] as List<dynamic>? ?? const [])
        .map((e) => e?.toString() ?? '')
        .toList();
    final grid = decoded['자료147'] ?? decoded['자료481'];
    final sep = _parseIntValue(decoded['분리']);
    final divisor = sep >= 100 ? sep : 100;

    if (grid is List &&
        grade >= 0 &&
        grade < grid.length &&
        grid[grade] is List) {
      final gradeList = grid[grade] as List<dynamic>;
      if (classNo >= 0 && classNo < gradeList.length && gradeList[classNo] is List) {
        final classList = gradeList[classNo] as List<dynamic>;
        if (weekday >= 0 && weekday < classList.length && classList[weekday] is List) {
          final dayList = classList[weekday] as List<dynamic>;
          final periods = <Map<String, dynamic>>[];
          for (var p = 1; p < dayList.length; p++) {
            final code = _parseIntValue(dayList[p]);
            if (code <= 0) continue;
            final int teacherIdx;
            final int subjectIdx;
            if (divisor >= 1000) {
              // Matches functions/src/comcigan.js decodeCellIndices for sep=1000:
              // [group?] * 1_000_000 + subjectIdx * 1000 + teacherIdx
              subjectIdx = (code ~/ divisor) % divisor;
              teacherIdx = code % divisor;
            } else if (code >= 10000) {
              // Matches functions/src/comcigan.js decodeCellIndices for sep=100, n>=10000
              subjectIdx = code ~/ 1000;
              teacherIdx = code % 100;
            } else {
              teacherIdx = code ~/ divisor;
              subjectIdx = code % divisor;
            }
            final subject = (subjectIdx > 0 && subjectIdx < subjects.length)
                ? subjects[subjectIdx].trim()
                : '';
            final teacher = (teacherIdx > 0 && teacherIdx < teachers.length)
                ? teachers[teacherIdx].trim()
                : '';
            if (subject.isNotEmpty) {
              periods.add({
                'period': p,
                'subject': subject,
                'teacher': teacher,
              });
            }
          }
          return periods;
        }
      }
    }

    return const [];
  }

  List<Map<String, dynamic>> _extractFromParsedComcigan(
    dynamic parsed, {
    required int grade,
    required int classNo,
    required int weekday,
  }) {
    final dayNames = const ['', '월', '화', '수', '목', '금'];
    final dayName = weekday >= 1 && weekday <= 5 ? dayNames[weekday] : '월';

    dynamic node = parsed;
    if (node is Map && node['timetable'] != null) {
      node = node['timetable'];
    }

    dynamic gradeNode;
    if (node is Map) {
      gradeNode = node['$grade'] ?? node[grade];
    } else if (node is List) {
      gradeNode = grade < node.length
          ? node[grade]
          : (grade - 1 >= 0 && grade - 1 < node.length ? node[grade - 1] : null);
    }
    if (gradeNode == null) return const [];

    dynamic classNode;
    if (gradeNode is Map) {
      classNode = gradeNode['$classNo'] ?? gradeNode[classNo];
    } else if (gradeNode is List) {
      classNode = classNo < gradeNode.length
          ? gradeNode[classNo]
          : (classNo - 1 >= 0 && classNo - 1 < gradeNode.length
              ? gradeNode[classNo - 1]
              : null);
    }
    if (classNode == null) return const [];

    dynamic dayNode;
    if (classNode is Map) {
      dayNode = classNode['$weekday'] ??
          classNode[weekday] ??
          classNode['${weekday - 1}'] ??
          classNode[dayName];
    } else if (classNode is List) {
      // Handle 1-indexed (len >= 6) or 0-indexed (len == 5) weekday arrays.
      if (classNode.length == 5) {
        dayNode = classNode[weekday - 1];
      } else if (weekday < classNode.length) {
        dayNode = classNode[weekday];
      } else if (weekday - 1 < classNode.length) {
        dayNode = classNode[weekday - 1];
      }
    }
    if (dayNode is! List) return const [];

    final periods = <Map<String, dynamic>>[];
    for (var i = 0; i < dayNode.length; i++) {
      final entry = dayNode[i];
      if (entry == null) continue;
      if (entry is Map) {
        final subject = (entry['subject'] ?? entry['교과'] ?? entry['name'] ?? '')
            .toString()
            .trim();
        if (subject.isEmpty) continue;
        final teacher =
            (entry['teacher'] ?? entry['교사'] ?? '').toString().trim();
        final period = _parseIntValue(entry['period'] ?? entry['교시']);
        periods.add({
          'period': period > 0 ? period : (i + 1),
          'subject': subject,
          'teacher': teacher,
        });
      } else if (entry is String && entry.trim().isNotEmpty) {
        periods.add({
          'period': i + 1,
          'subject': entry.trim(),
          'teacher': '',
        });
      }
    }
    return periods;
  }

  static dynamic _extractFirestoreValue(dynamic field) {
    if (field is! Map) return null;
    if (field.containsKey('stringValue')) return field['stringValue'];
    if (field.containsKey('integerValue')) {
      return int.tryParse(field['integerValue'].toString()) ??
          field['integerValue'];
    }
    if (field.containsKey('doubleValue')) {
      return double.tryParse(field['doubleValue'].toString()) ??
          field['doubleValue'];
    }
    if (field.containsKey('booleanValue')) return field['booleanValue'];
    if (field.containsKey('mapValue')) {
      final mapFields =
          (field['mapValue'] as Map?)?['fields'] as Map<String, dynamic>?;
      if (mapFields == null) return <String, dynamic>{};
      return mapFields.map(
        (k, v) => MapEntry(k, _extractFirestoreValue(v)),
      );
    }
    if (field.containsKey('arrayValue')) {
      final values =
          (field['arrayValue'] as Map?)?['values'] as List<dynamic>? ??
              const [];
      return values.map(_extractFirestoreValue).toList();
    }
    return null;
  }

  static int _parseIntValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  /// Defensive nullable int reader for persisted cache fields (BDK-R56-01):
  /// accepts int, finite num and numeric strings (e.g. `"4"`); returns null
  /// for anything else instead of throwing on a raw cast.
  static int? _parseNullableIntValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.isFinite ? value.toInt() : null;
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(trimmed);
      return (asDouble != null && asDouble.isFinite) ? asDouble.toInt() : null;
    }
    return null;
  }

  static String _formatYmd(DateTime dt) =>
      '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}';

  /// Fetches a registry JSON document with a 25s timeout and 1 automatic retry
  /// (~800ms delay) on timeout or transient socket/TLS/client errors.
  Future<Map<String, dynamic>> _fetchRegistryJsonWithRetry(
    String url, {
    required String label,
  }) async {
    final uri = Uri.parse(url);
    final resp = await bodockHttpGet(
      uri,
      timeout: registryFetchTimeout,
      retries: 1,
      retryDelay: registryRetryDelay,
      client: _moduleHttpClientOverride,
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to load $label (${resp.statusCode})',
        uri: uri,
      );
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  static DateTime? _extractRegistryTimestamp(Map<String, dynamic> decoded) {
    final topRaw = decoded['generatedAt'] ?? decoded['updatedAt'];
    if (topRaw is String && topRaw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(topRaw.trim());
      if (parsed != null) return parsed.toUtc();
    }
    DateTime? maxModDt;
    final rawMods = decoded['modules'];
    if (rawMods is List) {
      for (final item in rawMods) {
        if (item is Map && item['updatedAt'] is String) {
          final dt = DateTime.tryParse((item['updatedAt'] as String).trim());
          if (dt != null) {
            final utc = dt.toUtc();
            if (maxModDt == null || utc.isAfter(maxModDt)) {
              maxModDt = utc;
            }
          }
        }
      }
    }
    return maxModDt;
  }

  /// Compares two valid registry responses from mirrors and returns `true` if
  /// [candidate] is strictly fresher than [current].
  static bool isFresherRegistrySnapshot(
    Map<String, dynamic> candidateJson,
    BodockRegistry candidateReg,
    Map<String, dynamic> currentJson,
    BodockRegistry currentReg,
  ) {
    final candTs = _extractRegistryTimestamp(candidateJson);
    final curTs = _extractRegistryTimestamp(currentJson);
    if (candTs != null && curTs != null && !candTs.isAtSameMomentAs(curTs)) {
      return candTs.isAfter(curTs);
    }
    if (candTs != null && curTs == null && candidateReg.modules.isNotEmpty) {
      return true;
    }
    if (candTs == null && curTs != null && currentReg.modules.isNotEmpty) {
      return false;
    }
    final curById = <String, BodockModuleManifest>{
      for (final m in currentReg.modules) m.id: m,
    };
    var candNewer = 0;
    var curNewer = 0;
    for (final m in candidateReg.modules) {
      final other = curById[m.id];
      if (other == null) continue;
      if (isNewerVersion(m.version, other.version)) {
        candNewer++;
      } else if (isNewerVersion(other.version, m.version)) {
        curNewer++;
      }
    }
    if (candNewer != curNewer) return candNewer > curNewer;
    if (candidateReg.schemaVersion != currentReg.schemaVersion) {
      return candidateReg.schemaVersion > currentReg.schemaVersion;
    }
    return candidateReg.modules.length > currentReg.modules.length;
  }

  static DateTime? _extractModuleTimestamp(
    Map<String, dynamic> rawJson,
    String moduleId,
  ) {
    final rawMods = rawJson['modules'];
    if (rawMods is List) {
      for (final item in rawMods) {
        if (item is Map && item['id']?.toString() == moduleId) {
          final ts = item['updatedAt'];
          if (ts is String && ts.trim().isNotEmpty) {
            final dt = DateTime.tryParse(ts.trim());
            if (dt != null) return dt.toUtc();
          }
          break;
        }
      }
    }
    return _extractRegistryTimestamp(rawJson);
  }

  static bool _hasTrustedHttpsModuleUrl(BodockModuleManifest manifest) {
    final rawUrl = (manifest.packageUrl ?? manifest.downloadUrl ?? manifest.url ?? '').trim();
    if (rawUrl.isEmpty) return false;
    final uri = Uri.tryParse(rawUrl);
    return uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty;
  }

  static bool _hasAnyExplicitModuleUrl(BodockModuleManifest manifest) {
    final rawUrl = (manifest.packageUrl ?? manifest.downloadUrl ?? manifest.url ?? '').trim();
    return rawUrl.isNotEmpty;
  }

  static const Set<String> _distinctCatalogDriveManagerIds = <String>{
    'drive-manager',
    'mod-drive-manager',
    'drive_manager',
    'mod_drive_manager',
    'drivemanager',
    'mod-drivemanager',
  };

  /// Computes the canonical merge key for registry deduplication.
  /// Normal aliases (e.g. `mod-clock` -> `clock`, `sys-auth` -> `auth`)
  /// collide under their canonical ID, while distinct published packages
  /// (`drive-manager` vs `cloud`) keep separate keys so all 38 approved
  /// modules remain intact.
  static String canonicalRegistryMergeKey(BodockModuleManifest mod) {
    final lower = mod.id.trim().toLowerCase();
    if (_distinctCatalogDriveManagerIds.contains(lower)) {
      return 'drive-manager';
    }
    return BodockModuleIds.canonicalize(mod.id);
  }

  static bool _shouldPreferMergedModule(
    BodockModuleManifest candidate,
    DateTime? candidateTs,
    int candidatePriority,
    BodockModuleManifest existing,
    DateTime? existingTs,
    int existingPriority,
  ) {
    final canonicalId = BodockModuleIds.canonicalize(existing.id);

    final existingHttps = _hasTrustedHttpsModuleUrl(existing);
    final candidateHttps = _hasTrustedHttpsModuleUrl(candidate);
    final existingSha = _normalizeSha256(existing.sha256);
    final candidateSha = _normalizeSha256(candidate.sha256);
    final candidateRawSha = candidate.sha256?.trim();
    final candidateMalformedSha = candidateRawSha != null &&
        candidateRawSha.isNotEmpty &&
        candidateSha == null;
    final existingValidVer = isValidSemver(existing.version);
    final candidateValidVer = isValidSemver(candidate.version);

    // Rule 0: Bodock-owned `oobe` is authoritative from the highest-priority
    // Bodock mirror. Within the same priority tier, accept updates only when
    // they do not downgrade version or weaken URL/SHA/pending integrity.
    if (canonicalId == 'oobe') {
      if (candidatePriority != existingPriority) {
        return candidatePriority < existingPriority;
      }
      if (!existing.isPending && candidate.isPending) return false;
      if (existingHttps && !candidateHttps) return false;
      if (existingSha != null && candidateSha == null) return false;
      if (candidateMalformedSha) return false;
      if (existingValidVer && !candidateValidVer) return false;
      if (existingValidVer &&
          candidateValidVer &&
          isNewerVersion(candidate.version, existing.version)) {
        return true;
      }
      return false;
    }

    // Rule 1: Never weaken pending state, URL trust, semver validity,
    // version monotonicity, or SHA-256 integrity — even on pending -> active.
    if (!existing.isPending && candidate.isPending) {
      return false;
    }
    if (existingHttps && !candidateHttps) {
      return false;
    }
    if (!existingHttps &&
        !candidateHttps &&
        _hasAnyExplicitModuleUrl(candidate) &&
        !_hasAnyExplicitModuleUrl(existing)) {
      return false;
    }
    if (existingValidVer && !candidateValidVer) {
      return false;
    }
    if (candidateMalformedSha) {
      return false;
    }
    if (existingSha != null && candidateSha == null) {
      return false;
    }
    if (existingValidVer &&
        candidateValidVer &&
        isNewerVersion(existing.version, candidate.version)) {
      return false;
    }

    // Pending -> active promotion is allowed ONLY after passing all trust,
    // version, and integrity checks above, and requiring a trusted HTTPS URL
    // plus a valid SHA-256 for downloadable packages.
    if (existing.isPending && !candidate.isPending) {
      if (!candidateHttps) return false;
      if (requiresVerifiedPackageSha256(candidate) && candidateSha == null) {
        return false;
      }
      return true;
    }

    if (!existingHttps && candidateHttps) {
      return true;
    }
    if (existingSha == null && candidateSha != null) {
      return true;
    }

    // Rule 2: Strictly newer valid semver wins (downgrades already rejected above).
    if (existingValidVer &&
        candidateValidVer &&
        isNewerVersion(candidate.version, existing.version)) {
      return true;
    }

    // Rule 3: Same version: strictly newer timestamp wins; ties break
    // deterministically by mirror priority, then canonical ID over legacy alias.
    if (candidateTs != null &&
        existingTs != null &&
        !candidateTs.isAtSameMomentAs(existingTs)) {
      return candidateTs.isAfter(existingTs);
    }
    if (candidateTs != null && existingTs == null) {
      return true;
    }
    if (candidateTs == null && existingTs != null) {
      return false;
    }
    if (candidatePriority != existingPriority) {
      return candidatePriority < existingPriority;
    }
    final candidateIsCanonical =
        candidate.id == canonicalRegistryMergeKey(candidate);
    final existingIsCanonical =
        existing.id == canonicalRegistryMergeKey(existing);
    if (candidateIsCanonical && !existingIsCanonical) {
      return true;
    }
    return false;
  }

  /// Deterministically merges multiple valid mirror snapshots so that:
  /// - No approved module (such as Bodock-only `oobe`) is arbitrarily dropped
  ///   when an external store mirror has a newer `generatedAt` timestamp.
  /// - Legacy aliases (e.g. `mod-clock` vs `clock`) collide under their
  ///   canonical ID rather than leaving duplicate entries.
  /// - Newer valid semver or newer-timestamp valid SHA-256 updates win per module.
  /// - Integrity is never weakened (never downgrades version, never drops valid
  ///   SHA-256 or HTTPS URL, never replaces active entries with `pending: true`,
  ///   and enforces trust/version/SHA policy even on `pending -> active`).
  static BodockRegistry mergeRegistrySnapshots(
    List<({String sourceUrl, int priority, Map<String, dynamic> rawJson, BodockRegistry registry})> snapshots,
  ) {
    if (snapshots.isEmpty) {
      throw StateError('Cannot merge empty registry snapshot list');
    }
    final ordered = List.of(snapshots)
      ..sort((a, b) => a.priority.compareTo(b.priority));

    var portalUrl = '';
    var cdnBaseUrl = '';
    var schemaVersion = 0;
    final mergedPresets = <String, BodockPreset>{};
    final moduleOrder = <String>[];
    final mergedModules = <String, ({BodockModuleManifest manifest, DateTime? ts, int priority})>{};

    for (final snap in ordered) {
      final reg = snap.registry;
      if (portalUrl.isEmpty && reg.portalUrl.trim().isNotEmpty) {
        portalUrl = reg.portalUrl;
      }
      if (cdnBaseUrl.isEmpty && reg.cdnBaseUrl.trim().isNotEmpty) {
        cdnBaseUrl = reg.cdnBaseUrl;
      }
      if (reg.schemaVersion > schemaVersion) {
        schemaVersion = reg.schemaVersion;
      }
      for (final entry in reg.presets.entries) {
        mergedPresets.putIfAbsent(entry.key, () => entry.value);
      }

      for (final mod in reg.modules) {
        final canonicalKey = canonicalRegistryMergeKey(mod);
        final modTs = _extractModuleTimestamp(snap.rawJson, mod.id);
        final existing = mergedModules[canonicalKey];
        if (existing == null) {
          moduleOrder.add(canonicalKey);
          mergedModules[canonicalKey] = (
            manifest: mod,
            ts: modTs,
            priority: snap.priority,
          );
        } else if (_shouldPreferMergedModule(
          mod,
          modTs,
          snap.priority,
          existing.manifest,
          existing.ts,
          existing.priority,
        )) {
          mergedModules[canonicalKey] = (
            manifest: mod,
            ts: modTs,
            priority: snap.priority,
          );
        }
      }
    }

    return BodockRegistry(
      portalUrl: portalUrl,
      cdnBaseUrl: cdnBaseUrl,
      presets: mergedPresets,
      modules: [
        for (final key in moduleOrder) mergedModules[key]!.manifest,
      ],
      schemaVersion: schemaVersion == 0 ? 3 : schemaVersion,
    );
  }

  Future<BodockRegistry> _fetchMergedRegistryFromTiers({
    required List<String> primaryCandidates,
    List<String> fallbackCandidates = const <String>[],
    required String baseLabel,
    Duration mirrorGraceTimeout = const Duration(seconds: 4),
  }) async {
    final snapshots =
        <({String sourceUrl, int priority, Map<String, dynamic> rawJson, BodockRegistry registry})>[];
    Object? lastErr;

    Future<int> probeTier(List<String> urls, int basePriority) async {
      if (urls.isEmpty) return 0;
      if (urls.length == 1) {
        try {
          final decoded = await _fetchRegistryJsonWithRetry(
            urls.first,
            label: basePriority == 0 ? baseLabel : 'fallback $baseLabel #$basePriority',
          );
          final parsed = BodockRegistry.fromJson(decoded);
          snapshots.add((
            sourceUrl: urls.first,
            priority: basePriority,
            rawJson: decoded,
            registry: parsed,
          ));
          return 1;
        } catch (err) {
          lastErr = err;
          debugPrint(
            '[BodockModuleManager] $baseLabel mirror (${urls.first}) failed ($err)',
          );
          return 0;
        }
      }

      final firstSuccess = Completer<void>();
      var tierSuccessCount = 0;
      final futures = <Future<void>>[];
      for (var i = 0; i < urls.length; i++) {
        final priority = basePriority + i;
        final url = urls[i];
        futures.add(() async {
          try {
            final decoded = await _fetchRegistryJsonWithRetry(
              url,
              label: priority == 0 ? baseLabel : 'fallback $baseLabel #$priority',
            );
            final parsed = BodockRegistry.fromJson(decoded);
            snapshots.add((
              sourceUrl: url,
              priority: priority,
              rawJson: decoded,
              registry: parsed,
            ));
            tierSuccessCount++;
            if (!firstSuccess.isCompleted) {
              firstSuccess.complete();
            }
          } catch (err) {
            lastErr = err;
            debugPrint(
              '[BodockModuleManager] $baseLabel mirror ($url) failed ($err)',
            );
          }
        }());
      }

      final allDone = Future.wait(futures);
      await Future.any<void>([
        allDone,
        firstSuccess.future.then((_) async {
          try {
            await allDone.timeout(mirrorGraceTimeout);
          } on TimeoutException {
            // Proceed with mirrors that responded within the grace window.
          }
        }),
      ]);
      return tierSuccessCount;
    }

    final primaryOk = await probeTier(primaryCandidates, 0);
    // Probe secondary/fallback mirrors only if at least one primary mirror
    // failed (partial outage or offline primary).
    if (primaryOk < primaryCandidates.length && fallbackCandidates.isNotEmpty) {
      await probeTier(fallbackCandidates, primaryCandidates.length);
    }

    if (snapshots.isEmpty) {
      throw lastErr ?? StateError('Failed to load $baseLabel');
    }
    return mergeRegistrySnapshots(snapshots);
  }

  /// Fetches the Layer 1A System Module registry from [sysmodRegistryUrl]
  /// (and GitHub Raw `main` fallback when using the default URL), merging
  /// reachable snapshots deterministically. Falls back to an existing cached
  /// registry or locally installed sysmod manifests when offline.
  Future<BodockRegistry> fetchSysmodRegistry({bool force = false}) async {
    if (isStandalone) {
      return _sysmodRegistry ??
          const BodockRegistry(
            portalUrl: '',
            cdnBaseUrl: '',
            presets: <String, BodockPreset>{},
            modules: <BodockModuleManifest>[],
            schemaVersion: 3,
          );
    }
    if (_sysmodRegistry != null && !force) return _sysmodRegistry!;
    final primaryCandidates = <String>[
      sysmodRegistryUrl,
      if (sysmodRegistryUrl == BodockDomains.sysmodRegistryUrl)
        fallbackSysmodRegistryUrl,
    ];
    try {
      _sysmodRegistry = await _fetchMergedRegistryFromTiers(
        primaryCandidates: primaryCandidates,
        baseLabel: 'sysmod registry',
      );
      notifyListeners();
      return _sysmodRegistry!;
    } catch (e) {
      if (_sysmodRegistry != null) {
        return _sysmodRegistry!;
      }
      final installedSysmods = _installed.values
          .where((m) =>
              m.layer == BodockLayer.sysmod ||
              requiredSystemModuleIds.contains(m.id))
          .toList(growable: false);
      if (hasAllRequiredSystemModules && installedSysmods.isNotEmpty) {
        _sysmodRegistry = BodockRegistry(
          portalUrl: '',
          cdnBaseUrl: '',
          presets: const {},
          modules: installedSysmods,
          schemaVersion: 3,
        );
        notifyListeners();
        return _sysmodRegistry!;
      }
      rethrow;
    }
  }

  /// Fetches the public Bodock Store registry across configured mirrors
  /// (Bodock/main + Bodock-store/main primary tier, with Hosting mirror and
  /// GitHub Pages secondary fallback) and merges reachable snapshots
  /// deterministically so neither stale HTTP 200 mirrors nor partial external
  /// registries drop approved modules (such as Bodock-only `oobe`).
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    if (isStandalone) {
      return _registry ??
          const BodockRegistry(
            portalUrl: '',
            cdnBaseUrl: '',
            presets: <String, BodockPreset>{},
            modules: <BodockModuleManifest>[],
            schemaVersion: 3,
          );
    }
    if (_registry != null && !force) return _registry!;
    final primaryCandidates = <String>[
      registryUrl,
      if (registryUrl == defaultStoreRegistryUrl) storeRepoRegistryUrl,
      if (registryUrl != defaultStoreRegistryUrl &&
          fallbackRegistryUrl != null &&
          fallbackRegistryUrl!.trim().isNotEmpty &&
          fallbackRegistryUrl!.trim() != registryUrl)
        fallbackRegistryUrl!.trim(),
    ];
    final fallbackCandidates = <String>[
      if (registryUrl == defaultStoreRegistryUrl) ...[
        secondaryStoreRegistryUrl,
        if (fallbackRegistryUrl != null &&
            fallbackRegistryUrl!.trim().isNotEmpty &&
            !primaryCandidates.contains(fallbackRegistryUrl!.trim()) &&
            fallbackRegistryUrl!.trim() != secondaryStoreRegistryUrl)
          fallbackRegistryUrl!.trim(),
      ],
    ];

    try {
      _registry = await _fetchMergedRegistryFromTiers(
        primaryCandidates: primaryCandidates,
        fallbackCandidates: fallbackCandidates,
        baseLabel: 'store registry',
      );
    } catch (err) {
      connectivity.reportFailure(source: 'store', error: err);
      rethrow;
    }
    _registryFetchedAt = DateTime.now();
    connectivity.reportSuccess(source: 'store');
    notifyListeners();
    return _registry!;
  }

  /// Downloads and installs all missing required Layer 1A system modules
  /// from [sysmodRegistryUrl].
  /// Reports per-module progress via [onProgress] and throws on network failure.
  /// Executes a Frozen-Kernel Root Module bootstrap plan dynamically without
  /// requiring a host binary reinstall. Native Flutter OOBE (`oobe`) is
  /// skipped because OOBE is always rendered natively in the host shell.
  /// Executes [plan] (or [BodockRootBootstrapPlan.defaultPlan]) at most once
  /// per manager session. Intended to be invoked from host shell boot (`onReady`).
  Future<Map<String, List<String>>> runDefaultRootBootstrapOnce({
    BodockRootBootstrapPlan? plan,
    Future<bool> Function(String moduleId)? installer,
  }) async {
    if (_disposed || _rootBootstrapExecuted) {
      return const <String, List<String>>{
        'installed': <String>[],
        'skipped': <String>[],
        'failed': <String>[],
      };
    }
    _rootBootstrapExecuted = true;
    return executeRootBootstrapPlan(
      plan ?? BodockRootBootstrapPlan.defaultPlan(),
      installer: installer,
    );
  }

  Future<Map<String, List<String>>> executeRootBootstrapPlan(
    BodockRootBootstrapPlan plan, {
    Future<bool> Function(String moduleId)? installer,
  }) async {
    if (installer == null && _registry == null) {
      try {
        await fetchRegistry();
      } catch (e) {
        // Offline or unreachable registry: continue gracefully with cached state.
        debugPrint(
          '[BodockModuleManager] root bootstrap fetchRegistry failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }
    final installed = <String>[];
    final skipped = <String>[];
    final failed = <String>[];
    final ordered = <String>{
      ...plan.bootstrapModules,
      ...plan.defaultWidgets,
    };

    for (final rawId in ordered) {
      final modId = rawId.trim();
      if (modId.isEmpty) continue;
      if (modId.toLowerCase() == 'oobe' ||
          modId.toLowerCase() == plan.oobeModuleId.toLowerCase() &&
              plan.oobeModuleId.toLowerCase() == 'oobe') {
        skipped.add(modId);
        continue;
      }
      if (findModuleById(modId) != null) {
        skipped.add(modId);
        continue;
      }
      try {
        final ok = installer != null
            ? await installer(modId)
            : await _installRootBootstrapModuleById(modId);
        if (ok) {
          installed.add(modId);
        } else {
          failed.add(modId);
        }
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] bootstrap module install failed for $modId: ${BodockErrorSanitizer.sanitize(e)}',
        );
        failed.add(modId);
      }
    }
    return <String, List<String>>{
      'installed': installed,
      'skipped': skipped,
      'failed': failed,
    };
  }

  Future<bool> _installRootBootstrapModuleById(String moduleId) async {
    final candidate = (_registry?.modules ?? const <BodockModuleManifest>[]).cast<BodockModuleManifest?>().firstWhere(
          (m) => m != null && m.id.toLowerCase() == moduleId.toLowerCase(),
          orElse: () => null,
        );
    if (candidate == null) return false;
    await installModule(candidate);
    return true;
  }

  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    if (isStandalone) return;
    onProgress?.call('시스템 모듈 레지스트리 연결 중 (${BodockDomains.cdnHost})...', 0.05, 0,
        requiredSystemModuleIds.length);
    final BodockRegistry sysReg;
    try {
      sysReg = await fetchSysmodRegistry(force: true);
    } catch (e) {
      if (_ensureCoreSystemServicesRegistered()) {
        await _persistInstalled();
      }
      if (hasAllRequiredSystemModules) {
        onProgress?.call(
          '오프라인 모드: 설치된 필수 시스템 모듈로 시작합니다 (${requiredSystemModuleIds.length}/${requiredSystemModuleIds.length})',
          1.0,
          requiredSystemModuleIds.length,
          requiredSystemModuleIds.length,
        );
        notifyListeners();
        return;
      }
      rethrow;
    }

    final remoteById = <String, BodockModuleManifest>{
      for (final m in sysReg.modules) m.id: m,
    };

    // Order required system modules first, followed by any additional sysmod entries.
    // Never install or queue modules marked `pending: true` (e.g. unbuilt `oobe`),
    // matching bodock_bootstrap_host.dart's rule.
    final orderedTargets = <BodockModuleManifest>[];
    for (final reqId in requiredSystemModuleIds) {
      final mod = remoteById[reqId];
      if (mod != null && !mod.shouldSkipBootstrapDownload) {
        orderedTargets.add(mod);
      }
    }
    for (final mod in sysReg.modules) {
      if (!mod.shouldSkipBootstrapDownload &&
          !requiredSystemModuleIds.contains(mod.id) &&
          mod.layer == BodockLayer.sysmod) {
        orderedTargets.add(mod);
      }
    }

    final toInstall = <BodockModuleManifest>[];
    for (final remote in orderedTargets) {
      final canonicalRemoteId = BodockModuleIds.canonicalize(remote.id);
      BodockModuleManifest? current = _installed[remote.id] ?? _installed[canonicalRemoteId];
      if (current == null) {
        for (final entry in _installed.values) {
          if (BodockModuleIds.canonicalize(entry.id) == canonicalRemoteId) {
            current = entry;
            break;
          }
        }
      }
      final abSlotMissing = !kIsWeb &&
          _evcRuntime != null &&
          (canonicalRemoteId == 'webview' || remote.isBdmPackage) &&
          !(await _evcRuntime!.hasRunnableSlotOnDisk(canonicalRemoteId));
      var localDirMissing = false;
      if (!kIsWeb &&
          current?.localPath != null &&
          current!.localPath!.isNotEmpty) {
        try {
          localDirMissing = !Directory(current.localPath!).existsSync();
        } catch (e) {
          debugPrint(
            '[BodockModuleManager] localDirMissing check failed for ${remote.id}: $e',
          );
          localDirMissing = true;
        }
      }
      if (current == null || abSlotMissing || localDirMissing) {
        toInstall.add(remote);
      } else if (hasAvailableModuleUpdate(remote, current)) {
        _availableUpdates[remote.id] = remote;
      }
    }

    final total = toInstall.length;
    if (total == 0) {
      await _ensureWebViewBdmFromStoreRegistry();
      final seeded = _ensureCoreSystemServicesRegistered();
      if (seeded) {
        await _persistInstalled();
      }
      onProgress?.call(
        '필수 시스템 모듈 확인 완료 (${orderedTargets.length}개 탑재됨)',
        1.0,
        orderedTargets.length,
        orderedTargets.length,
      );
      if (seeded || _availableUpdates.isNotEmpty) {
        _safeNotifyListeners();
      }
      return;
    }

    for (var i = 0; i < total; i++) {
      final rawMod = toInstall[i];
      final mod = isNewerVersion(bootstrapSystemModuleVersion, rawMod.version)
          ? rawMod.copyWith(version: bootstrapSystemModuleVersion)
          : rawMod;
      final progress = 0.1 + (0.85 * (i / total));
      onProgress?.call(
        '시스템 모듈 설치 중: ${mod.name} (${i + 1}/$total)',
        progress,
        i,
        total,
      );
      await installModule(mod);
      _availableUpdates.remove(mod.id);
    }

    await _ensureWebViewBdmFromStoreRegistry();
    if (_ensureCoreSystemServicesRegistered()) {
      await _persistInstalled();
    }
    onProgress?.call(
      'Layer 1A 시스템 모듈 설치 완료 ($total/$total)',
      1.0,
      total,
      total,
    );
    notifyListeners();
  }

  /// Checks BOTH [sysmodRegistryUrl] and [registryUrl] for newer versions of
  /// all currently installed modules (System + First-Party + Second-Party).
  Future<List<BodockModuleManifest>> checkAllUpdates() async {
    Object? sysErr;
    Object? storeErr;

    BodockRegistry? sysReg;
    BodockRegistry? storeReg;

    await Future.wait([
      () async {
        try {
          sysReg = await fetchSysmodRegistry(force: true);
        } catch (e) {
          sysErr = e;
        }
      }(),
      () async {
        try {
          storeReg = await fetchRegistry(force: true);
        } catch (e) {
          storeErr = e;
        }
      }(),
    ]);

    if (sysReg == null && storeReg == null) {
      throw sysErr ?? storeErr ?? StateError('레지스트리 서버에 연결할 수 없습니다.');
    }

    final combinedRemote = <String, BodockModuleManifest>{};
    for (final m in sysReg?.modules ?? const <BodockModuleManifest>[]) {
      if (m.isPending) continue;
      final key = canonicalRegistryMergeKey(m);
      final prev = combinedRemote[key];
      if (prev == null || _shouldPreferMergedModule(m, null, 0, prev, null, 0)) {
        combinedRemote[key] = m;
      }
    }
    for (final m in storeReg?.modules ?? const <BodockModuleManifest>[]) {
      if (m.isPending) continue;
      final key = canonicalRegistryMergeKey(m);
      final prev = combinedRemote[key];
      if (prev == null || _shouldPreferMergedModule(m, null, 1, prev, null, 0)) {
        combinedRemote[key] = m;
      }
    }

    _availableUpdates.clear();
    for (final entry in _installed.entries) {
      final key = canonicalRegistryMergeKey(entry.value);
      final remote = combinedRemote[key];
      if (remote != null && hasAvailableModuleUpdate(remote, entry.value)) {
        _availableUpdates[entry.key] = remote;
      }
    }

    notifyListeners();
    return availableUpdates;
  }

  /// Updates a single module to the given remote [mod] manifest and clears it
  /// from [availableUpdates] only when the update actually applied.
  Future<void> updateModule(BodockModuleManifest mod) async {
    final result = await installModuleWithResult(mod);
    if (result.wasInstalled) {
      _availableUpdates.remove(mod.id);
    }
    notifyListeners();
  }

  /// Updates all modules currently listed in [availableUpdates].
  /// Returns the number of modules successfully updated.
  Future<int> updateAllModules() async {
    final pending = List<BodockModuleManifest>.from(availableUpdates);
    var updatedCount = 0;
    for (final mod in pending) {
      try {
        await updateModule(mod);
        updatedCount++;
      } catch (e) {
        // Continue updating remaining modules if one fails.
        debugPrint(
          '[BodockModuleManager] updateAllModules failed for ${mod.id}: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }
    notifyListeners();
    return updatedCount;
  }

  /// Silently checks both registries and force-updates all required system modules,
  /// installed first-party / third-party modules, and missing core Dock modules
  /// for the active [userRole]. Designed for fast, non-blocking boot-time sync:
  /// never throws when offline and bounds concurrency per module.
  Future<int> silentSyncAndForceUpdateAll({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final deadline = DateTime.now().add(timeout);

    BodockRegistry? sysReg;
    BodockRegistry? storeReg;

    await Future.wait([
      () async {
        try {
          sysReg = await fetchSysmodRegistry(force: true).timeout(timeout);
        } catch (e) {
          // Offline or timeout: continue gracefully with cached state.
          debugPrint(
            '[BodockModuleManager] sysmod registry refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }(),
      () async {
        try {
          storeReg = await fetchRegistry(force: true).timeout(timeout);
        } catch (e) {
          // Offline or timeout: continue gracefully with cached state.
          debugPrint(
            '[BodockModuleManager] store registry refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }(),
    ]);

    final combinedRemote = <String, BodockModuleManifest>{};
    for (final m in sysReg?.modules ?? const <BodockModuleManifest>[]) {
      final key = canonicalRegistryMergeKey(m);
      final prev = combinedRemote[key];
      if (prev == null || _shouldPreferMergedModule(m, null, 0, prev, null, 0)) {
        combinedRemote[key] = m;
      }
    }
    for (final m in storeReg?.modules ?? const <BodockModuleManifest>[]) {
      final key = canonicalRegistryMergeKey(m);
      final prev = combinedRemote[key];
      if (prev == null || _shouldPreferMergedModule(m, null, 1, prev, null, 0)) {
        combinedRemote[key] = m;
      }
    }

    BodockModuleManifest? findCombinedRemote(String id) {
      final lower = id.trim().toLowerCase();
      final key = _distinctCatalogDriveManagerIds.contains(lower)
          ? 'drive-manager'
          : BodockModuleIds.canonicalize(id);
      return combinedRemote[key];
    }

    final targets = <String, BodockModuleManifest>{};

    // 1. Check ALL required sysmod modules (install missing + update strictly newer versions or trusted SHA changes; never downgrade).
    for (final reqId in requiredSystemModuleIds) {
      final remote = findCombinedRemote(reqId);
      if (remote == null || remote.shouldSkipBootstrapDownload) continue;
      if (requiresVerifiedPackageSha256(remote) &&
          _normalizeSha256(remote.sha256) == null) {
        continue;
      }
      final local = _findInstalledByCanonicalId(BodockModuleIds.canonicalize(reqId));
      if (local == null || hasAvailableModuleUpdate(remote, local)) {
        targets[BodockModuleIds.canonicalize(reqId)] = remote;
      }
    }
    for (final remote in sysReg?.modules ?? const <BodockModuleManifest>[]) {
      if (remote.layer != BodockLayer.sysmod) continue;
      if (remote.shouldSkipBootstrapDownload) continue;
      if (requiresVerifiedPackageSha256(remote) &&
          _normalizeSha256(remote.sha256) == null) {
        continue;
      }
      final canonical = BodockModuleIds.canonicalize(remote.id);
      final local = _findInstalledByCanonicalId(canonical);
      if (local == null || hasAvailableModuleUpdate(remote, local)) {
        targets[canonical] = remote;
      }
    }

    // 2. Check ALL installed sysmod, firstmod, and third-party modules (never downgrade or skip SHA verification).
    for (final entry in _installed.entries) {
      final id = entry.key;
      final local = entry.value;
      final canonical = BodockModuleIds.canonicalize(id);
      final remote = findCombinedRemote(canonical);
      if (remote == null) continue;
      if (hasAvailableModuleUpdate(remote, local)) {
        targets[canonical] = remote;
      }
    }

    // 3. Silently install any missing core Dock modules for the current userRole.
    final coreDockIds = <String>[
      'mod-clock',
      'mod-timetable',
      'mod-meal',
      'mod-cloud',
      'mod-assessment',
      'mod-pendock',
      'mod-randomdock',
      'mod-noisedock',
      'mod-msgdock-teacher',
      if (_userRole == 'teacher') ...[
        'mod-teacher',
        'mod-mealcall-teacher',
        'mod-assessment-teacher',
      ],
    ];
    for (final coreId in coreDockIds) {
      final canonicalCoreId = BodockModuleIds.canonicalize(coreId);
      if (_installed.containsKey(coreId) ||
          targets.containsKey(coreId) ||
          _userUninstalledIds.contains(canonicalCoreId)) {
        continue;
      }
      final candidate = combinedRemote[coreId] ?? findModuleById(coreId);
      if (candidate != null) {
        targets[coreId] = candidate;
      }
    }

    if (targets.isEmpty) {
      return 0;
    }

    final queue = targets.values.toList();
    var cursor = 0;
    var updatedCount = 0;
    const maxConcurrency = 4;
    final workerCount =
        queue.length < maxConcurrency ? queue.length : maxConcurrency;

    Future<void> runWorker() async {
      while (true) {
        if (DateTime.now().isAfter(deadline)) return;
        if (cursor >= queue.length) return;
        final mod = queue[cursor++];
        try {
          final remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) return;
          final installResult =
              await installModuleWithResult(mod, skipIfInUse: true)
                  .timeout(remaining);
          if (installResult.wasInstalled) {
            _availableUpdates.remove(mod.id);
            updatedCount++;
          }
        } catch (e) {
          // Individual module failure never blocks remaining updates.
          debugPrint(
            '[BodockModuleManager] bulk update failed for ${mod.id}: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
    notifyListeners();
    return updatedCount;
  }

  Future<Directory> _modulesRootDir({bool createIfMissing = true}) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}bodock_modules');
    if (createIfMissing && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Installs a module:
  /// - For 2nd-party URL-only modules (when `downloadUrl` is empty or `url` is set),
  ///   registers directly in `_installed` without requiring a `.bodock` zip download.
  /// - Otherwise downloads, verifies SHA-256, and unpacks the `.bodock` zip bundle.
  Future<void> _persistUninstalledChain = Future<void>.value();

  Future<void> _persistUserUninstalledIds({bool strict = false}) {
    final snapshot = _userUninstalledIds.toList()..sort();
    final prev = _persistUninstalledChain;
    late final Future<void> current;
    current = prev.catchError((_) {}).then((_) async {
      final override = persistUninstalledOverride;
      if (override != null) {
        final ok = await override(_uninstalledPrefKey, snapshot);
        if (!ok && strict) {
          throw StateError('Failed to persist uninstalled module tombstones');
        }
        return;
      }
      try {
        final prefs = await BodockSafePrefsGuard.safeGetInstance();
        if (prefs == null) {
          if (strict) {
            throw StateError(
              'Preferences storage unavailable while persisting uninstalled module tombstones',
            );
          }
          return;
        }
        final ok = await prefs.setStringList(_uninstalledPrefKey, snapshot);
        if (!ok && strict) {
          throw StateError('Failed to persist uninstalled module tombstones');
        }
      } catch (e) {
        debugPrint('[BodockModuleManager] persist uninstall tombstones failed: $e');
        if (strict) rethrow;
      }
    });
    _persistUninstalledChain = current.catchError((_) {});
    return current;
  }

  bool _commitInstalledModule(BodockModuleManifest branded) {
    final canonical = BodockModuleIds.canonicalize(branded.id);
    final removedTombstone = _userUninstalledIds.remove(canonical);
    _installed.removeWhere(
      (k, _) => k != branded.id && BodockModuleIds.canonicalize(k) == canonical,
    );
    _availableUpdates.removeWhere(
      (k, _) => k == branded.id || BodockModuleIds.canonicalize(k) == canonical,
    );
    _installed[branded.id] = branded;
    _installedModulesVersion++;
    return removedTombstone;
  }

  Future<void> _commitAndPersistInstalledModule(
    BodockModuleManifest branded, {
    BodockEvcRuntime? abRuntime,
    bool hadPriorAbRecord = false,
  }) {
    return _runSerializedStateCommit(() async {
      final canonical = BodockModuleIds.canonicalize(branded.id);
      // Snapshot ONLY entries scoped to this canonical module ID so rollback
      // can never clobber concurrent unrelated modules.
      final prevInstalledForModule = <String, BodockModuleManifest>{
        for (final e in _installed.entries)
          if (BodockModuleIds.canonicalize(e.key) == canonical) e.key: e.value,
      };
      final prevAvailableForModule = <String, BodockModuleManifest>{
        for (final e in _availableUpdates.entries)
          if (BodockModuleIds.canonicalize(e.key) == canonical) e.key: e.value,
      };
      final hadPriorTombstone = _userUninstalledIds.contains(canonical);
      final priorEncodedInstalled =
          BodockModuleManifest.encodeList(_installed.values.toList());

      final removedTombstone = _commitInstalledModule(branded);
      var persistedInstalledOk = false;
      var persistedTombstoneOk = false;
      try {
        await _persistInstalled(strict: true);
        persistedInstalledOk = true;
        if (removedTombstone) {
          await _persistUserUninstalledIds(strict: true);
          persistedTombstoneOk = true;
        }
        await _clearModuleRecoveryRequired(canonical, strict: true);
      } catch (e) {
        _installed.removeWhere(
          (k, _) => BodockModuleIds.canonicalize(k) == canonical,
        );
        _installed.addAll(prevInstalledForModule);
        _availableUpdates.removeWhere(
          (k, _) => BodockModuleIds.canonicalize(k) == canonical,
        );
        _availableUpdates.addAll(prevAvailableForModule);
        if (hadPriorTombstone) {
          _userUninstalledIds.add(canonical);
        } else {
          _userUninstalledIds.remove(canonical);
        }
        _installedModulesVersion++;

        // Restore durable installed prefs if the candidate write succeeded
        // before tombstone/journal persistence failed, OR if SharedPreferences
        // partially mutated before returning false/throwing.
        var needsPrefsRestore = persistedInstalledOk;
        if (!needsPrefsRestore && persistInstalledOverride == null) {
          try {
            final prefs = await BodockSafePrefsGuard.safeGetInstance();
            final currentRaw = prefs?.getString(_installedPrefKey);
            if (currentRaw != null && currentRaw != priorEncodedInstalled) {
              needsPrefsRestore = true;
            }
          } catch (probeErr) {
            debugPrint(
              '[BodockModuleManager] prefs partial-write probe failed for ${branded.id}: $probeErr',
            );
          }
        }
        var prefsRestoreFailed = false;
        Object? prefsRestoreErr;
        if (needsPrefsRestore) {
          try {
            await _persistInstalled(strict: true);
          } catch (rbPersistErr) {
            prefsRestoreFailed = true;
            prefsRestoreErr = rbPersistErr;
            debugPrint(
              '[BodockModuleManager] rollback persist installed failed for ${branded.id}: $rbPersistErr',
            );
          }
        }
        if (persistedTombstoneOk) {
          try {
            await _persistUserUninstalledIds(strict: true);
          } catch (rbTombErr) {
            prefsRestoreFailed = true;
            prefsRestoreErr ??= rbTombErr;
            debugPrint(
              '[BodockModuleManager] rollback persist tombstones failed for ${branded.id}: $rbTombErr',
            );
          }
        }
        var abRollbackFailed = false;
        Object? abRollbackErr;
        if (abRuntime != null) {
          try {
            final abHook = abRollbackOverrideForTest;
            if (abHook != null) {
              final ok = await abHook(branded.id, hadPriorAbRecord);
              if (!ok) {
                abRollbackFailed = true;
              }
            } else if (hadPriorAbRecord) {
              final ok = await abRuntime.abStore.rollback(branded.id);
              if (!ok) {
                abRollbackFailed = true;
              }
            } else {
              await abRuntime.abStore.removeModule(branded.id);
            }
          } catch (rbErr) {
            abRollbackFailed = true;
            abRollbackErr = rbErr;
            debugPrint(
              '[BodockModuleManager] A/B rollback after persist failure failed for ${branded.id}: $rbErr',
            );
          }
        }
        if (abRollbackFailed || prefsRestoreFailed) {
          final rbAction =
              abRollbackFailed ? 'rollback_ab_slot' : 'reconcile_prefs';
          final rbError = abRollbackErr ?? prefsRestoreErr;
          await _recordModuleRecoveryRequired(
            branded.id,
            action: rbAction,
            candidateVersion: branded.version,
            reason: BodockErrorSanitizer.sanitize(rbError ?? e),
          );
          throw BodockModuleRecoveryRequiredException(
            moduleId: branded.id,
            cause: e,
            action: rbAction,
            rollbackError: rbError,
          );
        }
        rethrow;
      }
    });
  }

  Future<BodockModuleManifest> installModule(
    BodockModuleManifest manifest, {
    bool skipIfInUse = false,
  }) async {
    final result = await installModuleWithResult(
      manifest,
      skipIfInUse: skipIfInUse,
    );
    return result.manifest;
  }

  Future<BodockModuleInstallResult> installModuleWithResult(
    BodockModuleManifest manifest, {
    bool skipIfInUse = false,
  }) {
    return _runSerializedModuleOp(
      manifest.id,
      () => _installModuleUnlocked(manifest, skipIfInUse: skipIfInUse),
    );
  }

  Future<BodockModuleInstallResult> _installModuleUnlocked(
    BodockModuleManifest manifest, {
    bool skipIfInUse = false,
  }) async {
    final downloadUrl = manifest.downloadUrl;
    final bdmUrl = manifest.packageUrl;
    final isBdmPackage =
        manifest.isBdmPackage && bdmUrl != null && bdmUrl.isNotEmpty;

    if (isBdmPackage) {
      final Uint8List bytes;
      final parsedUri = Uri.parse(bdmUrl);
      if (parsedUri.scheme == 'file') {
        final localFile = File.fromUri(parsedUri);
        final fileLen = await localFile.length();
        if (fileLen > maxThirdPartyArchiveBytes) {
          throw FormatException(
            '모듈(${manifest.id}) 패키지 크기가 허용 상한(${maxThirdPartyArchiveBytes ~/ (1024 * 1024)} MiB)을 초과합니다.',
          );
        }
        bytes = await localFile.readAsBytes();
      } else {
        if (parsedUri.scheme != 'http' && parsedUri.scheme != 'https') {
          throw ArgumentError(
            '모듈(${manifest.id}) 다운로드 URL은 http:// 또는 https://만 허용됩니다.',
          );
        }
        final resp = await bodockHttpGet(
          parsedUri,
          headers: _binaryDownloadHeaders,
          timeout: const Duration(seconds: 20),
          client: _moduleHttpClientOverride,
          maxBytes: maxThirdPartyArchiveBytes,
        );
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw HttpException(
            '모듈(${manifest.id}) 다운로드에 실패했습니다 (HTTP ${resp.statusCode}). 기존 설치된 모듈은 유지됩니다.',
            uri: parsedUri,
          );
        }
        final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
        bytes = _maybeDecompressGzipBinaryPackage(resp);
        if (!_hasValidBinaryPackageMagic(bytes) &&
            (contentType.contains('text/html') || _looksLikeHtmlBytes(bytes))) {
          throw FormatException(
            '모듈(${manifest.id}) 다운로드 응답이 올바르지 않습니다 (HTML 페이지가 반환되었습니다: ${contentType.isEmpty ? 'content-type 없음' : contentType}). 기존 설치된 모듈은 유지됩니다.',
          );
        }
      }

      final isPlainZipWebBdm = isPlainZipWebBdmBytes(manifest, bytes);

      // Verify BDEC magic header (0x42, 0x44, 0x45, 0x43) for encrypted .BDM packages.
      if (!isPlainZipWebBdm &&
          (bytes.length < BodockModuleCrypto.magic.length ||
              bytes[0] != BodockModuleCrypto.magic[0] ||
              bytes[1] != BodockModuleCrypto.magic[1] ||
              bytes[2] != BodockModuleCrypto.magic[2] ||
              bytes[3] != BodockModuleCrypto.magic[3])) {
        final trimmedHead = utf8.decode(
          bytes.length > 64 ? bytes.sublist(0, 64) : bytes,
          allowMalformed: true,
        ).replaceFirst(RegExp(r'^\uFEFF+'), '').trimLeft();
        if (trimmedHead.startsWith('{')) {
          throw FormatException(
            '평문 JSON 형식의 .web.BDM 패키지(${manifest.id})는 설치할 수 없습니다. '
            'index.html과 manifest.json을 포함한 ZIP 기반 .web.BDM 또는 BDEC 암호화 패키지로 다시 패키징해 주세요. 기존 설치된 모듈은 유지됩니다.',
          );
        }
        throw FormatException(
          '유효한 .BDM 패키지 형식이 아닙니다 (BDEC 매직 헤더 불일치: ${manifest.id}). 기존 설치된 모듈은 유지됩니다.',
        );
      }

      final expectedSha = _normalizeSha256(manifest.sha256);
      if (expectedSha == null) {
        throw StateError(
          '모듈(${manifest.id})의 유효한 SHA-256 다이제스트가 누락되었거나 형식이 올바르지 않습니다. 기존 설치된 모듈은 유지됩니다.',
        );
      }
      final digest = sha256.convert(bytes).toString().toLowerCase();
      if (digest != expectedSha) {
        throw StateError(
          '모듈(${manifest.id}) 무결성(SHA-256) 검증에 실패했습니다 (예상 $expectedSha, 실제 $digest). 기존 설치된 모듈은 유지됩니다.',
        );
      }

      final isWebPath = forceWebInstallPathForTest ?? kIsWeb;
      final String? extractedHtml = (isPlainZipWebBdm || isWebPath)
          ? extractInlineHtmlFromWebBdmBytes(
              bytes,
              targetEntry: _resolvedWebEntry(manifest),
            )
          : null;

      final loadWebPkg =
          webLoadModulePackageOverride ?? bodockWebLoadModulePackage;
      final saveWebPkg =
          webSaveModulePackageOverride ?? bodockWebSaveModulePackage;
      final deleteWebPkg =
          webDeleteModulePackageOverride ?? bodockWebDeleteModulePackage;
      final priorInstalled = _findInstalledByCanonicalId(
        BodockModuleIds.canonicalize(manifest.id),
      );
      String? previousWebPackage;
      if (isWebPath) {
        previousWebPackage = await loadWebPkg(manifest.id);
        await _beginInstallIntent(
          manifest.id,
          platform: 'web',
          hadPriorInstall: priorInstalled != null || previousWebPackage != null,
          priorVersion: priorInstalled?.version,
          candidateVersion: manifest.version,
        );
      }

      final rt = _evcRuntime ?? await _ensureEvcRuntimeAttached();
      var hadPriorAbRecord = false;
      var swappedAbSlot = false;
      var abRolledBack = false;
      var attemptedWebWrite = false;
      final branded = _withBodockBrandName(manifest);

      Future<void> rollbackRemoteWebOnSkip() async {
        if (!isWebPath || !attemptedWebWrite) return;
        var webRollbackOk = false;
        Object? webRollbackErr;
        final rbAction = previousWebPackage != null
            ? 'restore_web_package'
            : 'delete_candidate';
        try {
          if (previousWebPackage != null) {
            webRollbackOk = await saveWebPkg(manifest.id, previousWebPackage);
          } else {
            webRollbackOk = await deleteWebPkg(manifest.id);
          }
        } catch (webRbErr) {
          webRollbackErr = webRbErr;
        }
        if (!webRollbackOk) {
          await _recordModuleRecoveryRequired(
            manifest.id,
            action: rbAction,
            platform: 'web',
            hadPriorInstall: previousWebPackage != null,
            priorVersion: priorInstalled?.version,
            candidateVersion: manifest.version,
            reason: BodockErrorSanitizer.sanitize(
              webRollbackErr ?? 'web rollback failed on skippedInUse',
            ),
          );
          throw BodockModuleRecoveryRequiredException(
            moduleId: manifest.id,
            cause: StateError('Module ${manifest.id} skippedInUse web rollback failed'),
            action: rbAction,
            rollbackError: webRollbackErr,
          );
        }
        await _clearModuleRecoveryRequired(manifest.id, strict: false);
      }

      try {
        if (isWebPath) {
          final extractedWidgetHtml =
              extractWidgetHtmlFromWebBdmBytes(manifest, bytes);
          final widgetEntry = manifest.widget?.entry?.trim() ?? '';
          attemptedWebWrite = true;
          final savedWeb = await saveWebPkg(
            manifest.id,
            jsonEncode({
              'id': manifest.id,
              'version': manifest.version,
              'format': manifest.format,
              'savedAt': DateTime.now().millisecondsSinceEpoch,
              'base64': base64Encode(bytes),
              if (widgetEntry.isNotEmpty) 'widgetEntry': widgetEntry,
              if (extractedHtml != null) 'html': extractedHtml,
              if (extractedWidgetHtml != null && extractedWidgetHtml.isNotEmpty)
                'widgetHtml': extractedWidgetHtml,
            }),
          );
          if (!savedWeb) {
            throw StateError(
              '웹 저장소(IndexedDB/localStorage)에 모듈(${manifest.id})을 저장하지 못했습니다. 기존 설치된 모듈은 유지됩니다.',
            );
          }
        }

        if (rt != null) {
          hadPriorAbRecord = rt.abStore.getRecord(manifest.id) != null;
          if (isPlainZipWebBdm) {
            final payloadBytes = buildWebBdmRuntimePayloadBytes(
              manifest,
              bytes,
              extractedHtml: extractedHtml,
            );
            final payloadSha = BodockModuleCrypto.sha256Hex(payloadBytes);
            final swapped = await rt.abStore.silentAbUpdate(
              moduleId: manifest.id,
              tier: BodockModKind.web.tier,
              version: manifest.version,
              encryptedBytes: payloadBytes,
              expectedSha256: payloadSha,
              masterKey: rt.masterKey,
              skipIfInUse: skipIfInUse,
            );
            if (!swapped) {
              await rollbackRemoteWebOnSkip();
              return BodockModuleInstallResult(
                manifest: _installed[manifest.id] ?? branded,
                status: BodockModuleInstallStatus.skippedInUse,
              );
            }
            swappedAbSlot = true;
          } else {
            final swapped = await rt.abStore.silentAbUpdate(
              moduleId: manifest.id,
              tier: manifest.resolvedTier.name,
              version: manifest.version,
              encryptedBytes: bytes,
              expectedSha256: manifest.sha256,
              masterKey: rt.masterKey,
              skipIfInUse: skipIfInUse,
            );
            if (!swapped) {
              // Module is currently in use during a background sync; do not
              // mark the new version installed until the A/B slot actually swaps.
              await rollbackRemoteWebOnSkip();
              return BodockModuleInstallResult(
                manifest: _installed[manifest.id] ?? branded,
                status: BodockModuleInstallStatus.skippedInUse,
              );
            }
            swappedAbSlot = true;
          }
        }

        try {
          await _commitAndPersistInstalledModule(
            branded,
            abRuntime: swappedAbSlot ? rt : null,
            hadPriorAbRecord: hadPriorAbRecord,
          );
        } on Object {
          abRolledBack = true;
          rethrow;
        }
      } catch (e) {
        var abRollbackFailed = false;
        Object? abRollbackErr;
        if (swappedAbSlot && rt != null && !abRolledBack) {
          try {
            final abHook = abRollbackOverrideForTest;
            if (abHook != null) {
              if (!await abHook(manifest.id, hadPriorAbRecord)) {
                abRollbackFailed = true;
              }
            } else if (hadPriorAbRecord) {
              if (!await rt.abStore.rollback(manifest.id)) {
                abRollbackFailed = true;
              }
            } else {
              await rt.abStore.removeModule(manifest.id);
            }
          } catch (abErr) {
            abRollbackFailed = true;
            abRollbackErr = abErr;
            debugPrint('[BodockModuleManager] remote BDM A/B rollback error: $abErr');
          }
        }
        if (isWebPath && attemptedWebWrite) {
          var webRollbackOk = false;
          Object? webRollbackErr;
          final rbAction = previousWebPackage != null
              ? 'restore_web_package'
              : 'delete_candidate';
          try {
            if (previousWebPackage != null) {
              webRollbackOk = await saveWebPkg(manifest.id, previousWebPackage);
            } else {
              webRollbackOk = await deleteWebPkg(manifest.id);
            }
          } catch (webRbErr) {
            webRollbackErr = webRbErr;
            debugPrint(
              '[BodockModuleManager] remote BDM web rollback error: $webRbErr',
            );
          }
          if (!webRollbackOk || abRollbackFailed) {
            final effectiveAction =
                !webRollbackOk ? rbAction : 'rollback_ab_slot';
            final effectiveErr = webRollbackErr ?? abRollbackErr;
            await _recordModuleRecoveryRequired(
              manifest.id,
              action: effectiveAction,
              platform: 'web',
              hadPriorInstall:
                  priorInstalled != null || previousWebPackage != null,
              priorVersion: priorInstalled?.version,
              candidateVersion: manifest.version,
              reason: BodockErrorSanitizer.sanitize(effectiveErr ?? e),
            );
            throw BodockModuleRecoveryRequiredException(
              moduleId: manifest.id,
              cause: e,
              action: effectiveAction,
              rollbackError: effectiveErr,
            );
          }
        } else if (abRollbackFailed) {
          await _recordModuleRecoveryRequired(
            manifest.id,
            action: 'rollback_ab_slot',
            platform: isWebPath ? 'web' : 'native',
            hadPriorInstall: priorInstalled != null,
            priorVersion: priorInstalled?.version,
            candidateVersion: manifest.version,
            reason: BodockErrorSanitizer.sanitize(abRollbackErr ?? e),
          );
          throw BodockModuleRecoveryRequiredException(
            moduleId: manifest.id,
            cause: e,
            action: 'rollback_ab_slot',
            rollbackError: abRollbackErr,
          );
        }
        if (e is BodockModuleRecoveryRequiredException) {
          rethrow;
        }
        if (isWebPath) {
          await _clearModuleRecoveryRequired(manifest.id, strict: false);
        }
        rethrow;
      }
      if (swappedAbSlot &&
          !isPlainZipWebBdm &&
          manifest.hasBoot &&
          manifest.resolvedTier == BodockTier.system) {
        unawaited(
          rt!.bootModule(
            manifest.id,
            libraryUri: manifest.entryLibrary,
          ),
        );
      }
      notifyListeners();
      return BodockModuleInstallResult(
        manifest: branded,
        status: BodockModuleInstallStatus.installed,
      );
    }

    final hasDownloadUrl = downloadUrl != null && downloadUrl.isNotEmpty;
    final hasWebUrl = manifest.url != null && manifest.url!.isNotEmpty;

    final isBuiltIn =
        builtInCatalogModules.any((b) => b.id == manifest.id) ||
        manifest.id == 'mod-board-tools';

    if (!hasDownloadUrl || hasWebUrl) {
      if (!hasWebUrl && !hasDownloadUrl && !isBuiltIn) {
        throw StateError('Module ${manifest.id} has no downloadUrl or url');
      }
      final branded = _withBodockBrandName(manifest);
      await _commitAndPersistInstalledModule(branded);
      notifyListeners();
      return BodockModuleInstallResult(
        manifest: branded,
        status: BodockModuleInstallStatus.installed,
      );
    }

    final parsedDownloadUri = Uri.parse(downloadUrl);
    if (parsedDownloadUri.scheme != 'http' &&
        parsedDownloadUri.scheme != 'https') {
      throw FormatException(
        '허용되지 않은 다운로드 URL 스킴입니다: ${parsedDownloadUri.scheme}',
      );
    }
    final resp = await bodockHttpGet(
      parsedDownloadUri,
      headers: _binaryDownloadHeaders,
      timeout: const Duration(seconds: 20),
      client: _moduleHttpClientOverride,
      maxBytes: maxThirdPartyArchiveBytes,
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to download ${manifest.id} (${resp.statusCode})',
        uri: parsedDownloadUri,
      );
    }
    final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
    final bytes = _maybeDecompressGzipBinaryPackage(resp);
    if (!_hasZipMagic(bytes) &&
        (contentType.contains('text/html') || _looksLikeHtmlBytes(bytes))) {
      throw FormatException(
        '모듈(${manifest.id}) 다운로드 응답이 HTML 페이지입니다 (${contentType.isEmpty ? 'content-type 없음' : contentType}).',
      );
    }
    final expectedSha = _normalizeSha256(manifest.sha256);
    if (expectedSha == null) {
      throw StateError(
        'Missing or invalid SHA-256 for ${manifest.id}: refusing unverified ZIP installation',
      );
    }
    final digest = sha256.convert(bytes).toString().toLowerCase();
    if (digest != expectedSha) {
      throw StateError(
        'SHA-256 mismatch for ${manifest.id}: expected $expectedSha, got $digest',
      );
    }

    preflightBdmZipCentralDirectory(bytes);
    final archive = ZipDecoder().decodeBytes(bytes);
    if (kIsWeb) {
      final rawU8 = Uint8List.fromList(bytes);
      final extractedHtml = extractInlineHtmlFromWebBdmBytes(
        rawU8,
        targetEntry: _resolvedWebEntry(manifest),
      );
      final extractedWidgetHtml =
          extractWidgetHtmlFromWebBdmBytes(manifest, rawU8);
      final widgetEntry = manifest.widget?.entry?.trim() ?? '';
      final savedWeb = await bodockWebSaveModulePackage(
        manifest.id,
        jsonEncode({
          'id': manifest.id,
          'version': manifest.version,
          'format': manifest.format,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'base64': base64Encode(bytes),
          if (widgetEntry.isNotEmpty) 'widgetEntry': widgetEntry,
          if (extractedHtml != null) 'html': extractedHtml,
          if (extractedWidgetHtml != null && extractedWidgetHtml.isNotEmpty)
            'widgetHtml': extractedWidgetHtml,
        }),
      );
      if (!savedWeb) {
        throw StateError(
          '웹 저장소(IndexedDB/localStorage)에 모듈(${manifest.id})을 저장하지 못했습니다. 기존 설치된 모듈은 유지됩니다.',
        );
      }
      final branded = _withBodockBrandName(manifest);
      await _commitAndPersistInstalledModule(branded);
      notifyListeners();
      return BodockModuleInstallResult(
        manifest: branded,
        status: BodockModuleInstallStatus.installed,
      );
    }

    final safeModuleId = manifest.id.trim();
    if (safeModuleId.isEmpty ||
        safeModuleId.contains('..') ||
        !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(safeModuleId)) {
      throw StateError('Invalid module id in manifest: ${manifest.id}');
    }
    final root = await _modulesRootDir();
    final modDir =
        Directory('${root.path}${Platform.pathSeparator}$safeModuleId');
    final ts = DateTime.now().microsecondsSinceEpoch;
    final stagingDir = Directory(
      '${root.path}${Platform.pathSeparator}.staging_${safeModuleId}_$ts',
    );
    if (!_isPathWithin(root.path, modDir.path) ||
        !_isPathWithin(root.path, stagingDir.path)) {
      throw StateError('Module install path escapes modules root: $safeModuleId');
    }
    await stagingDir.create(recursive: true);

    try {
      var actualUncompressedBytes = 0;
      for (final file in archive) {
        if (file.isSymbolicLink) {
          throw StateError(
            'Symbolic link entry rejected in ${manifest.id}: ${file.name}',
          );
        }
        final rawEntryName = file.name.replaceAll('\\', '/');
        if (rawEntryName.isEmpty ||
            rawEntryName.startsWith('/') ||
            RegExp(r'^[a-zA-Z]:').hasMatch(rawEntryName)) {
          throw StateError(
            'Invalid zip entry path in ${manifest.id}: ${file.name}',
          );
        }
        final outPath =
            '${stagingDir.path}${Platform.pathSeparator}${rawEntryName.replaceAll('/', Platform.pathSeparator)}';
        if (!_isPathWithin(stagingDir.path, outPath)) {
          throw StateError(
            'Zip-slip path traversal detected in ${manifest.id}: ${file.name}',
          );
        }
        if (file.isFile) {
          final contentBytes = file.content as List<int>;
          actualUncompressedBytes += contentBytes.length;
          if (actualUncompressedBytes > maxThirdPartyUncompressedBytes) {
            throw const FormatException(
              'ZIP uncompressed size limit exceeded (128MB 상한 초과)',
            );
          }
          final outFile = File(outPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(contentBytes);
        } else {
          await Directory(outPath).create(recursive: true);
        }
      }

      Directory? backupDir;
      var swappedModDir = false;
      try {
        if (await modDir.exists()) {
          backupDir = Directory(
            '${root.path}${Platform.pathSeparator}.backup_${safeModuleId}_$ts',
          );
          await modDir.rename(backupDir.path);
        }

        await stagingDir.rename(modDir.path);
        swappedModDir = true;

        final installed =
            _withBodockBrandName(manifest).copyWith(localPath: modDir.path);
        // Keep backupDir intact until durable prefs commit succeeds so any
        // persistence failure restores exact prior disk bytes + metadata.
        await _commitAndPersistInstalledModule(installed);

        if (backupDir != null && await backupDir.exists()) {
          try {
            await backupDir.delete(recursive: true);
          } catch (err) {
            debugPrint('[BodockModuleManager] backup cleanup error: $err');
          }
        }

        notifyListeners();
        return BodockModuleInstallResult(
          manifest: installed,
          status: BodockModuleInstallStatus.installed,
        );
      } catch (e) {
        // Restore previous modDir from backupDir if it was moved/swapped.
        if (swappedModDir && await modDir.exists()) {
          final discardDir = Directory(
            '${root.path}${Platform.pathSeparator}.rollback_discard_${safeModuleId}_$ts',
          );
          var movedAside = false;
          try {
            await modDir.rename(discardDir.path);
            movedAside = true;
          } catch (err) {
            debugPrint('[BodockModuleManager] rollback move-aside failed: $err');
            try {
              await modDir.delete(recursive: true);
            } catch (delErr) {
              debugPrint('[BodockModuleManager] rollback delete failed: $delErr');
            }
          }
          if (backupDir != null &&
              await backupDir.exists() &&
              !await modDir.exists()) {
            try {
              await backupDir.rename(modDir.path);
            } catch (err) {
              debugPrint('[BodockModuleManager] rollback restore failed: $err');
            }
          }
          if (movedAside && await discardDir.exists()) {
            try {
              await discardDir.delete(recursive: true);
            } catch (err) {
              debugPrint('[BodockModuleManager] discard cleanup failed: $err');
            }
          }
        } else if (backupDir != null &&
            await backupDir.exists() &&
            !await modDir.exists()) {
          try {
            await backupDir.rename(modDir.path);
          } catch (err) {
            debugPrint('[BodockModuleManager] backup restore failed: $err');
          }
        }
        rethrow;
      }
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] install staging failed for $safeModuleId: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      rethrow;
    }
  }

  Future<BodockModuleManifest> installById(String id) async {
    final reg = await fetchRegistry();
    final fromStore = reg.modules.where((m) => m.id == id).firstOrNull;
    if (fromStore != null) {
      return installModule(fromStore);
    }
    final sysReg = await fetchSysmodRegistry();
    final fromSys = sysReg.modules.where((m) => m.id == id).firstOrNull;
    if (fromSys != null) {
      return installModule(fromSys);
    }
    throw StateError('Module not found in registries: $id');
  }

  /// Installs a third-party module from a remote URL:
  /// - `.json` URL: fetches `manifest.json`, parses [BodockModuleManifest]
  ///   (defaulting to [BodockLayer.secondmod]), and installs it.
  /// - `.bodock` / `.zip` URL: downloads bytes, validates `manifest.json` +
  ///   zip-slip containment, and installs into the local modules directory.
  /// - Any other `http(s)://` URL: registers a clean WebView `secondmod` app.
  Future<BodockModuleManifest> installThirdPartyFromUrl(String inputUrl) async {
    final trimmed = inputUrl.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('설치할 URL을 입력해 주세요.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw ArgumentError('유효한 http:// 또는 https:// URL을 입력해 주세요.');
    }

    final lowerPath = uri.path.toLowerCase();

    if (lowerPath.endsWith('.json')) {
      final resp = await bodockHttpGet(
        uri,
        timeout: const Duration(seconds: 15),
        client: _moduleHttpClientOverride,
        maxBytes: 2 * 1024 * 1024,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'manifest.json 다운로드 실패 (HTTP ${resp.statusCode})',
          uri: uri,
        );
      }
      final ct = (resp.headers['content-type'] ?? '').toLowerCase();
      if (ct.contains('text/html') || _looksLikeHtmlBytes(resp.bodyBytes)) {
        throw HttpException(
          'manifest.json 대신 HTML 페이지가 응답되었습니다 (content-type: ${ct.isEmpty ? 'none' : ct})',
          uri: uri,
        );
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('유효한 manifest.json 객체가 아닙니다.');
      }
      final normalized = Map<String, dynamic>.from(decoded);
      // Third-party installs may not claim sys/first layers (anti-spoofing);
      // honour only an explicit 'secondmod' tier, otherwise default to secondmod.
      final declaredLayer = BodockLayer.fromString(
        (normalized['tier'] ?? normalized['layer'])?.toString(),
      );
      final safeLayer = declaredLayer == BodockLayer.thirdmod
          ? BodockLayer.thirdmod
          : BodockLayer.secondmod;
      normalized['layer'] = safeLayer.name;
      normalized.remove('tier');
      final rawUrl = normalized['url']?.toString().trim();
      if (rawUrl != null && rawUrl.isNotEmpty) {
        final resolvedUrl =
            rawUrl.contains('://') ? Uri.tryParse(rawUrl) : uri.resolve(rawUrl);
        if (resolvedUrl == null ||
            (resolvedUrl.scheme != 'http' && resolvedUrl.scheme != 'https')) {
          throw FormatException('허용되지 않은 manifest.url 스킴입니다: $rawUrl');
        }
        normalized['url'] = resolvedUrl.toString();
      }
      final rawDl = normalized['downloadUrl']?.toString().trim();
      if (rawDl != null && rawDl.isNotEmpty) {
        final resolvedDl =
            rawDl.contains('://') ? Uri.tryParse(rawDl) : uri.resolve(rawDl);
        if (resolvedDl == null ||
            (resolvedDl.scheme != 'http' && resolvedDl.scheme != 'https')) {
          throw FormatException('허용되지 않은 manifest.downloadUrl 스킴입니다: $rawDl');
        }
        normalized['downloadUrl'] = resolvedDl.toString();
      }
      var manifest = BodockModuleManifest.fromJson(normalized);
      if (!manifest.isThirdParty && normalized['layer'] == 'secondmod') {
        manifest = manifest.copyWith(layer: BodockLayer.secondmod);
      }
      return installModule(manifest);
    }

    if (lowerPath.endsWith('.bodock') || lowerPath.endsWith('.bdm') || lowerPath.endsWith('.zip')) {
      final resp = await bodockHttpGet(
        uri,
        headers: _binaryDownloadHeaders,
        timeout: const Duration(seconds: 25),
        client: _moduleHttpClientOverride,
        maxBytes: maxThirdPartyArchiveBytes,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          '패키지 다운로드 실패 (HTTP ${resp.statusCode})',
          uri: uri,
        );
      }
      final ct = (resp.headers['content-type'] ?? '').toLowerCase();
      final archiveBytes = _maybeDecompressGzipBinaryPackage(resp);
      if (!_hasValidBinaryPackageMagic(archiveBytes) &&
          (ct.contains('text/html') || _looksLikeHtmlBytes(archiveBytes))) {
        throw HttpException(
          '패키지 대신 HTML 페이지가 응답되었습니다 (content-type: ${ct.isEmpty ? 'none' : ct})',
          uri: uri,
        );
      }
      return _extractAndInstallThirdPartyArchive(
        archiveBytes,
        sourceUrl: trimmed,
      );
    }

    // Plain https:// web app URL -> register as a clean secondmod WebView module.
    final digest = sha256.convert(utf8.encode(trimmed)).toString();
    final shortHash = digest.substring(0, 10);
    final hostLabel = uri.host.isNotEmpty ? uri.host : '웹 모듈';
    final manifest = BodockModuleManifest(
      id: 'ext_$shortHash',
      name: hostLabel,
      version: '2.0.0',
      layer: BodockLayer.secondmod,
      entry: 'index.html',
      category: 'thirdparty',
      description: '서드파티 웹 앱 ($trimmed)',
      url: trimmed,
      developer: hostLabel,
      website: '${uri.scheme}://${uri.host}',
      roles: BodockModuleManifest.defaultRoles,
    );
    return installModule(manifest);
  }

  /// Sideloads a `.web.BDM`, `.bodock`, or `.zip` archive directly from raw
  /// [bytes] (cross-platform: works on Flutter Web via browser file picker as
  /// well as native/desktop platforms).
  /// Maximum compressed third-party archive size (64 MiB), matching Web picker limit.
  static const int maxThirdPartyArchiveBytes = 64 * 1024 * 1024;
  static const int maxThirdPartyUncompressedBytes = 128 * 1024 * 1024;

  static final RegExp _htmlLeadingCommentRe = RegExp(r'^<!--[\s\S]*?-->');
  static final RegExp _xmlPrologRe = RegExp(r'^<\?xml[^>]*\?>', caseSensitive: false);
  static final RegExp _htmlStartTagRe = RegExp(
    r'^<(?:!doctype\s+html\b|html\b|head\b|body\b|script\b|meta\b|title\b|style\b)',
    caseSensitive: false,
  );

  /// R4-01: Returns true when [bytes] starts with a standard ZIP signature
  /// (`PK\x03\x04` local file header or `PK\x05\x06` empty archive EOCD).
  static bool _hasZipMagic(List<int> bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
            (bytes[2] == 0x05 && bytes[3] == 0x06));
  }

  /// R4-01: Returns true when [bytes] starts with the encrypted BDEC header.
  static bool _hasBdecMagic(List<int> bytes) {
    final magic = BodockModuleCrypto.magic;
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  static bool _hasValidBinaryPackageMagic(List<int> bytes) =>
      _hasZipMagic(bytes) || _hasBdecMagic(bytes);

  static const Map<String, String> _binaryDownloadHeaders = <String, String>{
    'Accept-Encoding': 'identity',
  };

  static bool _looksLikeHtmlBytes(List<int> bytes) {
    if (bytes.isEmpty) return false;
    // Fast-return for valid ZIP (PK\x03\x04 / PK\x05\x06) or BDEC binary headers.
    if (bytes.length >= 4) {
      final b0 = bytes[0];
      final b1 = bytes[1];
      final b2 = bytes[2];
      final b3 = bytes[3];
      if (b0 == 0x50 && b1 == 0x4B && ((b2 == 0x03 && b3 == 0x04) || (b2 == 0x05 && b3 == 0x06))) {
        return false;
      }
      if (b0 == 0x42 && b1 == 0x44 && b2 == 0x45 && b3 == 0x43) {
        return false;
      }
    }
    final sampleLen = bytes.length > 1024 ? 1024 : bytes.length;
    String decoded;
    if (sampleLen >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      final units = <int>[];
      for (var i = 2; i + 1 < sampleLen; i += 2) {
        units.add(bytes[i] | (bytes[i + 1] << 8));
      }
      decoded = String.fromCharCodes(units);
    } else if (sampleLen >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < sampleLen; i += 2) {
        units.add((bytes[i] << 8) | bytes[i + 1]);
      }
      decoded = String.fromCharCodes(units);
    } else {
      decoded = utf8.decode(bytes.sublist(0, sampleLen), allowMalformed: true);
    }
    var head = decoded.replaceFirst(RegExp(r'^\uFEFF+'), '').trimLeft();
    for (var i = 0; i < 6; i++) {
      final cMatch = _htmlLeadingCommentRe.firstMatch(head);
      if (cMatch != null) {
        head = head.substring(cMatch.end).trimLeft();
        continue;
      }
      final xMatch = _xmlPrologRe.firstMatch(head);
      if (xMatch != null) {
        head = head.substring(xMatch.end).trimLeft();
        continue;
      }
      break;
    }
    return _htmlStartTagRe.hasMatch(head);
  }

  Future<BodockModuleManifest> installThirdPartyFromBytes(
    List<int> bytes, {
    String? fileName,
    String? sourceUrl,
  }) async {
    if (bytes.isEmpty) {
      throw const FormatException('비어 있는 패키지 파일입니다.');
    }
    if (bytes.length > maxThirdPartyArchiveBytes) {
      final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
      throw FormatException(
        '패키지 파일 크기가 허용 한도(64MB)를 초과했습니다 (${mb}MB).',
      );
    }
    return _extractAndInstallThirdPartyArchive(
      bytes,
      fileName: fileName,
      sourceUrl: sourceUrl,
    );
  }

  /// Sideloads a local `.bodock`, `.web.BDM`, or `.zip` archive from
  /// [localFilePath], validating `manifest.json` and zip-slip path containment
  /// before extraction.
  Future<BodockModuleManifest> installThirdPartyFromLocalFile(
    String localFilePath,
  ) async {
    if (kIsWeb) {
      throw UnsupportedError(
        '웹 환경에서는 파일 경로 입력 대신 파일 선택 버튼을 사용해 .web.BDM 또는 .BDM 파일을 설치해 주세요.',
      );
    }
    var cleanedPath = localFilePath.trim();
    if ((cleanedPath.startsWith('"') && cleanedPath.endsWith('"')) ||
        (cleanedPath.startsWith("'") && cleanedPath.endsWith("'"))) {
      cleanedPath = cleanedPath.substring(1, cleanedPath.length - 1).trim();
    }
    if (cleanedPath.isEmpty) {
      throw ArgumentError('로컬 .bodock 파일 경로를 입력해 주세요.');
    }
    final file = File(cleanedPath);
    if (!await file.exists()) {
      throw FileSystemException('파일을 찾을 수 없습니다.', cleanedPath);
    }
    final fileLen = await file.length();
    if (fileLen > maxThirdPartyArchiveBytes) {
      final mb = (fileLen / (1024 * 1024)).toStringAsFixed(1);
      throw FormatException(
        '패키지 파일 크기가 허용 한도(64MB)를 초과했습니다 (${mb}MB).',
      );
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw const FormatException('비어 있는 패키지 파일입니다.');
    }
    final fileName = cleanedPath.split(RegExp(r'[/\\]')).last;
    return installThirdPartyFromBytes(bytes, fileName: fileName);
  }

  Future<BodockModuleManifest> _extractAndInstallThirdPartyArchive(
    List<int> bytes, {
    String? fileName,
    String? sourceUrl,
  }) async {
    final rawBytes = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (rawBytes.length > maxThirdPartyArchiveBytes) {
      final mb = (rawBytes.length / (1024 * 1024)).toStringAsFixed(1);
      throw FormatException(
        '패키지 파일 크기가 허용 한도(64MB)를 초과했습니다 (${mb}MB).',
      );
    }
    if (_looksLikeHtmlBytes(rawBytes)) {
      throw FormatException(
        '패키지 대신 HTML 페이지가 응답되었습니다 (${fileName ?? sourceUrl ?? '파일'}). 로그인 페이지나 잘못된 링크가 아닌 ZIP 기반 .web.BDM 파일을 사용해 주세요.',
      );
    }
    final trimmedHead = utf8.decode(
      rawBytes.length > 64 ? rawBytes.sublist(0, 64) : rawBytes,
      allowMalformed: true,
    ).replaceFirst(RegExp(r'^\uFEFF+'), '').trimLeft();
    if (trimmedHead.startsWith('{')) {
      throw FormatException(
        '평문 JSON 형식의 .web.BDM 파일(${fileName ?? sourceUrl ?? '패키지'})은 직접 설치할 수 없습니다. '
        'ZIP 아카이브(.web.BDM: index.html + manifest.json)로 패키징하거나, URL 설치 탭에서 웹 앱 주소를 직접 입력해 주세요.',
      );
    }
    if (rawBytes.length >= 4 &&
        rawBytes[0] == 0x42 &&
        rawBytes[1] == 0x44 &&
        rawBytes[2] == 0x45 &&
        rawBytes[3] == 0x43) {
      throw FormatException(
        '암호화된 BDEC 패키지(${fileName ?? '파일'})는 서드파티 아카이브로 직접 열 수 없습니다. Bodock 스토어 카탈로그에서 설치해 주세요.',
      );
    }
    try {
      preflightBdmZipCentralDirectory(rawBytes);
    } on FormatException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('..') || msg.contains('path') || msg.contains('traversal') || msg.contains('unsafe')) {
        throw StateError('Zip-slip blocked: ${e.message}');
      }
      rethrow;
    }
    final archive = ZipDecoder().decodeBytes(rawBytes);

    ArchiveFile? manifestEntry;
    var hasIndexHtml = false;
    for (final file in archive) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll('\\', '/');
      final lower = normalized.toLowerCase();
      if (lower == 'index.html' || lower.endsWith('/index.html')) {
        hasIndexHtml = true;
      }
      if (normalized == 'manifest.json') {
        manifestEntry = file;
      } else if (manifestEntry == null &&
          normalized.endsWith('/manifest.json') &&
          !normalized.contains('..')) {
        manifestEntry = file;
      }
    }

    if (manifestEntry == null) {
      throw const FormatException('패키지 안에 manifest.json이 없습니다.');
    }

    if (manifestEntry.size > BodockBdmPackageReader.maxManifestBytes) {
      throw FormatException(
        'manifest.json 크기가 허용 상한(${BodockBdmPackageReader.maxManifestBytes} bytes)을 초과합니다.',
      );
    }
    final manifestText = utf8.decode(manifestEntry.content as List<int>);
    final decoded = jsonDecode(manifestText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('manifest.json 형식이 올바르지 않습니다.');
    }

    final normalizedJson = Map<String, dynamic>.from(decoded);
    // Force third-party archives to external layer/tier to prevent spoofing
    // (blocks aliases like 'sys', 'sysmod', 'firstmod', 'flutter').
    final declaredTier = BodockTier.fromString(normalizedJson['tier']?.toString());
    normalizedJson['tier'] = declaredTier == BodockTier.third
        ? BodockTier.third.name
        : BodockTier.second.name;
    normalizedJson['layer'] = declaredTier == BodockTier.third
        ? BodockLayer.thirdmod.name
        : BodockLayer.secondmod.name;
    final manifestNorm = manifestEntry.name.replaceAll('\\', '/');
    final rootPrefix = manifestNorm.endsWith('/manifest.json')
        ? manifestNorm.substring(0, manifestNorm.length - 'manifest.json'.length)
        : '';
    if (sourceUrl != null &&
        (normalizedJson['downloadUrl'] == null ||
            normalizedJson['downloadUrl'].toString().isEmpty)) {
      normalizedJson['downloadUrl'] = sourceUrl;
    }
    final isWebBdmHint = hasIndexHtml ||
        (fileName?.toLowerCase().endsWith('.web.bdm') ?? false);
    if (isWebBdmHint &&
        (normalizedJson['format'] == null ||
            normalizedJson['format'].toString().trim().isEmpty)) {
      normalizedJson['format'] = 'web.BDM';
    }

    final parsedManifest = BodockModuleManifest.fromJson(normalizedJson);
    final safeId = parsedManifest.id.trim();
    if (safeId.isEmpty ||
        safeId == 'unknown' ||
        !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$').hasMatch(safeId) ||
        safeId.contains('..')) {
      throw FormatException('유효하지 않은 모듈 ID입니다: ${parsedManifest.id}');
    }

    // Validate all archive entry paths for zip-slip on every platform (Web + Native).
    for (final file in archive) {
      var rawEntryName = file.name.replaceAll('\\', '/');
      if (rawEntryName.isEmpty ||
          rawEntryName.startsWith('/') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(rawEntryName)) {
        throw StateError(
          'Invalid zip entry path in $safeId: ${file.name}',
        );
      }
      if (rootPrefix.isNotEmpty && rawEntryName.startsWith(rootPrefix)) {
        rawEntryName = rawEntryName.substring(rootPrefix.length);
        if (rawEntryName.isEmpty) continue;
      }
      final segments = rawEntryName.split('/');
      if (segments.contains('..')) {
        throw StateError(
          'Zip-slip path traversal detected in $safeId: ${file.name}',
        );
      }
    }

    final String? extractedHtml = hasIndexHtml
        ? extractInlineHtmlFromWebBdmBytes(
            rawBytes,
            targetEntry: _resolvedWebEntry(parsedManifest),
          )
        : null;

    return _runSerializedModuleOp(safeId, () async {
      if (forceWebInstallPathForTest ?? kIsWeb) {
        final extractedWidgetHtml =
            extractWidgetHtmlFromWebBdmBytes(parsedManifest, rawBytes);
        final widgetEntry = parsedManifest.widget?.entry?.trim() ?? '';
        final loadWebPkg =
            webLoadModulePackageOverride ?? bodockWebLoadModulePackage;
        final saveWebPkg =
            webSaveModulePackageOverride ?? bodockWebSaveModulePackage;
        final deleteWebPkg =
            webDeleteModulePackageOverride ?? bodockWebDeleteModulePackage;
        final previousWebPackage = await loadWebPkg(safeId);
        final priorInstalled = _findInstalledByCanonicalId(
          BodockModuleIds.canonicalize(safeId),
        );
        await _beginInstallIntent(
          safeId,
          platform: 'web',
          hadPriorInstall: priorInstalled != null || previousWebPackage != null,
          priorVersion: priorInstalled?.version,
          candidateVersion: parsedManifest.version,
        );
        BodockEvcRuntime? abRuntime;
        var hadPriorAbRecord = false;
        var swappedAbSlot = false;
        var abRolledBack = false;
        final installed = _withBodockBrandName(parsedManifest);
        try {
          final savedWeb = await saveWebPkg(
            safeId,
            jsonEncode({
              'id': safeId,
              'version': parsedManifest.version,
              'format':
                  parsedManifest.format ?? (extractedHtml != null ? 'web.BDM' : 'zip'),
              'savedAt': DateTime.now().millisecondsSinceEpoch,
              'base64': base64Encode(rawBytes),
              if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
              if (widgetEntry.isNotEmpty) 'widgetEntry': widgetEntry,
              if (extractedHtml != null) 'html': extractedHtml,
              if (extractedWidgetHtml != null && extractedWidgetHtml.isNotEmpty)
                'widgetHtml': extractedWidgetHtml,
            }),
          );
          if (!savedWeb) {
            throw StateError(
              '웹 저장소(IndexedDB/localStorage)에 모듈($safeId)을 저장하지 못했습니다. 기존 설치된 모듈은 유지됩니다.',
            );
          }
          if (extractedHtml != null) {
            final rt = _evcRuntime ?? await _ensureEvcRuntimeAttached();
            if (rt != null) {
              abRuntime = rt;
              hadPriorAbRecord = rt.abStore.getRecord(safeId) != null;
              final payloadBytes = buildWebBdmRuntimePayloadBytes(
                parsedManifest,
                rawBytes,
                extractedHtml: extractedHtml,
              );
              final payloadSha = BodockModuleCrypto.sha256Hex(payloadBytes);
              swappedAbSlot = await rt.abStore.silentAbUpdate(
                moduleId: safeId,
                tier: BodockModKind.web.tier,
                version: parsedManifest.version,
                encryptedBytes: payloadBytes,
                expectedSha256: payloadSha,
                masterKey: rt.masterKey,
                skipIfInUse: false,
              );
            }
          }
          try {
            await _commitAndPersistInstalledModule(
              installed,
              abRuntime: swappedAbSlot ? abRuntime : null,
              hadPriorAbRecord: hadPriorAbRecord,
            );
          } on Object {
            abRolledBack = true;
            rethrow;
          }
        } catch (e) {
          var abRollbackFailed = false;
          Object? abRollbackErr;
          if (swappedAbSlot && abRuntime != null && !abRolledBack) {
            try {
              final abHook = abRollbackOverrideForTest;
              if (abHook != null) {
                if (!await abHook(safeId, hadPriorAbRecord)) {
                  abRollbackFailed = true;
                }
              } else if (hadPriorAbRecord) {
                if (!await abRuntime.abStore.rollback(safeId)) {
                  abRollbackFailed = true;
                }
              } else {
                await abRuntime.abStore.removeModule(safeId);
              }
            } catch (abErr) {
              abRollbackFailed = true;
              abRollbackErr = abErr;
              debugPrint('[BodockModuleManager] web A/B rollback error: $abErr');
            }
          }
          var webRollbackOk = false;
          Object? webRollbackErr;
          final rbAction = previousWebPackage != null
              ? 'restore_web_package'
              : 'delete_candidate';
          try {
            if (previousWebPackage != null) {
              webRollbackOk = await saveWebPkg(safeId, previousWebPackage);
            } else {
              webRollbackOk = await deleteWebPkg(safeId);
            }
          } catch (webRbErr) {
            webRollbackErr = webRbErr;
            debugPrint(
              '[BodockModuleManager] web storage rollback error: $webRbErr',
            );
          }
          if (!webRollbackOk || abRollbackFailed) {
            final effectiveAction =
                !webRollbackOk ? rbAction : 'rollback_ab_slot';
            final effectiveErr = webRollbackErr ?? abRollbackErr;
            await _recordModuleRecoveryRequired(
              safeId,
              action: effectiveAction,
              platform: 'web',
              hadPriorInstall:
                  priorInstalled != null || previousWebPackage != null,
              priorVersion: priorInstalled?.version,
              candidateVersion: parsedManifest.version,
              reason: BodockErrorSanitizer.sanitize(effectiveErr ?? e),
            );
            throw BodockModuleRecoveryRequiredException(
              moduleId: safeId,
              cause: e,
              action: effectiveAction,
              rollbackError: effectiveErr,
            );
          }
          if (e is BodockModuleRecoveryRequiredException) {
            rethrow;
          }
          await _clearModuleRecoveryRequired(safeId, strict: false);
          rethrow;
        }
        notifyListeners();
        return installed;
      }

      final root = await _modulesRootDir();
      final modDir = Directory('${root.path}${Platform.pathSeparator}$safeId');
      final ts = DateTime.now().microsecondsSinceEpoch;
      final stagingDir = Directory(
        '${root.path}${Platform.pathSeparator}.staging_${safeId}_$ts',
      );
      await stagingDir.create(recursive: true);

      try {
        for (final file in archive) {
          var rawEntryName = file.name.replaceAll('\\', '/');
          if (rootPrefix.isNotEmpty) {
            if (!rawEntryName.startsWith(rootPrefix)) continue;
            rawEntryName = rawEntryName.substring(rootPrefix.length);
            if (rawEntryName.isEmpty) continue;
          }
          if (rawEntryName.endsWith('/')) continue;
          final normalized = rawEntryName
              .split('/')
              .where((s) => s.isNotEmpty && s != '.')
              .toList();
          if (normalized.isEmpty) continue;
          if (normalized.any((s) => s == '..')) {
            throw StateError('Zip-slip blocked: ${file.name}');
          }

          final targetPath =
              '${stagingDir.path}${Platform.pathSeparator}${normalized.join(Platform.pathSeparator)}';
          if (!_isPathWithin(stagingDir.path, targetPath)) {
            throw StateError('Zip-slip path escaped staging root: ${file.name}');
          }

          final outFile = File(targetPath);
          await outFile.parent.create(recursive: true);
          final content = file.content;
          await outFile.writeAsBytes(content, flush: true);
        }

        final priorInstalled = _findInstalledByCanonicalId(
          BodockModuleIds.canonicalize(safeId),
        );
        final hadPriorModDir = await modDir.exists();
        final plannedBackupPath = hadPriorModDir
            ? '${root.path}${Platform.pathSeparator}.backup_${safeId}_$ts'
            : null;
        await _beginInstallIntent(
          safeId,
          platform: 'native',
          hadPriorInstall: hadPriorModDir || priorInstalled != null,
          priorVersion: priorInstalled?.version,
          candidateVersion: parsedManifest.version,
          backupPath: plannedBackupPath,
          targetPath: modDir.path,
        );

        Directory? backupDir;
        var swappedModDir = false;
        BodockEvcRuntime? abRuntime;
        var hadPriorAbRecord = false;
        var swappedAbSlot = false;
        var abRolledBack = false;
        try {
          if (hadPriorModDir && plannedBackupPath != null) {
            backupDir = Directory(plannedBackupPath);
            await modDir.rename(backupDir.path);
          }

          final swapHook = beforeStagingSwapForTest;
          if (swapHook != null) {
            await swapHook(safeId, stagingDir, modDir, backupDir);
          }
          await stagingDir.rename(modDir.path);
          swappedModDir = true;

          if (extractedHtml != null) {
            final rt = _evcRuntime ?? await _ensureEvcRuntimeAttached();
            if (rt != null) {
              abRuntime = rt;
              hadPriorAbRecord = rt.abStore.getRecord(safeId) != null;
              final payloadBytes = buildWebBdmRuntimePayloadBytes(
                parsedManifest,
                rawBytes,
                extractedHtml: extractedHtml,
              );
              final payloadSha = BodockModuleCrypto.sha256Hex(payloadBytes);
              swappedAbSlot = await rt.abStore.silentAbUpdate(
                moduleId: safeId,
                tier: BodockModKind.web.tier,
                version: parsedManifest.version,
                encryptedBytes: payloadBytes,
                expectedSha256: payloadSha,
                masterKey: rt.masterKey,
                skipIfInUse: false,
              );
            }
          }

          final installed =
              _withBodockBrandName(parsedManifest).copyWith(localPath: modDir.path);
          // Keep backupDir intact until durable prefs commit succeeds so any
          // persistence or A/B staging failure restores exact prior disk bytes,
          // A/B slot, metadata, active state, and availableUpdates.
          try {
            await _commitAndPersistInstalledModule(
              installed,
              abRuntime: swappedAbSlot ? abRuntime : null,
              hadPriorAbRecord: hadPriorAbRecord,
            );
          } on Object {
            abRolledBack = true;
            rethrow;
          }

          if (backupDir != null && await backupDir.exists()) {
            try {
              await backupDir.delete(recursive: true);
            } catch (err) {
              debugPrint('[BodockModuleManager] backup cleanup error: $err');
            }
          }

          notifyListeners();
          return installed;
        } catch (e) {
          debugPrint(
            '[BodockModuleManager] staging rename failed for $safeId: ${BodockErrorSanitizer.sanitize(e)}',
          );
          if (swappedAbSlot && abRuntime != null && !abRolledBack) {
            try {
              if (hadPriorAbRecord) {
                await abRuntime.abStore.rollback(safeId);
              } else {
                await abRuntime.abStore.removeModule(safeId);
              }
            } catch (abErr) {
              debugPrint('[BodockModuleManager] A/B rollback error: $abErr');
            }
          }
          Object? diskRollbackErr;
          if (swappedModDir && await modDir.exists()) {
            final discardDir = Directory(
              '${root.path}${Platform.pathSeparator}.rollback_discard_${safeId}_$ts',
            );
            var movedAside = false;
            try {
              final rmHook = beforeDiskRollbackRemoveCandidateForTest;
              if (rmHook != null) {
                await rmHook(safeId, modDir, discardDir);
              }
              await modDir.rename(discardDir.path);
              movedAside = true;
            } catch (err) {
              diskRollbackErr = err;
              debugPrint(
                '[BodockModuleManager] rollback move-aside failed: $err',
              );
              try {
                final rmHook = beforeDiskRollbackRemoveCandidateForTest;
                if (rmHook != null) {
                  await rmHook(safeId, modDir, discardDir);
                }
                await modDir.delete(recursive: true);
                diskRollbackErr = null;
              } catch (delErr) {
                diskRollbackErr = delErr;
                debugPrint(
                  '[BodockModuleManager] rollback delete failed: $delErr',
                );
              }
            }
            if (backupDir != null &&
                await backupDir.exists() &&
                !await modDir.exists()) {
              try {
                final rbHook = beforeDiskRollbackRestoreForTest;
                if (rbHook != null) {
                  await rbHook(safeId, modDir, backupDir);
                }
                await backupDir.rename(modDir.path);
              } catch (err) {
                diskRollbackErr = err;
                debugPrint(
                  '[BodockModuleManager] rollback restore failed: $err',
                );
              }
            }
            if (movedAside && await discardDir.exists()) {
              try {
                await discardDir.delete(recursive: true);
              } catch (err) {
                debugPrint(
                  '[BodockModuleManager] discard cleanup failed: $err',
                );
              }
            }
          } else if (backupDir != null &&
              await backupDir.exists() &&
              !await modDir.exists()) {
            try {
              final rbHook = beforeDiskRollbackRestoreForTest;
              if (rbHook != null) {
                await rbHook(safeId, modDir, backupDir);
              }
              await backupDir.rename(modDir.path);
            } catch (err) {
              diskRollbackErr = err;
              debugPrint('[BodockModuleManager] backup restore failed: $err');
            }
          }
          // Verify disk rollback actually succeeded; never report clean rollback
          // if backupDir still exists (including when BOTH candidate modDir AND
          // backupDir remain after rename+delete both fail), modDir is missing,
          // or a first-install candidate modDir remains.
          final backupStillExists =
              backupDir != null && await backupDir.exists();
          final modDirExists = await modDir.exists();
          final needsBackupRestore =
              backupDir != null && (backupStillExists || !modDirExists);
          final needsCandidateCleanup =
              backupDir == null && swappedModDir && modDirExists;
          if (needsBackupRestore || needsCandidateCleanup) {
            final rbAction =
                needsBackupRestore ? 'restore_backup' : 'delete_candidate';
            await _recordModuleRecoveryRequired(
              safeId,
              action: rbAction,
              platform: 'native',
              hadPriorInstall: backupDir != null || priorInstalled != null,
              priorVersion: priorInstalled?.version,
              candidateVersion: parsedManifest.version,
              backupPath: backupDir?.path,
              targetPath: modDir.path,
              candidatePresent: modDirExists,
              reason: BodockErrorSanitizer.sanitize(diskRollbackErr ?? e),
            );
            throw BodockModuleRecoveryRequiredException(
              moduleId: safeId,
              cause: e,
              action: rbAction,
              rollbackError: diskRollbackErr,
            );
          }
          if (e is BodockModuleRecoveryRequiredException) {
            rethrow;
          }
          await _clearModuleRecoveryRequired(safeId, strict: false);
          rethrow;
        }
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] BDM package extraction failed for $safeId: ${BodockErrorSanitizer.sanitize(e)}',
        );
        if (await stagingDir.exists()) {
          try {
            await stagingDir.delete(recursive: true);
          } catch (err) {
            debugPrint('[BodockModuleManager] suppressed error: $err');
          }
        }
        rethrow;
      }
    });
  }

  Future<void> uninstallModule(String id) {
    return _runSerializedModuleOp(id, () async {
      final canonical = BodockModuleIds.canonicalize(id);
      BodockModuleManifest? existing = _installed[id] ?? _installed[canonical];
      if (existing == null) {
        for (final entry in _installed.entries) {
          if (BodockModuleIds.canonicalize(entry.key) == canonical) {
            existing = entry.value;
            break;
          }
        }
      }
      if ((existing?.isService ?? false) ||
          BodockModuleIds.isSystemModule(canonical)) {
        throw StateError('시스템 모듈($id)은 제거할 수 없습니다. 스토어에서 업데이트만 가능합니다.');
      }
      final isWebEnv = forceWebInstallPathForTest ?? kIsWeb;
      Directory? nativeDirToDelete;
      if (!isWebEnv && existing?.localPath != null) {
        final modulesRoot = await _modulesRootDir();
        final dir = Directory(existing!.localPath!);
        if (!_isPathWithin(modulesRoot.path, dir.path)) {
          throw StateError(
            '허용되지 않은 모듈 경로(${existing.localPath})는 삭제할 수 없습니다.',
          );
        }
        nativeDirToDelete = dir;
      }

      // Commit metadata removal + durable uninstall tombstone FIRST with strict
      // persistence so a preferences failure never deletes disk/web data or
      // reports false uninstall success.
      await _runSerializedStateCommit(() async {
        final prevInstalledForModule = <String, BodockModuleManifest>{
          for (final e in _installed.entries)
            if (BodockModuleIds.canonicalize(e.key) == canonical)
              e.key: e.value,
        };
        final prevAvailableForModule = <String, BodockModuleManifest>{
          for (final e in _availableUpdates.entries)
            if (BodockModuleIds.canonicalize(e.key) == canonical)
              e.key: e.value,
        };
        final hadPriorTombstone = _userUninstalledIds.contains(canonical);
        final prevRecoveryEntry = _recoveryJournal[canonical] == null
            ? null
            : Map<String, dynamic>.from(_recoveryJournal[canonical]!);

        final toRemove = <String>{id, canonical};
        for (final k in _installed.keys.toList()) {
          if (BodockModuleIds.canonicalize(k) == canonical) {
            toRemove.add(k);
          }
        }
        for (final k in toRemove) {
          _installed.remove(k);
          _availableUpdates.remove(k);
        }
        _userUninstalledIds.add(canonical);
        _installedModulesVersion++;

        var persistedTombstoneOk = false;
        var persistedInstalledOk = false;
        try {
          await _persistUserUninstalledIds(strict: true);
          persistedTombstoneOk = true;
          await _persistInstalled(strict: true);
          persistedInstalledOk = true;
          await _clearModuleRecoveryRequired(canonical, strict: true);
        } catch (e) {
          _installed.addAll(prevInstalledForModule);
          _availableUpdates.addAll(prevAvailableForModule);
          if (!hadPriorTombstone) {
            _userUninstalledIds.remove(canonical);
          }
          if (prevRecoveryEntry != null) {
            _recoveryJournal[canonical] = prevRecoveryEntry;
          }
          _installedModulesVersion++;
          if (persistedInstalledOk) {
            try {
              await _persistInstalled(strict: false);
            } catch (rbErr) {
              debugPrint('[BodockModuleManager] uninstall rollback prefs restore failed: ${BodockErrorSanitizer.sanitize(rbErr)}');
            }
          }
          if (persistedTombstoneOk) {
            try {
              await _persistUserUninstalledIds(strict: false);
            } catch (rbErr) {
              debugPrint('[BodockModuleManager] uninstall rollback prefs restore failed: ${BodockErrorSanitizer.sanitize(rbErr)}');
            }
          }
          rethrow;
        }
      });

      Object? storageDeleteErr;
      if (isWebEnv) {
        final delFn =
            webDeleteModulePackageOverride ?? bodockWebDeleteModulePackage;
        try {
          final ok1 = await delFn(id);
          final ok2 = canonical == id ? true : await delFn(canonical);
          if (!ok1 || !ok2) {
            storageDeleteErr = StateError(
              'Failed to delete web package for uninstalled module $id',
            );
          }
        } catch (err) {
          storageDeleteErr = err;
        }
      }
      if (!isWebEnv && nativeDirToDelete != null) {
        try {
          if (await nativeDirToDelete.exists()) {
            await nativeDirToDelete.delete(recursive: true);
          }
        } catch (err) {
          storageDeleteErr ??= err;
        }
      }
      final rt = _evcRuntime;
      if (rt != null) {
        try {
          await rt.abStore.removeModule(id);
          if (canonical != id) {
            await rt.abStore.removeModule(canonical);
          }
        } catch (err) {
          storageDeleteErr ??= err;
        }
      }
      if (storageDeleteErr != null) {
        await _recordModuleRecoveryRequired(
          id,
          action: 'delete_candidate',
          platform: isWebEnv ? 'web' : 'native',
          hadPriorInstall: false,
          targetPath: nativeDirToDelete?.path,
          reason: BodockErrorSanitizer.sanitize(storageDeleteErr),
        );
        throw BodockModuleRecoveryRequiredException(
          moduleId: id,
          cause: storageDeleteErr,
          action: 'delete_candidate',
          rollbackError: storageDeleteErr,
        );
      }
      notifyListeners();
    });
  }

  /// First-boot L0 bootstrap: installs required Layer 1A system modules first,
  /// then installs missing modules in the given preset (`class`, `teacher`, `student`).
  Future<void> bootstrapPreset(
    String presetId, {
    void Function(String status, double progress)? onProgress,
  }) async {
    await loadLocalState();
    try {
      await installRequiredSystemModules(
        onProgress: (status, p, _, _) => onProgress?.call(status, p * 0.45),
      );

      onProgress?.call('Bodock 스토어 레지스트리 연결 중...', 0.5);
      final reg = await fetchRegistry(force: true);
      final preset = reg.presets[presetId];
      final targetIds = preset?.modules ?? reg.modules.map((m) => m.id).toList();
      final total = targetIds.length;
      for (var i = 0; i < total; i++) {
        final id = targetIds[i];
        final canonical = BodockModuleIds.canonicalize(id);
        if (_userUninstalledIds.contains(canonical) &&
            !BodockModuleIds.isSystemModule(canonical)) {
          continue;
        }
        final remote = reg.modules.where((m) => m.id == id).firstOrNull;
        if (remote == null) continue;
        final current = _installed[id] ?? _installed[canonical];
        final needsInstall =
            current == null || isNewerVersion(remote.version, current.version);
        if (needsInstall) {
          onProgress?.call(
            '모듈 설치 중: ${remote.name} (${i + 1}/$total)',
            0.5 + (0.45 * (i / (total == 0 ? 1 : total))),
          );
          await installModule(remote);
        }
      }
      onProgress?.call('Bodock 모듈 구성 완료!', 1.0);
    } catch (e) {
      // Offline-first: proceed with cached local modules if network is unavailable.
      onProgress?.call('오프라인 캐시 모드로 시작합니다.', 1.0);
    } finally {
      _bootstrapped = true;
      notifyListeners();
    }
  }

  static String? builtInRfwSource(String moduleId) {
    switch (moduleId) {
      case 'mod-clock':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestClockView();
''';
      case 'mod-timetable':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestTimetableView();
''';
      case 'mod-meal':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestMealView();
''';
      case 'mod-cloud':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestCloudView();
''';
      case 'mod-assessment':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestAssessmentView();
''';
      case 'mod-pendock':
      case 'mod-board-tools':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockPenView();
''';
      case 'mod-randomdock':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockRandomView();
''';
      case 'mod-filesdock':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockFilesView();
''';
      case 'mod-teacher':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestTeacherView();
''';
      case 'mod-mealcall-teacher':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockMealCallTeacherView();
''';
      case 'mod-msgdock-teacher':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockMsgDockTeacherView();
''';
      case 'mod-assessment-teacher':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestAssessmentView(mode: "teacher");
''';
      case 'mod-student':
        return '''
import core.widgets;
import bodock.core;
widget root = BoardestStudentView();
''';
      case 'second-layer':
        return '''
import core.widgets;
import bodock.core;
widget root = BodockWebView(url: data.url, moduleId: data.targetModuleId);
''';
      default:
        return null;
    }
  }

  Future<String?> readModuleFile(String moduleId, String relativePath) async {
    final mod = _installed[moduleId];
    if (mod?.localPath != null) {
      final f = File('${mod!.localPath}${Platform.pathSeparator}$relativePath');
      if (await f.exists()) {
        return f.readAsString();
      }
    }
    return builtInRfwSource(moduleId);
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Wave 3A-1 A: Shared Reactive CloudDock State & Background Polling
  // ───────────────────────────────────────────────────────────────────────────

  static String _randomHex(int byteLength) {
    final rand = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String? _extractTokenString(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (raw is Map) {
      for (final key in const ['accessToken', 'token', 'driveToken']) {
        final v = raw[key]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  Future<String?> _hydrateCloudDriveToken() async {
    try {
      final rawTeacher =
          await syscalls.kvGet('sys-auth', 'teacher_drive_token');
      final teacherTok = _extractTokenString(rawTeacher);
      if (teacherTok != null && teacherTok.isNotEmpty) {
        _cloudDriveToken = teacherTok;
        return teacherTok;
      }

      final session = await _getAuthSessionKv();
      if (session is Map) {
        final tName = session['teacherName']?.toString().trim();
        if (tName != null && tName.isNotEmpty) {
          _cloudTeacherName = tName;
        }
        final cid = session['cloudId']?.toString().trim();
        if (cid != null && cid.isNotEmpty) {
          _cloudId = cid;
        }
      }
      final sessionTok = _extractTokenString(session);
      if (sessionTok != null && sessionTok.isNotEmpty) {
        _cloudDriveToken = sessionTok;
        return sessionTok;
      }

      final rawClass = await syscalls.kvGet('sys-auth', 'class_drive_token');
      final classTok = _extractTokenString(rawClass);
      if (classTok != null && classTok.isNotEmpty) {
        _cloudDriveToken = classTok;
        return classTok;
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }

    if (_teacherDriveToken.isNotEmpty) {
      _cloudDriveToken = _teacherDriveToken;
      return _teacherDriveToken;
    }
    return _cloudDriveToken;
  }

  Future<String> _computeCurrentSteganoOtp() async {
    final cid = (_cloudId != null &&
            _cloudId!.length == 2 &&
            int.tryParse(_cloudId!) != null)
        ? _cloudId!
        : '07';
    final now = DateTime.now();
    final seed = '${_schoolId.isEmpty ? 'bodock' : _schoolId}:${now.year}${now.month}${now.day}${now.hour}${now.minute}';
    final hash = sha256.convert(utf8.encode(seed)).bytes;
    final totpNum = ((hash[0] << 8) | hash[1]) % 10000;
    final totp = totpNum.toString().padLeft(4, '0');
    try {
      final res = await syscalls.ipcCall('sys-auth', 'encodeOtp', {
        'cloudId': cid,
        'totp': totp,
      });
      if (res is Map && res['code'] != null) {
        return res['code'].toString();
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return '${cid.padLeft(2, '0')}$totp';
  }

  void _stopCloudQrPolling() {
    _cloudQrPollTimer?.cancel();
    _cloudQrPollTimer = null;
  }

  static final RegExp _otpSixDigitRegex = RegExp(r'^\d{6}$');
  static const int _otpSessionTtlMs = 120000;
  static const int _otpMaxFailedAttempts = 5;
  static const Duration _otpLockoutDuration = Duration(seconds: 60);
  static const int _otpMaxClockSkewMs = 30000;

  int _otpFailedAttempts = 0;
  DateTime? _otpLockoutUntil;
  final Set<String> _consumedOtpKeys = <String>{};

  static String buildCloudOtpSessionKey(String code) {
    final digest = sha256.convert(utf8.encode('bodock_otp_v2:$code')).toString();
    return 'otp_h_${digest.substring(0, 24)}';
  }

  static String computePasskeyProof({
    required String sessionId,
    required String challenge,
    required String accessToken,
  }) {
    return sha256
        .convert(
          utf8.encode('$sessionId:$challenge:$accessToken:$_passkeyProofSalt'),
        )
        .toString();
  }

  static bool constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  static ({bool ok, String? error, String? accessToken, bool burnSession})
      validateCloudOtpSessionPayload({
    required String code,
    required String sessionKey,
    required Map<String, dynamic> data,
    String expectedSchoolId = '',
    int? nowMs,
  }) {
    final status = (data['status'] ?? '').toString().trim().toLowerCase();
    final accessToken =
        (data['accessToken'] ?? data['token'])?.toString().trim() ?? '';
    if (status != 'approved' ||
        accessToken.isEmpty ||
        accessToken == 'web_qr_approved_token') {
      return (
        ok: false,
        error: '교사 기기에서 승인되지 않은 OTP 코드입니다.',
        accessToken: null,
        burnSession: false,
      );
    }

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rawExpiresAt = data['expiresAt'];
    final rawTimestamp = data['timestamp'];
    final expiresAt = rawExpiresAt is num
        ? rawExpiresAt.toInt()
        : int.tryParse(rawExpiresAt?.toString() ?? '');
    final timestamp = rawTimestamp is num
        ? rawTimestamp.toInt()
        : int.tryParse(rawTimestamp?.toString() ?? '');

    if (expiresAt != null) {
      if (now > expiresAt) {
        return (
          ok: false,
          error: '만료된 OTP 세션입니다. 새 OTP 코드를 발급받아 주세요.',
          accessToken: null,
          burnSession: true,
        );
      }
    } else if (timestamp != null) {
      if (now - timestamp > _otpSessionTtlMs ||
          timestamp > now + _otpMaxClockSkewMs) {
        return (
          ok: false,
          error: '만료되었거나 시간이 유효하지 않은 OTP 세션입니다.',
          accessToken: null,
          burnSession: true,
        );
      }
    } else {
      return (
        ok: false,
        error: '만료 정보가 없는 OTP 세션은 허용되지 않습니다.',
        accessToken: null,
        burnSession: true,
      );
    }

    final receivedProof = data['proof']?.toString().trim() ?? '';
    final expectedProof = computePasskeyProof(
      sessionId: sessionKey,
      challenge: code,
      accessToken: accessToken,
    );
    if (receivedProof.isEmpty ||
        !constantTimeEquals(receivedProof, expectedProof)) {
      return (
        ok: false,
        error: '보안 서명(proof) 검증에 실패하여 OTP 승인이 차단되었습니다.',
        accessToken: null,
        burnSession: true,
      );
    }

    final teacherSchoolId =
        (data['schoolId'] ?? '').toString().trim().toLowerCase();
    if (expectedSchoolId.isNotEmpty &&
        teacherSchoolId.isNotEmpty &&
        expectedSchoolId.toLowerCase() != teacherSchoolId) {
      return (
        ok: false,
        error: '다른 학교 계정은 연결할 수 없습니다.',
        accessToken: null,
        burnSession: true,
      );
    }

    return (
      ok: true,
      error: null,
      accessToken: accessToken,
      burnSession: true,
    );
  }

  Uri _cloudRtdbSessionUri(String sessionId) {
    return buildBodockRtdbUri(
      _rtdbBaseUrl,
      'passkey/sessions/$sessionId',
      idToken: _classroomAuthIdToken,
    );
  }

  Future<void> _deleteCloudRtdbSession(String sessionId) async {
    try {
      await http
          .delete(_cloudRtdbSessionUri(sessionId))
          .timeout(const Duration(seconds: 4));
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
  }

  static String _clampRtdbString(String value, int maxLen) {
    final trimmed = value.trim();
    return trimmed.length <= maxLen ? trimmed : trimmed.substring(0, maxLen);
  }

  void _clearCloudOtpWaitingSession({bool deleteRemote = true}) {
    final prevKey = _cloudOtpSessionKey;
    _cloudOtpSessionKey = null;
    _cloudOtpWaitingOwnerUid = null;
    _cloudOtpSyncInFlightKey = null;
    if (deleteRemote && prevKey != null && prevKey.isNotEmpty) {
      unawaited(_deleteCloudRtdbSession(prevKey));
    }
  }

  Future<bool> _syncCloudOtpWaitingSession(String otp) async {
    final clean = otp.trim();
    if (_disposed || _cloudConnected || !_otpSixDigitRegex.hasMatch(clean)) {
      return false;
    }
    final otpKey = buildCloudOtpSessionKey(clean);
    final ownerUid = (_classroomAuthSession?.uid ?? '').trim();
    if (_cloudOtpSessionKey == otpKey &&
        _cloudOtpWaitingOwnerUid == ownerUid) {
      return true;
    }
    if (_cloudOtpSyncInFlightKey == otpKey) {
      return false;
    }

    final prevKey = _cloudOtpSessionKey;
    if (prevKey != null && prevKey.isNotEmpty && prevKey != otpKey) {
      _cloudOtpSessionKey = null;
      _cloudOtpWaitingOwnerUid = null;
      unawaited(_deleteCloudRtdbSession(prevKey));
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final resolvedSchoolName = _clampRtdbString(
      _schoolName.isNotEmpty ? _schoolName : 'Boardest 스마트 스쿨',
      80,
    );
    final resolvedSchoolId = _clampRtdbString(_schoolId, 48);
    final resolvedRoom = _clampRtdbString('$_grade-$_classNo', 32);
    final payload = <String, dynamic>{
      'status': 'waiting',
      'createdAt': now,
      'expiresAt': now + _otpSessionTtlMs,
      'school': resolvedSchoolName,
      'schoolId': resolvedSchoolId,
      'room': resolvedRoom,
      if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,
    };

    _cloudOtpSyncInFlightKey = otpKey;
    try {
      final resp = await http
          .put(
            _cloudRtdbSessionUri(otpKey),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 6));
      if (_disposed || _cloudConnected) {
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          unawaited(_deleteCloudRtdbSession(otpKey));
        }
        return false;
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        _cloudOtpSessionKey = otpKey;
        _cloudOtpWaitingOwnerUid = ownerUid;
        return true;
      }
      return false;
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] cloud OTP session publish failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    } finally {
      if (_cloudOtpSyncInFlightKey == otpKey) {
        _cloudOtpSyncInFlightKey = null;
      }
    }
  }

  @visibleForTesting
  Future<bool> syncCloudOtpWaitingSessionForTest(String otp) =>
      _syncCloudOtpWaitingSession(otp);

  void Function()? _cloudWebStorageSyncDispose;
  void Function()? _cloudBroadcastSyncDispose;
  Timer? _cloudSignalPollTimer;
  bool _isCloudSignalPolling = false;
  int _lastAppliedCloudSignalTs = 0;
  late final String _cloudTabPeerId = 'peer_${_randomHex(8)}';

  /// Ensures cross-tab/popup updates (both localStorage and RAM-only
  /// BroadcastChannel) synchronize CloudDock sessions immediately on Web
  /// without violating zero-persistence defaults for `class` role.
  void ensureCloudCrossTabSync() {
    if (_disposed) return;
    if (_cloudWebStorageSyncDispose == null) {
      _cloudWebStorageSyncDispose = bodockWebListenStorageChanges((key) {
        if (_disposed) return;
        if (key.contains('mod-cloud') ||
            key.contains('bodock_sync_ping_mod-cloud') ||
            key.contains('class_drive_token') ||
            key.contains('teacher_drive_token') ||
            key.contains('sys_auth_session')) {
          unawaited(reloadCloudSessionFromStorage());
        }
      });
    }
    if (_cloudBroadcastSyncDispose == null) {
      _cloudBroadcastSyncDispose = bodockWebListenCloudSession(
        _handleCloudPeerMessage,
      );
      if (!_cloudConnected) {
        bodockWebBroadcastCloudSession(<String, dynamic>{
          'type': 'sync_request',
          'senderId': _cloudTabPeerId,
        });
      }
    }
    if (BodockCloudSessionSignal.isSupported && _cloudSignalPollTimer == null) {
      unawaited(_pollCloudSessionSignal());
      _cloudSignalPollTimer = Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => unawaited(_pollCloudSessionSignal()),
      );
    }
  }

  @visibleForTesting
  Future<void> pollCloudSessionSignalNowForTest() => _pollCloudSessionSignal();

  Future<void> _pollCloudSessionSignal() async {
    if (_disposed ||
        _isCloudSignalPolling ||
        !BodockCloudSessionSignal.isSupported) {
      return;
    }
    _isCloudSignalPolling = true;
    try {
      await _pollCloudSessionSignalBody();
    } finally {
      _isCloudSignalPolling = false;
    }
  }

  Future<void> _pollCloudSessionSignalBody() async {
    final signal = await BodockCloudSessionSignal.read();
    if (_disposed || signal == null) return;
    final senderId = signal['senderId']?.toString() ?? '';
    if (senderId == _cloudTabPeerId) return;
    final tsRaw = signal['ts'];
    final ts = tsRaw is int ? tsRaw : int.tryParse(tsRaw?.toString() ?? '') ?? 0;
    if (ts <= 0 || ts <= _lastAppliedCloudSignalTs) return;
    _lastAppliedCloudSignalTs = ts;

    final connected = signal['connected'] == true;
    if (connected) {
      final prevSid = _cloudSessionId;
      _stopCloudQrPolling();
      _cloudCreatingQr = false;
      _cloudSessionId = null;
      _cloudQrUrl = null;
      if (prevSid != null && prevSid.isNotEmpty) {
        unawaited(_deleteCloudRtdbSession(prevSid));
      }
      _clearCloudOtpWaitingSession();
      final cloudId = signal['cloudId']?.toString().trim();
      final teacherEmail = signal['teacherEmail']?.toString().trim();
      final teacherName = signal['teacherName']?.toString().trim();
      if (cloudId != null && cloudId.isNotEmpty) _cloudId = cloudId;
      if (teacherEmail != null && teacherEmail.isNotEmpty) {
        _cloudTeacherEmail = teacherEmail;
      }
      if (teacherName != null && teacherName.isNotEmpty) {
        _cloudTeacherName = teacherName;
      }
      _cloudConnected = true;
      _cloudQrStatusText = 'Google Drive 연결됨';
      _safeNotifyListeners();
      if (_cloudDriveFiles.isEmpty) {
        unawaited(refreshCloudDriveFiles());
      }
      return;
    }

    if (_cloudConnected) {
      _stopCloudQrPolling();
      _cloudConnected = false;
      _cloudDriveToken = null;
      _cloudRefreshToken = null;
      _cloudFolderId = null;
      _cloudTeacherEmail = null;
      _cloudTeacherName = null;
      _cloudId = null;
      _cloudUsingLiveDrive = false;
      _cloudDriveFiles.clear();
      _cloudSessionId = null;
      _cloudQrUrl = null;
      _cloudQrStatusText = '연결이 해제되었습니다. 새 QR 세션을 생성합니다...';
      _safeNotifyListeners();
    }
  }

  void _broadcastCloudConnectedSession({String type = 'session_connected'}) {
    final token = _cloudDriveToken;
    if (!_cloudConnected || token == null || token.isEmpty) return;
    bodockWebBroadcastCloudSession(<String, dynamic>{
      'type': type,
      'senderId': _cloudTabPeerId,
      'accessToken': token,
      if (_cloudRefreshToken != null && _cloudRefreshToken!.isNotEmpty)
        'refreshToken': _cloudRefreshToken,
      if (_cloudFolderId != null && _cloudFolderId!.isNotEmpty)
        'folderId': _cloudFolderId,
      if (_cloudTeacherName != null && _cloudTeacherName!.isNotEmpty)
        'teacherName': _cloudTeacherName,
      if (_cloudTeacherEmail != null && _cloudTeacherEmail!.isNotEmpty)
        'teacherEmail': _cloudTeacherEmail,
      if (_cloudId != null && _cloudId!.isNotEmpty) 'cloudId': _cloudId,
      if (_cloudOtp != null && _cloudOtp!.isNotEmpty) 'otp': _cloudOtp,
    });
  }

  void _handleCloudPeerMessage(Map<String, dynamic> payload) {
    if (_disposed) return;
    final senderId = payload['senderId']?.toString();
    if (senderId == _cloudTabPeerId) return;

    final type = (payload['type'] ?? '').toString().trim();
    if (type == 'sync_request') {
      if (_cloudConnected &&
          _cloudDriveToken != null &&
          _cloudDriveToken!.isNotEmpty) {
        _broadcastCloudConnectedSession(type: 'sync_response');
      }
      return;
    }

    if (type == 'session_connected' || type == 'sync_response') {
      _applyCloudPeerSession(payload);
      return;
    }

    if (type == 'session_disconnected') {
      if (!_cloudConnected && _cloudDriveToken == null) return;
      _stopCloudQrPolling();
      _cloudConnected = false;
      _cloudDriveToken = null;
      _cloudRefreshToken = null;
      _cloudFolderId = null;
      _cloudTeacherEmail = null;
      _cloudTeacherName = null;
      _cloudId = null;
      _cloudUsingLiveDrive = false;
      _cloudDriveFiles.clear();
      _cloudSessionId = null;
      _cloudQrUrl = null;
      _cloudQrStatusText = '연결이 해제되었습니다. 새 QR 세션을 생성합니다...';
      _safeNotifyListeners();
    }
  }

  void _applyCloudPeerSession(Map<String, dynamic> payload) {
    final accessToken = payload['accessToken']?.toString().trim() ?? '';
    if (accessToken.isEmpty) return;

    final prevToken = _cloudDriveToken;
    final prevSid = _cloudSessionId;
    _stopCloudQrPolling();
    _cloudCreatingQr = false;
    _cloudSessionId = null;
    _cloudQrUrl = null;
    if (prevSid != null && prevSid.isNotEmpty) {
      unawaited(_deleteCloudRtdbSession(prevSid));
    }
    _clearCloudOtpWaitingSession();

    final refreshToken = payload['refreshToken']?.toString().trim();
    final folderId = payload['folderId']?.toString().trim();
    final teacherName = payload['teacherName']?.toString().trim();
    final teacherEmail = payload['teacherEmail']?.toString().trim();
    final cloudId = payload['cloudId']?.toString().trim();
    final otp = payload['otp']?.toString().trim();

    _cloudDriveToken = accessToken;
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _cloudRefreshToken = refreshToken;
    }
    if (folderId != null && folderId.isNotEmpty) {
      _cloudFolderId = folderId;
    }
    if (teacherName != null && teacherName.isNotEmpty) {
      _cloudTeacherName = teacherName;
    } else {
      _cloudTeacherName ??= _teacherName.isNotEmpty ? _teacherName : null;
    }
    if (teacherEmail != null && teacherEmail.isNotEmpty) {
      _cloudTeacherEmail = teacherEmail;
    }
    if (cloudId != null && cloudId.isNotEmpty) {
      _cloudId = cloudId;
    }
    if (otp != null && otp.isNotEmpty) {
      _cloudOtp = otp;
    }

    _cloudConnected = true;
    _cloudQrStatusText = 'Google Drive 연결됨';
    _safeNotifyListeners();

    if (_cloudDriveFiles.isEmpty || prevToken != accessToken) {
      unawaited(refreshCloudDriveFiles());
    }
  }

  /// Reloads backing storage before rehydrating the CloudDock session,
  /// ensuring teacher OTP/QR approvals from a popup tab reflect immediately.
  Future<void> reloadCloudSessionFromStorage() async {
    await syscalls.reloadStorage();
    if (_disposed) return;
    await ensureCloudSessionStarted();
  }

  Future<void> ensureCloudSessionStarted() async {
    ensureCloudCrossTabSync();
    if (!_cloudConnected) {
      bodockWebBroadcastCloudSession(<String, dynamic>{
        'type': 'sync_request',
        'senderId': _cloudTabPeerId,
      });
    }
    final token = await _hydrateCloudDriveToken();
    _cloudOtp = await _computeCurrentSteganoOtp();

    if (token != null && token.isNotEmpty) {
      _stopCloudQrPolling();
      _cloudCreatingQr = false;
      _cloudDriveToken = token;
      _cloudConnected = true;
      _cloudTeacherName ??= _teacherName.isNotEmpty ? _teacherName : null;
      _cloudQrStatusText = 'Google Drive 연결됨';
      _safeNotifyListeners();
      if (_cloudDriveFiles.isEmpty) {
        await refreshCloudDriveFiles();
      }
      return;
    }

    if (_cloudConnected) {
      _stopCloudQrPolling();
      _cloudCreatingQr = false;
      if (_cloudQrStatusText.contains('만료')) {
        _cloudQrStatusText = 'Google Drive 연결됨';
      }
      _safeNotifyListeners();
      if (_cloudDriveFiles.isEmpty) {
        await refreshCloudDriveFiles();
      }
      return;
    }

    if (_cloudCreatingQr) return;
    if (_cloudQrUrl != null &&
        _cloudSessionId != null &&
        _cloudQrPollTimer != null &&
        _cloudQrPollTimer!.isActive) {
      final activeOtp = _cloudOtp;
      if (activeOtp != null && activeOtp.isNotEmpty) {
        unawaited(_syncCloudOtpWaitingSession(activeOtp));
      }
      _safeNotifyListeners();
      return;
    }

    await _createCloudQrSession();
  }

  Future<void> refreshCloudQrSession() async {
    final prevSid = _cloudSessionId;
    _stopCloudQrPolling();
    if (prevSid != null && prevSid.isNotEmpty) {
      unawaited(_deleteCloudRtdbSession(prevSid));
    }
    _cloudSessionId = null;
    _cloudQrUrl = null;
    await _createCloudQrSession();
  }

  Future<void> _createCloudQrSession() async {
    final requestGen = ++_cloudQrRequestGen;
    _stopCloudQrPolling();
    _cloudCreatingQr = true;
    _cloudQrStatusText = 'Firebase RTDB 패스키 세션 생성 중...';
    _safeNotifyListeners();

    final sessionId = 'bst_${_randomHex(12)}';
    final challenge = _randomHex(16);
    final challengeCommitment =
        sha256.convert(utf8.encode('$sessionId:$challenge')).toString();

    final now = DateTime.now().millisecondsSinceEpoch;
    final resolvedSchoolName = _clampRtdbString(
      _schoolName.isNotEmpty ? _schoolName : 'Boardest 스마트 스쿨',
      80,
    );
    final resolvedSchoolId = _clampRtdbString(_schoolId, 48);
    final deviceLabel = _clampRtdbString('$_grade-$_classNo', 32);

    final ownerUid = (_classroomAuthSession?.uid ?? '').trim();
    final payload = <String, dynamic>{
      'challengeCommitment': challengeCommitment,
      'createdAt': now,
      'expiresAt': now + 120000,
      'school': resolvedSchoolName,
      'schoolId': resolvedSchoolId,
      'room': deviceLabel,
      'status': 'waiting',
      if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,
    };

    final pairUrl = BodockDomains.cloudConnectPairUrl(
      sessionId: sessionId,
      challenge: challenge,
      schoolName: resolvedSchoolName,
      deviceLabel: deviceLabel,
      schoolId: resolvedSchoolId,
      timestampMs: now,
    );

    var rtdbReady = false;
    try {
      final resp = await http
          .put(
            _cloudRtdbSessionUri(sessionId),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 6));
      rtdbReady = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] cloud QR RTDB readiness probe failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      rtdbReady = false;
    }

    if (_disposed || requestGen != _cloudQrRequestGen) {
      if (rtdbReady) {
        unawaited(_deleteCloudRtdbSession(sessionId));
      }
      return;
    }

    final computedOtp = await _computeCurrentSteganoOtp();
    if (_disposed || requestGen != _cloudQrRequestGen) {
      if (rtdbReady) {
        unawaited(_deleteCloudRtdbSession(sessionId));
      }
      return;
    }

    if (!_disposed && !_cloudConnected) {
      await _syncCloudOtpWaitingSession(computedOtp);
    }
    if (_disposed || requestGen != _cloudQrRequestGen) {
      if (rtdbReady) {
        unawaited(_deleteCloudRtdbSession(sessionId));
      }
      return;
    }

    _cloudSessionId = sessionId;
    _cloudQrUrl = pairUrl;
    _cloudOtp = computedOtp;
    _cloudQrStartedAt = DateTime.now();
    _cloudCreatingQr = false;
    _cloudQrStatusText = rtdbReady
        ? 'QR 스캔 대기 중 (1.5초 간격 실시간 승인 확인)'
        : '오프라인 세션 생성됨 (네트워크 연결 후 새로고침)';
    _safeNotifyListeners();

    if (rtdbReady && !_disposed && !_cloudConnected) {
      _startCloudQrPolling(sessionId, challenge);
    }
  }

  void _startCloudQrPolling(String sessionId, String challenge) {
    _stopCloudQrPolling();
    _isCloudPolling = false;
    _cloudQrPollTimer =
        Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      if (_disposed) {
        _stopCloudQrPolling();
        return;
      }
      final startedAt = _cloudQrStartedAt;
      if (startedAt != null &&
          DateTime.now().difference(startedAt).inSeconds >= 120) {
        _stopCloudQrPolling();
        unawaited(_deleteCloudRtdbSession(sessionId));
        _clearCloudOtpWaitingSession();
        _cloudQrStatusText = 'QR 세션이 만료되었습니다. 새로고침 버튼을 눌러 재발급하세요.';
        _safeNotifyListeners();
        return;
      }

      if (_isCloudPolling) return;
      // BDK-R50-01: acquire the in-flight guard before the first await so two
      // 1.5s timer ticks cannot both compute OTP and poll the same session.
      _isCloudPolling = true;
      try {
        if (!_cloudConnected) {
          final nextOtp = await _computeCurrentSteganoOtp();
          if (_disposed || _cloudConnected) return;
          if (nextOtp != _cloudOtp) {
            _cloudOtp = nextOtp;
            _safeNotifyListeners();
            unawaited(_syncCloudOtpWaitingSession(nextOtp));
          } else if (_cloudOtpSessionKey == null && nextOtp.isNotEmpty) {
            unawaited(_syncCloudOtpWaitingSession(nextOtp));
          }
        }
        final resp = await http
            .get(_cloudRtdbSessionUri(sessionId))
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode != 200 || resp.body.isEmpty || resp.body == 'null') {
          return;
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map) return;
        final data = Map<String, dynamic>.from(decoded);
        final status = data['status']?.toString() ?? 'waiting';

        if (status == 'approved') {
          _stopCloudQrPolling();
          await _handleCloudQrApproved(sessionId, challenge, data);
        } else if (status == 'rejected') {
          _stopCloudQrPolling();
          unawaited(_deleteCloudRtdbSession(sessionId));
          _cloudQrStatusText = '교사 기기에서 연결 요청이 거절되었습니다.';
          _safeNotifyListeners();
        }
      } catch (e) {
        // Ignore transient network errors and retry on next tick.
        debugPrint(
          '[BodockModuleManager] cloud QR polling transient error: ${BodockErrorSanitizer.sanitize(e)}',
        );
      } finally {
        _isCloudPolling = false;
      }
    });
  }

  Future<void> _handleCloudQrApproved(
    String sessionId,
    String challenge,
    Map<String, dynamic> data, {
    bool persistSession = false,
  }) async {
    final accessToken =
        (data['accessToken'] ?? data['token'])?.toString().trim() ?? '';
    final receivedProof = data['proof']?.toString().trim() ?? '';

    if (accessToken.isEmpty || accessToken == 'web_qr_approved_token') {
      unawaited(_deleteCloudRtdbSession(sessionId));
      _cloudQrStatusText = '유효한 Google Drive 토큰이 포함되지 않아 차단되었습니다.';
      _safeNotifyListeners();
      return;
    }

    // Mandatory HMAC/SHA-256 proof verification whenever a challenge was issued
    if (challenge.isNotEmpty) {
      final expectedProof = computePasskeyProof(
        sessionId: sessionId,
        challenge: challenge,
        accessToken: accessToken,
      );
      if (receivedProof.isEmpty ||
          !constantTimeEquals(receivedProof, expectedProof)) {
        unawaited(_deleteCloudRtdbSession(sessionId));
        _cloudQrStatusText = '보안 서명(proof) 검증에 실패하여 승인이 차단되었습니다.';
        _safeNotifyListeners();
        return;
      }
    }

    // School ID isolation check
    final teacherSchoolId =
        (data['schoolId'] ?? '').toString().trim().toLowerCase();
    if (_schoolId.isNotEmpty &&
        teacherSchoolId.isNotEmpty &&
        _schoolId.toLowerCase() != teacherSchoolId) {
      unawaited(_deleteCloudRtdbSession(sessionId));
      _cloudQrStatusText = '다른 학교 계정은 연결할 수 없습니다.';
      _safeNotifyListeners();
      return;
    }

    // One-time burn RTDB session node
    unawaited(_deleteCloudRtdbSession(sessionId));

    final teacherName =
        (data['teacherName'] ?? data['teacher'] ?? '교사').toString().trim();
    final refreshToken = data['refreshToken']?.toString().trim();
    final folderId = data['folderId']?.toString().trim();
    final teacherEmail =
        (data['teacherEmail'] ?? data['email'])?.toString().trim();

    // Zero-Persistence default on `class` role: keep tokens in RAM only unless explicitly persisted.
    final shouldPersist = _userRole != 'class' || persistSession;
    if (shouldPersist) {
      await syscalls.kvSet('sys-auth', 'class_drive_token', accessToken);
      await syscalls.ipcCall('sys-auth', 'setSession', {
        'cloudId': 'QR',
        'accessToken': accessToken,
        'teacherName': teacherName,
        if (teacherEmail != null && teacherEmail.isNotEmpty)
          'teacherEmail': teacherEmail,
        'connectedAt': DateTime.now().millisecondsSinceEpoch,
      });
    }

    _cloudDriveToken = accessToken;
    _cloudRefreshToken =
        (refreshToken != null && refreshToken.isNotEmpty) ? refreshToken : null;
    _cloudFolderId =
        (folderId != null && folderId.isNotEmpty) ? folderId : null;
    _cloudTeacherEmail =
        (teacherEmail != null && teacherEmail.isNotEmpty) ? teacherEmail : null;
    _stopCloudQrPolling();
    _clearCloudOtpWaitingSession();
    _cloudConnected = true;
    _cloudId = 'QR';
    _cloudTeacherName = teacherName;
    _cloudQrStatusText = 'QR 1초 페어링 승인 완료! Google Drive 교안을 불러옵니다.';
    _broadcastCloudConnectedSession();
    unawaited(BodockCloudSessionSignal.write(
      connected: true,
      senderId: _cloudTabPeerId,
      cloudId: _cloudId,
      teacherEmail: _cloudTeacherEmail,
      teacherName: _cloudTeacherName,
    ));
    if (shouldPersist) {
      bodockWebBroadcastStorageKey('mod-cloud');
    }
    _safeNotifyListeners();

    await refreshCloudDriveFiles();
    bodockWebBroadcastStorageKey('mod-cloud');
    _safeNotifyListeners();
  }

  void _recordOtpFailure() {
    _otpFailedAttempts += 1;
    if (_otpFailedAttempts >= _otpMaxFailedAttempts) {
      _otpLockoutUntil = DateTime.now().add(_otpLockoutDuration);
    }
  }

  Future<bool> authenticateCloudOtp(
    String code, {
    bool persistSession = false,
  }) async {
    final nowDt = DateTime.now();
    if (_otpLockoutUntil != null && nowDt.isBefore(_otpLockoutUntil!)) {
      _cloudQrStatusText = 'OTP 시도가 너무 많습니다. 잠시 후 다시 시도해 주세요.';
      _safeNotifyListeners();
      return false;
    }

    final clean = code.trim();
    if (!_otpSixDigitRegex.hasMatch(clean)) {
      _cloudQrStatusText = '6자리 숫자 OTP 코드를 입력해 주세요.';
      _safeNotifyListeners();
      return false;
    }

    final otpSessionKey = buildCloudOtpSessionKey(clean);
    if (_consumedOtpKeys.contains(otpSessionKey)) {
      _recordOtpFailure();
      _cloudQrStatusText = '이미 사용된 OTP 코드입니다. 새 코드를 발급받아 주세요.';
      _safeNotifyListeners();
      return false;
    }

    try {
      final resp = await http
          .get(_cloudRtdbSessionUri(otpSessionKey))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200 || resp.body.isEmpty || resp.body == 'null') {
        _recordOtpFailure();
        _cloudQrStatusText = '승인되지 않았거나 만료된 OTP 코드입니다.';
        _safeNotifyListeners();
        return false;
      }

      final data = jsonDecode(resp.body);
      if (data is! Map<String, dynamic>) {
        _recordOtpFailure();
        _cloudQrStatusText = '잘못된 OTP 세션 응답입니다.';
        _safeNotifyListeners();
        return false;
      }

      final verdict = validateCloudOtpSessionPayload(
        code: clean,
        sessionKey: otpSessionKey,
        data: data,
        expectedSchoolId: _schoolId,
      );
      if (!verdict.ok || verdict.accessToken == null) {
        if (verdict.burnSession) {
          if (_cloudOtpSessionKey == otpSessionKey) {
            _cloudOtpSessionKey = null;
            _cloudOtpWaitingOwnerUid = null;
          }
          unawaited(_deleteCloudRtdbSession(otpSessionKey));
        }
        _recordOtpFailure();
        _cloudQrStatusText = verdict.error ?? 'OTP 검증에 실패했습니다.';
        _safeNotifyListeners();
        return false;
      }

      final accessToken = verdict.accessToken!;
      _otpFailedAttempts = 0;
      _otpLockoutUntil = null;
      _consumedOtpKeys.add(otpSessionKey);

      if (_cloudOtpSessionKey == otpSessionKey) {
        _cloudOtpSessionKey = null;
        _cloudOtpWaitingOwnerUid = null;
      } else {
        _clearCloudOtpWaitingSession();
      }
      // One-time burn RTDB OTP node on pickup
      unawaited(_deleteCloudRtdbSession(otpSessionKey));

      String cid = data['cloudId']?.toString().trim() ?? '';
      if (cid.isEmpty) {
        try {
          final decoded = await syscalls.ipcCall('sys-auth', 'decodeOtp', {
            'code': clean,
          });
          if (decoded is Map && decoded['cloudId'] != null) {
            cid = decoded['cloudId'].toString();
          }
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      if (cid.isEmpty) cid = 'OTP';

      final teacherName =
          (data['teacherName'] ?? data['teacher'] ?? '교사').toString().trim();
      final refreshToken = data['refreshToken']?.toString().trim();
      final folderId = data['folderId']?.toString().trim();
      final teacherEmail =
          (data['teacherEmail'] ?? data['email'])?.toString().trim();

      _stopCloudQrPolling();

      final shouldPersist = _userRole != 'class' || persistSession;
      if (shouldPersist) {
        await syscalls.kvSet('sys-auth', 'class_drive_token', accessToken);
        await syscalls.ipcCall('sys-auth', 'setSession', {
          'cloudId': cid,
          'accessToken': accessToken,
          'teacherName': teacherName,
          if (teacherEmail != null && teacherEmail.isNotEmpty)
            'teacherEmail': teacherEmail,
          'connectedAt': DateTime.now().millisecondsSinceEpoch,
        });
      }

      _cloudDriveToken = accessToken;
      _cloudRefreshToken = (refreshToken != null && refreshToken.isNotEmpty)
          ? refreshToken
          : null;
      _cloudFolderId =
          (folderId != null && folderId.isNotEmpty) ? folderId : null;
      _cloudTeacherEmail = (teacherEmail != null && teacherEmail.isNotEmpty)
          ? teacherEmail
          : null;
      _cloudConnected = true;
      _cloudId = cid;
      _cloudTeacherName = teacherName;
      _cloudOtp = clean;
      _cloudQrStatusText = 'Cloud #$cid OTP 인증 완료! Google Drive 교안을 불러옵니다.';
      _broadcastCloudConnectedSession();
      unawaited(BodockCloudSessionSignal.write(
        connected: true,
        senderId: _cloudTabPeerId,
        cloudId: _cloudId,
        teacherEmail: _cloudTeacherEmail,
        teacherName: _cloudTeacherName,
      ));
      if (shouldPersist) {
        bodockWebBroadcastStorageKey('mod-cloud');
      }
      _safeNotifyListeners();

      await refreshCloudDriveFiles();
      _safeNotifyListeners();
      return true;
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] cloud QR OTP verification failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      _cloudQrStatusText = 'OTP 검증 중 네트워크 오류가 발생했습니다. 다시 시도해 주세요.';
      _safeNotifyListeners();
      return false;
    }
  }

  void selectCloudFolder(String folder) {
    _cloudSelectedFolder = folder;
    _safeNotifyListeners();
    if ((_cloudDriveFiles[folder] ?? const []).isEmpty) {
      unawaited(refreshCloudDriveFiles(folder: folder));
    }
  }

  Future<void> refreshCloudDriveFiles({String? folder}) async {
    final targets = folder != null ? <String>[folder] : _cloudStandardFolders;
    _cloudLoadingFiles = true;
    _safeNotifyListeners();

    var anyLiveDrive = false;
    try {
      await Future.wait(
        targets.map((targetFolder) async {
          try {
            final res = await syscalls.ipcCall('sys-drive', 'listFolder', {
              'folder': targetFolder,
              if (_cloudDriveToken != null && _cloudDriveToken!.isNotEmpty)
                'accessToken': _cloudDriveToken,
            });
            if (res is Map) {
              if (res['origin'] == 'drive') {
                anyLiveDrive = true;
              }
              final rawFiles = res['files'];
              final parsed = <Map<String, dynamic>>[];
              if (rawFiles is List) {
                for (final item in rawFiles) {
                  if (item is Map) {
                    parsed.add(
                      item.map((k, v) => MapEntry(k.toString(), v)),
                    );
                  }
                }
              }
              final isLiveOrigin = res['origin'] == 'drive';
              final hasExisting =
                  (_cloudDriveFiles[targetFolder]?.isNotEmpty ?? false);
              if (isLiveOrigin || !hasExisting) {
                _cloudDriveFiles[targetFolder] = parsed;
              }
            }
          } catch (e) {
            debugPrint(
              '[BodockModuleManager] cloud drive folder list failed for $targetFolder: ${BodockErrorSanitizer.sanitize(e)}',
            );
            _cloudDriveFiles.putIfAbsent(targetFolder, () => const []);
          }
        }),
      );
      if (folder == null || anyLiveDrive) {
        _cloudUsingLiveDrive = anyLiveDrive;
      }
    } finally {
      _cloudLoadingFiles = false;
      _safeNotifyListeners();
    }
  }

  Future<void> disconnectCloudSession() async {
    _stopCloudQrPolling();
    _classroomAuthGeneration++;
    _classroomAuthInFlight = null;
    _classroomAuthIdToken = null;
    _classroomAuthSession = null;
    _classroomAuthIdentityKey = null;
    _classroomAuthErrorCode = null;
    _classroomAuthNeedsRelogin = false;
    _sysRtdbAuthBlocked = false;
    _rtdbAuthErrorLogged = false;
    _rtdbUnauthorizedPaths.clear();
    _pendingRtdbWrites.clear();
    _classroomTasks.clear();
    _classroomTaskTombstones.clear();
    _cloudConnected = false;
    _cloudDriveToken = null;
    _cloudRefreshToken = null;
    _cloudFolderId = null;
    _cloudTeacherEmail = null;
    _cloudTeacherName = null;
    _cloudId = null;
    _cloudUsingLiveDrive = false;
    _cloudDriveFiles.clear();
    _cloudSessionId = null;
    _cloudQrUrl = null;
    _cloudQrStatusText = '연결이 해제되었습니다. 새 QR 세션을 생성합니다...';

    await _removeAuthSessionKv();
    await syscalls.kvRemove('sys-auth', 'class_drive_token');
    await syscalls.kvRemove('sys-auth', 'teacher_drive_token');
    bodockWebBroadcastCloudSession(<String, dynamic>{
      'type': 'session_disconnected',
      'senderId': _cloudTabPeerId,
    });
    unawaited(BodockCloudSessionSignal.write(
      connected: false,
      senderId: _cloudTabPeerId,
    ));
    _safeNotifyListeners();

    await refreshCloudQrSession();
  }

  Future<List<Map<String, dynamic>>> _fetchGoogleDriveFolderFiles(
    String folderName,
    String accessToken,
  ) async {
    final headers = <String, String>{
      'Authorization': 'Bearer $accessToken',
      'Accept': 'application/json',
    };

    const textbookAliases = [
      'bst-textbookpro',
      'bst-tbp',
      'bst-tbs',
      '교과서',
      'textbook',
    ];
    const saveAliases = [
      'bst-save',
      'boardest-cloud-connect',
      'bst-cld',
    ];
    final candidateNames = folderName == 'bst-textbookpro'
        ? textbookAliases
        : (folderName == 'bst-save' ? saveAliases : <String>[folderName]);

    final tbpEntityFolderRe = RegExp(r'^[0-9a-fA-F]{32}$');

    var activeToken = accessToken;
    Future<http.Response> driveGet(Uri uri, Duration timeout) async {
      return _driveWriteService.executeWithAutoRefresh(
        accessToken: activeToken,
        refreshToken: _cloudRefreshToken,
        onTokenRefreshed: (refreshed) async {
          activeToken = refreshed.accessToken;
          _cloudDriveToken = refreshed.accessToken;
          headers['Authorization'] = 'Bearer ${refreshed.accessToken}';
          if (refreshed.refreshToken != null &&
              refreshed.refreshToken!.trim().isNotEmpty) {
            _cloudRefreshToken = refreshed.refreshToken!.trim();
          }
          _safeNotifyListeners();
        },
        request: (tok) => http
            .get(uri, headers: {
              'Authorization': 'Bearer $tok',
              'Accept': 'application/json',
            })
            .timeout(timeout),
      );
    }

    void handleUnauthorized() {
      _cloudDriveToken = null;
      _cloudConnected = false;
      _cloudUsingLiveDrive = false;
      _cloudQrStatusText = 'Google Drive 세션이 만료되었습니다. QR 코드를 다시 스캔해 주세요.';
      _safeNotifyListeners();
      throw const _DriveAuthExpiredException(
        'Google Drive 세션이 만료되었습니다. 다시 연결해 주세요.',
      );
    }

    final driveFolderIds = <String>[];
    final appDataFolderIds = <String>[];

    for (final space in const ['drive', 'appDataFolder']) {
      for (final candidate in candidateNames) {
        final escaped = candidate.replaceAll("'", "\\'");
        final folderQuery =
            "name='$escaped' and mimeType='application/vnd.google-apps.folder' and trashed=false";
        final folderUri = Uri.parse(
          '$_driveApiBase/files?spaces=$space&q=${Uri.encodeQueryComponent(folderQuery)}&fields=files(id,name)&pageSize=5',
        );
        final folderResp = await driveGet(
          folderUri,
          const Duration(seconds: 10),
        );
        if (folderResp.statusCode == 401) {
          handleUnauthorized();
        }
        if (folderResp.statusCode == 403) {
          if (space == 'appDataFolder') continue;
          throw StateError('Drive auth error (403)');
        }
        if (folderResp.statusCode == 200) {
          final body = jsonDecode(folderResp.body);
          if (body is Map && body['files'] is List) {
            for (final item in body['files'] as List) {
              if (item is Map && item['id'] != null) {
                final fid = item['id'].toString();
                final targetList =
                    space == 'appDataFolder' ? appDataFolderIds : driveFolderIds;
                if (!targetList.contains(fid)) targetList.add(fid);
              }
            }
          }
        }
      }
    }

    final seenIds = <String>{};
    final parsed = <Map<String, dynamic>>[];

    Future<void> queryAndCollect(String fileQuery, {String space = 'drive'}) async {
      String? pageToken;
      for (var page = 0; page < 5; page++) {
        final tokenPart = (pageToken != null && pageToken.isNotEmpty)
            ? '&pageToken=${Uri.encodeQueryComponent(pageToken)}'
            : '';
        final filesUri = Uri.parse(
          '$_driveApiBase/files?spaces=$space&q=${Uri.encodeQueryComponent(fileQuery)}&fields=nextPageToken,files(id,name,mimeType,size,modifiedTime,webViewLink,description)&pageSize=50&orderBy=modifiedTime%20desc$tokenPart',
        );
        final filesResp = await driveGet(
          filesUri,
          const Duration(seconds: 12),
        );
        if (filesResp.statusCode == 401) {
          handleUnauthorized();
        }
        if (filesResp.statusCode != 200) {
          if (space == 'appDataFolder') return;
          throw StateError('Drive files error (HTTP ${filesResp.statusCode})');
        }
        final decoded = jsonDecode(filesResp.body);
        final rawFiles = decoded is Map ? decoded['files'] : null;
      if (rawFiles is List) {
        for (final item in rawFiles) {
          if (item is Map) {
            final map = item.map((k, v) => MapEntry(k.toString(), v));
            final name = map['name']?.toString().trim() ?? '';
            final mime = map['mimeType']?.toString().trim() ?? '';
            if (name.toLowerCase().endsWith('.file.pen')) continue;
            if (mime == 'application/vnd.google-apps.folder' &&
                tbpEntityFolderRe.hasMatch(name)) {
              continue;
            }
            final id = map['id']?.toString() ?? name;
            if (id.isNotEmpty && seenIds.add(id)) {
              parsed.add(map);
            }
          }
        }
        }
        final nextTok = decoded is Map ? decoded['nextPageToken']?.toString() : null;
        if (nextTok == null || nextTok.isEmpty) break;
        pageToken = nextTok;
      }
    }

    if (driveFolderIds.isNotEmpty) {
      final parentExpr =
          driveFolderIds.map((id) => "'$id' in parents").join(' or ');
      await queryAndCollect('($parentExpr) and trashed=false', space: 'drive');
    }
    if (appDataFolderIds.isNotEmpty) {
      final parentExpr =
          appDataFolderIds.map((id) => "'$id' in parents").join(' or ');
      await queryAndCollect(
        '($parentExpr) and trashed=false',
        space: 'appDataFolder',
      );
    }

    if (parsed.isEmpty && folderName == 'bst-textbookpro') {
      await queryAndCollect(
        "(name contains '.tbp' or name contains '.pdf' or name contains '.hwp' or name contains '.pptx') and trashed=false",
        space: 'drive',
      );
      await queryAndCollect(
        "(name contains '.tbp' or name contains '.pdf' or name contains '.hwp' or name contains '.pptx') and trashed=false",
        space: 'appDataFolder',
      );
    } else if (parsed.isEmpty &&
        driveFolderIds.isEmpty &&
        appDataFolderIds.isEmpty) {
      await queryAndCollect("'root' in parents and trashed=false", space: 'drive');
      await queryAndCollect('trashed=false', space: 'appDataFolder');
    }

    for (final map in parsed) {
      final name = (map['name'] ?? '').toString().trim().toLowerCase();
      final mime = (map['mimeType'] ?? '').toString().trim().toLowerCase();
      final isTbp = name.endsWith('.tbp') || mime == 'application/vnd.bodock.tbp';
      if (!isTbp) continue;
      final existingUrl = (map['tbpUrl'] ?? map['url'] ?? '').toString().trim();
      if (BodockTbpLink.isValidTbpUrl(existingUrl)) continue;

      final desc = (map['description'] ?? '').toString().trim();
      if (desc.isNotEmpty) {
        if (BodockTbpLink.isValidTbpUrl(desc)) {
          map['tbpUrl'] = desc;
          map['url'] = desc;
          continue;
        }
        final fromDesc = BodockTbpLink.fromTbpJsonString(
          desc,
          fallbackId: map['id']?.toString() ?? 'tbp_item',
          fallbackTitle: map['name']?.toString() ?? '스마트 교과서',
        );
        if (fromDesc != null) {
          map['tbpUrl'] = fromDesc.url;
          map['url'] = fromDesc.url;
          continue;
        }
      }

      final fileId = (map['id'] ?? '').toString().trim();
      if (fileId.isEmpty) continue;
      try {
        final mediaUri = Uri.parse('$_driveApiBase/files/$fileId?alt=media');
        final mediaResp = await http
            .get(mediaUri, headers: headers)
            .timeout(const Duration(seconds: 6));
        if (mediaResp.statusCode == 200) {
          final body = mediaResp.body.trim();
          final fromMedia = BodockTbpLink.fromTbpJsonString(
            body,
            fallbackId: fileId,
            fallbackTitle: map['name']?.toString() ?? '스마트 교과서',
          );
          if (fromMedia != null) {
            map['tbpUrl'] = fromMedia.url;
            map['url'] = fromMedia.url;
          } else if (BodockTbpLink.isValidTbpUrl(body)) {
            map['tbpUrl'] = body;
            map['url'] = body;
          }
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }

    return parsed;
  }

  /// Optional test hook overriding native desktop file selection for CloudDock upload.
  @visibleForTesting
  Future<BodockPickedFile?> Function()? debugPickLocalFile;

  /// Opens a native desktop file picker and returns the selected file's name and bytes.
  /// Returns `null` on Web, when the user cancels, or when the picker fails.
  /// Call [pickLocalFileForUploadResult] to tell a cancel apart from a failure.
  Future<BodockPickedFile?> pickLocalFileForUpload({
    String dialogTitle = '업로드할 파일 선택',
  }) async {
    final result = await pickLocalFileForUploadResult(dialogTitle: dialogTitle);
    return result.file;
  }

  /// Opens a native desktop file picker and reports whether the user picked a
  /// file, cancelled, or the picker/file read failed (BDK-R52-02).
  ///
  /// Unlike [pickLocalFileForUpload], a missing/failing `zenity` (or
  /// `powershell`/`osascript`) and an unreadable picked file are logged and
  /// returned as [BodockLocalFilePickStatus.unavailable] /
  /// [BodockLocalFilePickStatus.failed] instead of looking like a cancel.
  Future<BodockLocalFilePickResult> pickLocalFileForUploadResult({
    String dialogTitle = '업로드할 파일 선택',
  }) async {
    if (debugPickLocalFile != null) {
      final picked = await debugPickLocalFile!();
      if (picked == null) return const BodockLocalFilePickResult.cancelled();
      return BodockLocalFilePickResult.picked(picked);
    }
    if (kIsWeb) {
      return const BodockLocalFilePickResult.unavailable(
        '웹 환경에서는 네이티브 파일 선택기를 사용할 수 없습니다.',
      );
    }

    final String executable;
    final List<String> args;
    if (Platform.isWindows) {
      final safeTitle = dialogTitle
          .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
          .replaceAll("'", "''");
      executable = 'powershell';
      args = [
        '-NoProfile',
        '-STA',
        '-Command',
        'Add-Type -AssemblyName System.Windows.Forms; '
            '\$d = New-Object System.Windows.Forms.OpenFileDialog; '
            '\$d.Filter = "All Files (*.*)|*.*"; '
            "\$d.Title = '$safeTitle'; "
            'if (\$d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.FileName) }',
      ];
    } else if (Platform.isMacOS) {
      final safeTitle = dialogTitle
          .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ');
      executable = 'osascript';
      args = [
        '-e',
        'on run argv\nPOSIX path of (choose file with prompt (item 1 of argv))\nend run',
        '--',
        safeTitle,
      ];
    } else if (Platform.isLinux) {
      executable = 'zenity';
      args = [
        '--file-selection',
        '--title=$dialogTitle',
      ];
    } else {
      debugPrint(
        '[BodockModuleManager] file picker unavailable: unsupported platform ${Platform.operatingSystem}',
      );
      return const BodockLocalFilePickResult.unavailable(
        '이 운영체제에서는 네이티브 파일 선택기를 사용할 수 없습니다.',
      );
    }

    String? pickedPath;
    try {
      final result = await Process.run(executable, args);
      final out = result.stdout.toString().trim();
      final err = result.stderr.toString().trim();
      if (result.exitCode == 0) {
        if (out.isNotEmpty) pickedPath = out;
      } else if (_isFilePickerCancelExit(executable, result.exitCode, err)) {
        debugPrint(
          '[BodockModuleManager] file picker cancelled (exit ${result.exitCode})',
        );
      } else {
        final detail = BodockErrorSanitizer.sanitize(
          err.isNotEmpty ? err : 'exit code ${result.exitCode}',
        );
        debugPrint(
          '[BodockModuleManager] file picker failed ($executable, exit ${result.exitCode}): $detail',
        );
        return BodockLocalFilePickResult.failed(
          '파일 선택기를 실행하지 못했습니다: $detail',
        );
      }
    } on ProcessException catch (e) {
      final detail = BodockErrorSanitizer.sanitize(e);
      debugPrint(
        '[BodockModuleManager] file picker unavailable ($executable): $detail',
      );
      if (Platform.isLinux) {
        return BodockLocalFilePickResult.unavailable(
          'Linux 파일 선택기(zenity)를 실행할 수 없습니다. zenity가 설치되어 있는지 확인해 주세요. ($detail)',
        );
      }
      return BodockLocalFilePickResult.unavailable(
        '파일 선택기를 실행할 수 없습니다. ($detail)',
      );
    } catch (e) {
      final detail = BodockErrorSanitizer.sanitize(e);
      debugPrint(
        '[BodockModuleManager] file picker failed ($executable): $detail',
      );
      return BodockLocalFilePickResult.failed(
        '파일 선택기 실행 중 오류가 발생했습니다: $detail',
      );
    }

    if (pickedPath == null || pickedPath.trim().isEmpty) {
      return const BodockLocalFilePickResult.cancelled();
    }
    try {
      final file = File(pickedPath);
      if (!await file.exists()) {
        debugPrint(
          '[BodockModuleManager] picked file not found: ${BodockErrorSanitizer.sanitize(pickedPath)}',
        );
        return const BodockLocalFilePickResult.failed(
          '선택한 파일을 찾을 수 없습니다.',
        );
      }
      final bytes = await file.readAsBytes();
      final segments = file.uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final name = segments.isNotEmpty ? segments.last : 'upload.bin';
      return BodockLocalFilePickResult.picked(
        BodockPickedFile(name: name, bytes: bytes),
      );
    } catch (e) {
      final detail = BodockErrorSanitizer.sanitize(e);
      debugPrint('[BodockModuleManager] picked file read failed: $detail');
      return BodockLocalFilePickResult.failed(
        '선택한 파일을 읽지 못했습니다: $detail',
      );
    }
  }

  /// Whether a picker's non-zero exit code is its normal "user cancelled"
  /// signal: `zenity` exits 1 silently on cancel, `osascript` exits 1 with
  /// error -128. A non-empty stderr on `zenity` is a real failure (for example
  /// "cannot open display"), not a cancel.
  static bool _isFilePickerCancelExit(
    String executable,
    int exitCode,
    String stderr,
  ) {
    if (exitCode != 1) return false;
    if (executable == 'zenity') return stderr.isEmpty;
    if (executable == 'osascript') {
      final lower = stderr.toLowerCase();
      return lower.contains('-128') ||
          lower.contains('user canceled') ||
          lower.contains('user cancelled');
    }
    return false;
  }

  /// Downloads a Google Drive file (`alt=media`) to `<systemTemp>/bodock_cache/<fileId>_<safeName>`
  /// and returns the local file path (or `null` on failure).
  Future<String?> downloadDriveFile({
    required String fileId,
    required String fileName,
  }) async {
    final res = await downloadDriveFileToTemp(fileId, fileName);
    if (res['ok'] == true && res['localPath'] is String) {
      return res['localPath'] as String;
    }
    return null;
  }

  Future<Map<String, dynamic>> downloadDriveFileToTemp(
    String fileId,
    String fileName,
  ) async {
    final token = (_cloudDriveToken != null && _cloudDriveToken!.isNotEmpty)
        ? _cloudDriveToken!
        : _teacherDriveToken;
    if (token.isEmpty) {
      return {'ok': false, 'error': 'Google Drive 인증 토큰이 없습니다.'};
    }
    if (kIsWeb) {
      return {'ok': false, 'error': '웹 환경에서는 임시 파일 다운로드를 지원하지 않습니다.'};
    }

    try {
      final safeName = fileName
          .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
          .replaceAll('..', '_')
          .trim();
      final finalName = safeName.isEmpty ? 'file' : safeName;
      final safeId = fileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

      final cacheDir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}bodock_cache',
      );
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final uri = Uri.parse(
        '$_driveApiBase/files/${Uri.encodeComponent(fileId)}?alt=media',
      );
      final resp = await _driveWriteService.executeWithAutoRefresh(
        accessToken: token,
        refreshToken: _cloudRefreshToken,
        onTokenRefreshed: (refreshed) async {
          _cloudDriveToken = refreshed.accessToken;
          if (refreshed.refreshToken != null &&
              refreshed.refreshToken!.trim().isNotEmpty) {
            _cloudRefreshToken = refreshed.refreshToken!.trim();
          }
          _safeNotifyListeners();
        },
        request: (tok) => http
            .get(uri, headers: {'Authorization': 'Bearer $tok'})
            .timeout(const Duration(seconds: 30)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final parsedErr = BodockDriveWriteService.parseCloudError(
          resp.statusCode,
          resp.body,
          headers: resp.headers,
        );
        return {
          'ok': false,
          'status': resp.statusCode,
          'errorCode': parsedErr.code,
          'error': parsedErr.userMessage,
        };
      }

      final outFile = File(
        '${cacheDir.path}${Platform.pathSeparator}${safeId}_$finalName',
      );
      await outFile.writeAsBytes(resp.bodyBytes);
      return {'ok': true, 'localPath': outFile.path};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<bool> openNativeFile(String localPath) async {
    if (kIsWeb || localPath.trim().isEmpty) return false;
    try {
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          [localPath],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start(
          'open',
          [localPath],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isLinux) {
        await Process.start(
          'xdg-open',
          [localPath],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isAndroid) {
        return false;
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return false;
  }

  Future<Map<String, dynamic>?> _tryOpenLocalFileFromParams(
    Map<String, dynamic> params,
  ) async {
    final candidates = <String>[
      params['localPath']?.toString().trim() ?? '',
      params['path']?.toString().trim() ?? '',
      params['filePath']?.toString().trim() ?? '',
    ];
    final rawUrl = params['url']?.toString().trim() ?? '';
    if (rawUrl.isNotEmpty &&
        !rawUrl.startsWith('http://') &&
        !rawUrl.startsWith('https://')) {
      if (rawUrl.startsWith('file://')) {
        try {
          candidates.add(Uri.parse(rawUrl).toFilePath());
        } catch (_) {
          candidates.add(rawUrl);
        }
      } else {
        candidates.add(rawUrl);
      }
    }

    final nonEmptyCandidates = candidates.where((c) => c.isNotEmpty).toList();
    if (nonEmptyCandidates.isEmpty) return null;

    if (kIsWeb) {
      final candidate = nonEmptyCandidates.first;
      return {
        'ok': false,
        'error': '로컬 파일을 찾을 수 없습니다: $candidate',
        'nativeOpened': false,
      };
    }

    for (final candidate in nonEmptyCandidates) {
      try {
        if (File(candidate).existsSync()) {
          final bool opened = await openNativeFile(candidate);
          return {
            'ok': opened,
            'launchedNative': opened,
            'nativeOpened': opened,
            'path': candidate,
            'localPath': candidate,
          };
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }

    final candidate = nonEmptyCandidates.first;
    return {
      'ok': false,
      'error': '로컬 파일을 찾을 수 없습니다: $candidate',
      'nativeOpened': false,
    };
  }

  Future<void> openCloudFile(Map<String, dynamic> file) async {
    final localPath = file['localPath']?.toString().trim() ?? '';
    if (localPath.isNotEmpty) {
      if (await openNativeFile(localPath)) return;
    }

    final name = file['name']?.toString().trim() ?? '수업 자료';
    final mimeType = file['mimeType']?.toString().trim() ?? '';
    final fileId = file['id']?.toString().trim() ?? '';
    final url = file['url']?.toString().trim() ?? '';
    final webViewLink = file['webViewLink']?.toString().trim() ?? '';
    final isCanva = name.toLowerCase().endsWith('.canva.bst');
    final isGoogleWorkspaceDoc =
        mimeType.startsWith('application/vnd.google-apps.');

    final token = (_cloudDriveToken != null && _cloudDriveToken!.isNotEmpty)
        ? _cloudDriveToken!
        : _teacherDriveToken;

    if (fileId.isNotEmpty &&
        token.isNotEmpty &&
        file['isBuiltIn'] != true &&
        !isCanva &&
        !isGoogleWorkspaceDoc) {
      final dl = await downloadDriveFileToTemp(fileId, name);
      if (dl['ok'] == true && dl['localPath'] is String) {
        if (await openNativeFile(dl['localPath'] as String)) return;
      }
    }

    final targetUrl = url.isNotEmpty
        ? url
        : (webViewLink.isNotEmpty ? webViewLink : '');
    if (targetUrl.startsWith('http://') || targetUrl.startsWith('https://')) {
      if (syscalls.onOpenModule != null) {
        await syscalls.openModule('second-layer', {
          'url': targetUrl,
          'title': name,
          'targetModuleId': 'mod-cloud',
        });
      } else {
        await _launchExternalBrowser(targetUrl);
      }
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Wave 3A-1 B: Classroom RTDB Real-Time Alert Listener & Auto Check-in
  // ───────────────────────────────────────────────────────────────────────────

  // ───────────────────────────────────────────────────────────────────────────
  // TaskDock Classroom RTDB Shared Sync (SSE + Polling + Offline Fallback)
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _readLocalClassroomTasksFromKv() async {
    try {
      dynamic raw = await syscalls.kvGet('mod-assessment', 'items');
      if (raw is! List) {
        final alt = await syscalls.kvGet(
          'assessment',
          'mod_assessment_items',
        );
        if (alt is List && alt.isNotEmpty) {
          raw = alt;
        }
      }
      final parsed = BodockClassTaskSync.parseItems(raw);
      final rawTombstones = await syscalls.kvGet('mod-assessment', 'tombstones');
      final tombstones = BodockClassTaskSync.parseTombstones(rawTombstones);
      _classroomTasks
        ..clear()
        ..addAll(parsed);
      _classroomTaskTombstones
        ..clear()
        ..addAll(tombstones);
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
  }

  Future<void> _persistLocalClassroomTasksToKv() async {
    try {
      await syscalls.kvSet('mod-assessment', 'items', _classroomTasks);
      await syscalls.kvSet(
        'mod-assessment',
        'tombstones',
        _classroomTaskTombstones,
      );
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
  }

  /// Loads TaskDock items from local KV and (when classroom identity is
  /// configured and [syncRemote] is true) merges with RTDB
  /// `class_tasks/{schoolCode}/{grade}-{classNo}`.
  ///
  /// Existing local-only tasks are preserved and automatically migrated to RTDB.
  /// When RTDB is unconfigured or unreachable, safely falls back to local KV.
  void Function()? _webStorageSyncDispose;

  /// Ensures cross-tab/popup storage updates (e.g. from `?module=assessment`)
  /// reload classroom tasks immediately on Flutter Web.
  void ensureClassTasksCrossTabSync() {
    if (_disposed || _webStorageSyncDispose != null) return;
    _webStorageSyncDispose = bodockWebListenStorageChanges((key) {
      if (_disposed) return;
      if (key.contains('mod-assessment') ||
          key.contains('bodock_sync_ping_mod-assessment')) {
        unawaited(reloadClassroomTasksFromStorage(syncRemote: false));
      }
    });
  }

  /// Reloads SharedPreferences from backing storage before loading classroom
  /// tasks, ensuring changes made in another browser popup/tab appear immediately.
  Future<List<Map<String, dynamic>>> reloadClassroomTasksFromStorage({
    bool syncRemote = true,
  }) async {
    await syscalls.reloadStorage();
    return loadClassroomTasks(syncRemote: syncRemote);
  }

  Future<List<Map<String, dynamic>>> loadClassroomTasks({
    bool syncRemote = true,
  }) async {
    final authGen = _classroomAuthGeneration;
    final pathKey = classTasksRtdbPath;
    await _readLocalClassroomTasksFromKv();
    if (_disposed ||
        authGen != _classroomAuthGeneration ||
        pathKey != classTasksRtdbPath) {
      return classroomTasks;
    }

    if (!syncRemote || !isClassTasksSyncConfigured) {
      if (!isClassTasksSyncConfigured) {
        _classTasksOfflineFallback = false;
      }
      _classroomTasksVersion++;
      _safeNotifyListeners();
      return classroomTasks;
    }

    try {
      final res = await syscalls.ipcCall(
        'sys-rtdb',
        'getClassTasks',
        <String, dynamic>{
          'schoolCode': _schoolId.trim().toLowerCase(),
          'classId': '$_grade-$_classNo',
        },
      );
      if (_disposed ||
          authGen != _classroomAuthGeneration ||
          pathKey != classTasksRtdbPath) {
        return classroomTasks;
      }
      if (res is Map && res['ok'] == true && res['offlineCached'] != true) {
        _classTasksOfflineFallback = false;
        await ingestClassroomTasksSnapshot(
          res['data'],
          pushMergedIfNeeded: true,
        );
      } else {
        _classTasksOfflineFallback = true;
        _classroomTasksVersion++;
        _safeNotifyListeners();
      }
    } catch (e) {
      debugPrint('[BodockModuleManager] loadClassroomTasks failed: $e');
      if (_disposed ||
          authGen != _classroomAuthGeneration ||
          pathKey != classTasksRtdbPath) {
        return classroomTasks;
      }
      _classTasksOfflineFallback = true;
      _classroomTasksVersion++;
      _safeNotifyListeners();
    }
    return classroomTasks;
  }

  /// Merges a remote RTDB `class_tasks/{school}/{class}` payload into local state.
  ///
  /// Returns `true` if local items or tombstones changed.
  Future<bool> ingestClassroomTasksSnapshot(
    dynamic raw, {
    bool pushMergedIfNeeded = false,
  }) async {
    if (_disposed) return false;
    final snapshot = BodockClassTaskSync.parseRemoteSnapshot(raw);
    final merged = BodockClassTaskSync.merge(
      localItems: _classroomTasks,
      localTombstones: _classroomTaskTombstones,
      remote: snapshot,
    );

    if (merged.changedLocal) {
      _classroomTasks
        ..clear()
        ..addAll(merged.items);
      _classroomTaskTombstones
        ..clear()
        ..addAll(merged.tombstones);
      await _persistLocalClassroomTasksToKv();
      _classroomTasksVersion++;
      _safeNotifyListeners();
    }

    if (pushMergedIfNeeded &&
        merged.needsRemotePush &&
        isClassTasksSyncConfigured &&
        !_disposed) {
      try {
        final pushRes = await syscalls.ipcCall(
          'sys-rtdb',
          'setClassTasks',
          <String, dynamic>{
            'schoolCode': _schoolId.trim().toLowerCase(),
            'classId': '$_grade-$_classNo',
            'items': _classroomTasks,
            'tombstones': _classroomTaskTombstones,
            'updatedBy': _userRole,
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          },
        );
        final pushedOk = pushRes is Map &&
            pushRes['ok'] == true &&
            pushRes['offlineCached'] != true;
        _classTasksOfflineFallback = !pushedOk;
        _safeNotifyListeners();
      } catch (e) {
        debugPrint(
          '[BodockModuleManager] class tasks push failed, using offline fallback: ${BodockErrorSanitizer.sanitize(e)}',
        );
        _classTasksOfflineFallback = true;
        _safeNotifyListeners();
      }
    }

    return merged.changedLocal;
  }

  /// Saves TaskDock items locally (immediate) and syncs to RTDB when classroom
  /// identity is configured. Pass [deletedIds] when removing tasks so deletions
  /// propagate to other connected classroom/teacher clients.
  Future<Map<String, dynamic>> saveClassroomTasks(
    List<Map<String, dynamic>> items, {
    Iterable<String> deletedIds = const <String>[],
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final rawId in deletedIds) {
      final id = rawId.trim();
      if (id.isNotEmpty) {
        _classroomTaskTombstones[id] = nowMs;
      }
    }
    final pruned = BodockClassTaskSync.pruneTombstones(
      _classroomTaskTombstones,
      nowMs: nowMs,
    );
    _classroomTaskTombstones
      ..clear()
      ..addAll(pruned);

    final normalized = items
        .map((e) => BodockClassTaskSync.normalizeItem(e, defaultUpdatedAtMs: nowMs))
        .toList();
    _classroomTasks
      ..clear()
      ..addAll(normalized);
    await _persistLocalClassroomTasksToKv();
    bodockWebBroadcastStorageKey('mod-assessment');
    _classroomTasksVersion++;
    _safeNotifyListeners();

    if (!isClassTasksSyncConfigured) {
      _classTasksOfflineFallback = false;
      return const <String, dynamic>{'ok': true, 'localOnly': true};
    }

    try {
      final res = await syscalls.ipcCall(
        'sys-rtdb',
        'setClassTasks',
        <String, dynamic>{
          'schoolCode': _schoolId.trim().toLowerCase(),
          'classId': '$_grade-$_classNo',
          'items': _classroomTasks,
          'tombstones': _classroomTaskTombstones,
          'updatedBy': _userRole,
          'updatedAt': nowMs,
        },
      );
      if (res is Map) {
        final syncedOnline = res['ok'] == true && res['offlineCached'] != true;
        _classTasksOfflineFallback = !syncedOnline;
        _safeNotifyListeners();
        return res.map((k, v) => MapEntry(k.toString(), v));
      }
      _classTasksOfflineFallback = false;
      _safeNotifyListeners();
      return const <String, dynamic>{'ok': true};
    } catch (e) {
      _classTasksOfflineFallback = true;
      _safeNotifyListeners();
      return <String, dynamic>{
        'ok': false,
        'offlineCached': true,
        'error': e.toString(),
      };
    }
  }

  /// Starts real-time RTDB SSE subscription + 6-second polling fallback for
  /// TaskDock classroom sharing (`class_tasks/{school}/{grade}-{classNo}`).
  /// Works bidirectionally for both teacher and classroom/student roles.
  void startClassTasksSync() {
    if (!isClassTasksSyncConfigured || _disposed) return;
    stopClassTasksSync();
    unawaited(startClassTasksSse());
    unawaited(_pollClassTasks());
    _classTasksPollTimer = Timer.periodic(
      rtdbPollInterval,
      (_) => unawaited(_pollClassTasks()),
    );
  }

  void stopClassTasksSync() {
    _classTasksPollTimer?.cancel();
    _classTasksPollTimer = null;
    stopClassTasksSse();
  }

  Future<void> _pollClassTasks() async {
    if (_disposed || !isClassTasksSyncConfigured) return;
    await loadClassroomTasks(syncRemote: true);
  }

  Future<void> startClassTasksSse() async {
    final rtdbPath = classTasksRtdbPath;
    if (rtdbPath == null || _disposed) return;
    stopClassTasksSse();
    final gen = ++_classTasksSseGeneration;

    final sseRelPath = '$rtdbPath.json';
    if (_rtdbUnauthorizedPaths.contains(sseRelPath)) return;

    final baseUri = Uri.parse('$_rtdbBaseUrl/$sseRelPath');
    final authToken = _classroomAuthIdToken;
    final uri = (authToken != null && authToken.isNotEmpty)
        ? baseUri.replace(
            queryParameters: <String, String>{
              ...baseUri.queryParameters,
              'auth': authToken,
            },
          )
        : baseUri;
    final client = _classroomAlertHttpClientOverride ??
        (_ownedClassTasksSseClient = http.Client());

    try {
      final req = http.Request('GET', uri);
      req.headers['Accept'] = 'text/event-stream';
      req.headers['Cache-Control'] = 'no-cache';

      final resp = await client.send(req).timeout(const Duration(seconds: 10));
      if (_disposed || gen != _classTasksSseGeneration) return;
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        _rtdbUnauthorizedPaths.add(sseRelPath);
        stopClassTasksSse();
        return;
      }
      if (resp.statusCode != 200) {
        _scheduleClassTasksSseReconnect();
        return;
      }
      _classTasksSseRetryCount = 0;

      final lines = resp.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      _classTasksSseSubscription =
          BodockClassroomIdentityService.parseRtdbSseStream(lines).listen(
        (evt) {
          if (_disposed || gen != _classTasksSseGeneration) return;
          if ((evt.event == 'put' || evt.event == 'patch') && evt.path == '/') {
            _classTasksOfflineFallback = false;
            unawaited(
              ingestClassroomTasksSnapshot(
                evt.data,
                pushMergedIfNeeded: true,
              ),
            );
          } else if (evt.event == 'put' || evt.event == 'patch') {
            unawaited(_pollClassTasks());
          }
        },
        onError: (_) {
          if (!_disposed &&
              gen == _classTasksSseGeneration &&
              _classTasksPollTimer != null) {
            _scheduleClassTasksSseReconnect();
          }
        },
        onDone: () {
          if (!_disposed &&
              gen == _classTasksSseGeneration &&
              _classTasksPollTimer != null) {
            _scheduleClassTasksSseReconnect();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] class tasks SSE subscribe failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (!_disposed &&
          gen == _classTasksSseGeneration &&
          _classTasksPollTimer != null) {
        _scheduleClassTasksSseReconnect();
      }
    }
  }

  void _scheduleClassTasksSseReconnect() {
    _classTasksSseReconnectTimer?.cancel();
    if (_disposed || _classTasksPollTimer == null) return;
    if (_classTasksSseRetryCount >= _maxSseReconnectRetries) return;
    final shift = _classTasksSseRetryCount < 4 ? _classTasksSseRetryCount : 4;
    final delaySec = (5 * (1 << shift)).clamp(5, 60);
    _classTasksSseRetryCount++;
    _classTasksSseReconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && _classTasksPollTimer != null) {
        unawaited(_pollClassTasks());
        unawaited(startClassTasksSse());
      }
    });
  }

  void stopClassTasksSse() {
    _classTasksSseGeneration++;
    _classTasksSseReconnectTimer?.cancel();
    _classTasksSseReconnectTimer = null;
    final sub = _classTasksSseSubscription;
    _classTasksSseSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    _ownedClassTasksSseClient?.close();
    _ownedClassTasksSseClient = null;
  }

  void startClassroomAlertPolling() {
    if (_userRole != 'class' || _schoolId.trim().isEmpty || _disposed) return;
    _classroomAlertDesired = true;
    stopClassroomAlertPolling();
    _rtdbUnauthorizedPaths.removeWhere((p) =>
        p.startsWith('eat_calls/') ||
        p.startsWith('meal_calls/') ||
        p.startsWith('messages/'));

    // Start real-time RTDB SSE stream alongside 6-second polling fallback.
    unawaited(startClassroomAlertSse());
    unawaited(_pollClassroomAlerts());
    _classroomAlertTimer = Timer.periodic(
      rtdbPollInterval,
      (_) => unawaited(_pollClassroomAlerts()),
    );
  }

  void stopClassroomAlertPolling() {
    _classroomAlertTimer?.cancel();
    _classroomAlertTimer = null;
    stopClassroomAlertSse();
  }

  /// Opens a Firebase RTDB Server-Sent Events (`Accept: text/event-stream`)
  /// connection on `eat_calls/{school}_{grade}_{classNo}.json` for instant
  /// classroom MealCall delivery (coexisting with the 6-second polling fallback).
  Future<void> startClassroomAlertSse() async {
    if (_userRole != 'class' || _schoolId.trim().isEmpty || _disposed) return;
    stopClassroomAlertSse();
    final gen = ++_classroomSseGeneration;

    final cleanSchoolId = _schoolId.trim().toLowerCase();
    final identity = BodockClassroomIdentity(
      schoolId: cleanSchoolId,
      grade: _grade,
      classNum: _classNo,
    );
    final ssePath = identity.mealCallRtdbPath;
    if (_rtdbUnauthorizedPaths.contains(ssePath)) return;

    final docId = '${cleanSchoolId}_${_grade}_$_classNo';
    final baseUri = Uri.parse('$_rtdbBaseUrl/$ssePath');
    final authToken = _classroomAuthIdToken;
    final uri = (authToken != null && authToken.isNotEmpty)
        ? baseUri.replace(
            queryParameters: <String, String>{
              ...baseUri.queryParameters,
              'auth': authToken,
            },
          )
        : baseUri;
    final client = _classroomAlertHttpClientOverride ??
        (_ownedClassroomSseClient = http.Client());

    try {
      final req = http.Request('GET', uri);
      req.headers['Accept'] = 'text/event-stream';
      req.headers['Cache-Control'] = 'no-cache';

      final resp = await client.send(req).timeout(const Duration(seconds: 10));
      if (_disposed || gen != _classroomSseGeneration) {
        return;
      }
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        _rtdbUnauthorizedPaths.add(ssePath);
        stopClassroomAlertSse();
        return;
      }
      if (resp.statusCode != 200) {
        _scheduleClassroomSseReconnect();
        return;
      }
      _classroomSseRetryCount = 0;

      final lines = resp.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      _classroomSseSubscription =
          BodockClassroomIdentityService.parseRtdbSseStream(lines).listen(
        (evt) {
          if (_disposed || gen != _classroomSseGeneration) return;
          if ((evt.event == 'put' || evt.event == 'patch') &&
              evt.path == '/' &&
              evt.data is Map) {
            ingestClassroomEatCall(
              Map<String, dynamic>.from(evt.data as Map),
              docId: docId,
            );
          } else if (evt.event == 'put' &&
              evt.path == '/' &&
              evt.data == null) {
            retractClassroomMealCall(docId: docId);
          } else if (evt.event == 'put' &&
              evt.path == '/called' &&
              evt.data == true) {
            unawaited(_pollClassroomAlerts());
          } else if ((evt.event == 'put' &&
                  evt.path == '/called' &&
                  evt.data == false) ||
              (evt.event == 'put' &&
                  evt.path == '/cancelled' &&
                  evt.data == true)) {
            retractClassroomMealCall(docId: docId);
          } else if (evt.event == 'put' || evt.event == 'patch') {
            unawaited(_pollClassroomAlerts());
          }
        },
        onError: (_) {
          if (!_disposed &&
              gen == _classroomSseGeneration &&
              _classroomAlertTimer != null) {
            _scheduleClassroomSseReconnect();
          }
        },
        onDone: () {
          if (!_disposed &&
              gen == _classroomSseGeneration &&
              _classroomAlertTimer != null) {
            _scheduleClassroomSseReconnect();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] classroom alert SSE subscribe failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (!_disposed &&
          gen == _classroomSseGeneration &&
          _classroomAlertTimer != null) {
        _scheduleClassroomSseReconnect();
      }
    }
  }

  void _scheduleClassroomSseReconnect() {
    _classroomSseReconnectTimer?.cancel();
    if (_disposed || _classroomAlertTimer == null) return;
    if (_classroomSseRetryCount >= _maxSseReconnectRetries) return;
    final shift = _classroomSseRetryCount < 4 ? _classroomSseRetryCount : 4;
    final delaySec = (5 * (1 << shift)).clamp(5, 60);
    _classroomSseRetryCount++;
    _classroomSseReconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && _classroomAlertTimer != null) {
        unawaited(_pollClassroomAlerts());
        unawaited(startClassroomAlertSse());
      }
    });
  }

  void stopClassroomAlertSse() {
    _classroomSseGeneration++;
    _classroomSseReconnectTimer?.cancel();
    _classroomSseReconnectTimer = null;
    final sub = _classroomSseSubscription;
    _classroomSseSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    _ownedClassroomSseClient?.close();
    _ownedClassroomSseClient = null;
  }

  /// Registers a classroom device FCM token under
  /// `fcm_tokens/{schoolId}/{grade}-{classNo}` when a non-empty [fcmToken] is
  /// available and the device is in classroom mode. Safely no-ops (`false`)
  /// when no token or auth session is available.
  Future<bool> registerClassroomFcmTokenIfAvailable({
    String? fcmToken,
    String? platform,
    BodockClassroomIdentityService? identityService,
    String? firebaseApiKey,
  }) async {
    final cleanToken = fcmToken?.trim() ?? '';
    final cleanSchoolId = _schoolId.trim().toLowerCase();
    if (_disposed ||
        _userRole != 'class' ||
        cleanSchoolId.isEmpty ||
        cleanToken.isEmpty) {
      return false;
    }

    final identity = BodockClassroomIdentity(
      schoolId: cleanSchoolId,
      grade: _grade,
      classNum: _classNo,
    );
    final svc = identityService ??
        BodockClassroomIdentityService(client: _classroomAlertHttpClientOverride);
    final ownsSvc = identityService == null;
    try {
      String? idToken = _classroomAuthIdToken;
      final apiKey = (firebaseApiKey ?? kBodockFirebaseApiKey).trim();
      if ((idToken == null || idToken.isEmpty) && apiKey.isNotEmpty) {
        final session = await svc.signInOrSignUp(
          identity,
          firebaseApiKey: apiKey,
        );
        if (session != null && session.idToken.isNotEmpty) {
          setClassroomAuthIdToken(session.idToken, session: session);
          idToken = session.idToken;
        }
      }
      if (idToken == null || idToken.isEmpty) return false;
      final cleanPlatform = (platform ?? '').trim();
      return await svc.registerFcmToken(
        identity,
        rtdbBaseUrl: _rtdbBaseUrl,
        fcmToken: cleanToken,
        platform: cleanPlatform.isNotEmpty ? cleanPlatform : 'unknown',
        idToken: idToken,
      );
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] FCM token registration failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    } finally {
      if (ownsSvc) svc.dispose();
    }
  }

  void dismissClassroomAlert() {
    final currentId = _activeClassroomAlert?.id;
    if (currentId != null && currentId.isNotEmpty) {
      _dismissedClassroomAlertIds.add(currentId);
      _seenClassroomAlertIds.add(currentId);
    }
    _activeClassroomAlert = null;
    _safeNotifyListeners();
  }

  void _enqueueClassroomAlert(BodockClassroomAlert alert) {
    if (_dismissedClassroomAlertIds.contains(alert.id)) {
      return;
    }
    final isNew = _seenClassroomAlertIds.add(alert.id);
    if (!isNew) {
      // Allow live edits/pins on an already-seen alert when content changed.
      final idx = _classroomAlertHistory.indexWhere((a) => a.id == alert.id);
      final prev = idx >= 0 ? _classroomAlertHistory[idx] : _activeClassroomAlert;
      if (prev == null ||
          (prev.title == alert.title &&
              prev.body == alert.body &&
              prev.urgent == alert.urgent &&
              prev.sentAtMs == alert.sentAtMs)) {
        return;
      }
      if (idx >= 0) {
        _classroomAlertHistory[idx] = alert;
      }
      if (_activeClassroomAlert?.id == alert.id) {
        _activeClassroomAlert = alert;
      }
      _safeNotifyListeners();
      return;
    }
    _activeClassroomAlert = alert;
    _classroomAlertHistory.insert(0, alert);
    if (_classroomAlertHistory.length > 50) {
      _classroomAlertHistory.removeRange(50, _classroomAlertHistory.length);
    }
    _safeNotifyListeners();
  }

  /// Retracts active and historical `message` alerts when a teacher deletes
  /// `/messages/{school}/{targetClass}/latest`.
  bool retractClassroomMessages({String? messageId}) {
    bool matches(BodockClassroomAlert alert) {
      if (alert.type != 'message') return false;
      if (messageId != null && messageId.isNotEmpty) {
        return alert.messageId == messageId ||
            alert.id == 'legacy_msg_$messageId';
      }
      return alert.id.startsWith('legacy_msg_');
    }

    var changed = false;
    final active = _activeClassroomAlert;
    if (active != null && matches(active)) {
      _dismissedClassroomAlertIds.add(active.id);
      _seenClassroomAlertIds.add(active.id);
      _activeClassroomAlert = null;
      changed = true;
    }
    final beforeLen = _classroomAlertHistory.length;
    _classroomAlertHistory.removeWhere((alert) {
      if (matches(alert)) {
        _dismissedClassroomAlertIds.add(alert.id);
        _seenClassroomAlertIds.add(alert.id);
        return true;
      }
      return false;
    });
    if (_classroomAlertHistory.length != beforeLen) {
      changed = true;
    }
    if (changed) {
      _safeNotifyListeners();
    }
    return changed;
  }

  /// Parses a `/messages/{school}/{targetClass}/latest.json` RTDB payload into
  /// a [BodockClassroomAlert] using the same rules as [startClassroomAlertPolling].
  BodockClassroomAlert? parseClassroomLatestMessage(
    Map<String, dynamic> legacyMsg, {
    int? nowMs,
    int slotIndex = 2,
    String? docId,
  }) {
    const staleWindowMs = 2 * 60 * 60 * 1000;
    final effectiveNowMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final body =
        (legacyMsg['body'] ?? legacyMsg['message'] ?? legacyMsg['text'])
                ?.toString()
                .trim() ??
            '';
    if (body.isEmpty) return null;
    final sentAtMs =
        _parseIntValue(legacyMsg['sentAt'] ?? legacyMsg['timestamp']);
    if (sentAtMs <= 0 || effectiveNowMs - sentAtMs > staleWindowMs) {
      return null;
    }
    final msgId =
        legacyMsg['messageId']?.toString() ?? legacyMsg['id']?.toString();
    final alertId = (msgId != null && msgId.isNotEmpty)
        ? 'legacy_msg_$msgId'
        : 'legacy_msg_${slotIndex}_$sentAtMs';
    final effectiveDocId = docId ??
        '${_schoolId.trim().toLowerCase()}_${_grade}_$_classNo';
    final fromText = (legacyMsg['from'] ?? legacyMsg['sender'])
            ?.toString()
            .trim() ??
        '';
    return BodockClassroomAlert(
      id: alertId,
      type: 'message',
      title: (legacyMsg['title']?.toString().trim().isNotEmpty ?? false)
          ? legacyMsg['title'].toString().trim()
          : '선생님 메시지',
      body: body,
      from: fromText.isNotEmpty ? fromText : '교무실',
      sentAtMs: sentAtMs,
      urgent: legacyMsg['urgent'] == true ||
          legacyMsg['priority']?.toString() == '긴급' ||
          legacyMsg['priority']?.toString().toLowerCase() == 'urgent',
      docId: effectiveDocId,
      messageId: msgId,
    );
  }

  /// Ingests a `/messages/{school}/{targetClass}/latest` payload directly into
  /// the active classroom alert queue (used for round-trip verification).
  bool ingestClassroomLatestMessage(
    Map<String, dynamic> payload, {
    int? nowMs,
    int slotIndex = 2,
    String? docId,
  }) {
    final alert = parseClassroomLatestMessage(
      payload,
      nowMs: nowMs,
      slotIndex: slotIndex,
      docId: docId,
    );
    if (alert == null) return false;
    _enqueueClassroomAlert(alert);
    return true;
  }

  /// Parses an `/eat_calls/{school}_{grade}_{classNo}.json` RTDB payload into
  /// a [BodockClassroomAlert] using the same rules as [startClassroomAlertPolling].
  BodockClassroomAlert? parseClassroomEatCall(
    Map<String, dynamic> primary, {
    int? nowMs,
    String? docId,
  }) {
    const staleWindowMs = 2 * 60 * 60 * 1000;
    if (primary['called'] != true || primary['cancelled'] == true) return null;
    final effectiveNowMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rawSent = _parseIntValue(
      primary['lastCalledAt'] ??
          primary['calledAt'] ??
          primary['updatedAt'] ??
          primary['timestamp'],
    );
    if (rawSent <= 0) {
      return null;
    }
    final sentAtMs = rawSent;
    if (effectiveNowMs - sentAtMs > staleWindowMs) {
      return null;
    }
    final effectiveDocId = docId ??
        '${_schoolId.trim().toLowerCase()}_${_grade}_$_classNo';
    final rawCallId = primary['callId']?.toString().trim() ?? '';
    final rawTitle = primary['title']?.toString().trim() ?? '';
    final rawBody =
        (primary['mealMessage'] ?? primary['message'])?.toString().trim() ?? '';
    final rawFrom =
        (primary['calledBy'] ?? primary['sender'])?.toString().trim() ?? '';
    return BodockClassroomAlert(
      id: rawCallId.isNotEmpty
          ? 'meal_$rawCallId'
          : 'meal_${effectiveDocId}_$sentAtMs',
      type: 'meal_call',
      title: rawTitle.isNotEmpty ? rawTitle : '급식 호출',
      body: rawBody.isNotEmpty
          ? rawBody
          : '$_grade학년 $_classNo반 급식실로 이동해 주세요.',
      from: rawFrom.isNotEmpty ? rawFrom : '급식실',
      sentAtMs: sentAtMs,
      urgent: true,
      docId: effectiveDocId,
    );
  }

  /// Retracts active and historical `meal_call` alerts for [docId] (or legacy
  /// `/meal_calls/{school}/latest` when [isLegacy] is true) when a teacher
  /// cancels/recalls a meal call.
  ///
  /// When [cancelledAtMs] is provided (> 0), only meal calls whose `sentAtMs`
  /// is at or before [cancelledAtMs] are retracted so an out-of-order stale
  /// cancel cannot clear a newer call.
  bool retractClassroomMealCall({
    String? docId,
    int? cancelledAtMs,
    bool isLegacy = false,
  }) {
    final effectiveDocId = (docId != null && docId.trim().isNotEmpty)
        ? docId.trim()
        : '${_schoolId.trim().toLowerCase()}_${_grade}_$_classNo';
    final hasCutoff = cancelledAtMs != null && cancelledAtMs > 0;

    bool matches(BodockClassroomAlert alert) {
      if (alert.type != 'meal_call') return false;
      final scopeMatch = isLegacy
          ? alert.id.startsWith('legacy_meal_')
          : alert.docId == effectiveDocId;
      if (!scopeMatch) return false;
      if (hasCutoff && alert.sentAtMs > cancelledAtMs) return false;
      return true;
    }

    var changed = false;
    final active = _activeClassroomAlert;
    if (active != null && matches(active)) {
      _dismissedClassroomAlertIds.add(active.id);
      _seenClassroomAlertIds.add(active.id);
      _activeClassroomAlert = null;
      changed = true;
    }

    final beforeLen = _classroomAlertHistory.length;
    _classroomAlertHistory.removeWhere((alert) {
      if (matches(alert)) {
        _dismissedClassroomAlertIds.add(alert.id);
        _seenClassroomAlertIds.add(alert.id);
        return true;
      }
      return false;
    });
    if (_classroomAlertHistory.length != beforeLen) {
      changed = true;
    }

    if (changed) {
      _safeNotifyListeners();
    }
    return changed;
  }

  /// Ingests an `/eat_calls/{school}_{grade}_{classNo}` payload directly into
  /// the active classroom alert queue (used by polling, SSE, and round-trip tests).
  ///
  /// When [payload] signals a cancellation/recall (`called == false` or
  /// `cancelled == true`), any matching active banner and history entries are
  /// retracted in real time.
  bool ingestClassroomEatCall(
    Map<String, dynamic> payload, {
    int? nowMs,
    String? docId,
  }) {
    if (payload['called'] == false || payload['cancelled'] == true) {
      final cancelledAtMs = _parseIntValue(
        payload['cancelledAt'] ?? payload['updatedAt'],
      );
      retractClassroomMealCall(
        docId: docId,
        cancelledAtMs: cancelledAtMs > 0 ? cancelledAtMs : null,
      );
      return false;
    }
    final alert = parseClassroomEatCall(
      payload,
      nowMs: nowMs,
      docId: docId,
    );
    if (alert == null) return false;
    _enqueueClassroomAlert(alert);
    return true;
  }

  Future<void> respondToClassroomAlert(
    BodockClassroomAlert alert, {
    required String response,
    String? responseText,
  }) async {
    final targetDocId = alert.docId.isNotEmpty
        ? alert.docId
        : '${_schoolId.trim().toLowerCase()}_${_grade}_$_classNo';
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final client = _classroomAlertHttpClientOverride;
    Future<http.Response> patchJson(Uri uri, Map<String, Object?> payload) {
      final body = jsonEncode(payload);
      const headers = {'Content-Type': 'application/json'};
      return _runWithEphemeralHttpClient(
        client,
        const Duration(seconds: 6),
        (c) => c.patch(uri, headers: headers, body: body),
      );
    }


    Future<http.Response> withAuthRetry(
      Future<http.Response> Function(String? token) send,
    ) async {
      var resp = await send(_classroomAuthIdToken);
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
        if (refreshed != null && refreshed.isNotEmpty) {
          resp = await send(refreshed);
        }
      }
      return resp;
    }

    try {
      if (alert.type == 'meal_call') {
        await withAuthRetry((token) {
          final eatCallUri = buildBodockRtdbUri(
            _rtdbBaseUrl,
            'eat_calls/${Uri.encodeComponent(targetDocId)}.json',
            idToken: token,
          );
          return patchJson(
            eatCallUri,
            {
              'called': false,
              'response': response,
              'acknowledged': true,
              'acknowledgedAt': nowMs,
            },
          );
        });
      } else {
        if (alert.id.startsWith('msg_')) {
          try {
            await withAuthRetry((token) {
              final eatCallUri = buildBodockRtdbUri(
                _rtdbBaseUrl,
                'eat_calls/${Uri.encodeComponent(targetDocId)}.json',
                idToken: token,
              );
              return patchJson(eatCallUri, {'acknowledged': true});
            });
          } catch (e) {
            // Isolate eat_calls auth/network errors so message_responses Ack still writes.
            debugPrint(
              '[BodockModuleManager] eat_calls ack failed: ${BodockErrorSanitizer.sanitize(e)}',
            );
          }
        }
        final msgRespRelativePath = BodockMessageAck.responsePathForMessageId(
          alert.messageId ?? alert.id,
        );
        final classLabel = BodockMessageAck.sanitizeResponseKey(
          '$_grade-$_classNo',
        );
        final normalizedSchool = _schoolId.trim().toLowerCase();
        final ackEntry = <String, dynamic>{
          'response': response,
          'responseText': responseText ?? '',
          'respondedAt': nowMs,
          'classLabel': classLabel,
          'schoolCode': normalizedSchool,
          'responderName': '$_grade학년 $_classNo반',
        };
        await withAuthRetry((token) {
          final msgRespUri = buildBodockRtdbUri(
            _rtdbBaseUrl,
            msgRespRelativePath,
            idToken: token,
          );
          return patchJson(
            msgRespUri,
            <String, dynamic>{
              ...ackEntry,
              'byClass/$classLabel': ackEntry,
            },
          );
        });
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }

    _dismissedClassroomAlertIds.add(alert.id);
    if (_activeClassroomAlert?.id == alert.id) {
      _activeClassroomAlert = null;
    }
    _safeNotifyListeners();
  }

  Future<void> _pollClassroomAlerts() async {
    if (_disposed || _userRole != 'class' || _schoolId.trim().isEmpty) return;
    final cleanSchoolId = _schoolId.trim().toLowerCase();
    final sid = Uri.encodeComponent(cleanSchoolId);
    final docId = '${cleanSchoolId}_${_grade}_$_classNo';
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    const staleWindowMs = 2 * 60 * 60 * 1000;

    // Periodic classroom presence check-in (every 60s)
    final checkInPath = 'eat_calls/${Uri.encodeComponent(docId)}.json';
    if (!_rtdbUnauthorizedPaths.contains(checkInPath) &&
        (_lastClassroomCheckInAt == null ||
            now.difference(_lastClassroomCheckInAt!).inSeconds >= 60)) {
      _lastClassroomCheckInAt = now;
      final checkInUri = buildBodockRtdbUri(
        _rtdbBaseUrl,
        checkInPath,
        idToken: _classroomAuthIdToken,
      );
      final checkInBody = jsonEncode({
        'schoolCode': cleanSchoolId,
        'schoolName': _schoolName,
        'grade': _grade,
        'classNum': _classNo,
        'isOnline': true,
        'lastActive': nowMs,
      });
      final checkInClient = _classroomAlertHttpClientOverride;
      unawaited(
        _runWithEphemeralHttpClient(
          checkInClient,
          const Duration(seconds: 5),
          (c) => c.patch(
            checkInUri,
            headers: const {'Content-Type': 'application/json'},
            body: checkInBody,
          ),
        )
            .then((resp) {
              if (resp.statusCode == 401 || resp.statusCode == 403) {
                _rtdbUnauthorizedPaths.add(checkInPath);
                if (!_rtdbAuthErrorLogged) {
                  _rtdbAuthErrorLogged = true;
                  debugPrint(
                    '[BodockModuleManager] RTDB PATCH $checkInPath returned ${resp.statusCode}; suppressing unauthorized polls.',
                  );
                }
              }
              return resp;
            })
            .catchError((_) => http.Response('', 500)),
      );
    }

    Future<dynamic> fetchRtdbJson(String relPath) async {
      if (_rtdbUnauthorizedPaths.contains(relPath)) return null;
      try {
        final pollClient = _classroomAlertHttpClientOverride;
        Future<http.Response> doGet(String? token) {
          final uri = buildBodockRtdbUri(_rtdbBaseUrl, relPath, idToken: token);
          return _runWithEphemeralHttpClient(
            pollClient,
            const Duration(seconds: 5),
            (c) => c.get(uri),
          );
        }

        var resp = await doGet(_classroomAuthIdToken);
        if (resp.statusCode == 401 || resp.statusCode == 403) {
          final refreshed = await ensureClassroomAuthIdToken(forceRefresh: true);
          if (refreshed != null && refreshed.isNotEmpty) {
            resp = await doGet(refreshed);
          }
        }
        if (resp.statusCode == 401 || resp.statusCode == 403) {
          _rtdbUnauthorizedPaths.add(relPath);
          if (!_rtdbAuthErrorLogged) {
            _rtdbAuthErrorLogged = true;
            debugPrint(
              '[BodockModuleManager] RTDB GET $relPath returned ${resp.statusCode}; suppressing unauthorized polls.',
            );
          }
          return null;
        }
        if (resp.statusCode == 200 &&
            resp.body.isNotEmpty &&
            resp.body != 'null') {
          return jsonDecode(resp.body);
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
      return null;
    }

    final pollPaths = [
      checkInPath,
      'meal_calls/$sid/latest.json',
      'messages/$sid/$_grade-$_classNo/latest.json',
      'messages/$sid/ALL/latest.json',
    ];
    final results = await Future.wait([
      for (final p in pollPaths) fetchRtdbJson(p),
    ]);

    if (_disposed) return;
    if (pollPaths.every(_rtdbUnauthorizedPaths.contains)) {
      stopClassroomAlertPolling();
      return;
    }

    // 1. Primary classroom node: /eat_calls/$docId.json
    final primary = results[0];
    if (primary is Map<String, dynamic>) {
      ingestClassroomEatCall(primary, nowMs: nowMs, docId: docId);

      final msgBody = primary['message']?.toString().trim() ?? '';
      if (msgBody.isNotEmpty && primary['acknowledged'] != true) {
        final rawSent = _parseIntValue(
          primary['messageSentAt'] ??
              primary['sentAt'] ??
              primary['timestamp'],
        );
        final sentAtMs = rawSent > 0 ? rawSent : nowMs;
        if (nowMs - sentAtMs <= staleWindowMs) {
          final msgId = primary['messageId']?.toString();
          final alertId = (msgId != null && msgId.isNotEmpty)
              ? 'msg_$msgId'
              : 'msg_${docId}_$sentAtMs';
          _enqueueClassroomAlert(
            BodockClassroomAlert(
              id: alertId,
              type: 'message',
              title: (primary['messageTitle']?.toString().trim().isNotEmpty ??
                      false)
                  ? primary['messageTitle'].toString().trim()
                  : '선생님 메시지',
              body: msgBody,
              from: primary['messageFrom']?.toString() ?? '교무실',
              sentAtMs: sentAtMs,
              urgent: primary['urgent'] == true,
              docId: docId,
              messageId: msgId,
            ),
          );
        }
      }
    }

    // 2. Legacy /meal_calls/$schoolId/latest.json
    final legacyMeal = results[1];
    if (legacyMeal is Map<String, dynamic>) {
      final targetGrade = _parseIntValue(legacyMeal['grade']);
      final targetClass =
          _parseIntValue(legacyMeal['classNum'] ?? legacyMeal['classNo']);
      final matchesClass = (targetGrade == 0 && targetClass == 0) ||
          (targetGrade == _grade &&
              (targetClass == 0 || targetClass == _classNo));
      if (matchesClass) {
        if (legacyMeal['called'] == false || legacyMeal['cancelled'] == true) {
          final cancelledAtMs = _parseIntValue(
            legacyMeal['cancelledAt'] ?? legacyMeal['updatedAt'],
          );
          retractClassroomMealCall(
            docId: docId,
            cancelledAtMs: cancelledAtMs > 0 ? cancelledAtMs : null,
            isLegacy: true,
          );
        } else {
          final sentAtMs = _parseIntValue(
            legacyMeal['sentAt'] ??
                legacyMeal['timestamp'] ??
                legacyMeal['lastCalledAt'],
          );
          if (sentAtMs > 0 && nowMs - sentAtMs <= staleWindowMs) {
            final legacyBody = (legacyMeal['mealMessage'] ??
                    legacyMeal['body'] ??
                    legacyMeal['message'])
                ?.toString()
                .trim();
            _enqueueClassroomAlert(
              BodockClassroomAlert(
                id: 'legacy_meal_${cleanSchoolId}_$sentAtMs',
                type: 'meal_call',
                title: legacyMeal['title']?.toString() ?? '급식 호출',
                body: (legacyBody != null && legacyBody.isNotEmpty)
                    ? legacyBody
                    : '$_grade학년 $_classNo반 급식실로 이동해 주세요.',
                from: (legacyMeal['calledBy'] ?? legacyMeal['from'])
                        ?.toString() ??
                    '급식실',
                sentAtMs: sentAtMs,
                urgent: true,
                docId: docId,
              ),
            );
          }
        }
      }
    }

    // 3. Legacy /messages/$schoolId/$grade-$classNo/latest.json & ALL/latest.json
    for (var i = 2; i <= 3; i++) {
      final legacyMsg = results[i];
      if (legacyMsg is! Map<String, dynamic>) {
        if (_seenLatestMessageSlots.remove(i)) {
          retractClassroomMessages();
        }
        continue;
      }
      _seenLatestMessageSlots.add(i);
      final alert = parseClassroomLatestMessage(
        legacyMsg,
        nowMs: nowMs,
        slotIndex: i,
        docId: docId,
      );
      if (alert != null) {
        _enqueueClassroomAlert(alert);
      }
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Wave 3A-1 C: Teacher Personal Timetable
  // ───────────────────────────────────────────────────────────────────────────

  static String _normalizeTeacherName(
    String raw, {
    bool preserveWildcard = false,
  }) {
    var s = raw
        .replaceAll('\u0000', '')
        .replaceAll('선생님', '')
        .replaceAll(RegExp(r'\s+'), '')
        .trim();
    if (!preserveWildcard) {
      s = s.replaceAll('*', '');
    }
    return s;
  }

  /// Converts a teacher name into its Comcigan `(length - 1)` anonymous matching key.
  /// - `"김철수"` (3자) -> `"김철"` (2자)
  /// - `"홍길동"` (3자) -> `"홍길"` (2자)
  /// - `"남궁민수"` (4자) -> `"남궁민"` (3자)
  /// - `"이산"` (2자) -> `"이"` (1자)
  /// - `"김*"` -> `"김"`, `"김철*"` -> `"김철"`
  static String toAnonymousTeacherKey(String raw) {
    final withWildcard = _normalizeTeacherName(raw, preserveWildcard: true);
    if (withWildcard.isEmpty) return '';
    if (withWildcard.contains('*')) {
      return withWildcard.replaceAll('*', '').trim();
    }
    final runes = withWildcard.runes.toList();
    if (runes.length <= 1) return withWildcard;
    return String.fromCharCodes(runes.sublist(0, runes.length - 1));
  }

  /// Hardened `(length - 1)` anonymous teacher name matcher supporting wildcards (`"김*"`, `"김철*"`).
  static bool matchesAnonymousTeacherName(String candidate, String target) {
    final candRaw = _normalizeTeacherName(candidate, preserveWildcard: true);
    final targetRaw = _normalizeTeacherName(target, preserveWildcard: true);
    if (candRaw.isEmpty || targetRaw.isEmpty) return false;

    final candHasWildcard = candRaw.contains('*');
    final targetHasWildcard = targetRaw.contains('*');
    final candClean = candRaw.replaceAll('*', '');
    final targetClean = targetRaw.replaceAll('*', '');
    if (candClean.isEmpty || targetClean.isEmpty) return false;

    if (candClean == targetClean) return true;

    if (targetHasWildcard && candClean.startsWith(targetClean)) return true;
    if (candHasWildcard && targetClean.startsWith(candClean)) return true;

    final candLen = candClean.runes.length;
    final targetLen = targetClean.runes.length;
    if (!candHasWildcard && !targetHasWildcard && candLen == targetLen) {
      return false;
    }

    final candKey = toAnonymousTeacherKey(candRaw);
    final targetKey = toAnonymousTeacherKey(targetRaw);
    if (candClean == targetKey) return true;
    if (targetClean == candKey) return true;

    return false;
  }

  static bool _matchesTeacherName(String candidate, String target) =>
      matchesAnonymousTeacherName(candidate, target);

  /// Scans the Comcigan school timetable across grades & classes for [teacherQuery]
  /// and returns normalized periods for [weekday] plus [availableTeachers].
  Future<Map<String, dynamic>> fetchTeacherPersonalTimetable({
    String? teacherQuery,
    int? weekday,
  }) async {
    final now = DateTime.now();
    final rawWeekday = weekday ?? now.weekday;
    final isWeekend =
        rawWeekday == DateTime.saturday || rawWeekday == DateTime.sunday;
    final targetWeekday = isWeekend ? 1 : rawWeekday.clamp(1, 5);
    final query = (teacherQuery ?? _teacherName).trim();

    final base = await fetchTeacherTimetable(
      teacherNameOverride: query,
      offset: 0,
    );

    final rawWeekly = base['weekly'] is Map
        ? Map<String, dynamic>.from(base['weekly'] as Map)
        : const <String, dynamic>{};

    final days = List<List<Map<String, dynamic>>>.generate(5, (dIdx) {
      final key = '${dIdx + 1}';
      final rawList = rawWeekly[key];
      if (rawList is! List) return <Map<String, dynamic>>[];
      return rawList.whereType<Map>().map((item) {
        // BDK-R57B-06: worker-provided teacher timetable items are JSON;
        // grade/period may arrive as numeric strings.
        final g = _parseNullableIntValue(item['grade']) ?? 0;
        final c = _parseNullableIntValue(item['classNum'] ?? item['classNo']) ?? 0;
        final rawTeacher = item['teacher']?.toString() ?? '';
        final cleanTeacher = _normalizeTeacherName(rawTeacher);
        return <String, dynamic>{
          'period': _parseNullableIntValue(item['period']) ?? 0,
          'subject': item['subject']?.toString() ?? '',
          'grade': g,
          'classNum': c,
          'classLabel': item['classLabel']?.toString() ?? '$g-$c반',
          'teacher': cleanTeacher,
          'rawTeacher': rawTeacher,
          if (item['classroom'] != null) 'classroom': item['classroom'],
          'isChanged': item['isChanged'] == true,
        };
      }).toList()
        ..sort((a, b) =>
            ((a['period'] as num?)?.toInt() ?? 0)
                .compareTo((b['period'] as num?)?.toInt() ?? 0));
    });

    final availableTeachers = (base['allTeachers'] is List)
        ? ((base['allTeachers'] as List)
            .map((e) => _normalizeTeacherName(e.toString()))
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList()
          ..sort())
        : <String>[];

    return {
      'ok': true,
      'teacherQuery': query,
      'anonymousMatchKey': toAnonymousTeacherKey(query),
      'weekday': targetWeekday,
      'isWeekend': isWeekend,
      'schoolName': _schoolName,
      'comciganCode': _comciganCode,
      'periods': days[targetWeekday - 1],
      'days': days,
      'availableTeachers': availableTeachers,
      'origin': base['origin'] ?? 'comcigan',
      if (base['fallback'] == true) 'fallback': true,
      if (base['degraded'] == true) 'degraded': true,
      if (base['source'] != null) 'source': base['source'],
      if (base['warning'] != null) 'warning': base['warning'],
    };
  }

  Future<Map<String, dynamic>> fetchTeacherTimetable({
    String? teacherNameOverride,
    int offset = 0,
  }) async {
    final targetTeacher = (teacherNameOverride ?? _teacherName).trim();
    final anonymousMatchKey = toAnonymousTeacherKey(targetTeacher);
    final emptyWeekly = <String, List<Map<String, dynamic>>>{
      '1': [],
      '2': [],
      '3': [],
      '4': [],
      '5': [],
    };
    try {
      var code = _comciganCode;
      if (code == 0 && _schoolName.isNotEmpty) {
        code = await _searchComciganSchoolCode(_schoolName);
        if (code > 0) {
          _comciganCode = code;
          await _persistProfile();
        }
      }

      Map<String, dynamic>? rawComcigan;
      if (code > 0 && !kIsWeb) {
        try {
          rawComcigan = await _comciganClient.fetchTimetableRaw(
            code,
            weekOffset: offset,
          );
        } on Object catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }

      if (rawComcigan == null && code > 0) {
        // BDK-R40-04b: Try dedicated /api/comcigan/by-teacher worker endpoint first.
        try {
          final byTeacherUri = Uri.parse(
            '$_comciganBaseUrl/api/comcigan/by-teacher'
            '?code=$code'
            '&teacher=${Uri.encodeQueryComponent(targetTeacher)}'
            '&offset=$offset',
          );
          final resp = await _comciganHttpGet(byTeacherUri);
          if (isComciganJsonResponse(resp)) {
            final decoded = jsonDecode(resp.body);
            if (decoded is Map<String, dynamic> &&
                decoded['ok'] == true &&
                decoded['fallback'] != true) {
              final ttMap = decoded['timetable'];
              if (ttMap is Map) {
                const dayNames = ['월', '화', '수', '목', '금'];
                final weekly = <String, List<Map<String, dynamic>>>{};
                var totalCount = 0;
                for (var d = 0; d < 5; d++) {
                  final rawDay = ttMap[dayNames[d]];
                  final list = <Map<String, dynamic>>[];
                  if (rawDay is List) {
                    for (final item in rawDay) {
                      if (item is Map) {
                        list.add(Map<String, dynamic>.from(item));
                      }
                    }
                  }
                  weekly['${d + 1}'] = list;
                  totalCount += list.length;
                }
                if (totalCount > 0) {
                  final result = <String, dynamic>{
                    'ok': true,
                    'fallback': false,
                    'degraded': false,
                    'source': decoded['source'] ?? 'comcigan-v2-teacher',
                    'teacher': targetTeacher,
                    'anonymousMatchKey':
                        decoded['anonymousMatchKey'] ?? anonymousMatchKey,
                    'comciganCode': code,
                    'offset': offset,
                    'weekly': weekly,
                  };
                  _cachedTeacherTimetable = result;
                  return result;
                }
              }
            }
          }
        } on Object catch (err) {
          debugPrint('[BodockModuleManager] by-teacher fallback skipped: $err');
        }
        try {
          final uri = Uri.parse(
            '$_comciganBaseUrl/api/comcigan/lookup?code=$code&offset=$offset',
          );
          final resp = await _comciganHttpGet(uri);
          if (isComciganJsonResponse(resp)) {
            final decoded = jsonDecode(resp.body);
            if (decoded is Map<String, dynamic> && decoded['fallback'] != true) {
              final workerData = decoded['data'];
              if (workerData is Map && workerData['rawJson'] is Map) {
                rawComcigan = _DirectComciganClient._normalizeComciganMap(
                  Map<String, dynamic>.from(workerData['rawJson'] as Map),
                );
              } else if (decoded.containsKey('자료147') ||
                  decoded.containsKey('자료481') ||
                  decoded.containsKey('자료446')) {
                rawComcigan = _DirectComciganClient._normalizeComciganMap(decoded);
              }
            }
          }
        } on Object catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }

      if (rawComcigan == null) {
        if (_cachedTeacherTimetable != null) {
          return buildComciganFallbackPayload(
            warning: 'Comcigan unavailable; returning cached teacher timetable.',
            cachedFallback: _cachedTeacherTimetable,
            extra: {
              'teacher': targetTeacher,
              'anonymousMatchKey': anonymousMatchKey,
            },
          );
        }
        return buildComciganFallbackPayload(
          warning: 'Comcigan unavailable; returning empty teacher timetable fallback.',
          extra: {
            'teacher': targetTeacher,
            'anonymousMatchKey': anonymousMatchKey,
            'todayPeriods': const <Map<String, dynamic>>[],
            'weekly': emptyWeekly,
            'allTeachers': const <String>[],
            'showingHomeroomFallback': false,
            'schoolName': _schoolName,
            'offset': offset,
            'origin': 'fallback',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          },
        );
      }

    final weekly = <String, List<Map<String, dynamic>>>{
      '1': [],
      '2': [],
      '3': [],
      '4': [],
      '5': [],
    };
    final allTeachersSet = <String>{};
    var showingHomeroomFallback = false;

    if (rawComcigan['fallback'] != true && rawComcigan.isNotEmpty) {
      final rawTeacherList =
          (rawComcigan['자료446'] ?? rawComcigan['자료131']) as List<dynamic>? ??
              const [];
      for (final item in rawTeacherList) {
        final cleaned = item.toString().replaceAll('*', '').trim();
        if (cleaned.isNotEmpty && cleaned != '0') {
          allTeachersSet.add(cleaned);
        }
      }

      // Determine grade/class counts
      final classCountsByGrade = <int, int>{};
      final rawClassCounts = rawComcigan['학급수'];
      if (rawClassCounts is List) {
        for (var g = 1; g < rawClassCounts.length; g++) {
          final count = _parseIntValue(rawClassCounts[g]);
          if (count > 0) classCountsByGrade[g] = count;
        }
      }
      if (classCountsByGrade.isEmpty) {
        final grid = rawComcigan['자료147'] ?? rawComcigan['자료481'];
        if (grid is List) {
          for (var g = 1; g < grid.length; g++) {
            final gRow = grid[g];
            if (gRow is List && gRow.length > 1) {
              classCountsByGrade[g] = gRow.length - 1;
            }
          }
        }
      }

      if (targetTeacher.isNotEmpty) {
        for (final entry in classCountsByGrade.entries) {
          final g = entry.key;
          final maxClass = entry.value;
          for (var c = 1; c <= maxClass; c++) {
            final days = _comciganClient.parseWeeklyDays(
              rawComcigan,
              grade: g,
              classNo: c,
            );
            for (var d = 0; d < 5; d++) {
              for (final lesson in days[d]) {
                final t = lesson['teacher']?.toString() ?? '';
                if (_matchesTeacherName(t, targetTeacher)) {
                  weekly['${d + 1}']!.add({
                    ...lesson,
                    'grade': g,
                    'classNo': c,
                    'classLabel': '$g-$c',
                  });
                }
              }
            }
          }
        }
      }

      for (final key in weekly.keys) {
        weekly[key]!.sort(
          (a, b) =>
              ((a['period'] as num?)?.toInt() ?? 0)
                  .compareTo((b['period'] as num?)?.toInt() ?? 0),
        );
      }

      final hasAnyMatch = weekly.values.any((list) => list.isNotEmpty);
      if (!hasAnyMatch) {
        showingHomeroomFallback = true;
        final homeroomDays = _comciganClient.parseWeeklyDays(
          rawComcigan,
          grade: _grade,
          classNo: _classNo,
        );
        for (var d = 0; d < 5; d++) {
          weekly['${d + 1}'] = homeroomDays[d]
              .map(
                (lesson) => <String, dynamic>{
                  ...lesson,
                  'grade': _grade,
                  'classNo': _classNo,
                  'classLabel': '$_grade-$_classNo',
                },
              )
              .toList();
        }
      }
    } else {
      showingHomeroomFallback = true;
      final fallbackTt = await fetchTimetable(
        grade: _grade,
        classNo: _classNo,
        offset: offset,
      );
      final rawDays = fallbackTt['days'];
      if (rawDays is List && rawDays.length == 5) {
        for (var d = 0; d < 5; d++) {
          final dayList = rawDays[d];
          if (dayList is List) {
            weekly['${d + 1}'] = dayList
                .whereType<Map>()
                .map(
                  (e) => <String, dynamic>{
                    ...e.map((k, v) => MapEntry(k.toString(), v)),
                    'grade': _grade,
                    'classNo': _classNo,
                    'classLabel': '$_grade-$_classNo',
                  },
                )
                .toList();
          }
        }
      }
    }

    final now = DateTime.now();
    final isWeekend =
        now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
    final todayKey = isWeekend ? '1' : '${now.weekday}';
    var todayPeriods = weekly[todayKey] ?? const <Map<String, dynamic>>[];
    if (todayPeriods.isEmpty) {
      for (var d = 1; d <= 5; d++) {
        if ((weekly['$d'] ?? const []).isNotEmpty) {
          todayPeriods = weekly['$d']!;
          break;
        }
      }
    }

    final allTeachers = allTeachersSet.toList()..sort();
    final result = <String, dynamic>{
      'ok': true,
      'teacher': targetTeacher,
      'todayPeriods': todayPeriods,
      'weekly': weekly,
      'allTeachers': allTeachers,
      'showingHomeroomFallback': showingHomeroomFallback,
      'schoolName': _schoolName,
      'offset': offset,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };

    if (offset == 0) {
      _cachedTeacherTimetable = result;
      _safeNotifyListeners();
    }
    return result;
    } on Object catch (e) {
      if (_cachedTeacherTimetable != null) {
        return buildComciganFallbackPayload(
          warning: 'Teacher timetable error ($e); returning cached timetable.',
          cachedFallback: _cachedTeacherTimetable,
          extra: {
            'teacher': targetTeacher,
            'anonymousMatchKey': anonymousMatchKey,
          },
        );
      }
      return buildComciganFallbackPayload(
        warning: 'Teacher timetable error: $e',
        extra: {
          'teacher': targetTeacher,
          'anonymousMatchKey': anonymousMatchKey,
          'todayPeriods': const <Map<String, dynamic>>[],
          'weekly': emptyWeekly,
          'allTeachers': const <String>[],
          'showingHomeroomFallback': false,
          'schoolName': _schoolName,
          'offset': offset,
          'origin': 'fallback',
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        },
      );
    }
  }

  static bool _isPathWithin(String parentDir, String childPath) {
    final normParent = _normalizePathSegments(parentDir);
    final normChild = _normalizePathSegments(childPath);
    if (normChild.length < normParent.length) return false;
    for (var i = 0; i < normParent.length; i++) {
      if (normChild[i] != normParent[i]) return false;
    }
    return true;
  }

  static List<String> _normalizePathSegments(String rawPath) {
    final unified = rawPath.replaceAll('\\', '/');
    final parts = unified.split('/');
    final stack = <String>[];
    for (final part in parts) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (stack.isNotEmpty) stack.removeLast();
      } else {
        stack.add(part);
      }
    }
    return stack;
  }

  bool _installedPersistDirty = false;
  bool get hasPendingInstalledPersist => _installedPersistDirty;

  @visibleForTesting
  Future<bool> Function(String key, String encoded)? persistInstalledOverride;

  @visibleForTesting
  Future<bool> Function(String key, List<String> ids)? persistUninstalledOverride;

  @visibleForTesting
  bool? forceWebInstallPathForTest;

  @visibleForTesting
  Future<String?> Function(String moduleId)? webLoadModulePackageOverride;

  @visibleForTesting
  Future<bool> Function(String moduleId, String payload)? webSaveModulePackageOverride;

  @visibleForTesting
  Future<bool> Function(String moduleId)? webDeleteModulePackageOverride;

  @visibleForTesting
  Future<void> Function(
    String moduleId,
    Directory stagingDir,
    Directory modDir,
    Directory? backupDir,
  )? beforeStagingSwapForTest;

  @visibleForTesting
  Future<void> Function(
    String moduleId,
    Directory modDir,
    Directory? backupDir,
  )? beforeDiskRollbackRestoreForTest;

  @visibleForTesting
  Future<void> Function(
    String moduleId,
    Directory modDir,
    Directory discardDir,
  )? beforeDiskRollbackRemoveCandidateForTest;

  @visibleForTesting
  Future<bool> Function(String key, String? encoded)?
      persistRecoveryJournalOverride;

  @visibleForTesting
  void Function()? onStateCommitQueuedForTest;

  @visibleForTesting
  Future<bool> Function(String moduleId, bool hadPriorRecord)?
      abRollbackOverrideForTest;

  /// Flushes any previously failed/deferred installed-module persistence turn.
  Future<void> flushPendingInstalledPersist() {
    if (_disposed || !_installedPersistDirty) return Future<void>.value();
    return _persistInstalled();
  }

  Future<void> _persistInstalled({bool strict = false}) {
    if (_disposed) return Future<void>.value();
    final prev = _persistInstalledChain ?? Future<void>.value();
    late final Future<void> current;
    current = prev.catchError((_) {}).then((_) async {
      if (_disposed) return;
      final encoded =
          BodockModuleManifest.encodeList(_installed.values.toList());
      final override = persistInstalledOverride;
      if (override != null) {
        try {
          final ok = await override(_installedPrefKey, encoded);
          if (!ok) {
            _installedPersistDirty = true;
            debugPrint(
              '[BodockModuleManager] _persistInstalled override returned false',
            );
            if (strict) {
              throw StateError('Failed to persist installed modules');
            }
          } else {
            _installedPersistDirty = false;
          }
        } catch (e) {
          _installedPersistDirty = true;
          debugPrint('[BodockModuleManager] _persistInstalled override threw: $e');
          rethrow;
        }
        return;
      }
      final prefs = await BodockSafePrefsGuard.safeGetInstance();
      if (_disposed) return;
      if (prefs == null) {
        _installedPersistDirty = true;
        debugPrint('[BodockModuleManager] _persistInstalled skipped: prefs unavailable');
        if (strict) {
          throw StateError(
            'Preferences storage unavailable while persisting installed modules',
          );
        }
        return;
      }
      // Encode inside the serialized turn so the newest _installed snapshot wins.
      try {
        final ok = await prefs.setString(_installedPrefKey, encoded);
        if (!ok) {
          _installedPersistDirty = true;
          debugPrint('[BodockModuleManager] _persistInstalled returned false');
          if (strict) {
            throw StateError('Preferences storage rejected installed modules write');
          }
        } else {
          _installedPersistDirty = false;
        }
      } catch (e) {
        _installedPersistDirty = true;
        debugPrint('[BodockModuleManager] _persistInstalled threw: $e');
        rethrow;
      }
    }).whenComplete(() {
      if (identical(_persistInstalledChain, current)) {
        _persistInstalledChain = null;
      }
    });
    _persistInstalledChain = current;
    return current;
  }
}

/// Outcome status of [BodockModuleManager.installModuleWithResult].
enum BodockModuleInstallStatus {
  installed,
  skippedInUse,
}

/// Result returned by [BodockModuleManager.installModuleWithResult].
class BodockModuleInstallResult {
  const BodockModuleInstallResult({
    required this.manifest,
    required this.status,
  });

  final BodockModuleManifest manifest;
  final BodockModuleInstallStatus status;

  bool get wasInstalled => status == BodockModuleInstallStatus.installed;
  bool get wasSkippedInUse => status == BodockModuleInstallStatus.skippedInUse;
}

class _ParsedSemver {
  const _ParsedSemver(this.core, this.preRelease, this.buildNumber);

  final List<int> core;
  final String? preRelease;
  final int? buildNumber;
}

class _DriveAuthExpiredException implements Exception {
  const _DriveAuthExpiredException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Direct Comcigan (`http://comci.net:4082/st` / `http://xn--s39aj90b0nb2xw6xh.kr`)
/// scraper ported from Boardest's `ComciganService`.
/// Supports dynamic `_route` / `_searchPrefix` / `_scPrefix` extraction,
/// 2026 `hour-obfuscated-v2` JS deobfuscation, `X-Hour-Token` + `Cookie` session headers,
/// and pure-Dart AES-256-CBC decryption of `enc5:` / `enc1:` payloads.
class _DirectComciganClient {
  static const String _defaultUrl = 'http://xn--s39aj90b0nb2xw6xh.kr';

  /// Cleans broken UTF-8/CP949 replacement characters, NUL bytes, and control noise
  /// from Comcigan text fields.
  static String _fixMojibake(String s) {
    return BodockCp949Decoder.repairMojibake(s);
  }

  /// Parses Comcigan `일과시간` entries (e.g. `["1(08:40)", "2(09:40)", ...]`)
  /// into a normalized `periodStartTimes` map (`{"1": "08:40", "2": "09:40"}`).
  static Map<String, String> parsePeriodStartTimes(
    Map<String, dynamic> rawInput,
  ) {
    final data = _normalizeComciganMap(rawInput);
    final rawTimes = data['일과시간'];
    if (rawTimes is! List) return const {};

    final result = <String, String>{};
    final labeledRe = RegExp(r'(\d+)\s*\(\s*(\d{1,2}):(\d{2})\s*\)');
    final plainTimeRe = RegExp(r'(\d{1,2}):(\d{2})');

    for (var i = 0; i < rawTimes.length; i++) {
      final entry = _fixMojibake(rawTimes[i]?.toString() ?? '');
      if (entry.isEmpty) continue;
      final labeled = labeledRe.firstMatch(entry);
      if (labeled != null) {
        final period = labeled.group(1)!;
        final hh = labeled.group(2)!.padLeft(2, '0');
        final mm = labeled.group(3)!;
        result[period] = '$hh:$mm';
        continue;
      }
      final plain = plainTimeRe.firstMatch(entry);
      if (plain != null) {
        final hh = plain.group(1)!.padLeft(2, '0');
        final mm = plain.group(2)!;
        result['${i + 1}'] = '$hh:$mm';
      }
    }
    return result;
  }

  static const Duration _defaultTimeout = Duration(seconds: 7);

  http.Client? _httpClient;
  Duration _timeout = _defaultTimeout;

  void configureForTest({
    http.Client? httpClient,
    Duration? timeout,
  }) {
    _httpClient = httpClient;
    _timeout = timeout ?? _defaultTimeout;
    _baseUrl = null;
    _hourToken = null;
    _sessionCookie = null;
  }

  Future<http.Response> _httpGet(
    Uri uri, {
    Map<String, String>? headers,
    Duration? timeout,
  }) {
    final effectiveTimeout = timeout ?? _timeout;
    return _runWithEphemeralHttpClient(
      _httpClient,
      effectiveTimeout,
      (c) => c.get(uri, headers: headers),
    );
  }

  String? _baseUrl;
  String? _hourToken;
  String? _sessionCookie;
  String _route = '941645';
  String _searchPrefix = '99604l';
  String _scPrefix = '106958_';
  String _aesKeyHex =
      '4eb6d28336f50bca3799179b2cd4ead31ec882bd32cdd12018840a2911a33db6';

  Map<String, String> _buildHeaders() {
    final headers = <String, String>{
      'Referer': '${_baseUrl ?? 'http://comci.net:4082'}/st',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      'Accept': '*/*',
    };
    if (_hourToken != null && _hourToken!.isNotEmpty) {
      headers['X-Hour-Token'] = _hourToken!;
    }
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      headers['Cookie'] = _sessionCookie!;
    }
    return headers;
  }

  /// Deobfuscates Comcigan's 2026 `hour-obfuscated-v2` and `hour-ajax-obfuscated-v1` scripts.
  static String _deobfuscateHourJs(String html) {
    final blockRe = RegExp(
      r'\/\* hour-[a-z0-9-]+ \*\/\(function\(a,k\)\{[\s\S]*?\}\)\((\[\[[\s\S]*?\]\]),\s*(\d+)\);',
    );
    var current = html;
    final decodedBlocks = <String>[];
    for (var depth = 0; depth < 4; depth++) {
      final matches = blockRe.allMatches(current).toList();
      if (matches.isEmpty) break;
      final nextLayer = StringBuffer();
      for (final m in matches) {
        try {
          final arr = jsonDecode(m.group(1)!) as List<dynamic>;
          final k = int.tryParse(m.group(2)!);
          if (k == null) continue;
          final sb = StringBuffer();
          final hexChunkRe = RegExp(r'^[0-9a-fA-F]{4}$');
          for (var i = 0; i < arr.length; i++) {
            final item = arr[i] as List<dynamic>;
            final flag = (item[0] as num).toInt();
            final s = item[1].toString();
            if (flag != 0) {
              sb.write(s);
            } else {
              for (var j = 0; j + 4 <= s.length; j += 4) {
                final chunk = s.substring(j, j + 4);
                if (!hexChunkRe.hasMatch(chunk)) continue;
                final hexVal = int.tryParse(chunk, radix: 16);
                if (hexVal == null) continue;
                final code = hexVal ^ ((k + (j ~/ 4) * 13) & 255);
                sb.writeCharCode(code);
              }
            }
          }
          final decoded = sb.toString();
          decodedBlocks.add(decoded);
          nextLayer.writeln(decoded);
        } catch (err) {
          debugPrint('[BodockModuleManager] suppressed error: $err');
        }
      }
      current = nextLayer.toString();
    }
    return decodedBlocks.join('\n');
  }

  Future<void>? _initFuture;

  Future<void> init({bool force = false}) {
    if (kIsWeb) return Future.value();
    if (!force && _baseUrl != null && _hourToken != null) {
      return Future.value();
    }
    if (!force && _initFuture != null) {
      return _initFuture!;
    }
    final future = _performInit();
    _initFuture = future;
    return future.whenComplete(() {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    });
  }

  Future<void> _performInit() async {
    try {
      var resolvedUri = Uri.parse('http://comci.net:4082/st');
      try {
        final response = await _httpGet(
          Uri.parse(_defaultUrl),
          timeout: _timeout < const Duration(seconds: 5)
              ? _timeout
              : const Duration(seconds: 5),
        );
        final html = BodockCp949Decoder.decode(response.bodyBytes, preferUtf8: true);
        final frameRegExp = RegExp(
          r"""<frame\s+[^>]*src=["']([^"']+)["']""",
          caseSensitive: false,
        );
        final match = frameRegExp.firstMatch(html);
        if (match != null) {
          resolvedUri = Uri.parse(_defaultUrl).resolve(match.group(1)!);
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }

      _baseUrl = '${resolvedUri.scheme}://${resolvedUri.host}:${resolvedUri.port}';

      final frameResponse = await _httpGet(resolvedUri);
      final setCookie = frameResponse.headers['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty) {
        _sessionCookie = setCookie.split(';').first.trim();
      }

      final frameHtml =
          BodockCp949Decoder.decode(frameResponse.bodyBytes, preferUtf8: true);

      final tokenMatch =
          RegExp(r"window\.__HourRequestToken\s*=\s*'([^']+)'")
              .firstMatch(frameHtml);
      if (tokenMatch != null) {
        _hourToken = tokenMatch.group(1)!;
      }

      final deobfuscated = _deobfuscateHourJs(frameHtml);
      final combinedJs = '$frameHtml\n$deobfuscated';

      final routeMatch =
          RegExp(r"url\s*:\s*'\.\/(\d+)\?'").firstMatch(combinedJs);
      if (routeMatch != null) {
        _route = routeMatch.group(1)!;
      } else {
        // Classic comcigan-parser school_ra(sc) extraction: url:'.(.*?)'
        final legacyRoute =
            RegExp(r"school_ra\(sc\)[\s\S]*?url\s*:\s*'\.([^']+)'")
                .firstMatch(combinedJs);
        if (legacyRoute != null) {
          final rawExtract = legacyRoute.group(1)!;
          final qIdx = rawExtract.indexOf('?');
          if (qIdx > 1) {
            _route = rawExtract.substring(1, qIdx);
          }
          if (qIdx != -1 && qIdx + 1 < rawExtract.length) {
            _searchPrefix = rawExtract.substring(qIdx + 1);
          }
        }
      }

      final searchPrefixMatch =
          RegExp(r"btoa\('(\d+l)'").firstMatch(combinedJs);
      if (searchPrefixMatch != null) {
        _searchPrefix = searchPrefixMatch.group(1)!;
      }

      final scPrefixMatch =
          RegExp(r"sc_data\('(\d+_)'").firstMatch(combinedJs);
      if (scPrefixMatch != null) {
        _scPrefix = scPrefixMatch.group(1)!;
      } else {
        final legacySc =
            RegExp(r"sc_data\('([^']+)'").firstMatch(combinedJs);
        if (legacySc != null) {
          _scPrefix = legacySc.group(1)!;
        }
      }

      final permKeyMatch = RegExp(
        r"return\s+a\[(\d+)\]\s*\+\s*a\[(\d+)\]\s*\+\s*a\[(\d+)\]\s*\+\s*a\[(\d+)\][\s\S]{0,120}?\['([0-9a-f]{16})','([0-9a-f]{16})','([0-9a-f]{16})','([0-9a-f]{16})'\]",
        caseSensitive: false,
      ).firstMatch(combinedJs);
      if (permKeyMatch != null) {
        final parts = [
          permKeyMatch.group(5)!,
          permKeyMatch.group(6)!,
          permKeyMatch.group(7)!,
          permKeyMatch.group(8)!,
        ];
        final idx0 = int.tryParse(permKeyMatch.group(1)!);
        final idx1 = int.tryParse(permKeyMatch.group(2)!);
        final idx2 = int.tryParse(permKeyMatch.group(3)!);
        final idx3 = int.tryParse(permKeyMatch.group(4)!);
        if (idx0 != null &&
            idx1 != null &&
            idx2 != null &&
            idx3 != null &&
            idx0 >= 0 &&
            idx0 < 4 &&
            idx1 >= 0 &&
            idx1 < 4 &&
            idx2 >= 0 &&
            idx2 < 4 &&
            idx3 >= 0 &&
            idx3 < 4) {
          _aesKeyHex = '${parts[idx0]}${parts[idx1]}${parts[idx2]}${parts[idx3]}';
        }
      } else {
        final keyPartsMatch = RegExp(
          r"\['([0-9a-f]{16})','([0-9a-f]{16})','([0-9a-f]{16})','([0-9a-f]{16})'\]",
          caseSensitive: false,
        ).firstMatch(combinedJs);
        if (keyPartsMatch != null) {
          _aesKeyHex =
              '${keyPartsMatch.group(3)!}${keyPartsMatch.group(2)!}${keyPartsMatch.group(4)!}${keyPartsMatch.group(1)!}';
        }
      }
    } catch (e) {
      debugPrint(
        '[BodockModuleManager] comcigan endpoint probe failed, using default base URL: ${BodockErrorSanitizer.sanitize(e)}',
      );
      _baseUrl ??= 'http://comci.net:4082';
    }
  }

  String _cleanJsonBody(String body) {
    final stripped = body.replaceAll('\x00', '').trim();
    final firstBrace = stripped.indexOf('{');
    final lastBrace = stripped.lastIndexOf('}');
    if (firstBrace != -1 && lastBrace != -1 && lastBrace > firstBrace) {
      return stripped.substring(firstBrace, lastBrace + 1);
    }
    return stripped;
  }

  String _decryptPayloadIfNeeded(String rawBody) {
    try {
      final trimmed = rawBody.trim();
      if (trimmed.startsWith('enc5:') || trimmed.startsWith('enc1:')) {
        final parts = trimmed.split(':');
        if (parts.length >= 3) {
          final ivBytes = base64.decode(parts[1]);
          final cipherBytes = base64.decode(parts[2]);
          final keyBytes = _ComciganAes256.hexToBytes(_aesKeyHex);
          if (keyBytes.length != 32) {
            return rawBody;
          }
          final decryptedBytes =
              _ComciganAes256.decryptCbc(cipherBytes, keyBytes, ivBytes);
          return utf8
              .decode(decryptedBytes, allowMalformed: true)
              .replaceAll('\x00', '')
              .trim();
        }
      }
      return _cleanJsonBody(trimmed);
    } on Object catch (e) {
      debugPrint(
        '[BodockModuleManager] payload decrypt failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return '';
    }
  }

  static Map<String, dynamic> _normalizeComciganMap(
    Map<String, dynamic> rawJson,
  ) {
    final normalized = <String, dynamic>{};
    rawJson.forEach((k, v) {
      if (k == '자료147' ||
          k == '자료146' ||
          k.contains('147') ||
          k.contains('146')) {
        normalized['자료147'] = v;
      } else if (k == '자료446' ||
          k == '자료131' ||
          k.contains('446') ||
          k.contains('131')) {
        normalized['자료446'] = v;
      } else if (k == '자료492' ||
          k == '자료133' ||
          k.contains('492') ||
          k.contains('133')) {
        normalized['자료492'] = v;
      } else if (k == '자료481' ||
          k == '자료115' ||
          k.contains('481') ||
          k.contains('115')) {
        normalized['자료481'] = v;
      } else if (k == '자료542' ||
          k == '자료140' ||
          k.contains('542') ||
          k.contains('140')) {
        normalized['자료542'] = v;
      } else if (k == '자료245' ||
          k == '자료160' ||
          k.contains('245') ||
          k.contains('160')) {
        normalized['자료245'] = v;
      } else if (k == '학급수' ||
          (!rawJson.containsKey('학급수') &&
              !normalized.containsKey('학급수') &&
              k.contains('학급수') &&
              !k.contains('가상'))) {
        normalized['학급수'] = v;
      } else if (k.contains('분리') ||
          (!normalized.containsKey('분리') &&
              (v == 100 || v == 1000) &&
              !k.contains('교사') &&
              !k.contains('학급') &&
              !k.contains('과목') &&
              !k.contains('실'))) {
        normalized['분리'] = v;
      } else if (k.contains('일과시간') ||
          (v is List && v.isNotEmpty && v.first.toString().contains('('))) {
        normalized['일과시간'] = v;
      } else if (k.contains('학교명')) {
        normalized['학교명'] = v;
      }
      normalized[k] = v;
    });
    return normalized;
  }

  /// Searches Comcigan directly for a school code matching [keyword].
  Future<int> searchSchoolCode(String keyword) async {
    if (kIsWeb) return 0;
    final cleanKeyword = keyword.trim();
    if (cleanKeyword.isEmpty) return 0;

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await init(force: attempt > 0);
        final encodedKeyword = Uri.encodeComponent(cleanKeyword);
        final queryPayload = '$_searchPrefix${encodedKeyword}_enc5';
        final b64Query =
            Uri.encodeComponent(base64.encode(utf8.encode(queryPayload)));
        final url = '${_baseUrl!}/$_route?$b64Query';

        final response = await _httpGet(
          Uri.parse(url),
          headers: _buildHeaders(),
        );
        if (response.statusCode == 200) {
          final rawText =
              BodockCp949Decoder.decode(response.bodyBytes, preferUtf8: true);
          final decrypted = _decryptPayloadIfNeeded(rawText);
          final data =
              jsonDecode(_cleanJsonBody(decrypted)) as Map<String, dynamic>;
          final rawList = data['학교검색'] as List<dynamic>? ?? const [];
          int? fallbackCode;
          for (final item in rawList) {
            if (item is List && item.length >= 4) {
              final name = item[2]?.toString().trim() ?? '';
              final code = item[3] is num
                  ? (item[3] as num).toInt()
                  : int.tryParse(item[3]?.toString() ?? '') ?? 0;
              if (code > 0) {
                if (name == cleanKeyword) return code;
                fallbackCode ??= code;
              }
            }
          }
          if (fallbackCode != null) return fallbackCode;
        }
      } catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }
    return 0;
  }

  /// Fetches and decrypts raw Comcigan timetable JSON directly from `comci.net:4082`.
  Future<Map<String, dynamic>?> fetchTimetableRaw(
    int schoolCode, {
    int weekOffset = 0,
  }) async {
    if (kIsWeb || schoolCode <= 0 || weekOffset < 0 || weekOffset > 4) {
      return null;
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await init(force: attempt > 0);
        final rWeek = weekOffset + 1;
        final payloads = [
          '$_scPrefix${schoolCode}_0_${rWeek}_enc5',
          '$_scPrefix${schoolCode}_0_$rWeek',
        ];
        for (final payload in payloads) {
          final base64Payload = base64.encode(utf8.encode(payload));
          final url = '${_baseUrl!}/$_route?$base64Payload';

          final response = await _httpGet(
            Uri.parse(url),
            headers: _buildHeaders(),
          );
          if (response.statusCode != 200) continue;

          final rawText =
              BodockCp949Decoder.decode(response.bodyBytes, preferUtf8: true);
          final decrypted = _decryptPayloadIfNeeded(rawText);
          final cleaned = _cleanJsonBody(decrypted);
          if (!cleaned.startsWith('{')) continue;

          final decodedRaw = jsonDecode(cleaned);
          if (decodedRaw is! Map<String, dynamic>) {
            debugPrint(
              '[BodockComciganClient] unexpected timetable JSON root type: ${decodedRaw.runtimeType}',
            );
            continue;
          }
          final decoded = decodedRaw;
          final normalized = _normalizeComciganMap(decoded);
          if (normalized.containsKey('자료147') ||
              normalized.containsKey('자료481') ||
              normalized.containsKey('자료446') ||
              normalized.containsKey('학교명')) {
            return normalized;
          }
        }
      } on Object catch (err) {
        debugPrint('[BodockModuleManager] suppressed error: $err');
      }
    }
    return null;
  }

  /// Zero-crash wrapper around [fetchTimetableRaw] + [parseWeeklyDays] that
  /// guarantees a strict timeout and falls back to [cachedFallback] or an empty
  /// structured payload (`fallback: true`) instead of throwing.
  Future<Map<String, dynamic>> fetchTimetableSafe(
    int schoolCode, {
    required int grade,
    required int classNo,
    int weekOffset = 0,
    Map<String, dynamic>? cachedFallback,
  }) async {
    try {
      final raw = await fetchTimetableRaw(schoolCode, weekOffset: weekOffset);
      if (raw != null) {
        final days = parseWeeklyDays(raw, grade: grade, classNo: classNo);
        if (days.any((d) => d.isNotEmpty)) {
          return <String, dynamic>{
            'ok': true,
            'fallback': false,
            'degraded': false,
            'source': 'comcigan-direct',
            'schoolCode': schoolCode,
            'grade': grade,
            'classNo': classNo,
            'days': days,
            'periods': days.firstWhere(
              (d) => d.isNotEmpty,
              orElse: () => const <Map<String, dynamic>>[],
            ),
          };
        }
      }
      return BodockModuleManager.buildComciganFallbackPayload(
        warning: '컴시간 시간표를 불러오지 못했거나 데이터가 비어 있습니다.',
        cachedFallback: cachedFallback,
        extra: {
          'schoolCode': schoolCode,
          'grade': grade,
          'classNo': classNo,
        },
      );
    } on Object catch (e) {
      return BodockModuleManager.buildComciganFallbackPayload(
        warning: '컴시간 시간표 오류: $e',
        cachedFallback: cachedFallback,
        extra: {
          'schoolCode': schoolCode,
          'grade': grade,
          'classNo': classNo,
        },
      );
    }
  }

  /// Parses normalized Comcigan raw JSON into a 5-day Mon–Fri list of period maps
  /// (`[{period, subject, teacher, classroom, isChanged}]`) for [grade] & [classNo].
  List<List<Map<String, dynamic>>> parseWeeklyDays(
    Map<String, dynamic> rawInput, {
    required int grade,
    required int classNo,
  }) {
    final data = _normalizeComciganMap(rawInput);
    // BDK-R57B-07: Comcigan raw JSON may carry numeric strings.
    final bunri = BodockModuleManager._parseNullableIntValue(data['분리']) ?? 100;
    final rawTeacherList =
        (data['자료446'] ?? data['자료131']) as List<dynamic>? ?? const [];
    final teacherList = rawTeacherList.map((t) => t.toString()).toList();
    final rawSubjectList =
        (data['자료492'] ?? data['자료133']) as List<dynamic>? ?? const [];
    final subjectList = rawSubjectList.map((s) => s.toString()).toList();

    final rawDaily = data['자료147'] ?? data['자료146'];
    final rawOriginal = data['자료481'] ?? data['자료115'];
    final rawClassrooms = data['자료245'] ?? data['자료160'];
    final hasClassroom = (data['강의실'] ?? 0) == 1;
    final teacherSchedules =
        (data['자료542'] ?? data['자료140']) as List<dynamic>?;

    // Homeroom teacher lookup for 자율/동아리
    String homeroomTeacher = '';
    final rawHomeroom = data['담임'] as List<dynamic>? ?? const [];
    if (grade - 1 >= 0 && grade - 1 < rawHomeroom.length) {
      final gradeHr = rawHomeroom[grade - 1] is List
          ? rawHomeroom[grade - 1] as List<dynamic>
          : (grade < rawHomeroom.length && rawHomeroom[grade] is List
              ? rawHomeroom[grade] as List<dynamic>
              : const []);
      if (classNo - 1 >= 0 && classNo - 1 < gradeHr.length) {
        final tIdx =
            BodockModuleManager._parseNullableIntValue(gradeHr[classNo - 1]) ?? 0;
        if (tIdx >= 0 && tIdx < teacherList.length) {
          homeroomTeacher = teacherList[tIdx].replaceAll('*', '').trim();
        }
      }
    }

    final days = List<List<Map<String, dynamic>>>.generate(5, (_) => []);

    var maxPeriod = 8;
    for (final src in [rawDaily, rawOriginal]) {
      if (src is List && grade < src.length && src[grade] is List) {
        final gradeRow = src[grade] as List;
        if (classNo < gradeRow.length && gradeRow[classNo] is List) {
          final classRow = gradeRow[classNo] as List;
          for (var w = 1; w <= 5 && w < classRow.length; w++) {
            final dayRow = classRow[w];
            if (dayRow is List && dayRow.length - 1 > maxPeriod) {
              maxPeriod = (dayRow.length - 1).clamp(8, 12);
            }
          }
        }
      }
    }
    for (var weekday = 1; weekday <= 5; weekday++) {
      for (var period = 1; period <= maxPeriod; period++) {
        var dailyVal = _getValue(rawDaily, grade, classNo, weekday, period);
        final origVal = _getValue(rawOriginal, grade, classNo, weekday, period);

        if (dailyVal == 0 && teacherSchedules != null) {
          for (var t = 1; t < teacherSchedules.length; t++) {
            final val =
                _getTeacherScheduleValue(teacherSchedules, t, weekday, period);
            if (val != 0) {
              final sb = val ~/ 1000;
              final gc = (val % 1000) ~/ 100;
              final cc = val % 100;
              if (gc == grade && cc == classNo) {
                dailyVal = bunri == 100 ? (t * 100 + sb) : (sb * bunri + t);
                break;
              }
            }
          }
        }

        if (dailyVal == 0 && origVal != 0) {
          dailyVal = origVal;
        }
        if (dailyVal == 0) continue;

        int th;
        int sb;
        if (bunri == 100) {
          if (dailyVal >= 10000) {
            sb = dailyVal ~/ 1000;
            th = dailyVal % 100;
          } else {
            th = dailyVal ~/ 100;
            sb = dailyVal % 100;
          }
        } else {
          th = dailyVal % bunri;
          sb = dailyVal ~/ bunri;
        }

        var groupPrefix = '';
        var sbForIndex = sb;
        if (bunri != 100) {
          final t = sb ~/ bunri;
          if (t >= 1 && t <= 26) {
            groupPrefix = '${String.fromCharCode(t + 64)}_';
          }
          sbForIndex = sb % bunri;
        }

        var teacherName = '';
        if (th >= 0 && th < teacherList.length) {
          teacherName = _fixMojibake(teacherList[th].replaceAll('*', ''));
        }

        var subjectName = '';
        if (sbForIndex >= 0 && sbForIndex < subjectList.length) {
          final parsedElective =
              BodockComciganElectiveParser.parse(subjectList[sbForIndex]);
          subjectName = parsedElective.displayLabel;
        }
        if (subjectName.isEmpty) continue;

        if ((subjectName.contains('자율') ||
                subjectName.contains('동아리') ||
                sbForIndex == 30 ||
                sbForIndex == 35) &&
            homeroomTeacher.isNotEmpty) {
          teacherName = homeroomTeacher;
        }

        if (groupPrefix.isNotEmpty) {
          subjectName = '$groupPrefix$subjectName';
        }

        final isChanged = dailyVal != origVal && origVal != 0;
        if (isChanged && !subjectName.endsWith('*')) {
          subjectName = '$subjectName*';
        }

        var classroom = '';
        if (hasClassroom) {
          final roomData =
              _getClassroomData(rawClassrooms, grade, classNo, weekday, period);
          if (roomData != null && roomData.contains('_')) {
            final parts = roomData.split('_');
            final roomNum = int.tryParse(parts[0]);
            if (roomNum != null && roomNum > 0 && parts.length > 1) {
              classroom = _fixMojibake(parts[1]);
            }
          }
        }

        days[weekday - 1].add({
          'period': period,
          'subject': subjectName,
          'teacher': teacherName,
          if (classroom.isNotEmpty) 'classroom': classroom,
          'isChanged': isChanged,
        });
      }
    }

    return days;
  }

  int _getValue(
    dynamic array,
    int grade,
    int classNum,
    int weekday,
    int period,
  ) {
    try {
      if (array is! List || grade >= array.length) return 0;
      final gradeData = array[grade];
      if (gradeData is! List || classNum >= gradeData.length) return 0;
      final classData = gradeData[classNum];
      if (classData is! List || weekday >= classData.length) return 0;
      final dayData = classData[weekday];
      if (dayData is! List || period >= dayData.length) return 0;
      final raw = dayData[period];
      if (raw is num) return raw.toInt();
      if (raw is String) {
        return int.tryParse(raw.replaceAll('>', '').trim()) ?? 0;
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return 0;
  }

  int _getTeacherScheduleValue(
    dynamic array,
    int teacherIdx,
    int weekday,
    int period,
  ) {
    try {
      if (array is! List || teacherIdx >= array.length) return 0;
      final teacherData = array[teacherIdx];
      if (teacherData is! List || weekday >= teacherData.length) return 0;
      final dayData = teacherData[weekday];
      if (dayData is! List || period >= dayData.length) return 0;
      final raw = dayData[period];
      if (raw is num) return raw.toInt();
      if (raw is String) {
        return int.tryParse(raw.replaceAll('>', '').trim()) ?? 0;
      }
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return 0;
  }

  String? _getClassroomData(
    dynamic array,
    int grade,
    int classNum,
    int weekday,
    int period,
  ) {
    try {
      if (array is! List || grade >= array.length) return null;
      final gradeData = array[grade];
      if (gradeData is! List || classNum >= gradeData.length) return null;
      final classData = gradeData[classNum];
      if (classData is! List || weekday >= classData.length) return null;
      final dayData = classData[weekday];
      if (dayData is! List || period >= dayData.length) return null;
      return dayData[period]?.toString();
    } catch (err) {
      debugPrint('[BodockModuleManager] suppressed error: $err');
    }
    return null;
  }
}

/// Pure-Dart AES-256-CBC decryptor for Comcigan 2026 `enc5` / `enc1` payloads.
class _ComciganAes256 {
  static const List<int> _sBox = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
  ];

  static const List<int> _invSBox = [
    0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
    0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
    0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
    0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
    0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
    0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
    0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
    0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
    0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
    0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
    0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
    0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
    0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
    0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
    0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
    0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
  ];

  static const List<int> _rCon = [
    0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
  ];

  static final RegExp _strictHexRe = RegExp(r'^[0-9a-fA-F]+$');
  static const int _maxHexLength = 1024;

  static Uint8List hexToBytes(String hex, {int maxLength = _maxHexLength}) {
    final clean = hex.trim();
    if (clean.isEmpty) {
      throw const FormatException('Hex string must not be empty');
    }
    if (clean.length > maxLength) {
      throw FormatException('Hex string exceeds max length ($maxLength)');
    }
    if (clean.length.isOdd) {
      throw const FormatException('Hex string must have even length');
    }
    if (!_strictHexRe.hasMatch(clean)) {
      throw const FormatException('Hex string contains non-hex characters');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final byte = int.tryParse(clean.substring(i * 2, i * 2 + 2), radix: 16);
      if (byte == null) {
        throw FormatException('Invalid hex byte at offset ${i * 2}');
      }
      out[i] = byte;
    }
    return out;
  }

  static int _gmul(int a, int b) {
    var p = 0;
    var aa = a;
    var bb = b;
    for (var i = 0; i < 8; i++) {
      if ((bb & 1) != 0) p ^= aa;
      final hiBit = (aa & 0x80) != 0;
      aa = (aa << 1) & 0xff;
      if (hiBit) aa ^= 0x1b;
      bb >>= 1;
    }
    return p;
  }

  static Uint8List _expandKey256(Uint8List key) {
    final w = Uint8List(240);
    for (var i = 0; i < 32; i++) {
      w[i] = key[i];
    }
    final temp = Uint8List(4);
    for (var i = 8; i < 60; i++) {
      final prevOffset = (i - 1) * 4;
      temp[0] = w[prevOffset];
      temp[1] = w[prevOffset + 1];
      temp[2] = w[prevOffset + 2];
      temp[3] = w[prevOffset + 3];

      if (i % 8 == 0) {
        final t = temp[0];
        temp[0] = _sBox[temp[1]] ^ _rCon[i ~/ 8];
        temp[1] = _sBox[temp[2]];
        temp[2] = _sBox[temp[3]];
        temp[3] = _sBox[t];
      } else if (i % 8 == 4) {
        temp[0] = _sBox[temp[0]];
        temp[1] = _sBox[temp[1]];
        temp[2] = _sBox[temp[2]];
        temp[3] = _sBox[temp[3]];
      }

      final curOffset = i * 4;
      final backOffset = (i - 8) * 4;
      w[curOffset] = w[backOffset] ^ temp[0];
      w[curOffset + 1] = w[backOffset + 1] ^ temp[1];
      w[curOffset + 2] = w[backOffset + 2] ^ temp[2];
      w[curOffset + 3] = w[backOffset + 3] ^ temp[3];
    }
    return w;
  }

  static void _addRoundKey(Uint8List state, Uint8List roundKeys, int round) {
    final offset = round * 16;
    for (var i = 0; i < 16; i++) {
      state[i] ^= roundKeys[offset + i];
    }
  }

  static void _invShiftRows(Uint8List s) {
    var t = s[13];
    s[13] = s[9];
    s[9] = s[5];
    s[5] = s[1];
    s[1] = t;
    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;
    t = s[3];
    s[3] = s[7];
    s[7] = s[11];
    s[11] = s[15];
    s[15] = t;
  }

  static void _invSubBytes(Uint8List s) {
    for (var i = 0; i < 16; i++) {
      s[i] = _invSBox[s[i]];
    }
  }

  static void _invMixColumns(Uint8List s) {
    for (var c = 0; c < 4; c++) {
      final idx = c * 4;
      final s0 = s[idx];
      final s1 = s[idx + 1];
      final s2 = s[idx + 2];
      final s3 = s[idx + 3];
      s[idx] = _gmul(s0, 0x0e) ^ _gmul(s1, 0x0b) ^ _gmul(s2, 0x0d) ^ _gmul(s3, 0x09);
      s[idx + 1] = _gmul(s0, 0x09) ^ _gmul(s1, 0x0e) ^ _gmul(s2, 0x0b) ^ _gmul(s3, 0x0d);
      s[idx + 2] = _gmul(s0, 0x0d) ^ _gmul(s1, 0x09) ^ _gmul(s2, 0x0e) ^ _gmul(s3, 0x0b);
      s[idx + 3] = _gmul(s0, 0x0b) ^ _gmul(s1, 0x0d) ^ _gmul(s2, 0x09) ^ _gmul(s3, 0x0e);
    }
  }

  static Uint8List decryptCbc(List<int> cipherBytes, Uint8List key, List<int> iv) {
    final roundKeys = _expandKey256(key);
    final out = Uint8List(cipherBytes.length);
    final block = Uint8List(16);
    var prevBlock = iv;

    for (var offset = 0; offset + 16 <= cipherBytes.length; offset += 16) {
      for (var i = 0; i < 16; i++) {
        block[i] = cipherBytes[offset + i];
      }
      _addRoundKey(block, roundKeys, 14);
      for (var round = 13; round >= 1; round--) {
        _invShiftRows(block);
        _invSubBytes(block);
        _addRoundKey(block, roundKeys, round);
        _invMixColumns(block);
      }
      _invShiftRows(block);
      _invSubBytes(block);
      _addRoundKey(block, roundKeys, 0);

      for (var i = 0; i < 16; i++) {
        out[offset + i] = block[i] ^ prevBlock[i];
      }
      prevBlock = cipherBytes.sublist(offset, offset + 16);
    }

    if (out.isEmpty) return out;
    final padLen = out.last;
    if (padLen >= 1 && padLen <= 16 && padLen <= out.length) {
      var validPad = true;
      for (var i = out.length - padLen; i < out.length; i++) {
        if (out[i] != padLen) {
          validPad = false;
          break;
        }
      }
      if (validPad) {
        return Uint8List.sublistView(out, 0, out.length - padLen);
      }
    }
    return out;
  }
}


/// Optional test factory for ephemeral [http.Client] instances created by
/// [_runWithEphemeralHttpClient] when no injected client is provided.
@visibleForTesting
http.Client Function()? bodockModuleManagerEphemeralClientFactoryForTest;

Future<http.Response> _runWithEphemeralHttpClient(
  http.Client? injected,
  Duration timeout,
  Future<http.Response> Function(http.Client client) request,
) async {
  if (injected != null) {
    return request(injected).timeout(timeout);
  }
  final client = bodockModuleManagerEphemeralClientFactoryForTest?.call() ??
      http.Client();
  try {
    return await request(client).timeout(timeout);
  } finally {
    client.close();
  }
}

/// Exposed for unit testing [_runWithEphemeralHttpClient] cleanup on timeout.
@visibleForTesting
Future<http.Response> runWithEphemeralHttpClientForTest(
  http.Client? injected,
  Duration timeout,
  Future<http.Response> Function(http.Client client) request,
) =>
    _runWithEphemeralHttpClient(injected, timeout, request);

/// Exposes [_ComciganAes256.hexToBytes] for unit testing (BDK-R45-05).
@visibleForTesting
Uint8List bodockComciganHexToBytesForTest(String hex) =>
    _ComciganAes256.hexToBytes(hex);

class _BoundedGzipByteSink implements Sink<List<int>> {
  _BoundedGzipByteSink({
    required this.maxBytes,
    required this.onChunk,
  });

  final int maxBytes;
  final void Function(List<int> chunk) onChunk;
  int _written = 0;

  @override
  void add(List<int> data) {
    _written += data.length;
    if (_written > maxBytes) {
      throw FormatException('Decompressed payload exceeds $maxBytes bytes');
    }
    onChunk(data);
  }

  @override
  void close() {}
}
