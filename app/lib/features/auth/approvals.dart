import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/preferences.dart';

class ApprovalsPage extends ConsumerWidget {
  const ApprovalsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.t('Shelter manager requests', 'आश्रय प्रबंधक अनुरोध'),
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(
          s.t(
            'Review requests from volunteers. Verify their identity and assign a shelter before granting manager access.',
            'स्वयंसेवकों के अनुरोधों की समीक्षा करें। प्रबंधक की अनुमति देने से पहले उनकी पहचान जाँचें और आश्रय आवंटित करें।',
          ),
        ),
        const SizedBox(height: 12),
        CatalogView(
          path: '/access-requests',
          builder: (context, rows) {
            if (rows.isEmpty) {
              return StatePanel(
                icon: Icons.done_all,
                title: s.t('All caught up', 'सभी अनुरोध देख लिए गए'),
                text: s.t(
                  'New shelter manager requests will appear here.',
                  'आश्रय प्रबंधक के नए अनुरोध यहाँ दिखाई देंगे।',
                ),
              );
            }
            return Column(
              children: [
                for (final row in rows)
                  _Applicant(key: ValueKey(row['sub']), row: row),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Applicant extends ConsumerWidget {
  final Json row;
  const _Applicant({super.key, required this.row});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final email = row['email'] as String;
    final date = DateTime.tryParse(
      row['createdAt']?.toString() ?? '',
    )?.toLocal();
    final sub = Uri.encodeComponent(row['sub'] as String);
    final approve = s.t('Approve', 'स्वीकारें');
    final deny = s.t('Deny', 'अस्वीकारें');
    Future<void> review(bool allow) async {
      Json? shelter;
      if (allow) {
        shelter = await showDialog<Json>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(s.t('Assign a shelter', 'एक आश्रय आवंटित करें')),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: CatalogView(
                  path: '/shelters',
                  builder: (context, rows) {
                    if (rows.isEmpty) {
                      return Text(
                        s.t('No shelters available', 'कोई आश्रय उपलब्ध नहीं'),
                      );
                    }
                    return Column(
                      children: [
                        for (final candidate in rows)
                          ListTile(
                            title: Text(
                              candidate['name']?.toString() ??
                                  candidate['shelterId'].toString(),
                            ),
                            subtitle: Text(candidate['shelterId'].toString()),
                            onTap: () =>
                                Navigator.of(dialogContext).pop(candidate),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(s.t('Cancel', 'रद्द करें')),
              ),
            ],
          ),
        );
        if (!context.mounted || shelter == null) return;
      }
      final shelterName = shelter?['name'] ?? shelter?['shelterId'];
      runAction(
        context,
        ref,
        title: allow
            ? s.t('Approve shelter manager?', 'आश्रय प्रबंधक को स्वीकारें?')
            : s.t('Deny request?', 'अनुरोध अस्वीकार करें?'),
        description: allow
            ? s.t(
                'Give $email shelter manager access and assign $shelterName?',
                '$email को आश्रय प्रबंधक की अनुमति देकर $shelterName आवंटित करें?',
              )
            : s.t(
                'Deny the shelter manager request for $email? Their volunteer access will remain active.',
                '$email के आश्रय प्रबंधक का अनुरोध अस्वीकार करें? उनकी स्वयंसेवक पहुंच सक्रिय रहेगी।',
              ),
        path: '/access-requests/$sub/decision',
        base: {
          'version': row['version'],
          'decision': allow ? 'APPROVE' : 'DENY',
          if (allow) 'shelterId': shelter!['shelterId'],
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Text(
          row['name'] as String,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(
              Icons.verified_outlined,
              size: 17,
              color: primaryAccent(context),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SelectableText(email, textDirection: TextDirection.ltr),
            ),
          ],
        ),
        if (date != null)
          Text(
            '${MaterialLocalizations.of(context).formatMediumDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          children: [
            OutlinedButton(onPressed: () => review(false), child: Text(deny)),
            FilledButton.icon(
              icon: const Icon(Icons.check),
              onPressed: () => review(true),
              label: Text(approve),
            ),
          ],
        ),
      ],
    );
  }
}
