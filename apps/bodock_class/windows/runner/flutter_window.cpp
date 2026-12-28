#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>

#include <atomic>
#include <cmath>
#include <limits>
#include <cstdint>
#include <optional>
#include <string>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#ifdef BODOCK_ENABLE_CEF
#include "bodock_cef_webview_plugin.h"
#endif

namespace {

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif

constexpr int kSubWindowMinLogicalWidth = 960;
constexpr int kSubWindowMinLogicalHeight = 640;
constexpr UINT_PTR kFlutterViewSubclassId = 0xB0D0C001;
std::atomic<bool> g_native_webview_created{false};
std::atomic<bool> g_cef_was_used{false};

int MinInt(int a, int b) { return a < b ? a : b; }
int ClampInt(int v, int lo, int hi) {
  if (v < lo) return lo;
  if (v > hi) return hi;
  return v;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty() || utf8.size() > 65536) return std::wstring();
  int needed = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  int written = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), &wide[0], needed);
  if (written <= 0) return std::wstring();
  return wide;
}

UINT GetWindowDpiSafe(HWND hwnd) {
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi > 0 ? dpi : 96;
}

bool ClampRectToWorkArea(RECT& rect, const RECT& work) {
  const LONG work_w = work.right - work.left;
  const LONG work_h = work.bottom - work.top;
  if (work_w <= 0 || work_h <= 0) {
    return false;
  }

  LONG width = rect.right - rect.left;
  LONG height = rect.bottom - rect.top;
  if (width <= 0 || height <= 0) {
    return false;
  }

  if (width > work_w) {
    width = work_w;
  }
  if (height > work_h) {
    height = work_h;
  }

  LONG left = rect.left;
  LONG top = rect.top;
  if (left < work.left) {
    left = work.left;
  } else if (left + width > work.right) {
    left = work.right - width;
  }
  if (top < work.top) {
    top = work.top;
  } else if (top + height > work.bottom) {
    top = work.bottom - height;
  }

  if (left < work.left) {
    left = work.left;
  }
  if (top < work.top) {
    top = work.top;
  }

  const RECT clamped{left, top, left + width, top + height};
  if (clamped.left == rect.left && clamped.top == rect.top &&
      clamped.right == rect.right && clamped.bottom == rect.bottom) {
    return false;
  }
  rect = clamped;
  return true;
}

void ClampNormalPlacementToWorkArea(HWND hwnd) {
  if (hwnd == nullptr) return;

  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(monitor, &mi)) return;

  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  if (!GetWindowPlacement(hwnd, &wp)) return;

  // WINDOWPLACEMENT::rcNormalPosition is in workspace coordinates (shifted by
  // the work-area origin relative to the monitor origin) for non-tool windows.
  const bool is_tool_window =
      (GetWindowLongPtr(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) != 0;
  const LONG offset_x =
      is_tool_window ? 0 : (mi.rcWork.left - mi.rcMonitor.left);
  const LONG offset_y =
      is_tool_window ? 0 : (mi.rcWork.top - mi.rcMonitor.top);

  RECT screen_rect{
      wp.rcNormalPosition.left + offset_x,
      wp.rcNormalPosition.top + offset_y,
      wp.rcNormalPosition.right + offset_x,
      wp.rcNormalPosition.bottom + offset_y,
  };
  if (ClampRectToWorkArea(screen_rect, mi.rcWork)) {
    wp.rcNormalPosition.left = screen_rect.left - offset_x;
    wp.rcNormalPosition.top = screen_rect.top - offset_y;
    wp.rcNormalPosition.right = screen_rect.right - offset_x;
    wp.rcNormalPosition.bottom = screen_rect.bottom - offset_y;
    SetWindowPlacement(hwnd, &wp);
  }
}

void ClampWindowToWorkArea(HWND hwnd) {
  if (hwnd == nullptr || IsIconic(hwnd) || IsZoomed(hwnd)) return;

  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(monitor, &mi)) return;

  RECT rect{};
  if (!GetWindowRect(hwnd, &rect)) return;

  if (ClampRectToWorkArea(rect, mi.rcWork)) {
    SetWindowPos(hwnd, nullptr, static_cast<int>(rect.left),
                 static_cast<int>(rect.top),
                 static_cast<int>(rect.right - rect.left),
                 static_cast<int>(rect.bottom - rect.top),
                 SWP_NOZORDER | SWP_NOACTIVATE);
  }
}

