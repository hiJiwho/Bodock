#ifndef BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
#define BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_

#include <flutter/flutter_engine.h>
#include <flutter_plugin_registrar.h>
#include <windows.h>

// Registers the embedded CEF (Chromium Embedded Framework) Windows WebView
// MethodChannel ("com.bodock/cef_webview") and TextureRegistrar bindings on
// |engine|. Replaces webview_windows / WebView2Loader.dll so Windows 10 LTSC
// 2021 classroom & teacher PCs with no WebView2 Runtime can run .web.BDM.
//
// CEF itself is initialized lazily on the first "create" method call so pure
// Flutter views and cold launcher startup incur zero Chromium process overhead.
// Calling this function multiple times for the same engine is idempotent.
void BodockCefWebviewPluginRegister(flutter::FlutterEngine* engine,
                                    HWND parent_hwnd = nullptr);

// Registrar-compatible wrapper matching the standard Flutter Windows plugin
// registration convention. When an engine has already been registered via
// BodockCefWebviewPluginRegister, this call is a safe no-op; otherwise it
// binds the plugin using the registrar's messenger/texture registrar if
// available.
void BodockCefWebViewPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

// Returns true if at least one CEF browser instance was initialized in this
// process.
bool BodockCefWasInitialized();

// Releases active CEF browsers and shuts down CEF if initialized.
// Safe to call even if CEF was never initialized or already shut down.
void BodockCefShutdown();

#endif  // BODOCK_WINDOWS_CEF_WEBVIEW_PLUGIN_H_
