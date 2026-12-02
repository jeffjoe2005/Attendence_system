import 'dart:convert';
import '../providers/moderator_data_provider.dart';
import 'local_storage_service.dart';

/// Device-only equivalent of the delegation API. No network calls or sync queue.
class PhoneAttendanceStore {
  PhoneAttendanceStore(this.data);
  final ModeratorDataProvider data;
  bool _saving = false;
  static const storageKey = 'phone_delegation_v1';
  String get today => DateTime.now().toIso8601String().split('T').first;
  String _email(String value) => value.trim().toLowerCase();
  String _semester(String? value) {
    const roman = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII'];
    final text = (value ?? '').trim().toUpperCase();
    for (var i = 0; i < roman.length; i++) {
      if ([
        roman[i],
        '${roman[i]} SEM',
        '${i + 1}',
        'SEM ${i + 1}',
        'SEMESTER ${i + 1}'
      ].contains(text)) {
        return '${i + 1}';
      }
    }
    return text;
  }

  bool _cohort(Map a, Map b) => ModeratorDataProvider.sameClass(a, b);
  bool _admin(String account) =>
      ['developer', 'admin'].contains(data.portalRoleForEmail(account));
  bool _manager(String account, String code) {
    if (data.portalRoleForEmail(account) == 'moderator') return false;
    if (_admin(account)) return true;
    final faculty = data.resolveLocalProfessor(account);
    final name = faculty == null ? null : data.getProfessorNameByEmail(faculty);
    return name != null &&
        (data.getProfessorForCourse(code) ?? '')
            .split(',')
            .any((n) => n.trim().toLowerCase() == name.trim().toLowerCase());
  }

  Map<String, String> _course(String code) {
    final matches = data.courses.where((c) => c['code'] == code).toList();
    if (matches.length != 1) throw Exception('Course not found or ambiguous.');
    return matches.single;
  }

  Map<String, String>? _cr(String account, Map course) => data.crs
      .where((c) =>
          _email(c['email'] ?? '') == _email(account) && _cohort(c, course))
      .firstOrNull;
  List<Map<String, String>> _roster(Map course) =>
      data.students.where((s) => _cohort(s, course)).toList();
  List<Map<String, String>> _coursesFor(Map student) => data.courses
      .where((c) =>
          _cohort(c, student) ||
          c['branch'] == 'General' &&
              _semester(c['semester']) == _semester(student['semester']))
      .map((c) => {
            ...c,
            'professor': data.getProfessorForCourse(c['code']!) ?? 'Unassigned'
          })
      .toList();
  Map<String, dynamic> _state() => Map<String, dynamic>.from(jsonDecode(
      jsonEncode(data.localAttendanceTools[storageKey] ??
          {'grants': {}, 'requests': {}})));
  bool _valid(Map? grant, Map course) =>
      grant != null &&
      grant['active'] == true &&
      grant['date'] == today &&
      _cr(grant['email'], course) != null &&
      grant['assignment'] == (data.getProfessorForCourse(course['code']) ?? '');
  Map<String, dynamic>? _session(String code, String day) => data
      .attendanceSessions
      .where((s) =>
          s['courseCode'] == code &&
          s['date'] == day &&
          s['lectureNumber'] == 1)
      .firstOrNull;

