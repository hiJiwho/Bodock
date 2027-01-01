#include "bodock_cef_webview_plugin.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_plugin_registrar.h>
#include <flutter_texture_registrar.h>
#include <shlobj.h>
#include <windows.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <filesystem>
#include <cstdint>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_parser.h"
#include "include/cef_process_message.h"
#if defined(CEF_USE_SANDBOX)
#include "include/cef_sandbox_win.h"
#endif
#include "include/cef_render_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_values.h"

namespace {

constexpr const char* kCefChannelName = "com.bodock/cef_webview";
constexpr const char* kCefBindingName = "__bodockCefPostMessage";
constexpr const char* kCefIpcMessageName = "bodock_js_msg";
constexpr size_t kMaxJsBridgePayloadBytes = 1024 * 1024;  // 1 MiB cap

std::mutex g_cef_init_mutex;
std::atomic<bool> g_cef_initialized{false};
bool g_cef_init_attempted = false;
std::string g_cef_last_init_error;
std::wstring g_cef_pid_cache_dir;

std::mutex g_browser_close_mutex;
std::condition_variable g_browser_close_cv;
std::atomic<int> g_active_browsers{0};

std::wstring GetExecutableDir() {
  wchar_t buf[MAX_PATH * 4] = {0};
  DWORD len = ::GetModuleFileNameW(nullptr, buf, MAX_PATH * 4 - 1);
  if (len == 0 || len >= MAX_PATH * 4 - 1) return std::wstring();
  std::wstring full(buf, len);
  size_t pos = full.find_last_of(L"\\/");
  if (pos == std::wstring::npos) return std::wstring();
  return full.substr(0, pos);
}

std::wstring GetCefRootCacheDir() {
  wchar_t local_app_data[MAX_PATH] = {0};
  std::wstring base;
  if (SUCCEEDED(::SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr,
                                   SHGFP_TYPE_CURRENT, local_app_data))) {
    base = local_app_data;
  } else {
    wchar_t tmp[MAX_PATH] = {0};
    DWORD n = ::GetTempPathW(MAX_PATH, tmp);
    base = (n > 0 && n < MAX_PATH) ? std::wstring(tmp, n) : L".";
  }
  if (!base.empty() && base.back() != L'\\' && base.back() != L'/') {
    base.push_back(L'\\');
  }
  // Scope root_cache_path per OS process PID so main launcher home widgets and
  // independent `--module=<id>` sub-windows never collide on CEF's
  // ProcessSingleton lock.
  DWORD pid = ::GetCurrentProcessId();
  std::wstring cache_dir =
      base + L"Bodock\\cef_cache\\p_" + std::to_wstring(pid);
  ::SHCreateDirectoryExW(nullptr, cache_dir.c_str(), nullptr);
  g_cef_pid_cache_dir = cache_dir;
  return cache_dir;
}

std::wstring GetCefLogsDir() {
  wchar_t local_app_data[MAX_PATH] = {0};
  std::wstring base;
  if (SUCCEEDED(::SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr,
                                   SHGFP_TYPE_CURRENT, local_app_data))) {
    base = local_app_data;
  } else {
    wchar_t tmp[MAX_PATH] = {0};
    DWORD n = ::GetTempPathW(MAX_PATH, tmp);
    base = (n > 0 && n < MAX_PATH) ? std::wstring(tmp, n) : L".";
  }
  if (!base.empty() && base.back() != L'\\' && base.back() != L'/') {
    base.push_back(L'\\');
  }
  std::wstring log_dir = base + L"Bodock\\logs";
  ::SHCreateDirectoryExW(nullptr, log_dir.c_str(), nullptr);
  return log_dir;
}

bool IsLoopbackOrigin(const std::string& origin) {
  std::string lower = ToLowerAscii(origin);
  return lower.rfind("http://127.0.0.1:", 0) == 0 ||
         lower == "http://127.0.0.1" ||
         lower.rfind("http://localhost:", 0) == 0 ||
         lower == "http://localhost" ||
         lower.rfind("http://[::1]:", 0) == 0 ||
         lower == "http://[::1]";
}

std::string ToLowerAscii(const std::string& input) {
  std::string out = input;
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') {
      c = static_cast<char>(c - 'A' + 'a');
    }
  }
  return out;
}

std::string TrimAscii(const std::string& s) {
  size_t start = 0;
  while (start < s.size() &&
         (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' ||
          s[start] == '\n')) {
    ++start;
  }
  size_t end = s.size();
  while (end > start &&
         (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r' ||
          s[end - 1] == '\n')) {
    --end;
  }
  return s.substr(start, end - start);
}

// Extracts canonical "scheme://host[:port]" for http/https URLs without
// userinfo; returns empty string otherwise.
std::string CanonicalizeHttpOrigin(const std::string& raw_url) {
  std::string trimmed = TrimAscii(raw_url);
  if (trimmed.empty()) return std::string();
  CefURLParts parts;
  if (!CefParseURL(trimmed, parts)) return std::string();
  std::string scheme = ToLowerAscii(CefString(&parts.scheme).ToString());
  if (scheme != "http" && scheme != "https") return std::string();
  std::string username = CefString(&parts.username).ToString();
  std::string password = CefString(&parts.password).ToString();
  if (!username.empty() || !password.empty()) return std::string();
  std::string host = ToLowerAscii(CefString(&parts.host).ToString());
  if (host.empty()) return std::string();
  std::string port = CefString(&parts.port).ToString();
  bool default_port = port.empty() || (scheme == "http" && port == "80") ||
                      (scheme == "https" && port == "443");
  return default_port ? (scheme + "://" + host)
                      : (scheme + "://" + host + ":" + port);
}

// Defense-in-depth C++ navigation allowlist check matching Dart's
// `isAllowedNavigationUrl` contract: permits `about:blank`, `data:`, loopback
// `http://127.0.0.1:<port>` matching |loopback_origin|, exact hosted temp file
// URI when set, and allowed HTTP(S) origins (or any non-userinfo HTTP(S) URL
// when |enforce_allowlist| is false). Unconditionally blocks `javascript:`,
// `vbscript:`, `blob:`, and unauthorized `file:` URLs.
bool IsNavigationUrlAllowedNative(
    const std::string& raw_url,
    bool enforce_allowlist,
    const std::set<std::string>& allowed_origins,
    const std::string& loopback_origin,
    const std::string& allowed_hosted_file_url) {
  std::string trimmed = TrimAscii(raw_url);
  if (trimmed.empty()) return false;
  std::string lower = ToLowerAscii(trimmed);
  if (lower.rfind("javascript:", 0) == 0 ||
      lower.rfind("vbscript:", 0) == 0 ||
      lower.rfind("blob:", 0) == 0 ||
      lower.rfind("chrome:", 0) == 0 ||
      lower.rfind("chrome-extension:", 0) == 0 ||
      lower.rfind("devtools:", 0) == 0) {
    return false;
  }
  if (lower == "about:blank") {
    return true;
  }
  if (lower.rfind("data:", 0) == 0) {
    // Allow only HTML data URIs produced by loadHtmlString; reject executable
    // or arbitrary MIME data: navigations (e.g., data:text/javascript).
    return lower.rfind("data:text/html", 0) == 0;
  }
  if (lower.rfind("file:", 0) == 0) {
    if (allowed_hosted_file_url.empty()) return false;
    return ToLowerAscii(allowed_hosted_file_url) == lower;
  }
  std::string origin = CanonicalizeHttpOrigin(trimmed);
  if (origin.empty()) return false;
  if (!loopback_origin.empty() &&
      CanonicalizeHttpOrigin(loopback_origin) == origin) {
    return true;
  }
  if (loopback_origin.empty() && IsLoopbackOrigin(origin)) {
    return true;
  }
  if (!enforce_allowlist && allowed_origins.empty()) {
    return true;
  }
  for (const auto& candidate : allowed_origins) {
    std::string norm = CanonicalizeHttpOrigin(candidate);
    if (!norm.empty() && norm == origin) {
      return true;
    }
  }
  return false;
}

