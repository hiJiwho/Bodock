package com.launcher3.engine;

import android.content.Context;
import android.view.View;

import com.android.launcher3.CellLayout;
import com.android.launcher3.DeviceProfile;
import com.android.launcher3.LauncherSettings.Favorites;
import com.android.launcher3.celllayout.CellPosMapper;
import com.android.launcher3.celllayout.CellPosMapper.CellPos;
import com.android.launcher3.celllayout.ItemConfiguration;
import com.android.launcher3.folder.FolderGridOrganizer;
import com.android.launcher3.model.data.FolderInfo;
import com.android.launcher3.model.data.ItemInfo;
import com.android.launcher3.util.CellAndSpan;
import com.android.launcher3.util.IntArray;
import com.android.launcher3.util.LabelComparator;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Facade exposing AOSP Launcher3's authentic Java/Kotlin engine
 * (GridOccupancy, ReorderAlgorithm, ViewCluster, FolderGridOrganizer,
 * CellPosMapper, IntArray, LabelComparator) to Flutter via JSON-RPC.
 */
public class LauncherEngine {
    private final Context mContext;
    private DeviceProfile mDeviceProfile;
    private CellPosMapper mCellPosMapper;
    private final IntArray mScreenOrder = new IntArray();
    private final Map<Integer, CellLayout> mScreens = new LinkedHashMap<>();
    private final Map<Integer, ItemInfo> mItemsById = new LinkedHashMap<>();
    private final List<ItemInfo> mHotseatItems = new ArrayList<>();
    private final LabelComparator mLabelComparator = new LabelComparator();

    private int mCellWidth = 64;
    private int mCellHeight = 64;
    private int mBorderSpaceX = 8;
    private int mBorderSpaceY = 8;
    private int mNextItemId = 1;
    private int mNextScreenId = 0;

    public LauncherEngine(Context context) {
        mContext = context;
        initGrid(15, 9, 64, 64, 6);
        seedDefaultWorkspace();
    }

    public synchronized void initGrid(
            int countX, int countY, int cellWidth, int cellHeight, int hotseatCount) {
        initGrid(countX, countY, cellWidth, cellHeight, hotseatCount, false);
    }

    public synchronized void initGrid(
            int countX,
            int countY,
            int cellWidth,
            int cellHeight,
            int hotseatCount,
            boolean hasVerticalHotseat) {
        int safeX = Math.max(2, countX);
        int safeY = Math.max(2, countY);
        int safeHotseat = Math.max(2, hotseatCount);
        boolean isCompactTablet6x5 = (safeX == 6 && safeY == 5);
        int folderCols = isCompactTablet6x5 ? 3 : 4;
        int folderRows = isCompactTablet6x5 ? 3 : ((safeX >= 5 || safeY >= 9) ? 4 : 3);
        mCellWidth = Math.max(24, cellWidth);
        mCellHeight = Math.max(24, cellHeight);
        mDeviceProfile = new DeviceProfile(
                safeX, safeY, folderCols, folderRows, safeHotseat, hasVerticalHotseat);
        mCellPosMapper = new CellPosMapper(hasVerticalHotseat, mDeviceProfile.numShownHotseatIcons);

        if (mScreenOrder.isEmpty()) {
            int firstScreen = mNextScreenId++;
            mScreenOrder.add(firstScreen);
            mScreens.put(firstScreen, createCellLayout(safeX, safeY));
        } else {
            // Rebuild screens preserving existing items; place pinned Smartspace first at (0, 0).
            List<ItemInfo> pinnedItems = new ArrayList<>();
            List<ItemInfo> desktopItems = new ArrayList<>();
            for (ItemInfo item : mItemsById.values()) {
                if (item.container == Favorites.CONTAINER_DESKTOP) {
                    if (isPinnedSmartspace(item)) {
                        pinnedItems.add(item);
                    } else {
                        desktopItems.add(item);
                    }
                }
            }
            mScreens.clear();
            for (int i = 0; i < mScreenOrder.size(); i++) {
                mScreens.put(mScreenOrder.get(i), createCellLayout(safeX, safeY));
            }
            for (ItemInfo pinned : pinnedItems) {
                CellLayout layout = mScreens.get(pinned.screenId);
                if (layout == null) {
                    pinned.screenId = mScreenOrder.get(0);
                    layout = mScreens.get(pinned.screenId);
                }
                pinned.cellX = 0;
                pinned.cellY = 0;
                pinned.spanX = safeX;
                pinned.spanY = safeY >= 9 ? 2 : 1;
                layout.addChild(pinned);
            }
            desktopItems.sort((a, b) -> Integer.compare(b.spanX * b.spanY, a.spanX * a.spanY));
            for (ItemInfo item : desktopItems) {
                CellLayout layout = mScreens.get(item.screenId);
                if (layout == null) {
                    item.screenId = mScreenOrder.get(0);
                    layout = mScreens.get(item.screenId);
                }
                item.spanX = Math.min(item.spanX, safeX);
                item.spanY = Math.min(item.spanY, safeY);
                if (!layout.getOccupied().isRegionVacant(
                        item.cellX, item.cellY, item.spanX, item.spanY)) {
                    int[] vacant = new int[2];
                    if (layout.findCellForSpan(vacant, item.spanX, item.spanY)) {
                        item.cellX = vacant[0];
                        item.cellY = vacant[1];
                    } else {
                        int extraScreen = addScreenInternal();
                        layout = mScreens.get(extraScreen);
                        item.screenId = extraScreen;
                        item.cellX = 0;
                        item.cellY = 0;
                    }
                }
                if (item instanceof FolderInfo) {
                    organizeFolder((FolderInfo) item);
                }
                layout.addChild(item);
            }
            syncHotseatCount(safeHotseat);
        }
    }

