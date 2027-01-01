import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_native_webview.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../models/bodock_module.dart';
import '../models/bodock_native_modules.dart';
import '../theme/bodock_design_system.dart';
import '../ui/bodock_modal_overlay_registry.dart';
import 'bodock_web_platform_stub.dart'
    if (dart.library.html) 'bodock_web_platform_web.dart';
import 'bodock_domains.dart';
import 'bodock_module_manager.dart';
import 'bodock_web_widget_bridge_helpers.dart';
import '../standalone/bodock_host_api.dart';
import '../services/bodock_error_sanitizer.dart';
import '../services/bodock_url_policy.dart';
import '../ui/bodock_custom_title_bar.dart';
import '../ui/bodock_integrated_module_view.dart';
import '../ui/bodock_memo_panel.dart';

/// Legacy compatibility alias for callers referencing [BodockRfwView].
/// All module execution is unified on `dart_eval` (`.BDM`), including `webview.sys.BDM`.
typedef BodockRfwView = BodockModuleView;

/// Pure Layer 0 module renderer unified on `dart_eval` (`.sys.BDM` / `.flutter.BDM`).
///
/// Even WebView hosting (`.web.BDM` / URL modules) is delegated to the
/// `webview.sys.BDM` system module — the kernel holds ZERO feature UI and
/// ZERO WebView chrome.
class BodockModuleView extends StatefulWidget {
  /// Selects `widgetHtml` when rendering a `.web.BDM` home widget on Web,
  /// falling back to `html` (`index.html`) when no dedicated widget HTML exists.
  static String? resolveWebStoredHtml(
    Map<dynamic, dynamic> parsed, {
    required bool isWidgetMode,
  }) {
    if (isWidgetMode) {
      final w = parsed['widgetHtml'];
      if (w is String && w.trim().isNotEmpty) return w;
    }
    final h = parsed['html'];
    if (h is String && h.trim().isNotEmpty) return h;
    return null;
  }

  const BodockModuleView({
    super.key,
    required this.manager,
    required this.module,
    this.isWidgetMode = false,
    this.spanX,
    this.spanY,
    this.initialParams = const {},
    this.onOpenWebView,
    this.evcRuntime,
    this.hideHeader = false,
    this.onClose,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final bool isWidgetMode;
  final int? spanX;
  final int? spanY;
  final Map<String, dynamic> initialParams;
  final Widget Function(String url, String moduleId)? onOpenWebView;
  final BodockEvcRuntime? evcRuntime;
  final bool hideHeader;
  final VoidCallback? onClose;

  @override
  State<BodockModuleView> createState() => _BodockModuleViewState();
}

class _BodockModuleViewState extends State<BodockModuleView> {
  Widget? _bdmWidget;
  String? _bdmLoadedSha;
  bool _loadingBdm = true;
  String? _error;

  /// BDK-R51-02 [X22]: monotonically increasing load token. Every `_loadModule`
  /// call takes a new token and a stale in-flight call stops before setState.
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_onManagerChangedForBdm);
    unawaited(Future<void>.microtask(_loadModule));
  }

