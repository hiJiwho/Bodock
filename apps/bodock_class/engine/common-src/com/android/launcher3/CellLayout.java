package com.android.launcher3;

import android.content.Context;
import android.graphics.Point;
import android.graphics.Rect;
import android.view.View;

import androidx.annotation.Nullable;

import com.android.launcher3.celllayout.CellLayoutLayoutParams;
import com.android.launcher3.celllayout.ItemConfiguration;
import com.android.launcher3.celllayout.ReorderAlgorithm;
import com.android.launcher3.celllayout.ReorderParameters;
import com.android.launcher3.model.data.ItemInfo;
import com.android.launcher3.util.CellAndSpan;
import com.android.launcher3.util.GridOccupancy;

import java.util.ArrayList;
import java.util.List;
import java.util.Stack;

/**
 * Headless CellLayout implementing AOSP's grid coordinate math, nearest-area search,
 * and ReorderAlgorithm host contracts cleanly on both Android and Desktop JVM.
 */
public class CellLayout {
    private final Context mContext;
    private final int mCountX;
    private final int mCountY;
    private int mCellWidth;
    private int mCellHeight;
    private final Point mBorderSpace;

    private final GridOccupancy mOccupied;
    public final GridOccupancy mTmpOccupied;
    public final int[] mDirectionVector = new int[2];

    private final int[] mTmpPoint = new int[2];
    private final Rect mTempRect = new Rect();
    private final List<View> mChildren = new ArrayList<>();

    public CellLayout(
            Context context,
            int countX,
            int countY,
            int cellWidth,
            int cellHeight,
            int borderSpaceX,
            int borderSpaceY) {
        mContext = context;
        mCountX = countX;
        mCountY = countY;
        mCellWidth = cellWidth;
        mCellHeight = cellHeight;
        mBorderSpace = new Point(borderSpaceX, borderSpaceY);
        mOccupied = new GridOccupancy(countX, countY);
        mTmpOccupied = new GridOccupancy(countX, countY);
    }

    public int getCountX() {
        return mCountX;
    }

    public int getCountY() {
        return mCountY;
    }

    public int getCellWidth() {
        return mCellWidth;
    }

    public int getCellHeight() {
        return mCellHeight;
    }

    public void setCellDimensions(int cellWidth, int cellHeight) {
        mCellWidth = Math.max(1, cellWidth);
        mCellHeight = Math.max(1, cellHeight);
    }

    public GridOccupancy getOccupied() {
        return mOccupied;
    }

    public List<View> getChildren() {
        return mChildren;
    }

    public View addChild(ItemInfo info) {
        View view = new View(mContext);
        CellLayoutLayoutParams lp = new CellLayoutLayoutParams(
                info.cellX, info.cellY, info.spanX, info.spanY);
        if (isPinnedSmartspace(info)) {
            lp.canReorder = false;
        }
        view.setLayoutParams(lp);
        view.setTag(info);
        mChildren.add(view);
        mOccupied.markCells(info, true);
        return view;
    }

    private static boolean isPinnedSmartspace(ItemInfo info) {
        if (info == null) {
            return false;
        }
        return "widget://clock_weather".equals(info.url)
                || "widget.clock_weather".equals(info.packageName);
    }

    public boolean removeChildByItemId(int itemId) {
        for (int i = 0; i < mChildren.size(); i++) {
            View child = mChildren.get(i);
            Object tag = child.getTag();
            if (tag instanceof ItemInfo && ((ItemInfo) tag).id == itemId) {
                CellLayoutLayoutParams lp = (CellLayoutLayoutParams) child.getLayoutParams();
                mOccupied.markCells(lp.getCellX(), lp.getCellY(), lp.cellHSpan, lp.cellVSpan, false);
                mChildren.remove(i);
                return true;
            }
        }
        return false;
    }

    @Nullable
    public View getViewByItemId(int itemId) {
        for (View child : mChildren) {
            Object tag = child.getTag();
            if (tag instanceof ItemInfo && ((ItemInfo) tag).id == itemId) {
                return child;
            }
        }
        return null;
    }

    public void clear() {
        mChildren.clear();
        mOccupied.clear();
        mTmpOccupied.clear();
    }

    public boolean findCellForSpan(int[] cellXY, int spanX, int spanY) {
        if (cellXY == null) {
            cellXY = new int[2];
        }
        return mOccupied.findVacantCell(cellXY, spanX, spanY);
    }

