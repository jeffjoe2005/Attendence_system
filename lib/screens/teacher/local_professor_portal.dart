import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/moderator_data_provider.dart';
import '../../providers/shared_attendance_provider.dart';
import 'professor_mobile_widgets.dart';

const _ink = Color(0xFF17172F);
const _purple = Color(0xFF5632CF);
const _line = Color(0xFFDDD9F2);
const _paper = Color(0xFFF8F7FF);

class LocalProfessorPortal extends StatefulWidget {
  const LocalProfessorPortal({super.key});
  @override
  State<LocalProfessorPortal> createState() => _LocalProfessorPortalState();
}

class _LocalProfessorPortalState extends State<LocalProfessorPortal> {
  String? previewEmail;
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final data = context.watch<ModeratorDataProvider>();
    final developer = auth.userRole == 'developer';
    final email = data.resolveLocalProfessor(developer
        ? (previewEmail ?? 'hackathon1379@gmail.com')
        : auth.userEmail);
    final name = email == null
        ? 'Faculty'
        : data.getProfessorNameByEmail(email) ?? 'Faculty';
    final courses = data.courses
        .where((c) =>
            email != null &&
            data.isCourseAssignedToProfessor(c['code']!, email, courseId: c['id']))
        .toList();
    return Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        appBar: AppBar(
            backgroundColor: const Color(0xFF0F172A),
            foregroundColor: Colors.white,
            title: Text('Professor Portal · $name',
                style: const TextStyle(color: Colors.white, fontSize: 17)),
            actions: [
              IconButton(
                  tooltip: 'Logout',
                  onPressed: auth.signOut,
                  icon: const Icon(Icons.logout))
            ]),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          if (developer)
            DropdownButtonFormField<String>(
                initialValue: email,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Preview registered professor'),
                items: data.professors
                    .map((p) => DropdownMenuItem(
                        value: p['email'], child: Text(p['name'] ?? 'Faculty')))
                    .toList(),
                onChanged: (v) => setState(() => previewEmail = v)),
          const SizedBox(height: 20),
          Text('My Courses (${courses.length})',
              style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w800, color: _ink)),
          const Text('Courses assigned through the Admin Portal.',
              style: TextStyle(color: Color(0xFF64748B))),
          const SizedBox(height: 18),
          if (courses.isEmpty)
            const Text('No courses assigned to this faculty account.'),
          ...courses.map((c) => Card(
              color: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: Color(0xFFE2E8F0))),
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c['code']!,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, color: _purple)),
                        const SizedBox(height: 8),
                        Text(c['name']!,
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.w700)),
                        Text(
                            '${c['branch']} · ${c['semester']} · ${c['type']}'),
                        const SizedBox(height: 16),
                        Wrap(spacing: 12, runSpacing: 8, children: [
                          FilledButton.icon(
                              style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF0F172A)),
                              icon: const Icon(Icons.fact_check_outlined),
                              label: const Text('Take Attendance'),
                              onPressed: () => open(c, email!, name, false)),
                          OutlinedButton.icon(
                              icon: const Icon(Icons.history),
                              label: const Text('Attendance History'),
                              onPressed: () => open(c, email!, name, true)),
                        ]),
                      ])))),
        ]));
  }

  void open(
      Map<String, String> course, String email, String name, bool history) {
    final data = context.read<ModeratorDataProvider>();
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider.value(
                value: data,
                child: LocalAttendancePage(
                    course: course,
                    email: email,
                    professor: name,
                    history: history))));
  }
}

class LocalAttendancePage extends StatefulWidget {
  final Map<String, String> course;
  final String email, professor;
  final bool history;
  final bool crMode;
  final DateTime? attendanceDate;
  const LocalAttendancePage(
      {super.key,
      required this.course,
      required this.email,
      required this.professor,
      this.crMode = false,
      this.attendanceDate,
      this.history = false});
  @override
  State<LocalAttendancePage> createState() => _LocalAttendancePageState();
}

