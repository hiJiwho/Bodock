(function () {
  'use strict';

  var STORAGE_KEY = 'bodock_landing_theme';

  // Embed mode support (?embed=1 or ?chrome=0)
  try {
    var q = new URLSearchParams(window.location.search);
    if (q.get('embed') === '1' || q.get('chrome') === '0') {
      document.documentElement.classList.add('embed-mode');
    }
  } catch (_) {}

  // Theme management (prefers-color-scheme + manual toggle with safe localStorage)
  function getStoredTheme() {
    try {
      var val = window.localStorage.getItem(STORAGE_KEY);
      return val === 'light' || val === 'dark' ? val : null;
    } catch (_) {
      return null;
    }
  }

  function saveTheme(val) {
    try {
      window.localStorage.setItem(STORAGE_KEY, val);
    } catch (_) {}
  }

  function getSystemTheme() {
    try {
      return window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
    } catch (_) {
      return 'dark';
    }
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute('data-theme', theme);
    var toggleBtn = document.getElementById('themeToggleBtn');
    if (toggleBtn) {
      var isLight = theme === 'light';
      toggleBtn.setAttribute('aria-pressed', isLight ? 'true' : 'false');
      toggleBtn.textContent = isLight ? '다크 모드로 전환' : '라이트 모드로 전환';
    }
  }

  function initTheme() {
    var initial = getStoredTheme() || getSystemTheme();
    applyTheme(initial);
    var toggleBtn = document.getElementById('themeToggleBtn');
    if (toggleBtn) {
      toggleBtn.addEventListener('click', function () {
        var current = document.documentElement.getAttribute('data-theme') || getSystemTheme();
        var next = current === 'light' ? 'dark' : 'light';
        saveTheme(next);
        applyTheme(next);
      });
    }
  }

  // Clipboard copy buttons (data-copy-target="#id")
  function fallbackCopy(text) {
    var ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.position = 'fixed';
    ta.style.top = '-9999px';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    ta.setSelectionRange(0, text.length);
    var ok = false;
    try {
      ok = document.execCommand('copy');
    } catch (_) {
      ok = false;
    }
    document.body.removeChild(ta);
    return ok;
  }

  function bindCopyButtons() {
    var buttons = document.querySelectorAll('[data-copy-target]');
    buttons.forEach(function (btn) {
      var targetId = btn.getAttribute('data-copy-target');
      var statusId = btn.getAttribute('data-copy-status');
      var defaultLabel = btn.textContent;
      var timer = null;

      btn.addEventListener('click', function () {
        var targetEl = targetId ? document.getElementById(targetId) : null;
        var statusEl = statusId ? document.getElementById(statusId) : null;
        if (!targetEl) return;
        var text = (targetEl.textContent || '').trim();

        function finish(ok) {
          if (timer) clearTimeout(timer);
          btn.textContent = ok ? '복사됨 ✓' : '복사 실패';
          if (statusEl) {
            statusEl.textContent = ok
              ? '클립보드에 복사되었습니다.'
              : '자동 복사에 실패했습니다. 명령어를 직접 선택해 복사해 주세요.';
          }
          timer = setTimeout(function () {
            btn.textContent = defaultLabel;
            if (statusEl) statusEl.textContent = '';
          }, 2000);
        }

        if (navigator.clipboard && window.isSecureContext && typeof navigator.clipboard.writeText === 'function') {
          navigator.clipboard.writeText(text).then(
            function () { finish(true); },
            function () { finish(fallbackCopy(text)); }
          );
        } else {
          finish(fallbackCopy(text));
        }
      });
    });
  }

  // Live latest version check (non-blocking)
  function fetchLatestVersion() {
    var el = document.getElementById('bodockLatestVersion');
    if (!el || typeof fetch !== 'function') return;
    fetch('https://raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bdo/kernel/version.json', { cache: 'no-store' })
      .then(function (res) { return res.ok ? res.json() : null; })
      .then(function (data) {
        var v = data && typeof data.latestVersion === 'string' ? data.latestVersion.trim() : '';
        if (v) el.textContent = v.charAt(0) === 'v' ? v : 'v' + v;
      })
      .catch(function () {});
  }

  function init() {
    initTheme();
    bindCopyButtons();
    fetchLatestVersion();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
