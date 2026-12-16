#include "flutter_window.h"

#include <dwmapi.h>
#include <optional>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

namespace {

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif

struct EnumChildData {
  HWND flutterViewHwnd;
  bool clickThrough;
};

BOOL CALLBACK EnumChildProc(HWND hwnd, LPARAM lParam) {
  EnumChildData* data = reinterpret_cast<EnumChildData*>(lParam);
  if (hwnd != data->flutterViewHwnd) {
    EnableWindow(hwnd, data->clickThrough ? FALSE : TRUE);
    LONG ex = GetWindowLong(hwnd, GWL_EXSTYLE);
    if (data->clickThrough) {
      SetWindowLong(hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED | WS_EX_TRANSPARENT);
    } else {
      SetWindowLong(hwnd, GWL_EXSTYLE, ex & ~(WS_EX_LAYERED | WS_EX_TRANSPARENT));
    }
    SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  }
  return TRUE;
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_overlay_channel;

// mode: 0 = wallpaper (HWND_BOTTOM), 1 = clickable overlay, 2 = click-through overlay.
void ApplyOverlayMode(HWND hwnd, int mode) {
  HMONITOR hmon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof(MONITORINFO)};
  if (!GetMonitorInfo(hmon, &mi)) return;
  LONG_PTR ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  if (mode == 1 || mode == 2) {
    ex |= WS_EX_LAYERED;
    if (mode == 2) ex |= WS_EX_TRANSPARENT; else ex &= ~WS_EX_TRANSPARENT;
    SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex);
    // Near-black color key (1,1,1): transparent yet still hit-testable.
    SetLayeredWindowAttributes(hwnd, RGB(1, 1, 1), 0, LWA_COLORKEY);
    SetWindowPos(hwnd, HWND_TOPMOST, mi.rcMonitor.left, mi.rcMonitor.top,
                 mi.rcMonitor.right - mi.rcMonitor.left,
                 mi.rcMonitor.bottom - mi.rcMonitor.top,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    if (mode == 1) {
      BringWindowToTop(hwnd);
      SetForegroundWindow(hwnd);
    }
  } else {
    ex &= ~(WS_EX_LAYERED | WS_EX_TRANSPARENT);
    SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex);
    SetWindowPos(hwnd, HWND_BOTTOM, mi.rcWork.left, mi.rcWork.top,
                 mi.rcWork.right - mi.rcWork.left,
                 mi.rcWork.bottom - mi.rcWork.top,
                 SWP_FRAMECHANGED | SWP_NOACTIVATE);
    RedrawWindow(hwnd, NULL, NULL, RDW_INVALIDATE | RDW_UPDATENOW);
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Borderless full-desktop wallpaper takeover on Windows:
  // Strip window chrome, disable rounded corners, and pin to desktop work area
  // at HWND_BOTTOM so Bo-dock Launcher acts as a real interactive wallpaper.
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    LONG_PTR style = GetWindowLongPtr(hwnd, GWL_STYLE);
    style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX |
               WS_SYSMENU);
    SetWindowLongPtr(hwnd, GWL_STYLE, style);

    DWORD corner_preference = DWMWCP_DONOTROUND;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE,
                          &corner_preference, sizeof(corner_preference));

    MONITORINFO mi = {sizeof(mi)};
    HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY);
    if (GetMonitorInfo(monitor, &mi)) {
      SetWindowPos(hwnd, HWND_BOTTOM, mi.rcWork.left, mi.rcWork.top,
                   mi.rcWork.right - mi.rcWork.left,
                   mi.rcWork.bottom - mi.rcWork.top,
                   SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    }
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  g_overlay_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.bodock/window_overlay",
          &flutter::StandardMethodCodec::GetInstance());
  g_overlay_channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HWND hwnd = this->GetHandle();
        if (call.method_name() == "setOverlayMode") {
          int mode = 0;
          if (call.arguments()) {
            if (auto v = std::get_if<int>(call.arguments())) mode = *v;
            else if (auto b = std::get_if<bool>(call.arguments())) mode = *b ? 1 : 0;
          }
          ApplyOverlayMode(hwnd, mode);
          result->Success();
        } else if (call.method_name() == "setWebviewClickThrough") {
          bool through = false;
          if (call.arguments()) {
            if (auto b = std::get_if<bool>(call.arguments())) through = *b;
          }
          HWND view = nullptr;
          if (flutter_controller_ && flutter_controller_->view()) {
            view = flutter_controller_->view()->GetNativeWindow();
          }
          EnumChildData data = {view, through};
          EnumChildWindows(hwnd, EnumChildProc, reinterpret_cast<LPARAM>(&data));
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  g_overlay_channel = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