void ClampAndCenterSubWindow(HWND hwnd, double logical_width,
                             double logical_height) {
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof(MONITORINFO)};
  if (!GetMonitorInfo(monitor, &mi)) return;

  UINT dpi = GetWindowDpiSafe(hwnd);
  double scale = dpi / 96.0;

  int work_w = mi.rcWork.right - mi.rcWork.left;
  int work_h = mi.rcWork.bottom - mi.rcWork.top;
  if (work_w <= 0 || work_h <= 0) return;
  int max_w = static_cast<int>(std::floor(work_w * 0.90));
  int max_h = static_cast<int>(std::floor(work_h * 0.90));
  if (max_w <= 0 || max_h <= 0) return;
  int min_w = MinInt(static_cast<int>(std::lround(kSubWindowMinLogicalWidth * scale)), max_w);
  int min_h = MinInt(static_cast<int>(std::lround(kSubWindowMinLogicalHeight * scale)), max_h);

  int desired_w = static_cast<int>(std::lround(logical_width * scale));
  int desired_h = static_cast<int>(std::lround(logical_height * scale));
  int final_w = ClampInt(desired_w, min_w, max_w);
  int final_h = ClampInt(desired_h, min_h, max_h);

  int x = mi.rcWork.left + (work_w - final_w) / 2;
  int y = mi.rcWork.top + (work_h - final_h) / 2;
  SetWindowPos(hwnd, nullptr, x, y, final_w, final_h,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

bool IsProcessAliveWin32(int pid) {
  if (pid <= 0) return false;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                         static_cast<DWORD>(pid));
  if (h == nullptr) {
    DWORD err = GetLastError();
    return err == ERROR_ACCESS_DENIED;
  }
  DWORD exit_code = 0;
  bool alive = GetExitCodeProcess(h, &exit_code) != 0 &&
               exit_code == STILL_ACTIVE;
  CloseHandle(h);
  return alive;
}

struct FocusWindowByPidData {
  DWORD target_pid;
  HWND found_hwnd;
};

BOOL CALLBACK EnumWindowsByPidProc(HWND hwnd, LPARAM lParam) {
  FocusWindowByPidData* data = reinterpret_cast<FocusWindowByPidData*>(lParam);
  if (data == nullptr || !::IsWindowVisible(hwnd)) {
    return TRUE;
  }
  if (::GetWindow(hwnd, GW_OWNER) != nullptr) {
    return TRUE;
  }
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == data->target_pid) {
    data->found_hwnd = hwnd;
    return FALSE;
  }
  return TRUE;
}

bool FocusProcessWindowWin32(int pid) {
  if (pid <= 0) return false;
  FocusWindowByPidData data{static_cast<DWORD>(pid), nullptr};
  ::EnumWindows(EnumWindowsByPidProc, reinterpret_cast<LPARAM>(&data));
  if (data.found_hwnd == nullptr || !::IsWindow(data.found_hwnd)) {
    return false;
  }
  HWND target = data.found_hwnd;
  ::AllowSetForegroundWindow(static_cast<DWORD>(pid));
  if (::IsIconic(target)) {
    ::ShowWindow(target, SW_RESTORE);
  } else {
    ::ShowWindow(target, SW_SHOW);
  }
  ::BringWindowToTop(target);
  ::SetForegroundWindow(target);
  return true;
}

struct EnumChildData {
  HWND flutterViewHwnd;
  bool clickThrough;
};

