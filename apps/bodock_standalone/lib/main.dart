import 'dart:async';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'src/standalone_recent_store.dart';
import 'src/standalone_web_drop_stub.dart'
    if (dart.library.html) 'src/standalone_web_drop_web.dart';

export 'src/standalone_recent_store.dart';
export 'src/standalone_web_drop_validation.dart';

const String _kDefinedBdmFile = String.fromEnvironment('BDM_FILE');
const String _kDefinedBdmAsset = String.fromEnvironment('BDM_ASSET');
const String _kDefinedBdmUrl = String.fromEnvironment('BDM_URL');
const String _kDefinedModuleId = String.fromEnvironment('MODULE_ID');
const String _kDefinedTitle = String.fromEnvironment('APP_TITLE');

/// Returns `true` when [rawUrl] is a valid remote `.BDM` URL pointing to a
/// different origin than [currentOriginUri] and is not present in
/// [allowedOrigins].
bool bodockRequiresCrossOriginBdmConfirmation(
  String rawUrl, {
  Uri? currentOriginUri,
  Set<String> allowedOrigins = const <String>{},
}) {
  final originUri = currentOriginUri ?? (kIsWeb ? Uri.base : null);
  if (originUri == null || !originUri.hasScheme) return false;
  final originScheme = originUri.scheme.toLowerCase();
  if (originScheme != 'http' && originScheme != 'https') return false;

  final Uri resolved;
  try {
    resolved = BodockStandaloneBdmSource.resolveBdmUri(
      rawUrl,
      baseUri: originUri,
    );
  } catch (_) {
    // Let the normal loader error path report invalid URLs.
    return false;
  }

  final currentOrigin = originUri.origin.toLowerCase();
  final targetOrigin = resolved.origin.toLowerCase();
  if (targetOrigin == currentOrigin) return false;

  final normalizedAllowed =
      allowedOrigins.map((e) => e.trim().toLowerCase()).toSet();
  if (normalizedAllowed.contains(targetOrigin)) return false;

  return true;
}

/// Parsed standalone launch configuration from CLI flags, `--dart-define`,
/// or Web `?bdm=<url>` query parameters.
class BodockStandaloneLaunchConfig {
  const BodockStandaloneLaunchConfig({
    this.bdmFilePath,
    this.bdmAssetPath,
    this.bdmUrl,
    this.moduleId,
    this.title,
    this.browserUri,
    this.bdmFromQuery = false,
  });

  final String? bdmFilePath;
  final String? bdmAssetPath;
  final String? bdmUrl;
  final String? moduleId;
  final String? title;
  final Uri? browserUri;
  final bool bdmFromQuery;

  static bool _looksLikeRemoteUrl(String value) {
    final lower = value.trim().toLowerCase();
    return lower.startsWith('https://') || lower.startsWith('http://');
  }

  BodockStandaloneBdmSource? toSource({
    Future<Uint8List> Function(Uri uri)? urlLoader,
  }) {
    if (bdmUrl != null && bdmUrl!.trim().isNotEmpty) {
      return BodockStandaloneBdmSource.url(
        bdmUrl!.trim(),
        moduleId: moduleId,
        urlLoader: urlLoader,
      );
    }
    if (bdmFilePath != null && bdmFilePath!.trim().isNotEmpty) {
      final trimmed = bdmFilePath!.trim();
      if (_looksLikeRemoteUrl(trimmed)) {
        return BodockStandaloneBdmSource.url(
          trimmed,
          moduleId: moduleId,
          urlLoader: urlLoader,
        );
      }
      return BodockStandaloneBdmSource.file(
        trimmed,
        moduleId: moduleId,
      );
    }
    if (bdmAssetPath != null && bdmAssetPath!.trim().isNotEmpty) {
      return BodockStandaloneBdmSource.asset(
        bdmAssetPath!.trim(),
        moduleId: moduleId,
      );
    }
    return null;
  }

