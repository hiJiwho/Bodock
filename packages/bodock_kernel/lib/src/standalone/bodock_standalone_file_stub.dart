import 'dart:typed_data';

import '../evc/bodock_ab_slot_store.dart';
import 'bodock_bdm_package_reader.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';

/// Reads raw bytes from a local filesystem path (web stub).
Future<Uint8List> bodockReadLocalBdmFileBytes(
  String filePath, {
  int maxBytes = BodockBdmPackageReader.maxCompressedArchiveBytes,
}) {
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

/// Builds the platform-native file picker command (unavailable on Web).
(String, List<String>)? bodockBuildStandaloneFilePickerCommand({
  required String operatingSystem,
  required String dialogTitle,
}) =>
    null;

/// Opens a browser `<input type="file">` picker for `.flutter.BDM` / `.web.BDM`
/// files on Web and returns the selected file's name and raw bytes.
Future<BodockPickedFile?> bodockPickStandaloneBdmFile({
  String dialogTitle = 'BDM 파일 선택',
}) {
  return bodockWebPickFile(
    accept: '.flutter.BDM,.flutter.bdm,.web.BDM,.web.bdm,.BDM,.bdm',
  );
}

/// Discovers a bundled `.BDM` module next to the executable (unavailable on Web).
({String path, String? moduleId, String? title})? bodockDiscoverBundledBdm({
  String? executableDir,
}) =>
    null;
