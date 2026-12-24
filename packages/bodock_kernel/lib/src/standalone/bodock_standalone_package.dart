import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import '../models/bodock_module.dart';
import 'bodock_standalone_file_stub.dart'
    if (dart.library.io) 'bodock_standalone_file_io.dart';
import 'bodock_standalone_policy.dart';

/// Describes a `.BDM` module package to mount into [BodockStandaloneHost] or
/// [BodockStandaloneApp] from memory bytes, a local file, or a Flutter asset.
class BodockStandaloneBdmSource {
  const BodockStandaloneBdmSource._({
    this.bytes,
    this.filePath,
    this.assetPath,
    this.manifest,
    this.moduleId,
    this.fileName,
    this.masterKey,
    this.encrypted = true,
  });

  /// Loads a `.BDM` package directly from raw bytes in memory.
  const BodockStandaloneBdmSource.bytes(
    Uint8List bytes, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? fileName,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          bytes: bytes,
          manifest: manifest,
          moduleId: moduleId,
          fileName: fileName,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  /// Loads a `.BDM` package from a local filesystem path (desktop/mobile).
  const BodockStandaloneBdmSource.file(
    String filePath, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          filePath: filePath,
          manifest: manifest,
          moduleId: moduleId,
          fileName: filePath,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  /// Loads a `.BDM` package bundled as a Flutter asset (e.g. `assets/tbp-viewer.flutter.BDM`).
  const BodockStandaloneBdmSource.asset(
    String assetPath, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          assetPath: assetPath,
          manifest: manifest,
          moduleId: moduleId,
          fileName: assetPath,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  final Uint8List? bytes;
  final String? filePath;
  final String? assetPath;
  final BodockModuleManifest? manifest;
  final String? moduleId;
  final String? fileName;
  final String? masterKey;
  final bool encrypted;

  /// Resolves the raw `.BDM` bytes from memory, local filesystem, or asset bundle.
  Future<Uint8List> loadBytes({AssetBundle? bundle}) async {
    if (bytes != null) return bytes!;
    if (filePath != null && filePath!.trim().isNotEmpty) {
      return bodockReadLocalBdmFileBytes(filePath!.trim());
    }
    if (assetPath != null && assetPath!.trim().isNotEmpty) {
      final data = await (bundle ?? rootBundle).load(assetPath!.trim());
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    throw StateError('BodockStandaloneBdmSource has no bytes, filePath, or assetPath.');
  }

  /// Resolves or infers a [BodockModuleManifest] from explicit metadata or the
  /// `.BDM` filename (e.g. `tbp-viewer.flutter.BDM` -> id `tbp-viewer`, tier `first`).
  BodockModuleManifest resolveManifest() {
    if (manifest != null) return manifest!;
    final effectiveFileName = _basename(
      fileName ?? filePath ?? assetPath ?? '',
    );
    final parsedKind = effectiveFileName.isNotEmpty
        ? BodockModKind.parseFileName(effectiveFileName)
        : null;
    final inferredId = (moduleId != null && moduleId!.trim().isNotEmpty)
        ? moduleId!.trim()
        : _inferModuleIdFromFileName(effectiveFileName);
    final canonicalId = BodockStandalonePolicy.normalizeId(inferredId);
    final kind = parsedKind ??
        (BodockStandalonePolicy.isHostDependentSystemModule(canonicalId)
            ? BodockModKind.sys
            : BodockModKind.flutter);

    final BodockTier tier;
    final BodockLayer layer;
    switch (kind) {
      case BodockModKind.sys:
        tier = BodockTier.system;
        layer = BodockLayer.sysmod;
        break;
      case BodockModKind.web:
        tier = BodockTier.third;
        layer = BodockLayer.thirdmod;
        break;
      case BodockModKind.flutter:
        tier = BodockTier.first;
        layer = BodockLayer.firstmod;
        break;
    }

    final pkgName = canonicalId.replaceAll('-', '_');
    return BodockModuleManifest(
      id: canonicalId.isEmpty ? 'standalone-module' : canonicalId,
      name: _defaultDisplayName(canonicalId),
      version: '1.0.0',
      layer: layer,
      tier: tier,
      format: kind.extension.substring(1),
      entry: kind == BodockModKind.web
          ? 'index.html'
          : 'package:$pkgName/main.dart',
      entryLibrary: kind == BodockModKind.web
          ? null
          : 'package:$pkgName/main.dart',
      localPath: filePath,
    );
  }

  static String _basename(String path) {
    final normalized = path.trim().replaceAll('\\', '/');
    if (normalized.isEmpty) return '';
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static String _inferModuleIdFromFileName(String fileName) {
    final trimmed = fileName.trim();
    if (trimmed.isEmpty) return 'standalone-module';
    final lower = trimmed.toLowerCase();
    for (final suffix in const [
      '.sys.bdm',
      '.flutter.bdm',
      '.web.bdm',
      '.bdec',
      '.bdm',
      '.evc',
    ]) {
      if (lower.endsWith(suffix)) {
        return trimmed.substring(0, trimmed.length - suffix.length);
      }
    }
    final dot = trimmed.indexOf('.');
    return dot > 0 ? trimmed.substring(0, dot) : trimmed;
  }

  static String _defaultDisplayName(String canonicalId) {
    switch (canonicalId) {
      case 'tbp-viewer':
        return 'TextBook Pro 뷰어';
      case 'pdf-viewer':
        return 'PDF 뷰어';
      default:
        return canonicalId.isEmpty ? 'Bo-dock Standalone' : canonicalId;
    }
  }
}
