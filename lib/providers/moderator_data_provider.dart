import 'dart:convert';
import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:excel/excel.dart';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../services/course_matcher_service.dart';
import '../services/local_storage_service.dart';
import '../services/api_service.dart';
import '../services/course_api_service.dart';
import '../services/attendance_api_service.dart';

/// Shared centralized data store for Moderator, Admin, Professor, CR, and Student portals.
/// Supports 5 engineering branches: CSE, ECE, EEE, ME, CE.
class ModeratorDataProvider extends ChangeNotifier {
  final bool persistLocal;
  final bool cloud;
  bool cloudReady = false, cloudSaving = false;
  String? cloudError;
  String _cloudIdentity = '', _cloudRole = '', _savedCatalog = '';
  int _cloudVersion = 0, _cloudEpoch = 0;
  Timer? _saveTimer;
  final Map<String, String> _courseMappings = {};
  List<Map<String, String>> _enrollments = [];
  static const _draftStorage = FlutterSecureStorage();

  Map<String, dynamic> _catalog() => {
    'courses': _courses, 'professors': _professors, 'students': _students,
    'crs': _crs, 'mappings': _mappings, 'courseMappings': _courseMappings,
  };

  Future<void> resetCloud(String identity) async {
    if (!cloud) return;
    final epoch = ++_cloudEpoch;
    _saveTimer?.cancel();
    _cloudIdentity = identity;
    cloudReady = cloudSaving = false;
    cloudError = null;
    _cloudRole = _savedCatalog = '';
    _courses.clear(); _students.clear(); _professors.clear(); _crs.clear();
    _mappings.clear(); _courseMappings.clear(); _enrollments.clear();
    _attendanceSessions.clear(); localAttendanceTools.clear();
    super.notifyListeners();
    if (identity.isEmpty) return;
    try {
      final saved = await _draftStorage.read(key: 'cloud_drafts:$identity');
      if (epoch == _cloudEpoch && saved != null) {
        localAttendanceTools.addAll(Map<String, dynamic>.from(jsonDecode(saved)));
      }
    } catch (_) { /* Draft failure must not prevent loading the shared data. */ }
  }

  void applyCloudSnapshot(Map result, {bool force = false}) {
    if (!cloud || (!force && (cloudSaving || cloudError != null))) return;
    _isLoadingFromStorage = true;
    fromJson(Map<String, dynamic>.from(result['catalog'] as Map));
    _cloudVersion = result['catalogVersion'] as int;
    _cloudRole = result['portalRole'] as String;
    _savedCatalog = jsonEncode(_catalog());
    cloudReady = true;
    cloudError = null;
    _isLoadingFromStorage = false;
    super.notifyListeners();
  }

  Future<void> saveCloudCatalog() async {
    final epoch = _cloudEpoch;
    final payload = jsonDecode(jsonEncode(_catalog()));
    cloudSaving = true;
    cloudError = null;
    super.notifyListeners();
    try {
      final result = await ApiService.instance.put('/api/cloud-portals/catalog',
          body: {'version': _cloudVersion, 'catalog': payload});
      if (epoch != _cloudEpoch) return;
      applyCloudSnapshot(result as Map, force: true);
    } catch (error) {
      if (epoch != _cloudEpoch) return;
      cloudError = 'Changes have not been saved to the cloud. ${error is ApiException ? error.message : 'Check your connection and retry.'}';
    } finally {
      if (epoch == _cloudEpoch) {
        cloudSaving = false;
        super.notifyListeners();
      }
    }
  }

  Future<void> reloadCloudCatalog() async {
    final epoch = _cloudEpoch;
    final result = await ApiService.instance.get('/api/cloud-portals');
    if (epoch == _cloudEpoch) applyCloudSnapshot(result as Map, force: true);
  }

  List<Map<String, String>> coursesForStudent(Map<String, String> student) {
    final ids = _enrollments.where((e) => e['studentId'] == student['id'])
        .map((e) => e['courseId']).toSet();
    return _courses.where((c) => ids.contains(c['id'])).toList();
  }

  @override
  void dispose() {
    _cloudEpoch++;
    _saveTimer?.cancel();
    super.dispose();
  }
  bool _isLoadingFromStorage = false;
  bool _isSeeding = false;
  bool _isBackendSyncEnabled = false;
  Future<void>? _loadFuture;
  Future<void>? _prototypeFuture;

  bool get isBackendSyncEnabled => _isBackendSyncEnabled;
  void setBackendSync(bool enabled) {
    _isBackendSyncEnabled = enabled;
  }

  ModeratorDataProvider({
    this.cloud = false,
    this.persistLocal = true,
    bool seedDefaults = true,
    bool loadFromStorageOnStart = true,
    bool enableBackendSync = false,
  }) : _isBackendSyncEnabled = enableBackendSync {
    if (seedDefaults) {
      _isSeeding = true;
      seedDefaultData();
      _isSeeding = false;
    }
    if (loadFromStorageOnStart) {
      _loadFuture = _performLoadFromStorage();
    }
  }

  // ── Supported Branches (Official NIT Goa Acronyms) ──
  static const List<String> supportedBranches = ['CSE', 'ECE', 'EEE', 'MCE', 'CVE'];

  /// Normalizes any branch variation or legacy alias to official NIT Goa acronym
  static String normalizeBranch(String branch) {
    final clean = branch.trim().toUpperCase();
    if (clean == 'ME' || clean == 'MCE' || clean.contains('MECH')) return 'MCE';
    if (clean == 'CE' || clean == 'CVE' || clean.contains('CIVIL')) return 'CVE';
    if (clean == 'EEE' || clean.contains('ELECTRICAL')) return 'EEE';
    if (clean == 'ECE' || clean.contains('ELECTRONIC')) return 'ECE';
    if (clean == 'CSE' || clean.contains('COMPUTER')) return 'CSE';
    return clean;
  }

  static String normalizeSemester(String value) {
    final clean = value.trim().toUpperCase();
    const romans = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII'];
    for (var i = 0; i < romans.length; i++) {
      if ([romans[i], '${romans[i]} SEM', '${i + 1}', 'SEM ${i + 1}', 'SEMESTER ${i + 1}'].contains(clean)) return '${i + 1}';
    }
    return clean;
  }

  static bool sameClass(Map a, Map b) =>
      normalizeBranch('${a['branch'] ?? ''}') == normalizeBranch('${b['branch'] ?? ''}') &&
      normalizeSemester('${a['semester'] ?? ''}') == normalizeSemester('${b['semester'] ?? ''}');

  /// One-time prototype migration; keep real CRs and never resurrect deleted CRs.
  void initializeDemoClassCRs() {
    for (final course in _courses) {
      final branch = normalizeBranch(course['branch'] ?? '');
      final semester = normalizeSemester(course['semester'] ?? '');
      if (!supportedBranches.contains(branch) || semester.isEmpty) continue;
      final key = 'demo_class_cr_v2:$branch:$semester';
      if (localAttendanceTools[key] == true) continue;
      if (!_crs.any((cr) => sameClass(cr, course))) {
        final token = semester.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        addCR('demo.cr.${branch.toLowerCase()}$token@nitgoa.ac.in',
            name: 'Demo CR · $branch ${course['semester']}', branch: branch, semester: course['semester']);
      }
      localAttendanceTools[key] = true;
    }
    notifyListeners();
  }

  // ── Helper to derive branch (avoids course code prefix logic separating courses) ──
  static String deriveBranch(String code, {String defaultBranch = 'ECE'}) {
    return defaultBranch;
  }

