import 'dart:io';

/// BDK-R48-S5: absolute, platform-appropriate example paths for the local
/// `.web.BDM` install field. The previous sample `./my-module.web.BDM` was a
/// relative path that resolved against the filesystem root and failed with
/// `FileSystemException: '/my-module.web.BDM'`.
String bodockSampleLocalBdmPath() {
  final env = Platform.environment;
  final sep = Platform.pathSeparator;
  if (Platform.isAndroid) {
    return '/storage/emulated/0/Download/my-module.web.BDM';
  }
  if (Platform.isWindows) {
    final profile = env['USERPROFILE']?.trim() ?? '';
    final base = profile.isNotEmpty
        ? '$profile${sep}Downloads'
        : 'C:\\Users\\Public\\Downloads';
    return '$base${sep}my-module.web.BDM';
  }
  final home = env['HOME']?.trim() ?? '';
  if (home.isNotEmpty) {
    return '$home${sep}Downloads${sep}my-module.web.BDM';
  }
  if (Platform.isMacOS) {
    return '/Users/Shared/my-module.web.BDM';
  }
  return bodockSampleLocalBdmTempPath();
}

/// Absolute path in the OS temporary directory (always writable, no relative
/// segments).
String bodockSampleLocalBdmTempPath() {
  final sep = Platform.pathSeparator;
  return '${Directory.systemTemp.path}${sep}my-module.web.BDM';
}
