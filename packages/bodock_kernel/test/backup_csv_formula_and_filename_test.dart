import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockBackupExportService CSV formula defense and filename sanitize',
      () {
    test('buildFilename strips invalid characters and falls back to json', () {
      final dt = DateTime(2026, 12, 24, 10, 20, 30);
      expect(
        BodockBackupExportService.buildFilename(extension: 'CSV', now: dt),
        'bodock_backup_20261224_102030.csv',
      );
      expect(
        BodockBackupExportService.buildFilename(extension: '../json', now: dt),
        'bodock_backup_20261224_102030.json',
      );
      expect(
        BodockBackupExportService.buildFilename(extension: '...', now: dt),
        'bodock_backup_20261224_102030.json',
      );
    });

    test('buildCsvFromSections neutralizes formula cells while keeping numbers',
        () {
      final csv = BodockBackupExportService.buildCsvFromSections(
        <String, dynamic>{
          'messages_and_notes': <String, dynamic>{
            'bodock_kv_mod-memo_notes_v1': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'n1',
                'title': '=HYPERLINK("https://evil.example","click")',
                'body': '+CMD|calc!A0',
              },
              <String, dynamic>{
                'id': 'n2',
                'title': '@SUM(A1:A2)',
                'body': '-42.5',
              },
            ],
          },
        },
      );

      expect(
        csv,
        contains('"\'=HYPERLINK(""https://evil.example"",""click"")"'),
      );
      expect(csv, contains("'+CMD|calc!A0"));
      expect(csv, contains("'@SUM(A1:A2)"));
      expect(csv, contains(',-42.5,'));
    });
  });
}