    private CellLayout createCellLayout(int countX, int countY) {
        return new CellLayout(
                mContext, countX, countY, mCellWidth, mCellHeight, mBorderSpaceX, mBorderSpaceY);
    }

    /**
     * Seeds a realistic Android AOSP 4x5 default workspace & hotseat matching
     * res/xml/default_workspace_4x4.xml conventions.
     */
    private void seedDefaultWorkspace() {
        // Row 0: Bo-dock Big Clock widget (4x2) — zero fake dummy apps
        ItemInfo bigClock = new ItemInfo();
        bigClock.title = "Bo-dock 큰 시계";
        bigClock.itemType = Favorites.ITEM_TYPE_CUSTOM_APPWIDGET;
        bigClock.packageName = "widget.bodock_big_clock";
        bigClock.url = "widget://bodock_big_clock";
        bigClock.colorValue = 0xFF00C2A8;
        bigClock.spanX = 6;
        bigClock.spanY = 3;
        bigClock.minSpanX = 2;
        bigClock.minSpanY = 1;
        addDesktopItem(bigClock, 0, 0, 0);

        // Hotseat dock: Bo-dock Store
        addHotseatApp("Bo-dock 스토어", "bodock.module.sys-store", "bodock://sys-store", 0xFF00C2A8, 0);
    }

    private ItemInfo makeApp(String title, String packageName, String url, int colorValue) {
        ItemInfo info = new ItemInfo();
        info.title = title;
        info.packageName = packageName;
        info.url = url;
        info.itemType = Favorites.ITEM_TYPE_APPLICATION;
        info.colorValue = colorValue;
        info.spanX = 1;
        info.spanY = 1;
        return info;
    }

    private void addApp(
            String title,
            String packageName,
            String url,
            int colorValue,
            int screenId,
            int cellX,
            int cellY) {
        addDesktopItem(makeApp(title, packageName, url, colorValue), screenId, cellX, cellY);
    }

    private void addHotseatApp(
            String title, String packageName, String url, int colorValue, int slotX) {
        ItemInfo item = makeApp(title, packageName, url, colorValue);
        item.id = mNextItemId++;
        item.container = Favorites.CONTAINER_HOTSEAT;
        CellPos mapped = mCellPosMapper.mapPresenterToModel(
                slotX, 0, slotX, Favorites.CONTAINER_HOTSEAT);
        item.cellX = mapped.cellX;
        item.cellY = mapped.cellY;
        item.screenId = mapped.screenId;
        item.rank = mapped.screenId;
        mHotseatItems.add(item);
        mItemsById.put(item.id, item);
    }

    /**
     * Synchronizes Hotseat count with grid profile (AOSP 4x4/4x5 = 4 icons,
     * 5x5 = 5 icons inserting Maps, 6x5 = 6 icons inserting Gmail + Maps)
     * and maps each slot via verbatim AOSP CellPosMapper(hasVerticalHotseat, numHotseat).
     */
    private void syncHotseatCount(int targetHotseatCount) {
        // Preserve all user hotseat items non-destructively across 15x9 <-> 9x15 rotations.
        int numHotseat = mHotseatItems.size();
        boolean vertical = mDeviceProfile.isVerticalBarLayout();
        mCellPosMapper = new CellPosMapper(vertical, numHotseat);
        for (int rank = 0; rank < numHotseat; rank++) {
            ItemInfo item = mHotseatItems.get(rank);
            int presenterX = vertical ? 0 : rank;
            int presenterY = vertical ? (numHotseat - rank - 1) : 0;
            CellPos mapped = mCellPosMapper.mapPresenterToModel(
                    presenterX, presenterY, rank, Favorites.CONTAINER_HOTSEAT);
            item.cellX = mapped.cellX;
            item.cellY = mapped.cellY;
            item.screenId = mapped.screenId;
            item.rank = mapped.screenId;
        }
    }

    private void ensureHotseatApp(
            String title, String packageName, String url, int colorValue, int preferredIndex) {
        for (ItemInfo item : mHotseatItems) {
            if (packageName.equals(item.packageName)) {
                return;
            }
        }
        ItemInfo added = makeApp(title, packageName, url, colorValue);
        added.id = mNextItemId++;
        added.container = Favorites.CONTAINER_HOTSEAT;
        int insertAt = Math.min(preferredIndex, mHotseatItems.size());
        mHotseatItems.add(insertAt, added);
        mItemsById.put(added.id, added);
    }