  // ── Helper to detect semester from text/label ──
  static String? detectSemesterFromText(String text, {String? year}) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty) return null;
    if (t.contains('m.tech') || t.contains('mtech') || t.contains('m tech')) return 'M.Tech';
    if (t.contains('open') && t.contains('elective')) return 'Open Elective';
    const romans = ['', 'I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII'];
    final parity = RegExp(r'\b(odd|even)\b').firstMatch(t);
    if (parity != null) {
      final embedded = RegExp(r'\b([1-4])(?:st|nd|rd|th)?\s*year\b|\byear\s*([1-4])\b').firstMatch(t);
      final value = embedded?.group(1) ?? embedded?.group(2) ?? year ?? '';
      final match = RegExp(r'^(?:year\s*)?([1-4])(?:st|nd|rd|th)?(?:\s*year)?$', caseSensitive: false).firstMatch(value.trim());
      if (match == null) return null;
      final semester = int.parse(match.group(1)!) * 2 - (parity.group(1) == 'odd' ? 1 : 0);
      return '${romans[semester]} Sem';
    }
    final clean = t.replaceAll(RegExp(r'\b(?:b\.?tech|semester|sem)\b'), '').replaceAll(',', '').trim();
    for (var i = 1; i <= 8; i++) {
      if (clean == romans[i].toLowerCase() || RegExp('^$i(st|nd|rd|th)?\$').hasMatch(clean)) return '${romans[i]} Sem';
    }
    return null;
  }

  String _importSemester(String label, String year, String fallback) {
    final source = label.trim().isEmpty ? fallback : label;
    final result = detectSemesterFromText(source, year: year);
    if (cloud && result == null) {
      throw FormatException('Specify semester I–VIII, or Odd/Even plus a Year (1–4) column. Found: $source');
    }
    return result ?? source;
  }

  // ── Helper to derive semester from code ──
  static String deriveSemester(String code, {String defaultSemester = 'VI Sem'}) {
    final match = RegExp(r'\d+').firstMatch(code);
    if (match != null) {
      final num = int.tryParse(match.group(0) ?? '') ?? 0;
      if (num >= 200 && num < 300) return 'IV Sem';
      if (num >= 300 && num < 400) return 'VI Sem';
      if (num >= 400 && num < 600) return 'VIII Sem';
      if (num >= 600 && num < 900) return 'M.Tech';
    }
    return defaultSemester;
  }

  // ── Helper to extract name from email ──
  static String extractNameFromEmail(String email) {
    final prefix = email.split('@').first.trim();
    final parts = prefix.split(RegExp(r'[._\-]'));
    return parts
        .where((p) => p.isNotEmpty)
        .map((p) => p[0].toUpperCase() + (p.length > 1 ? p.substring(1).toLowerCase() : ''))
        .join(' ');
  }

  // ═══════════════════════════════════════════════════════════
  // 1. COURSES
  // Map fields: 'code', 'name', 'branch', 'semester', 'type'
  // ═══════════════════════════════════════════════════════════
  final List<Map<String, String>> _courses = [];
  List<Map<String, String>> get courses => List.unmodifiable(_courses);

  void addCourse(
    String name,
    String code, {
    String? courseId,
    String? branch,
    String? semester,
    String type = 'Theory',
  }) {
    final cleanCode = code.trim().toUpperCase();
    final cleanName = name.trim();
    if (cleanCode.isEmpty || cleanName.isEmpty) return;

    final determinedBranch = (branch != null && branch.trim().isNotEmpty)
        ? normalizeBranch(branch)
        : 'ECE';

    final determinedSemester = (semester != null && semester.trim().isNotEmpty)
        ? (detectSemesterFromText(semester) ?? semester.trim())
        : deriveSemester(cleanCode);

    // Remove existing if duplicate code in the same branch
    final existing = _courses.where((c) => c['code'] == cleanCode && c['branch'] == determinedBranch && (!cloud || c['semester'] == determinedSemester)).firstOrNull;
    _courses.removeWhere((c) => c['code'] == cleanCode && c['branch'] == determinedBranch && (!cloud || c['semester'] == determinedSemester));
    _courses.add({
      if (existing != null) ...existing,
      if (courseId != null) 'id': courseId,
      'code': cleanCode,
      'name': cleanName,
      'branch': determinedBranch,
      'semester': determinedSemester,
      'type': type,
    });
    if (_isBackendSyncEnabled && !_isSeeding && !_isLoadingFromStorage) {
      CourseApiService.instance.createCourse(
        code: cleanCode,
        name: cleanName,
        branch: determinedBranch,
        semester: determinedSemester,
        type: type,
      ).catchError((_) {});
    }
    notifyListeners();
  }

  void updateCourse(
    String oldCode, {
    String? courseId,
    required String newCode,
    required String newName,
    String? newBranch,
    required String newSemester,
    required String newType,
  }) {
    final idx = _courses.indexWhere((c) => courseId != null ? c['id'] == courseId : c['code'] == oldCode);
    if (idx != -1) {
      final cleanNewCode = newCode.trim().toUpperCase();
      final mapping = _mappings.remove(oldCode);
      if (mapping != null) {
        _mappings[cleanNewCode] = mapping;
      }
      final determinedBranch = (newBranch != null && newBranch.trim().isNotEmpty)
          ? newBranch.trim().toUpperCase()
          : (_courses[idx]['branch'] ?? 'ECE');
      final determinedSemester = (detectSemesterFromText(newSemester) ?? newSemester.trim());

      _courses[idx] = {
        ..._courses[idx],
        'code': cleanNewCode,
        'name': newName.trim(),
        'branch': determinedBranch,
        'semester': determinedSemester,
        'type': newType.trim(),
      };
      if (_isBackendSyncEnabled && !_isSeeding && !_isLoadingFromStorage) {
        CourseApiService.instance.updateCourse(
          oldCode: oldCode,
          newCode: cleanNewCode,
          newName: newName.trim(),
          newBranch: determinedBranch,
          newSemester: determinedSemester,
          newType: newType.trim(),
        ).catchError((_) {});
      }
      notifyListeners();
    }
  }

  void removeCourse(String code, {String? courseId}) {
    _mappings.remove(code);
    _courses.removeWhere((c) => courseId != null ? c['id'] == courseId : c['code'] == code);
    if (_isBackendSyncEnabled && !_isSeeding && !_isLoadingFromStorage) {
      CourseApiService.instance.deleteCourse(code).catchError((_) {});
    }
    notifyListeners();
  }

  void removeCourseAt(int index) {
    if (index >= 0 && index < _courses.length) {
      final code = _courses[index]['code'] ?? '';
      _mappings.remove(code);
      _courses.removeAt(index);
      notifyListeners();
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 2. PROFESSORS
  // Map fields: 'email', 'name', 'department'
  // ═══════════════════════════════════════════════════════════
  final List<Map<String, String>> _professors = [];
  List<Map<String, String>> get professors => List.unmodifiable(_professors);
  List<String> get professorEmails => _professors.map((p) => p['email'] ?? '').toList();

  void addProfessor(String email, {String? name, String? department}) {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;

    final profName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : extractNameFromEmail(cleanEmail);

    _professors.removeWhere((p) => p['email'] == cleanEmail);
    _professors.add({
      'email': cleanEmail,
      'name': profName,
      'department': normalizeBranch(department ?? 'ECE'),
    });
    notifyListeners();
  }

  void addProfessorEmail(String email) => addProfessor(email);

  void removeProfessor(String email) {
    if (cloud) {
      final name = getProfessorNameByEmail(email);
      for (final mapping in [_mappings, _courseMappings]) {
        for (final key in mapping.keys.toList()) {
          mapping[key] = mapping[key]!.split(',').where((v) => v.trim() != name && v.trim() != email).join(', ');
        }
      }
    }
    _mappings.removeWhere((_, profIdentifier) => profIdentifier.contains(email));
    _professors.removeWhere((p) => p['email'] == email);
    notifyListeners();
  }

  void removeProfessorAt(int index) {
    if (index >= 0 && index < _professors.length) {
      final email = _professors[index]['email'] ?? '';
      removeProfessor(email);
    }
  }

  bool isProfessorEmail(String email) {
    final clean = email.trim().toLowerCase();
    return _professors.any((p) => p['email']?.toLowerCase() == clean);
  }

  /// Local prototype identity lookup. Ambiguous first names never select a faculty member.
  String? resolveLocalProfessor(String email) {
    final clean = email.trim().toLowerCase();
    if (cloud) return isProfessorEmail(clean) ? clean : null;
    final username = clean.split('@').first;
    if (RegExp(r'^\d{2}[a-z]{2,3}\d+$').hasMatch(username)) return null;
    if (clean == 'hackathon1379@gmail.com') {
      final matches = _professors.where((p) =>
          (p['name'] ?? '').toLowerCase().contains('anirban')).toList();
      return matches.length == 1 ? matches.single['email'] : null;
    }
    if (isProfessorEmail(clean)) return clean;
    final matches = _professors.where((p) {
      final words = (p['name'] ?? '').toLowerCase()
          .replaceAll(RegExp(r'\b(dr|prof|professor|mr|mrs|ms)\b\.?'), '')
          .trim().split(RegExp(r'[^a-z]+'));
      return words.isNotEmpty && words.first.length > 2 &&
          username.startsWith(words.first);
    }).toList();
    return matches.length == 1 ? matches.single['email'] : null;
  }

  Future<void> initializeLocalPrototype() => _prototypeFuture ??= _initializePrototype();

  Future<void> _initializePrototype() async {
    if (cloud) return;
    await loadFromStorage();
    initializeDemoClassCRs();
    final match = _professors.where((p) =>
        (p['name'] ?? '').toLowerCase().contains('anirban')).toList();
    if (match.length == 1) {
      match.single['email'] = 'hackathon1379@gmail.com';
      notifyListeners();
    }
  }

  Future<bool> flushLocalState() => persistLocal ? LocalStorageService.saveState(toJson()) : Future.value(true);

  void applyPhoneSnapshot(Map<String, dynamic> snapshot) {
    fromJson(snapshot);
    notifyListeners();
  }

  void registerLocalStudent(String email, String verifiedName) {
    if (cloud) return;
    if (portalRoleForEmail(email) == 'moderator' || portalRoleForEmail(email) == 'admin') return;
    final roll = email.split('@').first.toUpperCase();
    final match = RegExp(r'^\d{2}([A-Z]{2,3})\d+$').firstMatch(roll);
    if (match == null || _students.any((s) => s['roll'] == roll)) return;
    final branch = {'EC':'ECE', 'CS':'CSE', 'EE':'EEE', 'ME':'MCE', 'CE':'CVE'}[match[1]] ?? match[1]!;
    _students.add({'roll': roll, 'email': email, 'name': verifiedName,
      'branch': branch, 'semester': 'VI Sem'}); // Existing local prototype's default cohort.
    notifyListeners();
  }

  void ensureLocalDemoRoster(Map<String, String> course) {
    if (cloud) return;
    if (_students.any((s) => sameClass(s, course))) return;
    const names = ['Aarav Deshmukh', 'Aditi Naik', 'Bhavesh Singh', 'Chinmay Patil', 'Diya Kamat', 'Harshit Vernekar'];
    for (var i = 0; i < names.length; i++) {
      _students.add({'roll': 'DEMO-${course['code']}-${i + 1}', 'name': names[i],
        'branch': course['branch'] ?? '', 'semester': course['semester'] ?? '', 'email': '', 'demo': 'true'});
    }
    notifyListeners();
  }

  final Map<String, dynamic> localAttendanceTools = {};
  String? portalRoleForEmail(String email) {
    final account = email.trim().toLowerCase();
    if (account == 'sparshraul2@gmail.com') return 'developer';
    final roles = localAttendanceTools['portal_roles_v1'];
    final role = roles is Map ? roles[account] : null;
    return role == 'moderator' || role == 'admin' ? role as String : null;
  }

  Future<bool> setModeratorAccess(String actor, String email, bool enabled) async {
    if (!['admin', 'developer'].contains(portalRoleForEmail(actor))) {
      throw Exception('Only an admin can manage moderator access.');
    }
    final account = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@nitgoa\.ac\.in$').hasMatch(account)) {
      throw Exception('Use the moderator’s @nitgoa.ac.in Google account.');
    }
    if (account == actor.trim().toLowerCase() || portalRoleForEmail(account) == 'admin') {
      throw Exception('An admin account cannot be changed here.');
    }
    final roles = Map<String, dynamic>.from(localAttendanceTools['portal_roles_v1'] as Map? ?? {});
    if (enabled) { roles[account] = 'moderator'; } else { roles.remove(account); }
    final previous = localAttendanceTools['portal_roles_v1'];
    localAttendanceTools['portal_roles_v1'] = roles;
    final saved = await flushLocalState();
    if (!saved) {
      if (previous == null) { localAttendanceTools.remove('portal_roles_v1'); }
      else { localAttendanceTools['portal_roles_v1'] = previous; }
    }
    notifyListeners();
    return saved;
  }
  Future<bool> saveLocalTool(String key, dynamic value) async {
    localAttendanceTools[key] = value;
    if (cloud) {
      try {
        await _draftStorage.write(key: 'cloud_drafts:$_cloudIdentity',
            value: jsonEncode(localAttendanceTools));
        super.notifyListeners();
        return true;
      } catch (_) { return false; }
    }
    notifyListeners();
    return flushLocalState();
  }

  String? getProfessorNameByEmail(String email) {
    final clean = email.trim().toLowerCase();
    final found = _professors.where((p) => p['email']?.toLowerCase() == clean);
    return found.isNotEmpty ? found.first['name'] : null;
  }

  String? getProfessorEmailByName(String name) {
    final clean = name.trim().toLowerCase();
    final found = _professors.where((p) => (p['name'] ?? '').trim().toLowerCase() == clean);
    return found.isNotEmpty ? found.first['email'] : null;
  }

  // ═══════════════════════════════════════════════════════════
  // 3. CLASS REPRESENTATIVES (CRs)
  // Map fields: 'email', 'name', 'branch', 'semester'
  // ═══════════════════════════════════════════════════════════
  final List<Map<String, String>> _crs = [];
  List<Map<String, String>> get crs => List.unmodifiable(_crs);
  List<String> get crEmails => _crs.map((c) => c['email'] ?? '').toList();

  void addCR(String email, {String? name, String? branch, String? semester}) {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) return;

    final crName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : extractNameFromEmail(cleanEmail);

    _crs.removeWhere((c) => c['email'] == cleanEmail);
    _crs.add({
      'email': cleanEmail,
      'name': crName,
      'branch': normalizeBranch(branch ?? 'ECE'),
      'semester': semester ?? 'IV Sem',
    });
    notifyListeners();
  }

  void addCREmail(String email) => addCR(email);

  void removeCR(String email) {
    _crs.removeWhere((c) => c['email'] == email);
    notifyListeners();
  }

  void removeCRAt(int index) {
    if (index >= 0 && index < _crs.length) {
      _crs.removeAt(index);
      notifyListeners();
    }
  }

  bool isCREmail(String email) {
    final clean = email.trim().toLowerCase();
    return _crs.any((c) => c['email']?.toLowerCase() == clean);
  }

  // ═══════════════════════════════════════════════════════════
  // 4. PROFESSOR ↔ COURSE MAPPINGS
  // courseCode → professorDisplayNameOrEmail
  // ═══════════════════════════════════════════════════════════
  final Map<String, String> _mappings = {};
  Map<String, String> get mappings => Map.unmodifiable(_mappings);

  void assignProfessor(String courseCode, String professorNameOrEmail, {String? courseId}) {
    var cleaned = professorNameOrEmail.trim();
    if (cleaned.contains('(') && cleaned.endsWith(')')) {
      final namePart = cleaned.substring(0, cleaned.indexOf('(')).trim();
      if (namePart.isNotEmpty) {
        cleaned = namePart;
      }
    } else if (cleaned.contains('@')) {
      cleaned = getProfessorNameByEmail(cleaned) ?? extractNameFromEmail(cleaned);
    }
    _mappings[courseCode.trim().toUpperCase()] = cleaned;
    for (final c in _courses.where((c) => courseId != null ? c['id'] == courseId : c['code'] == courseCode.trim().toUpperCase())) {
      if (c['id'] != null) _courseMappings[c['id']!] = cleaned;
    }
    if (_isBackendSyncEnabled && !_isSeeding && !_isLoadingFromStorage) {
      CourseApiService.instance.assignProfessor(
        courseCode: courseCode,
        professorName: cleaned,
      ).catchError((_) {});
    }
    notifyListeners();
  }

  bool isCourseAssignedToProfessor(String courseCode, String email, {String? courseId}) {
    final assigned = getProfessorForCourse(courseCode, courseId: courseId);
    if (assigned == null || email.trim().isEmpty) return false;
    if (cloud) {
      final tokens = assigned.split(',').map((s) => s.trim().toLowerCase());
      return tokens.contains(email.toLowerCase()) || tokens.contains(getProfessorNameByEmail(email)?.toLowerCase());
    }
    final assignedClean = assigned.trim().toLowerCase();
    final emailClean = email.trim().toLowerCase();
    if (assignedClean.contains(emailClean) || emailClean.contains(assignedClean)) return true;
    final name = getProfessorNameByEmail(email);
    if (name != null) {
      final nameClean = name.trim().toLowerCase();
      if (assignedClean == nameClean || assignedClean.contains(nameClean) || nameClean.contains(assignedClean)) {
        return true;
      }
      final normAssigned = CourseMatcherService.normalizeProfName(assigned).toLowerCase();
      final normName = CourseMatcherService.normalizeProfName(name).toLowerCase();
      if (normAssigned == normName || normAssigned.contains(normName) || normName.contains(normAssigned)) {
        return true;
      }
      if (CourseMatcherService.isSameFaculty(assigned, name)) {
        return true;
      }
    }
    return false;
  }

  void removeAssignment(String courseCode, {String? courseId}) {
    for (final c in _courses.where((c) => courseId != null ? c['id'] == courseId : c['code'] == courseCode.trim().toUpperCase())) {
      if (c['id'] != null) _courseMappings[c['id']!] = '';
    }
    _mappings.remove(courseCode.trim().toUpperCase());
    notifyListeners();
  }

  String? getProfessorForCourse(String courseCode, {String? courseId}) =>
      courseId != null ? _courseMappings[courseId] : _mappings[courseCode.trim().toUpperCase()];

  List<Map<String, String>> get unassignedCourses =>
      _courses.where((c) => !_mappings.containsKey(c['code'])).toList();

  List<Map<String, String>> get assignedCourses =>
      _courses.where((c) => _mappings.containsKey(c['code'])).toList();

  // ═══════════════════════════════════════════════════════════
  // 5. STUDENTS (by branch & semester)
  // Map fields: 'roll', 'name', 'branch', 'semester', 'email'
  // ═══════════════════════════════════════════════════════════
  final List<Map<String, String>> _students = [];
  List<Map<String, String>> get students => List.unmodifiable(_students);

  void saveStudent(Map<String, String> row, {required bool isCr}) {
    _students.removeWhere((s) => row['id'] != null ? s['id'] == row['id'] : s['email'] == row['email']);
    _students.add(Map<String, String>.from(row));
    _crs.removeWhere((s) => row['id'] != null ? s['id'] == row['id'] : s['email'] == row['email']);
    if (isCr) _crs.add(Map<String, String>.from(row));
    notifyListeners();
  }

  List<Map<String, String>> getStudentsForCourse(String courseCode, {String? courseId}) {
    if (cloud) {
      final id = courseId ?? _courses.where((c) => c['code'] == courseCode).firstOrNull?['id'];
      final ids = _enrollments.where((e) => e['courseId'] == id).map((e) => e['studentId']).toSet();
      return _students.where((s) => ids.contains(s['id'])).toList();
    }
    final course = _courses.firstWhere(
      (c) => c['code'] == courseCode,
      orElse: () => {},
    );
    if (course.isEmpty) return _students.take(15).toList();

    final branch = course['branch'] ?? 'ECE';
    final sem = course['semester'] ?? 'IV Sem';

    final matched = _students.where((s) {
      final sBranch = s['branch'] ?? '';
      final sSem = s['semester'] ?? '';
      return (branch == 'General' || normalizeBranch(sBranch) == normalizeBranch(branch)) && normalizeSemester(sSem) == normalizeSemester(sem);
    }).toList();

    if (matched.isNotEmpty) return matched;
    // Fallback: Return students from that branch or sample list
    final branchStudents = _students.where((s) => s['branch'] == branch).toList();
    return branchStudents.isNotEmpty ? branchStudents : _students.take(15).toList();
  }

  // ═══════════════════════════════════════════════════════════
  // 6. ATTENDANCE SESSIONS & RECORDS
  // ═══════════════════════════════════════════════════════════
  final List<Map<String, dynamic>> _attendanceSessions = [];
  List<Map<String, dynamic>> get attendanceSessions => List.unmodifiable(_attendanceSessions);

  void applySharedAttendance(List<dynamic> sessions) {
    bool changed = false;
    for (final raw in sessions) {
      final session = Map<String, dynamic>.from(raw as Map);
      session['timestamp'] = DateTime.parse(session['timestamp'] as String);
      final index = _attendanceSessions.indexWhere((s) => s['id'] == session['id']);
      if (index >= 0 && (_attendanceSessions[index]['version'] as int? ?? 0) > (session['version'] as int? ?? 0)) { continue; }
      if (index >= 0 && _attendanceSessions[index]['version'] == session['version'] &&
          _attendanceSessions[index]['timestamp'] == session['timestamp']) { continue; }
      if (index >= 0) { _attendanceSessions[index] = session; }
      else { _attendanceSessions.add(session); }
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void recordAttendance({
    required String courseCode,
    required String date,
    required int lectureNumber,
    required String markedBy,
    required String markedByName,
    required List<String> presentRolls,
    required List<String> absentRolls,
  }) {
    final id = 'att_${courseCode}_${date}_$lectureNumber';
    _attendanceSessions.removeWhere((s) => s['id'] == id);

    _attendanceSessions.add({
      'id': id,
      'courseCode': courseCode,
      'date': date,
      'lectureNumber': lectureNumber,
      'markedBy': markedBy,
      'markedByName': markedByName,
      'presentRolls': List<String>.from(presentRolls),
      'absentRolls': List<String>.from(absentRolls),
      'totalStudents': presentRolls.length + absentRolls.length,
      'timestamp': DateTime.now(),
    });
    if (_isBackendSyncEnabled && !_isSeeding && !_isLoadingFromStorage) {
      AttendanceApiService.instance.recordAttendance(
        courseCode: courseCode,
        date: date,
        lectureNumber: lectureNumber,
        markedBy: markedBy,
        markedByName: markedByName,
        markedByRole: 'professor',
        presentRolls: presentRolls,
        absentRolls: absentRolls,
      ).catchError((_) {});
    }
    notifyListeners();
  }

  List<Map<String, dynamic>> getSessionsForCourse(String courseCode, {String? courseId}) {
    return _attendanceSessions
        .where((s) => courseId != null ? s['courseId'] == courseId : s['courseCode'] == courseCode)
        .toList()
      ..sort((a, b) => (b['timestamp'] as DateTime).compareTo(a['timestamp'] as DateTime));
  }

  Map<String, dynamic> getStudentAttendanceStats(String rollNumber) {
    int total = 0;
    int attended = 0;

    for (final s in _attendanceSessions) {
      final present = List<String>.from(s['presentRolls'] as Iterable? ?? []);
      final absent = List<String>.from(s['absentRolls'] as Iterable? ?? []);

      if (present.contains(rollNumber)) {
        total++;
        attended++;
      } else if (absent.contains(rollNumber)) {
        total++;
      }
    }

    final percentage = total > 0 ? (attended / total) * 100 : 0.0;
    return {
      'total': total,
      'attended': attended,
      'percentage': percentage,
    };
  }

  // ═══════════════════════════════════════════════════════════
  // 7. CSV / EXCEL PARSERS
  // ═══════════════════════════════════════════════════════════
  static String detectBranchFromLines(Iterable<String> lines) {
    for (final line in lines.take(15)) {
      final l = line.toLowerCase();
      if (l.contains('eee department') || l.contains('electrical') || l.contains('dept of eee') || l.contains('department of eee')) {
        return 'EEE';
      }
      if (l.contains('ece department') || l.contains('electronics') || l.contains('dept of ece') || l.contains('department of ece')) {
        return 'ECE';
      }
      if (l.contains('cse department') || l.contains('computer science') || l.contains('dept of cse') || l.contains('department of cse')) {
        return 'CSE';
      }
      if (l.contains('mechanical') || l.contains('mce department') || l.contains('me department') || l.contains('dept of mce') || l.contains('department of mce')) {
        return 'MCE';
      }
      if (l.contains('civil') || l.contains('cve department') || l.contains('ce department') || l.contains('dept of cve') || l.contains('department of cve')) {
        return 'CVE';
      }
    }

    // Secondary fallback: count course code prefixes
    int cveCount = 0;
    int mceCount = 0;
    int cseCount = 0;
    int eeeCount = 0;
    int eceCount = 0;
    final codeRegex = RegExp(r'\b(CVE|CE|MCE|ME|CS|EE|EC)\d{3}\b', caseSensitive: false);
    for (final line in lines) {
      for (final match in codeRegex.allMatches(line)) {
        final prefix = (match.group(1) ?? '').toUpperCase();
        if (prefix == 'CE' || prefix == 'CVE') {
          cveCount++;
        } else if (prefix == 'ME' || prefix == 'MCE') {
          mceCount++;
        } else if (prefix == 'CS') {
          cseCount++;
        } else if (prefix == 'EE') {
          eeeCount++;
        } else if (prefix == 'EC') {
          eceCount++;
        }
      }
    }
    if (cveCount > 0 && cveCount >= mceCount && cveCount >= cseCount && cveCount >= eeeCount && cveCount >= eceCount) {
      return 'CVE';
    }
    if (mceCount > 0 && mceCount >= cveCount && mceCount >= cseCount && mceCount >= eeeCount && mceCount >= eceCount) {
      return 'MCE';
    }
    if (cseCount > 0 && cseCount >= cveCount && cseCount >= mceCount && cseCount >= eeeCount && cseCount >= eceCount) {
      return 'CSE';
    }
    if (eeeCount > 0 && eeeCount >= cveCount && eeeCount >= mceCount && eeeCount >= cseCount && eeeCount >= eceCount) {
      return 'EEE';
    }
    if (eceCount > 0 && eceCount >= cveCount && eceCount >= mceCount && eceCount >= cseCount && eceCount >= eeeCount) {
      return 'ECE';
    }

    return '';
  }

  static String resolveCourseBranch(String code, {String? cellBranch, required String fallbackBranch}) {
    if (cellBranch != null && cellBranch.trim().isNotEmpty && !cellBranch.toLowerCase().contains('sem')) {
      final b = normalizeBranch(cellBranch);
      if (supportedBranches.contains(b)) return b;
    }
    final clean = code.trim().toUpperCase();
    if (clean.startsWith('EE')) return 'EEE';
    if (clean.startsWith('CS')) return 'CSE';
    if (clean.startsWith('EC')) return 'ECE';
    if (clean.startsWith('ME') || clean.startsWith('MCE')) return 'MCE';
    if (clean.startsWith('CE') || clean.startsWith('CVE')) return 'CVE';
    return normalizeBranch(fallbackBranch);
  }

  int _prepareCloudFaculty(List<Map<String, String>> rows) {
    final additions = <Map<String, String>>[];
    var assigned = 0;
    for (final row in rows) {
      final name = (row['coordinator'] ?? '').trim();
      final email = (row['facultyEmail'] ?? '').trim().toLowerCase();
      if (name.isEmpty && email.isEmpty) continue;
      final matches = [..._professors, ...additions].where((p) => email.isNotEmpty
          ? p['email'] == email
          : CourseMatcherService.normalizeProfName(p['name'] ?? '').toLowerCase() == CourseMatcherService.normalizeProfName(name).toLowerCase()).toList();
      if (matches.length == 1) {
        row['professor'] = matches.single['name']!;
      } else if (matches.isEmpty && name.isNotEmpty && RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
        additions.add({'name': name, 'email': email, 'department': row['branch']!});
        row['professor'] = name;
      } else {
        throw FormatException('Register $name with their Google email in Admin first, or add a Faculty Email column to the import.');
      }
      assigned++;
    }
    for (final p in additions) {
      addProfessor(p['email']!, name: p['name'], department: p['department']);
    }
    return assigned;
  }

  int assignImportedFaculty(List<Map<String, String>> rawCourses, String targetBranch) {
    int profsAssigned = 0;
    final unassignedCourses = <Map<String, String>>[];

    for (final c in rawCourses) {
      final code = c['code']!;
      final branch = c['branch']!;
      final rawCoord = c['coordinator'] ?? '';
      if (rawCoord.trim().isNotEmpty) {
        final coordinators = CourseMatcherService.splitCoordinators(rawCoord);
        final primaryCoord = coordinators.isNotEmpty ? coordinators.first : CourseMatcherService.normalizeProfName(rawCoord);
        if (primaryCoord.isNotEmpty) {
          final normalized = CourseMatcherService.normalizeProfName(primaryCoord);
          final email = CourseMatcherService.facultyEmails[normalized] ??
              '${normalized.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '.').replaceAll(RegExp(r'\.+'), '.')}@nitgoa.ac.in';
          final dept = CourseMatcherService.getDepartmentForFaculty(normalized) ?? branch;
          addProfessor(email, name: normalized, department: dept);
          assignProfessor(code, normalized);
          profsAssigned++;
          continue;
        }
      }
      unassignedCourses.add(c);
    }

    // Only for courses that had NO coordinator in the file, use CourseMatcherService
    if (unassignedCourses.isNotEmpty) {
      final matched = CourseMatcherService.matchCourses(rawCourses: unassignedCourses);
      matched.forEach((cCode, res) {
        final dept = CourseMatcherService.getDepartmentForFaculty(res.professorName) ?? targetBranch;
        addProfessor(res.professorEmail, name: res.professorName, department: dept);
        assignProfessor(cCode, res.displayMapping);
        profsAssigned++;
      });
    }

    return profsAssigned;
  }

  Map<String, int> importCsvData(String csvContent, {String? defaultBranch}) {
    final lines = csvContent
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (lines.isEmpty) return {'courses': 0, 'professors': 0};

    final firstLine = lines.first;
    String delimiter = ',';
    if (firstLine.contains('\t')) {
      delimiter = '\t';
    } else if (firstLine.contains(';') && !firstLine.contains(',')) {
      delimiter = ';';
    }

    int headerIndex = 0;
    List<String> headers = [];
    for (int i = 0; i < lines.length && i < 10; i++) {
      final cells = lines[i].split(delimiter).map((c) => c.trim().toLowerCase()).toList();
      if (cells.length >= 3 &&
          (cells.any((c) => c.contains('code') || c == 'sub code' || c == 'course_code') ||
           (cells.any((c) => c.contains('course')) && cells.any((c2) => c2.contains('name') || c2.contains('coord') || c2.contains('prof'))))) {
        headerIndex = i;
        headers = cells;
        break;
      }
    }

    if (headers.isEmpty) {
      headers = lines.first.split(delimiter).map((c) => c.trim().toLowerCase()).toList();
    }

    int codeIdx = -1;
    int nameIdx = -1;
    int branchIdx = -1;
    int semIdx = -1;
    int yearIdx = -1;
    int typeIdx = -1;
    int profIdx = -1;
    int profEmailIdx = -1;
    int slIdx = -1;

    for (int i = 0; i < headers.length; i++) {
      final h = headers[i];
      if (slIdx == -1 && (h.contains('sl') || h.contains('s.no') || h.contains('sr') || h == '#')) {
        slIdx = i;
      } else if (codeIdx == -1 && (h.contains('code') || h == 'sub code' || h == 'course_code')) {
        codeIdx = i;
      } else if (profEmailIdx == -1 && h.contains('email')) {
        profEmailIdx = i;
      } else if (profIdx == -1 && (h.contains('prof') || h.contains('faculty') || h.contains('teacher') || h.contains('instructor'))) {
        profIdx = i;
      } else if (nameIdx == -1 && (h.contains('name') || h.contains('title') || h.contains('subject') || h == 'course')) {
        nameIdx = i;
      } else if (branchIdx == -1 && (h.contains('branch') || h.contains('dept') || h.contains('department'))) {
        branchIdx = i;
      } else if (yearIdx == -1 && h.contains('year')) {
        yearIdx = i;
      } else if (semIdx == -1 && (h.contains('sem') || h.contains('program'))) {
        semIdx = i;
      } else if (typeIdx == -1 && (h.contains('type') || h == 'l-t-p' || h == 'category')) {
        typeIdx = i;
      } else if (profIdx == -1 && (h.contains('coordinator') || h.contains('prof') || h.contains('faculty') || h.contains('teacher') || h.contains('instructor'))) {
        profIdx = i;
      }
    }

    if (codeIdx == -1 && headers.length > 1) codeIdx = 1;
    if (nameIdx == -1 && headers.length > 2) nameIdx = 2;

    int coursesAdded = 0;
    final rawCourses = <Map<String, String>>[];

    String currentSemester = cloud ? '' : 'VI Sem';
    final detectedFileBranch = detectBranchFromLines(lines);
    final targetBranch = (defaultBranch != null && defaultBranch.trim().isNotEmpty && defaultBranch != 'Auto-detect')
        ? defaultBranch.trim().toUpperCase()
        : (detectedFileBranch.isNotEmpty ? detectedFileBranch : 'ECE');

    for (int i = headerIndex + 1; i < lines.length; i++) {
      final cells = lines[i].split(delimiter).map((c) => c.trim().replaceAll('"', '')).toList();

      // Check if any non-name/non-code cell in this row indicates a semester change (e.g. "BTech, VI Sem")
      for (int c = 0; c < cells.length; c++) {
        if (c == nameIdx || c == codeIdx || c == profIdx || c == slIdx || c == yearIdx) continue;
        if (c != semIdx && RegExp(r'^[1-8](?:st|nd|rd|th)?$', caseSensitive: false).hasMatch(cells[c].trim())) continue;
        final detected = detectSemesterFromText(cells[c], year: yearIdx >= 0 && yearIdx < cells.length ? cells[yearIdx] : null);
        if (detected != null) {
          currentSemester = detected;
          break;
        }
      }

      if (codeIdx != -1 && codeIdx < cells.length) {
        final code = cells[codeIdx].toUpperCase();
        if (code.isEmpty ||
            code.toLowerCase() == 'code' ||
            code.toLowerCase() == 'course code' ||
            code.toLowerCase().contains('sl') ||
            code.contains('BTECH') ||
            code.contains('MTECH')) {
          continue;
        }

        final name = (nameIdx != -1 && nameIdx < cells.length && cells[nameIdx].isNotEmpty)
            ? cells[nameIdx]
            : 'Course $code';

        final cellBranch = (branchIdx != -1 && branchIdx < cells.length) ? cells[branchIdx] : null;
        final branch = cloud && (cellBranch == null || cellBranch.trim().isEmpty)
            ? normalizeBranch(targetBranch)
            : resolveCourseBranch(code, cellBranch: cellBranch, fallbackBranch: targetBranch);

        final sem = _importSemester(
            semIdx >= 0 && semIdx < cells.length ? cells[semIdx] : '',
            yearIdx >= 0 && yearIdx < cells.length ? cells[yearIdx] : '', currentSemester);

        final rawType = (typeIdx != -1 && typeIdx < cells.length && cells[typeIdx].isNotEmpty)
            ? cells[typeIdx]
            : '';
        final ltp = RegExp(r'^([0-9]+)\s*-\s*([0-9]+)\s*-\s*([0-9]+)$').firstMatch(rawType);
        final type = cloud && ltp != null
            ? (int.parse(ltp.group(3)!) > 0 ? 'Practical' : 'Theory')
            : rawType.isNotEmpty ? rawType : RegExp(r'\blab(?:oratory)?\b', caseSensitive: false).hasMatch(name) ? 'Practical' : 'Theory';

        coursesAdded++;

        final profValue = (profIdx != -1 && profIdx < cells.length) ? cells[profIdx].trim() : '';
        rawCourses.add({
          'code': code,
          'name': name,
          'branch': branch,
          'semester': sem,
          'type': type,
          'coordinator': profValue,
          'facultyEmail': profEmailIdx >= 0 && profEmailIdx < cells.length ? cells[profEmailIdx].trim().toLowerCase() : '',
        });
      }
    }

    final profsAdded = cloud ? _prepareCloudFaculty(rawCourses) : 0;
    for (final row in rawCourses) {
      addCourse(row['name']!, row['code']!, branch: row['branch'], semester: row['semester'], type: row['type']!);
      if (cloud && row['professor'] != null) {
        final course = _courses.firstWhere((c) => c['code'] == row['code'] && c['branch'] == row['branch'] && c['semester'] == row['semester']);
        course['professor'] = row['professor']!;
        if (course['id'] != null) _courseMappings[course['id']!] = row['professor']!;
      }
    }
    final localProfsAdded = cloud ? 0 : assignImportedFaculty(rawCourses, targetBranch);
    if (_isBackendSyncEnabled && rawCourses.isNotEmpty) {
      CourseApiService.instance.bulkSyncCourses(rawCourses).catchError((_) => <String, dynamic>{});
    }
    notifyListeners();
    return {'courses': coursesAdded, 'professors': profsAdded + localProfsAdded};
  }

  static int _colLetterToIndex(String ref) {
    final letters = ref.replaceAll(RegExp(r'[^A-Z]'), '');
    int index = 0;
    for (int i = 0; i < letters.length; i++) {
      index = index * 26 + (letters.codeUnitAt(i) - 64);
    }
    return index - 1;
  }

  static List<List<String>> extractRowsFromBytes(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);

      // 1. Check for sharedStrings
      final sharedStrings = <String>[];
      final sstFile = archive.findFile('xl/sharedStrings.xml');
      if (sstFile != null) {
        final sstXml = XmlDocument.parse(utf8.decode(sstFile.content as List<int>));
        for (final si in sstXml.findAllElements('si')) {
          sharedStrings.add(si.findAllElements('t').map((e) => e.innerText).join());
        }
      }

      // 2. Find sheet
      ArchiveFile? sheetFile = archive.findFile('xl/worksheets/sheet1.xml');
      if (sheetFile == null) {
        for (final f in archive) {
          if (f.name.startsWith('xl/worksheets/') && f.name.endsWith('.xml')) {
            sheetFile = f;
            break;
          }
        }
      }

      if (sheetFile != null) {
        final sheetXml = XmlDocument.parse(utf8.decode(sheetFile.content as List<int>));
        final rowsList = <List<String>>[];

        for (final rowElem in sheetXml.findAllElements('row')) {
          final Map<int, String> colMap = {};
          int maxCol = -1;

          for (final c in rowElem.findElements('c')) {
            final ref = c.getAttribute('r') ?? '';
            final colIdx = _colLetterToIndex(ref);
            if (colIdx < 0) continue;
            if (colIdx > maxCol) maxCol = colIdx;

            final type = c.getAttribute('t');
            String value = '';

            final isElem = c.findElements('is').firstOrNull;
            if (isElem != null) {
              value = isElem.findElements('t').firstOrNull?.innerText ?? '';
            } else {
              final vElem = c.findElements('v').firstOrNull;
              if (vElem != null) {
                final rawVal = vElem.innerText.trim();
                if (type == 's') {
                  final idx = int.tryParse(rawVal) ?? -1;
                  if (idx >= 0 && idx < sharedStrings.length) {
                    value = sharedStrings[idx];
                  }
                } else {
                  value = rawVal;
                }
              }
            }
            colMap[colIdx] = value.trim();
          }

          if (maxCol >= 0) {
            rowsList.add(List<String>.generate(maxCol + 1, (i) => colMap[i] ?? ''));
          }
        }

        if (rowsList.isNotEmpty) return rowsList;
      }
    } catch (_) {
      // Fallback below
    }

    // Fallback: standard package:excel
    try {
      final excel = Excel.decodeBytes(bytes);
      final fallbackRows = <List<String>>[];
      for (final table in excel.tables.keys) {
        final sheet = excel.tables[table];
        if (sheet == null) continue;
        for (final row in sheet.rows) {
          fallbackRows.add(row.map((cell) => cell?.value?.toString().trim() ?? '').toList());
        }
      }
      return fallbackRows;
    } catch (_) {
      return [];
    }
  }

  Map<String, int> importExcelBytes(List<int> bytes, {String? defaultBranch, String? fileName}) {
    final rows = extractRowsFromBytes(bytes);
    if (rows.isEmpty) return {'courses': 0, 'professors': 0};

    int coursesAdded = 0;

    int headerIdx = -1;
    List<String> headers = [];
    for (int r = 0; r < rows.length && r < 10; r++) {
      final line = rows[r].map((c) => c.toLowerCase()).toList();
      if (line.length >= 3 && line.any((c) => c.contains('code') || (c.contains('course') && line.any((c2) => c2.contains('name') || c2.contains('coord'))))) {
        headerIdx = r;
        headers = line;
        break;
      }
    }

    if (headerIdx == -1) {
      headerIdx = 0;
      headers = rows.first.map((c) => c.toLowerCase()).toList();
    }

    int codeIdx = -1;
    int nameIdx = -1;
    int branchIdx = -1;
    int semIdx = -1;
    int yearIdx = -1;
    int typeIdx = -1;
    int profIdx = -1;
    int profEmailIdx = -1;
    int slIdx = -1;

    for (int i = 0; i < headers.length; i++) {
      final h = headers[i];
      if (slIdx == -1 && (h.contains('sl') || h.contains('s.no') || h.contains('sr') || h == '#')) {
        slIdx = i;
      } else if (codeIdx == -1 && (h.contains('code') || h.contains('sub code') || h.contains('course_code'))) {
        codeIdx = i;
      } else if (profEmailIdx == -1 && h.contains('email')) {
        profEmailIdx = i;
      } else if (profIdx == -1 && (h.contains('prof') || h.contains('faculty') || h.contains('teacher') || h.contains('instructor'))) {
        profIdx = i;
      } else if (nameIdx == -1 && (h.contains('name') || h.contains('title') || h.contains('subject') || h.contains('course name'))) {
        nameIdx = i;
      } else if (branchIdx == -1 && (h.contains('branch') || h.contains('dept') || h.contains('department'))) {
        branchIdx = i;
      } else if (yearIdx == -1 && h.contains('year')) {
        yearIdx = i;
      } else if (semIdx == -1 && (h.contains('sem') || h.contains('program'))) {
        semIdx = i;
      } else if (typeIdx == -1 && (h.contains('type') || h == 'l-t-p' || h == 'category')) {
        typeIdx = i;
      } else if (profIdx == -1 && (h.contains('coordinator') || h.contains('prof') || h.contains('faculty') || h.contains('teacher') || h.contains('instructor'))) {
        profIdx = i;
      }
    }

    if (codeIdx == -1 && headers.length > 1) codeIdx = 1;
    if (nameIdx == -1 && headers.length > 2) nameIdx = 2;

    final rawCourses = <Map<String, String>>[];
    String currentSemester = cloud ? '' : 'VI Sem';

    final detectedFileBranch = detectBranchFromLines(rows.take(15).map((r) => r.join(' ')));
    String targetBranch = (defaultBranch != null && defaultBranch.trim().isNotEmpty && defaultBranch != 'Auto-detect')
        ? defaultBranch.trim().toUpperCase()
        : (detectedFileBranch.isNotEmpty ? detectedFileBranch : '');

    if (targetBranch.isEmpty && fileName != null) {
      final fLower = fileName.toLowerCase();
      if (fLower.contains('eee') || fLower.contains('electrical')) {
        targetBranch = 'EEE';
      } else if (fLower.contains('ece') || fLower.contains('electronics')) {
        targetBranch = 'ECE';
      } else if (fLower.contains('cse') || fLower.contains('computer')) {
        targetBranch = 'CSE';
      } else if (fLower.contains('mechanical') || fLower.contains('mce') || fLower.contains('me')) {
        targetBranch = 'MCE';
      } else if (fLower.contains('civil') || fLower.contains('cve') || fLower.contains('ce')) {
        targetBranch = 'CVE';
      }
    }
    if (targetBranch.isEmpty) {
      targetBranch = 'ECE';
    }

    for (int r = headerIdx + 1; r < rows.length; r++) {
      final cells = rows[r];

      // Check if any non-name/non-code cell in this row indicates a semester change (e.g. "BTech, VI Sem")
      for (int c = 0; c < cells.length; c++) {
        if (c == nameIdx || c == codeIdx || c == profIdx || c == slIdx || c == yearIdx) continue;
        if (c != semIdx && RegExp(r'^[1-8](?:st|nd|rd|th)?$', caseSensitive: false).hasMatch(cells[c].trim())) continue;
        final detected = detectSemesterFromText(cells[c], year: yearIdx >= 0 && yearIdx < cells.length ? cells[yearIdx] : null);
        if (detected != null) {
          currentSemester = detected;
          break;
        }
      }

      if (codeIdx != -1 && codeIdx < cells.length) {
        final code = cells[codeIdx].toUpperCase();
        if (code.isEmpty ||
            code.toLowerCase() == 'code' ||
            code.toLowerCase() == 'course code' ||
            code.toLowerCase().contains('sl') ||
            code == 'SL. NO' ||
            code.contains('BTECH') ||
            code.contains('MTECH')) {
          continue;
        }

        final name = (nameIdx != -1 && nameIdx < cells.length && cells[nameIdx].isNotEmpty)
            ? cells[nameIdx]
            : 'Course $code';

        final cellBranch = (branchIdx != -1 && branchIdx < cells.length && cells[branchIdx].isNotEmpty && !cells[branchIdx].toLowerCase().contains('sem'))
            ? cells[branchIdx]
            : null;
        final branch = cloud && (cellBranch == null || cellBranch.trim().isEmpty)
            ? normalizeBranch(targetBranch)
            : resolveCourseBranch(code, cellBranch: cellBranch, fallbackBranch: targetBranch);

        final sem = _importSemester(
            semIdx >= 0 && semIdx < cells.length ? cells[semIdx] : '',
            yearIdx >= 0 && yearIdx < cells.length ? cells[yearIdx] : '', currentSemester);

        final rawType = (typeIdx != -1 && typeIdx < cells.length && cells[typeIdx].isNotEmpty)
            ? cells[typeIdx]
            : '';
        final ltp = RegExp(r'^([0-9]+)\s*-\s*([0-9]+)\s*-\s*([0-9]+)$').firstMatch(rawType);
        final type = cloud && ltp != null
            ? (int.parse(ltp.group(3)!) > 0 ? 'Practical' : 'Theory')
            : rawType.isNotEmpty ? rawType : RegExp(r'\blab(?:oratory)?\b', caseSensitive: false).hasMatch(name) ? 'Practical' : 'Theory';

        coursesAdded++;

        final profValue = (profIdx != -1 && profIdx < cells.length) ? cells[profIdx].trim() : '';
        rawCourses.add({
          'code': code,
          'name': name,
          'branch': branch,
          'semester': sem,
          'type': type,
          'coordinator': profValue,
          'facultyEmail': profEmailIdx >= 0 && profEmailIdx < cells.length ? cells[profEmailIdx].trim().toLowerCase() : '',
        });
      }
    }

    final profsAdded = cloud ? _prepareCloudFaculty(rawCourses) : 0;
    for (final row in rawCourses) {
      addCourse(row['name']!, row['code']!, branch: row['branch'], semester: row['semester'], type: row['type']!);
      if (cloud && row['professor'] != null) {
        final course = _courses.firstWhere((c) => c['code'] == row['code'] && c['branch'] == row['branch'] && c['semester'] == row['semester']);
        course['professor'] = row['professor']!;
        if (course['id'] != null) _courseMappings[course['id']!] = row['professor']!;
      }
    }
    final localProfsAdded = cloud ? 0 : assignImportedFaculty(rawCourses, targetBranch);
    if (_isBackendSyncEnabled && rawCourses.isNotEmpty) {
      CourseApiService.instance.bulkSyncCourses(rawCourses).catchError((_) => <String, dynamic>{});
    }
    notifyListeners();
    return {'courses': coursesAdded, 'professors': profsAdded + localProfsAdded};
  }

  // ═══════════════════════════════════════════════════════════
  // 8. LOCAL JSON PERSISTENCE (Survives Restarts Until DB Connected)
  // ═══════════════════════════════════════════════════════════
  bool get isLoadingFromStorage => _isLoadingFromStorage;

  @override
  void notifyListeners() {
    super.notifyListeners();
    if (!_isLoadingFromStorage && !_isSeeding) {
      _persist();
    }
  }

  void _persist() {
    if (cloud) {
      if (!cloudReady || cloudSaving || cloudError != null ||
          !['admin', 'developer'].contains(_cloudRole) || jsonEncode(_catalog()) == _savedCatalog) { return; }
      cloudSaving = true;
      _saveTimer?.cancel();
      _saveTimer = Timer(Duration.zero, saveCloudCatalog);
      scheduleMicrotask(() => super.notifyListeners());
      return;
    }
    if (persistLocal) LocalStorageService.saveState(toJson());
  }

  Map<String, dynamic> toJson() {
    return {
      if (cloud) 'courseMappings': _courseMappings,
      if (cloud) 'enrollments': _enrollments,
      'courses': _courses,
      'professors': _professors,
      'crs': _crs,
      'mappings': _mappings,
      'students': _students,
      'localAttendanceTools': localAttendanceTools,
      'attendanceSessions': _attendanceSessions.map((s) {
        return {
          ...s,
          'timestamp': (s['timestamp'] is DateTime)
              ? (s['timestamp'] as DateTime).toIso8601String()
              : s['timestamp']?.toString(),
          'presentRolls': List<String>.from(s['presentRolls'] as Iterable? ?? []),
          'absentRolls': List<String>.from(s['absentRolls'] as Iterable? ?? []),
        };
      }).toList(),
    };
  }

  void fromJson(Map<String, dynamic> json) {
    if (json['courseMappings'] is Map) {
      _courseMappings..clear()..addAll(Map<String, String>.from(json['courseMappings']));
    }
    if (json['enrollments'] is List) {
      _enrollments = [for (final row in json['enrollments']) Map<String, String>.from(row)];
    }
    if (json['courses'] is List) {
      _courses.clear();
      for (final c in json['courses'] as List) {
        if (c is Map) {
          _courses.add(Map<String, String>.from(c.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))));
        }
      }
    }

    if (json['professors'] is List) {
      _professors.clear();
      for (final p in json['professors'] as List) {
        if (p is Map) {
          final profMap = Map<String, String>.from(p.map((k, v) => MapEntry(k.toString(), v?.toString() ?? '')));
          final name = profMap['name'] ?? '';
          final officialDept = CourseMatcherService.getDepartmentForFaculty(name) ??
              CourseMatcherService.getDepartmentForFaculty(profMap['email'] ?? '');
          if (!cloud && officialDept != null && officialDept.isNotEmpty) {
            profMap['department'] = officialDept;
          }
          _professors.add(profMap);
        }
      }
    }

    if (json['crs'] is List) {
      _crs.clear();
      for (final cr in json['crs'] as List) {
        if (cr is Map) {
          _crs.add(Map<String, String>.from(cr.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))));
        }
      }
    }

    if (json['mappings'] is Map) {
      _mappings.clear();
      for (final entry in (json['mappings'] as Map).entries) {
        final code = entry.key.toString().toUpperCase();
        var prof = entry.value?.toString() ?? '';
        if (!cloud && code == 'CS655' && (prof.contains('Najiya') || prof.isEmpty)) {
          prof = 'Dr. Pravati Swain';
        }
        _mappings[code] = prof;
      }
    }

    if (json['students'] is List) {
      if (json['localAttendanceTools'] is Map) {
        localAttendanceTools.addAll(Map<String, dynamic>.from(json['localAttendanceTools']));
      }
      _students.clear();
      for (final st in json['students'] as List) {
        if (st is Map) {
          _students.add(Map<String, String>.from(st.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))));
        }
      }
    }

    if (json['attendanceSessions'] is List) {
      _attendanceSessions.clear();
      for (final s in json['attendanceSessions'] as List) {
        if (s is Map) {
          final present = List<String>.from(s['presentRolls'] as Iterable? ?? []);
          final absent = List<String>.from(s['absentRolls'] as Iterable? ?? []);
          final tsStr = s['timestamp']?.toString();
          final ts = tsStr != null ? DateTime.tryParse(tsStr) ?? DateTime.now() : DateTime.now();

          _attendanceSessions.add({
            ...Map<String, dynamic>.from(s),
            'id': s['id']?.toString() ?? '',
            'courseCode': s['courseCode']?.toString() ?? '',
            'date': s['date']?.toString() ?? '',
            'lectureNumber': int.tryParse(s['lectureNumber']?.toString() ?? '1') ?? 1,
            'markedBy': s['markedBy']?.toString() ?? '',
            'markedByName': s['markedByName']?.toString() ?? '',
            'presentRolls': present,
            'absentRolls': absent,
            'totalStudents': int.tryParse(s['totalStudents']?.toString() ?? '${present.length + absent.length}') ?? (present.length + absent.length),
            'timestamp': ts,
          });
        }
      }
    }
  }

  Future<void> loadFromStorage() async {
    if (cloud) return;
    if (_loadFuture != null) {
      await _loadFuture;
      return;
    }
    _loadFuture = _performLoadFromStorage();
    await _loadFuture;
  }

  Future<void> _performLoadFromStorage() async {
    _isLoadingFromStorage = true;
    try {
      final savedData = await LocalStorageService.loadState();
      if (savedData != null && (savedData['courses'] is List && (savedData['courses'] as List).isNotEmpty)) {
        fromJson(savedData);
        super.notifyListeners();
      } else {
        // Persist initial state
        await LocalStorageService.saveState(toJson());
      }
    } catch (e) {
      debugPrint('Error loading saved attendance state: $e');
    } finally {
      _isLoadingFromStorage = false;
      _loadFuture = null;
    }
  }

  Future<void> saveToStorage() async {
    if (cloud) { _persist(); return; }
    await LocalStorageService.saveState(toJson());
  }

  Future<void> restoreDefaults() async {
    if (cloud) { throw StateError('Cloud records cannot be replaced with local demo defaults.'); }
    await LocalStorageService.clearStorage();
    _isSeeding = true;
    seedDefaultData();
    _isSeeding = false;
    await LocalStorageService.saveState(toJson());
    super.notifyListeners();
  }

  String exportJsonString() {
    return const JsonEncoder.withIndent('  ').convert(toJson());
  }

  Future<bool> importJsonString(String jsonContent) async {
    try {
      final decoded = jsonDecode(jsonContent);
      if (decoded is Map<String, dynamic>) {
        fromJson(decoded);
        _persist();
        super.notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // ── Reset everything (wipes out all data completely & deletes disk storage) ──
  Future<void> resetEverything() async {
    if (cloud) { throw StateError('Local reset is unavailable for the cloud workspace.'); }
    _courses.clear();
    _professors.clear();
    _crs.clear();
    _mappings.clear();
    _students.clear();
    _attendanceSessions.clear();
    await LocalStorageService.clearStorage();
    notifyListeners();
  }

  void resetSemester() {
    if (cloud) { throw StateError('Archive cloud courses individually to preserve history.'); }
    _courses.clear();
    _professors.clear();
    _crs.clear();
    _mappings.clear();
    _students.clear();
    _attendanceSessions.clear();
    LocalStorageService.clearStorage();
    notifyListeners();
  }

  /// Syncs in-memory courses and assignments with the AWS RDS PostgreSQL database via FastAPI
  Future<bool> syncWithBackend() async {
    try {
      final isOnline = await ApiService.instance.checkConnection();
      if (!isOnline) return false;
      final serverCourses = await CourseApiService.instance.fetchCourses();
      if (serverCourses.isNotEmpty) {
        for (final c in serverCourses) {
          final code = c['code'] ?? '';
          if (code.isNotEmpty) {
            final idx = _courses.indexWhere((x) => x['code'] == code);
            if (idx != -1) {
              _courses[idx] = c;
            } else {
              _courses.add(c);
            }
            final profName = c['professor_name'];
            if (profName != null && profName.isNotEmpty) {
              _mappings[code] = profName;
            }
          }
        }
        notifyListeners();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 8. RICH SEED DATA FOR ALL 5 NIT GOA BRANCHES
  // (CSE, ECE, EEE, ME, CE)
  // ═══════════════════════════════════════════════════════════
  void seedDefaultData() {
    _courses.clear();
    _professors.clear();
    _crs.clear();
    _mappings.clear();
    _students.clear();
    _attendanceSessions.clear();

    // ── 1. ECE COURSES (Semester-wise) ──
    // BTech IV Semester
    _courses.addAll([
      {'code': 'EC250', 'name': 'Numerical Methods for ECE', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EC251', 'name': 'Analog Electronics', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EC252', 'name': 'Principle of Communication Systems', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EC253', 'name': 'Sensor Technologies', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EC254', 'name': 'Semiconductor Devices', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'IE250', 'name': 'Innovation & Entrepreneurship', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EC255', 'name': 'Analog Electronics Laboratory', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Practical'},
      {'code': 'EC256', 'name': 'Communication Systems Laboratory', 'branch': 'ECE', 'semester': 'IV Sem', 'type': 'Practical'},
    ]);

    // BTech VI Semester (Official NIT Goa Timetable)
    _courses.addAll([
      {'code': 'HS350', 'name': 'Industrial Economics', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'ES300', 'name': 'Environmental Studies', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'MLC'},
      {'code': 'EC350', 'name': 'Digital Communication', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EC351', 'name': 'Principles of Antenna and Measurements', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EC352', 'name': 'VLSI Circuit Design', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EC520', 'name': 'Digital System Design Using FPGA (Elective)', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CS901', 'name': 'Object Oriented Programming (Open Elective)', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'OE'},
      {'code': 'EC350M', 'name': 'Fundamentals of Communication System (Minor)', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EC353', 'name': 'Digital Communication Laboratory', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Practical'},
      {'code': 'EC354', 'name': 'High Frequency Laboratory', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Practical'},
      {'code': 'EC355', 'name': 'VLSI Circuit Design Laboratory', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Practical'},
      {'code': 'EC356', 'name': 'Seminar', 'branch': 'ECE', 'semester': 'VI Sem', 'type': 'Seminar'},
    ]);

    // BTech VIII Semester
    _courses.addAll([
      {'code': 'HU401', 'name': 'Professional Communication-II and Language Lab', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'EC405', 'name': 'Digital System Design', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'EC424', 'name': 'Low-Power VLSI Circuit Design', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'EC404', 'name': 'Electronic Instrumentation', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'CS522', 'name': 'Artificial Intelligence', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'EC499', 'name': 'Major Project', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Project'},
      {'code': 'EC450M', 'name': 'Practical Applications of Microcontrollers (Minor)', 'branch': 'ECE', 'semester': 'VIII Sem', 'type': 'Theory'},
    ]);

    // M.Tech II Semester (ECE)
    _courses.addAll([
      {'code': 'EC650', 'name': 'VLSI Testing and Testability', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
      {'code': 'EC651', 'name': 'VLSI Technology', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
      {'code': 'EC802', 'name': 'Digital Design using FPGA', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
      {'code': 'EC810', 'name': 'Low Power VLSI Design', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
      {'code': 'EC804', 'name': 'Mixed Signal Design', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
      {'code': 'EC652', 'name': 'System Design Laboratory', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Practical'},
      {'code': 'EC653', 'name': 'VIVA-VOCE', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Practical'},
      {'code': 'HU650', 'name': 'Communication Skills and Technical Writing', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Theory'},
    ]);

    // M.Tech IV Semester
    _courses.add({'code': 'EC750', 'name': 'Major Project - II', 'branch': 'ECE', 'semester': 'M.Tech', 'type': 'Project'});

    // Open Elective
    _courses.add({'code': 'EC903', 'name': 'Introduction to Signal Processing', 'branch': 'ECE', 'semester': 'Open Elective', 'type': 'Open Elective'});

    // ── 2. CSE COURSES (Semester-wise) ──
    _courses.addAll([
      {'code': 'CS250', 'name': 'Data Structures & Algorithms', 'branch': 'CSE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CS251', 'name': 'Computer Organization & Architecture', 'branch': 'CSE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CS252', 'name': 'Database Management Systems', 'branch': 'CSE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CS253', 'name': 'Theory of Computation', 'branch': 'CSE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CS254', 'name': 'DBMS Laboratory', 'branch': 'CSE', 'semester': 'IV Sem', 'type': 'Practical'},
      {'code': 'CS350', 'name': 'Compiler Design', 'branch': 'CSE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CS351', 'name': 'Computer Networks', 'branch': 'CSE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CS352', 'name': 'Software Engineering', 'branch': 'CSE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CS522', 'name': 'Artificial Intelligence & Machine Learning', 'branch': 'CSE', 'semester': 'VIII Sem', 'type': 'Theory'},
      {'code': 'CS901', 'name': 'Object Oriented Programming (OE)', 'branch': 'CSE', 'semester': 'VI Sem', 'type': 'Open Elective'},
    ]);

    // ── 3. EEE COURSES ──
    _courses.addAll([
      {'code': 'EE250', 'name': 'Electrical Machines-I', 'branch': 'EEE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EE251', 'name': 'Power Electronics', 'branch': 'EEE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EE252', 'name': 'Control Systems Engineering', 'branch': 'EEE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'EE253', 'name': 'Power Electronics Lab', 'branch': 'EEE', 'semester': 'IV Sem', 'type': 'Practical'},
      {'code': 'EE350', 'name': 'Power System Analysis', 'branch': 'EEE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EE351', 'name': 'Microcontrollers & Applications', 'branch': 'EEE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'EE401', 'name': 'Renewable Energy Systems', 'branch': 'EEE', 'semester': 'VIII Sem', 'type': 'Theory'},
    ]);

    // ── 4. MCE COURSES (Mechanical) ──
    _courses.addAll([
      {'code': 'ME250', 'name': 'Fluid Mechanics & Machinery', 'branch': 'MCE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'ME251', 'name': 'Kinematics of Machinery', 'branch': 'MCE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'ME252', 'name': 'Manufacturing Technology', 'branch': 'MCE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'ME253', 'name': 'Fluid Mechanics Lab', 'branch': 'MCE', 'semester': 'IV Sem', 'type': 'Practical'},
      {'code': 'ME350', 'name': 'Heat & Mass Transfer', 'branch': 'MCE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'ME351', 'name': 'Design of Machine Elements', 'branch': 'MCE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'ME401', 'name': 'Automobile Engineering', 'branch': 'MCE', 'semester': 'VIII Sem', 'type': 'Theory'},
    ]);

    // ── 5. CVE COURSES (Civil) ──
    _courses.addAll([
      {'code': 'CE250', 'name': 'Structural Analysis-I', 'branch': 'CVE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CE251', 'name': 'Geotechnical Engineering', 'branch': 'CVE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CE252', 'name': 'Surveying & Geomatics', 'branch': 'CVE', 'semester': 'IV Sem', 'type': 'Theory'},
      {'code': 'CE253', 'name': 'Geotechnical Engineering Lab', 'branch': 'CVE', 'semester': 'IV Sem', 'type': 'Practical'},
      {'code': 'CE350', 'name': 'Design of Concrete Structures', 'branch': 'CVE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CE351', 'name': 'Transportation Engineering', 'branch': 'CVE', 'semester': 'VI Sem', 'type': 'Theory'},
      {'code': 'CE401', 'name': 'Environmental Engineering', 'branch': 'CVE', 'semester': 'VIII Sem', 'type': 'Theory'},
    ]);

    // ── SEED PROFESSORS ACROSS ALL BRANCHES ──
    _professors.addAll([
      // ECE Faculty
      {'email': 'najiya.vk@nitgoa.ac.in', 'name': 'Dr. Najiya V K', 'department': 'ECE'},
      {'email': 'lokesh.kumar@nitgoa.ac.in', 'name': 'Dr. Lokesh Kumar B', 'department': 'ECE'},
      {'email': 'pragati.patel@nitgoa.ac.in', 'name': 'Dr. Pragati Patel', 'department': 'ECE'},
      {'email': 'e.mallikarjun@nitgoa.ac.in', 'name': 'Dr. E. Mallikarjun', 'department': 'ECE'},
      {'email': 'lalat.indu@nitgoa.ac.in', 'name': 'Dr. Lalat Indu Giri', 'department': 'ECE'},
      {'email': 'trilochan.panigrahi@nitgoa.ac.in', 'name': 'Dr. Trilochan Panigrahi', 'department': 'ECE'},
      {'email': 'anirban.chatterjee@nitgoa.ac.in', 'name': 'Dr. Anirban Chatterjee', 'department': 'ECE'},
      {'email': 'nithin.kumar@nitgoa.ac.in', 'name': 'Dr. Nithin Kumar Y.B.', 'department': 'ECE'},
      {'email': 't.veerakumar@nitgoa.ac.in', 'name': 'Dr. T. Veerakumar', 'department': 'ECE'},
      {'email': 'vasantha.mh@nitgoa.ac.in', 'name': 'Dr. Vasantha M.H', 'department': 'ECE'},
      {'email': 'spatidar@nitgoa.ac.in', 'name': 'Dr. Shivnarayan Patidar', 'department': 'ECE'},
      {'email': 'ishaan.bhate@nitgoa.ac.in', 'name': 'Ishaan Bhate', 'department': 'ECE'},
      {'email': 'prashanth.gr@nitgoa.ac.in', 'name': 'Dr. Prashanth G.R', 'department': 'ECE'},

      // CSE Faculty
      {'email': 'pravati.swain@nitgoa.ac.in', 'name': 'Dr. Pravati Swain', 'department': 'CSE'},
      {'email': 'damodar.reddy@nitgoa.ac.in', 'name': 'Dr. Damodar Reddy', 'department': 'CSE'},
      {'email': 'keshavamurthy@nitgoa.ac.in', 'name': 'Dr. Keshavamurthy B N', 'department': 'CSE'},
      {'email': 'venkat.subba@nitgoa.ac.in', 'name': 'Dr. Venkat Subba Reddy', 'department': 'CSE'},
      {'email': 'dr.chirag.n.modi@nitgoa.ac.in', 'name': 'Dr. Chirag N Modi', 'department': 'CSE'},
      {'email': 'dr.veena.thenkanidiyoor@nitgoa.ac.in', 'name': 'Dr. Veena Thenkanidiyoor', 'department': 'CSE'},
      {'email': 'dr.meenakshi.panda@nitgoa.ac.in', 'name': 'Dr. Meenakshi Panda', 'department': 'CSE'},
      {'email': 'dr.venkatnareshbabu.kuppili@nitgoa.ac.in', 'name': 'Dr. Venkatnareshbabu Kuppili', 'department': 'CSE'},
      {'email': 'mrs.sreedivya@nitgoa.ac.in', 'name': 'Mrs Sreedivya', 'department': 'CSE'},
      {'email': 'contract.faculty.2@nitgoa.ac.in', 'name': 'Contract Faculty 2', 'department': 'CSE'},
      {'email': 'contract.faculty.4@nitgoa.ac.in', 'name': 'Contract Faculty 4', 'department': 'CSE'},

      // EEE Faculty
      {'email': 'suresh.mikkili@nitgoa.ac.in', 'name': 'Dr. Suresh Mikkili', 'department': 'EEE'},
      {'email': 'soumitra.das@nitgoa.ac.in', 'name': 'Dr. Soumitra Das', 'department': 'EEE'},
      {'email': 'amol.rahulkar@nitgoa.ac.in', 'name': 'Dr. Amol D. Rahulkar', 'department': 'EEE'},
      {'email': 'sandeep.chawrasia@nitgoa.ac.in', 'name': 'Dr. Sandeep Chawrasia', 'department': 'EEE'},
      {'email': 'amritansh.sagar@nitgoa.ac.in', 'name': 'Dr. Amritansh Sagar', 'department': 'EEE'},
      {'email': 'shiva.reddy@nitgoa.ac.in', 'name': 'Dr. Shiva Kumar Reddy', 'department': 'EEE'},
      {'email': 'mahiteja.talluri@nitgoa.ac.in', 'name': 'Dr. Mahi Teja Talluri', 'department': 'EEE'},
      {'email': 'anudevi.samuel@nitgoa.ac.in', 'name': 'Dr. Anudevi Samuel', 'department': 'EEE'},
      {'email': 'shefali.painuli@nitgoa.ac.in', 'name': 'Ms. Shefali Painuli', 'department': 'EEE'},
      {'email': 'ankeshwarapu.sunil@nitgoa.ac.in', 'name': 'Dr. Ankeshwarapu Sunil', 'department': 'EEE'},
      {'email': 'vyjayanthi@nitgoa.ac.in', 'name': 'Dr. C. Vyjayanthi', 'department': 'EEE'},
      {'email': 'sreeraj@nitgoa.ac.in', 'name': 'Dr. Sreeraj E.S.', 'department': 'EEE'},
      {'email': 'amresh.kumar@nitgoa.ac.in', 'name': 'Dr. Amresh Kumar', 'department': 'EEE'},
      {'email': 'mini@nitgoa.ac.in', 'name': 'Dr. Mini S.', 'department': 'EEE'},

      // MCE Faculty
      {'email': 'shiba.sundar@nitgoa.ac.in', 'name': 'Dr. Shiba Sundar Mahapatra', 'department': 'MCE'},
      {'email': 'ravi.raghav@nitgoa.ac.in', 'name': 'Dr. Ravi Raghav', 'department': 'MCE'},
      {'email': 'prashant.kumar@nitgoa.ac.in', 'name': 'Dr. Prashant Kumar', 'department': 'MCE'},

      // CVE Faculty
      {'email': 'sarath.babu@nitgoa.ac.in', 'name': 'Dr. Sarath Babu', 'department': 'CVE'},
      {'email': 'rajesh.prabhu@nitgoa.ac.in', 'name': 'Dr. Rajesh Prabhu Gaonkar', 'department': 'CVE'},

      // Humanities & Applied Sciences
      {'email': 'sunil.kumar@nitgoa.ac.in', 'name': 'Dr. Sunil Kumar A', 'department': 'Humanities'},
      {'email': 'velavan.k@nitgoa.ac.in', 'name': 'Dr. Velavan K', 'department': 'Humanities'},
      {'email': 'sarani.ghosal@nitgoa.ac.in', 'name': 'Dr. Sarani Ghosal Mondal', 'department': 'Humanities'},
      {'email': 'rinu.koshy@nitgoa.ac.in', 'name': 'Dr. Rinu Koshy', 'department': 'Humanities'},
    ]);

    // ── SEED CLASS REPRESENTATIVES FOR ALL BRANCHES & SEMESTERS ──
    _crs.addAll([
      {'email': 'cr.ece3@nitgoa.ac.in', 'name': 'Rahul Patil (ECE CR)', 'branch': 'ECE', 'semester': 'VI Sem'},
      {'email': 'cr.ece6@nitgoa.ac.in', 'name': 'Rahul Patil (ECE CR)', 'branch': 'ECE', 'semester': 'VI Sem'},
      {'email': 'cr.ece4@nitgoa.ac.in', 'name': 'Rahul Patil (ECE CR)', 'branch': 'ECE', 'semester': 'IV Sem'},
      {'email': 'cr.cse4@nitgoa.ac.in', 'name': 'Aarav Sharma (CSE CR)', 'branch': 'CSE', 'semester': 'IV Sem'},
      {'email': 'cr.eee4@nitgoa.ac.in', 'name': 'Aditya Verma (EEE CR)', 'branch': 'EEE', 'semester': 'IV Sem'},
      {'email': 'cr.mce4@nitgoa.ac.in', 'name': 'Rohan Kulkarni (MCE CR)', 'branch': 'MCE', 'semester': 'IV Sem'},
      {'email': 'cr.cve4@nitgoa.ac.in', 'name': 'Siddharth Pai (CVE CR)', 'branch': 'CVE', 'semester': 'IV Sem'},
    ]);

    // ── SEED COURSE ↔ PROFESSOR MAPPINGS ──
    // ECE IV Sem Mappings
    _mappings['EC250'] = 'Dr. Najiya V K';
    _mappings['EC251'] = 'Dr. Lokesh Kumar B';
    _mappings['EC252'] = 'Dr. Pragati Patel';
    _mappings['EC253'] = 'Dr. E. Mallikarjun';
    _mappings['EC254'] = 'Dr. Lalat Indu Giri';
    _mappings['IE250'] = 'Dr. Sunil Kumar A';
    _mappings['EC255'] = 'Dr. Lokesh Kumar B';
    _mappings['EC256'] = 'Dr. Pragati Patel';

    // ECE VI Sem Mappings
    _mappings['HS350'] = 'Dr. Sunil Kumar A';
    _mappings['ES300'] = 'Dr. Velavan K';
    _mappings['EC350'] = 'Dr. Trilochan Panigrahi';
    _mappings['EC351'] = 'Dr. Anirban Chatterjee';
    _mappings['EC352'] = 'Dr. Nithin Kumar Y.B.';
    _mappings['EC520'] = 'Dr. T. Veerakumar';
    _mappings['CS901'] = 'Dr. Damodar Reddy';
    _mappings['EC350M'] = 'Dr. Anirban Chatterjee';
    _mappings['EC353'] = 'Dr. Trilochan Panigrahi';
    _mappings['EC354'] = 'Dr. Shivnarayan Patidar';
    _mappings['EC355'] = 'Dr. Nithin Kumar Y.B.';
    _mappings['EC356'] = 'Dr. Lalat Indu Giri';

    // ECE VIII Sem Mappings
    _mappings['HU401'] = 'Dr. Sarani Ghosal Mondal';
    _mappings['EC405'] = 'Dr. Vasantha M.H';
    _mappings['EC424'] = 'Ishaan Bhate';
    _mappings['EC404'] = 'Dr. E. Mallikarjun';
    _mappings['CS522'] = 'Dr. Trilochan Panigrahi';
    _mappings['EC499'] = 'Dr. Trilochan Panigrahi';
    _mappings['EC450M'] = 'Dr. Prashanth G.R';

    // ECE M.Tech Mappings
    _mappings['EC650'] = 'Dr. Lokesh Kumar B';
    _mappings['EC651'] = 'Dr. Lalat Indu Giri';
    _mappings['EC802'] = 'Dr. T. Veerakumar';
    _mappings['EC810'] = 'Dr. Vasantha M.H';
    _mappings['EC804'] = 'Dr. Nithin Kumar Y.B.';
    _mappings['EC652'] = 'Dr. Vasantha M.H';
    _mappings['EC653'] = 'Dr. E. Mallikarjun';
    _mappings['HU650'] = 'Dr. Rinu Koshy';
    _mappings['EC750'] = 'Dr. Lalat Indu Giri';
    _mappings['EC903'] = 'Dr. T. Veerakumar';

    // CSE Mappings
    _mappings['CS250'] = 'Contract Faculty 4';
    _mappings['CS251'] = 'Contract Faculty 2';
    _mappings['CS252'] = 'Dr. Veena Thenkanidiyoor';
    _mappings['CS253'] = 'Mrs Sreedivya';
    _mappings['CS254'] = 'Dr. Prashanth G.R';
    _mappings['CS350'] = 'Dr. Damodar Reddy';
    _mappings['CS351'] = 'Dr. Keshavamurthy B N';
    _mappings['CS352'] = 'Dr. Meenakshi Panda';
    _mappings['CS522'] = 'Dr. Chirag N Modi';

    // EEE Mappings
    _mappings['EE250'] = 'Dr. Sreeraj E.S.';
    _mappings['EE251'] = 'Dr. Amresh Kumar';
    _mappings['EE252'] = 'Dr. C. Vyjayanthi';
    _mappings['EE253'] = 'Dr. Amresh Kumar';
    _mappings['EE350'] = 'Dr. C. Vyjayanthi';
    _mappings['EE351'] = 'Dr. Sreeraj E.S.';
    _mappings['EE401'] = 'Dr. Suresh Mikkili';

    // ME / MCE Mappings
    _mappings['ME250'] = 'Dr. Shiba Sundar Mahapatra';
    _mappings['ME251'] = 'Dr. Ravi Raghav';
    _mappings['ME252'] = 'Dr. Prashant Kumar';
    _mappings['ME253'] = 'Dr. Shiba Sundar Mahapatra';
    _mappings['ME350'] = 'Dr. Ravi Raghav';
    _mappings['ME351'] = 'Dr. Prashant Kumar';
    _mappings['ME401'] = 'Dr. Shiba Sundar Mahapatra';

    // CE / CVE Mappings
    _mappings['CE250'] = 'Dr. Sarath Babu';
    _mappings['CE251'] = 'Dr. Rajesh Prabhu Gaonkar';
    _mappings['CE252'] = 'Dr. Sarath Babu';
    _mappings['CE253'] = 'Dr. Rajesh Prabhu Gaonkar';
    _mappings['CE350'] = 'Dr. Sarath Babu';
    _mappings['CE351'] = 'Dr. Rajesh Prabhu Gaonkar';
    _mappings['CE401'] = 'Dr. Sarath Babu';

    // ── SEED REALISTIC STUDENTS FOR BOTH VI SEM AND IV SEM ──
    _students.addAll([
      {'roll': '22ECE001', 'name': 'Rahul Patil', 'branch': 'ECE', 'semester': 'VI Sem', 'email': 'rahul.patil@nitgoa.ac.in'},
      {'roll': '22ECE045', 'name': 'Arjun Desai', 'branch': 'ECE', 'semester': 'VI Sem', 'email': 'arjun.desai@nitgoa.ac.in'},
      {'roll': '22ECE032', 'name': 'Sneha Iyer', 'branch': 'ECE', 'semester': 'VI Sem', 'email': 'sneha.iyer@nitgoa.ac.in'},
      {'roll': '22ECE018', 'name': 'Karan Mehta', 'branch': 'ECE', 'semester': 'VI Sem', 'email': 'karan.mehta@nitgoa.ac.in'},
      {'roll': '22ECE050', 'name': 'Neha Kulkarni', 'branch': 'ECE', 'semester': 'VI Sem', 'email': 'neha.kulkarni@nitgoa.ac.in'},
      {'roll': '22CSE010', 'name': 'Aarav Sharma', 'branch': 'CSE', 'semester': 'VI Sem', 'email': 'aarav.sharma@nitgoa.ac.in'},
      {'roll': '22EEE005', 'name': 'Aditya Verma', 'branch': 'EEE', 'semester': 'VI Sem', 'email': 'aditya.verma@nitgoa.ac.in'},
      {'roll': '22MCE007', 'name': 'Rohan Kulkarni', 'branch': 'MCE', 'semester': 'VI Sem', 'email': 'rohan.kulkarni@nitgoa.ac.in'},
      {'roll': '22CVE003', 'name': 'Siddharth Pai', 'branch': 'CVE', 'semester': 'VI Sem', 'email': 'siddharth.pai@nitgoa.ac.in'},
    ]);

    final branchCodes = ['ECE', 'CSE', 'EEE', 'MCE', 'CVE'];
    final sampleStudentNames = [
      ['Aarav Naik', 'Ananya Shenoy', 'Kavya Kamath', 'Rohan Dessai', 'Tanvi Prabhu', 'Varun Rao', 'Aditi Sawant', 'Sahil Borkar'],
      ['Dhruv Bhat', 'Isha Kulkarni', 'Meera Hegde', 'Nikhil Pai', 'Pooja Nayak', 'Sanket Joshi', 'Sneha Varde', 'Tejas Chari'],
      ['Abhishek Vernekar', 'Diya Gawas', 'Gaurav Faldesai', 'Neha Salgaonkar', 'Pranav Redkar', 'Rhea Coutinho', 'Siddhesh Shirodkar'],
      ['Akash Shet', 'Chinmayee Rane', 'Harsh Gaonkar', 'Manish Parsekar', 'Priyanka Mandrekar', 'Rushikesh Lotlikar', 'Tanmay Prabhu'],
      ['Alok Bandodkar', 'Deepa Sinari', 'Kunal Velip', 'Mrunal Dhargalkar', 'Omkar Parab', 'Sanika Gaude', 'Vivek Mascarenhas'],
    ];

    for (int b = 0; b < branchCodes.length; b++) {
      final br = branchCodes[b];
      final names = sampleStudentNames[b];
      for (int i = 0; i < names.length; i++) {
        final rollNo = '24$br${(i + 1).toString().padLeft(3, '0')}';
        final emailSlug = names[i].toLowerCase().replaceAll(' ', '.');
        _students.add({
          'roll': rollNo,
          'name': names[i],
          'branch': br,
          'semester': 'IV Sem',
          'email': '$emailSlug@nitgoa.ac.in',
        });
      }
    }

    // ── SEED INITIAL ATTENDANCE SESSIONS (VI Sem & IV Sem across branches) ──
    void seedCourseSessions({
      required String courseCode,
      required String markedBy,
      required String markedByName,
      required List<String> roster,
      required int totalLectures,
      required Map<String, int> presentCounts,
    }) {
      for (int lec = 1; lec <= totalLectures; lec++) {
        final presents = <String>[];
        final absents = <String>[];
        for (int sIdx = 0; sIdx < roster.length; sIdx++) {
          final roll = roster[sIdx];
          final targetPresent = presentCounts[roll] ?? ((totalLectures * (7 + (sIdx % 3))) ~/ 10);
          if (lec <= targetPresent) {
            presents.add(roll);
          } else {
            absents.add(roll);
          }
        }
        final dayOffset = totalLectures - lec + 1;
        final sessionDate = DateTime.now().subtract(Duration(days: dayOffset));
        final dateStr =
            '${sessionDate.year}-${sessionDate.month.toString().padLeft(2, '0')}-${sessionDate.day.toString().padLeft(2, '0')}';
        _attendanceSessions.add({
          'id': 'att_${courseCode}_${dateStr}_$lec',
          'courseCode': courseCode,
          'date': dateStr,
          'lectureNumber': lec,
          'markedBy': markedBy,
          'markedByName': markedByName,
          'presentRolls': presents,
          'absentRolls': absents,
          'totalStudents': roster.length,
          'timestamp': sessionDate,
        });
      }
    }

    const ece6Roster = ['22ECE001', '22ECE045', '22ECE032', '22ECE018', '22ECE050'];
    final ece6Specs = <List<dynamic>>[
      ['HS350', 'sunil.kumar@nitgoa.ac.in', 'Dr. Sunil Kumar A', 10, {'22ECE001': 9, '22ECE045': 8, '22ECE032': 10, '22ECE018': 7, '22ECE050': 8}],
      ['ES300', 'velavan.k@nitgoa.ac.in', 'Dr. Velavan K', 8, {'22ECE001': 6, '22ECE045': 7, '22ECE032': 7, '22ECE018': 5, '22ECE050': 6}],
      ['EC350', 'trilochan.panigrahi@nitgoa.ac.in', 'Dr. Trilochan Panigrahi', 10, {'22ECE001': 8, '22ECE045': 9, '22ECE032': 7, '22ECE018': 6, '22ECE050': 9}],
      ['EC351', 'anirban.chatterjee@nitgoa.ac.in', 'Dr. Anirban Chatterjee', 10, {'22ECE001': 6, '22ECE045': 8, '22ECE032': 9, '22ECE018': 8, '22ECE050': 7}],
      ['EC352', 'nithin.kumar@nitgoa.ac.in', 'Dr. Nithin Kumar Y.B.', 9, {'22ECE001': 8, '22ECE045': 7, '22ECE032': 8, '22ECE018': 6, '22ECE050': 8}],
      ['EC520', 't.veerakumar@nitgoa.ac.in', 'Dr. T. Veerakumar', 8, {'22ECE001': 5, '22ECE045': 6, '22ECE032': 7, '22ECE018': 7, '22ECE050': 5}],
      ['CS901', 'damodar.reddy@nitgoa.ac.in', 'Dr. Damodar Reddy', 6, {'22ECE001': 5, '22ECE045': 4, '22ECE032': 6, '22ECE018': 5, '22ECE050': 4}],
      ['EC350M', 'anirban.chatterjee@nitgoa.ac.in', 'Dr. Anirban Chatterjee', 5, {'22ECE001': 4, '22ECE045': 5, '22ECE032': 3, '22ECE018': 4, '22ECE050': 4}],
      ['EC353', 'trilochan.panigrahi@nitgoa.ac.in', 'Dr. Trilochan Panigrahi', 4, {'22ECE001': 4, '22ECE045': 3, '22ECE032': 4, '22ECE018': 2, '22ECE050': 3}],
      ['EC354', 'spatidar@nitgoa.ac.in', 'Dr. Shivnarayan Patidar', 4, {'22ECE001': 3, '22ECE045': 4, '22ECE032': 3, '22ECE018': 3, '22ECE050': 4}],
      ['EC355', 'nithin.kumar@nitgoa.ac.in', 'Dr. Nithin Kumar Y.B.', 4, {'22ECE001': 2, '22ECE045': 3, '22ECE032': 4, '22ECE018': 3, '22ECE050': 2}],
    ];
    for (final spec in ece6Specs) {
      seedCourseSessions(
        courseCode: spec[0] as String,
        markedBy: spec[1] as String,
        markedByName: spec[2] as String,
        roster: ece6Roster,
        totalLectures: spec[3] as int,
        presentCounts: spec[4] as Map<String, int>,
      );
    }

    // Seed sample sessions for CSE, EEE, MCE, CVE VI Sem & ECE IV Sem
    seedCourseSessions(
      courseCode: 'CS350',
      markedBy: 'damodar.reddy@nitgoa.ac.in',
      markedByName: 'Dr. Damodar Reddy',
      roster: const ['22CSE010'],
      totalLectures: 10,
      presentCounts: const {'22CSE010': 9},
    );
    seedCourseSessions(
      courseCode: 'CS351',
      markedBy: 'keshavamurthy@nitgoa.ac.in',
      markedByName: 'Dr. Keshavamurthy B N',
      roster: const ['22CSE010'],
      totalLectures: 8,
      presentCounts: const {'22CSE010': 6},
    );
    seedCourseSessions(
      courseCode: 'CS352',
      markedBy: 'dr.meenakshi.panda@nitgoa.ac.in',
      markedByName: 'Dr. Meenakshi Panda',
      roster: const ['22CSE010'],
      totalLectures: 6,
      presentCounts: const {'22CSE010': 4},
    );
    seedCourseSessions(
      courseCode: 'EE350',
      markedBy: 'vyjayanthi@nitgoa.ac.in',
      markedByName: 'Dr. C. Vyjayanthi',
      roster: const ['22EEE005'],
      totalLectures: 10,
      presentCounts: const {'22EEE005': 8},
    );
    seedCourseSessions(
      courseCode: 'EE351',
      markedBy: 'sreeraj@nitgoa.ac.in',
      markedByName: 'Dr. Sreeraj E.S.',
      roster: const ['22EEE005'],
      totalLectures: 8,
      presentCounts: const {'22EEE005': 5},
    );
    seedCourseSessions(
      courseCode: 'ME350',
      markedBy: 'ravi.raghav@nitgoa.ac.in',
      markedByName: 'Dr. Ravi Raghav',
      roster: const ['22MCE007'],
      totalLectures: 10,
      presentCounts: const {'22MCE007': 9},
    );
    seedCourseSessions(
      courseCode: 'ME351',
      markedBy: 'prashant.kumar@nitgoa.ac.in',
      markedByName: 'Dr. Prashant Kumar',
      roster: const ['22MCE007'],
      totalLectures: 8,
      presentCounts: const {'22MCE007': 6},
    );
    seedCourseSessions(
      courseCode: 'CE350',
      markedBy: 'sarath.babu@nitgoa.ac.in',
      markedByName: 'Dr. Sarath Babu',
      roster: const ['22CVE003'],
      totalLectures: 9,
      presentCounts: const {'22CVE003': 8},
    );
    seedCourseSessions(
      courseCode: 'CE351',
      markedBy: 'rajesh.prabhu@nitgoa.ac.in',
      markedByName: 'Dr. Rajesh Prabhu Gaonkar',
      roster: const ['22CVE003'],
      totalLectures: 7,
      presentCounts: const {'22CVE003': 5},
    );
    seedCourseSessions(
      courseCode: 'EC250',
      markedBy: 'najiya.vk@nitgoa.ac.in',
      markedByName: 'Dr. Najiya V K',
      roster: const ['24ECE001', '24ECE002', '24ECE003', '24ECE004', '24ECE005', '24ECE006', '24ECE007', '24ECE008'],
      totalLectures: 10,
      presentCounts: const {
        '24ECE001': 9,
        '24ECE002': 8,
        '24ECE003': 7,
        '24ECE004': 6,
        '24ECE005': 9,
        '24ECE006': 8,
        '24ECE007': 10,
        '24ECE008': 5,
      },
    );

    notifyListeners();
  }
}
