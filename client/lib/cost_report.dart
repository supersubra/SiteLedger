import 'package:flutter/material.dart';

import 'ledger.dart';
import 'office.dart';

const _costHeads = [
  'Material',
  'Direct labor',
  'Subcontract labor',
  'Site overhead',
];

const _sources = {
  'dispatch': 'Material dispatch',
  'attendance': 'Attendance',
  'certification': 'Subcontract certification',
  'expense': 'Paid expense',
};

class CostReportScreen extends StatefulWidget {
  const CostReportScreen({
    super.key,
    required this.request,
    required this.account,
    required this.project,
    required this.building,
    this.onExport,
  });

  final OfficeRequest request;
  final String account, project, building;

  /// Saves the CSV export for [path] (a relative API path with query) as [fileName].
  final Future<void> Function(String path, String fileName)? onExport;

  @override
  State<CostReportScreen> createState() => _CostReportScreenState();
}

class _CostReportScreenState extends State<CostReportScreen> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  var _form = GlobalKey<FormState>();
  String? _head, _source;
  int? _package;
  List<Json> _packages = [];
  Map<String, String> _applied = {};
  Json? _report;
  bool _loading = false, _exporting = false;
  String? _error;
  int _generation = 0, _page = 1;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  @override
  void didUpdateWidget(covariant CostReportScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.project != widget.project ||
        oldWidget.building != widget.building) {
      _packages = [];
      _form = GlobalKey<FormState>();
      _resetFilters();
      _load(1);
    }
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _resetFilters() {
    _from.clear();
    _to.clear();
    _head = _source = null;
    _package = null;
    _applied = {};
  }

  String _path(String endpoint, {int? page}) => Uri(
    path: endpoint,
    queryParameters: {
      'project': widget.project,
      'building': widget.building,
      'page': ?page?.toString(),
      ..._applied,
    },
  ).toString();

  Future<void> _export() async {
    final onExport = widget.onExport;
    if (onExport == null || _exporting) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    final scope = '${widget.project}-${widget.building}'.replaceAll(
      RegExp(r'[^A-Za-z0-9_-]+'),
      '-',
    );
    final fileName = 'cost-report-$scope.csv';
    try {
      await onExport(_path('cost-report.csv'), fileName);
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Export unavailable. $error')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _load(int page) async {
    final generation = ++_generation;
    setState(() {
      _page = page;
      _loading = true;
      _report = null;
      _error = null;
    });
    try {
      final report = Json.from(
        await widget.request(_path('cost-report', page: page)),
      );
      final packages = List<Json>.from(report['packages'] as List);
      if (!mounted || generation != _generation) return;
      setState(() {
        _packages = packages;
        _package ??= int.tryParse(_applied['package_id'] ?? '');
        if (!_packages.any((package) => package['id'] == _package)) {
          _package = null;
        }
        _report = report;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error.toString();
        _packages = [];
        _package = null;
        _loading = false;
      });
    }
  }

  static String? _dateError(String? input) {
    final value = input?.trim() ?? '';
    if (value.isEmpty) return null;
    final date = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        date == null ||
        date.year == 0 ||
        date.toIso8601String().substring(0, 10) != value) {
      return 'Enter a valid date as YYYY-MM-DD.';
    }
    return null;
  }

  void _apply() {
    if (!_form.currentState!.validate()) return;
    final from = _from.text.trim(), to = _to.text.trim();
    _applied = {
      'cost_head': ?_head,
      'source': ?_source,
      if (_package case final package?) 'package_id': package.toString(),
      if (from.isNotEmpty) 'from_date': from,
      if (to.isNotEmpty) 'to_date': to,
    };
    _load(1);
  }

  String _money(Object? amount) {
    if (amount == null) return 'Unavailable';
    final paise = BigInt.parse(amount.toString());
    final cents = (paise.abs() % BigInt.from(100)).toString().padLeft(2, '0');
    return '${paise.isNegative ? '−' : ''}₹${paise.abs() ~/ BigInt.from(100)}.$cents';
  }

  Widget _select<T>(
    String label,
    T? value,
    Map<T, String> options,
    ValueChanged<T?> onChanged,
  ) => DropdownButtonFormField<T>(
    key: ValueKey((
      label,
      value,
      widget.account,
      widget.project,
      widget.building,
    )),
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    isExpanded: true,
    items: [
      const DropdownMenuItem(value: null, child: Text('All')),
      for (final option in options.entries)
        DropdownMenuItem(value: option.key, child: Text(option.value)),
    ],
    onChanged: _loading ? null : (value) => setState(() => onChanged(value)),
  );

  Widget _dateField(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
  }) => TextFormField(
    controller: controller,
    enabled: !_loading,
    keyboardType: TextInputType.datetime,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    decoration: InputDecoration(labelText: label, hintText: 'YYYY-MM-DD'),
    validator: validator ?? _dateError,
  );

  Widget _filters() => Form(
    key: _form,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Filters', style: Theme.of(context).textTheme.titleMedium),
            _select('Cost head', _head, {
              for (final head in _costHeads) head: head,
            }, (value) => _head = value),
            _select('Source', _source, _sources, (value) => _source = value),
            _select('Work package', _package, {
              for (final package in _packages)
                package['id'] as int: '#${package['id']} · ${package['name']}',
            }, (value) => _package = value),
            _dateField(_from, 'From date'),
            _dateField(
              _to,
              'To date',
              validator: (value) {
                final invalid = _dateError(value);
                if (invalid != null) return invalid;
                final from = _from.text.trim(), to = value?.trim() ?? '';
                if (from.isNotEmpty &&
                    to.isNotEmpty &&
                    from.compareTo(to) > 0) {
                  return 'End date must be on or after the start date.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: _loading ? null : _apply,
                  child: const Text('Apply filters'),
                ),
                TextButton(
                  onPressed: _loading
                      ? null
                      : () {
                          _form.currentState!.reset();
                          _resetFilters();
                          _load(1);
                        },
                  child: const Text('Clear filters'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _section(String title, List<Widget> rows) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          ...rows,
        ],
      ),
    ),
  );

  List<Widget> _results(Json report) {
    final quotation = Json.from(report['quotation'] as Map);
    final rows = List<Json>.from(report['rows'] as List);
    final heads = List<Json>.from(report['heads'] as List);
    final count = report['posting_count'] as int;
    final pageSize = report['page_size'] as int;
    return [
      _section('Selected building actual costs', [
        Text('Total actual cost · ${_money(report['actual_paise'])}'),
        Text('$count postings match the applied filters.'),
        for (final head in heads)
          Text(
            "${head['cost_head']} · ${_money(head['actual_paise'])} · ${head['posting_count']} postings",
          ),
      ]),
      _section('Project-wide quotation', [
        const Text(
          'These values cover the whole project and use no report filters.',
        ),
        Text(
          "Original approved quotation · ${_money(quotation['original_paise'])}",
        ),
        Text(
          "Current approved quotation · ${_money(quotation['approved_paise'])}",
        ),
        Text(
          "Including approved variations · ${_money(quotation['entitled_paise'])}",
        ),
      ]),
      Text('Source postings', style: Theme.of(context).textTheme.titleMedium),
      if (rows.isEmpty) const Text('No postings on this page.'),
      for (final row in rows)
        ExpansionTile(
          key: ValueKey((row['source'], row['source_id'])),
          title: Text(
            "${_sources[row['source']] ?? row['source']} #${row['source_id']}",
          ),
          subtitle: Text(
            "${row['posted_on']} · ${row['cost_head']} · ${_money(row['amount_paise'])}",
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row['package_name'] case final String name)
              Text('Work package · $name'),
            if (row['reference'] case final String reference
                when reference.isNotEmpty)
              Text('Reference · $reference'),
            if (row['description'] case final String description
                when description.isNotEmpty)
              Text(description),
          ],
        ),
      if (_page > 1 || count > pageSize)
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            TextButton(
              onPressed: _page > 1 ? () => _load(_page - 1) : null,
              child: const Text('Previous page'),
            ),
            Text('Page $_page'),
            TextButton(
              onPressed: _page * pageSize < count
                  ? () => _load(_page + 1)
                  : null,
              child: const Text('Next page'),
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Actual cost report'),
      actions: [
        if (widget.onExport != null)
          IconButton(
            tooltip: 'Export CSV with applied filters',
            onPressed: _loading || _exporting || _report == null
                ? null
                : _export,
            icon: const Icon(Icons.download),
          ),
        IconButton(
          tooltip: 'Refresh cost report',
          onPressed: _loading ? null : () => _load(_page),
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
            _filters(),
            if (_loading) const LinearProgressIndicator(),
            if (_error case final error?) Text('Report unavailable. $error'),
            if (_report case final report?) ..._results(report),
          ],
        ),
      ),
    ),
  );
}
