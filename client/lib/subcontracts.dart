import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

class ContractorSubcontractsScreen extends StatelessWidget {
  const ContractorSubcontractsScreen({
    super.key,
    required this.request,
    required this.account,
    required this.packageId,
    required this.packageName,
  });
  final OfficeRequest request;
  final String account, packageName;
  final int packageId;

  @override
  Widget build(BuildContext context) => SubcontractsScreen(
    request: request,
    role: 'contractor',
    account: account,
    project: '',
    building: '',
    packageId: packageId,
    packageName: packageName,
  );
}

class SubcontractsScreen extends StatefulWidget {
  const SubcontractsScreen({
    super.key,
    required this.request,
    required this.role,
    required this.account,
    required this.project,
    required this.building,
    this.packageId,
    this.packageName,
  });
  final OfficeRequest request;
  final String role, account, project, building;
  final int? packageId;
  final String? packageName;

  @override
  State<SubcontractsScreen> createState() => _SubcontractsScreenState();
}

class _SubcontractsScreenState extends State<SubcontractsScreen> {
  Json? data;
  bool busy = false;
  int generation = 0;
  String message = '';
  int? contractorId,
      packageId,
      agreementId,
      measurementId,
      certificationId,
      invoiceId;
  final quantity = TextEditingController(), rate = TextEditingController();
  final unit = TextEditingController(),
      agreementReference = TextEditingController();
  final basis = TextEditingController(), cumulative = TextEditingController();
  final measuredOn = TextEditingController(text: today());
  final workReference = TextEditingController(), note = TextEditingController();
  final reason = TextEditingController(),
      invoiceReference = TextEditingController();
  final invoicedOn = TextEditingController(text: today());
  final invoiceAmount = TextEditingController(),
      settlementAmount = TextEditingController();
  final paidOn = TextEditingController(text: today());
  final paymentReference = TextEditingController();
  final Map<String, ({String content, Json body})> attempts = {};

