package com.android.launcher3.model.data;

import com.android.launcher3.LauncherSettings.Favorites;

/**
 * Headless AOSP ItemInfo preserving core Launcher3 model fields while adding
 * cross-platform metadata (web URL, package name, icon Base64, color, badgeCount).
 */
public class ItemInfo {
    public static final int NO_ID = -1;

    public int id = NO_ID;
    public int itemType = Favorites.ITEM_TYPE_DEEP_SHORTCUT;
    public int container = NO_ID;
    public int screenId = 0;
    public int cellX = -1;
    public int cellY = -1;
    public int spanX = 1;
    public int spanY = 1;
    public int minSpanX = 1;
    public int minSpanY = 1;
    public int rank = 0;
    public CharSequence title;

    // Cross-platform launcher metadata
    public String packageName;
    public String url;
    public String iconBase64;
    public int colorValue = 0xFF4285F4;

    // Notification badge slot (ready for NotificationListenerService)
    public int badgeCount = 0;

    public ItemInfo() {
    }

    public ItemInfo(ItemInfo info) {
        copyFrom(info);
    }

    public void copyFrom(ItemInfo info) {
        id = info.id;
        itemType = info.itemType;
        container = info.container;
        screenId = info.screenId;
        cellX = info.cellX;
        cellY = info.cellY;
        spanX = info.spanX;
        spanY = info.spanY;
        minSpanX = info.minSpanX;
        minSpanY = info.minSpanY;
        rank = info.rank;
        title = info.title;
        packageName = info.packageName;
        url = info.url;
        iconBase64 = info.iconBase64;
        colorValue = info.colorValue;
        badgeCount = info.badgeCount;
    }

    public boolean isInHotseat() {
        return container == Favorites.CONTAINER_HOTSEAT
                || container == Favorites.CONTAINER_HOTSEAT_PREDICTION;
    }

    @Override
    public String toString() {
        return "ItemInfo(id=" + id
                + ", type=" + Favorites.itemTypeToString(itemType)
                + ", container=" + container
                + ", screen=" + screenId
                + ", cell=(" + cellX + "," + cellY + ")"
                + ", span=(" + spanX + "," + spanY + ")"
                + ", rank=" + rank
                + ", title=" + title + ")";
    }
}