std::string BuildChannelBootstrapScript(const std::string& js_channel_name) {
  std::string safe_channel;
  for (char c : js_channel_name) {
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
        (c >= '0' && c <= '9') || c == '_' || c == '$') {
      safe_channel.push_back(c);
    }
  }
  if (safe_channel.empty()) {
    safe_channel = "BodockNativeChannel";
  }
  // Exposes window.<jsChannelName>.postMessage, window.BodockNativeChannel,
  // window.BodockBridge, and window.chrome.webview.postMessage backed by CEF's
  // Runtime.addBinding (`window.__bodockCefPostMessage`).
  return "(function(){\n"
         "  if (window.__bodockCefChannelBootstrapped) return;\n"
         "  window.__bodockCefChannelBootstrapped = true;\n"
         "  function sendToHost(msg){\n"
         "    var raw = (typeof msg === 'string') ? msg : JSON.stringify(msg);\n"
         "    if (typeof window.__bodockCefNativePost === 'function') {\n"
         "      window.__bodockCefNativePost(String(raw));\n"
         "    } else if (typeof window.__bodockCefPostMessage === 'function') {\n"
         "      window.__bodockCefPostMessage(String(raw));\n"
         "    }\n"
         "  }\n"
         "  function ensureBridgeObj(name){\n"
         "    var cur = window[name];\n"
         "    if (!cur || typeof cur !== 'object') {\n"
         "      cur = {};\n"
         "      window[name] = cur;\n"
         "    }\n"
         "    if (typeof cur.postMessage !== 'function') {\n"
         "      cur.postMessage = sendToHost;\n"
         "    }\n"
         "  }\n"
         "  ensureBridgeObj('" +
         safe_channel +
         "');\n"
         "  ensureBridgeObj('BodockNativeChannel');\n"
         "  ensureBridgeObj('BodockBridge');\n"
         "  ensureBridgeObj('__BODOCK_WEBVIEW_BRIDGE__');\n"
         "  if (!window.chrome || typeof window.chrome !== 'object') {\n"
         "    window.chrome = {};\n"
         "  }\n"
         "  if (!window.chrome.webview || typeof window.chrome.webview !== 'object') {\n"
         "    window.chrome.webview = { postMessage: sendToHost };\n"
         "  } else if (typeof window.chrome.webview.postMessage !== 'function') {\n"
         "    window.chrome.webview.postMessage = sendToHost;\n"
         "  }\n"
         "})();";
}

std::string InjectBaseHrefIfNeeded(const std::string& html,
                                   const std::string& base_url) {
  std::string trimmed_base = TrimAscii(base_url);
  if (trimmed_base.empty() || ToLowerAscii(trimmed_base) == "about:blank") {
    return html;
  }
  std::string origin = CanonicalizeHttpOrigin(trimmed_base);
  if (origin.empty()) return html;
  // Escape double quotes and angle brackets in base href attribute.
  std::string escaped;
  escaped.reserve(trimmed_base.size());
  for (char c : trimmed_base) {
    if (c == '&')
      escaped += "&amp;";
    else if (c == '"')
      escaped += "%22";
    else if (c == '\'')
      escaped += "%27";
    else if (c == '<')
      escaped += "%3C";
    else if (c == '>')
      escaped += "%3E";
    else if (static_cast<unsigned char>(c) >= 0x20)
      escaped.push_back(c);
  }
  std::string base_tag = "<base href=\"" + escaped + "\">";
  std::string lower = ToLowerAscii(html);
  if (lower.find("<base ") != std::string::npos ||
      lower.find("<base\t") != std::string::npos) {
    return html;
  }
  size_t head_pos = lower.find("<head");
  if (head_pos != std::string::npos) {
    size_t head_close = lower.find('>', head_pos);
    if (head_close != std::string::npos) {
      return html.substr(0, head_close + 1) + base_tag +
             html.substr(head_close + 1);
    }
  }
  return base_tag + html;
}

std::string EncodeHtmlAsDataUri(const std::string& html,
                                const std::string& base_url) {
  std::string effective = InjectBaseHrefIfNeeded(html, base_url);
  if (effective.empty()) {
    return "data:text/html;charset=utf-8,";
  }
  CefString b64 = CefBase64Encode(effective.data(), effective.size());
  return "data:text/html;charset=utf-8;base64," + b64.ToString();
}

class BodockCefBrowserApp : public CefApp {
 public:
  BodockCefBrowserApp() = default;
  BodockCefBrowserApp(const BodockCefBrowserApp&) = delete;
  BodockCefBrowserApp& operator=(const BodockCefBrowserApp&) = delete;

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    if (!command_line) return;
    if (process_type.empty()) {
      command_line->AppendSwitch("disable-pdf-extension");
      command_line->AppendSwitch("no-first-run");
      command_line->AppendSwitch("no-default-browser-check");
      command_line->AppendSwitch("disable-gpu-shader-disk-cache");
      command_line->AppendSwitchWithValue("autoplay-policy",
                                          "no-user-gesture-required");
    }
#ifdef NDEBUG
    // Hard-disable remote debugging in Release builds.
    command_line->RemoveSwitch("remote-debugging-port");
    command_line->RemoveSwitch("remote-allow-origins");
#endif
  }

 private:
  IMPLEMENT_REFCOUNTING(BodockCefBrowserApp);
};

