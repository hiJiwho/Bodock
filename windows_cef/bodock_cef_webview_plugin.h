#ifndef BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
#define BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

// Registers the embedded CEF (Chromium Embedded Framework) Windows WebView
// MethodChannel ("com.bodock/cef_webview") and TextureRegistrar bindings on
// |engine|. Replaces webview_windows / WebView2Loader.dll so Windows 10 LTSC
// 2021 classroom & teacher PCs with no WebView2 Runtime can run .web.BDM.
//
// CEF itself is initialized lazily on the first "create" method call so pure
// Flutter views and cold launcher startup incur zero Chromium process overhead.
void BodockCefWebviewPluginRegister(flutter::FlutterEngine* engine,
                                    HWND parent_hwnd = nullptr);

// Returns true if at least one CEF browser instance was initialized in this
// process.
bool BodockCefWasInitialized();

// Releases active CEF browsers and shuts down CEF if initialized.
void BodockCefShutdown();

#endif  // BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
