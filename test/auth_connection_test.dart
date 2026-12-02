import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:attendance_system/services/api_service.dart';
import 'package:attendance_system/services/auth_api_service.dart';
import 'package:attendance_system/config/data_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    DataMode.localOverride = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    ApiService.testMode = true;
  });
  tearDown(() {
    DataMode.localOverride = null;
    ApiService.testMode = false;
    debugDefaultTargetPlatformOverride = null;
  });

  test('Disconnected local server stops before native Google sign-in',
      () async {
    ApiService.setBaseUrl('http://127.0.0.1:8001');
    await expectLater(
      AuthApiService.instance.signInWithGoogle(),
      throwsA(predicate((error) =>
          error.toString().contains('Keep your phone connected') &&
          !error.toString().contains('SocketException'))),
    );
  });

  test('Hosted server connection errors do not suggest USB', () async {
    ApiService.setBaseUrl('https://attendance.example.test');
    await expectLater(
      AuthApiService.instance.signInWithGoogle(),
      throwsA(predicate((error) =>
          error.toString().contains('Cannot reach the sign-in server') &&
          !error.toString().contains('USB'))),
    );
  });
}
