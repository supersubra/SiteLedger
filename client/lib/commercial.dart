import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

/// Fixed-point parsing keeps quantities, rates and GST out of binary floats.
int commercialFixed(String value, int places) {
  final text = value.trim();
  if (!RegExp('^\\d{1,12}(\\.\\d{1,$places})?\$').hasMatch(text)) {
    throw FormatException('Enter a number with up to $places decimal places.');
  }
  final parts = text.split('.');
  return int.parse(parts.first) * (places == 3 ? 1000 : 100) +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(places, '0')));
}

String commercialDecimal(int value, int places) {
  final scale = places == 3 ? 1000 : 100;
  return '${value ~/ scale}.${(value % scale).toString().padLeft(places, '0')}';
}

class CommercialScreen extends StatefulWidget {
  const CommercialScreen({
    super.key,
    required this.request,
    required this.role,
    required this.projects,
    this.initialProject,
  });
  final OfficeRequest request;
  final String role;
  final List<String> projects;
  final String? initialProject;
  @override
  State<CommercialScreen> createState() => _CommercialScreenState();
}

class _CommercialScreenState extends State<CommercialScreen> {
  String? project;
  Json? data;
  bool busy = false;
  String message = '';
  final description = TextEditingController();
  final reason = TextEditingController();
  final List<Json> lines = [];
  final Set<int> incorporated = {};
  int? baseRevisionId;
  Json? pendingBody;
  String? pendingPath;
  bool get office => widget.role == 'headoffice';
  List<Json> get quotations => List<Json>.from(data?['quotations'] ?? []);
  List<Json> get variations => List<Json>.from(data?['variations'] ?? []);
  List<Json> get packages => List<Json>.from(data?['packages'] ?? []);
  List<Json> get leaves =>
      packages.where((p) => p['level'] == data?['breakdown_depth']).toList();
  Json? get active =>
      quotations.where((q) => q['status'] == 'Approved').firstOrNull;
  @override
  void initState() {
    super.initState();
    project = widget.projects.contains(widget.initialProject)
        ? widget.initialProject
        : widget.projects.firstOrNull;
    if (project != null) run(load);
  }

  @override
  void dispose() {
    description.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await task();
    } catch (error) {
      if (error is LedgerApiException &&
          [401, 403, 404].contains(error.statusCode)) {
        data = null;
      }
      message = error.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    if (!mounted) return;
    // Never retain historical server rates after a failed live permission check.
    setState(() => data = null);
    final result = await widget.request(
      Uri(
        path: 'commercial',
        queryParameters: {'project': project!},
      ).toString(),
    );
    if (mounted) data = Json.from(result);
  }

  void resetEditor() {
    lines.clear();
    incorporated.clear();
    description.clear();
    baseRevisionId = null;
  }

  void startRevision() {
    final approved = active;
    if (approved == null) return;
    setState(() {
      resetEditor();
      baseRevisionId = approved['id'];
      lines.addAll(List<Json>.from(approved['lines']).map((l) => Json.from(l)));
      incorporated.addAll(
        List<int>.from(approved['incorporated_variation_ids']),
      );
    });
  }

  String packageName(dynamic id) {
    final node = packages.where((p) => p['id'] == id).firstOrNull;
    return node == null ? 'Leaf $id' : '${node['name']} (#$id)';
  }

  BigInt lineValue(Json line) =>
      BigInt.from(line['quantity_milli'] as int) *
      BigInt.from(line['rate_paise'] as int) ~/
      BigInt.from(1000);
  String moneyValue(BigInt value) =>
      '₹${value ~/ BigInt.from(100)}.${(value % BigInt.from(100)).toString().padLeft(2, '0')}';
  String totalValue(List<Json> values) => moneyValue(
    values.fold<BigInt>(BigInt.zero, (total, line) => total + lineValue(line)),
  );
  String lineSummary(Json line) =>
      '${commercialDecimal(line['quantity_milli'] as int, 3)} ${line['unit']} × '
      '₹${commercialDecimal(line['rate_paise'] as int, 2)} · ${line['cost_head']}\n'
      'Value ${moneyValue(lineValue(line))} before GST\n'
      'GST ${commercialDecimal(line['gst_basis_points'] as int, 2)}% (metadata)'
      '${line['source_variation_id'] == null ? '' : ' · Variation #${line['source_variation_id']}'}';

