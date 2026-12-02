import 'package:flutter/material.dart';

const professorViolet = Color(0xFF5929C7);

class ProfessorMobileHeader extends StatelessWidget {
  const ProfessorMobileHeader({super.key});

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Container(
          decoration: const BoxDecoration(
              gradient: LinearGradient(
                  colors: [Color(0xFF422479), Color(0xFF7739D1)],
                  begin: Alignment.bottomLeft,
                  end: Alignment.topRight)),
          child: Stack(children: [
            Positioned(
                right: -65,
                bottom: -100,
                child: Transform.rotate(
                    angle: -.3,
                    child: Container(
                        width: 240,
                        height: 160,
                        decoration: BoxDecoration(
                            color:
                                const Color(0xFF38206E).withValues(alpha: .42),
                            borderRadius: BorderRadius.circular(100))))),
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                child: Row(children: [
                  Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(15)),
                      child: const Icon(Icons.school_rounded,
                          color: Colors.white, size: 31)),
                  Container(
                      height: 35,
                      width: 1,
                      margin: const EdgeInsets.symmetric(horizontal: 15),
                      color: Colors.white70),
                  const Expanded(
                      child: Text('Professor Portal',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .2))),
                ])),
          ]),
        ),
      );
}

class ProfessorStudentCard extends StatelessWidget {
  const ProfessorStudentCard(
      {super.key,
      required this.student,
      required this.status,
      required this.onChanged});
  final Map<String, String> student;
  final String? status;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: const Color(0xFFF0ECFA)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x12573A91),
                  blurRadius: 14,
                  offset: Offset(0, 5))
            ]),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
              padding: const EdgeInsets.only(top: 3, right: 12),
              child: CircleAvatar(
                  radius: 21,
                  backgroundColor: const Color(0xFFF0E9FF),
                  child: Icon(Icons.person_rounded,
                      color: const Color(0xFFA491C3), size: 31))),
          Expanded(
              child: Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: Color(0xFFEDE7F6)))),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(student['name'] ?? '',
                  style: const TextStyle(
                      fontSize: 17,
                      height: 1.15,
                      color: Color(0xFF191422),
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(student['roll'] ?? '',
                  style: const TextStyle(
                      fontSize: 13, height: 1.1, color: Color(0xFF625B6E))),
              const SizedBox(height: 6),
              LayoutBuilder(builder: (_, constraints) {
                final buttons = [
                  for (final value in ['present', 'absent'])
                    _statusButton(value)
                ];
                if (MediaQuery.textScalerOf(context).scale(14) > 19 ||
                    constraints.maxWidth < 185) {
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        buttons[0],
                        const SizedBox(height: 6),
                        buttons[1]
                      ]);
                }
                return Row(children: [
                  Expanded(child: buttons[0]),
                  const SizedBox(width: 8),
                  Expanded(child: buttons[1])
                ]);
              }),
            ]),
          )),
        ]),
      );

  Widget _statusButton(String value) {
    final selected = status == value;
    final present = value == 'present';
    final color = present ? const Color(0xFF086719) : const Color(0xFF9F1111);
    return Semantics(
        selected: selected,
        child: OutlinedButton(
          key: ValueKey('mobile-${student['roll']}-$value'),
          style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
              backgroundColor: selected
                  ? (present
                      ? const Color(0xFFD1F8D5)
                      : const Color(0xFFFFD7D7))
                  : const Color(0xFFF8F6FB),
              foregroundColor: selected ? color : const Color(0xFF605B68),
              side: BorderSide(
                  color: selected
                      ? (present
                          ? const Color(0xFFBFF1C6)
                          : const Color(0xFFFFCCCC))
                      : const Color(0xFFD7D0E0)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10))),
          onPressed: onChanged == null ? null : () => onChanged!(value),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (selected) ...[
              const Icon(Icons.check_rounded, size: 18),
              const SizedBox(width: 4)
            ],
            Flexible(
                child: Text(present ? 'Present' : 'Absent',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700))),
          ]),
        ));
  }
}

class ProfessorMobileSaveBar extends StatelessWidget {
  const ProfessorMobileSaveBar(
      {super.key,
      required this.ready,
      required this.marked,
      required this.total,
      required this.correction,
      required this.busy,
      required this.onDraft,
      required this.onSave});
  final bool ready, correction, busy;
  final int marked, total;
  final VoidCallback? onDraft, onSave;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        decoration: const BoxDecoration(
            color: Color(0xFFFCFAFF),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            boxShadow: [
              BoxShadow(
                  color: Color(0x195B3895),
                  blurRadius: 24,
                  offset: Offset(0, -5))
            ]),
        child: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: const Color(0xFFF2EDFF),
                  borderRadius: BorderRadius.circular(20)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Icon(ready ? Icons.check_circle : Icons.pending_outlined,
                      color: ready ? const Color(0xFF08741A) : professorViolet,
                      size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(
                          ready ? 'Ready to Submit' : '$marked / $total marked',
                          style: TextStyle(
                              color: ready
                                  ? const Color(0xFF086719)
                                  : professorViolet,
                              fontSize: 14,
                              fontWeight: FontWeight.w800))),
                  const SizedBox(width: 8),
                  Flexible(
                      child: OutlinedButton.icon(
                          onPressed: onDraft,
                          icon: const Icon(Icons.save_outlined, size: 19),
                          style: OutlinedButton.styleFrom(
                              foregroundColor: professorViolet,
                              side: const BorderSide(color: professorViolet),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              minimumSize: const Size(0, 42)),
                          label: const Text('Save Draft',
                              style: TextStyle(fontWeight: FontWeight.w700)))),
                ]),
                const SizedBox(height: 10),
                SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: onSave,
                      icon: Icon(
                          busy ? Icons.hourglass_top : Icons.send_outlined,
                          size: 23),
                      style: FilledButton.styleFrom(
                          backgroundColor: professorViolet,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          textStyle: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                  fontSize: 18, fontWeight: FontWeight.w700)),
                      label: Text(busy
                          ? 'Saving…'
                          : correction
                              ? 'Save Correction'
                              : 'Submit Attendance'),
                    )),
              ]),
            )),
      );
}
