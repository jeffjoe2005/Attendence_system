import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:attendance_system/providers/moderator_data_provider.dart';
import 'package:attendance_system/screens/teacher/local_professor_portal.dart';

void main() {
  for (final width in [390.0, 320.0]) {
    testWidgets('Professor mobile cards and fixed actions at $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final output = Platform.environment['ATTENDANCE_PREVIEW_DIR'];
      if (output != null) {
        await tester.runAsync(() async {
          final bytes =
              await File('C:/Windows/Fonts/segoeui.ttf').readAsBytes();
          await (FontLoader('Preview')
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        });
      }
      final data = ModeratorDataProvider(
          seedDefaults: false,
          persistLocal: false,
          loadFromStorageOnStart: false);
      data.addCourse('Principles of Antenna and Measurements', 'EC351',
          branch: 'ECE', semester: 'VI Sem');
      data.fromJson({
        'students': [
          {
            'roll': '22ECE001',
            'name': 'Rahul Patil',
            'branch': 'ECE',
            'semester': 'VI Sem'
          },
          {
            'roll': '22ECE045',
            'name': 'Arjun Desai',
            'branch': 'ECE',
            'semester': 'VI Sem'
          },
          {
            'roll': '22ECE032',
            'name': 'Sneha Iyer',
            'branch': 'ECE',
            'semester': 'VI Sem'
          },
        ]
      });
      final date = DateTime.now().toIso8601String().split('T').first;
      data.recordAttendance(
          courseCode: 'EC351',
          date: date,
          lectureNumber: 1,
          markedBy: 'hackathon1379@gmail.com',
          markedByName: 'Dr. Anirban Chatterjee',
          presentRolls: ['22ECE045', '22ECE032'],
          absentRolls: ['22ECE001']);
      final boundary = GlobalKey();
      await tester.pumpWidget(ChangeNotifierProvider.value(
          value: data,
          child: RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                    useMaterial3: true,
                    fontFamily: output == null ? null : 'Preview'),
                builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(width == 320 ? 1.3 : 1)),
                    child: child!),
                home: const LocalAttendancePage(
                    course: {
                      'code': 'EC351',
                      'name': 'Principles of Antenna and Measurements',
                      'branch': 'ECE',
                      'semester': 'VI Sem'
                    },
                    email: 'hackathon1379@gmail.com',
                    professor: 'Dr. Anirban Chatterjee'),
              ))));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -145));
      await tester.pumpAndSettle();
      expect(find.text('Save Correction').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (output != null && width == 390) {
        await tester.runAsync(() async {
          final picture = await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
          final png = await picture.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File('$output/professor-mobile.png')
              .writeAsBytes(png!.buffer.asUint8List());
          picture.dispose();
        });
      }
      final absent = find.byKey(const ValueKey('mobile-22ECE045-absent'));
      await tester.scrollUntilVisible(absent, 120,
          scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(absent), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(absent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Correction'));
      await tester.pumpAndSettle();
      expect(
          data.attendanceSessions.single['absentRolls'], contains('22ECE045'));
      expect(data.attendanceSessions.single['presentRolls'], ['22ECE032']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      data.dispose();
    });
  }
}