bool EnsureCefInitialized(std::string* out_error = nullptr) {
  if (g_cef_initialized.load()) return true;
  std::lock_guard<std::mutex> lock(g_cef_init_mutex);
  if (g_cef_initialized.load()) return true;

  auto fail = [&](const std::string& msg) {
    g_cef_last_init_error = msg;
    if (out_error != nullptr) *out_error = msg;
    return false;
  };

  if (g_cef_init_attempted) {
    return fail(g_cef_last_init_error.empty()
                    ? "CEF initialization previously failed in this process."
                    : g_cef_last_init_error);
  }

  std::wstring exe_dir = GetExecutableDir();
  if (exe_dir.empty()) {
    return fail("Unable to resolve executable directory for CEF runtime.");
  }
  const std::wstring helper_path = exe_dir + L"\\bodock_cef_helper.exe";
  if (::GetFileAttributesW(helper_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
    return fail("Missing CEF subprocess executable: bodock_cef_helper.exe");
  }
  const std::wstring libcef_path = exe_dir + L"\\libcef.dll";
  if (::GetFileAttributesW(libcef_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
    return fail("Missing CEF core runtime library: libcef.dll");
  }
  const std::wstring icu_path = exe_dir + L"\\icudtl.dat";
  if (::GetFileAttributesW(icu_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
    return fail("Missing CEF ICU data file: icudtl.dat");
  }
  const std::wstring locales_dir = exe_dir + L"\\locales";
  DWORD locales_attr = ::GetFileAttributesW(locales_dir.c_str());
  if (locales_attr == INVALID_FILE_ATTRIBUTES ||
      (locales_attr & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return fail("Missing CEF locales directory: locales/");
  }

  // Only mark one-shot attempt once prerequisite binaries are verified.
  g_cef_init_attempted = true;

  void* sandbox_info = nullptr;
#if defined(CEF_USE_SANDBOX)
  CefScopedSandboxInfo scoped_sandbox;
  sandbox_info = scoped_sandbox.sandbox_info();
#endif

  CefMainArgs main_args(::GetModuleHandleW(nullptr));
  CefSettings settings;
#if defined(CEF_USE_SANDBOX)
  settings.no_sandbox = false;
#else
  settings.no_sandbox = true;
#endif
  settings.multi_threaded_message_loop = true;
  settings.windowless_rendering_enabled = true;
  settings.remote_debugging_port = 0;
  CefString(&settings.browser_subprocess_path) = helper_path;
  CefString(&settings.resources_dir_path) = exe_dir;
  CefString(&settings.locales_dir_path) = locales_dir;
  CefString(&settings.root_cache_path) = GetCefRootCacheDir();
  CefString(&settings.locale) = L"ko";

#ifndef NDEBUG
  wchar_t debug_env[8] = {0};
  DWORD env_len = ::GetEnvironmentVariableW(L"BODOCK_CEF_DEBUG", debug_env, 8);
  if (env_len > 0 && debug_env[0] == L'1') {
    settings.log_severity = LOGSEVERITY_INFO;
    CefString(&settings.log_file) = GetCefLogsDir() + L"\\bodock_cef.log";
  } else {
    settings.log_severity = LOGSEVERITY_DISABLE;
  }
#else
  settings.log_severity = LOGSEVERITY_DISABLE;
#endif

  CefRefPtr<BodockCefBrowserApp> app(new BodockCefBrowserApp());
  if (!CefInitialize(main_args, settings, app.get(), sandbox_info)) {
    return fail("CefInitialize() returned false.");
  }
  g_cef_last_init_error.clear();
  g_cef_initialized.store(true);
  return true;
}

// Triple-buffered pixel state shared between CEF's UI thread (OnPaint) and
// Flutter's raster thread (CopyPixelBufferCallback), kept alive until
// FlutterDesktopTextureRegistrarUnregisterExternalTexture invokes its
// completion callback.
struct SharedTextureBuffers {
  std::mutex mutex;
  std::vector<uint8_t> write_rgba;
  std::vector<uint8_t> ready_rgba;
  std::vector<uint8_t> front_rgba;
  size_t ready_width = 0;
  size_t ready_height = 0;
  size_t front_width = 0;
  size_t front_height = 0;
  bool has_new_frame = false;
  FlutterDesktopPixelBuffer descriptor{};

  std::vector<uint8_t> popup_bgra;
  CefRect popup_rect;
  int popup_width = 0;
  int popup_height = 0;
  bool popup_visible = false;

  static const FlutterDesktopPixelBuffer* CopyCallback(size_t /*width*/,
                                                       size_t /*height*/,
                                                       void* user_data) {
    auto* self = static_cast<SharedTextureBuffers*>(user_data);
    if (self == nullptr) return nullptr;
    std::lock_guard<std::mutex> lock(self->mutex);
    if (self->has_new_frame && !self->ready_rgba.empty() &&
        self->ready_width > 0 && self->ready_height > 0) {
      self->front_rgba.swap(self->ready_rgba);
      self->front_width = self->ready_width;
      self->front_height = self->ready_height;
      self->has_new_frame = false;
    }
    if (self->front_rgba.empty() || self->front_width == 0 ||
        self->front_height == 0) {
      return nullptr;
    }
    self->descriptor.buffer = self->front_rgba.data();
    self->descriptor.width = self->front_width;
    self->descriptor.height = self->front_height;
    self->descriptor.release_callback = nullptr;
    self->descriptor.release_context = nullptr;
    return &self->descriptor;
  }

  static void UnregisterReleaseCallback(void* user_data) {
    auto* holder =
        static_cast<std::shared_ptr<SharedTextureBuffers>*>(user_data);
    delete holder;
  }
};

class BodockCefClientHandler : public CefClient,
                               public CefLifeSpanHandler,
                               public CefRenderHandler,
                               public CefLoadHandler,
                               public CefRequestHandler,
                               public CefContextMenuHandler,
                               public CefJSDialogHandler,
                               public CefDevToolsMessageObserver {
 public:
  using EventCallback =
      std::function<void(const std::string& event,
                         const flutter::EncodableMap& payload)>;
  using EvalCallback = std::function<void(
      bool has_value, const std::string& value, bool is_exception)>;

  BodockCefClientHandler(
      int view_id,
      HWND parent_hwnd,
      FlutterDesktopTextureRegistrarRef texture_registrar,
      int64_t texture_id,
      std::shared_ptr<SharedTextureBuffers> buffers,
      const std::string& js_channel_name,
      EventCallback on_event)
      : view_id_(view_id),
        parent_hwnd_(parent_hwnd),
        texture_registrar_(texture_registrar),
        texture_id_(texture_id),
        buffers_(std::move(buffers)),
        js_channel_name_(js_channel_name),
        on_event_(std::move(on_event)) {}

  BodockCefClientHandler(const BodockCefClientHandler&) = delete;
  BodockCefClientHandler& operator=(const BodockCefClientHandler&) = delete;

  int view_id() const { return view_id_; }
  int64_t texture_id() const { return texture_id_; }

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRenderHandler> GetRenderHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }

  // Suppress default native Win32 right-click context menu on classroom boards.
  void OnBeforeContextMenu(CefRefPtr<CefBrowser> /*browser*/,
                           CefRefPtr<CefFrame> /*frame*/,
                           CefRefPtr<CefContextMenuParams> /*params*/,
                           CefRefPtr<CefMenuModel> model) override {
    if (model) model->Clear();
  }

  // Prevent modal JS alert/confirm/prompt dialogs from freezing classroom boards.
  bool OnJSDialog(CefRefPtr<CefBrowser> /*browser*/,
                  const CefString& /*origin_url*/,
                  JSDialogType dialog_type,
                  const CefString& /*message_text*/,
                  const CefString& default_prompt_text,
                  CefRefPtr<CefJSDialogCallback> callback,
                  bool& suppress_message) override {
    suppress_message = false;
    if (callback) {
      bool accept = (dialog_type == JSDIALOGTYPE_ALERT);
      callback->Continue(accept, default_prompt_text);
      return true;
    }
    return false;
  }

  // CefLifeSpanHandler:
  bool OnBeforePopup(CefRefPtr<CefBrowser> /*browser*/,
                     CefRefPtr<CefFrame> /*frame*/,
                     int /*popup_id*/,
                     const CefString& /*target_url*/,
                     const CefString& /*target_frame_name*/,
                     CefLifeSpanHandler::WindowOpenDisposition /*disposition*/,
                     bool /*user_gesture*/,
                     const CefPopupFeatures& /*popupFeatures*/,
                     CefWindowInfo& /*windowInfo*/,
                     CefRefPtr<CefClient>& /*client*/,
                     CefBrowserSettings& /*settings*/,
                     CefRefPtr<CefDictionaryValue>& /*extra_info*/,
                     bool* /*no_javascript_access*/) override {
    // Block unmanaged OS popup windows; external deep links go through
    // window.BodockSDK.os.openUrl / openDeepLink.
    return true;
  }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    g_active_browsers.fetch_add(1);
    std::string initial_url_to_load;
    std::vector<std::string> scripts_to_register;
    double initial_zoom = 1.0;
    bool initially_hidden = false;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      browser_ = browser;
      devtools_reg_ = browser->GetHost()->AddDevToolsMessageObserver(this);
      scripts_to_register = document_scripts_;
      initial_url_to_load = pending_load_url_;
      pending_load_url_.clear();
      initial_zoom = zoom_factor_;
      initially_hidden = suspended_;
    }

    SetupDevToolsBridge(browser, scripts_to_register);

    if (std::abs(initial_zoom - 1.0) > 1e-4) {
      double level = std::log(initial_zoom) / std::log(1.2);
      browser->GetHost()->SetZoomLevel(level);
    }
    if (initially_hidden) {
      browser->GetHost()->WasHidden(true);
    }
    if (!initial_url_to_load.empty() && browser->GetMainFrame()) {
      browser->GetMainFrame()->LoadURL(initial_url_to_load);
    }
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> /*browser*/) override {
    std::map<int, EvalCallback> pending_evals;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      devtools_reg_ = nullptr;
      browser_ = nullptr;
      pending_evals.swap(pending_eval_callbacks_);
    }
    for (auto& kv : pending_evals) {
      kv.second(false, std::string(), false);
    }
    if (g_active_browsers.fetch_sub(1) <= 1) {
      std::lock_guard<std::mutex> lock(g_browser_close_mutex);
      g_browser_close_cv.notify_all();
    }
  }

  // Native V8 -> CefProcessMessage IPC bridge (primary isolated transport).
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> /*browser*/,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId /*source_process*/,
                                CefRefPtr<CefProcessMessage> message) override {
    if (closed_.load() || !message) return false;
    if (message->GetName().ToString() != kCefIpcMessageName) return false;
    if (!frame || !frame->IsMain()) return true;  // drop subframe messages
    CefRefPtr<CefListValue> args = message->GetArgumentList();
    if (!args || args->GetSize() < 1) return true;
    std::string payload_str = args->GetString(0).ToString();
    if (payload_str.size() > kMaxJsBridgePayloadBytes) return true;
    flutter::EncodableMap event_map;
    event_map[flutter::EncodableValue("viewId")] =
        flutter::EncodableValue(view_id_);
    event_map[flutter::EncodableValue("message")] =
        flutter::EncodableValue(payload_str);
    EmitEvent("webMessage", event_map);
    return true;
  }

  // CefRenderHandler:
  void GetViewRect(CefRefPtr<CefBrowser> /*browser*/, CefRect& rect) override {
    std::lock_guard<std::mutex> lock(state_mutex_);
    rect.x = 0;
    rect.y = 0;
    rect.width = std::max(1, dip_width_);
    rect.height = std::max(1, dip_height_);
  }

  bool GetScreenInfo(CefRefPtr<CefBrowser> /*browser*/,
                     CefScreenInfo& screen_info) override {
    int w = 1;
    int h = 1;
    float dpr = 1.0f;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      w = std::max(1, dip_width_);
      h = std::max(1, dip_height_);
      dpr = device_scale_factor_ > 0.25f ? device_scale_factor_ : 1.0f;
    }
    screen_info.device_scale_factor = dpr;
    screen_info.depth = 32;
    screen_info.depth_per_component = 8;
    screen_info.is_monochrome = 0;
    screen_info.rect = CefRect(0, 0, w, h);
    screen_info.available_rect = CefRect(0, 0, w, h);
    return true;
  }

  void OnPopupShow(CefRefPtr<CefBrowser> browser, bool show) override {
    if (!buffers_) return;
    {
      std::lock_guard<std::mutex> lock(buffers_->mutex);
      buffers_->popup_visible = show;
      if (!show) {
        buffers_->popup_bgra.clear();
        buffers_->popup_rect = CefRect();
      }
    }
    if (!show && browser && browser->GetHost()) {
      browser->GetHost()->Invalidate(PET_VIEW);
    }
  }

  void OnPopupSize(CefRefPtr<CefBrowser> /*browser*/,
                   const CefRect& rect) override {
    if (!buffers_) return;
    std::lock_guard<std::mutex> lock(buffers_->mutex);
    buffers_->popup_rect = rect;
  }

  void OnPaint(CefRefPtr<CefBrowser> /*browser*/,
               PaintElementType type,
               const RectList& /*dirtyRects*/,
               const void* buffer,
               int width,
               int height) override {
    if (closed_.load() || buffer == nullptr || width <= 0 || height <= 0 ||
        !buffers_ || texture_registrar_ == nullptr || texture_id_ < 0) {
      return;
    }
    const size_t pixel_count =
        static_cast<size_t>(width) * static_cast<size_t>(height);
    const size_t byte_len = pixel_count * 4;
    const auto* src = static_cast<const uint8_t*>(buffer);

    if (type == PET_POPUP) {
      std::lock_guard<std::mutex> lock(buffers_->mutex);
      buffers_->popup_bgra.assign(src, src + byte_len);
      buffers_->popup_width = width;
      buffers_->popup_height = height;
      return;
    }

    if (type != PET_VIEW) return;

    {
      std::lock_guard<std::mutex> lock(buffers_->mutex);
      buffers_->write_rgba.resize(byte_len);
      uint8_t* dst = buffers_->write_rgba.data();
      // Swizzle CEF BGRA8888 -> Flutter RGBA8888.
      for (size_t i = 0; i < byte_len; i += 4) {
        dst[i + 0] = src[i + 2];  // R
        dst[i + 1] = src[i + 1];  // G
        dst[i + 2] = src[i + 0];  // B
        dst[i + 3] = src[i + 3];  // A
      }

      // Composite active <select> popup if present.
      float dpr = 1.0f;
      {
        std::lock_guard<std::mutex> s_lock(state_mutex_);
        dpr = device_scale_factor_ > 0.25f ? device_scale_factor_ : 1.0f;
      }
      if (buffers_->popup_visible && !buffers_->popup_bgra.empty()) {
        int px_x = static_cast<int>(std::lround(buffers_->popup_rect.x * dpr));
        int px_y = static_cast<int>(std::lround(buffers_->popup_rect.y * dpr));
        int px_w = buffers_->popup_width > 0
                       ? buffers_->popup_width
                       : static_cast<int>(
                             std::lround(buffers_->popup_rect.width * dpr));
        int px_h = buffers_->popup_height > 0
                       ? buffers_->popup_height
                       : static_cast<int>(
                             std::lround(buffers_->popup_rect.height * dpr));
        size_t expected_popup_bytes =
            (px_w > 0 && px_h > 0)
                ? static_cast<size_t>(px_w) * static_cast<size_t>(px_h) * 4
                : 0;
        if (expected_popup_bytes > 0 &&
            buffers_->popup_bgra.size() == expected_popup_bytes) {
          const uint8_t* psrc = buffers_->popup_bgra.data();
          for (int row = 0; row < px_h; ++row) {
            int dst_y = px_y + row;
            if (dst_y < 0 || dst_y >= height) continue;
            for (int col = 0; col < px_w; ++col) {
              int dst_x = px_x + col;
              if (dst_x < 0 || dst_x >= width) continue;
              size_t p_off =
                  (static_cast<size_t>(row) * static_cast<size_t>(px_w) +
                   static_cast<size_t>(col)) *
                  4;
              size_t d_off =
                  (static_cast<size_t>(dst_y) * static_cast<size_t>(width) +
                   static_cast<size_t>(dst_x)) *
                  4;
              dst[d_off + 0] = psrc[p_off + 2];
              dst[d_off + 1] = psrc[p_off + 1];
              dst[d_off + 2] = psrc[p_off + 0];
              dst[d_off + 3] = psrc[p_off + 3];
            }
          }
        }
      }

      buffers_->ready_rgba.swap(buffers_->write_rgba);
      buffers_->ready_width = static_cast<size_t>(width);
      buffers_->ready_height = static_cast<size_t>(height);
      buffers_->has_new_frame = true;
    }

    FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
        texture_registrar_, texture_id_);
  }

  // CefRequestHandler (navigation allowlist enforcement):
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> /*browser*/,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool /*user_gesture*/,
                      bool /*is_redirect*/) override {
    if (!request) return false;
    // Enforce top-level navigation allowlist; child frames also block
    // dangerous schemes (javascript:, vbscript:, blob:, unauthorized file:).
    std::string url = request->GetURL().ToString();
    bool is_main = frame && frame->IsMain();
    bool enforce = false;
    std::set<std::string> origins;
    std::string loopback;
    std::string hosted_file;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      enforce = enforce_allowlist_;
      origins = allowed_origins_;
      loopback = loopback_origin_;
      hosted_file = allowed_hosted_file_url_;
    }
    bool allowed = IsNavigationUrlAllowedNative(url, enforce, origins, loopback,
                                                hosted_file);
    if (!allowed && !closed_.load()) {
      flutter::EncodableMap blocked;
      blocked[flutter::EncodableValue("viewId")] =
          flutter::EncodableValue(view_id_);
      blocked[flutter::EncodableValue("url")] = flutter::EncodableValue(url);
      blocked[flutter::EncodableValue("isMainFrame")] =
          flutter::EncodableValue(is_main);
      EmitEvent("navigationBlocked", blocked);
    }
    return !allowed;
  }

  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                 TerminationStatus status,
                                 int error_code,
                                 const CefString& error_string) override {
    if (closed_.load()) return;
    std::string current_url;
    if (browser && browser->GetMainFrame()) {
      current_url = browser->GetMainFrame()->GetURL().ToString();
    }
    std::string err = error_string.ToString();
    if (err.empty()) {
      err = "CEF renderer subprocess terminated (status=" +
            std::to_string(static_cast<int>(status)) + ")";
    }
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("viewId")] =
        flutter::EncodableValue(view_id_);
    payload[flutter::EncodableValue("code")] =
        flutter::EncodableValue(error_code != 0 ? error_code
                                                : static_cast<int>(status));
    payload[flutter::EncodableValue("error")] = flutter::EncodableValue(err);
    payload[flutter::EncodableValue("url")] =
        flutter::EncodableValue(current_url);
    payload[flutter::EncodableValue("isRenderProcessTerminated")] =
        flutter::EncodableValue(true);
    EmitEvent("loadError", payload);
  }

  bool OnOpenURLFromTab(
      CefRefPtr<CefBrowser> /*browser*/,
      CefRefPtr<CefFrame> /*frame*/,
      const CefString& target_url,
      CefRequestHandler::WindowOpenDisposition target_disposition,
      bool /*user_gesture*/) override {
    if (target_disposition != CEF_WOD_CURRENT_TAB) {
      return true;
    }
    bool enforce = false;
    std::set<std::string> origins;
    std::string loopback;
    std::string hosted_file;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      enforce = enforce_allowlist_;
      origins = allowed_origins_;
      loopback = loopback_origin_;
      hosted_file = allowed_hosted_file_url_;
    }
    return !IsNavigationUrlAllowedNative(target_url.ToString(), enforce,
                                         origins, loopback, hosted_file);
  }

  // CefLoadHandler:
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool isLoading,
                            bool canGoBack,
                            bool /*canGoForward*/) override {
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      can_go_back_ = canGoBack;
    }
    if (closed_.load()) return;
    std::string current_url;
    if (browser && browser->GetMainFrame()) {
      current_url = browser->GetMainFrame()->GetURL().ToString();
    }
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("viewId")] =
        flutter::EncodableValue(view_id_);
    payload[flutter::EncodableValue("state")] =
        flutter::EncodableValue(isLoading ? "loading" : "navigationCompleted");
    payload[flutter::EncodableValue("url")] =
        flutter::EncodableValue(current_url);
    payload[flutter::EncodableValue("canGoBack")] =
        flutter::EncodableValue(canGoBack);
    EmitEvent("loadingState", payload);
  }

  void OnLoadError(CefRefPtr<CefBrowser> /*browser*/,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode errorCode,
                   const CefString& errorText,
                   const CefString& failedUrl) override {
    if (closed_.load()) return;
    if (!frame || !frame->IsMain()) return;
    if (errorCode == ERR_ABORTED) return;
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("viewId")] =
        flutter::EncodableValue(view_id_);
    payload[flutter::EncodableValue("code")] =
        flutter::EncodableValue(static_cast<int>(errorCode));
    payload[flutter::EncodableValue("error")] =
        flutter::EncodableValue(errorText.ToString());
    payload[flutter::EncodableValue("url")] =
        flutter::EncodableValue(failedUrl.ToString());
    EmitEvent("loadError", payload);
  }

  // CefDevToolsMessageObserver:
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> /*browser*/,
                              int message_id,
                              bool success,
                              const void* result,
                              size_t result_size) override {
    EvalCallback cb;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      auto it = pending_eval_callbacks_.find(message_id);
      if (it == pending_eval_callbacks_.end()) return;
      cb = std::move(it->second);
      pending_eval_callbacks_.erase(it);
    }
    if (!success || result == nullptr || result_size == 0) {
      cb(false, std::string(), false);
      return;
    }
    CefRefPtr<CefValue> root =
        CefParseJSON(result, result_size, JSON_PARSER_RFC);
    if (!root || root->GetType() != VTYPE_DICTIONARY) {
      cb(false, std::string(), false);
      return;
    }
    CefRefPtr<CefDictionaryValue> dict = root->GetDictionary();
    if (!dict) {
      cb(false, std::string(), false);
      return;
    }
    if (dict->HasKey("exceptionDetails")) {
      std::string err_text = "JavaScript evaluation exception";
      CefRefPtr<CefDictionaryValue> ex = dict->GetDictionary("exceptionDetails");
      if (ex) {
        if (ex->HasKey("exception")) {
          CefRefPtr<CefDictionaryValue> ex_obj = ex->GetDictionary("exception");
          if (ex_obj && ex_obj->HasKey("description")) {
            err_text = ex_obj->GetString("description").ToString();
          }
        } else if (ex->HasKey("text")) {
          err_text = ex->GetString("text").ToString();
        }
      }
      cb(false, err_text, true);
      return;
    }
    if (!dict->HasKey("result")) {
      cb(false, std::string(), false);
      return;
    }
    CefRefPtr<CefDictionaryValue> res_obj = dict->GetDictionary("result");
    if (!res_obj) {
      cb(false, std::string(), false);
      return;
    }
    std::string type = res_obj->GetString("type").ToString();
    std::string subtype = res_obj->GetString("subtype").ToString();
    if (type == "undefined" || subtype == "null") {
      cb(false, std::string(), false);
      return;
    }
    if (res_obj->HasKey("value")) {
      CefRefPtr<CefValue> val = res_obj->GetValue("value");
      if (!val) {
        cb(false, std::string(), false);
        return;
      }
      switch (val->GetType()) {
        case VTYPE_STRING:
          cb(true, val->GetString().ToString(), false);
          return;
        case VTYPE_BOOL:
          cb(true, val->GetBool() ? "true" : "false", false);
          return;
        case VTYPE_INT:
          cb(true, std::to_string(val->GetInt()), false);
          return;
        case VTYPE_DOUBLE: {
          double d = val->GetDouble();
          if (std::isfinite(d) && std::floor(d) == d &&
              std::abs(d) < 9007199254740991.0) {
            cb(true, std::to_string(static_cast<int64_t>(d)), false);
          } else {
            cb(true, std::to_string(d), false);
          }
          return;
        }
        case VTYPE_DICTIONARY:
        case VTYPE_LIST:
          cb(true, CefWriteJSON(val, JSON_WRITER_DEFAULT).ToString(), false);
          return;
        default:
          cb(false, std::string(), false);
          return;
      }
    }
    if (res_obj->HasKey("description")) {
      cb(true, res_obj->GetString("description").ToString(), false);
      return;
    }
    cb(false, std::string(), false);
  }

  void OnDevToolsEvent(CefRefPtr<CefBrowser> /*browser*/,
                       const CefString& method,
                       const void* params,
                       size_t params_size) override {
    if (closed_.load()) return;
    if (method.ToString() != "Runtime.bindingCalled" || params == nullptr ||
        params_size == 0) {
      return;
    }
    CefRefPtr<CefValue> root =
        CefParseJSON(params, params_size, JSON_PARSER_RFC);
    if (!root || root->GetType() != VTYPE_DICTIONARY) return;
    CefRefPtr<CefDictionaryValue> dict = root->GetDictionary();
    if (!dict) return;
    if (dict->GetString("name").ToString() != kCefBindingName) return;
    std::string payload_str = dict->GetString("payload").ToString();
    if (payload_str.size() > kMaxJsBridgePayloadBytes) return;

    flutter::EncodableMap event_map;
    event_map[flutter::EncodableValue("viewId")] =
        flutter::EncodableValue(view_id_);
    event_map[flutter::EncodableValue("message")] =
        flutter::EncodableValue(payload_str);
    EmitEvent("webMessage", event_map);
  }

  // Host control operations:
  bool StartBrowser() {
    CefWindowInfo window_info;
    window_info.SetAsWindowless(parent_hwnd_);

    CefBrowserSettings browser_settings;
    browser_settings.windowless_frame_rate = 60;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      browser_settings.background_color = background_color_;
    }

    return CefBrowserHost::CreateBrowser(window_info, this, "about:blank",
                                         browser_settings, nullptr, nullptr);
  }

  void SetNavigationPolicy(bool enforce,
                           const std::set<std::string>& allowed_origins,
                           const std::string& loopback_origin,
                           const std::string& allowed_hosted_file_url) {
    std::lock_guard<std::mutex> lock(state_mutex_);
    enforce_allowlist_ = enforce;
    allowed_origins_ = allowed_origins;
    loopback_origin_ = loopback_origin;
    allowed_hosted_file_url_ = allowed_hosted_file_url;
  }

  void LoadUrl(const std::string& url) {
    CefRefPtr<CefBrowser> browser;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      if (browser_ == nullptr) {
        pending_load_url_ = url;
        return;
      }
      browser = browser_;
    }
    if (browser && browser->GetMainFrame()) {
      browser->GetMainFrame()->LoadURL(url);
    }
  }

  void LoadHtmlString(const std::string& html, const std::string& base_url) {
    LoadUrl(EncodeHtmlAsDataUri(html, base_url));
  }

  void AddDocumentCreatedScript(const std::string& script) {
    if (script.empty()) return;
    CefRefPtr<CefBrowser> browser;
    int msg_id = 0;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      document_scripts_.push_back(script);
      browser = browser_;
      if (browser) {
        msg_id = next_devtools_msg_id_++;
      }
    }
    if (browser && browser->GetHost()) {
      CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
      params->SetString("source", script);
      browser->GetHost()->ExecuteDevToolsMethod(
          msg_id, "Page.addScriptToEvaluateOnNewDocument", params);
    }
  }

  void ExecuteScript(const std::string& script, EvalCallback callback) {
    CefRefPtr<CefBrowser> browser;
    int msg_id = 0;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      browser = browser_;
      if (browser) {
        msg_id = next_devtools_msg_id_++;
        pending_eval_callbacks_[msg_id] = std::move(callback);
      }
    }
    if (!browser || !browser->GetHost()) {
      if (callback) callback(false, std::string());
      return;
    }
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", script);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    int sent = browser->GetHost()->ExecuteDevToolsMethod(
        msg_id, "Runtime.evaluate", params);
    if (sent == 0) {
      EvalCallback failed_cb;
      {
        std::lock_guard<std::mutex> lock(state_mutex_);
        auto it = pending_eval_callbacks_.find(msg_id);
        if (it != pending_eval_callbacks_.end()) {
          failed_cb = std::move(it->second);
          pending_eval_callbacks_.erase(it);
        }
      }
      if (failed_cb) failed_cb(false, std::string(), false);
    }
  }

  void SetSize(int dip_width, int dip_height, double scale_factor) {
    int clamped_w = std::clamp(dip_width, 1, 8192);
    int clamped_h = std::clamp(dip_height, 1, 8192);
    float clamped_dpr =
        static_cast<float>(std::clamp(scale_factor, 0.5, 4.0));
    CefRefPtr<CefBrowser> browser;
    bool size_changed = false;
    bool dpr_changed = false;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      size_changed = (clamped_w != dip_width_ || clamped_h != dip_height_);
      dpr_changed = (std::abs(clamped_dpr - device_scale_factor_) > 1e-3f);
      dip_width_ = clamped_w;
      dip_height_ = clamped_h;
      device_scale_factor_ = clamped_dpr;
      browser = browser_;
    }
    if (browser && browser->GetHost()) {
      if (dpr_changed) {
        browser->GetHost()->NotifyScreenInfoChanged();
      }
      if (size_changed || dpr_changed) {
        browser->GetHost()->WasResized();
      }
    }
  }

  void SetBackgroundColor(uint32_t argb) {
    std::lock_guard<std::mutex> lock(state_mutex_);
    background_color_ = argb;
  }

  void SetZoomFactor(double zoom_factor) {
    double safe_zoom = std::clamp(zoom_factor, 0.25, 5.0);
    CefRefPtr<CefBrowser> browser;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      zoom_factor_ = safe_zoom;
      browser = browser_;
    }
    if (browser && browser->GetHost()) {
      double level = std::log(safe_zoom) / std::log(1.2);
      browser->GetHost()->SetZoomLevel(level);
    }
  }

  void Reload() {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (browser) browser->Reload();
  }

  bool CanGoBack() {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (browser) return browser->CanGoBack();
    std::lock_guard<std::mutex> lock(state_mutex_);
    return can_go_back_;
  }

  void GoBack() {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (browser && browser->CanGoBack()) browser->GoBack();
  }

  void Stop() {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (browser) browser->StopLoad();
  }

  void Suspend() {
    CefRefPtr<CefBrowser> browser;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      suspended_ = true;
      browser = browser_;
    }
    if (browser && browser->GetHost()) {
      browser->GetHost()->SetFocus(false);
      browser->GetHost()->WasHidden(true);
    }
  }

  void Resume() {
    CefRefPtr<CefBrowser> browser;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      suspended_ = false;
      browser = browser_;
    }
    if (browser && browser->GetHost()) {
      browser->GetHost()->WasHidden(false);
      browser->GetHost()->Invalidate(PET_VIEW);
    }
  }

  void SetFocus(bool focused) {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (browser && browser->GetHost()) {
      browser->GetHost()->SetFocus(focused);
    }
  }

  void SendPointerMove(int x, int y, uint32_t modifiers, bool mouse_leave) {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (!browser || !browser->GetHost()) return;
    CefMouseEvent ev;
    ev.x = x;
    ev.y = y;
    ev.modifiers = modifiers;
    browser->GetHost()->SendMouseMoveEvent(ev, mouse_leave);
  }

  void SendPointerButton(int x,
                         int y,
                         uint32_t modifiers,
                         int button,
                         bool mouse_up,
                         int click_count) {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (!browser || !browser->GetHost()) return;
    CefMouseEvent ev;
    ev.x = x;
    ev.y = y;
    ev.modifiers = modifiers;
    CefBrowserHost::MouseButtonType btn = MBT_LEFT;
    if (button == 1)
      btn = MBT_RIGHT;
    else if (button == 2)
      btn = MBT_MIDDLE;
    if (!mouse_up) {
      browser->GetHost()->SetFocus(true);
    }
    browser->GetHost()->SendMouseClickEvent(
        ev, btn, mouse_up, std::clamp(click_count, 1, 3));
  }

  void SendPointerScroll(int x,
                         int y,
                         uint32_t modifiers,
                         int delta_x,
                         int delta_y) {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (!browser || !browser->GetHost()) return;
    CefMouseEvent ev;
    ev.x = x;
    ev.y = y;
    ev.modifiers = modifiers;
    browser->GetHost()->SendMouseWheelEvent(ev, delta_x, delta_y);
  }

  void SendKey(int event_type,
               int windows_key_code,
               int native_key_code,
               uint32_t modifiers,
               uint16_t character) {
    CefRefPtr<CefBrowser> browser = GetBrowserSafe();
    if (!browser || !browser->GetHost()) return;
    CefKeyEvent ev{};
    if (event_type == 1) {
      ev.type = KEYEVENT_KEYUP;
    } else if (event_type == 2) {
      ev.type = KEYEVENT_CHAR;
    } else {
      ev.type = KEYEVENT_RAWKEYDOWN;
    }
    ev.windows_key_code = windows_key_code;
    ev.native_key_code = native_key_code;
    ev.modifiers = modifiers;
    ev.character = static_cast<char16_t>(character);
    ev.unmodified_character = static_cast<char16_t>(character);
    ev.is_system_key = (modifiers & EVENTFLAG_ALT_DOWN) != 0;
    browser->GetHost()->SendKeyEvent(ev);
  }

  void CloseAndUnregisterTexture() {
    if (closed_.exchange(true)) return;
    CefRefPtr<CefBrowser> browser;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      devtools_reg_ = nullptr;
      browser = browser_;
    }
    if (browser && browser->GetHost()) {
      browser->GetHost()->WasHidden(true);
      browser->GetHost()->CloseBrowser(true);
    }
    if (texture_registrar_ != nullptr && texture_id_ >= 0) {
      auto* holder = new std::shared_ptr<SharedTextureBuffers>(buffers_);
      FlutterDesktopTextureRegistrarUnregisterExternalTexture(
          texture_registrar_, texture_id_,
          &SharedTextureBuffers::UnregisterReleaseCallback, holder);
      texture_id_ = -1;
    }
  }

 private:
  CefRefPtr<CefBrowser> GetBrowserSafe() {
    std::lock_guard<std::mutex> lock(state_mutex_);
    return browser_;
  }

  void SetupDevToolsBridge(CefRefPtr<CefBrowser> browser,
                           const std::vector<std::string>& initial_scripts) {
    if (!browser || !browser->GetHost()) return;
    int id_base = 1;
    {
      std::lock_guard<std::mutex> lock(state_mutex_);
      id_base = next_devtools_msg_id_;
      next_devtools_msg_id_ += static_cast<int>(initial_scripts.size()) + 5;
    }

    CefRefPtr<CefDictionaryValue> empty_params = CefDictionaryValue::Create();
    browser->GetHost()->ExecuteDevToolsMethod(id_base++, "Runtime.enable",
                                              empty_params);
    browser->GetHost()->ExecuteDevToolsMethod(id_base++, "Page.enable",
                                              empty_params);

    CefRefPtr<CefDictionaryValue> bind_params = CefDictionaryValue::Create();
    bind_params->SetString("name", kCefBindingName);
    browser->GetHost()->ExecuteDevToolsMethod(id_base++, "Runtime.addBinding",
                                              bind_params);

    CefRefPtr<CefDictionaryValue> boot_params = CefDictionaryValue::Create();
    boot_params->SetString("source",
                           BuildChannelBootstrapScript(js_channel_name_));
    browser->GetHost()->ExecuteDevToolsMethod(
        id_base++, "Page.addScriptToEvaluateOnNewDocument", boot_params);

    for (const auto& script : initial_scripts) {
      if (script.empty()) continue;
      CefRefPtr<CefDictionaryValue> sp = CefDictionaryValue::Create();
      sp->SetString("source", script);
      browser->GetHost()->ExecuteDevToolsMethod(
          id_base++, "Page.addScriptToEvaluateOnNewDocument", sp);
    }
  }

  void EmitEvent(const std::string& event,
                 const flutter::EncodableMap& payload) {
    if (on_event_) {
      on_event_(event, payload);
    }
  }

  const int view_id_;
  const HWND parent_hwnd_;
  FlutterDesktopTextureRegistrarRef texture_registrar_;
  int64_t texture_id_;
  std::shared_ptr<SharedTextureBuffers> buffers_;
  std::string js_channel_name_;
  EventCallback on_event_;

  std::atomic<bool> closed_{false};
  std::mutex state_mutex_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> devtools_reg_;
  std::vector<std::string> document_scripts_;
  std::string pending_load_url_;
  std::map<int, EvalCallback> pending_eval_callbacks_;
  int next_devtools_msg_id_ = 100;

  int dip_width_ = 800;
  int dip_height_ = 600;
  float device_scale_factor_ = 1.0f;
  uint32_t background_color_ = 0x00000000;
  double zoom_factor_ = 1.0;
  bool can_go_back_ = false;
  bool suspended_ = false;

  bool enforce_allowlist_ = true;
  std::set<std::string> allowed_origins_;
  std::string loopback_origin_;
  std::string allowed_hosted_file_url_;

  IMPLEMENT_REFCOUNTING(BodockCefClientHandler);
};

