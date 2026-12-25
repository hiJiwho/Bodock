#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

std::wstring Utf8ToWideMain(const std::string& utf8) {
  if (utf8.empty() || utf8.size() > 65536) return std::wstring();
  int needed = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()),
      nullptr, 0);
  if (needed <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  int written = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), static_cast<int>(utf8.size()),
      &wide[0], needed);
  if (written <= 0) return std::wstring();
  wide.resize(static_cast<size_t>(written));
  return wide;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  bool is_sub_window = false;
  std::wstring window_title = L"Bo-dock";
  for (size_t i = 0; i < command_line_arguments.size(); ++i) {
    const std::string& arg = command_line_arguments[i];
    if (arg.rfind("--module=", 0) == 0 && arg.size() > 9) {
      is_sub_window = true;
    } else if (arg == "--module" && i + 1 < command_line_arguments.size() &&
               !command_line_arguments[i + 1].empty()) {
      is_sub_window = true;
    } else if (arg.rfind("--title=", 0) == 0 && arg.size() > 8) {
      std::wstring parsed = Utf8ToWideMain(arg.substr(8));
      if (!parsed.empty()) {
        window_title = parsed;
      }
    } else if (arg == "--title" && i + 1 < command_line_arguments.size()) {
      std::wstring parsed = Utf8ToWideMain(command_line_arguments[i + 1]);
      if (!parsed.empty()) {
        window_title = parsed;
      }
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, is_sub_window);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size =
      is_sub_window ? Win32Window::Size(1120, 740) : Win32Window::Size(1280, 720);
  if (!window.Create(window_title, origin, size, is_sub_window)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
