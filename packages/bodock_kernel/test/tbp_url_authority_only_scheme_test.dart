import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('D-B3: BodockTbpLink.isValidTbpUrl checks scheme separator only on authority', () {
    test('accepts valid URLs with embedded https:// in path or query', () {
      expect(
        BodockTbpLink.isValidTbpUrl(
          'https://example.com/redirect/https://www.neis.go.kr',
        ),
        isTrue,
      );
      expect(
        BodockTbpLink.isValidTbpUrl(
          'https://proxy.school.kr/open/http://textbook.example.kr/ch1?next=https://example.com',
        ),
        isTrue,
      );
    });

    test('still rejects double-pasted scheme in authority', () {
      expect(
        BodockTbpLink.isValidTbpUrl(
          'http://127.0.hhttp://127.0.0.1:8123/a.html0.1:8123/a.html',
        ),
        isFalse,
      );
      expect(
        BodockTbpLink.isValidTbpUrl('https://https://example.com/tbp'),
        isFalse,
      );
    });
  });
}
