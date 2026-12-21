import 'dart:io';

Future<bool> registerWindowsUrlProtocols({
  required Set<String> schemes,
  String? executablePath,
}) async {
  if (!Platform.isWindows) return false;
  final exe = (executablePath ?? Platform.resolvedExecutable)
      .trim()
      .replaceAll('"', '');
  if (exe.isEmpty) return false;

  var allOk = true;
  for (final scheme in schemes) {
    final baseKey = r'HKCU\Software\Classes\' + scheme;
    final cmdKey = baseKey + r'\shell\open\command';
    try {
      final r1 = await Process.run('reg', [
        'add',
        baseKey,
        '/ve',
        '/d',
        'URL:Bo-dock Protocol ($scheme)',
        '/f',
      ]);
      final r2 = await Process.run('reg', [
        'add',
        baseKey,
        '/v',
        'URL Protocol',
        '/d',
        '',
        '/f',
      ]);
      final r3 = await Process.run('reg', [
        'add',
        cmdKey,
        '/ve',
        '/d',
        '"$exe" "%1"',
        '/f',
      ]);
      if (r1.exitCode != 0 || r2.exitCode != 0 || r3.exitCode != 0) {
        allOk = false;
      }
    } catch (_) {
      allOk = false;
    }
  }
  return allOk;
}
