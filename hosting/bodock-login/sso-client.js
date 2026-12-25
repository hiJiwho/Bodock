(function (global) {
  'use strict';

  var SSO_ORIGIN = 'https://login.bodock.753210.xyz';
  var SSO_BRIDGE_URL = SSO_ORIGIN + '/sso';
  var CHANNEL_NAME = 'bodock-sso-v1';
  var iframePromise = null;
  var iframeEl = null;
  var logoutListeners = [];

  function ensureBridgeIframe() {
    if (iframeEl && iframeEl.isConnected === false) {
      iframeEl = null;
      iframePromise = null;
    }
    if (iframePromise) return iframePromise;
    if (typeof document === 'undefined' || !document.body) {
      return Promise.reject(new Error('DOM unavailable'));
    }
    iframePromise = new Promise(function (resolve, reject) {
      var iframe = document.createElement('iframe');
      iframe.src = SSO_BRIDGE_URL;
      iframe.style.display = 'none';
      iframe.setAttribute('aria-hidden', 'true');
      iframe.setAttribute('tabindex', '-1');
      function failBridge(err) {
        clearTimeout(timer);
        iframeEl = null;
        iframePromise = null;
        try { if (iframe.parentNode) iframe.parentNode.removeChild(iframe); } catch (rmErr) { console.debug('[bodock-sso-client] Failed to remove iframe:', rmErr); }
        reject(err);
      }
      var timer = setTimeout(function () {
        failBridge(new Error('SSO bridge load timeout'));
      }, 4000);
      iframe.onload = function () {
        clearTimeout(timer);
        iframeEl = iframe;
        resolve(iframe);
      };
      iframe.onerror = function () {
        failBridge(new Error('SSO bridge load failed'));
      };
      document.body.appendChild(iframe);
    });
    return iframePromise;
  }

  function restoreSession(timeoutMs) {
    var ms = typeof timeoutMs === 'number' && timeoutMs > 0 ? timeoutMs : 3500;
    return ensureBridgeIframe().then(function (iframe) {
      return new Promise(function (resolve) {
        var reqId = 'sso_' + Date.now() + '_' + Math.random().toString(36).slice(2, 8);
        var done = false;
        function cleanup() {
          if (done) return;
          done = true;
          global.removeEventListener('message', onMsg);
          clearTimeout(timer);
        }
        function onMsg(event) {
          if (event.origin !== SSO_ORIGIN) return;
          if (!iframe.contentWindow || event.source !== iframe.contentWindow) return;
          var d = event.data;
          if (!d || d.type !== 'BODOCK_SSO_SESSION' || d.requestId !== reqId) return;
          cleanup();
          resolve(d.authenticated ? d.session : null);
        }
        var timer = setTimeout(function () {
          cleanup();
          resolve(null);
        }, ms);
        global.addEventListener('message', onMsg);
        try {
          iframe.contentWindow.postMessage({ type: 'BODOCK_SSO_REQUEST', requestId: reqId }, SSO_ORIGIN);
        } catch (err) {
          console.debug('[bodock-sso-client] Failed to post SSO request:', err);
          cleanup();
          resolve(null);
        }
      });
    }).catch(function () {
      return null;
    });
  }

  function triggerLogout(timeoutMs) {
    var ms = (typeof timeoutMs === 'number' && Number.isFinite(timeoutMs) && timeoutMs > 0) ? timeoutMs : 3500;
    try {
      document.cookie = 'bodock_sso=; Domain=.753210.xyz; Path=/; Max-Age=0; Secure; SameSite=Lax';
    } catch (err) {
      console.debug('[bodock-sso-client] Failed to clear cookie:', err);
    }
    try {
      if (typeof BroadcastChannel === 'function') {
        var bc = new BroadcastChannel(CHANNEL_NAME);
        bc.postMessage({ type: 'BODOCK_SSO_LOGOUT', ts: Date.now() });
        bc.close();
      }
    } catch (err) {
      console.debug('[bodock-sso-client] BroadcastChannel logout failed:', err);
    }
    return ensureBridgeIframe().then(function (iframe) {
      return new Promise(function (resolve) {
        var reqId = 'logout_' + Date.now() + '_' + Math.random().toString(36).slice(2, 8);
        var settled = false;
        var timer = setTimeout(function () {
          if (settled) return;
          settled = true;
          global.removeEventListener('message', onMsg);
          resolve(false);
        }, ms);

        function onMsg(event) {
          if (event.origin !== SSO_ORIGIN) return;
          if (!iframe.contentWindow || event.source !== iframe.contentWindow) return;
          var d = event.data;
          if (!d || d.type !== 'BODOCK_SSO_LOGOUT_ACK' || d.requestId !== reqId) return;
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          global.removeEventListener('message', onMsg);
          resolve(true);
        }

        global.addEventListener('message', onMsg);
        try {
          iframe.contentWindow.postMessage({ type: 'BODOCK_SSO_LOGOUT', requestId: reqId }, SSO_ORIGIN);
        } catch (err) {
          console.debug('[bodock-sso-client] Failed to post logout to iframe:', err);
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            global.removeEventListener('message', onMsg);
            resolve(false);
          }
        }
      });
    }).catch(function () {
      return false;
    });
  }

  function onLogout(cb) {
    if (typeof cb !== 'function') return function () {};
    if (logoutListeners.indexOf(cb) === -1) logoutListeners.push(cb);
    return function () {
      var idx = logoutListeners.indexOf(cb);
      if (idx !== -1) logoutListeners.splice(idx, 1);
    };
  }

  global.addEventListener('message', function (event) {
    if (event.origin !== SSO_ORIGIN) return;
    if (!iframeEl || !iframeEl.contentWindow || event.source !== iframeEl.contentWindow) return;
    if (event.data && event.data.type === 'BODOCK_SSO_LOGOUT') {
      logoutListeners.forEach(function (fn) {
        try { fn(); } catch (err) { console.warn('[bodock-sso-client] Logout listener failed:', err); }
      });
    }
  });

  global.BodockSso = {
    SSO_ORIGIN: SSO_ORIGIN,
    restoreSession: restoreSession,
    triggerLogout: triggerLogout,
    onLogout: onLogout
  };
})(typeof window !== 'undefined' ? window : globalThis);
