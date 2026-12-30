import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProcess implements Process {
  @override
  Future<int> get exitCode async => 0;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
  @override
  int get pid => 12345;
  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();
  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
}

void main() {
  group('BodockExternalBrowserLauncher (W1: IE11 exclusion & modern browser priority)', () {
    const testUrl = 'https://login.bodock.753210.xyz/?target=win&port=1217&state=abc123';

    test('Windows candidate priority: Edge > Chrome > Firefox > Brave/Whale > default fallback', () {
      const edgePath = r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe';
      const chromePath = r'C:\Program Files\Google\Chrome\Application\chrome.exe';
      const firefoxPath = r'C:\Program Files\Mozilla Firefox\firefox.exe';
      final existing = <String>{edgePath, chromePath, firefoxPath};

      final cmds = BodockExternalBrowserLauncher.resolveWindowsLaunchCandidates(
        testUrl,
        fileExists: (p) => existing.contains(p),
        environment: const <String, String>{
          'ProgramFiles': r'C:\Program Files',
          'ProgramFiles(x86)': r'C:\Program Files (x86)',
        },
        defaultBrowserProgId: 'MSEdgeHTM',
      );

      expect(cmds.length, 4);
      expect(cmds[0].executable, edgePath);
      expect(cmds[0].arguments, <String>[testUrl]);
      expect(cmds[0].browserName, 'Microsoft Edge');
      expect(cmds[1].executable, chromePath);
      expect(cmds[1].browserName, 'Google Chrome');
      expect(cmds[2].executable, firefoxPath);
      expect(cmds[2].browserName, 'Mozilla Firefox');
      expect(cmds[3].executable, 'rundll32.exe');
      expect(cmds[3].isDefaultHandlerFallback, isTrue);
    });

    test('Chrome is selected when Edge is absent on Windows', () {
      const chromeLocal =
          r'C:\Users\teacher\AppData\Local\Google\Chrome\Application\chrome.exe';
      final cmds = BodockExternalBrowserLauncher.resolveWindowsLaunchCandidates(
        testUrl,
        fileExists: (p) => p == chromeLocal,
        environment: const <String, String>{
          'ProgramFiles': r'C:\Program Files',
          'ProgramFiles(x86)': r'C:\Program Files (x86)',
          'LOCALAPPDATA': r'C:\Users\teacher\AppData\Local',
        },
      );

      expect(cmds.first.executable, chromeLocal);
      expect(cmds.first.browserName, 'Google Chrome');
    });

    test('IE11 (iexplore.exe) is strictly excluded from App Paths and default handler fallback', () {
      final cmds = BodockExternalBrowserLauncher.resolveWindowsLaunchCandidates(
        testUrl,
        fileExists: (_) => true,
        appPathsRegistryMatches: const <String>[
          r'C:\Program Files\Internet Explorer\iexplore.exe',
          r'C:\Program Files (x86)\Internet Explorer\iexplore.exe',
        ],
        defaultBrowserProgId: 'IE.HTTPS',
      );

      expect(
        cmds.any((c) => BodockExternalBrowserLauncher.isLegacyIeExecutable(c.executable)),
        isFalse,
      );
      expect(
        cmds.any((c) => c.executable.toLowerCase() == 'rundll32.exe'),
        isFalse,
      );
    });

    test('launchUrl returns clear error and never launches IE11 when no modern browser exists and default is IE.HTTP', () async {
      final invoked = <String>[];
      final res = await BodockExternalBrowserLauncher.launchUrl(
        testUrl,
        isWindowsOverride: true,
        isAndroidOverride: false,
        isMacOSOverride: false,
        isLinuxOverride: false,
        fileExistsOverride: (_) => false,
        appPathsRegistryOverride: const <String>[
          r'C:\Program Files\Internet Explorer\iexplore.exe',
        ],
        defaultBrowserProgIdOverride: 'IE.HTTP',
        processStarterOverride: (exe, args, {runInShell = false, mode = ProcessStartMode.detached}) async {
          invoked.add(exe);
          return _FakeProcess();
        },
      );

      expect(res.launched, isFalse);
      expect(res.blockedLegacyIe, isTrue);
      expect(res.errorMessage, contains('Edge 또는 Chrome'));
      expect(res.errorMessage, contains('Internet Explorer 11'));
      expect(invoked, isEmpty);
    });

    test('launchUrl returns clear error when all candidates fail to start', () async {
      final res = await BodockExternalBrowserLauncher.launchUrl(
        testUrl,
        isWindowsOverride: true,
        isAndroidOverride: false,
        isMacOSOverride: false,
        isLinuxOverride: false,
        fileExistsOverride: (p) => p.endsWith('msedge.exe'),
        appPathsRegistryOverride: const <String>[],
        allowWindowsDefaultFallback: false,
        processStarterOverride: (exe, args, {runInShell = false, mode = ProcessStartMode.detached}) async {
          throw const ProcessException('msedge.exe', <String>[], 'access denied', 5);
        },
      );

      expect(res.launched, isFalse);
      expect(res.errorMessage, kBodockExternalBrowserUnavailableMessage);
    });

    test('launchUrl preserves Linux/macOS/Android behavior', () async {
      final calls = <(String, List<String>)>[];
      Future<Process> fakeStart(
        String exe,
        List<String> args, {
        bool runInShell = false,
        ProcessStartMode mode = ProcessStartMode.detached,
      }) async {
        calls.add((exe, args));
        return _FakeProcess();
      }

      final linuxRes = await BodockExternalBrowserLauncher.launchUrl(
        testUrl,
        isWindowsOverride: false,
        isAndroidOverride: false,
        isMacOSOverride: false,
        isLinuxOverride: true,
        processStarterOverride: fakeStart,
      );
      final macRes = await BodockExternalBrowserLauncher.launchUrl(
        testUrl,
        isWindowsOverride: false,
        isAndroidOverride: false,
        isMacOSOverride: true,
        isLinuxOverride: false,
        processStarterOverride: fakeStart,
      );
      final androidRes = await BodockExternalBrowserLauncher.launchUrl(
        testUrl,
        isWindowsOverride: false,
        isAndroidOverride: true,
        isMacOSOverride: false,
        isLinuxOverride: false,
        processStarterOverride: fakeStart,
      );

      expect(linuxRes.launched, isTrue);
      expect(macRes.launched, isTrue);
      expect(androidRes.launched, isTrue);
      expect(calls[0].$1, 'xdg-open');
      expect(calls[1].$1, 'open');
      expect(calls[2].$1, 'am');
    });

    test('parseRegQueryValue extracts Windows App Paths REG_SZ value cleanly', () {
      const sample = '''
HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths\\msedge.exe
    (Default)    REG_SZ    C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe
''';
      expect(
        BodockExternalBrowserLauncher.parseRegQueryValue(sample),
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
      );
    });
  });
}
