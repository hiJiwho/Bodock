import 'dart:typed_data';

import '../evc/bodock_ab_slot_store.dart';

/// Reads raw bytes from a local filesystem path (web stub).
Future<Uint8List> bodockReadLocalBdmFileBytes(String filePath) {
  throw UnsupportedError(
    'Local filesystem BDM loading is unavailable on Web: $filePath',
  );
}

/// Creates the default standalone [BodockAbSlotStore] on Web (IndexedDB / memory).
Future<BodockAbSlotStore> bodockCreateDefaultStandaloneAbSlotStore({
  Future<String> Function()? supportDirPathProvider,
}) async {
  return BodockAbSlotStore.web();
}
