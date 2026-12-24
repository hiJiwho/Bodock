import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../evc/bodock_ab_slot_store.dart';

/// Reads raw bytes from a local filesystem `.BDM` file.
Future<Uint8List> bodockReadLocalBdmFileBytes(String filePath) async {
  final file = File(filePath);
  if (!await file.exists()) {
    throw FileSystemException('BDM file not found', filePath);
  }
  return file.readAsBytes();
}

/// Creates a persistent [BodockAbSlotStore] backed by
/// `<ApplicationSupport>/bodock_standalone/ab_slots` on native/desktop
/// platforms. Falls back to [BodockAbSlotStore.web] if ApplicationSupport is
/// unavailable (for example in headless unit tests without plugin bindings).
Future<BodockAbSlotStore> bodockCreateDefaultStandaloneAbSlotStore({
  Future<String> Function()? supportDirPathProvider,
}) async {
  try {
    final basePath = supportDirPathProvider != null
        ? await supportDirPathProvider()
        : (await getApplicationSupportDirectory()).path;
    final trimmed = basePath.trim();
    if (trimmed.isEmpty) {
      return BodockAbSlotStore.web();
    }
    final abDir = Directory(
      '$trimmed${Platform.pathSeparator}bodock_standalone${Platform.pathSeparator}ab_slots',
    );
    if (!await abDir.exists()) {
      await abDir.create(recursive: true);
    }
    return BodockAbSlotStore(abDir);
  } catch (_) {
    return BodockAbSlotStore.web();
  }
}
