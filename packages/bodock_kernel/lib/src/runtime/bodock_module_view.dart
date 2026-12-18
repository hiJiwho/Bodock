import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_native_webview.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../models/bodock_module.dart';
import '../models/bodock_native_modules.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_web_platform_stub.dart'
    if (dart.library.html) 'bodock_web_platform_web.dart';
import 'bodock_module_manager.dart';
import '../ui/bodock_integrated_module_view.dart';

/// Legacy compatibility alias for callers referencing [BodockRfwView].
/// All module execution is unified on `dart_eval` (`.BDM`), including `webview.sys.BDM`.
typedef BodockRfwView = BodockModuleView;

/// Pure Layer 0 module renderer unified on `dart_eval` (`.sys.BDM` / `.flutter.BDM`).
///
/// Even WebView hosting (`.web.BDM` / URL modules) is delegated to the
/// `webview.sys.BDM` system module — the kernel holds ZERO feature UI and
/// ZERO WebView chrome.
class BodockModuleView extends StatefulWidget {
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
    String? webviewSysId = rt?.resolveInstalledModuleId('webview');
    if (!kIsWeb &&
        allowNativeWebViewFallback &&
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
      return BodockNativeWebView(
        key: ValueKey('bodock_native_webview_fallback_${widget.module.id}'),
        initialHtml: html.isNotEmpty ? html : null,
        initialUrl: html.isEmpty && url.isNotEmpty ? url : null,
        baseUrl: html.isNotEmpty && url.isNotEmpty ? url : null,
      );
    }
    return null;
  }

  Future<void> _loadModule({bool forceReload = false}) async {
    if (widget.isWidgetMode &&
        widget.module.resolvedTier == BodockTier.system) {
      return;
    }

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
          'https://bodock.web.app';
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
      );
      if (!mounted) return;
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
    if (bodockIsNativeIntegratedModule(widget.module.id) &&
        !widget.isWidgetMode) {
      if (mounted) {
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
          if (parsed is Map && parsed['html'] is String && (parsed['html'] as String).trim().isNotEmpty) {
            if (mounted) {
              setState(() {
                _loadingBdm = false;
                _error = null;
                _bdmWidget = SizedBox.expand(
                  child: bodockWebEmbedHtml(parsed['html'] as String, rawSysId),
                );
              });
            }
            return;
          }
        } catch (_) {}
      }
    }

    if (rt == null) {

      // 2. System modules (*.sys.mod.bodock.753210.xyz) remain on sys domain;
      //    ALL first-party & store modules run natively inside fast.bodock (zero external basic.* link cards).
      final Widget resolvedWebWidget = isSysModule
          ? _buildSysModuleIframeShell(rawSysId)
          : BodockIntegratedModuleView(
              manager: widget.manager,
              module: widget.module,
              initialParams: widget.initialParams,
              hideHeader: widget.hideHeader,
              onClose: widget.onClose,
            );
      if (mounted) {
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
      );
      if (!mounted) return;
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
        if (mounted) {
          setState(() {
            _loadingBdm = false;
            _error = bodockSanitizeDisplayText(
              '${kIsWeb ? '웹 ' : ''}.BDM 모듈(${widget.module.id}) 준비 실패: $e',
            );
          });
        }
        return;
      }
    }
    if (resolvedId == null) {
      if (kIsWeb && !widget.module.isBdmPackage) {
        if (mounted) {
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
      if (mounted) {
        setState(() {
          _loadingBdm = false;
          _error = '모듈(${widget.module.id})의 .BDM 패키지가 설치되어 있지 않습니다.';
        });
      }
      return;
    }

    final rec = rt.abStore.getRecord(resolvedId);
    if (rec == null || !rec.enabled) {
      if (mounted) {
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

    if (mounted) {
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
        if (!mounted || raw == null || raw.isEmpty) {
          if (mounted) {
            setState(() {
              _loadingBdm = false;
              _error = '웹 모듈($resolvedId) 페이로드가 비어 있습니다.';
            });
          }
          return;
        }
        final text = utf8.decode(raw, allowMalformed: true).trim();
        String url = widget.module.url ?? 'https://bodock.web.app';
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

        final webWidget = await _delegateToWebViewSysMod(
          rt: rt,
          url: url,
          html: html,
          title: title,
          spanX: effectiveSpanX,
          spanY: effectiveSpanY,
          widgetEntry: widgetEntry,
          allowNativeWebViewFallback: true,
        );

        if (!mounted) return;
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

      if (!mounted) return;
      if (built != null) {
        setState(() {
          _bdmWidget = built;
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
      if (mounted) {
        setState(() {
          _loadingBdm = false;
          _error = bodockSanitizeDisplayText('모듈($resolvedId) 로드 실패: $e');
        });
      }
    }
  }

  Widget _buildSysModuleHeader(String rawId) {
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
            : 'Bo-dock 시스템 모듈');

    return Container(
      height: 56,
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          bottom: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 72),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                BodockPluginLogo(moduleId: widget.module.id, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: 8,
            child: SizedBox(
              width: 56,
              height: 56,
              child: IconButton(
                key: const Key('bodock_integrated_close_button'),
                tooltip: '닫기 (Esc)',
                iconSize: 22,
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.close_rounded,
                  color: BodockSurfaceTokens.textPrimary,
                ),
                onPressed: () {
                  if (widget.onClose != null) {
                    widget.onClose!();
                    return;
                  }
                  Navigator.of(context, rootNavigator: true).maybePop();
                },
              ),
            ),
          ),
        ],
      ),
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
            : 'Bo-dock 시스템 모듈');

    return ColoredBox(
      color: BodockColors.background,
      child: Column(
        children: [
          if (!widget.hideHeader)
            Container(
              height: 56,
              decoration: const BoxDecoration(
                color: BodockColors.surface,
                border: Border(
                  bottom: BorderSide(color: BodockColors.border),
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 72),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        BodockPluginLogo(moduleId: widget.module.id, size: 32),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockColors.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 8,
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: IconButton(
                        key: const Key('bodock_integrated_close_button'),
                        tooltip: '닫기 (Esc)',
                        iconSize: 22,
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.close_rounded,
                          color: BodockColors.textPrimary,
                        ),
                        onPressed: () {
                          if (widget.onClose != null) {
                            widget.onClose!();
                            return;
                          }
                          Navigator.of(context, rootNavigator: true).maybePop();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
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
        if (widget.onClose != null) {
          widget.onClose!();
          return;
        }
        Navigator.of(context, rootNavigator: true).maybePop();
      }

      return _wrapMaterialHost(
        context,
        CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): handleEsc,
          },
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                handleEsc();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: _bdmWidget!,
          ),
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
        padding: EdgeInsets.all(widget.isWidgetMode ? 12 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!widget.isWidgetMode && !widget.hideHeader)
              BodockModuleHeader(
                moduleId: widget.module.id,
                title: bodockDisplayName(
                  widget.module.id,
                  fallback: widget.module.name,
                ),
                subtitle: widget.module.description,
                onBack: () {
                  if (widget.onClose != null) {
                    widget.onClose!();
                    return;
                  }
                  Navigator.of(context, rootNavigator: true).maybePop();
                },
                trailing: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: IconButton(
                      key: const Key('bodock_integrated_close_button'),
                      tooltip: '닫기 (Esc)',
                      iconSize: 22,
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: BodockColors.textPrimary,
                      ),
                      onPressed: () {
                        if (widget.onClose != null) {
                          widget.onClose!();
                          return;
                        }
                        Navigator.of(context, rootNavigator: true).maybePop();
                      },
                    ),
                  ),
                ],
              ),
            Expanded(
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
          ],
        ),
      ),
    );
  }
}
