@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_local_bdm_sample_path_stub.dart'
    if (dart.library.io) 'package:bodock_kernel/src/ui/bodock_local_bdm_sample_path_io.dart';
import 'package:bodock_kernel/src/ui/bodock_pen_dock_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object> _profilePrefs() => <String, Object>{
      'bodock_oobe_profile_v1': jsonEncode(<String, dynamic>{
        'role': 'class',
        'schoolId': '7010057',
        'schoolName': '테스트중학교',
        'atptCode': 'B10',
        'sdSchulCode': '7010057',
        'grade': 2,
        'classNo': 1,
        'oobeCompleted': true,
      }),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R48-S1: EatDock never fabricates a sample meal', () {
    test(
      'getMeal returns a clean empty INFO-200 payload (no 785.4 Kcal sample) when NEIS is unavailable',
      () async {
        SharedPreferences.setMockInitialValues(_profilePrefs());
        final client = MockClient((request) async {
          if (request.url.path.contains('mealServiceDietInfo')) {
            return http.Response('Service Unavailable', 503);
          }
          return http.Response('Not Found', 404);
        });

        await http.runWithClient(() async {
          final manager = BodockModuleManager();
          addTearDown(manager.dispose);
          manager.configureMealForTest(now: () => DateTime.utc(2026, 12, 27, 0, 30));
          await manager.loadLocalStateForSubWindow();
          await manager.syscalls
              .kvRemove('sys-neis', 'neis_meal_B10_7010057_20261227');

          final meal = await manager.fetchMeal(ymd: '20261227');
          expect(meal['origin'], 'neis');
          expect(meal['resultCode'], 'INFO-200');
          expect(meal['dishes'], isEmpty);
          expect(meal['calories'], '');
          expect(meal.toString(), isNot(contains('785.4')));
          expect(meal.toString(), isNot(contains('현미밥')));
        }, () => client);
      },
    );

  });

  group('BDK-R48-01: cloud-core display name covers legacy sys-rtdb/sys-drive ids', () {
    test('sys-rtdb, sys-drive, cloud-core, sys-cloud all render as 클라우드 코어', () {
      expect(bodockDisplayName('sys-rtdb'), '클라우드 코어');
      expect(bodockDisplayName('sys-drive'), '클라우드 코어');
      expect(bodockDisplayName('cloud-core'), '클라우드 코어');
      expect(bodockDisplayName('sys-cloud'), '클라우드 코어');
      expect(bodockDisplayName('cloud'), 'CloudDock');
    });
  });

  group('BDK-R48-X1: PenDock document models tolerate malformed JSON', () {
    test('fromJson accepts non-string bg and non-numeric page without throwing', () {
      final doc = BodockPenPaneDoc.fromJson(<String, dynamic>{
        'bg': 123,
        'page': 'not-a-number',
        'pages': <dynamic>[
          <dynamic>[],
        ],
      });
      expect(doc.background, BodockPenBackground.chalkboard);
      expect(doc.currentPage, 0);
      expect(doc.pages, hasLength(1));

      final doc2 = BodockPenPaneDoc.fromJson(<String, dynamic>{
        'bg': null,
        'page': '1',
        'pages': <dynamic>[
          <dynamic>[],
          <dynamic>[],
        ],
      });
      expect(doc2.currentPage, 1);
    });

    test('BodockPenDocument.tryParse returns null for corrupt payload without throwing', () {
      expect(BodockPenDocument.tryParse('{not json'), isNull);
      expect(BodockPenDocument.tryParse('"just a string"'), isNull);
      final parsed = BodockPenDocument.tryParse('[{"bad":true}]');
      expect(parsed == null || parsed.panes.isNotEmpty, isTrue);
    });
  });

  group('BDK-R48-X10: OOBE finalizeProfile parses string numbers safely', () {
    test('string grade/classNo/comciganCode are accepted instead of throwing TypeError', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await manager.loadLocalStateForSubWindow();
      final bridge = BodockKernelOobeBridge(manager: manager);

      final ok = await bridge.finalizeProfile(
        jsonEncode(<String, dynamic>{
          'role': 'class',
          'schoolId': '7010057',
          'schoolName': '테스트중학교',
          'grade': '3',
          'classNo': '2',
          'comciganCode': '12345',
        }),
      );
      expect(ok['ok'], isTrue);
      expect(manager.grade, 3);
      expect(manager.classNo, 2);
      expect(manager.comciganCode, 12345);

      final bad = await bridge.finalizeProfile(
        jsonEncode(<String, dynamic>{
          'role': 'class',
          'grade': 'abc',
          'classNo': null,
          'comciganCode': <String>['nope'],
        }),
      );
      expect(bad['ok'], isTrue);
      expect(manager.grade, 1);
      expect(manager.classNo, 1);
      expect(manager.comciganCode, 0);
    });
  });

  group('BDK-R48-X9/X7: silent fallbacks log instead of swallowing', () {
    test('BodockTbpLink decodeList/fromTbpJsonString return safe fallbacks for corrupt input', () {
      expect(BodockTbpLink.decodeList('{broken'), isEmpty);
      expect(BodockTbpLink.fromTbpJsonString('{broken'), isNull);
      expect(
        BodockTbpLink.fromTbpJsonString(jsonEncode(<String, dynamic>{
          'url': 'https://example.com/book.tbp',
          'title': '교과서',
          'createdAt': 42,
        }))?.title,
        '교과서',
      );
    });
  });

  group('BDK-R48-S5: local .web.BDM sample path is absolute', () {
    test('sample path is absolute and not the broken relative ./my-module.web.BDM', () {
      final sample = bodockSampleLocalBdmPath();
      expect(sample, isNot('./my-module.web.BDM'));
      expect(sample.endsWith('my-module.web.BDM'), isTrue);
      expect(
        sample.startsWith('/') || sample.startsWith(r'C:\'),
        isTrue,
        reason: 'sample path must be absolute: $sample',
      );
      final temp = bodockSampleLocalBdmTempPath();
      expect(temp.startsWith('/') || temp.startsWith(r'C:\'), isTrue,
          reason: 'temp sample path must be absolute: $temp');
    });
  });
}
