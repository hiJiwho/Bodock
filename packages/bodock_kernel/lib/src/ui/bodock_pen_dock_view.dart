import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_native_pen_engine.dart';
import '../runtime/bodock_module_manager.dart';
import '../services/bodock_error_sanitizer.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_pen_dock_export.dart';
import 'bodock_pen_dock_file_saver_stub.dart'
    if (dart.library.html) 'bodock_pen_dock_file_saver_web.dart'
    if (dart.library.io) 'bodock_pen_dock_file_saver_io.dart';
import 'bodock_pen_dock_models.dart';

export 'bodock_pen_dock_export.dart';
export 'bodock_pen_dock_models.dart';

/// Callback signature for overriding file export saving (e.g. in tests).
typedef BodockPenExportSaver = Future<String?> Function({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
});

/// Active drawing tool in [BodockPenDockView].
enum BodockPenTool {
  pen,
  highlighter,
  partialEraser,
  line,
  rect,
  ellipse,
  arrow,
  laser,
}

class _BodockPenPaneState {
  _BodockPenPaneState({
    required this.controller,
    required this.ownsController,
  });

  BodockPenController controller;
  bool ownsController;
  BodockPenBackground background = BodockPenBackground.chalkboard;
  bool hadActiveStroke = false;
  int lastStrokeCount = 0;
  int lastPageCount = 1;
  final ValueNotifier<Size> canvasSizeNotifier = ValueNotifier<Size>(Size.zero);

  void syncCounts() {
    lastStrokeCount = controller.strokes.length;
    lastPageCount = controller.pageCount;
  }

  void dispose() {
    canvasSizeNotifier.dispose();
    if (ownsController) {
      controller.dispose();
    }
  }
}

class _LaserSample {
  _LaserSample({
    required this.position,
    required this.isBreak,
  });

  final Offset position;
  final bool isBreak;
  double ageMs = 0;
}

/// Native Flutter PenDock canvas & grouped capsule toolbar supporting:
/// - Freehand pen, highlighter, partial eraser
/// - Geometric shapes (line, rect, ellipse, arrow)
/// - Ephemeral fading laser pointer (~1.4s glow trail)
/// - 1 / 2 / 4 independent split-screen boards
/// - Multiple named save slots with automatic legacy migration
/// - Current/all-page PNG & SVG export (web download & desktop file save)
class BodockPenDockView extends StatefulWidget {
  const BodockPenDockView({
    super.key,
    this.manager,
    this.controller,
    this.autoLoad = true,
    this.autoSaveDebounce = const Duration(seconds: 2),
    this.exportSaver,
  });

  final BodockModuleManager? manager;
  final BodockPenController? controller;
  final bool autoLoad;
  final Duration autoSaveDebounce;
  final BodockPenExportSaver? exportSaver;

  /// BDK-R51-05 [X25]: test hook awaited after the saved slot is read and
  /// before the loaded document is applied. Lets widget tests simulate a slow
  /// SharedPreferences read while the user is already drawing.
  @visibleForTesting
  static Future<void> Function()? debugBeforeLoadApply;

  static const List<Color> paletteColors = <Color>[
    Color(0xFF1E293B), // 검정/슬레이트
    Color(0xFFFFFFFF), // 흰색
    Color(0xFFEF4444), // 빨강
    Color(0xFFF97316), // 주황
    Color(0xFFEAB308), // 노랑
    Color(0xFF22C55E), // 초록
    Color(0xFF3B82F6), // 파랑
    Color(0xFF8B5CF6), // 보라
  ];

  static const List<String> paletteNames = <String>[
    '검정',
    '흰색',
    '빨강',
    '주황',
    '노랑',
    '초록',
    '파랑',
    '보라',
  ];

  static const List<double> strokeWidths = <double>[3.0, 6.0, 12.0];
  static const List<String> strokeWidthLabels = <String>['얇게', '보통', '굵게'];

  /// Fade lifetime for laser pointer trail samples (within 1~2s requirement).
  static const double laserFadeDurationMs = 1400.0;

  @override
  State<BodockPenDockView> createState() => _BodockPenDockViewState();
}

class _BodockPenDockViewState extends State<BodockPenDockView> {
  static const int _kLaserTickMs = 33;

  late final List<_BodockPenPaneState> _panes;
  final List<VoidCallback> _paneListeners = <VoidCallback>[];

  BodockPenSplitMode _splitMode = BodockPenSplitMode.single;
  int _activePaneIndex = 0;
  BodockPenTool _tool = BodockPenTool.pen;

  // Shared ink color & width across all split panes.
  Color _sharedColor = const Color(0xFFFFFFFF);
  double _sharedStrokeWidth = BodockPenDockView.strokeWidths[1];

  // Auto-save & named save slots state.
  Timer? _autoSaveTimer;
  bool _isSaving = false;
  bool _isApplyingDocument = false;
  bool _isExporting = false;

  /// BDK-R51-05 [X25]: set as soon as the user changes the document before the
  /// startup load resolves, so a late saved document never overwrites strokes
  /// the user already drew on first open.
  bool _documentDirty = false;
  List<BodockPenSlotMeta> _slots = <BodockPenSlotMeta>[];
  BodockPenSlotMeta? _activeSlot;

  // Inline toast fallback when hosted outside ScaffoldMessenger (PR #92 fix).
  String? _inlineToastMessage;
  Timer? _inlineToastTimer;

  // Ephemeral laser pointer trail state (never saved, erased, or exported).
  final List<_LaserSample> _laserSamples = <_LaserSample>[];
  int _laserPaneIndex = 0;
  Offset? _laserHeadPosition;
  double _laserHeadAgeMs = 0;
  Timer? _laserTickTimer;

  _BodockPenPaneState get _activePane =>
      _panes[_activePaneIndex.clamp(0, _panes.length - 1)];

  BodockPenController get _activeController => _activePane.controller;

  @override
  void initState() {
    super.initState();
    _panes = List<_BodockPenPaneState>.generate(kBodockPenDockMaxPanes, (i) {
      final injected = i == 0 ? widget.controller : null;
      final ctrl = injected ?? BodockPenController();
      ctrl.highlighterWidthMultiplier = 4.0;
      ctrl.highlighterAlpha = 0x66;
      if (injected == null) {
        ctrl.colorValue = _sharedColor.toARGB32();
        ctrl.strokeWidth = _sharedStrokeWidth;
      } else {
        _sharedColor = Color(ctrl.colorValue);
        _sharedStrokeWidth = ctrl.strokeWidth;
      }
      final state = _BodockPenPaneState(
        controller: ctrl,
        ownsController: injected == null,
      )..syncCounts();
      return state;
    });

    for (var i = 0; i < _panes.length; i++) {
      final listener = () => _onPaneControllerChanged(i);
      _paneListeners.add(listener);
      _panes[i].controller.addListener(listener);
    }

    if (widget.autoLoad) {
      unawaited(_loadFromPrefs(showNotFoundMessage: false));
    } else {
      unawaited(_refreshSlotIndex());
    }
  }

