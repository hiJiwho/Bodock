/// Frozen-Kernel + Root Module bootstrap contract.
///
/// The Bo-dock host binary stays frozen (kernel-only) and embeds only the
/// Root Module descriptor (`root`). At runtime, the Root Module downloads and
/// installs OOBE, first-party modules, and home widgets dynamically from the
/// registry without requiring a host binary reinstall.
const String kBodockRootModuleId = 'root';

class BodockRootBootstrapPlan {
  const BodockRootBootstrapPlan({
    required this.rootModuleId,
    required this.rootVersion,
    required this.oobeModuleId,
    required this.bootstrapModules,
    required this.defaultWidgets,
  });

  final String rootModuleId;
  final String rootVersion;
  final String oobeModuleId;
  final List<String> bootstrapModules;
  final List<String> defaultWidgets;

  bool get requiresHostReinstall => false;

  /// Default Frozen-Kernel bootstrap plan used when no remote `root.sys.BDM`
  /// override plan is present in the A/B slot.
  factory BodockRootBootstrapPlan.defaultPlan() {
    return const BodockRootBootstrapPlan(
      rootModuleId: kBodockRootModuleId,
      rootVersion: '0.9.7',
      oobeModuleId: 'oobe',
      bootstrapModules: <String>[
        'mod-meal',
        'mod-timetable',
        'mod-board',
        'mod-cloud',
      ],
      defaultWidgets: <String>[
        'mod-meal',
        'mod-timetable',
      ],
    );
  }

  factory BodockRootBootstrapPlan.fromJson(Map<String, dynamic> json) {
    List<String> strList(Object? raw) {
      if (raw is! List) return const <String>[];
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }

    return BodockRootBootstrapPlan(
      rootModuleId: (json['rootModuleId']?.toString().trim().isNotEmpty ?? false)
          ? json['rootModuleId'].toString().trim()
          : kBodockRootModuleId,
      rootVersion: (json['rootVersion']?.toString().trim().isNotEmpty ?? false)
          ? json['rootVersion'].toString().trim()
          : '1.0.0',
      oobeModuleId: (json['oobeModuleId']?.toString().trim().isNotEmpty ?? false)
          ? json['oobeModuleId'].toString().trim()
          : 'oobe',
      bootstrapModules: strList(json['bootstrapModules']),
      defaultWidgets: strList(json['defaultWidgets']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'rootModuleId': rootModuleId,
        'rootVersion': rootVersion,
        'oobeModuleId': oobeModuleId,
        'bootstrapModules': bootstrapModules,
        'defaultWidgets': defaultWidgets,
      };
}
