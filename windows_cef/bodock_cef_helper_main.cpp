// Lightweight CEF subprocess executable (bodock_cef_helper.exe) for Renderer,
// GPU, Network, and Utility processes on Windows x64.
//
// Keeping subprocess execution in bodock_cef_helper.exe prevents CEF child
// processes from re-entering Flutter's runner wWinMain or loading Flutter
// engine DLLs.

#include <windows.h>

#include "include/cef_app.h"
#include "include/cef_render_process_handler.h"
#if defined(BODOCK_CEF_USE_SANDBOX) || defined(CEF_USE_SANDBOX)
#include "include/cef_sandbox_win.h"
#endif

namespace {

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
#if defined(BODOCK_CEF_USE_SANDBOX) || defined(CEF_USE_SANDBOX)
  CefScopedSandboxInfo scoped_sandbox;
  sandbox_info = scoped_sandbox.sandbox_info();
#endif

  CefMainArgs main_args(hInstance);
  CefRefPtr<BodockCefHelperApp> app(new BodockCefHelperApp());
  return CefExecuteProcess(main_args, app.get(), sandbox_info);
}