  static String today() => DateTime.now().toIso8601String().substring(0, 10);
  bool get contractor => widget.role == 'contractor';
  bool get office => widget.role == 'headoffice';
  bool get staff =>
      ['supervisor', 'siteengineer', 'pm', 'headoffice'].contains(widget.role);
  List<Json> rows(String key) => List<Json>.from(data?[key] ?? []);
  List<TextEditingController> get fields => [
    quantity,
    rate,
    unit,
    agreementReference,
    basis,
    cumulative,
    measuredOn,
    workReference,
    note,
    reason,
    invoiceReference,
    invoicedOn,
    invoiceAmount,
    settlementAmount,
    paidOn,
    paymentReference,
  ];
  List<Json> get pending => rows('measurements')
      .where(
        (m) =>
            (m['status'] ?? 'Pending') == 'Pending' &&
            !rows('decisions').any((d) => d['measurement_id'] == m['id']) &&
            !rows('certifications').any((c) => c['measurement_id'] == m['id']),
      )
      .toList();
  List<Json> get unbilled => rows('certifications')
      .where(
        (c) => !rows('invoices').any((i) => i['certification_id'] == c['id']),
      )
      .toList();
  List<Json> get unpaid => rows('invoices')
      .where((i) => !rows('settlements').any((s) => s['invoice_id'] == i['id']))
      .toList();
  List<Json> get measurable =>
      rows('agreements')
          .where((a) => !pending.any((m) => m['agreement_id'] == a['id']))
          .toList();

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SubcontractsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.role != widget.role ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building ||
        oldWidget.packageId != widget.packageId) {
      generation++;
      busy = false;
      data = null;
      message = '';
      contractorId = packageId = agreementId = measurementId = certificationId =
          invoiceId = null;
      attempts.clear();
      for (final field in fields) {
        field.clear();
      }
      measuredOn.text = invoicedOn.text = paidOn.text = today();
      run(load);
    }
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

  int? retain(int? id, List<Json> records) => records.any((r) => r['id'] == id)
      ? id
      : records.firstOrNull?['id'] as int?;

  Future<void> load() async {
    final start = generation;
    setState(() => data = null);
    final path = contractor
        ? 'contractor/packages/${widget.packageId}/subcontracts'
        : Uri(
            path: 'subcontracts',
            queryParameters: {
              'project': widget.project,
              'building': widget.building,
            },
          ).toString();
    final result = await widget.request(path);
    if (!mounted || start != generation) return;
    data = Json.from(result);
    contractorId = retain(contractorId, rows('contractors'));
    packageId = retain(packageId, rows('packages'));
    agreementId = retain(agreementId, measurable);
    measurementId = retain(measurementId, pending);
    certificationId = retain(certificationId, unbilled);
    invoiceId = retain(invoiceId, unpaid);
    invoiceAmount.text =
        selected(unbilled, certificationId)?['amount_paise']?.toString() ?? '';
    settlementAmount.text =
        selected(unpaid, invoiceId)?['amount_paise']?.toString() ?? '';
  }

  Json? selected(List<Json> records, int? id) =>
      records.where((r) => r['id'] == id).firstOrNull;
  Json location() => {'project': widget.project, 'building': widget.building};
  int integer(
    TextEditingController controller,
    String name, {
    int max = 100000000,
  }) {
    final value = int.tryParse(controller.text.trim());
    if (value == null || value < 1 || value > max) {
      throw FormatException(
        'Enter $name as a positive whole number up to $max.',
      );
    }
    return value;
  }

  String text(TextEditingController controller, String name) {
    final value = controller.text.trim();
    if (value.isEmpty) {
      throw FormatException('Enter $name.');
    }
    return value;
  }

  String date(TextEditingController controller) {
    final value = controller.text.trim(),
        parsed = DateTime.tryParse(controller.text.trim());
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
    await widget.request('subcontracts/$operation', Json.from(attempt.body));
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

  Future<void> agreement() => save('agreements', {
    ...location(),
    'contractor_id': contractorId,
    'package_id': packageId,
    'quantity_milli': integer(quantity, 'agreed quantity', max: 1000000000000),
    'rate_paise': integer(rate, 'rate'),
    'unit': text(unit, 'unit'),
    'reference': text(agreementReference, 'agreement reference'),
    'basis_note': text(basis, 'agreement basis'),
  }, 'Agreement saved.');
  Future<void> measure() => save('measurements', {
    ...location(),
    'agreement_id': agreementId,
    'cumulative_quantity_milli': integer(
      cumulative,
      'cumulative quantity',
      max: 1000000000000,
    ),
    'measured_on': date(measuredOn),
    'work_reference': text(workReference, 'work reference'),
    'note': note.text.trim(),
  }, 'Measurement saved for PM certification.');
  Future<void> decide(String action) => save(
    'decisions',
    {
      ...location(),
      'measurement_id': measurementId,
      'action': action,
      'reason': action == 'Reject'
          ? text(reason, 'rejection reason')
          : reason.text.trim(),
    },
    action == 'Certify'
        ? 'Measurement certified. Incurred cost recorded once.'
        : 'Measurement rejected.',
  );
  Future<void> invoice() => save('invoices', {
    ...location(),
    'certification_id': certificationId,
    'invoice_reference': text(invoiceReference, 'invoice reference'),
    'invoiced_on': date(invoicedOn),
    'amount_paise': integer(
      invoiceAmount,
      'invoice amount',
      max: 100000000000000000,
    ),
  }, 'Invoice matched to certification.');
  Future<void> settle() => save('settlements', {
    ...location(),
    'invoice_id': invoiceId,
    'paid_on': date(paidOn),
    'reference': text(paymentReference, 'payment reference'),
    'amount_paise': integer(
      settlementAmount,
      'settlement amount',
      max: 100000000000000000,
    ),
  }, 'Settlement saved. No additional cost posted.');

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
  Widget choice(
    String label,
    int? value,
    List<Json> records,
    String Function(Json) labelFor,
    void Function(int?) change,
  ) => DropdownButtonFormField<int>(
    key: ValueKey('$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final r in records)
        DropdownMenuItem(value: r['id'] as int, child: Text(labelFor(r))),
    ],
    onChanged: busy ? null : (v) => setState(() => change(v)),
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
  String agreementLabel(Json r) {
    final contractorName = rows('contractors')
        .where((c) => c['id'] == r['contractor_id'])
        .firstOrNull?['name'];
    final packageName = rows('packages')
        .where((p) => p['id'] == r['package_id'])
        .firstOrNull?['name'];
    return '#${r['id']} · ${r['reference']} · ${contractorName ?? 'Contractor #${r['contractor_id']}'} · ${packageName ?? widget.packageName ?? 'Package #${r['package_id']}'}';
  }

  String money(dynamic amount) {
    final p = amount as int? ?? 0;
    return '₹${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';
  }

  String qty(dynamic quantity) {
    final q = quantity as int? ?? 0;
    return '${q ~/ 1000}.${(q % 1000).toString().padLeft(3, '0')}';
  }

  String audit(Json r) => '${r['created_by']} · ${r['created_at']}';
  Widget history() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      section('Agreement history', [
        if (rows('agreements').isEmpty)
          const Text('No subcontract agreements.'),
        for (final a in rows('agreements'))
          ListTile(
            title: Text(agreementLabel(a)),
            subtitle: Text(
              '${a['project']} · ${a['building']} · Agreed ${qty(a['quantity_milli'])} ${a['unit']} at ${money(a['rate_paise'])} / ${a['unit']}\n${a['basis_note']}\n${audit(a)}',
            ),
          ),
      ]),
      section('Measurement history', [
        for (final m in rows('measurements'))
          ListTile(
            title: Text(
              'Measurement #${m['id']} · ${m['status'] ?? 'Pending'}',
            ),
            subtitle: Text(
              'Agreement #${m['agreement_id']} · ${m['measured_on']} · Cumulative ${qty(m['cumulative_quantity_milli'])}\n${m['work_reference']} · ${m['note']}\n${audit(m)}',
            ),
          ),
        for (final d in rows('decisions'))
          ListTile(
            title: Text('${d['action']} · Measurement #${d['measurement_id']}'),
            subtitle: Text('${d['reason']}\n${audit(d)}'),
          ),
      ]),
      section('Certified subcontract cost', [
        for (final c in rows('certifications'))
          ListTile(
            title: Text(
              'Certification #${c['id']} · ${money(c['amount_paise'])}',
            ),
            subtitle: Text(
              'Measurement #${c['measurement_id']} · Agreement #${c['agreement_id']}\nApplied ${qty(c['quantity_milli'])} at ${money(c['rate_paise'])}\n${audit(c)}',
            ),
          ),
      ]),
      section('Invoice and settlement history', [
        for (final i in rows('invoices'))
          ListTile(
            title: Text(
              'Invoice ${i['invoice_reference']} · ${money(i['amount_paise'])}',
            ),
            subtitle: Text(
              'Invoice #${i['id']} · Certification #${i['certification_id']} · ${i['invoiced_on']}\n${unpaid.any((r) => r['id'] == i['id']) ? 'Unpaid' : 'Settled'} · ${audit(i)}',
            ),
          ),
        for (final s in rows('settlements'))
          ListTile(
            title: Text('Settlement #${s['id']} · ${money(s['amount_paise'])}'),
            subtitle: Text(
              'Invoice #${s['invoice_id']} · ${s['paid_on']} · ${s['reference']}\n${audit(s)}',
            ),
          ),
      ]),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Subcontracts and settlement'),
      actions: [
        IconButton(
          tooltip: 'Refresh subcontracts',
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
            Text(
              contractor
                  ? widget.packageName ?? 'Assigned package'
                  : '${widget.project} · ${widget.building}',
            ),
            const Text(
              'Online records. Certification records incurred cost; settlement adds no cost. GST, retention, partial settlement and rounding are not supported.',
            ),
            if (contractor)
              const Text(
                'Only your company’s records for this exact assigned package are shown. Records may span buildings.',
              ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
            if (data == null && !busy)
              const Text('Live records unavailable. Refresh to continue.'),
            if (data != null) ...[
              if (office)
                section('Create subcontract agreement', [
                  const Text(
                    'Agreements are immutable. Confirm the package, quantity and rate before saving.',
                  ),
                  choice(
                    'Contractor',
                    contractorId,
                    rows('contractors'),
                    (r) => r['name'],
                    (v) => contractorId = v,
                  ),
                  choice(
                    'Exact leaf work item',
                    packageId,
                    rows('packages'),
                    (r) => '#${r['id']} · ${r['name']}',
                    (v) => packageId = v,
                  ),
                  field('Agreed quantity (thousandths of unit)', quantity),
                  field('Rate (paise per unit)', rate),
                  field('Unit', unit),
                  field('Agreement reference', agreementReference),
                  field('Agreement basis note', basis),
                  button(
                    'Save subcontract agreement',
                    agreement,
                    enabled: contractorId != null && packageId != null,
                  ),
                ]),
              if (staff && measurable.isNotEmpty)
                section('Record cumulative measurement', [
                  const Text(
                    'Enter the total quantity measured to date, including previously certified work. The server certifies only the increase.',
                  ),
                  choice(
                    'Agreement to measure',
                    agreementId,
                    measurable,
                    agreementLabel,
                    (v) => agreementId = v,
                  ),
                  field(
                    'Cumulative quantity (thousandths of unit)',
                    cumulative,
                  ),
                  field('Measurement date (YYYY-MM-DD)', measuredOn),
                  field('Work reference', workReference),
                  field('Measurement note (optional)', note),
                  button(
                    'Save measurement',
                    measure,
                    enabled: agreementId != null,
                  ),
                ]),
              if (widget.role == 'pm' && pending.isNotEmpty)
                section('PM certification', [
                  choice(
                    'Pending measurement',
                    measurementId,
                    pending,
                    (r) =>
                        '#${r['id']} · Agreement #${r['agreement_id']} · ${qty(r['cumulative_quantity_milli'])}',
                    (v) => measurementId = v,
                  ),
                  field('Decision reason (required for rejection)', reason),
                  const Text(
                    'A different PM must certify or reject the measurement.',
                  ),
                  button(
                    'Certify measurement',
                    () => decide('Certify'),
                    enabled:
                        measurementId != null &&
                        selected(pending, measurementId)?['created_by'] !=
                            widget.account,
                  ),
                  button(
                    'Reject measurement',
                    () => decide('Reject'),
                    enabled:
                        measurementId != null &&
                        selected(pending, measurementId)?['created_by'] !=
                            widget.account,
                  ),
                ]),
              if (office && unbilled.isNotEmpty)
                section('Match invoice', [
                  choice(
                    'Uninvoiced certification',
                    certificationId,
                    unbilled,
                    (r) => '#${r['id']} · ${money(r['amount_paise'])}',
                    (v) {
                      certificationId = v;
                      invoiceAmount.text =
                          selected(unbilled, v)?['amount_paise'].toString() ??
                          '';
                    },
                  ),
                  field('Invoice reference', invoiceReference),
                  field('Invoice date (YYYY-MM-DD)', invoicedOn),
                  field(
                    'Invoice amount (paise; exact certified value)',
                    invoiceAmount,
                  ),
                  button(
                    'Register subcontract invoice',
                    invoice,
                    enabled: certificationId != null,
                  ),
                ]),
              if (office && unpaid.isNotEmpty)
                section('Record full settlement', [
                  choice(
                    'Unpaid invoice',
                    invoiceId,
                    unpaid,
                    (r) =>
                        '#${r['id']} · ${r['invoice_reference']} · ${money(r['amount_paise'])}',
                    (v) {
                      invoiceId = v;
                      settlementAmount.text =
                          selected(unpaid, v)?['amount_paise'].toString() ?? '';
                    },
                  ),
                  field('Payment date (YYYY-MM-DD)', paidOn),
                  field('Payment reference', paymentReference),
                  field(
                    'Settlement amount (paise; exact invoice value)',
                    settlementAmount,
                  ),
                  button(
                    'Save full settlement',
                    settle,
                    enabled: invoiceId != null,
                  ),
                ]),
              history(),
            ],
          ],
        ),
      ),
    ),
  );
}
