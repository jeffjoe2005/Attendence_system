import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:attendance_system/config/data_mode.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/providers/shared_attendance_provider.dart';
import 'package:attendance_system/services/phone_attendance_store.dart';
import 'package:attendance_system/screens/teacher/local_professor_portal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => DataMode.localOverride = true);
  tearDown(() => DataMode.localOverride = null);
  const email = 'hackathon1379@gmail.com';
  final day = DateTime.now().subtract(const Duration(days: 1));
  final date = day.toIso8601String().split('T').first;
  ModeratorDataProvider fixture() {
    final data = ModeratorDataProvider(
        seedDefaults: false,
        persistLocal: false,
        loadFromStorageOnStart: false);
    data.addCourse('Antennas', 'EC351', branch: 'ECE', semester: 'VI Sem');
    data.addProfessor(email, name: 'Dr. Anirban Chatterjee');
    data.assignProfessor('EC351', 'Dr. Anirban Chatterjee');
    data.ensureLocalDemoRoster(data.courses.single);
    data.recordAttendance(
        courseCode: 'EC351',
        date: date,
        lectureNumber: 1,
        markedBy: 'cr@nitgoa.ac.in',
        markedByName: 'Class CR',
        presentRolls: data.students.map((s) => s['roll']!).toList(),
        absentRolls: []);
    return data;
  }

  for (final width in [390.0, 1440.0]) {
    testWidgets('Tap history cell, cancel, save P/A and reload at $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = fixture();
      final shared = SharedAttendanceProvider(data);
      shared.connect(email);
      await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: data),
            ChangeNotifierProvider.value(value: shared),
          ],
          child: MaterialApp(
              home: LocalAttendancePage(
                  course: data.courses.single,
                  email: email,
                  professor: 'Dr. Anirban Chatterjee',
                  history: true,
                  attendanceDate: day))));
      await tester.pumpAndSettle();
      final roll = data.students.first['roll']!;
      final id = data.attendanceSessions.single['id'];
      final target = find.byKey(ValueKey('history-$id-$roll'));
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.text('Edit Attendance'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('history-absent')));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(data.attendanceSessions.single['absentRolls'], isEmpty);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-absent')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('save-history-correction')));
      await tester.pumpAndSettle();
      expect(data.attendanceSessions.single['absentRolls'], [roll]);
      expect(
          (data.attendanceSessions.single['presentRolls'] as List).length, 5);
      expect(data.getStudentAttendanceStats(roll)['percentage'], 0);
      expect(data.attendanceSessions.single['markedBy'], 'cr@nitgoa.ac.in');
      expect(data.attendanceSessions.single['lastCorrectedBy'], email);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-present')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('save-history-correction')));
      await tester.pumpAndSettle();
      final restored = fixture()..fromJson(data.toJson());
      expect(restored.getStudentAttendanceStats(roll)['percentage'], 100);
      expect(restored.attendanceSessions.single['version'], 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      shared.dispose();
      data.dispose();
      restored.dispose();
    });
  }

  test('Entry correction preserves other dates, rejects CR and stale versions',
      () async {
    final data = fixture();
    final original = Map<String, dynamic>.from(data.attendanceSessions.single);
    final roll = data.students.first['roll']!;
    data.recordAttendance(
        courseCode: 'EC351',
        date: '2020-01-01',
        lectureNumber: 2,
        markedBy: email,
        markedByName: 'Professor',
        presentRolls: [roll],
        absentRolls: []);
    final store = PhoneAttendanceStore(data);
    final body = {
      'date': date,
      'session_id': original['id'],
      'roll': roll,
      'status': 'absent',
      'version': 0
    };
    await expectLater(
        store.mutate('cr@nitgoa.ac.in', 'correction', 'EC351', body),
        throwsException);
    await store.mutate(email, 'correction', 'EC351', body);
    await expectLater(
        store.mutate(email, 'correction', 'EC351', body), throwsException);
    expect(
        data.attendanceSessions
            .firstWhere((s) => s['date'] == '2020-01-01')['presentRolls'],
        [roll]);
    await expectLater(
        store.mutate(email, 'correction', 'EC351',
            {...body, 'version': 1, 'roll': 'unknown'}),
        throwsException);
    data.dispose();
  });
}
