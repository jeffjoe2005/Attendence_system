# NIT Goa Attendance System

## Shared AWS application

Android and Windows now default to `DATA_MODE=cloud` and use **https://65.2.8.114**.
The phone needs internet, but no USB connection or running PC after installation.
Run `flutter run -d windows`, launch the Android project normally, or install the
built APK. `run_android.ps1` uses USB only to install/debug; `-ServerMode` explicitly
selects the older local development backend.

Google sign-in is verified by the API. Roles, assignments, enrollments, submitted
attendance, CR grants and requests are stored in RDS PostgreSQL. The requested
fresh start completed on 2 December 2026: academic data is empty, with one verified
administrator account retained and protected backups saved on EC2. Device-local demo data is not loaded in cloud mode.

## Automatic student cohorts

After verified Google sign-in, an institutional roll email such as
`23ece1032@nitgoa.ac.in` supplies the admission year (2023), department (ECE) and
roll suffix (1032). The full roll number remains the student's unique identifier;
the display name comes from the verified Google profile. Supported departments
are ECE, CSE, MCE, CVE and EEE.

August 1 starts the next year of study and its odd semester. January 1 starts the
even semester in the same year. Thus `25MCE1023` is year 2 / III in August 2026,
year 2 / IV in January 2027, and year 3 / V in August 2027. Dates use India time.
After four academic years, the record is marked graduated and has no current
course enrollment; historical attendance remains stored.

The backend refreshes cohorts on authenticated requests and a midnight India-time
EC2 timer. Courses and labs are assigned from SQL by department, semester and
optional section after sign-in, promotion and Admin catalog changes. Old
enrollments are closed, not deleted; historical attendance is never rewritten.

Admin CSV/Excel imports accept `Code`, `Course Name`, `Department`, `Semester`,
`Year`, `Type`, `Professor`, and `Faculty Email` columns. Semester can be I–VIII,
1–8, or Odd/Even with a Year (1–4) column. Roman/numeric semesters do not require
the Year column. Use Practical or Lab for laboratory offerings. The professor
must already be registered by name, or the import must supply their real Google
email. Cloud imports do not invent faculty email addresses or use demo assignments.


## Portals

- **Admin:** manages faculty, courses, assignments, CRs and registered students.
  The existing layout remains. Students’ department, year and semester are
  calculated automatically; Admin manages section and CR designation.
  Catalog saves show errors explicitly and reject stale edits from another device.
- **Professor:** sees assigned course offerings, takes attendance, grants today's
  CR access without requiring a request, and edits submitted attendance by date.
  Historical sessions retain their original student roster and submitter.
- **CR:** switches between CR and personal Student views, sees class course
  allocations, requests access, and marks attendance only when authorized for that
  course and date. Submission consumes access; corrections remain professor-only.
- **Student:** sees their allocated courses and their own submitted attendance.
  New Google logins appear in Admin's Registered students and automatically receive
  their cohort courses and labs. A draft or merely opening Take Attendance does not
  create a completed class.
- **Moderator:** read-only college-wide course, student, faculty and attendance
  monitoring. Configure real moderator emails through Admin > Menu > Moderator
  Access. Permissions are checked by the server on every request.

The existing verified developer account retains the five-portal preview switcher.
Professor, CR and student demo registrations are removed by the fresh start.
Names or matching first names never grant cloud privileges. Register the real
faculty email and its course assignments in Admin before that professor signs in.

Online views refresh about every five seconds. Drafts are saved privately on the
current device/account and are not submitted to RDS. Signing out clears the visible
workspace before another account loads. The database password and SSH keys never
belong in the Flutter application.

## Build and verify

```powershell
flutter analyze --no-pub
flutter test --dart-define=DATA_MODE=server
flutter test test/cloud_adapter_test.dart
flutter build apk --release --target-platform android-arm64
flutter build windows --debug
```

The legacy suite explicitly selects server mode for its existing mock fixtures;
cloud adapter tests explicitly exercise the cloud transport and catalog behavior.
The Android release build currently uses the existing development signing key,
which supports updating the installed prototype; configure a dedicated release
signing identity before store distribution.

`--dart-define=API_BASE_URL=https://...` overrides the cloud endpoint. Explicit
`--dart-define=DATA_MODE=local` retains the former standalone Android prototype;
`DATA_MODE=server` retains the older localhost adapter. Cloud mode never silently
falls back to device-local data when AWS is unavailable.

See [AWS deployment operations](../backend/deploy/README.md) for infrastructure,
TLS renewal, database access, migration and verification commands.