  Map<String, dynamic> snapshot(String identity) {
    final account = _email(identity), state = _state();
    final ownCRs = data.crs
        .where((c) => _admin(account) || _email(c['email'] ?? '') == account)
        .toList();
    final courses = data.courses
        .where((c) =>
            _manager(account, c['code']!) || ownCRs.any((cr) => _cohort(cr, c)))
        .toList();
    final codes = courses.map((c) => c['code']).toSet();
    final grants = [
      for (final raw in (state['grants'] as Map).values)
        if (codes.contains(raw['courseCode']) &&
            (_manager(account, raw['courseCode']) || raw['email'] == account))
          {
            ...Map<String, dynamic>.from(raw),
            'active': _valid(raw, _course(raw['courseCode']))
          }
    ];
    return {
      'portalRole': data.portalRoleForEmail(account),
      if (_admin(account) || data.portalRoleForEmail(account) == 'moderator')
        'overview': {
          ...data.toJson(),
          'grants': [
            for (final g in (state['grants'] as Map).values)
              {
                ...Map<String, dynamic>.from(g),
                'active': data.courses
                    .any((c) => c['code'] == g['courseCode'] && _valid(g, c))
              }
          ],
          'requests': (state['requests'] as Map).values.toList()
        },
      'courses': [
        for (final c in courses)
          {
            ...c,
            'professor': data.getProfessorForCourse(c['code']!) ?? 'Unassigned',
            'studentCount': '${_roster(c).length}'
          }
      ],
      'crs': [
        for (final cr in data.crs)
          if (_email(cr['email'] ?? '') == account ||
              courses
                  .any((c) => _manager(account, c['code']!) && _cohort(cr, c)))
            cr
      ],
      'grants': grants,
      'requests': [
        for (final r in (state['requests'] as Map).values)
          if (codes.contains(r['courseCode']) &&
              (_manager(account, r['courseCode']) || r['email'] == account))
            r
      ],
      // Records already live in the same local store; do not reapply or leak them.
      'sessions': <dynamic>[],
      'rosters': {
        for (final c in courses)
          if (_manager(account, c['code']!) ||
              grants.any((g) =>
                  g['courseCode'] == c['code'] &&
                  g['active'] == true &&
                  g['email'] == account))
            c['code']!: _roster(c)
      },
      'classStudents': [
        for (final s in data.students)
          if (ownCRs.any((cr) => _cohort(s, cr)))
            {...s, 'courses': _coursesFor(s)}
      ],
      'personalViews': {
        for (final cr in ownCRs) cr['email']!: _personalView(cr)
      },
    };
  }

  Map<String, dynamic> _personalView(Map<String, String> cr) {
    final account = _email(cr['email']!);
    final student = data.students
        .where((s) =>
            _cohort(s, cr) &&
            (_email(s['email'] ?? '') == account ||
                (s['roll'] ?? '').toLowerCase() == account.split('@').first))
        .firstOrNull;
    final roll = student?['roll'];
    final sessions = [
      for (final s in data.attendanceSessions)
        if (roll != null &&
            ((s['presentRolls'] as List).contains(roll) ||
                (s['absentRolls'] as List).contains(roll)))
          {
            ...s,
            'presentRolls': [
              (s['presentRolls'] as List).contains(roll) ? roll : null
            ].whereType<String>().toList(),
            'absentRolls': [
              (s['absentRolls'] as List).contains(roll) ? roll : null
            ].whereType<String>().toList(),
            'totalStudents': 1
          }
    ];
    return {
      'profile': student ?? {...cr, 'roll': ''},
      'courses': _coursesFor(cr),
      'sessions': sessions
    };
  }

