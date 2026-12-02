import '../models/user_model.dart';
import '../providers/moderator_data_provider.dart';

/// Resolves an already verified Firebase identity against this device's catalog.
class LocalIdentityService {
  static UserModel resolve(ModeratorDataProvider data,
      {required String uid, required String email, required String name}) {
    final account = email.trim().toLowerCase();
    final faculty = data.resolveLocalProfessor(account);
    final cr =
        data.crs.where((c) => c['email']?.toLowerCase() == account).firstOrNull;
    final student = data.students
        .where((s) =>
            s['email']?.toLowerCase() == account ||
            s['roll']?.toLowerCase() == account.split('@').first)
        .firstOrNull;
    final profile = student ?? cr;
    const semesters = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII'];
    final label = (profile?['semester'] ?? '').split(' ').first;
    final semester = int.tryParse(label) ?? semesters.indexOf(label) + 1;
    return UserModel(
      uid: uid,
      email: account,
      name: faculty != null
          ? data.getProfessorNameByEmail(faculty) ?? name
          : profile?['name'] ?? name,
      rollNumber: student?['roll'] ?? '',
      branch: profile?['branch'] ?? '',
      year: (semester / 2).ceil(),
      semester: semester,
      role: data.portalRoleForEmail(account) ??
          (faculty != null
              ? 'professor'
              : cr != null
                  ? 'cr'
                  : 'student'),
      profileCompleted: faculty != null || profile != null,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }
}
