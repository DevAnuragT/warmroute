import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/async_view.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/catalog.dart';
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
            'Inspect collection-point stock and its custody breakdown.',
            'संग्रह केंद्र का स्टॉक और उसका कस्टडी विवरण देखें।',
          ),
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: offline
                ? null
                : () => runAction(
                    context,
                    ref,
                    title: 'Create collection point',
                    path: '/collection-points',
                    base: {'open': true},
                    fields: const [
                      FieldSpec('name', 'Point name'),
                      FieldSpec('address', 'Address'),
                      FieldSpec('hours', 'Opening hours', optional: true),
                      FieldSpec(
                        'lat',
                        'Latitude (optional)',
                        decimal: true,
                        optional: true,
                      ),
                      FieldSpec(
                        'lng',
                        'Longitude (optional)',
                        decimal: true,
                        optional: true,
                      ),
                    ],
                    transform: validateCoordinatePair,
                  ),
            icon: const Icon(Icons.add),
            label: const Text('Add collection point'),
          ),
        ),
        const SizedBox(height: 12),
        CatalogView(
          path: '/collection-points',
          builder: (context, points) {
            if (points.isEmpty) {
              return const StatePanel(
                icon: Icons.location_off_outlined,
                title: 'No collection points',
                text:
                    'Collection points will appear when added to the workspace.',
              );
            }
            final id = points.any((p) => p['pointId'] == selected)
                ? selected!
                : points.first['pointId'].toString();
            final point = points.firstWhere((p) => p['pointId'] == id);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: id,
                  decoration: const InputDecoration(
                    labelText: 'Collection point',
                  ),
                  items: [
                    for (final p in points)
                      DropdownMenuItem(
                        value: p['pointId'].toString(),
                        child: Text(p['name'].toString()),
                      ),
                  ],
                  onChanged: (v) => setState(() => selected = v),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => runAction(
                        context,
                        ref,
                        title: 'Edit collection point',
                        path: '/collection-points/${Uri.encodeComponent(id)}',
                        method: 'PATCH',
                        base: {'expectedVersion': point['version']},
                        fields: [
                          FieldSpec(
                            'name',
                            'Point name',
                            initial: point['name'].toString(),
                          ),
                          FieldSpec(
                            'address',
                            'Address',
                            initial: point['address'].toString(),
                          ),
                          FieldSpec(
                            'hours',
                            'Opening hours',
                            initial: point['hours']?.toString() ?? '',
                            optional: true,
                            includeEmpty: true,
                          ),
                          FieldSpec(
                            'lat',
                            'Latitude (optional)',
                            initial: point['lat']?.toString() ?? '',
                            decimal: true,
                            optional: true,
                            includeEmpty: true,
                          ),
                          FieldSpec(
                            'lng',
                            'Longitude (optional)',
                            initial: point['lng']?.toString() ?? '',
                            decimal: true,
                            optional: true,
                            includeEmpty: true,
                          ),
                          FieldSpec(
                            'open',
                            'Status',
                            initial: point['open'] == true ? 'Open' : 'Closed',
                            choices: const ['Open', 'Closed'],
                          ),
                        ],
                        transform: (b) => validateCoordinatePair({
                          ...b,
                          'open': b['open'] == 'Open',
                        }),
                      ),
                      child: const Text('Edit point'),
                    ),
                    FilledButton(
                      onPressed: point['open'] != true
                          ? null
                          : () => runAction(
                              context,
                              ref,
                              title: 'Add donation',
                              path: '/inventory/donations',
                              base: {'pointId': id},
                              fields: const [
                                FieldSpec(
                                  'itemType',
                                  'Item',
                                  choices: ['BLANKET', 'JACKET'],
                                ),
                                FieldSpec(
                                  'quantity',
                                  'Total quantity',
                                  number: true,
                                ),
                                FieldSpec(
                                  'sizes',
                                  'Bundle sizes, comma separated',
                                ),
                                FieldSpec(
                                  'notes',
                                  'Notes',
                                  optional: true,
                                  multiline: true,
                                ),
                              ],
                              transform: (b) {
                                final sizes = b['sizes']
                                    .toString()
                                    .split(',')
                                    .map((s) => int.parse(s.trim()))
                                    .toList();
                                if (sizes.any((s) => s <= 0) ||
                                    sizes.fold<int>(0, (a, n) => a + n) !=
                                        b['quantity']) {
                                  throw const FormatException();
                                }
                                return {
                                  'pointId': id,
                                  'itemType': b['itemType'],
                                  'quantity': b['quantity'],
                                  'bundleSizes': sizes,
                                  if (b['notes'] != null) 'notes': b['notes'],
                                };
                              },
                            ),
                      child: const Text('Add donation'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Batches')),
                    ButtonSegment(value: true, label: Text('Bundles')),
                  ],
                  selected: {bundles},
                  onSelectionChanged: (s) => setState(() => bundles = s.first),
                ),
                const SizedBox(height: 12),
                CatalogView(
                  path:
                      '/inventory?pointId=${Uri.encodeQueryComponent(id)}&view=${bundles ? 'bundles' : 'batches'}',
                  builder: (context, rows) {
                    if (rows.isEmpty) {
                      return const StatePanel(
                        icon: Icons.inventory_2_outlined,
                        title: 'No stock records',
                        text:
                            'This collection point has no records in this view.',
                      );
                    }
                    return Column(
                      children: [
                        for (final row in rows)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    label(row['itemType']),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  Text(
                                    (row[bundles ? 'bundleId' : 'batchId'] ??
                                            '')
                                        .toString(),
                                    style: TextStyle(
                                      color: mutedColor(context),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  if (bundles)
                                    StatusChip(
                                      '${row['quantity']} · ${label(row['status'])}',
                                    )
                                  else
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 8,
                                      children: [
                                        for (final entry in const {
                                          'available': 'Available',
                                          'reserved': 'Reserved',
                                          'inTransit': 'In transit',
                                          'delivered': 'Delivered',
                                        }.entries)
                                          Text(
                                            '${entry.value} · ${row[entry.key]}',
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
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
