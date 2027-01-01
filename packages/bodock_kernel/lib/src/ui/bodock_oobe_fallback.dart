import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';

import '../evc/bodock_bdm_spec.dart' show BodockModuleIds;
import '../models/bodock_module.dart';
import '../runtime/bodock_domains.dart';
import '../runtime/bodock_module_manager.dart';
import '../services/bodock_error_sanitizer.dart';
import '../services/bodock_safe_prefs.dart';
import '../oobe/bodock_brand_identity.dart';
import '../theme/bodock_design_system.dart';

enum _BootstrapStep {
  loadingSystem,
  roleSelection,
  schoolRegistration,
  modulePicker,
  installingModules,
}

/// First-boot Layer 0 bootstrap & Boardest-style OOBE screen
/// (unified Bodock):
///
/// 1. Auto-download & verify all required Layer 1A System Modules
///    from `https://bdo.web.app/sysmod/registry.json`.
/// 2. If `!manager.oobeCompleted`, Boardest OOBE Role Selection
///    (`teacher` 교사 / `class` 교실).
/// 3. Boardest OOBE School ID Registration (`schoolId` live Firestore lookup,
///    Teacher Google OAuth via `boardest-teacher-oauth.web.app`, NEIS & Comcigan
///    auto-fill, plus 학년/반 for student/class), saved via `manager.saveOobeProfile(...)`.
/// 4. Role-Matched First-Party Module Picker showing ONLY official First-Party
///    modules matching `mod.supportsRole(selectedRole)`, pre-checked.
///
/// If `manager.oobeCompleted == true` and all required system modules are
/// already installed, completes immediately (fast boot).
class BodockOobeFallback extends StatefulWidget {
  const BodockOobeFallback({
    super.key,
    required this.manager,
    required this.presetId,
    required this.title,
    required this.onReady,
    this.brandIdentity = BodockBrandIdentity.defaultIdentity,
    @visibleForTesting this.skipRemoteBootstrap = false,
  });

  final BodockModuleManager manager;
  final String presetId;
  final String title;
  final VoidCallback onReady;
  final BodockBrandIdentity brandIdentity;
  @visibleForTesting
  final bool skipRemoteBootstrap;

  @override
  State<BodockOobeFallback> createState() => _BodockOobeFallbackState();
}

class _BodockOobeFallbackState extends State<BodockOobeFallback> {
  _BootstrapStep _step = _BootstrapStep.loadingSystem;
  String _status = 'Bodock 시스템 모듈(Layer 1A) 초기화 중...';
  String? _subStatus;
  double _progress = 0.05;
  String? _error;

  String _selectedRole = 'class';
  final TextEditingController _schoolIdController = TextEditingController();
  final TextEditingController _schoolNameController = TextEditingController();
  int _grade = 1;
  int _classNo = 1;
  bool _dedicatedRoom = false;
  final TextEditingController _roomIdController = TextEditingController();
  final ScrollController _pageScrollController = ScrollController();
  final ScrollController _moduleListScrollController = ScrollController();
  String? _roomIdError;
  int _cafeteriaNum = 1;
  String? _schoolIdError;
  bool _savingProfile = false;

  // Live Boardest Control Firestore lookup & Teacher Google OAuth state
  bool _lookingUpSchool = false;
  bool _loggingInTeacher = false;
  String? _teacherAuthMessage;
  String? _teacherAuthError;
  BodockSchoolLookupResult? _lookupResult;
  List<BodockSchoolLookupResult> _schoolCandidates = const [];
  String _atptCode = '';
  String _sdSchulCode = '';
  int _comciganCode = 0;

