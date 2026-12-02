import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/providers/shared_attendance_provider.dart';
import 'package:attendance_system/services/api_service.dart';
import 'package:attendance_system/config/data_mode.dart';

Map<String, dynamic> snapshot({int version = 1, String name = 'Signals'}) => {
  'portalRole': 'admin', 'catalogVersion': version,
  'catalog': {
    'courses': [{'id': 'one', 'code': 'EC1', 'name': name, 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'id': 'two', 'code': 'EC1', 'name': 'Other class', 'branch': 'CSE', 'semester': 'VI Sem'}],
    'students': [{'id': 'student', 'roll': '23EC1', 'name': 'Student', 'email': '23ec1@nitgoa.ac.in'}],
    'professors': [], 'crs': [], 'mappings': {}, 'courseMappings': {},
    'enrollments': [{'studentId': 'student', 'courseId': 'one'}],
    'attendanceSessions': [{'id': 'session', 'courseId': 'one', 'courseCode': 'EC1', 'date': '2026-12-01',
      'timestamp': '2026-12-01T10:00:00', 'version': 1, 'presentRolls': ['23EC1'], 'absentRolls': []}],
  },
  'courses': [], 'crs': [], 'grants': [], 'requests': [], 'rosters': {}, 'sessions': [],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ModeratorDataProvider data;
  setUp(() {
    DataMode.cloudOverride = true;
    data = ModeratorDataProvider(cloud: true, persistLocal: false, seedDefaults: false, loadFromStorageOnStart: false);
    data.applyCloudSnapshot(snapshot());
  });
  tearDown(() { data.dispose(); DataMode.cloudOverride = null; });

  test('cloud enrollment and sessions distinguish reused course codes', () {
    expect(data.coursesForStudent(data.students.single).single['id'], 'one');
    expect(data.getStudentsForCourse('EC1', courseId: 'two'), isEmpty);
    expect(data.getSessionsForCourse('EC1', courseId: 'two'), isEmpty);
    data.ensureLocalDemoRoster(data.courses.last);
    expect(data.students.length, 1);
  });

  test('cloud login cannot reload local state or invent a student cohort', () async {
    await data.loadFromStorage();
    data.registerLocalStudent('23mce1032@nitgoa.ac.in', 'New student');
    expect(data.courses.map((c) => c['id']), ['one', 'two']);
    expect(data.students.length, 1);
    expect(data.students.single['id'], 'student');
  });

  test('admin changes persist through versioned SQL catalog endpoint', () async {
    ApiService.client = MockClient((request) async {
      expect(request.url.path, '/api/cloud-portals/catalog');
      final body = jsonDecode(request.body);
      expect(body['version'], 1);
      expect(body['catalog']['courses'][0]['id'], 'one');
      expect(body['catalog']['courses'][0]['name'], 'Updated');
      return http.Response(jsonEncode(snapshot(version: 2, name: 'Updated')), 200);
    });
    data.updateCourse('EC1', newCode: 'EC1', newName: 'Updated', newSemester: 'VI Sem', newType: 'Theory');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(data.cloudError, isNull);
    expect(data.cloudSaving, isFalse);
    expect(data.courses.first['name'], 'Updated');
  });

  test('failed saves retain edits until explicitly discarded', () async {
    ApiService.client = MockClient((_) async => http.Response('{"detail":"Catalog changed"}', 409));
    data.updateCourse('EC1', newCode: 'EC1', newName: 'Unsaved', newSemester: 'VI Sem', newType: 'Theory');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    data.applyCloudSnapshot(snapshot(version: 3));
    expect(data.courses.first['name'], 'Unsaved');
    expect(data.cloudError, contains('not been saved'));
    data.applyCloudSnapshot(snapshot(version: 3), force: true);
    expect(data.courses.first['name'], 'Signals');
  });

  test('cloud grants address the offering ID without a prior CR request', () async {
    final paths = <String>[];
    ApiService.client = MockClient((request) async {
      paths.add(request.url.path);
      return http.Response('{}', 200);
    });
    final shared = SharedAttendanceProvider(data);
    await shared.grant('one', '2026-12-02', 'cr@nitgoa.ac.in', true);
    expect(paths, ['/api/cloud-portals/one/grant']);
    shared.dispose();
  });
}
