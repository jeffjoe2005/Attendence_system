import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:attendance_system/config/data_mode.dart';
import 'package:attendance_system/models/user_model.dart';
import 'package:attendance_system/providers/auth_provider.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/providers/shared_attendance_provider.dart';
import 'package:attendance_system/screens/student/student_dashboard.dart';
import 'package:attendance_system/screens/teacher/local_professor_portal.dart';

class DeveloperPreview extends AuthProvider {
  @override
  String get userRole => 'developer';
  @override
  String get userEmail => 'sparshraul2@gmail.com';
  @override
  UserModel get userModel => UserModel.empty('developer', userEmail)
      .copyWith(name: 'Sparsh', role: 'developer');
}

class CollegeStudent extends AuthProvider {
  @override
  UserModel get userModel =>
      UserModel.empty('student', '23ece1001@nitgoa.ac.in')
          .copyWith(name: 'Student');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => DataMode.localOverride = true);
  tearDown(() => DataMode.localOverride = null);
  ModeratorDataProvider fixture() {
    final data = ModeratorDataProvider(
        seedDefaults: false,
        persistLocal: false,
        loadFromStorageOnStart: false);
    data.addCourse('Project', 'EC499', branch: 'ECE', semester: 'VIII Sem');
    data.addProfessor('hackathon1379@gmail.com',
        name: 'Dr. Anirban Chatterjee');
    data.assignProfessor('EC499', 'Dr. Anirban Chatterjee');
    data.fromJson({
      'students': [
        {
          'roll': '23ECE1001',
          'name': 'First Student',
          'branch': 'ECE',
          'semester': '8'
        },
        {
          'roll': '23ECE1002',
          'name': 'Second Student',
          'branch': 'ECE',
          'semester': 'VIII Sem'
        },
      ]
    });
    data.initializeDemoClassCRs();
    return data;
  }

  test(
      'CR migration covers each class without replacing real CRs or restoring deleted ones',
      () {
    final data = fixture();
    data.addCourse('Antennas', 'EC351', branch: 'ECE', semester: 'VI Sem');
    data.addCR('real@nitgoa.ac.in',
        name: 'Real CR', branch: 'ECE', semester: '6');
    data.initializeDemoClassCRs();
    expect(data.crs.length, 2);
    expect(data.crs.where((c) => c['email'] == 'real@nitgoa.ac.in').length, 1);
    data.removeCR('demo.cr.ece8@nitgoa.ac.in');
    data.initializeDemoClassCRs();
    expect(data.crs.length, 1);
    data.dispose();
  });

  testWidgets('Professor grants and revokes directly without a CR request',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = fixture();
    final shared = SharedAttendanceProvider(data)
      ..connect('hackathon1379@gmail.com');
    await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: data),
          ChangeNotifierProvider.value(value: shared),
        ],
        child: MaterialApp(
            home: LocalAttendancePage(
                course: data.courses.single,
                email: 'hackathon1379@gmail.com',
                professor: 'Dr. Anirban Chatterjee'))));
    await tester.pumpAndSettle();
    expect(shared.requests, isEmpty);
    final toggle = find.byType(SwitchListTile);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final day = DateTime.now().toIso8601String().split('T').first;
    expect(shared.canMark('EC499', day, 'demo.cr.ece8@nitgoa.ac.in'), true);
    expect(shared.requests, isEmpty);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(shared.canMark('EC499', day, 'demo.cr.ece8@nitgoa.ac.in'), false);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    shared.dispose();
    data.dispose();
  });

  for (final developer in [true, false]) {
    testWidgets(
        'Submitted attendance and corrections update ${developer ? 'developer preview' : 'college-email student'} immediately',
        (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = fixture();
      final auth = developer ? DeveloperPreview() : CollegeStudent();
      final shared = SharedAttendanceProvider(data)
        ..connect('hackathon1379@gmail.com');
      await tester.pumpWidget(MultiProvider(providers: [
        ChangeNotifierProvider.value(value: data),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ], child: const MaterialApp(home: StudentDashboard())));
      await tester.pumpAndSettle();
      expect(find.text('NITG-STD'), findsNothing);
      expect(find.text('First Student'), findsOneWidget);
      expect(find.text('No Classes Yet'), findsOneWidget);
      await shared.submit(
          'EC499',
          DateTime.now().toIso8601String().split('T').first,
          {'23ECE1001': 'present', '23ECE1002': 'absent'},
          version: 0);
      await tester.pumpAndSettle();
      expect(find.text('100.0%'), findsOneWidget);
      expect(find.text('No Classes Yet'), findsNothing);
      await shared.correctEntry(
          data.attendanceSessions.single, '23ECE1001', 'absent');
      await tester.pumpAndSettle();
      expect(find.text('0.0%'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      shared.dispose();
      data.dispose();
      auth.dispose();
    });
  }
}
