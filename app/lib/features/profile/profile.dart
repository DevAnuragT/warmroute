import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/pending_provider.dart';
import '../auth/session.dart';
import '../missions/offers.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final p = session.profile!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading(
          eyebrow: 'Account',
          title: 'My profile',
          subtitle: 'Your approved workspace membership.',
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CircleAvatar(
                  radius: 26,
                  backgroundColor: orange,
                  child: Icon(Icons.person_outline, color: forest),
                ),
                const SizedBox(height: 12),
                Text(
                  p['name'].toString(),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                StatusChip(label(p['role']).replaceAll('_', ' ')),
                Text('Organization · ${p['orgId']}'),
                Text('Workspace · ${p['workspaceId']}'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Pending requests',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        ref
            .watch(pendingListProvider)
            .when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text('Unable to read secure retry storage. $e'),
              data: (entries) => entries.isEmpty
                  ? const Text('No pending requests.')
                  : Column(
                      children: [
                        for (final entry in entries)
                          Card(
                            child: ListTile(
                              title: Text(entry.title),
                              subtitle: Text(entry.path),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                final result = await runAction(
                                  context,
                                  ref,
                                  title: entry.title,
                                  path: entry.path,
                                  method: entry.method,
                                  resume: entry,
                                );
                                if (context.mounted &&
                                    result != null &&
                                    entry.path == '/missions/claim' &&
                                    result['missionId'] != null) {
                                  context.go(
                                    '/volunteer/missions/${Uri.encodeComponent(result['missionId'].toString())}',
                                  );
                                }
                                if (context.mounted &&
                                    result != null &&
                                    entry.path == '/lab/runs' &&
                                    result['runId'] != null) {
                                  context.go(
                                    '/coordinator/lab/${Uri.encodeComponent(result['runId'].toString())}',
                                  );
                                }
                              },
                            ),
                          ),
                      ],
                    ),
            ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: session.busy ? null : session.signOut,
          icon: const Icon(Icons.logout),
          label: const Text('Sign out'),
        ),
      ],
    );
  }
}
