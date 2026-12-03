import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

class CustomerMeasurementsScreen extends StatefulWidget {
  const CustomerMeasurementsScreen({
    super.key,
    required this.request,
    required this.account,
    required this.role,
    required this.project,
    required this.building,
  });

  final OfficeRequest request;
  final String account, role, project, building;

  @override
  State<CustomerMeasurementsScreen> createState() =>
      _CustomerMeasurementsScreenState();
}

class _CustomerMeasurementsScreenState
    extends State<CustomerMeasurementsScreen> {
  Json? data;
  String message = '';
  bool busy = false;
  int generation = 0;
  String? entitlementKey;
  int? measurementId;
  int? fieldMeasurementId;
  final cumulative = TextEditingController();
  final measuredOn = TextEditingController(text: today());
  final workReference = TextEditingController();
  final note = TextEditingController();
  final reason = TextEditingController();
  final Map<String, ({String content, Json body})> attempts = {};

  static String today() => DateTime.now().toIso8601String().substring(0, 10);
  bool get commercial => ['headoffice', 'pm'].contains(widget.role);
  bool get allowed =>
      commercial || ['supervisor', 'siteengineer'].contains(widget.role);
  List<Json> get awaitingEngineer =>
      rows('field_measurements')
          .where((m) => m['status'] == 'Awaiting engineer')
          .toList();
  Json? get selectedFieldMeasurement =>
      awaitingEngineer.where((m) => m['id'] == fieldMeasurementId).firstOrNull;
  List<TextEditingController> get fields => [
    cumulative,
    measuredOn,
    workReference,
    note,
    reason,
  ];
  List<Json> rows(String key) => List<Json>.from(data?[key] ?? []);
  String lineKey(Json line) => jsonEncode([
    line['package_id'],
    line['cost_head'],
    line['unit'],
    line['source_variation_id'],
  ]);
  String selectionKey(Json line) =>
      '${lineKey(line)}:${line['source_quotation_id']}';
  List<Json> get pending => rows('measurements')
      .where(
        (m) =>
            m['status'] == 'Pending' &&
            !rows('decisions').any((d) => d['measurement_id'] == m['id']) &&
            !rows('certifications').any((c) => c['measurement_id'] == m['id']),
      )
      .toList();
  List<Json> get measurable => rows('entitlements')
      .where(
        (line) =>
            !pending.any((m) => lineKey(m) == lineKey(line)) &&
            !awaitingEngineer.any((m) => lineKey(m) == lineKey(line)) &&
            (line['certified_quantity_milli'] as int) <
                (line['quantity_milli'] as int),
      )
      .toList();
  Json? get selectedLine => measurable
      .where((line) => selectionKey(line) == entitlementKey)
      .firstOrNull;
  Json? get selectedMeasurement =>
      pending.where((m) => m['id'] == measurementId).firstOrNull;

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void didUpdateWidget(covariant CustomerMeasurementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.role != widget.role ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building) {
      generation++;
      busy = false;
      data = null;
      message = '';
      entitlementKey = null;
      measurementId = null;
      fieldMeasurementId = null;
      attempts.clear();
      for (final field in fields) {
        field.clear();
      }
      measuredOn.text = today();
      run(load);
    }
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    final start = generation;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } catch (error) {
      if (!mounted || start != generation) return;
      if (error is LedgerApiException &&
          [401, 403, 404, 422].contains(error.statusCode)) {
        data = null;
      }
      message = error.toString();
    } finally {
      if (mounted && start == generation) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final start = generation;
    setState(() => data = null);
    if (!allowed) {
      message = 'Customer measurements require an assigned Supervisor, Site Engineer, PM or Head Office.';
      return;
    }
    final result = await widget.request(
      Uri(
        path: 'customer-measurements',
        queryParameters: {
          'project': widget.project,
          'building': widget.building,
        },
      ).toString(),
    );
    if (!mounted || start != generation) return;
    data = Json.from(result);
    if (!measurable.any((line) => selectionKey(line) == entitlementKey)) {
      entitlementKey = measurable.isEmpty
          ? null
          : selectionKey(measurable.first);
    }
    if (!pending.any((m) => m['id'] == measurementId)) {
      measurementId = pending.firstOrNull?['id'] as int?;
    }
    if (!awaitingEngineer.any((m) => m['id'] == fieldMeasurementId)) {
      fieldMeasurementId = awaitingEngineer.firstOrNull?['id'] as int?;
    }
  }

  String requiredText(TextEditingController field, String label) {
    final value = field.text.trim();
    if (value.isEmpty) throw FormatException('Enter $label.');
    return value;
  }

  int quantity() {
    final value = int.tryParse(cumulative.text.trim());
    if (value == null || value <= 0 || value > 9000000000000000) {
      throw const FormatException(
        'Enter a positive whole quantity in thousandths of a unit.',
      );
    }
    final line = selectedLine!;
    final previous = line['location_certified_quantity_milli'] as int;
    final available =
        (line['quantity_milli'] as int) -
        (line['certified_quantity_milli'] as int);
    if (value <= previous || value - previous > available) {
      throw const FormatException(
        'Cumulative quantity must exceed this building’s certified work and fit the remaining project entitlement.',
      );
    }
    return value;
  }

  String date() {
    final value = measuredOn.text.trim();
    final parsed = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Enter a valid date as YYYY-MM-DD.');
    }
    return value;
  }

  Future<void> save(String operation, Json content, String saved) async {
    final start = generation, fingerprint = jsonEncode(content);
    var attempt = attempts[operation];
    if (attempt == null || attempt.content != fingerprint) {
      attempt = (
        content: fingerprint,
        body: {'client_id': const Uuid().v4(), ...content},
      );
      attempts[operation] = attempt;
    }
    await widget.request(
      'customer-measurements/$operation',
      Json.from(attempt.body),
    );
    if (!mounted || start != generation) return;
    attempts.remove(operation);
    try {
      await load();
      if (mounted && start == generation) message = saved;
    } catch (error) {
      if (mounted && start == generation) {
        message = '$saved Live records unavailable: $error';
      }
    }
  }

  Future<void> measure() {
    final line = selectedLine!;
    return save(
      widget.role == 'supervisor' ? 'field-measurements' : 'measurements',
      {
        'project': widget.project,
        'building': widget.building,
        'package_id': line['package_id'],
        'cost_head': line['cost_head'],
        'unit': line['unit'],
        'source_variation_id': line['source_variation_id'],
        'source_quotation_id': line['source_quotation_id'],
        'cumulative_quantity_milli': quantity(),
        'measured_on': date(),
        'work_reference': requiredText(workReference, 'work reference'),
        'note': note.text.trim(),
      },
      widget.role == 'supervisor'
          ? 'Field measurement saved for Engineer check.'
          : 'Customer measurement saved for PM certification.',
    );
  }

  Future<void> decide(String action) => save(
    'decisions',
    {
      'project': widget.project,
      'building': widget.building,
      'measurement_id': measurementId,
      'action': action,
      'reason': action == 'Reject'
          ? requiredText(reason, 'rejection reason')
          : reason.text.trim(),
    },
    action == 'Certify'
        ? 'Customer work certified. No bill or cost posting created.'
        : 'Customer measurement rejected.',
  );

  Future<void> check(String action) => save(
    'field-checks',
    {
      'project': widget.project,
      'building': widget.building,
      'field_measurement_id': fieldMeasurementId,
      'action': action,
      'reason': action == 'Reject'
          ? requiredText(reason, 'Engineer rejection reason')
          : reason.text.trim(),
    },
    action == 'Submit'
        ? 'Field measurement submitted for independent PM certification.'
        : 'Field measurement rejected by Engineer.',
  );

  String quantityDetails(Json m) =>
      'Leaf #${m['package_id']} · ${m['description']} · ${source(m)}\n${m['measured_on']} · Cumulative ${qty(m['cumulative_quantity_milli'])} ${m['unit']}\n${m['work_reference']} · ${m['note']}\n${audit(m)}';

  String money(dynamic amount) {
    final p = amount as int? ?? 0;
    return '₹${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';
  }

  String qty(dynamic amount) {
    final q = amount as int? ?? 0;
    return '${q ~/ 1000}.${(q % 1000).toString().padLeft(3, '0')}';
  }

  String source(Json line) =>
      'Quotation #${line['source_quotation_id']} · ${line['source_variation_id'] == null ? 'Original line' : 'Variation #${line['source_variation_id']}'}';
  String label(Json line) =>
      'Leaf #${line['package_id']} · ${line['description']} · ${line['cost_head']} · ${line['unit']} · ${source(line)}';
  String audit(Json row) => '${row['created_by']} · ${row['created_at']}';
  Widget field(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: !busy,
    decoration: InputDecoration(labelText: label),
  );
  Widget button(
    String label,
    Future<void> Function() action, {
    bool enabled = true,
  }) => FilledButton(
    onPressed: !busy && enabled ? () => run(action) : null,
    child: Text(label),
  );
  Widget section(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          ...children,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Customer measurements and certification'),
      actions: [
        IconButton(
          tooltip: 'Refresh customer measurements',
          onPressed: busy ? null : () => run(load),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('${widget.project} · ${widget.building}'),
            const Text(
              'Online customer work records. Quantities are cumulative for this building; approved quantity ceilings apply across all buildings. Customer rates are independent of subcontract costs.',
            ),
            if (commercial)
              const Text(
                'Certified values are before tax and are not bills. GST, retention, rounding and bill calculations require approved policies. Certification creates no cost posting.',
              ),
            if (!commercial && allowed)
              const Text(
                'Quantity-only field workflow: Supervisor captures, Site Engineer checks and submits, then an independent PM certifies. Customer rates and values are restricted.',
              ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
            if (data == null && !busy)
              const Text('Live records unavailable. Refresh to continue.'),
            if (data != null && allowed) ...[
              section('Approved customer entitlement', [
                if (rows('entitlements').isEmpty)
                  const Text('No approved entitlement is available.'),
                for (final line in rows('entitlements'))
                  ListTile(
                    title: Text(label(line)),
                    subtitle: Text(
                      'Approved ${qty(line['quantity_milli'])} ${line['unit']}${commercial ? ' at ${money(line['rate_paise'])} / ${line['unit']}' : ''}\nProject certified ${qty(line['certified_quantity_milli'])} · This building ${qty(line['location_certified_quantity_milli'])}',
                    ),
                  ),
              ]),
              if (measurable.isNotEmpty &&
                  (commercial || widget.role == 'supervisor'))
                section('Record customer measurement', [
                  DropdownButtonFormField<String>(
                    key: ValueKey('entitlement-$entitlementKey'),
                    initialValue: entitlementKey,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Approved customer line',
                    ),
                    items: [
                      for (final line in measurable)
                        DropdownMenuItem(
                          value: selectionKey(line),
                          child: Text(label(line)),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => entitlementKey = value),
                  ),
                  field(
                    'Cumulative quantity (thousandths of unit)',
                    cumulative,
                  ),
                  field('Measurement date (YYYY-MM-DD)', measuredOn),
                  field('Work reference', workReference),
                  field('Measurement note (optional)', note),
                  button(
                    widget.role == 'supervisor'
                        ? 'Save field measurement'
                        : 'Save customer measurement',
                    measure,
                    enabled: selectedLine != null,
                  ),
                ]),
              if (widget.role == 'siteengineer' && awaitingEngineer.isNotEmpty)
                section('Engineer check and submission', [
                  DropdownButtonFormField<int>(
                    key: ValueKey('field-measurement-$fieldMeasurementId'),
                    initialValue: fieldMeasurementId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Field measurement awaiting Engineer',
                    ),
                    items: [
                      for (final m in awaitingEngineer)
                        DropdownMenuItem(
                          value: m['id'] as int,
                          child: Text(
                            '#${m['id']} · ${m['work_reference']} · ${qty(m['cumulative_quantity_milli'])} ${m['unit']}',
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => fieldMeasurementId = value),
                  ),
                  if (selectedFieldMeasurement case final m?)
                    Text(quantityDetails(m)),
                  field('Engineer reason (required for rejection)', reason),
                  button(
                    'Submit field measurement to PM',
                    () => check('Submit'),
                    enabled:
                        selectedFieldMeasurement != null &&
                        selectedFieldMeasurement!['created_by'] !=
                            widget.account,
                  ),
                  button(
                    'Reject field measurement',
                    () => check('Reject'),
                    enabled:
                        selectedFieldMeasurement != null &&
                        selectedFieldMeasurement!['created_by'] !=
                            widget.account,
                  ),
                ]),
              if (rows('field_measurements').isNotEmpty)
                section('Field measurement history', [
                  for (final m in rows('field_measurements'))
                    ListTile(
                      title: Text(
                        'Field measurement #${m['id']} · ${m['status']}',
                      ),
                      subtitle: Text(quantityDetails(m)),
                    ),
                  for (final c in rows('field_checks'))
                    ListTile(
                      title: Text(
                        'Engineer ${c['action']} · Field measurement #${c['field_measurement_id']}',
                      ),
                      subtitle: Text(
                        '${c['measurement_id'] == null ? '' : 'PM measurement #${c['measurement_id']}\n'}${c['reason']}\n${audit(c)}',
                      ),
                    ),
                ]),
              if (widget.role == 'pm' && pending.isNotEmpty)
                section('PM certification', [
                  DropdownButtonFormField<int>(
                    key: ValueKey('measurement-$measurementId'),
                    initialValue: measurementId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Pending customer measurement',
                    ),
                    items: [
                      for (final m in pending)
                        DropdownMenuItem(
                          value: m['id'] as int,
                          child: Text(
                            '#${m['id']} · ${m['work_reference']} · ${qty(m['cumulative_quantity_milli'])} ${m['unit']}',
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => measurementId = value),
                  ),
                  const Text(
                    'A different PM must certify or reject the measurement. Certification rechecks current approved entitlement.',
                  ),
                  if (selectedMeasurement case final m?)
                    Text(
                      '${m['field_created_by'] == null ? '' : 'Field capture by ${m['field_created_by']} · '}${source(m)} · Proposed ${qty(m['quantity_milli'])} ${m['unit']} at ${money(m['rate_paise'])} / ${m['unit']} = ${money(m['amount_paise'])} before tax',
                    ),
                  field('Decision reason (required for rejection)', reason),
                  button(
                    'Certify customer measurement',
                    () => decide('Certify'),
                    enabled:
                        selectedMeasurement != null &&
                        selectedMeasurement!['created_by'] != widget.account &&
                        !rows('field_measurements').any(
                          (m) =>
                              m['id'] ==
                                  selectedMeasurement!['field_measurement_id'] &&
                              m['created_by'] == widget.account,
                        ),
                  ),
                  button(
                    'Reject customer measurement',
                    () => decide('Reject'),
                    enabled:
                        selectedMeasurement != null &&
                        selectedMeasurement!['created_by'] != widget.account &&
                        !rows('field_measurements').any(
                          (m) =>
                              m['id'] ==
                                  selectedMeasurement!['field_measurement_id'] &&
                              m['created_by'] == widget.account,
                        ),
                  ),
                ]),
              section('Customer measurement history', [
                for (final m in rows('measurements'))
                  ListTile(
                    title: Text('Measurement #${m['id']} · ${m['status']}'),
                    subtitle: Text(
                      commercial
                          ? 'Leaf #${m['package_id']} · ${m['description']} · ${source(m)}\n${m['measured_on']} · Cumulative ${qty(m['cumulative_quantity_milli'])} ${m['unit']}\nProposed ${qty(m['quantity_milli'])} ${m['unit']} at ${money(m['rate_paise'])} / ${m['unit']} = ${money(m['amount_paise'])} before tax\n${m['work_reference']} · ${m['note']}\n${audit(m)}'
                          : quantityDetails(m),
                    ),
                  ),
                for (final d in rows('decisions'))
                  ListTile(
                    title: Text(
                      '${d['action']} · Measurement #${d['measurement_id']}',
                    ),
                    subtitle: Text('${d['reason']}\n${audit(d)}'),
                  ),
              ]),
              section(
                commercial
                    ? 'Certified customer work before tax'
                    : 'Certified customer quantities',
                [
                  for (final c in rows('certifications'))
                    ListTile(
                      title: Text(
                        commercial
                            ? 'Certification #${c['id']} · ${money(c['amount_paise'])}'
                            : 'Certification #${c['id']} · ${qty(c['quantity_milli'])} ${c['unit']}',
                      ),
                      subtitle: Text(
                        commercial
                            ? 'Measurement #${c['measurement_id']} · Leaf #${c['package_id']} · ${c['description']}\n${source(c)} · Applied ${qty(c['quantity_milli'])} ${c['unit']} at ${money(c['rate_paise'])} / ${c['unit']}\nCumulative ${qty(c['cumulative_quantity_milli'])} ${c['unit']} · ${audit(c)}'
                            : quantityDetails(c),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
