package com.launcher3.engine;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.android.launcher3.CellLayout;
import com.android.launcher3.LauncherSettings.Favorites;
import com.android.launcher3.celllayout.CellPosMapper;
import com.android.launcher3.celllayout.CellPosMapper.CellPos;
import com.android.launcher3.folder.FolderGridOrganizer;
import com.android.launcher3.model.data.FolderInfo;
import com.android.launcher3.model.data.ItemInfo;
import com.android.launcher3.util.GridOccupancy;
import com.android.launcher3.util.LabelComparator;

import org.junit.jupiter.api.Test;

import java.util.Arrays;
import java.util.List;
import java.util.Map;

class LauncherEngineTest {

    @Test
    void gridOccupancyFindsFirstVacantSpanAndRejectsOverlap() {
        GridOccupancy occupancy = new GridOccupancy(4, 5);
        occupancy.markCells(0, 0, 4, 1, true);
        occupancy.markCells(0, 1, 2, 2, true);

        assertFalse(occupancy.isRegionVacant(1, 1, 2, 1));
        assertTrue(occupancy.isRegionVacant(2, 1, 2, 2));

        int[] vacant = new int[2];
        assertTrue(occupancy.findVacantCell(vacant, 2, 2));
        assertEquals(2, vacant[0]);
        assertEquals(1, vacant[1]);
    }

    @Test
    void reorderAlgorithmPushesOccupyingItemCleanly() {
        CellLayout layout = new CellLayout(null, 4, 5, 100, 100, 8, 8);

        ItemInfo stationary = new ItemInfo();
        stationary.id = 100;
        stationary.cellX = 1;
        stationary.cellY = 1;
        var stationaryView = layout.addChild(stationary);

        ItemInfo dragged = new ItemInfo();
        dragged.id = 101;
        dragged.cellX = 0;
        dragged.cellY = 1;
        var draggedView = layout.addChild(dragged);

        int[] targetPixel = new int[2];
        layout.regionToCenterPoint(1, 1, 1, 1, targetPixel);
        var solution = layout.calculateReorder(
                targetPixel[0], targetPixel[1], 1, 1, 1, 1, draggedView);

        assertNotNull(solution);
        assertTrue(solution.isSolution);
        assertEquals(1, solution.cellX);
        assertEquals(1, solution.cellY);

        var displaced = solution.map.get(stationaryView);
        assertNotNull(displaced);
        assertTrue(displaced.cellX != 1 || displaced.cellY != 1);

        layout.applySolution(solution, draggedView);
        assertEquals(1, dragged.cellX);
        assertEquals(1, dragged.cellY);
        assertNotEquals(1, stationary.cellX == 1 && stationary.cellY == 1 ? 1 : 0);
    }

    @Test
    void folderGridOrganizerSizesGridAndSelectsPreviewItems() {
        FolderInfo folder = new FolderInfo();
        for (int i = 0; i < 6; i++) {
            ItemInfo child = new ItemInfo();
            child.id = 1 + i;
            folder.add(child);
        }

        FolderGridOrganizer organizer = new FolderGridOrganizer(4, 4);
        organizer.setFolderInfo(folder);

        assertEquals(3, organizer.getCountX());
        assertEquals(2, organizer.getCountY());

        var preview = organizer.previewItemsForPage(0, folder.getContents());
        assertEquals(4, preview.size());
    }

    @Test
    void cellPosMapperMapsHotseatIndexToScreenId() {
        CellPosMapper mapper = new CellPosMapper(false, 4);
        CellPos pos = mapper.mapPresenterToModel(3, 0, 0, Favorites.CONTAINER_HOTSEAT);
        assertEquals(3, pos.cellX);
        assertEquals(3, pos.screenId);
    }

    @Test
    void labelComparatorPrioritizesLettersOverSymbols() {
        List<String> labels = Arrays.asList("#Tag", "YouTube", "Calendar");
        labels.sort(new LabelComparator());
        assertEquals(Arrays.asList("Calendar", "YouTube", "#Tag"), labels);
    }

    @Test
    void launcherEngineJsonRpcSupportsFullLifecycle() {
        LauncherEngine engine = new LauncherEngine(null);

        Map<String, Object> initial = SimpleJson.parseObject(
                engine.handleJsonRpc("{\"method\":\"getState\"}"));
        assertEquals(true, initial.get("ok"));
        assertEquals("AOSP-Launcher3", initial.get("engine"));

        String addResp = engine.handleJsonRpc(
                "{\"method\":\"addItem\",\"title\":\"Notion\",\"url\":\"https://notion.so\","
                        + "\"itemType\":6,\"spanX\":1,\"spanY\":1,\"screenId\":0}");
        Map<String, Object> addedMap = SimpleJson.parseObject(addResp);
        assertEquals(true, addedMap.get("ok"));
        int addedId = ((Number) addedMap.get("addedItemId")).intValue();
        assertTrue(addedId > 0);

        String previewResp = engine.handleJsonRpc(
                "{\"method\":\"previewReorder\",\"itemId\":" + addedId
                        + ",\"targetScreenId\":0,\"pixelX\":240,\"pixelY\":180}");
        Map<String, Object> previewMap = SimpleJson.parseObject(previewResp);
        assertEquals(true, previewMap.get("ok"));
        assertEquals(true, previewMap.get("isSolution"));

        String commitResp = engine.handleJsonRpc(
                "{\"method\":\"commitReorder\",\"itemId\":" + addedId
                        + ",\"targetScreenId\":0,\"pixelX\":240,\"pixelY\":180}");
        Map<String, Object> commitMap = SimpleJson.parseObject(commitResp);
        assertEquals(true, commitMap.get("committed"));

        String removeResp = engine.handleJsonRpc(
                "{\"method\":\"removeItem\",\"itemId\":" + addedId + "}");
        Map<String, Object> removeMap = SimpleJson.parseObject(removeResp);
        assertEquals(true, removeMap.get("removed"));
    }
}
