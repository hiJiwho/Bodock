import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show debugPrint;

JSObject? _sharedAudioCtx;

JSObject? _ensureAudioContext() {
  if (_sharedAudioCtx != null) return _sharedAudioCtx;
  try {
    final ctor = globalContext.getProperty<JSAny?>('AudioContext'.toJS) ??
        globalContext.getProperty<JSAny?>('webkitAudioContext'.toJS);
    if (ctor == null || ctor.isUndefinedOrNull) return null;
    final ctx = (ctor as JSFunction).callAsConstructor<JSObject>();
    _sharedAudioCtx = ctx;
    return ctx;
  } catch (_) {
    return null;
  }
}

/// Unlocks/resumes the browser Web Audio API context during a user gesture
/// so subsequent timer completion chimes can play without autoplay blocks.
void bodockUnlockClockAudio() {
  try {
    final ctx = _ensureAudioContext();
    if (ctx == null) return;
    final state = ctx.getProperty<JSAny?>('state'.toJS)?.dartify()?.toString();
    if (state == 'suspended') {
      ctx.callMethod<JSAny?>('resume'.toJS);
    }
  } catch (err) {
    debugPrint('[BodockClockChime] suppressed error: $err');
  }
}

/// Synthesizes a 3-note classroom bell chime (A5 -> C#6 -> E6) using Web Audio API.
Future<bool> bodockPlayClockChime() async {
  try {
    final ctx = _ensureAudioContext();
    if (ctx == null) return false;
    final state = ctx.getProperty<JSAny?>('state'.toJS)?.dartify()?.toString();
    if (state == 'suspended') {
      ctx.callMethod<JSAny?>('resume'.toJS);
    }
    final now =
        (ctx.getProperty<JSAny?>('currentTime'.toJS)?.dartify() as num?)
                ?.toDouble() ??
            0.0;
    final destination = ctx.getProperty<JSAny?>('destination'.toJS);
    if (destination == null || destination.isUndefinedOrNull) return false;

    const notes = <double>[880.0, 1108.73, 1318.51];
    for (var i = 0; i < notes.length; i++) {
      final start = now + i * 0.22;
      final end = start + 0.55;

      final osc = ctx.callMethod<JSObject>('createOscillator'.toJS);
      final gain = ctx.callMethod<JSObject>('createGain'.toJS);

      osc.setProperty('type'.toJS, 'sine'.toJS);
      final freqParam = osc.getProperty<JSObject>('frequency'.toJS);
      freqParam.callMethod<JSAny?>(
        'setValueAtTime'.toJS,
        notes[i].toJS,
        start.toJS,
      );

      final gainParam = gain.getProperty<JSObject>('gain'.toJS);
      gainParam.callMethod<JSAny?>('setValueAtTime'.toJS, 0.001.toJS, start.toJS);
      gainParam.callMethod<JSAny?>(
        'exponentialRampToValueAtTime'.toJS,
        0.28.toJS,
        (start + 0.03).toJS,
      );
      gainParam.callMethod<JSAny?>(
        'exponentialRampToValueAtTime'.toJS,
        0.0008.toJS,
        end.toJS,
      );

      osc.callMethod<JSAny?>('connect'.toJS, gain);
      gain.callMethod<JSAny?>('connect'.toJS, destination);
      osc.callMethod<JSAny?>('start'.toJS, start.toJS);
      osc.callMethod<JSAny?>('stop'.toJS, end.toJS);
    }
    return true;
  } catch (_) {
    return false;
  }
}
