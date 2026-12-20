import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FlakyKvSyscalls extends BodockSyscalls {
  bool throwOnGet = false;

  @override
  Future<dynamic> kvGet(String namespace, String key) async {
    if (throwOnGet) {
      throw StateError('Simulated offline/KV storage error');
    }
    return super.kvGet(namespace, key);
  }
}

void main() {
  const teacherHubManifest = BodockModuleManifest(
    id: 'teacher-hub',
    name: 'TeacherHub',
    version: '0.9.7',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  const timetableManifest = BodockModuleManifest(
    id: 'mod-timetable',
    name: 'TimetableDock',
    version: '0.9.7',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  group('BodockRoomNotice schema & backward compatibility', () {
    test('parses legacy v1 map and raw string without data loss', () {
      final parsed = BodockRoomNotice.parseList(<dynamic>[
        {'text': '3교시 음악실 악보 지참', 'sender': '음악교사', 'time': '09:10'},
        '과학실 실험복 착용',
        {'text': '   '},
      ]);

      expect(parsed.length, 2);
      expect(parsed[0].title, isEmpty);
      expect(parsed[0].content, '3교시 음악실 악보 지참');
      expect(parsed[0].legacyText, '3교시 음악실 악보 지참');
      expect(parsed[0].sender, '음악교사');
      expect(parsed[0].time, '09:10');
      expect(parsed[0].id, startsWith('legacy-0-'));
      expect(parsed[0].schemaVersion, 1);

      expect(parsed[1].content, '과학실 실험복 착용');
      expect(parsed[1].sender, '전용실 관리자');
    });

    test('serializes structured v2 notice with legacy text mirror and round-trips', () {
      const notice = BodockRoomNotice(
        id: 'notice-100',
        title: '과학실 안전 수칙',
        content: '실험복과 보안경 착용 필수',
        target: '2학년 전체',
        period: '12/20~12/24',
        sender: '김교사',
        time: '10:30',
        createdAt: '2026-12-20T10:30:00.000',
        updatedAt: '2026-12-20T10:30:00.000',
      );

      final json = notice.toJson();
      expect(json['schemaVersion'], BodockRoomNotice.currentSchemaVersion);
      expect(json['text'], '과학실 안전 수칙 — 실험복과 보안경 착용 필수');
      expect(json['target'], '2학년 전체');
      expect(json['period'], '12/20~12/24');

      final restored = BodockRoomNotice.fromDynamic(json);
      expect(restored, isNotNull);
      expect(restored!.id, 'notice-100');
      expect(restored.title, '과학실 안전 수칙');
      expect(restored.content, '실험복과 보안경 착용 필수');
      expect(restored.target, '2학년 전체');
      expect(restored.period, '12/20~12/24');
      expect(restored.sender, '김교사');
      expect(restored.schemaVersion, 2);
    });
  });

  group('TeacherHub real-time stats badge subscription', () {
    testWidgets(
      'updates assessment, meal-call, message, and notice badges in real time without manual refresh',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await manager.syscalls.kvSet('mod-assessment', 'items', [
          {'id': 'a1', 'subject': '국어', 'title': '독후감', 'done': false},
        ]);
        await manager.syscalls.kvSet('sys-school', 'meal_call_history', [
          {'grade': 1, 'classNo': 1, 'time': '12:05', 'sender': '교사'},
        ]);
        await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', [
          {'id': 'm1', 'text': '안내 1', 'target': 'ALL', 'time': '09:00'},
        ]);
        await manager.syscalls.kvSet('sys-school', 'special_room_notices_default', [
          {'text': '초기 공지', 'sender': '담임', 'time': '08:30'},
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: teacherHubManifest,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_teacher_tab_manage')));
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '1건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
          '1건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_meal-call'))).data,
          '1건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_class-msg'))).data,
          '1건',
        );

        // Mutate KV data externally (as if from other modules) WITHOUT tapping refresh.
        await manager.syscalls.kvSet('mod-assessment', 'items', [
          {'id': 'a1', 'subject': '국어', 'title': '독후감', 'done': false},
          {'id': 'a2', 'subject': '수학', 'title': '방정식 평가', 'done': false},
          {'id': 'a3', 'subject': '영어', 'title': '말하기', 'done': false},
        ]);
        await manager.syscalls.kvSet('sys-school', 'meal_call_history', [
          {'grade': 1, 'classNo': 1, 'time': '12:05', 'sender': '교사'},
          {'grade': 1, 'classNo': 2, 'time': '12:10', 'sender': '교사'},
        ]);
        await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', [
          {'id': 'm1', 'text': '안내 1', 'target': 'ALL', 'time': '09:00'},
          {'id': 'm2', 'text': '안내 2', 'target': 'ALL', 'time': '10:00'},
        ]);
        await manager.syscalls.kvSet('sys-school', 'special_room_notices_default', [
          {'text': '초기 공지', 'sender': '담임', 'time': '08:30'},
          {'text': '추가 공지', 'sender': '담임', 'time': '10:15'},
        ]);
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '2건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
          '3건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_meal-call'))).data,
          '2건',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_class-msg'))).data,
          '2건',
        );

        // Removing KV keys should reactively drop counts to 0건.
        await manager.syscalls.kvRemove('mod-class-msg', 'local_messages_default');
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_class-msg'))).data,
          '0건',
        );
      },
    );

    testWidgets(
      'handles offline/KV read errors safely and preserves previous badge counts',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final flakySyscalls = _FlakyKvSyscalls();
        final manager = BodockModuleManager(syscalls: flakySyscalls);
        addTearDown(manager.dispose);

        await manager.syscalls.kvSet('mod-assessment', 'items', [
          {'id': 'a1', 'subject': '과학', 'title': '실험 보고서', 'done': false},
          {'id': 'a2', 'subject': '사회', 'title': '발표 준비', 'done': false},
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: teacherHubManifest,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_teacher_tab_manage')));
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
          '2건',
        );

        // Simulate KV/offline failure while manager triggers notifyListeners().
        flakySyscalls.throwOnGet = true;
        manager.notifyListeners();
        await tester.pumpAndSettle();

        // No exception thrown and last known badge value is safely preserved.
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
          '2건',
        );
      },
    );
  });

  group('Dedicated room structured notice CRUD & delete confirmation', () {
    testWidgets(
      'supports structured create, legacy v1 migration, edit, cancel/confirm delete in TeacherHub dedicated mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'demo-school',
          schoolName: '보독중학교',
          grade: 1,
          classNo: 1,
          teacherName: '김음악',
          dedicatedRoom: true,
          roomId: 'music-1',
        );

        // Seed legacy v1 notice before entering TeacherHub.
        await manager.syscalls.kvSet(
          'sys-school',
          'special_room_notices_music-1',
          [
            {'text': '기존 구버전 공지', 'sender': '전용실 관리자', 'time': '08:50'},
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: teacherHubManifest,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Legacy notice renders and stat pill reflects dedicated room notice count.
        expect(find.text('전용실 공지'), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '1건',
        );
        expect(find.text('기존 구버전 공지'), findsOneWidget);

        // 1) Create structured dedicated room notice (title, content, target, period).
        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_title_input')),
          '3교시 합주 연습 안내',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_content_input')),
          '리코더와 악보를 챙겨오세요',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_target_input')),
          '2학년 전체',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_period_input')),
          '12/20~12/22',
        );
        final submitBtn = find.byKey(const Key('bodock_room_notice_submit'));
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '2건',
        );
        expect(find.text('3교시 합주 연습 안내'), findsOneWidget);
        expect(find.text('리코더와 악보를 챙겨오세요'), findsOneWidget);
        expect(find.text('대상: 2학년 전체'), findsOneWidget);
        expect(find.text('기간: 12/20~12/22'), findsOneWidget);

        // Verify persisted KV payload is v2 structured with legacy text mirror.
        final saved = await manager.syscalls.kvGet(
          'sys-school',
          'special_room_notices_music-1',
        ) as List<dynamic>;
        expect(saved.length, 2);
        final firstSaved = saved.first as Map<String, dynamic>;
        expect(firstSaved['title'], '3교시 합주 연습 안내');
        expect(firstSaved['content'], '리코더와 악보를 챙겨오세요');
        expect(firstSaved['target'], '2학년 전체');
        expect(firstSaved['period'], '12/20~12/22');
        expect(firstSaved['text'], '3교시 합주 연습 안내 — 리코더와 악보를 챙겨오세요');
        expect(firstSaved['schemaVersion'], 2);

        // 2) Edit structured notice.
        final editBtn = find.byKey(const Key('bodock_room_notice_edit_0'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_edit_title')),
          '4교시 합주 연습 변경',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_room_notice_edit_target')),
          '2학년 3반',
        );
        await tester.tap(find.byKey(const Key('bodock_room_notice_edit_save')));
        await tester.pumpAndSettle();

        expect(find.text('4교시 합주 연습 변경'), findsOneWidget);
        expect(find.text('대상: 2학년 3반'), findsOneWidget);
        expect(find.text('3교시 합주 연습 안내'), findsNothing);

        // 3) Delete confirmation dialog: Cancel keeps item.
        final deleteBtn = find.byKey(const Key('bodock_room_notice_delete_0'));
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(find.text('전용실 공지 삭제'), findsOneWidget);
        await tester.tap(find.byKey(const Key('bodock_room_notice_delete_cancel')));
        await tester.pumpAndSettle();

        expect(find.text('4교시 합주 연습 변경'), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '2건',
        );

        // 4) Delete confirmation dialog: Confirm deletes item and updates badge & KV.
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bodock_room_notice_delete_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('4교시 합주 연습 변경'), findsNothing);
        expect(find.text('기존 구버전 공지'), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
          '1건',
        );
      },
    );

    testWidgets(
      'TimetableDock dedicated mode also renders structured notice edit/delete with confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'demo-school',
          schoolName: '보독중학교',
          grade: 1,
          classNo: 1,
          dedicatedRoom: true,
          roomId: 'science-a',
        );

        await manager.syscalls.kvSet(
          'sys-school',
          'special_room_notices_science-a',
          [
            const BodockRoomNotice(
              id: 'n-sci-1',
              title: '실험실 정리',
              content: '수업 후 기구 반납',
              target: '전체',
              period: '오늘',
              sender: '과학담당',
              time: '11:00',
            ).toJson(),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: timetableManifest,
                initialParams: const {'dedicatedRoom': true},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final deleteBtn = find.byKey(const Key('bodock_room_notice_delete_0'));
        await tester.ensureVisible(deleteBtn);
        expect(find.text('실험실 정리'), findsOneWidget);
        expect(find.text('대상: 전체'), findsOneWidget);
        expect(find.text('기간: 오늘'), findsOneWidget);

        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(find.text('전용실 공지 삭제'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_room_notice_delete_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('실험실 정리'), findsNothing);
        expect(find.text('수신된 전용실 공지·알림이 없습니다.'), findsOneWidget);
      },
    );
  });
}
