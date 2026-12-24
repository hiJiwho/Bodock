import 'dart:async';

import 'package:flutter/material.dart';

import '../evc/bodock_bdm_spec.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_bdm_package_reader.dart';
import 'bodock_host_api.dart';
import 'bodock_standalone_host_api.dart';
import 'bodock_standalone_package.dart';
import 'bodock_standalone_policy.dart';
import 'bodock_standalone_runtime.dart';

/// Structured error presentation for Standalone BDM mounting/execution errors.
class _StandaloneErrorDetail {
  const _StandaloneErrorDetail({
    required this.title,
    required this.message,
    this.code,
    this.technicalDetail,
  });

  final String title;
  final String message;
  final String? code;
  final String? technicalDetail;
}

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
    this.onSelectAnotherBdm,
    this.onReturnHome,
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
  final VoidCallback? onSelectAnotherBdm;
  final VoidCallback? onReturnHome;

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
  _StandaloneErrorDetail? _errorDetail;
  String _loadingPhase = 'BDM 패키지 불러오는 중...';
  bool _loading = true;
  int _mountGeneration = 0;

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

  @override
  void didUpdateWidget(covariant BodockStandaloneApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source)) {
      bodockWebRevokeObjectUrl(_mount?.webUrl);
      setState(() {
        _loading = true;
        _loadingPhase = 'BDM 패키지 불러오는 중...';
        _errorDetail = null;
        _moduleWidget = null;
        _mount = null;
      });
      unawaited(_mountAndBuild());
    }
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
    bodockWebRevokeObjectUrl(_mount?.webUrl);
    if (_ownsHost) {
      _host.dispose();
    }
    super.dispose();
  }

  void _handleRetry() {
    bodockWebRevokeObjectUrl(_mount?.webUrl);
    setState(() {
      _loading = true;
      _loadingPhase = 'BDM 패키지 다시 불러오는 중...';
      _errorDetail = null;
      _moduleWidget = null;
      _mount = null;
    });
    unawaited(_mountAndBuild());
  }

  String? _sourceDisplayLabel() {
    final raw = widget.source.fileName ??
        widget.source.filePath ??
        widget.source.url ??
        widget.source.assetPath;
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null &&
        (parsed.scheme == 'http' || parsed.scheme == 'https') &&
        parsed.pathSegments.isNotEmpty) {
      final last = parsed.pathSegments.last.trim();
      if (last.isNotEmpty) return last;
    }
    final normalized = trimmed.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash >= 0 ? normalized.substring(slash + 1) : normalized;
  }

  _StandaloneErrorDetail _describePackageException(
    BodockBdmPackageException e,
  ) {
    switch (e.code) {
      case BodockBdmPackageErrorCodes.invalidUrl:
        return _StandaloneErrorDetail(
          title: '허용되지 않은 BDM 주소입니다',
          message:
              '보안 정책상 HTTPS(또는 로컬 개발용 localhost) 주소만 불러올 수 있습니다. 링크 주소를 확인해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.payloadTooLarge:
      case BodockBdmPackageErrorCodes.tooLarge:
        return _StandaloneErrorDetail(
          title: 'BDM 파일 크기가 허용 한도를 초과했습니다',
          message:
              '패키지 크기 또는 압축 해제 용량이 안전 상한을 넘었습니다. 정상적인 BDM 파일인지 확인해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.invalidMime:
      case BodockBdmPackageErrorCodes.invalidZip:
      case BodockBdmPackageErrorCodes.emptyPayload:
        return _StandaloneErrorDetail(
          title: '유효한 BDM 패키지 형식이 아닙니다',
          message:
              '파일이 손상되었거나 .flutter.BDM / .web.BDM ZIP 패키지가 아닙니다. 원본 파일을 다시 내려받아 시도해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.missingManifest:
      case BodockBdmPackageErrorCodes.invalidManifest:
        return _StandaloneErrorDetail(
          title: 'BDM 매니페스트(manifest.json)를 읽을 수 없습니다',
          message: '패키지 내부에 올바른 manifest.json 파일이 포함되어 있는지 확인해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.missingEvc:
        return _StandaloneErrorDetail(
          title: 'Flutter 모듈 실행 파일(module.evc)이 없습니다',
          message:
              '.flutter.BDM 패키지 내부에 컴파일된 EVC 바이트코드가 누락되어 있습니다. 모듈을 다시 빌드해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.missingWebEntry:
        return _StandaloneErrorDetail(
          title: 'Web 모듈 시작 파일(index.html)이 없습니다',
          message:
              '.web.BDM 패키지 내부에 index.html 또는 허용된 http(s) URL이 포함되어 있는지 확인해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      case BodockBdmPackageErrorCodes.fetchFailed:
        return _StandaloneErrorDetail(
          title: '원격 BDM 파일을 내려받지 못했습니다',
          message:
              '네트워크 연결, CORS 허용 여부 또는 파일 서버 응답 상태를 확인한 뒤 다시 시도해 주세요.',
          code: e.code,
          technicalDetail: e.message,
        );
      default:
        return _StandaloneErrorDetail(
          title: 'BDM 패키지를 열 수 없습니다',
          message: e.message,
          code: e.code,
        );
    }
  }

  _StandaloneErrorDetail _describeBuildFailure(
    BodockStandaloneMountResult mount,
  ) {
    final runtimeError = mount.evcRuntime.lastErrorFor(mount.moduleId)?.trim();
    if (mount.isWebModule) {
      return _StandaloneErrorDetail(
        title: 'Web 모듈 화면을 표시할 수 없습니다',
        message:
            '현재 환경에서 WebView/iframe 렌더러를 초기화하지 못했습니다. 다시 시도하거나 다른 BDM 파일을 선택해 주세요.',
        code: 'E_WEB_VIEW_UNAVAILABLE',
        technicalDetail:
            (runtimeError != null && runtimeError.isNotEmpty) ? runtimeError : null,
      );
    }
    return _StandaloneErrorDetail(
      title: 'Flutter 모듈(${mount.moduleId})을 실행할 수 없습니다',
      message:
          'UI 엔트리포인트(${widget.entryFunction})를 렌더링하지 못했습니다. 현재 실행 환경과 module.evc 바이트코드 호환성 또는 필수 브리지 구성을 확인해 주세요.',
      code: 'E_FLUTTER_EVC_RENDER_FAILED',
      technicalDetail: (runtimeError != null && runtimeError.isNotEmpty)
          ? runtimeError
          : null,
    );
  }

  Future<void> _mountAndBuild() async {
    final gen = ++_mountGeneration;
    try {
      final mount = await _host.mountBdm(widget.source);
      if (!mounted || gen != _mountGeneration) {
        bodockWebRevokeObjectUrl(mount.webUrl);
        return;
      }
      setState(() {
        _loadingPhase = mount.isWebModule
            ? 'Web 모듈(${mount.manifest.name}) 화면 준비 중...'
            : 'Flutter 모듈(${mount.manifest.name}) 실행 환경 준비 중...';
      });
      final built = await _host.buildModuleWidget(
        mount,
        entryFunction: widget.entryFunction,
        arguments: widget.initialArguments,
        onOpenWebView: widget.onOpenWebView,
      );
      if (!mounted || gen != _mountGeneration) {
        bodockWebRevokeObjectUrl(mount.webUrl);
        return;
      }
      widget.onMounted?.call(mount);
      setState(() {
        _mount = mount;
        _moduleWidget = built;
        _loading = false;
        _errorDetail = built == null ? _describeBuildFailure(mount) : null;
      });
    } on BodockStandaloneUnsupportedModuleException catch (e) {
      if (!mounted || gen != _mountGeneration) return;
      setState(() {
        _loading = false;
        _errorDetail = _StandaloneErrorDetail(
          title: 'Standalone 단독 실행이 지원되지 않는 모듈입니다',
          message:
              '${e.eligibility.reason}\n이 모듈은 전체 Bo-dock 런처 환경에서 실행해 주세요.',
          code: 'E_STANDALONE_UNSUPPORTED',
        );
      });
    } on BodockBdmPackageException catch (e) {
      if (!mounted || gen != _mountGeneration) return;
      setState(() {
        _loading = false;
        _errorDetail = _describePackageException(e);
      });
    } catch (e) {
      if (!mounted || gen != _mountGeneration) return;
      setState(() {
        _loading = false;
        _errorDetail = _StandaloneErrorDetail(
          title: 'Standalone 모듈 실행에 실패했습니다',
          message: '모듈을 불러오거나 초기화하는 중 예기치 않은 오류가 발생했습니다.',
          technicalDetail: '$e',
        );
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
                leading: widget.onReturnHome != null
                    ? IconButton(
                        key: const Key('bodock_standalone_home_button'),
                        tooltip: '시작 화면으로',
                        icon: const Icon(Icons.home_outlined),
                        onPressed: widget.onReturnHome,
                      )
                    : null,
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
                  if (widget.onSelectAnotherBdm != null)
                    TextButton.icon(
                      key: const Key('bodock_standalone_switch_bdm_button'),
                      onPressed: widget.onSelectAnotherBdm,
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('BDM 파일 선택'),
                    ),
                  if (_mount != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Center(
                        child: Container(
                          key: const Key('bodock_standalone_mod_kind_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: _mount!.modKind == BodockModKind.web
                                ? Colors.blue.withValues(alpha: 0.14)
                                : Colors.indigo.withValues(alpha: 0.14),
                          ),
                          child: Text(
                            _mount!.modKind == BodockModKind.web
                                ? 'Web'
                                : 'Flutter',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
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
      final sourceLabel = _sourceDisplayLabel();
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            key: const Key('bodock_standalone_loading_view'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 30,
                height: 30,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(height: 16),
              Text(
                _loadingPhase,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (sourceLabel != null) ...[
                const SizedBox(height: 6),
                Text(
                  sourceLabel,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_errorDetail != null) {
      final detail = _errorDetail!;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              key: const Key('bodock_standalone_error_view'),
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 46,
                  color: Colors.orangeAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  detail.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  detail.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
                if (detail.code != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: Colors.orangeAccent.withValues(alpha: 0.14),
                    ),
                    child: Text(
                      detail.code!,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (detail.technicalDetail != null &&
                    detail.technicalDetail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: Colors.black.withValues(alpha: 0.18),
                    ),
                    child: SelectableText(
                      detail.technicalDetail!,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: Colors.grey,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('bodock_standalone_retry_button'),
                      onPressed: _handleRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('다시 시도'),
                    ),
                    if (widget.onSelectAnotherBdm != null)
                      FilledButton.icon(
                        key: const Key('bodock_standalone_error_pick_bdm_button'),
                        onPressed: widget.onSelectAnotherBdm,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('다른 BDM 파일 선택'),
                      ),
                    if (widget.onReturnHome != null)
                      TextButton.icon(
                        key: const Key('bodock_standalone_back_home_button'),
                        onPressed: widget.onReturnHome,
                        icon: const Icon(Icons.home_outlined, size: 18),
                        label: const Text('시작 화면으로'),
                      ),
                  ],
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
