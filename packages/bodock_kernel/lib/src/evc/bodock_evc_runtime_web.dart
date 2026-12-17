import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_eval/dart_eval_bridge.dart';
import 'package:dart_eval/stdlib/core.dart';
import 'package:flutter/material.dart';

import 'bodock_ab_slot_store.dart';
import 'bodock_bdm_spec.dart';
import 'bodock_native_pen_engine.dart';
import 'bodock_native_webview.dart';
import 'bodock_root_bridge.dart';

/// Result of executing a `.BDM` / `.evc` module entry point on Web.
class BodockEvcExecResult {
  final bool ok;
  final dynamic value;
  final bool rolledBack;
  final String? error;

  const BodockEvcExecResult({
    required this.ok,
    this.value,
    this.rolledBack = false,
    this.error,
  });
}

/// Lightweight `$Value` wrapper for Flutter [Widget] instances on Web so
/// `dart_eval` can execute `.BDM` bytecode without importing `flutter_eval`
/// (whose `sky_engine/ui/painting.dart` references native-only `dart:ui` symbols
/// unavailable in `dart2js`).
class _$WebWidget implements $Value {
  _$WebWidget(this.$value);

  @override
  final Widget $value;

  @override
  Widget get $reified => $value;

  @override
  int $getRuntimeType(Runtime runtime) => runtime.lookupType(
        const BridgeTypeSpec(
          'package:flutter/src/widgets/framework.dart',
          'Widget',
        ),
      );

}

class _$WebTextStyle implements $Value {
  _$WebTextStyle(this.$value);

  @override
  final TextStyle $value;

  @override
  TextStyle get $reified => $value;

  @override
  int $getRuntimeType(Runtime runtime) => runtime.lookupType(
        const BridgeTypeSpec(
          'package:flutter/src/painting/text_style.dart',
          'TextStyle',
        ),
      );

}

class _$WebColor implements $Value {
  _$WebColor(this.$value);

  @override
  final Color $value;

  @override
  Color get $reified => $value;

  @override
  int $getRuntimeType(Runtime runtime) => runtime.lookupType(
        const BridgeTypeSpec('dart:ui', 'Color'),
      );

}

/// Web-safe `dart_eval` plugin registering core Flutter widget bindings
/// (`Container`, `Icon`, `Material`, `Text`, `TextStyle`, `Column`, `Row`,
/// `Center`, `Padding`, `SizedBox`, `Color`) without `flutter_eval`'s native-only
/// `dart:ui` references.
class _BodockWebFlutterBindingsPlugin implements EvalPlugin {
  const _BodockWebFlutterBindingsPlugin();

  @override
  String get identifier => 'package:flutter';

  @override
  void configureForCompile(BridgeDeclarationRegistry registry) {}

