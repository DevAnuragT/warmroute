import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/pending_provider.dart';
import '../../core/preferences.dart';
import '../auth/session.dart';
import '../auth/authenticator.dart';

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
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 19,
                  backgroundColor: orange,
                  child: Icon(Icons.person_outline, color: forest),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p['name'].toString(),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        s.enumLabel(p['role']).replaceAll('_', ' '),
                        style: TextStyle(
                          color: primaryAccent(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (p['orgId'] != null && p['workspaceId'] != null)
                        Text(
                          "${p['orgId']} / ${p['workspaceId']}",
                          style: TextStyle(color: mutedColor(context)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (session.role == 'COORDINATOR' || session.role == 'SHELTER_MANAGER')
          const AuthenticatorSetup(),
        if (session.role == 'VOLUNTEER') ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.t('Shelter manager role', 'आश्रय प्रबंधक की भूमिका'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(switch (session.shelterManagerRequestStatus) {
                    'PENDING' => s.t(
                      'Shelter manager request pending. You can continue volunteering while a coordinator reviews it.',
                      'आश्रय प्रबंधक का अनुरोध लंबित है। समन्वयक की समीक्षा के दौरान आप स्वयंसेवा जारी रख सकते हैं।',
                    ),
                    'DENIED' => s.t(
                      'Shelter manager request declined. Your volunteer access remains active.',
                      'आश्रय प्रबंधक का अनुरोध अस्वीकार कर दिया गया है। आपकी स्वयंसेवक पहुंच सक्रिय है।',
                    ),
                    'APPROVED' => s.t(
                      'Shelter manager request approved. Refresh your role to update access.',
                      'आश्रय प्रबंधक का अनुरोध स्वीकृत है। पहुंच अपडेट करने के लिए अपनी भूमिका रीफ़्रेश करें।',
                    ),
                    _ => s.t(
                      'Request shelter manager access if you manage a shelter. A coordinator must approve and assign your shelter.',
                      'यदि आप किसी आश्रय का प्रबंधन करते हैं, तो आश्रय प्रबंधक की अनुमति माँगें। समन्वयक को स्वीकृति देकर आश्रय आवंटित करना होगा।',
                    ),
                  }),
                  if (session.shelterManagerRequestError case final error?) ...[
                    const SizedBox(height: 8),
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (session.shelterManagerRequestStatus == null)
                    FilledButton(
                      onPressed: session.busy
                          ? null
                          : session.requestShelterManagerRole,
                      child: Text(
                        s.t(
                          'Request shelter manager role',
                          'आश्रय प्रबंधक की भूमिका का अनुरोध करें',
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: session.busy ? null : session.refreshRole,
                    icon: const Icon(Icons.refresh),
                    label: Text(s.t('Refresh role', 'भूमिका रीफ़्रेश करें')),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          s.preferences,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
                      showSelectedIcon: false,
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
                      showSelectedIcon: false,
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
        ref
            .watch(pendingListProvider)
            .when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(
                '${s.t('Unable to read secure retry storage.', 'सुरक्षित रीट्राई संग्रह पढ़ने में असमर्थ।')} $e',
              ),
              data: (entries) => entries.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          s.t('Actions to retry', 'दोबारा प्रयास करें'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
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
