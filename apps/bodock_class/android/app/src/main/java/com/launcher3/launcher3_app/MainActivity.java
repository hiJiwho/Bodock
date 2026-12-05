package com.launcher3.launcher3_app;

import androidx.annotation.NonNull;

import com.launcher3.engine.LauncherEngine;

import java.util.List;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String BRIDGE_CHANNEL = "com.launcher3.flutter/bridge";
    private static final String ENGINE_CHANNEL = "com.launcher3.flutter/engine";

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        final LauncherBridge bridge = new LauncherBridge(getApplicationContext());
        final LauncherEngine launcherEngine = new LauncherEngine(getApplicationContext());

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
}
