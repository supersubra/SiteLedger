import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

class ToolsScreen extends StatefulWidget {
  const ToolsScreen({
    super.key,
    required this.request,
    required this.role,
    required this.account,
    required this.project,
    required this.building,
    this.pickReceipt,
  });
  final OfficeRequest request;
  final String role, account, project, building;
  final Future<({String name, List<int> bytes})?> Function()? pickReceipt;
  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  Json? data;
  bool busy = false;
  String message = '';
  int? toolId, issueId, chargeId;
  String? holder;
  String ownership = 'Owned', rateBasis = 'None';
  String filename = '', receipt = '';
  final code = TextEditingController(), name = TextEditingController();
  final vendor = TextEditingController(),
      rate = TextEditingController(text: '0');
  final initialCondition = TextEditingController(text: 'Good');
  final issueDate = TextEditingController(text: _today());
  final issueCondition = TextEditingController(text: 'Good');
  final returnDate = TextEditingController(text: _today());
  final returnCondition = TextEditingController(text: 'Good');
  final returnNote = TextEditingController();
  final periodStart = TextEditingController(text: _today());
  final periodEnd = TextEditingController(text: _today());
  final amount = TextEditingController(), basisNote = TextEditingController();
  final expenseDate = TextEditingController(text: _today());
  final description = TextEditingController();
  final Map<String, ({String content, Json body})> attempts = {};
  static String _today() => DateTime.now().toIso8601String().substring(0, 10);
  bool get office => widget.role == 'headoffice';
  bool get custody =>
      ['supervisor', 'siteengineer', 'pm', 'headoffice'].contains(widget.role);
  bool get claimant => ['technician', 'supervisor'].contains(widget.role);
  String get scope =>
      '${widget.account}|${widget.role}|${widget.project}|${widget.building}';
  List<Json> rows(String key) => List<Json>.from(data?[key] ?? []);
  List<TextEditingController> get fields => [
    code,
    name,
    vendor,
    rate,
    initialCondition,
    issueDate,
    issueCondition,
    returnDate,
    returnCondition,
    returnNote,
    periodStart,
    periodEnd,
    amount,
    basisNote,
    expenseDate,
    description,
  ];
  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ToolsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.role != widget.role ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building) {
      attempts.clear();
      data = null;
      toolId = issueId = chargeId = null;
      holder = null;
      filename = receipt = '';
      busy = false;
      for (final f in fields) {
        f.clear();
      }
      issueDate.text = returnDate.text = periodStart.text = periodEnd.text =
          expenseDate.text = _today();
      ownership = 'Owned';
      rateBasis = 'None';
      rate.text = '0';
      initialCondition.text = issueCondition.text = returnCondition.text =
          'Good';
      run(load);
    }
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    final start = scope;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await task();
    } catch (error) {
      if (!mounted || scope != start) return;
      if (error is LedgerApiException &&
          [401, 403, 404, 422].contains(error.statusCode)) {
        data = null;
      }
      message = error.toString();
    } finally {
      if (mounted && scope == start) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final start = scope;
    setState(() => data = null);
    final result = await widget.request(
      Uri(
        path: 'tools',
        queryParameters: {
          'project': widget.project,
          'building': widget.building,
        },
      ).toString(),
    );
    if (!mounted || scope != start) return;
    data = Json.from(result);
    if (!rows('tools').any((r) => r['id'] == toolId)) {
      toolId = rows('tools').firstOrNull?['id'];
    }
    if (!rows('employees').any((r) => r['account'] == holder)) {
      holder = rows('employees').firstOrNull?['account'];
    }
    if (!rows('issues').any((r) => r['id'] == issueId)) {
      issueId = rows('issues').firstOrNull?['id'];
    }
    final drafts = ownDrafts;
    if (!drafts.any((r) => r['id'] == chargeId)) {
      chargeId = drafts.firstOrNull?['id'];
    }
  }

  List<Json> get ownDrafts => rows('charges')
      .where(
        (r) =>
            r['claim_id'] == null &&
            (r['created_by'] == null || r['created_by'] == widget.account),
      )
      .toList();
  Json location() => {'project': widget.project, 'building': widget.building};
  String date(TextEditingController c) {
    final v = c.text.trim(), d = DateTime.tryParse(c.text.trim());
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) ||
        d == null ||
        d.toIso8601String().substring(0, 10) != v) {
      throw const FormatException('Enter a valid date as YYYY-MM-DD.');
    }
    return v;
  }

  int paise(TextEditingController c, {bool zero = false}) {
    final v = int.tryParse(c.text.trim());
    if (v == null || v < (zero ? 0 : 1) || v > 100000000) {
      throw const FormatException('Enter whole paise up to 100000000.');
    }
    return v;
  }

  Future<void> save(String path, Json content, String saved) async {
    final start = scope, fingerprint = jsonEncode(content);
    var a = attempts[path];
    if (a == null || a.content != fingerprint) {
      a = (
        content: fingerprint,
        body: {'client_id': const Uuid().v4(), ...content},
      );
      attempts[path] = a;
    }
    await widget.request(path, Json.from(a.body));
    if (!mounted || scope != start) return;
    attempts.remove(path);
    if (path == 'claims') {
      receipt = filename = '';
      description.clear();
    }
    try {
      await load();
      if (mounted && scope == start) message = saved;
    } catch (error) {
      if (mounted && scope == start) {
        message = '$saved Live records unavailable: $error';
      }
    }
  }

  Future<void> register() async => save('tools/catalog', {
    ...location(),
    'code': code.text.trim(),
    'name': name.text.trim(),
    'ownership': ownership,
    'vendor': vendor.text.trim(),
    'rate_basis': rateBasis,
    'rate_paise': paise(rate, zero: true),
    'condition': initialCondition.text.trim(),
  }, 'Tool registered.');
  Future<void> issue() async => save('tools/issues', {
    ...location(),
    'tool_id': toolId,
    'holder': holder,
    'issued_on': date(issueDate),
    'condition': issueCondition.text.trim(),
  }, 'Tool issue saved.');
  Future<void> giveBack() async => save('tools/returns', {
    ...location(),
    'issue_id': issueId,
    'returned_on': date(returnDate),
    'condition': returnCondition.text.trim(),
    'note': returnNote.text.trim(),
  }, 'Tool return saved.');
  Future<void> charge() async => save('tools/charges', {
    ...location(),
    'issue_id': issueId,
    'period_start': date(periodStart),
    'period_end': date(periodEnd),
    'amount_paise': paise(amount),
    'basis_note': basisNote.text.trim(),
  }, 'Hire charge draft saved.');
  Future<void> attach() async {
    final start = scope;
    ({String name, List<int> bytes})? selected;
    if (widget.pickReceipt != null) {
      selected = await widget.pickReceipt!();
    } else {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
      );
      if (result == null) return;
      final file = result.files.single;
      if (file.path == null || file.size > 2097152) {
        throw const FormatException('Choose a receipt up to 2 MiB.');
      }
      selected = (name: file.name, bytes: await File(file.path!).readAsBytes());
    }
    if (selected == null || !mounted || scope != start) return;
    final b = selected.bytes;
    final h = String.fromCharCodes(b.take(8));
    if (b.length > 2097152 ||
        !(h.startsWith('%PDF-') ||
            h.startsWith('\xff\xd8\xff') ||
            h.startsWith('\x89PNG\r\n\x1a\n'))) {
      throw const FormatException(
        'Choose a PDF, JPEG or PNG receipt up to 2 MiB.',
      );
    }
    filename = selected.name;
    receipt = base64Encode(b);
  }

  Future<void> submit() async {
    final draft = ownDrafts.where((r) => r['id'] == chargeId).firstOrNull;
    if (draft == null || receipt.isEmpty || description.text.trim().isEmpty) {
      throw const FormatException(
        'Select a draft, enter particulars and attach a receipt.',
      );
    }
    final issue = rows('issues')
        .where((r) => r['id'] == draft['issue_id'])
        .first;
    final tool = rows('tools').where((r) => r['id'] == issue['tool_id']).first;
    await save('claims', {
      ...location(),
      'hire_charge_id': draft['id'],
      'expense_date': date(expenseDate),
      'kind': 'Daily',
      'days': 1,
      'rate_paise': draft['amount_paise'],
      'description': description.text.trim(),
      'filename': filename,
      'receipt': receipt,
      'category': 'Tool rental',
      'vendor': draft['vendor'] ?? tool['vendor'],
      'tool_reference': tool['code'],
      'period_start': draft['period_start'],
      'period_end': draft['period_end'],
    }, 'Rental claim submitted. Review and payment are in Claims.');
  }

  String money(dynamic p) =>
      '₹${(p as int) ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';
  String toolLabel(dynamic id) {
    final t = rows('tools').where((r) => r['id'] == id).firstOrNull;
    return t == null ? 'Tool #$id' : '${t['code']} · ${t['name']}';
  }

  Json? returned(dynamic id) =>
      rows('returns').where((r) => r['issue_id'] == id).firstOrNull;
  Widget field(String label, TextEditingController c) => TextField(
    controller: c,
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
  Widget choice<T>(
    String label,
    T? value,
    List<DropdownMenuItem<T>> items,
    void Function(T?) changed,
  ) => DropdownButtonFormField<T>(
    key: ValueKey('$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: items,
    onChanged: busy ? null : (v) => setState(() => changed(v)),
  );
  Widget issueChoice() => choice<int>('Custody record', issueId, [
    for (final r in rows('issues'))
      DropdownMenuItem(
        value: r['id'] as int,
        child: Text(
          '#${r['id']} · ${toolLabel(r['tool_id'])} · ${r['holder']}',
        ),
      ),
  ], (v) => issueId = v);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Tools and hire charges'),
      actions: [
        IconButton(
          tooltip: 'Refresh tools',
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
              'Online custody and agreed hire charges. Rent is not calculated automatically. Actual cost posts only at claim payment.',
            ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
            if (data == null && !busy)
              const Text('Live records unavailable. Refresh to continue.'),
            if (data != null) ...[
              if (office)
                section('Register tool', [
                  field('Tool code', code),
                  field('Tool name', name),
                  choice<String>(
                    'Ownership',
                    ownership,
                    [
                      for (final v in ['Owned', 'Rented'])
                        DropdownMenuItem(value: v, child: Text(v)),
                    ],
                    (v) {
                      ownership = v!;
                      rateBasis = v == 'Owned' ? 'None' : 'Daily';
                      if (v == 'Owned') rate.text = '0';
                    },
                  ),
                  field('Vendor / owner', vendor),
                  choice<String>('Reference rate basis', rateBasis, [
                    for (final v in ['None', 'Daily', 'Monthly'])
                      DropdownMenuItem(value: v, child: Text(v)),
                  ], (v) => rateBasis = v!),
                  field('Reference rate (paise)', rate),
                  field('Initial condition', initialCondition),
                  button('Register tool', register),
                ]),
              section('Tool catalog', [
                for (final t in rows('tools'))
                  ListTile(
                    title: Text(toolLabel(t['id'])),
                    subtitle: Text(
                      '${t['ownership']} · ${t['vendor']} · ${t['condition']}\nReference ${t['rate_basis']}: ${money(t['rate_paise'])}',
                    ),
                  ),
                if (rows('tools').isEmpty)
                  const Text('No tools registered for this project.'),
              ]),
              if (custody && rows('tools').isNotEmpty)
                section('Issue tool', [
                  choice<int>('Tool', toolId, [
                    for (final t in rows('tools'))
                      DropdownMenuItem(
                        value: t['id'] as int,
                        child: Text(toolLabel(t['id'])),
                      ),
                  ], (v) => toolId = v),
                  choice<String>('Holder', holder, [
                    for (final e in rows('employees'))
                      DropdownMenuItem(
                        value: e['account'] as String,
                        child: Text(e['account']),
                      ),
                  ], (v) => holder = v),
                  field('Issue date (YYYY-MM-DD)', issueDate),
                  field('Issue condition', issueCondition),
                  button(
                    'Save tool issue',
                    issue,
                    enabled: toolId != null && holder != null,
                  ),
                ]),
              if (rows('issues').isNotEmpty && (custody || claimant))
                section('Select custody record', [
                  issueChoice(),
                  if (custody) ...[
                    field('Return date (YYYY-MM-DD)', returnDate),
                    choice<String>('Return condition', returnCondition.text, [
                      for (final v in ['Good', 'Damaged', 'Lost'])
                        DropdownMenuItem(value: v, child: Text(v)),
                    ], (v) => returnCondition.text = v!),
                    field(
                      'Damage/loss note (required for damaged/lost owned tools)',
                      returnNote,
                    ),
                    button(
                      'Save tool return',
                      giveBack,
                      enabled: issueId != null && returned(issueId) == null,
                    ),
                  ],
                  if (claimant) ...[
                    const Text(
                      'Prepare a charge for a rented tool only. Enter the agreed total and its basis. Covered periods cannot overlap.',
                    ),
                    field('Hire period start (YYYY-MM-DD)', periodStart),
                    field('Hire period end (YYYY-MM-DD)', periodEnd),
                    field('Agreed total (paise)', amount),
                    field('Charge basis note', basisNote),
                    button(
                      'Save hire charge draft',
                      charge,
                      enabled: issueId != null,
                    ),
                  ],
                ]),
              section(
                widget.role == 'technician'
                    ? 'My tool custody'
                    : 'Tool custody history',
                [
                  for (final r in rows('issues'))
                    ListTile(
                      title: Text(
                        '#${r['id']} · ${toolLabel(r['tool_id'])} · ${r['holder']}',
                      ),
                      subtitle: Text(
                        'Issued ${r['issued_on']} · ${r['condition']}\n${returned(r['id']) == null ? 'Still out' : 'Returned ${returned(r['id'])!['returned_on']} · ${returned(r['id'])!['condition']} · ${returned(r['id'])!['note']}'}',
                      ),
                    ),
                ],
              ),
              section('Hire charge history', [
                const Text(
                  'Drafts reserve their coverage even if the linked claim is cancelled or rejected. Do not enter these charges again as manual rental expenses.',
                ),
                for (final r in rows('charges'))
                  ListTile(
                    title: Text(
                      '${r['period_start']} to ${r['period_end']} · ${money(r['amount_paise'])}',
                    ),
                    subtitle: Text(
                      'Custody #${r['issue_id']} · ${r['basis_note']}\n${r['claim_id'] == null ? 'Draft #${r['id']}' : 'Linked expense #${r['claim_id']}'}',
                    ),
                  ),
              ]),
              if (claimant && ownDrafts.isNotEmpty)
                section('Submit rental claim', [
                  choice<int>('Hire charge draft', chargeId, [
                    for (final r in ownDrafts)
                      DropdownMenuItem(
                        value: r['id'] as int,
                        child: Text(
                          '#${r['id']} · ${r['period_start']} to ${r['period_end']} · ${money(r['amount_paise'])}',
                        ),
                      ),
                  ], (v) => chargeId = v),
                  field('Expense date (YYYY-MM-DD)', expenseDate),
                  field('Rental particulars', description),
                  button('Select rental receipt', attach),
                  if (filename.isNotEmpty) Text(filename),
                  button(
                    'Submit linked rental claim',
                    submit,
                    enabled: chargeId != null,
                  ),
                ]),
            ],
          ],
        ),
      ),
    ),
  );
}
