import 'dart:io';

import 'package:flutter/foundation.dart';

import 'bodock_url_policy.dart';

/// User-facing error when no modern external browser could be launched.
const String kBodockExternalBrowserUnavailableMessage =
    '외부 브라우저를 실행할 수 없습니다. Edge 또는 Chrome을 설치/기본 브라우저로 설정해 주세요.';

/// User-facing error when the system default handler is legacy IE11 and no
/// modern browser binary was found.
const String kBodockLegacyIeBlockedMessage =
    '외부 브라우저를 실행할 수 없습니다. Edge 또는 Chrome을 설치/기본 브라우저로 설정해 주세요. '
    '(Internet Explorer 11에서는 로그인이 동작하지 않습니다.)';

/// User-facing browser requirement notice shown on login gates and portals.
const String kBodockBrowserRequirementNotice =
    'Chrome 또는 Edge에서 열립니다. Internet Explorer 11에서는 로그인이 동작하지 않습니다.';

/// A resolved executable + arguments pair for launching an external URL.
@immutable
class BodockBrowserLaunchCommand {
  const BodockBrowserLaunchCommand({
    required this.executable,
    required this.arguments,
    required this.browserName,
    this.isDefaultHandlerFallback = false,
  });

  final String executable;
  final List<String> arguments;
  final String browserName;
  final bool isDefaultHandlerFallback;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! BodockBrowserLaunchCommand) return false;
    if (executable != other.executable ||
        browserName != other.browserName ||
        isDefaultHandlerFallback != other.isDefaultHandlerFallback ||
        arguments.length != other.arguments.length) {
      return false;
    }
    for (var i = 0; i < arguments.length; i++) {
      if (arguments[i] != other.arguments[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        executable,
        browserName,
        isDefaultHandlerFallback,
        Object.hashAll(arguments),
      );

  @override
  String toString() =>
      'BodockBrowserLaunchCommand($browserName: $executable $arguments)';
}

/// Outcome of attempting to open a URL in an external browser.
@immutable
class BodockBrowserLaunchResult {
  const BodockBrowserLaunchResult({
    required this.launched,
    this.browserName,
    this.errorMessage,
    this.blockedLegacyIe = false,
  });

  final bool launched;
  final String? browserName;
  final String? errorMessage;
  final bool blockedLegacyIe;
}

typedef BodockBrowserProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  bool runInShell,
  ProcessStartMode mode,
});

/// Pure, testable external browser launcher that prioritizes modern browsers
/// (Edge -> Chrome -> Firefox -> Brave/Whale) on Windows and strictly refuses
/// to launch Internet Explorer 11 (`iexplore.exe`).
class BodockExternalBrowserLauncher {
  BodockExternalBrowserLauncher._();

  static const List<String> _windowsAppPathKeys = <String>[
    r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
    r'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
    r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe',
    r'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe',
    r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\firefox.exe',
    r'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\firefox.exe',
    r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\brave.exe',
    r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\whale.exe',
  ];

  static const List<String> _windowsDefaultHttpProgIdKeys = <String>[
    r'HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice',
    r'HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice',
  ];

