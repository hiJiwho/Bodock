import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;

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
    this.pollingInterval = const Duration(milliseconds: 1000),
    this.scriptTimeout = const Duration(seconds: 3),
    this.isWebOverride,
  });

  final void Function(String dHash) onDhashChanged;
  final void Function(double rx, double ry)? onWebContextMenu;
  final void Function(bool isNext)? onNavigationRequested;
  final void Function(String url, String filename)? onDownloadRequested;
  final String jsChannelName;
  final Duration pollingInterval;
  final Duration scriptTimeout;
  final bool? isWebOverride;

  BodockNativeWebViewController? _controller;
  String _currentDhash = '';
  int? _lastDetectedPage;
  int? get lastDetectedPage => _lastDetectedPage;
  int? _lastTotalPages;
  int? get lastTotalPages => _lastTotalPages;
  final Set<String> _knownHashes = <String>{};
  int _webVirtualPage = 1;
  DateTime? _lastNavTime;
  Timer? _focusPollingTimer;
  bool _checkInFlight = false;
  final List<Timer> _burstTimers = <Timer>[];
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
  static final RegExp _hex16Pattern = RegExp(r'^[0-9a-fA-F]{16}$');

  static bool isValidPerceptualHex64(String value) {
    if (!_hex16Pattern.hasMatch(value)) return false;
    final lower = value.toLowerCase();
    return lower != '0000000000000000' && lower != 'ffffffffffffffff';
  }

  /// Strict 64-bit hex perceptual Hamming distance (BDK-R36-C8/C9/C10).
  /// Returns 64 if either string is not a valid non-degenerate 16-char hex hash.
  static int strictHex64HammingDistance(String a, String b) {
    if (!isValidPerceptualHex64(a) || !isValidPerceptualHex64(b)) return 64;
    final hiA = int.parse(a.substring(0, 8), radix: 16);
    final loA = int.parse(a.substring(8, 16), radix: 16);
    final hiB = int.parse(b.substring(0, 8), radix: 16);
    final loB = int.parse(b.substring(8, 16), radix: 16);
    return _popCount32(hiA ^ hiB) + _popCount32(loA ^ loB);
  }

  static int hammingDistance(String a, String b) {
    if (a.length != b.length) return 9999;
    if (_hex16Pattern.hasMatch(a) && _hex16Pattern.hasMatch(b)) {
      final hiA = int.parse(a.substring(0, 8), radix: 16);
      final loA = int.parse(a.substring(8, 16), radix: 16);
      final hiB = int.parse(b.substring(0, 8), radix: 16);
      final loB = int.parse(b.substring(8, 16), radix: 16);
      return _popCount32(hiA ^ hiB) + _popCount32(loA ^ loB);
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
    if (RegExp(r'^ui_home(?:_|$)', caseSensitive: false).hasMatch(trimmed)) {
      return null;
    }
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
        if (typeof el.click === 'function') {
          el.click();
        } else {
          var evt = new MouseEvent('click', {
            bubbles: true,
            cancelable: true,
            clientX: $ix,
            clientY: $iy
          });
          el.dispatchEvent(evt);
        }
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
              } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
              return window.outerWidth || screen.width || 1536;
            };
            window.__bstGetRealH = function() {
              try {
                if (dWinH && dWinH.get) return dWinH.get.call(window);
                if (dDocH && dDocH.get) return dDocH.get.call(document.documentElement);
              } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
              return window.outerHeight || screen.height || 864;
            };
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
          var targetViewport = 'width=1536, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
          if (meta && meta.content !== targetViewport) {
            meta.content = targetViewport;
          }

          var styleId = 'bst-1536-lock-style';
          var styleEl = document.getElementById(styleId);
          if (!styleEl && document.head) {
            styleEl = document.createElement('style');
            styleEl.id = styleId;
            document.head.appendChild(styleEl);
          }
          var targetCss = 'html, body { width: 100% !important; height: 100% !important; margin: 0 !important; padding: 0 !important; overflow: hidden !important; box-sizing: border-box !important; }';
          if (styleEl && styleEl.textContent !== targetCss) {
            styleEl.textContent = targetCss;
          }

          if (!window.__bstInitialResizeDispatched) {
            window.__bstInitialResizeDispatched = true;
            setTimeout(function() {
              try { window.dispatchEvent(new Event('resize')); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            }, 60);
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        try {
          if (window.$channel && window.$channel.postMessage) {
            window.$channel.postMessage(msg);
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
      }

      function isEditableTarget(el) {
        if (!el) return false;
        var tag = (el.tagName || '').toLowerCase();
        return tag === 'input' || tag === 'textarea' || tag === 'select' || !!el.isContentEditable;
      }

      function interceptNavKey(e) {
        if (e && (e.key === 'Escape' || e.keyCode === 27)) {
          if (e.repeat) return;
          try {
            e.preventDefault();
            e.stopPropagation();
            if (e.stopImmediatePropagation) e.stopImmediatePropagation();
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          if (e.type === 'keydown') {
            postToFlutter({ type: 'bodock_tbp_escape' });
          }
          return;
        }
        if (isEditableTarget(e.target)) return;
        if (['ArrowRight', 'ArrowLeft', 'PageDown', 'PageUp', 'Space', ' '].indexOf(e.key) !== -1 ||
            [39, 37, 34, 33, 32].indexOf(e.keyCode) !== -1) {
          if (!e.__bstSynthetic) {
            e.preventDefault();
            e.stopPropagation();
            e.stopImmediatePropagation();
            if (e.type === 'keydown') {
              var isNext = (e.key === 'ArrowRight' || e.key === 'PageDown' || e.key === 'Space' || e.key === ' ' || e.keyCode === 39 || e.keyCode === 34 || e.keyCode === 32);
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

        function frameOffsets() {
          var ox = 0, oy = 0, w = win;
          try {
            while (w && w !== window) {
              var fe = w.frameElement;
              if (!fe) break;
              var r = fe.getBoundingClientRect();
              ox += r.left + (fe.clientLeft || 0);
              oy += r.top + (fe.clientTop || 0);
              w = w.parent;
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          return { ox: ox, oy: oy };
        }
        function recordPointer(ev) {
          if (!ev) return;
          var px = Number(ev.clientX);
          var py = Number(ev.clientY);
          if (Number.isFinite(px) && Number.isFinite(py) && (px > 0 || py > 0)) {
            var off = frameOffsets();
            window.__bstLastPointer = { x: px + off.ox, y: py + off.oy, ts: Date.now() };
          }
        }
        doc.addEventListener('pointerdown', recordPointer, true);
        doc.addEventListener('mousedown', recordPointer, true);
        doc.addEventListener('pointermove', recordPointer, true);

        doc.addEventListener('contextmenu', function(e) {
          e.preventDefault();
          e.stopPropagation();
          var off = frameOffsets();
          var vw = window.innerWidth || (document.documentElement && document.documentElement.clientWidth) || (window.__bstGetRealW ? window.__bstGetRealW() : 0) || 1536;
          var vh = window.innerHeight || (document.documentElement && document.documentElement.clientHeight) || (window.__bstGetRealH ? window.__bstGetRealH() : 0) || 864;
          var rawX = Number(e.clientX);
          var rawY = Number(e.clientY);
          var cx = (Number.isFinite(rawX) ? rawX : 0) + off.ox;
          var cy = (Number.isFinite(rawY) ? rawY : 0) + off.oy;
          if (cx <= 0 && cy <= 0 && window.__bstLastPointer && (Date.now() - window.__bstLastPointer.ts) < 5000) {
            cx = window.__bstLastPointer.x;
            cy = window.__bstLastPointer.y;
          }
          postToFlutter({
            type: 'hotspotContext',
            rx: Math.max(0, Math.min(1, cx / vw)),
            ry: Math.max(0, Math.min(1, cy / vh)),
            button: (e.button === 2 ? 'secondary' : 'primary')
          });
          return false;
        }, true);

        doc.addEventListener('pointerup', function() {
          if (window.__bstScheduleBurstCheck) window.__bstScheduleBurstCheck();
        }, true);

        doc.addEventListener('keyup', function() {
          if (window.__bstScheduleBurstCheck) window.__bstScheduleBurstCheck();
        }, true);

        doc.addEventListener('click', function(e) {
          if (window.__bstScheduleBurstCheck) window.__bstScheduleBurstCheck();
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
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
            var pno = w.Ui.now.ebook_pno || w.Ui.now.page || w.Ui.now.pageNo || '';
            var mcode = w.Ui.now.mcode || '';
            var pseq = w.Ui.now.std_pseq || '';
            var scene = w.Ui.scene || (pno ? 'ebook' : 'home');
            if (scene === 'home' && !pno) return 'ui_home';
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
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        return '';
      }

      window.__bstScheduleBurstCheck = function() {
        try {
          if (window.__bstBurstTimers && window.__bstBurstTimers.length) {
            for (var ti = 0; ti < window.__bstBurstTimers.length; ti++) {
              clearTimeout(window.__bstBurstTimers[ti]);
            }
          }
          window.__bstBurstTimers = [];
          var delays = [0, 60, 150, 350, 700, 1200, 2000];
          for (var di = 0; di < delays.length; di++) {
            window.__bstBurstTimers.push(setTimeout(function() {
              if (window.checkPage) window.checkPage(false);
            }, delays[di]));
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
      };

      window.checkPage = function(force) {
        var detectedId = getDocPageId(document, window);

        var frames = document.querySelectorAll('iframe');
        for (var fb = 0; fb < frames.length; fb++) {
          try {
            if (!frames[fb].__bstLoadBound) {
              frames[fb].__bstLoadBound = true;
              (function(frameEl) {
                frameEl.addEventListener('load', function() {
                  try {
                    if (frameEl.contentDocument) {
                      bindDocEvents(frameEl.contentDocument, frameEl.contentWindow, 0, 0);
                    }
                  } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                  if (window.__bstScheduleBurstCheck) window.__bstScheduleBurstCheck();
                });
              })(frames[fb]);
            }
            if (frames[fb].contentDocument) {
              bindDocEvents(frames[fb].contentDocument, frames[fb].contentWindow, 0, 0);
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        }

        if (!detectedId || /^ui_home(?:_|\$)/i.test(detectedId)) {
          for (var f = 0; f < frames.length; f++) {
            try {
              var frameId = '';
              if (frames[f].contentDocument) {
                frameId = getDocPageId(frames[f].contentDocument, frames[f].contentWindow);
              }
              if (!frameId) {
                var fSrc = frames[f].src || '';
                if (fSrc) {
                  var matchSrc = fSrc.match(/(?:page|p|slide|ebook|view)[/=_=-]?(\\d+)/i);
                  if (matchSrc && matchSrc[1]) {
                    frameId = 'frame_p' + matchSrc[1];
                  }
                }
              }
              if (frameId && !/^ui_home(?:_|\$)/i.test(frameId)) {
                detectedId = frameId;
                break;
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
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
              if (w && w.Ui && w.Ui.now && w.Ui.scene !== 'home') {
                var n1 = extractNum(w.Ui.now.ebook_pno || w.Ui.now.page || w.Ui.now.pageNo);
                if (n1) return n1;
              }
              if (w && w.ebook) {
                var n2 = extractNum(w.ebook.currentPage || w.ebook.pageNo);
                if (n2) return n2;
              }
              if (d) {
                var els = d.querySelectorAll('input.page, input[class*="page"], .page-current, .current-page, #currPage, #pageNo, [class*="page-num"], [class*="pageNum"], [id*="pageNum"]');
                for (var pi = 0; pi < els.length; pi++) {
                  var el = els[pi];
                  if (el.offsetParent === null) continue;
                  var n3 = extractNum(el.value || el.innerText || el.textContent);
                  if (n3) return n3;
                }
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            return null;
          };
          if (!/^ui_home(?:_|\$)/i.test(detectedId)) {
            detectedPage = probeWin(document, window);
            if (!detectedPage) {
              for (var pf = 0; pf < frames.length; pf++) {
                try {
                  if (frames[pf].contentDocument) {
                    detectedPage = probeWin(frames[pf].contentDocument, frames[pf].contentWindow);
                    if (detectedPage) break;
                  }
                } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
              }
            }
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }

        var detectedTotalPages = null;
        try {
          var extractTotal = function(val) {
            if (val === null || val === undefined) return null;
            var s = String(val).trim();
            var m = s.match(/\\d{1,5}\\s*\\/\\s*(\\d{1,5})/);
            if (m && m[1]) {
              var n = parseInt(m[1], 10);
              if (!isNaN(n) && n >= 1) return n;
            }
            var plain = parseInt(s, 10);
            if (!isNaN(plain) && plain >= 1 && /^\\d{1,5}\$/.test(s)) return plain;
            return null;
          };
          var probeTotal = function(d, w) {
            try {
              if (w && w.Ui && w.Ui.now) {
                var t1 = extractTotal(w.Ui.now.ebook_tot || w.Ui.now.totalPage || w.Ui.now.totalPages);
                if (t1) return t1;
              }
              if (w && w.ebook) {
                var t2 = extractTotal(w.ebook.totalPage || w.ebook.totalPages || w.ebook.pageCount);
                if (t2) return t2;
              }
              if (d) {
                var tels = d.querySelectorAll('.page-total, .total-page, #totalPage, [class*="page-num"], [class*="pageNum"], [class*="paging"]');
                for (var ti = 0; ti < tels.length; ti++) {
                  var el = tels[ti];
                  if (el.offsetParent === null) continue;
                  var txt = String(el.innerText || el.textContent || '').trim();
                  var tm = txt.match(/\\d{1,5}\\s*\\/\\s*(\\d{1,5})/);
                  if (tm && tm[1]) {
                    var tn = parseInt(tm[1], 10);
                    if (!isNaN(tn) && tn >= 1) return tn;
                  }
                }
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            return null;
          };
          detectedTotalPages = probeTotal(document, window);
          if (!detectedTotalPages) {
            for (var tf = 0; tf < frames.length; tf++) {
              try {
                if (frames[tf].contentDocument) {
                  detectedTotalPages = probeTotal(frames[tf].contentDocument, frames[tf].contentWindow);
                  if (detectedTotalPages) break;
                }
              } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            }
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }

        var shouldEmit = !!force || detectedId !== window.__bstLastPageId || (detectedPage && detectedPage !== window.__bstLastPageNum) || (detectedTotalPages && detectedTotalPages !== window.__bstLastTotalPages);
        if (detectedId && shouldEmit) {
          window.__bstLastPageId = detectedId;
          if (detectedPage) window.__bstLastPageNum = detectedPage;
          if (detectedTotalPages) window.__bstLastTotalPages = detectedTotalPages;
          var payload = {
            type: 'dhashResult',
            hash: detectedId
          };
          if (detectedPage) payload.page = detectedPage;
          if (detectedTotalPages) payload.totalPages = detectedTotalPages;
          postToFlutter(payload);
        }
      };

      bindDocEvents(document, window, 0, 0);
      window.checkPage(true);

      if (!window.__boardestDhashInjected) {
        window.__boardestDhashInjected = true;
        window.__bstIntervalId = setInterval(function() { window.checkPage(false); }, 1000);
        window.addEventListener('hashchange', window.__bstScheduleBurstCheck);
        window.addEventListener('popstate', window.__bstScheduleBurstCheck);
        window.addEventListener('click', window.__bstScheduleBurstCheck, true);
        window.addEventListener('keyup', window.__bstScheduleBurstCheck, true);
        try {
          if (window.history && typeof window.history.pushState === 'function') {
            var origPush = window.history.pushState;
            window.history.pushState = function() {
              var r = origPush.apply(this, arguments);
              window.__bstScheduleBurstCheck();
              return r;
            };
          }
          if (window.history && typeof window.history.replaceState === 'function') {
            var origReplace = window.history.replaceState;
            window.history.replaceState = function() {
              var r = origReplace.apply(this, arguments);
              window.__bstScheduleBurstCheck();
              return r;
            };
          }
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
      }
      if (!window.__bstMutationObserverBound && typeof MutationObserver !== 'undefined' && document.body) {
        try {
          window.__bstMutationObserverBound = true;
          var mutTimer = null;
          var mo = new MutationObserver(function() {
            if (mutTimer) return;
            mutTimer = setTimeout(function() {
              mutTimer = null;
              if (window.checkPage) window.checkPage(false);
            }, 120);
          });
          mo.observe(document.body, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['class', 'style', 'src', 'data-page', 'aria-current']
          });
          window.__bstMutationObserver = mo;
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
      }
      window.__bstCleanup = function() {
        try { if (window.__bstIntervalId) { clearInterval(window.__bstIntervalId); window.__bstIntervalId = null; } } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        try { if (window.__bstMutationObserver) { window.__bstMutationObserver.disconnect(); window.__bstMutationObserver = null; } window.__bstMutationObserverBound = false; } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        try {
          var timers = window.__bstBurstTimers || [];
          for (var i = 0; i < timers.length; i++) clearTimeout(timers[i]);
          window.__bstBurstTimers = [];
        } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
      };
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

  static String buildLightweightCheckJsScript({bool force = false}) {
    return 'if (window.checkPage) { window.checkPage(${force ? 'true' : 'false'}); }';
  }

  void triggerBurstCapture({bool immediate = false}) {
    if (_disposed) return;
    _cancelBurstTimers();
    if (immediate) {
      unawaited(_runLightweightCheck(force: false));
    }
    const delays = <int>[50, 180, 450, 900, 1600];
    for (final ms in delays) {
      _burstTimers.add(
        Timer(Duration(milliseconds: ms), () {
          if (!_disposed) {
            unawaited(_runLightweightCheck(force: false));
          }
        }),
      );
    }
  }

  void _cancelBurstTimers() {
    for (final t in _burstTimers) {
      t.cancel();
    }
    _burstTimers.clear();
  }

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
        final rawTotal = data['totalPages'];
        if (rawTotal is num && rawTotal.toInt() >= 1) {
          _lastTotalPages = rawTotal.toInt();
        } else if (rawTotal is String) {
          final parsedTotal = int.tryParse(rawTotal.trim());
          if (parsedTotal != null && parsedTotal >= 1) {
            _lastTotalPages = parsedTotal;
          }
        }
        final isHomeHash = hash != null &&
            RegExp(r'^ui_home(?:_|$)', caseSensitive: false).hasMatch(hash.trim());
        final prevPage = _lastDetectedPage;
        _lastDetectedPage = isHomeHash
            ? null
            : (explicitPage ?? (hash != null ? tryParsePageNumber(hash) : null));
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
          onWebContextMenu!(rx.clamp(0.0, 1.0), ry.clamp(0.0, 1.0));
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
    } catch (err) { debugPrint('[BodockTbpDhash] suppressed error: $err'); }
  }

  /// Turns the textbook page with a 350ms cooldown guard to prevent double
  /// jumps. [pageTurnMode] accepts `'arrow'` or `'pageUpDown'`.
  /// When [targetPage] is provided, attempts a direct page jump first.
  Future<bool> navigatePage({
    required bool isNext,
    String pageTurnMode = 'arrow',
    int? targetPage,
  }) async {
    if (_disposed) return false;
    final now = DateTime.now();
    if (targetPage == null &&
        _lastNavTime != null &&
        now.difference(_lastNavTime!).inMilliseconds < 350) {
      return false;
    }
    if (targetPage == null) {
      _lastNavTime = now;
    }

    if (_isWeb) {
      if (targetPage != null && targetPage >= 1) {
        _webVirtualPage = targetPage;
        final virtualHash =
            _webVirtualPage == 1 ? 'default' : 'web_page_$_webVirtualPage';
        if (_currentDhash != virtualHash) {
          _currentDhash = virtualHash;
          onDhashChanged(virtualHash);
        }
        return true;
      }
      stepWebVirtualPage(isNext ? 1 : -1, isNext: isNext);
      return true;
    }

    final isPageUpDown = pageTurnMode == 'pageUpDown';
    final key = isPageUpDown
        ? (isNext ? 'PageDown' : 'PageUp')
        : (isNext ? 'ArrowRight' : 'ArrowLeft');
    final keyCode = isPageUpDown ? (isNext ? 34 : 33) : (isNext ? 39 : 37);
    final exactSel = isNext
        ? '.btn_next, .btn-next, .btnNext, .page-next, .page_next, .next_page, .nextPage, .arrow_next, .ico_next, .btn_r, button.next, a.next, [title*="다음"], [title*="Next" i], [aria-label*="다음"], [aria-label*="Next" i]'
        : '.btn_prev, .btn-prev, .btnPrev, .page-prev, .page_prev, .prev_page, .prevPage, .arrow_prev, .ico_prev, .btn_l, button.prev, a.prev, [title*="이전"], [title*="Prev" i], [aria-label*="이전"], [aria-label*="Previous" i]';
    final looseSel = isNext
        ? 'button[class*="next" i], a[class*="next" i], [role="button"][class*="next" i], button[id*="next" i], a[id*="next" i], [role="button"][id*="next" i]'
        : 'button[class*="prev" i], a[class*="prev" i], [role="button"][class*="prev" i], button[id*="prev" i], a[id*="prev" i], [role="button"][id*="prev" i]';
    final targetPageJs = targetPage != null && targetPage >= 1 ? '$targetPage' : 'null';

    final script = '''
      (function() {
        var targetPage = $targetPageJs;
        var isNext = ${isNext ? 'true' : 'false'};
        var isCanva = !!(window.location && window.location.hostname && window.location.hostname.indexOf('canva.com') !== -1);

        function getWin(doc) {
          return (doc && doc.defaultView) || window;
        }

        function makeEvent(win, ctorName, type, init) {
          var Ctor = (win && win[ctorName]) || window[ctorName];
          try {
            return new Ctor(type, init);
          } catch (_) {
            var safeInit = {};
            if (init) {
              for (var k in init) {
                if (Object.prototype.hasOwnProperty.call(init, k) && k !== 'view') {
                  safeInit[k] = init[k];
                }
              }
            }
            return new Ctor(type, safeInit);
          }
        }

        function makeKeyEvent(win, type, key, code, keyCode, charCode) {
          var evt = makeEvent(win, 'KeyboardEvent', type, {
            bubbles: true,
            cancelable: true,
            composed: true,
            view: win,
            key: key,
            code: code,
            keyCode: keyCode,
            which: keyCode,
            charCode: charCode || 0
          });
          if (evt.keyCode !== keyCode) {
            try { Object.defineProperty(evt, 'keyCode', { get: function() { return keyCode; } }); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          }
          if (evt.which !== keyCode) {
            try { Object.defineProperty(evt, 'which', { get: function() { return keyCode; } }); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          }
          if (charCode && evt.charCode !== charCode) {
            try { Object.defineProperty(evt, 'charCode', { get: function() { return charCode; } }); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          }
          evt.__bstSynthetic = true;
          return evt;
        }

        function setInputValue(inp, value, win) {
          var str = String(value);
          var setters = [
            function() { return Object.getOwnPropertyDescriptor(Object.getPrototypeOf(inp), 'value'); },
            function() { return win && win.HTMLInputElement && Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype, 'value'); },
            function() { return typeof HTMLInputElement !== 'undefined' && Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value'); }
          ];
          var prevVal = inp.value;
          for (var s = 0; s < setters.length; s++) {
            try {
              var desc = setters[s]();
              if (desc && typeof desc.set === 'function') {
                desc.set.call(inp, str);
                if (inp._valueTracker && typeof inp._valueTracker.setValue === 'function') {
                  inp._valueTracker.setValue(prevVal);
                }
                return;
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          }
          inp.value = str;
        }

        function synthesizeClick(el, win) {
          if (!el) return false;
          var w = win || getWin(el.ownerDocument);
          var rect = el.getBoundingClientRect ? el.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 };
          var x = Math.round((rect.left || 0) + (rect.width || 0) / 2);
          var y = Math.round((rect.top || 0) + (rect.height || 0) / 2);
          var base = {
            bubbles: true,
            cancelable: true,
            composed: true,
            view: w,
            clientX: x,
            clientY: y,
            button: 0,
            detail: 1
          };
          var downBase = {
            bubbles: true,
            cancelable: true,
            composed: true,
            view: w,
            clientX: x,
            clientY: y,
            button: 0,
            buttons: 1,
            detail: 1
          };
          try {
            if ((w && w.PointerEvent) || window.PointerEvent) {
              el.dispatchEvent(makeEvent(w, 'PointerEvent', 'pointerdown', {
                bubbles: true, cancelable: true, composed: true, view: w,
                clientX: x, clientY: y, button: 0, buttons: 1,
                pointerId: 1, pointerType: 'mouse', isPrimary: true
              }));
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          try { el.dispatchEvent(makeEvent(w, 'MouseEvent', 'mousedown', downBase)); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          try {
            if ((w && w.PointerEvent) || window.PointerEvent) {
              el.dispatchEvent(makeEvent(w, 'PointerEvent', 'pointerup', {
                bubbles: true, cancelable: true, composed: true, view: w,
                clientX: x, clientY: y, button: 0, buttons: 0,
                pointerId: 1, pointerType: 'mouse', isPrimary: true
              }));
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          try { el.dispatchEvent(makeEvent(w, 'MouseEvent', 'mouseup', base)); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          var tag = String(el.tagName || '').toLowerCase();
          if ((tag === 'a' || tag === 'button' || tag === 'input') && typeof el.click === 'function') {
            el.click();
          } else {
            el.dispatchEvent(makeEvent(w, 'MouseEvent', 'click', base));
          }
          return true;
        }

        function collectDocs(rootDoc, depth, out) {
          if (!rootDoc || depth > 3) return;
          out.push(rootDoc);
          try {
            var iframes = rootDoc.querySelectorAll('iframe');
            var scored = [];
            for (var i = 0; i < iframes.length; i++) {
              try {
                var fr = iframes[i];
                if (!fr.contentDocument) continue;
                var rect = fr.getBoundingClientRect ? fr.getBoundingClientRect() : { width: 0, height: 0 };
                var area = (rect.width || 0) * (rect.height || 0);
                scored.push({ doc: fr.contentDocument, area: area });
              } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            }
            scored.sort(function(a, b) { return b.area - a.area; });
            for (var j = 0; j < scored.length; j++) {
              collectDocs(scored[j].doc, depth + 1, out);
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
        }

        var TOC_EXCLUDE_SEL = '.toc, .sidebar, .side_menu, .side-menu, .side_bar, .drawer, .index, .contents_list, .chapter_list, .unit_list, #menu, #toc, #sidebar, #lnb, [role="tree"], [role="tablist"]';
        function isInsideTocOrSidebar(el) {
          try {
            return !!(el && typeof el.closest === 'function' && el.closest(TOC_EXCLUDE_SEL));
          } catch(_) {
            return false;
          }
        }

        function isClickable(b, win, allowToc) {
          if (!b || (b.nodeType !== undefined && b.nodeType !== 1)) return false;
          if (typeof b.click !== 'function' && typeof b.dispatchEvent !== 'function') return false;
          if (!allowToc && isInsideTocOrSidebar(b)) return false;
          if (b.disabled === true || (b.getAttribute && b.getAttribute('aria-disabled') === 'true')) return false;
          if (b.hasAttribute && b.hasAttribute('disabled') && b.getAttribute('disabled') !== 'false') return false;
          if (b.classList && (b.classList.contains('disabled') || b.classList.contains('is-disabled'))) return false;
          var w = win || getWin(b.ownerDocument);
          var cs = null;
          try { cs = w.getComputedStyle(b); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          if (cs && (cs.display === 'none' || cs.visibility === 'hidden' || cs.pointerEvents === 'none')) return false;
          if (cs && cs.display === 'contents') return true;
          if (b.offsetParent === null && !(b.getClientRects && b.getClientRects().length > 0)) return false;
          return true;
        }

        function parsePageNum(val) {
          if (val === null || val === undefined) return null;
          if (typeof val === 'number') return (val >= 1 && isFinite(val)) ? Math.floor(val) : null;
          var s = String(val).trim();
          if (!s) return null;
          var m = s.match(/^\\s*(\\d+)\\s*(?:\\/|\$)/);
          if (m) {
            var n = parseInt(m[1], 10);
            return n >= 1 ? n : null;
          }
          var direct = Number(s);
          return (direct >= 1 && isFinite(direct)) ? Math.floor(direct) : null;
        }

        function readWindowPage(w) {
          try {
            if (w && w.Ui && w.Ui.now) {
              var p = parsePageNum(w.Ui.now.ebook_pno || w.Ui.now.page || w.Ui.now.pageNo);
              if (p !== null) return p;
            }
            if (w && w.Ebk) {
              var ebkP = parsePageNum(w.Ebk.pno || w.Ebk.kno || w.Ebk.currentPage);
              if (ebkP !== null) return ebkP;
            }
            var objs = w ? [w.ebook, w.Book, w.Viewer, w.EBook, w.ebookViewer] : [];
            for (var oi = 0; oi < objs.length; oi++) {
              var o = objs[oi];
              if (!o) continue;
              var ep = parsePageNum(o.currentPage || o.curPage || o.page || o.pageNo);
              if (ep !== null) return ep;
            }
            if (w && w.PDFViewerApplication && typeof w.PDFViewerApplication.page === 'number') {
              var pp = parsePageNum(w.PDFViewerApplication.page);
              if (pp !== null) return pp;
            }
            if (w) {
              var wp = parsePageNum(w.curPage || w.pageNo || w.currentPage);
              if (wp !== null) return wp;
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          return null;
        }

        var docs = [];
        collectDocs(document, 0, docs);
        var searchDocs = docs.length > 1 ? docs.slice(1).concat([docs[0]]) : docs;
        var acted = false;

        function tryViewerApi(w, allowHomeUi) {
          if (!w || acted) return false;
          if (targetPage) {
            try {
              if (w.PDFViewerApplication && typeof w.PDFViewerApplication.page === 'number') {
                w.PDFViewerApplication.page = targetPage;
                acted = true;
                return true;
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            // Jihak T-sol viewer (abc202250Viewer.min.js):
            // Ui.goDirect is a boot gatekeeper, NOT page jump.
            // From home/non-ebook scene, call Ui.switchScene('ebook', { pno: p }).
            // From ebook scene, call Ebk.goPage(p, 'ebook').
            try {
              var hasTsolUi = w.Ui && typeof w.Ui.switchScene === 'function';
              var hasTsolEbk = w.Ebk && typeof w.Ebk.goPage === 'function';
              var tsolMap = w.Ebk && w.Ebk.pno2mcode && w.Ebk.pno2mcode.ebook;
              var tsolMetaLoaded = !!(tsolMap && Array.isArray(tsolMap) && tsolMap.length > 1);
              if (hasTsolUi && hasTsolEbk && tsolMetaLoaded) {
                var tsolMin = Number(tsolMap[0]) || 1;
                var tsolMax = tsolMap.length - 1;
                var tsolP = parseInt(targetPage, 10);
                if (!isNaN(tsolP)) {
                  if (tsolP < tsolMin) tsolP = tsolMin;
                  if (tsolP > tsolMax) tsolP = tsolMax;
                  var isTsolHome = !!(w.Ui.scene && w.Ui.scene !== 'ebook');
                  if (!isTsolHome || allowHomeUi) {
                    var tsolBefore = readWindowPage(w);
                    if (w.Ui.scene !== 'ebook') {
                      if (w.Ui.now) w.Ui.now.ebook_pno = tsolP;
                      w.Ui.switchScene('ebook', { pno: tsolP });
                      if (w.Home && typeof w.Home.clearUnitMenu === 'function') {
                        try { w.Home.clearUnitMenu(); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                      }
                      var tsolAfterSwitch = readWindowPage(w);
                      if (tsolBefore === null || tsolAfterSwitch === null || tsolAfterSwitch !== tsolBefore || tsolBefore === tsolP) {
                        acted = true;
                        return true;
                      }
                    } else {
                      var tsolRes = w.Ebk.goPage(tsolP, 'ebook');
                      var tsolIsPromise = !!(tsolRes && typeof tsolRes.then === 'function');
                      var tsolAfter = readWindowPage(w);
                      if (tsolRes !== false && (tsolIsPromise || tsolBefore === null || tsolAfter === null || tsolAfter !== tsolBefore || tsolBefore === tsolP)) {
                        acted = true;
                        return true;
                      }
                      if (allowHomeUi) {
                        if (w.Ui.now) w.Ui.now.ebook_pno = tsolP;
                        w.Ui.switchScene('ebook', { pno: tsolP });
                        var tsolAfterRetry = readWindowPage(w);
                        if (tsolBefore === null || tsolAfterRetry === null || tsolAfterRetry !== tsolBefore || tsolBefore === tsolP) {
                          acted = true;
                          return true;
                        }
                      }
                    }
                  }
                }
              } else if (hasTsolEbk && allowHomeUi && (!w.Ui || w.Ui.scene === 'ebook' || typeof w.Ui.switchScene !== 'function')) {
                var ebkBefore = readWindowPage(w);
                var ebkRes = w.Ebk.goPage(targetPage, 'ebook');
                if (ebkRes !== false) {
                  var ebkAfter = readWindowPage(w);
                  var ebkIsPromise = !!(ebkRes && typeof ebkRes.then === 'function');
                  if (ebkIsPromise || ebkBefore === null || ebkAfter === null || ebkAfter !== ebkBefore || ebkBefore === targetPage) {
                    acted = true;
                    return true;
                  }
                }
              }
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            var gotoTargets = [w.Ui, w.Ebk, w.ebook, w.Book, w.Viewer, w.EBook, w.ebookViewer];
            var gotoMethods = ['gotoPage', 'goPage', 'movePage', 'setPage', 'goDirect'];
            for (var g = 0; g < gotoTargets.length; g++) {
              var obj = gotoTargets[g];
              if (!obj) continue;
              if (!allowHomeUi && w.Ui && w.Ui.scene === 'home' && (obj === w.Ui || obj === w.Ebk)) continue;
              for (var m = 0; m < gotoMethods.length; m++) {
                var mName = gotoMethods[m];
                if (mName === 'goDirect' && obj === w.Ui && typeof obj.switchScene === 'function') continue;
                if (typeof obj[mName] === 'function') {
                  try {
                    var beforePno = readWindowPage(w);
                    var apiRes = (mName === 'goPage' && obj === w.Ebk) ? obj[mName](targetPage, 'ebook') : obj[mName](targetPage);
                    if (apiRes === false) continue;
                    var afterPno = readWindowPage(w);
                    var isPromise = !!(apiRes && typeof apiRes.then === 'function');
                    if (!isPromise && beforePno !== null && afterPno !== null && afterPno === beforePno && beforePno !== targetPage) {
                      continue;
                    }
                    acted = true;
                    return true;
                  } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                }
              }
            }
          } else {
            var stepTargets = [w.Ui, w.ebook, w.Book, w.Viewer, w.EBook, w.ebookViewer];
            var stepMethods = isNext
              ? ['nextPage', 'ebookNext', 'goNextPage', 'next']
              : ['prevPage', 'ebookPrev', 'goPrevPage', 'prev'];
            for (var s = 0; s < stepTargets.length; s++) {
              var sobj = stepTargets[s];
              if (!sobj) continue;
              if (!allowHomeUi && sobj === w.Ui && w.Ui.scene === 'home') continue;
              for (var sm = 0; sm < stepMethods.length; sm++) {
                if (typeof sobj[stepMethods[sm]] === 'function') {
                  try {
                    var stepRes = sobj[stepMethods[sm]]();
                    if (stepRes !== false) {
                      acted = true;
                      return true;
                    }
                  } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                }
              }
            }
          }
          return false;
        }

        function getControlLabel(el) {
          if (!el) return '';
          var img = el.querySelector && el.querySelector('img[alt]');
          var raw = el.textContent || el.value || (el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || (img && img.alt) || '';
          return String(raw).replace(/\\s+/g, ' ').trim();
        }

        var GO_LABEL_RE = /^(?:go|move|jump|ok|apply|submit|enter|이동|확인|바로가기|적용|선택|검색|페이지\\s*이동|쪽\\s*이동)(?:\\s*[>→›»!])?\$/i;

        function findGoButton(inp, scope, win) {
          if (scope && typeof scope.querySelector === 'function') {
            var explicit = scope.querySelector(
              'input[type="submit"], button[type="submit"], ' +
              '[class~="go" i], [class~="go_page" i], [class~="btn_go" i], [class~="btn-go" i], [class~="btnGo"], ' +
              '[id="go" i], [id="btnGo" i], [id="btn_go" i], [id="btn-go" i], ' +
              '[title*="이동"], [aria-label*="이동"], [title="GO" i], [aria-label="GO" i]'
            );
            if (explicit && isClickable(explicit, win, true)) return explicit;
            var candidates = scope.querySelectorAll('button, a, input[type="button"], [role="button"]');
            for (var c = 0; c < candidates.length; c++) {
              var el = candidates[c];
              if (!isClickable(el, win, true)) continue;
              var label = getControlLabel(el);
              if (GO_LABEL_RE.test(label)) return el;
            }
          }
          var sib = inp && inp.nextElementSibling;
          if (sib && isClickable(sib, win, true)) {
            var tag = String(sib.tagName || '').toLowerCase();
            if (tag === 'button' || tag === 'a' || tag === 'input') return sib;
          }
          return null;
        }

        function dispatchEnterSequence(inp, win) {
          var enterDown = makeKeyEvent(win, 'keydown', 'Enter', 'Enter', 13, 0);
          var notCanceled = inp.dispatchEvent(enterDown);
          if (notCanceled !== false) {
            var enterPress = makeKeyEvent(win, 'keypress', 'Enter', 'Enter', 13, 13);
            notCanceled = inp.dispatchEvent(enterPress);
          }
          try { inp.dispatchEvent(makeEvent(win, 'Event', 'change', { bubbles: true })); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          inp.dispatchEvent(makeKeyEvent(win, 'keyup', 'Enter', 'Enter', 13, 0));
          return notCanceled !== false;
        }

        function isTextLikeInput(inp) {
          var t = String((inp && inp.type) || 'text').toLowerCase();
          if (t === 'hidden' || t === 'checkbox' || t === 'radio' || t === 'button' || t === 'submit' || t === 'reset' || t === 'file' || t === 'color' || t === 'range') {
            return false;
          }
          return true;
        }

        function tryGotoInput(doc) {
          if (!doc || !targetPage || acted) return false;
          try {
            var inputs = doc.querySelectorAll(
              '#page_go_ebook input, #home_go_ebook input, ' +
              'input.page, input[class*="page" i], input[id*="page" i], input[name*="page" i], ' +
              'input[id*="pno" i], input[class*="pno" i], ' +
              'input[aria-label*="쪽"], input[placeholder*="쪽"], ' +
              'input[aria-label*="페이지"], input[placeholder*="페이지"], ' +
              'input[aria-label*="이동"], input[placeholder*="이동"], ' +
              '.footer input[type="text"], .footer input[type="number"], ' +
              '.toolbar input[type="text"], .toolbar input[type="number"], ' +
              '.paging input[type="text"], .paging input[type="number"]'
            );
            var win = getWin(doc);
            for (var i = 0; i < inputs.length; i++) {
              var inp = inputs[i];
              if (!isTextLikeInput(inp)) continue;
              if (isInsideTocOrSidebar(inp)) continue;
              if (inp.disabled || inp.readOnly) continue;
              if (inp.offsetParent === null && !(inp.getClientRects && inp.getClientRects().length > 0)) continue;
              var beforePno = readWindowPage(win);
              if (typeof inp.focus === 'function') inp.focus();
              setInputValue(inp, targetPage, win);
              var inputEvt;
              try {
                var InputEvtCtor = (win && win.InputEvent) || window.InputEvent;
                inputEvt = new InputEvtCtor('input', {
                  bubbles: true, cancelable: false, composed: true,
                  inputType: 'insertText', data: String(targetPage)
                });
              } catch (_) {
                inputEvt = makeEvent(win, 'Event', 'input', { bubbles: true, composed: true });
              }
              inp.dispatchEvent(inputEvt);
              inp.dispatchEvent(makeEvent(win, 'Event', 'change', { bubbles: true }));

              var scope = (inp.closest && inp.closest('#home_go_ebook, #page_go_ebook, form, .page_box, .page-box, .paging, .page_nav, .page-nav, .footer, .toolbar, [class*="footer" i], [class*="toolbar" i], [class*="control" i]')) || inp.parentElement;
              var goBtn = findGoButton(inp, scope, win);
              var moved = false;
              if (goBtn) {
                try { inp.dispatchEvent(makeEvent(win, 'FocusEvent', 'blur', { bubbles: false })); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                try { inp.dispatchEvent(makeEvent(win, 'FocusEvent', 'focusout', { bubbles: true })); } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                synthesizeClick(goBtn, win);
                var afterBtnPno = readWindowPage(win);
                if (afterBtnPno === targetPage || (beforePno !== null && afterBtnPno !== null && afterBtnPno !== beforePno)) {
                  moved = true;
                }
              }
              if (!moved) {
                if (typeof inp.focus === 'function') inp.focus();
                var enterNotCanceled = dispatchEnterSequence(inp, win);
                var afterEnterPno = readWindowPage(win);
                if (afterEnterPno === targetPage || (beforePno !== null && afterEnterPno !== null && afterEnterPno !== beforePno)) {
                  moved = true;
                } else if (inp.form && enterNotCanceled) {
                  try {
                    if (typeof inp.form.requestSubmit === 'function') {
                      inp.form.requestSubmit();
                    } else if (typeof inp.form.dispatchEvent === 'function') {
                      var subEvt = makeEvent(win, 'Event', 'submit', { bubbles: true, cancelable: true });
                      var subNotCanceled = inp.form.dispatchEvent(subEvt);
                      if (subNotCanceled && typeof inp.form.submit === 'function' && inp.form.getAttribute && inp.form.getAttribute('action')) {
                        inp.form.submit();
                      }
                    }
                  } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
                }
              }
              var finalPno = readWindowPage(win);
              if (beforePno !== null && finalPno !== null && finalPno === beforePno && beforePno !== targetPage) {
                continue;
              }
              acted = true;
              return true;
            }
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          return false;
        }

        function tryClickBtn(doc, sel) {
          if (!doc || acted) return false;
          var win = getWin(doc);
          var list = doc.querySelectorAll(sel);
          for (var i = 0; i < list.length; i++) {
            var b = list[i];
            if (isClickable(b, win)) {
              try { synthesizeClick(b, win); acted = true; return true; } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
            }
          }
          return false;
        }

        function dispatchNavKeys(doc) {
          if (!doc) return false;
          var win = getWin(doc);
          var el = doc.body || doc;
          var dispatched = false;
          try {
            var downEvt = new KeyboardEvent('keydown', {
              bubbles: true, cancelable: true, view: win,
              key: '$key', code: '$key',
              keyCode: $keyCode, which: $keyCode
            });
            downEvt.__bstSynthetic = true;
            el.dispatchEvent(downEvt);
            var upEvt = new KeyboardEvent('keyup', {
              bubbles: true, cancelable: true, view: win,
              key: '$key', code: '$key',
              keyCode: $keyCode, which: $keyCode
            });
            upEvt.__bstSynthetic = true;
            el.dispatchEvent(upEvt);
            dispatched = true;
          } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          if (!dispatched) {
            try {
              var winDown = new KeyboardEvent('keydown', {
                bubbles: true, cancelable: true, view: win,
                key: '$key', code: '$key',
                keyCode: $keyCode, which: $keyCode
              });
              winDown.__bstSynthetic = true;
              win.dispatchEvent(winDown);
              dispatched = true;
            } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
          }
          return dispatched;
        }

        if (targetPage) {
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryViewerApi(searchDocs[i].defaultView || window);
          }
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryGotoInput(searchDocs[i]);
          }
          // If still unacted on cover/home scene, allow w.Ui goto API directly.
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryViewerApi(searchDocs[i].defaultView || window, true);
          }
        } else {
          if (window.Ui && window.Ui.scene === 'home' && isNext) {
            for (var h = 0; h < searchDocs.length && !acted; h++) {
              var firstCh = searchDocs[h].querySelector('#home .list li a, #home .list li, .main_list li a, .toc li a');
              if (firstCh && isClickable(firstCh, getWin(searchDocs[h]), true)) {
                try { synthesizeClick(firstCh, getWin(searchDocs[h])); acted = true; } catch (err) { console.debug('[tbp-dhash] skipped:', err); }
              }
            }
          }

          // Prefer publisher viewer JS API first so TOC/sidebar arrows are
          // never mistaken for textbook page-turn controls.
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryViewerApi(searchDocs[i].defaultView || window);
          }
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryClickBtn(searchDocs[i], '$exactSel');
          }
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryClickBtn(searchDocs[i], '$looseSel');
          }
          // Fallback: if on home/cover scene and no chapter/button matched, try w.Ui step API.
          for (var i = 0; i < searchDocs.length && !acted; i++) {
            tryViewerApi(searchDocs[i].defaultView || window, true);
          }
          if (!acted) {
            var targetDoc = searchDocs[0] || document;
            if (dispatchNavKeys(targetDoc)) acted = true;
            if (targetDoc !== document) {
              if (dispatchNavKeys(document)) acted = true;
            }
          }
        }

        if (isCanva && acted) {
          if (typeof window.__bstCanvaPage !== 'number') window.__bstCanvaPage = 1;
          if (targetPage) {
            window.__bstCanvaPage = targetPage;
          } else if (isNext) {
            window.__bstCanvaPage++;
          } else if (window.__bstCanvaPage > 1) {
            window.__bstCanvaPage--;
          }
        }

        if (window.__bstScheduleBurstCheck) {
          window.__bstScheduleBurstCheck();
        } else if (window.checkPage) {
          setTimeout(window.checkPage, 50);
          setTimeout(window.checkPage, 150);
          setTimeout(window.checkPage, 300);
        }
                return JSON.stringify({ acted: acted });
      })();
    ''';

    final rawResult = await _executeScript(script);
    final acted = _parseNavActedResult(rawResult);
    if (acted) {
      triggerBurstCapture(immediate: false);
    }
    return acted;
  }

  /// Parses the JS return value from [navigatePage].
  /// Returns `true` when [raw] is null/empty (e.g. headless test controller
  /// without an evaluator) to preserve headless fallback behavior, and `false`
  /// when JS explicitly returns `false` or `{"acted": false}`.
  static bool _parseNavActedResult(String? raw) {
    if (raw == null) return true;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == 'null' || trimmed == 'undefined') {
      return true;
    }
    if (trimmed == 'true' || trimmed == '"true"') return true;
    if (trimmed == 'false' || trimmed == '"false"') return false;
    try {
      dynamic decoded = jsonDecode(trimmed);
      if (decoded is String) {
        final inner = decoded.trim();
        if (inner == 'true') return true;
        if (inner == 'false') return false;
        decoded = jsonDecode(inner);
      }
      if (decoded is bool) return decoded;
      if (decoded is Map && decoded.containsKey('acted')) {
        return decoded['acted'] == true;
      }
    } catch (err) { debugPrint('[BodockTbpDhash] suppressed error: $err'); }
    return true;
  }

  void _startBackgroundPolling() {
    _focusPollingTimer?.cancel();
    _focusPollingTimer = Timer.periodic(pollingInterval, (_) {
      if (!_disposed) unawaited(_runLightweightCheck(force: false));
    });
  }

  void requestLightweightCheck({bool force = true}) {
    if (_disposed) return;
    _runLightweightCheck(force: force);
  }

  void requestHashNow({bool force = false}) {
    if (!_disposed) {
      unawaited(force ? _requestHashFromJs() : _runLightweightCheck(force: false));
    }
  }

  Future<void> _requestHashFromJs() async {
    await _executeScript(buildHashJsScript(channelName: jsChannelName));
  }

  Future<void> _runLightweightCheck({bool force = false}) async {
    if (_checkInFlight && !force) return;
    _checkInFlight = true;
    try {
      await _executeScript(buildLightweightCheckJsScript(force: force));
    } finally {
      _checkInFlight = false;
    }
  }

  void _onNewHash(String newHash) {
    if (newHash.isEmpty) return;
    _knownHashes.add(newHash);
    if (_currentDhash != newHash) {
      _currentDhash = newHash;
      onDhashChanged(newHash);
    }
  }

  Future<String?> _executeScript(String script) async {
    final ctrl = _controller;
    if (ctrl == null || _disposed) return null;
    try {
      return await ctrl.evaluateJavascript(script).timeout(scriptTimeout);
    } catch (_) {
      return null;
    }
  }

  /// Returns a lightweight JS probe that checks whether the loaded WebView
  /// actually painted visible content (text, loaded image, canvas, iframe, or
  /// non-trivial SVG/video) rather than staying on a white blank screen.
  static String buildContentReadinessProbeJs() {
    return r'''
(function() {
  try {
    var readyState = (document && document.readyState) ? document.readyState : '';
    var body = document && document.body;
    if (!body) return JSON.stringify({ ready: false, reason: 'no_body', readyState: readyState });
    var textLen = (body.innerText || '').trim().length;
    if (textLen >= 2) {
      return JSON.stringify({ ready: true, reason: 'text', readyState: readyState, textLen: textLen });
    }
    var imgs = document.querySelectorAll('img');
    for (var i = 0; i < imgs.length; i++) {
      var img = imgs[i];
      if (img && img.complete && img.naturalWidth > 0) {
        var r = img.getBoundingClientRect();
        if (r && r.width >= 32 && r.height >= 32) {
          return JSON.stringify({ ready: true, reason: 'img', readyState: readyState });
        }
      }
    }
    var media = document.querySelectorAll('canvas, iframe, svg, video');
    for (var j = 0; j < media.length; j++) {
      var el = media[j];
      var mr = el && el.getBoundingClientRect ? el.getBoundingClientRect() : null;
      if (mr && mr.width >= 64 && mr.height >= 64) {
        return JSON.stringify({ ready: true, reason: el.tagName.toLowerCase(), readyState: readyState });
      }
    }
    return JSON.stringify({ ready: false, reason: 'blank', readyState: readyState, textLen: textLen });
  } catch (e) {
    return JSON.stringify({ ready: false, reason: 'error' });
  }
})();
''';
  }

  /// Parses the result of [buildContentReadinessProbeJs].
  static bool parseContentReadinessResult(dynamic raw) {
    if (raw == null) return false;
    if (raw is bool) return raw;
    if (raw is Map) return raw['ready'] == true;
    var text = raw.toString().trim();
    if (text.isEmpty || text == 'null' || text == 'undefined') return false;
    try {
      dynamic decoded = jsonDecode(text);
      if (decoded is String) {
        decoded = jsonDecode(decoded);
      }
      if (decoded is Map) {
        return decoded['ready'] == true;
      }
      if (decoded is bool) return decoded;
    } catch (err) { debugPrint('[BodockTbpDhash] suppressed error: $err'); }
    return text.contains('"ready":true');
  }

  /// Evaluates [buildContentReadinessProbeJs] on the attached controller.
  Future<bool> checkContentReadiness() async {
    if (_disposed) return false;
    final raw = await _executeScript(buildContentReadinessProbeJs());
    return parseContentReadinessResult(raw);
  }

  void dispose({bool runJsCleanup = true}) {
    final ctrl = _controller;
    _disposed = true;
    _focusPollingTimer?.cancel();
    _focusPollingTimer = null;
    _cancelBurstTimers();
    _controller = null;
    if (runJsCleanup && ctrl != null && !ctrl.isDisposed) {
      unawaited(
        ctrl
            .evaluateJavascript('if (window.__bstCleanup) { window.__bstCleanup(); }')
            .timeout(const Duration(milliseconds: 120))
            .catchError((_) => null),
      );
    }
  }
}
