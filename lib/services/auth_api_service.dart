import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../models/user_model.dart';
import 'api_service.dart';
import '../config/data_mode.dart';
import '../providers/moderator_data_provider.dart';
import 'local_identity_service.dart';

class AuthApiService {
  AuthApiService._();
  static final AuthApiService instance = AuthApiService._();

  static const String _webClientId =
      '592828977116-qnjuo9akgsg7lhb1jr5gf5msr49hmbo7.apps.googleusercontent.com';

  static const List<String> developerEmails = [
    'hackathon1379@gmail.com', // Explicit temporary faculty login; no developer role.
    'sparshraul2@gmail.com',
  ];

  /// Windows uses the system browser and a loopback OAuth callback. The other
  /// supported platforms use the google_sign_in platform implementation.
  static bool get supportsGoogleSignIn =>
      kIsWeb ||
      {
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(defaultTargetPlatform);

  static bool get isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static bool isAllowedEmail(String email) {
    final clean = email.trim().toLowerCase();
    if (developerEmails.contains(clean)) return true;
    return clean.endsWith('@nitgoa.ac.in');
  }

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: ['email', 'profile'],
    clientId: kIsWeb ? _webClientId : null,
    serverClientId: kIsWeb ? null : _webClientId,
  );

  /// Authenticates using native Google Sign-In and verifies server-side with FastAPI
  Future<UserModel> signInWithGoogle({ModeratorDataProvider? localData}) async {
    if (!supportsGoogleSignIn) {
      throw UnsupportedError(
        'Google sign-in is not supported in the Windows desktop app. '
        'Open the web app or use Android, iOS, or macOS.',
      );
    }

    try {
      if (!DataMode.phoneLocal) await _requireBackendConnection();
      if (kIsWeb) {
        final provider = firebase.GoogleAuthProvider();
        provider.setCustomParameters({'prompt': 'select_account'});
        final credential =
            await firebase.FirebaseAuth.instance.signInWithPopup(provider);
        final token = await credential.user?.getIdToken();
        if (token == null) {
          throw Exception('Google did not return a verified identity');
        }
        return await _authenticateFirebaseToken(token);
      }
      if (isWindows) {
        final firebaseIdToken = await _signInInSystemBrowser();
        return await _authenticateFirebaseToken(firebaseIdToken);
      }

      final googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        throw Exception('Google Sign-In was cancelled by the user.');
      }

      final email = googleUser.email.trim().toLowerCase();
      if (!isAllowedEmail(email)) {
        await _googleSignIn.signOut();
        throw Exception(
          'Access restricted: Only @nitgoa.ac.in email accounts are permitted.',
        );
      }

      final googleAuth = await googleUser.authentication;
      final idToken = googleAuth.idToken;

      if (idToken == null || idToken.isEmpty) {
        throw Exception('Failed to obtain Google ID Token.');
      }

      if (DataMode.phoneLocal) {
        final result =
            await firebase.FirebaseAuth.instance.signInWithCredential(
          firebase.GoogleAuthProvider.credential(
              idToken: idToken, accessToken: googleAuth.accessToken),
        );
        return _localProfile(result.user!, localData!);
      }
      return await _authenticateIdToken(idToken);
    } on firebase.FirebaseAuthException catch (error) {
      if (error.code == 'network-request-failed') {
        throw Exception(_connectionMessage);
      }
      rethrow;
    } on TimeoutException {
      throw Exception(_connectionMessage);
    } on SocketException {
      throw Exception(_connectionMessage);
    } on http.ClientException {
      throw Exception(_connectionMessage);
    } catch (e) {
      debugPrint('Google Sign-In Error: $e');
      rethrow;
    }
  }

  static String get _connectionMessage {
    if (DataMode.phoneLocal) {
      return 'Google sign-in needs an internet connection. Connect to Wi-Fi or mobile data and try again. No computer is required.';
    }
    final host = Uri.parse(ApiService.baseUrl).host;
    final local = {'localhost', '127.0.0.1', '10.0.2.2', '::1'}.contains(host);
    if (local && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'Cannot reach the local sign-in server. Keep your phone connected '
          'to the computer by USB and restart the Android development launcher, '
          'then try again.';
    }
    return 'Cannot reach the sign-in server. Check your connection and make '
        'sure the server is running, then try again.';
  }

  Future<void> _requireBackendConnection() async {
    if (!await ApiService.instance.checkConnection()) {
      throw Exception(_connectionMessage);
    }
  }

  Future<String> _signInInSystemBrowser() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final state = _randomUrlSafe(32);
    final options = Firebase.app().options;
    final authDomain = options.authDomain?.trim();
    final config = jsonEncode({
      'apiKey': options.apiKey,
      'authDomain': authDomain == null || authDomain.isEmpty
          ? 'attendence-system-79bda.firebaseapp.com'
          : authDomain,
      'projectId': options.projectId,
      'appId': options.appId,
      'messagingSenderId': options.messagingSenderId,
      'storageBucket': options.storageBucket,
    });
    final completed = Completer<String>();

    try {
      server.listen((request) async {
        if (request.uri.path == '/') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..headers.set('Cache-Control', 'no-store')
            ..write(_browserSignInPage(config, state));
          await request.response.close();
          return;
        }
        if (request.uri.path == '/complete' && request.method == 'POST') {
          try {
            final body = jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
            if (body['state'] != state) {
              throw Exception('Sign-in state validation failed. Please retry.');
            }
            final idToken = body['idToken'] as String?;
            if (idToken == null || idToken.isEmpty) {
              throw Exception('Firebase did not return an ID token.');
            }
            if (!completed.isCompleted) completed.complete(idToken);
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.html
              ..write(
                  '<!doctype html><title>Done</title><p>Sign-in complete. Return to NIT Goa Attendance.</p>');
          } catch (error) {
            request.response
              ..statusCode = HttpStatus.badRequest
              ..write(
                  'Sign-in could not be completed. Return to the app and retry.');
            if (!completed.isCompleted) completed.completeError(error);
          }
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
      final browserUri = Uri.parse(
        'http://localhost:${server.port}/?state=$state',
      );
      final opened = await launchUrl(
        browserUri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        throw Exception('Could not open your default web browser.');
      }
      return await completed.future.timeout(const Duration(minutes: 5));
    } on TimeoutException {
      throw Exception('Google sign-in timed out. Please try again.');
    } finally {
      await server.close(force: true);
    }
  }

  String _browserSignInPage(String config, String state) => '''
<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>NIT Goa Attendance sign-in</title><style>body{font:16px Arial,sans-serif;max-width:440px;margin:15vh auto;padding:24px;color:#0f172a;text-align:center}button{padding:14px 24px;border:1px solid #cbd5e1;border-radius:10px;background:white;font-size:16px;font-weight:bold;cursor:pointer}#message{color:#b91c1c;margin-top:18px}</style></head>
<body><h2>NIT Goa Attendance</h2><p>Continue with your Google account</p><button id="signin">Sign in with Google</button><p id="message"></p>
<script type="module">
import {initializeApp} from 'https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js';
import {getAuth,GoogleAuthProvider,signInWithPopup} from 'https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js';
const app=initializeApp($config), auth=getAuth(app), state=${jsonEncode(state)};
const provider=new GoogleAuthProvider();
provider.setCustomParameters({prompt:'select_account'});
document.getElementById('signin').addEventListener('click',async()=>{
 const button=document.getElementById('signin'), message=document.getElementById('message'); button.disabled=true; message.textContent='';
 try { const result=await signInWithPopup(auth,provider); const idToken=await result.user.getIdToken();
  const response=await fetch('/complete',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({state,idToken})});
  if(!response.ok) throw new Error('Could not return sign-in to the app.'); document.body.innerHTML='<h2>Sign-in complete</h2><p>You can close this tab and return to the app.</p>';
 } catch(error) { message.textContent=error.message||'Sign-in failed. Please try again.'; button.disabled=false; }
});
</script></body></html>''';

  Future<UserModel> _authenticateFirebaseToken(String idToken) async {
    await _requireBackendConnection();
    final data = await ApiService.instance.post(
      '/api/auth/firebase',
      body: {'id_token': idToken},
    );
    await ApiService.setAuthToken(data['access_token'] as String?);
    return _parseUserModel(data['user'] as Map<String, dynamic>);
  }

  String _randomUrlSafe(int length) {
    final random = Random.secure();
    final bytes = List<int>.generate(length, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<UserModel> _authenticateIdToken(String idToken) async {
    await _requireBackendConnection();
    final data = await ApiService.instance.post(
      '/api/auth/google',
      body: {'id_token': idToken},
    );
    await ApiService.setAuthToken(data['access_token'] as String?);
    return _parseUserModel(data['user'] as Map<String, dynamic>);
  }

  /// Dev login to test specific accounts without Google OAuth UI
  Future<UserModel> devLogin(String email, {String? role}) async {
    final data = await ApiService.instance.post(
      '/api/auth/dev-login',
      body: {
        'email': email.trim().toLowerCase(),
        if (role != null) 'role': role
      },
    );

    final token = data['access_token'] as String?;
    await ApiService.setAuthToken(token);

    final userJson = data['user'] as Map<String, dynamic>;
    return _parseUserModel(userJson);
  }

  /// Fetches current user profile from backend
  Future<UserModel?> getProfile({ModeratorDataProvider? localData}) async {
    if (DataMode.phoneLocal) {
      final user =
          await firebase.FirebaseAuth.instance.authStateChanges().first;
      return user == null ? null : _localProfile(user, localData!);
    }
    try {
      final data = await ApiService.instance.get('/api/auth/me');
      if (data is Map<String, dynamic>) {
        return _parseUserModel(data);
      }
    } catch (_) {}
    return null;
  }

  UserModel _localProfile(firebase.User user, ModeratorDataProvider data) {
    final email = user.email ?? '';
    if (!user.emailVerified || !isAllowedEmail(email)) {
      throw Exception('Sign in with a verified, permitted Google account.');
    }
    data.registerLocalStudent(email,
        user.displayName ?? ModeratorDataProvider.extractNameFromEmail(email));
    final resolved = LocalIdentityService.resolve(data,
        uid: user.uid,
        email: email,
        name: user.displayName ?? email.split('@').first);
    final saved = data.localAttendanceTools['profile_${user.uid}'];
    if (saved is Map) {
      final profile =
          UserModel.fromMap(Map<String, dynamic>.from(saved), user.uid);
      return profile.copyWith(email: resolved.email, role: resolved.role);
    }
    return resolved;
  }

  /// Updates user profile on backend
  Future<UserModel> updateProfile({
    required String name,
    required String rollNumber,
    required String branch,
    required int year,
    required int semester,
    String? section,
  }) async {
    final data = await ApiService.instance.put(
      '/api/auth/profile',
      body: {
        'name': name.trim(),
        'roll_number': rollNumber.trim().toUpperCase(),
        'branch': branch.trim().toUpperCase(),
        'year': year,
        'semester': semester,
        if (section != null) 'section': section,
      },
    );

    final userJson = data as Map<String, dynamic>;
    return _parseUserModel(userJson);
  }

  /// Signs out from Google and clears stored JWT token
  Future<void> signOut() async {
    if (kIsWeb || DataMode.phoneLocal) {
      await firebase.FirebaseAuth.instance.signOut();
    }
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    await ApiService.setAuthToken(null);
  }

  UserModel _parseUserModel(Map<String, dynamic> data) {
    return UserModel(
      uid: data['id'] ?? '',
      email: data['email'] ?? '',
      name: data['name'] ?? '',
      rollNumber: data['roll_number'] ?? '',
      branch: data['branch'] ?? 'ECE',
      year: data['year'] ?? 0,
      admissionYear: data['admission_year'] ?? 0,
      rollSuffix: data['roll_suffix'] ?? '',
      academicStatus: data['academic_status'] ?? 'unclassified',
      semester: data['semester'] ?? 1,
      section: data['section'],
      role: data['role'] ?? 'student',
      profileCompleted: data['profile_completed'] ?? false,
      createdAt: data['created_at'] != null
          ? DateTime.tryParse(data['created_at']) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }
}
