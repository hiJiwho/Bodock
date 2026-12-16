import 'dart:convert';
import 'package:flutter/material.dart';

/// Web-compatible implementation of `package:bodock_root/bridge.dart`.
/// Mirrors the 7 top-level bridge functions provided by BodockEvalPlugin
/// so EVC modules (pendock, sys-*) compile and run cleanly on Flutter Web.

Future<String> bodockCall(String action, String payloadJson) async {
  return jsonEncode({
    'ok': false,
    'web': true,
    'action': action,
    'message': 'Web standalone mode: native bridge action "$action" unavailable',
  });
}

String bodockCallSync(String action, String payloadJson) {
  return jsonEncode({
    'ok': false,
    'web': true,
    'action': action,
  });
}

String bodockModuleId() => const String.fromEnvironment('BODOCK_MODULE_ID', defaultValue: 'web-module');

String bodockModuleTier() => const String.fromEnvironment('BODOCK_MODULE_TIER', defaultValue: 'first');

Widget bodockNativePenCanvas(
  String controllerId, [
  int backgroundColorValue = 0x00000000,
  Object? _arg3,
  Object? _arg4,
  Object? _arg5,
  Object? _arg6,
]) {
  return _WebPenCanvas(
    controllerId: controllerId,
    backgroundColor: Color(backgroundColorValue),
  );
}

Widget bodockNativeWebView(
  String controllerId,
  String initialUrl,
  String initialHtml,
  String jsChannelName,
) {
  return Container(
    color: const Color(0xFF111827),
    alignment: Alignment.center,
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.public, color: Color(0xFF00BFA5), size: 36),
        const SizedBox(height: 8),
        Text(
          initialUrl.isNotEmpty ? initialUrl : 'WebView ($controllerId)',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

Widget bodockEmbedModule(String targetModuleId, bool widgetMode, String paramsJson) {
  return Container(
    decoration: BoxDecoration(
      color: const Color(0xFF1E293B),
      borderRadius: BorderRadius.circular(12),
    ),
    alignment: Alignment.center,
    padding: const EdgeInsets.all(12),
    child: Text(
      'Embedded module: $targetModuleId',
      style: const TextStyle(color: Colors.white70, fontSize: 12),
    ),
  );
}

class _WebPenCanvas extends StatefulWidget {
  final String controllerId;
  final Color backgroundColor;

  const _WebPenCanvas({
    required this.controllerId,
    required this.backgroundColor,
  });

  @override
  State<_WebPenCanvas> createState() => _WebPenCanvasState();
}

class _WebPenCanvasState extends State<_WebPenCanvas> {
  final List<List<Offset>> _strokes = [];
  List<Offset>? _current;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) {
        setState(() {
          _current = [d.localPosition];
          _strokes.add(_current!);
        });
      },
      onPanUpdate: (d) {
        setState(() {
          _current?.add(d.localPosition);
        });
      },
      onPanEnd: (_) => _current = null,
      child: CustomPaint(
        painter: _WebPenPainter(_strokes, widget.backgroundColor),
        size: Size.infinite,
      ),
    );
  }
}

class _WebPenPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final Color backgroundColor;

  _WebPenPainter(this.strokes, this.backgroundColor);

  @override
  void paint(Canvas canvas, Size size) {
    if (backgroundColor.alpha > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
    }
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (int i = 1; i < s.length; i++) {
        path.lineTo(s[i].dx, s[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WebPenPainter oldDelegate) => true;
}
