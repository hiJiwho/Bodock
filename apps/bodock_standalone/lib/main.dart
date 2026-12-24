import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

const String _kDefinedBdmFile = String.fromEnvironment('BDM_FILE');
const String _kDefinedBdmAsset = String.fromEnvironment('BDM_ASSET');
const String _kDefinedBdmUrl = String.fromEnvironment('BDM_URL');
const String _kDefinedModuleId = String.fromEnvironment('MODULE_ID');
const String _kDefinedTitle = String.fromEnvironment('APP_TITLE');

/// Parsed standalone launch configuration from CLI flags, `--dart-define`,
/// or Web `?bdm=<url>` query parameters.
class BodockStandaloneLaunchConfig {
  const BodockStandaloneLaunchConfig({
    this.bdmFilePath,
    this.bdmAssetPath,
    this.bdmUrl,
    this.moduleId,
    this.title,
  });

  final String? bdmFilePath;
  final String? bdmAssetPath;
  final String? bdmUrl;
  final String? moduleId;
  final String? title;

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

    final effectiveBrowserUri = browserUri ?? (kIsWeb ? Uri.base : null);
    if (effectiveBrowserUri != null) {
      final qBdm = effectiveBrowserUri.queryParameters['bdm']?.trim();
      if (qBdm != null && qBdm.isNotEmpty) {
        bdmUrl = qBdm;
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
        } else {
          bdmFile = value;
        }
      } else if (trimmed.startsWith('--bdm-url=')) {
        bdmUrl = trimmed.substring('--bdm-url='.length).trim();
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
        } else {
          bdmFile = trimmed;
        }
      }
    }

    if (bdmFile != null && _looksLikeRemoteUrl(bdmFile) && bdmUrl == null) {
      bdmUrl = bdmFile;
      bdmFile = null;
    }

    return BodockStandaloneLaunchConfig(
      bdmFilePath: bdmFile,
      bdmAssetPath: bdmAsset,
      bdmUrl: bdmUrl,
      moduleId: moduleId,
      title: title,
    );
  }
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final config = BodockStandaloneLaunchConfig.parse(args);
  runApp(BodockStandaloneRunnerApp(launchConfig: config));
}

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
  });

  final BodockStandaloneLaunchConfig launchConfig;
  final BodockStandaloneBdmSource? sourceOverride;
  final BodockStandaloneHostConfig hostConfig;
  final Future<BodockPickedFile?> Function()? onPickBdmFile;
  final Widget Function(String? html, String? url, String moduleId)?
      onOpenWebView;
  final Future<Uint8List> Function(Uri uri)? urlLoader;

  @override
  State<BodockStandaloneRunnerApp> createState() =>
      _BodockStandaloneRunnerAppState();
}

class _BodockStandaloneRunnerAppState extends State<BodockStandaloneRunnerApp> {
  BodockStandaloneBdmSource? _selectedSource;
  bool _picking = false;
  String? _pickerError;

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

  @override
  Widget build(BuildContext context) {
    final source = _selectedSource ??
        widget.sourceOverride ??
        widget.launchConfig.toSource(urlLoader: widget.urlLoader);
    if (source != null) {
      return BodockStandaloneApp(
        source: source,
        title: widget.launchConfig.title,
        hostConfig: widget.hostConfig,
        onOpenWebView: widget.onOpenWebView,
        onSelectAnotherBdm: _handlePickBdmFile,
      );
    }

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
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.extension_rounded,
                    size: 48,
                    color: Colors.teal,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'BDM 패키지를 지정해 Standalone 앱으로 실행하세요.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '로컬 .flutter.BDM 또는 .web.BDM 파일을 선택하거나\n--bdm= / ?bdm=<https-url> 로 바로 실행할 수 있습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Colors.grey),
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
                    const SizedBox(height: 12),
                    Text(
                      _pickerError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.orangeAccent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
