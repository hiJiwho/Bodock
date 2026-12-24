import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockTbpStorageService path sanitization parity', () {
    test('sanitizeKey blocks dot-dot traversal and strips path prefixes', () {
      expect(BodockTbpStorageService.sanitizeKey(''), 'default');
      expect(BodockTbpStorageService.sanitizeKey('   '), 'default');
      expect(BodockTbpStorageService.sanitizeKey('.'), 'default');
      expect(BodockTbpStorageService.sanitizeKey('..'), 'default');
      expect(BodockTbpStorageService.sanitizeKey('../secret'), 'secret');
      expect(BodockTbpStorageService.sanitizeKey(r'..\..\win\item'), 'item');
      expect(BodockTbpStorageService.sanitizeKey('a/b/..'), 'default');
      expect(BodockTbpStorageService.sanitizeKey('page:1*2?'), 'page_1_2_');
    });

    test('getPenFileName sanitizes classId and normalizes bracketed defaults',
        () {
      expect(
        BodockTbpStorageService.getPenFileName(null, 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('전체', 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('[기본]', 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('[전체]', 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('.', 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('..', 'dhash_1'),
        '[_]dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('3/1반', 'dhash_1'),
        '[3_1반]dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName(r'..\evil:class', '../h1'),
        '[__evil_class]h1.pen',
      );
    });
  });
}
