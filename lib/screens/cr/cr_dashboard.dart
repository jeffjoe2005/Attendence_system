import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/moderator_data_provider.dart';
import '../../providers/shared_attendance_provider.dart';
import '../teacher/local_professor_portal.dart';
import '../student/student_dashboard.dart';

const _purple = Color(0xFF6428E8);
const _ink = Color(0xFF171239);
const _border = Color(0xFFE1DCF3);

class CRDashboard extends StatefulWidget {
  const CRDashboard({super.key});
  @override
  State<CRDashboard> createState() => _CRDashboardState();
}

class _CRDashboardState extends State<CRDashboard> {
  String? _previewEmail;
  int _page = 0;
  bool _requesting = false;
  bool _studentView = false;
  String _studentSearch = '';
  String? _courseFilter;
  final _scaffold = GlobalKey<ScaffoldState>();
  String get today => DateFormat('yyyy-MM-dd').format(DateTime.now());

  Widget _card(Widget child, {Color color = Colors.white}) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: color,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 3))
            ]),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final local = context.watch<ModeratorDataProvider>();
    final shared = context.watch<SharedAttendanceProvider>();
    final developer = auth.userRole == 'developer';
    final crs = shared.connected ? shared.crs : local.crs;
    final selected = developer
        ? (_previewEmail ??
            crs
                .where((c) => c['email'] == 'demo.cr.ece6@nitgoa.ac.in')
                .firstOrNull?['email'] ??
            crs.firstOrNull?['email'] ??
            '')
        : auth.userEmail.toLowerCase();
    final cr = crs.where((c) => c['email'] == selected).firstOrNull;
    final courses = shared.courses
        .where((c) => cr != null && ModeratorDataProvider.sameClass(c, cr))
        .toList();
    final grants = shared.grants
        .where((g) =>
            g['email'] == selected &&
            g['date'] == today &&
            g['active'] == true &&
            courses.any((c) => local.cloud ? c['id'] == g['courseId'] : c['code'] == g['courseCode']))
        .toList();
    final requests = shared.requests
        .where((r) => r['email'] == selected)
        .toList()
      ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final classmates = shared.classStudents
        .where((s) => cr != null && ModeratorDataProvider.sameClass(s, cr))
        .toList();
    if (_studentView) return _studentShell(auth, cr, selected, shared, wide);
    return Scaffold(
      key: _scaffold,
      backgroundColor: const Color(0xFFF8F7FD),
      drawer: wide ? null : Drawer(child: _sidebar(auth)),
      appBar: wide
          ? null
          : AppBar(
              title: const Text('CR Portal'),
              backgroundColor: const Color(0xFF3B2D60),
              foregroundColor: Colors.white),
      body: Row(children: [
        if (wide) SizedBox(width: 215, child: _sidebar(auth)),
        Expanded(
            child: RefreshIndicator(
                onRefresh: shared.refresh,
                child: ListView(
                    padding: EdgeInsets.all(wide ? 28 : 16),
                    children: [
                      _header(cr, auth),
                      if (developer)
                        Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: DropdownButtonFormField<String>(
                                key: ValueKey(selected),
                                initialValue: cr == null ? null : selected,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                    labelText:
                                        'Developer preview · registered CR'),
                                items: crs
                                    .map((c) => DropdownMenuItem(
                                        value: c['email'],
                                        child: Text(
                                            '${c['name']} · ${c['branch']} ${c['semester']}')))
                                    .toList(),
                                onChanged: (value) =>
                                    setState(() => _previewEmail = value))),
                      const SizedBox(height: 28),
                      if (shared.error != null)
                        _card(Row(children: [
                          Expanded(child: Text(shared.error!)),
                          TextButton(
                              onPressed: shared.refresh,
                              child: const Text('Retry'))
                        ])),
                      if (cr == null)
                        _card(const Text(
                            'Your account is not registered as a class representative. Ask the admin to assign your branch and semester.')),
                      if (_page == 0) ...[
                        _card(
                            const Row(children: [
                              Icon(Icons.groups, color: _purple, size: 34),
                              SizedBox(width: 16),
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text('CR Dashboard',
                                        style: TextStyle(
                                            fontSize: 22,
                                            fontWeight: FontWeight.w800,
                                            color: _ink)),
                                    SizedBox(height: 6),
                                    Text(
                                        'Manage class-level academic activities.'),
                                  ]))
                            ]),
                            color: const Color(0xFFEEE8FF)),
                        const SizedBox(height: 18),
                        if (grants.isEmpty)
                          _card(
                              Wrap(
                                  spacing: 24,
                                  runSpacing: 16,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Icon(Icons.calendar_month,
                                        color: _purple, size: 36),
                                    const SizedBox(
                                        width: 270,
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text('Attendance',
                                                  style: TextStyle(
                                                      fontSize: 19,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: _ink)),
                                              SizedBox(height: 8),
                                              Text(
                                                  'Request permission from the course professor to take attendance for today.'),
                                            ])),
                                    FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                            backgroundColor: _purple),
                                        onPressed: !shared.connected ||
                                                courses.isEmpty ||
                                                _requesting
                                            ? null
                                            : () => _request(courses, selected),
                                        icon: const Icon(Icons.send_outlined),
                                        label:
                                            const Text('Request Attendance')),
                                  ]),
                              color: const Color(0xFFF0EAFF)),
                        for (final grant in grants)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _card(
                                  Wrap(
                                      spacing: 20,
                                      runSpacing: 16,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        const Icon(Icons.check_circle,
                                            color: Color(0xFF16AF74), size: 38),
                                        SizedBox(
                                            width: 280,
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                      'Attendance Request Granted!',
                                                      style: TextStyle(
                                                          fontSize: 19,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: _ink)),
                                                  const SizedBox(height: 8),
                                                  Text(
                                                      'You are authorized to take attendance for ${grant['courseCode']} on $today.'),
                                                ])),
                                        FilledButton.icon(
                                            style: FilledButton.styleFrom(
                                                backgroundColor: _purple),
                                            onPressed: shared.connected
                                                ? () => _open(
                                                    courses.firstWhere((c) => local.cloud ? c['id'] == grant['courseId'] : c['code'] == grant['courseCode']),
                                                    selected,
                                                    cr!['name']!)
                                                : null,
                                            icon:
                                                const Icon(Icons.arrow_forward),
                                            label:
                                                const Text('Take Attendance')),
                                      ]),
                                  color: const Color(0xFFEAFBF1))),
                        const SizedBox(height: 24),
                      ],
                      if (_page == 0)
                        _card(Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Icon(Icons.menu_book, color: _ink),
                                    const Text('Course Allocation (Class View)',
                                        style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.w800,
                                            color: _ink)),
                                    Text(
                                        '${cr?['branch'] ?? ''} · ${cr?['semester'] ?? ''}')
                                  ]),
                              const SizedBox(height: 20),
                              LayoutBuilder(
                                  builder: (_, bounds) => SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                              minWidth: bounds.maxWidth),
                                          child: DataTable(
                                            headingRowColor:
                                                const WidgetStatePropertyAll(
                                                    Color(0xFFF3F0FA)),
                                            columnSpacing: 24,
                                            columns: const [
                                              DataColumn(
                                                  label: Text('Course Code')),
                                              DataColumn(
                                                  label: Text('Course Name')),
                                              DataColumn(
                                                  label: Text('Professor')),
                                              DataColumn(
                                                  label: Text('Students'))
                                            ],
                                            rows: courses
                                                .map((c) => DataRow(cells: [
                                                      DataCell(
                                                          Text(c['code']!)),
                                                      DataCell(
                                                          Text(c['name']!)),
                                                      DataCell(Text(
                                                          c['professor'] ??
                                                              'Unassigned')),
                                                      DataCell(TextButton(
                                                          onPressed: () =>
                                                              setState(() {
                                                                _page = 1;
                                                                _courseFilter =
                                                                    c['code'];
                                                              }),
                                                          child: Text(
                                                              c['studentCount'] ??
                                                                  '0')))
                                                    ]))
                                                .toList(),
                                          )))),
                              if (courses.isEmpty)
                                const Padding(
                                    padding: EdgeInsets.all(20),
                                    child: Text(
                                        'No course allocations available for this class.')),
                            ])),
                      if (_page != 2) ...[
                        const SizedBox(height: 20),
                        _classRoster(classmates)
                      ],
                      if (_page == 2)
                        _card(Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Attendance Requests',
                                  style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: _ink)),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                  onPressed: !shared.connected ||
                                          courses.isEmpty ||
                                          _requesting
                                      ? null
                                      : () => _request(courses, selected),
                                  icon: const Icon(Icons.send_outlined),
                                  label: const Text('Request Attendance')),
                              if (requests.isEmpty)
                                const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 20),
                                    child: Text('No attendance requests yet.')),
                              for (final request in requests)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                      '${request['courseCode']} · ${request['date']}'),
                                  subtitle: Text(request['date'] != today &&
                                          request['status'] != 'submitted'
                                      ? 'Expired'
                                      : '${request['status']}'),
                                ),
                            ])),
                    ]))),
      ]),
    );
  }

  Widget _viewSwitch({bool sidebar = false}) =>
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final student in sidebar ? [true, false] : [false, true])
          ChoiceChip(
            key: ValueKey(
                '${sidebar ? 'sidebar' : 'header'}-view-${student ? 'student' : 'cr'}'),
            avatar: sidebar
                ? null
                : Icon(student ? Icons.person_outline : Icons.school_outlined,
                    size: 16,
                    color: _studentView == student ? Colors.white : _ink),
            label: Text(student ? 'Student' : 'CR'),
            showCheckmark: false,
            selected: _studentView == student,
            selectedColor: _purple,
            backgroundColor: Colors.white,
            labelStyle: TextStyle(
                color: _studentView == student ? Colors.white : _ink,
                fontWeight: FontWeight.w600),
            onSelected: (_) {
              setState(() => _studentView = student);
              _scaffold.currentState?.closeDrawer();
            },
          ),
      ]);

  Widget _header(Map<String, String>? cr, AuthProvider auth) =>
      LayoutBuilder(builder: (_, bounds) {
        final greeting =
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Welcome, ${cr?['name'] ?? auth.userName}',
              style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w800, color: _ink)),
          const SizedBox(height: 5),
          Text('${cr?['branch'] ?? ''} · ${cr?['semester'] ?? ''}',
              style: const TextStyle(color: _ink)),
        ]);
        return bounds.maxWidth < 600
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [greeting, const SizedBox(height: 14), _viewSwitch()])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: greeting),
                const SizedBox(width: 16),
                _viewSwitch()
              ]);
      });

  Map<String, String> _stringMap(Map value) =>
      {for (final e in value.entries) '${e.key}': '${e.value ?? ''}'};

  Widget _studentShell(AuthProvider auth, Map<String, String>? cr,
      String selected, SharedAttendanceProvider shared, bool wide) {
    final view = shared.personalViews[selected] as Map?;
    final profile = view == null
        ? {...?cr, 'roll': ''}
        : _stringMap(view['profile'] as Map);
    final courses = [
      for (final c in view?['courses'] as List? ?? []) _stringMap(c as Map)
    ];
    final sessions = [
      for (final s in view?['sessions'] as List? ?? [])
        Map<String, dynamic>.from(s as Map)
    ];
    return Scaffold(
      key: _scaffold,
      backgroundColor: const Color(0xFFF8F7FD),
      drawer: wide ? null : Drawer(child: _sidebar(auth)),
      appBar: wide
          ? null
          : AppBar(
              title: const Text('Student Portal'),
              backgroundColor: const Color(0xFF3B2D60),
              foregroundColor: Colors.white),
      body: Row(children: [
        if (wide) SizedBox(width: 215, child: _sidebar(auth)),
        Expanded(
            child: Column(children: [
          Padding(
              padding: EdgeInsets.all(wide ? 28 : 16),
              child: _header(cr, auth)),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _card(
                  const Row(children: [
                    Icon(Icons.person_outline, color: _purple),
                    SizedBox(width: 12),
                    Expanded(
                        child: Text(
                            'Student View · Your courses and attendance',
                            style: TextStyle(
                                fontWeight: FontWeight.w700, color: _ink))),
                  ]),
                  color: const Color(0xFFEEE8FF))),
          if (shared.error != null)
            Padding(
                padding: const EdgeInsets.all(12), child: Text(shared.error!)),
          Expanded(
              child: StudentDashboard(
                  key: ValueKey('cr-student-$selected'),
                  embedded: true,
                  studentProfile: profile,
                  allocatedCourses: courses,
                  attendanceSessions: sessions)),
        ]))
      ]),
    );
  }

  Widget _classRoster(List<Map<String, dynamic>> classmates) {
    final visible = classmates
        .where((s) =>
            '${s['roll']} ${s['name']}'
                .toLowerCase()
                .contains(_studentSearch) &&
            (_courseFilter == null ||
                (s['courses'] as List? ?? [])
                    .any((c) => c['code'] == _courseFilter)))
        .toList();
    return _card(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Icon(Icons.groups_outlined, color: _purple),
            Text('Class Students (${visible.length})',
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800, color: _ink)),
            if (_courseFilter != null)
              InputChip(
                  label: Text(_courseFilter!),
                  onDeleted: () => setState(() => _courseFilter = null)),
          ]),
      const SizedBox(height: 8),
      const Text('Select a student to see their allotted courses.'),
      const SizedBox(height: 16),
      TextField(
          key: const ValueKey('class-student-search'),
          decoration: const InputDecoration(
              hintText: 'Search student name or roll number',
              prefixIcon: Icon(Icons.search)),
          onChanged: (value) =>
              setState(() => _studentSearch = value.trim().toLowerCase())),
      const SizedBox(height: 12),
      for (final student in visible)
        Material(
            color: Colors.transparent,
            child: ListTile(
              key: ValueKey('class-student-${student['roll']}'),
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEEE8FF),
                  child: Icon(Icons.person_outline, color: _purple)),
              title: Text('${student['name']}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                  '${student['roll']} · ${(student['courses'] as List? ?? []).length} courses'),
              trailing: const Icon(Icons.chevron_right, color: _purple),
              onTap: () => _showStudentCourses(student),
            )),
      if (visible.isEmpty)
        const Padding(
            padding: EdgeInsets.all(20),
            child: Text('No students match this class or search.')),
    ]));
  }

  Future<void> _showStudentCourses(Map<String, dynamic> student) =>
      showDialog<void>(
        context: context,
        builder: (dialog) => Dialog(
            backgroundColor: Colors.white,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxWidth: 680,
                  maxHeight: MediaQuery.sizeOf(dialog).height * .82),
              child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                              child: Text('${student['name']}',
                                  style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: _ink))),
                          IconButton(
                              tooltip: 'Close student courses',
                              onPressed: () => Navigator.pop(dialog),
                              icon: const Icon(Icons.close))
                        ]),
                        Text(
                            '${student['roll']} · ${student['branch']} · ${student['semester']}'),
                        const SizedBox(height: 16),
                        const Text('Allotted Courses',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                        const Text(
                            'Assigned through the admin’s branch and semester allocation.'),
                        const SizedBox(height: 12),
                        Flexible(
                            child: ListView(shrinkWrap: true, children: [
                          for (final course
                              in student['courses'] as List? ?? [])
                            ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                    '${course['code']} – ${course['name']}'),
                                subtitle: Text(
                                    '${course['professor'] ?? 'Unassigned'} · ${course['type'] ?? 'Theory'}')),
                          if ((student['courses'] as List? ?? []).isEmpty)
                            const Text('No courses allotted to this student.'),
                        ])),
                      ])),
            )),
      );

  Widget _sidebar(AuthProvider auth) => Container(
        decoration: const BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF453568), Color(0xFF292240)])),
        child: SafeArea(
            child: Column(children: [
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 30, horizontal: 20),
              child: Row(children: [
                Icon(Icons.school, color: Colors.white),
                SizedBox(width: 10),
                Expanded(
                    child: Text('CR Portal',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700)))
              ])),
          for (final (i, title, icon) in [
            (0, 'Dashboard', Icons.home_outlined),
            (1, 'Course Allocation', Icons.layers_outlined),
            (2, 'Attendance Requests', Icons.schedule)
          ])
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Material(
                    color: !_studentView && _page == i
                        ? const Color(0xFF7550B7)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      selected: !_studentView && _page == i,
                      selectedTileColor: const Color(0xFF7550B7),
                      iconColor: Colors.white,
                      textColor: Colors.white,
                      selectedColor: Colors.white,
                      leading: Icon(icon),
                      title: Text(title),
                      onTap: () {
                        setState(() {
                          _studentView = false;
                          _page = i;
                          _courseFilter = null;
                        });
                        _scaffold.currentState?.closeDrawer();
                      },
                    ))),
          const Spacer(),
          Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('View As',
                        style: TextStyle(color: Colors.white70)),
                    const SizedBox(height: 8),
                    _viewSwitch(sidebar: true),
                  ])),
          const ListTile(
              leading: Icon(Icons.account_circle, color: Colors.white),
              title: Text('Logged in as',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
              subtitle:
                  Text('Student + CR', style: TextStyle(color: Colors.white))),
          TextButton.icon(
              onPressed: auth.signOut,
              icon: const Icon(Icons.logout, color: Colors.white70),
              label:
                  const Text('Logout', style: TextStyle(color: Colors.white))),
          const SizedBox(height: 12),
        ])),
      );

  Future<void> _request(List<Map<String, String>> courses, String email) async {
    final selected = await showDialog<String>(
        context: context,
        builder: (dialog) => SimpleDialog(
              title: const Text('Request attendance for today'),
              children: courses
                  .map((c) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(dialog, c['id'] ?? c['code']),
                        child: Text('${c['code']} – ${c['name']}'),
                      ))
                  .toList(),
            ));
    if (selected == null || !mounted) return;
    setState(() => _requesting = true);
    try {
      await context
          .read<SharedAttendanceProvider>()
          .request(selected, today, email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Request sent to the course professor.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  Future<void> _open(
      Map<String, String> course, String email, String name) async {
    final page = await Navigator.push<int>(
        context,
        MaterialPageRoute(
            builder: (_) => LocalAttendancePage(
                  course: course,
                  email: email,
                  professor: name,
                  crMode: true,
                  attendanceDate: DateTime.now(),
                )));
    if (mounted) {
      setState(() => _page = page ?? 0);
      await context.read<SharedAttendanceProvider>().refresh();
    }
  }
}
