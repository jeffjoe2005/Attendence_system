import '../providers/moderator_data_provider.dart';

/// Read-only projection of the shared catalog and submitted attendance.
class MonitoringData {
  MonitoringData(this.source);
  final Map<String, dynamic> source;
  List<Map<String, dynamic>> rows(String key) => [
        for (final row in source[key] as List? ?? [])
          Map<String, dynamic>.from(row as Map)
      ];
  List<Map<String, dynamic>> get courses => rows('courses');
  List<Map<String, dynamic>> get students => rows('students');
  List<Map<String, dynamic>> get faculty => rows('professors');
  List<Map<String, dynamic>> get crs => rows('crs');
  List<Map<String, dynamic>> get sessions => rows('attendanceSessions');
  String professor(Map course) =>
      '${(source['courseMappings'] as Map? ?? {})[course['id']] ?? (source['mappings'] as Map? ?? {})[course['code']] ?? 'Unassigned'}';
  List<Map<String, dynamic>> sessionsFor(Map course) =>
      sessions.where((s) => course['id'] != null ? s['courseId'] == course['id'] : s['courseCode'] == course['code']).toList()
        ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
  List<Map<String, dynamic>> coursesFor(Map student) => courses
      .where((c) =>
          source['enrollments'] is List ? rows('enrollments').any((e) => e['courseId'] == c['id'] && e['studentId'] == student['id']) : ModeratorDataProvider.sameClass(c, student) ||
          c['branch'] == 'General' &&
              ModeratorDataProvider.normalizeSemester('${c['semester']}') ==
                  ModeratorDataProvider.normalizeSemester(
                      '${student['semester']}'))
      .toList();
  List<Map<String, dynamic>> roster(Map course) => students
      .where((s) => source['enrollments'] is List ? rows('enrollments').any((e) => e['courseId'] == course['id'] && e['studentId'] == s['id']) : ModeratorDataProvider.sameClass(s, course))
      .toList();
  static int present(Map session) =>
      (session['presentRolls'] as List? ?? []).length;
  static int absent(Map session) =>
      (session['absentRolls'] as List? ?? []).length;
  static String percentage(Iterable<Map> sessions) {
    var p = 0, total = 0;
    for (final session in sessions) {
      p += present(session);
      total += present(session) + absent(session);
    }
    return total == 0 ? '—' : '${(p * 100 / total).toStringAsFixed(1)}%';
  }

  static String studentSummary(Iterable<Map> sessions, String roll) {
    final p = sessions
        .where((s) => (s['presentRolls'] as List? ?? []).contains(roll))
        .length;
    final a = sessions
        .where((s) => (s['absentRolls'] as List? ?? []).contains(roll))
        .length;
    return '$p present · $a absent · ${p + a == 0 ? '—' : '${(p * 100 / (p + a)).toStringAsFixed(1)}%'}';
  }
}
