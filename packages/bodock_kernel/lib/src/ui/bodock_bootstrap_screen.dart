import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';

enum _BootstrapStep {
  loadingSystem,
  roleSelection,
  schoolRegistration,
  modulePicker,
  installingModules,
}

/// First-boot Layer 0 bootstrap & Boardest-style OOBE screen
/// (shared by Bo-dock Class & Bo-dock Tools):
///
/// 1. Auto-download & verify all 10 required Layer 1A System Modules
///    from `https://bdo.web.app/sysmod/registry.json`.
/// 2. If `!manager.oobeCompleted`, Boardest OOBE Role Selection
///    (`teacher` 교사 / `student` 학생 / `class` 교실).
/// 3. Boardest OOBE School ID Registration (`schoolId`, plus optional
///    학교명 and 학년/반 for student/class), saved via `manager.saveOobeProfile(...)`.
/// 4. Role-Matched First-Party Module Picker showing ONLY official First-Party
///    modules matching `mod.supportsRole(selectedRole)`, pre-checked.
///
/// If `manager.oobeCompleted == true` and all required system modules are
/// already installed, completes immediately (fast boot).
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
  _BootstrapStep _step = _BootstrapStep.loadingSystem;
  String _status = 'Bo-dock 시스템 모듈(Layer 1A) 초기화 중...';
  String? _subStatus;
  double _progress = 0.05;
  String? _error;

  String _selectedRole = 'class';
  final TextEditingController _schoolIdController = TextEditingController();
  final TextEditingController _schoolNameController = TextEditingController();
  int _grade = 1;
  int _classNo = 1;
  String? _schoolIdError;
  bool _savingProfile = false;

  List<BodockModuleManifest> _allFirstPartyCandidates = const [];
  List<BodockModuleManifest> _roleMatchedCandidates = const [];
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    if (BodockModuleManager.validRoles.contains(widget.presetId)) {
      _selectedRole = widget.presetId;
    }
    _initSystemAndCatalog();
  }

  @override
  void dispose() {
    _schoolIdController.dispose();
    _schoolNameController.dispose();
    super.dispose();
  }

  Future<void> _initSystemAndCatalog() async {
    if (mounted) {
      setState(() {
        _error = null;
        _step = _BootstrapStep.loadingSystem;
        _status = '로컬 모듈 상태 불러오는 중...';
        _subStatus = null;
        _progress = 0.05;
      });
    }

    await widget.manager.loadLocalState();

    // Fast boot: OOBE already completed and all 10 required system modules exist.
    if (widget.manager.oobeCompleted &&
        widget.manager.hasAllRequiredSystemModules) {
      if (mounted) {
        widget.onReady();
      }
      return;
    }

    // Step 1 (Auto): Download & verify all 10 required Layer 1A System Modules.
    try {
      await widget.manager.installRequiredSystemModules(
        onProgress: (status, progress, completed, total) {
          if (!mounted) return;
          setState(() {
            _status = status;
            _subStatus = total > 0
                ? '필수 시스템 모듈 ($completed/$total) · bdo.web.app'
                : null;
            _progress = 0.05 + (progress * 0.60);
          });
        },
      );
    } catch (e) {
      if (!mounted) return;
      if (widget.manager.hasAllRequiredSystemModules &&
          widget.manager.oobeCompleted) {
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

    // If OOBE was already completed (system modules were just repaired), boot now.
    if (widget.manager.oobeCompleted) {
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

    // Pre-fetch public Store registry so Step 4 has the role-filtered First-Party catalog.
    try {
      if (mounted) {
        setState(() {
          _status = 'Bo-dock 스토어 카탈로그 불러오는 중...';
          _subStatus = '역할별 공식 퍼스트파티 모듈 목록 확인 중...';
          _progress = 0.80;
        });
      }
      final reg = await widget.manager.fetchRegistry(force: true);
      final firstMods = reg.modules
          .where((m) => m.layer == BodockLayer.firstmod)
          .toList();

      if (!mounted) return;
      setState(() {
        _allFirstPartyCandidates = firstMods;
        if (widget.manager.schoolId.isNotEmpty) {
          _schoolIdController.text = widget.manager.schoolId;
        }
        if (widget.manager.schoolName.isNotEmpty) {
          _schoolNameController.text = widget.manager.schoolName;
        }
        _grade = widget.manager.grade;
        _classNo = widget.manager.classNo;
        _step = _BootstrapStep.roleSelection;
        _progress = 0.90;
        _subStatus = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            '스토어 카탈로그를 불러오지 못했습니다.\n네트워크 상태를 확인하고 다시 시도해 주세요.\n($e)';
        _status = '카탈로그 연결 오류';
        _subStatus = null;
      });
    }
  }

  Future<void> _submitSchoolRegistration() async {
    final schoolId = _schoolIdController.text.trim();
    if (schoolId.isEmpty) {
      setState(() {
        _schoolIdError = 'Boardest Control에 등록된 학교 ID를 입력해 주세요.';
      });
      return;
    }

    setState(() {
      _schoolIdError = null;
      _savingProfile = true;
    });

    try {
      await widget.manager.saveOobeProfile(
        role: _selectedRole,
        schoolId: schoolId,
        schoolName: _schoolNameController.text.trim(),
        grade: _grade,
        classNo: _classNo,
      );

      final matched = _allFirstPartyCandidates
          .where((m) => m.supportsRole(_selectedRole))
          .toList();

      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _roleMatchedCandidates = matched;
        _selectedIds
          ..clear()
          ..addAll(matched.map((m) => m.id));
        _step = _BootstrapStep.modulePicker;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _schoolIdError = '학교 프로필 저장 중 오류가 발생했습니다: $e';
      });
    }
  }

  Future<void> _installChosenModules() async {
    setState(() {
      _step = _BootstrapStep.installingModules;
      _error = null;
      _status = '선택한 퍼스트파티 모듈 설치 중...';
      _subStatus = null;
      _progress = 0.75;
    });

    final targets = _roleMatchedCandidates
        .where((m) => _selectedIds.contains(m.id))
        .toList();
    final failedNames = <String>[];

    for (var i = 0; i < targets.length; i++) {
      final mod = targets[i];
      if (mounted) {
        setState(() {
          _status = '설치 중: ${mod.name} (${i + 1}/${targets.length})';
          _subStatus = '퍼스트파티 모듈 다운로드 및 SHA-256 검증 중...';
          _progress = 0.75 +
              (0.25 * ((i + 1) / (targets.isEmpty ? 1 : targets.length)));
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
        _step = _BootstrapStep.modulePicker;
        _error =
            '선택한 모듈 설치에 실패했습니다 (${failedNames.join(', ')}).\n네트워크 연결을 확인 후 다시 시도해 주세요.';
      });
      return;
    }

    widget.onReady();
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final themed = Theme(
      data: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF00F5D4),
        scaffoldBackgroundColor: const Color(0xFF090D16),
      ),
      child: child,
    );
    if (Localizations.of<MaterialLocalizations>(context, MaterialLocalizations) != null) {
      return themed;
    }
    return Localizations(
      locale: const Locale('en', 'US'),
      delegates: const <LocalizationsDelegate<dynamic>>[
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: themed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return _wrapMaterialHost(
      context,
      Scaffold(
      backgroundColor: const Color(0xFF090D16),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: _error != null
                ? _buildErrorView()
                : switch (_step) {
                    _BootstrapStep.loadingSystem ||
                    _BootstrapStep.installingModules =>
                      _buildProgressView(),
                    _BootstrapStep.roleSelection => _buildRoleSelectionView(),
                    _BootstrapStep.schoolRegistration =>
                      _buildSchoolRegistrationView(),
                    _BootstrapStep.modulePicker => _buildFirstPartyPicker(),
                  },
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildStepHeader({
    required int currentStep,
    required String heading,
    required String subtitle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF00F5D4).withAlpha(30),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFF00F5D4).withAlpha(110),
                ),
              ),
              child: Text(
                'BOARDEST OOBE · STEP $currentStep / 3',
                style: const TextStyle(
                  color: Color(0xFF00F5D4),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const Spacer(),
            Text(
              widget.title,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          heading,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: const TextStyle(
            color: Color(0xFF94A3B8),
            fontSize: 13,
            height: 1.45,
          ),
        ),
      ],
    );
  }

  Widget _buildRoleSelectionView() {
    const roles = [
      (
        id: 'teacher',
        title: '교사 (Teacher)',
        subtitle: '교사 전용 시간표, 수행평가 출제, 학급 알림장 및 수업 제어',
        icon: Icons.school_rounded,
      ),
      (
        id: 'student',
        title: '학생 (Student)',
        subtitle: '개인 시간표, 급식 정보, 수행평가 플래너 및 학습 보조 도구',
        icon: Icons.person_rounded,
      ),
      (
        id: 'class',
        title: '교실 (Class)',
        subtitle: '전자칠판 공용 대시보드, 실시간 시계, 학급 시간표 및 급식 호출',
        icon: Icons.tv_rounded,
      ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeader(
          currentStep: 1,
          heading: '사용 역할을 선택해 주세요',
          subtitle:
              '필수 시스템 모듈(${widget.manager.installedServices.length}개)이 준비되었습니다. 선택한 역할에 맞는 Boardest 환경과 스토어 모듈을 구성합니다.',
        ),
        const SizedBox(height: 20),
        for (final role in roles) ...[
          _buildRoleCard(
            id: role.id,
            title: role.title,
            subtitle: role.subtitle,
            icon: role.icon,
            selected: _selectedRole == role.id,
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00F5D4),
            foregroundColor: const Color(0xFF090D16),
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          onPressed: () {
            setState(() {
              _schoolIdError = null;
              _step = _BootstrapStep.schoolRegistration;
            });
          },
          icon: const Icon(Icons.arrow_forward_rounded),
          label: Text(
            '${BodockModuleManager.roleLabel(_selectedRole)} 모드로 계속',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
        ),
      ],
    );
  }

  Widget _buildRoleCard({
    required String id,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _selectedRole = id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF0F2937) : const Color(0xFF111827),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? const Color(0xFF00F5D4)
                : const Color(0xFF1F2937),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0xFF00F5D4).withAlpha(38)
                    : const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                color: selected
                    ? const Color(0xFF00F5D4)
                    : const Color(0xFF94A3B8),
                size: 26,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected
                  ? const Color(0xFF00F5D4)
                  : const Color(0xFF475569),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSchoolRegistrationView() {
    final showGradeClass =
        _selectedRole == 'student' || _selectedRole == 'class';
    final roleBadge = BodockModuleManager.roleAudienceLabel(_selectedRole);
    final previewSchoolId = _schoolIdController.text.trim().isNotEmpty
        ? _schoolIdController.text.trim().toLowerCase()
        : 'school-id';
    final classCode = '$_grade${_classNo.toString().padLeft(2, '0')}';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeader(
          currentStep: 2,
          heading: '학교 ID 등록 ($roleBadge)',
          subtitle:
              'Boardest Control에 등록된 학교 ID를 입력하면 학교 프로필과 실시간 클라우드(RTDB)가 자동으로 연동됩니다.',
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF111827),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF1F2937)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _schoolIdController,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) {
                  if (_schoolIdError != null) {
                    setState(() => _schoolIdError = null);
                  } else {
                    setState(() {});
                  }
                },
                decoration: InputDecoration(
                  labelText: '학교 ID (필수)',
                  hintText: '예: seoul-hs-01',
                  errorText: _schoolIdError,
                  prefixIcon: const Icon(
                    Icons.apartment_rounded,
                    color: Color(0xFF00F5D4),
                  ),
                  filled: true,
                  fillColor: const Color(0xFF0B1120),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _schoolNameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: '학교명 (선택)',
                  hintText: '예: 보독고등학교',
                  prefixIcon: const Icon(
                    Icons.badge_outlined,
                    color: Color(0xFF94A3B8),
                  ),
                  filled: true,
                  fillColor: const Color(0xFF0B1120),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (showGradeClass) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _buildNumberStepper(
                        label: '학년',
                        value: _grade,
                        min: 1,
                        max: 6,
                        onChanged: (v) => setState(() => _grade = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildNumberStepper(
                        label: '반',
                        value: _classNo,
                        min: 1,
                        max: 20,
                        onChanged: (v) => setState(() => _classNo = v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '연동 계정 식별자: $classCode@$previewSchoolId.boardest.local',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFCBD5E1),
                side: const BorderSide(color: Color(0xFF334155)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              ),
              onPressed: _savingProfile
                  ? null
                  : () => setState(() => _step = _BootstrapStep.roleSelection),
              child: const Text('이전'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00F5D4),
                  foregroundColor: const Color(0xFF090D16),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _savingProfile ? null : _submitSchoolRegistration,
                child: _savingProfile
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF090D16),
                        ),
                      )
                    : const Text(
                        '다음: 역할별 모듈 선택',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNumberStepper({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0B1120),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1F2937)),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          const Spacer(),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_circle_outline, size: 20),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_circle_outline, size: 20),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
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
          style: const TextStyle(
            color: Color(0xFFCBD5E1),
            fontSize: 13,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00F5D4),
                foregroundColor: const Color(0xFF090D16),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
    final roleAudience = BodockModuleManager.roleAudienceLabel(_selectedRole);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeader(
          currentStep: 3,
          heading: '$roleAudience 공식 모듈 선택',
          subtitle:
              '학교 ID(${widget.manager.schoolId}) · $roleAudience 역할에 최적화된 공식 퍼스트파티 모듈만 표시됩니다. 원치 않는 항목은 해제할 수 있습니다.',
        ),
        const SizedBox(height: 16),
        Container(
          constraints: const BoxConstraints(maxHeight: 320),
          decoration: BoxDecoration(
            color: const Color(0xFF111827),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF1F2937)),
          ),
          child: _roleMatchedCandidates.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      '선택한 역할에 해당하는 퍼스트파티 모듈이 없습니다. 스토어에서 언제든 설치할 수 있습니다.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: _roleMatchedCandidates.length,
                  itemBuilder: (context, index) {
                    final mod = _roleMatchedCandidates[index];
                    final checked = _selectedIds.contains(mod.id);
                    return CheckboxListTile(
                      value: checked,
                      activeColor: const Color(0xFF00F5D4),
                      checkColor: const Color(0xFF090D16),
                      title: Text(
                        '${mod.name} (권장)',
                        style:
                            const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                      subtitle: Text(
                        mod.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 12,
                        ),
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
        const SizedBox(height: 16),
        Row(
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFCBD5E1),
                side: const BorderSide(color: Color(0xFF334155)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              ),
              onPressed: () =>
                  setState(() => _step = _BootstrapStep.schoolRegistration),
              child: const Text('이전'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00F5D4),
                  foregroundColor: const Color(0xFF090D16),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _installChosenModules,
                child: Text(
                  '선택한 모듈 설치하고 시작 (${_selectedIds.length}/${_roleMatchedCandidates.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