  @override
  void configureForRuntime(Runtime runtime) {
    runtime.registerBridgeFuncRegisters('dart:ui', 'Color.', (rt, r, s, c) {
      final args = _collectArgs(r, s, c);
      final v = args.isNotEmpty && args[0] is num
          ? (args[0] as num).toInt()
          : 0xFFFFFFFF;
      return _$WebColor(Color(v));
    });

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/painting/text_style.dart',
      'TextStyle.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        Color? color;
        double? fontSize;
        for (final v in args) {
          if (v is Color) {
            color ??= v;
          } else if (v is num) {
            fontSize ??= v.toDouble();
          }
        }
        return _$WebTextStyle(TextStyle(color: color, fontSize: fontSize));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/text.dart',
      'Text.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        final data = args.isNotEmpty ? (args[0]?.toString() ?? '') : '';
        TextStyle? style;
        for (final v in args.skip(1)) {
          if (v is TextStyle) {
            style = v;
            break;
          }
        }
        return _$WebWidget(Text(data, style: style));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/container.dart',
      'Container.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        Color? color;
        Widget? child;
        EdgeInsetsGeometry? padding;
        Decoration? decoration;
        for (final v in args) {
          if (v is Widget) {
            child = v;
          } else if (v is Color) {
            color = v;
          } else if (v is EdgeInsetsGeometry) {
            padding = v;
          } else if (v is Decoration) {
            decoration = v;
          }
        }
        return _$WebWidget(
          Container(
            padding: padding,
            color: decoration == null ? color : null,
            decoration: decoration,
            child: child,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/icon.dart',
      'Icon.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        IconData icon = Icons.widgets;
        double? size;
        Color? color;
        for (final v in args) {
          if (v is IconData) {
            icon = v;
          } else if (v is num) {
            size = v.toDouble();
          } else if (v is Color) {
            color = v;
          }
        }
        return _$WebWidget(Icon(icon, size: size, color: color));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/material/material.dart',
      'Material.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        Color? color;
        Widget? child;
        double elevation = 0.0;
        for (final v in args) {
          if (v is Widget) {
            child = v;
          } else if (v is Color) {
            color = v;
          } else if (v is num) {
            elevation = v.toDouble();
          }
        }
        return _$WebWidget(
          Material(color: color, elevation: elevation, child: child),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/basic.dart',
      'Center.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        Widget? child;
        for (final v in args) {
          if (v is Widget) {
            child = v;
            break;
          }
        }
        return _$WebWidget(Center(child: child));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/basic.dart',
      'SizedBox.',
      (rt, r, s, c) {
        final args = _collectArgs(r, s, c);
        Widget? child;
        for (final v in args) {
          if (v is Widget) {
            child = v;
            break;
          }
        }
        return _$WebWidget(SizedBox(child: child));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/basic.dart',
      'Column.',
      (rt, r, s, c) {
        final children = _extractWidgets(_collectArgs(r, s, c));
        return _$WebWidget(Column(children: children));
      },
    );

    runtime.registerBridgeFuncRegisters(
      'package:flutter/src/widgets/basic.dart',
      'Row.',
      (rt, r, s, c) {
        final children = _extractWidgets(_collectArgs(r, s, c));
        return _$WebWidget(Row(children: children));
      },
    );
  }

  static List<Object?> _collectArgs(Object? r, Object? s, Object? c) {
    final out = <Object?>[];
    if (r != null) out.add(r is $Value ? r.$value : r);
    if (s != null) out.add(s is $Value ? s.$value : s);
    if (c is List) {
      for (final item in c) {
        out.add(item is $Value ? item.$value : item);
      }
    }
    return out;
  }

  static List<Widget> _extractWidgets(List<Object?> args) {
    for (final v in args) {
      if (v is List) {
        return v
            .map((e) => e is $Value ? e.$value : e)
            .whereType<Widget>()
            .toList();
      }
    }
    return const [];
  }
}

/// Web `dart_eval` plugin exposing `package:bodock_root/bridge.dart` syscalls
/// and widget helpers (`bodockContainer`, `bodockIcon`, `bodockMaterial`,
/// `bodockStyledText`, `bodockEmbedModule`, `bodockNativePenCanvas`).
class BodockEvalPlugin implements EvalPlugin {
  static const String libraryUri = 'package:bodock_root/bridge.dart';

  static const BridgeTypeSpec _widgetTypeSpec = BridgeTypeSpec(
    'package:flutter/src/widgets/framework.dart',
    'Widget',
  );

  final BodockRootBridge? bridge;
  final BodockEvcRuntime? evcRuntime;
  final String callerModuleId;
  final BodockTier callerTier;

  const BodockEvalPlugin({
    required this.bridge,
    required this.evcRuntime,
    required this.callerModuleId,
    required this.callerTier,
  });

  const BodockEvalPlugin.compileOnly()
      : bridge = null,
        evcRuntime = null,
        callerModuleId = 'compiler',
        callerTier = BodockTier.first;

  @override
  String get identifier => 'package:bodock_root';

  @override
  void configureForCompile(BridgeDeclarationRegistry registry) {
    final stringType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.string));
    final intType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.int));
    final boolType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.bool));
    final doubleType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.double));
    final futureStringType = BridgeTypeAnnotation(
      BridgeTypeRef(CoreTypes.future, [stringType]),
    );
    final widgetType = BridgeTypeAnnotation(BridgeTypeRef(_widgetTypeSpec));

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockCall',
        BridgeFunctionDef(
          returns: futureStringType,
          params: [
            BridgeParameter('action', stringType, false),
            BridgeParameter('payloadJson', stringType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockCallSync',
        BridgeFunctionDef(
          returns: stringType,
          params: [
            BridgeParameter('action', stringType, false),
            BridgeParameter('payloadJson', stringType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockModuleId',
        BridgeFunctionDef(returns: stringType, params: const []),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockModuleTier',
        BridgeFunctionDef(returns: stringType, params: const []),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockNativePenCanvas',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('controllerId', stringType, false),
            BridgeParameter('backgroundColorValue', intType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockNativeWebView',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('controllerId', stringType, false),
            BridgeParameter('initialUrl', stringType, false),
            BridgeParameter('initialHtml', stringType, false),
            BridgeParameter('jsChannelName', stringType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockEmbedModule',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('targetModuleId', stringType, false),
            BridgeParameter('widgetMode', boolType, false),
            BridgeParameter('paramsJson', stringType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockContainer',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('padding', doubleType, false),
            BridgeParameter('borderRadius', doubleType, false),
            BridgeParameter('child', widgetType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockIcon',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('codePoint', intType, false),
            BridgeParameter('size', doubleType, false),
            BridgeParameter('colorValue', intType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockMaterial',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('elevation', doubleType, false),
            BridgeParameter('borderRadius', doubleType, false),
            BridgeParameter('child', widgetType, false),
          ],
        ),
      ),
    );
    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockStyledText',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('text', stringType, false),
            BridgeParameter('fontSize', doubleType, false),
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('bold', boolType, false),
          ],
        ),
      ),
    );
  }

  @override
  void configureForRuntime(Runtime runtime) {
    final b = bridge;
    final evc = evcRuntime;
    if (b == null || evc == null) return;

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockCall',
      (rt, r, s, c) {
        final action = _readString(r, s, c, 0);
        final payload = _readString(r, s, c, 1, fallback: '{}');
        final future = evc._dispatchBridgeAsync(
          action: action,
          payloadJson: payload,
          callerTier: callerTier,
          callerModuleId: callerModuleId,
        );
        return $Future.wrap(future.then((res) => $String(res)));
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockCallSync',
      (rt, r, s, c) {
        final action = _readString(r, s, c, 0);
        final payload = _readString(r, s, c, 1, fallback: '{}');
        final res = evc._dispatchBridgeSync(
          action: action,
          payloadJson: payload,
          callerTier: callerTier,
          callerModuleId: callerModuleId,
        );
        return $String(res);
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockModuleId',
      (rt, r, s, c) => $String(callerModuleId),
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockModuleTier',
      (rt, r, s, c) => $String(callerTier.name),
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockNativePenCanvas',
      (rt, r, s, c) {
        final controllerId = _readString(r, s, c, 0, fallback: 'default');
        final bgValue = _readInt(r, s, c, 1, fallback: 0x00000000);
        final ctrl = evc.penController(controllerId);
        return _$WebWidget(
          BodockNativePenEngine(
            controller: ctrl,
            backgroundColor: Color(bgValue),
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockNativeWebView',
      (rt, r, s, c) {
        BodockPermissionGuard.enforce(
          callerTier: callerTier,
          callerModuleId: callerModuleId,
          capability: 'webview',
        );
        final controllerId = _readString(r, s, c, 0, fallback: 'default');
        final initialUrl = _readString(r, s, c, 1);
        final initialHtml = _readString(r, s, c, 2);
        final jsChannel = _readString(r, s, c, 3, fallback: 'BodockBridge');
        final ctrl = evc.webViewController(controllerId);
        return _$WebWidget(
          BodockNativeWebView(
            controller: ctrl,
            initialUrl: initialUrl.isEmpty ? null : initialUrl,
            initialHtml: initialHtml.isEmpty ? null : initialHtml,
            jsChannelName: jsChannel,
            onJsMessage: (msg) {
              b.emitEvent('root.webviewMessage.$controllerId', msg);
            },
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockEmbedModule',
      (rt, r, s, c) {
        final targetModuleId = _readString(r, s, c, 0);
        final widgetMode = _readBool(r, s, c, 1, fallback: false);
        final paramsJson = _readString(r, s, c, 2, fallback: '{}');
        BodockPermissionGuard.enforce(
          callerTier: callerTier,
          callerModuleId: callerModuleId,
          capability: BodockPermissionGuard.capabilityForChannel(targetModuleId),
        );
        return _$WebWidget(
          _BodockWebEmbeddedModuleHost(
            runtime: evc,
            targetModuleId: targetModuleId,
            widgetMode: widgetMode,
            paramsJson: paramsJson,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockContainer',
      (rt, r, s, c) {
        final colorValue = _readInt(r, s, c, 0, fallback: 0x00000000);
        final padding = _readDouble(r, s, c, 1, fallback: 0.0);
        final borderRadius = _readDouble(r, s, c, 2, fallback: 0.0);
        final child = _readWidget(r, s, c, 3);
        return _$WebWidget(
          Container(
            padding: padding > 0 ? EdgeInsets.all(padding) : null,
            decoration: BoxDecoration(
              color: Color(colorValue),
              borderRadius: borderRadius > 0
                  ? BorderRadius.circular(borderRadius)
                  : null,
            ),
            child: child,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockIcon',
      (rt, r, s, c) {
        final codePoint = _readInt(r, s, c, 0, fallback: 0xe88a);
        final size = _readDouble(r, s, c, 1, fallback: 24.0);
        final colorValue = _readInt(r, s, c, 2, fallback: 0xFFFFFFFF);
        return _$WebWidget(
          Icon(
            _resolveConstIconData(codePoint),
            size: size,
            color: Color(colorValue),
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockMaterial',
      (rt, r, s, c) {
        final colorValue = _readInt(r, s, c, 0, fallback: 0xFF141824);
        final elevation = _readDouble(r, s, c, 1, fallback: 0.0);
        final borderRadius = _readDouble(r, s, c, 2, fallback: 0.0);
        final child = _readWidget(r, s, c, 3);
        return _$WebWidget(
          Material(
            color: Color(colorValue),
            elevation: elevation,
            borderRadius: borderRadius > 0
                ? BorderRadius.circular(borderRadius)
                : null,
            child: child,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockStyledText',
      (rt, r, s, c) {
        final text = _readString(r, s, c, 0);
        final fontSize = _readDouble(r, s, c, 1, fallback: 14.0);
        final colorValue = _readInt(r, s, c, 2, fallback: 0xFFFFFFFF);
        final bold = _readBool(r, s, c, 3);
        return _$WebWidget(
          Text(
            text,
            style: TextStyle(
              fontSize: fontSize,
              color: Color(colorValue),
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        );
      },
    );
  }

  static Object? _argAt(Object? r, Object? s, Object? c, int index) {
    Object? raw;
    if (index == 0) {
      raw = r;
    } else if (index == 1) {
      raw = s;
    } else if (c is List && (index - 2) < c.length) {
      raw = c[index - 2];
    }
    return raw is $Value ? raw.$value : raw;
  }

  static String _readString(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    String fallback = '',
  }) {
    final val = _argAt(r, s, c, index);
    if (val is String) return val;
    if (val != null) return val.toString();
    return fallback;
  }

  static int _readInt(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    int fallback = 0,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is int) return val;
    if (val is num) return val.toInt();
    return fallback;
  }

  static double _readDouble(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    double fallback = 0.0,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is num) return val.toDouble();
    return fallback;
  }

  static bool _readBool(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    bool fallback = false,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is bool) return val;
    return fallback;
  }

  static Widget _readWidget(
    Object? r,
    Object? s,
    Object? c,
    int index,
  ) {
    final val = _argAt(r, s, c, index);
    if (val is Widget) return val;
    return const SizedBox.shrink();
  }

  static const Map<int, IconData> _constIcons = <int, IconData>{
    0xe88a: Icons.home,
    0xe1b1: Icons.widgets,
    0xe8b5: Icons.schedule,
    0xe878: Icons.event,
    0xe56c: Icons.restaurant,
    0xe2c7: Icons.folder,
    0xe3c9: Icons.edit,
    0xe8b8: Icons.settings,
    0xe5d5: Icons.refresh,
    0xe5cd: Icons.close,
    0xe5ca: Icons.check,
    0xe000: Icons.error_outline,
    0xe88e: Icons.info_outline,
    0xe0be: Icons.mail_outline,
    0xe7f4: Icons.notifications,
    0xe80c: Icons.school,
    0xe145: Icons.add,
    0xe872: Icons.delete_outline,
    0xe2c4: Icons.download,
    0xe89e: Icons.open_in_new,
  };

  static IconData _resolveConstIconData(int codePoint) =>
      _constIcons[codePoint] ?? Icons.widgets;
}

class _BodockWebEmbeddedModuleHost extends StatefulWidget {
  const _BodockWebEmbeddedModuleHost({
    required this.runtime,
    required this.targetModuleId,
    required this.widgetMode,
    required this.paramsJson,
  });

  final BodockEvcRuntime runtime;
  final String targetModuleId;
  final bool widgetMode;
  final String paramsJson;

  @override
  State<_BodockWebEmbeddedModuleHost> createState() =>
      _BodockWebEmbeddedModuleHostState();
}

class _BodockWebEmbeddedModuleHostState
    extends State<_BodockWebEmbeddedModuleHost> {
  Widget? _child;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final resolvedId = widget.runtime.resolveInstalledModuleId(
      widget.targetModuleId,
    );
    if (resolvedId == null) return;
    final pkgName = resolvedId.replaceAll('-', '_');
    final libUri = 'package:$pkgName/main.dart';
    Map<String, Object?> args = const {};
    try {
      final decoded = jsonDecode(widget.paramsJson);
      if (decoded is Map) {
        args = decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}

    final built = widget.widgetMode
        ? await widget.runtime.buildModuleHomeWidget(
            moduleId: resolvedId,
            libraryUri: libUri,
            arguments: args,
          )
        : await widget.runtime.buildModuleWidget(
            moduleId: resolvedId,
            libraryUri: libUri,
            arguments: args,
          );
    if (mounted && built != null) {
      setState(() => _child = built);
    }
  }

  @override
  Widget build(BuildContext context) => _child ?? const SizedBox.shrink();
}

/// Real Web `dart_eval` runtime for `.BDM` packages backed by memory + IndexedDB
/// ([BodockAbSlotStore.web]), executing both module bodies (`buildRoot`) and
/// home-screen widgets (`buildWidget`).
class BodockEvcRuntime {
  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final String? masterKey;

  final Map<String, Runtime> _loadedRuntimes = {};
  final Map<String, BodockPenController> _penControllers = {};
  final Map<String, BodockNativeWebViewController> _webViewControllers = {};
  final Map<String, String> _lastErrors = {};

  BodockEvcRuntime({
    required this.abStore,
    required this.bridge,
    this.masterKey,
  });

  String? lastErrorFor(String moduleId) {
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      final err = _lastErrors[alias];
      if (err != null && err.isNotEmpty) return err;
    }
    return _lastErrors[moduleId];
  }

  String? resolveInstalledModuleId(String moduleId) {
    for (final candidate in BodockModuleIds.aliasesFor(moduleId)) {
      final rec = abStore.getRecord(candidate);
      if (rec != null && rec.enabled) return candidate;
    }
    return null;
  }

  BodockPenController penController(String controllerId) =>
      _penControllers.putIfAbsent(controllerId, BodockPenController.new);

  BodockNativeWebViewController webViewController(String controllerId) =>
      _webViewControllers.putIfAbsent(
        controllerId,
        BodockNativeWebViewController.new,
      );

  void unload(String moduleId) {
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      _loadedRuntimes.remove(alias);
      abStore.markIdle(alias);
    }
  }

  Future<Runtime?> loadModule(String moduleId) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final existing = _loadedRuntimes[resolvedId];
    if (existing != null) return existing;

    final rec = abStore.getRecord(resolvedId);
    if (rec == null || !rec.enabled) return null;
    final tier = BodockTier.fromString(rec.tier);

    try {
      final bytes = await abStore.readActiveBytecode(
        resolvedId,
        masterKey: masterKey,
      );
      if (bytes == null || bytes.isEmpty) return null;
      final rt = _instantiateRuntime(
        bytes,
        moduleId: resolvedId,
        tier: tier,
      );
      _loadedRuntimes[resolvedId] = rt;
      abStore.markInUse(resolvedId);
      return rt;
    } catch (e) {
      debugPrint('[BodockEvcRuntime:Web] Load failed for $resolvedId: $e');
      final rolled = await abStore.rollback(resolvedId);
      if (rolled) {
        final fallbackBytes = await abStore.readActiveBytecode(
          resolvedId,
          masterKey: masterKey,
        );
        if (fallbackBytes != null && fallbackBytes.isNotEmpty) {
          final rt = _instantiateRuntime(
            fallbackBytes,
            moduleId: resolvedId,
            tier: tier,
          );
          _loadedRuntimes[resolvedId] = rt;
          abStore.markInUse(resolvedId);
          return rt;
        }
      }
      rethrow;
    }
  }

  Future<BodockEvcExecResult> executeFunction({
    required String moduleId,
    required String libraryUri,
    required String functionName,
    Map<String, Object?> arguments = const {},
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    try {
      final rt = await loadModule(resolvedId);
      if (rt == null) {
        final err = 'Module "$resolvedId" is not installed or disabled.';
        _lastErrors[resolvedId] = err;
        return BodockEvcExecResult(ok: false, error: err);
      }
      final result = rt.executeLib(
        libraryUri,
        functionName,
        arguments: arguments,
      );
      final unwrapped = result is $Value ? result.$value : result;
      _lastErrors.remove(resolvedId);
      return BodockEvcExecResult(ok: true, value: unwrapped);
    } catch (e, st) {
      final errMsg = '$e';
      _lastErrors[resolvedId] = errMsg;
      debugPrint(
        '[BodockEvcRuntime:Web] executeFunction($resolvedId::$functionName) failed: $errMsg\n$st',
      );
      unload(resolvedId);
      final rolled = await abStore.rollback(resolvedId);
      if (rolled) {
        try {
          final rt = await loadModule(resolvedId);
          if (rt != null) {
            final result = rt.executeLib(
              libraryUri,
              functionName,
              arguments: arguments,
            );
            final unwrapped = result is $Value ? result.$value : result;
            return BodockEvcExecResult(
              ok: true,
              value: unwrapped,
              rolledBack: true,
            );
          }
        } catch (_) {}
      }
      return BodockEvcExecResult(
        ok: false,
        rolledBack: rolled,
        error: errMsg,
      );
    }
  }

  Future<Widget?> buildModuleWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
  }) async {
    final res = await executeFunction(
      moduleId: moduleId,
      libraryUri: libraryUri,
      functionName: entryFunction,
      arguments: arguments,
    );
    if (res.ok && res.value is Widget) {
      return res.value as Widget;
    }
    String? err = res.error;
    if (!res.ok && arguments.isNotEmpty) {
      final retry = await executeFunction(
        moduleId: moduleId,
        libraryUri: libraryUri,
        functionName: entryFunction,
      );
      if (retry.ok && retry.value is Widget) {
        return retry.value as Widget;
      }
      err = retry.error ?? err;
    }
    if (err != null && err.isNotEmpty) {
      final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
      _lastErrors[resolvedId] = err;
      debugPrint(
        '[BodockEvcRuntime:Web] buildModuleWidget($resolvedId::$entryFunction) failed: $err',
      );
    }
    return null;
  }

  Future<Widget?> buildModuleHomeWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildWidget',
    int? spanX,
    int? spanY,
    Map<String, Object?> arguments = const {},
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final rec = abStore.getRecord(resolvedId);
    if (rec != null && BodockTier.fromString(rec.tier) == BodockTier.system) {
      return null;
    }

    final mergedArgs = <String, Object?>{
      if (spanX != null) 'spanX': spanX,
      if (spanY != null) 'spanY': spanY,
      ...arguments,
    };

    if (mergedArgs.isNotEmpty) {
      final res = await executeFunction(
        moduleId: resolvedId,
        libraryUri: libraryUri,
        functionName: entryFunction,
        arguments: mergedArgs,
      );
      if (res.ok && res.value is Widget) {
        return res.value as Widget;
      }
    }

    final fallback = await executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri,
      functionName: entryFunction,
    );
    if (fallback.ok && fallback.value is Widget) {
      return fallback.value as Widget;
    }
    final err = fallback.error;
    if (err != null && err.isNotEmpty) {
      _lastErrors[resolvedId] = err;
      debugPrint(
        '[BodockEvcRuntime:Web] buildModuleHomeWidget($resolvedId::$entryFunction) failed: $err',
      );
    }
    return null;
  }

  Future<BodockEvcExecResult> bootModule(
    String moduleId, {
    String? libraryUri,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final pkgName = resolvedId.replaceAll('-', '_');
    return executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri ?? 'package:$pkgName/main.dart',
      functionName: 'onBoot',
    );
  }

  Future<BodockEvcExecResult> invokeModuleIpc(
    String moduleId,
    String method,
    Map<String, dynamic> params, {
    String? libraryUri,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final pkgName = resolvedId.replaceAll('-', '_');
    return executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri ?? 'package:$pkgName/main.dart',
      functionName: 'handleIpc',
      arguments: {
        'method': method,
        'payloadJson': jsonEncode(params),
      },
    );
  }

  Runtime _instantiateRuntime(
    Uint8List bytecode, {
    required String moduleId,
    required BodockTier tier,
  }) {
    final rt = Runtime(bytecode.buffer);
    rt.addPlugin(const _BodockWebFlutterBindingsPlugin());
    rt.addPlugin(
      BodockEvalPlugin(
        bridge: bridge,
        evcRuntime: this,
        callerModuleId: moduleId,
        callerTier: tier,
      ),
    );
    return rt;
  }

  String _dispatchBridgeSync({
    required String action,
    required String payloadJson,
    required BodockTier callerTier,
    required String callerModuleId,
  }) {
    if (action.startsWith('pen.')) {
      return _handlePenAction(action, payloadJson);
    }
    return bridge.invokeBridgeSync(
      action,
      payloadJson,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  Future<String> _dispatchBridgeAsync({
    required String action,
    required String payloadJson,
    required BodockTier callerTier,
    required String callerModuleId,
  }) async {
    if (action.startsWith('pen.')) {
      return _handlePenAction(action, payloadJson);
    }
    if (action.startsWith('webview.')) {
      BodockPermissionGuard.enforce(
        callerTier: callerTier,
        callerModuleId: callerModuleId,
        capability: 'webview',
      );
      return jsonEncode({'ok': true});
    }
    return bridge.invokeBridge(
      action,
      payloadJson,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  String _handlePenAction(String action, String payloadJson) {
    try {
      final params = payloadJson.trim().isEmpty
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
      final id = params['controllerId']?.toString() ?? 'default';
      final ctrl = penController(id);
      switch (action) {
        case 'pen.setColor':
          ctrl.colorValue =
              (params['colorValue'] as num?)?.toInt() ?? ctrl.colorValue;
          return jsonEncode({'ok': true});
        case 'pen.setWidth':
          ctrl.strokeWidth =
              (params['strokeWidth'] as num?)?.toDouble() ?? ctrl.strokeWidth;
          return jsonEncode({'ok': true});
        case 'pen.setEraser':
          ctrl.eraserMode = params['eraserMode'] == true;
          return jsonEncode({'ok': true});
        case 'pen.undo':
          ctrl.undo();
          return jsonEncode({'ok': true, 'canUndo': ctrl.canUndo});
        case 'pen.redo':
          ctrl.redo();
          return jsonEncode({'ok': true, 'canRedo': ctrl.canRedo});
        case 'pen.clear':
          ctrl.clear();
          return jsonEncode({'ok': true});
        case 'pen.exportJson':
          return jsonEncode({'ok': true, 'json': ctrl.exportJson()});
        case 'pen.importJson':
          ctrl.importJson(params['json']?.toString() ?? '[]');
          return jsonEncode({'ok': true});
        default:
          return jsonEncode({'ok': false, 'error': 'Unknown pen action: $action'});
      }
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }
}
