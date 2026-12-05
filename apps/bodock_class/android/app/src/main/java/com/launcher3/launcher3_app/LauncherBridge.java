package com.launcher3.launcher3_app;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.net.Uri;
import android.provider.Settings;
import android.util.Base64;

import com.android.launcher3.util.LabelComparator;

import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Native Java bridge providing Launcher3-style app querying, AOSP LabelComparator
 * sorting, app launching, App Info, uninstall, Home settings, and URL handling
 * to the Flutter UI layer.
 */
public class LauncherBridge {
    private static final int ICON_SIZE_PX = 96;
    private static final String FIREFOX_PACKAGE = "org.mozilla.firefox";
    private final Context context;
    private final LabelComparator labelComparator = new LabelComparator();

    public LauncherBridge(Context context) {
        this.context = context;
    }

    /**
     * Queries all launchable system and user applications installed on the Android device,
     * sorted with AOSP Launcher3's verbatim {@link LabelComparator}.
     */
    public List<Map<String, Object>> getInstalledApps() {
        PackageManager pm = context.getPackageManager();
        Intent mainIntent = new Intent(Intent.ACTION_MAIN, null);
        mainIntent.addCategory(Intent.CATEGORY_LAUNCHER);

        List<ResolveInfo> resolveInfos = pm.queryIntentActivities(mainIntent, 0);
        String selfPackage = context.getPackageName();

        List<AppEntry> entries = new ArrayList<>();
        Set<String> seenPackages = new HashSet<>();

        for (ResolveInfo info : resolveInfos) {
            if (info.activityInfo == null) {
                continue;
            }
            String packageName = info.activityInfo.packageName;
            if (packageName == null || selfPackage.equals(packageName)) {
                continue;
            }
            if (!seenPackages.add(packageName)) {
                continue;
            }

            CharSequence rawLabel = info.loadLabel(pm);
            String title = rawLabel != null ? rawLabel.toString().trim() : packageName;
            if (title.isEmpty()) {
                title = packageName;
            }
            entries.add(new AppEntry(title, packageName, info));
        }

        entries.sort((a, b) -> {
            int cmp = labelComparator.compare(a.title, b.title);
            if (cmp != 0) {
                return cmp;
            }
            return a.packageName.compareTo(b.packageName);
        });

        List<Map<String, Object>> apps = new ArrayList<>(entries.size());
        for (AppEntry entry : entries) {
            Map<String, Object> appMap = new HashMap<>();
            appMap.put("title", entry.title);
            appMap.put("packageName", entry.packageName);
            appMap.put("iconBase64", encodeIconToBase64(entry.resolveInfo.loadIcon(pm)));
            apps.add(appMap);
        }

        return apps;
    }

    /**
     * Launches an installed application by its package name.
     */
    public boolean launchApp(String packageName) {
        if (packageName == null || packageName.isEmpty()) {
            return false;
        }
        try {
            PackageManager pm = context.getPackageManager();
            Intent launchIntent = pm.getLaunchIntentForPackage(packageName);
            if (launchIntent == null) {
                return false;
            }
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(launchIntent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    /**
     * Opens the Android system App Info settings page for the given package.
     */
    public boolean openAppInfo(String packageName) {
        if (packageName == null || packageName.isEmpty()) {
            return false;
        }
        try {
            Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
            intent.setData(Uri.fromParts("package", packageName, null));
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    /**
     * Requests Android system uninstall dialog for the given package.
     */
    public boolean uninstallApp(String packageName) {
        if (packageName == null || packageName.isEmpty()) {
            return false;
        }
        try {
            Intent intent = new Intent(Intent.ACTION_DELETE, Uri.parse("package:" + packageName));
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    /**
     * Opens Android Default Home App settings (Settings.ACTION_HOME_SETTINGS).
     */
    public boolean openHomeSettings() {
        try {
            Intent intent = new Intent(Settings.ACTION_HOME_SETTINGS);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    /**
     * Opens a website URL using the default Android browser/handler.
     */
    public boolean openUrl(String url) {
        if (url == null || url.isEmpty()) {
            return false;
        }
        try {
            Intent browserIntent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
            browserIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(browserIntent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    /**
     * Opens a Second-Layer URL in Firefox (org.mozilla.firefox) first,
     * falling back to the default Android browser if Firefox is not installed.
     */
    public boolean openSecondLayerUrl(String url) {
        if (url == null || url.isEmpty()) {
            return false;
        }
        Uri uri = Uri.parse(url);
        try {
            Intent firefoxIntent = new Intent(Intent.ACTION_VIEW, uri);
            firefoxIntent.setPackage(FIREFOX_PACKAGE);
            firefoxIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(firefoxIntent);
            return true;
        } catch (ActivityNotFoundException | SecurityException ignored) {
            // Fall back to default browser below.
        }
        try {
            Intent fallbackIntent = new Intent(Intent.ACTION_VIEW, uri);
            fallbackIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(fallbackIntent);
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    private String encodeIconToBase64(Drawable drawable) {
        if (drawable == null) {
            return "";
        }
        Bitmap bitmap = drawableToBitmap(drawable);
        ByteArrayOutputStream outputStream = new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, outputStream);
        byte[] bytes = outputStream.toByteArray();
        return Base64.encodeToString(bytes, Base64.NO_WRAP);
    }

    private Bitmap drawableToBitmap(Drawable drawable) {
        if (drawable instanceof BitmapDrawable) {
            BitmapDrawable bitmapDrawable = (BitmapDrawable) drawable;
            if (bitmapDrawable.getBitmap() != null) {
                return Bitmap.createScaledBitmap(
                    bitmapDrawable.getBitmap(),
                    ICON_SIZE_PX,
                    ICON_SIZE_PX,
                    true
                );
            }
        }
        Bitmap bitmap = Bitmap.createBitmap(ICON_SIZE_PX, ICON_SIZE_PX, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        drawable.setBounds(0, 0, canvas.getWidth(), canvas.getHeight());
        drawable.draw(canvas);
        return bitmap;
    }

    private static final class AppEntry {
        final String title;
        final String packageName;
        final ResolveInfo resolveInfo;

        AppEntry(String title, String packageName, ResolveInfo resolveInfo) {
            this.title = title;
            this.packageName = packageName;
            this.resolveInfo = resolveInfo;
        }
    }
}