    private void removeHotseatAppByPackage(String packageName) {
        for (int i = 0; i < mHotseatItems.size(); i++) {
            ItemInfo item = mHotseatItems.get(i);
            if (packageName.equals(item.packageName)) {
                mHotseatItems.remove(i);
                mItemsById.remove(item.id);
                return;
            }
        }
    }

    private static boolean isPinnedSmartspace(ItemInfo item) {
        if (item == null) {
            return false;
        }
        return "widget://clock_weather".equals(item.url)
                || "widget.clock_weather".equals(item.packageName);
    }

    public synchronized ItemInfo addDesktopItem(
            ItemInfo item, int preferredScreenId, int preferredCellX, int preferredCellY) {
        if (item.id == ItemInfo.NO_ID) {
            item.id = mNextItemId++;
        }
        item.container = Favorites.CONTAINER_DESKTOP;
        item.spanX = Math.max(1, Math.min(item.spanX, mDeviceProfile.numColumns));
        item.spanY = Math.max(1, Math.min(item.spanY, mDeviceProfile.numRows));
        item.minSpanX = Math.max(1, Math.min(item.minSpanX, item.spanX));
        item.minSpanY = Math.max(1, Math.min(item.minSpanY, item.spanY));

        int targetScreenId = mScreens.containsKey(preferredScreenId)
                ? preferredScreenId
                : mScreenOrder.get(0);
        CellLayout layout = mScreens.get(targetScreenId);

        if (preferredCellX >= 0 && preferredCellY >= 0) {
            int clampedX = Math.max(0, Math.min(preferredCellX, mDeviceProfile.numColumns - item.spanX));
            int clampedY = Math.max(0, Math.min(preferredCellY, mDeviceProfile.numRows - item.spanY));
            if (layout.getOccupied().isRegionVacant(clampedX, clampedY, item.spanX, item.spanY)) {
                item.screenId = targetScreenId;
                item.cellX = clampedX;
                item.cellY = clampedY;
                layout.addChild(item);
                mItemsById.put(item.id, item);
                return item;
            }
            // Cell is occupied: attempt AOSP ReorderAlgorithm to push occupying items aside.
            int[] center = new int[2];
            layout.regionToCenterPoint(clampedX, clampedY, item.spanX, item.spanY, center);
            ItemConfiguration solution = layout.calculateReorder(
                    center[0], center[1], item.minSpanX, item.minSpanY, item.spanX, item.spanY, null);
            if (solution != null && solution.isSolution) {
                item.screenId = targetScreenId;
                item.cellX = solution.cellX;
                item.cellY = solution.cellY;
                item.spanX = solution.spanX;
                item.spanY = solution.spanY;
                View addedView = layout.addChild(item);
                layout.applySolution(solution, addedView);
                mItemsById.put(item.id, item);
                return item;
            }
        }

        // Try vacant cell on preferred screen first, then remaining screens, else allocate new screen.
        int[] vacant = new int[2];
        if (layout.findCellForSpan(vacant, item.spanX, item.spanY)) {
            item.screenId = targetScreenId;
            item.cellX = vacant[0];
            item.cellY = vacant[1];
            layout.addChild(item);
            mItemsById.put(item.id, item);
            return item;
        }

        for (int i = 0; i < mScreenOrder.size(); i++) {
            int sid = mScreenOrder.get(i);
            CellLayout candidate = mScreens.get(sid);
            if (candidate.findCellForSpan(vacant, item.spanX, item.spanY)) {
                item.screenId = sid;
                item.cellX = vacant[0];
                item.cellY = vacant[1];
                candidate.addChild(item);
                mItemsById.put(item.id, item);
                return item;
            }
        }

        int newScreenId = addScreenInternal();
        CellLayout newLayout = mScreens.get(newScreenId);
        item.screenId = newScreenId;
        item.cellX = 0;
        item.cellY = 0;
        newLayout.addChild(item);
        mItemsById.put(item.id, item);
        return item;
    }

    private int addScreenInternal() {
        int screenId = mNextScreenId++;
        mScreenOrder.add(screenId);
        mScreens.put(screenId, createCellLayout(mDeviceProfile.numColumns, mDeviceProfile.numRows));
        return screenId;
    }

    public synchronized boolean removeItem(int itemId) {
        ItemInfo item = mItemsById.remove(itemId);
        if (item == null) {
            return false;
        }
        if (item.container == Favorites.CONTAINER_DESKTOP) {
            CellLayout layout = mScreens.get(item.screenId);
            if (layout != null) {
                layout.removeChildByItemId(itemId);
            }
            if (item instanceof FolderInfo) {
                for (ItemInfo child : ((FolderInfo) item).getContents()) {
                    mItemsById.remove(child.id);
                }
            }
            return true;
        }
        if (item.container == Favorites.CONTAINER_HOTSEAT) {
            return mHotseatItems.remove(item);
        }
        ItemInfo parent = mItemsById.get(item.container);
        if (parent instanceof FolderInfo) {
            FolderInfo folder = (FolderInfo) parent;
            boolean removed = folder.remove(item);
            organizeFolder(folder);
            return removed;
        }
        return false;
    }

