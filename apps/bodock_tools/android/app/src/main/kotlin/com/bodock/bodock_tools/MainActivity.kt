package com.bodock.bodock_tools

import android.content.Intent
import android.net.Uri
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.bodock.tools/shortcut"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialModuleId" -> {
                        val data = intent?.data
                        if (data != null && data.scheme == "bodocktools" && data.host == "module") {
                            result.success(data.lastPathSegment)
                        } else {
                            result.success(null)
                        }
                    }
                    "pinModuleShortcut" -> {
                        val moduleId = call.argument<String>("moduleId")
                        val label = call.argument<String>("label") ?: moduleId
                        if (moduleId.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        if (ShortcutManagerCompat.isRequestPinShortcutSupported(this)) {
                            val launchIntent = Intent(Intent.ACTION_VIEW, Uri.parse("bodocktools://module/$moduleId"))
                                .setPackage(packageName)
                            val shortcut = ShortcutInfoCompat.Builder(this, "bodock_mod_$moduleId")
                                .setShortLabel(label ?: moduleId)
                                .setLongLabel("Bo-dock · ${label ?: moduleId}")
                                .setIcon(IconCompat.createWithResource(this, R.mipmap.ic_launcher))
                                .setIntent(launchIntent)
                                .build()
                            val ok = ShortcutManagerCompat.requestPinShortcut(this, shortcut, null)
                            result.success(ok)
                        } else {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
