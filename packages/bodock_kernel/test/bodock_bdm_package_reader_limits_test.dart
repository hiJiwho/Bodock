import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/src/standalone/bodock_bdm_package_reader.dart';
import 'package:bodock_kernel/src/standalone/bodock_standalone_file_io.dart';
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

    test('rejects compressed archive payload exceeding 64MB before decoding', () {
      final huge = Uint8List(BodockBdmPackageReader.maxCompressedArchiveBytes + 1);
      huge[0] = 0x50;
      huge[1] = 0x4B;
      huge[2] = 0x03;
      huge[3] = 0x04;
      expect(
        () => BodockBdmPackageReader.readZipBytes(huge, fileName: 'huge.web.BDM'),
        _throwsTooLarge(),
      );
    });

    test('preflight rejects crafted Central Directory declaring >16MB entry before ZipDecoder', () {
      // Minimal valid-looking ZIP header + Central Directory entry claiming 32MB uncompressed + EOCD
      final out = BytesBuilder();
      // Local file header (30 bytes, empty data)
      final lfh = ByteData(30);
      lfh.setUint32(0, 0x04034b50, Endian.little);
      out.add(lfh.buffer.asUint8List());

      final cdOffset = out.length;
      // Central Directory File Header (46 bytes) declaring uncompressedSize = 32MB
      final cd = ByteData(46);
      cd.setUint32(0, 0x02014b50, Endian.little);
      cd.setUint32(24, 32 * 1024 * 1024, Endian.little);
      out.add(cd.buffer.asUint8List());
      final cdSize = out.length - cdOffset;

      // End of Central Directory (22 bytes)
      final eocd = ByteData(22);
      eocd.setUint32(0, 0x06054b50, Endian.little);
      eocd.setUint16(8, 1, Endian.little);
      eocd.setUint16(10, 1, Endian.little);
      eocd.setUint32(12, cdSize, Endian.little);
      eocd.setUint32(16, cdOffset, Endian.little);
      out.add(eocd.buffer.asUint8List());

      expect(
        () => BodockBdmPackageReader.readZipBytes(
          out.toBytes(),
          fileName: 'bomb.web.BDM',
        ),
        _throwsTooLarge(),
      );
    });

    test('bodockReadLocalBdmFileBytes rejects local file exceeding maxBytes before reading', () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_size_cap_');
      try {
        final f = File('${tmpDir.path}/oversized.web.BDM');
        await f.writeAsBytes(Uint8List(2048));
        await expectLater(
          () => bodockReadLocalBdmFileBytes(f.path, maxBytes: 1024),
          _throwsTooLarge(),
        );
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
