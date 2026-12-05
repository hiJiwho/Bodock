package com.android.launcher3;

/**
 * Headless DeviceProfile holding grid dimensions and orientation layout flags
 * for AOSP Launcher3 engine classes such as FolderGridOrganizer and CellPosMapper.
 */
public class DeviceProfile {
    public int numColumns;
    public int numRows;
    public int numFolderColumns;
    public int numFolderRows;
    public int numShownHotseatIcons;
    public boolean isVerticalBarLayout;

    public DeviceProfile() {
        this(4, 5, 4, 3, 4, false);
    }

    public DeviceProfile(
            int numColumns,
            int numRows,
            int numFolderColumns,
            int numFolderRows,
            int numShownHotseatIcons) {
        this(numColumns, numRows, numFolderColumns, numFolderRows, numShownHotseatIcons, false);
    }

    public DeviceProfile(
            int numColumns,
            int numRows,
            int numFolderColumns,
            int numFolderRows,
            int numShownHotseatIcons,
            boolean isVerticalBarLayout) {
        this.numColumns = numColumns;
        this.numRows = numRows;
        this.numFolderColumns = numFolderColumns;
        this.numFolderRows = numFolderRows;
        this.numShownHotseatIcons = numShownHotseatIcons;
        this.isVerticalBarLayout = isVerticalBarLayout;
    }

    public boolean isVerticalBarLayout() {
        return isVerticalBarLayout;
    }
}