    public ReorderAlgorithm createReorderAlgorithm() {
        return new ReorderAlgorithm(this);
    }

    public ItemConfiguration calculateReorder(
            int pixelX,
            int pixelY,
            int minSpanX,
            int minSpanY,
            int spanX,
            int spanY,
            @Nullable View dragView) {
        ItemConfiguration configuration = new ItemConfiguration();
        copyCurrentStateToSolution(configuration);
        ReorderParameters params = new ReorderParameters(
                pixelX, pixelY, spanX, spanY, minSpanX, minSpanY, dragView, configuration);
        return createReorderAlgorithm().calculateReorder(params);
    }

    public ItemConfiguration findReorderSolution(
            int pixelX,
            int pixelY,
            int minSpanX,
            int minSpanY,
            int spanX,
            int spanY,
            @Nullable View dragView,
            boolean decX) {
        ItemConfiguration configuration = new ItemConfiguration();
        copyCurrentStateToSolution(configuration);
        ReorderParameters params = new ReorderParameters(
                pixelX, pixelY, spanX, spanY, minSpanX, minSpanY, dragView, configuration);
        return createReorderAlgorithm().findReorderSolution(params, mDirectionVector, decX);
    }

    public void applySolution(ItemConfiguration solution, @Nullable View dragView) {
        mOccupied.clear();
        for (View child : mChildren) {
            if (child == dragView) {
                continue;
            }
            CellAndSpan c = solution.map.get(child);
            if (c != null) {
                CellLayoutLayoutParams lp = (CellLayoutLayoutParams) child.getLayoutParams();
                lp.setCellX(c.cellX);
                lp.setCellY(c.cellY);
                lp.cellHSpan = c.spanX;
                lp.cellVSpan = c.spanY;
                if (child.getTag() instanceof ItemInfo) {
                    ItemInfo info = (ItemInfo) child.getTag();
                    info.cellX = c.cellX;
                    info.cellY = c.cellY;
                    info.spanX = c.spanX;
                    info.spanY = c.spanY;
                }
                mOccupied.markCells(c, true);
            }
        }
        if (dragView != null) {
            CellLayoutLayoutParams lp = (CellLayoutLayoutParams) dragView.getLayoutParams();
            lp.setCellX(solution.cellX);
            lp.setCellY(solution.cellY);
            lp.cellHSpan = solution.spanX;
            lp.cellVSpan = solution.spanY;
            if (dragView.getTag() instanceof ItemInfo) {
                ItemInfo info = (ItemInfo) dragView.getTag();
                info.cellX = solution.cellX;
                info.cellY = solution.cellY;
                info.spanX = solution.spanX;
                info.spanY = solution.spanY;
            }
            mOccupied.markCells(solution, true);
        }
    }

    public void copyCurrentStateToSolution(ItemConfiguration solution) {
        for (View child : mChildren) {
            CellLayoutLayoutParams lp = (CellLayoutLayoutParams) child.getLayoutParams();
            solution.add(child, new CellAndSpan(
                    lp.getCellX(), lp.getCellY(), lp.cellHSpan, lp.cellVSpan));
        }
    }

    @Nullable
    public Rect getIntersectingRectanglesInRegion(final Rect region, @Nullable final View dragView) {
        Rect boundingRect = new Rect(region);
        Rect r1 = new Rect();
        boolean isOverlapping = false;
        for (View child : mChildren) {
            if (child == dragView) continue;
            CellLayoutLayoutParams lp = (CellLayoutLayoutParams) child.getLayoutParams();
            r1.set(lp.getCellX(), lp.getCellY(),
                    lp.getCellX() + lp.cellHSpan, lp.getCellY() + lp.cellVSpan);
            if (Rect.intersects(region, r1)) {
                isOverlapping = true;
                boundingRect.union(r1);
            }
        }
        return isOverlapping ? boundingRect : null;
    }

    public int[] findNearestAreaIgnoreOccupied(
            int pixelX, int pixelY, int spanX, int spanY, int[] result) {
        return findNearestArea(pixelX, pixelY, spanX, spanY, spanX, spanY, true, result, null);
    }

    public int[] findNearestVacantArea(
            int pixelX, int pixelY, int minSpanX, int minSpanY,
            int spanX, int spanY, int[] result, int[] resultSpan) {
        return findNearestArea(
                pixelX, pixelY, minSpanX, minSpanY, spanX, spanY, false, result, resultSpan);
    }

