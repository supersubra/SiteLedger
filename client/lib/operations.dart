import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

class OperationsScreen extends StatefulWidget {
  const OperationsScreen({
    super.key,
    required this.request,
    required this.role,
    required this.account,
    required this.project,
    required this.building,
  });

  final OfficeRequest request;
  final String role, account, project, building;

  @override
  State<OperationsScreen> createState() => _OperationsScreenState();
}

class _OperationsScreenState extends State<OperationsScreen> {
  Json? data;
  bool busy = false;
  String message = '';
  int? packageId;
  String? employee;
  final workDate = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final area = TextEditingController();
  final minutes = TextEditingController(text: '480');
  final note = TextEditingController();
  final effectiveDate = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final dayRate = TextEditingController();
  final Map<String, ({String content, Json body})> attempts = {};

  bool get office => widget.role == 'headoffice';
  bool get canAttend =>
      ['supervisor', 'siteengineer', 'pm', 'headoffice'].contains(widget.role);
  List<Json> rows(String key) => List<Json>.from(data?[key] ?? []);
  bool get canRecord => data != null && packageId != null && !busy;

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void didUpdateWidget(covariant OperationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building ||
        oldWidget.role != widget.role) {
      // Requests in flight are ignored by load/save if their scope has changed.
      attempts.clear();
      packageId = null;
      employee = null;
      data = null;
      area.clear();
      note.clear();
      dayRate.clear();
      busy = false;
      run(load);
    }
  }

  String get scope =>
      '${widget.account}|${widget.role}|${widget.project}|${widget.building}';

  @override
  void dispose() {
    for (final field in [
      workDate,
      area,
      minutes,
      note,
      effectiveDate,
      dayRate,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    final startingScope = scope;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await task();
    } catch (error) {
      if (!mounted || scope != startingScope) return;
      if (error is LedgerApiException &&
          [401, 403, 404, 422].contains(error.statusCode)) {
        data = null;
      }
      message = error.toString();
    } finally {
      if (mounted && scope == startingScope) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    final startingScope = scope;
    setState(() => data = null);
    final result = await widget.request(
      Uri(
        path: 'operations',
        queryParameters: {
          'project': widget.project,
          'building': widget.building,
        },
      ).toString(),
    );
    if (!mounted || scope != startingScope) return;
    data = Json.from(result);
    if (!rows('packages').any((p) => p['id'] == packageId)) {
      packageId = rows('packages').firstOrNull?['id'];
    }
    if (!rows('employees').any((e) => e['account'] == employee)) {
      employee = rows('employees').firstOrNull?['account'];
    }
  }

  String validDate(String input) {
    final value = input.trim();
    final parsed = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Enter a valid date as YYYY-MM-DD.');
    }
    return value;
  }

  Json dimensions() => {
    'project': widget.project,
    'building': widget.building,
    'package_id': packageId,
    'work_area': area.text.trim(),
    'work_date': validDate(workDate.text),
  };

  Future<void> save(String kind, Json content) async {
    final startingScope = scope;
    final path = 'operations/$kind';
    final fingerprint = jsonEncode(content);
    var attempt = attempts[path];
    if (attempt == null || attempt.content != fingerprint) {
      attempt = (
        content: fingerprint,
        body: {'client_id': const Uuid().v4(), ...content},
      );
      attempts[path] = attempt;
    }
    await widget.request(path, Json.from(attempt.body));
    if (!mounted || scope != startingScope) return;
    attempts.remove(path);
    final saved = switch (kind) {
      'attendance' => 'Attendance saved.',
      'rates' => 'Employee rate saved.',
      _ => 'Daily note saved.',
    };
    if (kind == 'notes') note.clear();
    if (kind == 'rates') dayRate.clear();
    try {
      await load();
      if (mounted && scope == startingScope) message = saved;
    } catch (error) {
      if (mounted && scope == startingScope) {
        message = '$saved Live records unavailable: $error';
      }
    }
  }

  Future<void> saveAttendance() async {
    final value = int.tryParse(minutes.text.trim());
    if (value == null || value < 1 || value > 1440 || employee == null) {
      throw const FormatException(
        'Select an employee and enter 1–1440 whole minutes.',
      );
    }
    await save('attendance', {
      ...dimensions(),
      'account': employee,
      'minutes': value,
    });
  }

  Future<void> saveNote() async {
    if (note.text.trim().isEmpty) {
      throw const FormatException('Enter a daily note.');
    }
    await save('notes', {...dimensions(), 'text': note.text.trim()});
  }

  Future<void> saveRate() async {
    final value = int.tryParse(dayRate.text.trim());
    if (employee == null || value == null || value < 1 || value > 100000000) {
      throw const FormatException(
        'Select an employee and enter a positive day rate up to 100000000 paise.',
      );
    }
    await save('rates', {
      'account': employee,
      'effective_from': validDate(effectiveDate.text),
      'day_rate_paise': value,
    });
  }

  Widget field(
    String label,
    TextEditingController controller, {
    int? maxLength,
    int maxLines = 1,
  }) => TextField(
    controller: controller,
    enabled: !busy,
    maxLength: maxLength,
    maxLines: maxLines,
    decoration: InputDecoration(labelText: label),
  );

  Widget section(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  String money(dynamic value) {
    final paise = value as int;
    return '₹${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
  }

  String workItem(dynamic id) =>
      rows('packages').where((p) => p['id'] == id).firstOrNull?['name'] ??
      'Work item #$id';

  Widget employeeSelector() => DropdownButtonFormField<String>(
    key: ValueKey('employee-$employee'),
    initialValue: employee,
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Employee'),
    items: [
      for (final e in rows('employees'))
        DropdownMenuItem(
          value: e['account'] as String,
          child: Text('${e['account']} · ${e['role']}'),
        ),
    ],
    onChanged: busy ? null : (value) => setState(() => employee = value),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Attendance and daily notes'),
      actions: [
        IconButton(
          tooltip: 'Refresh daily records',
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
              '${widget.project} · ${widget.building}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Online records. Attendance posts direct labor using the employee’s dated eight-hour rate.',
            ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(message),
              ),
            if (data == null && !busy)
              const Text('Live records unavailable. Refresh to continue.'),
            if (data != null) ...[
              if (rows('packages').isEmpty)
                const Text(
                  'No work items available. Head Office must create work packages before entry.',
                ),
              if (rows('packages').isNotEmpty)
                section('Daily record location', [
                  field('Work date (YYYY-MM-DD)', workDate),
                  DropdownButtonFormField<int>(
                    key: ValueKey('package-$packageId'),
                    initialValue: packageId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Work item'),
                    items: [
                      for (final p in rows('packages'))
                        DropdownMenuItem(
                          value: p['id'] as int,
                          child: Text('${p['name']} (#${p['id']})'),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => packageId = value),
                  ),
                  field('Work area / unit (optional)', area, maxLength: 240),
                ]),
              if (canAttend)
                section('Record attendance', [
                  employeeSelector(),
                  field('Worked minutes', minutes),
                  const Text(
                    '480 minutes = eight hours. The server preserves the applicable rate and exact labor value. These records do not record a wage payment.',
                  ),
                  FilledButton(
                    onPressed: canRecord && employee != null
                        ? () => run(saveAttendance)
                        : null,
                    child: const Text('Save attendance'),
                  ),
                ]),
              section('Record daily note', [
                field('Daily note', note, maxLength: 2000, maxLines: 3),
                FilledButton(
                  onPressed: canRecord ? () => run(saveNote) : null,
                  child: const Text('Save daily note'),
                ),
              ]),
              if (office)
                section('Employee day rates', [
                  const Text(
                    'Rates apply across projects from the effective date. Saved attendance keeps its original rate. Add a new dated rate for changes.',
                  ),
                  // The shared employee selection also determines the rate recipient.
                  Text('Selected employee: ${employee ?? 'none'}'),
                  field('Effective from (YYYY-MM-DD)', effectiveDate),
                  field('Eight-hour day rate (paise)', dayRate),
                  FilledButton(
                    onPressed: !busy && employee != null
                        ? () => run(saveRate)
                        : null,
                    child: const Text('Save employee rate'),
                  ),
                  for (final r in rows('rates'))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${r['account']} · from ${r['effective_from']} · ${money(r['day_rate_paise'])}/day',
                      ),
                      subtitle: Text(
                        'Rate #${r['id']} · ${r['created_by']} · ${r['created_at']} UTC',
                      ),
                    ),
                ]),
              section(
                widget.role == 'technician'
                    ? 'My attendance'
                    : 'Location attendance',
                [
                  if (rows('attendance').isEmpty)
                    const Text('No attendance records at this location.'),
                  for (final a in rows('attendance'))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${a['account']} · ${a['work_date']} · ${a['minutes']} minutes · ${money(a['amount_paise'])}',
                      ),
                      subtitle: Text(
                        '${workItem(a['package_id'])} · ${a['work_area'] ?? ''}\n'
                        'Saved day rate ${money(a['day_rate_paise'])} (rate #${a['rate_id']})\n'
                        'Recorded by ${a['created_by']} · ${a['created_at']} UTC',
                      ),
                    ),
                ],
              ),
              section(
                widget.role == 'technician'
                    ? 'My daily notes'
                    : 'Location daily notes',
                [
                  if (rows('notes').isEmpty)
                    const Text('No daily notes at this location.'),
                  for (final n in rows('notes'))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${n['work_date']} · ${workItem(n['package_id'])} · ${n['work_area'] ?? ''}',
                      ),
                      subtitle: Text(
                        '${n['text']}\n${n['created_by']} · ${n['created_at']} UTC',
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
