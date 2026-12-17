import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import 'bodock_bootstrap_host.dart';

/// Thin compatibility adapter delegating to [BodockBootstrapHost].
/// Full fallback OOBE UI lives in `bodock_oobe_fallback.dart` ([BodockOobeFallback]).
class BodockBootstrapScreen extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return BodockBootstrapHost(
      manager: manager,
      presetId: presetId,
      title: title,
      onReady: onReady,
    );
  }
}
