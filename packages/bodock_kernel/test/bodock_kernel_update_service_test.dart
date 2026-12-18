import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockKernelUpdateService GitHub latest release lookup', () {
    test('uses /releases/latest as primary URL and /releases/tags/latest as fallback', () {
      expect(
        BodockKernelUpdateService.githubLatestReleaseUrl,
        'https://api.github.com/repos/hiJiwho/Bodock-releases/releases/latest',
      );
      expect(
        BodockKernelUpdateService.githubLatestTagReleaseUrl,
        'https://api.github.com/repos/hiJiwho/Bodock-releases/releases/tags/latest',
      );
    });

    test('(a) /releases/latest returns v0.7.2.0 -> returns null for current 0.8.0.0', () async {
      final requestedUrls = <String>[];
      final client = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        if (request.url.toString() == BodockKernelUpdateService.defaultVersionUrl) {
          return http.Response('not found', 404);
        }
        if (request.url.toString() == BodockKernelUpdateService.githubLatestReleaseUrl) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.7.2.0',
              'name': 'Bo-dock v0.7.2.0 Beta (Android · Windows · macOS)',
              'published_at': '2026-12-18T00:00:00Z',
              'body': 'Release v0.7.2.0',
              'assets': [
                {
                  'name': 'bodock-launcher-windows.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.7.2.0/bodock-launcher-windows.zip',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('unexpected', 500);
      });

      final info = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
      );

      expect(info, isNull);
      expect(
        requestedUrls,
        contains(BodockKernelUpdateService.githubLatestReleaseUrl),
      );
      expect(
        requestedUrls,
        isNot(contains(BodockKernelUpdateService.githubLatestTagReleaseUrl)),
      );
    });

    test('(b) /releases/latest 404 -> falls back to /releases/tags/latest', () async {
      final requestedUrls = <String>[];
      MockClient makeClient() => MockClient((request) async {
            requestedUrls.add(request.url.toString());
            if (request.url.toString() == BodockKernelUpdateService.defaultVersionUrl) {
              return http.Response('not found', 404);
            }
            if (request.url.toString() == BodockKernelUpdateService.githubLatestReleaseUrl) {
              return http.Response('{"message":"Not Found"}', 404);
            }
            if (request.url.toString() == BodockKernelUpdateService.githubLatestTagReleaseUrl) {
              return http.Response(
                jsonEncode({
                  'tag_name': 'v0.7.1.0',
                  'name': 'Bo-dock v0.7.1.0 Beta',
                  'published_at': '2026-12-15T00:00:00Z',
                  'body': 'Fallback release v0.7.1.0',
                  'assets': [
                    {
                      'name': 'bodock-launcher-windows.zip',
                      'browser_download_url':
                          'https://github.com/hiJiwho/Bodock-releases/releases/download/latest/bodock-launcher-windows.zip',
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response('unexpected', 500);
          });

      // With default current version 0.8.0.0, fallback v0.7.1.0 is not newer -> null.
      final infoCurrent = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: makeClient(),
      );
      expect(infoCurrent, isNull);
      expect(
        requestedUrls,
        containsAllInOrder([
          BodockKernelUpdateService.githubLatestReleaseUrl,
          BodockKernelUpdateService.githubLatestTagReleaseUrl,
        ]),
      );

      // With lower current version 0.7.0.0, fallback v0.7.1.0 is returned as an update.
      requestedUrls.clear();
      final infoLower = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: makeClient(),
        currentVersionOverride: '0.7.0.0',
      );
      expect(infoLower, isNotNull);
      expect(infoLower!.latestVersion, '0.7.1.0');
      expect(infoLower.source, 'github');
      expect(
        requestedUrls,
        containsAllInOrder([
          BodockKernelUpdateService.githubLatestReleaseUrl,
          BodockKernelUpdateService.githubLatestTagReleaseUrl,
        ]),
      );
    });

    test('(c) /releases/latest returns higher version v9.9.9 -> returns update info 9.9.9', () async {
      final client = MockClient((request) async {
        if (request.url.toString() == BodockKernelUpdateService.defaultVersionUrl) {
          return http.Response('not found', 404);
        }
        if (request.url.toString() == BodockKernelUpdateService.githubLatestReleaseUrl) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v9.9.9',
              'name': 'Bo-dock v9.9.9',
              'published_at': '2026-12-18T10:00:00Z',
              'body': 'Major upgrade v9.9.9',
              'assets': [
                {
                  'name': 'bodock-launcher-windows.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-windows.zip',
                },
                {
                  'name': 'bodock-launcher-macos.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-macos.zip',
                },
                {
                  'name': 'bodock-launcher-android.apk',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-android.apk',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('unexpected', 500);
      });

      final info = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
      );

      expect(info, isNotNull);
      expect(info!.latestVersion, '9.9.9');
      expect(info.source, 'github');
      expect(info.releaseNotes, 'Major upgrade v9.9.9');
      expect(info.downloadUrl, contains('v9.9.9'));
    });

    test('(d) latest tag release with tag_name "latest" parses version 0.7.2.0 from name', () async {
      final client = MockClient((request) async {
        if (request.url.toString() == BodockKernelUpdateService.defaultVersionUrl) {
          return http.Response('not found', 404);
        }
        if (request.url.toString() == BodockKernelUpdateService.githubLatestReleaseUrl) {
          return http.Response('not found', 404);
        }
        if (request.url.toString() == BodockKernelUpdateService.githubLatestTagReleaseUrl) {
          return http.Response(
            jsonEncode({
              'tag_name': 'latest',
              'name': 'Bo-dock v0.7.2.0 Beta · Android · Windows · macOS',
              'published_at': '2026-12-18T12:00:00Z',
              'body': 'Rolling latest release',
              'assets': [
                {
                  'name': 'bodock-launcher-windows.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/latest/bodock-launcher-windows.zip',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('unexpected', 500);
      });

      // Lower installed version -> confirms version 0.7.2.0 was parsed from name.
      final infoLower = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
        currentVersionOverride: '0.7.0.0',
      );
      expect(infoLower, isNotNull);
      expect(infoLower!.latestVersion, '0.7.2.0');

      // Current installed version 0.8.0.0 -> 0.7.2.0 is not newer -> null.
      final infoCurrent = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
      );
      expect(infoCurrent, isNull);
    });
  });
}
