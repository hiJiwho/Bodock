import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../evc/bodock_native_webview.dart';

/// Port of Boardest's `TbpDhashEngine` adapted to
/// [BodockNativeWebViewController].
///
/// Injects JS into the mounted WebView (Windows WebView2 / macOS WKWebView /
/// Android / headless test evaluator) to automatically detect textbook page
/// changes via `window.Ui.now`, Canva slide counters, `window.ebook`,
/// multi-publisher DOM selectors, `location.hash`, iframe src/contents, and
/// fast body/image content hashing.
///
/// Communicates JS -> Dart using both `window.chrome.webview.postMessage(...)`
/// (Windows WebView2) and `window.<jsChannelName>.postMessage(...)`
/// (`webview_flutter`, defaulting to `BodockNativeChannel`).
class BodockTbpDhashEngine {
  BodockTbpDhashEngine({
    required this.onDhashChanged,
    this.onWebContextMenu,
    this.onNavigationRequested,
    this.onDownloadRequested,
    this.jsChannelName = 'BodockNativeChannel',
    this.pollingInterval = const Duration(milliseconds: 300),
    this.isWebOverride,
  });

  final void Function(String dHash) onDhashChanged;
  final void Function(double rx, double ry)? onWebContextMenu;
  final void Function(bool isNext)? onNavigationRequested;
  final void Function(String url, String filename)? onDownloadRequested;
  final String jsChannelName;
  final Duration pollingInterval;
  final bool? isWebOverride;

  BodockNativeWebViewController? _controller;
  String _currentDhash = '';
  int? _lastDetectedPage;
  int? get lastDetectedPage => _lastDetectedPage;
  final Set<String> _knownHashes = <String>{};
  int _webVirtualPage = 1;
  DateTime? _lastNavTime;
  Timer? _focusPollingTimer;
  bool _disposed = false;

  String get currentDhash => _currentDhash;
  Set<String> get knownHashes => Set.unmodifiable(_knownHashes);
  bool get isDisposed => _disposed;
  bool get _isWeb => isWebOverride ?? kIsWeb;

  /// Registers previously saved page hashes for this textbook.
  void registerKnownHashes(Iterable<String> hashes) {
    for (final h in hashes) {
      if (h.isNotEmpty && h != 'default') {
        _knownHashes.add(h);
      }
    }
  }

  /// Computes Hamming distance between two hash identifiers.
  ///
  /// - For 16-char hex perceptual dHashes (64-bit), computes bit-level Hamming
  ///   distance (`0..64`).
  /// - For other equal-length strings, computes character-level Hamming distance.
  /// - For different lengths, returns `9999` (matching Boardest `bst_tbp`).
  static int hammingDistance(String a, String b) {
    if (a.length != b.length) return 9999;
    if (a.length == 16) {
      final hiA = int.tryParse(a.substring(0, 8), radix: 16);
      final loA = int.tryParse(a.substring(8, 16), radix: 16);
      final hiB = int.tryParse(b.substring(0, 8), radix: 16);
      final loB = int.tryParse(b.substring(8, 16), radix: 16);
      if (hiA != null && loA != null && hiB != null && loB != null) {
        return _popCount32(hiA ^ hiB) + _popCount32(loA ^ loB);
      }
    }
    var dist = 0;
    for (var i = 0; i < a.length; i++) {
      if (a.codeUnitAt(i) != b.codeUnitAt(i)) dist++;
    }
    return dist;
  }

  static int _popCount32(int v) {
    var x = v & 0xFFFFFFFF;
    var count = 0;
    while (x != 0) {
      x &= x - 1;
      count++;
    }
    return count;
  }

