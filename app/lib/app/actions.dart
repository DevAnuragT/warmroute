import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import '../core/pending_provider.dart';
import '../core/pending_writes.dart';
import '../core/preferences.dart';

class FieldSpec {
  final String key, label;
  final String initial;
  final List<String>? choices;
  final bool number, decimal, optional, multiline, includeEmpty;
  const FieldSpec(
    this.key,
    this.label, {
    this.initial = '',
    this.choices,
    this.number = false,
    this.decimal = false,
    this.optional = false,
    this.multiline = false,
    this.includeEmpty = false,
  });
}

Json validateCoordinatePair(Json body) {
  final hasLat = body.containsKey('lat');
  final hasLng = body.containsKey('lng');
  if (hasLat != hasLng) throw const FormatException();
  final lat = body['lat'];
  final lng = body['lng'];
  if ((lat == null) != (lng == null)) throw const FormatException();
  if (lat is num && (lat < -90 || lat > 90)) throw const FormatException();
  if (lng is num && (lng < -180 || lng > 180)) throw const FormatException();
  return body;
}

Future<Json?> runAction(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String path,
  String method = 'POST',
  Json base = const {},
  List<FieldSpec> fields = const [],
  Json Function(Json)? transform,
  String? description,
  PendingWrite? resume,
}) async {
  late final PendingWrites writes;
  try {
    writes = ref.read(pendingWritesProvider);
  } on PendingStorageFailure catch (e) {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(e.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
    return null;
  }
  if (!context.mounted) return null;
  final result = await showDialog<Json>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ActionDialog(
      writes: writes,
      title: title,
      path: path,
      method: method,
      base: base,
      fields: fields,
      transform: transform,
      description: description,
      resume: resume,
    ),
  );
  if (!context.mounted) return result;
  final s = ref.read(preferencesProvider).strings;
  if (result != null) {
    ref.invalidate(catalogProvider);
    ref.invalidate(resourceProvider);
    ref.invalidate(pendingListProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(s.requestConfirmed)));
    }
  } else {
    // A closed dialog may follow a version conflict.
    ref.invalidate(catalogProvider);
    ref.invalidate(resourceProvider);
    ref.invalidate(pendingListProvider);
  }
  return result;
}

