// Lightweight CEF subprocess executable (bodock_cef_helper.exe) for Renderer,
// GPU, Network, and Utility processes on Windows x64.
//
// Keeping subprocess execution in bodock_cef_helper.exe prevents CEF child
// processes from re-entering Flutter's runner wWinMain or loading Flutter
// engine DLLs, and hosts the native V8 -> CefProcessMessage JS bridge.

#include <windows.h>

#include <string>

#include "include/cef_app.h"
#include "include/cef_process_message.h"
#include "include/cef_render_process_handler.h"
#include "include/cef_v8.h"
#if defined(CEF_USE_SANDBOX)
#include "include/cef_sandbox_win.h"
#endif

namespace {

constexpr const char* kNativePostFnName = "__bodockCefNativePost";
constexpr const char* kIpcMessageName = "bodock_js_msg";
constexpr size_t kMaxJsPayloadBytes = 1024 * 1024;  // 1 MiB cap

class BodockV8BridgeHandler : public CefV8Handler {
 public:
  explicit BodockV8BridgeHandler(CefRefPtr<CefFrame> frame)
      : frame_(std::move(frame)) {}

  bool Execute(const CefString& name,
               CefRefPtr<CefV8Value> /*object*/,
               const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval,
               CefString& exception) override {
    if (name.ToString() != kNativePostFnName) {
      return false;
    }
    if (arguments.empty() || !arguments[0] || !arguments[0]->IsString()) {
      exception = "Expected a string payload.";
      return true;
    }
    if (!frame_ || !frame_->IsValid()) {
      exception = "Frame is no longer valid.";
      return true;
    }
    const std::string payload = arguments[0]->GetStringValue().ToString();
    if (payload.size() > kMaxJsPayloadBytes) {
      exception = "JS bridge payload exceeds 1 MiB limit.";
      return true;
    }

    CefRefPtr<CefProcessMessage> msg =
        CefProcessMessage::Create(kIpcMessageName);
    CefRefPtr<CefListValue> args = msg->GetArgumentList();
    args->SetString(0, payload);
    args->SetBool(1, frame_->IsMain());
    args->SetString(2, frame_->GetURL());
    frame_->SendProcessMessage(PID_BROWSER, msg);
    retval = CefV8Value::CreateBool(true);
    return true;
  }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(BodockV8BridgeHandler);
};

class BodockCefHelperApp : public CefApp, public CefRenderProcessHandler {
 public:
  BodockCefHelperApp() = default;
  BodockCefHelperApp(const BodockCefHelperApp&) = delete;
  BodockCefHelperApp& operator=(const BodockCefHelperApp&) = delete;

  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override {
    return this;
  }

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    (void)process_type;
    if (!command_line) return;
    command_line->AppendSwitch("disable-pdf-extension");
    command_line->AppendSwitch("no-first-run");
    command_line->AppendSwitch("no-default-browser-check");
#ifdef NDEBUG
    // Hard-disable remote debugging switches in Release builds.
    command_line->RemoveSwitch("remote-debugging-port");
    command_line->RemoveSwitch("remote-allow-origins");
#endif
  }

  void OnContextCreated(CefRefPtr<CefBrowser> /*browser*/,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override {
    if (!frame || !context) return;
    // Context isolation: only bind the native host IPC function on the main
    // frame so untrusted third-party subframes cannot invoke host bridges.
    if (!frame->IsMain()) return;

    CefRefPtr<CefV8Value> global = context->GetGlobal();
    if (!global) return;

    CefRefPtr<CefV8Handler> handler(new BodockV8BridgeHandler(frame));
    CefRefPtr<CefV8Value> fn =
        CefV8Value::CreateFunction(kNativePostFnName, handler);
    global->SetValue(
        kNativePostFnName, fn,
        static_cast<CefV8Value::PropertyAttribute>(
            V8_PROPERTY_ATTRIBUTE_READONLY | V8_PROPERTY_ATTRIBUTE_DONTDELETE));
  }

 private:
  IMPLEMENT_REFCOUNTING(BodockCefHelperApp);
};

}  // namespace

int APIENTRY wWinMain(HINSTANCE hInstance,
                      HINSTANCE hPrevInstance,
                      LPWSTR lpCmdLine,
                      int nCmdShow) {
  (void)hPrevInstance;
  (void)lpCmdLine;
  (void)nCmdShow;

  void* sandbox_info = nullptr;
#if defined(CEF_USE_SANDBOX)
  CefScopedSandboxInfo scoped_sandbox;
  sandbox_info = scoped_sandbox.sandbox_info();
#endif

  CefMainArgs main_args(hInstance);
  CefRefPtr<BodockCefHelperApp> app(new BodockCefHelperApp());
  return CefExecuteProcess(main_args, app.get(), sandbox_info);
}
