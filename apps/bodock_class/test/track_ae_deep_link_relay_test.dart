import 'package:bodock_class/services/deep_link_service.dart';
import 'package:bodock_class/services/platform_launcher_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track AE-1.4: PlatformLauncherService.normalizeUrl & Deep Link Deduplicator', () {
    test('rejects dangerous schemes instead of prepending https://', () {
      expect(PlatformLauncherService.normalizeUrl('javascript:alert(1)'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('JAVASCRIPT:void(0)'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('file:///etc/passwd'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('intent://scan/#Intent;end'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('data:text/html,<script>x</script>'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('vbscript:msgbox(1)'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('about:blank'), isEmpty);
      expect(PlatformLauncherService.normalizeUrl('   '), isEmpty);
    });

    test('preserves allowed external & deep-link schemes and normalizes bare domains', () {
      expect(
        PlatformLauncherService.normalizeUrl('https://bodock.web.app'),
        'https://bodock.web.app',
      );
      expect(
        PlatformLauncherService.normalizeUrl('http://localhost:8080'),
        'http://localhost:8080',
      );
      expect(
        PlatformLauncherService.normalizeUrl('mailto:teacher@school.kr'),
        'mailto:teacher@school.kr',
      );
      expect(
        PlatformLauncherService.normalizeUrl('bodock://open/eat'),
        'bodock://open/eat',
      );
      expect(
        PlatformLauncherService.normalizeUrl('boardest://open/clock'),
        'boardest://open/clock',
      );
      expect(
        PlatformLauncherService.normalizeUrl('bodock.web.app/join/'),
        'https://bodock.web.app/join/',
      );
    });

    test('BodockDeepLinkDeduplicator suppresses rapid duplicate deep links', () {
      var now = DateTime(2026, 5, 11, 9, 0, 0);
      final dedup = BodockDeepLinkDeduplicator(
        window: const Duration(milliseconds: 500),
        clock: () => now,
      );

      expect(dedup.shouldAccept('bodock://open/eat'), isTrue);
      now = now.add(const Duration(milliseconds: 100));
      expect(dedup.shouldAccept('bodock://open/eat'), isFalse);
      now = now.add(const Duration(milliseconds: 50));
      expect(dedup.shouldAccept('bodock://open/clock'), isTrue);
      now = now.add(const Duration(milliseconds: 600));
      expect(dedup.shouldAccept('bodock://open/eat'), isTrue);
    });
  });
}
