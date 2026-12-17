import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Externalized brand identity loaded from `hosting/bodock/brand/identity.json`.
/// Used by the kernel bootstrap fallback and app titles when no `oobe` system
/// module overrides it.
class BodockBrandIdentity {
  const BodockBrandIdentity({
    this.appName = 'Bo-dock',
    this.shortName = 'Bo-dock',
    this.tagline = '교실·전자칠판·학교 현장을 위한 모듈형 플랫폼',
    this.logoUrl = 'https://bodock.753210.xyz/favicon.png',
    this.accentColorHex = '#22D3EE',
    this.backgroundColorHex = '#0B1220',
    this.surfaceColorHex = '#111A2C',
    this.oobeModuleId = 'oobe',
    this.oobeWebUrl = 'https://oobe.sys.mod.bodock.753210.xyz',
  });

  static const String defaultIdentityUrl =
      'https://bodock.753210.xyz/brand/identity.json';

  static const BodockBrandIdentity defaultIdentity = BodockBrandIdentity();

  final String appName;
  final String shortName;
  final String tagline;
  final String logoUrl;
  final String accentColorHex;
  final String backgroundColorHex;
  final String surfaceColorHex;
  final String oobeModuleId;
  final String oobeWebUrl;

  Color get accentColor => _parseHexColor(accentColorHex, const Color(0xFF22D3EE));
  Color get backgroundColor =>
      _parseHexColor(backgroundColorHex, const Color(0xFF0B1220));
  Color get surfaceColor =>
      _parseHexColor(surfaceColorHex, const Color(0xFF111A2C));

  static Color _parseHexColor(String hex, Color fallback) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse('FF$cleaned', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (cleaned.length == 8) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }

  factory BodockBrandIdentity.fromJson(Map<String, dynamic> json) {
    String str(String key, String fallback) {
      final v = json[key]?.toString().trim();
      return (v != null && v.isNotEmpty) ? v : fallback;
    }

    return BodockBrandIdentity(
      appName: str('appName', defaultIdentity.appName),
      shortName: str('shortName', defaultIdentity.shortName),
      tagline: str('tagline', defaultIdentity.tagline),
      logoUrl: str('logoUrl', defaultIdentity.logoUrl),
      accentColorHex: str('accentColor', defaultIdentity.accentColorHex),
      backgroundColorHex:
          str('backgroundColor', defaultIdentity.backgroundColorHex),
      surfaceColorHex: str('surfaceColor', defaultIdentity.surfaceColorHex),
      oobeModuleId: str('oobeModuleId', defaultIdentity.oobeModuleId),
      oobeWebUrl: str('oobeWebUrl', defaultIdentity.oobeWebUrl),
    );
  }

  Map<String, dynamic> toJson() => {
        'appName': appName,
        'shortName': shortName,
        'tagline': tagline,
        'logoUrl': logoUrl,
        'accentColor': accentColorHex,
        'backgroundColor': backgroundColorHex,
        'surfaceColor': surfaceColorHex,
        'oobeModuleId': oobeModuleId,
        'oobeWebUrl': oobeWebUrl,
      };

  /// Loads brand identity from [url], falling back cleanly to [defaultIdentity]
  /// when offline or on error/timeout.
  static Future<BodockBrandIdentity> loadFromRemote({
    String url = defaultIdentityUrl,
    Duration timeout = const Duration(seconds: 3),
    http.Client? client,
  }) async {
    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final resp = await httpClient.get(Uri.parse(url)).timeout(timeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is Map) {
          return BodockBrandIdentity.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      }
    } catch (_) {
      // Offline or unreachable: use built-in defaults.
    } finally {
      if (ownedClient) {
        httpClient.close();
      }
    }
    return defaultIdentity;
  }
}