class BodockCefPluginHost {
 public:
  BodockCefPluginHost(flutter::FlutterEngine* engine, HWND parent_hwnd)
      : engine_(engine), parent_hwnd_(parent_hwnd) {
    FlutterDesktopPluginRegistrarRef reg =
        engine_->GetRegistrarForPlugin("BodockCefWebviewPlugin");
    texture_registrar_ = FlutterDesktopRegistrarGetTextureRegistrar(reg);

    alive_token_ = std::make_shared<std::atomic<bool>>(true);

    channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            engine_->messenger(), kCefChannelName,
            &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandleMethodCall(call, std::move(result)); });
  }

  ~BodockCefPluginHost() { ShutdownViews(); }

  void ShutdownViews() {
    if (alive_token_) {
      alive_token_->store(false);
    }
    if (channel_) {
      channel_->SetMethodCallHandler(nullptr);
    }
    std::map<int, CefRefPtr<BodockCefClientHandler>> to_close;
    {
      std::lock_guard<std::mutex> lock(views_mutex_);
      to_close.swap(views_);
    }
    for (auto& kv : to_close) {
      if (kv.second) {
        kv.second->CloseAndUnregisterTexture();
      }
    }
  }

 private:
  static int GetIntArg(const flutter::EncodableMap& map,
                       const char* key,
                       int fallback = 0) {
    auto it = map.find(flutter::EncodableValue(key));
    if (it == map.end()) return fallback;
    if (const auto* iv = std::get_if<int32_t>(&it->second)) {
      return static_cast<int>(*iv);
    }
    if (const auto* lv = std::get_if<int64_t>(&it->second)) {
      return static_cast<int>(*lv);
    }
    if (const auto* dv = std::get_if<double>(&it->second)) {
      return std::isfinite(*dv) ? static_cast<int>(std::lround(*dv)) : fallback;
    }
    return fallback;
  }

  static double GetDoubleArg(const flutter::EncodableMap& map,
                             const char* key,
                             double fallback = 1.0) {
    auto it = map.find(flutter::EncodableValue(key));
    if (it == map.end()) return fallback;
    if (const auto* dv = std::get_if<double>(&it->second)) {
      return std::isfinite(*dv) ? *dv : fallback;
    }
    if (const auto* iv = std::get_if<int32_t>(&it->second)) {
      return static_cast<double>(*iv);
    }
    if (const auto* lv = std::get_if<int64_t>(&it->second)) {
      return static_cast<double>(*lv);
    }
    return fallback;
  }

  static std::string GetStringArg(const flutter::EncodableMap& map,
                                  const char* key,
                                  const std::string& fallback = "") {
    auto it = map.find(flutter::EncodableValue(key));
    if (it == map.end()) return fallback;
    if (const auto* sv = std::get_if<std::string>(&it->second)) {
      return *sv;
    }
    return fallback;
  }

  static bool GetBoolArg(const flutter::EncodableMap& map,
                         const char* key,
                         bool fallback = false) {
    auto it = map.find(flutter::EncodableValue(key));
    if (it == map.end()) return fallback;
    if (const auto* bv = std::get_if<bool>(&it->second)) {
      return *bv;
    }
    return fallback;
  }

  CefRefPtr<BodockCefClientHandler> FindView(int view_id) {
    std::lock_guard<std::mutex> lock(views_mutex_);
    auto it = views_.find(view_id);
    return it != views_.end() ? it->second : nullptr;
  }

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    const std::string& method = call.method_name();
    const flutter::EncodableMap empty_args;
    const flutter::EncodableMap* args = &empty_args;
    if (call.arguments()) {
      if (const auto* m =
              std::get_if<flutter::EncodableMap>(call.arguments())) {
        args = m;
      }
    }

    if (method == "create") {
      std::string init_err;
      if (!EnsureCefInitialized(&init_err)) {
        result->Error(
            "CEF_INIT_FAILED",
            init_err.empty()
                ? "Failed to initialize embedded CEF runtime (ensure "
                  "libcef.dll and bodock_cef_helper.exe are bundled)."
                : init_err);
        return;
      }
      int view_id = next_view_id_++;
      std::string js_channel =
          GetStringArg(*args, "jsChannelName", "BodockNativeChannel");
      int width = GetIntArg(*args, "width", 800);
      int height = GetIntArg(*args, "height", 600);
      double scale = GetDoubleArg(*args, "scaleFactor", 1.0);

      auto buffers = std::make_shared<SharedTextureBuffers>();
      FlutterDesktopTextureInfo tex_info{};
      tex_info.type = kFlutterDesktopPixelBufferTexture;
      tex_info.pixel_buffer_config.callback =
          &SharedTextureBuffers::CopyCallback;
      tex_info.pixel_buffer_config.user_data = buffers.get();
      int64_t texture_id =
          FlutterDesktopTextureRegistrarRegisterExternalTexture(
              texture_registrar_, &tex_info);
      if (texture_id < 0) {
        result->Error("CEF_TEXTURE_FAILED",
                      "Failed to register external pixel buffer texture.");
        return;
      }

      std::shared_ptr<std::atomic<bool>> alive = alive_token_;
      flutter::FlutterEngine* eng = engine_;
      auto on_event = [this, eng, alive](const std::string& ev_name,
                                         const flutter::EncodableMap& payload) {
        if (!alive || !alive->load() || eng == nullptr) return;
        eng->PostPlatformThreadTask([this, alive, ev_name, payload]() {
          if (!alive || !alive->load() || !channel_) return;
          channel_->InvokeMethod(ev_name,
                                 std::make_unique<flutter::EncodableValue>(
                                     flutter::EncodableValue(payload)));
        });
      };

      CefRefPtr<BodockCefClientHandler> handler(new BodockCefClientHandler(
          view_id, parent_hwnd_, texture_registrar_, texture_id, buffers,
          js_channel, std::move(on_event)));
      handler->SetSize(width, height, scale);

      if (!handler->StartBrowser()) {
        handler->CloseAndUnregisterTexture();
        result->Error("CEF_BROWSER_CREATE_FAILED",
                      "CefBrowserHost::CreateBrowser returned false.");
        return;
      }

      {
        std::lock_guard<std::mutex> lock(views_mutex_);
        views_[view_id] = handler;
      }

      flutter::EncodableMap out;
      out[flutter::EncodableValue("viewId")] =
          flutter::EncodableValue(view_id);
      out[flutter::EncodableValue("textureId")] =
          flutter::EncodableValue(texture_id);
      result->Success(flutter::EncodableValue(out));
      return;
    }

    int view_id = GetIntArg(*args, "viewId", -1);
    CefRefPtr<BodockCefClientHandler> view = FindView(view_id);
    if (!view) {
      if (method == "dispose") {
        result->Success(flutter::EncodableValue(true));
        return;
      }
      result->Error("CEF_VIEW_NOT_FOUND", "Unknown CEF viewId.");
      return;
    }

    if (method == "dispose") {
      {
        std::lock_guard<std::mutex> lock(views_mutex_);
        views_.erase(view_id);
      }
      view->CloseAndUnregisterTexture();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "loadUrl") {
      view->LoadUrl(GetStringArg(*args, "url"));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "loadHtmlString") {
      view->LoadHtmlString(GetStringArg(*args, "html"),
                           GetStringArg(*args, "baseUrl"));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "addScriptToExecuteOnDocumentCreated") {
      view->AddDocumentCreatedScript(GetStringArg(*args, "script"));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "executeScript") {
      std::string script = GetStringArg(*args, "script");
      auto shared_result =
          std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
              result.release());
      std::shared_ptr<std::atomic<bool>> alive = alive_token_;
      flutter::FlutterEngine* eng = engine_;
      view->ExecuteScript(
          script,
          [eng, alive, shared_result](bool has_value,
                                      const std::string& value,
                                      bool is_exception) {
            if (!alive || !alive->load() || eng == nullptr) return;
            eng->PostPlatformThreadTask(
                [alive, shared_result, has_value, value, is_exception]() {
                  if (!alive || !alive->load()) return;
                  if (is_exception) {
                    shared_result->Error("CEF_JS_EXCEPTION", value);
                  } else if (has_value) {
                    shared_result->Success(flutter::EncodableValue(value));
                  } else {
                    shared_result->Success(flutter::EncodableValue());
                  }
                });
          });
      return;
    }

    if (method == "setNavigationPolicy") {
      bool enforce = GetBoolArg(*args, "enforce", true);
      std::string loopback = GetStringArg(*args, "loopbackOrigin");
      std::string hosted_file = GetStringArg(*args, "allowedHostedFileUri");
      std::set<std::string> origins;
      auto it = args->find(flutter::EncodableValue("allowedOrigins"));
      if (it != args->end()) {
        if (const auto* list =
                std::get_if<flutter::EncodableList>(&it->second)) {
          for (const auto& item : *list) {
            if (const auto* s = std::get_if<std::string>(&item)) {
              if (!s->empty()) origins.insert(*s);
            }
          }
        }
      }
      view->SetNavigationPolicy(enforce, origins, loopback, hosted_file);
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "setSize") {
      view->SetSize(GetIntArg(*args, "width", 800),
                    GetIntArg(*args, "height", 600),
                    GetDoubleArg(*args, "scaleFactor", 1.0));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "setBackgroundColor") {
      uint32_t argb =
          static_cast<uint32_t>(GetIntArg(*args, "color", 0x00000000));
      view->SetBackgroundColor(argb);
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "setZoomFactor") {
      view->SetZoomFactor(GetDoubleArg(*args, "zoomFactor", 1.0));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "reload") {
      view->Reload();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "canGoBack") {
      result->Success(flutter::EncodableValue(view->CanGoBack()));
      return;
    }

    if (method == "goBack") {
      view->GoBack();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "stop") {
      view->Stop();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "suspend") {
      view->Suspend();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "resume") {
      view->Resume();
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "setFocus") {
      view->SetFocus(GetBoolArg(*args, "focused", true));
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "pointerMove") {
      view->SendPointerMove(
          GetIntArg(*args, "x", 0), GetIntArg(*args, "y", 0),
          static_cast<uint32_t>(GetIntArg(*args, "modifiers", 0)),
          GetBoolArg(*args, "leave", false));
      result->Success();
      return;
    }

    if (method == "pointerButton") {
      view->SendPointerButton(
          GetIntArg(*args, "x", 0), GetIntArg(*args, "y", 0),
          static_cast<uint32_t>(GetIntArg(*args, "modifiers", 0)),
          GetIntArg(*args, "button", 0), GetBoolArg(*args, "up", false),
          GetIntArg(*args, "clickCount", 1));
      result->Success();
      return;
    }

    if (method == "pointerScroll") {
      view->SendPointerScroll(
          GetIntArg(*args, "x", 0), GetIntArg(*args, "y", 0),
          static_cast<uint32_t>(GetIntArg(*args, "modifiers", 0)),
          GetIntArg(*args, "deltaX", 0), GetIntArg(*args, "deltaY", 0));
      result->Success();
      return;
    }

    if (method == "keyEvent") {
      view->SendKey(
          GetIntArg(*args, "type", 0), GetIntArg(*args, "windowsKeyCode", 0),
          GetIntArg(*args, "nativeKeyCode", 0),
          static_cast<uint32_t>(GetIntArg(*args, "modifiers", 0)),
          static_cast<uint16_t>(GetIntArg(*args, "character", 0) & 0xFFFF));
      result->Success();
      return;
    }

    result->NotImplemented();
  }

  flutter::FlutterEngine* engine_ = nullptr;
  HWND parent_hwnd_ = nullptr;
  FlutterDesktopTextureRegistrarRef texture_registrar_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::shared_ptr<std::atomic<bool>> alive_token_;

  std::mutex views_mutex_;
  std::map<int, CefRefPtr<BodockCefClientHandler>> views_;
  int next_view_id_ = 1;
};