BOOL CALLBACK EnumChildProc(HWND hwnd, LPARAM lParam) {
  EnumChildData* data = reinterpret_cast<EnumChildData*>(lParam);
  if (hwnd != data->flutterViewHwnd) {
    const BOOL desired_enabled = data->clickThrough ? FALSE : TRUE;
    if (::IsWindowEnabled(hwnd) != desired_enabled) {
      EnableWindow(hwnd, desired_enabled);
    }
    LONG ex = GetWindowLong(hwnd, GWL_EXSTYLE);
    LONG next_ex = data->clickThrough
        ? (ex | WS_EX_LAYERED | WS_EX_TRANSPARENT)
        : (ex & ~(WS_EX_LAYERED | WS_EX_TRANSPARENT));
    if (next_ex != ex) {
      SetWindowLong(hwnd, GWL_EXSTYLE, next_ex);
      SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
    }
  }
  return TRUE;
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_overlay_channel;

// Ensures the window, its FLUTTERVIEW child, and any descendant HWNDs are
// enabled, not click-through, and free of stale thread mouse capture.
void EnsureWindowInputReady(HWND hwnd, HWND child, bool is_sub_window) {
  if (hwnd == nullptr || !::IsWindow(hwnd)) return;
  HWND captured = ::GetCapture();
  if (captured != nullptr && captured != hwnd && captured != child &&
      !::IsChild(hwnd, captured)) {
    ::ReleaseCapture();
  }
  ::EnableWindow(hwnd, TRUE);
  if (!is_sub_window) {
    LONG_PTR ex = ::GetWindowLongPtr(hwnd, GWL_EXSTYLE);
    if ((ex & (WS_EX_LAYERED | WS_EX_TRANSPARENT)) != 0) {
      ex &= ~(WS_EX_LAYERED | WS_EX_TRANSPARENT);
      ::SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex);
      ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                         SWP_FRAMECHANGED);
    }
    EnumChildData enum_data{child, false};
    ::EnumChildWindows(hwnd, EnumChildProc,
                       reinterpret_cast<LPARAM>(&enum_data));
  }
  if (child != nullptr && ::IsWindow(child)) {
    ::EnableWindow(child, TRUE);
  }
}

// Returns true only when no unrelated external app (e.g. PowerShell) currently
// owns the foreground, so Bo-dock never steals keyboard/window focus from other
// applications when a sub-window closes.
bool IsSafeToRestoreHomeForeground(HWND home_hwnd) {
  HWND fg = ::GetForegroundWindow();
  if (fg == nullptr || fg == home_hwnd || fg == ::GetShellWindow()) {
    return true;
  }
  DWORD fg_pid = 0;
  ::GetWindowThreadProcessId(fg, &fg_pid);
  if (fg_pid == ::GetCurrentProcessId()) {
    return true;
  }
  wchar_t cls[64] = {0};
  if (::GetClassNameW(fg, cls, 64) > 0) {
    if (wcscmp(cls, L"Progman") == 0 ||
        wcscmp(cls, L"WorkerW") == 0 ||
        wcscmp(cls, L"Shell_TrayWnd") == 0) {
      return true;
    }
  }
  return false;
}

