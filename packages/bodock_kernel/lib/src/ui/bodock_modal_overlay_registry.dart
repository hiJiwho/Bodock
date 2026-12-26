import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Shared state-based registry for active modal overlays (e.g. TBP viewer dialog)
/// so sub-window Escape handlers never close the host CloudDock window while a
/// modal overlay owns Escape or is finishing its close transition.
class BodockModalOverlayRegistry {
  BodockModalOverlayRegistry();

  static final BodockModalOverlayRegistry instance =
      BodockModalOverlayRegistry();

  /// Default post-close Escape suppression window so delayed or duplicate
  /// Escape key events arriving after WebView2 focus reclaim cannot close the
  /// underlying CloudDock sub-window.
  static const Duration defaultReleaseCooldown = Duration(milliseconds: 1500);

  @visibleForTesting
  static DateTime Function() clockNow = DateTime.now;

  /// Returns the current wall-clock timestamp (overridable in tests via [clockNow]).
  static DateTime now() => clockNow();

  final Set<Object> _activeTokens = <Object>{};
  final ValueNotifier<int> activeCount = ValueNotifier<int>(0);

  /// True while a token release is deferred through the end of the current frame
  /// so any same-frame / bubbling Escape event still sees Escape as blocked.
  bool _releaseFrameGuard = false;
  int _releaseGuardGen = 0;

  /// Timer-free post-release cooldown tracking using both wall-clock time and
  /// Flutter frame timestamps so real idle windows AND FakeAsync widget tests
  /// expire cleanly without leaving pending [Timer]s.
  DateTime? _cooldownStartWall;
  Duration? _cooldownStartFrame;
  Duration _cooldownDuration = Duration.zero;

  /// Absolute wall-clock timestamp until which sub-window Escape-close is
  /// unconditionally suppressed (t0-anchored from Esc consumption / close start).
  DateTime? _escapeBlackoutUntil;

  /// Wall-clock epoch (ms) recorded when the TBP viewer starts/completes close.
  int? _tbpClosedAtEpochMs;

  /// Last recorded TBP viewer close epoch in milliseconds (or null).
  int? get tbpClosedAtEpochMs => _tbpClosedAtEpochMs;

  /// Records TBP viewer close timestamp and enforces a 2-second Escape guard.
  void markTbpClosed({Duration guard = const Duration(seconds: 2)}) {
    _tbpClosedAtEpochMs = clockNow().millisecondsSinceEpoch;
    blackoutEscape(duration: guard);
  }

  /// Whether we are within [window] of the most recent TBP viewer close.
  bool isWithinTbpCloseGuard({Duration window = const Duration(seconds: 2)}) {
    final closedAt = _tbpClosedAtEpochMs;
    if (closedAt == null) return false;
    final elapsedMs = clockNow().millisecondsSinceEpoch - closedAt;
    if (elapsedMs < 0) return false;
    return elapsedMs < window.inMilliseconds;
  }

  /// Suppresses sub-window Escape-close for [duration] from now so sequences
  /// like "Esc consumed -> save -> pop -> async WebView2 teardown -> cooldown"
  /// stay completely shielded.
  void blackoutEscape({Duration duration = const Duration(seconds: 2)}) {
    final until = clockNow().add(duration);
    if (_escapeBlackoutUntil == null || until.isAfter(_escapeBlackoutUntil!)) {
      _escapeBlackoutUntil = until;
    }
  }

  bool get _isEscapeBlackoutActive {
    final until = _escapeBlackoutUntil;
    if (until == null) return false;
    if (!clockNow().isBefore(until)) {
      _escapeBlackoutUntil = null;
      return false;
    }
    return true;
  }

  /// Extends Escape suppression by 400 ms whenever a blocked Escape event
  /// arrives so synthetic KeyUp / auto-repeat chains cannot slip through.
  void noteBlockedEscape() {
    final until = clockNow().add(const Duration(milliseconds: 400));
    if (_escapeBlackoutUntil == null || until.isAfter(_escapeBlackoutUntil!)) {
      _escapeBlackoutUntil = until;
    }
  }

  static Duration? _tryCurrentFrameTimeStamp() {
    try {
      return SchedulerBinding.instance.currentSystemFrameTimeStamp;
    } catch (e) {
      // No scheduler binding (pure unit tests) — frame timestamp is optional.
      debugPrint('[BodockModalOverlayRegistry] frame timestamp unavailable: $e');
      return null;
    }
  }

  bool get _isReleaseCooldownActive {
    final wallStart = _cooldownStartWall;
    if (wallStart == null || _cooldownDuration <= Duration.zero) {
      return false;
    }
    final wallElapsed = clockNow().difference(wallStart);
    var elapsed = wallElapsed;
    final frameStart = _cooldownStartFrame;
    final frameNow = _tryCurrentFrameTimeStamp();
    if (frameStart != null && frameNow != null) {
      final frameElapsed = frameNow - frameStart;
      if (frameElapsed > elapsed) {
        elapsed = frameElapsed;
      }
    }
    if (elapsed >= _cooldownDuration) {
      _cooldownStartWall = null;
      _cooldownStartFrame = null;
      _cooldownDuration = Duration.zero;
      _releaseFrameGuard = false;
      return false;
    }
    return true;
  }

  /// Whether at least one modal overlay is currently active.
  bool get hasActiveOverlay => _activeTokens.isNotEmpty;

  /// Whether sub-window Escape close should be suppressed right now.
  bool get isEscapeBlocked =>
      _activeTokens.isNotEmpty ||
      _isReleaseCooldownActive ||
      _releaseFrameGuard ||
      _isEscapeBlackoutActive ||
      isWithinTbpCloseGuard();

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
  /// through the end of the current frame AND for [cooldown] (default 1500 ms)
  /// so duplicate or delayed Escape events from the closing modal cannot close
  /// the underlying sub-window.
  void release(
    Object token, {
    bool deferThroughCurrentFrame = true,
    Duration cooldown = defaultReleaseCooldown,
  }) {
    final removed = _activeTokens.remove(token);
    activeCount.value = _activeTokens.length;
    if (!removed || !deferThroughCurrentFrame) {
      return;
    }
    final gen = ++_releaseGuardGen;
    _releaseFrameGuard = true;
    void clearFrameGuard() {
      if (_releaseGuardGen == gen) {
        _releaseFrameGuard = false;
      }
    }

    if (cooldown > Duration.zero) {
      _cooldownStartWall = clockNow();
      _cooldownStartFrame = _tryCurrentFrameTimeStamp();
      _cooldownDuration = cooldown;
      blackoutEscape(duration: cooldown);
    } else {
      _cooldownStartWall = null;
      _cooldownStartFrame = null;
      _cooldownDuration = Duration.zero;
    }

    try {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        clearFrameGuard();
      });
      SchedulerBinding.instance.scheduleFrame();
    } catch (_) {
      // Fallback for non-binding unit tests.
      Future<void>.microtask(clearFrameGuard);
    }
  }

  /// Resets all tokens and guards (intended for unit/widget tests).
  @visibleForTesting
  void resetForTest() {
    _activeTokens.clear();
    _releaseFrameGuard = false;
    _cooldownStartWall = null;
    _cooldownStartFrame = null;
    _cooldownDuration = Duration.zero;
    _escapeBlackoutUntil = null;
    _tbpClosedAtEpochMs = null;
    _releaseGuardGen = 0;
    activeCount.value = 0;
  }
}