std::mutex g_host_mutex;
std::map<flutter::FlutterEngine*, std::unique_ptr<BodockCefPluginHost>>
    g_plugin_hosts;

}  // namespace

void BodockCefWebviewPluginRegister(flutter::FlutterEngine* engine,
                                    HWND parent_hwnd) {
  if (engine == nullptr) return;
  std::lock_guard<std::mutex> lock(g_host_mutex);
  auto it = g_plugin_hosts.find(engine);
  if (it != g_plugin_hosts.end() && it->second) {
    it->second->ShutdownViews();
  }
  g_plugin_hosts[engine] =
      std::make_unique<BodockCefPluginHost>(engine, parent_hwnd);
}

void BodockCefWebviewPluginUnregister(flutter::FlutterEngine* engine) {
  if (engine == nullptr) return;
  std::lock_guard<std::mutex> lock(g_host_mutex);
  auto it = g_plugin_hosts.find(engine);
  if (it != g_plugin_hosts.end()) {
    if (it->second) it->second->ShutdownViews();
    g_plugin_hosts.erase(it);
  }
}

bool BodockCefWasInitialized() { return g_cef_initialized.load(); }

std::string BodockCefLastInitError() {
  std::lock_guard<std::mutex> lock(g_cef_init_mutex);
  return g_cef_last_init_error;
}

void BodockCefShutdown() {
  {
    std::lock_guard<std::mutex> lock(g_host_mutex);
    for (auto& kv : g_plugin_hosts) {
      if (kv.second) {
        kv.second->ShutdownViews();
      }
    }
    g_plugin_hosts.clear();
  }
  if (g_cef_initialized.exchange(false)) {
    // Wait (bounded) for asynchronous CloseBrowser(true) -> OnBeforeClose
    // callbacks on the CEF UI thread before invoking CefShutdown().
    {
      std::unique_lock<std::mutex> lock(g_browser_close_mutex);
      g_browser_close_cv.wait_for(
          lock, std::chrono::milliseconds(3000),
          []() { return g_active_browsers.load() <= 0; });
    }
    CefShutdown();
    // Best-effort cleanup of per-PID CEF cache directory after shutdown.
    std::wstring cache_dir;
    {
      std::lock_guard<std::mutex> lock(g_cef_init_mutex);
      cache_dir = g_cef_pid_cache_dir;
      g_cef_pid_cache_dir.clear();
    }
    if (!cache_dir.empty()) {
      std::error_code ec;
      std::filesystem::remove_all(std::filesystem::path(cache_dir), ec);
    }
  }
}
