/*!
 * Bo-dock Third-Party Module SDK v2.0.0
 * 4-Tier Public WebView Sandbox API with automatic Local Dev Mock Mode.
 * Zero-dependency UMD/global SDK.
 * Copyright (c) 2026 Bo-dock Project. MIT License.
 */
(function (root, factory) {
  var sdk = factory(root);
  if (typeof module === 'object' && module.exports) {
    module.exports = sdk;
  } else if (typeof define === 'function' && define.amd) {
    define([], function () {
      return sdk;
    });
  }
  if (root) {
    root.BodockSDK = sdk;
  }
  if (typeof window !== 'undefined') {
    window.BodockSDK = sdk;
  }
})(typeof globalThis !== 'undefined' ? globalThis : (typeof self !== 'undefined' ? self : this), function (globalScope) {
  'use strict';

  var SDK_VERSION = '2.0.0';
  var KV_PREFIX = 'bodock_sdk_kv_';
  var STORAGE_PREFIX = 'bodock_sdk_storage_';
  var memoryStore = Object.create(null);

  var ALLOWED_PUBLIC_SERVICES = {
    school: true,
    neis: true,
    timetable: true,
    kv: true,
    toast: true,
    theme: true,
    storage: true,
    widget: true
  };
  var ALLOWED_OS_METHODS = {
    openUrl: true,
    openDeepLink: true
  };

  var widgetResizeListeners = [];
  var currentWidgetSize = null;

  function classifyWidgetSize(spanX, spanY) {
    var area = spanX * spanY;
    if (area <= 1) return 'micro';
    if (area <= 2) return 'small';
    if (area <= 4) return 'medium';
    return 'large';
  }

  function readWidgetQueryParams() {
    var result = { isWidgetMode: false, widgetId: 'default', spanX: 2, spanY: 2, theme: null };
    try {
      if (typeof window !== 'undefined') {
        if (window.__BODOCK_WIDGET_MODE__ === true) {
          result.isWidgetMode = true;
        }
        if (typeof window.__BODOCK_WIDGET_ID__ === 'string' && window.__BODOCK_WIDGET_ID__.trim()) {
          result.widgetId = window.__BODOCK_WIDGET_ID__.trim();
        }
        if (typeof window.__BODOCK_WIDGET_SPAN_X__ === 'number') {
          result.spanX = window.__BODOCK_WIDGET_SPAN_X__;
        }
        if (typeof window.__BODOCK_WIDGET_SPAN_Y__ === 'number') {
          result.spanY = window.__BODOCK_WIDGET_SPAN_Y__;
        }
        var querySources = [];
        if (window.location && window.location.search) {
          querySources.push(window.location.search);
        }
        if (window.location && window.location.hash) {
          var hashIdx = window.location.hash.indexOf('?');
          if (hashIdx !== -1 && hashIdx + 1 < window.location.hash.length) {
            querySources.push(window.location.hash.slice(hashIdx));
          }
        }
        for (var qi = 0; qi < querySources.length; qi++) {
          var params = new URLSearchParams(querySources[qi]);
          var wParam = params.get('widget');
          if (
            params.get('bodock_mode') === 'widget' ||
            params.get('mode') === 'widget' ||
            wParam === '1' ||
            (typeof wParam === 'string' && wParam.trim().length > 0 && wParam !== '0' && wParam !== 'false')
          ) {
            result.isWidgetMode = true;
          }
          if (typeof wParam === 'string' && wParam.trim().length > 0 && wParam !== '1') {
            result.widgetId = wParam.trim();
          }
          var sx = Number(params.get('spanX'));
          var sy = Number(params.get('spanY'));
          if (Number.isFinite(sx) && sx >= 1) result.spanX = Math.floor(sx);
          if (Number.isFinite(sy) && sy >= 1) result.spanY = Math.floor(sy);
          var th = params.get('theme');
          if (th === 'dark' || th === 'light') result.theme = th;
        }
      }
    } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] query parse error:', err);
    }
    return result;
  }

  function getWidgetSizeSnapshot() {
    if (currentWidgetSize) {
      return {
        spanX: currentWidgetSize.spanX,
        spanY: currentWidgetSize.spanY,
        sizeClass: classifyWidgetSize(currentWidgetSize.spanX, currentWidgetSize.spanY)
      };
    }
    var q = readWidgetQueryParams();
    return {
      spanX: q.spanX,
      spanY: q.spanY,
      sizeClass: classifyWidgetSize(q.spanX, q.spanY)
    };
  }

  function notifyWidgetResize(spanX, spanY) {
    var sx = Math.max(1, Math.floor(Number(spanX) || 2));
    var sy = Math.max(1, Math.floor(Number(spanY) || 2));
    currentWidgetSize = { spanX: sx, spanY: sy };
    var snapshot = getWidgetSizeSnapshot();
    for (var i = 0; i < widgetResizeListeners.length; i++) {
      try {
        widgetResizeListeners[i](snapshot);
      } catch (err) {
        if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] widgetResize listener error:', err);
      }
    }
  }

  if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
    window.addEventListener('bodock:widget-resize', function (ev) {
      if (ev && ev.detail) {
        notifyWidgetResize(ev.detail.spanX, ev.detail.spanY);
      }
    });
    function getExpectedParentOrigin() {
      try {
        if (typeof window.__BODOCK_PARENT_ORIGIN__ === 'string') {
          var explicit = new URL(window.__BODOCK_PARENT_ORIGIN__).origin;
          if (explicit && explicit !== 'null') return explicit;
        }
      } catch (_) {
        /* ignore invalid explicit parent origin */
      }
      try {
        if (typeof document !== 'undefined' && document.referrer) {
          var refOrigin = new URL(document.referrer).origin;
          if (refOrigin && refOrigin !== 'null') return refOrigin;
        }
      } catch (_) {
        /* ignore invalid document.referrer origin */
      }
      try {
        if (window.location && window.location.origin && window.location.origin !== 'null') {
          return window.location.origin;
        }
      } catch (_) {
        /* ignore inaccessible window.location origin */
      }
      return null;
    }
    window.addEventListener('message', function (ev) {
      if (!ev || !window.parent || window.parent === window || ev.source !== window.parent) {
        return;
      }
      var expectedOrigin = getExpectedParentOrigin();
      if (!expectedOrigin || ev.origin !== expectedOrigin) {
        return;
      }
      if (ev.data && typeof ev.data === 'object' && ev.data.type === 'bodock:widget-resize') {
        notifyWidgetResize(ev.data.spanX, ev.data.spanY);
      }
    });
  }

  function getBridge() {
    if (typeof window !== 'undefined' && window.BodockBridge) {
      return window.BodockBridge;
    }
    if (globalScope && globalScope.BodockBridge) {
      return globalScope.BodockBridge;
    }
    return null;
  }

  function getNativeInjected() {
    if (typeof window !== 'undefined' && window.__BODOCK_WEBVIEW_BRIDGE__) {
      return window.__BODOCK_WEBVIEW_BRIDGE__;
    }
    if (globalScope && globalScope.__BODOCK_WEBVIEW_BRIDGE__) {
      return globalScope.__BODOCK_WEBVIEW_BRIDGE__;
    }
    return null;
  }

  function detectNative() {
    return Boolean(getBridge() || getNativeInjected());
  }

  function getModuleNamespace() {
    try {
      if (typeof window !== 'undefined') {
        if (window.__BODOCK_MODULE_ID__) {
          return String(window.__BODOCK_MODULE_ID__);
        }
        if (window.location && window.location.search) {
          var params = new URLSearchParams(window.location.search);
          var id = params.get('moduleId') || params.get('id');
          if (id) return id;
        }
      }
    } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    return 'third-party-module';
  }

  function hasLocalStorage() {
    try {
      return typeof window !== 'undefined' && Boolean(window.localStorage);
    } catch (_) {
      return false;
    }
  }

  function formatYmd(date) {
    var y = date.getFullYear();
    var m = String(date.getMonth() + 1).padStart(2, '0');
    var d = String(date.getDate()).padStart(2, '0');
    return '' + y + m + d;
  }

  function formatKoreanDateLabel(date) {
    var weekdays = ['일', '월', '화', '수', '목', '금', '토'];
    return (date.getMonth() + 1) + '월 ' + date.getDate() + '일 (' + weekdays[date.getDay()] + ') 급식';
  }

  // --- Mock Generators for Standalone Local Browser Dev ---

  function buildMockProfile() {
    return {
      schoolId: 'bodock-demo-hs',
      schoolName: '보독고등학교 (로컬 개발 모드)',
      grade: 2,
      classNo: 3,
      mode: 'classroom',
      role: 'classroom',
      schoolKind: 'high',
      atptCode: 'J10',
      sdSchulCode: '7530000'
    };
  }

  function buildMockWeekDays() {
    return [
      [
        { period: 1, subject: '문학', teacher: '김지훈', room: '2-3' },
        { period: 2, subject: '수학Ⅰ', teacher: '박서연', room: '2-3' },
        { period: 3, subject: '영어Ⅰ', teacher: '이민수', room: '2-3' },
        { period: 4, subject: '물리학Ⅰ', teacher: '최현우', room: '과학실2' },
        { period: 5, subject: '정보', teacher: '정다은', room: '컴퓨터실' },
        { period: 6, subject: '체육', teacher: '강태양', room: '체육관' }
      ],
      [
        { period: 1, subject: '영어Ⅰ', teacher: '이민수', room: '2-3' },
        { period: 2, subject: '한국사', teacher: '윤하늘', room: '2-3' },
        { period: 3, subject: '수학Ⅰ', teacher: '박서연', room: '2-3' },
        { period: 4, subject: '화학Ⅰ', teacher: '오세훈', room: '화학실' },
        { period: 5, subject: '문학', teacher: '김지훈', room: '2-3' },
        { period: 6, subject: '미술', teacher: '한소희', room: '미술실' }
      ],
      [
        { period: 1, subject: '수학Ⅰ', teacher: '박서연', room: '2-3' },
        { period: 2, subject: '정보', teacher: '정다은', room: '컴퓨터실' },
        { period: 3, subject: '문학', teacher: '김지훈', room: '2-3' },
        { period: 4, subject: '영어Ⅰ', teacher: '이민수', room: '2-3' },
        { period: 5, subject: '물리학Ⅰ', teacher: '최현우', room: '과학실2' },
        { period: 6, subject: '창체', teacher: '담임', room: '2-3' }
      ],
      [
        { period: 1, subject: '한국사', teacher: '윤하늘', room: '2-3' },
        { period: 2, subject: '화학Ⅰ', teacher: '오세훈', room: '화학실' },
        { period: 3, subject: '수학Ⅰ', teacher: '박서연', room: '2-3' },
        { period: 4, subject: '문학', teacher: '김지훈', room: '2-3' },
        { period: 5, subject: '영어Ⅰ', teacher: '이민수', room: '2-3' },
        { period: 6, subject: '음악', teacher: '서유진', room: '음악실' }
      ],
      [
        { period: 1, subject: '물리학Ⅰ', teacher: '최현우', room: '과학실2' },
        { period: 2, subject: '영어Ⅰ', teacher: '이민수', room: '2-3' },
        { period: 3, subject: '정보', teacher: '정다은', room: '컴퓨터실' },
        { period: 4, subject: '수학Ⅰ', teacher: '박서연', room: '2-3' },
        { period: 5, subject: '한국사', teacher: '윤하늘', room: '2-3' },
        { period: 6, subject: '자율활동', teacher: '담임', room: '2-3' }
      ]
    ];
  }

  function buildMockTimetableToday(options) {
    var opts = options || {};
    var grade = typeof opts.grade === 'number' ? opts.grade : 2;
    var classNo = typeof opts.classNo === 'number' ? opts.classNo : 3;
    var now = new Date();
    var rawDay = now.getDay();
    var isWeekend = rawDay === 0 || rawDay === 6;
    var weekday = typeof opts.weekday === 'number' ? opts.weekday : (isWeekend ? 1 : rawDay);
    var days = buildMockWeekDays();
    var dayIndex = Math.max(0, Math.min(4, weekday - 1));
    return {
      grade: grade,
      classNo: classNo,
      weekday: weekday,
      isWeekend: isWeekend,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      periods: days[dayIndex],
      origin: 'mock',
      updatedAt: Date.now()
    };
  }

  function buildMockTimetableWeek(options) {
    var opts = options || {};
    var base = buildMockTimetableToday(opts);
    base.offset = typeof opts.offset === 'number' ? opts.offset : 0;
    base.days = buildMockWeekDays();
    return base;
  }

  var MOCK_MENUS = [
    {
      dishes: [
        '현미밥',
        '쇠고기미역국 (5.6.16)',
        '돈육김치볶음 (5.6.9.10)',
        '치즈계란말이 (1.2)',
        '배추김치 (9)',
        '샤인머스캣'
      ],
      calories: '792.4 Kcal',
      allergies: ['1', '2', '5', '6', '9', '10', '16']
    },
    {
      dishes: [
        '찰보리밥',
        '어묵국 (1.5.6)',
        '치킨마요덮밥 (1.2.5.6.15)',
        '시금치나물 (5.6)',
        '깍두기 (9)',
        '요구르트 (2)'
      ],
      calories: '835.0 Kcal',
      allergies: ['1', '2', '5', '6', '9', '15']
    },
    {
      dishes: [
        '기장밥',
        '순두부찌개 (1.5.6.9.10.18)',
        '수제등심돈까스 (1.2.5.6.10.12)',
        '양배추샐러드 (1.5)',
        '배추김치 (9)',
        '감귤'
      ],
      calories: '868.2 Kcal',
      allergies: ['1', '2', '5', '6', '9', '10', '12', '18']
    }
  ];

  function buildMockMeal(options) {
    var opts = options || {};
    var offsetDays = typeof opts.offsetDays === 'number' ? opts.offsetDays : 0;
    var target;
    if (typeof opts.ymd === 'string' && /^\d{8}$/.test(opts.ymd)) {
      target = new Date(
        Number(opts.ymd.slice(0, 4)),
        Number(opts.ymd.slice(4, 6)) - 1,
        Number(opts.ymd.slice(6, 8))
      );
    } else {
      target = new Date();
      target.setDate(target.getDate() + offsetDays);
    }
    var ymd = formatYmd(target);
    var pick = MOCK_MENUS[(target.getDate() + Math.abs(offsetDays)) % MOCK_MENUS.length];
    return {
      ymd: ymd,
      requestedYmd: ymd,
      isExactDate: true,
      dateLabel: formatKoreanDateLabel(target),
      offsetDays: offsetDays,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      dishes: pick.dishes.slice(),
      calories: pick.calories,
      allergies: pick.allergies.slice(),
      origin: 'mock',
      updatedAt: Date.now()
    };
  }

  function buildMockMonthMeals(options) {
    var opts = options || {};
    var now = new Date();
    var year = typeof opts.year === 'number' ? opts.year : now.getFullYear();
    var month = typeof opts.month === 'number' ? opts.month : now.getMonth() + 1;
    var daysInMonth = new Date(year, month, 0).getDate();
    var days = [];
    for (var d = 1; d <= daysInMonth; d++) {
      var dt = new Date(year, month - 1, d);
      var dow = dt.getDay();
      if (dow === 0 || dow === 6) continue;
      days.push(buildMockMeal({ ymd: formatYmd(dt) }));
    }
    return {
      year: year,
      month: month,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      days: days,
      origin: 'mock',
      updatedAt: Date.now()
    };
  }

  function buildMockSchedule(options) {
    var opts = options || {};
    var now = new Date();
    var year = typeof opts.year === 'number' ? opts.year : now.getFullYear();
    var month = typeof opts.month === 'number' ? opts.month : now.getMonth() + 1;
    var ym = '' + year + String(month).padStart(2, '0');
    return {
      year: year,
      month: month,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      events: [
        { ymd: ym + '05', title: '학급 자치 회의', gradeScopes: [1, 2, 3], isHoliday: false },
        { ymd: ym + '14', title: '교내 창의융합 발표회', gradeScopes: [1, 2], isHoliday: false },
        { ymd: ym + '22', title: '재량휴업일', gradeScopes: [1, 2, 3], isHoliday: true }
      ],
      origin: 'mock',
      updatedAt: Date.now()
    };
  }

  function buildMockTheme() {
    var qTheme = readWidgetQueryParams().theme;
    var prefersLight = qTheme === 'light';
    if (!qTheme) {
      try {
        if (typeof window !== 'undefined' && typeof window.matchMedia === 'function') {
          prefersLight = window.matchMedia('(prefers-color-scheme: light)').matches;
        }
      } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    }
    if (prefersLight) {
      return {
        mode: 'light',
        accentColor: '#2563EB',
        backgroundColor: '#F8FAFC',
        surfaceColor: '#FFFFFF',
        cardColor: '#FFFFFF',
        textColor: '#0F172A',
        mutedTextColor: '#475569',
        borderColor: '#E2E8F0'
      };
    }
    return {
      mode: 'dark',
      accentColor: '#3B82F6',
      backgroundColor: '#0A0D14',
      surfaceColor: '#111726',
      cardColor: '#151E30',
      textColor: '#F8FAFC',
      mutedTextColor: '#94A3B8',
      borderColor: '#26334D'
    };
  }

  function showDevToast(message) {
    var text = String(message == null ? '' : message);
    if (typeof document === 'undefined' || !document.body) {
      if (typeof console !== 'undefined' && console.info) {
        console.info('[BodockSDK Toast]', text);
      }
      return;
    }

    var existing = document.getElementById('__bodock_sdk_toast__');
    if (existing && existing.parentNode) {
      existing.parentNode.removeChild(existing);
    }

    var el = document.createElement('div');
    el.id = '__bodock_sdk_toast__';
    el.textContent = text;
    el.setAttribute('role', 'status');
    el.style.position = 'fixed';
    el.style.left = '50%';
    el.style.bottom = '28px';
    el.style.transform = 'translateX(-50%) translateY(8px)';
    el.style.zIndex = '2147483647';
    el.style.padding = '11px 18px';
    el.style.borderRadius = '12px';
    el.style.background = 'rgba(21, 30, 48, 0.96)';
    el.style.border = '1px solid rgba(59, 130, 246, 0.55)';
    el.style.boxShadow = '0 12px 32px rgba(0, 0, 0, 0.45)';
    el.style.color = '#F8FAFC';
    el.style.fontFamily = 'Pretendard, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
    el.style.fontSize = '13px';
    el.style.fontWeight = '600';
    el.style.letterSpacing = '-0.01em';
    el.style.opacity = '0';
    el.style.transition = 'opacity 180ms ease, transform 180ms ease';
    el.style.pointerEvents = 'none';
    document.body.appendChild(el);

    if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(function () {
        el.style.opacity = '1';
        el.style.transform = 'translateX(-50%) translateY(0)';
      });
    } else {
      el.style.opacity = '1';
      el.style.transform = 'translateX(-50%) translateY(0)';
    }

    setTimeout(function () {
      el.style.opacity = '0';
      el.style.transform = 'translateX(-50%) translateY(8px)';
      setTimeout(function () {
        if (el.parentNode) el.parentNode.removeChild(el);
      }, 220);
    }, 2400);
  }

  async function callBridge(service, method, params) {
    var allowedOs = service === 'os' && !!ALLOWED_OS_METHODS[method];
    if (!ALLOWED_PUBLIC_SERVICES[service] && !allowedOs) {
      throw new Error(
        '[BodockSDK] Forbidden service "' + service + '". Third-party modules may only access public APIs (school, neis, timetable, kv, toast, theme, storage, widget, os.openUrl, os.openDeepLink).'
      );
    }
    var payload = params && typeof params === 'object' ? params : {};
    var bridge = getNativeInjected() || getBridge();
    if (bridge) {
      if (typeof bridge.invoke === 'function') {
        return { handled: true, value: await bridge.invoke(service, method, payload) };
      }
      if (typeof bridge.ipcCall === 'function') {
        return { handled: true, value: await bridge.ipcCall(service, method, payload) };
      }
      if (bridge.ipc && typeof bridge.ipc.call === 'function') {
        return { handled: true, value: await bridge.ipc.call(service, method, payload) };
      }
      if (typeof bridge.call === 'function') {
        return { handled: true, value: await bridge.call(service, method, payload) };
      }
    }
    return { handled: false, value: null };
  }

  function localRead(prefix, key) {
    var fullKey = prefix + getModuleNamespace() + ':' + String(key);
    if (hasLocalStorage()) {
      try {
        var raw = window.localStorage.getItem(fullKey);
        if (raw === null) return null;
        try {
          return JSON.parse(raw);
        } catch (_) {
          return raw;
        }
      } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    }
    return Object.prototype.hasOwnProperty.call(memoryStore, fullKey)
      ? memoryStore[fullKey]
      : null;
  }

  function localWrite(prefix, key, value) {
    var fullKey = prefix + getModuleNamespace() + ':' + String(key);
    if (hasLocalStorage()) {
      try {
        window.localStorage.setItem(fullKey, JSON.stringify(value));
        return;
      } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    }
    memoryStore[fullKey] = value;
  }

  function localRemove(prefix, key) {
    var fullKey = prefix + getModuleNamespace() + ':' + String(key);
    if (hasLocalStorage()) {
      try {
        window.localStorage.removeItem(fullKey);
        return;
      } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    }
    delete memoryStore[fullKey];
  }

  function localClear(prefix) {
    var scopePrefix = prefix + getModuleNamespace() + ':';
    if (hasLocalStorage()) {
      try {
        var toDelete = [];
        for (var i = 0; i < window.localStorage.length; i++) {
          var k = window.localStorage.key(i);
          if (k && k.indexOf(scopePrefix) === 0) {
            toDelete.push(k);
          }
        }
        for (var j = 0; j < toDelete.length; j++) {
          window.localStorage.removeItem(toDelete[j]);
        }
        return;
      } catch (err) {
      if (typeof console !== 'undefined' && console.debug) console.debug('[bodock-sdk] ignored error:', err);
    }
    }
    Object.keys(memoryStore).forEach(function (k) {
      if (k.indexOf(scopePrefix) === 0) {
        delete memoryStore[k];
      }
    });
  }

  var ALLOWED_URL_SCHEMES = { 'https:': 1, 'http:': 1, 'mailto:': 1, 'bodock:': 1, 'boardest:': 1 };
  function isAllowedExternalUrl(rawUrl) {
    try {
      var trimmed = String(rawUrl || '').trim();
      if (!trimmed || /[\x00-\x1F\x7F]/.test(trimmed)) return false;
      var parsed = new URL(trimmed);
      return !!ALLOWED_URL_SCHEMES[String(parsed.protocol || '').toLowerCase()];
    } catch (_) {
      return false;
    }
  }

  var BodockSDK = {
    version: SDK_VERSION,

    get isNative() {
      return detectNative();
    },

    school: {
      async getProfile() {
        var bridged = await callBridge('school', 'getProfile', {});
        var res = bridged.handled ? bridged.value : buildMockProfile();
        if (!res || typeof res !== 'object') {
          return buildMockProfile();
        }
        return {
          schoolId: res.schoolId != null ? String(res.schoolId) : '',
          schoolName: res.schoolName != null ? String(res.schoolName) : 'Bo-dock 스마트 스쿨',
          grade: typeof res.grade === 'number' ? res.grade : Number(res.grade || 1),
          classNo: typeof res.classNo === 'number' ? res.classNo : Number(res.classNo || 1),
          mode: res.mode != null ? String(res.mode) : (res.role != null ? String(res.role) : 'classroom'),
          role: res.role != null ? String(res.role) : (res.mode != null ? String(res.mode) : 'classroom'),
          schoolKind: res.schoolKind != null ? String(res.schoolKind) : undefined,
          atptCode: res.atptCode != null ? String(res.atptCode) : undefined,
          sdSchulCode: res.sdSchulCode != null ? String(res.sdSchulCode) : undefined,
          roomId: res.roomId != null ? String(res.roomId) : undefined
        };
      }
    },

    neis: {
      async getMeal(options) {
        var opts = options && typeof options === 'object' ? options : {};
        var bridged = await callBridge('neis', 'getMeal', {
          offsetDays: typeof opts.offsetDays === 'number' ? opts.offsetDays : 0,
          ymd: opts.ymd
        });
        return bridged.handled ? bridged.value : buildMockMeal(opts);
      },

      async getMonthMeals(options) {
        var opts = options && typeof options === 'object' ? options : {};
        var bridged = await callBridge('neis', 'getMonthMeals', {
          year: opts.year,
          month: opts.month
        });
        return bridged.handled ? bridged.value : buildMockMonthMeals(opts);
      },

      async getSchedule(options) {
        var opts = options && typeof options === 'object' ? options : {};
        var bridged = await callBridge('neis', 'getSchedule', {
          year: opts.year,
          month: opts.month
        });
        return bridged.handled ? bridged.value : buildMockSchedule(opts);
      }
    },

    timetable: {
      async getToday(options) {
        var opts = options && typeof options === 'object' ? options : {};
        var bridged = await callBridge('timetable', 'getToday', {
          grade: opts.grade,
          classNo: opts.classNo,
          weekday: opts.weekday
        });
        return bridged.handled ? bridged.value : buildMockTimetableToday(opts);
      },

      async getWeek(options) {
        var opts = options && typeof options === 'object' ? options : {};
        var bridged = await callBridge('timetable', 'getWeek', {
          offset: typeof opts.offset === 'number' ? opts.offset : 0,
          grade: opts.grade,
          classNo: opts.classNo
        });
        return bridged.handled ? bridged.value : buildMockTimetableWeek(opts);
      }
    },

    kv: {
      async get(key) {
        var k = String(key);
        var bridged = await callBridge('kv', 'get', { key: k, namespace: getModuleNamespace() });
        if (bridged.handled) return bridged.value;
        return localRead(KV_PREFIX, k);
      },

      async set(key, value) {
        var k = String(key);
        var bridged = await callBridge('kv', 'set', { key: k, value: value, namespace: getModuleNamespace() });
        if (bridged.handled) return;
        localWrite(KV_PREFIX, k, value);
      },

      async remove(key) {
        var k = String(key);
        var bridged = await callBridge('kv', 'remove', { key: k, namespace: getModuleNamespace() });
        if (bridged.handled) return;
        localRemove(KV_PREFIX, k);
      }
    },

    toast: (function () {
      async function showToast(message) {
        var text = String(message == null ? '' : message);
        var bridged = await callBridge('toast', 'show', { message: text });
        if (bridged.handled) return;
        showDevToast(text);
      }
      showToast.show = showToast;
      return showToast;
    })(),

    theme: {
      async get() {
        var bridged = await callBridge('theme', 'get', {});
        if (bridged.handled && bridged.value && typeof bridged.value === 'object') {
          return bridged.value;
        }
        return buildMockTheme();
      }
    },

    storage: {
      async get(key) {
        return localRead(STORAGE_PREFIX, key);
      },
      async set(key, value) {
        localWrite(STORAGE_PREFIX, key, value);
      },
      async remove(key) {
        localRemove(STORAGE_PREFIX, key);
      },
      async clear() {
        localClear(STORAGE_PREFIX);
      }
    },

    widget: {
      get id() {
        var bridge = getNativeInjected() || getBridge();
        if (bridge && bridge.widget && typeof bridge.widget.id === 'string' && bridge.widget.id.trim()) {
          return bridge.widget.id.trim();
        }
        return readWidgetQueryParams().widgetId;
      },

      get isWidgetMode() {
        var bridge = getNativeInjected() || getBridge();
        if (bridge && typeof bridge.isWidgetMode === 'boolean') {
          return bridge.isWidgetMode;
        }
        return readWidgetQueryParams().isWidgetMode;
      },

      getSize() {
        var bridge = getNativeInjected() || getBridge();
        if (bridge && bridge.widget && typeof bridge.widget.getSize === 'function') {
          var s = bridge.widget.getSize();
          if (s && typeof s.spanX === 'number' && typeof s.spanY === 'number') {
            return {
              spanX: s.spanX,
              spanY: s.spanY,
              sizeClass: s.sizeClass || classifyWidgetSize(s.spanX, s.spanY)
            };
          }
        }
        return getWidgetSizeSnapshot();
      },

      onResize(listener) {
        if (typeof listener !== 'function') {
          return function () {};
        }
        widgetResizeListeners.push(listener);
        return function unsubscribe() {
          var idx = widgetResizeListeners.indexOf(listener);
          if (idx !== -1) widgetResizeListeners.splice(idx, 1);
        };
      },

      async openApp(params) {
        var payload = params && typeof params === 'object' ? params : {};
        var bridged = await callBridge('widget', 'openApp', {
          moduleId: getModuleNamespace(),
          params: payload
        });
        if (bridged.handled) return;
        showDevToast('전체 앱 열기 (Local Dev Mock): ' + getModuleNamespace());
      },

      async requestRefresh() {
        var bridged = await callBridge('widget', 'requestRefresh', {
          moduleId: getModuleNamespace()
        });
        if (bridged.handled) return;
        if (typeof window !== 'undefined' && typeof window.dispatchEvent === 'function' && typeof CustomEvent === 'function') {
          window.dispatchEvent(new CustomEvent('bodock:widget-refresh'));
        }
        showDevToast('위젯 새로고침 요청됨');
      }
    },

    ui: {
      async toast(message) {
        return await BodockSDK.toast.show(message);
      },
      async close() {
        var bridge = getNativeInjected() || getBridge();
        if (bridge && bridge.ui && typeof bridge.ui.close === 'function') {
          await bridge.ui.close();
          return;
        }
        showDevToast('모듈 닫기 요청 (로컬 개발 모드)');
      }
    },

    os: {
      async openUrl(url) {
        if (!isAllowedExternalUrl(url)) return false;
        var cleanUrl = String(url).trim();
        var bridged = await callBridge('os', 'openUrl', { url: cleanUrl });
        if (bridged.handled) return bridged.value !== false;
        if (typeof window !== 'undefined' && typeof window.open === 'function') {
          return !!window.open(cleanUrl, '_blank', 'noopener,noreferrer');
        }
        return false;
      },

      async openDeepLink(url, fallbackUrl) {
        var primary = isAllowedExternalUrl(url) ? String(url).trim() : '';
        var fallback = isAllowedExternalUrl(fallbackUrl) ? String(fallbackUrl).trim() : '';
        var target = primary || fallback;
        if (!target) return false;
        var bridged = await callBridge('os', 'openDeepLink', { url: target, fallbackUrl: fallback });
        if (bridged.handled) return bridged.value !== false;
        if (typeof window !== 'undefined' && typeof window.open === 'function') {
          return !!window.open(target, '_blank', 'noopener,noreferrer');
        }
        return false;
      }
    }
  };

  return BodockSDK;
});
