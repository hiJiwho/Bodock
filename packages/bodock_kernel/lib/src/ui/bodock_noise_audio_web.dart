import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

/// Common port for live classroom microphone decibel monitoring.
abstract interface class BodockNoiseAudioMonitorPort {
  bool get isSupported;

  Future<String?> start(
    void Function(double db) onLevel, {
    void Function(String message)? onError,
  });

  Future<void> stop();
}

/// Web Audio API microphone decibel monitor for NoiseDock.
class BodockNoiseAudioMonitor implements BodockNoiseAudioMonitorPort {
  JSObject? _audioCtx;
  JSObject? _source;
  JSObject? _analyser;
  JSObject? _stream;
  Timer? _pollTimer;
  bool _running = false;
  int _sessionId = 0;

  @override
  bool get isSupported {
    try {
      final nav = globalContext.getProperty<JSAny?>('navigator'.toJS);
      if (nav == null || !nav.isA<JSObject>()) return false;
      final mediaDevices =
          (nav as JSObject).getProperty<JSAny?>('mediaDevices'.toJS);
      if (mediaDevices == null || !mediaDevices.isA<JSObject>()) return false;
      final getUserMedia =
          (mediaDevices as JSObject).getProperty<JSAny?>('getUserMedia'.toJS);
      if (getUserMedia == null) return false;
      final hasAudioCtx =
          globalContext.getProperty<JSAny?>('AudioContext'.toJS) != null ||
              globalContext.getProperty<JSAny?>('webkitAudioContext'.toJS) !=
                  null;
      return hasAudioCtx;
    } catch (err) {
      debugPrint('[BodockNoiseAudio] isSupported failed: $err');
      return false;
    }
  }

