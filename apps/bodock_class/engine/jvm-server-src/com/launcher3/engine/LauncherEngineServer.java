package com.launcher3.engine;

import com.android.launcher3.CellLayout;
import com.android.launcher3.LauncherSettings.Favorites;
import com.android.launcher3.celllayout.CellPosMapper;
import com.android.launcher3.celllayout.CellPosMapper.CellPos;
import com.android.launcher3.folder.FolderGridOrganizer;
import com.android.launcher3.model.data.FolderInfo;
import com.android.launcher3.model.data.ItemInfo;
import com.android.launcher3.util.GridOccupancy;
import com.android.launcher3.util.LabelComparator;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * Standalone JVM host running the verbatim AOSP Launcher3 engine for macOS & Windows
 * via newline-delimited JSON-RPC (--stdio) or local HTTP (--port <n>).
 */
public final class LauncherEngineServer {

    private LauncherEngineServer() {
    }

    public static void main(String[] args) throws Exception {
        for (int i = 0; i < args.length; i++) {
            if ("--self-test".equals(args[i])) {
                runSelfTest();
                return;
            }
            if ("--port".equals(args[i]) && i + 1 < args.length) {
                int port = Integer.parseInt(args[i + 1]);
                runHttpServer(port);
                return;
            }
        }
        runStdioLoop();
    }

    private static void runStdioLoop() throws IOException {
        LauncherEngine engine = new LauncherEngine(null);
        BufferedReader reader = new BufferedReader(
                new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = reader.readLine()) != null) {
            String trimmed = line.trim();
            if (trimmed.isEmpty()) {
                continue;
            }
            String response = engine.handleJsonRpc(trimmed);
            System.out.println(response);
            System.out.flush();
        }
    }

    private static void runHttpServer(int port) throws IOException {
        LauncherEngine engine = new LauncherEngine(null);
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", port), 0);
        server.createContext("/state", (HttpExchange exchange) -> {
            byte[] payload = engine.getStateJson().getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
            exchange.sendResponseHeaders(200, payload.length);
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(payload);
            }
        });
        server.createContext("/rpc", (HttpExchange exchange) -> {
            String body = new String(
                    exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
            String result = engine.handleJsonRpc(body);
            byte[] payload = result.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
            exchange.sendResponseHeaders(200, payload.length);
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(payload);
            }
        });
        server.start();
        System.out.println("LauncherEngineServer listening on http://127.0.0.1:" + port);
    }

    private static void runSelfTest() {
        // 1. GridOccupancy
        GridOccupancy grid = new GridOccupancy(4, 5);
        grid.markCells(0, 0, 2, 2, true);
        int[] vacant = new int[2];
        if (!grid.findVacantCell(vacant, 2, 1) || vacant[0] != 2 || vacant[1] != 0) {
            throw new IllegalStateException("GridOccupancy findVacantCell mismatch");
        }

        // 2. ReorderAlgorithm via CellLayout
        CellLayout cellLayout = new CellLayout(null, 4, 5, 100, 100, 8, 8);
        ItemInfo first = new ItemInfo();
        first.id = 1;
        first.cellX = 1;
        first.cellY = 1;
        cellLayout.addChild(first);

        ItemInfo second = new ItemInfo();
        second.id = 2;
        second.cellX = 0;
        second.cellY = 0;
        cellLayout.addChild(second);

        int[] center = new int[2];
        cellLayout.regionToCenterPoint(1, 1, 1, 1, center);
        var solution = cellLayout.calculateReorder(
                center[0], center[1], 1, 1, 1, 1, cellLayout.getViewByItemId(2));
        if (solution == null || !solution.isSolution) {
            throw new IllegalStateException("ReorderAlgorithm failed to compute solution");
        }

        // 3. FolderGridOrganizer
        FolderInfo folder = new FolderInfo();
        for (int i = 0; i < 6; i++) {
            ItemInfo child = new ItemInfo();
            child.id = 10 + i;
            folder.add(child);
        }
        FolderGridOrganizer organizer = new FolderGridOrganizer(4, 4);
        organizer.setFolderInfo(folder);
        if (organizer.getCountX() != 3 || organizer.getCountY() != 2) {
            throw new IllegalStateException("FolderGridOrganizer dimensions mismatch");
        }

        // 4. CellPosMapper
        CellPosMapper mapper = new CellPosMapper(false, 4);
        CellPos hotseatPos = mapper.mapPresenterToModel(2, 0, 0, Favorites.CONTAINER_HOTSEAT);
        if (hotseatPos.screenId != 2) {
            throw new IllegalStateException("CellPosMapper hotseat mapping mismatch");
        }

        // 5. LabelComparator
        List<String> labels = Arrays.asList("!Special", "Beta", "Alpha");
        labels.sort(new LabelComparator());
        if (!"Alpha".equals(labels.get(0))) {
            throw new IllegalStateException("LabelComparator sort order mismatch");
        }

        // 6. LauncherEngine JSON-RPC
        LauncherEngine engine = new LauncherEngine(null);
        String rpc = engine.handleJsonRpc("{\"method\":\"getState\"}");
        Map<String, Object> parsed = SimpleJson.parseObject(rpc);
        if (!Boolean.TRUE.equals(parsed.get("ok"))) {
            throw new IllegalStateException("LauncherEngine JSON-RPC getState failed");
        }

        System.out.println("AOSP Launcher3 Engine self-test PASSED");
    }
}