  Future<void> mutate(String identity, String action, String code,
      Map<String, dynamic> body) async {
    if (data.portalRoleForEmail(identity) == 'moderator') {
      throw Exception('Moderator access is view-only.');
    }
    if (_saving) throw Exception('A save is in progress. Please retry.');
    _saving = true;
    try {
      final account = _email(identity),
          state = _state(),
          course = _course(code);
      final day = body['date'] as String;
      final actor = _email(body['actor_email'] as String? ?? account);
      if (actor != account && !_admin(account)) {
        throw Exception('You cannot act as another account.');
      }
      final key = '$code:$day';
      final grants = state['grants'] as Map,
          requests = state['requests'] as Map;
      final existing = _session(code, day);
      Map<String, dynamic>? record;
      if (action == 'request') {
        final cr = _cr(actor, course);
        if (cr == null || day != today) {
          throw Exception(
              'Only the class CR can request attendance for today.');
        }
        if (existing != null) throw Exception('Attendance already submitted.');
        requests['$key:$actor'] = {
          'courseCode': code,
          'date': day,
          'email': actor,
          'name': cr['name'],
          'status': 'pending'
        };
      } else if (action == 'grant') {
        if (!_manager(account, code)) {
          throw Exception('Only the assigned professor can grant access.');
        }
        final cr = _cr(body['cr_email'], course);
        if (cr == null) {
          throw Exception(
              'Register a CR for this class in the Admin Portal.');
        }
        if (day != today) {
          throw Exception('Access can only be granted for today.');
        }
        if (body['active'] == true && existing != null) {
          throw Exception('Attendance already submitted.');
        }
        grants[key] = {
          'courseCode': code,
          'date': day,
          'email': _email(cr['email']!),
          'name': cr['name'],
          'active': body['active'],
          'grantedBy': account,
          'assignment': data.getProfessorForCourse(code) ?? ''
        };
        for (final r in requests.values) {
          if (r['courseCode'] == code && r['date'] == day) {
            r['status'] = body['active'] == true && r['email'] == cr['email']
                ? 'granted'
                : 'revoked';
          }
        }
      } else if (action == 'correction') {
        if (!_manager(account, code) || actor != account) {
          throw Exception(
              'Only the assigned professor can correct attendance.');
        }
        final saved = data.attendanceSessions
            .where((s) =>
                s['id'] == body['session_id'] &&
                s['courseCode'] == code &&
                s['date'] == day)
            .firstOrNull;
        if (saved == null) {
          throw Exception(
              'Attendance record no longer exists. Refresh and retry.');
        }
        if (day.compareTo(today) > 0) {
          throw Exception('Cannot edit a future date.');
        }
        final version = saved['version'] as int? ?? 0;
        if (body['version'] != version) {
          throw Exception(
              'Attendance changed. Refresh and retry your correction.');
        }
        final roll = body['roll'] as String;
        final present = List<String>.from(saved['presentRolls']);
        final absent = List<String>.from(saved['absentRolls']);
        if (!present.contains(roll) && !absent.contains(roll)) {
          throw Exception(
              'This student has no attendance entry for this session.');
        }
        if (!['present', 'absent'].contains(body['status'])) {
          throw Exception('Choose Present or Absent.');
        }
        present.removeWhere((r) => r == roll);
        absent.removeWhere((r) => r == roll);
        (body['status'] == 'present' ? present : absent).add(roll);
        record = {
          ...saved,
          'presentRolls': present,
          'absentRolls': absent,
          'version': version + 1,
          'timestamp': DateTime.now().toIso8601String(),
          'lastCorrectedBy': account,
          'lastCorrectedRoll': roll
        };
      } else if (action == 'attendance') {
        final asCR = actor != account || !_manager(account, code)
            ? _cr(actor, course)
            : null;
        final manager = _manager(account, code) && asCR == null;
        if (!manager) {
          if (asCR == null ||
              !_valid(grants[key], course) ||
              grants[key]['email'] != actor ||
              day != today) {
            throw Exception(
                'Permission expired or was revoked. Ask the professor for access.');
          }
          if (existing != null) {
            throw Exception(
                'Only the professor can correct submitted attendance.');
          }
        }
        if (day.compareTo(today) > 0) {
          throw Exception('Cannot submit for a future date.');
        }
        final version = existing?['version'] as int? ?? 0;
        if (body['version'] != version) {
          throw Exception('Attendance changed. Refresh before saving.');
        }
        final entries = Map<String, String>.from(body['entries']);
        final rolls = _roster(course).map((s) => s['roll']!).toSet();
        if (rolls.isEmpty ||
            entries.length != rolls.length ||
            !rolls.containsAll(entries.keys) ||
            entries.values.any((v) => v != 'present' && v != 'absent')) {
          throw Exception('Refresh the class roster and mark every student.');
        }
        record = {
          'id': 'att_${code}_${day}_1',
          'courseCode': code,
          'date': day,
          'lectureNumber': 1,
          'markedBy': actor,
          'markedByName': asCR?['name'] ??
              data.getProfessorNameByEmail(
                  data.resolveLocalProfessor(account) ?? account) ??
              account,
          'markedByRole': asCR != null ? 'cr' : 'professor',
          'onBehalfOf': data.getProfessorForCourse(code) ?? '',
          'presentRolls':
              entries.keys.where((r) => entries[r] == 'present').toList(),
          'absentRolls':
              entries.keys.where((r) => entries[r] == 'absent').toList(),
          'totalStudents': rolls.length,
          'version': version + 1,
          'timestamp': DateTime.now().toIso8601String()
        };
        if (grants[key] != null) {
          grants[key]['active'] = false;
          grants[key]['submitted'] = true;
        }
        for (final r in requests.values) {
          if (r['courseCode'] == code && r['date'] == day) {
            r['status'] = 'submitted';
          }
        }
      } else {
        throw ArgumentError('Unknown attendance action');
      }
      final next =
          Map<String, dynamic>.from(jsonDecode(jsonEncode(data.toJson())));
      next['localAttendanceTools'][storageKey] = state;
      if (record != null) {
        (next['attendanceSessions'] as List)
            .removeWhere((s) => s['id'] == record!['id']);
        (next['attendanceSessions'] as List).add(record);
      }
      // Commit permissions and the submitted session together before reporting success.
      if (data.persistLocal && !await LocalStorageService.saveState(next)) {
        throw Exception('Could not save on this device. Please retry.');
      }
      data.applyPhoneSnapshot(next);
    } finally {
      _saving = false;
    }
  }
}
