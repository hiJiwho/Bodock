import '../evc/bodock_bdm_spec.dart';
import '../models/bodock_module.dart';

/// Result of evaluating whether a Bo-dock module can be detached and run
/// as a standalone app using only its `.BDM` package + `bodock_kernel`.
class BodockStandaloneEligibility {
  const BodockStandaloneEligibility({
    required this.eligible,
    required this.canonicalId,
    required this.hostDependent,
    required this.detachableViewer,
    this.reason = '',
  });

  final bool eligible;
  final String canonicalId;
  final bool hostDependent;
  final bool detachableViewer;
  final String reason;

  Map<String, dynamic> toJson() => {
        'eligible': eligible,
        'canonicalId': canonicalId,
        'hostDependent': hostDependent,
        'detachableViewer': detachableViewer,
        if (reason.isNotEmpty) 'reason': reason,
      };
}

/// Exception thrown when a host-dependent system module is mounted into a
/// standalone runtime.
class BodockStandaloneUnsupportedModuleException implements Exception {
  const BodockStandaloneUnsupportedModuleException({
    required this.moduleId,
    required this.eligibility,
  });

  final String moduleId;
  final BodockStandaloneEligibility eligibility;

  @override
  String toString() =>
      'BodockStandaloneUnsupportedModuleException($moduleId): ${eligibility.reason}';
}

/// Policy defining which Bo-dock modules can be detached into standalone apps
/// (`BDM` + `bodock_kernel`) versus which modules are strictly host-dependent
/// OS infrastructure (`*.sys.BDM`).
class BodockStandalonePolicy {
  BodockStandalonePolicy._();

  /// Host-dependent system modules that implement Bo-dock OS core services
  /// and cannot run detached as standalone user apps.
  static const Set<String> hostDependentSystemModules = <String>{
    'store',
    'auth',
    'school',
    'neis',
    'cloud-core',
    'class-messaging',
    'files-core',
    'scheduler',
    'pen-tools',
    'webview',
    'office-overlay',
    'oobe',
    'rtdb',
    'storage',
    'drive',
    'second-layer',
  };

  /// Viewer modules historically classified alongside system modules that are
  /// explicitly detachable and runnable as standalone apps.
  static const Set<String> detachableViewerModules = <String>{
    'tbp-viewer',
    'pdf-viewer',
  };

  /// Normalizes a module ID (including legacy `sys-*` / `mod-*` aliases) into
  /// its canonical prefix-free identifier.
  static String normalizeId(String rawId) {
    final canonical = BodockModuleIds.canonicalize(rawId).trim().toLowerCase();
    if (canonical == 'sys-oobe' || canonical == 'mod-oobe') return 'oobe';
    return canonical;
  }

  /// Returns `true` when [moduleId] is a host-dependent system module that
  /// cannot be detached into a standalone app.
  static bool isHostDependentSystemModule(String moduleId) {
    final id = normalizeId(moduleId);
    if (id.isEmpty) return true;
    if (detachableViewerModules.contains(id)) return false;
    return hostDependentSystemModules.contains(id);
  }

  /// Returns `true` when [moduleId] is a detachable viewer module
  /// (e.g. `tbp-viewer`, `pdf-viewer`).
  static bool isDetachableViewer(String moduleId) =>
      detachableViewerModules.contains(normalizeId(moduleId));

  /// Evaluates standalone eligibility for a [BodockModuleManifest].
  static BodockStandaloneEligibility evaluate(BodockModuleManifest manifest) {
    final rawStandalone = manifest.raw['standalone'];
    final explicitStandalone = rawStandalone is bool ? rawStandalone : null;
    return evaluateId(
      manifest.id,
      tier: manifest.resolvedTier,
      explicitStandalone: explicitStandalone,
    );
  }

  /// Evaluates standalone eligibility from a module ID, optional [tier], and
  /// optional manifest `standalone` override.
  static BodockStandaloneEligibility evaluateId(
    String moduleId, {
    BodockTier? tier,
    bool? explicitStandalone,
  }) {
    final canonical = normalizeId(moduleId);
    if (canonical.isEmpty) {
      return const BodockStandaloneEligibility(
        eligible: false,
        canonicalId: '',
        hostDependent: true,
        detachableViewer: false,
        reason: '모듈 ID가 비어 있어 Standalone으로 실행할 수 없습니다.',
      );
    }

    final isViewer = detachableViewerModules.contains(canonical);
    final isHostSys = !isViewer && hostDependentSystemModules.contains(canonical);

    if (isHostSys) {
      return BodockStandaloneEligibility(
        eligible: false,
        canonicalId: canonical,
        hostDependent: true,
        detachableViewer: false,
        reason:
            '호스트 의존 시스템 모듈($canonical)은 Bo-dock 호스트 전용이므로 Standalone 앱으로 단독 실행할 수 없습니다.',
      );
    }

    if (explicitStandalone == false) {
      return BodockStandaloneEligibility(
        eligible: false,
        canonicalId: canonical,
        hostDependent: true,
        detachableViewer: isViewer,
        reason: '모듈($canonical) 매니페스트에서 standalone=false로 지정되어 있습니다.',
      );
    }

    if (tier == BodockTier.system && !isViewer && explicitStandalone != true) {
      return BodockStandaloneEligibility(
        eligible: false,
        canonicalId: canonical,
        hostDependent: true,
        detachableViewer: false,
        reason:
            '시스템 티어 모듈($canonical)은 호스트 의존 모듈로 분류되어 Standalone 실행이 제한됩니다.',
      );
    }

    return BodockStandaloneEligibility(
      eligible: true,
      canonicalId: canonical,
      hostDependent: false,
      detachableViewer: isViewer,
    );
  }
}