class _LocalAttendancePageState extends State<LocalAttendancePage> {
  late DateTime day = widget.attendanceDate ?? DateTime.now();
  late bool history = !widget.crMode && widget.history;
  bool completed = false;
  int loadedVersion = 0;
  String? selectedCr;
  bool granting = false;
  String search = '';
  Map<String, String> marks = {};
  bool dirty = false, busy = false;
  final horizontal = ScrollController();
  String get code => widget.course['code']!;
  String get serverKey => data.cloud ? widget.course['id']! : code;
  String get date => DateFormat('yyyy-MM-dd').format(day);
  String get draftKey => widget.crMode
      ? 'draft:cr:${widget.email}:$serverKey:$date'
      : 'draft:$serverKey:$date';
  String get permissionKey => 'cr:$code:$date';
  ModeratorDataProvider get data => context.read<ModeratorDataProvider>();
  SharedAttendanceProvider? get shared =>
      context.read<SharedAttendanceProvider?>();
  bool get allowed =>
      !widget.crMode || shared?.canMark(serverKey, date, widget.email) == true;
  List<Map<String, String>> get roster => submitted?['students'] is List
      ? [for (final s in submitted!['students']) Map<String, String>.from(s)] : widget.crMode
      ? shared?.rosters[serverKey] ?? []
      : shared?.rosters[serverKey] ?? data.getStudentsForCourse(code, courseId: widget.course['id']);
  List<Map<String, dynamic>> get sessions => data.getSessionsForCourse(code, courseId: widget.course['id']);
  Map<String, dynamic>? get submitted {
    final found =
        sessions.where((s) => s['date'] == date && s['lectureNumber'] == 1);
    return found.isEmpty ? null : found.first;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!widget.crMode) {
        data.ensureLocalDemoRoster(widget.course);
        if (shared != null) {
          await data.flushLocalState();
          if (!mounted) return;
          await shared!.refresh();
          if (!mounted) return;
        }
      }
      load();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!dirty &&
        !busy &&
        (submitted?['version'] as int? ?? 0) != loadedVersion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !dirty && !busy) load();
      });
    }
  }

  @override
  void dispose() {
    horizontal.dispose();
    super.dispose();
  }

  void load() {
    final saved = submitted;
    final draft = data.localAttendanceTools[draftKey];
    setState(() {
      loadedVersion = saved?['version'] as int? ?? 0;
      marks = draft is Map
          ? Map<String, String>.from(draft)
          : {
              for (final r in (saved?['presentRolls'] as List? ?? []))
                '$r': 'present',
              for (final r in (saved?['absentRolls'] as List? ?? []))
                '$r': 'absent',
            };
      dirty = draft is Map && draft.isNotEmpty;
      marks.removeWhere((roll, _) => !roster.any((s) => s['roll'] == roll));
    });
  }

  Future<void> save({bool draft = false}) async {
    if (busy) return;
    if (!allowed) {
      setState(() => dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Access expired or was revoked. Ask the professor for permission.')));
      return;
    }
    setState(() => busy = true);
    try {
      if (!draft) {
        if (shared != null) {
          await shared!.submit(serverKey, date, Map<String, String>.from(marks),
              version: loadedVersion,
              crEmail: widget.crMode ? widget.email : null);
        } else {
          data.recordAttendance(
              courseCode: code,
              date: date,
              lectureNumber: 1,
              markedBy: widget.email,
              markedByName: widget.professor,
              presentRolls:
                  marks.keys.where((r) => marks[r] == 'present').toList(),
              absentRolls:
                  marks.keys.where((r) => marks[r] == 'absent').toList());
        }
      }
      final ok = await data.saveLocalTool(
          draftKey, draft ? Map<String, String>.from(marks) : null);
      if (!mounted) return;
      setState(() {
        busy = false;
        if (ok) dirty = false;
        if (!draft && widget.crMode) completed = true;
        loadedVersion = submitted?['version'] as int? ?? 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok
              ? draft
                  ? 'Draft saved on this device'
                  : 'Attendance saved. Student percentages updated.'
              : 'Could not save to local storage. Please retry.')));
    } catch (error) {
      if (!mounted) return;
      setState(() => busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is Exception
              ? error.toString().replaceFirst('Exception: ', '')
              : 'Could not submit attendance. Please retry.')));
      await shared?.refresh();
    }
  }

  Future<void> chooseDate() async {
    if (dirty) {
      await save(draft: true);
      if (!mounted) return;
    }
    final selected = await showDatePicker(
        context: context,
        initialDate: day,
        firstDate: DateTime(2020),
        lastDate: DateTime.now());
    if (selected != null && mounted) {
      day = selected;
      load();
    }
  }

  Widget panel(Widget child) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .8),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _line),
          boxShadow: const [
            BoxShadow(
                color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 3))
          ]),
      child: child);
  Widget pill(String text, Color color, Color bg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
      child: Text(text,
          style: TextStyle(color: color, fontWeight: FontWeight.w700)));
  @override
  Widget build(BuildContext context) {
    context.watch<ModeratorDataProvider>();
    context.watch<SharedAttendanceProvider?>();
    if (completed) return _submissionSuccess();
    final wide = MediaQuery.sizeOf(context).width >= 1050;
    final present = marks.values.where((v) => v == 'present').length;
    final absent = marks.values.where((v) => v == 'absent').length;
    return Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ColorScheme.fromSeed(seedColor: _purple)
              .copyWith(primary: _purple, surface: Colors.white),
          inputDecorationTheme: InputDecorationTheme(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: const BorderSide(color: _line))),
        ),
        child: PopScope(
            canPop: !dirty,
            onPopInvokedWithResult: (popped, _) async {
              if (!popped) {
                await save(draft: true);
                if (context.mounted && !dirty) Navigator.pop(context);
              }
            },
            child: !wide && !widget.crMode
                ? mobileProfessor()
                : Scaffold(
                    backgroundColor: _paper,
                    appBar: AppBar(
                        backgroundColor: Colors.white,
                        foregroundColor: _ink,
                        title: const Text(
                            'NIT Goa · Attendance Management System',
                            style: TextStyle(
                                fontSize: 17, fontWeight: FontWeight.w700)),
                        actions: [
                          if (wide)
                            Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(widget.professor))
                        ]),
                    body: Row(children: [
                      if (wide && widget.crMode) _crNavigation(),
                      if (wide && !widget.crMode)
                        Container(
                            width: 215,
                            color: const Color(0xFF2C2D50),
                            child: Column(children: [
                              Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text(
                                      widget.crMode
                                          ? 'CR Portal'
                                          : 'Professor Portal',
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700))),
                              ListTile(
                                  leading: const Icon(Icons.school_outlined,
                                      color: Colors.white),
                                  title: const Text('My Courses',
                                      style: TextStyle(color: Colors.white)),
                                  onTap: () => Navigator.maybePop(context)),
                              if (!widget.crMode)
                                ListTile(
                                    selected: history,
                                    selectedTileColor: const Color(0xFF50468A),
                                    leading: const Icon(Icons.history,
                                        color: Colors.white),
                                    title: const Text('Attendance History',
                                        style: TextStyle(color: Colors.white)),
                                    onTap: () =>
                                        setState(() => history = true)),
                            ])),
                      Expanded(
                          child: Column(children: [
                        if (!wide)
                          Container(
                              color: const Color(0xFF33315C),
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                  widget.crMode
                                      ? 'CR Portal'
                                      : 'Professor Portal',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700))),
                        Expanded(
                            child: ListView(
                                padding: EdgeInsets.all(wide ? 24 : 12),
                                children: [
                              if (history)
                                const Padding(
                                    padding: EdgeInsets.only(bottom: 16),
                                    child: Text('Attendance History',
                                        style: TextStyle(
                                            fontSize: 27,
                                            fontWeight: FontWeight.w800,
                                            color: _ink))),
                              panel(Wrap(
                                  spacing: 20,
                                  runSpacing: 16,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SizedBox(
                                              width: wide
                                                  ? 460
                                                  : MediaQuery.sizeOf(context)
                                                          .width -
                                                      100,
                                              child: Text(
                                                  '$code – ${widget.course['name']}',
                                                  style: const TextStyle(
                                                      fontSize: 21,
                                                      fontWeight:
                                                          FontWeight.w800))),
                                          Text(
                                              '${widget.course['branch']} · ${widget.course['semester']}'),
                                        ]),
                                    OutlinedButton.icon(
                                        onPressed:
                                            widget.crMode ? null : chooseDate,
                                        icon: const Icon(Icons.calendar_month),
                                        label: Text(DateFormat(history
                                                ? 'MMMM yyyy'
                                                : 'EEE, MMM d, yyyy')
                                            .format(day))),
                                    if (!history)
                                      pill(
                                          submitted == null
                                              ? 'Not Submitted'
                                              : 'Submitted',
                                          const Color(0xFF166534),
                                          const Color(0xFFE8F8ED)),
                                  ])),
                              const SizedBox(height: 12),
                              Wrap(spacing: 12, children: [
                                TextButton.icon(
                                    onPressed: () =>
                                        setState(() => history = false),
                                    icon: const Icon(Icons.fact_check_outlined),
                                    label: const Text('Take Attendance')),
                                if (!widget.crMode)
                                  TextButton.icon(
                                      key: const ValueKey('local-history-tab'),
                                      onPressed: () =>
                                          setState(() => history = true),
                                      icon: const Icon(Icons.history),
                                      label: const Text('Attendance History')),
                              ]),
                              const Divider(color: _line),
                              if (widget.crMode && !allowed)
                                const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Text(
                                        'Attendance access is not active. Return to the dashboard or ask your professor to grant access.')),
                              if (history)
                                historyPanel()
                              else ...[
                                Wrap(spacing: 10, runSpacing: 10, children: [
                                  stat('${roster.length}', 'Total Students',
                                      const Color(0xFFEDE9FE)),
                                  stat('$present', 'Present',
                                      const Color(0xFFDCFCE7)),
                                  stat('$absent', 'Absent',
                                      const Color(0xFFFEE2E2)),
                                  stat('${roster.length - marks.length}',
                                      'Unmarked', const Color(0xFFF0EFF5)),
                                ]),
                                const SizedBox(height: 16),
                                if (wide)
                                  Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                            flex: 3, child: markingPanel()),
                                        if (!widget.crMode)
                                          const SizedBox(width: 18),
                                        if (!widget.crMode)
                                          Expanded(
                                              child: Column(children: [
                                            crPanel(),
                                            const SizedBox(height: 16),
                                            recentPanel()
                                          ])),
                                      ])
                                else ...[
                                  markingPanel(),
                                  const SizedBox(height: 16),
                                  if (!widget.crMode) crPanel()
                                ],
                              ],
                            ])),
                        if (!history)
                          Container(
                              padding: const EdgeInsets.all(16),
                              color: Colors.white,
                              child: Wrap(
                                  spacing: 16,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                        marks.length == roster.length &&
                                                roster.isNotEmpty
                                            ? '✓ Ready to Submit'
                                            : 'Mark every student to submit',
                                        style: const TextStyle(
                                            color: Color(0xFF166534),
                                            fontWeight: FontWeight.w700)),
                                    OutlinedButton.icon(
                                        onPressed: busy || !allowed
                                            ? null
                                            : () => save(draft: true),
                                        icon: const Icon(Icons.save_outlined),
                                        label: const Text('Save Draft')),
                                    FilledButton.icon(
                                        onPressed: busy ||
                                                !allowed ||
                                                roster.isEmpty ||
                                                marks.length != roster.length
                                            ? null
                                            : () => save(),
                                        icon: const Icon(Icons.send_outlined),
                                        label: Text(submitted == null
                                            ? 'Submit Attendance'
                                            : 'Save Correction')),
                                  ])),
                      ])),
                    ]))));
  }

  Widget mobileProfessor() {
    final filtered = roster
        .where(
            (s) => '${s['roll']} ${s['name']}'.toLowerCase().contains(search))
        .toList();
    final ready = roster.isNotEmpty && marks.length == roster.length;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F0FF),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAF7FF),
        foregroundColor: _ink,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        title: const Text('NIT Goa · Attendance Management',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      body: Column(children: [
        const ProfessorMobileHeader(),
        Expanded(
            child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: ColoredBox(
              color: const Color(0xFFF8F5FF),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                children: [
                  ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                    childrenPadding: const EdgeInsets.only(bottom: 12),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: Text('$code · ${widget.course['name']}',
                        maxLines: 2,
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _ink)),
                    subtitle: Text(
                        '${DateFormat('EEE, MMM d, yyyy').format(day)} · ${roster.length} students',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF71667F))),
                    children: [
                      Text(
                          '${widget.course['branch']} · ${widget.course['semester']}'),
                      OutlinedButton.icon(
                          onPressed: chooseDate,
                          icon: const Icon(Icons.calendar_month),
                          label: const Text('Change Date')),
                    ],
                  ),
                  Row(children: [
                    Expanded(
                        child: TextButton.icon(
                            onPressed: () => setState(() => history = false),
                            style: TextButton.styleFrom(
                                foregroundColor: professorViolet,
                                backgroundColor:
                                    !history ? const Color(0xFFEDE4FF) : null),
                            icon:
                                const Icon(Icons.fact_check_outlined, size: 17),
                            label: const Text('Take Attendance',
                                style: TextStyle(fontSize: 12)))),
                    const SizedBox(width: 8),
                    Expanded(
                        child: TextButton.icon(
                            key: const ValueKey('local-history-tab'),
                            onPressed: () => setState(() => history = true),
                            style: TextButton.styleFrom(
                                foregroundColor: professorViolet,
                                backgroundColor:
                                    history ? const Color(0xFFEDE4FF) : null),
                            icon: const Icon(Icons.history, size: 17),
                            label: const Text('Attendance History',
                                style: TextStyle(fontSize: 12)))),
                  ]),
                  const SizedBox(height: 14),
                  if (history)
                    historyPanel()
                  else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                          color: const Color(0xFFFEFCFF),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: const Color(0xFFB5AAC6)),
                          boxShadow: const [
                            BoxShadow(
                                color: Color(0x11573785),
                                blurRadius: 10,
                                offset: Offset(0, 4))
                          ]),
                      child: TextField(
                          decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search_rounded, size: 25),
                              hintText: 'Search by roll number or name',
                              hintStyle: TextStyle(fontSize: 14),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding:
                                  EdgeInsets.symmetric(vertical: 14)),
                          onChanged: (value) =>
                              setState(() => search = value.toLowerCase())),
                    ),
                    const SizedBox(height: 16),
                    Row(children: [
                      for (final value in ['present', 'absent', 'clear']) ...[
                        if (value != 'present') const SizedBox(width: 6),
                        Expanded(
                            child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              foregroundColor: professorViolet,
                              backgroundColor: value == 'clear'
                                  ? Colors.transparent
                                  : const Color(0xFFEDE4FF),
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 9),
                              side: BorderSide(
                                  color: value == 'clear'
                                      ? const Color(0xFFC6B9DD)
                                      : Colors.transparent)),
                          onPressed: busy
                              ? null
                              : () => setState(() {
                                    marks = value == 'clear'
                                        ? {}
                                        : {
                                            for (final student in roster)
                                              student['roll']!: value
                                          };
                                    dirty = true;
                                  }),
                          child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                    value == 'present'
                                        ? Icons.group_outlined
                                        : value == 'absent'
                                            ? Icons.person_off_outlined
                                            : Icons.cleaning_services_outlined,
                                    size: 17),
                                const SizedBox(width: 4),
                                Flexible(
                                    child: Text(
                                        value == 'clear'
                                            ? 'Clear All'
                                            : value == 'present'
                                                ? 'All Present'
                                                : 'All Absent',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700))),
                              ]),
                        )),
                      ],
                    ]),
                    const SizedBox(height: 16),
                    for (final student in filtered)
                      ProfessorStudentCard(
                          key: ValueKey('mobile-student-${student['roll']}'),
                          student: student,
                          status: marks[student['roll']],
                          onChanged: busy
                              ? null
                              : (value) => setState(() {
                                    marks[student['roll']!] = value;
                                    dirty = true;
                                  })),
                    if (filtered.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No students match this search.')),
                    const SizedBox(height: 8),
                    ExpansionTile(
                        title: const Text('CR Attendance Access',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                        leading: const Icon(Icons.groups_outlined,
                            color: professorViolet),
                        children: [crPanel()]),
                  ],
                ],
              )),
        )),
        if (!history)
          ProfessorMobileSaveBar(
            ready: ready,
            marked: marks.length,
            total: roster.length,
            correction: submitted != null,
            busy: busy,
            onDraft: busy ? null : () => save(draft: true),
            onSave: busy || !ready ? null : () => save(),
          ),
      ]),
    );
  }

  Widget stat(String count, String label, Color bg) => Container(
      width: MediaQuery.sizeOf(context).width < 600 ? 145 : 170,
      padding: const EdgeInsets.all(14),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(count,
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
        Text(label)
      ]));
  Widget markingPanel() {
    final filtered = roster
        .where(
            (s) => '${s['roll']} ${s['name']}'.toLowerCase().contains(search))
        .toList();
    return panel(Column(children: [
      TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by roll number or name...'),
          onChanged: (v) => setState(() => search = v.toLowerCase())),
      const SizedBox(height: 12),
      Wrap(spacing: 8, children: [
        for (final v in ['present', 'absent', 'clear'])
          OutlinedButton(
              onPressed: busy || !allowed
                  ? null
                  : () => setState(() {
                        marks = v == 'clear'
                            ? {}
                            : {for (final s in roster) s['roll']!: v};
                        dirty = true;
                      }),
              child: Text(v == 'clear'
                  ? 'Clear All'
                  : 'All ${v == 'present' ? 'Present' : 'Absent'}')),
      ]),
      const SizedBox(height: 12),
      ...filtered.asMap().entries.map((entry) {
        final s = entry.value;
        return Container(
            color: entry.key.isEven ? const Color(0xFFF4F2FC) : Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: LayoutBuilder(builder: (_, bounds) {
              final identity = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s['name']!,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(s['roll']!,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF64748B)))
                  ]);
              final choices = Wrap(spacing: 6, children: [
                for (final v in ['present', 'absent'])
                  ChoiceChip(
                      label: Text(v == 'present' ? 'Present' : 'Absent'),
                      selected: marks[s['roll']] == v,
                      selectedColor: v == 'present'
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEE2E2),
                      onSelected: busy || !allowed
                          ? null
                          : (_) => setState(() {
                                marks[s['roll']!] = v;
                                dirty = true;
                              }))
              ]);
              return bounds.maxWidth < 450
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [identity, choices])
                  : Row(children: [Expanded(child: identity), choices]);
            }));
      }),
      if (filtered.isEmpty)
        const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No students match this search.')),
    ]));
  }

  Widget crPanel() {
    final crs = (shared?.connected == true ? shared!.crs : data.crs)
        .where((c) => ModeratorDataProvider.sameClass(c, widget.course))
        .toList();
    final grant = shared?.grantFor(serverKey, date) ?? {};
    final preferred = selectedCr ?? grant['email'];
    final selected = crs.any((c) => c['email'] == preferred)
        ? preferred as String
        : crs.firstOrNull?['email'];
    final isToday = date == DateFormat('yyyy-MM-dd').format(DateTime.now());
    final pending = shared?.requests
            .where((r) =>
                (data.cloud ? r['courseId'] : r['courseCode']) == serverKey &&
                r['date'] == date &&
                r['status'] == 'pending')
            .toList() ??
        [];
    return panel(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('CR Attendance Access',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      Text('Access for $date · $code only.'),
      if (!isToday) const Text('CR access is available for today only.'),
      if (submitted != null)
        const Text(
            'Attendance is already submitted for this date. The professor can save corrections.'),
      if (crs.isNotEmpty && submitted == null && isToday)
        const Text(
            'Select the class CR and turn on access. A request is not required.'),
      if (shared?.error != null)
        Text(shared!.error!, style: const TextStyle(color: Colors.red)),
      if (crs.isEmpty)
        const Text(
            'Register a CR for this branch and semester in the Admin Portal.'),
      if (crs.isNotEmpty)
        DropdownButton<String>(
            isExpanded: true,
            value: selected,
            items: crs
                .map((c) => DropdownMenuItem(
                    value: c['email'],
                    child: Text(c['name']!, overflow: TextOverflow.ellipsis)))
                .toList(),
            onChanged: granting || grant['active'] == true
                ? null
                : (v) => setState(() => selectedCr = v)),
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Grant attendance access'),
          value: grant['active'] == true && selected == grant['email'],
          onChanged: selected == null ||
                  granting ||
                  !isToday ||
                  shared?.connected != true ||
                  submitted != null
              ? null
              : (v) => _grantCr(selected, v)),
      if (grant['active'] == true)
        const Text('CR can mark and submit once for this course today.',
            style: TextStyle(color: Color(0xFF166534))),
      if (submitted?['markedByRole'] == 'cr')
        Text(
            'Submitted by ${submitted!['markedByName']} on behalf of ${submitted!['onBehalfOf'] ?? widget.professor}.'),
      for (final request in pending)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${request['name']} requested access'),
            trailing: TextButton(
                onPressed: granting || submitted != null || !isToday
                    ? null
                    : () => _grantCr(request['email'] as String, true),
                child: const Text('Grant'))),
    ]));
  }

  Future<void> _grantCr(String email, bool active) async {
    setState(() => granting = true);
    try {
      await shared!.grant(serverKey, date, email, active);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(active
                ? 'CR access granted for $date.'
                : 'CR attendance access revoked.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => granting = false);
    }
  }

  Widget _crNavigation() => Container(
      width: 215,
      decoration: const BoxDecoration(
          gradient: LinearGradient(
              colors: [Color(0xFF453568), Color(0xFF292240)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight)),
      child: Column(children: [
        const Padding(
            padding: EdgeInsets.all(26),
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
        for (final (title, icon, page) in [
          ('Dashboard', Icons.home_outlined, 0),
          ('Course Allocation', Icons.layers_outlined, 1),
          ('Attendance Requests', Icons.schedule, 2)
        ])
          ListTile(
              leading: Icon(icon, color: Colors.white),
              title: Text(title, style: const TextStyle(color: Colors.white)),
              onTap: () => Navigator.maybePop(context, page)),
        const ListTile(
            selected: true,
            selectedTileColor: Color(0xFF7550B7),
            leading: Icon(Icons.calendar_month, color: Colors.white),
            title:
                Text('Take Attendance', style: TextStyle(color: Colors.white))),
        const Spacer(),
        const ListTile(
            leading: Icon(Icons.account_circle, color: Colors.white),
            title: Text('Logged in as',
                style: TextStyle(color: Colors.white70, fontSize: 12)),
            subtitle:
                Text('Student + CR', style: TextStyle(color: Colors.white))),
        const SizedBox(height: 16),
      ]));

  Widget _submissionSuccess() => Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
            title: const Text('CR Portal'), automaticallyImplyLeading: false),
        body: Row(children: [
          if (MediaQuery.sizeOf(context).width >= 1050) _crNavigation(),
          Expanded(
              child: Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.check_circle,
                            color: Color(0xFF16B56C), size: 100),
                        const SizedBox(height: 24),
                        const Text('Attendance Submitted!',
                            style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                color: _ink)),
                        const SizedBox(height: 16),
                        Text(
                            'Attendance for $code – ${widget.course['name']}\non ${DateFormat('EEE, d MMM yyyy').format(day)} has been recorded.\nYour professor can now view this submission.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 32),
                        FilledButton.icon(
                            style: FilledButton.styleFrom(
                                backgroundColor: _purple),
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.home_outlined),
                            label: const Text('Back to Dashboard')),
                      ]))))
        ]),
      );

  Widget recentPanel() =>
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Recent Attendance',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        if (sessions.isEmpty) const Text('No submitted sessions yet.'),
        ...sessions.take(4).map((s) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s['date']),
            subtitle: Text(
                'P: ${(s['presentRolls'] as List).length}  A: ${(s['absentRolls'] as List).length}\nSubmitted by ${s['markedByName']}${s['markedByRole'] == 'cr' ? ' (CR)' : ''}'),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () async {
              if (dirty) await save(draft: true);
              if (!mounted) return;
              day = DateTime.parse(s['date']);
              load();
            })),
      ]));
  Future<void> editHistoryEntry(Map<String, dynamic> session,
      Map<String, String> student, String current) async {
    if (widget.crMode || busy || shared == null || current == '—') return;
    final saved = Map<String, dynamic>.from(session);
    final original = current == 'P' ? 'present' : 'absent';
    var selected = original;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
          builder: (_, update) => AlertDialog(
                title: const Text('Edit Attendance'),
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(student['name']!,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(student['roll']!),
                      const SizedBox(height: 8),
                      Text(
                          '$code · ${DateFormat('EEE, MMM d, yyyy').format(DateTime.parse(saved['date']))}'),
                      if ((saved['lectureNumber'] as int? ?? 1) > 1)
                        Text('Lecture ${saved['lectureNumber']}'),
                      const SizedBox(height: 16),
                      Wrap(spacing: 12, children: [
                        ChoiceChip(
                            key: const ValueKey('history-present'),
                            label: const Text('Present'),
                            selected: selected == 'present',
                            onSelected: (_) =>
                                update(() => selected = 'present')),
                        ChoiceChip(
                            key: const ValueKey('history-absent'),
                            label: const Text('Absent'),
                            selected: selected == 'absent',
                            onSelected: (_) =>
                                update(() => selected = 'absent')),
                      ]),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel')),
                  FilledButton(
                      key: const ValueKey('save-history-correction'),
                      onPressed: selected == original
                          ? null
                          : () => Navigator.pop(dialogContext, selected),
                      child: const Text('Save Correction')),
                ],
              )),
    );
    if (choice == null || !mounted) return;
    setState(() => busy = true);
    try {
      await shared!.correctEntry(saved, student['roll']!, choice);
      if (!mounted) return;
      if (!dirty) load();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Attendance corrected. Student percentage updated.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', ''))));
      await shared?.refresh();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget historyPanel() {
    final meetings = sessions
        .where((s) =>
            s['date'].toString().startsWith(DateFormat('yyyy-MM').format(day)))
        .toList()
      ..sort((a, b) => a['date'].toString().compareTo(b['date'].toString()));
    final students = roster
        .where(
            (s) => '${s['roll']} ${s['name']}'.toLowerCase().contains(search))
        .toList();
    String cell(Map<String, dynamic> s, String roll) =>
        (s['presentRolls'] as List).contains(roll)
            ? 'P'
            : (s['absentRolls'] as List).contains(roll)
                ? 'A'
                : '—';
    String percent(String roll) {
      final values =
          meetings.map((s) => cell(s, roll)).where((v) => v != '—').toList();
      return values.isEmpty
          ? '—'
          : '${(values.where((v) => v == 'P').length / values.length * 100).round()}%';
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 12, runSpacing: 8, children: [
        stat(
            '${meetings.length}', 'Classes Conducted', const Color(0xFFEDE9FE)),
        pill('P = Present', const Color(0xFF166534), const Color(0xFFDCFCE7)),
        pill('A = Absent', const Color(0xFF991B1B), const Color(0xFFFEE2E2))
      ]),
      const SizedBox(height: 16),
      if (!widget.crMode && shared != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(children: [
              const Icon(Icons.edit_outlined, size: 18),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(busy
                      ? 'Saving correction…'
                      : 'Tap a P or A to correct that student’s attendance for that date.')),
            ])),
      TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by roll number or student name...'),
          onChanged: (v) => setState(() => search = v.toLowerCase())),
      Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('Copy CSV'),
              onPressed: () async {
                String csv(String v) => '"${v.replaceAll('"', '""')}"';
                final rows = [
                  [
                    'Roll Number',
                    'Student Name',
                    ...meetings.map((s) => s['date'].toString()),
                    'Attendance %'
                  ],
                  ...students.map((s) => [
                        s['roll']!,
                        s['name']!,
                        ...meetings.map((m) => cell(m, s['roll']!)),
                        percent(s['roll']!)
                      ])
                ];
                await Clipboard.setData(ClipboardData(
                    text: rows.map((r) => r.map(csv).join(',')).join('\n')));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Attendance CSV copied')));
                }
              })),
      panel(Scrollbar(
          controller: horizontal,
          thumbVisibility: true,
          child: SingleChildScrollView(
              controller: horizontal,
              scrollDirection: Axis.horizontal,
              child: DataTable(
                  headingRowColor:
                      const WidgetStatePropertyAll(Color(0xFFEDE9FE)),
                  columnSpacing: 16,
                  columns: [
                    const DataColumn(label: Text('Roll No.')),
                    const DataColumn(label: Text('Student Name')),
                    ...meetings.map((s) => DataColumn(
                        label: Text(DateFormat('MMM d')
                            .format(DateTime.parse(s['date']))))),
                    const DataColumn(label: Text('%'))
                  ],
                  rows: students
                      .map((s) => DataRow(cells: [
                            DataCell(Text(s['roll']!)),
                            DataCell(Text(s['name']!)),
                            ...meetings.map((m) {
                              final v = cell(m, s['roll']!);
                              return DataCell(
                                  Semantics(
                                      button: !widget.crMode &&
                                          v != '—' &&
                                          shared != null,
                                      label:
                                          '${s['name']}, ${m['date']}, ${v == 'P' ? 'Present' : v == 'A' ? 'Absent' : 'No entry'}',
                                      child: SizedBox(
                                          key: ValueKey(
                                              'history-${m['id']}-${s['roll']}'),
                                          width: 48,
                                          height: 48,
                                          child: Center(
                                              child: pill(
                                                  v,
                                                  v == 'A'
                                                      ? const Color(0xFF991B1B)
                                                      : const Color(0xFF166534),
                                                  v == 'A'
                                                      ? const Color(0xFFFEE2E2)
                                                      : const Color(
                                                          0xFFDCFCE7))))),
                                  onTap: widget.crMode ||
                                          busy ||
                                          v == '—' ||
                                          shared == null
                                      ? null
                                      : () => editHistoryEntry(m, s, v));
                            }),
                            DataCell(Text(percent(s['roll']!))),
                          ]))
                      .toList())))),
      const Padding(
          padding: EdgeInsets.all(16),
          child: Text('↔ Scroll horizontally to view more dates')),
      if (meetings.isEmpty)
        const Text(
            'No submitted attendance for this month. Mark today’s attendance to begin.'),
    ]);
  }
}