    public synchronized Map<String, Object> previewReorder(
            int itemId, int targetScreenId, int pixelX, int pixelY) {
        ItemInfo item = mItemsById.get(itemId);
        CellLayout targetLayout = mScreens.get(targetScreenId);
        if (item == null || targetLayout == null) {
            return errorResponse("Invalid itemId or targetScreenId");
        }
        if (isPinnedSmartspace(item)) {
            Map<String, Object> blocked = new LinkedHashMap<>();
            blocked.put("ok", true);
            blocked.put("isSolution", false);
            return blocked;
        }

        View dragView = (item.screenId == targetScreenId) ? targetLayout.getViewByItemId(itemId) : null;
        ItemConfiguration solution = targetLayout.calculateReorder(
                pixelX, pixelY, item.minSpanX, item.minSpanY, item.spanX, item.spanY, dragView);

        Map<String, Object> response = new LinkedHashMap<>();
        if (solution == null || !solution.isSolution) {
            response.put("ok", true);
            response.put("isSolution", false);
            return response;
        }

        response.put("ok", true);
        response.put("isSolution", true);
        response.put("targetCellX", solution.cellX);
        response.put("targetCellY", solution.cellY);
        response.put("targetSpanX", solution.spanX);
        response.put("targetSpanY", solution.spanY);

        List<Map<String, Object>> placements = new ArrayList<>();
        for (Map.Entry<View, CellAndSpan> entry : solution.map.entrySet()) {
            View v = entry.getKey();
            if (v == dragView || !(v.getTag() instanceof ItemInfo)) {
                continue;
            }
            ItemInfo childInfo = (ItemInfo) v.getTag();
            CellAndSpan cs = entry.getValue();
            Map<String, Object> p = new LinkedHashMap<>();
            p.put("id", childInfo.id);
            p.put("cellX", cs.cellX);
            p.put("cellY", cs.cellY);
            p.put("spanX", cs.spanX);
            p.put("spanY", cs.spanY);
            placements.add(p);
        }
        Map<String, Object> draggedPlacement = new LinkedHashMap<>();
        draggedPlacement.put("id", item.id);
        draggedPlacement.put("cellX", solution.cellX);
        draggedPlacement.put("cellY", solution.cellY);
        draggedPlacement.put("spanX", solution.spanX);
        draggedPlacement.put("spanY", solution.spanY);
        placements.add(draggedPlacement);

        response.put("placements", placements);
        return response;
    }

    public synchronized Map<String, Object> commitReorder(
            int itemId, int targetScreenId, int pixelX, int pixelY) {
        ItemInfo item = mItemsById.get(itemId);
        CellLayout targetLayout = mScreens.get(targetScreenId);
        if (item == null || targetLayout == null) {
            return errorResponse("Invalid itemId or targetScreenId");
        }
        if (isPinnedSmartspace(item)) {
            Map<String, Object> state = getStateMap();
            state.put("committed", false);
            return state;
        }

        int previousScreenId = item.screenId;
        CellLayout sourceLayout = mScreens.get(previousScreenId);
        boolean sameScreen = (previousScreenId == targetScreenId)
                && item.container == Favorites.CONTAINER_DESKTOP;
        View dragView = sameScreen ? targetLayout.getViewByItemId(itemId) : null;

        ItemConfiguration solution = targetLayout.calculateReorder(
                pixelX, pixelY, item.minSpanX, item.minSpanY, item.spanX, item.spanY, dragView);
        if (solution == null || !solution.isSolution) {
            Map<String, Object> state = getStateMap();
            state.put("committed", false);
            return state;
        }

        if (!sameScreen) {
            if (item.container == Favorites.CONTAINER_DESKTOP && sourceLayout != null) {
                sourceLayout.removeChildByItemId(itemId);
            } else if (item.container == Favorites.CONTAINER_HOTSEAT) {
                mHotseatItems.remove(item);
            }
            item.container = Favorites.CONTAINER_DESKTOP;
            item.screenId = targetScreenId;
            item.cellX = solution.cellX;
            item.cellY = solution.cellY;
            item.spanX = solution.spanX;
            item.spanY = solution.spanY;
            dragView = targetLayout.addChild(item);
        }

        targetLayout.applySolution(solution, dragView);
        Map<String, Object> state = getStateMap();
        state.put("committed", true);
        return state;
    }

    public synchronized Map<String, Object> resizeItem(int itemId, int newSpanX, int newSpanY) {
        ItemInfo item = mItemsById.get(itemId);
        if (item == null || item.container != Favorites.CONTAINER_DESKTOP) {
            return errorResponse("Item not found on desktop");
        }
        if (isPinnedSmartspace(item)) {
            Map<String, Object> state = getStateMap();
            state.put("resized", false);
            return state;
        }
        CellLayout layout = mScreens.get(item.screenId);
        View dragView = layout != null ? layout.getViewByItemId(itemId) : null;
        if (layout == null || dragView == null) {
            return errorResponse("View missing in CellLayout");
        }

        int clampedX = Math.max(item.minSpanX, Math.min(newSpanX, mDeviceProfile.numColumns));
        int clampedY = Math.max(item.minSpanY, Math.min(newSpanY, mDeviceProfile.numRows));
        int safeCellX = Math.max(0, Math.min(item.cellX, Math.max(0, mDeviceProfile.numColumns - clampedX)));
        int safeCellY = Math.max(0, Math.min(item.cellY, Math.max(0, mDeviceProfile.numRows - clampedY)));

        int[] center = new int[2];
        layout.regionToCenterPoint(safeCellX, safeCellY, clampedX, clampedY, center);
        ItemConfiguration solution = layout.findReorderSolution(
                center[0], center[1], clampedX, clampedY, clampedX, clampedY, dragView, true);

        if (solution != null && solution.isSolution) {
            layout.applySolution(solution, dragView);
            Map<String, Object> state = getStateMap();
            state.put("resized", true);
            return state;
        }
        Map<String, Object> state = getStateMap();
        state.put("resized", false);
        return state;
    }

