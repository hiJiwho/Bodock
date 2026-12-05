import 'platform_io_bridge_stub.dart'
    if (dart.library.io) 'platform_io_bridge_io.dart'
    if (dart.library.js_interop) 'platform_io_bridge_web.dart' as impl;
import 'platform_io_types.dart';

export 'platform_io_types.dart';

/// Returns the platform-appropriate [PlatformIoBridge] implementation.
PlatformIoBridge createPlatformIoBridge() => impl.createBridge();
