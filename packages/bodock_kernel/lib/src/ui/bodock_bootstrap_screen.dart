import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';

/// First-boot Layer 0 bootstrap screen: downloads/updates required sysmod & firstmod
/// packages from https://bodock.web.app/registry.json before transitioning to the main shell.
class BodockBootstrapScreen extends StatefulWidget {
  const BodockBootstrapScreen({
    super.key,
    required this.manager,
    required this.presetId,
    required this.title,
    required this.onReady,
  });

  final BodockModuleManager manager;
  final String presetId;
  final String title;
  final VoidCallback onReady;

  @override
  State<BodockBootstrapScreen> createState() => _BodockBootstrapScreenState();
}

class _BodockBootstrapScreenState extends State<BodockBootstrapScreen> {
  String _status = 'Bo-dock 커널 초기화 중...';
  double _progress = 0.05;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    await widget.manager.bootstrapPreset(
      widget.presetId,
      onProgress: (status, progress) {
        if (!mounted) return;
        setState(() {
          _status = status;
          _progress = progress;
        });
      },
    );
    if (mounted) {
      widget.onReady();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF00F5D4), Color(0xFF7F5AF0)],
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    'B',
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF090D16),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 24),
                LinearProgressIndicator(
                  value: _progress,
                  backgroundColor: const Color(0xFF1E293B),
                  color: const Color(0xFF00F5D4),
                ),
                const SizedBox(height: 12),
                Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
