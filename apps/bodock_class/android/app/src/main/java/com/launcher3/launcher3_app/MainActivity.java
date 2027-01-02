package com.launcher3.launcher3_app;

import android.app.Activity;
import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import com.launcher3.engine.LauncherEngine;

import java.io.File;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String BRIDGE_CHANNEL = "com.launcher3.flutter/bridge";
    private static final String ENGINE_CHANNEL = "com.launcher3.flutter/engine";
    private static final int APPWIDGET_HOST_ID = 1024;
    private static final int REQUEST_BIND_APPWIDGET = 2001;
    private static final int REQUEST_PICK_WALLPAPER = 2002;
    private static final String CUSTOM_WALLPAPER_FILENAME = "bodock_custom_wallpaper.jpg";

    private AppWidgetManager appWidgetManager;
    private AppWidgetHost appWidgetHost;
    private LauncherBridge bridge;

    @Nullable
    private MethodChannel.Result pendingBindWidgetResult;
    private int pendingBindWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;

    @Nullable
    private MethodChannel.Result pendingWallpaperResult;

    private void ensureWidgetHost() {
        if (appWidgetManager == null) {
            appWidgetManager = AppWidgetManager.getInstance(this);
        }
        if (appWidgetHost == null) {
            appWidgetHost = new AppWidgetHost(this, APPWIDGET_HOST_ID);
        }
        if (bridge == null) {
            bridge = new LauncherBridge(getApplicationContext());
        }
    }

    @Override
    protected void onStart() {
        super.onStart();
        ensureWidgetHost();
        try {
            appWidgetHost.startListening();
        } catch (Exception ignored) {
            // Avoid crash if system widget service is unavailable.
        }
    }

    @Override
    protected void onStop() {
        super.onStop();
        if (appWidgetHost != null) {
            try {
                appWidgetHost.stopListening();
            } catch (Exception ignored) {
                // Ignore if stopListening is called while not started.
            }
        }
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        ensureWidgetHost();
        final LauncherEngine launcherEngine = new LauncherEngine(getApplicationContext());

        flutterEngine
            .getPlatformViewsController()
            .getRegistry()
            .registerViewFactory(
                AndroidAppWidgetViewFactory.VIEW_TYPE,
                new AndroidAppWidgetViewFactory(appWidgetManager, appWidgetHost)
            );

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), BRIDGE_CHANNEL)
            .setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "getInstalledApps":
                        List<Map<String, Object>> apps = bridge.getInstalledApps();
                        result.success(apps);
                        break;
                    case "launchApp": {
                        String packageName = call.argument("packageName");
                        result.success(bridge.launchApp(packageName));
                        break;
                    }
                    case "openAppInfo": {
                        String packageName = call.argument("packageName");
                        result.success(bridge.openAppInfo(packageName));
                        break;
                    }
                    case "uninstallApp": {
                        String packageName = call.argument("packageName");
                        result.success(bridge.uninstallApp(packageName));
                        break;
                    }
                    case "openHomeSettings": {
                        result.success(bridge.openHomeSettings());
                        break;
                    }
                    case "installApk": {
                        String filePath = call.argument("filePath");
                        result.success(bridge.installApk(filePath));
                        break;
                    }
                    case "openUrl": {
                        String url = call.argument("url");
                        result.success(bridge.openUrl(url));
                        break;
                    }
                    case "openSecondLayerUrl": {
                        String url = call.argument("url");
                        result.success(bridge.openSecondLayerUrl(url));
                        break;
                    }
                    case "listAndroidAppWidgets": {
                        result.success(bridge.listAndroidAppWidgets(appWidgetManager));
                        break;
                    }
                    case "allocateAndBindAppWidget": {
                        String provider = call.argument("provider");
                        handleAllocateAndBindAppWidget(provider, result);
                        break;
                    }
                    case "deleteAppWidget": {
                        Number rawId = call.argument("appWidgetId");
                        if (rawId != null && rawId.intValue() > 0) {
                            appWidgetHost.deleteAppWidgetId(rawId.intValue());
                            result.success(true);
                        } else {
                            result.success(false);
                        }
                        break;
                    }
                    case "pickWallpaperImage": {
                        handlePickWallpaperImage(result);
                        break;
                    }
                    default:
                        result.notImplemented();
                        break;
                }
            });

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), ENGINE_CHANNEL)
            .setMethodCallHandler((call, result) -> {
                if ("callEngine".equals(call.method)) {
                    String requestJson = call.argument("request");
                    String responseJson = launcherEngine.handleJsonRpc(requestJson);
                    result.success(responseJson);
                } else {
                    result.notImplemented();
                }
            });
    }

    private void handleAllocateAndBindAppWidget(
        @Nullable String provider,
        @NonNull MethodChannel.Result result
    ) {
        if (provider == null || provider.trim().isEmpty()) {
            result.success(null);
            return;
        }
        ComponentName componentName = ComponentName.unflattenFromString(provider.trim());
        if (componentName == null) {
            result.success(null);
            return;
        }

        int appWidgetId = appWidgetHost.allocateAppWidgetId();
        boolean bound = false;
        try {
            bound = appWidgetManager.bindAppWidgetIdIfAllowed(appWidgetId, componentName);
        } catch (Exception ignored) {
            bound = false;
        }
        if (bound) {
            result.success(appWidgetId);
            return;
        }

        if (pendingBindWidgetResult != null) {
            if (pendingBindWidgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                appWidgetHost.deleteAppWidgetId(pendingBindWidgetId);
            }
            pendingBindWidgetResult.success(null);
            pendingBindWidgetResult = null;
            pendingBindWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
        }

        pendingBindWidgetResult = result;
        pendingBindWidgetId = appWidgetId;

        Intent bindIntent = new Intent(AppWidgetManager.ACTION_APPWIDGET_BIND);
        bindIntent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId);
        bindIntent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_PROVIDER, componentName);
        try {
            startActivityForResult(bindIntent, REQUEST_BIND_APPWIDGET);
        } catch (ActivityNotFoundException | SecurityException e) {
            pendingBindWidgetResult = null;
            pendingBindWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
            appWidgetHost.deleteAppWidgetId(appWidgetId);
            result.success(null);
        }
    }

    private void handlePickWallpaperImage(@NonNull MethodChannel.Result result) {
        if (pendingWallpaperResult != null) {
            pendingWallpaperResult.success(null);
            pendingWallpaperResult = null;
        }
        pendingWallpaperResult = result;

        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("image/*");
        try {
            startActivityForResult(intent, REQUEST_PICK_WALLPAPER);
        } catch (ActivityNotFoundException | SecurityException e) {
            pendingWallpaperResult = null;
            result.success(null);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, @Nullable Intent data) {
        super.onActivityResult(requestCode, resultCode, data);

        if (requestCode == REQUEST_BIND_APPWIDGET) {
            MethodChannel.Result res = pendingBindWidgetResult;
            int widgetId = pendingBindWidgetId;
            pendingBindWidgetResult = null;
            pendingBindWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;

            if (res != null) {
                if (resultCode == Activity.RESULT_OK
                    && widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                    res.success(widgetId);
                } else {
                    if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID && appWidgetHost != null) {
                        appWidgetHost.deleteAppWidgetId(widgetId);
                    }
                    res.success(null);
                }
            }
            return;
        }

        if (requestCode == REQUEST_PICK_WALLPAPER) {
            MethodChannel.Result res = pendingWallpaperResult;
            pendingWallpaperResult = null;

            if (res != null) {
                if (resultCode == Activity.RESULT_OK && data != null && data.getData() != null) {
                    Uri uri = data.getData();
                    File target = new File(getFilesDir(), CUSTOM_WALLPAPER_FILENAME);
                    String savedPath = bridge.copyWallpaperUriToFile(uri, target);
                    res.success(savedPath);
                } else {
                    res.success(null);
                }
            }
        }
    }
}