class _ActionDialog extends StatefulWidget {
  final PendingWrites writes;
  final String title, path, method;
  final Json base;
  final List<FieldSpec> fields;
  final Json Function(Json)? transform;
  final String? description;
  final PendingWrite? resume;
  const _ActionDialog({
    required this.writes,
    required this.title,
    required this.path,
    required this.method,
    required this.base,
    required this.fields,
    this.transform,
    this.description,
    this.resume,
  });
  @override
  State<_ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<_ActionDialog> {
  final form = GlobalKey<FormState>();
  final keyValue = ApiClient.requestKey();
  PendingWrite? existing;
  bool loading = true;
  String? storageError;
  late final Map<String, TextEditingController> controllers = {
    for (final f in widget.fields)
      f.key: TextEditingController(
        text: f.initial.isNotEmpty ? f.initial : f.choices?.first ?? '',
      ),
  };
  bool busy = false;
  bool verified = false;
  bool get requiresVerification =>
      widget.title.startsWith('Confirm physical') ||
      widget.title == 'Request receipt' ||
      widget.title == 'Confirm physical receipt' ||
      widget.title == 'Resolve receipt';
  Json? payload;
  String? error;
  bool conflict = false;
  @override
  void initState() {
    super.initState();
    loadPending();
  }

  Future<void> loadPending() async {
    try {
      final found = await widget.writes.lookup(widget.method, widget.path);
      if (!mounted) return;
      setState(() {
        if (widget.resume != null && found?.key != widget.resume!.key) {
          loading = false;
          storageError =
              'This pending request is no longer available. Refresh the list.';
          return;
        }
        existing = found;
        if (found != null) {
          payload = found.body;
          verified = true;
        }
        loading = false;
        storageError = null;
      });
    } on PendingStorageFailure catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          storageError = e.toString();
        });
      }
    }
  }

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (payload == null) {
      if (!(form.currentState?.validate() ?? false)) return;
      final body = Json.of(widget.base);
      for (final f in widget.fields) {
        final value = controllers[f.key]!.text.trim();
        if (value.isEmpty && f.optional && !f.includeEmpty) continue;
        if (f.decimal) {
          body[f.key] = value.isEmpty ? null : double.parse(value);
        } else {
          body[f.key] = f.number ? int.parse(value) : value;
        }
      }
      try {
        payload = widget.transform?.call(body) ?? body;
      } catch (_) {
        setState(() => error = 'Check the entered quantities and try again.');
        return;
      }
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final entry =
          existing ??
          PendingWrite(
            widget.path,
            widget.method,
            keyValue,
            widget.title,
            payload!,
          );
      final result = await widget.writes.send(entry);
      if (mounted) Navigator.of(context).pop(result);
    } on PendingStorageFailure catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          storageError = e.toString();
        });
      }
    } on ApiFailure catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        conflict = e.status == 400 || e.status == 409 || e.status == 422;
        error = conflict
            ? '${e.message} Refresh the record before trying again.'
            : '${e.message} Retry sends the same request.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: Theme.of(context).textTheme.titleLarge,
      title: Text(existing == null ? widget.title : 'Review pending request'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (loading) const LinearProgressIndicator(),
                if (storageError != null) Text(storageError!),
                if (existing != null) ...[
                  Text(
                    'An earlier request has an unknown outcome. Retry its original payload and request key to confirm the result.',
                  ),
                  Text(
                    existing!.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(existing!.body),
                  ),
                ],
                if (existing == null && widget.description != null)
                  Text(widget.description!),
                if (existing == null &&
                    widget.fields.isEmpty &&
                    widget.description == null)
                  const Text('Confirm this action to continue.'),
                if (existing == null)
                  for (final f in widget.fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: f.choices != null
                          ? DropdownButtonFormField<String>(
                              initialValue: controllers[f.key]!.text,
                              decoration: InputDecoration(labelText: f.label),
                              items: [
                                for (final choice in f.choices!)
                                  DropdownMenuItem(
                                    value: choice,
                                    child: Text(
                                      choice.isNotEmpty &&
                                              choice == choice.toUpperCase()
                                          ? choice[0] +
                                                choice
                                                    .substring(1)
                                                    .toLowerCase()
                                                    .replaceAll('_', ' ')
                                          : choice,
                                    ),
                                  ),
                              ],
                              onChanged: payload != null
                                  ? null
                                  : (v) => controllers[f.key]!.text = v!,
                            )
                          : TextFormField(
                              controller: controllers[f.key],
                              enabled: payload == null,
                              keyboardType: f.number || f.decimal
                                  ? TextInputType.numberWithOptions(
                                      decimal: f.decimal,
                                      signed: f.decimal,
                                    )
                                  : TextInputType.text,
                              maxLines: f.multiline ? 3 : 1,
                              decoration: InputDecoration(labelText: f.label),
                              validator: (v) {
                                final text = v?.trim() ?? '';
                                if (text.isEmpty && f.optional) return null;
                                if (text.isEmpty) return 'Required';
                                if (f.decimal &&
                                    double.tryParse(text) == null) {
                                  return 'Enter a valid decimal coordinate';
                                }
                                if (f.number &&
                                    (int.tryParse(text) == null ||
                                        int.parse(text) < 0)) {
                                  return 'Enter a nonnegative whole number';
                                }
                                return null;
                              },
                            ),
                    ),
                if (requiresVerification && existing == null)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: verified,
                    onChanged: payload != null
                        ? null
                        : (v) => setState(() => verified = v ?? false),
                    title: const Text(
                      'I verified the physical handover or its absence.',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (!conflict)
          FilledButton(
            onPressed:
                busy ||
                    loading ||
                    storageError != null ||
                    (requiresVerification && !verified)
                ? null
                : submit,
            child: Text(
              busy
                  ? 'Working…'
                  : payload == null
                  ? 'Confirm'
                  : 'Retry',
            ),
          ),
      ],
    ),
  );
}
