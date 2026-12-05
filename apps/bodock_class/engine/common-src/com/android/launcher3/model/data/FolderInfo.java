package com.android.launcher3.model.data;

import com.android.launcher3.LauncherSettings.Favorites;

import java.util.ArrayList;

/**
 * Headless AOSP FolderInfo representing a folder item on the workspace or hotseat.
 */
public class FolderInfo extends ItemInfo {
    private final ArrayList<ItemInfo> contents = new ArrayList<>();

    public FolderInfo() {
        itemType = Favorites.ITEM_TYPE_FOLDER;
        spanX = 1;
        spanY = 1;
        minSpanX = 1;
        minSpanY = 1;
    }

    public ArrayList<ItemInfo> getContents() {
        return contents;
    }

    public void add(ItemInfo item) {
        item.container = id;
        item.rank = contents.size();
        contents.add(item);
    }

    public boolean remove(ItemInfo item) {
        return contents.remove(item);
    }
}
