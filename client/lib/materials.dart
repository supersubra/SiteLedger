import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'ledger.dart';
import 'office.dart';

class MaterialsScreen extends StatefulWidget {
  const MaterialsScreen({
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
  State<MaterialsScreen> createState() => _MaterialsScreenState();
}

class _MaterialsScreenState extends State<MaterialsScreen> {
  Json? data;
  bool busy = false;
  String message = '', mode = 'Request', supply = 'Company';
  int? estimateId, packageId, requestId, dispatchId;
  final fields = <String, TextEditingController>{};
  final attempts = <String, ({String content, Json body})>{};
  List<String> routeRoles = ['siteengineer', 'pm'];

  TextEditingController controller(String key, [String initial = '']) =>
      fields.putIfAbsent(key, () => TextEditingController(text: initial));
  String text(String key) => controller(key).text.trim();
  bool get office => widget.role == 'headoffice';
  bool get canHandle =>
      ['supervisor', 'siteengineer', 'pm', 'headoffice'].contains(widget.role);
  String get scope =>
      '${widget.account}|${widget.role}|${widget.project}|${widget.building}';
  List<Json> rows(String key) => List<Json>.from(data?[key] ?? []);
  List<Json> get approved =>
      rows('requests').where((r) => r['status'] == 'Approved').toList();
  Json get location => {'project': widget.project, 'building': widget.building};

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void didUpdateWidget(covariant MaterialsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.role != widget.role ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building) {
      for (final field in fields.values) {
        field.clear();
      }
      attempts.clear();
      data = null;
      estimateId = packageId = requestId = dispatchId = null;
      mode = 'Request';
      supply = 'Company';
      routeRoles = ['siteengineer', 'pm'];
      busy = false;
      run(load);
    }
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    final started = scope;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } catch (error) {
      if (!mounted || scope != started) return;
      if (error is LedgerApiException &&
          [401, 403, 404, 422].contains(error.statusCode)) {
        data = null;
      }
      message = error.toString();
    } finally {
      if (mounted && scope == started) setState(() => busy = false);
    }
  }

  int? keepSelection(int? value, List<Json> options) =>
      options.any((r) => r['id'] == value)
      ? value
      : options.firstOrNull?['id'] as int?;

  Future<void> load() async {
    final started = scope;
    setState(() => data = null);
    final result = await widget.request(
      Uri(
        path: 'materials',
        queryParameters: {
          'project': widget.project,
          'building': widget.building,
        },
      ).toString(),
    );
    if (!mounted || scope != started) return;
    data = Json.from(result);
    estimateId = keepSelection(
      estimateId,
      rows('estimates').where((e) => e['supply'] == 'Company').toList(),
    );
    packageId = keepSelection(packageId, rows('packages'));
    requestId = keepSelection(requestId, approved);
    dispatchId = keepSelection(dispatchId, rows('dispatches'));
    final route = data?['route'];
    if (route is List && route.isNotEmpty) {
      routeRoles = List<String>.from(route);
    }
  }

  int decimal(String key, int places, {bool zero = false}) {
    final value = text(key);
    if (!RegExp('^\\d+(?:\\.\\d{1,$places})?\$').hasMatch(value)) {
      throw FormatException('Enter $key with at most $places decimal places.');
    }
    final parts = value.split('.');
    final scaled = int.tryParse(
      parts[0] + (parts.length == 1 ? '' : parts[1]).padRight(places, '0'),
    );
    if (scaled == null || scaled < (zero ? 0 : 1) || scaled > 1000000000000) {
      throw FormatException('Enter a valid positive $key.');
    }
    return scaled;
  }

  String requiredText(String key) {
    final value = text(key);
    if (value.isEmpty) throw FormatException('Enter $key.');
    return value;
  }

