import 'dart:async';
import 'package:flutter/foundation.dart';
import '../services/api_service.dart';
import 'moderator_data_provider.dart';
import '../config/data_mode.dart';
import '../services/phone_attendance_store.dart';

/// Shares only delegation and submitted attendance through the local server.
/// The moderator's desktop catalog remains authoritative for class assignments.
class SharedAttendanceProvider extends ChangeNotifier {
  SharedAttendanceProvider(this.local);
  final ModeratorDataProvider local;
  late final _phone = PhoneAttendanceStore(local);
  String _identity = '';
  int _generation = 0;
  bool _disposed = false, _refreshing = false;
  Completer<void>? _refreshDone;
  Timer? _timer;
  bool connected = false;
  String? error;
  String? portalRole;
  Map<String, dynamic>? overview;
  List<Map<String, dynamic>> grants = [], requests = [];
  List<Map<String, dynamic>> classStudents = [];
  Map<String, dynamic> personalViews = {};
  List<Map<String, String>> courses = [], crs = [];
  Map<String, List<Map<String, String>>> rosters = {};
  String get _endpoint => DataMode.cloud ? '/api/cloud-portals' : '/api/local-delegation';

  void connect(String identity) {
    if (_identity == identity) return;
    _identity = identity;
    if (DataMode.cloud) local.cloudReady = false;
    _generation++;
    _timer?.cancel();
    Future.microtask(() async {
      if (_disposed) return;
      await local.resetCloud(identity);
      if (_disposed || identity != _identity) return;
      grants = [];
      requests = [];
      courses = [];
      crs = [];
      rosters = {};
      classStudents = [];
      personalViews = {};
      overview = null;
      portalRole = null;
      connected = false;
      error = null;
      notifyListeners();
      if (_identity.isNotEmpty) {
        refresh();
        _timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
      }
    });
  }

  List<Map<String, String>> _strings(dynamic values) => [
        for (final value in values as List? ?? [])
          {
            for (final entry in (value as Map).entries)
              '${entry.key}': '${entry.value ?? ''}'
          }
      ];

  Future<void> refresh() async {
    if (_refreshing) return _refreshDone!.future;
    if (_identity.isEmpty || _disposed) return;
    _refreshing = true;
    final completion = _refreshDone = Completer<void>();
    final generation = _generation;
    try {
      final result = DataMode.phoneLocal
          ? _phone.snapshot(_identity)
          : await ApiService.instance.get(_endpoint) as Map;
      if (_disposed || generation != _generation) return;
      overview = result['overview'] is Map
          ? Map<String, dynamic>.from(result['overview'])
          : null;
      portalRole = result['portalRole'] as String?;
      courses = _strings(result['courses']);
      crs = _strings(result['crs']);
      classStudents = [
        for (final v in result['classStudents'] as List? ?? [])
          Map<String, dynamic>.from(v)
      ];
      personalViews =
          Map<String, dynamic>.from(result['personalViews'] as Map? ?? {});
      grants = [
        for (final v in result['grants'] as List) Map<String, dynamic>.from(v)
      ];
      requests = [
        for (final v in result['requests'] as List) Map<String, dynamic>.from(v)
      ];
      rosters = {
        for (final e in (result['rosters'] as Map).entries)
          '${e.key}': _strings(e.value)
      };
      if (DataMode.cloud) {
        local.applyCloudSnapshot(result);
      } else {
        local.applySharedAttendance(result['sessions'] as List);
      }
      connected = true;
      error = null;
    } catch (_) {
      if (!_disposed && generation == _generation) {
        connected = false;
        error = DataMode.phoneLocal
            ? 'Could not load attendance saved on this device. Please refresh.'
            : 'Cannot reach the attendance server. Check the connection and refresh.';
      }
    } finally {
      _refreshing = false;
      completion.complete();
      if (!_disposed && generation == _generation) notifyListeners();
    }
  }

  Map<String, dynamic>? grantFor(String code, String date) => grants
      .where((g) => (DataMode.cloud ? g['courseId'] : g['courseCode']) == code && g['date'] == date)
      .firstOrNull;

  bool canMark(String code, String date, String email) {
    final grant = grantFor(code, date);
    return connected &&
        grant?['active'] == true &&
        grant?['email'] == email.trim().toLowerCase() &&
        date == DateTime.now().toIso8601String().split('T').first;
  }

  Future<void> grant(
      String code, String date, String email, bool active) async {
    if (DataMode.phoneLocal) {
      await _phone.mutate(_identity, 'grant', code,
          {'date': date, 'cr_email': email, 'active': active});
      await refresh();
      return;
    }
    await ApiService.instance.put(
        '$_endpoint/${Uri.encodeComponent(code)}/grant',
        body: {'date': date, 'cr_email': email, 'active': active});
    await _refreshDone?.future;
    await refresh();
  }

  Future<void> request(String code, String date, String email) async {
    if (DataMode.phoneLocal) {
      await _phone.mutate(
          _identity, 'request', code, {'date': date, 'actor_email': email});
      await refresh();
      return;
    }
    await ApiService.instance.post(
        '$_endpoint/${Uri.encodeComponent(code)}/request',
        body: {'date': date, 'actor_email': email});
    await _refreshDone?.future;
    await refresh();
  }

  Future<void> submit(String code, String date, Map<String, String> entries,
      {required int version, String? crEmail}) async {
    if (DataMode.phoneLocal) {
      await _phone.mutate(_identity, 'attendance', code, {
        'date': date,
        'entries': entries,
        'version': version,
        if (crEmail != null) 'actor_email': crEmail
      });
      await refresh();
      return;
    }
    final result = await ApiService.instance.post(
        '$_endpoint/${Uri.encodeComponent(code)}/attendance',
        body: {
          'date': date,
          'entries': entries,
          'version': version,
          if (crEmail != null) 'actor_email': crEmail,
        });
    local.applySharedAttendance([result]);
    await _refreshDone?.future;
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  Future<void> correctEntry(
      Map<String, dynamic> session, String roll, String status) async {
    final code = (DataMode.cloud ? session['courseId'] : session['courseCode']) as String;
    final body = <String, dynamic>{
      'session_id': session['id'],
      'date': session['date'],
      'roll': roll,
      'status': status,
      'version': session['version'] as int? ?? 0
    };
    if (DataMode.phoneLocal) {
      await _phone.mutate(_identity, 'correction', code, body);
    } else {
      final result = await ApiService.instance.put(
          '$_endpoint/${Uri.encodeComponent(code)}/attendance/entry',
          body: body);
      local.applySharedAttendance([result]);
    }
    await _refreshDone?.future;
    await refresh();
  }
}