    public synchronized Map<String, Object> resizeItemBounds(
            int itemId, int targetCellX, int targetCellY, int newSpanX, int newSpanY) {
        ItemInfo item = mItemsById.get(itemId);
        if (item == null || item.container != Favorites.CONTAINER_DESKTOP) {
            return errorResponse("Item not found on desktop");
        }
        if (isPinnedSmartspace(item)) {
            Map<String, Object> state = getStateMap();
            state.put("resized", false);
            return state;
        }
        CellLayout layout = mScreens.get(item.screenId);
        View dragView = layout != null ? layout.getViewByItemId(itemId) : null;
        if (layout == null || dragView == null) {
            return errorResponse("View missing in CellLayout");
        }

        int clampedX = Math.max(item.minSpanX, Math.min(newSpanX, mDeviceProfile.numColumns));
        int clampedY = Math.max(item.minSpanY, Math.min(newSpanY, mDeviceProfile.numRows));
        int safeCellX = Math.max(0, Math.min(targetCellX, Math.max(0, mDeviceProfile.numColumns - clampedX)));
        int safeCellY = Math.max(0, Math.min(targetCellY, Math.max(0, mDeviceProfile.numRows - clampedY)));

        int[] center = new int[2];
        layout.regionToCenterPoint(safeCellX, safeCellY, clampedX, clampedY, center);
        ItemConfiguration solution = layout.findReorderSolution(
                center[0], center[1], clampedX, clampedY, clampedX, clampedY, dragView, true);

        if (solution != null && solution.isSolution) {
            layout.applySolution(solution, dragView);
            Map<String, Object> state = getStateMap();
            state.put("resized", true);
            return state;
        }
        Map<String, Object> state = getStateMap();
        state.put("resized", false);
        return state;
    }

    private static boolean isWidget(ItemInfo item) {
        return item.itemType == Favorites.ITEM_TYPE_APPWIDGET
                || item.itemType == Favorites.ITEM_TYPE_CUSTOM_APPWIDGET;
    }

    /**
     * Handles dropping one icon onto another icon or folder:
     * - If target is an existing FolderInfo, adds dragged into it.
     * - If both are icons (non-folder, non-widget), creates a new FolderInfo at target's cell.
     */
    public synchronized FolderInfo dropOnItem(
            int targetItemId, int draggedItemId, String defaultFolderTitle) {
        ItemInfo target = mItemsById.get(targetItemId);
        ItemInfo dragged = mItemsById.get(draggedItemId);
        if (target == null || dragged == null || targetItemId == draggedItemId) {
            return null;
        }
        if (isWidget(target) || isWidget(dragged) || dragged instanceof FolderInfo) {
            return null;
        }
        if (target instanceof FolderInfo) {
            addToFolder(target.id, dragged);
            return (FolderInfo) target;
        }
        return createFolder(defaultFolderTitle, targetItemId, draggedItemId);
    }

    public synchronized FolderInfo createFolder(
            String title, int targetItemId, int draggedItemId) {
        ItemInfo target = mItemsById.get(targetItemId);
        ItemInfo dragged = mItemsById.get(draggedItemId);
        if (target == null || dragged == null || targetItemId == draggedItemId) {
            return null;
        }
        if (isWidget(target) || isWidget(dragged) || dragged instanceof FolderInfo) {
            return null;
        }
        if (target instanceof FolderInfo) {
            addToFolder(target.id, dragged);
            return (FolderInfo) target;
        }

        int screenId = target.screenId;
        int cellX = target.cellX;
        int cellY = target.cellY;
        int container = target.container;

        detachFromParent(target);
        detachFromParent(dragged);

        FolderInfo folder = new FolderInfo();
        folder.id = mNextItemId++;
        folder.title = (title == null || title.trim().isEmpty()) ? "Folder" : title.trim();
        folder.colorValue = target.colorValue;
        folder.container = container;
        folder.screenId = screenId;
        folder.cellX = cellX;
        folder.cellY = cellY;

        if (container == Favorites.CONTAINER_DESKTOP) {
            CellLayout layout = mScreens.get(screenId);
            if (layout != null) {
                layout.addChild(folder);
            }
        } else if (container == Favorites.CONTAINER_HOTSEAT) {
            mHotseatItems.add(folder);
        }
        mItemsById.put(folder.id, folder);

        addChildToFolderInternal(folder, target);
        addChildToFolderInternal(folder, dragged);
        return folder;
    }

