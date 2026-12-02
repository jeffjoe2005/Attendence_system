import 'package:flutter_test/flutter_test.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:excel/excel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ModeratorDataProvider data;
  setUp(() => data = ModeratorDataProvider(cloud: true, persistLocal: false,
      seedDefaults: false, loadFromStorageOnStart: false));
  tearDown(() => data.dispose());

  test('all eight Roman semesters and parity with year are supported', () {
    const labels = ['I','II','III','IV','V','VI','VII','VIII'];
    for (final label in labels) {
      expect(ModeratorDataProvider.detectSemesterFromText(label), '$label Sem');
      expect(ModeratorDataProvider.detectSemesterFromText('Semester $label'), '$label Sem');
    }
    expect(ModeratorDataProvider.detectSemesterFromText('Odd', year: '3'), 'V Sem');
    expect(ModeratorDataProvider.detectSemesterFromText('Even', year: '4th year'), 'VIII Sem');
    expect(ModeratorDataProvider.detectSemesterFromText('Odd'), isNull);
  });

  test('CSV derives course semester from year and parity and keeps lab type', () {
    data.importCsvData('Code,Course Name,Department,Semester,Year,Type\nEC101,Intro,ECE,Odd,1,Theory\nEC102L,Lab,ECE,Even,1,Practical');
    expect(data.courses.map((c) => c['semester']), ['I Sem','II Sem']);
    expect(data.courses.last['type'], 'Practical');
    expect(data.professors, isEmpty);
  });

  test('ambiguous imports are rejected without partially adding courses', () {
    expect(() => data.importCsvData('Code,Course Name,Department,Semester\nEC101,Intro,ECE,I\nEC102,Lab,ECE,Odd'), throwsFormatException);
    expect(data.courses, isEmpty);
  });

  test('declared department takes priority over cross-department course prefix', () {
    data.importCsvData('Department of Electronics and Communication\nCode,Course Name,Semester,L-T-P\nCS101,Programming,I,3-0-0\nCS101L,Programming Lab,I,0-0-3');
    expect(data.courses.every((c) => c['branch'] == 'ECE'), isTrue);
    expect(data.courses.last['type'], 'Practical');
  });

  test('credit counts never override semester section headings', () {
    data.importCsvData('Code,Course Name,Semester,Credits,Department\n,,VI Sem,,\nEC301,Signals,,3,ECE\nEC302,Networks,,4,ECE');
    expect(data.courses.map((c) => c['semester']), ['VI Sem', 'VI Sem']);
  });

  test('Excel imports an explicit professor email without guessing identities', () {
    final excel = Excel.createExcel();
    final sheet = excel['Sheet1'];
    for (final row in [
      ['Code','Course Name','Department','Semester','Year','Type','Professor','Faculty Email'],
      ['ME101','Mechanics','MCE','Odd','1','Theory','Dr. Example','example@nitgoa.ac.in'],
      ['ME102L','Mechanics Lab','MCE','Even','1','Practical','Dr. Example','example@nitgoa.ac.in'],
    ]) {
      sheet.appendRow(row.map((c) => TextCellValue(c)).toList());
    }
    data.importExcelBytes(excel.encode()!);
    expect(data.courses.map((c) => c['semester']), ['I Sem','II Sem']);
    expect(data.professors.single['email'], 'example@nitgoa.ac.in');
    expect(data.courses.every((c) => c['professor'] == 'Dr. Example'), isTrue);
  });

  test('cloud imports never seed a guessed faculty account', () {
    expect(() => data.importCsvData('Code,Course Name,Department,Semester,Professor\nEC101,Intro,ECE,I,Unknown Faculty'), throwsFormatException);
    expect(data.courses, isEmpty);
    expect(data.professors, isEmpty);
  });
}
