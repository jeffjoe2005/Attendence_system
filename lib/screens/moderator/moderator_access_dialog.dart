import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/moderator_data_provider.dart';
import '../../config/data_mode.dart';
import '../../services/api_service.dart';

class ModeratorAccessDialog extends StatefulWidget {
  const ModeratorAccessDialog({super.key});
  @override
  State<ModeratorAccessDialog> createState() => _ModeratorAccessDialogState();
}

class _ModeratorAccessDialogState extends State<ModeratorAccessDialog> {
  final email = TextEditingController();
  bool busy = false;
  String? error;
  List<String> serverAccounts = [];
  @override
  void initState() {
    super.initState();
    if (!DataMode.phoneLocal) loadAccounts();
  }

  Future<void> loadAccounts() async {
    try {
      final values = await ApiService.instance
          .get('/api/workspace/moderator-access') as List;
      if (mounted) setState(() => serverAccounts = values.cast<String>());
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Could not load moderator accounts. Check the server connection.');
      }
    }
  }

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  Future<void> save(String account, bool enabled) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = context.read<ModeratorDataProvider>();
      if (DataMode.phoneLocal) {
        final saved = await data.setModeratorAccess(
            context.read<AuthProvider>().userEmail, account, enabled);
        if (!saved) {
          throw Exception('Could not save moderator access. Please retry.');
        }
      } else {
        await ApiService.instance.put('/api/workspace/moderator-access',
            body: {'email': account.trim().toLowerCase(), 'enabled': enabled});
        await loadAccounts();
      }
      if (enabled) email.clear();
    } catch (e) {
      if (mounted) {
        setState(() => error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = context
            .watch<ModeratorDataProvider>()
            .localAttendanceTools['portal_roles_v1'] as Map? ??
        {};
    return AlertDialog(
        title: const Text('Moderator Access'),
        content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(
                      'Moderators can view all classes and attendance, but cannot edit anything. ${DataMode.phoneLocal ? 'Access is saved with this device’s app data.' : 'Access is saved on the connected server.'}'),
                  const SizedBox(height: 16),
                  TextField(
                      controller: email,
                      enabled: !busy,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                          labelText: 'College Google email',
                          hintText: 'name@nitgoa.ac.in',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  FilledButton(
                      onPressed: busy ? null : () => save(email.text, true),
                      child: const Text('Add moderator')),
                  if (error != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(error!,
                            style: const TextStyle(color: Colors.red))),
                  const SizedBox(height: 16),
                  for (final account in DataMode.phoneLocal
                      ? roles.entries
                          .where((e) => e.value == 'moderator')
                          .map((e) => '${e.key}')
                      : serverAccounts)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(account),
                        subtitle: const Text('Read only'),
                        trailing: IconButton(
                            tooltip: 'Remove moderator access',
                            onPressed: busy ? null : () => save(account, false),
                            icon: const Icon(Icons.person_remove_outlined))),
                ]))),
        actions: [
          TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Done'))
        ]);
  }
}