    public synchronized FolderInfo createEmptyFolder(String title, int screenId) {
        FolderInfo folder = new FolderInfo();
        folder.title = (title == null || title.trim().isEmpty()) ? "Folder" : title.trim();
        folder.colorValue = 0xFF6366F1;
        addDesktopItem(folder, screenId, -1, -1);
        return folder;
    }

    public synchronized boolean addToFolder(int folderId, ItemInfo child) {
        ItemInfo maybeFolder = mItemsById.get(folderId);
        if (!(maybeFolder instanceof FolderInfo)) {
            return false;
        }
        FolderInfo folder = (FolderInfo) maybeFolder;
        if (child.id != ItemInfo.NO_ID && mItemsById.containsKey(child.id)) {
            detachFromParent(child);
        }
        addChildToFolderInternal(folder, child);
        return true;
    }

    public synchronized boolean renameFolder(int folderId, String newTitle) {
        ItemInfo maybeFolder = mItemsById.get(folderId);
        if (!(maybeFolder instanceof FolderInfo)) {
            return false;
        }
        String trimmed = newTitle != null ? newTitle.trim() : "";
        maybeFolder.title = trimmed.isEmpty() ? "Folder" : trimmed;
        return true;
    }

    private void detachFromParent(ItemInfo item) {
        if (item.container == Favorites.CONTAINER_DESKTOP) {
            CellLayout layout = mScreens.get(item.screenId);
            if (layout != null) {
                layout.removeChildByItemId(item.id);
            }
        } else if (item.container == Favorites.CONTAINER_HOTSEAT) {
            mHotseatItems.remove(item);
        } else {
            ItemInfo parent = mItemsById.get(item.container);
            if (parent instanceof FolderInfo) {
                ((FolderInfo) parent).remove(item);
                organizeFolder((FolderInfo) parent);
            }
        }
    }

    private void addChildToFolderInternal(FolderInfo folder, ItemInfo child) {
        if (child.id == ItemInfo.NO_ID) {
            child.id = mNextItemId++;
        }
        folder.add(child);
        mItemsById.put(child.id, child);
        organizeFolder(folder);
    }

    private void organizeFolder(FolderInfo folder) {
        FolderGridOrganizer organizer =
                FolderGridOrganizer.createFolderGridOrganizer(mDeviceProfile);
        organizer.setFolderInfo(folder);
        List<ItemInfo> contents = folder.getContents();
        for (int i = 0; i < contents.size(); i++) {
            organizer.updateRankAndPos(contents.get(i), i);
        }
    }

    public synchronized boolean setBadgeCount(int itemId, int badgeCount) {
        ItemInfo item = mItemsById.get(itemId);
        if (item == null) {
            return false;
        }
        item.badgeCount = Math.max(0, badgeCount);
        return true;
    }

