import 'dart:convert';
import 'package:attendance_system/config/data_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:attendance_system/providers/auth_provider.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/providers/shared_attendance_provider.dart';
import 'package:attendance_system/services/api_service.dart';
import 'package:attendance_system/screens/cr/cr_dashboard.dart';
import 'package:attendance_system/screens/teacher/local_professor_portal.dart';
import 'package:attendance_system/screens/student/student_dashboard.dart';

class PreviewAuth extends AuthProvider {
  @override
  String get userRole => 'developer';
  @override
  String get userEmail => 'developer@example.test';
  @override
  String get userName => 'Developer';
}

class TestSharedAttendance extends SharedAttendanceProvider {
  TestSharedAttendance(super.local);
  void revoke() {
    grants.single['active'] = false;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    DataMode.localOverride = false;
    FlutterSecureStorage.setMockInitialValues({});
    await ApiService.setAuthToken('fixture');
  });
  tearDown(() => DataMode.localOverride = null);
  for (final width in [390.0, 1440.0]) {
    testWidgets(
        'CR grant, restricted marking, submission and professor receipt at $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final local = ModeratorDataProvider(
          seedDefaults: false,
          loadFromStorageOnStart: false,
          persistLocal: false);
      local.addCourse('Antennas', 'EC351', branch: 'ECE', semester: 'VI Sem');
      local.addCR('demo.cr.ece6@nitgoa.ac.in',
          name: 'Demo CR', branch: 'ECE', semester: 'VI Sem');
      local.ensureLocalDemoRoster(local.courses.single);
      final shared = SharedAttendanceProvider(local);
      final auth = PreviewAuth();
      final original = ApiService.client;
      final day = DateTime.now().toIso8601String().split('T').first;
      bool active = true;
      final sessions = <Map<String, dynamic>>[];
      Map<String, dynamic> snapshot() => {
            'classStudents': [
              for (final s in local.students)
                {
                  ...s,
                  'courses': [
                    {...local.courses.single, 'professor': 'Professor Anirban'}
                  ]
                }
            ],
            'personalViews': {
              'demo.cr.ece6@nitgoa.ac.in': {
                'profile': {...local.students.first, 'name': 'Demo CR'},
                'courses': [
                  {...local.courses.single, 'professor': 'Professor Anirban'}
                ],
                'sessions': [],
              }
            },
            'crs': local.crs,
            'courses': [
              {
                ...local.courses.single,
                'professor': 'Professor Anirban',
                'studentCount': '6'
              }
            ],
            'rosters': {'EC351': local.students},
            'requests': [],
            'grants': [
              {
                'courseCode': 'EC351',
                'date': day,
                'email': 'demo.cr.ece6@nitgoa.ac.in',
                'active': active
              }
            ],
            'sessions': sessions,
          };
      ApiService.client = MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/attendance')) {
          final body = jsonDecode(request.body) as Map;
          expect(body['actor_email'], 'demo.cr.ece6@nitgoa.ac.in');
          expect((body['entries'] as Map).length, 6);
          final entries = Map<String, dynamic>.from(body['entries']);
          final saved = <String, dynamic>{
            'id': 'att_EC351_${day}_1',
            'courseCode': 'EC351',
            'date': day,
            'lectureNumber': 1,
            'markedBy': body['actor_email'],
            'markedByName': 'Demo CR',
            'markedByRole': 'cr',
            'onBehalfOf': 'Professor Anirban',
            'version': 1,
            'timestamp': DateTime.now().toIso8601String(),
            'presentRolls':
                entries.keys.where((r) => entries[r] == 'present').toList(),
            'absentRolls':
                entries.keys.where((r) => entries[r] == 'absent').toList()
          };
          sessions.add(saved);
          active = false;
          return http.Response(jsonEncode(saved), 200);
        }
        return http.Response(jsonEncode(snapshot()), 200);
      });
      addTearDown(() {
        shared.dispose();
        local.dispose();
        auth.dispose();
        ApiService.client.close();
        ApiService.client = original;
      });
      shared.connect('developer@example.test');
      await tester.pumpWidget(MultiProvider(providers: [
        ChangeNotifierProvider.value(value: local),
        ChangeNotifierProvider.value(value: shared),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ], child: const MaterialApp(home: CRDashboard())));
      await tester.pumpAndSettle();
      expect(find.text('Attendance Request Granted!'), findsOneWidget);
      expect(find.text('Course Allocation (Class View)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('header-view-student')));
      await tester.pumpAndSettle();
      expect(find.text('Student View · Your courses and attendance'),
          findsOneWidget);
      expect(
          tester
              .widget<StudentDashboard>(find.byType(StudentDashboard))
              .studentProfile!['roll'],
          local.students.first['roll']);
      expect(find.text('Take Attendance'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('header-view-cr')));
      await tester.pumpAndSettle();
      final firstStudent =
          find.byKey(ValueKey('class-student-${local.students.first['roll']}'));
      await tester.scrollUntilVisible(firstStudent, 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(firstStudent);
      await tester.pumpAndSettle();
      expect(find.text('Allotted Courses'), findsOneWidget);
      expect(find.text('EC351 – Antennas'), findsOneWidget);
      expect(find.text('Professor Anirban · Theory'), findsOneWidget);
      await tester.tap(find.byTooltip('Close student courses'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Take Attendance'), -300,
          scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(
          tester.element(find.text('Take Attendance')),
          alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take Attendance'));
      await tester.pumpAndSettle();
      expect(find.text('CR Attendance Access'), findsNothing);
      expect(find.text('Attendance History'), findsNothing);
      expect(find.text('Save Correction'), findsNothing);
      await tester.ensureVisible(find.text('All Present'));
      await tester.tap(find.text('All Present'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit Attendance'));
      await tester.pumpAndSettle();
      expect(find.text('Attendance Submitted!'), findsOneWidget);
      expect(local.getSessionsForCourse('EC351').single['markedByRole'], 'cr');
      expect(local.getSessionsForCourse('EC351').single['presentRolls'],
          hasLength(6));
      expect(
          shared.canMark('EC351', day, 'demo.cr.ece6@nitgoa.ac.in'), isFalse);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Back to Dashboard'));
      await tester.pumpAndSettle();
      expect(find.text('Attendance Request Granted!'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      shared.connect('');
      await tester.pump();
    });
  }

  testWidgets('Revocation disables an already-open CR attendance form',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final local = ModeratorDataProvider(
        seedDefaults: false,
        loadFromStorageOnStart: false,
        persistLocal: false);
    local.addCourse('Antennas', 'EC351');
    local.ensureLocalDemoRoster(local.courses.single);
    final shared = TestSharedAttendance(local)..connected = true;
    final day = DateTime.now().toIso8601String().split('T').first;
    shared.rosters['EC351'] = local.students;
    shared.grants = [
      {
        'courseCode': 'EC351',
        'date': day,
        'email': 'cr@example.test',
        'active': true
      }
    ];
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: local),
          ChangeNotifierProvider.value(value: shared)
        ],
        child: MaterialApp(
            home: LocalAttendancePage(
                course: local.courses.single,
                email: 'cr@example.test',
                professor: 'CR',
                crMode: true))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('All Present'));
    await tester.tap(find.text('All Present'));
    await tester.pumpAndSettle();
    shared.revoke();
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Submit Attendance'),
        matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(button.onPressed, isNull);
    expect(local.attendanceSessions, isEmpty);
    await tester.pumpWidget(const SizedBox());
    shared.dispose();
    local.dispose();
  });
}
