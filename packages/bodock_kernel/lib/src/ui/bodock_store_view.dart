import 'dart:async' show FutureOr, unawaited;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart' show BodockModKind;
import '../models/bodock_module.dart';
import '../models/bodock_store_curation.dart';
import '../services/bodock_connectivity_service.dart';
import '../services/bodock_error_sanitizer.dart';
import '../evc/bodock_bdm_spec.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_local_bdm_sample_path_stub.dart'
    if (dart.library.io) 'bodock_local_bdm_sample_path_io.dart';
import 'bodock_modal_overlay_registry.dart';
import 'bodock_module_launcher.dart';

/// Bodock Module Store & Central Update Manager — used in unified Bodock.
/// Manages System (Layer 1A), First-Party (Layer 1B), and Second-Party / Third-Party (Layer 2) modules:
/// role-based filtering, one-tap install (including 2nd-party URL-only modules and sideloading),
/// semantic-version update detection, batch "Update All", and launch.
class BodockStoreView extends StatefulWidget {
  const BodockStoreView({
    super.key,
    required this.manager,
    this.onOpenModule,
    this.onModuleInstalled,
    this.onPickLocalFile,
    this.onClose,
  });

  final BodockModuleManager manager;
  final FutureOr<void> Function(BodockModuleManifest module)? onOpenModule;
  final Future<void> Function(BodockModuleManifest module)? onModuleInstalled;
  final Future<BodockPickedFile?> Function()? onPickLocalFile;
  final VoidCallback? onClose;

  /// Normalizes a module ID for Store deduplication and matching.
  @visibleForTesting
  static String normalizeStoreModuleId(String rawId) =>
      _BodockStoreViewState._normalizeStoreModuleId(rawId);

  /// Deduplicates Store catalog entries by canonical ID with deterministic precedence
  /// (installed > higher-trust layer > newer version > canonical ID).
  @visibleForTesting
  static List<BodockModuleManifest> dedupeCatalog(
    List<BodockModuleManifest> raw, {
    BodockModuleManager? manager,
  }) =>
      _BodockStoreViewState._dedupeCatalogWithManager(raw, manager: manager);

  @override
  State<BodockStoreView> createState() => _BodockStoreViewState();
}

