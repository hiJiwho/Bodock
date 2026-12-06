/*!
 * Bo-dock Third-Party Module SDK v0.8.0.0
 * Zero-dependency UMD/global SDK with automatic Local Dev Mock Mode.
 * Copyright (c) 2026 Bo-dock Project. MIT License.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory(root);
  } else if (typeof define === 'function' && define.amd) {
    define([], function () {
      return factory(root);
    });
  }
  var sdk = factory(root);
  if (root) {
    root.BodockSDK = sdk;
  }
  if (typeof window !== 'undefined') {
    window.BodockSDK = sdk;
  }
})(typeof globalThis !== 'undefined' ? globalThis : (typeof self !== 'undefined' ? self : this), function (globalScope) {
  'use strict';

  var SDK_VERSION = '0.8.0.0';
  var KV_PREFIX = 'bodock_sdk_kv_';
  var memoryStore = Object.create(null);

  function getBridge() {
    if (typeof window !== 'undefined' && window.BodockBridge) {
      return window.BodockBridge;
    }
    if (globalScope && globalScope.BodockBridge) {
      return globalScope.BodockBridge;
    }
    return null;
  }

  function getSys() {
    if (globalScope && globalScope.sys) {
      return globalScope.sys;
    }
    if (typeof window !== 'undefined' && window.sys) {
      return window.sys;
    }
    return null;
  }

  function detectNative() {
    return Boolean(getBridge() || getSys());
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
    } catch (_) {}
    return 'thirdparty-module';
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

  function buildMockProfile() {
    return {
      schoolId: 'bodock-demo-hs',
      schoolName: '보독고등학교 (로컬 개발 모드)',
      grade: 2,
      classNo: 3,
      role: 'class',
      schoolKind: 'high',
      atptCode: 'J10',
      sdSchulCode: '7530000'
    };
  }

  function buildMockTimetable(options) {
    var opts = options || {};
    var offset = typeof opts.offset === 'number' ? opts.offset : 0;
    var grade = typeof opts.grade === 'number' ? opts.grade : 2;
    var classNo = typeof opts.classNo === 'number' ? opts.classNo : 3;
    var now = new Date();
    var rawDay = now.getDay(); // 0=Sun..6=Sat
    var isWeekend = rawDay === 0 || rawDay === 6;
    var weekday = isWeekend ? 1 : rawDay;

    var baseDays = [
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

    var dayIndex = Math.max(0, Math.min(4, weekday - 1));
    return {
      grade: grade,
      classNo: classNo,
      weekday: weekday,
      isWeekend: isWeekend,
      offset: offset,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      periods: baseDays[dayIndex],
      days: baseDays,
      origin: 'mock',
      updatedAt: Date.now()
    };
  }

  function buildMockMeal(options) {
    var opts = options || {};
    var offsetDays = typeof opts.offsetDays === 'number' ? opts.offsetDays : 0;
    var target = new Date();
    target.setDate(target.getDate() + offsetDays);
    var ymd = formatYmd(target);

    var menus = [
      {
        dishes: [
          '현미밥',
          '쇠고기미역국 (5.6.16)',
          '돈육김치볶음 (5.6.9.10)',
          '치즈계란말이 (1.2)',
          '배추김치 (9)',
          '샤인머스캣'
        ],
        calories: '792.4 Kcal'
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
        calories: '835.0 Kcal'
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
        calories: '868.2 Kcal'
      }
    ];
    var pick = menus[Math.abs(offsetDays) % menus.length];
    return {
      ymd: ymd,
      requestedYmd: ymd,
      isExactDate: true,
      dateLabel: formatKoreanDateLabel(target),
      offsetDays: offsetDays,
      schoolName: '보독고등학교 (로컬 개발 모드)',
      dishes: pick.dishes,
      calories: pick.calories,
      origin: 'mock',
      updatedAt: Date.now()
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

    requestAnimationFrame(function () {
      el.style.opacity = '1';
      el.style.transform = 'translateX(-50%) translateY(0)';
    });

    setTimeout(function () {
      el.style.opacity = '0';
      el.style.transform = 'translateX(-50%) translateY(8px)';
      setTimeout(function () {
        if (el.parentNode) el.parentNode.removeChild(el);
      }, 220);
    }, 2400);
  }

  async function rawIpcCall(service, method, params) {
    var payload = params && typeof params === 'object' ? params : {};
    var bridge = getBridge();
    if (bridge) {
      if (typeof bridge.ipcCall === 'function') {
        return await bridge.ipcCall(service, method, payload);
      }
      if (bridge.ipc && typeof bridge.ipc.call === 'function') {
        return await bridge.ipc.call(service, method, payload);
      }
      if (typeof bridge.invoke === 'function') {
        return await bridge.invoke(service, method, payload);
      }
      if (typeof bridge.call === 'function') {
        return await bridge.call(service, method, payload);
      }
    }

    var sys = getSys();
    if (sys && sys.ipc && typeof sys.ipc.call === 'function') {
      return await sys.ipc.call(service, method, payload);
    }

    // Local Dev Mock Mode IPC router
    if (service === 'sys-school' && method === 'getProfile') {
      return buildMockProfile();
    }
    if (service === 'sys-neis' && method === 'getTimetable') {
      return buildMockTimetable(payload);
    }
    if (service === 'sys-neis' && method === 'getMeal') {
      return buildMockMeal(payload);
    }
    return {
      ok: true,
      mock: true,
      service: service,
      method: method,
      params: payload
    };
  }

  function hasLocalStorage() {
    try {
      return typeof window !== 'undefined' && Boolean(window.localStorage);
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
        var res = await rawIpcCall('sys-school', 'getProfile', {});
        if (!res || typeof res !== 'object') {
          return buildMockProfile();
        }
        return {
          schoolId: res.schoolId != null ? String(res.schoolId) : '',
          schoolName: res.schoolName != null ? String(res.schoolName) : 'Bo-dock 스마트 스쿨',
          grade: typeof res.grade === 'number' ? res.grade : Number(res.grade || 1),
          classNo: typeof res.classNo === 'number' ? res.classNo : Number(res.classNo || 1),
          role: res.role != null ? String(res.role) : 'class',
          schoolKind: res.schoolKind != null ? String(res.schoolKind) : undefined,
          atptCode: res.atptCode != null ? String(res.atptCode) : undefined,
          sdSchulCode: res.sdSchulCode != null ? String(res.sdSchulCode) : undefined
        };
      }
    },

    neis: {
      async getTimetable(options) {
        var opts = options && typeof options === 'object' ? options : {};
        return await rawIpcCall('sys-neis', 'getTimetable', {
          offset: typeof opts.offset === 'number' ? opts.offset : 0,
          grade: opts.grade,
          classNo: opts.classNo,
          weekday: opts.weekday
        });
      },

      async getMeal(options) {
        var opts = options && typeof options === 'object' ? options : {};
        return await rawIpcCall('sys-neis', 'getMeal', {
          offsetDays: typeof opts.offsetDays === 'number' ? opts.offsetDays : 0,
          ymd: opts.ymd
        });
      }
    },

    kv: {
      async get(key) {
        var k = String(key);
        var ns = getModuleNamespace();
        var bridge = getBridge();
        if (bridge) {
          if (bridge.kv && typeof bridge.kv.get === 'function') {
            return await bridge.kv.get(k);
          }
          if (typeof bridge.kvGet === 'function') {
            return await bridge.kvGet(ns, k);
          }
        }
        var sys = getSys();
        if (sys && sys.fs) {
          if (typeof sys.fs.kvGet === 'function') {
            return await sys.fs.kvGet(ns, k);
          }
          if (typeof sys.fs.get === 'function') {
            return await sys.fs.get(k);
          }
        }

        var fullKey = KV_PREFIX + ns + ':' + k;
        if (hasLocalStorage()) {
          var raw = window.localStorage.getItem(fullKey);
          if (raw === null) return null;
          try {
            return JSON.parse(raw);
          } catch (_) {
            return raw;
          }
        }
        return Object.prototype.hasOwnProperty.call(memoryStore, fullKey)
          ? memoryStore[fullKey]
          : null;
      },

      async set(key, value) {
        var k = String(key);
        var ns = getModuleNamespace();
        var bridge = getBridge();
        if (bridge) {
          if (bridge.kv && typeof bridge.kv.set === 'function') {
            await bridge.kv.set(k, value);
            return;
          }
          if (typeof bridge.kvSet === 'function') {
            await bridge.kvSet(ns, k, value);
            return;
          }
        }
        var sys = getSys();
        if (sys && sys.fs) {
          if (typeof sys.fs.kvSet === 'function') {
            await sys.fs.kvSet(ns, k, value);
            return;
          }
          if (typeof sys.fs.set === 'function') {
            await sys.fs.set(k, value);
            return;
          }
        }

        var fullKey = KV_PREFIX + ns + ':' + k;
        if (hasLocalStorage()) {
          window.localStorage.setItem(fullKey, JSON.stringify(value));
          return;
        }
        memoryStore[fullKey] = value;
      },

      async remove(key) {
        var k = String(key);
        var ns = getModuleNamespace();
        var bridge = getBridge();
        if (bridge) {
          if (bridge.kv && typeof bridge.kv.remove === 'function') {
            await bridge.kv.remove(k);
            return;
          }
          if (typeof bridge.kvRemove === 'function') {
            await bridge.kvRemove(ns, k);
            return;
          }
        }
        var sys = getSys();
        if (sys && sys.fs) {
          if (typeof sys.fs.kvRemove === 'function') {
            await sys.fs.kvRemove(ns, k);
            return;
          }
          if (typeof sys.fs.remove === 'function') {
            await sys.fs.remove(k);
            return;
          }
        }

        var fullKey = KV_PREFIX + ns + ':' + k;
        if (hasLocalStorage()) {
          window.localStorage.removeItem(fullKey);
          return;
        }
        delete memoryStore[fullKey];
      }
    },

    ui: {
      async toast(message) {
        var text = String(message == null ? '' : message);
        var bridge = getBridge();
        if (bridge) {
          if (bridge.ui && typeof bridge.ui.toast === 'function') {
            await bridge.ui.toast(text);
            return;
          }
          if (typeof bridge.toast === 'function') {
            await bridge.toast(text);
            return;
          }
        }
        var sys = getSys();
        if (sys && sys.ui && typeof sys.ui.toast === 'function') {
          await sys.ui.toast(text);
          return;
        }
        showDevToast(text);
      },

      async openModule(moduleId, params) {
        var id = String(moduleId);
        var payload = params && typeof params === 'object' ? params : {};
        var bridge = getBridge();
        if (bridge) {
          if (bridge.ui && typeof bridge.ui.openModule === 'function') {
            await bridge.ui.openModule(id, payload);
            return;
          }
          if (typeof bridge.openModule === 'function') {
            await bridge.openModule(id, payload);
            return;
          }
        }
        var sys = getSys();
        if (sys && sys.os && typeof sys.os.openModule === 'function') {
          await sys.os.openModule(id, payload);
          return;
        }
        showDevToast('모듈 실행 (Mock): ' + id);
      },

      async close() {
        var bridge = getBridge();
        if (bridge) {
          if (bridge.ui && typeof bridge.ui.close === 'function') {
            await bridge.ui.close();
            return;
          }
          if (typeof bridge.close === 'function') {
            await bridge.close();
            return;
          }
        }
        var sys = getSys();
        if (sys && sys.ui && typeof sys.ui.close === 'function') {
          await sys.ui.close();
          return;
        }
        showDevToast('모듈 닫기 요청 (로컬 개발 모드)');
      }
    },

    ipc: {
      async call(service, method, params) {
        return await rawIpcCall(String(service), String(method), params);
      }
    }
  };

  return BodockSDK;
});
