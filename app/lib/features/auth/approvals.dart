import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/night.dart';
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
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            title: Row(
              children: [
                const ReliefArt(ReliefIcon.shelter, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(s.t('Assign a shelter', 'एक आश्रय आवंटित करें')),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.t(
                        'Select the shelter ${row['name']} will manage.',
                        '${row['name']} जिस आश्रय का प्रबंधन करेंगे उसे चुनें।',
                      ),
                      style: Theme.of(dialogContext).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 14),
                    CatalogView(
                      path: '/shelters',
                      builder: (context, rows) {
                        if (rows.isEmpty) {
                          return StatePanel(
                            icon: Icons.home_work_outlined,
                            title: s.t(
                              'No shelters available',
                              'कोई आश्रय उपलब्ध नहीं',
                            ),
                            text: s.t(
                              'Create a shelter before approving manager access.',
                              'प्रबंधक अनुमति देने से पहले एक आश्रय बनाएँ।',
                            ),
                          );
                        }
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < rows.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              _ShelterOptionCard(
                                candidate: rows[i],
                                onTap: () =>
                                    Navigator.of(dialogContext).pop(rows[i]),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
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

class _ShelterOptionCard extends ConsumerWidget {
  final Json candidate;
  final VoidCallback onTap;
  const _ShelterOptionCard({required this.candidate, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final dark = isDarkTheme(context);
    final shelterId = candidate['shelterId']?.toString() ?? '';
    final name = candidate['name']?.toString();
    final address = candidate['address']?.toString();
    final open = candidate['open'];
    final subtitle = (address != null && address.trim().isNotEmpty)
        ? '$address · $shelterId'
        : shelterId;
    return Material(
      color: dark ? darkPaper.withValues(alpha: 0.5) : paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (name != null && name.isNotEmpty) ? name : shelterId,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (open is bool) ...[
                      const SizedBox(height: 6),
                      StatusChip(
                        open ? s.t('Open', 'खुला') : s.t('Closed', 'बंद'),
                        icon: open
                            ? Icons.check_circle_outline
                            : Icons.pause_circle_outline,
                        warning: !open,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: primaryAccent(context)),
            ],
          ),
        ),
      ),
    );
  }
}