  static BodockStandaloneLaunchConfig parse(
    List<String> args, {
    String definedBdmFile = _kDefinedBdmFile,
    String definedBdmAsset = _kDefinedBdmAsset,
    String definedBdmUrl = _kDefinedBdmUrl,
    String definedModuleId = _kDefinedModuleId,
    String definedTitle = _kDefinedTitle,
    Uri? browserUri,
  }) {
    String? bdmFile =
        definedBdmFile.trim().isNotEmpty ? definedBdmFile.trim() : null;
    String? bdmAsset =
        definedBdmAsset.trim().isNotEmpty ? definedBdmAsset.trim() : null;
    String? bdmUrl =
        definedBdmUrl.trim().isNotEmpty ? definedBdmUrl.trim() : null;
    String? moduleId =
        definedModuleId.trim().isNotEmpty ? definedModuleId.trim() : null;
    String? title =
        definedTitle.trim().isNotEmpty ? definedTitle.trim() : null;
    var bdmFromQuery = false;

    final effectiveBrowserUri = browserUri ?? (kIsWeb ? Uri.base : null);
    if (effectiveBrowserUri != null) {
      final qBdm = effectiveBrowserUri.queryParameters['bdm']?.trim();
      if (qBdm != null && qBdm.isNotEmpty) {
        bdmUrl = qBdm;
        bdmFromQuery = true;
      }
      final qModule = effectiveBrowserUri.queryParameters['module']?.trim();
      if (qModule != null && qModule.isNotEmpty) {
        moduleId = qModule;
      }
      final qTitle = effectiveBrowserUri.queryParameters['title']?.trim();
      if (qTitle != null && qTitle.isNotEmpty) {
        title = qTitle;
      }
    }

    for (final arg in args) {
      final trimmed = arg.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('--bdm=')) {
        final value = trimmed.substring('--bdm='.length).trim();
        if (_looksLikeRemoteUrl(value)) {
          bdmUrl = value;
          bdmFromQuery = false;
        } else {
          bdmFile = value;
        }
      } else if (trimmed.startsWith('--bdm-url=')) {
        bdmUrl = trimmed.substring('--bdm-url='.length).trim();
        bdmFromQuery = false;
      } else if (trimmed.startsWith('--bdm-asset=')) {
        bdmAsset = trimmed.substring('--bdm-asset='.length).trim();
      } else if (trimmed.startsWith('--module=')) {
        moduleId = trimmed.substring('--module='.length).trim();
      } else if (trimmed.startsWith('--title=')) {
        title = trimmed.substring('--title='.length).trim();
      } else if (!trimmed.startsWith('--') &&
          trimmed.toLowerCase().endsWith('.bdm') &&
          bdmFile == null &&
          bdmUrl == null) {
        if (_looksLikeRemoteUrl(trimmed)) {
          bdmUrl = trimmed;
          bdmFromQuery = false;
        } else {
          bdmFile = trimmed;
        }
      }
    }

    if (bdmFile != null && _looksLikeRemoteUrl(bdmFile) && bdmUrl == null) {
      bdmUrl = bdmFile;
      bdmFile = null;
      bdmFromQuery = false;
    }

    return BodockStandaloneLaunchConfig(
      bdmFilePath: bdmFile,
      bdmAssetPath: bdmAsset,
      bdmUrl: bdmUrl,
      moduleId: moduleId,
      title: title,
      browserUri: effectiveBrowserUri,
      bdmFromQuery: bdmFromQuery,
    );
  }
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final config = BodockStandaloneLaunchConfig.parse(args);
  runApp(BodockStandaloneRunnerApp(launchConfig: config));
}

/// Signature for registering drag-and-drop listeners (overrideable in tests).
typedef StandaloneWebDropRegistrar = VoidCallback Function({
  required void Function(bool isDragging) onDragStateChanged,
  required void Function(BodockPickedFile file) onFileDropped,
  required void Function(String errorMessage) onDropError,
});