    protected int[] findNearestArea(
            int relativeXPos, int relativeYPos, int minSpanX, int minSpanY,
            int spanX, int spanY, boolean ignoreOccupied, int[] result, int[] resultSpan) {
        relativeXPos = (int) (relativeXPos - (mCellWidth + mBorderSpace.x) * (spanX - 1) / 2f);
        relativeYPos = (int) (relativeYPos - (mCellHeight + mBorderSpace.y) * (spanY - 1) / 2f);

        final int[] bestXY = result != null ? result : new int[2];
        double bestDistance = Double.MAX_VALUE;
        final Rect bestRect = new Rect(-1, -1, -1, -1);
        final Stack<Rect> validRegions = new Stack<>();

        final int countX = mCountX;
        final int countY = mCountY;

        if (minSpanX <= 0 || minSpanY <= 0 || spanX <= 0 || spanY <= 0
                || spanX < minSpanX || spanY < minSpanY) {
            return bestXY;
        }

        for (int y = 0; y < countY - (minSpanY - 1); y++) {
            inner:
            for (int x = 0; x < countX - (minSpanX - 1); x++) {
                int ySize = -1;
                int xSize = -1;
                if (!ignoreOccupied) {
                    for (int i = 0; i < minSpanX; i++) {
                        for (int j = 0; j < minSpanY; j++) {
                            if (mOccupied.cells[x + i][y + j]) {
                                continue inner;
                            }
                        }
                    }
                    xSize = minSpanX;
                    ySize = minSpanY;

                    boolean incX = true;
                    boolean hitMaxX = xSize >= spanX;
                    boolean hitMaxY = ySize >= spanY;
                    while (!(hitMaxX && hitMaxY)) {
                        if (incX && !hitMaxX) {
                            for (int j = 0; j < ySize; j++) {
                                if (x + xSize > countX - 1 || mOccupied.cells[x + xSize][y + j]) {
                                    hitMaxX = true;
                                }
                            }
                            if (!hitMaxX) {
                                xSize++;
                            }
                        } else if (!hitMaxY) {
                            for (int i = 0; i < xSize; i++) {
                                if (y + ySize > countY - 1 || mOccupied.cells[x + i][y + ySize]) {
                                    hitMaxY = true;
                                }
                            }
                            if (!hitMaxY) {
                                ySize++;
                            }
                        }
                        hitMaxX |= xSize >= spanX;
                        hitMaxY |= ySize >= spanY;
                        incX = !incX;
                    }
                }
                final int[] cellXY = mTmpPoint;
                cellToCenterPoint(x, y, cellXY);

                Rect currentRect = new Rect(x, y, x + xSize, y + ySize);
                boolean contained = false;
                for (Rect r : validRegions) {
                    if (r.contains(currentRect)) {
                        contained = true;
                        break;
                    }
                }
                validRegions.push(currentRect);
                double distance = Math.hypot(cellXY[0] - relativeXPos, cellXY[1] - relativeYPos);

                if ((distance <= bestDistance && !contained) || currentRect.contains(bestRect)) {
                    bestDistance = distance;
                    bestXY[0] = x;
                    bestXY[1] = y;
                    if (resultSpan != null) {
                        resultSpan[0] = xSize;
                        resultSpan[1] = ySize;
                    }
                    bestRect.set(currentRect);
                }
            }
        }

        if (bestDistance == Double.MAX_VALUE) {
            bestXY[0] = -1;
            bestXY[1] = -1;
        }
        return bestXY;
    }

    public void cellToCenterPoint(int cellX, int cellY, int[] result) {
        regionToCenterPoint(cellX, cellY, 1, 1, result);
    }

    public void regionToCenterPoint(int cellX, int cellY, int spanX, int spanY, int[] result) {
        cellToRect(cellX, cellY, spanX, spanY, mTempRect);
        result[0] = mTempRect.centerX();
        result[1] = mTempRect.centerY();
    }

    public void cellToRect(int cellX, int cellY, int cellHSpan, int cellVSpan, Rect resultRect) {
        int x = (cellX * mBorderSpace.x) + (cellX * mCellWidth);
        int y = (cellY * mBorderSpace.y) + (cellY * mCellHeight);
        int width = cellHSpan * mCellWidth + ((cellHSpan - 1) * mBorderSpace.x);
        int height = cellVSpan * mCellHeight + ((cellVSpan - 1) * mBorderSpace.y);
        resultRect.set(x, y, x + width, y + height);
    }
}