    public synchronized String handleJsonRpc(String requestJson) {
        try {
            Map<String, Object> req = SimpleJson.parseObject(requestJson);
            String method = stringArg(req, "method", "");
            switch (method) {
                case "ping": {
                    Map<String, Object> res = new LinkedHashMap<>();
                    res.put("ok", true);
                    res.put("engine", "AOSP-Launcher3");
                    return SimpleJson.stringify(res);
                }
                case "initGrid": {
                    int countX = intArg(req, "countX", 15);
                    int countY = intArg(req, "countY", 9);
                    int defaultHotseat = countX > countY ? 6 : (countX >= 5 ? 5 : 4);
                    boolean hasVerticalHotseat = boolArg(req, "hasVerticalHotseat", false);
                    initGrid(
                            countX,
                            countY,
                            intArg(req, "cellWidth", 64),
                            intArg(req, "cellHeight", 64),
                            intArg(req, "hotseatCount", defaultHotseat),
                            hasVerticalHotseat);
                    return SimpleJson.stringify(getStateMap());
                }
                case "getState": {
                    return SimpleJson.stringify(getStateMap());
                }
                case "addItem": {
                    ItemInfo item = itemFromRequest(req);
                    int container = intArg(req, "container", Favorites.CONTAINER_DESKTOP);
                    if (container == Favorites.CONTAINER_HOTSEAT) {
                        int requestedRank = intArg(req, "rank", mHotseatItems.size());
                        if (item.id <= 0) {
                            item.id = mNextItemId++;
                        }
                        item.container = Favorites.CONTAINER_HOTSEAT;
                        item.rank = Math.max(0, requestedRank);
                        item.screenId = item.rank;
                        item.spanX = 1;
                        item.spanY = 1;
                        mHotseatItems.add(item);
                        mHotseatItems.sort((a, b) -> Integer.compare(a.rank, b.rank));
                        mItemsById.put(item.id, item);
                        syncHotseatCount(Math.max(mDeviceProfile.numShownHotseatIcons, mHotseatItems.size()));
                        Map<String, Object> state = getStateMap();
                        state.put("addedItemId", item.id);
                        return SimpleJson.stringify(state);
                    }
                    int screenId = intArg(req, "screenId", mScreenOrder.get(0));
                    int cellX = intArg(req, "cellX", -1);
                    int cellY = intArg(req, "cellY", -1);
                    ItemInfo added = addDesktopItem(item, screenId, cellX, cellY);
                    Map<String, Object> state = getStateMap();
                    state.put("addedItemId", added.id);
                    return SimpleJson.stringify(state);
                }
                case "removeItem": {
                    int itemId = intArg(req, "itemId", -1);
                    boolean removed = removeItem(itemId);
                    Map<String, Object> state = getStateMap();
                    state.put("removed", removed);
                    return SimpleJson.stringify(state);
                }
                case "previewReorder": {
                    return SimpleJson.stringify(previewReorder(
                            intArg(req, "itemId", -1),
                            intArg(req, "targetScreenId", mScreenOrder.get(0)),
                            intArg(req, "pixelX", 0),
                            intArg(req, "pixelY", 0)));
                }
                case "commitReorder": {
                    return SimpleJson.stringify(commitReorder(
                            intArg(req, "itemId", -1),
                            intArg(req, "targetScreenId", mScreenOrder.get(0)),
                            intArg(req, "pixelX", 0),
                            intArg(req, "pixelY", 0)));
                }
                case "resizeItem": {
                    return SimpleJson.stringify(resizeItem(
                            intArg(req, "itemId", -1),
                            intArg(req, "spanX", 1),
                            intArg(req, "spanY", 1)));
                }
                case "resizeItemBounds": {
                    return SimpleJson.stringify(resizeItemBounds(
                            intArg(req, "itemId", -1),
                            intArg(req, "cellX", 0),
                            intArg(req, "cellY", 0),
                            intArg(req, "spanX", 1),
                            intArg(req, "spanY", 1)));
                }
                case "dropOnItem": {
                    int targetId = intArg(req, "targetItemId", -1);
                    int draggedId = intArg(req, "draggedItemId", -1);
                    String title = stringArg(req, "title", "Folder");
                    FolderInfo folder = dropOnItem(targetId, draggedId, title);
                    Map<String, Object> state = getStateMap();
                    state.put("dropped", folder != null);
                    state.put("folderId", folder != null ? folder.id : -1);
                    return SimpleJson.stringify(state);
                }
                case "createFolder": {
                    String title = stringArg(req, "title", "Folder");
                    int targetId = intArg(req, "targetItemId", -1);
                    int draggedId = intArg(req, "draggedItemId", -1);
                    FolderInfo folder;
                    if (targetId >= 0 && draggedId >= 0) {
                        folder = createFolder(title, targetId, draggedId);
                    } else {
                        folder = createEmptyFolder(
                                title, intArg(req, "screenId", mScreenOrder.get(0)));
                    }
                    Map<String, Object> state = getStateMap();
                    state.put("folderId", folder != null ? folder.id : -1);
                    return SimpleJson.stringify(state);
                }
                case "addToFolder": {
                    int folderId = intArg(req, "folderId", -1);
                    int existingId = intArg(req, "itemId", -1);
                    ItemInfo child = existingId >= 0 ? mItemsById.get(existingId) : itemFromRequest(req);
                    boolean ok = child != null && addToFolder(folderId, child);
                    Map<String, Object> state = getStateMap();
                    state.put("addedToFolder", ok);
                    return SimpleJson.stringify(state);
                }
                case "renameFolder": {
                    boolean renamed = renameFolder(
                            intArg(req, "folderId", -1),
                            stringArg(req, "title", "Folder"));
                    Map<String, Object> state = getStateMap();
                    state.put("renamedFolder", renamed);
                    return SimpleJson.stringify(state);
                }
                case "addScreen": {
                    int newScreenId = addScreenInternal();
                    Map<String, Object> state = getStateMap();
                    state.put("addedScreenId", newScreenId);
                    return SimpleJson.stringify(state);
                }
                case "setBadgeCount": {
                    boolean updated = setBadgeCount(
                            intArg(req, "itemId", -1),
                            intArg(req, "badgeCount", 0));
                    Map<String, Object> state = getStateMap();
                    state.put("badgeUpdated", updated);
                    return SimpleJson.stringify(state);
                }
                case "sortLabels": {
                    @SuppressWarnings("unchecked")
                    List<Object> rawLabels = req.get("labels") instanceof List
                            ? (List<Object>) req.get("labels")
                            : Collections.emptyList();
                    List<String> sorted = new ArrayList<>();
                    for (Object o : rawLabels) {
                        sorted.add(String.valueOf(o));
                    }
                    sorted.sort(mLabelComparator);
                    Map<String, Object> res = new LinkedHashMap<>();
                    res.put("ok", true);
                    res.put("labels", sorted);
                    return SimpleJson.stringify(res);
                }
                default:
                    return SimpleJson.stringify(errorResponse("Unknown method: " + method));
            }
        } catch (Exception e) {
            return SimpleJson.stringify(errorResponse(e.getMessage() != null ? e.getMessage() : e.toString()));
        }
    }

    public synchronized String getStateJson() {
        return SimpleJson.stringify(getStateMap());
    }