/// Entry widget for `apps/bodock_standalone`.
class BodockStandaloneRunnerApp extends StatefulWidget {
  const BodockStandaloneRunnerApp({
    super.key,
    required this.launchConfig,
    this.sourceOverride,
    this.hostConfig = const BodockStandaloneHostConfig(),
    this.onPickBdmFile,
    this.onOpenWebView,
    this.urlLoader,
    this.allowedRemoteOrigins = const <String>{},
    this.recentStore = const StandaloneRecentStore(),
    this.webDropRegistrar,
  });

  final BodockStandaloneLaunchConfig launchConfig;
  final BodockStandaloneBdmSource? sourceOverride;
  final BodockStandaloneHostConfig hostConfig;
  final Future<BodockPickedFile?> Function()? onPickBdmFile;
  final Widget Function(String? html, String? url, String moduleId)?
      onOpenWebView;
  final Future<Uint8List> Function(Uri uri)? urlLoader;
  final Set<String> allowedRemoteOrigins;
  final StandaloneRecentStore recentStore;
  final StandaloneWebDropRegistrar? webDropRegistrar;

  @override
  State<BodockStandaloneRunnerApp> createState() =>
      _BodockStandaloneRunnerAppState();
}

class _BodockStandaloneRunnerAppState extends State<BodockStandaloneRunnerApp> {
  BodockStandaloneBdmSource? _initialConfigSource;
  BodockStandaloneBdmSource? _selectedSource;
  String? _pendingRemoteUrl;
  String? _confirmedRemoteUrl;
  bool _dismissedInitialSource = false;
  bool _picking = false;
  bool _isDraggingFile = false;
  String? _pickerError;
  List<StandaloneRecentBdmEntry> _recentEntries =
      const <StandaloneRecentBdmEntry>[];
  VoidCallback? _disposeWebDrop;

  @override
  void initState() {
    super.initState();
    _initialConfigSource =
        widget.launchConfig.toSource(urlLoader: widget.urlLoader);
    unawaited(_loadRecentEntries());
    final registrar = widget.webDropRegistrar ?? bodockStandaloneAttachWebDrop;
    _disposeWebDrop = registrar(
      onDragStateChanged: (dragging) {
        if (!mounted || _isDraggingFile == dragging) return;
        setState(() {
          _isDraggingFile = dragging;
        });
      },
      onFileDropped: _handleDroppedBdmFile,
      onDropError: (message) {
        if (!mounted) return;
        setState(() {
          _isDraggingFile = false;
          _pickerError = message;
        });
      },
    );
  }

