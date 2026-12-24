import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/src/standalone/bodock_bdm_package_reader.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _encodeZip(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Matcher _throwsTooLarge() => throwsA(
      isA<BodockBdmPackageException>().having(
        (e) => e.code,
        'code',
        BodockBdmPackageErrorCodes.tooLarge,
      ),
    );

void main() {
  group('BodockBdmPackageReader ZIP bomb & size limits (BDK-R2-03)', () {
    test('rejects ZIP with more than maxEntryCount (2048) entries', () {
      final entries = <String, List<int>>{
        'manifest.json': utf8.encode('{"id":"too-many","name":"Too Many","format":"web"}'),
        'index.html': utf8.encode('<html></html>'),
      };
      for (var i = 0; i < BodockBdmPackageReader.maxEntryCount; i++) {
        entries['f_$i.txt'] = const [65];
      }
      final zip = _encodeZip(entries);
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'too-many.web.BDM'),
        _throwsTooLarge(),
      );
    });

    test('rejects manifest.json exceeding 256KB', () {
      final pad = 'a' * (BodockBdmPackageReader.maxManifestBytes + 64);
      final zip = _encodeZip({
        'manifest.json': utf8.encode('{"id":"big-m","name":"Big","pad":"$pad"}'),
        'index.html': utf8.encode('<html></html>'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'big-m.web.BDM'),
        _throwsTooLarge(),
      );
    });

    test('rejects single entry exceeding 16MB', () {
      final bigPayload = Uint8List(BodockBdmPackageReader.maxSingleEntryBytes + 1);
      final zip = _encodeZip({
        'manifest.json': utf8.encode('{"id":"big-evc","name":"Big","format":"flutter"}'),
        'module.evc': bigPayload,
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'big-evc.flutter.BDM'),
        _throwsTooLarge(),
      );
    });

    test('rejects total uncompressed size exceeding 64MB across multiple entries', () {
      final chunk = Uint8List(16 * 1024 * 1024); // 16MB each
      final zip = _encodeZip({
        'manifest.json': utf8.encode('{"id":"big-total","name":"Big","format":"web"}'),
        'index.html': utf8.encode('<html></html>'),
        'a.bin': chunk,
        'b.bin': chunk,
        'c.bin': chunk,
        'd.bin': chunk,
        'e.bin': Uint8List(1024),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'big-total.web.BDM'),
        _throwsTooLarge(),
      );
    });

    test('rejects JS or CSS asset exceeding 4MB', () {
      final bigJs = Uint8List(BodockBdmPackageReader.maxWebAssetBytes + 1)..fillRange(0, BodockBdmPackageReader.maxWebAssetBytes + 1, 32);
      final zip = _encodeZip({
        'manifest.json': utf8.encode('{"id":"big-js","name":"Big JS","format":"web"}'),
        'index.html': utf8.encode('<html><script src="app.js"></script></html>'),
        'app.js': bigJs,
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'big-js.web.BDM'),
        _throwsTooLarge(),
      );
    });

    test('rejects inlined HTML exceeding 8MB via repeated script references', () {
      final threeMbJs = List<int>.filled(3 * 1024 * 1024, 97); // 3MB 'a'
      final zip = _encodeZip({
        'manifest.json': utf8.encode('{"id":"big-inline","name":"Big Inline","format":"web"}'),
        'index.html': utf8.encode(
          '<html>'
          '<script src="a.js"></script>'
          '<script src="a.js"></script>'
          '<script src="a.js"></script>'
          '</html>',
        ),
        'a.js': threeMbJs,
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(zip, fileName: 'big-inline.web.BDM'),
        _throwsTooLarge(),
      );
    });
  });
}