  @override
  void didUpdateWidget(covariant BodockPenDockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final pane0 = _panes[0];
      pane0.controller.removeListener(_paneListeners[0]);
      if (pane0.ownsController) {
        pane0.controller.dispose();
      }
      final injected = widget.controller;
      pane0.ownsController = injected == null;
      pane0.controller = injected ?? BodockPenController();
      pane0.controller.highlighterWidthMultiplier = 4.0;
      pane0.controller.highlighterAlpha = 0x66;
      if (injected == null) {
        pane0.controller.colorValue = _sharedColor.toARGB32();
        pane0.controller.strokeWidth = _sharedStrokeWidth;
      }
      pane0.syncCounts();
      pane0.controller.addListener(_paneListeners[0]);
      _applyToolToController(pane0.controller, _tool);
      // BDK-R51-05 [X25]: a swapped controller carries a fresh document, so
      // clear the dirty flag left by the previous document/controller.
      _documentDirty = false;
    }
  }

  Future<void> _flushCapturedDocToPrefs(
    BodockPenDocument doc,
    BodockPenSlotMeta? currentSlot,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      if (currentSlot != null) {
        await store.overwriteSlot(currentSlot.id, doc);
      } else {
        await store.saveNewSlot(kBodockPenDockDefaultSlotName, doc);
      }
    } catch (err) {
      debugPrint('[BodockPenDockView] suppressed error: $err');
    }
  }

  @override
  void dispose() {
    final hadPendingAutoSave = _autoSaveTimer?.isActive ?? false;
    _autoSaveTimer?.cancel();
    if (hadPendingAutoSave && !_isSaving) {
      final pendingDoc = _captureDocument();
      final pendingSlot = _activeSlot;
      unawaited(_flushCapturedDocToPrefs(pendingDoc, pendingSlot));
    }
    _inlineToastTimer?.cancel();
    _laserTickTimer?.cancel();
    for (var i = 0; i < _panes.length; i++) {
      _panes[i].controller.removeListener(_paneListeners[i]);
      _panes[i].dispose();
    }
    super.dispose();
  }

  void _onPaneControllerChanged(int paneIndex) {
    if (_isApplyingDocument) return;
    final pane = _panes[paneIndex];
    final ctrl = pane.controller;
    final isDrawing = ctrl.activePoints != null;
    final currentCount = ctrl.strokes.length;
    final pageCount = ctrl.pageCount;

    final strokeFinished = pane.hadActiveStroke && !isDrawing;
    final structureChanged = !isDrawing &&
        (currentCount != pane.lastStrokeCount || pageCount != pane.lastPageCount);

    pane.hadActiveStroke = isDrawing;
    pane.lastStrokeCount = currentCount;
    pane.lastPageCount = pageCount;

    if (strokeFinished || structureChanged) {
      _scheduleAutoSave();
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _scheduleAutoSave() {
    _documentDirty = true;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(widget.autoSaveDebounce, () {
      unawaited(_saveToPrefs(showToast: false));
    });
  }

  void _applyToolToController(BodockPenController ctrl, BodockPenTool tool) {
    switch (tool) {
      case BodockPenTool.pen:
        ctrl.setPenMode(PenMode.pen);
      case BodockPenTool.highlighter:
        ctrl.setPenMode(PenMode.highlighter);
      case BodockPenTool.partialEraser:
        ctrl.setPenMode(PenMode.eraser);
      case BodockPenTool.line:
        ctrl.setShapeMode(BodockPenShapeType.line);
      case BodockPenTool.rect:
        ctrl.setShapeMode(BodockPenShapeType.rect);
      case BodockPenTool.ellipse:
        ctrl.setShapeMode(BodockPenShapeType.ellipse);
      case BodockPenTool.arrow:
        ctrl.setShapeMode(BodockPenShapeType.arrow);
      case BodockPenTool.laser:
        ctrl.setPenMode(PenMode.laser);
    }
  }

  void _selectTool(BodockPenTool tool) {
    if (tool != BodockPenTool.laser) {
      _clearLaser();
    }
    setState(() {
      _tool = tool;
    });
    for (final pane in _panes) {
      _applyToolToController(pane.controller, tool);
    }
  }

  void _selectColor(Color color) {
    _sharedColor = color;
    for (final pane in _panes) {
      pane.controller.colorValue = color.toARGB32();
    }
    if (_tool == BodockPenTool.partialEraser || _tool == BodockPenTool.laser) {
      _selectTool(BodockPenTool.pen);
    } else {
      setState(() {});
    }
  }

  void _selectWidth(double width) {
    _sharedStrokeWidth = width;
    for (final pane in _panes) {
      pane.controller.strokeWidth = width;
    }
    setState(() {});
  }

  void _setSplitMode(BodockPenSplitMode mode) {
    if (_splitMode == mode) return;
    _clearLaser();
    setState(() {
      _splitMode = mode;
      if (_activePaneIndex >= mode.paneCount) {
        _activePaneIndex = mode.paneCount - 1;
      }
    });
    _scheduleAutoSave();
  }

  void _setActivePane(int index) {
    if (index < 0 || index >= _splitMode.paneCount) return;
    if (_activePaneIndex == index) return;
    setState(() {
      _activePaneIndex = index;
    });
  }

  void _cycleBackground() {
    final pane = _activePane;
    setState(() {
      pane.background = switch (pane.background) {
        BodockPenBackground.white => BodockPenBackground.grid,
        BodockPenBackground.grid => BodockPenBackground.lined,
        BodockPenBackground.lined => BodockPenBackground.chalkboard,
        BodockPenBackground.chalkboard => BodockPenBackground.white,
      };
      if (pane.background == BodockPenBackground.chalkboard &&
          _sharedColor.toARGB32() == 0xFF1E293B) {
        _sharedColor = const Color(0xFFFFFFFF);
        for (final p in _panes) {
          p.controller.colorValue = 0xFFFFFFFF;
        }
      } else if (pane.background != BodockPenBackground.chalkboard &&
          _sharedColor.toARGB32() == 0xFFFFFFFF) {
        _sharedColor = const Color(0xFF1E293B);
        for (final p in _panes) {
          p.controller.colorValue = 0xFF1E293B;
        }
      }
    });
    _scheduleAutoSave();
  }

  // ---- Laser pointer trail helpers ----

  void _ensureLaserTicker() {
    if (_laserTickTimer != null && _laserTickTimer!.isActive) return;
    _laserTickTimer = Timer.periodic(
      const Duration(milliseconds: _kLaserTickMs),
      (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        var changed = false;
        if (_laserSamples.isNotEmpty) {
          for (final s in _laserSamples) {
            s.ageMs += _kLaserTickMs;
          }
          _laserSamples.removeWhere(
            (s) => s.ageMs >= BodockPenDockView.laserFadeDurationMs,
          );
          changed = true;
        }
        if (_laserHeadPosition != null) {
          _laserHeadAgeMs += _kLaserTickMs;
          if (_laserHeadAgeMs >= BodockPenDockView.laserFadeDurationMs) {
            _laserHeadPosition = null;
          }
          changed = true;
        }
        if (_laserSamples.isEmpty && _laserHeadPosition == null) {
          timer.cancel();
          _laserTickTimer = null;
        }
        if (changed && mounted) {
          setState(() {});
        }
      },
    );
  }

  void _addLaserPoint(int paneIndex, Offset pos, {required bool isBreak}) {
    if (_laserPaneIndex != paneIndex) {
      _laserSamples.clear();
      _laserPaneIndex = paneIndex;
    }
    _laserSamples.add(_LaserSample(position: pos, isBreak: isBreak));
    if (_laserSamples.length > 260) {
      _laserSamples.removeAt(0);
    }
    _laserHeadPosition = pos;
    _laserHeadAgeMs = 0;
    _ensureLaserTicker();
    if (mounted) {
      setState(() {});
    }
  }

  void _clearLaser() {
    _laserTickTimer?.cancel();
    _laserTickTimer = null;
    if (_laserSamples.isNotEmpty || _laserHeadPosition != null) {
      _laserSamples.clear();
      _laserHeadPosition = null;
      _laserHeadAgeMs = 0;
    }
  }

  // ---- Document serialization & multi-slot persistence ----

  BodockPenDocument _captureDocument() {
    final paneDocs = <BodockPenPaneDoc>[
      for (final pane in _panes)
        BodockPenPaneDoc(
          background: pane.background,
          currentPage: pane.controller.currentPage,
          pages: pane.controller.snapshotPages(),
        ),
    ];
    return BodockPenDocument(
      version: 2,
      splitMode: _splitMode,
      activePane: _activePaneIndex.clamp(0, _splitMode.paneCount - 1),
      panes: paneDocs,
    );
  }

  void _applyDocument(BodockPenDocument doc) {
    if (!mounted) return;
    _isApplyingDocument = true;
    try {
      final normalized = doc.normalizedPanes;
      for (var i = 0; i < _panes.length; i++) {
        final paneDoc = normalized[i];
        final pane = _panes[i];
        pane.background = paneDoc.background;
        pane.controller.loadPages(
          paneDoc.pages,
          currentPage: paneDoc.currentPage,
        );
        pane.syncCounts();
        pane.hadActiveStroke = false;
      }
      _splitMode = doc.splitMode;
      _activePaneIndex = doc.activePane.clamp(0, _splitMode.paneCount - 1);
      _clearLaser();
    } finally {
      _isApplyingDocument = false;
    }
    _documentDirty = false;
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _refreshSlotIndex() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final slots = await store.loadSlots();
      final activeId = store.getActiveSlotId();
      BodockPenSlotMeta? active;
      if (activeId != null) {
        for (final s in slots) {
          if (s.id == activeId) {
            active = s;
            break;
          }
        }
      }
      active ??= slots.isNotEmpty ? slots.first : null;
      if (mounted) {
        setState(() {
          _slots = slots;
          _activeSlot = active;
        });
      }
    } catch (err) {
      debugPrint('[BodockPenDockView] suppressed error: $err');
    }
  }

  Future<void> _saveToPrefs({required bool showToast}) async {
    if (showToast) {
      _autoSaveTimer?.cancel();
    }
    final activePageCount = _activeController.pageCount;
    if (_isSaving) {
      if (showToast && mounted) {
        final slotLabel = _activeSlot?.name ?? kBodockPenDockDefaultSlotName;
        _showSnack('"$slotLabel" 슬롯에 판서를 저장했습니다 ($activePageCount쪽)');
      }
      return;
    }
    _isSaving = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final doc = _captureDocument();

      BodockPenSlotMeta savedMeta;
      final currentSlot = _activeSlot;
      if (currentSlot != null) {
        savedMeta = await store.overwriteSlot(currentSlot.id, doc);
      } else {
        savedMeta = await store.saveNewSlot(kBodockPenDockDefaultSlotName, doc);
      }
      final updatedSlots = await store.loadSlots();
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          _activeSlot = savedMeta;
        });
      }
      if (showToast && mounted) {
        _showSnack(
          '"${savedMeta.name}" 슬롯에 판서를 저장했습니다 ($activePageCount쪽)',
        );
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] save to prefs failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (showToast && mounted) {
        _showSnack('판서 저장에 실패했습니다');
      }
    } finally {
      _isSaving = false;
    }
  }

  Future<void> _saveAsNewSlot(String rawName) async {
    _autoSaveTimer?.cancel();
    final name = rawName.trim().isEmpty
        ? '판서 ${_slots.length + 1}'
        : rawName.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final doc = _captureDocument();
      final meta = await store.saveNewSlot(name, doc);
      final updatedSlots = await store.loadSlots();
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          _activeSlot = meta;
        });
        _showSnack('새 슬롯 "${meta.name}"에 저장했습니다');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] saveAsNewSlot failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) _showSnack('새 슬롯 저장에 실패했습니다');
    }
  }

  Future<void> _loadSlotById(BodockPenSlotMeta meta) async {
    _autoSaveTimer?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final doc = await store.loadSlot(meta.id);
      if (doc == null) {
        if (mounted) _showSnack('슬롯 데이터를 찾을 수 없습니다');
        return;
      }
      await store.setActiveSlotId(meta.id);
      _applyDocument(doc);
      if (mounted) {
        setState(() => _activeSlot = meta);
        _showSnack('"${meta.name}" 슬롯을 불러왔습니다 (${_activeController.pageCount}쪽)');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] loadSlot failed for ${meta.id}: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) _showSnack('슬롯을 불러오지 못했습니다');
    }
  }

  Future<void> _overwriteSlotById(BodockPenSlotMeta meta) async {
    _autoSaveTimer?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final updated = await store.overwriteSlot(meta.id, _captureDocument());
      final updatedSlots = await store.loadSlots();
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          _activeSlot = updated;
        });
        _showSnack('"${updated.name}" 슬롯을 덮어썼습니다');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] overwriteSlot failed for ${meta.id}: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) _showSnack('슬롯 덮어쓰기에 실패했습니다');
    }
  }

  Future<void> _renameSlotById(BodockPenSlotMeta meta, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final updated = await store.renameSlot(meta.id, trimmed);
      if (updated == null) return;
      final updatedSlots = await store.loadSlots();
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          if (_activeSlot?.id == meta.id) {
            _activeSlot = updated;
          }
        });
        _showSnack('슬롯 이름을 "${updated.name}"(으)로 변경했습니다');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] renameSlot failed for ${meta.id}: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) _showSnack('슬롯 이름 변경에 실패했습니다');
    }
  }

  Future<void> _deleteSlotById(BodockPenSlotMeta meta) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final deleted = await store.deleteSlot(meta.id);
      if (!deleted) return;
      final updatedSlots = await store.loadSlots();
      final nextActiveId = store.getActiveSlotId();
      BodockPenSlotMeta? nextActive;
      if (nextActiveId != null) {
        for (final s in updatedSlots) {
          if (s.id == nextActiveId) {
            nextActive = s;
            break;
          }
        }
      }
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          _activeSlot = nextActive;
        });
        _showSnack('"${meta.name}" 슬롯을 삭제했습니다');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] deleteSlot failed for ${meta.id}: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) _showSnack('슬롯 삭제에 실패했습니다');
    }
  }

  Future<void> _loadFromPrefs({required bool showNotFoundMessage}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      final loaded = await store.loadActiveOrFallback();
      final updatedSlots = await store.loadSlots();
      if (mounted) {
        setState(() {
          _slots = updatedSlots;
          _activeSlot = loaded.meta;
        });
      }
      final doc = loaded.doc;
      if (doc == null) {
        if (showNotFoundMessage && mounted) {
          _showSnack('저장된 판서가 없습니다');
        }
        return;
      }
      final beforeApply = BodockPenDockView.debugBeforeLoadApply;
      if (beforeApply != null) {
        await beforeApply();
      }
      // BDK-R51-05 [X25]: the user already drew/changed the board while the
      // saved slot was loading — keep the user's strokes and skip the stale doc.
      if (!mounted || _documentDirty) return;
      _applyDocument(doc);
      if (showNotFoundMessage && mounted) {
        final label = loaded.meta?.name;
        final msg = label != null
            ? '"$label" 슬롯을 불러왔습니다 (${_activeController.pageCount}쪽)'
            : '저장된 판서를 불러왔습니다 (${_activeController.pageCount}쪽)';
        _showSnack(msg);
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] loadFromPrefs failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (showNotFoundMessage && mounted) {
        _showSnack('저장된 판서를 불러오지 못했습니다');
      }
    }
  }

  Future<void> _openSlotManagerDialog() async {
    await _refreshSlotIndex();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return _PenDockOwnedTextControllerScope(
          builder: (context, newNameController) => StatefulBuilder(
            builder: (context, setDialogState) {
              Future<void> refreshDialog() async {
                await _refreshSlotIndex();
                if (dialogContext.mounted) {
                  setDialogState(() {});
                }
              }

              return AlertDialog(
                key: const Key('pendock_slots_dialog'),
                backgroundColor: BodockSurfaceTokens.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: BodockSurfaceTokens.outline),
                ),
                title: Row(
                  children: [
                    const Icon(
                      Icons.bookmarks_rounded,
                      color: BodockSurfaceTokens.accent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '판서 슬롯 관리',
                      style: TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    if (_activeSlot != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.accent
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '활성: ${_activeSlot!.name}',
                          style: const TextStyle(
                            color: BodockSurfaceTokens.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                content: SizedBox(
                  width: 480,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('pendock_slot_save_new_input'),
                              controller: newNameController,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 13.5,
                              ),
                              decoration: InputDecoration(
                                hintText: '새 슬롯 이름 (예: 1교시 수학)',
                                hintStyle: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                  fontSize: 13,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                filled: true,
                                fillColor: BodockSurfaceTokens.surfaceAlt,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: BodockSurfaceTokens.outline,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            key: const Key('pendock_slot_save_new_btn'),
                            onPressed: () async {
                              final raw = newNameController.text;
                              await _saveAsNewSlot(raw);
                              if (!mounted) return;
                              newNameController.clear();
                              await refreshDialog();
                            },
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('새 슬롯 저장'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(color: BodockSurfaceTokens.outline, height: 1),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: _slots.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.symmetric(vertical: 28),
                                child: Center(
                                  child: Text(
                                    '저장된 슬롯이 없습니다.\n위 입력창에서 현재 판서를 새 슬롯으로 저장하세요.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: BodockSurfaceTokens.textSecondary,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: _slots.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final slot = _slots[index];
                                  final isActive = _activeSlot?.id == slot.id;
                                  final dt = DateTime.fromMillisecondsSinceEpoch(
                                    slot.updatedAtMs,
                                  );
                                  final ts =
                                      '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                                  return Container(
                                    key: Key('pendock_slot_item_${slot.id}'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isActive
                                          ? BodockSurfaceTokens.accent
                                              .withValues(alpha: 0.12)
                                          : BodockSurfaceTokens.surfaceAlt,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: isActive
                                            ? BodockSurfaceTokens.accent
                                                .withValues(alpha: 0.7)
                                            : BodockSurfaceTokens.outline,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      slot.name,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: BodockSurfaceTokens
                                                            .textPrimary,
                                                        fontSize: 13.5,
                                                        fontWeight: isActive
                                                            ? FontWeight.w800
                                                            : FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                  if (isActive) ...[
                                                    const SizedBox(width: 6),
                                                    const Text(
                                                      '활성',
                                                      style: TextStyle(
                                                        color: BodockSurfaceTokens
                                                            .accent,
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '${slot.splitCount}분할 · ${slot.pageCount}쪽 · $ts',
                                                style: const TextStyle(
                                                  color: BodockSurfaceTokens
                                                      .textSecondary,
                                                  fontSize: 11.5,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          key: Key('pendock_slot_load_${slot.id}'),
                                          tooltip: '불러오기',
                                          icon: const Icon(
                                            Icons.folder_open_rounded,
                                            size: 18,
                                            color:
                                                BodockSurfaceTokens.textPrimary,
                                          ),
                                          onPressed: () async {
                                            Navigator.of(dialogContext).pop();
                                            await _loadSlotById(slot);
                                          },
                                        ),
                                        IconButton(
                                          key: Key(
                                            'pendock_slot_overwrite_${slot.id}',
                                          ),
                                          tooltip: '현재 판서로 덮어쓰기',
                                          icon: const Icon(
                                            Icons.save_rounded,
                                            size: 18,
                                            color: BodockSurfaceTokens.accent,
                                          ),
                                          onPressed: () async {
                                            await _overwriteSlotById(slot);
                                            await refreshDialog();
                                          },
                                        ),
                                        IconButton(
                                          key: Key(
                                            'pendock_slot_rename_${slot.id}',
                                          ),
                                          tooltip: '이름 변경',
                                          icon: const Icon(
                                            Icons.edit_rounded,
                                            size: 17,
                                            color: BodockSurfaceTokens
                                                .textSecondary,
                                          ),
                                          onPressed: () async {
                                            final renamed =
                                                await _promptRenameSlot(
                                              dialogContext,
                                              slot.name,
                                            );
                                            if (renamed != null) {
                                              await _renameSlotById(
                                                slot,
                                                renamed,
                                              );
                                              await refreshDialog();
                                            }
                                          },
                                        ),
                                        IconButton(
                                          key: Key(
                                            'pendock_slot_delete_${slot.id}',
                                          ),
                                          tooltip: '삭제',
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 18,
                                            color: BodockSurfaceTokens.danger,
                                          ),
                                          onPressed: () async {
                                            await _deleteSlotById(slot);
                                            await refreshDialog();
                                          },
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('닫기'),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<String?> _promptRenameSlot(
    BuildContext context,
    String currentName,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (ctx) => _PenDockOwnedTextControllerScope(
        initialText: currentName,
        builder: (dialogCtx, ctrl) => AlertDialog(
          backgroundColor: BodockSurfaceTokens.surface,
          title: const Text(
            '슬롯 이름 변경',
            style: TextStyle(
              color: BodockSurfaceTokens.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: TextField(
            key: const Key('pendock_slot_rename_input'),
            controller: ctrl,
            autofocus: true,
            style: const TextStyle(color: BodockSurfaceTokens.textPrimary),
            decoration: const InputDecoration(
              hintText: '새 이름 입력',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('pendock_slot_rename_confirm'),
              onPressed: () {
                final v = ctrl.text.trim();
                Navigator.of(dialogCtx).pop(v.isEmpty ? null : v);
              },
              child: const Text('변경'),
            ),
          ],
        ),
      ),
    );
  }

  // ---- PNG & SVG Export ----

  String _exportBaseName() {
    final raw = _activeSlot?.name ?? 'pendock';
    final safe = raw
        .trim()
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return safe.isEmpty ? 'pendock' : safe;
  }

  Future<void> _handleExport(String action) async {
    if (_isExporting) return;
    _isExporting = true;
    try {
      final pane = _activePane;
      final ctrl = pane.controller;
      final measured = pane.canvasSizeNotifier.value;
      final w = measured.width > 1 ? measured.width : kBodockPenDefaultExportWidth;
      final h =
          measured.height > 1 ? measured.height : kBodockPenDefaultExportHeight;
      final base = _exportBaseName();
      final saver = widget.exportSaver ?? saveBodockPenExportFile;

      late Uint8List bytes;
      late String fileName;
      late String mimeType;
      late String label;

      switch (action) {
        case 'png_current':
          bytes = await renderBodockPenPagePng(
            strokes: ctrl.strokes,
            background: pane.background,
            width: w,
            height: h,
            highlighterAlpha: ctrl.highlighterAlpha,
          );
          fileName = '${base}_p${ctrl.currentPage + 1}.png';
          mimeType = 'image/png';
          label = '현재 페이지 PNG';
        case 'png_all':
          bytes = await renderBodockPenAllPagesPng(
            pages: ctrl.snapshotPages(),
            background: pane.background,
            width: w,
            height: h,
            highlighterAlpha: ctrl.highlighterAlpha,
          );
          fileName = '${base}_all_${ctrl.pageCount}p.png';
          mimeType = 'image/png';
          label = '전체 페이지 PNG';
        case 'svg_current':
          final svg = buildBodockPenPageSvg(
            strokes: ctrl.strokes,
            background: pane.background,
            width: w,
            height: h,
            highlighterAlpha: ctrl.highlighterAlpha,
            title: '$base - ${ctrl.currentPage + 1}쪽',
          );
          bytes = Uint8List.fromList(utf8.encode(svg));
          fileName = '${base}_p${ctrl.currentPage + 1}.svg';
          mimeType = 'image/svg+xml;charset=utf-8';
          label = '현재 페이지 SVG';
        case 'svg_all':
          final svg = buildBodockPenAllPagesSvg(
            pages: ctrl.snapshotPages(),
            background: pane.background,
            width: w,
            height: h,
            highlighterAlpha: ctrl.highlighterAlpha,
            title: '$base - 전체 ${ctrl.pageCount}쪽',
          );
          bytes = Uint8List.fromList(utf8.encode(svg));
          fileName = '${base}_all_${ctrl.pageCount}p.svg';
          mimeType = 'image/svg+xml;charset=utf-8';
          label = '전체 페이지 SVG';
        default:
          return;
      }

      final saved = await saver(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
      );
      if (!mounted) return;
      if (saved != null) {
        _showSnack('$label 내보내기 완료: $fileName');
      } else {
        _showSnack('이 환경에서는 파일 내보내기를 지원하지 않습니다');
      }
    } catch (e) {
      debugPrint(
        '[BodockPenDockView] export failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) {
        _showSnack('내보내기에 실패했습니다');
      }
    } finally {
      _isExporting = false;
    }
  }

  void _showSnack(String message) {
    final scaffold = Scaffold.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (scaffold != null && messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      return;
    }
    // Fallback inline toast when hosted outside a Scaffold / ScaffoldMessenger.
    _inlineToastTimer?.cancel();
    setState(() => _inlineToastMessage = message);
    _inlineToastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _inlineToastMessage = null);
      }
    });
  }

  String _toolLabel(BodockPenTool tool) => switch (tool) {
        BodockPenTool.pen => '펜',
        BodockPenTool.highlighter => '형광펜',
        BodockPenTool.partialEraser => '지우개',
        BodockPenTool.line => '선',
        BodockPenTool.rect => '사각형',
        BodockPenTool.ellipse => '원',
        BodockPenTool.arrow => '화살표',
        BodockPenTool.laser => '레이저',
      };

  Future<void> _confirmAndClearActivePage() async {
    final ctrl = _activeController;
    if (ctrl.strokes.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('pendock_clear_confirm_dialog'),
        backgroundColor: BodockSurfaceTokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
        title: const Text(
          '현재 페이지 지우기',
          style: TextStyle(
            color: BodockSurfaceTokens.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: const Text(
          '현재 페이지의 판서를 모두 지울까요?',
          style: TextStyle(
            color: BodockSurfaceTokens.textPrimary,
            fontSize: 13.5,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('pendock_clear_cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('pendock_clear_confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      ctrl.clear();
    }
  }

  Widget _toolbarGroup(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockSurfaceTokens.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  Widget _toolButton({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool active = false,
    String? label,
  }) {
    final enabled = onPressed != null;
    final bg = active
        ? BodockSurfaceTokens.accent.withValues(alpha: 0.18)
        : Colors.transparent;
    final fg = active
        ? BodockSurfaceTokens.accent
        : (enabled
            ? BodockSurfaceTokens.textPrimary
            : BodockSurfaceTokens.textSecondary.withValues(alpha: 0.55));

    return Tooltip(
      message: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 46),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: active
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.6)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(10),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 19, color: fg),
                  if (label != null) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      label,
                      style: TextStyle(
                        color: fg,
                        fontSize: 10,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    final pane = _activePane;
    final ctrl = pane.controller;
    final currentPage = ctrl.currentPage + 1;
    final pageCount = ctrl.pageCount;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          bottom: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 5,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // 1. Drawing tools group (Pen, Highlighter, Eraser, Laser)
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_tool_pen'),
              icon: Icons.edit_rounded,
              tooltip: '펜',
              label: '펜',
              active: _tool == BodockPenTool.pen,
              onPressed: () => _selectTool(BodockPenTool.pen),
            ),
            _toolButton(
              key: const Key('pendock_tool_highlighter'),
              icon: Icons.border_color_rounded,
              tooltip: '형광펜',
              label: '형광펜',
              active: _tool == BodockPenTool.highlighter,
              onPressed: () => _selectTool(BodockPenTool.highlighter),
            ),
            _toolButton(
              key: const Key('pendock_tool_eraser'),
              icon: Icons.auto_fix_normal_rounded,
              tooltip: '부분지우개',
              label: '지우개',
              active: _tool == BodockPenTool.partialEraser,
              onPressed: () => _selectTool(BodockPenTool.partialEraser),
            ),
            _toolButton(
              key: const Key('pendock_tool_laser'),
              icon: Icons.flare_rounded,
              tooltip: '레이저 포인터 (잠시 빛나고 사라짐)',
              label: '레이저',
              active: _tool == BodockPenTool.laser,
              onPressed: () => _selectTool(BodockPenTool.laser),
            ),
          ]),

          // 2. Shape tools group (Line, Rect, Ellipse, Arrow)
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_tool_line'),
              icon: Icons.horizontal_rule_rounded,
              tooltip: '직선',
              label: '선',
              active: _tool == BodockPenTool.line,
              onPressed: () => _selectTool(BodockPenTool.line),
            ),
            _toolButton(
              key: const Key('pendock_tool_rect'),
              icon: Icons.crop_square_rounded,
              tooltip: '사각형',
              label: '사각',
              active: _tool == BodockPenTool.rect,
              onPressed: () => _selectTool(BodockPenTool.rect),
            ),
            _toolButton(
              key: const Key('pendock_tool_ellipse'),
              icon: Icons.circle_outlined,
              tooltip: '원/타원',
              label: '원',
              active: _tool == BodockPenTool.ellipse,
              onPressed: () => _selectTool(BodockPenTool.ellipse),
            ),
            _toolButton(
              key: const Key('pendock_tool_arrow'),
              icon: Icons.arrow_right_alt_rounded,
              tooltip: '화살표',
              label: '화살표',
              active: _tool == BodockPenTool.arrow,
              onPressed: () => _selectTool(BodockPenTool.arrow),
            ),
          ]),

          // 3. Undo / Redo / Clear group
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_tool_undo'),
              icon: Icons.undo_rounded,
              tooltip: '실행 취소',
              label: '취소',
              onPressed: ctrl.canUndo ? ctrl.undo : null,
            ),
            _toolButton(
              key: const Key('pendock_tool_redo'),
              icon: Icons.redo_rounded,
              tooltip: '다시 실행',
              label: '다시',
              onPressed: ctrl.canRedo ? ctrl.redo : null,
            ),
            _toolButton(
              key: const Key('pendock_tool_clear'),
              icon: Icons.delete_sweep_rounded,
              tooltip: '현재 페이지 전체 지우기',
              label: '지우기',
              onPressed: ctrl.strokes.isEmpty
                  ? null
                  : () => unawaited(_confirmAndClearActivePage()),
            ),
          ]),

          // 4. 8-color palette group
          _toolbarGroup([
            for (var i = 0; i < BodockPenDockView.paletteColors.length; i++)
              _buildColorSwatch(i, BodockPenDockView.paletteColors[i]),
          ]),

          // 5. 3 stroke widths group
          _toolbarGroup([
            for (var i = 0; i < BodockPenDockView.strokeWidths.length; i++)
              _buildWidthButton(i, BodockPenDockView.strokeWidths[i]),
          ]),

          // 6. Split-screen layout group (1 / 2 / 4)
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_split_1'),
              icon: Icons.crop_landscape_rounded,
              tooltip: '1분할 칠판',
              label: '1분할',
              active: _splitMode == BodockPenSplitMode.single,
              onPressed: () => _setSplitMode(BodockPenSplitMode.single),
            ),
            _toolButton(
              key: const Key('pendock_split_2'),
              icon: Icons.vertical_split_rounded,
              tooltip: '2분할 칠판 (좌/우)',
              label: '2분할',
              active: _splitMode == BodockPenSplitMode.split2,
              onPressed: () => _setSplitMode(BodockPenSplitMode.split2),
            ),
            _toolButton(
              key: const Key('pendock_split_4'),
              icon: Icons.grid_view_rounded,
              tooltip: '4분할 칠판 (2×2)',
              label: '4분할',
              active: _splitMode == BodockPenSplitMode.split4,
              onPressed: () => _setSplitMode(BodockPenSplitMode.split4),
            ),
          ]),

          // 7. Background & Page navigation group (operates on active pane)
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_bg_toggle'),
              icon: switch (pane.background) {
                BodockPenBackground.white => Icons.crop_square_rounded,
                BodockPenBackground.grid => Icons.grid_on_rounded,
                BodockPenBackground.lined => Icons.format_align_justify_rounded,
                BodockPenBackground.chalkboard => Icons.dashboard_rounded,
              },
              tooltip: '배경 전환 (흰색/모눈/줄노트/칠판)',
              label: bodockPenBackgroundLabel(pane.background),
              onPressed: _cycleBackground,
            ),
            _toolButton(
              key: const Key('pendock_page_prev'),
              icon: Icons.chevron_left_rounded,
              tooltip: '이전 페이지',
              onPressed: ctrl.currentPage > 0
                  ? () => ctrl.setPage(ctrl.currentPage - 1)
                  : null,
            ),
            Container(
              key: const Key('pendock_page_indicator'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: BodockSurfaceTokens.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BodockSurfaceTokens.outline),
              ),
              child: Text(
                '$currentPage/$pageCount',
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            _toolButton(
              key: const Key('pendock_page_next'),
              icon: Icons.chevron_right_rounded,
              tooltip: '다음 페이지',
              onPressed: ctrl.currentPage < pageCount - 1
                  ? () => ctrl.setPage(ctrl.currentPage + 1)
                  : null,
            ),
            _toolButton(
              key: const Key('pendock_page_add'),
              icon: Icons.note_add_rounded,
              tooltip: '페이지 추가',
              label: '추가',
              onPressed: ctrl.addPage,
            ),
          ]),

          // 8. Slots / Save / Load / Export group
          _toolbarGroup([
            InkWell(
              key: const Key('pendock_active_slot_chip'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => unawaited(_openSlotManagerDialog()),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                constraints: const BoxConstraints(maxWidth: 112),
                decoration: BoxDecoration(
                  color: BodockSurfaceTokens.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _activeSlot != null
                        ? BodockSurfaceTokens.accent.withValues(alpha: 0.6)
                        : BodockSurfaceTokens.outline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bookmark_rounded,
                      size: 14,
                      color: _activeSlot != null
                          ? BodockSurfaceTokens.accent
                          : BodockSurfaceTokens.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        _activeSlot?.name ?? '기본',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _toolButton(
              key: const Key('pendock_slots_btn'),
              icon: Icons.bookmarks_rounded,
              tooltip: '저장 슬롯 관리',
              label: '슬롯',
              onPressed: () => unawaited(_openSlotManagerDialog()),
            ),
            _toolButton(
              key: const Key('pendock_save'),
              icon: Icons.save_rounded,
              tooltip: '활성 슬롯에 저장',
              label: '저장',
              onPressed: () => unawaited(_saveToPrefs(showToast: true)),
            ),
            _toolButton(
              key: const Key('pendock_load'),
              icon: Icons.folder_open_rounded,
              tooltip: '저장된 판서 불러오기',
              label: '불러오기',
              onPressed: () =>
                  unawaited(_loadFromPrefs(showNotFoundMessage: true)),
            ),
            PopupMenuButton<String>(
              key: const Key('pendock_export_menu'),
              tooltip: 'PNG / SVG 내보내기',
              onSelected: (value) => unawaited(_handleExport(value)),
              color: BodockSurfaceTokens.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: BodockSurfaceTokens.outline),
              ),
              itemBuilder: (_) => const [
                PopupMenuItem<String>(
                  key: Key('pendock_export_png_current'),
                  value: 'png_current',
                  child: Row(
                    children: [
                      Icon(Icons.image_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('현재 페이지 PNG'),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  key: Key('pendock_export_png_all'),
                  value: 'png_all',
                  child: Row(
                    children: [
                      Icon(Icons.collections_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('전체 페이지 PNG'),
                    ],
                  ),
                ),
                PopupMenuDivider(),
                PopupMenuItem<String>(
                  key: Key('pendock_export_svg_current'),
                  value: 'svg_current',
                  child: Row(
                    children: [
                      Icon(Icons.polyline_rounded, size: 18),
                      SizedBox(width: 8),
                      Text('현재 페이지 SVG'),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  key: Key('pendock_export_svg_all'),
                  value: 'svg_all',
                  child: Row(
                    children: [
                      Icon(Icons.layers_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('전체 페이지 SVG'),
                    ],
                  ),
                ),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 46),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.download_rounded,
                        size: 19,
                        color: BodockSurfaceTokens.textPrimary,
                      ),
                      SizedBox(height: 1.5),
                      Text(
                        '내보내기',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildColorSwatch(int index, Color color) {
    final selected = _sharedColor.toARGB32() == color.toARGB32() &&
        _tool != BodockPenTool.partialEraser &&
        _tool != BodockPenTool.laser;
    final name = index < BodockPenDockView.paletteNames.length
        ? BodockPenDockView.paletteNames[index]
        : '색상 ${index + 1}';
    return Tooltip(
      message: name,
      child: SizedBox(
        width: 38,
        height: 46,
        child: InkWell(
          key: Key('pendock_color_$index'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => _selectColor(color),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: selected ? 24 : 20,
              height: selected ? 24 : 20,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.outline,
                  width: selected ? 2.6 : 1.2,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color:
                              BodockSurfaceTokens.accent.withValues(alpha: 0.4),
                          blurRadius: 6,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWidthButton(int index, double width) {
    final selected = (_sharedStrokeWidth - width).abs() < 0.01;
    final dotSize = 6.0 + index * 4.5;
    final label = index < BodockPenDockView.strokeWidthLabels.length
        ? BodockPenDockView.strokeWidthLabels[index]
        : '${index + 1}단계';
    return Tooltip(
      message: '굵기 $label (${width.toInt()}px)',
      child: SizedBox(
        width: 42,
        height: 46,
        child: Material(
          color: selected
              ? BodockSurfaceTokens.accent.withValues(alpha: 0.18)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.6)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            key: Key('pendock_width_$index'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _selectWidth(width),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  height: 18,
                  child: Center(
                    child: Container(
                      width: dotSize,
                      height: dotSize,
                      decoration: BoxDecoration(
                        color: selected
                            ? BodockSurfaceTokens.accent
                            : BodockSurfaceTokens.textPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 1.5),
                Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? BodockSurfaceTokens.accent
                        : BodockSurfaceTokens.textSecondary,
                    fontSize: 9.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPaneCanvas(int index) {
    final pane = _panes[index];
    final ctrl = pane.controller;
    final isActive = index == _activePaneIndex;
    final isSplit = _splitMode != BodockPenSplitMode.single;
    final bgColor = bodockPenBackgroundFillColor(pane.background);
    final showLaserHere = _tool == BodockPenTool.laser ||
        (_laserPaneIndex == index &&
            (_laserSamples.isNotEmpty || _laserHeadPosition != null));

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setActivePane(index),
      child: Container(
        key: Key('pendock_pane_$index'),
        decoration: isSplit
            ? BoxDecoration(
                border: Border.all(
                  color: isActive
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.outline,
                  width: isActive ? 2.2 : 1.0,
                ),
              )
            : null,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final measured = constraints.biggest;
            if (measured.width > 0 &&
                measured.height > 0 &&
                measured != pane.canvasSizeNotifier.value) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && pane.canvasSizeNotifier.value != measured) {
                  pane.canvasSizeNotifier.value = measured;
                }
              });
            }
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: bgColor),
                  if (pane.background == BodockPenBackground.grid)
                    const IgnorePointer(
                      child: CustomPaint(
                        painter: _BodockPenGridPainter(),
                      ),
                    ),
                  if (pane.background == BodockPenBackground.lined)
                    const IgnorePointer(
                      child: CustomPaint(
                        painter: _BodockPenLinedPainter(),
                      ),
                    ),
                  BodockNativePenEngine(
                    key: isActive
                        ? const Key('pendock_canvas')
                        : Key('pendock_canvas_pane_$index'),
                    controller: ctrl,
                    backgroundColor: Colors.transparent,
                  ),
                  if (showLaserHere && _laserPaneIndex == index)
                    IgnorePointer(
                      child: CustomPaint(
                        key: const Key('pendock_laser_overlay'),
                        painter: _BodockLaserTrailPainter(
                          samples: List<_LaserSample>.unmodifiable(_laserSamples),
                          headPosition: _laserHeadPosition,
                          headAgeMs: _laserHeadAgeMs,
                          fadeDurationMs: BodockPenDockView.laserFadeDurationMs,
                        ),
                      ),
                    ),
                  if (_tool == BodockPenTool.laser)
                    GestureDetector(
                      key: Key('pendock_laser_surface_$index'),
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) {
                        _setActivePane(index);
                        _addLaserPoint(index, d.localPosition, isBreak: true);
                      },
                      onPanStart: (d) {
                        _setActivePane(index);
                        _addLaserPoint(index, d.localPosition, isBreak: true);
                      },
                      onPanUpdate: (d) =>
                          _addLaserPoint(index, d.localPosition, isBreak: false),
                    ),
                  if (isSplit)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? BodockSurfaceTokens.accent
                                : BodockSurfaceTokens.bg.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: isActive
                                  ? BodockSurfaceTokens.accent
                                  : BodockSurfaceTokens.outline,
                            ),
                          ),
                          child: Text(
                            '칠판 ${index + 1} · ${ctrl.currentPage + 1}/${ctrl.pageCount}',
                            style: TextStyle(
                              color: isActive
                                  ? BodockSurfaceTokens.onAccent
                                  : BodockSurfaceTokens.textPrimary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBoardArea() {
    switch (_splitMode) {
      case BodockPenSplitMode.single:
        return _buildPaneCanvas(0);
      case BodockPenSplitMode.split2:
        return Row(
          children: [
            Expanded(child: _buildPaneCanvas(0)),
            const VerticalDivider(
              width: 2,
              thickness: 2,
              color: BodockSurfaceTokens.outline,
            ),
            Expanded(child: _buildPaneCanvas(1)),
          ],
        );
      case BodockPenSplitMode.split4:
        return Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _buildPaneCanvas(0)),
                  const VerticalDivider(
                    width: 2,
                    thickness: 2,
                    color: BodockSurfaceTokens.outline,
                  ),
                  Expanded(child: _buildPaneCanvas(1)),
                ],
              ),
            ),
            const Divider(
              height: 2,
              thickness: 2,
              color: BodockSurfaceTokens.outline,
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _buildPaneCanvas(2)),
                  const VerticalDivider(
                    width: 2,
                    thickness: 2,
                    color: BodockSurfaceTokens.outline,
                  ),
                  Expanded(child: _buildPaneCanvas(3)),
                ],
              ),
            ),
          ],
        );
    }
  }

  Widget _buildPageThumbBar() {
    final pane = _activePane;
    final ctrl = pane.controller;
    final bgColor = bodockPenBackgroundFillColor(pane.background);
    final pageCount = ctrl.pageCount;
    final currentPage = ctrl.currentPage;

    return Container(
      key: const Key('pendock_page_thumb_bar'),
      height: 86,
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          top: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: ValueListenableBuilder<Size>(
        valueListenable: pane.canvasSizeNotifier,
        builder: (context, canvasSize, _) {
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            itemCount: pageCount + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == pageCount) {
                return Tooltip(
                  message: '페이지 추가',
                  child: Material(
                    color: BodockSurfaceTokens.surfaceAlt,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(
                        color: BodockSurfaceTokens.outline,
                      ),
                    ),
                    child: InkWell(
                      key: const Key('pendock_page_thumb_add'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: ctrl.addPage,
                      child: const SizedBox(
                        width: 86,
                        height: 68,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: BodockSurfaceTokens.accent,
                            ),
                            SizedBox(height: 2),
                            Text(
                              '페이지 추가',
                              style: TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }

              final isActive = index == currentPage;
              final pageStrokes = ctrl.strokesOfPage(index);
              return SizedBox(
                width: 98,
                height: 68,
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isActive
                          ? BodockSurfaceTokens.accent
                          : BodockSurfaceTokens.outline,
                      width: isActive ? 2.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      InkWell(
                        key: Key('pendock_page_thumb_$index'),
                        onTap: () => ctrl.setPage(index),
                        child: CustomPaint(
                          painter: _BodockPenThumbPainter(
                            strokes: pageStrokes,
                            backgroundColor: bgColor,
                            canvasSize: canvasSize,
                            highlighterAlpha: ctrl.highlighterAlpha,
                          ),
                          size: Size.infinite,
                        ),
                      ),
                      Positioned(
                        left: 5,
                        bottom: 4,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? BodockSurfaceTokens.accent
                                  : BodockSurfaceTokens.bg
                                      .withValues(alpha: 0.78),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: isActive
                                    ? BodockSurfaceTokens.onAccent
                                    : BodockSurfaceTokens.textPrimary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (isActive && pageCount > 1)
                        Positioned(
                          right: 3,
                          top: 3,
                          child: Tooltip(
                            message: '현재 페이지 삭제',
                            child: Material(
                              color: BodockSurfaceTokens.bg
                                  .withValues(alpha: 0.85),
                              shape: const CircleBorder(),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: Key('pendock_page_delete_$index'),
                                onTap: () => ctrl.removePage(index),
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 13,
                                    color: BodockSurfaceTokens.danger,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activePane = _activePane;
    final activeCtrl = activePane.controller;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          _buildToolbar(),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildBoardArea(),
                if (_inlineToastMessage != null)
                  Positioned(
                    left: 16,
                    bottom: 14,
                    child: IgnorePointer(
                      child: Container(
                        key: const Key('pendock_inline_toast'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: BodockSurfaceTokens.accent
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        child: Text(
                          _inlineToastMessage!,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  right: 16,
                  bottom: 14,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.bg.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: BodockSurfaceTokens.outline,
                        ),
                      ),
                      child: Text(
                        '${_toolLabel(_tool)} · ${bodockPenBackgroundLabel(activePane.background)} · ${_splitMode.label} · ${activeCtrl.currentPage + 1}/${activeCtrl.pageCount}',
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _buildPageThumbBar(),
        ],
      ),
    );
  }
}

class _BodockPenGridPainter extends CustomPainter {
  const _BodockPenGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const step = 32.0;
    final paint = Paint()
      ..color = const Color(0xFFCBD5E1).withValues(alpha: 0.55)
      ..strokeWidth = 1.0;

    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BodockPenGridPainter oldDelegate) => false;
}

class _BodockPenLinedPainter extends CustomPainter {
  const _BodockPenLinedPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const step = 36.0;
    final linePaint = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.42)
      ..strokeWidth = 1.0;
    final marginPaint = Paint()
      ..color = const Color(0xFFEF4444).withValues(alpha: 0.35)
      ..strokeWidth = 1.2;

    for (double y = step; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    if (size.width > 96) {
      canvas.drawLine(const Offset(72, 0), Offset(72, size.height), marginPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BodockPenLinedPainter oldDelegate) => false;
}

class _BodockLaserTrailPainter extends CustomPainter {
  const _BodockLaserTrailPainter({
    required this.samples,
    required this.headPosition,
    required this.headAgeMs,
    required this.fadeDurationMs,
  });

  final List<_LaserSample> samples;
  final Offset? headPosition;
  final double headAgeMs;
  final double fadeDurationMs;

  static const Color _laserColor = Color(0xFFFF2A6D);

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 1; i < samples.length; i++) {
      final prev = samples[i - 1];
      final curr = samples[i];
      if (curr.isBreak) continue;
      final alpha = (1.0 - curr.ageMs / fadeDurationMs).clamp(0.0, 1.0);
      if (alpha <= 0.01) continue;

      final glowPaint = Paint()
        ..color = _laserColor.withValues(alpha: alpha * 0.55)
        ..strokeWidth = 10.0 * (0.4 + 0.6 * alpha)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final corePaint = Paint()
        ..color = Colors.white.withValues(alpha: alpha * 0.9)
        ..strokeWidth = 3.2 * (0.4 + 0.6 * alpha)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(prev.position, curr.position, glowPaint);
      canvas.drawLine(prev.position, curr.position, corePaint);
    }

    final head = headPosition;
    if (head != null) {
      final alpha = (1.0 - headAgeMs / fadeDurationMs).clamp(0.0, 1.0);
      if (alpha > 0.01) {
        canvas.drawCircle(
          head,
          16.0,
          Paint()..color = _laserColor.withValues(alpha: alpha * 0.35),
        );
        canvas.drawCircle(
          head,
          9.0,
          Paint()..color = _laserColor.withValues(alpha: alpha * 0.92),
        );
        canvas.drawCircle(
          head,
          4.0,
          Paint()..color = Colors.white.withValues(alpha: alpha),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BodockLaserTrailPainter oldDelegate) => true;
}

class _BodockPenThumbPainter extends CustomPainter {
  const _BodockPenThumbPainter({
    required this.strokes,
    required this.backgroundColor,
    required this.canvasSize,
    this.highlighterAlpha = 0x66,
  });

  final List<BodockPenStroke> strokes;
  final Color backgroundColor;
  final Size canvasSize;
  final int highlighterAlpha;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = backgroundColor,
    );
    if (strokes.isEmpty || size.width <= 0 || size.height <= 0) return;

    double srcW = canvasSize.width;
    double srcH = canvasSize.height;
    if (srcW <= 1 || srcH <= 1) {
      double maxX = 100;
      double maxY = 100;
      for (final s in strokes) {
        for (final pt in s.points) {
          if (pt.dx > maxX) maxX = pt.dx;
          if (pt.dy > maxY) maxY = pt.dy;
        }
      }
      srcW = maxX + 16;
      srcH = maxY + 16;
    }

    const pad = 4.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final scale = math.min(availW / srcW, availH / srcH);
    final offsetX = pad + (availW - srcW * scale) / 2;
    final offsetY = pad + (availH - srcH * scale) / 2;

    canvas.saveLayer(Offset.zero & size, Paint());
    for (final stroke in strokes) {
      final pts = stroke.points;
      if (pts.isEmpty) continue;
      final baseColor = Color(stroke.colorValue);
      final effectiveColor = stroke.isEraser
          ? Colors.transparent
          : (stroke.isHighlighter
              ? baseColor.withAlpha(highlighterAlpha)
              : baseColor);
      final scaledWidth = (stroke.strokeWidth * scale).clamp(0.8, 6.0);
      final paint = Paint()
        ..color = effectiveColor
        ..blendMode = stroke.isEraser ? BlendMode.clear : BlendMode.srcOver
        ..strokeWidth = scaledWidth
        ..strokeCap = stroke.isHighlighter ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      final shape = stroke.shapeType;
      if (shape != null) {
        final start = Offset(
          offsetX + pts.first.dx * scale,
          offsetY + pts.first.dy * scale,
        );
        final end = Offset(
          offsetX + pts.last.dx * scale,
          offsetY + pts.last.dy * scale,
        );
        paintBodockPenShape(
          canvas,
          shape,
          start,
          end,
          paint,
          strokeWidth: scaledWidth,
        );
        continue;
      }

      if (pts.length == 1) {
        final p = Offset(
          offsetX + pts.first.dx * scale,
          offsetY + pts.first.dy * scale,
        );
        canvas.drawCircle(
          p,
          math.max(0.8, scaledWidth / 2),
          paint..style = PaintingStyle.fill,
        );
        continue;
      }

      final path = Path()
        ..moveTo(offsetX + pts.first.dx * scale, offsetY + pts.first.dy * scale);
      for (var i = 1; i < pts.length; i++) {
        final prev = pts[i - 1];
        final curr = pts[i];
        final px = offsetX + prev.dx * scale;
        final py = offsetY + prev.dy * scale;
        final mx = offsetX + ((prev.dx + curr.dx) / 2) * scale;
        final my = offsetY + ((prev.dy + curr.dy) / 2) * scale;
        path.quadraticBezierTo(px, py, mx, my);
      }
      final last = pts.last;
      path.lineTo(offsetX + last.dx * scale, offsetY + last.dy * scale);
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BodockPenThumbPainter oldDelegate) {
    return oldDelegate.strokes != strokes ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.canvasSize != canvasSize ||
        oldDelegate.highlighterAlpha != highlighterAlpha;
  }
}

class _PenDockOwnedTextControllerScope extends StatefulWidget {
  const _PenDockOwnedTextControllerScope({
    required this.builder,
    this.initialText = '',
  });

  final String initialText;
  final Widget Function(BuildContext context, TextEditingController controller)
      builder;

  @override
  State<_PenDockOwnedTextControllerScope> createState() =>
      _PenDockOwnedTextControllerScopeState();
}

class _PenDockOwnedTextControllerScopeState
    extends State<_PenDockOwnedTextControllerScope> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
