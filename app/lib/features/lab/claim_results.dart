import 'package:flutter/material.dart';
import '../../app/theme.dart';
import '../../app/night.dart';
import '../../core/api.dart';
import '../../core/l10n.dart';

class ClaimResults extends StatelessWidget {
  final List<Json> attempts;
  final String runId;
  final AppStrings strings;

  const ClaimResults({
    super.key,
    required this.attempts,
    required this.runId,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final theme = Theme.of(context).textTheme;
    // A shorter response time does not imply a successful reservation.
    final winners = attempts.where((a) => a['statusCode'] == 201).toList();
    final ordered = [
      ...winners,
      ...attempts.where((a) => a['statusCode'] != 201),
    ];
    final peak = attempts.fold<int>(1, (max, row) {
      final ms = row['durationMs'] as int? ?? 0;
      return ms > max ? ms : max;
    });
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.t('Claim results', 'आरक्षण के नतीजे'),
              style: theme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              s.t(
                '${attempts.length} attempts · ${winners.length} ${winners.length == 1 ? "reservation" : "reservations"}',
                '${attempts.length} प्रयास · ${winners.length} आरक्षण',
              ),
            ),
            const SizedBox(height: 6),
            for (final a in ordered)
              _AttemptRow(attempt: a, peak: peak, strings: s),
            const Divider(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              dense: true,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              title: Text(
                s.t('Technical details', 'तकनीकी विवरण'),
                style: theme.labelLarge,
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText('Run · $runId', style: theme.bodySmall),
                for (final a in ordered)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SelectableText(
                      "${a['actor']}\nHTTP ${a['statusCode']}${a['code'] == null ? '' : ' · ${a['code']}'}",
                      style: theme.bodySmall,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AttemptRow extends StatelessWidget {
  final Json attempt;
  final int peak;
  final AppStrings strings;
  const _AttemptRow({
    required this.attempt,
    required this.peak,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final won = attempt['statusCode'] == 201;
    final taken = attempt['code'] == 'BUNDLE_TAKEN';
    final ms = attempt['durationMs'] as int?;
    final actor = attempt['actor'].toString().replaceFirst(
      'lab-volunteer-',
      s.t('Volunteer ', 'स्वयंसेवक '),
    );
    final result = won
        ? s.t('Reserved', 'आरक्षित')
        : taken
        ? s.t('Already taken', 'पहले ही आरक्षित')
        : s.t('Unsuccessful', 'असफल');
    final color = won
        ? primaryAccent(context)
        : taken
        ? (isDarkTheme(context) ? amberGlow : const Color(0xff995b17))
        : Theme.of(context).colorScheme.error;
    final theme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: .2)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(actor, style: theme.titleSmall),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          won
                              ? Icons.check_circle_rounded
                              : taken
                              ? Icons.lock_outline_rounded
                              : Icons.error_outline,
                          size: 14,
                          color: color,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            result,
                            style: theme.bodySmall?.copyWith(
                              color: color,
                              fontWeight: won
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                ms == null ? '—' : '$ms ms',
                style: theme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (ms != null) ...[
            const SizedBox(height: 7),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: ms / peak,
                minHeight: 4,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: borderColor(context).withValues(alpha: 0.55),
                color: won
                    ? primaryAccent(context)
                    : mutedColor(context).withValues(alpha: 0.55),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
