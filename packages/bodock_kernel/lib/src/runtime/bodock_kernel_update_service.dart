import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class BodockKernelUpdateInfo {
  const BodockKernelUpdateInfo({
    required this.latestVersion,
    required this.buildNumber,
    required this.releaseNotes,
    required this.downloadUrl,
  });

  final String latestVersion;
  final int buildNumber;
  final String releaseNotes;
  final String downloadUrl;
}

/// Boardest-style L0 Kernel Self-Update Checker.
/// Compares semantic version + build number strictly against https://bdo.web.app/kernel/version.json
/// to prevent update loops while notifying users whenever a newer L0 binary is released.
class BodockKernelUpdateService {
  static const String currentVersion = '1.0.0';
  static const int currentBuildNumber = 1;
  static const String defaultVersionUrl = 'https://bdo.web.app/kernel/version.json';

  static Future<BodockKernelUpdateInfo?> checkForUpdate({
    required String edition, // 'launcher' or 'tools'
    String versionUrl = defaultVersionUrl,
  }) async {
    try {
      final resp = await http
          .get(Uri.parse(versionUrl))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final latestVersion = (data['latestVersion'] ?? currentVersion).toString();
      final latestBuild = (data['buildNumber'] as num?)?.toInt() ?? currentBuildNumber;

      if (!_isNewer(latestVersion, latestBuild)) return null;

      final osKey = _currentOsKey();
      final downloads = data['downloads'] as Map<String, dynamic>? ?? const {};
      final editionMap = downloads[edition] as Map<String, dynamic>? ?? const {};
      final url = (editionMap[osKey] ?? 'https://bodock.web.app').toString();

      return BodockKernelUpdateInfo(
        latestVersion: latestVersion,
        buildNumber: latestBuild,
        releaseNotes: (data['releaseNotes'] ?? '새 Bo-dock 커널 업데이트가 있습니다.').toString(),
        downloadUrl: url,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _isNewer(String remoteVersion, int remoteBuild) {
    final curParts = currentVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final remParts = remoteVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final c = i < curParts.length ? curParts[i] : 0;
      final r = i < remParts.length ? remParts[i] : 0;
      if (r > c) return true;
      if (r < c) return false;
    }
    return remoteBuild > currentBuildNumber;
  }

  static String _currentOsKey() {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    return 'windows';
  }
}
