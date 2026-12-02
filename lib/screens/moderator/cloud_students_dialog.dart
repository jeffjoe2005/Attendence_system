import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/moderator_data_provider.dart';

Future<void> showCloudStudents(BuildContext context) => showDialog<void>(
  context: context, builder: (dialog) {
    final data = dialog.watch<ModeratorDataProvider>();
    return AlertDialog(title: const Text('Registered students'),
      content: SizedBox(width: 620, height: 420, child: Column(children: [
        const Text('Students register through Google sign-in. Department, year, semester and courses are calculated automatically from their roll number. Select a student to manage their CR role.'),
        const SizedBox(height: 12),
        Expanded(child: ListView(children: [for (final student in data.students)
          ListTile(title: Text(student['name'] ?? ''),
            subtitle: Text("${student['roll']} · ${student['branch']} · Year ${student['year'] ?? ''} · ${student['semester']}\nAdmission: ${student['admissionYear'] ?? ''} · ${student['email']}"),
            trailing: const Icon(Icons.edit_outlined),
            onTap: data.cloudSaving ? null : () => _edit(dialog, data, student))])),
      ])), actions: [
        TextButton(onPressed: data.cloudSaving ? null : () => _edit(dialog, data, {}), child: const Text('Register student')),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Close')),
      ]);
  });

Future<void> _edit(BuildContext context, ModeratorDataProvider data, Map<String, String> student) async {
  final name = TextEditingController(text: student['name']);
  final email = TextEditingController(text: student['email']);
  final roll = TextEditingController(text: student['roll']);
  final section = TextEditingController(text: student['section']);
  var isCr = data.crs.any((c) => c['email'] == student['email']);
  String? error;
  await showDialog<void>(context: context, builder: (dialog) => StatefulBuilder(builder: (dialog, update) =>
    AlertDialog(title: Text(student.isEmpty ? 'Register student' : 'Edit student'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Student name')),
        TextField(controller: email, decoration: const InputDecoration(labelText: 'College email')),
        TextField(controller: roll, decoration: const InputDecoration(labelText: 'Roll number')),
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Department, admission year, current year and semester are calculated by the server. Courses and labs follow automatically.')),
        TextField(controller: section, decoration: const InputDecoration(labelText: 'Section (if applicable)')),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Class representative'), value: isCr, onChanged: (v) => update(() => isCr = v)),
        if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
      ]))), actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          if (name.text.trim().isEmpty || roll.text.trim().isEmpty ||
              !RegExp(r'^[^@\s]+@nitgoa\.ac\.in$').hasMatch(email.text.trim().toLowerCase())) {
            update(() => error = 'Enter a name, roll number and college email.'); return;
          }
          data.saveStudent({...student, 'name': name.text.trim(), 'email': email.text.trim().toLowerCase(),
            'roll': roll.text.trim().toUpperCase(), 'section': section.text.trim()}, isCr: isCr);
          Navigator.pop(dialog);
        }, child: const Text('Save')),
      ])));
  name.dispose(); email.dispose(); roll.dispose(); section.dispose();
}