  @override
  Future<String?> start(
    void Function(double db) onLevel, {
    void Function(String message)? onError,
  }) async {
    await stop();
    final session = ++_sessionId;
    if (!isSupported) {
      return '이 브라우저는 Web Audio 마이크 입력을 지원하지 않습니다. Chrome 또는 Edge의 HTTPS 환경에서 이용해 주세요.';
    }
    try {
      final nav = globalContext.getProperty<JSObject>('navigator'.toJS);
      final mediaDevices = nav.getProperty<JSObject>('mediaDevices'.toJS);
      final constraints = JSObject()..setProperty('audio'.toJS, true.toJS);
      final promise = mediaDevices.callMethod<JSPromise<JSAny?>>(
        'getUserMedia'.toJS,
        constraints,
      );
      final streamAny = await promise.toDart;
      if (session != _sessionId) {
        if (streamAny != null && streamAny.isA<JSObject>()) {
          _stopStreamTracks(streamAny as JSObject);
        }
        return null;
      }
      if (streamAny == null || !streamAny.isA<JSObject>()) {
        return '마이크 스트림을 초기화하지 못했습니다.';
      }
      final stream = streamAny as JSObject;
      _stream = stream;

      final ctorAny =
          globalContext.getProperty<JSAny?>('AudioContext'.toJS) ??
              globalContext.getProperty<JSAny?>('webkitAudioContext'.toJS);
      if (ctorAny == null || !ctorAny.isA<JSFunction>()) {
        await stop();
        return '오디오 컨텍스트를 사용할 수 없습니다.';
      }
      final audioCtx = (ctorAny as JSFunction).callAsConstructor<JSObject>();
      _audioCtx = audioCtx;
      final state = audioCtx.getProperty<JSAny?>('state'.toJS);
      if (state != null && state.dartify()?.toString() == 'suspended') {
        final resumeRes = audioCtx.callMethod<JSAny?>('resume'.toJS);
        if (resumeRes != null && resumeRes.isA<JSPromise<JSAny?>>()) {
          await (resumeRes as JSPromise<JSAny?>).toDart;
        }
      }

      if (session != _sessionId) {
        await stop();
        return null;
      }
      final source = audioCtx.callMethod<JSObject>(
        'createMediaStreamSource'.toJS,
        stream,
      );
      _source = source;
      final analyser = audioCtx.callMethod<JSObject>('createAnalyser'.toJS);
      analyser.setProperty('fftSize'.toJS, 512.toJS);
      analyser.setProperty('smoothingTimeConstant'.toJS, 0.75.toJS);
      source.callMethod<JSAny?>('connect'.toJS, analyser);
      _analyser = analyser;
      _running = true;

      final sampleBuf = Uint8List(512).toJS;
      var consecutiveErrors = 0;
      _pollTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
        final activeAnalyser = _analyser;
        if (!_running || activeAnalyser == null) return;
        try {
          activeAnalyser.callMethod<JSAny?>(
            'getByteTimeDomainData'.toJS,
            sampleBuf,
          );
          consecutiveErrors = 0;
          final dartBytes = sampleBuf.toDart;
          if (dartBytes.isEmpty) return;
          double sumSq = 0;
          for (var i = 0; i < dartBytes.length; i++) {
            final normalized = (dartBytes[i] - 128) / 128.0;
            sumSq += normalized * normalized;
          }
          final rms = math.sqrt(sumSq / dartBytes.length);
          final rawDb = rms > 1e-5 ? (20.0 * (math.log(rms) / math.ln10) + 95.0) : 25.0;
          final clampedDb = rawDb.clamp(25.0, 110.0);
          onLevel(clampedDb);
        } catch (err) {
          consecutiveErrors++;
          debugPrint('[BodockNoiseAudio] poll error ($consecutiveErrors): $err');
          if (consecutiveErrors >= 5) {
            unawaited(stop());
            onError?.call('마이크 입력이 중단되었습니다. 장치 연결 및 권한을 확인해 주세요.');
          }
        }
      });
      return null;
    } catch (e) {
      await stop();
      final msg = e.toString().toLowerCase();
      if (msg.contains('notallowed') || msg.contains('permission')) {
        return '마이크 권한이 거부되었습니다. 브라우저 주소창 왼쪽의 사이트 설정에서 마이크를 허용한 뒤 다시 시도해 주세요.';
      }
      if (msg.contains('notfound') || msg.contains('device')) {
        return '연결된 마이크를 찾을 수 없습니다. 마이크 장치를 확인해 주세요.';
      }
      if (msg.contains('notreadable') || msg.contains('trackstart') || msg.contains('in use')) {
        return '다른 앱에서 마이크를 사용 중입니다. 다른 앱을 종료한 뒤 다시 시도해 주세요.';
      }
      if (msg.contains('security') || msg.contains('insecure')) {
        return '보안 연결(HTTPS) 환경에서만 마이크를 사용할 수 있습니다.';
      }
      return '마이크 측정을 시작하지 못했습니다. 브라우저 마이크 권한과 장치 연결을 확인해 주세요.';
    }
  }

  void _stopStreamTracks(JSObject stream) {
    try {
      final tracksAny = stream.callMethod<JSAny?>('getTracks'.toJS);
      if (tracksAny != null && tracksAny.isA<JSArray<JSAny?>>()) {
        final tracks = (tracksAny as JSArray<JSAny?>).toDart;
        for (final t in tracks) {
          if (t != null && t.isA<JSObject>()) {
            (t as JSObject).callMethod<JSAny?>('stop'.toJS);
          }
        }
      }
    } catch (err) {
      debugPrint('[BodockNoiseAudio] suppressed error: $err');
    }
  }

  @override
  Future<void> stop() async {
    _sessionId++;
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    try {
      final src = _source;
      if (src != null) {
        src.callMethod<JSAny?>('disconnect'.toJS);
      }
    } catch (err) {
      debugPrint('[BodockNoiseAudio] suppressed error: $err');
    }
    _source = null;
    _analyser = null;
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      _stopStreamTracks(stream);
    }
    try {
      final ctx = _audioCtx;
      _audioCtx = null;
      if (ctx != null) {
        final closeRes = ctx.callMethod<JSAny?>('close'.toJS);
        if (closeRes != null && closeRes.isA<JSPromise<JSAny?>>()) {
          await (closeRes as JSPromise<JSAny?>).toDart;
        }
      }
    } catch (err) {
      debugPrint('[BodockNoiseAudio] suppressed error: $err');
    }
  }
}
