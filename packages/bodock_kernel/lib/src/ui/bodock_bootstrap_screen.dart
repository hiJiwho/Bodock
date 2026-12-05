import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';

/// First-boot Layer 0 bootstrap screen (shared by Bo-dock Class & Bo-dock Tools):
/// 1. Mandatory auto-download & install of Layer 1A System Modules from
///    `https://bdo.web.app/sysmod/registry.json` (`sys-store`, `sys-auth`,
///    `sys-rtdb`, `sys-drive`, `sys-neis`, `sys-school`, `sys-pdf`, `sys-tbp`,
///    `sys-ppt-overlay`, `second-layer`) with per-module progress and Retry on network error.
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
  String? _subStatus;
  double _progress = 0.05;
  String? _error;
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
    if (mounted) {
      setState(() {
        _error = null;
        _selectingFirstParty = false;
        _installingSelected = false;
        _status = '로컬 모듈 상태 불러오는 중...';
        _subStatus = null;
        _progress = 0.05;
      });
    }

    await widget.manager.loadLocalState();

    // Step 1: ALWAYS fetch sysmod registry and ensure all required Layer 1A
    // system modules are installed before completing bootstrap.
    try {
      await widget.manager.installRequiredSystemModules(
        onProgress: (status, progress, completed, total) {
          if (!mounted) return;
          setState(() {
            _status = status;
            _subStatus = total > 0
                ? '필수 시스템 모듈 ($completed/$total) · bdo.web.app'
                : null;
            _progress = 0.05 + (progress * 0.50);
          });
        },
      );
    } catch (e) {
      if (!mounted) return;
      if (widget.manager.hasAllRequiredSystemModules &&
          widget.manager.installedFirstPartyApps.isNotEmpty) {
        // Returning offline user with all required modules cached: proceed cleanly.
        widget.onReady();
        return;
      }
      setState(() {
        _error =
            '필수 시스템 모듈(Layer 1A)을 다운로드하지 못했습니다.\n네트워크 연결을 확인한 뒤 다시 시도해 주세요.\n($e)';
        _status = '시스템 모듈 다운로드 오류';
        _subStatus = null;
      });
      return;
    }

    // Step 2: Fetch public Bo-dock Store registry for First-Party modules & update badge.
    try {
      if (mounted) {
        setState(() {
          _status = 'Bo-dock 스토어 레지스트리 불러오는 중...';
          _subStatus = '업데이트 및 퍼스트파티 카탈로그 확인 중...';
          _progress = 0.65;
        });
      }
      final reg = await widget.manager.fetchRegistry(force: true);
      final firstMods = reg.modules
          .where((m) => m.layer == BodockLayer.firstmod)
          .toList();

      // Returning user: check updates for Store badge and enter app immediately.
      if (widget.manager.installedFirstPartyApps.isNotEmpty) {
        await widget.manager.checkAllUpdates().catchError((_) => <BodockModuleManifest>[]);
        if (mounted) {
          setState(() {
            _status = 'Bo-dock 시작 준비 완료!';
            _subStatus = null;
            _progress = 1.0;
          });
          widget.onReady();
        }
        return;
      }

      if (mounted) {
        setState(() {
          _firstPartyCandidates = firstMods;
          _selectedIds
            ..clear()
            ..addAll(firstMods.map((m) => m.id)); // Pre-checked by default
          _selectingFirstParty = true;
          _progress = 0.75;
          _subStatus = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (widget.manager.hasAllRequiredSystemModules &&
          widget.manager.installedFirstPartyApps.isNotEmpty) {
        widget.onReady();
        return;
      }
      setState(() {
        _error =
            '스토어 카탈로그를 불러오지 못했습니다.\n네트워크 상태를 확인하고 다시 시도해 주세요.\n($e)';
        _status = '카탈로그 연결 오류';
        _subStatus = null;
      });
    }
  }

  Future<void> _installChosenModules() async {
    setState(() {
      _installingSelected = true;
      _error = null;
      _status = '선택한 퍼스트파티 모듈 설치 중...';
      _subStatus = null;
      _progress = 0.75;
    });

    final targets = _firstPartyCandidates
        .where((m) => _selectedIds.contains(m.id))
        .toList();
    final failedNames = <String>[];

    for (var i = 0; i < targets.length; i++) {
      final mod = targets[i];
      if (mounted) {
        setState(() {
          _status = '설치 중: ${mod.name} (${i + 1}/${targets.length})';
          _subStatus = '퍼스트파티 모듈 다운로드 및 SHA-256 검증 중...';
          _progress =
              0.75 + (0.25 * ((i + 1) / (targets.isEmpty ? 1 : targets.length)));
        });
      }
      try {
        await widget.manager.installModule(mod);
      } catch (_) {
        failedNames.add(mod.name);
      }
    }

    if (!mounted) return;
    if (failedNames.isNotEmpty && targets.length == failedNames.length) {
      setState(() {
        _installingSelected = false;
        _error =
            '선택한 모듈 설치에 실패했습니다 (${failedNames.join(', ')}).\n네트워크 연결을 확인 후 다시 시도해 주세요.';
      });
      return;
    }

    widget.onReady();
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
            child: _error != null
                ? _buildErrorView()
                : _selectingFirstParty && !_installingSelected
                    ? _buildFirstPartyPicker()
                    : _buildProgressView(),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorView() {
    final canContinueOffline = widget.manager.hasAllRequiredSystemModules;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: const Color(0xFF1E293B),
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.wifi_off_rounded,
            size: 36,
            color: Color(0xFFF59E0B),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          widget.title,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _error ?? '네트워크 오류가 발생했습니다.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00F5D4),
                foregroundColor: const Color(0xFF090D16),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              onPressed: _initSystemAndCatalog,
              icon: const Icon(Icons.refresh),
              label: const Text(
                '다시 시도',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (canContinueOffline) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFCBD5E1),
                  side: const BorderSide(color: Color(0xFF334155)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                onPressed: widget.onReady,
                child: const Text('오프라인으로 계속'),
              ),
            ],
          ],
        ),
      ],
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
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: _progress.clamp(0.0, 1.0),
            minHeight: 8,
            backgroundColor: const Color(0xFF1E293B),
            color: const Color(0xFF00F5D4),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _status,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (_subStatus != null) ...[
          const SizedBox(height: 6),
          Text(
            _subStatus!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
        ],
      ],
    );
  }

  Widget _buildFirstPartyPicker() {
    final sysCount = widget.manager.installedServices.length;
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
        Text(
          '필수 시스템 모듈 $sysCount개(스토어 · 인증 · RTDB · 드라이브 · NEIS · Second-Layer 웹뷰 등)가 자동 설치되었습니다.\n공식 퍼스트파티 모듈은 전체 설치를 권장하며, 원치 않는 항목은 해제할 수 있습니다.',
          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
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
