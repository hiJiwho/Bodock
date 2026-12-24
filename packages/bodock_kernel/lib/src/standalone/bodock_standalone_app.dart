import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/bodock_design_system.dart';
import 'bodock_host_api.dart';
import 'bodock_standalone_host_api.dart';
import 'bodock_standalone_package.dart';
import 'bodock_standalone_policy.dart';
import 'bodock_standalone_runtime.dart';

/// Drop-in standalone Flutter application shell that runs any eligible `.BDM`
/// module (`tbp-viewer`, `pdf-viewer`, first/second/third-party modules) using
/// ONLY `bodock_kernel` + the `.BDM` package.
///
/// Example:
/// ```dart
/// void main() {
///   runApp(
///     const BodockStandaloneApp(
///       source: BodockStandaloneBdmSource.asset('assets/tbp-viewer.flutter.BDM'),
///     ),
///   );
/// }
/// ```
class BodockStandaloneApp extends StatefulWidget {
  const BodockStandaloneApp({
    super.key,
    required this.source,
    this.host,
    this.hostApi,
    this.hostConfig = const BodockStandaloneHostConfig(),
    this.initialArguments = const <String, Object?>{},
    this.entryFunction = 'buildRoot',
    this.showTopBar = true,
    this.title,
    this.theme,
    this.onOpenWebView,
    this.onMounted,
  });

  final BodockStandaloneBdmSource source;
  final BodockStandaloneHost? host;
  final BodockHostApi? hostApi;
  final BodockStandaloneHostConfig hostConfig;
  final Map<String, Object?> initialArguments;
  final String entryFunction;
  final bool showTopBar;
  final String? title;
  final ThemeData? theme;
  final Widget Function(String? html, String? url, String moduleId)?
      onOpenWebView;
  final void Function(BodockStandaloneMountResult mount)? onMounted;

  @override
  State<BodockStandaloneApp> createState() => _BodockStandaloneAppState();
}

class _BodockStandaloneAppState extends State<BodockStandaloneApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final BodockStandaloneHost _host;
  late final bool _ownsHost;
  BodockStandaloneMountResult? _mount;
  Widget? _moduleWidget;
  String? _errorMessage;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _ownsHost = widget.host == null;
    final effectiveConfig = BodockStandaloneHostConfig(
      textbooks: widget.hostConfig.textbooks,
      useInMemoryStorage: widget.hostConfig.useInMemoryStorage,
      kvNamespace: widget.hostConfig.kvNamespace,
      onOpenTextbook: widget.hostConfig.onOpenTextbook,
      onOpenPdf: widget.hostConfig.onOpenPdf,
      onOpenModule: widget.hostConfig.onOpenModule,
      onOpenExternalUrl: widget.hostConfig.onOpenExternalUrl,
      onHostUnavailable: (event) {
        widget.hostConfig.onHostUnavailable?.call(event);
        _showHostUnavailableNotice(event);
      },
    );
    _host = widget.host ??
        BodockStandaloneHost(
          hostApi: widget.hostApi,
          hostConfig: effectiveConfig,
        );
    unawaited(_mountAndBuild());
  }

  void _showHostUnavailableNotice(BodockHostUnavailableEvent event) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${event.message} (${event.feature})'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  @override
  void dispose() {
    if (_ownsHost) {
      _host.dispose();
    }
    super.dispose();
  }

  Future<void> _mountAndBuild() async {
    try {
      final mount = await _host.mountBdm(widget.source);
      final built = await _host.buildModuleWidget(
        mount,
        entryFunction: widget.entryFunction,
        arguments: widget.initialArguments,
        onOpenWebView: widget.onOpenWebView,
      );
      widget.onMounted?.call(mount);
      if (!mounted) return;
      setState(() {
        _mount = mount;
        _moduleWidget = built;
        _loading = false;
        _errorMessage = built == null
            ? '모듈(${mount.moduleId})의 UI 엔트리포인트(${widget.entryFunction})를 렌더링할 수 없습니다.'
            : null;
      });
    } on BodockStandaloneUnsupportedModuleException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = e.eligibility.reason;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Standalone 모듈 실행 실패: $e';
      });
    }
  }

  IconData _iconForModule(String moduleId) {
    switch (moduleId) {
      case 'tbp-viewer':
        return Icons.menu_book_rounded;
      case 'pdf-viewer':
        return Icons.picture_as_pdf_rounded;
      default:
        return Icons.widgets_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTitle =
        widget.title ?? _mount?.manifest.name ?? 'Bo-dock Standalone';
    final effectiveTheme = widget.theme ??
        bodockThemeData().copyWith(
          scaffoldBackgroundColor: BodockSurfaceTokens.bg,
        );

    return MaterialApp(
      scaffoldMessengerKey: _messengerKey,
      title: resolvedTitle,
      debugShowCheckedModeBanner: false,
      theme: effectiveTheme,
      home: Scaffold(
        backgroundColor: BodockSurfaceTokens.bg,
        appBar: widget.showTopBar
            ? AppBar(
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _iconForModule(_mount?.moduleId ?? ''),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        resolvedTitle,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                actions: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: Colors.teal.withValues(alpha: 0.14),
                        ),
                        child: const Text(
                          'Standalone',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : null,
        body: SafeArea(
          child: _buildBody(),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 44,
                  color: Colors.orangeAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return KeyedSubtree(
      key: const Key('bodock_standalone_module_content'),
      child: _moduleWidget ?? const SizedBox.shrink(),
    );
  }
}
