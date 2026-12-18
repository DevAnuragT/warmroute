import '../../app/visualizations.dart';
import '../../app/night.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/l10n.dart';
import '../../core/preferences.dart';
import '../missions/offers.dart';

class InventoryPage extends ConsumerStatefulWidget {
  const InventoryPage({super.key});

  @override
  ConsumerState<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends ConsumerState<InventoryPage> {
  String? selected;
  bool bundles = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final pointsState = ref.watch(catalogProvider('/collection-points'));
    final offline =
        pointsState.hasError || (pointsState.valueOrNull?.stale ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: s.coordinatorWorkspace,
          title: s.inventoryTitle,
          subtitle: s.t(
            'Track donations and stock at each collection point.',
            'हर संग्रह केंद्र पर दान और स्टॉक ट्रैक करें।',
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: offline ? null : () => _editPoint(context, ref, s),
            icon: const Icon(Icons.add),
            label: Text(s.t('Add collection point', 'संग्रह केंद्र जोड़ें')),
          ),
        ),
        CatalogView(
          path: '/collection-points',
          showSync: false,
          builder: (context, points) {
            if (points.isEmpty) {
              return StatePanel(
                icon: Icons.location_off_outlined,
                title: s.t('No collection points', 'कोई संग्रह केंद्र नहीं'),
                text: s.t(
                  'Collection points will appear when added to the workspace.',
                  'कार्यक्षेत्र में जोड़े गए संग्रह केंद्र यहाँ दिखेंगे।',
                ),
              );
            }
            final id = points.any((p) => p['pointId'] == selected)
                ? selected!
                : points.first['pointId'].toString();
            final point = points.firstWhere((p) => p['pointId'] == id);
            final open = point['open'] == true;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          key: ValueKey(id),
                          initialValue: id,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: s.t('Collection point', 'संग्रह केंद्र'),
                            prefixIcon: const Icon(Icons.warehouse_outlined),
                          ),
                          items: [
                            for (final point in points)
                              DropdownMenuItem(
                                value: point['pointId'].toString(),
                                child: Text(
                                  point['name'].toString(),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => selected = v),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (point['address'] case final String address
                                      when address.isNotEmpty)
                                    Text(address),
                                  if (point['hours'] case final String hours
                                      when hours.isNotEmpty)
                                    Text(hours),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusChip(
                              open ? s.t('Open', 'खुला') : s.t('Closed', 'बंद'),
                              icon: open
                                  ? Icons.check_circle_outline
                                  : Icons.block,
                              warning: !open,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              onPressed: () =>
                                  _editPoint(context, ref, s, point),
                              icon: const Icon(Icons.edit_outlined, size: 17),
                              label: Text(
                                s.t('Edit point', 'केंद्र संपादित करें'),
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: open
                                  ? () => _addDonation(context, ref, s, id)
                                  : null,
                              icon: const Icon(Icons.add, size: 18),
                              label: Text(s.t('Add donation', 'दान जोड़ें')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    width: 360,
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: false,
                          label: Text(s.t('Batches', 'बैच')),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text(s.t('Bundles', 'बंडल')),
                        ),
                      ],
                      style: const ButtonStyle(
                        minimumSize: WidgetStatePropertyAll(Size(48, 44)),
                        visualDensity: VisualDensity.standard,
                      ),
                      selected: {bundles},
                      onSelectionChanged: (selection) =>
                          setState(() => bundles = selection.first),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                CatalogView(
                  onRefresh: () =>
                      ref.invalidate(catalogProvider('/collection-points')),
                  path:
                      '/inventory?pointId=${Uri.encodeQueryComponent(id)}&view=${bundles ? 'bundles' : 'batches'}',
                  builder: (context, rows) {
                    if (rows.isEmpty) {
                      return StatePanel(
                        icon: Icons.inventory_2_outlined,
                        title: s.t(
                          'No stock records',
                          'स्टॉक का कोई रिकॉर्ड नहीं',
                        ),
                        text: s.t(
                          'This collection point has no records in this view.',
                          'इस संग्रह केंद्र के लिए यहाँ कोई रिकॉर्ड नहीं है।',
                        ),
                      );
                    }
                    return LayoutBuilder(
                      builder: (context, constraints) {
                        const gap = 12.0;
                        final width = constraints.maxWidth;
                        final cardWidth = width >= 720
                            ? (width - gap) / 2
                            : width;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final row in rows)
                              SizedBox(
                                width: cardWidth,
                                child: _StockCard(
                                  row: row,
                                  bundles: bundles,
                                  strings: s,
                                ),
                              ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StockCard extends StatelessWidget {
  const _StockCard({
    required this.row,
    required this.bundles,
    required this.strings,
  });
  final Json row;
  final bool bundles;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ReliefArt(ReliefIcon.hub, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.enumLabel(row['itemType']),
                        style: theme.textTheme.titleLarge,
                      ),
                      Text(
                        (row[bundles ? 'bundleId' : 'batchId'] ?? '')
                            .toString(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (bundles)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StatusChip(
                  '${row['quantity']} · ${s.hi ? s.enumLabel(row['status']) : label(row['status'])}',
                  icon: switch (row['status']) {
                    'AVAILABLE' => Icons.check_circle_outline,
                    'RESERVED' => Icons.bookmark_outline,
                    'IN_TRANSIT' => Icons.local_shipping_outlined,
                    'DELIVERED' => Icons.task_alt,
                    _ => Icons.info_outline,
                  },
                ),
              )
            else
              CustodyBar(batch: row, strings: s),
          ],
        ),
      ),
    );
  }
}

void _editPoint(
  BuildContext context,
  WidgetRef ref,
  AppStrings s, [
  Json? point,
]) {
  final editing = point != null;
  runAction(
    context,
    ref,
    title: editing
        ? s.t('Edit collection point', 'संग्रह केंद्र संपादित करें')
        : s.t('Create collection point', 'संग्रह केंद्र बनाएँ'),
    path: editing
        ? '/collection-points/${Uri.encodeComponent(point['pointId'].toString())}'
        : '/collection-points',
    method: editing ? 'PATCH' : 'POST',
    base: editing ? {'expectedVersion': point['version']} : {'open': true},
    fields: [
      FieldSpec(
        'name',
        s.t('Point name', 'केंद्र का नाम'),
        initial: point?['name']?.toString() ?? '',
      ),
      FieldSpec(
        'address',
        s.t('Address', 'पता'),
        initial: point?['address']?.toString() ?? '',
      ),
      FieldSpec(
        'hours',
        s.t('Opening hours', 'खुलने का समय'),
        initial: point?['hours']?.toString() ?? '',
        optional: true,
        includeEmpty: editing,
      ),
      FieldSpec(
        'lat',
        s.t('Latitude (optional)', 'अक्षांश (वैकल्पिक)'),
        initial: point?['lat']?.toString() ?? '',
        decimal: true,
        optional: true,
        includeEmpty: editing,
      ),
      FieldSpec(
        'lng',
        s.t('Longitude (optional)', 'देशांतर (वैकल्पिक)'),
        initial: point?['lng']?.toString() ?? '',
        decimal: true,
        optional: true,
        includeEmpty: editing,
      ),
      if (editing)
        FieldSpec(
          'open',
          s.t('Status', 'स्थिति'),
          initial: point['open'] == true ? 'Open' : 'Closed',
          choices: const ['Open', 'Closed'],
        ),
    ],
    transform: editing
        ? (body) =>
              validateCoordinatePair({...body, 'open': body['open'] == 'Open'})
        : validateCoordinatePair,
  );
}

void _addDonation(
  BuildContext context,
  WidgetRef ref,
  AppStrings s,
  String id,
) {
  runAction(
    context,
    ref,
    title: s.t('Add donation', 'दान जोड़ें'),
    path: '/inventory/donations',
    base: {'pointId': id},
    fields: [
      FieldSpec(
        'itemType',
        s.t('Item', 'सामग्री'),
        choices: const ['BLANKET', 'JACKET'],
      ),
      FieldSpec('quantity', s.t('Total quantity', 'कुल मात्रा'), number: true),
      FieldSpec(
        'sizes',
        s.t('Bundle sizes, comma separated', 'बंडल के आकार, कॉमा से अलग करें'),
      ),
      FieldSpec(
        'notes',
        s.t('Notes', 'टिप्पणियाँ'),
        optional: true,
        multiline: true,
      ),
    ],
    transform: (body) {
      final sizes = body['sizes']
          .toString()
          .split(',')
          .map((size) => int.parse(size.trim()))
          .toList();
      if (sizes.any((size) => size <= 0) ||
          sizes.fold<int>(0, (sum, size) => sum + size) != body['quantity']) {
        throw const FormatException();
      }
      return {
        'pointId': id,
        'itemType': body['itemType'],
        'quantity': body['quantity'],
        'bundleSizes': sizes,
        if (body['notes'] != null) 'notes': body['notes'],
      };
    },
  );
}

class CoordinatorOverview extends StatelessWidget {
  const CoordinatorOverview({super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const PageHeading(
        eyebrow: 'Coordinator workspace',
        title: 'Operations overview',
        subtitle:
            'South Delhi winter relief · Collection and shelter directory',
      ),
      const SizedBox(height: 20),
      CatalogView(
        path: '/collection-points',
        builder: (context, points) => Card(
          child: ListTile(
            leading: Icon(
              Icons.warehouse_outlined,
              color: primaryAccent(context),
            ),
            title: Text('${points.length} collection points'),
            subtitle: const Text('Authorized workspace directory'),
          ),
        ),
      ),
      CatalogView(
        path: '/shelters',
        builder: (context, shelters) => Card(
          child: ListTile(
            leading: Icon(
              Icons.home_work_outlined,
              color: primaryAccent(context),
            ),
            title: Text('${shelters.length} shelters'),
            subtitle: const Text('Authorized workspace directory'),
          ),
        ),
      ),
    ],
  );
}
