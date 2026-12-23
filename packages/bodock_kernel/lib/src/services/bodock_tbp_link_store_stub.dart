import 'bodock_tbp_link_service.dart';

/// Web/non-IO stub for [BodockTbpLinkStore].
class BodockTbpLinkStore {
  BodockTbpLinkStore({
    String? filePathOverride,
    Map<String, String>? envOverride,
    bool forceWindows = false,
  });

  static const String defaultFileName = 'tbp_links.json';

  static String? resolveDefaultFilePath({
    Map<String, String>? envOverride,
    bool forceWindows = false,
  }) =>
      null;

  String? get resolvedFilePath => null;

  bool get isFileBacked => false;

  Future<List<BodockTbpLink>> loadLinks() async => const <BodockTbpLink>[];

  Future<bool> hasStoredFile() async => false;

  Future<void> saveAll(List<BodockTbpLink> links) async {}

  Future<List<BodockTbpLink>> upsertLink(BodockTbpLink link) async =>
      <BodockTbpLink>[link];

  Future<List<BodockTbpLink>> deleteLink(String id) async =>
      const <BodockTbpLink>[];
}
