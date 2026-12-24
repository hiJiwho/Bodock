import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/src/ui/bodock_tbp_package_io.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildTbpZip(Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((name, bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('bodock_tbp_package_io ZIP preflight, size cap, and URL scheme security', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_tbp_sec_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('resolves valid .bsttbp ZIP with https webUrl', () async {
      final zipBytes = _buildTbpZip({
        'manifest.json': utf8.encode(jsonEncode({
          'title': '수학 1학년',
          'webUrl': 'https://textbook.example.com/math',
        })),
      });
      final file = File('${tempDir.path}${Platform.pathSeparator}valid.bsttbp');
      await file.writeAsBytes(zipBytes, flush: true);

      final info = await resolveTbpPackageInfoImpl(file.path);
      expect(info, isNotNull);
      expect(info!.webUrl, equals('https://textbook.example.com/math'));
      expect(info.title, equals('수학 1학년'));
    });

    test('rejects .bsttbp archive exceeding maxArchiveBytes before reading', () async {
      final zipBytes = _buildTbpZip({
        'manifest.json': utf8.encode(jsonEncode({
          'title': 'Too Big',
          'webUrl': 'https://textbook.example.com/big',
        })),
      });
      final file = File('${tempDir.path}${Platform.pathSeparator}big.bsttbp');
      await file.writeAsBytes(zipBytes, flush: true);

      final info = await resolveTbpPackageInfoImpl(
        file.path,
        maxArchiveBytes: zipBytes.length - 1,
      );
      expect(info, isNull);
    });

    test('preflight rejects crafted Central Directory declaring huge uncompressed size', () {
      final zipBytes = _buildTbpZip({
        'manifest.json': utf8.encode(jsonEncode({
          'title': 'Bomb',
          'webUrl': 'https://textbook.example.com/bomb',
        })),
      });
      // Patch Central Directory uncompressedSize (offset +24 from PK\x01\x02) to 100 MB.
      final crafted = Uint8List.fromList(zipBytes);
      final data = ByteData.sublistView(crafted);
      var patched = false;
      for (var i = 0; i <= crafted.length - 46; i++) {
        if (crafted[i] == 0x50 &&
            crafted[i + 1] == 0x4B &&
            crafted[i + 2] == 0x01 &&
            crafted[i + 3] == 0x02) {
          data.setUint32(i + 24, 100 * 1024 * 1024, Endian.little);
          patched = true;
          break;
        }
      }
      expect(patched, isTrue);
      expect(
        preflightTbpZipCentralDirectory(
          crafted,
          maxSingleEntryBytes: 64 * 1024 * 1024,
        ),
        isFalse,
      );
    });

    test('rejects non-http(s) webUrl schemes such as javascript: or file:', () async {
      for (final badUrl in const ['javascript:alert(1)', 'file:///etc/passwd', 'data:text/html,hi']) {
        final zipBytes = _buildTbpZip({
          'manifest.json': utf8.encode(jsonEncode({
            'title': 'Bad Scheme',
            'webUrl': badUrl,
          })),
        });
        final file = File(
          '${tempDir.path}${Platform.pathSeparator}bad_${badUrl.hashCode}.bsttbp',
        );
        await file.writeAsBytes(zipBytes, flush: true);

        final info = await resolveTbpPackageInfoImpl(file.path);
        expect(info, isNull, reason: 'Should reject webUrl scheme: $badUrl');
      }
    });
  });
}