// mode: 0 = wallpaper (HWND_BOTTOM), 1 = clickable overlay, 2 = click-through overlay.
void ApplyOverlayMode(HWND hwnd, int mode, HWND flutter_view_hwnd = nullptr) {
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
    ::EnableWindow(hwnd, TRUE);
    EnumChildData enum_data{flutter_view_hwnd, false};
    EnumChildWindows(hwnd, EnumChildProc, reinterpret_cast<LPARAM>(&enum_data));
    if (flutter_view_hwnd != nullptr && ::IsWindow(flutter_view_hwnd)) {
      ::EnableWindow(flutter_view_hwnd, TRUE);
    }
    SetWindowPos(hwnd, HWND_BOTTOM, mi.rcWork.left, mi.rcWork.top,
                 mi.rcWork.right - mi.rcWork.left,
                 mi.rcWork.bottom - mi.rcWork.top,
                 SWP_FRAMECHANGED | SWP_NOACTIVATE);
    RedrawWindow(hwnd, NULL, NULL, RDW_INVALIDATE | RDW_UPDATENOW);
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool is_sub_window)
    : project_(project), is_sub_window_(is_sub_window) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    if (!is_sub_window_) {
      // Borderless full-desktop wallpaper takeover on Windows:
      // Strip window chrome, disable rounded corners, and pin to desktop work area
      // at HWND_BOTTOM so Bo-dock Launcher acts as a real interactive wallpaper.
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
                     SWP_FRAMECHANGED | SWP_NOACTIVATE);
      }
    } else {
      // Borderless OS sub-window for a single Bo-dock module:
      // Shown once on first frame (SetNextFrameCallback) to avoid double
      // ShowWindow(SW_MAXIMIZE) stealing focus if user switched apps.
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
#ifdef BODOCK_ENABLE_CEF
  BodockCefWebviewPluginRegister(flutter_controller_->engine(), GetHandle());
#endif
  HWND flutter_view_hwnd = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view_hwnd);
  if (flutter_view_hwnd != nullptr && ::IsWindow(flutter_view_hwnd)) {
    if (::SetWindowSubclass(flutter_view_hwnd, FlutterViewSubclassProc,
                            kFlutterViewSubclassId,
                            reinterpret_cast<DWORD_PTR>(this))) {
      subclassed_child_hwnd_ = flutter_view_hwnd;
    }
  }

  g_overlay_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.bodock/window_overlay",
          &flutter::StandardMethodCodec::GetInstance());
  g_overlay_channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HWND hwnd = this->GetHandle();
        if (call.method_name() == "setOverlayMode") {
          if (this->is_sub_window_) {
            result->Success();
            return;
          }
          int mode = 0;
          if (call.arguments()) {
            if (auto v = std::get_if<int>(call.arguments())) mode = *v;
            else if (auto b = std::get_if<bool>(call.arguments())) mode = *b ? 1 : 0;
          }
          ApplyOverlayMode(hwnd, mode, this->GetChildContent());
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
        } else if (call.method_name() == "setWindowTitle") {
          if (hwnd != nullptr && call.arguments()) {
            if (auto title = std::get_if<std::string>(call.arguments())) {
              std::wstring wide = Utf8ToWide(*title);
              if (!wide.empty()) {
                SetWindowTextW(hwnd, wide.c_str());
              }
            }
          }
          result->Success();
        } else if (call.method_name() == "setWindowSize") {
          if (hwnd != nullptr && this->is_sub_window_ && call.arguments()) {
            if (auto map = std::get_if<flutter::EncodableMap>(call.arguments())) {
              auto w_it = map->find(flutter::EncodableValue("width"));
              auto h_it = map->find(flutter::EncodableValue("height"));
              if (w_it != map->end() && h_it != map->end()) {
                double w = 0.0;
                double h = 0.0;
                if (auto wd = std::get_if<double>(&w_it->second)) w = *wd;
                else if (auto wi = std::get_if<int>(&w_it->second)) w = static_cast<double>(*wi);
                if (auto hd = std::get_if<double>(&h_it->second)) h = *hd;
                else if (auto hi = std::get_if<int>(&h_it->second)) h = static_cast<double>(*hi);
                if (std::isfinite(w) && std::isfinite(h) &&
                    w > 0.0 && h > 0.0 && w <= 16384.0 && h <= 16384.0) {
                  ClampAndCenterSubWindow(hwnd, w, h);
                }
              }
            }
          }
          result->Success();
        } else if (call.method_name() == "getWindowSize") {
          if (hwnd != nullptr) {
            RECT rect{};
            if (GetWindowRect(hwnd, &rect)) {
              UINT dpi = GetWindowDpiSafe(hwnd);
              double scale = dpi / 96.0;
              flutter::EncodableMap out;
              out[flutter::EncodableValue("width")] =
                  flutter::EncodableValue((rect.right - rect.left) / scale);
              out[flutter::EncodableValue("height")] =
                  flutter::EncodableValue((rect.bottom - rect.top) / scale);
              result->Success(flutter::EncodableValue(out));
              return;
            }
          }
          result->Success();
        } else if (call.method_name() == "toggleMaximize") {
          bool maximized = false;
          if (hwnd != nullptr) {
            if (IsZoomed(hwnd)) {
              if (this->is_sub_window_) {
                ClampNormalPlacementToWorkArea(hwnd);
              }
              ShowWindow(hwnd, SW_RESTORE);
              if (this->is_sub_window_ && !this->is_clamping_work_area_) {
                this->is_clamping_work_area_ = true;
                ClampWindowToWorkArea(hwnd);
                this->is_clamping_work_area_ = false;
              }
            } else {
              ShowWindow(hwnd, SW_MAXIMIZE);
            }
            maximized = (IsZoomed(hwnd) != FALSE);
          }
          result->Success(flutter::EncodableValue(maximized));
        } else if (call.method_name() == "isMaximized") {
          bool maximized = (hwnd != nullptr) && (IsZoomed(hwnd) != FALSE);
          result->Success(flutter::EncodableValue(maximized));
        } else if (call.method_name() == "startDrag") {
          if (hwnd != nullptr && this->is_sub_window_) {
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "markNativeWebViewUsed") {
          g_native_webview_created.store(true);
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "closeWindow") {
          if (hwnd != nullptr) {
            PostMessage(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "isProcessAlive") {
          int pid = 0;
          if (call.arguments()) {
            if (auto v = std::get_if<int>(call.arguments())) pid = *v;
            else if (auto v64 = std::get_if<int64_t>(call.arguments())) { if (*v64 >= 1 && *v64 <= static_cast<int64_t>(std::numeric_limits<int>::max())) pid = static_cast<int>(*v64); }
          }
          result->Success(flutter::EncodableValue(IsProcessAliveWin32(pid)));
        } else if (call.method_name() == "focusProcessWindow") {
          int pid = 0;
          if (call.arguments()) {
            if (auto v = std::get_if<int>(call.arguments())) pid = *v;
            else if (auto v64 = std::get_if<int64_t>(call.arguments())) { if (*v64 >= 1 && *v64 <= static_cast<int64_t>(std::numeric_limits<int>::max())) pid = static_cast<int>(*v64); }
          }
          result->Success(flutter::EncodableValue(FocusProcessWindowWin32(pid)));
        } else if (call.method_name() == "restoreHomeFocus") {
          if (hwnd != nullptr && !this->is_sub_window_) {
            HWND child = this->GetChildContent();
            if (::GetForegroundWindow() == hwnd &&
                child != nullptr && ::GetFocus() == child) {
              result->Success(flutter::EncodableValue(true));
              return;
            }
            EnsureWindowInputReady(hwnd, child, false);
            // Only reclaim foreground/keyboard focus when no unrelated external
            // application (e.g. PowerShell) is currently foreground.
            if (IsSafeToRestoreHomeForeground(hwnd)) {
              if (IsIconic(hwnd)) {
                ShowWindow(hwnd, SW_RESTORE);
              }
              SetForegroundWindow(hwnd);
              SetActiveWindow(hwnd);
              if (child != nullptr && ::IsWindow(child)) {
                SetFocus(child);
              }
            }
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "focusFlutterView") {
          bool focused = false;
          if (hwnd != nullptr && ::IsWindow(hwnd)) {
            HWND child = this->GetChildContent();
            EnsureWindowInputReady(hwnd, child, this->is_sub_window_);
            if (IsIconic(hwnd)) {
              ShowWindow(hwnd, SW_RESTORE);
            }
            HWND fg = ::GetForegroundWindow();
            DWORD cur_tid = ::GetCurrentThreadId();
            DWORD fg_tid = fg ? ::GetWindowThreadProcessId(fg, nullptr) : 0;
            GUITHREADINFO gti{};
            gti.cbSize = sizeof(GUITHREADINFO);
            DWORD focus_tid = 0;
            if (fg_tid != 0 &&
                ::GetGUIThreadInfo(fg_tid, &gti) &&
                gti.hwndFocus != nullptr &&
                ::IsWindow(gti.hwndFocus)) {
              focus_tid = ::GetWindowThreadProcessId(gti.hwndFocus, nullptr);
            }
            bool attached_fg = false;
            bool attached_focus = false;
            if (fg_tid != 0 && fg_tid != cur_tid) {
              attached_fg = (::AttachThreadInput(cur_tid, fg_tid, TRUE) != FALSE);
            }
            if (focus_tid != 0 && focus_tid != cur_tid && focus_tid != fg_tid) {
              attached_focus =
                  (::AttachThreadInput(cur_tid, focus_tid, TRUE) != FALSE);
            }
            if (fg != hwnd) {
              ::BringWindowToTop(hwnd);
              ::SetForegroundWindow(hwnd);
            }
            if (::GetActiveWindow() != hwnd) {
              ::SetActiveWindow(hwnd);
            }
            if (child != nullptr && ::IsWindow(child)) {
              ::SetFocus(child);
              focused = (::GetFocus() == child);
            }
            if (attached_focus) {
              ::AttachThreadInput(cur_tid, focus_tid, FALSE);
            }
            if (attached_fg) {
              ::AttachThreadInput(cur_tid, fg_tid, FALSE);
            }
          }
          result->Success(flutter::EncodableValue(focused));
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (this->is_sub_window_) {
      HWND sub_hwnd = this->GetHandle();
      if (sub_hwnd != nullptr) {
        ShowWindow(sub_hwnd, SW_MAXIMIZE);
      }
    } else {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

// static
LRESULT CALLBACK FlutterWindow::FlutterViewSubclassProc(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
    UINT_PTR subclass_id, DWORD_PTR ref_data) noexcept {
  auto* self = reinterpret_cast<FlutterWindow*>(ref_data);
  HWND parent_hwnd = self != nullptr ? self->GetHandle() : ::GetParent(hwnd);

  switch (message) {
    case WM_MOUSEACTIVATE: {
      HWND capture = ::GetCapture();
      if (capture != nullptr && capture != hwnd && capture != parent_hwnd) {
        ::ReleaseCapture();
      }
      if (parent_hwnd != nullptr && ::IsWindow(parent_hwnd)) {
        ::EnableWindow(parent_hwnd, TRUE);
      }
      ::EnableWindow(hwnd, TRUE);
      LRESULT res = ::DefSubclassProc(hwnd, message, wparam, lparam);
      // Never allow an inactive-window activating click to be eaten.
      if (res == MA_ACTIVATEANDEAT || res == MA_NOACTIVATEANDEAT) {
        return MA_ACTIVATE;
      }
      return res == 0 ? MA_ACTIVATE : res;
    }
#ifdef WM_POINTERACTIVATE
    case WM_POINTERACTIVATE: {
      HWND capture = ::GetCapture();
      if (capture != nullptr && capture != hwnd && capture != parent_hwnd) {
        ::ReleaseCapture();
      }
      if (parent_hwnd != nullptr && ::IsWindow(parent_hwnd)) {
        ::EnableWindow(parent_hwnd, TRUE);
      }
      ::EnableWindow(hwnd, TRUE);
      if (parent_hwnd != nullptr && ::IsWindow(parent_hwnd) &&
          ::GetActiveWindow() != parent_hwnd) {
        ::SetActiveWindow(parent_hwnd);
      }
      if (::GetFocus() != hwnd) {
        ::SetFocus(hwnd);
      }
      ::DefSubclassProc(hwnd, message, wparam, lparam);
#ifdef PA_ACTIVATE
      return PA_ACTIVATE;
#else
      return MA_ACTIVATE;
#endif
    }
#endif
    case WM_LBUTTONDOWN:
#ifdef WM_POINTERDOWN
    case WM_POINTERDOWN:
#endif
    {
      if (parent_hwnd != nullptr && ::IsWindow(parent_hwnd) &&
          !::IsWindowEnabled(parent_hwnd)) {
        ::EnableWindow(parent_hwnd, TRUE);
      }
      if (!::IsWindowEnabled(hwnd)) {
        ::EnableWindow(hwnd, TRUE);
      }
      if (::GetFocus() != hwnd) {
        ::SetFocus(hwnd);
      }
      return ::DefSubclassProc(hwnd, message, wparam, lparam);
    }
    case WM_KILLFOCUS: {
      if (::GetCapture() == hwnd) {
        ::ReleaseCapture();
      }
      return ::DefSubclassProc(hwnd, message, wparam, lparam);
    }
    case WM_NCDESTROY:
      ::RemoveWindowSubclass(hwnd, FlutterViewSubclassProc, subclass_id);
      if (self != nullptr && self->subclassed_child_hwnd_ == hwnd) {
        self->subclassed_child_hwnd_ = nullptr;
      }
      return ::DefSubclassProc(hwnd, message, wparam, lparam);
  }

  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

void FlutterWindow::OnDestroy() {
  if (subclassed_child_hwnd_ != nullptr && ::IsWindow(subclassed_child_hwnd_)) {
    ::RemoveWindowSubclass(subclassed_child_hwnd_, FlutterViewSubclassProc,
                           kFlutterViewSubclassId);
    subclassed_child_hwnd_ = nullptr;
  }
  if (g_overlay_channel) {
    g_overlay_channel->SetMethodCallHandler(nullptr);
    g_overlay_channel = nullptr;
  }
#ifdef BODOCK_ENABLE_CEF
  if (BodockCefWasInitialized()) {
    g_cef_was_used.store(true);
  }
  // Idempotent teardown: releases the CEF plugin host and shuts down CEF if
  // initialized, without crashing if CEF was never used or already shut down.
  BodockCefShutdown();
#endif
  // Sub-windows or any process that created a native WebView2 (PR #180 pool)
  // must skip controller teardown so ~FlutterWindow() / ~WebviewWindowsPlugin()
  // -> ~WebviewBridge() -> UnregisterTexture cannot fault in flutter_windows.dll.
  // When embedded CEF handled the session without WebView2, allow normal clean
  // teardown after BodockCefShutdown().
  if (flutter_controller_) {
    if (g_native_webview_created.load() ||
        (is_sub_window_ && !g_cef_was_used.load())) {
      flutter_controller_.release();
      ::TerminateProcess(::GetCurrentProcess(), 0);
    } else {
      flutter_controller_ = nullptr;
    }
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Pre-handle activation/deactivation capture & enablement BEFORE delegating
  // to HandleTopLevelWindowProc so early returns never bypass cleanup.
  if (message == WM_MOUSEACTIVATE
#ifdef WM_POINTERACTIVATE
      || message == WM_POINTERACTIVATE
#endif
  ) {
    HWND child = GetChildContent();
    EnsureWindowInputReady(hwnd, child, is_sub_window_);
  } else if (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE) {
    HWND child = GetChildContent();
    EnsureWindowInputReady(hwnd, child, is_sub_window_);
  } else if (message == WM_ACTIVATEAPP && wparam == TRUE) {
    // Taskbar / Alt-Tab reactivation sends WM_ACTIVATEAPP(TRUE) without
    // WM_MOUSEACTIVATE; restore input readiness and child focus cleanly.
    HWND child = GetChildContent();
    EnsureWindowInputReady(hwnd, child, is_sub_window_);
    if (child != nullptr && ::IsWindow(child) &&
        (::GetActiveWindow() == hwnd || ::GetForegroundWindow() == hwnd)) {
      HWND focused = ::GetFocus();
      if (focused == nullptr || focused == hwnd) {
        ::SetFocus(child);
      }
    }
  } else if ((message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) ||
             (message == WM_ACTIVATEAPP && wparam == FALSE)) {
    // Synchronously release any stale capture on deactivation without posting
    // async WM_CANCELMODE that could race with fast Task View re-activation.
    if (::GetCapture() != nullptr) {
      ::ReleaseCapture();
    }
  } else if (message == WM_SETFOCUS) {
    HWND child = GetChildContent();
    EnsureWindowInputReady(hwnd, child, is_sub_window_);
    if (child != nullptr && ::IsWindow(child) && ::GetFocus() != child) {
      ::SetFocus(child);
    }
  }

#ifdef BODOCK_ENABLE_CEF
  if (message == WM_CLOSE || message == WM_QUERYENDSESSION) {
    if (BodockCefWasInitialized()) {
      g_cef_was_used.store(true);
      BodockCefShutdown();
    }
  }
#endif

  if ((message == WM_CLOSE || message == WM_QUERYENDSESSION) &&
      (g_native_webview_created.load() ||
       (is_sub_window_ && !g_cef_was_used.load()))) {
    // Any process with parked WebView2 instances (sub-window or Main Home)
    // must bypass ~WebviewWindowsPlugin() -> ~WebviewBridge() ->
    // UnregisterTexture (0xC0000005 -> 0xC000041D in flutter_windows.dll).
    if (hwnd != nullptr && ::IsWindow(hwnd)) {
      ::ShowWindow(hwnd, SW_HIDE);
    }
    if (flutter_controller_) {
      flutter_controller_.release();
    }
    ::TerminateProcess(::GetCurrentProcess(), 0);
    return message == WM_QUERYENDSESSION ? TRUE : 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      if (message == WM_MOUSEACTIVATE &&
          (*result == MA_ACTIVATEANDEAT || *result == MA_NOACTIVATEANDEAT)) {
        return MA_ACTIVATE;
      }
#ifdef WM_POINTERACTIVATE
      if (message == WM_POINTERACTIVATE) {
#ifdef PA_ACTIVATE
        return PA_ACTIVATE;
#else
        return MA_ACTIVATE;
#endif
      }
#endif
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
    case WM_MOUSEACTIVATE:
#ifdef WM_POINTERACTIVATE
    case WM_POINTERACTIVATE:
#endif
    {
      // Ensure inactive-window first click/touch activates and forwards the
      // input event to FLUTTERVIEW for both main and sub-windows (e.g. PenDock).
      HWND capture = ::GetCapture();
      HWND child = GetChildContent();
      if (capture != nullptr && capture != hwnd && capture != child) {
        ::ReleaseCapture();
      }
      ::EnableWindow(hwnd, TRUE);
      if (child != nullptr && ::IsWindow(child)) {
        ::EnableWindow(child, TRUE);
      }
#ifdef PA_ACTIVATE
      return (message == WM_POINTERACTIVATE) ? PA_ACTIVATE : MA_ACTIVATE;
#else
      return MA_ACTIVATE;
#endif
    }
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE) {
        HWND child = GetChildContent();
        EnsureWindowInputReady(hwnd, child, is_sub_window_);
        if (child != nullptr && ::IsWindow(child)) {
          HWND focused = ::GetFocus();
          if (focused == nullptr || focused == hwnd) {
            ::SetFocus(child);
          }
        }
      }
      // Delegate to Win32Window::MessageHandler -> DefWindowProc so OS
      // activation state and child FLUTTERVIEW focus stay intact.
      break;
    case WM_SIZE:
      if (is_sub_window_ && wparam == SIZE_RESTORED &&
          !is_clamping_work_area_ && !IsIconic(hwnd) && !IsZoomed(hwnd)) {
        is_clamping_work_area_ = true;
        ClampWindowToWorkArea(hwnd);
        is_clamping_work_area_ = false;
      }
      break;
    case WM_GETMINMAXINFO:
      if (is_sub_window_) {
        MINMAXINFO* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
        HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi = {sizeof(MONITORINFO)};
        if (GetMonitorInfo(monitor, &mi)) {
          UINT dpi = GetWindowDpiSafe(hwnd);
          double scale = dpi / 96.0;
          int work_w = mi.rcWork.right - mi.rcWork.left;
          int work_h = mi.rcWork.bottom - mi.rcWork.top;
          int min_w = MinInt(
              static_cast<int>(std::lround(kSubWindowMinLogicalWidth * scale)),
              work_w);
          int min_h = MinInt(
              static_cast<int>(std::lround(kSubWindowMinLogicalHeight * scale)),
              work_h);
          mmi->ptMaxPosition.x = mi.rcWork.left - mi.rcMonitor.left;
          mmi->ptMaxPosition.y = mi.rcWork.top - mi.rcMonitor.top;
          mmi->ptMaxSize.x = work_w;
          mmi->ptMaxSize.y = work_h;
          mmi->ptMinTrackSize.x = min_w;
          mmi->ptMinTrackSize.y = min_h;
          mmi->ptMaxTrackSize.x = work_w;
          mmi->ptMaxTrackSize.y = work_h;
          return 0;
        }
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
