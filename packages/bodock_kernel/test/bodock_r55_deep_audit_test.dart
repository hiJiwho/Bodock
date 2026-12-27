// BDK-R55-01 / BDK-R55-02 / BDK-R55-03 regression canon — Track 54, Bodock Round 55
// (R54 baseline on main@448f0289, R53 merged).
//
//   BDK-R55-01 [X32]  BodockPenSlotStore slot metadata and BodockPenDocument.tryParse cast
//                     persisted JSON fields with raw as-num casts. One numeric-string or corrupt
//                     value (e.g. `"split": "2"`, `pageCount: "3"`) made tryParse return null or
//                     made _readIndex drop EVERY saved PenDock slot (and the next save overwrote
//                     the index). Same class as BDK-R51-03/04 and BDK-R54-01/02.
//   BDK-R55-02 [X33]  BodockPdfStroke.fromJson / decodeFilePen (`.file.pen` sidecar) cast point
//                     coordinates, page lists and numeric fields with raw as-num casts. A single
//                     numeric-string coordinate or non-list page made loadSidecar return an empty
//                     map, silently discarding every PDF annotation on every page.
//   BDK-R55-03 [X34]  BodockAbModuleRecord.fromJson cast `updatedAtMs` with a raw as-num cast.
//                     One numeric-string timestamp in a single record made tryLoadIndexFrom throw,
//                     so the whole ab_index.json was quarantined and every A/B slot record vanished.
//
// CRLF safety: source reads are newline-normalized; no raw byte hashes are pinned.
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String readLf(String rel) => File('${repoRoot.path}/$rel')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final rawNumCastRe = RegExp(r'as\s+(?:num|int|double|bool)\??');
  final emptyCatchRe = RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}');

  group('BDK-R55-01 [X32] PenDock saved slot restore type safety', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('loadSlots/loadSlot restore numeric-string PenDock metadata and document fields',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockPenDockSlotIndexKey: jsonEncode(<dynamic>[
          <String, dynamic>{
            'id': 'slot_a',
            'name': '1교시 수학',
            'updatedAtMs': '1700000000000',
            'pageCount': '3',
            'splitCount': '2',
          },
        ]),
        '${kBodockPenDockSlotPrefix}slot_a': jsonEncode(<String, dynamic>{
          'v': '2',
          'split': '2',
          'activePane': '1',
          'panes': <dynamic>[
            <String, dynamic>{
              'bg': 'grid',
              'page': '0',
              'pages': <dynamic>[
                <dynamic>[
                  <String, dynamic>{
                    'c': 0xFFEF4444,
                    'w': 4,
                    'p': <dynamic>[
                      <dynamic>[0, 0],
                      <dynamic>[100, 100],
                    ],
                  },
                ],
              ],
            },
            <String, dynamic>{
              'bg': 'lined',
              'page': 0,
              'pages': <dynamic>[
                <dynamic>[],
              ],
            },
          ],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);

      final slots = await store.loadSlots();
      expect(slots, hasLength(1),
          reason: 'numeric-string slot meta must not wipe the saved slot index');
      expect(slots.single.id, 'slot_a');
      expect(slots.single.name, '1교시 수학');
      expect(slots.single.updatedAtMs, 1700000000000);
      expect(slots.single.pageCount, 3);
      expect(slots.single.splitCount, 2);

      final doc = await store.loadSlot('slot_a');
      expect(doc, isNotNull,
          reason: 'numeric-string split/activePane/v must not null the document');
      expect(doc!.version, 2);
      expect(doc.splitMode, BodockPenSplitMode.split2);
      expect(doc.activePane, 1);
      expect(doc.normalizedPanes[0].background, BodockPenBackground.grid);
      expect(doc.normalizedPanes[0].pages[0], hasLength(1));
      expect(doc.normalizedPanes[0].pages[0].first.points,
          <Offset>[const Offset(0, 0), const Offset(100, 100)]);
    });

    test('wrong-typed PenDock fields fall back per field without dropping the rest',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockPenDockSlotIndexKey: jsonEncode(<dynamic>[
          <String, dynamic>{
            'id': 'slot_b',
            'name': '유지 슬롯',
            'updatedAtMs': <String, dynamic>{'bad': true},
            'pageCount': 'nope',
            'splitCount': '2',
          },
          <String, dynamic>{
            'id': 'slot_c',
            'name': '정상 슬롯',
            'updatedAtMs': 1700000000001,
            'pageCount': 4,
            'splitCount': 1,
          },
        ]),
        '${kBodockPenDockSlotPrefix}slot_b': jsonEncode(<String, dynamic>{
          'v': 'nope',
          'split': <String, dynamic>{'bad': 1},
          'activePane': <dynamic>[1],
          'panes': <dynamic>[
            <String, dynamic>{
              'bg': 'chalkboard',
              'page': 0,
              'pages': <dynamic>[
                <dynamic>[
                  <String, dynamic>{
                    'c': 0xFF3B82F6,
                    'w': 6,
                    'p': <dynamic>[
                      <dynamic>[10, 10],
                      <dynamic>[80, 50],
                    ],
                  },
                ],
              ],
            },
          ],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);

      final slots = await store.loadSlots();
      expect(slots, hasLength(2),
          reason: 'a broken field falls back instead of dropping the slot list');
      expect(slots[0].id, 'slot_b');
      expect(slots[0].name, '유지 슬롯');
      expect(slots[0].updatedAtMs, 0);
      expect(slots[0].pageCount, 1);
      expect(slots[0].splitCount, 2);
      expect(slots[1].id, 'slot_c');
      expect(slots[1].updatedAtMs, 1700000000001);

      final doc = await store.loadSlot('slot_b');
      expect(doc, isNotNull);
      expect(doc!.version, 2);
      expect(doc.splitMode, BodockPenSplitMode.single);
      expect(doc.activePane, 0);
      expect(doc.normalizedPanes[0].pages[0], hasLength(1));
    });

    test('PenDock model parser uses defensive int helper and no raw numeric casts', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/ui/bodock_pen_dock_models.dart',
      );
      expect(src, contains('int? _bodockPenAsInt(dynamic raw)'));
      expect(rawNumCastRe.hasMatch(src), isFalse,
          reason: 'raw as-num/int/double/bool casts on persisted JSON must be gone');
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R55-02 [X33] PDF .file.pen annotation sidecar restore type safety', () {
    test('decodeFilePen accepts numeric-string coordinates and numeric fields', () {
      final raw = jsonEncode(<String, dynamic>{
        'format': 'boardest.file.pen',
        'version': 2,
        'pages': <String, dynamic>{
          '2': <dynamic>[
            <String, dynamic>{
              'points': <dynamic>[
                <dynamic>['10', '20'],
                <dynamic>[30, 40],
                <String, dynamic>{'x': '5', 'y': 6},
              ],
              'color': '4278190080',
              'width': '4.5',
              'highlighter': true,
            },
          ],
          '3': null,
        },
      });

      final pages = BodockPdfAnnotatorService.decodeFilePen(raw);
      expect(pages[2], hasLength(1),
          reason: 'a numeric-string point must not wipe the whole sidecar');
      final stroke = pages[2]!.single;
      expect(stroke.points, <List<double>>[
        <double>[10, 20],
        <double>[30, 40],
        <double>[5, 6],
      ]);
      expect(stroke.colorArgb, 4278190080);
      expect(stroke.strokeWidth, 4.5);
      expect(stroke.isHighlighter, isTrue);
      expect(pages[3], isEmpty);
    });

    test('corrupt point/page values drop only the bad entry instead of the whole sidecar', () {
      final raw = jsonEncode(<String, dynamic>{
        'format': 'boardest.file.pen',
        'version': 2,
        'pages': <String, dynamic>{
          '1': <dynamic>[
            <String, dynamic>{
              'points': <dynamic>[
                <dynamic>[0, 0],
                <dynamic>[10, 10],
              ],
              'color': 0xFF000000,
              'width': 2,
            },
            <String, dynamic>{
              'points': <dynamic>[
                <String, dynamic>{'bad': 1},
                <dynamic>['x', 'y'],
                null,
              ],
              'color': 0xFF000000,
              'width': 2,
            },
            <String, dynamic>{
              'points': 'not-a-list',
              'color': 0xFF000000,
              'width': 2,
            },
          ],
          '2': <String, dynamic>{'not': 'a-list'},
          '3': <dynamic>[
            <String, dynamic>{
              'points': <dynamic>[
                <dynamic>[5, 5],
                <dynamic>[6, 6],
              ],
              'color': <String, dynamic>{'bad': 1},
              'width': <dynamic>[1],
            },
          ],
        },
      });

      final pages = BodockPdfAnnotatorService.decodeFilePen(raw);
      expect(pages[1], isNotEmpty);
      expect(pages[1]!.first.points, <List<double>>[
        <double>[0, 0],
        <double>[10, 10],
      ]);
      expect(pages.containsKey(2), isFalse,
          reason: 'a non-list page entry is skipped, not fatal');
      expect(pages[3], hasLength(1));
      expect(pages[3]!.single.points, <List<double>>[
        <double>[5, 5],
        <double>[6, 6],
      ]);
      expect(pages[3]!.single.colorArgb, 0xFFEF4444);
      expect(pages[3]!.single.strokeWidth, 3.5);
    });

    test('loadSidecar restores a sidecar file with numeric-string coordinates', () async {
      final dir = await Directory.systemTemp.createTemp('bodock_r55_pdf_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final pdfPath = '${dir.path}/lesson.pdf';
      await File(BodockPdfAnnotatorService.sidecarPathFor(pdfPath))
          .writeAsString(jsonEncode(<String, dynamic>{
        'format': 'boardest.file.pen',
        'version': 2,
        'source': pdfPath,
        'currentPage': 1,
        'pages': <String, dynamic>{
          '1': <dynamic>[
            <String, dynamic>{
              'points': <dynamic>[
                <dynamic>['1', '2'],
                <dynamic>[3, 4],
              ],
              'color': 0,
              'width': 2,
            },
          ],
        },
      }));

      final loaded = await BodockPdfAnnotatorService.loadSidecar(pdfPath);
      expect(loaded[1], hasLength(1),
          reason: 'loadSidecar must not return {} for a numeric-string stroke');
      expect(loaded[1]!.single.points, <List<double>>[
        <double>[1, 2],
        <double>[3, 4],
      ]);
    });

    test('BodockPptSlideState.fromJson tolerates numeric-string fields', () {
      final state = BodockPptSlideState.fromJson(<String, dynamic>{
        'isRunning': true,
        'presentationName': '수업 자료',
        'currentSlide': '3',
        'totalSlides': '10',
        'animationClickIndex': '1',
        'animationClickCount': '2',
      });
      expect(state.isRunning, isTrue);
      expect(state.presentationName, '수업 자료');
      expect(state.currentSlide, 3);
      expect(state.totalSlides, 10);
      expect(state.animationClickIndex, 1);
      expect(state.animationClickCount, 2);
    });

    test('document tools parser uses defensive helpers and no raw numeric casts', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/services/document_tools_service.dart',
      );
      expect(src, contains('double? _bodockPdfAsDouble(dynamic raw)'));
      expect(src, contains('int? _bodockPdfAsInt(dynamic raw)'));
      expect(rawNumCastRe.hasMatch(src), isFalse,
          reason: 'raw as-num/int/double/bool casts on persisted JSON must be gone');
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R55-03 [X34] A/B slot index record restore type safety', () {
    test('BodockAbSlotStore.init restores records whose updatedAtMs is a numeric string',
        () async {
      final dir = await Directory.systemTemp.createTemp('bodock_r55_ab_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await File('${dir.path}/ab_index.json')
          .writeAsString(jsonEncode(<String, dynamic>{
        'mod_alpha': <String, dynamic>{
          'id': 'mod_alpha',
          'tier': 'first',
          'activeSlot': 'b',
          'slotAVersion': '1.0.0',
          'slotASha256': 'aa',
          'slotBVersion': '2.0.0',
          'slotBSha256': 'bb',
          'enabled': true,
          'updatedAtMs': '1700000000123',
        },
      }));

      final store = BodockAbSlotStore(dir);
      await store.init();

      final rec = store.getRecord('mod_alpha');
      expect(rec, isNotNull,
          reason: 'numeric-string updatedAtMs must not quarantine the whole index');
      expect(rec!.updatedAtMs, 1700000000123);
      expect(rec.activeSlot, 'b');
      expect(rec.activeVersion, '2.0.0');
      expect(rec.enabled, isTrue);
      final corruptFiles = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(corruptFiles, isEmpty,
          reason: 'the index must not be quarantined for a recoverable value');
      expect(await File('${dir.path}/ab_index.json').exists(), isTrue);
    });

    test('wrong-typed updatedAtMs falls back to 0 without dropping any record', () async {
      final dir = await Directory.systemTemp.createTemp('bodock_r55_ab2_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await File('${dir.path}/ab_index.json')
          .writeAsString(jsonEncode(<String, dynamic>{
        'mod_alpha': <String, dynamic>{
          'id': 'mod_alpha',
          'tier': 'first',
          'activeSlot': 'a',
          'slotAVersion': '1.0.0',
          'slotASha256': 'aa',
          'enabled': true,
          'updatedAtMs': <String, dynamic>{'bad': true},
        },
        'mod_beta': <String, dynamic>{
          'id': 'mod_beta',
          'tier': 'second',
          'activeSlot': 'a',
          'slotAVersion': '3.0.0',
          'slotASha256': 'cc',
          'enabled': true,
          'updatedAtMs': 1700000000999,
        },
      }));

      final store = BodockAbSlotStore(dir);
      await store.init();

      expect(store.listAll(), hasLength(2));
      final alpha = store.getRecord('mod_alpha');
      expect(alpha, isNotNull);
      expect(alpha!.updatedAtMs, 0);
      expect(alpha.slotAVersion, '1.0.0');
      final beta = store.getRecord('mod_beta');
      expect(beta, isNotNull);
      expect(beta!.updatedAtMs, 1700000000999);
    });

    test('A/B record parser uses defensive int helper and no raw numeric casts', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart',
      );
      expect(src, contains('int _bodockAbAsInt(dynamic raw)'));
      expect(rawNumCastRe.hasMatch(src), isFalse,
          reason: 'raw as-num/int/double/bool casts on persisted JSON must be gone');
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });
}
