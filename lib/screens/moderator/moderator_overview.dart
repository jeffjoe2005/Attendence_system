import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/data_mode.dart';
import '../../models/monitoring_data.dart';
import '../../providers/auth_provider.dart';
import '../../providers/moderator_data_provider.dart';
import '../../providers/shared_attendance_provider.dart';
import '../../services/phone_attendance_store.dart';

class ModeratorOverview extends StatefulWidget {
  const ModeratorOverview({super.key});
  @override
  State<ModeratorOverview> createState() => _ModeratorOverviewState();
}

class _ModeratorOverviewState extends State<ModeratorOverview> {
  static const purple = Color(0xFF6236D6), ink = Color(0xFF292443);
  String tab = 'Courses', query = '', branch = 'All branches';
  DateTimeRange? range;

  Map<String, dynamic>? source(BuildContext context) {
    final local = context.watch<ModeratorDataProvider>();
    final shared = context.watch<SharedAttendanceProvider?>();
    final auth = context.watch<AuthProvider>();
    return DataMode.phoneLocal
        ? PhoneAttendanceStore(local).snapshot(auth.userEmail)['overview']
            as Map<String, dynamic>?
        : shared?.overview;
  }

  List<Map<String, dynamic>> dated(Iterable<Map<String, dynamic>> sessions) =>
      sessions.where((s) {
        if (range == null) return true;
        final day = DateTime.tryParse('${s['date']}');
        return day != null &&
            !day.isBefore(range!.start) &&
            !day.isAfter(range!.end);
      }).toList();

  bool matches(Map row) =>
      row.values.join(' ').toLowerCase().contains(query.toLowerCase()) &&
      (branch == 'All branches' ||
          ModeratorDataProvider.normalizeBranch(
                  '${row['branch'] ?? row['department'] ?? ''}') ==
              branch);