class _BodockStoreViewState extends State<BodockStoreView> {
  String _filter = 'all';
  bool _showAllRoles = false;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _catalogScrollController = ScrollController();
  final ScrollController _updatesScrollController = ScrollController();
  String _searchQuery = '';
  String? _selectedTagId;
  String? _selectedSubjectId;
  String? _selectedGradeBandId;
  String? _selectedLessonPhaseId;
  bool _favoritesOnly = false;
  bool _recentOnly = false;
  final Set<String> _busyIds = {};
  int _refreshSeq = 0;
  bool _loading = false;
  bool _updatingAll = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_refresh());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _catalogScrollController.dispose();
    _updatesScrollController.dispose();
    super.dispose();
  }

  ScrollController get _activeScrollController =>
      _filter == 'updates_sysmod'
          ? _updatesScrollController
          : _catalogScrollController;

  void _scrollByDelta(ScrollController controller, double deltaY) {
    if (!controller.hasClients || deltaY == 0) return;
    final pos = controller.position;
    final target = (controller.offset + deltaY).clamp(0.0, pos.maxScrollExtent);
    if (target != controller.offset) {
      controller.jumpTo(target);
    }
  }

  void _scrollByPage(ScrollController controller, {required int direction}) {
    if (!controller.hasClients) return;
    final pos = controller.position;
    final step = (pos.viewportDimension * 0.85).clamp(180.0, 900.0);
    final target =
        (controller.offset + step * direction).clamp(0.0, pos.maxScrollExtent);
    bodockScrollToOffset(
      controller,
      target,
      context: context,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  bool _matchesSearch(BodockModuleManifest m) {
    if (BodockStoreCuration.isExcludedCodockModule(m) &&
        _findInstalledModule(m) == null) {
      return false;
    }
    final q = _searchQuery.trim();
    if (q.isEmpty) return true;
    return BodockStoreCuration.searchScore(
          m,
          q,
          currentRole: widget.manager.userRole,
        ) >
        0;
  }

  void _resetSearchAndFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedTagId = null;
      _selectedSubjectId = null;
      _selectedGradeBandId = null;
      _selectedLessonPhaseId = null;
      _favoritesOnly = false;
      _recentOnly = false;
      _filter = 'all';
    });
  }

  static String _normalizeStoreModuleId(String rawId) {
    final canonical = BodockModuleLauncher.normalizeModuleId(rawId);
    final normalized = canonical
        .trim()
        .toLowerCase()
        .replaceAll('_', '-')
        .replaceFirst(RegExp(r'^(mod-|sys-|first-|second-|third-)'), '')
        .replaceAll(RegExp(r'-(teacher|student|class)$'), '');
    return switch (normalized) {
      'taskdock' => 'assessment',
      'eatdock' => 'meal',
      'eatcall' || 'mealcall' => 'meal-call',
      'msgdock' || 'classmsg' => 'class-msg',
      'clockdock' => 'clock',
      'clouddock' => 'cloud',
      'filesdock' => 'files',
      'calcdock' => 'calculator',
      'randomdock' => 'random',
      'board-tools' => 'pendock',
      _ => normalized,
    };
  }

  BodockModuleManifest? _findInstalledModule(BodockModuleManifest mod) {
    final exact = widget.manager.getInstalled(mod.id);
    if (exact != null) return exact;
    final targetKey = _normalizeStoreModuleId(mod.id);
    for (final inst in widget.manager.installedModules) {
      if (_normalizeStoreModuleId(inst.id) == targetKey) {
        return inst;
      }
    }
    return null;
  }

  BodockModuleManifest? _findPendingUpdate(BodockModuleManifest mod) {
    final exact = widget.manager.getAvailableUpdate(mod.id);
    if (exact != null) return exact;
    final targetKey = _normalizeStoreModuleId(mod.id);
    for (final upd in widget.manager.availableUpdates) {
      if (_normalizeStoreModuleId(upd.id) == targetKey) {
        return upd;
      }
    }
    return null;
  }

  static bool _isNewerVersion(String remote, String local) =>
      BodockModuleManager.isNewerVersion(remote, local);

  static bool _isHiddenModule(BodockModuleManifest m) {
    if (m.isPending) return true;
    final id = m.id.trim().toLowerCase();
    final canonical = _normalizeStoreModuleId(id);
    return BodockModuleManager.hiddenLegacyModuleIds.contains(id) ||
        BodockModuleManager.hiddenLegacyModuleIds.contains(canonical) ||
        BodockModuleManager.hiddenStudentModuleIds.contains(m.id) ||
        m.isPending;
  }

  static bool _isExactManifestInstalled(
    BodockModuleManager? manager,
    BodockModuleManifest mod,
  ) {
    final installed = manager?.getInstalled(mod.id);
    return installed != null && installed.layer == mod.layer;
  }

  static List<BodockModuleManifest> _dedupeCatalogWithManager(
    List<BodockModuleManifest> raw, {
    BodockModuleManager? manager,
  }) {
    final byKey = <String, BodockModuleManifest>{};
    for (final mod in raw) {
      if (_isHiddenModule(mod)) continue;
      final key = _normalizeStoreModuleId(mod.id);
      final existing = byKey[key];
      if (existing == null ||
          BodockModuleManager.shouldPreferModuleCandidate(
            mod,
            existing,
            candidateInstalled: _isExactManifestInstalled(manager, mod),
            existingInstalled: _isExactManifestInstalled(manager, existing),
          )) {
        byKey[key] = mod;
      }
    }
    return byKey.values.toList();
  }

  List<BodockModuleManifest> _dedupeCatalog(
    List<BodockModuleManifest> raw,
  ) =>
      _dedupeCatalogWithManager(raw, manager: widget.manager);

  List<BodockModuleManifest> _resolveEffectiveUpdates(
    List<BodockModuleManifest> allCatalog,
  ) {
    final byKey = <String, BodockModuleManifest>{};
    for (final upd in widget.manager.availableUpdates) {
      if (_isHiddenModule(upd)) continue;
      final key = _normalizeStoreModuleId(upd.id);
      final existing = byKey[key];
      if (existing == null ||
          BodockModuleManager.isNewerVersion(upd.version, existing.version)) {
        byKey[key] = upd;
      }
    }
    for (final mod in _dedupeCatalog(allCatalog)) {
      final key = _normalizeStoreModuleId(mod.id);
      final installed = _findInstalledModule(mod);
      if (installed != null &&
          BodockModuleManager.isNewerVersion(mod.version, installed.version)) {
        final existing = byKey[key];
        if (existing == null ||
            BodockModuleManager.isNewerVersion(mod.version, existing.version)) {
          byKey[key] = mod;
        }
      }
    }
    return byKey.values.toList();
  }

  static ({String label, String description, IconData icon}) _permissionInfo(
    String rawPermission,
  ) {
    final normalized = rawPermission.trim().toLowerCase();
    final key = normalized.startsWith('sys.')
        ? normalized.substring(4)
        : normalized;
    switch (key) {
      case 'kv':
      case 'storage':
        return (
          label: '로컬 데이터 저장소 (KV)',
          description: '이 모듈 전용 저장소에 설정 및 데이터를 읽고 씁니다.',
          icon: Icons.storage_rounded,
        );
      case 'toast':
      case 'ui.toast':
        return (
          label: '화면 알림 (토스트)',
          description: '화면 하단에 간단한 알림 메시지를 표시합니다.',
          icon: Icons.notifications_none_rounded,
        );
      case 'net':
      case 'network':
        return (
          label: '외부 네트워크 통신',
          description: '커널 네트워크 브리지를 통해 외부 서버와 통신합니다.',
          icon: Icons.public_rounded,
        );
      case 'fs':
      case 'file':
        return (
          label: '파일 시스템 접근',
          description: '로컬 파일 및 모듈 데이터 디렉터리에 접근합니다.',
          icon: Icons.folder_outlined,
        );
      case 'drive':
        return (
          label: 'Google Drive 연동',
          description: '연결된 Google Drive 파일 및 폴더에 접근합니다.',
          icon: Icons.cloud_outlined,
        );
      case 'school':
        return (
          label: '학교·학급 프로필',
          description: '현재 설정된 학교명, 학년·반 및 역할 정보를 읽습니다.',
          icon: Icons.school_outlined,
        );
      case 'rtdb':
        return (
          label: '실시간 데이터베이스 (RTDB)',
          description: '학급·교사 간 실시간 알림 및 데이터를 동기화합니다.',
          icon: Icons.sync_rounded,
        );
      case 'neis':
        return (
          label: 'NEIS 시간표·급식 조회',
          description: '학교 시간표, 급식 식단 및 학사 일정을 조회합니다.',
          icon: Icons.restaurant_menu_rounded,
        );
      case 'auth':
        return (
          label: '계정 인증 정보',
          description: '현재 로그인된 사용자 인증 상태를 확인합니다.',
          icon: Icons.verified_user_outlined,
        );
      case 'openmodule':
      case 'os':
        return (
          label: '다른 모듈 실행',
          description: '설치된 다른 Bodock 모듈이나 창을 엽니다.',
          icon: Icons.open_in_new_rounded,
        );
      case 'ipc':
        return (
          label: '시스템 서비스 호출 (IPC)',
          description: '내부 시스템 모듈(Layer 1A)과 통신합니다.',
          icon: Icons.hub_outlined,
        );
      case 'theme':
        return (
          label: '테마 정보 참조',
          description: '현재 적용된 Bodock 화면 테마 정보를 읽습니다.',
          icon: Icons.palette_outlined,
        );
      default:
        return (
          label: '추가 권한 ($rawPermission)',
          description: '모듈이 요청한 사용자 지정 권한입니다.',
          icon: Icons.security_rounded,
        );
    }
  }

  Future<bool> _confirmThirdPartyPermissions(
    BodockModuleManifest module,
  ) async {
    if (!mounted || !_hasNavigator(context)) return false;
    final displayName = bodockDisplayName(module.id, fallback: module.name);
    final developer = module.resolvedDeveloperName;
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _safeBarrierLabel(context),
      barrierColor: Colors.black38,
      pageBuilder: (ctx, _, _) => _wrapDialogHost(
        ctx,
        AlertDialog(
        semanticLabel: '권한 요청 확인',
        backgroundColor: BodockSurfaceTokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
        title: const Row(
          children: [
            Icon(
              Icons.shield_outlined,
              color: BodockSurfaceTokens.accent,
              size: 22,
            ),
            SizedBox(width: 8),
            Text(
              '권한 요청 확인',
              style: TextStyle(
                color: BodockSurfaceTokens.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '"$displayName" (v${module.version}) 서드파티 모듈이 설치 시 다음 권한을 요청합니다.',
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                if (developer.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '개발자: $developer',
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                for (final perm in module.permissions)
                  Builder(
                    builder: (_) {
                      final info = _permissionInfo(perm);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: BodockSurfaceTokens.outline),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              info.icon,
                              size: 18,
                              color: BodockSurfaceTokens.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        info.label,
                                        style: const TextStyle(
                                          color: BodockSurfaceTokens.textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: BodockSurfaceTokens.surface,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: BodockSurfaceTokens.outline,
                                          ),
                                        ),
                                        child: Text(
                                          perm,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: BodockSurfaceTokens.accent,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    info.description,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textSecondary,
                                      fontSize: 11.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 4),
                const Text(
                  '신뢰할 수 있는 개발자의 모듈인 경우에만 허용 후 설치하세요.',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: BodockSurfaceTokens.textSecondary,
            ),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.accent,
              foregroundColor: BodockSurfaceTokens.onAccent,
            ),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
            child: const Text(
              '허용 후 설치',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      ),
    );
    return confirmed == true;
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final seq = ++_refreshSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.manager
          .checkAllUpdates()
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      // BDK-R50-06: log the real cause and keep tokens/emails out of the UI.
      debugPrint(
        '[BodockStoreView] registry refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted && seq == _refreshSeq) {
        _error =
            '레지스트리를 불러오지 못했습니다: ${BodockErrorSanitizer.sanitize(e)}';
      }
    } finally {
      if (mounted && seq == _refreshSeq) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openModule(BodockModuleManifest installed) async {
    final normalizedId = BodockModuleLauncher.normalizeModuleId(installed.id);
    final authoritative =
        widget.manager.findModuleById(normalizedId) ?? installed;
    final target = authoritative.id == normalizedId
        ? authoritative
        : authoritative.copyWith(id: normalizedId);

    final hasBdmPackage = (authoritative.downloadUrl?.isNotEmpty ?? false) ||
        (authoritative.url != null &&
            BodockModKind.isBdmPackageFile(authoritative.url!));
    try {
      if (authoritative.isThirdParty &&
          !hasBdmPackage &&
          authoritative.url != null &&
          authoritative.url!.isNotEmpty) {
        final params = <String, dynamic>{
          'url': authoritative.url!,
          'title': authoritative.name,
          'moduleId': normalizedId,
        };
        if (widget.manager.syscalls.onOpenModule != null) {
          await widget.manager.syscalls.openModule('second-layer', params);
        } else {
          await BodockModuleLauncher.openById(
            context,
            widget.manager,
            'second-layer',
            params: params,
            onOpenStore: () {},
            fallbackModule: authoritative,
          );
        }
        return;
      }

      if (widget.onOpenModule != null) {
        await widget.onOpenModule!(target);
      } else {
        await BodockModuleLauncher.openById(
          context,
          widget.manager,
          normalizedId,
          onOpenStore: () {},
          fallbackModule: authoritative,
        );
      }
    } catch (e, st) {
      final safeError = BodockErrorSanitizer.sanitize(e);
      debugPrint(
        '[BodockStoreView] Failed to open module "$normalizedId": $safeError\n${BodockErrorSanitizer.sanitize(st)}',
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('모듈($normalizedId)을 열지 못했습니다: $safeError'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _showThirdPartyInstallDialog() async {
    if (!mounted || !_hasNavigator(context)) return;

    final installed = await showGeneralDialog<BodockModuleManifest>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _safeBarrierLabel(context),
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
      pageBuilder: (dialogCtx, _, _) {
        return _wrapDialogHost(
          dialogCtx,
          _ThirdPartyInstallDialog(
            manager: widget.manager,
            onModuleInstalled: widget.onModuleInstalled,
            onPickLocalFile: widget.onPickLocalFile,
          ),
        );
      },
    );

    if (installed != null && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '서드파티 모듈 "${installed.name}" (v${installed.version}) 설치 완료!',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _installOrUpdate(
    BodockModuleManifest module, {
    required bool isUpdate,
  }) async {
    final busyKey = _normalizeStoreModuleId(module.id);
    if (_updatingAll || _busyIds.contains(busyKey)) return;
    setState(() => _busyIds.add(busyKey));
    try {
      if (module.isThirdParty && module.permissions.isNotEmpty) {
        final existing = isUpdate ? _findInstalledModule(module) : null;
        final existingPerms = existing?.permissions
                .map((p) => p.trim().toLowerCase())
                .toSet() ??
            const <String>{};
        final hasNewPermission = !isUpdate ||
            module.permissions
                .any((p) => !existingPerms.contains(p.trim().toLowerCase()));
        if (hasNewPermission) {
          final allowed = await _confirmThirdPartyPermissions(module);
          if (!allowed || !mounted) return;
        }
      }
      if (isUpdate) {
        await widget.manager.updateModule(module);
        final updated = _findInstalledModule(module) ?? module;
        if (widget.onModuleInstalled != null) {
          try {
            await widget.onModuleInstalled!(updated);
          } catch (cbErr) {
            debugPrint(
              '[BodockStoreView] onModuleInstalled(${module.id}) error: ${BodockErrorSanitizer.sanitize(cbErr)}',
            );
          }
        }
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text('${module.name} v${module.version} 업데이트 완료!'),
            ),
          );
        }
      } else {
        final installed = await widget.manager.installModule(module);
        if (widget.onModuleInstalled != null) {
          try {
            await widget.onModuleInstalled!(installed);
          } catch (cbErr) {
            debugPrint(
              '[BodockStoreView] onModuleInstalled(${module.id}) error: ${BodockErrorSanitizer.sanitize(cbErr)}',
            );
          }
        }
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text('${module.name} v${module.version} 설치 완료!'),
            ),
          );
        }
      }
    } catch (e) {
      // BDK-R50-06: record every install/update failure even if the view closed.
      debugPrint(
        '[BodockStoreView] ${isUpdate ? 'update' : 'install'}(${module.id}) failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      var shouldRetry = false;
      if (mounted) {
        await _showBdmInstallErrorDialog(
          moduleName: module.name,
          isUpdate: isUpdate,
          error: e,
          onRetry: () {
            shouldRetry = true;
          },
        );
      }
      if (shouldRetry && mounted) {
        _busyIds.remove(busyKey);
        setState(() {});
        await _installOrUpdate(module, isUpdate: isUpdate);
        return;
      }
    } finally {
      _busyIds.remove(busyKey);
      if (mounted) setState(() {});
    }
  }


  Future<void> _showBdmInstallErrorDialog({
    required String moduleName,
    required bool isUpdate,
    required Object error,
    VoidCallback? onRetry,
  }) async {
    final diag = diagnoseBdmInstallError(error);
    final raw = diag.raw;
    final cause = diag.cause;
    final steps = diag.steps;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => AlertDialog(
        key: const Key('bodock_store_bdm_error_dialog'),
        icon: const Icon(
          Icons.error_outline_rounded,
          color: BodockSurfaceTokens.danger,
          size: 30,
        ),
        title: Text(
          '$moduleName ${isUpdate ? '업데이트' : '설치'} 실패',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '원인: $cause',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: BodockSurfaceTokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '해결 방법',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: BodockSurfaceTokens.accent,
                  ),
                ),
                const SizedBox(height: 4),
                for (final step in steps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      step,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: BodockSurfaceTokens.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: BodockSurfaceTokens.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BodockSurfaceTokens.outline),
                  ),
                  child: SelectableText(
                    raw,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: BodockSurfaceTokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: '$moduleName: $raw'));
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(content: Text('진단 오류 내용을 복사했습니다.')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text('오류 복사'),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                onRetry();
              },
              child: const Text('다시 시도'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  Future<void> _updateAll({List<BodockModuleManifest>? targets}) async {
    if (_updatingAll || _busyIds.isNotEmpty) return;
    final allCatalog = widget.manager.allCatalogModules.isNotEmpty
        ? widget.manager.allCatalogModules
        : widget.manager.installedModules;
    final pending = targets ?? _resolveEffectiveUpdates(allCatalog);
    if (pending.isEmpty) return;

    setState(() => _updatingAll = true);
    final updated = <BodockModuleManifest>[];
    final failedMods = <BodockModuleManifest>[];
    final failedLabels = <String>[];
    try {
      for (final mod in pending) {
        try {
          if (mod.isThirdParty) {
            final existing = _findInstalledModule(mod);
            final existingPerms = existing?.permissions
                    .map((p) => p.trim().toLowerCase())
                    .where((p) => p.isNotEmpty)
                    .toSet() ??
                const <String>{};
            final hasNewPermission = mod.permissions
                .map((p) => p.trim().toLowerCase())
                .where((p) => p.isNotEmpty)
                .any((perm) => !existingPerms.contains(perm));
            if (hasNewPermission) {
              if (!mounted) break;
              final approved = await _confirmThirdPartyPermissions(mod);
              if (!approved || !mounted) {
                continue;
              }
            }
          }
          await widget.manager.updateModule(mod);
          final installed = _findInstalledModule(mod) ?? mod;
          updated.add(installed);
          if (widget.onModuleInstalled != null) {
            try {
              await widget.onModuleInstalled!(installed);
            } catch (cbErr) {
              debugPrint('[BodockStoreView] onModuleInstalled(${mod.id}) error: $cbErr');
            }
          }
        } catch (err) {
          debugPrint(
            '[BodockStoreView] updateModule(${mod.id}) failed: ${BodockErrorSanitizer.sanitize(err)}',
          );
          failedMods.add(mod);
          failedLabels.add(
            '${bodockDisplayName(mod.id, fallback: mod.name)} (${err.runtimeType})',
          );
        }
      }
      if (!mounted) return;
      final String message;
      final Color? bgColor;
      if (updated.isNotEmpty && failedMods.isEmpty) {
        message = '모듈 ${updated.length}개 업데이트 완료!';
        bgColor = null;
      } else if (updated.isNotEmpty && failedMods.isNotEmpty) {
        message =
            '${updated.length}개 업데이트 완료, ${failedMods.length}개 실패 (${failedLabels.join(', ')})';
        bgColor = BodockSurfaceTokens.warning;
      } else {
        message = '모듈 업데이트 실패 (${failedLabels.join(', ')})';
        bgColor = BodockSurfaceTokens.danger;
      }
      final snackFg = (bgColor == BodockSurfaceTokens.warning ||
              bgColor == BodockSurfaceTokens.danger)
          ? const Color(0xFF111827)
          : Colors.white;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message, style: TextStyle(color: snackFg)),
          backgroundColor: bgColor,
          behavior: SnackBarBehavior.floating,
          persist: false,
          action: failedMods.isNotEmpty
              ? SnackBarAction(
                  label: '실패 항목 재시도',
                  textColor: snackFg,
                  onPressed: () {
                    if (!mounted) return;
                    _updateAll(targets: failedMods);
                  },
                )
              : null,
        ),
      );
    } catch (e) {
      debugPrint(
        '[BodockStoreView] updateAll failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              '일괄 업데이트 중 오류: ${BodockErrorSanitizer.sanitize(e)}',
              style: const TextStyle(color: Color(0xFF111827)),
            ),
            backgroundColor: BodockSurfaceTokens.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingAll = false);
    }
  }

  Future<void> _confirmAndUninstall(BodockModuleManifest mod) async {
    if (!mounted || !_hasNavigator(context)) return;
    final displayName = bodockDisplayName(mod.id, fallback: mod.name);
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _safeBarrierLabel(context),
      barrierColor: Colors.black38,
      pageBuilder: (ctx, _, _) => _wrapDialogHost(
        ctx,
        AlertDialog(
        semanticLabel: '모듈 제거',
        backgroundColor: BodockSurfaceTokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
        title: const Text(
          '모듈 제거',
          style: TextStyle(
            color: BodockSurfaceTokens.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          '$displayName 모듈을 제거하시겠습니까?\n스토어에서 언제든 다시 설치할 수 있습니다.',
          style: const TextStyle(color: BodockSurfaceTokens.textSecondary),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: BodockSurfaceTokens.textSecondary,
            ),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.danger,
              foregroundColor: const Color(0xFF111827),
            ),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
            child: const Text('제거'),
          ),
        ],
      ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final busyKey = _normalizeStoreModuleId(mod.id);
    if (_updatingAll || _busyIds.contains(busyKey)) return;
    setState(() => _busyIds.add(busyKey));
    try {
      await widget.manager.uninstallModule(mod.id);
      if (widget.onModuleInstalled != null) {
        try {
          await widget.onModuleInstalled!(mod);
        } catch (cbErr) {
          debugPrint(
            '[BodockStoreView] onModuleInstalled(${mod.id}) after uninstall error: ${BodockErrorSanitizer.sanitize(cbErr)}',
          );
        }
      }
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('$displayName 모듈이 제거되었습니다.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      debugPrint(
        '[BodockStoreView] uninstall(${mod.id}) failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              '$displayName 제거 실패: ${BodockErrorSanitizer.sanitize(e)}',
            ),
            backgroundColor: BodockSurfaceTokens.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _busyIds.remove(busyKey);
      if (mounted) setState(() {});
    }
  }

  bool _hasNavigator(BuildContext ctx) =>
      (Navigator.maybeOf(ctx, rootNavigator: true) ?? Navigator.maybeOf(ctx)) !=
      null;

  String _safeBarrierLabel(BuildContext ctx) =>
      Localizations.of<MaterialLocalizations>(
        ctx,
        MaterialLocalizations,
      )?.modalBarrierDismissLabel ??
      'Dismiss';

  ThemeData _buildStoreTheme() {
    final baseTheme = bodockThemeData();
    return baseTheme.copyWith(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: BodockSurfaceTokens.bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: BodockSurfaceTokens.surface,
        foregroundColor: BodockSurfaceTokens.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: BodockSurfaceTokens.textPrimary),
        titleTextStyle: TextStyle(
          color: BodockSurfaceTokens.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
      colorScheme: baseTheme.colorScheme.copyWith(
        primary: BodockSurfaceTokens.accent,
        onPrimary: BodockSurfaceTokens.onAccent,
        surface: BodockSurfaceTokens.surface,
        onSurface: BodockSurfaceTokens.textPrimary,
        outline: BodockSurfaceTokens.outline,
      ),
      textTheme: baseTheme.textTheme.apply(
        bodyColor: BodockSurfaceTokens.textPrimary,
        displayColor: BodockSurfaceTokens.textPrimary,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: BodockSurfaceTokens.accent,
          foregroundColor: BodockSurfaceTokens.onAccent,
          minimumSize: const Size(0, 48),
          textStyle: BodockTextStyles.label,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BodockSurfaceTokens.textPrimary,
          side: const BorderSide(color: BodockSurfaceTokens.outline),
          minimumSize: const Size(0, 48),
          textStyle: BodockTextStyles.label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: BodockSurfaceTokens.textSecondary,
          minimumSize: const Size(0, 48),
          textStyle: BodockTextStyles.label,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: BodockSurfaceTokens.surfaceAlt,
        selectedColor: BodockSurfaceTokens.accentSoft,
        side: const BorderSide(color: BodockSurfaceTokens.outline),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        labelStyle: BodockTextStyles.label.copyWith(
          color: BodockSurfaceTokens.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: BodockTextStyles.label.copyWith(
          color: BodockSurfaceTokens.accent,
          fontWeight: FontWeight.w700,
        ),
        checkmarkColor: BodockSurfaceTokens.accent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BodockSurfaceTokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
    );
  }

  Widget _ensureMaterialLocalizations(BuildContext ctx, Widget child) {
    Widget result = child;
    if (Localizations.of<MaterialLocalizations>(ctx, MaterialLocalizations) ==
        null) {
      result = Localizations(
        locale: Localizations.maybeLocaleOf(ctx) ?? const Locale('en', 'US'),
        delegates: const <LocalizationsDelegate<dynamic>>[
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        child: result,
      );
    }
    if (Directionality.maybeOf(ctx) == null) {
      result = Directionality(
        textDirection: TextDirection.ltr,
        child: result,
      );
    }
    return result;
  }

  Widget _wrapDialogHost(BuildContext dialogCtx, Widget child) {
    final themed = Theme(
      data: _buildStoreTheme(),
      child: child,
    );
    final host = _ensureMaterialLocalizations(dialogCtx, themed);
    // BDK-R48-S6: every store sub-dialog owns a focused Escape handler that
    // consumes the key event and pops only this dialog route, so Escape works
    // immediately after opening (no click needed) and never also closes the
    // store dialog behind it.
    void dismissDialog() {
      if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
      final route = ModalRoute.of(dialogCtx);
      if (route != null && !route.isCurrent) return;
      Navigator.maybeOf(dialogCtx)?.pop();
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): dismissDialog,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            dismissDialog();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: host,
      ),
    );
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final themed = Theme(
      data: _buildStoreTheme(),
      child: Material(
        color: BodockSurfaceTokens.bg,
        child: child,
      ),
    );
    return _ensureMaterialLocalizations(context, themed);
  }

  @override
  Widget build(BuildContext context) {
    return _wrapMaterialHost(
      context,
      AnimatedBuilder(
        animation: widget.manager,
        builder: (context, _) {
          final allCatalog = widget.manager.allCatalogModules.isNotEmpty
              ? widget.manager.allCatalogModules
              : widget.manager.installedModules;
          final updates = _resolveEffectiveUpdates(allCatalog);
          final roleAudience =
              BodockModuleManager.roleAudienceLabel(widget.manager.userRole);

          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              if (widget.onClose != null)
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
                  final route = ModalRoute.of(context);
                  if (route != null && !route.isCurrent) return;
                  widget.onClose!();
                },
              const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                  _scrollByPage(_activeScrollController, direction: 1),
              const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                  _scrollByPage(_activeScrollController, direction: -1),
            },
            child: Focus(
              autofocus: true,
              child: Column(
                children: [
                  Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent) {
                        _scrollByDelta(
                          _activeScrollController,
                          event.scrollDelta.dy,
                        );
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: BodockSurfaceTokens.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: BodockSurfaceTokens.outline),
                  ),
                  child: Row(
                    children: [
                      const BodockPluginLogo(moduleId: 'sys-store', size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Bodock 스토어',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '모듈 설치 · 플러그인 관리 · 실시간 업데이트 ($roleAudience)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      LayoutBuilder(
                        builder: (context, _) {
                          final narrow = MediaQuery.sizeOf(context).width < 560;
                          if (narrow) {
                            return IconButton(
                              tooltip: '서드파티 설치',
                              icon: const Icon(
                                Icons.extension_rounded,
                                color: BodockSurfaceTokens.accent,
                                size: 20,
                              ),
                              onPressed: _showThirdPartyInstallDialog,
                            );
                          }
                          return OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BodockSurfaceTokens.accent,
                              backgroundColor: BodockSurfaceTokens.accentSoft,
                              side: BorderSide(
                                color: BodockSurfaceTokens.accent
                                    .withValues(alpha: 0.35),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _showThirdPartyInstallDialog,
                            icon: const Icon(Icons.extension_rounded, size: 17),
                            label: const Text(
                              '서드파티 설치',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: '스토어 및 업데이트 새로고침',
                        icon: const Icon(
                          Icons.refresh_rounded,
                          color: BodockSurfaceTokens.accent,
                        ),
                        onPressed: _loading || _updatingAll ? null : _refresh,
                      ),
                      if (widget.onClose != null)
                        IconButton(
                          key: const Key('bodock_store_close_button'),
                          icon: const Icon(Icons.close_rounded),
                          tooltip: '닫기',
                          onPressed: widget.onClose,
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textPrimary,
                    fontSize: 13.5,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: BodockSurfaceTokens.surfaceAlt,
                    hintText: '모듈 이름, 수업 목적 태그(타이머·뽑기·급식·판서 등), 설명 검색...',
                    hintStyle: const TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13,
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: BodockSurfaceTokens.accent,
                      size: 20,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            tooltip: '검색어 지우기',
                            icon: const Icon(
                              Icons.close_rounded,
                              color: BodockSurfaceTokens.textSecondary,
                              size: 18,
                            ),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          const BorderSide(color: BodockSurfaceTokens.outline),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          const BorderSide(color: BodockSurfaceTokens.outline),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: BodockSurfaceTokens.accent,
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              if (updates.isNotEmpty) _buildUpdateBanner(updates),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('전체'),
                              selected: _filter == 'all',
                              onSelected: (_) =>
                                  setState(() => _filter = 'all'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('퍼스트파티'),
                              selected: _filter == 'firstmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'firstmod'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('세컨드파티'),
                              selected: _filter == 'secondmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'secondmod'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('서드파티'),
                              selected: _filter == 'thirdmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'thirdmod'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(
                                updates.isNotEmpty
                                    ? '업데이트 · 시스템 모듈 (${updates.length})'
                                    : '업데이트 · 시스템 모듈',
                              ),
                              selected: _filter == 'updates_sysmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'updates_sysmod'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.manager.isOffline)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: _buildStoreOfflineBanner(),
                ),
              if (_filter != 'updates_sysmod')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                  child: LayoutBuilder(
                    key: const Key('bodock_store_purpose_tags_row'),
                    builder: (context, constraints) {
                      final chips = <Widget>[
                        FilterChip(
                          key: const Key('bodock_store_tag_chip_all'),
                          label: const Text(
                            '전체 목적',
                            style: TextStyle(fontSize: 12),
                          ),
                          selected: _selectedTagId == null,
                          onSelected: (_) =>
                              setState(() => _selectedTagId = null),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        for (final tag in BodockStoreCuration.purposeTags)
                          FilterChip(
                            key: Key('bodock_store_tag_chip_${tag.id}'),
                            avatar: Icon(
                              tag.icon,
                              size: 15,
                              color: _selectedTagId == tag.id
                                  ? BodockSurfaceTokens.accent
                                  : BodockSurfaceTokens.textSecondary,
                            ),
                            label: Text(
                              tag.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: _selectedTagId == tag.id
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            selected: _selectedTagId == tag.id,
                            selectedColor: BodockSurfaceTokens.accentSoft,
                            onSelected: (selected) => setState(() {
                              _selectedTagId = selected ? tag.id : null;
                            }),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                      ];
                      if (constraints.maxWidth >= 600) {
                        return Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: chips,
                        );
                      }
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < chips.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              chips[i],
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              if (_filter != 'updates_sysmod')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: SingleChildScrollView(
                    key: const Key('bodock_store_curation_facets_row'),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        FilterChip(
                          key: const Key('bodock_store_filter_favorites'),
                          avatar: Icon(
                            _favoritesOnly
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 15,
                            color: _favoritesOnly
                                ? BodockSurfaceTokens.warning
                                : BodockSurfaceTokens.textSecondary,
                          ),
                          label: Text(
                            '즐겨찾기 (${widget.manager.favoriteModuleIds.length})',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: _favoritesOnly,
                          onSelected: (selected) => setState(() {
                            _favoritesOnly = selected;
                            if (selected) _recentOnly = false;
                          }),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          key: const Key('bodock_store_filter_recent'),
                          avatar: const Icon(
                            Icons.history_rounded,
                            size: 15,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                          label: Text(
                            '최근 사용 (${widget.manager.recentModuleIds.length})',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: _recentOnly,
                          onSelected: (selected) => setState(() {
                            _recentOnly = selected;
                            if (selected) _favoritesOnly = false;
                          }),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        for (final subj in BodockStoreCuration.subjectTags
                            .where((t) => t.id != 'all_subjects')) ...[
                          const SizedBox(width: 6),
                          FilterChip(
                            key: Key('bodock_store_subject_chip_${subj.id}'),
                            label: Text(
                              '교과·${subj.label}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: _selectedSubjectId == subj.id,
                            onSelected: (selected) => setState(() {
                              _selectedSubjectId = selected ? subj.id : null;
                            }),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ],
                        for (final grade in BodockStoreCuration.gradeBandTags
                            .where((t) => t.id != 'all_grades')) ...[
                          const SizedBox(width: 6),
                          FilterChip(
                            key: Key('bodock_store_grade_chip_${grade.id}'),
                            label: Text(
                              grade.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: _selectedGradeBandId == grade.id,
                            onSelected: (selected) => setState(() {
                              _selectedGradeBandId = selected ? grade.id : null;
                            }),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ],
                        for (final phase in BodockStoreCuration.lessonPhaseTags) ...[
                          const SizedBox(width: 6),
                          FilterChip(
                            key: Key('bodock_store_phase_chip_${phase.id}'),
                            label: Text(
                              phase.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: _selectedLessonPhaseId == phase.id,
                            onSelected: (selected) => setState(() {
                              _selectedLessonPhaseId =
                                  selected ? phase.id : null;
                            }),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (_filter != 'updates_sysmod')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(
                        avatar: const Icon(
                          Icons.verified_user_outlined,
                          size: 16,
                          color: BodockSurfaceTokens.accent,
                        ),
                        label: Text(
                          roleAudience,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: BodockSurfaceTokens.accent,
                          ),
                        ),
                        backgroundColor: BodockSurfaceTokens.accentSoft,
                        side: BorderSide(
                          color:
                              BodockSurfaceTokens.accent.withValues(alpha: 0.3),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      FilterChip(
                        label: Text(
                          '전체 역할 보기',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _showAllRoles
                                ? BodockSurfaceTokens.accent
                                : BodockSurfaceTokens.textPrimary,
                          ),
                        ),
                        backgroundColor: BodockSurfaceTokens.surfaceAlt,
                        selectedColor: BodockSurfaceTokens.accentSoft,
                        side: BorderSide(
                          color: _showAllRoles
                              ? BodockSurfaceTokens.accent
                              : BodockSurfaceTokens.outline,
                        ),
                        selected: _showAllRoles,
                        onSelected: (selected) =>
                            setState(() => _showAllRoles = selected),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  label: _error!,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: BodockSurfaceTokens.warning,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        key: const Key('bodock_store_error_retry_button'),
                        onPressed: _loading ? null : _refresh,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('다시 시도'),
                      ),
                    ],
                  ),
                ),
                ),
                      ],
                    ),
                  ),
              if (_loading && allCatalog.isEmpty)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_filter == 'updates_sysmod')
                Expanded(child: _buildUpdatesAndSysmodTab(updates, allCatalog))
              else
                Expanded(child: _buildCatalogList(allCatalog)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildUpdateBanner(List<BodockModuleManifest> updates) {
    final namesPreview = updates.take(3).map((m) => m.name).join(', ');
    final extra = updates.length > 3 ? ' 외 ${updates.length - 3}개' : '';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.accentSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BodockSurfaceTokens.accent.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.system_update_alt_rounded,
            color: BodockSurfaceTokens.accent,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '업데이트 가능 (${updates.length}개)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: BodockSurfaceTokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$namesPreview$extra',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: BodockSurfaceTokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.accent,
              foregroundColor: BodockSurfaceTokens.onAccent,
            ),
            onPressed: _updatingAll ? null : _updateAll,
            child: _updatingAll
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: BodockSurfaceTokens.onAccent,
                    ),
                  )
                : const Text(
                    '모두 업데이트',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildStoreOfflineBanner() {
    final fetchedAt = widget.manager.registryFetchedAt;
    final cacheSuffix = fetchedAt != null
        ? ' · ${BodockConnectivityService.formatCacheLabel(fetchedAt)}'
        : '';
    return Semantics(
      liveRegion: true,
      label: '${BodockConnectivityService.offlineBannerLabel}$cacheSuffix',
      child: Container(
      key: const Key('bodock_store_offline_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: BodockSurfaceTokens.warning.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 16,
            color: BodockSurfaceTokens.warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${BodockConnectivityService.offlineBannerLabel}$cacheSuffix',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: BodockSurfaceTokens.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: _loading ? null : _refresh,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
            child: const Text('다시 시도', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    ),
    );
  }

  Set<String> _computeQuickExploreShownIds(
    List<BodockModuleManifest> visibleCatalog,
  ) {
    final byCanonical = <String, BodockModuleManifest>{};
    for (final m in visibleCatalog) {
      byCanonical.putIfAbsent(BodockStoreCuration.normalizeId(m.id), () => m);
    }
    final shownIds = <String>{};
    for (final sec in BodockStoreCuration.quickExploreSections) {
      final matchedIds = <String>[];
      for (final id in sec.moduleIds) {
        if (shownIds.contains(id)) continue;
        if (byCanonical.containsKey(id)) matchedIds.add(id);
      }
      if (matchedIds.length >= 2) {
        shownIds.addAll(matchedIds);
      }
    }
    return shownIds;
  }

  Widget _buildQuickExploreSection(List<BodockModuleManifest> visibleCatalog) {
    final byCanonical = <String, BodockModuleManifest>{};
    for (final m in visibleCatalog) {
      byCanonical.putIfAbsent(BodockStoreCuration.normalizeId(m.id), () => m);
    }
    final shownIds = <String>{};
    final activeSections = <({
      BodockStoreQuickSection section,
      List<BodockModuleManifest> modules,
    })>[];
    for (final sec in BodockStoreCuration.quickExploreSections) {
      final matched = <BodockModuleManifest>[];
      for (final id in sec.moduleIds) {
        if (shownIds.contains(id)) continue;
        final mod = byCanonical[id];
        if (mod != null) matched.add(mod);
      }
      if (matched.length >= 2) {
        for (final m in matched) {
          shownIds.add(BodockStoreCuration.normalizeId(m.id));
        }
        activeSections.add((section: sec, modules: matched));
      }
    }
    if (activeSections.isEmpty) return const SizedBox.shrink();

    return Column(
      key: const Key('bodock_store_quick_explore'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in activeSections) ...[
          Row(
            children: [
              Icon(
                entry.section.icon,
                size: 16,
                color: BodockSurfaceTokens.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.section.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: BodockSurfaceTokens.textPrimary,
                  ),
                ),
              ),
              if (entry.section.tagId != null)
                TextButton(
                  onPressed: () =>
                      setState(() => _selectedTagId = entry.section.tagId),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('전체 보기', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: (112.0 *
                    MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5))
                .roundToDouble(),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entry.modules.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, idx) {
                final mod = entry.modules[idx];
                final displayName =
                    bodockDisplayName(mod.id, fallback: mod.name);
                final installedEntry = _findInstalledModule(mod);
                final isInstalled = installedEntry != null &&
                    widget.manager.isModuleRunnable(mod.id, manifest: mod);
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    final installed = _findInstalledModule(mod);
                    if (installed != null &&
                        widget.manager.isModuleRunnable(mod.id, manifest: mod)) {
                      _openModule(installed);
                    } else {
                      _installOrUpdate(mod, isUpdate: false);
                    }
                  },
                  child: Container(
                    width: 248,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            BodockPluginLogo(moduleId: mod.id, size: 28),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: BodockSurfaceTokens.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: BodockSurfaceTokens.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                isInstalled ? '열기' : '설치',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: BodockSurfaceTokens.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          bodockDisplayDescription(
                            mod.id,
                            fallback: mod.description,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            height: 1.35,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  List<String> _activeFilterLabels() {
    final labels = <String>[];
    if (_favoritesOnly) labels.add('즐겨찾기');
    if (_recentOnly) labels.add('최근 사용');
    final tagId = _selectedTagId?.trim();
    if (tagId != null && tagId.isNotEmpty) {
      labels.add('#${BodockStoreCuration.tagById(tagId)?.label ?? tagId}');
    }
    final subjId = _selectedSubjectId?.trim();
    if (subjId != null && subjId.isNotEmpty) {
      labels.add(
        BodockStoreCuration.subjectTags
                .where((t) => t.id == subjId)
                .firstOrNull
                ?.label ??
            subjId,
      );
    }
    final gradeId = _selectedGradeBandId?.trim();
    if (gradeId != null && gradeId.isNotEmpty) {
      labels.add(
        BodockStoreCuration.gradeBandTags
                .where((t) => t.id == gradeId)
                .firstOrNull
                ?.label ??
            gradeId,
      );
    }
    final phaseId = _selectedLessonPhaseId?.trim();
    if (phaseId != null && phaseId.isNotEmpty) {
      labels.add(
        BodockStoreCuration.lessonPhaseTags
                .where((t) => t.id == phaseId)
                .firstOrNull
                ?.label ??
            phaseId,
      );
    }
    if (_filter != 'all') {
      labels.add(switch (_filter) {
        'sysmod' => '시스템',
        'firstmod' => '기본 모듈',
        'second' || 'secondmod' => '세컨드파티',
        _ => '서드파티',
      });
    }
    return labels;
  }

  Widget _buildCatalogList(List<BodockModuleManifest> allCatalog) {
    final currentRole = widget.manager.userRole;
    final hasQuery = _searchQuery.trim().isNotEmpty;
    final hasActiveTag = (_selectedTagId != null && _selectedTagId!.isNotEmpty) ||
        (_selectedSubjectId != null && _selectedSubjectId!.isNotEmpty) ||
        (_selectedGradeBandId != null && _selectedGradeBandId!.isNotEmpty) ||
        (_selectedLessonPhaseId != null && _selectedLessonPhaseId!.isNotEmpty) ||
        _favoritesOnly ||
        _recentOnly;

    final installedIds = <String>{
      for (final m in widget.manager.installedModules) m.id,
    };

    final baseVisible = _dedupeCatalog(allCatalog).where((m) {
      if (_isHiddenModule(m)) return false;
      if (BodockStoreCuration.isExcludedCodockModule(m) &&
          _findInstalledModule(m) == null) {
        return false;
      }
      if (_filter != 'all' && m.layer.name != _filter) return false;
      if (!_showAllRoles &&
          !hasQuery &&
          !hasActiveTag &&
          (m.layer == BodockLayer.firstmod || m.isThirdParty)) {
        if (!m.supportsRole(currentRole)) {
          return false;
        }
      }
      return true;
    }).toList();

    var filtered = BodockStoreCuration.filterAndRank(
      baseVisible,
      query: _searchQuery,
      selectedTagId: _selectedTagId,
      selectedSubjectId: _selectedSubjectId,
      selectedGradeBandId: _selectedGradeBandId,
      selectedLessonPhaseId: _selectedLessonPhaseId,
      currentRole: currentRole,
      keepExcludedIds: installedIds,
    );
    if (_favoritesOnly) {
      filtered = filtered
          .where((m) => widget.manager.isFavoriteModule(m.id))
          .toList(growable: false);
    } else if (_recentOnly) {
      final recents = widget.manager.recentModuleIds;
      final byId = <String, BodockModuleManifest>{
        for (final m in filtered) _normalizeStoreModuleId(m.id): m,
      };
      filtered = recents
          .map((id) => byId[_normalizeStoreModuleId(id)])
          .whereType<BodockModuleManifest>()
          .toList(growable: false);
    }

    if (filtered.isEmpty) {
      final hasAnyFilter = hasQuery || hasActiveTag || _filter != 'all';
      final isOfflineEmpty = widget.manager.isOffline && allCatalog.isEmpty;
      final activeLabels = _activeFilterLabels();
      final onlyPurposeTag = !hasQuery &&
          !_favoritesOnly &&
          !_recentOnly &&
          (_selectedSubjectId == null || _selectedSubjectId!.isEmpty) &&
          (_selectedGradeBandId == null || _selectedGradeBandId!.isEmpty) &&
          (_selectedLessonPhaseId == null || _selectedLessonPhaseId!.isEmpty) &&
          _filter == 'all' &&
          _selectedTagId != null &&
          _selectedTagId!.isNotEmpty;
      final tagLabelOnly = onlyPurposeTag
          ? (BodockStoreCuration.tagById(_selectedTagId!)?.label ??
              _selectedTagId!)
          : null;
      final filterSummary = activeLabels.join(' · ');
      final emptyMessage = isOfflineEmpty
          ? BodockConnectivityService.offlineNoCacheLabel
          : hasQuery && filterSummary.isNotEmpty
              ? '"${_searchQuery.trim()}" · $filterSummary 조건에 해당하는 모듈이 없습니다.'
              : hasQuery
                  ? '"${_searchQuery.trim()}"에 해당하는 모듈이 없습니다.'
                  : tagLabelOnly != null
                      ? '"$tagLabelOnly" 수업 목적에 해당하는 모듈이 없습니다.'
                      : filterSummary.isNotEmpty
                          ? '$filterSummary 조건에 해당하는 모듈이 없습니다.'
                          : '표시할 모듈이 없습니다.';
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isOfflineEmpty
                    ? Icons.cloud_off_rounded
                    : Icons.search_off_rounded,
                size: 36,
                color: BodockSurfaceTokens.textSecondary,
              ),
              const SizedBox(height: 10),
              Text(
                emptyMessage,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(color: BodockSurfaceTokens.textSecondary),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  if (hasAnyFilter)
                    OutlinedButton.icon(
                      key: const Key('bodock_store_reset_filters_button'),
                      onPressed: _resetSearchAndFilters,
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('검색어/필터 초기화'),
                    ),
                  if (isOfflineEmpty)
                    FilledButton.icon(
                      key: const Key('bodock_store_offline_retry_button'),
                      onPressed: _loading ? null : _refresh,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('다시 시도'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final isWideViewport = MediaQuery.sizeOf(context).width >= 600;
    final showQuickExplore =
        isWideViewport && _filter == 'all' && !hasQuery && !hasActiveTag && filtered.length >= 3;
    bool hasPendingUpgrade(BodockModuleManifest m) {
      final normId = BodockStoreCuration.normalizeId(m.id);
      if (widget.manager.availableUpdates.any(
        (u) => BodockStoreCuration.normalizeId(u.id) == normId,
      )) {
        return true;
      }
      for (final inst in widget.manager.installedModules) {
        if (BodockStoreCuration.normalizeId(inst.id) == normId &&
            _isNewerVersion(m.version, inst.version)) {
          return true;
        }
      }
      return false;
    }
    final installedCanonSet = widget.manager.installedModules
        .map((m) => BodockStoreCuration.normalizeId(m.id))
        .toSet();
    final quickExplorePool = showQuickExplore
        ? baseVisible
            .where(
              (m) =>
                  !hasPendingUpgrade(m) &&
                  !installedCanonSet.contains(BodockStoreCuration.normalizeId(m.id)),
            )
            .toList(growable: false)
        : const <BodockModuleManifest>[];
    final quickExploreShownIds = showQuickExplore
        ? _computeQuickExploreShownIds(quickExplorePool)
        : const <String>{};
    final catalogItems = showQuickExplore && quickExploreShownIds.isNotEmpty
        ? filtered
            .where(
              (m) => !quickExploreShownIds.contains(
                BodockStoreCuration.normalizeId(m.id),
              ),
            )
            .toList(growable: false)
        : filtered;
    final headerCount = showQuickExplore ? 2 : 1;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _scrollByPage(_catalogScrollController, direction: 1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            _scrollByPage(_catalogScrollController, direction: -1),
      },
      child: ScrollConfiguration(
        behavior: const MaterialScrollBehavior().copyWith(
          dragDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.mouse,
            PointerDeviceKind.stylus,
          },
        ),
        child: Scrollbar(
          controller: _catalogScrollController,
          thumbVisibility: true,
          interactive: true,
          child: ListView.separated(
            key: const Key('bodock_store_catalog_list'),
            controller: _catalogScrollController,
            primary: false,
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(16),
            itemCount: catalogItems.length + headerCount,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              if (index == 0) {
                final activeLabels = _activeFilterLabels();
                final filterSuffix = activeLabels.isNotEmpty
                    ? ' · ${activeLabels.join(' · ')}'
                    : '';
                final countLabel = hasQuery || hasActiveTag
                    ? '검색 결과 ${filtered.length}개$filterSuffix'
                    : (_filter != 'all'
                        ? '필터 결과 ${filtered.length}개$filterSuffix'
                        : '전체 모듈 ${filtered.length}개');
                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        countLabel,
                        key: const Key('bodock_store_result_count'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: BodockSurfaceTokens.textSecondary,
                        ),
                      ),
                    ),
                    if (hasQuery || hasActiveTag || _filter != 'all')
                      TextButton.icon(
                        onPressed: _resetSearchAndFilters,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.close_rounded, size: 14),
                        label: const Text(
                          '필터 초기화',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                );
              }
              if (showQuickExplore && index == 1) {
                return _buildQuickExploreSection(quickExplorePool);
              }
              return _buildModuleCard(catalogItems[index - headerCount]);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildUpdatesAndSysmodTab(
    List<BodockModuleManifest> updates,
    List<BodockModuleManifest> allCatalog,
  ) {
    // Combine installed system modules with remote sysmod catalog entries,
    // deduplicating deterministically by canonical ID.
    final sysList = _dedupeCatalog([
      ...widget.manager.installedServices,
      ...allCatalog.where((m) => m.isService),
    ]);
    final sysMap = <String, BodockModuleManifest>{
      for (final m in sysList) _normalizeStoreModuleId(m.id): m,
    };
    final filteredUpdates = updates.where(_matchesSearch).toList();
    final pendingUpdateKeys = {
      for (final u in filteredUpdates) _normalizeStoreModuleId(u.id),
    };
    final systemModules = sysMap.values
        .where((m) =>
            !m.isPending &&
            _matchesSearch(m) &&
            !pendingUpdateKeys.contains(_normalizeStoreModuleId(m.id)))
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _scrollByPage(_updatesScrollController, direction: 1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            _scrollByPage(_updatesScrollController, direction: -1),
      },
      child: ScrollConfiguration(
        behavior: const MaterialScrollBehavior().copyWith(
          dragDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.mouse,
            PointerDeviceKind.stylus,
          },
        ),
        child: Scrollbar(
          controller: _updatesScrollController,
          thumbVisibility: true,
          interactive: true,
          child: ListView(
            key: const Key('bodock_store_updates_list'),
            controller: _updatesScrollController,
            primary: false,
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(16),
            children: [
        if (filteredUpdates.isNotEmpty) ...[
          Text(
            '업데이트 대기 중 (${filteredUpdates.length}개)',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: BodockSurfaceTokens.textPrimary),
          ),
          const SizedBox(height: 8),
          for (final mod in filteredUpdates) ...[
            _buildModuleCard(mod),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            const Icon(
              Icons.shield_outlined,
              size: 18,
              color: BodockSurfaceTokens.accent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '설치된 시스템 모듈 (${systemModules.length}개)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: BodockSurfaceTokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Layer 1A 시스템 모듈은 삭제할 수 없으며, Bodock 스토어를 통해서만 최신 버전으로 업데이트됩니다.',
          style: TextStyle(fontSize: 12, color: BodockSurfaceTokens.textSecondary),
        ),
        const SizedBox(height: 10),
        if (systemModules.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                '설치된 시스템 모듈이 없습니다.',
                style: TextStyle(color: BodockSurfaceTokens.textSecondary),
              ),
            ),
          )
        else
          for (final mod in systemModules) ...[
            _buildModuleCard(mod, forceSystemStatus: true),
            const SizedBox(height: 8),
          ],
      ],
    ),
        ),
      ),
    );
  }

  Widget _buildModuleCard(
    BodockModuleManifest mod, {
    bool forceSystemStatus = false,
  }) {
    final installed = _findInstalledModule(mod);
    final runtimeReady =
        widget.manager.isModuleRunnable(mod.id, manifest: mod);
    final isInstalled = installed != null && runtimeReady;
    final pendingUpdate = _findPendingUpdate(mod);
    final targetRemote = pendingUpdate ?? mod;
    final installedVersion = installed?.version ?? mod.version;
    final hasUpdate = isInstalled &&
        ((pendingUpdate != null &&
                BodockModuleManager.isNewerVersion(
                  pendingUpdate.version,
                  installedVersion,
                )) ||
            BodockModuleManager.isNewerVersion(
              targetRemote.version,
              installedVersion,
            ));
    final busy = _busyIds.contains(_normalizeStoreModuleId(mod.id)) || _updatingAll;

    final versionLabel = isInstalled
        ? (hasUpdate
            ? 'v$installedVersion → v${targetRemote.version}'
            : 'v$installedVersion')
        : 'v${mod.version}';

    final displayName = bodockDisplayName(mod.id, fallback: mod.name);
    final developerName = mod.resolvedDeveloperName.isNotEmpty
        ? mod.resolvedDeveloperName
        : (installed?.resolvedDeveloperName ?? '');
    final permissions = mod.permissions.isNotEmpty
        ? mod.permissions
        : (installed?.permissions ?? const <String>[]);
    final showThirdPartyMeta =
        mod.isThirdParty && (developerName.isNotEmpty || permissions.isNotEmpty);

    return Card(
      color: BodockSurfaceTokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BodockSurfaceTokens.outline),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrowCard = constraints.maxWidth < 520;
          final titleWidget = Text(
            '$displayName  ($versionLabel)',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockSurfaceTokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          );
          final trailingWidget = busy
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : _buildTrailingActions(
                  mod: targetRemote,
                  installed: isInstalled ? installed : null,
                  hasUpdate: hasUpdate,
                );
          if (isNarrowCard) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BodockPluginLogo(moduleId: mod.id, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            titleWidget,
                            const SizedBox(height: 3),
                            Text(
                              forceSystemStatus && isInstalled && !hasUpdate
                                  ? '최신 버전 유지 중 · ${bodockDisplayDescription(mod.id, fallback: mod.description)}'
                                  : bodockDisplayDescription(
                                      mod.id,
                                      fallback: mod.description,
                                    ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: trailingWidget,
                  ),
                ],
              ),
            );
          }
          return ListTile(
        leading: BodockPluginLogo(moduleId: mod.id, size: 42),
        title: titleWidget,
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              forceSystemStatus && isInstalled && !hasUpdate
                  ? '최신 버전 유지 중 · ${bodockDisplayDescription(mod.id, fallback: mod.description)}'
                  : bodockDisplayDescription(mod.id, fallback: mod.description),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: BodockSurfaceTokens.textSecondary,
              ),
            ),
            if (showThirdPartyMeta) ...[
              const SizedBox(height: 6),
              if (developerName.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.code_rounded,
                      size: 13,
                      color: BodockSurfaceTokens.accent,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        developerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              if (permissions.isNotEmpty) ...[
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final perm in permissions)
                      Tooltip(
                        message:
                            '${_permissionInfo(perm).label}: ${_permissionInfo(perm).description}',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: BodockSurfaceTokens.surfaceAlt,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: BodockSurfaceTokens.outline,
                            ),
                          ),
                          child: Text(
                            perm,
                            style: const TextStyle(
                              color: BodockSurfaceTokens.accent,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
        trailing: trailingWidget,
      );
        },
      ),
    );
  }

  Widget _buildTrailingActions({
    required BodockModuleManifest mod,
    required BodockModuleManifest? installed,
    required bool hasUpdate,
  }) {
    final isInstalled = installed != null;

    if (hasUpdate && isInstalled) {
      return FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: BodockSurfaceTokens.accent,
          foregroundColor: BodockSurfaceTokens.onAccent,
        ),
        onPressed: () => _installOrUpdate(mod, isUpdate: true),
        child: const Text('업데이트'),
      );
    }

    if (!isInstalled) {
      return FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: BodockSurfaceTokens.accent,
          foregroundColor: BodockSurfaceTokens.onAccent,
        ),
        onPressed: () => _installOrUpdate(mod, isUpdate: false),
        child: const Text('설치'),
      );
    }

    // Installed & up-to-date:
    if (mod.isService) {
      return const Chip(
        avatar: Icon(
          Icons.verified_user,
          size: 16,
          color: BodockSurfaceTokens.success,
        ),
        label: Text(
          '최신 · 시스템',
          style: TextStyle(
            fontSize: 12,
            color: BodockSurfaceTokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: BodockSurfaceTokens.surfaceAlt,
        side: BorderSide(color: BodockSurfaceTokens.outline),
        visualDensity: VisualDensity.compact,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surfaceAlt,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                size: 14,
                color: BodockSurfaceTokens.success,
              ),
              SizedBox(width: 4),
              Text(
                '설치됨',
                style: TextStyle(
                  fontSize: 11.5,
                  color: BodockSurfaceTokens.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        TextButton(
          key: Key('bodock_store_open_${installed.id}'),
          style: TextButton.styleFrom(
            foregroundColor: BodockSurfaceTokens.accent,
            minimumSize: const Size(56, 40),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: () {
            _openModule(installed);
          },
          child: const Text(
            '열기',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: '제거',
          icon: const Icon(
            Icons.delete_outline,
            color: BodockSurfaceTokens.textSecondary,
          ),
          onPressed: () => _confirmAndUninstall(installed),
        ),
      ],
    );
  }
}


class _ThirdPartyInstallDialog extends StatefulWidget {
  const _ThirdPartyInstallDialog({
    required this.manager,
    this.onModuleInstalled,
    this.onPickLocalFile,
  });

  final BodockModuleManager manager;
  final Future<void> Function(BodockModuleManifest module)? onModuleInstalled;
  final Future<BodockPickedFile?> Function()? onPickLocalFile;

  @override
  State<_ThirdPartyInstallDialog> createState() =>
      _ThirdPartyInstallDialogState();
}

class _ThirdPartyInstallDialogState extends State<_ThirdPartyInstallDialog> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _filePathController = TextEditingController();

  TextEditingController get _activeController =>
      _mode == 'url' ? _urlController : _filePathController;

  void _switchMode(String nextMode) {
    if (_mode == nextMode) return;
    setState(() {
      _mode = nextMode;
      _dialogError = null;
      _dialogDiagnostic = null;
    });
  }
  String _mode = 'url'; // 'url' | 'file'
  bool _submitting = false;
  bool _pickingFile = false;
  String? _dialogError;
  BodockBdmInstallDiagnostic? _dialogDiagnostic;
  BodockPickedFile? _pickedFile;

  bool get _canUseFilePicker =>
      kIsWeb || bodockWebSupportsFilePicker || widget.onPickLocalFile != null;

  @override
  void dispose() {
    _urlController.dispose();
    _filePathController.dispose();
    super.dispose();
  }

  Future<void> _handlePickFile() async {
    if (_submitting || _pickingFile) return;
    _pickingFile = true;
    try {
      final picker = widget.onPickLocalFile ??
          () => bodockWebPickFile(accept: '.web.BDM,.web.bdm,.BDM,.bdm');
      final picked = await picker();
      if (!mounted || picked == null) return;
      setState(() {
        _pickedFile = picked;
        _filePathController.text = picked.name;
        _dialogError = null;
        _dialogDiagnostic = null;
      });
    } catch (e) {
      debugPrint(
        '[BodockStoreView] local BDM file pick failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) {
        setState(() {
          _dialogError = '파일 선택 실패: ${BodockErrorSanitizer.sanitize(e)}';
          _dialogDiagnostic = null;
        });
      }
    } finally {
      _pickingFile = false;
    }
  }

  Future<void> _handleInstall() async {
    if (_submitting) return;
    final raw = _activeController.text.trim();
    if (_mode == 'url' && raw.isEmpty) {
      setState(() {
        _dialogError = 'manifest.json, .bodock 또는 https:// URL을 입력해 주세요.';
        _dialogDiagnostic = null;
      });
      return;
    }
    if (_mode == 'file') {
      if (_pickedFile == null && (_canUseFilePicker || raw.isEmpty)) {
        setState(() {
          _dialogError = _canUseFilePicker
              ? '설치할 .web.BDM 또는 .BDM 파일을 선택해 주세요.'
              : '로컬 .web.BDM 또는 .BDM 파일 경로를 입력해 주세요.';
          _dialogDiagnostic = null;
        });
        return;
      }
    }
    setState(() {
      _submitting = true;
      _dialogError = null;
      _dialogDiagnostic = null;
    });
    try {
      final BodockModuleManifest mod;
      if (_mode == 'url') {
        mod = await widget.manager.installThirdPartyFromUrl(raw);
      } else if (_pickedFile != null) {
        mod = await widget.manager.installThirdPartyFromBytes(
          _pickedFile!.bytes,
          fileName: _pickedFile!.name,
        );
      } else {
        mod = await widget.manager.installThirdPartyFromLocalFile(raw);
      }
      final onInstalled = widget.onModuleInstalled;
      if (onInstalled != null) {
        try {
          await onInstalled(mod);
        } catch (cbErr) {
          debugPrint(
            '[BodockStoreView] thirdParty onModuleInstalled(${mod.id}) error: ${BodockErrorSanitizer.sanitize(cbErr)}',
          );
        }
      }
      if (mounted) {
        Navigator.maybeOf(context)?.pop(mod);
      }
    } catch (e) {
      debugPrint(
        '[BodockStoreView] third-party BDM install failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted) {
        setState(() {
          _submitting = false;
          _dialogError = null;
          _dialogDiagnostic = diagnoseBdmInstallError(
            e,
            fromThirdPartyDialog: true,
          );
        });
      }
    }
  }

  void _fillSample(String sample) {
    _activeController.value = TextEditingValue(
      text: sample,
      selection: TextSelection.collapsed(offset: sample.length),
    );
    setState(() {
      _dialogError = null;
      _dialogDiagnostic = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Material(
              type: MaterialType.transparency,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: BodockSurfaceTokens.outline,
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 28,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: BodockSurfaceTokens.accentSoft,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: BodockSurfaceTokens.accent
                                        .withValues(alpha: 0.25),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.extension_rounded,
                                  color: BodockSurfaceTokens.accent,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '서드파티 모듈 설치',
                                      style: TextStyle(
                                        color: BodockSurfaceTokens.textPrimary,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'manifest.json · .bodock 패키지 · 웹 앱 URL 또는 로컬 파일',
                                      style: TextStyle(
                                        color:
                                            BodockSurfaceTokens.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '닫기',
                                onPressed: _submitting
                                    ? null
                                    : () => Navigator.maybeOf(context)?.pop(),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ChoiceChip(
                                avatar: Icon(
                                  Icons.link_rounded,
                                  size: 16,
                                  color: _mode == 'url'
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.textSecondary,
                                ),
                                label: Text(
                                  'URL 설치',
                                  style: TextStyle(
                                    color: _mode == 'url'
                                        ? BodockSurfaceTokens.accent
                                        : BodockSurfaceTokens.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                backgroundColor: BodockSurfaceTokens.surfaceAlt,
                                selectedColor: BodockSurfaceTokens.accentSoft,
                                side: BorderSide(
                                  color: _mode == 'url'
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.outline,
                                ),
                                selected: _mode == 'url',
                                onSelected: _submitting
                                    ? null
                                    : (_) => _switchMode('url'),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                avatar: Icon(
                                  Icons.folder_open_rounded,
                                  size: 16,
                                  color: _mode == 'file'
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.textSecondary,
                                ),
                                label: Text(
                                  '로컬 .web.BDM 파일',
                                  style: TextStyle(
                                    color: _mode == 'file'
                                        ? BodockSurfaceTokens.accent
                                        : BodockSurfaceTokens.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                backgroundColor: BodockSurfaceTokens.surfaceAlt,
                                selectedColor: BodockSurfaceTokens.accentSoft,
                                side: BorderSide(
                                  color: _mode == 'file'
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.outline,
                                ),
                                selected: _mode == 'file',
                                onSelected: _submitting
                                    ? null
                                    : (_) => _switchMode('file'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          if (_mode == 'file' && _canUseFilePicker)
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: BodockSurfaceTokens.surfaceAlt,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: _pickedFile != null
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.outline,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _pickedFile != null
                                            ? Icons.check_circle_rounded
                                            : Icons.upload_file_rounded,
                                        size: 20,
                                        color: _pickedFile != null
                                            ? BodockSurfaceTokens.accent
                                            : BodockSurfaceTokens.textSecondary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _pickedFile != null
                                              ? '${_pickedFile!.name} (${(_pickedFile!.bytes.length / 1024).toStringAsFixed(1)} KB)'
                                              : '선택된 파일 없음 (.web.BDM, .BDM)',
                                          style: TextStyle(
                                            color: _pickedFile != null
                                                ? BodockSurfaceTokens
                                                    .textPrimary
                                                : BodockSurfaceTokens
                                                    .textSecondary,
                                            fontSize: 13,
                                            fontWeight: _pickedFile != null
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton.icon(
                                        key: const Key(
                                          'bodock_thirdparty_pick_file_button',
                                        ),
                                        onPressed: _submitting
                                            ? null
                                            : _handlePickFile,
                                        icon: const Icon(
                                          Icons.folder_open_rounded,
                                          size: 16,
                                        ),
                                        label: Text(
                                          _pickedFile != null
                                              ? '파일 변경'
                                              : '파일 선택',
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          else
                            TextField(
                              key: ValueKey('bodock_thirdparty_input_$_mode'),
                              controller: _activeController,
                              enabled: !_submitting,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 13.5,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: BodockSurfaceTokens.surfaceAlt,
                                labelText: _mode == 'url'
                                    ? 'URL (manifest.json / .bodock / https://...)'
                                    : '로컬 .web.BDM / .BDM 파일 경로',
                                labelStyle: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                                hintText: _mode == 'url'
                                    ? 'https://example.com/manifest.json'
                                    : '/path/to/my-module.web.BDM',
                                hintStyle: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: BodockSurfaceTokens.outline,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: BodockSurfaceTokens.outline,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: BodockSurfaceTokens.accent,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                              onChanged: (_) {
                                if (_dialogError != null ||
                                    _dialogDiagnostic != null) {
                                  setState(() {
                                    _dialogError = null;
                                    _dialogDiagnostic = null;
                                  });
                                }
                              },
                              onSubmitted: (_) {
                                if (!_submitting) _handleInstall();
                              },
                            ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: BodockSurfaceTokens.surfaceAlt,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: BodockSurfaceTokens.outline,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _mode == 'file'
                                      ? (_canUseFilePicker
                                          ? '로컬 파일 설치 안내: "파일 선택" 버튼으로 .web.BDM 또는 .BDM 패키지를 선택한 뒤 설치를 누르세요.'
                                          : '로컬 사이드로딩 안내: .web.BDM 또는 .BDM 파일의 전체 경로를 입력하세요.')
                                      : 'URL 설치 안내: manifest.json, .bodock 패키지 URL 또는 로컬 개발 서버 주소를 입력하세요.',
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.textSecondary,
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                ),
                                if (!(_mode == 'file' && _canUseFilePicker)) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: _mode == 'file'
                                      ? [
                                          ActionChip(
                                            backgroundColor:
                                                BodockSurfaceTokens.surface,
                                            side: const BorderSide(
                                              color:
                                                  BodockSurfaceTokens.outline,
                                            ),
                                            avatar: const Icon(
                                              Icons.auto_fix_high_rounded,
                                              size: 14,
                                              color: BodockSurfaceTokens.accent,
                                            ),
                                            label: const Text(
                                              '예시 경로 채우기',
                                              style: TextStyle(
                                                color: BodockSurfaceTokens
                                                    .textPrimary,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: _submitting
                                                ? null
                                                : () => _fillSample(
                                                      bodockSampleLocalBdmPath(),
                                                    ),
                                          ),
                                          ActionChip(
                                            backgroundColor:
                                                BodockSurfaceTokens.surface,
                                            side: const BorderSide(
                                              color:
                                                  BodockSurfaceTokens.outline,
                                            ),
                                            avatar: const Icon(
                                              Icons.folder_outlined,
                                              size: 14,
                                              color: BodockSurfaceTokens.accent,
                                            ),
                                            label: const Text(
                                              '임시 폴더 예시',
                                              style: TextStyle(
                                                color: BodockSurfaceTokens
                                                    .textPrimary,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: _submitting
                                                ? null
                                                : () => _fillSample(
                                                      bodockSampleLocalBdmTempPath(),
                                                    ),
                                          ),
                                        ]
                                      : [
                                          ActionChip(
                                            backgroundColor:
                                                BodockSurfaceTokens.surface,
                                            side: const BorderSide(
                                              color:
                                                  BodockSurfaceTokens.outline,
                                            ),
                                            avatar: const Icon(
                                              Icons.terminal_rounded,
                                              size: 14,
                                              color: BodockSurfaceTokens.accent,
                                            ),
                                            label: const Text(
                                              '로컬 개발 서버 예시',
                                              style: TextStyle(
                                                color: BodockSurfaceTokens
                                                    .textPrimary,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: _submitting
                                                ? null
                                                : () => _fillSample(
                                                      'http://127.0.0.1:8787/manifest.json',
                                                    ),
                                          ),
                                        ],
                                ),
                                ],
                              ],
                            ),
                          ),
                          if (_dialogDiagnostic case final diag?) ...[
                            const SizedBox(height: 12),
                            if (diag.kind == BodockBdmErrorKind.invalidInput)
                              Container(
                                key: const Key(
                                  'bodock_thirdparty_validation_error_card',
                                ),
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: Colors.amber.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.warning_amber_rounded,
                                          color: Colors.amber.shade800,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '입력 확인: ${diag.cause}',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: BodockSurfaceTokens
                                                  .textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    for (final step in diag.steps)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 3),
                                        child: Text(
                                          step,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: BodockSurfaceTokens
                                                .textSecondary,
                                            height: 1.4,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            else
                            Container(
                              key: const Key('bodock_thirdparty_error_card'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: BodockSurfaceTokens.danger
                                    .withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: BodockSurfaceTokens.danger
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.error_outline_rounded,
                                        color: BodockSurfaceTokens.danger,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '원인: ${diag.cause}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                BodockSurfaceTokens.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    '해결 방법',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: BodockSurfaceTokens.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  for (final step in diag.steps)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Text(
                                        step,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color:
                                              BodockSurfaceTokens.textSecondary,
                                          height: 1.4,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: BodockSurfaceTokens.surfaceAlt,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: BodockSurfaceTokens.outline,
                                      ),
                                    ),
                                    child: SelectableText(
                                      diag.raw,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'monospace',
                                        color:
                                            BodockSurfaceTokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      key: const Key(
                                        'bodock_thirdparty_error_copy_button',
                                      ),
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: diag.raw),
                                        );
                                        ScaffoldMessenger.maybeOf(context)
                                            ?.showSnackBar(
                                          const SnackBar(
                                            content: Text('진단 오류 내용을 복사했습니다.'),
                                          ),
                                        );
                                      },
                                      icon: const Icon(
                                        Icons.copy_rounded,
                                        size: 14,
                                      ),
                                      label: const Text('오류 복사'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (_dialogError case final errorText?) ...[
                            const SizedBox(height: 10),
                            Text(
                              errorText,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.danger,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor:
                                      BodockSurfaceTokens.textSecondary,
                                ),
                                onPressed: _submitting
                                    ? null
                                    : () => Navigator.maybeOf(context)?.pop(),
                                child: const Text('취소'),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: BodockSurfaceTokens.accent,
                                  foregroundColor: BodockSurfaceTokens.onAccent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 12,
                                  ),
                                ),
                                onPressed: _submitting ? null : _handleInstall,
                                icon: _submitting
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: BodockSurfaceTokens.onAccent,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.download_rounded,
                                        size: 18,
                                      ),
                                label: Text(
                                  _submitting ? '설치 중...' : '설치',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Classification of `.BDM` / `.web.BDM` installation failures shared between
/// the store catalog error dialog and the third-party install dialog (BDK-R38-03).
enum BodockBdmErrorKind {
  invalidInput,
  plainJson,
  invalidZip,
  bdecHeader,
  shaMismatch,
  networkOrHttp,
  unknown,
}

/// Structured user-facing diagnostic for `.BDM` / `.web.BDM` install failures.
class BodockBdmInstallDiagnostic {
  const BodockBdmInstallDiagnostic({
    required this.kind,
    required this.cause,
    required this.steps,
    required this.raw,
  });

  final BodockBdmErrorKind kind;
  final String cause;
  final List<String> steps;
  final String raw;
}

/// Classifies an install error into a clear Korean cause and actionable steps.
BodockBdmInstallDiagnostic diagnoseBdmInstallError(
  Object error, {
  bool fromThirdPartyDialog = false,
}) {
  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (error is ArgumentError) {
    final cleaned =
        raw.replaceFirst(RegExp(r'^Invalid argument\(s\):\s*'), '').trim();
    final message = cleaned.isEmpty
        ? '입력한 URL 또는 파일 경로 형식을 확인해 주세요.'
        : cleaned;
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.invalidInput,
      cause: message,
      steps: const [
        '1. http:// 또는 https://로 시작하는 전체 URL(예: https://example.com/manifest.json)을 입력해 주세요.',
        '2. 로컬 .web.BDM / .BDM 파일은 위 [로컬 .web.BDM 파일] 탭에서 선택하거나 경로를 입력해 주세요.',
      ],
      raw: message,
    );
  }

  final isNetworkOrHttp = raw.contains('HttpException') ||
      RegExp(r'HTTP\s+[45]\d{2}', caseSensitive: false).hasMatch(raw) ||
      lower.contains('text/html') ||
      lower.contains('<!doctype html') ||
      lower.contains('<html') ||
      raw.contains('HTML 페이지') ||
      raw.contains('SocketException') ||
      raw.contains('TimeoutException') ||
      raw.contains('HandshakeException') ||
      raw.contains('TlsException') ||
      raw.contains('ClientException') ||
      raw.contains('Failed host lookup') ||
      lower.contains('xmlhttprequest') ||
      lower.contains('cors') ||
      lower.contains('failed to fetch') ||
      lower.contains('networkerror') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('connection closed') ||
      lower.contains('network is unreachable');
  final isPlainJson = !isNetworkOrHttp &&
      (raw.contains('평문 JSON') ||
          (raw.contains('FormatException') &&
              raw.contains('.web.BDM') &&
              raw.contains('ZIP')));
  final isBdecHeader = !isNetworkOrHttp &&
      (lower.contains('bdec') || raw.contains('매직 헤더'));
  final isShaMismatch = !isNetworkOrHttp &&
      RegExp(r'sha[-_ ]?256', caseSensitive: false).hasMatch(raw);
  final isInvalidZip = !isNetworkOrHttp &&
      (raw.contains('Invalid ZIP') ||
          raw.contains('EOCD') ||
          raw.contains('ZIP64') ||
          raw.contains('Multi-disk ZIP') ||
          raw.contains('Zip-slip') ||
          raw.contains('manifest.json') ||
          raw.contains('비어 있는 패키지') ||
          raw.contains('허용 한도') ||
          raw.contains('크기 제한') ||
          raw.contains('크기 상한') ||
          lower.contains('toolarge') ||
          raw.contains('형식이 올바르지 않습니다') ||
          lower.contains('archiveexception') ||
          lower.contains('central directory') ||
          lower.contains('local file header') ||
          lower.contains('nested archive') ||
          lower.contains('symlink entry') ||
          lower.contains('compression ratio') ||
          lower.contains('uncompressed size limit') ||
          lower.contains('max entries') ||
          lower.contains('encrypted zip') ||
          lower.contains('unsafe zip') ||
          lower.contains('malformed zip') ||
          lower.contains('truncated zip') ||
          lower.contains('duplicate zip') ||
          lower.contains('zip store entry'));

  if (isPlainJson) {
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.plainJson,
      cause: '평문 JSON 형식의 .web.BDM 패키지입니다. ZIP 아카이브 구조가 필요합니다.',
      steps: [
        '1. index.html과 manifest.json이 포함된 ZIP 기반 .web.BDM으로 다시 패키징해 주세요.',
        fromThirdPartyDialog
            ? '2. 외부 웹 앱 URL만 등록하려면 위 [URL 설치] 탭에 웹 앱 주소를 직접 입력해 주세요.'
            : '2. 외부 웹 앱 URL만 등록하려면 스토어 상단 [서드파티 설치] → [서드파티 모듈 설치] → [URL 설치] 탭을 이용해 주세요.',
        '3. 기존에 설치된 모듈은 안전하게 유지됩니다.',
      ],
      raw: raw,
    );
  }
  if (isBdecHeader) {
    final isThirdPartyEncrypted = raw.contains('서드파티 아카이브로 직접 열 수 없습니다');
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.bdecHeader,
      cause: isThirdPartyEncrypted
          ? '암호화된 BDEC(.BDM) 패키지는 서드파티 직접 설치로 열 수 없습니다.'
          : '암호화(.BDM BDEC) 헤더가 손상되었거나 지원하지 않는 패키지 형식입니다.',
      steps: isThirdPartyEncrypted
          ? const [
              '1. 공식·암호화 BDEC 패키지는 Bodock 스토어 카탈로그에서 설치해 주세요.',
              '2. 직접 제작한 웹 모듈은 index.html과 manifest.json을 포함한 ZIP 기반 .web.BDM으로 패키징해 주세요.',
              '3. 기존에 설치된 모듈은 안전하게 유지됩니다.',
            ]
          : const [
              '1. 스토어 카탈로그를 새로고침한 뒤 다시 설치해 주세요.',
              '2. 문제가 반복되면 오류 복사로 진단 내용을 관리자에게 전달해 주세요.',
              '3. 기존에 설치된 모듈은 변경되지 않고 유지됩니다.',
            ],
      raw: raw,
    );
  }
  if (isShaMismatch) {
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.shaMismatch,
      cause: '패키지 무결성(SHA-256 해시) 검증에 실패했습니다.',
      steps: const [
        '1. 파일이 다운로드 중 손상되었거나 레지스트리 해시와 일치하지 않습니다.',
        '2. 다시 다운로드하거나 스토어 카탈로그 새로고침 후 재시도해 주세요.',
        '3. 문제가 계속되면 오류 복사로 관리자에게 전달해 주세요.',
      ],
      raw: raw,
    );
  }
  if (isInvalidZip) {
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.invalidZip,
      cause: '유효한 ZIP 아카이브(.web.BDM)가 아니거나 패키지 구조(manifest.json 등)에 문제가 있습니다.',
      steps: const [
        '1. 표준 ZIP 형식(ZIP64/분할 압축/코멘트 제외)으로 다시 압축하고 manifest.json과 index.html을 포함해 주세요.',
        '2. 경로 탈출(../)이나 중첩 .zip 파일이 포함되지 않았는지 확인해 주세요.',
        '3. 기존에 설치된 모듈은 안전하게 유지됩니다.',
      ],
      raw: raw,
    );
  }
  if (isNetworkOrHttp) {
    return BodockBdmInstallDiagnostic(
      kind: BodockBdmErrorKind.networkOrHttp,
      cause: '네트워크 연결 오류 또는 서버 응답(HTTP/HTML) 문제로 패키지를 가져오지 못했습니다.',
      steps: const [
        '1. 네트워크 연결 상태와 입력한 URL(로그인/404/HTML 페이지 여부)을 확인해 주세요.',
        '2. 잠시 후 다시 시도하거나 로컬 .web.BDM 파일 설치를 이용해 주세요.',
        '3. 기존에 설치된 모듈은 안전하게 유지됩니다.',
      ],
      raw: raw,
    );
  }
  return BodockBdmInstallDiagnostic(
    kind: BodockBdmErrorKind.unknown,
    cause: '패키지 다운로드 또는 설치 검증 중 오류가 발생했습니다.',
    steps: const [
      '1. 네트워크 연결 상태와 스토어 카탈로그 새로고침을 확인해 주세요.',
      '2. 문제가 반복되면 아래 진단 내용을 복사해 관리자에게 전달해 주세요.',
      '3. 기존에 설치된 모듈은 변경되지 않고 유지됩니다.',
    ],
    raw: raw,
  );
}
