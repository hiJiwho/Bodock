package com.launcher3.launcher3_app;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import androidx.core.content.FileProvider;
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
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Native Java bridge providing Launcher3-style app querying, AOSP LabelComparator
 * sorting, app launching, App Info, uninstall, Home settings, AppWidget listing,
 * wallpaper file copy, and URL handling to the Flutter UI layer.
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
     * Lists all installed Android AppWidget providers with flattened component name,
     * localized label, package name, and minimum dp dimensions.
     */
    public List<Map<String, Object>> listAndroidAppWidgets(AppWidgetManager appWidgetManager) {
        List<Map<String, Object>> widgets = new ArrayList<>();
        if (appWidgetManager == null) {
            return widgets;
        }
        PackageManager pm = context.getPackageManager();
        List<AppWidgetProviderInfo> providers = appWidgetManager.getInstalledProviders();
        if (providers == null) {
            return widgets;
        }

        List<WidgetEntry> entries = new ArrayList<>();
        for (AppWidgetProviderInfo info : providers) {
            if (info == null || info.provider == null) {
                continue;
            }
            String providerStr = info.provider.flattenToString();
            String packageName = info.provider.getPackageName();
            CharSequence rawLabel = info.loadLabel(pm);
            String label = rawLabel != null ? rawLabel.toString().trim() : "";
            if (label.isEmpty()) {
                label = info.provider.getShortClassName();
            }
            entries.add(new WidgetEntry(providerStr, label, packageName, info.minWidth, info.minHeight));
        }

        entries.sort((a, b) -> {
            int cmp = labelComparator.compare(a.label, b.label);
            if (cmp != 0) {
                return cmp;
            }
            return a.provider.compareTo(b.provider);
        });

        for (WidgetEntry entry : entries) {
            Map<String, Object> map = new HashMap<>();
            map.put("provider", entry.provider);
            map.put("label", entry.label);
            map.put("packageName", entry.packageName);
            map.put("minWidth", entry.minWidth);
            map.put("minHeight", entry.minHeight);
            widgets.add(map);
        }
        return widgets;
    }

    /**
     * Copies a chosen document URI content stream into a persistent app-private file
     * and returns its absolute path, or {@code null} on failure.
     */
    public String copyWallpaperUriToFile(Uri sourceUri, File targetFile) {
        if (sourceUri == null || targetFile == null) {
            return null;
        }
        File parent = targetFile.getParentFile();
        if (parent != null && !parent.exists()) {
            parent.mkdirs();
        }
        try (InputStream in = context.getContentResolver().openInputStream(sourceUri);
             FileOutputStream out = new FileOutputStream(targetFile, false)) {
            if (in == null) {
                return null;
            }
            byte[] buffer = new byte[16384];
            int read;
            while ((read = in.read(buffer)) != -1) {
                out.write(buffer, 0, read);
            }
            out.flush();
            return targetFile.getAbsolutePath();
        } catch (IOException | SecurityException e) {
            return null;
        }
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
    /**
     * Launches the Android package installer for a verified local APK inside
     * the app's cache directory using FileProvider. Returns true only when the
     * installer Activity starts successfully.
     */
    public boolean installApk(String filePath) {
        if (filePath == null || filePath.trim().isEmpty()) {
            return false;
        }
        try {
            File apkFile = new File(filePath).getCanonicalFile();
            if (!apkFile.isFile() || !apkFile.canRead()) {
                return false;
            }
            if (!apkFile.getName().toLowerCase(Locale.ROOT).endsWith(".apk")) {
                return false;
            }
            boolean withinCache = false;
            File cacheDir = context.getCacheDir();
            if (cacheDir != null) {
                String cachePrefix = cacheDir.getCanonicalPath() + File.separator;
                if (apkFile.getPath().startsWith(cachePrefix)) {
                    withinCache = true;
                }
            }
            File extCacheDir = context.getExternalCacheDir();
            if (!withinCache && extCacheDir != null) {
                String extPrefix = extCacheDir.getCanonicalPath() + File.separator;
                if (apkFile.getPath().startsWith(extPrefix)) {
                    withinCache = true;
                }
            }
            if (!withinCache) {
                return false;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && !context.getPackageManager().canRequestPackageInstalls()) {
                Intent settingsIntent = new Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + context.getPackageName())
                );
                settingsIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                context.startActivity(settingsIntent);
                return false;
            }
            Uri apkUri = FileProvider.getUriForFile(
                context,
                context.getPackageName() + ".bodock.fileprovider",
                apkFile
            );
            Intent installIntent = new Intent(Intent.ACTION_VIEW);
            installIntent.setDataAndType(apkUri, "application/vnd.android.package-archive");
            installIntent.addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION
            );
            context.startActivity(installIntent);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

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

    private static final class WidgetEntry {
        final String provider;
        final String label;
        final String packageName;
        final int minWidth;
        final int minHeight;

        WidgetEntry(
            String provider,
            String label,
            String packageName,
            int minWidth,
            int minHeight
        ) {
            this.provider = provider;
            this.label = label;
            this.packageName = packageName;
            this.minWidth = minWidth;
            this.minHeight = minHeight;
        }
    }
}
