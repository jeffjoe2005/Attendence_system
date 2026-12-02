import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:provider/provider.dart';
import 'firebase_options.dart';
import 'config/theme.dart';
import 'config/data_mode.dart';
import 'providers/auth_provider.dart';
import 'providers/moderator_data_provider.dart';
import 'providers/shared_attendance_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/student/student_dashboard.dart';
import 'screens/teacher/local_professor_portal.dart';
// import 'screens/hod/hod_dashboard.dart'; // Kept intact: Admin portal backend & dashboard logic preserved
import 'screens/moderator/moderator_dashboard.dart';
import 'screens/moderator/moderator_overview.dart';
import 'screens/cr/cr_dashboard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const AttendanceApp());
}

class AttendanceApp extends StatelessWidget {
  const AttendanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
            create: (_) => ModeratorDataProvider(cloud: DataMode.cloud,
                persistLocal: !DataMode.cloud, seedDefaults: !DataMode.cloud,
                loadFromStorageOnStart: !DataMode.cloud)..initializeLocalPrototype()),
        ChangeNotifierProvider(
            create: (context) =>
                AuthProvider(localData: context.read<ModeratorDataProvider>())
                  ..initialize()),
        ChangeNotifierProxyProvider<AuthProvider, SharedAttendanceProvider>(
          create: (context) =>
              SharedAttendanceProvider(context.read<ModeratorDataProvider>()),
          update: (_, auth, shared) =>
              shared!..connect(auth.isLoggedIn ? auth.userEmail : ''),
        ),
      ],
      child: MaterialApp(
        title: 'Attendance System',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        builder: (context, child) => DataMode.cloud ? CloudSyncStatus(child: child!) : !DataMode.phoneLocal
            ? child!
            : Column(
                children: [
                  Expanded(child: child!),
                  Material(
                    color: const Color(0xFFEDE9FE),
                    child: SafeArea(
                        top: false,
                        child: SizedBox(
                            width: double.infinity,
                            child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Text(
                                  'Saved on this phone · Cloud sharing is not connected',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.labelSmall,
                                )))),
                  )
                ],
              ),
        home: const AppRouter(),
      ),
    );
  }
}

/// Routes the user to LoginScreen or the role-matched dashboard based on auth state.
class AppRouter extends StatelessWidget {
  const AppRouter({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (!auth.isInitialized) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body:
            Center(child: CircularProgressIndicator(color: Color(0xFF0F172A))),
      );
    }

    if (!auth.isLoggedIn) {
      return const LoginScreen();
    }

    final cloudData = context.watch<ModeratorDataProvider>();
    final cloudShared = context.watch<SharedAttendanceProvider?>();
    if (DataMode.cloud && !cloudData.cloudReady) {
      return Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (cloudShared?.error == null) const CircularProgressIndicator(),
        Padding(padding: const EdgeInsets.all(24), child: Text(cloudShared?.error ?? 'Loading your cloud workspace…')),
        if (cloudShared?.error != null) TextButton(onPressed: cloudShared?.refresh, child: const Text('Retry')),
        TextButton(onPressed: auth.signOut, child: const Text('Sign out')),
      ])));
    }

    if ((DataMode.cloud ? cloudShared?.portalRole : auth.userRole)?.toLowerCase() == 'developer') {
      return const PortalShell();
    }

    final localData = context.watch<ModeratorDataProvider>();
    final shared = context.watch<SharedAttendanceProvider?>();
    final role = DataMode.phoneLocal
        ? localData.portalRoleForEmail(auth.userEmail) ??
            (['admin', 'moderator'].contains(auth.userRole)
                ? 'student'
                : auth.userRole)
        : shared?.portalRole ?? auth.userRole;
    if (role == 'moderator') return const ModeratorOverview();
    if (role == 'admin') return const AdminDashboard();
    if (DataMode.cloud) {
      if (role == 'cr') return const CRDashboard();
      if (role == 'professor') return const UpdatedProfessorPortal();
      return const StudentDashboard();
    }
    if (shared?.crs.any((cr) => cr['email'] == auth.userEmail.toLowerCase()) ==
            true ||
        localData.isCREmail(auth.userEmail)) {
      return const CRDashboard();
    }
    if (localData.resolveLocalProfessor(auth.userEmail) != null) {
      return const UpdatedProfessorPortal();
    }

    // Preserve the original routing for other accounts.
    return const StudentDashboard();
  }
}

class CloudSyncStatus extends StatelessWidget {
  const CloudSyncStatus({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final data = context.watch<ModeratorDataProvider>();
    final shared = context.watch<SharedAttendanceProvider>();
    final message = data.cloudSaving ? 'Saving changes to the cloud…' : data.cloudError ?? (data.cloudReady ? shared.error : null);
    return Column(children: [
      Expanded(child: AbsorbPointer(absorbing: data.cloudSaving, child: child)),
      if (message != null) Material(color: const Color(0xFFFFF3CD), child: SafeArea(top: false,
        child: Padding(padding: const EdgeInsets.all(8), child: Column(children: [
          Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.black87)),
          if (data.cloudError != null) Wrap(children: [
            TextButton(onPressed: data.saveCloudCatalog, child: const Text('Retry save')),
            TextButton(onPressed: () async {
              try { await data.reloadCloudCatalog(); } catch (_) { /* Keep error visible. */ }
            }, child: const Text('Discard edits and reload')),
          ]),
        ])))),
    ]);
  }
}

/// Direct Portal Switcher — allows switching between portals directly
/// without needing the login screen during development.
class PortalShell extends StatefulWidget {
  const PortalShell({super.key});

  @override
  State<PortalShell> createState() => _PortalShellState();
}

class _PortalShellState extends State<PortalShell> {
  int _currentIndex = 0; // Admin, Professor, CR, Student, read-only Moderator.

  final List<Widget> _portals = const [
    AdminDashboard(),
    // AdminDashboard(), // Temporarily hidden from frontend; backend logic kept alive
    UpdatedProfessorPortal(),
    CRDashboard(),
    StudentDashboard(),
    ModeratorOverview(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _portals,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (idx) => setState(() => _currentIndex = idx),
          type: BottomNavigationBarType.fixed,
          backgroundColor: Colors.white,
          selectedItemColor: const Color(0xFF0F172A),
          unselectedItemColor: const Color(0xFF94A3B8),
          selectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 11),
          unselectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 11),
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.shield_outlined, size: 20),
              activeIcon: Icon(Icons.shield_rounded, size: 20),
              label: 'Admin',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.school_outlined, size: 20),
              activeIcon: Icon(Icons.school_rounded, size: 20),
              label: 'Professor',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.badge_outlined, size: 20),
              activeIcon: Icon(Icons.badge_rounded, size: 20),
              label: 'CR',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.person_outline_rounded, size: 20),
              activeIcon: Icon(Icons.person_rounded, size: 20),
              label: 'Student',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.visibility_outlined, size: 20),
              activeIcon: Icon(Icons.visibility, size: 20),
              label: 'Moderator',
            ),
          ],
        ),
      ),
    );
  }
}

class UpdatedProfessorPortal extends StatelessWidget {
  const UpdatedProfessorPortal({super.key});
  @override
  Widget build(BuildContext context) => const LocalProfessorPortal();
}
