import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Shared state-based registry for active modal overlays (e.g. TBP viewer dialog)
/// so sub-window Escape handlers never close the host CloudDock window while a
/// modal overlay owns Escape or is finishing its close frame.
class BodockModalOverlayRegistry {
  BodockModalOverlayRegistry();

  static final BodockModalOverlayRegistry instance =
      BodockModalOverlayRegistry();

  final Set<Object> _activeTokens = <Object>{};
  final ValueNotifier<int> activeCount = ValueNotifier<int>(0);

  /// True while a token release is deferred through the end of the current frame
  /// so any same-frame / bubbling Escape event still sees Escape as blocked.
  bool _releaseFrameGuard = false;

  /// Whether at least one modal overlay is currently active.
  bool get hasActiveOverlay => _activeTokens.isNotEmpty;

  /// Whether sub-window Escape close should be suppressed right now.
  bool get isEscapeBlocked => _activeTokens.isNotEmpty || _releaseFrameGuard;

  /// Acquires an ownership token for a modal overlay.
  Object acquire() {
    final token = Object();
    _activeTokens.add(token);
    activeCount.value = _activeTokens.length;
    return token;
  }

  /// Releases a previously acquired ownership token.
  ///
  /// When [deferThroughCurrentFrame] is true (default), Escape remains blocked
  /// until the current frame finishes so duplicate or bubbling Escape events
  /// from the closing modal cannot close the underlying sub-window.
  void release(Object token, {bool deferThroughCurrentFrame = true}) {
    final removed = _activeTokens.remove(token);
    activeCount.value = _activeTokens.length;
    if (!removed || !deferThroughCurrentFrame) {
      return;
    }
    _releaseFrameGuard = true;
    void clearGuard() {
      _releaseFrameGuard = false;
    }

    try {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        clearGuard();
      });
      SchedulerBinding.instance.scheduleFrame();
    } catch (_) {
      // Fallback for non-binding unit tests.
      Future<void>.microtask(clearGuard);
    }
  }

  /// Resets all tokens and guards (intended for unit/widget tests).
  @visibleForTesting
  void resetForTest() {
    _activeTokens.clear();
    _releaseFrameGuard = false;
    activeCount.value = 0;
  }
}
