import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/pending_provider.dart';
import '../../core/preferences.dart';
import '../auth/session.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final prefs = ref.watch(preferencesProvider);
    final s = prefs.strings;
    final p = session.profile!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: s.account,
          title: s.myProfile,
          subtitle: s.profileSubtitle,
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
                StatusChip(s.enumLabel(p['role']).replaceAll('_', ' ')),
                Text('${s.t('Organization', 'संगठन')} · ${p['orgId']}'),
                Text(
                  '${s.t('Workspace', 'कार्यक्षेत्र')} · ${p['workspaceId']}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          s.preferences,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 24,
              runSpacing: 16,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.languageLabel),
                    const SizedBox(height: 8),
                    SegmentedButton<AppLanguage>(
                      segments: const [
                        ButtonSegment(
                          value: AppLanguage.en,
                          label: Text('English'),
                        ),
                        ButtonSegment(
                          value: AppLanguage.hi,
                          label: Text('हिन्दी'),
                        ),
                      ],
                      selected: {prefs.language},
                      onSelectionChanged: (sel) => prefs.setLanguage(sel.first),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.appearanceLabel),
                    const SizedBox(height: 8),
                    SegmentedButton<ThemeMode>(
                      segments: [
                        ButtonSegment(
                          value: ThemeMode.light,
                          label: Text(s.lightTheme),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          label: Text(s.darkTheme),
                        ),
                      ],
                      selected: {prefs.themeMode},
                      onSelectionChanged: (sel) =>
                          prefs.setThemeMode(sel.first),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          s.pendingRequests,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        ref
            .watch(pendingListProvider)
            .when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(
                '${s.t('Unable to read secure retry storage.', 'सुरक्षित रीट्राई संग्रह पढ़ने में असमर्थ।')} $e',
              ),
              data: (entries) => entries.isEmpty
                  ? Text(s.noPendingRequests)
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
          label: Text(s.signOut),
        ),
      ],
    );
  }
}