    public synchronized Map<String, Object> getStateMap() {
        Map<String, Object> state = new LinkedHashMap<>();
        state.put("ok", true);
        state.put("engine", "AOSP-Launcher3");
        state.put("countX", mDeviceProfile.numColumns);
        state.put("countY", mDeviceProfile.numRows);
        state.put("cellWidth", mCellWidth);
        state.put("cellHeight", mCellHeight);
        state.put("hasVerticalHotseat", mDeviceProfile.isVerticalBarLayout());
        state.put("hotseatCount", mDeviceProfile.numShownHotseatIcons);
        state.put("screenOrder", mScreenOrder.toArray());

        List<Map<String, Object>> desktopList = new ArrayList<>();
        for (int i = 0; i < mScreenOrder.size(); i++) {
            int screenId = mScreenOrder.get(i);
            CellLayout layout = mScreens.get(screenId);
            if (layout == null) continue;
            for (View child : layout.getChildren()) {
                if (child.getTag() instanceof ItemInfo) {
                    desktopList.add(itemToMap((ItemInfo) child.getTag()));
                }
            }
        }
        state.put("items", desktopList);

        List<Map<String, Object>> hotseatList = new ArrayList<>();
        for (ItemInfo item : mHotseatItems) {
            hotseatList.add(itemToMap(item));
        }
        state.put("hotseatItems", hotseatList);
        return state;
    }

    private Map<String, Object> itemToMap(ItemInfo item) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", item.id);
        m.put("itemType", item.itemType);
        m.put("container", item.container);
        m.put("screenId", item.screenId);
        m.put("cellX", item.cellX);
        m.put("cellY", item.cellY);
        m.put("spanX", item.spanX);
        m.put("spanY", item.spanY);
        m.put("minSpanX", item.minSpanX);
        m.put("minSpanY", item.minSpanY);
        m.put("rank", item.rank);
        m.put("title", item.title != null ? item.title.toString() : "");
        m.put("packageName", item.packageName);
        m.put("url", item.url);
        m.put("iconBase64", item.iconBase64);
        m.put("colorValue", item.colorValue);
        m.put("badgeCount", item.badgeCount);

        if (item instanceof FolderInfo) {
            FolderInfo folder = (FolderInfo) item;
            FolderGridOrganizer organizer =
                    FolderGridOrganizer.createFolderGridOrganizer(mDeviceProfile);
            organizer.setFolderInfo(folder);
            m.put("folderCountX", organizer.getCountX());
            m.put("folderCountY", organizer.getCountY());

            List<Map<String, Object>> children = new ArrayList<>();
            for (ItemInfo child : folder.getContents()) {
                children.add(itemToMap(child));
            }
            m.put("folderItems", children);

            ArrayList<ItemInfo> preview = organizer.previewItemsForPage(0, folder.getContents());
            List<Integer> previewIds = new ArrayList<>();
            for (ItemInfo p : preview) {
                previewIds.add(p.id);
            }
            m.put("previewItemIds", previewIds);
        }
        return m;
    }

    private ItemInfo itemFromRequest(Map<String, Object> req) {
        int itemType = intArg(req, "itemType", Favorites.ITEM_TYPE_DEEP_SHORTCUT);
        ItemInfo info = (itemType == Favorites.ITEM_TYPE_FOLDER) ? new FolderInfo() : new ItemInfo();
        info.itemType = itemType;
        info.title = stringArg(req, "title", "Untitled");
        info.packageName = nullableStringArg(req, "packageName");
        info.url = nullableStringArg(req, "url");
        info.iconBase64 = nullableStringArg(req, "iconBase64");
        info.colorValue = intArg(req, "colorValue", 0xFF4285F4);
        info.spanX = intArg(req, "spanX", 1);
        info.spanY = intArg(req, "spanY", 1);
        info.minSpanX = intArg(req, "minSpanX", 1);
        info.minSpanY = intArg(req, "minSpanY", 1);
        info.badgeCount = intArg(req, "badgeCount", 0);
        return info;
    }

    private static Map<String, Object> errorResponse(String message) {
        Map<String, Object> err = new LinkedHashMap<>();
        err.put("ok", false);
        err.put("error", message);
        return err;
    }

    private static boolean boolArg(Map<String, Object> map, String key, boolean defaultValue) {
        Object v = map.get(key);
        if (v instanceof Boolean) {
            return (Boolean) v;
        }
        if (v instanceof String) {
            return Boolean.parseBoolean((String) v);
        }
        return defaultValue;
    }

    private static int intArg(Map<String, Object> map, String key, int defaultValue) {
        Object v = map.get(key);
        if (v instanceof Number) {
            return ((Number) v).intValue();
        }
        if (v instanceof String) {
            try {
                return Integer.parseInt((String) v);
            } catch (NumberFormatException ignored) {
            }
        }
        return defaultValue;
    }

    private static String stringArg(Map<String, Object> map, String key, String defaultValue) {
        Object v = map.get(key);
        return v != null ? String.valueOf(v) : defaultValue;
    }

    private static String nullableStringArg(Map<String, Object> map, String key) {
        Object v = map.get(key);
        return v != null ? String.valueOf(v) : null;
    }
}