  String date(String key) {
    final value = text(key);
    final parsed = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Enter a valid date as YYYY-MM-DD.');
    }
    return value;
  }

  Future<void> save(String endpoint, Json content) async {
    final started = scope;
    final fingerprint = jsonEncode(content);
    var attempt = attempts[endpoint];
    if (attempt == null || attempt.content != fingerprint) {
      attempt = (
        content: fingerprint,
        body: {'client_id': const Uuid().v4(), ...content},
      );
      attempts[endpoint] = attempt;
    }
    await widget.request('materials/$endpoint', Json.from(attempt.body));
    if (!mounted || scope != started) return;
    attempts.remove(endpoint);
    try {
      await load();
      if (mounted && scope == started) message = 'Material record saved.';
    } catch (error) {
      if (mounted && scope == started) {
        message = 'Material record saved. Live records unavailable: $error';
      }
    }
  }

  Future<void> submit() async {
    switch (mode) {
      case 'Request':
        if (estimateId == null) {
          throw const FormatException('Select a company-supplied estimate.');
        }
        await save('requests', {
          ...location,
          'estimate_id': estimateId,
          'quantity_milli': decimal('Request quantity', 3),
          'purpose': requiredText('Request purpose'),
        });
      case 'Estimate':
        if (packageId == null) {
          throw const FormatException('Select a leaf work item.');
        }
        if (supply == 'Client' &&
            decimal('Estimated amount (rupees)', 2, zero: true) != 0) {
          throw const FormatException(
            'Client-supplied material must have zero company cost.',
          );
        }
        await save('estimates', {
          ...location,
          'package_id': packageId,
          'item': requiredText('Item code / description'),
          'unit': requiredText('Unit'),
          'supply': supply,
          'quantity_milli': decimal('Estimated quantity', 3),
          'amount_paise': decimal('Estimated amount (rupees)', 2, zero: true),
        });
      case 'Route':
        if (routeRoles.isEmpty) {
          throw const FormatException('Select at least one reviewer.');
        }
        await save('routes', {...location, 'roles': routeRoles});
      case 'Dispatch':
        if (requestId == null) {
          throw const FormatException('Select an approved request.');
        }
        await save('dispatches', {
          ...location,
          'request_id': requestId,
          'source_key': requiredText('Unique source line key'),
          'quantity_milli': decimal('Dispatch quantity', 3),
          'amount_paise': decimal('Dispatch cost (rupees)', 2, zero: true),
          'dispatch_date': date('Dispatch date'),
          'purchase_reference': text('Shortage purchase reference (optional)'),
        });
      case 'Receipt':
        if (dispatchId == null) {
          throw const FormatException('Select a dispatch.');
        }
        await save('receipts', {
          ...location,
          'dispatch_id': dispatchId,
          'quantity_milli': decimal('Received quantity', 3),
          'receipt_date': date('Receipt date'),
          'evidence': requiredText('Receipt evidence / reference'),
        });
      case 'Issue':
        if (dispatchId == null) {
          throw const FormatException('Select a dispatch.');
        }
        await save('issues', {
          ...location,
          'dispatch_id': dispatchId,
          'quantity_milli': decimal('Issued quantity', 3),
          'issue_date': date('Issue date'),
          'work_area': text('Issue work area / unit'),
          'purpose': requiredText('Issue purpose'),
        });
    }
  }

  Widget field(String label, {String initial = '', int lines = 1}) => TextField(
    controller: controller(label, initial),
    enabled: !busy,
    maxLines: lines,
    decoration: InputDecoration(labelText: label),
  );
  Widget select<T>(
    String label,
    T? value,
    List<DropdownMenuItem<T>> options,
    ValueChanged<T?> onChanged,
  ) => DropdownButtonFormField<T>(
    key: ValueKey('$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: options,
    onChanged: busy ? null : onChanged,
  );
  Widget button(String label, VoidCallback action) =>
      FilledButton(onPressed: busy ? null : action, child: Text(label));
  Widget section(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
  String quantity(dynamic value) {
    final n = (value as num?)?.toInt() ?? 0;
    final negative = n < 0 ? '-' : '';
    final absolute = n.abs();
    return '$negative${absolute ~/ 1000}.${(absolute % 1000).toString().padLeft(3, '0')}';
  }

  String money(dynamic value) {
    final n = (value as num?)?.toInt() ?? 0;
    return '${n < 0 ? '-' : ''}₹${n.abs() ~/ 100}.${(n.abs() % 100).toString().padLeft(2, '0')}';
  }

  String estimateName(dynamic id) {
    final estimate = rows('estimates').where((e) => e['id'] == id).firstOrNull;
    if (estimate == null) return 'Estimate #$id';
    return '${estimate['item']} · ${workItem(estimate['package_id'])}';
  }

  String dispatchWorkItem(Json dispatch) {
    final request = rows('requests')
        .where((r) => r['id'] == dispatch['request_id'])
        .firstOrNull;
    final estimate = rows('estimates')
        .where((e) => e['id'] == request?['estimate_id'])
        .firstOrNull;
    return workItem(estimate?['package_id']);
  }

  String workItem(dynamic id) =>
      rows('packages').where((p) => p['id'] == id).firstOrNull?['name'] ??
      'Work item #$id';
  String provenance(Json r) => '${r['created_by']} · ${r['created_at']}';
  String get today => DateTime.now().toIso8601String().substring(0, 10);

  List<Widget> entryFields() {
    switch (mode) {
      case 'Request':
        return [
          select<int>('Company material', estimateId, [
            for (final e in rows(
              'estimates',
            ).where((e) => e['supply'] == 'Company'))
              DropdownMenuItem(
                value: e['id'] as int,
                child: Text('${estimateName(e['id'])} · ${e['unit']}'),
              ),
          ], (value) => setState(() => estimateId = value)),
          if (estimateId == null)
            const Text(
              'Head Office must add a company-supplied estimate before requesting.',
            ),
          field('Request quantity'),
          field('Request purpose', lines: 2),
          const Text(
            'Client-supplied items cannot be requested. Requests may exceed estimates; variance remains visible.',
          ),
        ];
      case 'Estimate':
        return [
          select<int>('Leaf work item', packageId, [
            for (final p in rows('packages'))
              DropdownMenuItem(
                value: p['id'] as int,
                child: Text('${p['name']} (#${p['id']})'),
              ),
          ], (value) => setState(() => packageId = value)),
          field('Item code / description'),
          field('Unit'),
          select<String>('Supply responsibility', supply, [
            for (final s in ['Company', 'Client'])
              DropdownMenuItem(value: s, child: Text(s)),
          ], (value) => setState(() => supply = value!)),
          field('Estimated quantity'),
          field('Estimated amount (rupees)'),
          const Text(
            'Estimates are immutable. Client-supplied material has zero company cost.',
          ),
        ];
      case 'Route':
        return [
          const Text(
            'Project-wide process applies to every building. Select reviewers and arrange their order below. Each request preserves its own route. Initiators cannot approve their own request.',
          ),
          for (final role in ['supervisor', 'siteengineer', 'pm', 'headoffice'])
            CheckboxListTile(
              title: Text(role),
              value: routeRoles.contains(role),
              onChanged: busy
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        routeRoles = [...routeRoles, role];
                      } else {
                        routeRoles = routeRoles
                            .where((r) => r != role)
                            .toList();
                      }
                    }),
            ),
          for (var i = 0; i < routeRoles.length; i++)
            ListTile(
              title: Text('${i + 1}. ${routeRoles[i]}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Move ${routeRoles[i]} earlier',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: busy || i == 0
                        ? null
                        : () => setState(() {
                            final r = routeRoles.removeAt(i);
                            routeRoles.insert(i - 1, r);
                          }),
                  ),
                  IconButton(
                    tooltip: 'Move ${routeRoles[i]} later',
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: busy || i == routeRoles.length - 1
                        ? null
                        : () => setState(() {
                            final r = routeRoles.removeAt(i);
                            routeRoles.insert(i + 1, r);
                          }),
                  ),
                ],
              ),
            ),
        ];
      case 'Dispatch':
        return [
          const Text(
            'Head Office registers external stores dispatches in this pilot. Stock, purchases and challans remain in the accounting system. Tally import is not enabled.',
          ),
          select<int>('Approved request', requestId, [
            for (final r in approved)
              DropdownMenuItem(
                value: r['id'] as int,
                child: Text(
                  '${r['number']} · ${estimateName(r['estimate_id'])}',
                ),
              ),
          ], (value) => setState(() => requestId = value)),
          field('Unique source line key'),
          field('Dispatch quantity'),
          field('Dispatch cost (rupees)'),
          field('Dispatch date', initial: today),
          field('Shortage purchase reference (optional)'),
          const Text(
            'A dispatch posts Material cost once. Purchase links, receipts and linked issues add no extra cost.',
          ),
        ];
      case 'Receipt':
        return [
          dispatchSelector(),
          field('Received quantity'),
          field('Receipt date', initial: today),
          field('Receipt evidence / reference', lines: 2),
          const Text(
            'Acknowledge quantities actually received. Total receipts cannot exceed this dispatch.',
          ),
        ];
      case 'Issue':
        return [
          dispatchSelector(),
          field('Issued quantity'),
          field('Issue date', initial: today),
          field('Issue work area / unit'),
          field('Issue purpose', lines: 2),
          const Text(
            'Issue only received stock. The dispatch keeps its original cost allocation; no second cost is posted.',
          ),
        ];
      default:
        return [];
    }
  }

  Widget dispatchSelector() => select<int>('Dispatch source', dispatchId, [
    for (final d in rows('dispatches'))
      DropdownMenuItem(
        value: d['id'] as int,
        child: Text('${d['source_key']} · ${quantity(d['quantity_milli'])}'),
      ),
  ], (value) => setState(() => dispatchId = value));

  List<Widget> requestHistory(Json r) => [
    Text(
      '${r['number']} · ${estimateName(r['estimate_id'])} · ${r['status']}',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    Text(
      '${quantity(r['quantity_milli'])} · ${r['purpose']}\n${provenance(r)}',
    ),
    if (r['current_role'] != null)
      Text('Current reviewer: ${r['current_role']}'),
    Text('Saved route: ${(r['route'] as List? ?? []).join(' → ')}'),
    for (final d in List<Json>.from(r['decisions'] ?? []))
      Text(
        '${d['decision']} · ${d['created_by']} · ${d['reason'] ?? ''} · ${d['created_at']}',
      ),
    if (r['status'] == 'Pending' &&
        r['current_role'] == widget.role &&
        r['created_by'] != widget.account) ...[
      field('Decision reason #${r['id']}', lines: 2),
      Wrap(
        spacing: 8,
        children: [
          button(
            'Approve ${r['number']}',
            () => run(
              () => save('requests/${r['id']}/decisions', {
                'decision': 'Approve',
                'reason': text('Decision reason #${r['id']}'),
              }),
            ),
          ),
          button(
            'Reject ${r['number']}',
            () => run(
              () => save('requests/${r['id']}/decisions', {
                'decision': 'Reject',
                'reason': requiredText('Decision reason #${r['id']}'),
              }),
            ),
          ),
        ],
      ),
    ],
    const Divider(),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Materials and stores'),
      actions: [
        IconButton(
          tooltip: 'Refresh materials',
          onPressed: busy ? null : () => run(load),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${widget.project} · ${widget.building}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Text(
              'Online material records. Dispatch, receipt and issue are separate. Material cost is separate from the paid Site overhead comparison.',
            ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(message),
              ),
            if (data == null && !busy)
              const Text('Live materials unavailable. Refresh to continue.'),
            if (data != null) ...[
              if ((data?['route'] as List? ?? []).isEmpty)
                const Text(
                  'Head Office must configure the project approval route before requests can be submitted.',
                ),
              section('Material entry', [
                select<String>('Action', mode, [
                  for (final value in [
                    'Request',
                    if (office) ...['Estimate', 'Route', 'Dispatch'],
                    if (canHandle) ...['Receipt', 'Issue'],
                  ])
                    DropdownMenuItem(value: value, child: Text(value)),
                ], (value) => setState(() => mode = value!)),
                ...entryFields(),
                const SizedBox(height: 12),
                button(
                  mode == 'Dispatch'
                      ? 'Register external dispatch'
                      : 'Save ${mode.toLowerCase()}',
                  () => run(submit),
                ),
              ]),
              section('Estimates and reconciliation', [
                for (final e in rows('estimates')) ...[
                  Text(
                    '${e['item']} · ${e['supply']} · ${quantity(e['quantity_milli'])} ${e['unit']} · ${money(e['amount_paise'])} · ${workItem(e['package_id'])}',
                  ),
                  for (final s in rows(
                    'summary',
                  ).where((s) => s['estimate_id'] == e['id']))
                    Text(
                      'Dispatched ${quantity(s['dispatched_milli'])} · received ${quantity(s['received_milli'])} · issued ${quantity(s['issued_milli'])}\n'
                      'Awaiting receipt ${quantity(s['awaiting_receipt_milli'])} · remaining estimate ${quantity(s['remaining_estimate_milli'])} · over estimate ${quantity(s['over_estimate_milli'])}\n'
                      'Material actual ${money(s['actual_paise'])} · variance ${money(s['variance_paise'])}',
                    ),
                  const Divider(),
                ],
              ]),
              section(
                widget.role == 'technician'
                    ? 'My material requests'
                    : 'Material requests',
                [
                  if (rows('requests').isEmpty)
                    const Text('No material requests.'),
                  for (final r in rows('requests')) ...requestHistory(r),
                ],
              ),
              section('Dispatch, receipt and issue sources', [
                for (final d in rows('dispatches')) ...[
                  Text(
                    '${d['source_key']} · request #${d['request_id']} · ${quantity(d['quantity_milli'])} · ${money(d['amount_paise'])}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    'Work item: ${dispatchWorkItem(d)} · dispatched ${d['dispatch_date']} · purchase: ${d['purchase_reference'] ?? ''}\n${provenance(d)}',
                  ),
                  for (final r in rows(
                    'receipts',
                  ).where((r) => r['dispatch_id'] == d['id']))
                    Text(
                      'Receipt #${r['id']} · ${quantity(r['quantity_milli'])} · ${r['receipt_date']}\n${r['evidence']} · ${provenance(r)}',
                    ),
                  for (final i in rows(
                    'issues',
                  ).where((i) => i['dispatch_id'] == d['id']))
                    Text(
                      'Issue #${i['id']} · ${quantity(i['quantity_milli'])} · ${i['issue_date']}\n${i['work_area']} · ${i['purpose']} · ${provenance(i)}',
                    ),
                  const Divider(),
                ],
              ]),
            ],
          ],
        ),
      ),
    ),
  );
}