  List<BodockModuleManifest> _allFirstPartyCandidates = const [];
  List<BodockModuleManifest> _roleMatchedCandidates = const [];
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    if (BodockModuleManager.activeRoles.contains(widget.presetId)) {
      _selectedRole = widget.presetId;
    } else {
      _selectedRole = 'class';
    }
    if (widget.skipRemoteBootstrap) {
      _step = _BootstrapStep.roleSelection;
      _progress = 0.90;
      _subStatus = null;
      return;
    }
    _initSystemAndCatalog();
  }

  @override
  void dispose() {
    _schoolIdController.dispose();
    _schoolNameController.dispose();
    _roomIdController.dispose();
    _pageScrollController.dispose();
    _moduleListScrollController.dispose();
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

    try {
      await widget.manager.loadLocalState();
    } catch (e) {
      debugPrint(
        '[BodockOobeFallback] loadLocalState failed, continuing with defaults: $e',
      );
      BodockSafePrefsGuard.recordInitFailure(
        filePath: BodockSafePrefsGuard.defaultPrefsFileName,
        error: e,
        reason: 'load_local_state_exception',
      );
    }
    if (widget.skipRemoteBootstrap) {
      if (!mounted) return;
      setState(() {
        _step = _BootstrapStep.roleSelection;
        _progress = 0.90;
        _subStatus = null;
      });
      return;
    }
    if (widget.manager.teacherEmail.trim().isNotEmpty) {
      final tName = widget.manager.teacherName.trim();
      final tEmail = widget.manager.teacherEmail.trim();
      final label = tName.isNotEmpty ? '$tName ($tEmail)' : tEmail;
      _teacherAuthMessage = '교사 인증 완료: $label';
      if (widget.manager.schoolId.isNotEmpty && _schoolIdController.text.isEmpty) {
        _schoolIdController.text = widget.manager.schoolId;
      }
      if (widget.manager.schoolName.isNotEmpty && _schoolNameController.text.isEmpty) {
        _schoolNameController.text = widget.manager.schoolName;
      }
    }

    // Silent forced boot-time auto-update on every launch (strictly capped at 5s).
    if (widget.manager.oobeCompleted &&
        widget.manager.hasAllRequiredSystemModules) {
      if (mounted) {
        setState(() {
          _status = 'Bodock 준비 중...';
          _subStatus = null;
          _progress = 0.55;
        });
      }
      try {
        await widget.manager
            .silentSyncAndForceUpdateAll(timeout: const Duration(seconds: 5))
            .timeout(const Duration(seconds: 5), onTimeout: () => 0);
      } catch (e) {
        // Offline or slow network: proceed directly to boot without blocking.
        debugPrint(
          '[BodockOobeFallback] boot auto-update skipped: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
      if (mounted) {
        widget.onReady();
      }
      return;
    }

    // Step 1 (Auto): Download & verify all required Layer 1A System Modules.
    try {
      await widget.manager.installRequiredSystemModules(
        onProgress: (status, progress, completed, total) {
          if (!mounted) return;
          setState(() {
            _status = status;
            _subStatus = total > 0
                ? '필수 시스템 모듈 ($completed/$total) · ${BodockDomains.cdnHost}'
                : null;
            _progress = 0.05 + (progress * 0.60);
          });
        },
      );
    } catch (e) {
      if (!mounted) return;
      if (widget.manager.oobeCompleted) {
        debugPrint(
          '[BodockOobeFallback] Continuing offline boot for completed OOBE profile (hasAllRequired=${widget.manager.hasAllRequiredSystemModules}): $e',
        );
        widget.onReady();
        return;
      }
      if (kIsWeb && !widget.manager.oobeCompleted) {
        // On Web fresh origins, native Flutter OOBE does not require .sys.BDM EVC binaries.
        debugPrint(
          '[BodockOobeFallback] Web sysmod download skipped on fresh origin: $e',
        );
      } else {
        setState(() {
          _error =
              '필수 시스템 모듈(Layer 1A)을 다운로드하지 못했습니다.\n네트워크 연결을 확인한 뒤 다시 시도해 주세요.\n(${BodockErrorSanitizer.sanitize(e)})';
          _status = '시스템 모듈 다운로드 오류';
          _subStatus = null;
        });
        return;
      }
    }

    // If OOBE was already completed (system modules were just repaired), boot now.
    if (widget.manager.oobeCompleted) {
      if (mounted) {
        setState(() {
          _status = 'Bodock 시작 준비 완료!';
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
          _status = 'Bodock 스토어 카탈로그 불러오는 중...';
          _subStatus = '역할별 공식 퍼스트파티 모듈 목록 확인 중...';
          _progress = 0.80;
        });
      }
      await widget.manager.fetchRegistry(force: true);
      final dedupedFirstMods = <String, BodockModuleManifest>{};
      for (final m in widget.manager.allCatalogModules) {
        final canonical = BodockModuleIds.canonicalize(m.id);
        if (m.layer != BodockLayer.firstmod ||
            BodockModuleManager.hiddenStudentModuleIds.contains(m.id) ||
            BodockModuleManager.hiddenLegacyModuleIds.contains(m.id) ||
            BodockModuleManager.hiddenStudentModuleIds.contains(canonical) ||
            BodockModuleManager.hiddenLegacyModuleIds.contains(canonical)) {
          continue;
        }
        final existing = dedupedFirstMods[canonical];
        if (existing == null ||
            BodockModuleManager.shouldPreferModuleCandidate(m, existing)) {
          dedupedFirstMods[canonical] = m;
        }
      }
      final firstMods = dedupedFirstMods.values.toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      if (!mounted) return;
      final returnedFromTeacherOAuth =
          widget.manager.teacherEmail.trim().isNotEmpty;
      setState(() {
        _allFirstPartyCandidates = firstMods;
        if (widget.manager.schoolId.isNotEmpty) {
          _schoolIdController.text = widget.manager.schoolId;
        }
        if (widget.manager.schoolName.isNotEmpty) {
          _schoolNameController.text = widget.manager.schoolName;
        }
        _atptCode = widget.manager.atptCode;
        _sdSchulCode = widget.manager.sdSchulCode;
        _comciganCode = widget.manager.comciganCode;
        _grade = widget.manager.grade;
        _classNo = widget.manager.classNo;
        if (returnedFromTeacherOAuth) {
          _selectedRole = 'teacher';
          _step = _BootstrapStep.schoolRegistration;
        } else {
          _step = _BootstrapStep.roleSelection;
        }
        _progress = 0.90;
        _subStatus = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            '스토어 카탈로그를 불러오지 못했습니다.\n네트워크 상태를 확인하고 다시 시도해 주세요.\n(${BodockErrorSanitizer.sanitize(e)})';
        _status = '카탈로그 연결 오류';
        _subStatus = null;
      });
    }
  }

  bool get _hasValidResolvedNeisSchool {
    final code = _sdSchulCode.trim();
    final office = _atptCode.trim().toUpperCase();
    return BodockModuleManager.isValidNeisSchoolCode(code) &&
        BodockModuleManager.isValidNeisOfficeCode(office);
  }

  List<BodockSchoolLookupResult> _filterValidNeisCandidates(
    List<BodockSchoolLookupResult> raw,
  ) {
    return raw
        .where(
          (c) =>
              BodockModuleManager.isValidNeisSchoolCode(c.sdSchulCode) &&
              BodockModuleManager.isValidNeisOfficeCode(c.atptCode),
        )
        .toList();
  }

  void _selectSchoolCandidate(BodockSchoolLookupResult res) {
    final validCode = BodockModuleManager.isValidNeisSchoolCode(res.sdSchulCode);
    final validOffice = BodockModuleManager.isValidNeisOfficeCode(res.atptCode);
    if (!validCode || !validOffice) {
      setState(() {
        _lookupResult = null;
        _atptCode = '';
        _sdSchulCode = '';
        _comciganCode = 0;
        _schoolIdError =
            '유효한 NEIS 학교코드(6~10자리 숫자) 또는 교육청코드([A-Z][0-9]{2})가 아닙니다.';
      });
      return;
    }
    setState(() {
      _lookupResult = res;
      _schoolCandidates = const [];
      if (res.schoolName.isNotEmpty) {
        _schoolNameController.text = res.schoolName;
      }
      _atptCode = res.atptCode.trim().toUpperCase();
      _sdSchulCode = res.sdSchulCode.trim();
      _comciganCode = res.comciganCode;
      _schoolIdError = null;
    });
  }

  Future<void> _lookupSchoolId() async {
    if (_lookingUpSchool || _loggingInTeacher || _savingProfile) return;
    final query = _schoolIdController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _schoolIdError = '학교 이름을 입력해 주세요.';
      });
      return;
    }

    setState(() {
      _lookingUpSchool = true;
      _schoolIdError = null;
      _lookupResult = null;
      _schoolCandidates = const [];
      _atptCode = '';
      _sdSchulCode = '';
      _comciganCode = 0;
    });

    try {
      final rawCandidates = await widget.manager.lookupSchoolsByName(query);
      if (!mounted) return;
      final candidates = _filterValidNeisCandidates(rawCandidates);
      if (candidates.isEmpty) {
        setState(() {
          _lookingUpSchool = false;
          _schoolIdError = 'NEIS에서 학교를 찾을 수 없습니다 ($query). 학교 이름을 정확히 입력해 주세요.';
        });
      } else if (candidates.length == 1) {
        setState(() {
          _lookingUpSchool = false;
        });
        _selectSchoolCandidate(candidates.first);
      } else {
        setState(() {
          _lookingUpSchool = false;
          _schoolCandidates = candidates;
          _schoolIdError = '동명 학교가 여러 곳입니다. 아래 목록에서 학교를 선택해 주세요.';
        });
      }
    } on BodockNeisLookupException catch (e) {
      if (!mounted) return;
      setState(() {
        _lookingUpSchool = false;
        _schoolIdError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lookingUpSchool = false;
        _schoolIdError = 'NEIS 학교 조회 중 오류: ${BodockErrorSanitizer.sanitize(e)}';
      });
    }
  }

  Future<void> _startTeacherGoogleLogin() async {
    if (_loggingInTeacher || _lookingUpSchool || _savingProfile) return;
    setState(() {
      _loggingInTeacher = true;
      _teacherAuthError = null;
      _teacherAuthMessage = '브라우저에서 Bodock Google 교사 로그인을 완료해 주세요...';
      _schoolIdError = null;
    });

    final res = await widget.manager.startTeacherGoogleLogin();
    if (!mounted) return;

    setState(() {
      _loggingInTeacher = false;
      if (res.success && res.email.trim().isNotEmpty) {
        final label = res.teacherName.isNotEmpty
            ? '${res.teacherName} (${res.email})'
            : res.email;
        _teacherAuthMessage = '교사 인증 완료: $label';
        _teacherAuthError = null;
        if (res.schoolId.isNotEmpty) {
          _schoolIdController.text = res.schoolId;
        }
        if (res.schoolName.isNotEmpty) {
          _schoolNameController.text = res.schoolName;
        }
        if (res.schoolLookup != null) {
          _lookupResult = res.schoolLookup;
          _atptCode = res.schoolLookup!.atptCode.trim().toUpperCase();
          _sdSchulCode = res.schoolLookup!.sdSchulCode.trim();
          _comciganCode = res.schoolLookup!.comciganCode;
        } else {
          _atptCode = widget.manager.atptCode.trim().toUpperCase();
          _sdSchulCode = widget.manager.sdSchulCode.trim();
          _comciganCode = widget.manager.comciganCode;
        }
      } else if ((res.error ?? '').contains('이동 중')) {
        _loggingInTeacher = true;
        _teacherAuthMessage = res.error;
        _teacherAuthError = null;
      } else {
        _teacherAuthMessage = null;
        _teacherAuthError = res.error ?? '교사 Google 로그인에 실패했습니다.';
      }
    });
  }

  Future<void> _submitSchoolRegistration() async {
    if (_savingProfile || _loggingInTeacher || _lookingUpSchool) return;
    if (_selectedRole == 'teacher' &&
        widget.manager.teacherEmail.trim().isEmpty) {
      const msg =
          '교사 모드(웹·앱 공통)는 Google 계정 로그인이 필수입니다. 먼저 Google 계정으로 교사 로그인을 완료해 주세요.';
      setState(() {
        _teacherAuthError = msg;
      });
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: const Text(msg),
          backgroundColor: const Color(0xFF991B1B),
          persist: false,
          action: SnackBarAction(
            label: 'Google 로그인',
            textColor: Colors.white,
            onPressed: (_loggingInTeacher || _lookingUpSchool || _savingProfile)
                ? () {}
                : _startTeacherGoogleLogin,
          ),
        ),
      );
      return;
    }
    final schoolId = _schoolIdController.text.trim();
    if (schoolId.isEmpty) {
      final isTeacher = _selectedRole == 'teacher';
      final msg = isTeacher
          ? '학교 이름을 입력해 주세요. (교사 모드에서는 아래에서 학교 등록을 건너뛰고 다음으로 이동할 수 있습니다.)'
          : '학교 이름을 입력해 주세요.';
      setState(() {
        _schoolIdError = msg;
      });
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: const Color(0xFF991B1B),
          duration: const Duration(seconds: 5),
          persist: false,
          action: isTeacher
              ? SnackBarAction(
                  label: '학교 나중에 등록',
                  textColor: Colors.white,
                  onPressed: _advanceToModulePicker,
                )
              : null,
        ),
      );
      return;
    }

    final showGradeClass =
        _selectedRole == 'student' || _selectedRole == 'class';
    if (showGradeClass &&
        _dedicatedRoom &&
        _roomIdController.text.trim().isEmpty) {
      setState(() {
        _roomIdError = '전용 교실 ID를 입력해 주세요 (예: music1, science2).';
      });
      return;
    }

    if (_schoolCandidates.length > 1 && !_hasValidResolvedNeisSchool) {
      setState(() {
        _schoolIdError = '동명 학교가 여러 곳입니다. 아래 목록에서 학교를 선택해 주세요.';
      });
      return;
    }

    setState(() {
      _schoolIdError = null;
      _roomIdError = null;
      _savingProfile = true;
    });

    try {
      // Auto-lookup once if no valid NEIS school code + office code has been resolved yet.
      if (!_hasValidResolvedNeisSchool) {
        final rawCandidates = await widget.manager.lookupSchoolsByName(schoolId);
        if (!mounted) return;
        final candidates = _filterValidNeisCandidates(rawCandidates);
        if (candidates.isEmpty) {
          setState(() {
            _savingProfile = false;
            _lookupResult = null;
            _schoolCandidates = const [];
            _atptCode = '';
            _sdSchulCode = '';
            _comciganCode = 0;
            _schoolIdError =
                'NEIS에서 학교를 찾을 수 없습니다 ($schoolId). 유효한 학교를 조회·선택해야 다음 단계로 진행할 수 있습니다.';
          });
          return;
        }
        if (candidates.length > 1) {
          setState(() {
            _savingProfile = false;
            _schoolCandidates = candidates;
            _schoolIdError = '동명 학교가 여러 곳입니다. 아래 목록에서 학교를 선택해 주세요.';
          });
          return;
        }
        final res = candidates.first;
        _lookupResult = res;
        if (_schoolNameController.text.trim().isEmpty &&
            res.schoolName.isNotEmpty) {
          _schoolNameController.text = res.schoolName;
        }
        _atptCode = res.atptCode.trim().toUpperCase();
        _sdSchulCode = res.sdSchulCode.trim();
        _comciganCode = res.comciganCode;
      }

      if (!mounted) return;
      if (!_hasValidResolvedNeisSchool) {
        setState(() {
          _savingProfile = false;
          _schoolIdError =
              '유효한 NEIS 학교코드와 교육청코드가 확인되지 않아 다음 단계로 진행할 수 없습니다.';
        });
        return;
      }
      _advanceToModulePicker();
    } on BodockNeisLookupException catch (e) {
      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _schoolIdError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _schoolIdError = '학교 정보 확인 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}';
      });
    }
  }

  void _advanceToModulePicker() {
    if (!mounted) return;
    final matched = _allFirstPartyCandidates
        .where((m) => m.supportsRole(_selectedRole))
        .toList();
    setState(() {
      _savingProfile = false;
      _schoolIdError = null;
      _roomIdError = null;
      _roleMatchedCandidates = matched;
      _selectedIds
        ..clear()
        ..addAll(matched.map((m) => m.id));
      _step = _BootstrapStep.modulePicker;
    });
  }

  Future<void> _finalizeOobeProfile() async {
    final roomId = _dedicatedRoom ? _roomIdController.text.trim() : '';
    final resolvedSchoolId = _sdSchulCode.isNotEmpty
        ? _sdSchulCode
        : (_lookupResult?.schoolId.isNotEmpty == true
            ? _lookupResult!.schoolId
            : _schoolIdController.text.trim());
    final resolvedSchoolName = _schoolNameController.text.trim().isNotEmpty
        ? _schoolNameController.text.trim()
        : (_lookupResult?.schoolName.isNotEmpty == true
            ? _lookupResult!.schoolName
            : _schoolIdController.text.trim());
    await widget.manager.saveOobeProfile(
      role: _selectedRole,
      schoolId: resolvedSchoolId,
      schoolName: resolvedSchoolName,
      grade: _grade,
      classNo: _classNo,
      comciganCode: _comciganCode,
      atptCode: _atptCode,
      sdSchulCode: _sdSchulCode,
    );
    await widget.manager.syscalls.ipcCall('sys-school', 'setProfile', {
      'dedicatedRoom': _dedicatedRoom,
      'roomId': roomId,
      'cafeteriaNum': _cafeteriaNum,
    });
  }

  Future<void> _skipModuleInstall() async {
    if (_savingProfile) return;
    setState(() => _savingProfile = true);
    try {
      await _finalizeOobeProfile();
      if (!mounted) return;
      widget.onReady();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _error = '학교 프로필 저장 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}';
      });
    }
  }

  Future<void> _installChosenModules() async {
    if (_savingProfile) return;
    setState(() {
      _savingProfile = true;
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
    final failedDetails = <String>[];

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
      } catch (e) {
        failedNames.add(mod.name);
        failedDetails.add('${mod.name}: ${BodockErrorSanitizer.sanitize(e)}');
      }
    }

    if (!mounted) return;
    if (failedNames.isNotEmpty) {
      final isAllFailed = targets.length == failedNames.length;
      final header = isAllFailed
          ? '선택한 모듈 설치에 실패했습니다 (${failedNames.join(', ')}).'
          : '일부 모듈 설치에 실패했습니다 (${failedNames.join(', ')}).';
      setState(() {
        _savingProfile = false;
        _step = _BootstrapStep.modulePicker;
        _error = '$header\n${failedDetails.join('\n')}';
      });
      return;
    }

    try {
      await _finalizeOobeProfile();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingProfile = false;
        _step = _BootstrapStep.modulePicker;
        _error = '학교 프로필 저장 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}';
      });
      return;
    }

    if (!mounted) return;
    widget.onReady();
  }

  void _continueOffline() {
    final allowEmptySchool = widget.manager.userRole == 'teacher';
    if (!widget.manager.oobeCompleted ||
        (!allowEmptySchool && widget.manager.schoolId.trim().isEmpty)) {
      setState(() {
        _error = null;
        _subStatus = null;
        if (widget.manager.schoolId.isNotEmpty &&
            _schoolIdController.text.isEmpty) {
          _schoolIdController.text = widget.manager.schoolId;
        }
        if (widget.manager.schoolName.isNotEmpty &&
            _schoolNameController.text.isEmpty) {
          _schoolNameController.text = widget.manager.schoolName;
        }
        _atptCode = widget.manager.atptCode;
        _sdSchulCode = widget.manager.sdSchulCode;
        _comciganCode = widget.manager.comciganCode;
        _grade = widget.manager.grade;
        _classNo = widget.manager.classNo;
        _step = _BootstrapStep.roleSelection;
      });
      return;
    }
    widget.onReady();
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final themed = Theme(
      data: bodockThemeData(),
      child: child,
    );
    if (Localizations.of<MaterialLocalizations>(
            context, MaterialLocalizations) !=
        null) {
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
        backgroundColor: BodockColors.background,
        body: Center(
          child: SingleChildScrollView(
            controller: _pageScrollController,
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.sizeOf(context).width < 400 ? 16 : 28,
              vertical: 24,
            ),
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

  static const List<_BootstrapStep> _wizardSteps = [
    _BootstrapStep.roleSelection,
    _BootstrapStep.schoolRegistration,
    _BootstrapStep.modulePicker,
  ];

  int _stepNumberFor(_BootstrapStep step) {
    final idx = _wizardSteps.indexOf(step);
    return idx >= 0 ? idx + 1 : 1;
  }

  Widget _buildStepHeader({
    required _BootstrapStep step,
    required String heading,
    required String subtitle,
  }) {
    final currentStep = _stepNumberFor(step);
    final totalSteps = _wizardSteps.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: BodockColors.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: BodockColors.cyan.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                'Bodock 초기 설정 · STEP $currentStep / $totalSteps',
                style: const TextStyle(
                  color: BodockColors.cyan,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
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
          step: _BootstrapStep.roleSelection,
          heading: '사용 역할을 선택해 주세요',
          subtitle:
              '핵심 시스템 모듈(${BodockModuleManager.requiredSystemModuleIds.length}개)이 준비되었습니다. 선택한 역할에 맞는 Bodock 환경과 스토어 모듈을 구성합니다.',
        ),
        const SizedBox(height: 20),
        for (final role in roles) ...[
          _buildRoleCard(
            id: role.id,
            title: role.title,
            subtitle: role.subtitle,
            icon: role.icon,
            selected: _selectedRole == role.id,
            disabled: false,
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: BodockColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 48),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          onPressed: () {
            setState(() {
              _schoolIdError = null;
              _roomIdError = null;
              _teacherAuthError = null;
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
    bool disabled = false,
  }) {
    final isSelected = selected && !disabled;
    return Opacity(
      opacity: disabled ? 0.48 : 1.0,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: disabled
            ? null
            : () {
                if (_selectedRole == id) return;
                setState(() {
                  _selectedRole = id;
                  _teacherAuthError = null;
                  _schoolIdError = null;
                  _roomIdError = null;
                  _roleMatchedCandidates = const [];
                  _selectedIds.clear();
                });
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isSelected
                ? BodockColors.elevated
                : BodockColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected
                  ? BodockColors.cyan
                  : BodockColors.border,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isSelected
                      ? BodockColors.primary.withValues(alpha: 0.25)
                      : BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: isSelected
                      ? BodockColors.cyan
                      : BodockColors.textSecondary,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (disabled) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: BodockColors.card,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: BodockColors.border),
                            ),
                            child: const Text(
                              '준비 중 · 비활성화',
                              style: TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                disabled
                    ? Icons.lock_outline_rounded
                    : (isSelected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded),
                color: disabled
                    ? BodockColors.textSecondary
                    : (isSelected ? BodockColors.cyan : BodockColors.border),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSchoolRegistrationView() {
    final isTeacher = _selectedRole == 'teacher';
    final showGradeClass =
        _selectedRole == 'student' || _selectedRole == 'class';
    final roleBadge = BodockModuleManager.roleAudienceLabel(_selectedRole);
    final hasSchool = _sdSchulCode.isNotEmpty ||
        _schoolIdController.text.trim().isNotEmpty;
    final previewSchoolId = _sdSchulCode.isNotEmpty
        ? _sdSchulCode.toLowerCase()
        : _schoolIdController.text.trim().toLowerCase();
    final classCode = '$_grade${_classNo.toString().padLeft(2, '0')}';
    final rawRoomId = _roomIdController.text.trim().toLowerCase();
    final classroomIdentifier = BodockDomains.classroomLinkPreview(
      schoolId: hasSchool ? previewSchoolId : '',
      dedicatedRoom: _dedicatedRoom,
      roomId: rawRoomId,
      classCode: classCode,
    );
    final hasResolvedMetadata = _hasValidResolvedNeisSchool ||
        _comciganCode > 0;
    final schoolNameField = TextField(
      controller: _schoolIdController,
      enabled: !_lookingUpSchool &&
          !_loggingInTeacher &&
          !_savingProfile,
      style: const TextStyle(color: Colors.white),
      onSubmitted: (_) => _lookupSchoolId(),
      onChanged: (_) {
        setState(() {
          _schoolIdError = null;
          _lookupResult = null;
          _schoolCandidates = const [];
          _schoolNameController.clear();
          _atptCode = '';
          _sdSchulCode = '';
          _comciganCode = 0;
        });
      },
      decoration: InputDecoration(
        labelText: '학교 이름',
        hintText: '예: 양동중학교',
        errorText: _schoolIdError,
        prefixIcon: const Icon(
          Icons.apartment_rounded,
          color: BodockColors.cyan,
        ),
        filled: true,
        fillColor: BodockColors.background,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
    final schoolLookupButton = FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF1E293B),
        foregroundColor: BodockColors.cyan,
        minimumSize: const Size(48, 48),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: BodockColors.cyan.withAlpha(90),
          ),
        ),
      ),
      onPressed: (_lookingUpSchool || _loggingInTeacher || _savingProfile)
          ? null
          : _lookupSchoolId,
      icon: _lookingUpSchool
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: BodockColors.cyan,
              ),
            )
          : const Icon(Icons.search_rounded, size: 18),
      label: const Text(
        '학교 조회',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
    );
    final schoolLookupControls = LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 480) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              schoolNameField,
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: schoolLookupButton,
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: schoolNameField),
            const SizedBox(width: 10),
            SizedBox(height: 54, child: schoolLookupButton),
          ],
        );
      },
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeader(
          step: _BootstrapStep.schoolRegistration,
          heading: '학교 등록 (${BodockModuleManager.roleLabel(_selectedRole)} 모드 · NEIS 자동 연동)',
          subtitle: isTeacher
              ? '교사 모드(웹·앱 공통)는 Google 계정 로그인이 필수입니다. 로그인 후 소속 학교 정보와 Google 드라이브(appDataFolder)가 자동으로 연동됩니다.'
              : '$roleBadge · 학교 이름을 조회하면 교육청 코드와 NEIS 학교 코드가 자동으로 연동됩니다.',
        ),
        const SizedBox(height: 20),
        if (isTeacher) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: BodockColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: BodockColors.primary.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF0F172A),
                    minimumSize: const Size(0, 48),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: (_loggingInTeacher || _lookingUpSchool || _savingProfile)
                      ? null
                      : _startTeacherGoogleLogin,
                  icon: _loggingInTeacher
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF0F172A),
                          ),
                        )
                      : const Icon(Icons.login_rounded),
                  label: Text(
                    _loggingInTeacher
                        ? 'Google 교사 로그인 대기 중...'
                        : 'Google 계정으로 교사 로그인 (Bodock)',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (_teacherAuthMessage != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        _loggingInTeacher
                            ? Icons.hourglass_top_rounded
                            : Icons.verified_user_rounded,
                        size: 16,
                        color: BodockColors.cyan,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _teacherAuthMessage!,
                          style: const TextStyle(
                            color: BodockColors.cyan,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_teacherAuthError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _teacherAuthError!,
                    style: const TextStyle(
                      color: Color(0xFFF87171),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Row(
            children: [
              Expanded(child: Divider(color: Color(0xFF1F2937))),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '로그인 후 소속 학교 검색 (NEIS)',
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                ),
              ),
              Expanded(child: Divider(color: Color(0xFF1F2937))),
            ],
          ),
          const SizedBox(height: 14),
        ],
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              schoolLookupControls,
              if (_schoolCandidates.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: BodockColors.cyan.withAlpha(80),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '검색 결과 ${_schoolCandidates.length}건 · 학교를 선택해 주세요',
                        style: const TextStyle(
                          color: BodockColors.cyan,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final cand in _schoolCandidates)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _selectSchoolCandidate(cand),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: BodockColors.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: BodockColors.border),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.school_outlined,
                                    size: 18,
                                    color: BodockColors.cyan,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          cand.schoolName,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          [
                                            if (cand.officeName.isNotEmpty)
                                              cand.officeName
                                            else if (cand.atptCode.isNotEmpty)
                                              cand.atptCode,
                                            if (cand.schoolKind.isNotEmpty)
                                              cand.schoolKind,
                                            cand.sdSchulCode,
                                          ].join(' · '),
                                          style: const TextStyle(
                                            color: Color(0xFF94A3B8),
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: BodockColors.cyan,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              if (hasResolvedMetadata) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: BodockColors.cyan.withAlpha(95),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.cloud_done_rounded,
                            size: 15,
                            color: BodockColors.cyan,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'NEIS · Bodock 학교 연동 완료',
                            style: TextStyle(
                              color: BodockColors.cyan,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _buildInfoBadge(
                            '학교명',
                            _schoolNameController.text.trim().isNotEmpty
                                ? _schoolNameController.text.trim()
                                : '미지정',
                          ),
                          _buildInfoBadge(
                            '교육청 코드',
                            _atptCode.isNotEmpty ? _atptCode : '미조회',
                          ),
                          _buildInfoBadge(
                            'NEIS 학교 코드',
                            _sdSchulCode.isNotEmpty ? _sdSchulCode : '미조회',
                          ),
                          _buildInfoBadge(
                            '컴시간 코드',
                            _comciganCode > 0 ? '$_comciganCode' : '미조회',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _schoolNameController,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: '학교명 (자동 입력 / 직접 수정 가능)',
                  hintText: '예: 보독고등학교',
                  prefixIcon: const Icon(
                    Icons.badge_outlined,
                    color: Color(0xFF94A3B8),
                  ),
                  filled: true,
                  fillColor: BodockColors.background,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (showGradeClass) ...[
                const SizedBox(height: 16),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _dedicatedRoom
                          ? BodockColors.cyan.withValues(alpha: 0.65)
                          : BodockColors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.meeting_room_rounded,
                        size: 18,
                        color: _dedicatedRoom
                            ? BodockColors.cyan
                            : const Color(0xFF94A3B8),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '전용 교실 / 교과 교실 모드',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '음악실·과학실 등 교과 전용실 ID로 연동합니다',
                              style: TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _dedicatedRoom,
                        activeThumbColor: BodockColors.cyan,
                        onChanged: (v) {
                          setState(() {
                            _dedicatedRoom = v;
                            _roomIdError = null;
                          });
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_dedicatedRoom)
                  TextField(
                    controller: _roomIdController,
                    style: const TextStyle(color: Colors.white),
                    onChanged: (_) => setState(() => _roomIdError = null),
                    decoration: InputDecoration(
                      labelText: '전용 교실 ID (roomId)',
                      hintText: '예: music1, science2, art1',
                      errorText: _roomIdError,
                      prefixIcon: const Icon(
                        Icons.tag_rounded,
                        color: BodockColors.cyan,
                      ),
                      filled: true,
                      fillColor: BodockColors.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  )
                else
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final gradeStepper = _buildNumberStepper(
                        label: '학년',
                        value: _grade,
                        min: 1,
                        max: 6,
                        onChanged: (v) => setState(() => _grade = v),
                      );
                      final classStepper = _buildNumberStepper(
                        label: '반',
                        value: _classNo,
                        min: 1,
                        max: 30,
                        onChanged: (v) => setState(() => _classNo = v),
                      );
                      if (constraints.maxWidth < 340) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            gradeStepper,
                            const SizedBox(height: 10),
                            classStepper,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: gradeStepper),
                          const SizedBox(width: 12),
                          Expanded(child: classStepper),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: BodockColors.border),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.restaurant_rounded,
                            size: 16,
                            color: Color(0xFF94A3B8),
                          ),
                          SizedBox(width: 8),
                          Text(
                            '급식실 번호',
                            style: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final numVal in const [1, 2, 3, 4])
                            ChoiceChip(
                              label: Text('$numVal'),
                              selected: _cafeteriaNum == numVal,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              selectedColor: BodockColors.primary,
                              backgroundColor: BodockColors.surface,
                              side: BorderSide(
                                color: _cafeteriaNum == numVal
                                    ? BodockColors.cyan
                                    : BodockColors.border,
                              ),
                              labelStyle: TextStyle(
                                color: _cafeteriaNum == numVal
                                    ? Colors.white
                                    : const Color(0xFFCBD5E1),
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              onSelected: (_) =>
                                  setState(() => _cafeteriaNum = numVal),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '연동 계정 식별자: $classroomIdentifier',
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (isTeacher &&
            _teacherAuthError != null &&
            widget.manager.teacherEmail.trim().isEmpty) ...[
          Container(
            key: const Key('oobe-step2-teacher-auth-banner'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF450A0A),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFF87171).withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFFCA5A5),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _teacherAuthError!,
                    style: const TextStyle(
                      color: Color(0xFFFECACA),
                      fontSize: 12.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('oobe-step2-banner-login-btn'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0xFFDC2626),
                    minimumSize: const Size(48, 48),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onPressed: (_loggingInTeacher || _lookingUpSchool || _savingProfile)
                      ? null
                      : _startTeacherGoogleLogin,
                  child: const Text(
                    'Google 로그인',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_schoolIdError != null) ...[
          Container(
            key: const Key('oobe-step2-school-error-banner'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF450A0A).withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFFF87171).withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.school_outlined,
                  color: Color(0xFFFCA5A5),
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _schoolIdError!,
                    style: const TextStyle(
                      color: Color(0xFFFEE2E2),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
                if (_selectedRole == 'teacher' &&
                    _schoolIdController.text.trim().isEmpty &&
                    widget.manager.teacherEmail.trim().isNotEmpty) ...[
                  const SizedBox(width: 10),
                  OutlinedButton(
                    key: const Key('oobe-step2-skip-school-btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFFFCA5A5)),
                      minimumSize: const Size(48, 48),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: _advanceToModulePicker,
                    child: const Text(
                      '학교 나중에 등록',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            OutlinedButton(
              key: const Key('oobe-step2-prev-btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFCBD5E1),
                side: const BorderSide(color: Color(0xFF334155)),
                minimumSize: const Size(48, 48),
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.padded,
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              ),
              onPressed: () => setState(() {
                _teacherAuthError = null;
                _schoolIdError = null;
                _roomIdError = null;
                _lookingUpSchool = false;
                _loggingInTeacher = false;
                _savingProfile = false;
                _step = _BootstrapStep.roleSelection;
              }),
              child: const Text('이전'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const Key('oobe-step2-next-btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: (_savingProfile || _loggingInTeacher || _lookingUpSchool)
                    ? null
                    : _submitSchoolRegistration,
                child: _savingProfile
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: BodockColors.background,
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

  Widget _buildInfoBadge(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: BodockColors.border),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(
          color: Color(0xFFE2E8F0),
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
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
        color: BodockColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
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
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: BodockColors.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.padded,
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
                  minimumSize: const Size(48, 48),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                onPressed: _continueOffline,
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
              colors: [BodockColors.primary, BodockColors.cyan],
            ),
          ),
          alignment: Alignment.center,
          child: const Text(
            'B',
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w900,
              color: Colors.white,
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
            color: BodockColors.cyan,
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
    final candidateCodes = <String>[
      _sdSchulCode.trim(),
      if (_lookupResult != null) _lookupResult!.sdSchulCode.trim(),
      if (_lookupResult != null) _lookupResult!.schoolId.trim(),
      widget.manager.sdSchulCode.trim(),
      widget.manager.schoolId.trim(),
    ];
    final verifiedNeisCode = candidateCodes.firstWhere(
      BodockModuleManager.isValidNeisSchoolCode,
      orElse: () => '',
    );
    final schoolNameText = _schoolNameController.text.trim();
    final schoolDisplay = schoolNameText.isNotEmpty &&
            verifiedNeisCode.isNotEmpty &&
            schoolNameText != verifiedNeisCode
        ? '$schoolNameText · NEIS 코드($verifiedNeisCode)'
        : (verifiedNeisCode.isNotEmpty
            ? 'NEIS 코드($verifiedNeisCode)'
            : (schoolNameText.isNotEmpty
                ? schoolNameText
                : '학교 미등록 (나중에 등록)'));
    const visibleWithoutScroll = 6;
    final overflowCount = _roleMatchedCandidates.length > visibleWithoutScroll
        ? _roleMatchedCandidates.length - visibleWithoutScroll
        : 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStepHeader(
          step: _BootstrapStep.modulePicker,
          heading: '$roleAudience 공식 모듈 선택',
          subtitle:
              '$schoolDisplay · $roleAudience 역할에 최적화된 공식 퍼스트파티 모듈만 표시됩니다. 원치 않는 항목은 해제할 수 있습니다.',
        ),
        const SizedBox(height: 16),
        Container(
          constraints: BoxConstraints(
            maxHeight: math
                .min(440.0, MediaQuery.sizeOf(context).height * 0.45)
                .clamp(200.0, 440.0),
          ),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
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
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Material(
                        type: MaterialType.transparency,
                        child: Scrollbar(
                          controller: _moduleListScrollController,
                          thumbVisibility: true,
                          child: ListView.builder(
                            controller: _moduleListScrollController,
                            shrinkWrap: true,
                            itemCount: _roleMatchedCandidates.length,
                            itemBuilder: (context, index) {
                              final mod = _roleMatchedCandidates[index];
                              final checked = _selectedIds.contains(mod.id);
                              return CheckboxListTile(
                                value: checked,
                                activeColor: BodockColors.cyan,
                                checkColor: BodockColors.background,
                                title: Text(
                                  '${mod.name} (권장)',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                  ),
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
                      ),
                    ),
                    if (overflowCount > 0)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: BodockColors.border),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.unfold_more_rounded,
                              size: 15,
                              color: BodockColors.cyan,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '외 $overflowCount개 더 있음 · 스크롤하여 전체 ${_roleMatchedCandidates.length}개 확인',
                                overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        FocusTraversalGroup(
          child: Row(
              children: [
                OutlinedButton(
                  key: const Key('oobe-step3-prev-btn'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.textPrimary,
                    side: const BorderSide(color: BodockColors.border),
                    minimumSize: const Size(72, 48),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                  ),
                  onPressed: _savingProfile
                      ? null
                      : () {
                          ScaffoldMessenger.maybeOf(context)
                              ?.hideCurrentSnackBar();
                          setState(() {
                            _error = null;
                            _step = _BootstrapStep.schoolRegistration;
                          });
                        },
                  child: const Text('이전'),
                ),
                const SizedBox(width: 10),
                TextButton(
                  key: const Key('oobe-step3-skip-btn'),
                  style: TextButton.styleFrom(
                    foregroundColor: BodockColors.textSecondary,
                    minimumSize: const Size(76, 48),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                  ),
                  onPressed: _savingProfile
                      ? null
                      : () {
                          ScaffoldMessenger.maybeOf(context)
                              ?.hideCurrentSnackBar();
                          unawaited(_skipModuleInstall());
                        },
                  child: const Text('건너뛰기'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    key: const Key('oobe-step3-install-btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockColors.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _savingProfile
                        ? null
                        : () {
                            ScaffoldMessenger.maybeOf(context)
                                ?.hideCurrentSnackBar();
                            unawaited(_installChosenModules());
                          },
                    child: Text(
                      '선택한 모듈 ${_selectedIds.length}/${_roleMatchedCandidates.length}개 설치하고 시작',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
        ),
      ],
    );
  }
}
