#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // When |is_sub_window| is true, keeps standard OS window chrome (title bar,
  // taskbar, Alt+Tab, Snap, resizable frame) instead of wallpaper takeover.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool is_sub_window = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // True when launched with `--module=<id>` as an independent module OS window.
  bool is_sub_window_ = false;

  // Re-entrancy guard while clamping a restored sub-window to the work area.
  bool is_clamping_work_area_ = false;

  // Subclass proc installed on the child FLUTTERVIEW HWND so inactive-window
  // first clicks/touches never get eaten by MA_ACTIVATEANDEAT.
  static LRESULT CALLBACK FlutterViewSubclassProc(HWND hwnd, UINT message,
                                                  WPARAM wparam, LPARAM lparam,
                                                  UINT_PTR subclass_id,
                                                  DWORD_PTR ref_data) noexcept;

  // Child FLUTTERVIEW HWND currently subclassed (cleaned up in OnDestroy).
  HWND subclassed_child_hwnd_ = nullptr;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
