import 'dart:io';

Future<bool> registerWindowsUrlProtocols({
  required Set<String> schemes,
  String? executablePath,
  Future<ProcessResult> Function(String executable, List<String> arguments)?
      commandRunner,
  bool? isWindowsOverride,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (!(isWindowsOverride ?? Platform.isWindows)) return false;
  final exe = (executablePath ?? Platform.resolvedExecutable)
      .trim()
      .replaceAll(RegExp(r'[\x00-\x1F\x7F"]'), '');
  if (exe.isEmpty) return false;

  final validSchemeRe = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]{0,63}$');
  final runner = commandRunner ?? Process.run;
  var allOk = true;
  for (final scheme in schemes) {
    if (!validSchemeRe.hasMatch(scheme)) {
      allOk = false;
      continue;
    }
    final baseKey = r'HKCU\Software\Classes\' + scheme;
    final cmdKey = baseKey + r'\shell\open\command';
    try {
      final r1 = await runner('reg', [
        'add',
        baseKey,
        '/ve',
        '/d',
        'URL:Bo-dock Protocol ($scheme)',
        '/f',
      ]).timeout(timeout);
      final r2 = await runner('reg', [
        'add',
        baseKey,
        '/v',
        'URL Protocol',
        '/d',
        '',
        '/f',
      ]).timeout(timeout);
      final r3 = await runner('reg', [
        'add',
        cmdKey,
        '/ve',
        '/d',
        '"$exe" "%1"',
        '/f',
      ]).timeout(timeout);
      if (r1.exitCode != 0 || r2.exitCode != 0 || r3.exitCode != 0) {
        allOk = false;
      }
    } catch (_) {
      allOk = false;
    }
  }
  return allOk;
}