  @override
  void didUpdateWidget(covariant BodockModuleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerChangedForBdm);
      widget.manager.addListener(_onManagerChangedForBdm);
    }
    if (oldWidget.module.id != widget.module.id ||
        oldWidget.isWidgetMode != widget.isWidgetMode ||
        oldWidget.spanX != widget.spanX ||
        oldWidget.spanY != widget.spanY ||
        oldWidget.initialParams != widget.initialParams ||
        oldWidget.evcRuntime != widget.evcRuntime ||
        oldWidget.hideHeader != widget.hideHeader) {
      _bdmWidget = null;
      _bdmLoadedSha = null;
      _error = null;
      unawaited(_loadModule(forceReload: true));
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChangedForBdm);
    super.dispose();
  }

  void _onManagerChangedForBdm() {
    if (!mounted) return;
    final rt = widget.evcRuntime ?? widget.manager.evcRuntime;
    final resolvedId = rt?.resolveInstalledModuleId(widget.module.id);
    final rec = resolvedId != null ? rt?.abStore.getRecord(resolvedId) : null;
    final activeSha = rec?.activeSha256;
    if (activeSha != null && activeSha != _bdmLoadedSha) {
      unawaited(_loadModule(forceReload: true));
    }
  }

  Future<Widget?> _delegateToWebViewSysMod({
    required BodockEvcRuntime? rt,
    required String url,
    required String html,
    required String title,
    required int spanX,
    required int spanY,
    required String widgetEntry,
    bool allowNativeWebViewFallback = false,
  }) async {
    // BDK-R37-01 (Sp11): Always ensure core Layer 1A system services (files-core,
    // pen-tools, scheduler, timetable, etc.) even when `webview` is already installed.
    widget.manager.ensureCoreSystemServicesRegistered();
    String? webviewSysId = rt?.resolveInstalledModuleId('webview');
    if (!kIsWeb &&
        rt != null &&
        webviewSysId == null) {
      await widget.manager.ensureWebViewHostSystemModuleOnce();
      webviewSysId = rt.resolveInstalledModuleId('webview');
    }
    if (rt != null &&
        webviewSysId != null &&
        (widget.isWidgetMode || widget.onOpenWebView == null)) {
      final wvPkg = webviewSysId.replaceAll('-', '_');
      final built = await rt.buildModuleWidget(
        moduleId: webviewSysId,
        libraryUri: 'package:$wvPkg/main.dart',
        entryFunction: 'buildRoot',
        arguments: {
          'moduleId': widget.module.id,
          'url': url,
          'html': html,
          'title': title,
          'isWidgetMode': widget.isWidgetMode,
          'spanX': spanX,
          'spanY': spanY,
          'widgetEntry': widgetEntry,
        },
      );
      if (built != null) return built;
    }
    if (widget.onOpenWebView != null) {
      return widget.onOpenWebView!(url, widget.module.id);
    }
    if (!kIsWeb &&
        allowNativeWebViewFallback &&
        (html.isNotEmpty || url.isNotEmpty)) {
      return BodockDesktopWebWidgetHost(
        key: ValueKey('bodock_native_webview_fallback_${widget.module.id}'),
        manager: widget.manager,
        module: widget.module,
        html: html,
        url: url,
        spanX: spanX,
        spanY: spanY,
        isWidgetMode: widget.isWidgetMode,
      );
    }
    return null;
  }

  Future<void> _loadModule({bool forceReload = false}) async {
    if (widget.isWidgetMode &&
        widget.module.resolvedTier == BodockTier.system) {
      return;
    }
    final seq = ++_loadSeq;

    final rt = widget.evcRuntime ?? widget.manager.evcRuntime;
    final effectiveSpanX = widget.spanX ??
        widget.module.widget?.defaultSpanX ??
        widget.module.ui?.defaultSpanX ??
        2;
    final effectiveSpanY = widget.spanY ??
        widget.module.widget?.defaultSpanY ??
        widget.module.ui?.defaultSpanY ??
        2;

    // URL-only / second-layer modules delegate directly to webview.sys.BDM
    if (widget.module.id == 'second-layer' || widget.module.isUrlOnly) {
      final url = widget.initialParams['url']?.toString() ??
          widget.module.url ??
          BodockDomains.portalBaseUrl;
      final title = widget.initialParams['title']?.toString() ??
          widget.module.name;
      final webWidget = await _delegateToWebViewSysMod(
        rt: rt,
        url: url,
        html: '',
        title: title,
        spanX: effectiveSpanX,
        spanY: effectiveSpanY,
        widgetEntry: widget.module.widget?.entry ?? '',
        allowNativeWebViewFallback: rt != null,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _bdmWidget = webWidget;
        _loadingBdm = false;
        _error = webWidget == null
            ? 'webview.sys.BDM 시스템 모듈이 설치되어 있지 않습니다.'
            : null;
      });
      return;
    }

    final rawSysId = bodockNormalizeNativeModuleId(widget.module.id);

    // First-party modules with complete native Dart UIs route directly to
    // BodockIntegratedModuleView on BOTH Web and Windows so they never fall
    // into incomplete .BDM scaffolds, raw JSON payloads, or "준비 중" stubs.
    if (bodockIsNativeIntegratedModule(widget.module.id)) {
      if (!widget.isWidgetMode) {
        if (mounted && seq == _loadSeq) {
          setState(() {
            _loadingBdm = false;
            _error = null;
            _bdmWidget = BodockIntegratedModuleView(
              manager: widget.manager,
              module: widget.module,
              initialParams: widget.initialParams,
              hideHeader: widget.hideHeader,
              onClose: widget.onClose,
            );
          });
        }
        return;
      }
      if (rawSysId == 'memo' || rawSysId == 'memodock') {
        if (mounted && seq == _loadSeq) {
          setState(() {
            _loadingBdm = false;
            _error = null;
            _bdmWidget = BodockMemoHomeWidget(manager: widget.manager);
          });
        }
        return;
      }
    }

    const nativeDartSysModules = <String>{'store', 'timetable'};
    final isSysModule =
        widget.module.layer == BodockLayer.sysmod &&
        !nativeDartSysModules.contains(rawSysId);

    if (kIsWeb && (rt == null || widget.module.isThirdParty)) {
      // Check if a downloaded .web.BDM / HTML module is persisted in browser IndexedDB/localStorage.
      final storedPayload = await bodockWebLoadModulePackage(widget.module.id);
      if (storedPayload != null && storedPayload.isNotEmpty) {
        try {
          final parsed = jsonDecode(storedPayload);
          if (parsed is Map) {
            final resolvedHtml = BodockModuleView.resolveWebStoredHtml(
              parsed,
              isWidgetMode: widget.isWidgetMode,
            );
            if (resolvedHtml != null) {
              if (mounted && seq == _loadSeq) {
                setState(() {
                  _loadingBdm = false;
                  _error = null;
                  _bdmWidget = SizedBox.expand(
                    child: bodockWebEmbedHtml(
                      resolvedHtml,
                      widget.isWidgetMode ? '${rawSysId}_widget' : rawSysId,
                    ),
                  );
                });
              }
              return;
            }
          }
        } catch (e) {
          debugPrint('[BodockModuleView] Failed to mount BDM web html for $rawSysId: $e');
        }
      }
    }

    if (rt == null) {
      // System modules are pure Dart / API-only (no external *.sys.mod web/iframe).
      // First-party & store modules run natively inside Bodock.
      final sysWebUrl = isSysModule ? widget.module.resolveWebModuleUrl() : '';
      final Widget resolvedWebWidget = isSysModule
          ? (sysWebUrl.isEmpty
              ? _buildSysModuleApiOnlyShell(rawSysId)
              : _buildSysModuleIframeShell(rawSysId))
          : BodockIntegratedModuleView(
              manager: widget.manager,
              module: widget.module,
              initialParams: widget.initialParams,
              hideHeader: widget.hideHeader,
              onClose: widget.onClose,
            );
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loadingBdm = false;
          _error = null;
          _bdmWidget = resolvedWebWidget;
        });
      }
      return;
    }

    if (isSysModule) {
      final webUrl = widget.module.resolveWebModuleUrl();
      if (webUrl.isEmpty) {
        if (!mounted || seq != _loadSeq) return;
        setState(() {
          _loadingBdm = false;
          _error = null;
          _bdmWidget = _buildSysModuleApiOnlyShell(rawSysId);
        });
        return;
      }
      final displayTitle = (BodockModuleIds.canonicalize(widget.module.id) ==
                  'timetable' ||
              rawSysId == 'timetable')
          ? '컴시간 시간표'
          : bodockDisplayName(
              widget.module.id,
              fallback: widget.module.name.contains('Direct Comcigan')
                  ? '컴시간 시간표'
                  : widget.module.name,
            );
      final webWidget = await _delegateToWebViewSysMod(
        rt: rt,
        url: webUrl,
        html: '',
        title: displayTitle,
        spanX: effectiveSpanX,
        spanY: effectiveSpanY,
        widgetEntry: widget.module.widget?.entry ?? '',
        allowNativeWebViewFallback: true,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loadingBdm = false;
        _error = null;
        _bdmWidget = webWidget != null
            ? _buildSysModuleNativeHostShell(
                rawSysId,
                Expanded(child: webWidget),
              )
            : _buildSysModuleWebFallbackShell(rawSysId, webUrl);
      });
      return;
    }

    String? resolvedId = rt.resolveInstalledModuleId(widget.module.id);
    if (resolvedId == null && widget.module.isBdmPackage) {
      try {
        final staged = await widget.manager.ensureBdmStagedForExecution(
          widget.module,
        );
        if (staged) {
          resolvedId = rt.resolveInstalledModuleId(widget.module.id);
        }
      } catch (e) {
        debugPrint(
          '[BodockModuleView] .BDM staging failed for ${widget.module.id}: $e',
        );
        if (bodockIsNativeIntegratedModule(widget.module.id)) {
          if (mounted && seq == _loadSeq) {
            setState(() {
              _loadingBdm = false;
              _error = null;
              _bdmWidget = BodockIntegratedModuleView(
                manager: widget.manager,
                module: widget.module,
                initialParams: widget.initialParams,
              );
            });
          }
          return;
        }
        if (mounted && seq == _loadSeq) {
          setState(() {
            _loadingBdm = false;
            _error = bodockSanitizeDisplayText(
              '${kIsWeb ? '웹 ' : ''}.BDM 모듈(${widget.module.id}) 준비 실패: ${BodockErrorSanitizer.sanitize(e)}',
            );
          });
        }
        return;
      }
    }
    if (resolvedId == null) {
      if (kIsWeb && !widget.module.isBdmPackage) {
        if (mounted && seq == _loadSeq) {
          setState(() {
            _loadingBdm = false;
            _error = null;
            _bdmWidget = BodockIntegratedModuleView(
              manager: widget.manager,
              module: widget.module,
              initialParams: widget.initialParams,
              hideHeader: widget.hideHeader,
              onClose: widget.onClose,
            );
          });
        }
        return;
      }
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loadingBdm = false;
          _error = '모듈(${widget.module.id})의 .BDM 패키지가 설치되어 있지 않습니다.';
        });
      }
      return;
    }

    final rec = rt.abStore.getRecord(resolvedId);
    if (rec == null || !rec.enabled) {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loadingBdm = false;
          _error = '모듈($resolvedId)이 비활성화되어 있거나 설치 기록이 없습니다.';
        });
      }
      return;
    }

    final resolvedTier = BodockTier.fromString(rec.tier);
    if (widget.isWidgetMode && resolvedTier == BodockTier.system) {
      return;
    }

    final activeSha = rec.activeSha256;
    if (!forceReload && _bdmWidget != null && activeSha == _bdmLoadedSha) {
      return;
    }

    if (mounted && seq == _loadSeq) {
      setState(() {
        _loadingBdm = true;
        _error = null;
      });
    }

    try {
      final kind = BodockModKind.fromTier(rec.tier);
      if (kind == BodockModKind.web) {
        final raw = await rt.abStore.readActiveBytecode(
          resolvedId,
          masterKey: rt.masterKey,
        );
        if (!mounted || seq != _loadSeq) return;
        if (raw == null || raw.isEmpty) {
          setState(() {
            _loadingBdm = false;
            _error = '웹 모듈($resolvedId) 페이로드가 비어 있습니다.';
          });
          return;
        }
        final text = utf8.decode(raw, allowMalformed: true).trim();
        final rawModuleUrl = widget.module.url?.trim() ?? '';
        String url = BodockModuleManager.isWebBdmArchiveUrl(rawModuleUrl)
            ? ''
            : rawModuleUrl;
        String html = '';
        String title =
            widget.initialParams['title']?.toString() ?? widget.module.name;
        String widgetEntry = widget.module.widget?.entry ?? '';
        if (text.startsWith('{')) {
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            if (decoded['url'] != null &&
                decoded['url'].toString().trim().isNotEmpty) {
              url = decoded['url'].toString().trim();
            }
            if (decoded['html'] != null &&
                decoded['html'].toString().trim().isNotEmpty) {
              html = decoded['html'].toString();
            }
            if (widget.isWidgetMode &&
                decoded['widgetHtml'] != null &&
                decoded['widgetHtml'].toString().trim().isNotEmpty) {
              html = decoded['widgetHtml'].toString();
            }
            if (decoded['title'] != null &&
                decoded['title'].toString().trim().isNotEmpty) {
              title = decoded['title'].toString().trim();
            }
            if (decoded['widgetEntry'] != null &&
                decoded['widgetEntry'].toString().trim().isNotEmpty) {
              widgetEntry = decoded['widgetEntry'].toString().trim();
            }
          }
        } else if (text.startsWith('http://') || text.startsWith('https://')) {
          url = text;
        } else if (text.startsWith('<!DOCTYPE') ||
            text.startsWith('<html') ||
            text.startsWith('<')) {
          html = text;
        }

        if (BodockModuleManager.isWebBdmArchiveUrl(url)) {
          url = '';
        }
        if (html.isEmpty && url.isEmpty) {
          if (mounted && seq == _loadSeq) {
            setState(() {
              _loadingBdm = false;
              _error = '웹 모듈($resolvedId)의 시작 HTML 또는 실행 URL을 찾을 수 없습니다.';
            });
          }
          return;
        }

        Widget? webWidget;
        if (!kIsWeb && widget.isWidgetMode && (html.isNotEmpty || url.isNotEmpty)) {
          webWidget = BodockDesktopWebWidgetHost(
            key: ValueKey('bodock_desktop_web_widget_${widget.module.id}'),
            manager: widget.manager,
            module: widget.module,
            html: html,
            url: url,
            spanX: effectiveSpanX,
            spanY: effectiveSpanY,
          );
        } else {
          webWidget = await _delegateToWebViewSysMod(
            rt: rt,
            url: url,
            html: html,
            title: title,
            spanX: effectiveSpanX,
            spanY: effectiveSpanY,
            widgetEntry: widgetEntry,
            allowNativeWebViewFallback: true,
          );
        }

        if (!mounted || seq != _loadSeq) return;
        setState(() {
          _bdmWidget = webWidget;
          _bdmLoadedSha = webWidget != null ? activeSha : null;
          _loadingBdm = false;
          _error = webWidget == null
              ? 'webview.sys.BDM 시스템 모듈이 설치되어 있지 않습니다.'
              : null;
        });
        return;
      }

      if (forceReload) {
        rt.unload(resolvedId);
      }
      final pkgName = resolvedId.replaceAll('-', '_');
      final libUri = widget.module.entryLibrary ?? 'package:$pkgName/main.dart';
      final built = widget.isWidgetMode
          ? await rt.buildModuleHomeWidget(
              moduleId: resolvedId,
              libraryUri: libUri,
              entryFunction: widget.module.widget?.entry ?? 'buildWidget',
              spanX: effectiveSpanX,
              spanY: effectiveSpanY,
            )
          : await rt.buildModuleWidget(
              moduleId: resolvedId,
              libraryUri: libUri,
              entryFunction: 'buildRoot',
            );

      if (!mounted || seq != _loadSeq) return;
      if (built != null) {
        setState(() {
          _bdmWidget = built;
          _bdmLoadedSha = activeSha;
          _loadingBdm = false;
          _error = null;
        });
      } else if (widget.isWidgetMode &&
          bodockIsNativeIntegratedModule(widget.module.id)) {
        // Fallback cleanly to native integrated UI when a remote .flutter.BDM
        // omits an exported `buildWidget` entrypoint.
        setState(() {
          _bdmWidget = (rawSysId == 'memo' || rawSysId == 'memodock')
              ? BodockMemoHomeWidget(manager: widget.manager)
              : BodockIntegratedModuleView(
                  manager: widget.manager,
                  module: widget.module,
                  initialParams: widget.initialParams,
                  hideHeader: true,
                  onClose: widget.onClose,
                );
          _bdmLoadedSha = activeSha;
          _loadingBdm = false;
          _error = null;
        });
      } else {
        final rtErr = rt.lastErrorFor(resolvedId);
        final detail = (rtErr != null && rtErr.isNotEmpty)
            ? '모듈($resolvedId) 실행 오류: $rtErr'
            : '모듈($resolvedId)이 유효한 Flutter 위젯을 반환하지 않았습니다.';
        debugPrint('[BodockModuleView] $detail');
        setState(() {
          _loadingBdm = false;
          _error = bodockSanitizeDisplayText(detail);
        });
      }
    } catch (e) {
      debugPrint('[BodockModuleView] .BDM load failed for $resolvedId: $e');
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loadingBdm = false;
          _error = bodockSanitizeDisplayText(
            '모듈($resolvedId) 로드 실패: ${BodockErrorSanitizer.sanitize(e)}',
          );
        });
      }
    }
  }

  Widget _buildSysModuleHeader(String rawId) {
    if (kIsWeb) return const SizedBox.shrink();
    final canonical = BodockModuleIds.canonicalize(widget.module.id);
    final isTimetable = canonical == 'timetable' || rawId == 'timetable';
    final displayTitle = isTimetable
        ? '컴시간 시간표'
        : bodockDisplayName(
            widget.module.id,
            fallback: widget.module.name.contains('Direct Comcigan')
                ? '컴시간 시간표'
                : widget.module.name,
          );
    final subtitle = isTimetable
        ? '컴시간·나이스 실시간 주간/오늘 시간표'
        : (widget.module.description.trim().isNotEmpty
            ? widget.module.description
            : 'Bodock 시스템 모듈');

    final canMaximize = kIsWeb && bodockWebSupportsFullscreen();
    return BodockCustomTitleBar(
      title: displayTitle,
      subtitle: subtitle,
      leading: BodockPluginLogo(moduleId: widget.module.id, size: 22),
      isMaximized: kIsWeb && bodockWebIsFullscreen(),
      showMaximize: canMaximize,
      onToggleMaximize: canMaximize
          ? () {
              unawaited(bodockWebToggleFullscreen().then((_) {
                if (mounted) setState(() {});
              }));
            }
          : null,
      onClose: () {
        if (widget.onClose != null) {
          widget.onClose!();
          return;
        }
        Navigator.of(context, rootNavigator: true).maybePop();
      },
    );
  }

  Widget _buildSysModuleNativeHostShell(String rawId, Widget body) {
    return ColoredBox(
      color: BodockSurfaceTokens.bg,
      child: Column(
        children: [
          if (!widget.hideHeader) _buildSysModuleHeader(rawId),
          body,
        ],
      ),
    );
  }

  Widget _buildSysModuleApiOnlyShell(String rawId) {
    final displayTitle = bodockDisplayName(
      widget.module.id,
      fallback: widget.module.name.isNotEmpty ? widget.module.name : rawId,
    );
    return _buildSysModuleNativeHostShell(
      rawId,
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              key: const Key('bodock_sysmod_api_only_card'),
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: BodockSurfaceTokens.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: BodockSurfaceTokens.outline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BodockPluginLogo(moduleId: widget.module.id, size: 52),
                  const SizedBox(height: 16),
                  Text(
                    displayTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '이 시스템 모듈은 보독 커널 내부 Dart API 전용 서비스로 동작합니다.\n별도 외부 웹 페이지나 iframe 없이 다른 모듈에서 IPC로 호출됩니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Text(
                      'API 모듈 ID: ${widget.module.id}',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.accent,
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSysModuleWebFallbackShell(String rawId, String webUrl) {
    final canonical = BodockModuleIds.canonicalize(widget.module.id);
    final isTimetable = canonical == 'timetable' || rawId == 'timetable';
    final displayTitle = isTimetable
        ? '컴시간 시간표'
        : bodockDisplayName(
            widget.module.id,
            fallback: widget.module.name.contains('Direct Comcigan')
                ? '컴시간 시간표'
                : widget.module.name,
          );

    return _buildSysModuleNativeHostShell(
      rawId,
      Expanded(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: BodockSurfaceTokens.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: BodockSurfaceTokens.outline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BodockPluginLogo(moduleId: widget.module.id, size: 56),
                  const SizedBox(height: 16),
                  Text(
                    displayTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '이 시스템 모듈은 웹 모듈(.sys.mod)로 제공됩니다.\n내장 웹뷰를 초기화할 수 없어 외부 브라우저로 열 수 있습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: SelectableText(
                      webUrl,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: BodockSurfaceTokens.accent,
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const Key('bodock_sysmod_open_browser_button'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BodockSurfaceTokens.accent,
                          foregroundColor: BodockSurfaceTokens.onAccent,
                          minimumSize: const Size(168, 48),
                        ),
                        onPressed: () {
                          final bridge = (widget.evcRuntime ?? widget.manager.evcRuntime)?.bridge;
                          if (bridge != null) {
                            unawaited(bridge.osOpenUrl(webUrl));
                          }
                        },
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('브라우저에서 열기'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.textPrimary,
                          side: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                          minimumSize: const Size(120, 48),
                        ),
                        onPressed: () => _loadModule(forceReload: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('다시 시도'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSysModuleIframeShell(String rawId) {
    return ColoredBox(
      color: BodockColors.background,
      child: Column(
        children: [
          if (!widget.hideHeader) _buildSysModuleHeader(rawId),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(
                  color: BodockColors.surface,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: BodockColors.cyan,
                        ),
                        SizedBox(height: 12),
                        Text(
                          '시간표 모듈을 불러오는 중…',
                          style: TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: bodockWebEmbedIframe(
                    widget.module.resolveWebModuleUrl(),
                    rawId,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final hasMaterial =
        context.findAncestorWidgetOfExactType<Material>() != null;
    if (hasMaterial) return child;
    return Material(
      type: MaterialType.transparency,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isWidgetMode &&
        widget.module.resolvedTier == BodockTier.system) {
      return const SizedBox.shrink();
    }

    if (_bdmWidget != null) {
      void handleEsc() {
        if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
        final route = ModalRoute.of(context);
        if (route != null && !route.isCurrent) return;
        if (Navigator.of(context, rootNavigator: true).canPop()) return;
        if (widget.onClose != null) {
          widget.onClose!();
          return;
        }
        Navigator.of(context, rootNavigator: true).maybePop();
      }

      return _wrapMaterialHost(
        context,
        Focus(
          autofocus: !widget.isWidgetMode,
          onKeyEvent: (_, event) {
            if (event.logicalKey != LogicalKeyboardKey.escape) {
              return KeyEventResult.ignored;
            }
            if (BodockModalOverlayRegistry.instance.isEscapeBlocked) {
              BodockModalOverlayRegistry.instance.noteBlockedEscape();
              return KeyEventResult.handled;
            }
            final route = ModalRoute.of(context);
            if (route != null && !route.isCurrent) {
              return KeyEventResult.handled;
            }
            if (Navigator.of(context, rootNavigator: true).canPop()) {
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent) {
              handleEsc();
            }
            return KeyEventResult.handled;
          },
          child: _bdmWidget!,
        ),
      );
    }

    if (_loadingBdm) {
      return const ColoredBox(
        color: BodockSurfaceTokens.bg,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(
                strokeWidth: 2.5,
                color: BodockSurfaceTokens.accent,
              ),
              SizedBox(height: 12),
              Text(
                '모듈을 여는 중…',
                style: TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _wrapMaterialHost(
      context,
      Container(
        color:
            widget.isWidgetMode ? Colors.transparent : BodockColors.background,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!kIsWeb && !widget.isWidgetMode && !widget.hideHeader)
              BodockCustomTitleBar(
                title: bodockDisplayName(
                  widget.module.id,
                  fallback: widget.module.name,
                ),
                subtitle: bodockSanitizeDisplayText(widget.module.description, fallback: ''),
                leading: BodockPluginLogo(
                  moduleId: widget.module.id,
                  size: 22,
                ),
                showMaximize: false,
                onClose: () {
                  if (widget.onClose != null) {
                    widget.onClose!();
                    return;
                  }
                  Navigator.of(context, rootNavigator: true).maybePop();
                },
              ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(widget.isWidgetMode ? 12 : 20),
                child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BodockPluginLogo(
                      moduleId: widget.module.id,
                      size: widget.isWidgetMode ? 36 : 52,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error != null
                          ? bodockSanitizeDisplayText(_error)
                          : '모듈(${widget.module.id})을 불러오는 중입니다.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => _loadModule(forceReload: true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BodockColors.cyan,
                        side: const BorderSide(color: BodockColors.border),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('다시 시도'),
                    ),
                  ],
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

/// Desktop host for `.web.BDM` home widgets (e.g. Codock '오늘의 요약 위젯').
///
/// Bridges `window.BodockSDK` / `window.BodockBridge` calls from the native
/// WebView to [BodockModuleManager] & [BodockSyscalls], enforces a load timeout,
/// and guards against widgets remaining stuck on loading placeholder text
/// (`"위젯 데이터를 불러오는 중..."`) by transitioning cleanly to an empty/error
/// state with a retry button.
class BodockDesktopWebWidgetHost extends StatefulWidget {
  const BodockDesktopWebWidgetHost({
    super.key,
    required this.manager,
    required this.module,
    this.html = '',
    this.url = '',
    this.spanX = 2,
    this.spanY = 2,
    this.controller,
    this.widgetId = 'default',
    this.isWidgetMode = true,
    this.loadTimeout = const Duration(seconds: 10),
    this.dataWatchdogTimeout = const Duration(seconds: 8),
    this.onOpenModule,
    this.onClose,
    this.onRefresh,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final String html;
  final String url;
  final int spanX;
  final int spanY;
  final String widgetId;
  final bool isWidgetMode;
  final BodockNativeWebViewController? controller;
  final Duration loadTimeout;
  final Duration dataWatchdogTimeout;
  final VoidCallback? onOpenModule;
  final VoidCallback? onClose;
  final VoidCallback? onRefresh;

  /// Builds the full Codock Track CB compatible JS bridge shim for desktop web widgets.
  static String buildBridgeShimScript({
    required String moduleId,
    String widgetId = 'default',
    int spanX = 2,
    int spanY = 2,
    bool isWidgetMode = true,
    BodockHostMode hostMode = BodockHostMode.bodockHost,
    Map<String, bool>? capabilities,
  }) {
    final safeModId = jsonEncode(moduleId);
    final safeWidgetId = jsonEncode(widgetId.trim().isEmpty ? 'default' : widgetId.trim());
    final safeSpanX = spanX < 1 ? 1 : spanX;
    final safeSpanY = spanY < 1 ? 1 : spanY;
    final safeHostMode = jsonEncode(hostMode.id);
    final safeCapabilitiesJson = jsonEncode(capabilities ?? hostMode.defaultCapabilities);
    return '''
(function() {
  window.__BODOCK_WIDGET_MODE__ = ${isWidgetMode ? 'true' : 'false'};
  window.__BODOCK_MODULE_ID__ = $safeModId;
  window.__BODOCK_WIDGET_ID__ = $safeWidgetId;
  window.__BODOCK_WIDGET_SPAN_X__ = $safeSpanX;
  window.__BODOCK_WIDGET_SPAN_Y__ = $safeSpanY;
  window.__BODOCK_HOST_MODE__ = $safeHostMode;
  window.__BODOCK_CAPABILITIES__ = $safeCapabilitiesJson;

  if (window.__bodockDesktopWidgetBridgeReady) return;
  window.__bodockDesktopWidgetBridgeReady = true;

  var _memStore = {};
  var _safeStorage = (function() {
    try {
      var probe = '__bodock_probe__';
      window.localStorage.setItem(probe, '1');
      window.localStorage.removeItem(probe);
      return window.localStorage;
    } catch (_) {
      return {
        getItem: function(k) { return Object.prototype.hasOwnProperty.call(_memStore, k) ? _memStore[k] : null; },
        setItem: function(k, v) { _memStore[k] = String(v); },
        removeItem: function(k) { delete _memStore[k]; },
        clear: function() { _memStore = {}; }
      };
    }
  })();
  window.__bodockSafeStorage = _safeStorage;

  var _pending = {};
  var _seq = 1;
  var _resizeListeners = [];
  var _currentSize = { spanX: $safeSpanX, spanY: $safeSpanY };
  var _allowedSchemes = { 'https:': 1, 'http:': 1, 'mailto:': 1, 'bodock:': 1, 'boardest:': 1 };

  function _isAllowedUrl(raw) {
    try {
      var s = String(raw || '').trim();
      if (!s) return false;
      var u = new URL(s);
      return !!_allowedSchemes[String(u.protocol || '').toLowerCase()];
    } catch (_) {
      return /^(https?|mailto|bodock|boardest):/i.test(String(raw || '').trim());
    }
  }

  function _send(namespace, method, params) {
    return new Promise(function(resolve, reject) {
      var id = 'dw_' + (_seq++);
      var timer = setTimeout(function() {
        if (_pending[id]) {
          delete _pending[id];
          reject(new Error('timeout'));
        }
      }, 6000);
      _pending[id] = {
        resolve: function(v) { clearTimeout(timer); resolve(v); },
        reject: function(e) { clearTimeout(timer); reject(e); }
      };
      var payload = JSON.stringify({
        id: id,
        moduleId: $safeModId,
        namespace: namespace,
        method: method,
        params: params || {}
      });
      if (window.__BODOCK_WEBVIEW_BRIDGE__ && typeof window.__BODOCK_WEBVIEW_BRIDGE__.postMessage === 'function') {
        window.__BODOCK_WEBVIEW_BRIDGE__.postMessage(payload);
      } else if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(payload);
      } else if (window.BodockNativeChannel && window.BodockNativeChannel.postMessage) {
        window.BodockNativeChannel.postMessage(payload);
      } else {
        clearTimeout(timer);
        delete _pending[id];
        resolve(null);
      }
    });
  }

  window.__bodockResolve = function(id, responseJson) {
    var entry = _pending[id];
    if (!entry) return;
    delete _pending[id];
    try {
      var data = typeof responseJson === 'string' ? JSON.parse(responseJson) : responseJson;
      if (data && data.ok === false) entry.reject(new Error(data.error || 'IPC error'));
      else entry.resolve(data && data.data !== undefined ? data.data : data);
    } catch (e) {
      entry.reject(e);
    }
  };

  window.addEventListener('bodock:widget-resize', function(ev) {
    if (ev && ev.detail) {
      _currentSize = {
        spanX: Number(ev.detail.spanX || _currentSize.spanX || 2),
        spanY: Number(ev.detail.spanY || _currentSize.spanY || 2)
      };
      for (var i = 0; i < _resizeListeners.length; i++) {
        try { _resizeListeners[i](Object.assign({}, _currentSize)); } catch (err) { console.debug('[bodock-bridge] resize listener error:', err); }
      }
    }
  });

  if (!window.__BODOCK_WEBVIEW_BRIDGE__ || typeof window.__BODOCK_WEBVIEW_BRIDGE__ !== 'object') {
    var _nativePost = (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function')
      ? function(p) { window.chrome.webview.postMessage(p); }
      : ((window.BodockNativeChannel && typeof window.BodockNativeChannel.postMessage === 'function')
          ? function(p) { window.BodockNativeChannel.postMessage(p); }
          : null);
    if (_nativePost) {
      window.__BODOCK_WEBVIEW_BRIDGE__ = { postMessage: _nativePost };
    }
  }

  var sdk = (window.BodockSDK && typeof window.BodockSDK === 'object') ? window.BodockSDK : {};
  sdk.__injected = true;
  sdk.version = sdk.version || '2.0.0';
  sdk.moduleId = $safeModId;
  sdk.hostMode = $safeHostMode;
  sdk._send = _send;
  sdk.capabilities = Object.assign({}, $safeCapabilitiesJson, sdk.capabilities || {});
  sdk.can = function(feature) {
    var f = String(feature || '').trim();
    if (!f) return false;
    var caps = sdk.capabilities || {};
    if (Object.prototype.hasOwnProperty.call(caps, f)) return !!caps[f];
    var lower = f.toLowerCase();
    if (Object.prototype.hasOwnProperty.call(caps, lower)) return !!caps[lower];
    var dot = lower.indexOf('.');
    if (dot > 0) {
      var ns = lower.substring(0, dot);
      if (Object.prototype.hasOwnProperty.call(caps, ns)) return !!caps[ns];
    }
    return sdk.hostMode === 'full';
  };
  function _hostUnavailable(feature) {
    return Promise.resolve({
      ok: false,
      code: 'E_HOST_API_UNAVAILABLE',
      error: 'E_HOST_API_UNAVAILABLE',
      feature: feature,
      hostMode: sdk.hostMode,
      message: '이 기능은 Standalone 앱에서 사용할 수 없습니다.'
    });
  }

  var toastFn = function(message, level) {
    return _send('toast', 'show', { message: String(message == null ? '' : message), level: level || 'info' });
  };
  toastFn.show = toastFn;
  sdk.toast = toastFn;

  sdk.school = Object.assign({
    getProfile: function() { if (!sdk.can('school')) return _hostUnavailable('school.getProfile'); return _send('school', 'getProfile', {}); }
  }, sdk.school || {});

  sdk.neis = Object.assign({
    getMeal: function(o) { if (!sdk.can('neis')) return _hostUnavailable('neis.getMeal'); return _send('neis', 'getMeal', o || {}); },
    getMonthMeals: function(o) { if (!sdk.can('neis')) return _hostUnavailable('neis.getMonthMeals'); return _send('neis', 'getMonthMeals', o || {}); },
    getSchedule: function(o) { if (!sdk.can('neis')) return _hostUnavailable('neis.getSchedule'); return _send('neis', 'getSchedule', o || {}); }
  }, sdk.neis || {});

  sdk.timetable = Object.assign({
    getToday: function(o) { if (!sdk.can('timetable')) return _hostUnavailable('timetable.getToday'); return _send('timetable', 'getToday', o || {}); },
    getWeek: function(o) { if (!sdk.can('timetable')) return _hostUnavailable('timetable.getWeek'); return _send('timetable', 'getWeek', o || {}); }
  }, sdk.timetable || {});

  sdk.kv = Object.assign({
    get: function(key) { return _send('kv', 'get', { key: key }); },
    set: function(key, value) { return _send('kv', 'set', { key: key, value: value }); },
    remove: function(key) { return _send('kv', 'remove', { key: key }); }
  }, sdk.kv || {});

  sdk.storage = Object.assign({
    get: function(key) { return _send('storage', 'get', { key: key }); },
    set: function(key, value) { return _send('storage', 'set', { key: key, value: value }); },
    remove: function(key) { return _send('storage', 'remove', { key: key }); },
    clear: function() { return _send('storage', 'clear', {}); }
  }, sdk.storage || {});

  sdk.theme = Object.assign({
    get: function() { return _send('theme', 'get', {}); }
  }, sdk.theme || {});

  sdk.ui = Object.assign({
    close: function() { return _send('ui', 'close', {}); },
    toast: function(message, level) { return toastFn(message, level); }
  }, sdk.ui || {});

  sdk.widget = Object.assign({
    id: $safeWidgetId,
    isWidgetMode: ${isWidgetMode ? 'true' : 'false'},
    getSize: function() { return Object.assign({}, _currentSize); },
    onResize: function(cb) {
      if (typeof cb === 'function') _resizeListeners.push(cb);
      return function() {
        var idx = _resizeListeners.indexOf(cb);
        if (idx >= 0) _resizeListeners.splice(idx, 1);
      };
    },
    openApp: function(params) { return _send('widget', 'openApp', params || {}); },
    requestRefresh: function() { return _send('widget', 'requestRefresh', {}); }
  }, sdk.widget || {});

  sdk.os = Object.assign({
    openUrl: function(url) {
      if (!_isAllowedUrl(url)) return Promise.resolve(false);
      return _send('os', 'openUrl', { url: String(url).trim() });
    },
    openDeepLink: function(url, fallbackUrl) {
      var target = _isAllowedUrl(url) ? String(url).trim() : (_isAllowedUrl(fallbackUrl) ? String(fallbackUrl).trim() : '');
      if (!target) return Promise.resolve(false);
      return _send('os', 'openDeepLink', {
        url: target,
        fallbackUrl: _isAllowedUrl(fallbackUrl) ? String(fallbackUrl).trim() : ''
      });
    }
  }, sdk.os || {});

  window.BodockSDK = sdk;
})();
''';
  }

  /// JS snippet that inspects whether the widget DOM is still stuck on a
  /// loading placeholder string (e.g., Codock's default `'위젯 데이터를 불러오는 중...'`).
  static const String kStuckLoadingCheckScript = '''
(function() {
  try {
    var statusEl = document.querySelector('[data-comp-id="widget_status"], #widget_status');
    var statusText = statusEl ? (statusEl.textContent || '').trim() : '';
    var bodyText = (document.body && document.body.innerText ? document.body.innerText : '').trim();
    var hay = statusText || bodyText;
    if (!hay) return 'empty';
    if (hay.indexOf('위젯 데이터를 불러오는 중') !== -1 || hay === '불러오는 중...' || hay === '불러오는 중…') {
      return 'stuck';
    }
    return 'ready';
  } catch (_) {
    return 'ready';
  }
})()
''';

  @override
  State<BodockDesktopWebWidgetHost> createState() =>
      _BodockDesktopWebWidgetHostState();
}

class _BodockDesktopWebWidgetHostState
    extends State<BodockDesktopWebWidgetHost> {
  late final BodockNativeWebViewController _controller;
  late final bool _ownsController;
  Timer? _dataWatchdogTimer;
  String? _fallbackMessage;
  bool _isFallbackError = false;
  int _reloadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? BodockNativeWebViewController();
  }

  @override
  void dispose() {
    _dataWatchdogTimer?.cancel();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  String _buildBridgeShimScript() {
    return BodockDesktopWebWidgetHost.buildBridgeShimScript(
      moduleId: widget.module.id,
      widgetId: widget.widgetId,
      spanX: widget.spanX,
      spanY: widget.spanY,
      isWidgetMode: widget.isWidgetMode,
      hostMode: widget.manager.hostMode,
    );
  }

  void _onPageFinished(String _) {
    unawaited(_controller.evaluateJavascript(_buildBridgeShimScript()));
    if (widget.isWidgetMode) {
      _startDataWatchdog();
    }
  }

  void _startDataWatchdog() {
    _dataWatchdogTimer?.cancel();
    _dataWatchdogTimer = Timer(widget.dataWatchdogTimeout, () async {
      if (!mounted || _fallbackMessage != null) return;
      try {
        final raw = await _controller.evaluateJavascript(
          BodockDesktopWebWidgetHost.kStuckLoadingCheckScript,
        );
        if (!mounted || _fallbackMessage != null) return;
        final normalized = (raw ?? '').replaceAll('"', '').trim().toLowerCase();
        if (normalized == 'stuck' || normalized == 'empty') {
          setState(() {
            _isFallbackError = false;
            _fallbackMessage = '표시할 위젯 데이터가 없습니다.';
          });
        }
      } catch (e) {
        debugPrint(
          '[BodockModuleView] widget data watchdog probe failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
        if (!mounted || _fallbackMessage != null) return;
        setState(() {
          _isFallbackError = true;
          _fallbackMessage = '위젯 데이터를 불러오지 못했습니다.';
        });
      }
    });
  }

  Future<void> _handleJsMessage(String rawMessage) async {
    String reqId = '';
    try {
      final decoded = jsonDecode(rawMessage);
      if (decoded is! Map) return;
      reqId = (decoded['id'] ?? '').toString();
      final ns = (decoded['namespace'] ?? '').toString().trim().toLowerCase();
      final method = (decoded['method'] ?? '').toString().trim();
      final params = decoded['params'] is Map
          ? Map<String, dynamic>.from(decoded['params'] as Map)
          : const <String, dynamic>{};

      dynamic data;
      switch (ns) {
        case 'school':
          data = <String, dynamic>{
            'schoolName': widget.manager.schoolName,
            'grade': widget.manager.grade,
            'classNo': widget.manager.classNo,
            'role': widget.manager.userRole,
          };
          break;
        case 'timetable':
          if (method == 'getWeek') {
            data = await widget.manager.syscalls
                .ipcCall('timetable', 'getTimetable', params)
                .timeout(
                  const Duration(seconds: 6),
                  onTimeout: () => widget.manager.cachedTodayTimetable ??
                      const <String, dynamic>{'periods': <dynamic>[]},
                );
          } else {
            data = widget.manager.cachedTodayTimetable ??
                const <String, dynamic>{'periods': <dynamic>[]};
          }
          break;
        case 'neis':
          if (method == 'getMonthMeals' || method == 'getSchedule') {
            data = await widget.manager.syscalls
                .ipcCall('neis', method, params)
                .timeout(
                  const Duration(seconds: 6),
                  onTimeout: () => const <String, dynamic>{},
                );
          } else {
            data = widget.manager.cachedTodayMeal ??
                const <String, dynamic>{'dishes': <dynamic>[]};
          }
          break;
        case 'kv':
        case 'storage':
          final key = (params['key'] ?? '').toString();
          if (method == 'get') {
            data = key.isEmpty
                ? null
                : await widget.manager.syscalls
                    .kvGet(widget.module.id, key)
                    .timeout(const Duration(seconds: 4), onTimeout: () => null);
          } else if (method == 'set' && key.isNotEmpty) {
            await widget.manager.syscalls
                .kvSet(widget.module.id, key, params['value'])
                .timeout(const Duration(seconds: 4), onTimeout: () {});
            data = true;
          } else if (method == 'remove' && key.isNotEmpty) {
            await widget.manager.syscalls
                .kvRemove(widget.module.id, key)
                .timeout(const Duration(seconds: 4), onTimeout: () {});
            data = true;
          } else if (method == 'clear') {
            await widget.manager.syscalls
                .kvClear(widget.module.id)
                .timeout(const Duration(seconds: 4), onTimeout: () {});
            data = true;
          }
          break;
        case 'theme':
          data = const <String, dynamic>{'mode': 'dark'};
          break;
        case 'toast':
          final msg = (params['message'] ?? '').toString().trim();
          if (msg.isNotEmpty && mounted) {
            final messenger = ScaffoldMessenger.maybeOf(context);
            messenger
              ?..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(msg)));
          }
          data = true;
          break;
        case 'ui':
          if (method == 'close') {
            widget.onClose?.call();
          }
          data = true;
          break;
        case 'widget':
          if (method == 'openApp') {
            widget.onOpenModule?.call();
          } else if (method == 'requestRefresh') {
            if (widget.onRefresh != null) {
              widget.onRefresh!.call();
            } else {
              _handleRetry();
            }
          }
          data = true;
          break;
        case 'os':
          final targetUrl = (params['url'] ?? '').toString().trim();
          final fallbackUrl = (params['fallbackUrl'] ?? '').toString().trim();
          if (method == 'openDeepLink') {
            data = await widget.manager.openDeepLink(
              targetUrl,
              fallbackUrl: fallbackUrl.isEmpty ? null : fallbackUrl,
            );
          } else if (method == 'openUrl') {
            final safeUrl = BodockUrlPolicy.sanitizeExternalUrl(targetUrl);
            if (safeUrl == null) {
              data = false;
            } else if (BodockUrlPolicy.isDeepLinkUrl(safeUrl)) {
              data = await widget.manager.openDeepLink(safeUrl);
            } else {
              data = await widget.manager.openExternalUrl(safeUrl);
            }
          } else {
            data = false;
          }
          break;
        default:
          data = null;
      }

      if (reqId.isNotEmpty) {
        final payload = jsonEncode(<String, dynamic>{'ok': true, 'data': data});
        await _controller.evaluateJavascript(
          'window.__bodockResolve && window.__bodockResolve(${jsonEncode(reqId)}, ${jsonEncode(payload)});',
        );
      }
    } catch (e) {
      if (reqId.isNotEmpty) {
        final payload =
            jsonEncode(<String, dynamic>{'ok': false, 'error': e.toString()});
        await _controller.evaluateJavascript(
          'window.__bodockResolve && window.__bodockResolve(${jsonEncode(reqId)}, ${jsonEncode(payload)});',
        );
      }
    }
  }

  void _handleWebError(String error) {
    _dataWatchdogTimer?.cancel();
    if (!mounted) return;
    void applyError() {
      if (!mounted) return;
      setState(() {
        _isFallbackError = true;
        _fallbackMessage = '위젯 데이터를 불러오지 못했습니다.';
      });
    }
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => applyError());
    } else {
      applyError();
    }
  }

  void _handleRetry() {
    _dataWatchdogTimer?.cancel();
    _controller.clearError();
    setState(() {
      _fallbackMessage = null;
      _isFallbackError = false;
      _reloadGeneration++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _fallbackMessage;
    if (fallback != null) {
      final title = bodockDisplayName(
        widget.module.id,
        fallback: widget.module.name,
      );
      return Container(
        key: const Key('bodock_desktop_widget_fallback'),
        color: BodockSurfaceTokens.surface.withValues(alpha: 0.92),
        padding: const EdgeInsets.all(12),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _isFallbackError
                    ? Icons.error_outline_rounded
                    : Icons.inbox_rounded,
                size: 24,
                color: _isFallbackError
                    ? const Color(0xFFF59E0B)
                    : BodockSurfaceTokens.textSecondary,
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                fallback,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('bodock_desktop_widget_retry_button'),
                onPressed: _handleRetry,
                style: OutlinedButton.styleFrom(
                  foregroundColor: BodockColors.cyan,
                  side: const BorderSide(color: BodockColors.border),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('다시 시도'),
              ),
            ],
          ),
        ),
      );
    }

    final shimScript = _buildBridgeShimScript();
    return BodockNativeWebView(
      key: ValueKey('bodock_desktop_widget_wv_$_reloadGeneration'),
      controller: _controller,
      initialDocumentScripts: <String>[shimScript],
      initialHtml: widget.html.isNotEmpty
          ? bodockInjectWebWidgetHtmlPrelude(
              html: widget.html,
              moduleId: widget.module.id,
              widgetId: widget.widgetId,
              spanX: widget.spanX,
              spanY: widget.spanY,
              isWidgetMode: widget.isWidgetMode,
              hostMode: widget.manager.hostMode,
            )
          : null,
      initialUrl:
          widget.html.isEmpty && widget.url.isNotEmpty ? widget.url : null,
      baseUrl: widget.html.isNotEmpty && widget.url.isNotEmpty
          ? widget.url
          : null,
      loadTimeout: widget.loadTimeout,
      onPageFinished: _onPageFinished,
      onJsMessage: (msg) => unawaited(_handleJsMessage(msg)),
      onError: _handleWebError,
      onRetry: _handleRetry,
    );
  }
}
