import 'package:flutter/material.dart';

import 'ledger.dart';

typedef FoundationRequest = Future<dynamic> Function(String path, [Json? body]);

class FoundationScreen extends StatefulWidget {
  const FoundationScreen({super.key, required this.request});
  final FoundationRequest request;

  @override
  State<FoundationScreen> createState() => _FoundationScreenState();
}

class _FoundationScreenState extends State<FoundationScreen> {
  final customerName = TextEditingController();
  final customerContact = TextEditingController();
  final contractorName = TextEditingController();
  final contractorTrade = TextEditingController();
  final packageName = TextEditingController();
  List<Json> customers = [], contractors = [], projects = [], accounts = [];
  List<Json> packages = [], grants = [];
  String? project, account;
  int customer = 0, depth = 3, parent = 0;
  int savedCustomer = 0, savedDepth = 3;
  bool get settingsDirty => customer != savedCustomer || depth != savedDepth;
  int? package;
  bool busy = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    run(load);
  }

  @override
  void dispose() {
    for (final field in [
      customerName,
      customerContact,
      contractorName,
      contractorTrade,
      packageName,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  String query(String path) =>
      Uri(path: path, queryParameters: {'project': project!}).toString();

  Future<void> load() async {
    final results = await Future.wait([
      widget.request('office/customers'),
      widget.request('office/contractors'),
      widget.request('office/projects'),
      widget.request('office/contractor-accounts'),
    ]);
    if (!mounted) return;
    customers = List<Json>.from(results[0]);
    contractors = List<Json>.from(results[1]);
    projects = List<Json>.from(results[2]);
    accounts = List<Json>.from(results[3]);
    if (!projects.any((p) => p['project'] == project)) {
      project = projects.isEmpty ? null : projects.first['project'];
    }
    if (!accounts.any((a) => a['account'] == account)) {
      account = accounts.isEmpty ? null : accounts.first['account'];
    }
    await loadProject();
  }

  Future<void> loadProject() async {
    packages = [];
    grants = [];
    parent = 0;
    package = null;
    customer = 0;
    depth = 3;
    if (project == null) return;
    final results = await Future.wait([
      widget.request(query('office/project-settings')),
      widget.request(query('office/work-packages')),
      widget.request(query('office/package-assignments')),
    ]);
    if (!mounted) return;
    customer = results[0]['customer_id'] ?? 0;
    depth = results[0]['breakdown_depth'];
    savedCustomer = customer;
    savedDepth = depth;
    packages = List<Json>.from(results[1]);
    grants = List<Json>.from(results[2]);
    package = packages.isEmpty ? null : packages.first['id'];
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } catch (error) {
      message = error.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> createMaster(bool isCustomer) async {
    final name = isCustomer ? customerName : contractorName;
    final extra = isCustomer ? customerContact : contractorTrade;
    if (name.text.trim().isEmpty) throw Exception('Enter a name.');
    await widget.request(
      isCustomer ? 'office/customers' : 'office/contractors',
      {
        'name': name.text.trim(),
        isCustomer ? 'contact' : 'trade': extra.text.trim(),
      },
    );
    if (!mounted) return;
    name.clear();
    extra.clear();
    await load();
    message = isCustomer ? 'Customer created.' : 'Contractor created.';
  }

  Future<void> saveSettings() async {
    await widget.request('office/project-settings', {
      'project': project,
      'customer_id': customer == 0 ? null : customer,
      'breakdown_depth': depth,
    });
    await loadProject();
    message = 'Project settings saved.';
  }

  Future<void> addPackage() async {
    if (packageName.text.trim().isEmpty) {
      throw Exception('Enter a work package name.');
    }
    if (settingsDirty) {
      throw Exception('Save project settings before adding work packages.');
    }
    await widget.request('office/work-packages', {
      'project': project,
      'parent_id': parent == 0 ? null : parent,
      'name': packageName.text.trim(),
    });
    if (!mounted) return;
    packageName.clear();
    await loadProject();
    message = 'Work package added.';
  }

  Future<void> assign(int id, bool assigned) async {
    await widget.request('office/package-assignments', {
      'account': account,
      'package_id': id,
      'assigned': assigned,
    });
    await loadProject();
    message = assigned ? 'Package access granted.' : 'Package access revoked.';
  }

  String label(Json node) {
    final names = <String>[node['name']];
    int? parentId = node['parent_id'];
    final visited = <int>{node['id']};
    while (parentId != null && visited.add(parentId)) {
      final ancestor = packages.where((n) => n['id'] == parentId).firstOrNull;
      if (ancestor == null) break;
      names.insert(0, ancestor['name']);
      parentId = ancestor['parent_id'];
    }
    return names.join(' / ');
  }

  Widget field(
    String title,
    TextEditingController controller, {
    int limit = 120,
  }) => TextField(
    controller: controller,
    enabled: !busy,
    maxLength: limit,
    decoration: InputDecoration(labelText: title),
  );

  Widget action(
    String title,
    Future<void> Function() callback, {
    bool enabled = true,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: FilledButton(
      onPressed: busy || !enabled ? null : () => run(callback),
      child: Text(title),
    ),
  );

  Widget section(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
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

  Widget projectSelector() => projects.isEmpty
      ? const Text('Create a project in Projects and assignments first.')
      : DropdownButtonFormField<String>(
          key: ValueKey('foundation-project-$project'),
          initialValue: project,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Project'),
          items: [
            for (final p in projects)
              DropdownMenuItem(
                value: p['project'] as String,
                child: Text(p['project']),
              ),
          ],
          onChanged: busy
              ? null
              : (value) => run(() async {
                  project = value;
                  await loadProject();
                }),
        );

  Widget masters() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      section('Customers', [
        field('Customer name', customerName),
        field('Customer contact', customerContact, limit: 240),
        action('Add customer', () => createMaster(true)),
        for (final c in customers)
          ListTile(title: Text(c['name']), subtitle: Text(c['contact'] ?? '')),
      ]),
      section('Contractors', [
        field('Contractor name', contractorName),
        field('Contractor trade', contractorTrade, limit: 240),
        action('Add contractor', () => createMaster(false)),
        for (final c in contractors)
          ListTile(title: Text(c['name']), subtitle: Text(c['trade'] ?? '')),
      ]),
    ],
  );

  Widget workPackages() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      projectSelector(),
      if (project != null) ...[
        section('Project settings', [
          DropdownButtonFormField<int>(
            key: ValueKey('customer-$project-$customer'),
            initialValue: customer,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Customer'),
            items: [
              const DropdownMenuItem(
                value: 0,
                child: Text('No customer linked'),
              ),
              for (final c in customers)
                DropdownMenuItem(value: c['id'] as int, child: Text(c['name'])),
            ],
            onChanged: busy
                ? null
                : (value) => setState(() => customer = value!),
          ),
          DropdownButtonFormField<int>(
            key: ValueKey('depth-$project-$depth'),
            initialValue: depth,
            decoration: const InputDecoration(labelText: 'Breakdown depth'),
            items: [
              for (final d in [2, 3])
                DropdownMenuItem(value: d, child: Text('$d levels')),
            ],
            onChanged: busy || packages.isNotEmpty
                ? null
                : (value) => setState(() => depth = value!),
          ),
          const Text('Depth is fixed after the first work package is created.'),
          action('Save project settings', saveSettings),
        ]),
        section('Work breakdown', [
          const Text(
            'Choose the parent to add a sub-head or BOQ leaf. Names and parent relationships are permanent in this increment.',
          ),
          for (final node in packages)
            ListTile(
              title: Text(label(node)),
              subtitle: Text('Level ${node['level']}'),
            ),
          DropdownButtonFormField<int>(
            key: ValueKey('parent-$project-$parent-${packages.length}'),
            initialValue: parent,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Parent work package'),
            items: [
              const DropdownMenuItem(
                value: 0,
                child: Text('Top level package'),
              ),
              for (final n in packages.where((n) => n['level'] < depth))
                DropdownMenuItem(value: n['id'] as int, child: Text(label(n))),
            ],
            onChanged: busy ? null : (value) => setState(() => parent = value!),
          ),
          field('Work package name', packageName),
          if (settingsDirty)
            const Text('Save project settings before adding work packages.'),
          action('Add work package', addPackage, enabled: !settingsDirty),
        ]),
      ],
    ],
  );

  Widget contractorAccess() {
    final assigned = grants
        .where((g) => g['account'] == account)
        .map((g) => g['package_id'])
        .toSet();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        projectSelector(),
        section('Contractor package access', [
          const Text(
            'Access applies only to the selected work package. Parent, child and sibling packages need separate grants. Contractor accounts are provisioned with the service command.',
          ),
          if (accounts.isEmpty)
            const Text('No contractor accounts provisioned yet.'),
          if (accounts.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey('contractor-$account'),
              initialValue: account,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Contractor account',
              ),
              items: [
                for (final a in accounts)
                  DropdownMenuItem(
                    value: a['account'] as String,
                    child: Text('${a['account']} · ${a['contractor_name']}'),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() => account = value),
            ),
          if (project != null && packages.isEmpty)
            const Text('Add work packages before granting access.'),
          for (final n in packages.where((n) => assigned.contains(n['id'])))
            ListTile(
              title: Text(label(n)),
              trailing: TextButton(
                onPressed: busy
                    ? null
                    : () => run(() => assign(n['id'], false)),
                child: const Text('Revoke package access'),
              ),
            ),
          if (packages.isNotEmpty)
            DropdownButtonFormField<int>(
              key: ValueKey('grant-$project-$package'),
              initialValue: package,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Work package to assign',
              ),
              items: [
                for (final n in packages)
                  DropdownMenuItem(
                    value: n['id'] as int,
                    child: Text(label(n)),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() => package = value),
            ),
          action(
            'Grant package access',
            () => assign(package!, true),
            enabled:
                account != null &&
                package != null &&
                !assigned.contains(package),
          ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Project masters'),
        actions: [
          IconButton(
            tooltip: 'Refresh masters',
            onPressed: busy ? null : () => run(load),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Masters'),
            Tab(text: 'Work packages'),
            Tab(text: 'Access'),
          ],
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(message),
                ),
              Expanded(
                child: TabBarView(
                  children: [masters(), workPackages(), contractorAccess()],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
