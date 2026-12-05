import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';

/// First-boot Layer 0 bootstrap screen:
/// 1. Mandatory auto-install of Layer 1A System Modules (`sys-store`, `second-layer`, etc.)
/// 2. Strongly-recommended ("pre-checked") Layer 1B First-Party Module selector so users
///    are guided to install all core modules while still retaining full choice.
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
  String _status = 'Bo-dock 시스템 모듈(Layer 1A) 초기화 중...';
  double _progress = 0.1;
  bool _selectingFirstParty = false;
  bool _installingSelected = false;
  List<BodockModuleManifest> _firstPartyCandidates = const [];
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _initSystemAndCatalog();
  }

  Future<void> _initSystemAndCatalog() async {
    await widget.manager.loadLocalState();
    try {
      setState(() {
        _status = 'Bo-dock 스토어 레지스트리 불러오는 중...';
        _progress = 0.35;
      });
      final reg = await widget.manager.fetchRegistry(force: true);
      final firstMods = reg.modules
          .where((m) => m.layer == BodockLayer.firstmod)
          .toList();

      // If user already has modules installed from a previous session, skip selection UI
      if (widget.manager.installedFirstPartyApps.isNotEmpty) {
        // Silent background version check & hot-swap for already installed modules
        for (final remote in reg.modules) {
          final cur = widget.manager.getInstalled(remote.id);
          if (cur != null && cur.version != remote.version) {
            widget.manager.installModule(remote).catchError((_) => cur);
          }
        }
        if (mounted) widget.onReady();
        return;
      }

      if (mounted) {
        setState(() {
          _firstPartyCandidates = firstMods;
          _selectedIds
            ..clear()
            ..addAll(firstMods.map((m) => m.id)); // Pre-checked by default
          _selectingFirstParty = true;
          _progress = 0.6;
        });
      }
    } catch (_) {
      // Offline fallback: proceed directly
      if (mounted) widget.onReady();
    }
  }

  Future<void> _installChosenModules() async {
    setState(() {
      _installingSelected = true;
      _status = '선택한 퍼스트파티 모듈 설치 중...';
      _progress = 0.65;
    });
    final targets = _firstPartyCandidates
        .where((m) => _selectedIds.contains(m.id))
        .toList();
    for (var i = 0; i < targets.length; i++) {
      final mod = targets[i];
      if (mounted) {
        setState(() {
          _status = '설치 중: ${mod.name} (${i + 1}/${targets.length})';
          _progress = 0.65 + (0.35 * ((i + 1) / (targets.isEmpty ? 1 : targets.length)));
        });
      }
      try {
        await widget.manager.installModule(mod);
      } catch (_) {}
    }
    if (mounted) widget.onReady();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: _selectingFirstParty && !_installingSelected
                ? _buildFirstPartyPicker()
                : _buildProgressView(),
          ),
        ),
      ),
    );
  }

  Widget _buildProgressView() {
    return Column(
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
    );
  }

  Widget _buildFirstPartyPicker() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${widget.title} 초기 설정',
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          '시스템 모듈(스토어 · 인증 · RTDB · Second-Layer 웹뷰)은 자동 탑재되었습니다.\n공식 퍼스트파티 모듈은 전체 설치를 강력 권장하며, 원치 않는 항목은 해제할 수 있습니다.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        const SizedBox(height: 16),
        Flexible(
          child: Container(
            constraints: const BoxConstraints(maxHeight: 320),
            decoration: BoxDecoration(
              color: const Color(0xFF111827),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF1F2937)),
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _firstPartyCandidates.length,
              itemBuilder: (context, index) {
                final mod = _firstPartyCandidates[index];
                final checked = _selectedIds.contains(mod.id);
                return CheckboxListTile(
                  value: checked,
                  activeColor: const Color(0xFF00F5D4),
                  checkColor: const Color(0xFF090D16),
                  title: Text(
                    '${mod.name} (권장)',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: Text(
                    mod.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  onChanged: (v) {
                    setState(() {
                      if (v == true) {
                        _selectedIds.add(mod.id);
                      } else {
                        _selectedIds.remove(mod.id);
                      }
                    });
                  },
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00F5D4),
            foregroundColor: const Color(0xFF090D16),
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onPressed: _installChosenModules,
          child: Text(
            '선택한 모듈 설치하고 시작 (${_selectedIds.length}/${_firstPartyCandidates.length})',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}