  @override
  void didUpdateWidget(covariant BodockStandaloneRunnerApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.launchConfig, widget.launchConfig) ||
        oldWidget.urlLoader != widget.urlLoader) {
      _initialConfigSource =
          widget.launchConfig.toSource(urlLoader: widget.urlLoader);
    }
  }

  @override
  void dispose() {
    _disposeWebDrop?.call();
    super.dispose();
  }

  Future<void> _loadRecentEntries() async {
    final loaded = await widget.recentStore.load();
    if (!mounted) return;
    setState(() {
      _recentEntries = loaded;
    });
  }

  void _handleDroppedBdmFile(BodockPickedFile dropped) {
    if (!mounted) return;
    final validationError = bodockValidateDroppedBdmFile(
      fileName: dropped.name,
      sizeBytes: dropped.bytes.length,
    );
    if (validationError != null) {
      setState(() {
        _isDraggingFile = false;
        _pickerError = validationError;
      });
      return;
    }
    setState(() {
      _isDraggingFile = false;
      _pickerError = null;
      _pendingRemoteUrl = null;
      _selectedSource = BodockStandaloneBdmSource.bytes(
        dropped.bytes,
        fileName: dropped.name,
        moduleId: widget.launchConfig.moduleId,
      );
    });
  }

  Future<void> _handlePickBdmFile() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _pickerError = null;
    });
    try {
      final picker = widget.onPickBdmFile ??
          () => bodockPickStandaloneBdmFile(dialogTitle: 'BDM 파일 선택');
      final picked = await picker();
      if (!mounted) return;
      if (picked == null) {
        setState(() {
          _picking = false;
        });
        return;
      }
      if (picked.bytes.isEmpty) {
        setState(() {
          _picking = false;
          _pickerError = '선택한 BDM 파일이 비어 있습니다.';
        });
        return;
      }
      setState(() {
        _picking = false;
        _pickerError = null;
        _pendingRemoteUrl = null;
        _selectedSource = BodockStandaloneBdmSource.bytes(
          picked.bytes,
          fileName: picked.name,
          moduleId: widget.launchConfig.moduleId,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _pickerError = 'BDM 파일을 불러오지 못했습니다: $e';
      });
    }
  }

  void _handleReturnHome() {
    bodockWebScrubQueryParams(const <String>['bdm']);
    setState(() {
      _selectedSource = null;
      _pendingRemoteUrl = null;
      _confirmedRemoteUrl = null;
      _dismissedInitialSource = true;
      _pickerError = null;
    });
    unawaited(_loadRecentEntries());
  }

  void _handleModuleMounted(
    BodockStandaloneBdmSource source,
    BodockStandaloneMountResult mount,
  ) {
    final displayFileName =
        source.fileName?.trim().isNotEmpty == true
            ? source.fileName!.trim()
            : '${mount.moduleId}.${mount.isWebModule ? 'web' : 'flutter'}.BDM';
    final entry = StandaloneRecentBdmEntry(
      fileName: displayFileName,
      moduleId: mount.moduleId,
      moduleName: mount.manifest.name,
      modKind: mount.isWebModule ? 'web' : 'flutter',
      openedAtMs: DateTime.now().millisecondsSinceEpoch,
      filePath: source.filePath,
      url: source.url,
    );
    unawaited(
      widget.recentStore.record(entry).then((updated) {
        if (!mounted) return;
        setState(() {
          _recentEntries = updated;
        });
      }),
    );
  }

  void _handleOpenRecentEntry(StandaloneRecentBdmEntry entry) {
    final url = entry.url?.trim();
    if (url != null && url.isNotEmpty) {
      if (_confirmedRemoteUrl != url &&
          bodockRequiresCrossOriginBdmConfirmation(
            url,
            currentOriginUri: widget.launchConfig.browserUri,
            allowedOrigins: widget.allowedRemoteOrigins,
          )) {
        setState(() {
          _pickerError = null;
          _pendingRemoteUrl = url;
        });
        return;
      }
      setState(() {
        _pickerError = null;
        _pendingRemoteUrl = null;
        _selectedSource = BodockStandaloneBdmSource.url(
          url,
          moduleId: entry.moduleId.isNotEmpty ? entry.moduleId : null,
          fileName: entry.fileName,
          urlLoader: widget.urlLoader,
        );
      });
      return;
    }

    final filePath = entry.filePath?.trim();
    if (!kIsWeb && filePath != null && filePath.isNotEmpty) {
      setState(() {
        _pickerError = null;
        _pendingRemoteUrl = null;
        _selectedSource = BodockStandaloneBdmSource.file(
          filePath,
          moduleId: entry.moduleId.isNotEmpty ? entry.moduleId : null,
        );
      });
      return;
    }

    // Local picked/dropped files cannot be silently re-read without user gesture.
    unawaited(_handlePickBdmFile());
  }

  Future<void> _handleRemoveRecentEntry(StandaloneRecentBdmEntry entry) async {
    final updated = await widget.recentStore.remove(entry.dedupeKey);
    if (!mounted) return;
    setState(() {
      _recentEntries = updated;
    });
  }

  Future<void> _handleClearRecentEntries() async {
    await widget.recentStore.clear();
    if (!mounted) return;
    setState(() {
      _recentEntries = const <StandaloneRecentBdmEntry>[];
    });
  }

  String _subtitleForRecentEntry(StandaloneRecentBdmEntry entry) {
    if (entry.url != null && entry.url!.isNotEmpty) {
      final uri = Uri.tryParse(entry.url!);
      return uri != null ? '${uri.host}${uri.path}' : entry.url!;
    }
    if (entry.filePath != null && entry.filePath!.isNotEmpty) {
      return entry.filePath!;
    }
    return '${entry.fileName} (다시 선택)';
  }

  Widget _buildCrossOriginConfirmScreen(
    String remoteUrl, {
    required bool fromRecent,
  }) {
    Uri? parsed;
    try {
      parsed = BodockStandaloneBdmSource.resolveBdmUri(
        remoteUrl,
        baseUri: widget.launchConfig.browserUri,
      );
    } catch (_) {}
    final originLabel = parsed?.origin ?? remoteUrl;

    return MaterialApp(
      title: widget.launchConfig.title ?? 'Bo-dock Standalone',
      debugShowCheckedModeBanner: false,
      theme: bodockThemeData(),
      home: Scaffold(
        backgroundColor: BodockSurfaceTokens.bg,
        appBar: AppBar(
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.security_rounded, size: 20),
              SizedBox(width: 8),
              Text('Bo-dock Standalone'),
            ],
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Card(
                key: const Key('bodock_standalone_cross_origin_confirm_view'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 44,
                        color: Colors.orangeAccent,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '외부 출처 BDM 모듈을 실행하시겠습니까?',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '신뢰할 수 있는 출처인지 확인한 뒤 실행하세요.\n출처: $originLabel',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        remoteUrl,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          OutlinedButton(
                            key: const Key(
                              'bodock_standalone_cancel_remote_bdm_button',
                            ),
                            onPressed: () {
                              if (!fromRecent) {
                                bodockWebScrubQueryParams(
                                  const <String>['bdm'],
                                );
                              }
                              setState(() {
                                _pendingRemoteUrl = null;
                                if (!fromRecent) {
                                  _dismissedInitialSource = true;
                                }
                              });
                            },
                            child: const Text('취소'),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            key: const Key(
                              'bodock_standalone_confirm_remote_bdm_button',
                            ),
                            onPressed: () {
                              setState(() {
                                _confirmedRemoteUrl = remoteUrl;
                                _pendingRemoteUrl = null;
                                if (fromRecent) {
                                  _selectedSource =
                                      BodockStandaloneBdmSource.url(
                                    remoteUrl,
                                    urlLoader: widget.urlLoader,
                                  );
                                }
                              });
                            },
                            child: const Text('실행'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecentSection() {
    if (_recentEntries.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      key: const Key('bodock_standalone_recent_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        Row(
          children: [
            const Icon(Icons.history_rounded, size: 16, color: Colors.grey),
            const SizedBox(width: 6),
            const Text(
              '최근 실행한 BDM',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            TextButton(
              key: const Key('bodock_standalone_clear_recent_button'),
              onPressed: _handleClearRecentEntries,
              child: const Text('전체 삭제', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _recentEntries.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  key: Key('bodock_standalone_recent_item_$i'),
                  dense: true,
                  leading: Icon(
                    _recentEntries[i].modKind == 'web'
                        ? Icons.language_rounded
                        : Icons.flutter_dash_rounded,
                    size: 20,
                    color: _recentEntries[i].modKind == 'web'
                        ? Colors.blueAccent
                        : Colors.indigoAccent,
                  ),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _recentEntries[i].moduleName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: Colors.teal.withValues(alpha: 0.14),
                        ),
                        child: Text(
                          _recentEntries[i].modKind == 'web'
                              ? 'Web'
                              : 'Flutter',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    _subtitleForRecentEntry(_recentEntries[i]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  trailing: IconButton(
                    key: Key('bodock_standalone_recent_remove_$i'),
                    tooltip: '목록에서 제거',
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: () =>
                        _handleRemoveRecentEntry(_recentEntries[i]),
                  ),
                  onTap: () => _handleOpenRecentEntry(_recentEntries[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_pendingRemoteUrl != null && _pendingRemoteUrl!.isNotEmpty) {
      return _buildCrossOriginConfirmScreen(
        _pendingRemoteUrl!,
        fromRecent: true,
      );
    }

    final remoteQueryUrl =
        (!_dismissedInitialSource && widget.launchConfig.bdmFromQuery)
            ? widget.launchConfig.bdmUrl?.trim()
            : null;
    if (_selectedSource == null &&
        widget.sourceOverride == null &&
        remoteQueryUrl != null &&
        remoteQueryUrl.isNotEmpty &&
        _confirmedRemoteUrl != remoteQueryUrl &&
        bodockRequiresCrossOriginBdmConfirmation(
          remoteQueryUrl,
          currentOriginUri: widget.launchConfig.browserUri,
          allowedOrigins: widget.allowedRemoteOrigins,
        )) {
      return _buildCrossOriginConfirmScreen(
        remoteQueryUrl,
        fromRecent: false,
      );
    }

    final configSource =
        _dismissedInitialSource ? null : _initialConfigSource;
    final initialOverride =
        _dismissedInitialSource ? null : widget.sourceOverride;
    final source = _selectedSource ?? initialOverride ?? configSource;
    if (source != null) {
      return BodockStandaloneApp(
        source: source,
        title: widget.launchConfig.title,
        hostConfig: widget.hostConfig,
        onOpenWebView: widget.onOpenWebView,
        onMounted: (mount) => _handleModuleMounted(source, mount),
        onSelectAnotherBdm: _handlePickBdmFile,
        onReturnHome: _handleReturnHome,
      );
    }

    final dropSupported =
        bodockStandaloneSupportsWebDrop || widget.webDropRegistrar != null;

    return MaterialApp(
      title: widget.launchConfig.title ?? 'Bo-dock Standalone',
      debugShowCheckedModeBanner: false,
      theme: bodockThemeData(),
      home: Scaffold(
        backgroundColor: BodockSurfaceTokens.bg,
        appBar: AppBar(
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.apps_rounded, size: 20),
              SizedBox(width: 8),
              Text('Bo-dock Standalone'),
            ],
          ),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: AnimatedContainer(
                key: const Key('bodock_standalone_drop_zone'),
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: _isDraggingFile
                        ? Colors.tealAccent
                        : Colors.transparent,
                    width: 2,
                  ),
                  color: _isDraggingFile
                      ? Colors.teal.withValues(alpha: 0.12)
                      : Colors.transparent,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isDraggingFile
                          ? Icons.file_download_rounded
                          : Icons.extension_rounded,
                      size: 48,
                      color: Colors.teal,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _isDraggingFile
                          ? '여기에 .BDM 파일을 놓으세요'
                          : 'BDM 패키지를 지정해 Standalone 앱으로 실행하세요.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      dropSupported
                          ? '로컬 .flutter.BDM / .web.BDM 파일을 선택하거나 창에 드래그 앤 드롭하세요.\n--bdm= 또는 ?bdm=<https-url> 로도 바로 실행할 수 있습니다.'
                          : '로컬 .flutter.BDM 또는 .web.BDM 파일을 선택하거나\n--bdm= / ?bdm=<https-url> 로 바로 실행할 수 있습니다.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      key: const Key('bodock_standalone_pick_bdm_button'),
                      onPressed: _picking ? null : _handlePickBdmFile,
                      icon: _picking
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.folder_open_rounded, size: 20),
                      label: Text(_picking ? '파일 여는 중...' : 'BDM 파일 선택'),
                    ),
                    if (_pickerError != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        key: const Key('bodock_standalone_picker_error_box'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: Colors.orangeAccent.withValues(alpha: 0.12),
                        ),
                        child: Text(
                          _pickerError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.orangeAccent,
                          ),
                        ),
                      ),
                    ],
                    _buildRecentSection(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
