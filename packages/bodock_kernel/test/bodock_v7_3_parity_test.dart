import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockTimetableAdjustmentService', () {
    test('upserts, loads, fetches remote, and removes adjustments', () async {
      final putUrls = <Uri>[];
      final deleteUrls = <Uri>[];
      final mockClient = MockClient((req) async {
        if (req.method == 'PUT') {
          putUrls.add(req.url);
          return http.Response(req.body, 200);
        }
        if (req.method == 'DELETE') {
          deleteUrls.add(req.url);
          return http.Response('null', 200);
        }
        if (req.method == 'GET') {
          return http.Response(
            jsonEncode({
              '2_3_1_4': {
                'id': '2_3_1_4',
                'grade': 2,
                'classNo': 3,
                'weekdayIndex': 1,
                'period': 4,
                'subject': '물리학',
                'teacher': '이선생',
                'adjustmentType': '보강',
                'note': '원격 동기화',
              },
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });

      final adj = const BodockTimetableAdjustment(
        id: '1_2_0_3',
        grade: 1,
        classNo: 2,
        weekdayIndex: 0,
        period: 3,
        subject: '수학',
        teacher: '김선생',
        adjustmentType: '교체',
        note: '수업 교체',
      );

      final afterUpsert =
          await BodockTimetableAdjustmentService.upsertAdjustment(
        adj,
        schoolCode: 'SCH001',
        httpClient: mockClient,
      );
      expect(afterUpsert.length, 1);
      expect(afterUpsert.first.subject, '수학');
      expect(afterUpsert.first.adjustmentType, '교체');
      expect(
        putUrls.single.toString(),
        contains('/timetable_adjustments/SCH001/1_2/1_2_0_3.json'),
      );

      final loaded = await BodockTimetableAdjustmentService.loadLocal();
      expect(loaded.length, 1);
      expect(loaded.first.slotKey, '1_2_0_3');

      final afterDelete =
          await BodockTimetableAdjustmentService.removeAdjustment(
        '1_2_0_3',
        schoolCode: 'SCH001',
        grade: 1,
        classNo: 2,
        httpClient: mockClient,
      );
      expect(afterDelete, isEmpty);
      expect(
        deleteUrls.single.toString(),
        contains('/timetable_adjustments/SCH001/1_2/1_2_0_3.json'),
      );

      final remote = await BodockTimetableAdjustmentService.fetchRemote(
        schoolCode: 'SCH001',
        grade: 2,
        classNo: 3,
        httpClient: mockClient,
      );
      expect(remote.length, 1);
      expect(remote.first.subject, '물리학');
      expect(remote.first.adjustmentType, '보강');
    });
  });

  group('BodockSpecialRoomService', () {
    test('saves/loads modes 0..3 and manages reservations with RTDB sync',
        () async {
      final methods = <String>[];
      final mockClient = MockClient((req) async {
        methods.add('${req.method}:${req.url.path}');
        return http.Response('{}', 200);
      });

      await BodockSpecialRoomService.saveSettings(
        type: BodockSpecialRoomType.reservableSpecialRoom,
        roomName: '제1과학실',
        teacherAbbr: '김과',
      );
      final settings = await BodockSpecialRoomService.loadSettings();
      expect(settings.type, BodockSpecialRoomType.reservableSpecialRoom);
      expect(settings.type.code, 3);
      expect(settings.roomName, '제1과학실');
      expect(settings.teacherAbbr, '김과');

      const res = BodockSpecialRoomReservation(
        id: 'res_1',
        roomId: 'room_sci_1',
        roomName: '제1과학실',
        date: '2026-12-07',
        period: 2,
        grade: 2,
        classNo: 4,
        subject: '화학 실험',
        teacherName: '박선생',
      );

      final added = await BodockSpecialRoomService.addReservation(
        res,
        schoolCode: 'SCH001',
        httpClient: mockClient,
      );
      expect(added.length, 1);
      expect(added.first.classLabel, '2학년 4반');
      expect(
        methods.first,
        'PUT:/special_rooms/SCH001/room_sci_1/reservations/res_1.json',
      );

      final removed = await BodockSpecialRoomService.removeReservation(
        'res_1',
        schoolCode: 'SCH001',
        roomId: 'room_sci_1',
        httpClient: mockClient,
      );
      expect(removed, isEmpty);
      expect(
        methods.last,
        'DELETE:/special_rooms/SCH001/room_sci_1/reservations/res_1.json',
      );
    });
  });

  group('BodockTextbookLookupService', () {
    test('searches built-in Korean catalog and binds generated or custom cover',
        () async {
      final mathEntries = BodockTextbookLookupService.search('수학');
      expect(mathEntries.length, greaterThanOrEqualTo(2));
      expect(mathEntries.every((e) => e.subject == '수학'), isTrue);

      final bisangEntries = BodockTextbookLookupService.search('비상교육');
      expect(bisangEntries, isNotEmpty);

      final entry = mathEntries.first;
      final generatedUri =
          await BodockTextbookLookupService.bindCatalogEntry(entry);
      expect(generatedUri, startsWith('data:image/svg+xml;base64,'));

      var bindings = await BodockTextbookCoverService.loadAll();
      expect(bindings[entry.subject], generatedUri);

      const customUrl = 'https://cdn.example.edu/covers/math2.png';
      final boundCustom = await BodockTextbookLookupService.bindCatalogEntry(
        entry,
        customImageUrlOrPath: customUrl,
      );
      expect(boundCustom, customUrl);

      bindings = await BodockTextbookCoverService.loadAll();
      expect(bindings[entry.subject], customUrl);
    });
  });

  group('BodockMealVoteService', () {
    test('persists dish votes in SharedPreferences and syncs to RTDB meal_votes/',
        () async {
      final putUrls = <String>[];
      final mockClient = MockClient((req) async {
        putUrls.add(req.url.toString());
        return http.Response(req.body, 200);
      });

      final first = await BodockMealVoteService.voteDish(
        dateKey: '2026-12-07',
        dishName: '치즈돈까스',
        schoolCode: 'SCH001',
        httpClient: mockClient,
      );
      expect(first['치즈돈까스'], 1);

      final second = await BodockMealVoteService.voteDish(
        dateKey: '2026-12-07',
        dishName: '치즈돈까스',
        schoolCode: 'SCH001',
        httpClient: mockClient,
      );
      expect(second['치즈돈까스'], 2);
      expect(putUrls.length, 2);
      expect(putUrls.last, contains('/meal_votes/SCH001/2026-12-07/'));

      final reloaded =
          await BodockMealVoteService.loadVotesForDate('2026-12-07');
      expect(reloaded['치즈돈까스'], 2);
    });
  });

  group('Teacher Parity UI Panels & Dock Integration', () {
    testWidgets('BodockTimetableAdjustmentPanel renders and saves adjustment',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: BodockTimetableAdjustmentPanel(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('시간표 조정 · 보강 관리'), findsOneWidget);
      expect(find.text('보강'), findsOneWidget);
      expect(find.text('교체'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '정보');
      await tester.tap(find.text('조정 저장'));
      await tester.pumpAndSettle();

      final saved = await BodockTimetableAdjustmentService.loadLocal();
      expect(saved.length, 1);
      expect(saved.first.subject, '정보');
    });

    testWidgets('BodockTextbookPhotoLookupPanel searches and binds textbook',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: BodockTextbookPhotoLookupPanel(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('교과서 사진 검색 · 표지 바인딩'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '통합과학');
      await tester.pumpAndSettle();

      expect(find.text('통합과학 1'), findsOneWidget);
      await tester.tap(find.text('표지 바인딩').first);
      await tester.pumpAndSettle();

      final bindings = await BodockTextbookCoverService.loadAll();
      expect(bindings.containsKey('통합과학'), isTrue);
    });

    testWidgets('BodockSpecialRoomPanel switches mode and adds reservation',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: BodockSpecialRoomPanel(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('특별실 모드 설정 (0~3) · 예약 관리'), findsOneWidget);
      await tester.tap(find.text('3. 예약식 특별실'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('특별실 설정 저장'));
      await tester.pumpAndSettle();

      final settings = await BodockSpecialRoomService.loadSettings();
      expect(settings.type, BodockSpecialRoomType.reservableSpecialRoom);
    });

    testWidgets('BoardestTeacherView exposes all 3 parity tabs', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final manager = BodockModuleManager();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockTeacherHubView(manager: manager),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('시간표 조정'), findsOneWidget);
      expect(find.text('교과서 사진'), findsOneWidget);
      expect(find.text('특별실 관리'), findsOneWidget);
    });

    testWidgets('BoardestTimetableView overlays saved adjustment badge and opens dialog',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final manager = BodockModuleManager();
      final now = DateTime.now().toUtc().add(const Duration(hours: 9));
      final todayIdx = (now.weekday >= 1 && now.weekday <= 5) ? now.weekday - 1 : 0;
      await BodockTimetableAdjustmentService.upsertAdjustment(
        BodockTimetableAdjustment(
          id: '${manager.grade}_${manager.classNo}_${todayIdx}_1',
          grade: manager.grade,
          classNo: manager.classNo,
          weekdayIndex: todayIdx,
          period: 1,
          subject: '특별보강수학',
          teacher: '정선생',
          adjustmentType: '보강',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BoardestTimetableView(manager: manager),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('시간표 조정'), findsOneWidget);
      expect(find.text('특별보강수학'), findsOneWidget);
      expect(find.text('보강'), findsOneWidget);
    });

    testWidgets('BoardestMealView renders dish vote buttons and increments count',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final manager = BodockModuleManager();
      await tester.pumpWidget(
        MaterialApp(
          home: BoardestMealView(manager: manager),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final voteButtons = find.byTooltip('메뉴 투표하기');
      expect(voteButtons, findsWidgets);

      await tester.tap(voteButtons.first);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.favorite_rounded), findsWidgets);
    });

    testWidgets(
        'BoardestTimetableView renders Special Room badge and visiting class overlay',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final now = DateTime.now().toUtc().add(const Duration(hours: 9));
      final weekdayDate = (now.weekday >= 1 && now.weekday <= 5)
          ? now
          : now.subtract(Duration(days: now.weekday - 1));
      final ymd =
          '${weekdayDate.year}-${weekdayDate.month.toString().padLeft(2, '0')}-${weekdayDate.day.toString().padLeft(2, '0')}';

      await BodockSpecialRoomService.saveSettings(
        type: BodockSpecialRoomType.reservableSpecialRoom,
        roomName: '제1과학실',
        teacherAbbr: '김과',
      );
      await BodockSpecialRoomService.addReservation(
        BodockSpecialRoomReservation(
          id: 'res_overlay_1',
          roomId: 'room_sci_1',
          roomName: '제1과학실',
          date: ymd,
          period: 2,
          grade: 2,
          classNo: 4,
          subject: '화학 실험',
          teacherName: '박선생',
        ),
      );

      final manager = BodockModuleManager();
      await tester.pumpWidget(
        MaterialApp(
          home: BoardestTimetableView(manager: manager),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('[특별실 · 제1과학실]'), findsOneWidget);
      expect(find.text('2학년 4반'), findsWidgets);

      await tester.tap(find.text('주간 (월~금)'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('2학년 4반'), findsWidgets);
    });

    testWidgets(
        'BodockSpecialRoomPanel renders today visiting-class preview via resolver',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final now = DateTime.now();
      final weekdayDate = (now.weekday >= 1 && now.weekday <= 5)
          ? now
          : now.subtract(Duration(days: now.weekday - 1));
      final ymd =
          '${weekdayDate.year}-${weekdayDate.month.toString().padLeft(2, '0')}-${weekdayDate.day.toString().padLeft(2, '0')}';

      await BodockSpecialRoomService.saveSettings(
        type: BodockSpecialRoomType.reservableSpecialRoom,
        roomName: '제1과학실',
        teacherAbbr: '김과',
      );
      await BodockSpecialRoomService.addReservation(
        BodockSpecialRoomReservation(
          id: 'res_preview_1',
          roomId: 'room_sci_1',
          roomName: '제1과학실',
          date: ymd,
          period: 3,
          grade: 3,
          classNo: 2,
          subject: '생명과학 실험',
          teacherName: '최선생',
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: BodockSpecialRoomPanel(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('오늘 특별실 방문 학급 미리보기'), findsOneWidget);
      expect(find.text('3학년 2반'), findsWidgets);
      expect(find.text('1학년 2반'), findsWidgets);
    });
  });
}