  /// Returns `true` if [executableOrPath] points to Internet Explorer.
  static bool isLegacyIeExecutable(String executableOrPath) {
    final normalized = executableOrPath.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final basename = normalized.split(RegExp(r'[\\/]')).last;
    return basename == 'iexplore.exe' ||
        basename == 'iexplore' ||
        normalized.contains(r'\internet explorer\') ||
        normalized.contains('/internet explorer/') ||
        normalized.contains('ieframe.dll');
  }

  /// Returns `true` if a Windows URL association ProgId indicates IE11.
  static bool isLegacyIeProgId(String? progId) {
    final normalized = (progId ?? '').trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return normalized == 'ie.http' ||
        normalized == 'ie.https' ||
        normalized.startsWith('ie.assocfile') ||
        normalized.contains('iexplore') ||
        normalized.contains('internetexplorer');
  }

  /// Infers a readable browser name from an executable path.
  static String browserNameForExecutable(String executable) {
    final lower = executable.trim().toLowerCase();
    if (lower.contains('msedge')) return 'Microsoft Edge';
    if (lower.contains('chrome')) return 'Google Chrome';
    if (lower.contains('firefox')) return 'Mozilla Firefox';
    if (lower.contains('brave')) return 'Brave';
    if (lower.contains('whale')) return 'Naver Whale';
    if (lower.contains('rundll32')) return 'System Default Handler';
    return executable;
  }

  /// Builds the ordered list of Windows modern-browser binary paths to probe.
  /// Priority: Edge -> Chrome -> Firefox -> Brave -> Whale.
  /// Any legacy IE11 path is always excluded.
  static List<String> buildWindowsBrowserCandidatePaths({
    Map<String, String>? environment,
    Iterable<String> appPathsRegistryMatches = const <String>[],
  }) {
    final env = environment ?? const <String, String>{};
    final programFiles = _cleanEnvPath(env['ProgramFiles']) ?? r'C:\Program Files';
    final programFilesX86 =
        _cleanEnvPath(env['ProgramFiles(x86)']) ?? r'C:\Program Files (x86)';
    final localAppData = _cleanEnvPath(env['LOCALAPPDATA']);

    final edgeReg = <String>[];
    final chromeReg = <String>[];
    final otherReg = <String>[];
    for (final raw in appPathsRegistryMatches) {
      final cleaned = _stripQuotes(raw);
      if (cleaned.isEmpty || isLegacyIeExecutable(cleaned)) continue;
      final lower = cleaned.toLowerCase();
      if (lower.contains('msedge')) {
        edgeReg.add(cleaned);
      } else if (lower.contains('chrome')) {
        chromeReg.add(cleaned);
      } else {
        otherReg.add(cleaned);
      }
    }

    final rawCandidates = <String>[
      // 1. Microsoft Edge
      ...edgeReg,
      '$programFilesX86\\Microsoft\\Edge\\Application\\msedge.exe',
      '$programFiles\\Microsoft\\Edge\\Application\\msedge.exe',
      if (localAppData != null)
        '$localAppData\\Microsoft\\Edge\\Application\\msedge.exe',
      r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
      r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',

      // 2. Google Chrome
      ...chromeReg,
      '$programFiles\\Google\\Chrome\\Application\\chrome.exe',
      '$programFilesX86\\Google\\Chrome\\Application\\chrome.exe',
      if (localAppData != null)
        '$localAppData\\Google\\Chrome\\Application\\chrome.exe',
      r'C:\Program Files\Google\Chrome\Application\chrome.exe',
      r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',

      // 3. Other modern browsers (Firefox, Brave, Whale)
      ...otherReg,
      '$programFiles\\Mozilla Firefox\\firefox.exe',
      '$programFilesX86\\Mozilla Firefox\\firefox.exe',
      if (localAppData != null) '$localAppData\\Mozilla Firefox\\firefox.exe',
      '$programFiles\\BraveSoftware\\Brave-Browser\\Application\\brave.exe',
      if (localAppData != null)
        '$localAppData\\BraveSoftware\\Brave-Browser\\Application\\brave.exe',
      '$programFiles\\Naver\\Naver Whale\\Application\\whale.exe',
      '$programFilesX86\\Naver\\Naver Whale\\Application\\whale.exe',
      if (localAppData != null)
        '$localAppData\\Naver\\Naver Whale\\Application\\whale.exe',
    ];

    final seen = <String>{};
    final result = <String>[];
    for (final path in rawCandidates) {
      final cleaned = _stripQuotes(path);
      if (cleaned.isEmpty || isLegacyIeExecutable(cleaned)) continue;
      final key = cleaned.toLowerCase();
      if (seen.add(key)) {
        result.add(cleaned);
      }
    }
    return result;
  }

  /// Resolves the ordered list of Windows launch commands for [url].
  ///
  /// Only existing modern browser binaries (per [fileExists]) are included first.
  /// `rundll32.exe url.dll,FileProtocolHandler` is appended ONLY as a last
  /// resort when [allowDefaultHandlerFallback] is `true` and
  /// [defaultBrowserProgId] is NOT Internet Explorer 11.
  static List<BodockBrowserLaunchCommand> resolveWindowsLaunchCandidates(
    String url, {
    required bool Function(String path) fileExists,
    Map<String, String>? environment,
    Iterable<String> appPathsRegistryMatches = const <String>[],
    String? defaultBrowserProgId,
    bool allowDefaultHandlerFallback = true,
  }) {
    final commands = <BodockBrowserLaunchCommand>[];
    final paths = buildWindowsBrowserCandidatePaths(
      environment: environment,
      appPathsRegistryMatches: appPathsRegistryMatches,
    );
    for (final path in paths) {
      if (isLegacyIeExecutable(path)) continue;
      var exists = false;
      try {
        exists = fileExists(path);
      } catch (_) {
        exists = false;
      }
      if (!exists) continue;
      commands.add(
        BodockBrowserLaunchCommand(
          executable: path,
          arguments: <String>[url],
          browserName: browserNameForExecutable(path),
        ),
      );
    }

    if (allowDefaultHandlerFallback && !isLegacyIeProgId(defaultBrowserProgId)) {
      commands.add(
        BodockBrowserLaunchCommand(
          executable: 'rundll32.exe',
          arguments: <String>['url.dll,FileProtocolHandler', url],
          browserName: 'System Default Handler',
          isDefaultHandlerFallback: true,
        ),
      );
    }
    return commands;
  }

  /// Parses the default value line from Windows `reg query <key> /ve` output.
  @visibleForTesting
  static String? parseRegQueryValue(String stdoutText) {
    for (final rawLine in stdoutText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final match = RegExp(
        r'REG_(?:SZ|EXPAND_SZ)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (match != null) {
        final value = _stripQuotes(match.group(1) ?? '');
        if (value.isNotEmpty) return value;
      }
    }
    return null;
  }

  /// Launches [url] in an external modern browser.
  static Future<BodockBrowserLaunchResult> launchUrl(
    String url, {
    bool? isWindowsOverride,
    bool? isAndroidOverride,
    bool? isMacOSOverride,
    bool? isLinuxOverride,
    bool Function(String path)? fileExistsOverride,
    Map<String, String>? environmentOverride,
    Iterable<String>? appPathsRegistryOverride,
    String? defaultBrowserProgIdOverride,
    bool allowWindowsDefaultFallback = true,
    BodockBrowserProcessStarter? processStarterOverride,
  }) async {
    if (kIsWeb) {
      return const BodockBrowserLaunchResult(
        launched: false,
        errorMessage: kBodockExternalBrowserUnavailableMessage,
      );
    }
    final sanitized = BodockUrlPolicy.sanitizeExternalUrl(url);
    if (sanitized == null) {
      return const BodockBrowserLaunchResult(
        launched: false,
        errorMessage: '허용되지 않은 URL 형식입니다.',
      );
    }

    final isWindows = isWindowsOverride ?? Platform.isWindows;
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final isMacOS = isMacOSOverride ?? Platform.isMacOS;
    final isLinux = isLinuxOverride ?? Platform.isLinux;
    final starter = processStarterOverride ?? _defaultProcessStarter;

    try {
      if (isWindows) {
        final env = environmentOverride ?? Platform.environment;
        final regPaths = appPathsRegistryOverride ??
            await _queryWindowsAppPaths();
        final defaultProgId = defaultBrowserProgIdOverride ??
            await _queryWindowsDefaultHttpProgId();
        final ieDefault = isLegacyIeProgId(defaultProgId);
        final candidates = resolveWindowsLaunchCandidates(
          sanitized,
          fileExists: fileExistsOverride ?? ((p) => File(p).existsSync()),
          environment: env,
          appPathsRegistryMatches: regPaths,
          defaultBrowserProgId: defaultProgId,
          allowDefaultHandlerFallback: allowWindowsDefaultFallback,
        );

        for (final candidate in candidates) {
          if (isLegacyIeExecutable(candidate.executable)) continue;
          try {
            await starter(
              candidate.executable,
              candidate.arguments,
              runInShell: false,
              mode: ProcessStartMode.detached,
            );
            return BodockBrowserLaunchResult(
              launched: true,
              browserName: candidate.browserName,
            );
          } catch (err) {
            debugPrint(
              '[BodockExternalBrowserLauncher] candidate failed '
              '(${candidate.browserName}): $err',
            );
          }
        }
        return BodockBrowserLaunchResult(
          launched: false,
          blockedLegacyIe: ieDefault,
          errorMessage: ieDefault
              ? kBodockLegacyIeBlockedMessage
              : kBodockExternalBrowserUnavailableMessage,
        );
      }

      if (isAndroid) {
        await starter(
          'am',
          <String>['start', '-a', 'android.intent.action.VIEW', '-d', sanitized],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return const BodockBrowserLaunchResult(
          launched: true,
          browserName: 'Android Browser',
        );
      }
      if (isMacOS) {
        await starter(
          'open',
          <String>[sanitized],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return const BodockBrowserLaunchResult(
          launched: true,
          browserName: 'macOS Default Browser',
        );
      }
      if (isLinux) {
        await starter(
          'xdg-open',
          <String>[sanitized],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return const BodockBrowserLaunchResult(
          launched: true,
          browserName: 'Linux Default Browser',
        );
      }
    } catch (err) {
      debugPrint('[BodockExternalBrowserLauncher] launch failed: $err');
    }

    return const BodockBrowserLaunchResult(
      launched: false,
      errorMessage: kBodockExternalBrowserUnavailableMessage,
    );
  }

  static Future<Process> _defaultProcessStarter(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.detached,
  }) {
    return Process.start(
      executable,
      arguments,
      runInShell: runInShell,
      mode: mode,
    );
  }

  static Future<List<String>> _queryWindowsAppPaths() async {
    if (!Platform.isWindows) return const <String>[];
    final matches = <String>[];
    for (final key in _windowsAppPathKeys) {
      try {
        final res = await Process.run(
          'reg',
          <String>['query', key, '/ve'],
          runInShell: false,
        ).timeout(const Duration(seconds: 2));
        if (res.exitCode == 0) {
          final parsed = parseRegQueryValue(res.stdout?.toString() ?? '');
          if (parsed != null && !isLegacyIeExecutable(parsed)) {
            matches.add(parsed);
          }
        }
      } catch (_) {
        // Best-effort registry probe.
      }
    }
    return matches;
  }

  static Future<String?> _queryWindowsDefaultHttpProgId() async {
    if (!Platform.isWindows) return null;
    for (final key in _windowsDefaultHttpProgIdKeys) {
      try {
        final res = await Process.run(
          'reg',
          <String>['query', key, '/v', 'ProgId'],
          runInShell: false,
        ).timeout(const Duration(seconds: 2));
        if (res.exitCode == 0) {
          final parsed = parseRegQueryValue(res.stdout?.toString() ?? '');
          if (parsed != null && parsed.isNotEmpty) {
            return parsed;
          }
        }
      } catch (_) {
        // Best-effort registry probe.
      }
    }
    return null;
  }

  static String? _cleanEnvPath(String? raw) {
    final trimmed = (raw ?? '').trim().replaceAll(RegExp(r'[\\/]+$'), '');
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _stripQuotes(String raw) {
    var s = raw.trim();
    if (s.length >= 2 &&
        ((s.startsWith('"') && s.endsWith('"')) ||
            (s.startsWith("'") && s.endsWith("'")))) {
      s = s.substring(1, s.length - 1).trim();
    }
    return s;
  }
}
