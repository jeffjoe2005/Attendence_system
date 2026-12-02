import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:attendance_system/config/data_mode.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/providers/shared_attendance_provider.dart';
import 'package:attendance_system/services/api_service.dart';
import 'package:attendance_system/services/local_identity_service.dart';
import 'package:attendance_system/services/phone_attendance_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ModeratorDataProvider data;
  final day = DateTime.now().toIso8601String().split('T').first;
  const professor = 'hackathon1379@gmail.com';
  const cr = '23ECE1001@nitgoa.ac.in';
  setUp(() {
    DataMode.localOverride = true;
    data = ModeratorDataProvider(
        seedDefaults: false,
        persistLocal: false,
        loadFromStorageOnStart: false);
    data.fromJson({
      'courses': [
        {
          'code': 'EC351',
          'name': 'Antennas',
          'branch': 'ECE',
          'semester': 'VI Sem'
        }
      ],
      'professors': [
        {
          'email': professor,
          'name': 'Dr. Anirban Chatterjee',
          'department': 'ECE'
        }
      ],
      'mappings': {'EC351': 'Dr. Anirban Chatterjee'},
      'crs': [
        {
          'email': cr.toLowerCase(),
          'name': 'Aarav',
          'branch': 'ECE',
          'semester': 'VI Sem'
        }
      ],
      'students': [
        {
          'roll': '23ECE1001',
          'name': 'Aarav',
          'email': cr.toLowerCase(),
          'branch': 'ECE',
          'semester': 'VI Sem'
        },
        {
          'roll': '23ECE1002',
          'name': 'Aditi',
          'branch': 'ECE',
          'semester': 'VI Sem'
        },
        {
          'roll': '23CSE1001',
          'name': 'Other class',
          'branch': 'CSE',
          'semester': 'VI Sem'
        },
      ],
    });
  });
  tearDown(() {
    DataMode.localOverride = null;
    data.dispose();
  });

  test('Phone request, grant, submission and reload work without any HTTP',
      () async {
    final original = ApiService.client;
    var calls = 0;
    ApiService.client = MockClient((_) async {
      calls++;
      throw StateError('No PC available');
    });
    addTearDown(() {
      ApiService.client = original;
    });
    final shared = SharedAttendanceProvider(data);
    addTearDown(shared.dispose);
    Future<void> login(String account) async {
      shared.connect(account.toLowerCase());
      await Future<void>.delayed(Duration.zero);
      await shared.refresh();
    }

    await login(cr);
    expect(shared.connected, true);
    expect(shared.classStudents.length, 2);
    expect(shared.rosters, isEmpty);
    await shared.request('EC351', day, cr);
    await login(professor);
    expect(shared.requests.single['status'], 'pending');
    await shared.grant('EC351', day, cr, true);
    await login(cr);
    expect(shared.canMark('EC351', day, cr), true);
    expect(shared.rosters['EC351']!.length, 2);
    await shared.submit(
        'EC351', day, {'23ECE1001': 'present', '23ECE1002': 'absent'},
        version: 0, crEmail: cr);
    expect(shared.canMark('EC351', day, cr), false);
    final restored = ModeratorDataProvider(
        seedDefaults: false,
        persistLocal: false,
        loadFromStorageOnStart: false);
    addTearDown(restored.dispose);
    restored.fromJson(
        Map<String, dynamic>.from(jsonDecode(jsonEncode(data.toJson()))));
    final record = restored.attendanceSessions.single;
    expect(record['version'], 1);
    expect(record['markedByRole'], 'cr');
    expect(record['onBehalfOf'], 'Dr. Anirban Chatterjee');
    expect(record['presentRolls'], ['23ECE1001']);
    final view = PhoneAttendanceStore(restored).snapshot(cr.toLowerCase());
    final personal = view['personalViews'][cr.toLowerCase()];
    expect(personal['sessions'].single['absentRolls'], isEmpty);
    expect(personal['courses'].single['code'], 'EC351');
    expect(calls, 0);
  });

  test(
      'Local grants enforce identity, cohort, revocation, expiry and one submission',
      () async {
    final store = PhoneAttendanceStore(data);
    final body = {'date': day, 'cr_email': cr, 'active': true};
    await expectLater(
        store.mutate(cr, 'grant', 'EC351', body), throwsException);
    await expectLater(
        store.mutate(professor, 'grant', 'EC351',
            {...body, 'cr_email': 'other@nitgoa.ac.in'}),
        throwsException);
    await expectLater(
        store.mutate(
            professor, 'grant', 'EC351', {...body, 'date': '2020-01-01'}),
        throwsException);
    await store.mutate(professor, 'grant', 'EC351', body);
    final submit = {
      'date': day,
      'entries': {'23ECE1001': 'present', '23ECE1002': 'absent'},
      'version': 0
    };
    await expectLater(
        store.mutate('other@nitgoa.ac.in', 'attendance', 'EC351',
            {...submit, 'actor_email': cr}),
        throwsException);
    await expectLater(
        store.mutate(cr, 'attendance', 'EC351', {
          ...submit,
          'entries': {'23ECE1001': 'present'}
        }),
        throwsException);
    await store.mutate(professor, 'grant', 'EC351', {...body, 'active': false});
    await expectLater(
        store.mutate(cr, 'attendance', 'EC351', submit), throwsException);
    await store.mutate(professor, 'grant', 'EC351', body);
    await store.mutate(cr, 'attendance', 'EC351', submit);
    await expectLater(
        store.mutate(cr, 'attendance', 'EC351', {...submit, 'version': 1}),
        throwsException);
    await expectLater(store.mutate(professor, 'attendance', 'EC351', submit),
        throwsException);
    await store
        .mutate(professor, 'attendance', 'EC351', {...submit, 'version': 1});
    expect(data.attendanceSessions.single['version'], 2);
  });

  test('Verified identities resolve from the local moderator catalog', () {
    final faculty = LocalIdentityService.resolve(data,
        uid: 'verified', email: professor, name: 'Hackathon');
    expect(faculty.role, 'professor');
    expect(faculty.name, 'Dr. Anirban Chatterjee');
    final student = LocalIdentityService.resolve(data,
        uid: 'student', email: cr, name: 'Aarav');
    expect(student.role, 'cr');
    expect(student.rollNumber, '23ECE1001');
    expect(student.semester, 6);
    expect(
        LocalIdentityService.resolve(data,
                uid: 'other', email: 'other@nitgoa.ac.in', name: 'Other')
            .role,
        'student');
  });
}