  /// Attempts to extract a 1-based page number from Boardest-style page hash
  /// tokens such as `page_12`, `ebook_p12`, `canva_p3`, `frame_p4`,
  /// `web_page_2`, or `ui_<scene>_<pno>_...`.
  static int? tryParsePageNumber(String hash) {
    final trimmed = hash.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase().startsWith('dhash_')) return null;
    final patterns = <RegExp>[
      RegExp(r'^page_p?(\d+)(?:[/_-]|p|$)', caseSensitive: false),
      RegExp(r'^ebook_p(\d+)(?:_|$)', caseSensitive: false),
      RegExp(r'^canva_p(\d+)(?:_|$)', caseSensitive: false),
      RegExp(r'^frame_p(\d+)(?:_|$)', caseSensitive: false),
      RegExp(r'^web_page_(\d+)$', caseSensitive: false),
      RegExp(r'^ui_[^_]+_(\d+)(?:_|$)', caseSensitive: false),
      RegExp(r'^ui_[a-z0-9]+(?:_[a-z][a-z0-9]*)?_(\d+)(?:_|$)', caseSensitive: false),
      RegExp(r'^hash_.*?(?:page|p|slide|ebook)[/_=-]?(\d+)(?:[^0-9]|$)', caseSensitive: false),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(trimmed);
      if (m != null) {
        final n = int.tryParse(m.group(1) ?? '');
        if (n != null && n >= 1) return n;
      }
    }
    return null;
  }

  /// Builds a JS script that locates the element at viewport coordinates
  /// `(x, y)` via `document.elementFromPoint` and dispatches a synthetic click
  /// event (mirrors Boardest smart-mode long-press click injection).
  static String buildDomClickScript(double x, double y) {
    final ix = x.isFinite ? x.round() : 0;
    final iy = y.isFinite ? y.round() : 0;
    return '''
    (function() {
      var el = document.elementFromPoint($ix, $iy);
      if (el) {
        var evt = new MouseEvent('click', {
          bubbles: true,
          cancelable: true,
          clientX: $ix,
          clientY: $iy
        });
        el.dispatchEvent(evt);
        if (typeof el.click === 'function') el.click();
      }
    })();
    ''';
  }

  /// Builds the Boardest-ported JS injection script targeting [channelName]
  /// (and `window.chrome.webview` for Windows WebView2).
  static String buildHashJsScript({
    String channelName = 'BodockNativeChannel',
  }) {
    final safeChannel = channelName.replaceAll(RegExp(r'[^a-zA-Z0-9_$]'), '');
    final channel = safeChannel.isEmpty ? 'BodockNativeChannel' : safeChannel;
    return '''
    (function() {
      var isCanva = (window.location && window.location.hostname && window.location.hostname.indexOf('canva.com') !== -1);

      if (!window.__bstNativeGettersSaved) {
        window.__bstNativeGettersSaved = true;
        try {
          if (!isCanva) {
            var dWinW = Object.getOwnPropertyDescriptor(window, 'innerWidth') || Object.getOwnPropertyDescriptor(Window.prototype, 'innerWidth');
            var dWinH = Object.getOwnPropertyDescriptor(window, 'innerHeight') || Object.getOwnPropertyDescriptor(Window.prototype, 'innerHeight');
            var dDocW = Object.getOwnPropertyDescriptor(Element.prototype, 'clientWidth') || Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'clientWidth');
            var dDocH = Object.getOwnPropertyDescriptor(Element.prototype, 'clientHeight') || Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'clientHeight');
            window.__bstGetRealW = function() {
              try {
                if (dWinW && dWinW.get) return dWinW.get.call(window);
                if (dDocW && dDocW.get) return dDocW.get.call(document.documentElement);
              } catch (e) {}
              return window.outerWidth || screen.width || 1536;
            };
            window.__bstGetRealH = function() {
              try {
                if (dWinH && dWinH.get) return dWinH.get.call(window);
                if (dDocH && dDocH.get) return dDocH.get.call(document.documentElement);
              } catch (e) {}
              return window.outerHeight || screen.height || 864;
            };
          }
        } catch (ge) {}
      }

      function sync1536Scale() {
        if (isCanva) {
          var oldStyle = document.getElementById('bst-1536-lock-style');
          if (oldStyle && oldStyle.parentNode) oldStyle.parentNode.removeChild(oldStyle);
          return;
        }
        if (window.__bstInSyncScale) return;
        window.__bstInSyncScale = true;
        try {
          var meta = document.querySelector('meta[name="viewport"]');
          if (!meta && document.head) {
            meta = document.createElement('meta');
            meta.name = 'viewport';
            document.head.appendChild(meta);
          }
          if (meta) {
            meta.content = 'width=1536, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
          }

          var styleId = 'bst-1536-lock-style';
          var styleEl = document.getElementById(styleId);
          if (!styleEl && document.head) {
            styleEl = document.createElement('style');
            styleEl.id = styleId;
            document.head.appendChild(styleEl);
          }
          if (styleEl) {
            styleEl.textContent = 'html, body { width: 100% !important; height: 100% !important; margin: 0 !important; padding: 0 !important; overflow: hidden !important; background-color: #0F0E17 !important; box-sizing: border-box !important; }';
          }

          if (!window.__bstInitialResizeDispatched) {
            window.__bstInitialResizeDispatched = true;
            setTimeout(function() {
              try { window.dispatchEvent(new Event('resize')); } catch (re) {}
            }, 60);
          }
        } catch (ve) {}
        window.__bstInSyncScale = false;
      }

      sync1536Scale();
      if (!window.__bstScaleBound) {
        window.__bstScaleBound = true;
        window.addEventListener('resize', sync1536Scale);
      }

      function postToFlutter(payload) {
        var msg = JSON.stringify(payload);
        try {
          if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
            window.chrome.webview.postMessage(msg);
          }
        } catch (e1) {}
        try {
          if (window.$channel && window.$channel.postMessage) {
            window.$channel.postMessage(msg);
          }
        } catch (e2) {}
      }

      function interceptNavKey(e) {
        if (['ArrowRight', 'ArrowLeft', 'PageDown', 'PageUp', 'Space'].indexOf(e.key) !== -1 ||
            [39, 37, 34, 33, 32].indexOf(e.keyCode) !== -1) {
          if (!e.__bstSynthetic) {
            e.preventDefault();
            e.stopPropagation();
            e.stopImmediatePropagation();
            if (e.type === 'keydown') {
              var isNext = (e.key === 'ArrowRight' || e.key === 'PageDown' || e.key === 'Space' || e.keyCode === 39 || e.keyCode === 34 || e.keyCode === 32);
              postToFlutter({
                type: 'requestNavigation',
                isNext: isNext
              });
            }
          }
        }
      }

      if (!window.__bstKeyBound) {
        window.__bstKeyBound = true;
        window.addEventListener('keydown', interceptNavKey, true);
        window.addEventListener('keyup', interceptNavKey, true);
        document.addEventListener('keydown', interceptNavKey, true);
        document.addEventListener('keyup', interceptNavKey, true);
      }

      function bindDocEvents(doc, win, offsetLeft, offsetTop) {
        if (!doc || doc.__bstBound) return;
        doc.__bstBound = true;

        doc.addEventListener('keydown', interceptNavKey, true);
        doc.addEventListener('keyup', interceptNavKey, true);

        doc.addEventListener('contextmenu', function(e) {
          e.preventDefault();
          e.stopPropagation();
          var vw = (window.__bstGetRealW ? window.__bstGetRealW() : window.innerWidth) || 1536;
          var vh = (window.__bstGetRealH ? window.__bstGetRealH() : window.innerHeight) || 864;
          var cx = (e.clientX || 0) + (offsetLeft || 0);
          var cy = (e.clientY || 0) + (offsetTop || 0);
          postToFlutter({
            type: 'hotspotContext',
            rx: Math.max(0.02, Math.min(0.98, cx / vw)),
            ry: Math.max(0.02, Math.min(0.98, cy / vh))
          });
          return false;
        }, true);

        doc.addEventListener('click', function(e) {
          try {
            var target = e.target;
            while (target && target.tagName && target.tagName.toLowerCase() !== 'a') {
              target = target.parentElement;
            }
            if (!target || !target.href) return;
            var href = target.href;
            var hasDownloadAttr = target.hasAttribute && target.hasAttribute('download');
            var cleanPath = href.split('?')[0].split('#')[0].toLowerCase();
            var isSupportedDoc = /\\.(pdf|ppt|pptx|hwp|mp4|avi|png|jpg|jpeg)\$/.test(cleanPath);
            if (hasDownloadAttr || isSupportedDoc) {
              var fname = (target.getAttribute && target.getAttribute('download')) || '';
              if (!fname) {
                var parts = cleanPath.split('/');
                fname = decodeURIComponent(parts[parts.length - 1] || 'resource');
              }
              e.preventDefault();
              e.stopPropagation();
              postToFlutter({
                type: 'downloadRequest',
                url: href,
                filename: fname
              });
            }
          } catch (de) {}
        }, true);
      }

      function getFastHash(str) {
        var hash = 0;
        for (var i = 0; i < str.length; i++) {
          hash = ((hash << 5) - hash) + str.charCodeAt(i);
          hash |= 0;
        }
        return 'dhash_' + Math.abs(hash);
      }

      function getDocPageId(doc, win) {
        if (!doc) return '';
        try {
          var w = win || window;
          if (w.Ui && w.Ui.now) {
            var scene = w.Ui.scene || 'home';
            if (scene === 'home') return 'ui_home';
            var pno = w.Ui.now.ebook_pno || '';
            var mcode = w.Ui.now.mcode || '';
            var pseq = w.Ui.now.std_pseq || '';
            if (pno || mcode || pseq) {
              return 'ui_' + scene + '_' + pno + '_' + mcode + '_' + pseq;
            }
          }

          var loc = (w && w.location) ? w.location : window.location;
          if (loc && loc.hostname && loc.hostname.indexOf('canva.com') !== -1) {
            var allEls = doc.querySelectorAll('button, div, span, p, [role="button"]');
            for (var i = 0; i < allEls.length; i++) {
              var t = (allEls[i].innerText || allEls[i].textContent || '').trim();
              if (t.length >= 3 && t.length <= 15) {
                var m = t.match(/\\b(\\d+)\\s*\\/\\s*(\\d+)\\b/);
                if (m && m[1]) {
                  var pNum = parseInt(m[1], 10);
                  if (!isNaN(pNum) && pNum > 0) {
                    window.__bstCanvaPage = pNum;
                    return 'canva_p' + pNum;
                  }
                }
              }
            }

            var activeSlide = doc.querySelector('[aria-current="step"], [data-testid="page-number"], [aria-roledescription*="slide"][aria-hidden="false"], [role="option"][aria-selected="true"]');
            if (activeSlide) {
              var pAttr = activeSlide.getAttribute('aria-valuenow') || activeSlide.getAttribute('data-page') || activeSlide.innerText || '';
              var pNum2 = parseInt(pAttr.replace(/[^0-9]/g, ''), 10);
              if (!isNaN(pNum2) && pNum2 > 0) {
                window.__bstCanvaPage = pNum2;
                return 'canva_p' + pNum2;
              }
            }

            if (window.__bstCanvaPage) {
              return 'canva_p' + window.__bstCanvaPage;
            }

            if (loc.hash && loc.hash.length > 1) {
              return 'canva_h_' + loc.hash.replace(/[^a-zA-Z0-9_-]/g, '_');
            }

            return 'canva_p1';
          }

          if (w.ebook && (w.ebook.currentPage || w.ebook.pageNo || w.ebook.curPage)) {
            var ep = w.ebook.currentPage || w.ebook.pageNo || w.ebook.curPage;
            return 'ebook_p' + ep;
          }
          if (w.curPage || w.pageNo || w.currentPage) {
            var cp = w.curPage || w.pageNo || w.currentPage;
            return 'page_' + cp;
          }

          var selectors = [
            '.page-num', '.pageNum', '#pageNo', '#page_num', '.page_num',
            '.page-current', '#currentPage', '.current-page', '.textbook-page',
            '#spnPage', '.spn_page', '.page_input', 'input.page', '.cur_page', '#curPage',
            '#txtPage', '.txt_page', '#nowPage', '.now_page',
            '[data-page]', '[data-page-no]', '[data-current-page]', '.num', '.page_info',
            'span.page', 'span.cur', '.pagination .active', '.page_no', '#page_info',
            '.viewer-page-number', '.page-index', '#currPage', '.ebook-page',
            '.current_page_no', '#current_page_no', '.curr_page', '#pageBox'
          ];
          for (var s = 0; s < selectors.length; s++) {
            var el = doc.querySelector(selectors[s]);
            if (el && (el.offsetParent !== null || (el.getClientRects && el.getClientRects().length > 0))) {
              var val = (el.value || el.innerText || el.textContent || '').trim();
              if (val && val.length > 0 && val.length <= 25) {
                return 'page_' + val.replace(/[^a-zA-Z0-9_-]/g, '_');
              }
            }
          }

          if (loc && loc.hash && loc.hash.length > 1) {
            return 'hash_' + loc.hash.replace(/[^a-zA-Z0-9_-]/g, '_');
          }
        } catch(e) {}
        return '';
      }

      window.checkPage = function() {
        var detectedId = getDocPageId(document, window);

        var frames = document.querySelectorAll('iframe');
        if (!detectedId) {
          for (var f = 0; f < frames.length; f++) {
            try {
              var fSrc = frames[f].src || '';
              if (fSrc) {
                var matchSrc = fSrc.match(/(?:page|p|slide|ebook|view)[/=_=-]?(\\d+)/i);
                if (matchSrc && matchSrc[1]) {
                  detectedId = 'frame_p' + matchSrc[1];
                  break;
                }
              }
              if (frames[f].contentDocument) {
                bindDocEvents(frames[f].contentDocument, frames[f].contentWindow, 0, 0);
                detectedId = getDocPageId(frames[f].contentDocument, frames[f].contentWindow);
                if (detectedId) break;
              }
            } catch(fe) {}
          }
        }

        if (!detectedId) {
          var targetDoc = document;
          for (var f2 = 0; f2 < frames.length; f2++) {
            try {
              if (frames[f2].contentDocument && frames[f2].contentDocument.body) {
                targetDoc = frames[f2].contentDocument;
                break;
              }
            } catch(fe2) {}
          }
          var bodyText = (targetDoc.body ? (targetDoc.body.innerText || '') : '').replace(/\\s+/g, '').substring(0, 400);
          var imgSrcs = '';
          try {
            var imgs = targetDoc.querySelectorAll('img, canvas, iframe');
            for (var im = 0; im < Math.min(imgs.length, 12); im++) {
              if (imgs[im].offsetParent !== null) {
                imgSrcs += (imgs[im].src || imgs[im].id || imgs[im].className || '');
              }
            }
          } catch(ie) {}
          var raw = window.location.pathname + '_' + window.location.search + '_' + bodyText + '_' + imgSrcs;
          detectedId = getFastHash(raw);
        }

        var detectedPage = null;
        try {
          var extractNum = function(val) {
            if (val === null || val === undefined) return null;
            var s = String(val).trim();
            var m = s.match(/^p?(\\d{1,5})(?:\\s*\\/\\s*\\d+|\\s*쪽|\\s*p)?\$/i);
            if (!m) m = s.match(/(\\d{1,5})\\s*\\/\\s*\\d+/);
            if (m && m[1]) {
              var n = parseInt(m[1], 10);
              if (!isNaN(n) && n >= 1) return n;
            }
            return null;
          };
          var probeWin = function(d, w) {
            try {
              if (w && w.Ui && w.Ui.now) {
                var n1 = extractNum(w.Ui.now.ebook_pno || w.Ui.now.page || w.Ui.now.pageNo);
                if (n1) return n1;
              }
              if (w && w.ebook) {
                var n2 = extractNum(w.ebook.currentPage || w.ebook.pageNo);
                if (n2) return n2;
              }
              if (d) {
                var els = d.querySelectorAll('input[class*="page"], [class*="page-num"], [class*="current-page"], [class*="pageNum"], [id*="pageNum"], [class*="paging"]');
                for (var pi = 0; pi < els.length; pi++) {
                  var el = els[pi];
                  if (el.offsetParent === null) continue;
                  var n3 = extractNum(el.value || el.innerText || el.textContent);
                  if (n3) return n3;
                }
              }
            } catch(_) {}
            return null;
          };
          detectedPage = probeWin(document, window);
          if (!detectedPage) {
            for (var pf = 0; pf < frames.length; pf++) {
              try {
                if (frames[pf].contentDocument) {
                  detectedPage = probeWin(frames[pf].contentDocument, frames[pf].contentWindow);
                  if (detectedPage) break;
                }
              } catch(_) {}
            }
          }
        } catch(_) {}

        if (detectedId && (detectedId !== window.__bstLastPageId || (detectedPage && detectedPage !== window.__bstLastPageNum))) {
          window.__bstLastPageId = detectedId;
          if (detectedPage) window.__bstLastPageNum = detectedPage;
          var payload = {
            type: 'dhashResult',
            hash: detectedId
          };
          if (detectedPage) payload.page = detectedPage;
          postToFlutter(payload);
        }
      };

      bindDocEvents(document, window, 0, 0);
      window.checkPage();

      if (!window.__boardestDhashInjected) {
        window.__boardestDhashInjected = true;
        setInterval(window.checkPage, 150);
        window.addEventListener('hashchange', window.checkPage);
        window.addEventListener('popstate', window.checkPage);
        window.addEventListener('click', function() {
          setTimeout(window.checkPage, 50);
          setTimeout(window.checkPage, 150);
        });
        window.addEventListener('keyup', function() {
          setTimeout(window.checkPage, 50);
          setTimeout(window.checkPage, 150);
        });
      }
    })();
    ''';
  }

  /// Attaches a [BodockNativeWebViewController] and starts polling for page
  /// hash updates.
  void startTracker([BodockNativeWebViewController? controller]) {
    if (_disposed) return;
    if (controller != null) {
      attachController(controller);
    } else {
      _startBackgroundPolling();
      unawaited(_requestHashFromJs());
    }
  }

  /// Attaches [controller] (Windows WebView2, `webview_flutter`, or headless
  /// test controller), starts periodic JS polling, and immediately triggers an
  /// initial hash check.
  void attachController(BodockNativeWebViewController controller) {
    if (_disposed) return;
    _controller = controller;
    _startBackgroundPolling();
    unawaited(_requestHashFromJs());
  }

  /// Virtual page stepping fallback for Web mode (mirrors Boardest).
  void stepWebVirtualPage(int delta, {bool? isNext}) {
    final forward = isNext ?? (delta >= 0);
    if (forward) {
      _webVirtualPage++;
    } else if (_webVirtualPage > 1) {
      _webVirtualPage--;
    }
    final virtualHash =
        _webVirtualPage == 1 ? 'default' : 'web_page_$_webVirtualPage';
    if (_currentDhash != virtualHash) {
      _currentDhash = virtualHash;
      onDhashChanged(virtualHash);
    }
  }

  void triggerBurstCapture() => unawaited(_requestHashFromJs());

  /// Handles raw JSON messages posted from JS (`dhashResult`,
  /// `requestNavigation`, `hotspotContext`, `downloadRequest`).
  void onDhashMessage(String rawMessage) {
    if (_disposed) return;
    try {
      final data = jsonDecode(rawMessage);
      if (data is! Map) return;
      final type = data['type'];
      if (type == 'dhashResult') {
        final hash = data['hash']?.toString();
        final rawPage = data['page'];
        int? explicitPage;
        if (rawPage is num) {
          final p = rawPage.toInt();
          if (p >= 1) explicitPage = p;
        } else if (rawPage is String) {
          final p = int.tryParse(rawPage.trim());
          if (p != null && p >= 1) explicitPage = p;
        }
        final prevPage = _lastDetectedPage;
        _lastDetectedPage = explicitPage ?? (hash != null ? tryParsePageNumber(hash) : null);
        if (hash != null && hash.isNotEmpty) {
          if (hash != _currentDhash) {
            _onNewHash(hash);
          } else if (explicitPage != null && explicitPage != prevPage) {
            onDhashChanged(hash);
          }
        }
      } else if (type == 'requestNavigation') {
        final isNext = data['isNext'] == true;
        onNavigationRequested?.call(isNext);
      } else if (type == 'hotspotContext' && onWebContextMenu != null) {
        final rx = (data['rx'] as num?)?.toDouble();
        final ry = (data['ry'] as num?)?.toDouble();
        if (rx != null && ry != null) {
          onWebContextMenu!(rx.clamp(0.02, 0.98), ry.clamp(0.02, 0.98));
        }
      } else if (type == 'downloadRequest' && onDownloadRequested != null) {
        final rawUrl = (data['url'] ?? '').toString().trim();
        if (rawUrl.isEmpty) return;
        var filename = (data['filename'] ?? '').toString().trim();
        if (filename.isEmpty) {
          final uri = Uri.tryParse(rawUrl);
          if (uri != null && uri.pathSegments.isNotEmpty) {
            filename = uri.pathSegments.last.trim();
          }
          if (filename.isEmpty) filename = 'resource';
        }
        onDownloadRequested!(rawUrl, filename);
      }
    } catch (_) {}
  }

  /// Turns the textbook page with a 350ms cooldown guard to prevent double
  /// jumps. [pageTurnMode] accepts `'arrow'` or `'pageUpDown'`.
  Future<void> navigatePage({
    required bool isNext,
    String pageTurnMode = 'arrow',
  }) async {
    if (_disposed) return;
    final now = DateTime.now();
    if (_lastNavTime != null &&
        now.difference(_lastNavTime!).inMilliseconds < 350) {
      return;
    }
    _lastNavTime = now;

    if (_isWeb) {
      stepWebVirtualPage(isNext ? 1 : -1, isNext: isNext);
      return;
    }

    final isPageUpDown = pageTurnMode == 'pageUpDown';
    final key = isPageUpDown
        ? (isNext ? 'PageDown' : 'PageUp')
        : (isNext ? 'ArrowRight' : 'ArrowLeft');
    final keyCode = isPageUpDown ? (isNext ? 34 : 33) : (isNext ? 39 : 37);

    final script = '''
      (function() {
        if (window.location && window.location.hostname && window.location.hostname.indexOf('canva.com') !== -1) {
          if (typeof window.__bstCanvaPage !== 'number') window.__bstCanvaPage = 1;
          if (${isNext ? 'true' : 'false'}) {
            window.__bstCanvaPage++;
          } else if (window.__bstCanvaPage > 1) {
            window.__bstCanvaPage--;
          }
        }

        var clicked = false;
        function tryClickBtn(doc) {
          if (!doc || clicked) return false;
          var sel = '${isNext ? '.btn_next, .btn-next, .next, .page-next, [title*="다음"], [aria-label*="다음"], [aria-label*="Next"], [class*="next"], [id*="next"]' : '.btn_prev, .btn-prev, .prev, .page-prev, [title*="이전"], [aria-label*="이전"], [aria-label*="Previous"], [class*="prev"], [id*="prev"]'}';
          var list = doc.querySelectorAll(sel);
          for (var i = 0; i < list.length; i++) {
            var b = list[i];
            if (b && typeof b.click === 'function' && (b.offsetParent !== null || (b.getClientRects && b.getClientRects().length > 0))) {
              try { b.click(); clicked = true; return true; } catch(e) {}
            }
          }
          return false;
        }

        if (window.Ui && window.Ui.scene === 'home' && ${isNext ? 'true' : 'false'}) {
          var firstCh = document.querySelector('#home .list li a, #home .list li, .main_list li a, .toc li a');
          if (firstCh && typeof firstCh.click === 'function') {
            try { firstCh.click(); clicked = true; } catch(e) {}
          }
        }

        var frames = document.querySelectorAll('iframe');
        if (!clicked) {
          for (var i = 0; i < frames.length; i++) {
            try {
              if (frames[i].contentDocument && tryClickBtn(frames[i].contentDocument)) break;
            } catch(e) {}
          }
        }
        if (!clicked) {
          tryClickBtn(document);
        }

        if (!clicked) {
          var targetDoc = document;
          for (var i = 0; i < frames.length; i++) {
            try {
              if (frames[i].contentDocument) { targetDoc = frames[i].contentDocument; break; }
            } catch(e) {}
          }
          var el = targetDoc.activeElement || targetDoc.body;
          var evt = new KeyboardEvent('keydown', {
            bubbles: true, cancelable: true,
            key: '$key', code: '$key',
            keyCode: $keyCode, which: $keyCode
          });
          evt.__bstSynthetic = true;
          el.dispatchEvent(evt);
        }

        if (window.checkPage) {
          setTimeout(window.checkPage, 50);
          setTimeout(window.checkPage, 150);
          setTimeout(window.checkPage, 300);
        }
      })();
    ''';

    await _executeScript(script);
    Future<void>.delayed(const Duration(milliseconds: 50), () {
      if (!_disposed) unawaited(_requestHashFromJs());
    });
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (!_disposed) unawaited(_requestHashFromJs());
    });
  }

  void _startBackgroundPolling() {
    _focusPollingTimer?.cancel();
    _focusPollingTimer = Timer.periodic(pollingInterval, (_) {
      if (!_disposed) unawaited(_requestHashFromJs());
    });
  }

  void requestHashNow() {
    if (!_disposed) {
      unawaited(_requestHashFromJs());
    }
  }

  Future<void> _requestHashFromJs() async {
    await _executeScript(buildHashJsScript(channelName: jsChannelName));
  }

  void _onNewHash(String newHash) {
    if (newHash.isEmpty) return;
    _knownHashes.add(newHash);
    if (_currentDhash != newHash) {
      _currentDhash = newHash;
      onDhashChanged(newHash);
    }
  }

  Future<void> _executeScript(String script) async {
    final ctrl = _controller;
    if (ctrl == null || _disposed) return;
    try {
      await ctrl.evaluateJavascript(script);
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _focusPollingTimer?.cancel();
    _focusPollingTimer = null;
    _controller = null;
  }
}
