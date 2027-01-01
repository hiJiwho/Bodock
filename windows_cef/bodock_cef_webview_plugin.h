#ifndef BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
#define BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

#include <string>

// Registers the embedded CEF (Chromium Embedded Framework) Windows WebView
// MethodChannel ("com.bodock/cef_webview") and TextureRegistrar bindings on
// |engine|. Replaces webview_windows / WebView2Loader.dll so Windows 10 LTSC
// 2021 classroom & teacher PCs with no WebView2 Runtime can run .web.BDM.
//
// CEF itself is initialized lazily on the first "create" method call so pure
// Flutter views and cold launcher startup incur zero Chromium process overhead.
void BodockCefWebviewPluginRegister(flutter::FlutterEngine* engine,
                                    HWND parent_hwnd = nullptr);

// Unregisters a previously registered |engine| host and closes its views.
void BodockCefWebviewPluginUnregister(flutter::FlutterEngine* engine);

// Returns true if at least one CEF browser instance was initialized in this
// process.
bool BodockCefWasInitialized();

// Returns the last CEF initialization diagnostic error message (empty on
// success or before initialization is attempted).
std::string BodockCefLastInitError();

// Releases active CEF browsers, waits for OnBeforeClose completion (bounded),
// cleans up the per-PID cache directory, and shuts down CEF if initialized.
void BodockCefShutdown();

#endif  // BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
