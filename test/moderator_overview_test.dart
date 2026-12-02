import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:attendance_system/config/data_mode.dart';
import 'package:attendance_system/models/monitoring_data.dart';
import 'package:attendance_system/providers/auth_provider.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/services/local_identity_service.dart';
import 'package:attendance_system/services/phone_attendance_store.dart';
import 'package:attendance_system/screens/moderator/moderator_overview.dart';

class ObserverAuth extends AuthProvider {
  @override
  String get userEmail => 'viewer@nitgoa.ac.in';
  @override
  String get userRole => 'moderator';
}

ModeratorDataProvider fixture() => ModeratorDataProvider(
    seedDefaults: false, persistLocal: false, loadFromStorageOnStart: false)
  ..fromJson({
    'courses': [
      {
        'code': 'EC351',
        'name': 'Antennas',
        'branch': 'ECE',
        'semester': 'VI Sem'
      },
      {
        'code': 'CS351',
        'name': 'Networks',
        'branch': 'CSE',
        'semester': 'VI Sem'
      }
    ],
    'professors': [
      {
        'name': 'Dr. Anirban Chatterjee',
        'email': 'viewer@nitgoa.ac.in',
        'department': 'ECE'
      }
    ],
    'mappings': {'EC351': 'Dr. Anirban Chatterjee'},
    'students': [
      {
        'roll': '23ECE001',
        'name': 'Aarav',
        'branch': 'ECE',
        'semester': 'VI Sem'
      }
    ],
    'crs': [
      {
        'name': 'Aarav',
        'email': 'viewer@nitgoa.ac.in',
        'branch': 'ECE',
        'semester': 'VI Sem'
      }
    ],
    'attendanceSessions': [
      {
        'id': 'session1',
        'courseCode': 'EC351',
        'date': '2026-11-30',
        'lectureNumber': 1,
        'markedBy': 'prof@nitgoa.ac.in',
        'presentRolls': ['23ECE001'],
        'absentRolls': [],
        'totalStudents': 1
      }
    ],
    'localAttendanceTools': {
      'portal_roles_v1': {'viewer@nitgoa.ac.in': 'moderator'}
    }
  });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => DataMode.localOverride = true);
  tearDown(() => DataMode.localOverride = null);

  test(
      'Moderator reads all classes and cannot mutate even with faculty and CR identities',
      () async {
    final data = fixture();
    addTearDown(data.dispose);
    final store = PhoneAttendanceStore(data);
    final initial = jsonEncode(data.toJson());
    final view =
        MonitoringData(store.snapshot('viewer@nitgoa.ac.in')['overview']);
    expect(view.courses.length, 2);
    expect(view.sessions.length, 1);
    expect(MonitoringData.percentage(view.sessions), '100.0%');
    expect(
        LocalIdentityService.resolve(data,
                uid: 'verified', email: 'viewer@nitgoa.ac.in', name: 'Viewer')
            .role,
        'moderator');
    for (final action in ['request', 'grant', 'submit', 'correction']) {
      await expectLater(
          store.mutate('viewer@nitgoa.ac.in', action, 'EC351', {}),
          throwsException);
    }
    await expectLater(
        data.setModeratorAccess(
            'viewer@nitgoa.ac.in', 'another@nitgoa.ac.in', true),
        throwsException);
    expect(jsonEncode(data.toJson()), initial);
    expect(
        await data.setModeratorAccess(
            'sparshraul2@gmail.com', 'new.viewer@nitgoa.ac.in', true),
        true);
    final restored = ModeratorDataProvider(
        seedDefaults: false, persistLocal: false, loadFromStorageOnStart: false)
      ..fromJson(data.toJson());
    addTearDown(restored.dispose);
    expect(restored.portalRoleForEmail('NEW.VIEWER@nitgoa.ac.in'), 'moderator');
    expect(
        await restored.setModeratorAccess(
            'sparshraul2@gmail.com', 'new.viewer@nitgoa.ac.in', false),
        true);
    expect(restored.portalRoleForEmail('new.viewer@nitgoa.ac.in'), isNull);
  });

  for (final width in [360.0, 1366.0]) {
    testWidgets('Moderator browsing is read-only at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = fixture(), auth = ObserverAuth();
      final original = jsonEncode(data.toJson());
      await tester.pumpWidget(MultiProvider(providers: [
        ChangeNotifierProvider.value(value: data),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ], child: const MaterialApp(home: ModeratorOverview())));
      await tester.pumpAndSettle();
      expect(find.text('Moderator Portal'), findsOneWidget);
      expect(find.text('Read only'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('EC351 · Antennas'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('EC351 · Antennas'));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byType(Dialog),
              matching: find.textContaining('1 classes taken · 100.0%')),
          findsOneWidget);
      await tester.tap(find.text('2026-11-30 · Lecture 1'));
      await tester.pumpAndSettle();
      expect(find.text('Present'), findsOneWidget);
      expect(find.text('Submit Attendance'), findsNothing);
      expect(find.text('Save Correction'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
      expect(jsonEncode(data.toJson()), original);
      await tester.pumpWidget(const SizedBox());
      data.dispose();
      auth.dispose();
    });
  }
}