  Widget tile(String title, String subtitle,
          {VoidCallback? onTap, Widget? trailing}) =>
      Card(
          elevation: 0,
          color: Colors.white,
          margin: const EdgeInsets.only(bottom: 8),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFE3DDF4))),
          child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              title: Text(title,
                  style:
                      const TextStyle(fontWeight: FontWeight.w700, color: ink)),
              subtitle: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(subtitle)),
              trailing: trailing ??
                  (onTap == null
                      ? null
                      : const Icon(Icons.chevron_right, color: purple)),
              onTap: onTap));

  void details(String title, Widget Function(MonitoringData) body) {
    showDialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
            insetPadding: const EdgeInsets.all(16),
            child: SizedBox(
                width: 820,
                child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(title,
                                    style: const TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.bold))),
                            IconButton(
                                tooltip: 'Close',
                                onPressed: () => Navigator.pop(dialogContext),
                                icon: const Icon(Icons.close))
                          ]),
                          const Text('Read only',
                              style: TextStyle(color: purple)),
                          const SizedBox(height: 16),
                          Flexible(child: SingleChildScrollView(
                              child: Builder(builder: (context) {
                            final raw = source(context);
                            return raw == null
                                ? const Text('Reconnect to view records.')
                                : body(MonitoringData(raw));
                          }))),
                        ])))));
  }

  void openSession(Map session) =>
      details('Attendance · ${session['date']}', (data) {
        final current =
            data.sessions.where((s) => s['id'] == session['id']).firstOrNull ??
                session;
        final present = (current['presentRolls'] as List? ?? []),
            absent = (current['absentRolls'] as List? ?? []);
        final rolls = {...present, ...absent}.toList()
          ..sort((a, b) => '$a'.compareTo('$b'));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              '${current['courseCode']} · Lecture ${current['lectureNumber'] ?? 1}\nSubmitted by ${current['markedByName'] ?? current['markedBy'] ?? 'Professor'} (${current['markedByRole'] ?? 'professor'})'),
          if (current['lastCorrectedBy'] != null)
            Text('Last corrected by ${current['lastCorrectedBy']}'),
          const SizedBox(height: 16),
          for (final roll in rolls)
            tile(
                '${data.students.where((s) => s['roll'] == roll).firstOrNull?['name'] ?? roll}',
                '$roll',
                trailing: Text(present.contains(roll) ? 'Present' : 'Absent',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: present.contains(roll)
                            ? Colors.green.shade800
                            : Colors.red.shade800))),
          if (rolls.isEmpty) const Text('No attendance entries.'),
        ]);
      });

  void openCourse(Map course) =>
      details('${course['code']} · ${course['name']}', (data) {
        final sessions = dated(data.sessionsFor(course));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              '${data.professor(course)}\n${course['branch']} · ${course['semester']}\n${sessions.length} classes taken · ${MonitoringData.percentage(sessions)} attendance'),
          const SizedBox(height: 18),
          const Text('Submitted attendance',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          for (final session in sessions)
            tile(
                '${session['date']} · Lecture ${session['lectureNumber'] ?? 1}',
                '${MonitoringData.present(session)} present · ${MonitoringData.absent(session)} absent\nBy ${session['markedByName'] ?? session['markedBy'] ?? 'Professor'}',
                onTap: () => openSession(session)),
          if (sessions.isEmpty)
            const Text('No submitted classes in this date range.'),
          const SizedBox(height: 18),
          const Text('Class roster',
              style: TextStyle(fontWeight: FontWeight.bold)),
          for (final student in data.roster(course))
            tile('${student['name']}',
                '${student['roll']}\n${MonitoringData.studentSummary(sessions, '${student['roll']}')}',
                onTap: () => openStudent(student)),
        ]);
      });

  void openStudent(Map student) => details(
      '${student['name']} · ${student['roll']}',
      (data) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${student['branch']} · ${student['semester']}\n${student['email'] ?? ''}'),
            const SizedBox(height: 16),
            const Text('Allocated courses',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final course in data.coursesFor(student))
              tile('${course['code']} · ${course['name']}',
                  '${data.professor(course)}\n${MonitoringData.studentSummary(dated(data.sessionsFor(course)), '${student['roll']}')}',
                  onTap: () => openCourse(course)),
          ]));

  @override
  Widget build(BuildContext context) {
    final raw = source(context),
        shared = context.watch<SharedAttendanceProvider?>();
    final data = MonitoringData(raw ?? {});
    final courses = data.courses
        .where((c) => branch == 'All branches' || c['branch'] == branch)
        .toList();
    final codes = courses.map((c) => c['code']).toSet();
    final sessions =
        dated(data.sessions.where((s) => codes.contains(s['courseCode'])));
    final branches =
        {'All branches', ...data.courses.map((c) => '${c['branch']}')}.toList();
    return Scaffold(
        backgroundColor: const Color(0xFFF7F5FF),
        appBar: AppBar(
            backgroundColor: ink,
            foregroundColor: Colors.white,
            title: const Text('Moderator Portal',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            actions: [
              IconButton(
                  tooltip: 'Refresh',
                  onPressed: () async {
                    await shared?.refresh();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.refresh)),
              IconButton(
                  tooltip: 'Logout',
                  onPressed: () => context.read<AuthProvider>().signOut(),
                  icon: const Icon(Icons.logout)),
            ]),
        body: raw == null
            ? Center(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(shared?.error ?? 'Loading the app overview…')))
            : ListView(padding: const EdgeInsets.all(20), children: [
                const Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Campus overview',
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              color: ink)),
                      Chip(
                          avatar: Icon(Icons.visibility_outlined,
                              size: 18, color: purple),
                          label: Text('Read only'))
                    ]),
                const Text(
                    'View classes, attendance, allocations and CR activity across all portals.'),
                if (!DataMode.phoneLocal && !(shared?.connected ?? false))
                  Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                          '${shared?.error ?? 'Reconnecting…'} Showing last received records.')),
                const SizedBox(height: 20),
                Wrap(spacing: 12, runSpacing: 12, children: [
                  for (final stat in {
                    'Courses': courses.length.toString(),
                    'Students': data.students
                        .where((s) =>
                            branch == 'All branches' || s['branch'] == branch)
                        .length
                        .toString(),
                    'Classes taken': sessions.length.toString(),
                    'Attendance': MonitoringData.percentage(sessions)
                  }.entries)
                    Container(
                        width: 155,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                            color: const Color(0xFFEDE7FE),
                            borderRadius: BorderRadius.circular(16)),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(stat.value,
                                  style: const TextStyle(
                                      fontSize: 27,
                                      fontWeight: FontWeight.bold,
                                      color: purple)),
                              Text(stat.key)
                            ])),
                ]),
                const SizedBox(height: 18),
                Wrap(spacing: 12, runSpacing: 8, children: [
                  DropdownButton<String>(
                      value:
                          branches.contains(branch) ? branch : 'All branches',
                      items: branches
                          .map(
                              (b) => DropdownMenuItem(value: b, child: Text(b)))
                          .toList(),
                      onChanged: (v) => setState(() => branch = v!)),
                  OutlinedButton.icon(
                      icon: const Icon(Icons.date_range),
                      label: Text(range == null
                          ? 'All dates'
                          : '${range!.start.toString().split(' ').first} – ${range!.end.toString().split(' ').first}'),
                      onPressed: () async {
                        final value = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                            initialDateRange: range);
                        if (value != null && mounted) {
                          setState(() => range = value);
                        }
                      }),
                  if (range != null)
                    TextButton(
                        onPressed: () => setState(() => range = null),
                        child: const Text('Clear dates')),
                ]),
                const SizedBox(height: 12),
                TextField(
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search courses, people or activity',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder()),
                    onChanged: (v) => setState(() => query = v)),
                const SizedBox(height: 16),
                Wrap(spacing: 8, children: [
                  for (final name in [
                    'Courses',
                    'Students',
                    'Faculty',
                    'CR Activity'
                  ])
                    ChoiceChip(
                        label: Text(name),
                        selected: tab == name,
                        onSelected: (_) => setState(() => tab = name))
                ]),
                const SizedBox(height: 16),
                ...content(data),
              ]));
  }

  List<Widget> content(MonitoringData data) {
    final widgets = <Widget>[];
    if (tab == 'Courses') {
      for (final c in data.courses
          .where((c) => matches({...c, 'professor': data.professor(c)}))) {
        final sessions = dated(data.sessionsFor(c));
        widgets.add(tile('${c['code']} · ${c['name']}',
            '${c['branch']} · ${c['semester']} · ${data.professor(c)}\n${sessions.length} classes taken · ${MonitoringData.percentage(sessions)} attendance · ${data.roster(c).length} students',
            onTap: () => openCourse(c)));
      }
    } else if (tab == 'Students') {
      for (final s in data.students.where(matches)) {
        widgets.add(tile('${s['name']} · ${s['roll']}',
            '${s['branch']} · ${s['semester']} · ${data.coursesFor(s).length} courses',
            onTap: () => openStudent(s)));
      }
    } else if (tab == 'Faculty') {
      for (final f in data.faculty.where(matches)) {
        final courses = data.courses
            .where((c) => data.professor(c).split(',').any((name) =>
                name.trim().toLowerCase() ==
                '${f['name']}'.trim().toLowerCase()))
            .toList();
        widgets.add(tile('${f['name']}',
            '${f['email']}\n${courses.length} assigned courses · ${dated(courses.expand(data.sessionsFor)).length} classes taken',
            onTap: () => details(
                '${f['name']}',
                (fresh) => Column(children: [
                      for (final c in fresh.courses.where((c) => fresh
                          .professor(c)
                          .split(',')
                          .any((name) =>
                              name.trim().toLowerCase() ==
                              '${f['name']}'.trim().toLowerCase())))
                        tile('${c['code']} · ${c['name']}',
                            '${dated(fresh.sessionsFor(c)).length} classes taken',
                            onTap: () => openCourse(c))
                    ]))));
      }
    } else {
      widgets.add(const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text('Registered class representatives',
              style: TextStyle(fontWeight: FontWeight.bold))));
      for (final cr in data.crs.where(matches)) {
        widgets.add(tile('${cr['name']}',
            '${cr['email']}\n${cr['branch']} · ${cr['semester']}'));
      }
      widgets.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('Attendance access & requests',
              style: TextStyle(fontWeight: FontWeight.bold))));
      var activityCount = 0;
      for (final key in ['grants', 'requests']) {
        for (final item in dated(data.rows(key))) {
          final course = data.courses
              .where((c) => c['code'] == item['courseCode'])
              .firstOrNull;
          if (!matches({...?course, ...item})) continue;
          activityCount++;
          final status = key == 'requests'
              ? item['status']
              : item['submitted'] == true
                  ? 'Submitted'
                  : item['active'] == true
                      ? 'Active'
                      : 'Inactive / expired';
          widgets.add(tile(
              '${item['courseCode']} · ${key == 'grants' ? 'Access' : 'Request'} · $status',
              '${item['date']} · ${item['name'] ?? item['email']}\n${item['email']}${item['grantedBy'] == null ? '' : '\nGranted by ${item['grantedBy']}'}'));
        }
      }
      if (activityCount == 0) {
        widgets
            .add(const Text('No attendance access or requests in this view.'));
      }
    }
    return widgets.isEmpty
        ? [
            const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No records match these filters.'))
          ]
        : widgets;
  }
}