  Future<void> editLine([int? index]) async {
    final existing = index == null ? null : lines[index];
    int? packageId = existing?['package_id'] ?? leaves.firstOrNull?['id'];
    String head = existing?['cost_head'] ?? 'Material';
    final fields = <String, TextEditingController>{
      'Line description': TextEditingController(
        text: existing?['description'] ?? '',
      ),
      'Unit': TextEditingController(text: existing?['unit'] ?? ''),
      'Quantity (up to 3 decimals)': TextEditingController(
        text: existing == null
            ? ''
            : commercialDecimal(existing['quantity_milli'], 3),
      ),
      'Rate (₹)': TextEditingController(
        text: existing == null
            ? ''
            : commercialDecimal(existing['rate_paise'], 2),
      ),
      'GST metadata (%)': TextEditingController(
        text: existing == null
            ? '18.00'
            : commercialDecimal(existing['gst_basis_points'], 2),
      ),
    };
    String error = '';
    final result = await showDialog<Json>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            index == null ? 'Add commercial line' : 'Edit commercial line',
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: packageId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Work leaf'),
                    items: [
                      for (final p in leaves)
                        DropdownMenuItem(
                          value: p['id'] as int,
                          child: Text(packageName(p['id'])),
                        ),
                    ],
                    onChanged: existing != null && baseRevisionId != null
                        ? null
                        : (v) => packageId = v,
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: head,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Cost head'),
                    items: [
                      for (final h in [
                        'Material',
                        'Direct labor',
                        'Subcontract labor',
                      ])
                        DropdownMenuItem(value: h, child: Text(h)),
                    ],
                    onChanged: existing != null && baseRevisionId != null
                        ? null
                        : (v) => head = v!,
                  ),
                  for (final entry in fields.entries)
                    TextField(
                      controller: entry.value,
                      enabled:
                          !(baseRevisionId != null &&
                              existing != null &&
                              entry.key == 'Unit'),
                      maxLength: entry.key == 'Line description' ? 500 : 30,
                      decoration: InputDecoration(labelText: entry.key),
                    ),
                  const Text(
                    'GST is recorded only. Tax totals and rounding policy are not applied.',
                  ),
                  if (error.isNotEmpty) Text(error),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final qty = commercialFixed(
                    fields['Quantity (up to 3 decimals)']!.text,
                    3,
                  );
                  final price = commercialFixed(fields['Rate (₹)']!.text, 2);
                  final tax = commercialFixed(
                    fields['GST metadata (%)']!.text,
                    2,
                  );
                  final detail = fields['Line description']!.text.trim(),
                      unit = fields['Unit']!.text.trim();
                  if (packageId == null ||
                      detail.isEmpty ||
                      unit.isEmpty ||
                      qty <= 0 ||
                      tax > 10000) {
                    throw const FormatException(
                      'Select a leaf, description, unit, positive quantity and GST from 0 to 100%.',
                    );
                  }
                  if (baseRevisionId != null &&
                      existing != null &&
                      qty >
                          (List<Json>.from(active!['lines']).firstWhere(
                                (l) =>
                                    l['package_id'] == existing['package_id'] &&
                                    l['cost_head'] == existing['cost_head'] &&
                                    l['unit'] == existing['unit'] &&
                                    l['source_variation_id'] == null,
                              )['quantity_milli']
                              as int)) {
                    throw const FormatException(
                      'Extra quantity requires an approved variation.',
                    );
                  }
                  final product = BigInt.from(qty) * BigInt.from(price);
                  final maximum = BigInt.from(9000000000000000);
                  if (BigInt.from(qty) > maximum ||
                      BigInt.from(price) > maximum ||
                      product ~/ BigInt.from(1000) > maximum) {
                    throw const FormatException(
                      'Quantity, rate or line value exceeds the supported limit.',
                    );
                  }
                  if (product % BigInt.from(1000) != BigInt.zero) {
                    throw const FormatException(
                      'Fractional paise require a rounding policy. Adjust quantity or rate.',
                    );
                  }
                  Navigator.pop(ctx, <String, dynamic>{
                    'package_id': packageId,
                    'description': detail,
                    'cost_head': head,
                    'unit': unit,
                    'quantity_milli': qty,
                    'rate_paise': price,
                    'gst_basis_points': tax,
                    'source_variation_id': existing?['source_variation_id'],
                  });
                } catch (e) {
                  update(() => error = e.toString());
                }
              },
              child: const Text('Save line'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) {
      setState(() {
        if (index == null) {
          lines.add(result);
        } else {
          lines[index] = result;
        }
      });
    }
    // The dialog's fields remain mounted until its exit animation has completed.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final controller in fields.values) {
      controller.dispose();
    }
  }

  void incorporate(Json variation, bool selected) {
    final id = variation['id'] as int;
    setState(() {
      if (selected) {
        incorporated.add(id);
        lines.addAll(
          List<Json>.from(variation['lines'])
              .map((l) => {...l, 'source_variation_id': id}),
        );
      } else {
        incorporated.remove(id);
        lines.removeWhere((l) => l['source_variation_id'] == id);
      }
    });
  }

  Future<void> create() async {
    if (pendingBody == null) {
      if (description.text.trim().isEmpty || lines.isEmpty) {
        throw const FormatException(
          'Enter a description and at least one line.',
        );
      }
      final total = lines.fold<BigInt>(
        BigInt.zero,
        (value, line) => value + lineValue(line),
      );
      if (total > BigInt.from(9000000000000000)) {
        throw const FormatException(
          'Document value exceeds the supported limit.',
        );
      }
      pendingPath = office ? 'commercial/quotations' : 'commercial/variations';
      pendingBody = {
        'client_id': const Uuid().v4(),
        'project': project,
        'description': description.text.trim(),
        'lines': lines
            .map(
              (line) => <String, dynamic>{
                for (final key in [
                  'package_id',
                  'description',
                  'cost_head',
                  'unit',
                  'quantity_milli',
                  'rate_paise',
                  'gst_basis_points',
                ])
                  key: line[key],
                if (office) 'source_variation_id': line['source_variation_id'],
              },
            )
            .toList(),
        if (office) 'base_revision_id': baseRevisionId,
        if (office) 'incorporated_variation_ids': incorporated.toList()..sort(),
      };
    }
    try {
      await widget.request(pendingPath!, pendingBody);
    } on LedgerApiException catch (error) {
      if (error.statusCode >= 400 && error.statusCode < 500) {
        pendingBody = null;
        pendingPath = null;
      }
      rethrow;
    }
    if (!mounted) return;
    pendingBody = null;
    pendingPath = null;
    resetEditor();
    await load();
    message = office
        ? 'Quotation snapshot saved.'
        : 'PM-approved variation sent to Head Office.';
  }

  Future<void> decide(String type, Json record, String action) async {
    if (action == 'Reject' && reason.text.trim().isEmpty) {
      throw const FormatException(
        'Enter a reason before rejecting a variation.',
      );
    }
    await widget.request('commercial/$type/${record['id']}/decision', {
      'action': action,
      if (type == 'variations') 'reason': reason.text.trim(),
    });
    if (!mounted) return;
    await load();
    if (!mounted) return;
    reason.clear();
    message = '$action recorded.';
  }

  Widget history(String type, Json record) => Card(
    child: ExpansionTile(
      title: Text(
        type == 'quotations'
            ? 'Quotation revision ${record['revision']} · ${record['status']}'
            : 'Variation #${record['id']} · ${record['status']}',
      ),
      subtitle: Text(
        '${record['description'] ?? ''}\n${totalValue(List<Json>.from(record['lines']))} before GST',
      ),
      children: [
        for (final line in List<Json>.from(record['lines']))
          ListTile(
            title: Text(
              '${packageName(line['package_id'])} · ${line['description']}',
            ),
            subtitle: Text(lineSummary(line)),
          ),
        for (final event in List<Json>.from(record['events'] ?? []))
          ListTile(
            dense: true,
            title: Text('${event['actor']} · ${event['action']}'),
            subtitle: Text(
              '${event['at']} UTC${event['reason'] == null ? '' : ' · ${event['reason']}'}',
            ),
          ),
        if (office &&
            type == 'quotations' &&
            ['Draft', 'Submitted'].contains(record['status']))
          TextButton(
            onPressed: busy
                ? null
                : () => run(
                    () => decide(
                      type,
                      record,
                      record['status'] == 'Draft' ? 'Submit' : 'Approve',
                    ),
                  ),
            child: Text(
              record['status'] == 'Draft'
                  ? 'Submit quotation #${record['id']}'
                  : 'Approve quotation #${record['id']}',
            ),
          ),
        if (office &&
            type == 'variations' &&
            record['status'] == 'PendingHO') ...[
          TextButton(
            onPressed: busy
                ? null
                : () => run(() => decide(type, record, 'Approve')),
            child: Text('Approve variation #${record['id']}'),
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => run(() => decide(type, record, 'Reject')),
            child: Text('Reject variation #${record['id']}'),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final editing = !busy && pendingBody == null && data != null;
    final prior = List<int>.from(active?['incorporated_variation_ids'] ?? []);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quotations and variations'),
        actions: [
          IconButton(
            tooltip: 'Refresh commercial data',
            onPressed: busy || project == null ? null : () => run(load),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (widget.projects.isEmpty) const Text('No assigned projects.'),
              if (widget.projects.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: project,
                  key: ValueKey(project),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Commercial project',
                  ),
                  items: [
                    for (final p in widget.projects)
                      DropdownMenuItem(value: p, child: Text(p)),
                  ],
                  onChanged: busy || pendingBody != null
                      ? null
                      : (value) => run(() async {
                          project = value;
                          resetEditor();
                          await load();
                        }),
                ),
              if (busy) const LinearProgressIndicator(),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(message),
                ),
              if (pendingBody != null) ...[
                const Text(
                  'Submission acknowledgment is pending. Retry sends the same saved content and identifier.',
                ),
                FilledButton(
                  onPressed: busy ? null : () => run(create),
                  child: const Text('Retry saved submission'),
                ),
              ],
              if (data != null) ...[
                const SizedBox(height: 16),
                const Text(
                  'Commercial values are before GST. No spending ceiling, tax total or retention is enforced.',
                ),
                Text(
                  'Current approved entitlement',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  'Total ${totalValue(List<Json>.from(data!['entitlements']))} before GST',
                ),
                if ((data!['entitlements'] as List).isEmpty)
                  const Text('No approved entitlement yet.'),
                for (final line in List<Json>.from(data!['entitlements']))
                  ListTile(
                    title: Text(packageName(line['package_id'])),
                    subtitle: Text(lineSummary(line)),
                  ),
                const Divider(),
                Text(
                  office
                      ? (baseRevisionId == null
                            ? (active == null
                                  ? 'New original quotation'
                                  : 'Prepare next quotation revision')
                            : 'New revision of quotation #$baseRevisionId')
                      : 'Propose extra work (PM approval)',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (office && active != null)
                  FilledButton(
                    onPressed: editing ? startRevision : null,
                    child: Text(
                      baseRevisionId == null
                          ? 'Prepare revision from approved quotation'
                          : 'Restart from current approved quotation',
                    ),
                  ),
                TextField(
                  controller: description,
                  enabled: editing,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Commercial description',
                  ),
                ),
                for (final (i, line) in lines.indexed)
                  Card(
                    child: ListTile(
                      title: Text(
                        '${packageName(line['package_id'])} · ${line['description']}',
                      ),
                      subtitle: Text(lineSummary(line)),
                      trailing: Wrap(
                        children: [
                          if (line['source_variation_id'] == null)
                            IconButton(
                              tooltip: 'Edit line ${i + 1}',
                              onPressed: editing ? () => editLine(i) : null,
                              icon: const Icon(Icons.edit),
                            ),
                          if (baseRevisionId == null)
                            IconButton(
                              tooltip: 'Remove line ${i + 1}',
                              onPressed: editing
                                  ? () => setState(() => lines.removeAt(i))
                                  : null,
                              icon: const Icon(Icons.delete_outline),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (lines.isNotEmpty)
                  Text('Draft total ${totalValue(lines)} before GST'),
                if (leaves.isEmpty)
                  const Text(
                    'Head Office must add work leaves before commercial lines can be entered.',
                  ),
                if (baseRevisionId == null && (!office || active == null))
                  TextButton(
                    onPressed: editing && leaves.isNotEmpty
                        ? () => editLine()
                        : null,
                    child: const Text('Add line'),
                  ),
                if (office && baseRevisionId != null) ...[
                  const Text(
                    'Incorporate approved variations (each quantity is included once):',
                  ),
                  for (final v in variations.where(
                    (v) => v['status'] == 'Approved',
                  ))
                    CheckboxListTile(
                      title: Text(
                        'Variation #${v['id']} · ${v['description']}',
                      ),
                      value: incorporated.contains(v['id']),
                      onChanged: !editing || prior.contains(v['id'])
                          ? null
                          : (value) => incorporate(v, value!),
                    ),
                ],
                FilledButton(
                  onPressed:
                      editing &&
                          lines.isNotEmpty &&
                          (!office || active == null || baseRevisionId != null)
                      ? () => run(create)
                      : null,
                  child: Text(
                    office
                        ? 'Save quotation snapshot'
                        : 'Approve as PM and send to Head Office',
                  ),
                ),
                const Divider(),
                Text(
                  'Quotation history',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final record in quotations) history('quotations', record),
                Text(
                  'Variation history',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (office)
                  TextField(
                    controller: reason,
                    enabled: !busy,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      labelText: 'Variation rejection reason',
                    ),
                  ),
                for (final record in variations) history('variations', record),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
