import 'package:flutter/material.dart';

import 'ledger.dart';
import 'foundation.dart';

typedef OfficeRequest = Future<dynamic> Function(String path, [Json? body]);

class OfficeScreen extends StatefulWidget {
  const OfficeScreen({super.key, required this.request});
  final OfficeRequest request;

  @override
  State<OfficeScreen> createState() => _OfficeScreenState();
}

class _OfficeScreenState extends State<OfficeScreen> {
  final projectName = TextEditingController();
  final buildingNames = TextEditingController();
  final newBuilding = TextEditingController();
  List<Json> projects = [], employees = [];
  String? selectedProject, selectedAccount;
  String message = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    loadInitial();
  }

  Future<void> loadInitial() async => run(load);

  @override
  void dispose() {
    projectName.dispose();
    buildingNames.dispose();
    newBuilding.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final nextProjects = List<Json>.from(
      await widget.request('office/projects'),
    );
    final nextEmployees = List<Json>.from(
      await widget.request('office/employees'),
    );
    if (!mounted) return;
    projects = nextProjects;
    employees = nextEmployees;
    if (!projects.any((p) => p['project'] == selectedProject)) {
      selectedProject = projects.isEmpty ? null : projects.first['project'];
    }
    final assignable = employees.where((e) => e['role'] != 'headoffice');
    if (!assignable.any((e) => e['account'] == selectedAccount)) {
      selectedAccount = assignable.isEmpty ? null : assignable.first['account'];
    }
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

  Future<void> createProject() async {
    final names = buildingNames.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (projectName.text.trim().isEmpty || names.isEmpty) {
      throw Exception('Enter a project and at least one building.');
    }
    await widget.request('office/projects', {
      'project': projectName.text.trim(),
      'buildings': names,
    });
    if (!mounted) return;
    selectedProject = projectName.text.trim();
    projectName.clear();
    buildingNames.clear();
    await load();
    message = 'Project created.';
  }

  Future<void> addBuilding() async {
    if (selectedProject == null || newBuilding.text.trim().isEmpty) {
      throw Exception('Select a project and enter a building.');
    }
    await widget.request('office/buildings', {
      'project': selectedProject,
      'building': newBuilding.text.trim(),
    });
    if (!mounted) return;
    newBuilding.clear();
    await load();
    message = 'Building added.';
  }

  Future<void> assign(String account, String project, bool assigned) async {
    await widget.request('office/assignments', {
      'account': account,
      'project': project,
      'assigned': assigned,
    });
    if (!mounted) return;
    await load();
    message = assigned
        ? '$account assigned to $project.'
        : 'Access to $project revoked for $account. Saved claims stay on their device until access is restored.';
  }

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

  @override
  Widget build(BuildContext context) {
    final employee = employees
        .where((e) => e['account'] == selectedAccount)
        .firstOrNull;
    final assigned = employee == null
        ? <String>[]
        : List<String>.from(employee['projects']);
    final details = projects
        .where((p) => p['project'] == selectedProject)
        .firstOrNull;
    final create = section('Create project', [
      TextField(
        controller: projectName,
        enabled: !busy,
        maxLength: 120,
        decoration: const InputDecoration(labelText: 'Project name'),
      ),
      TextField(
        controller: buildingNames,
        enabled: !busy,
        minLines: 2,
        maxLines: 5,
        decoration: const InputDecoration(
          labelText: 'Buildings (one per line)',
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: busy ? null : () => run(createProject),
        child: const Text('Create project'),
      ),
    ]);
    final manage = section('Projects and buildings', [
      if (projects.isEmpty)
        const Text('No projects yet. Create the first project.'),
      if (projects.isNotEmpty) ...[
        DropdownButtonFormField<String>(
          initialValue: selectedProject,
          key: ValueKey(selectedProject),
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
              : (value) => setState(() => selectedProject = value),
        ),
        const SizedBox(height: 12),
        Text('Buildings: ${(details?['buildings'] as List? ?? []).join(', ')}'),
        TextField(
          controller: newBuilding,
          enabled: !busy,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'New building name'),
        ),
        FilledButton(
          onPressed: busy ? null : () => run(addBuilding),
          child: const Text('Add building'),
        ),
      ],
    ]);
    final assignments = section('Employee assignments', [
      const Text(
        'Assignments allow access to every building in a project. Head Office has access to all projects.',
      ),
      const SizedBox(height: 12),
      if (employees.where((e) => e['role'] != 'headoffice').isEmpty)
        const Text(
          'No employees available. Provision individual accounts using the service account command.',
        ),
      if (selectedAccount != null) ...[
        DropdownButtonFormField<String>(
          initialValue: selectedAccount,
          key: ValueKey(selectedAccount),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Employee'),
          items: [
            for (final e in employees.where((e) => e['role'] != 'headoffice'))
              DropdownMenuItem(
                value: e['account'] as String,
                child: Text("${e['account']} · ${e['role']}"),
              ),
          ],
          onChanged: busy
              ? null
              : (value) => setState(() => selectedAccount = value),
        ),
        const SizedBox(height: 12),
        Text(assigned.isEmpty ? 'No assigned projects.' : 'Assigned projects:'),
        for (final p in assigned)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p),
            trailing: TextButton(
              onPressed: busy
                  ? null
                  : () => run(() => assign(selectedAccount!, p, false)),
              child: const Text('Revoke access'),
            ),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed:
              busy ||
                  selectedProject == null ||
                  assigned.contains(selectedProject)
              ? null
              : () =>
                    run(() => assign(selectedAccount!, selectedProject!, true)),
          child: const Text('Assign selected project'),
        ),
      ],
    ]);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Head Office · Projects'),
        actions: [
          IconButton(
            tooltip: 'Customers, contractors and work packages',
            onPressed: busy
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => FoundationScreen(request: widget.request),
                    ),
                  ),
            icon: const Icon(Icons.account_tree),
          ),
          IconButton(
            tooltip: 'Refresh projects',
            onPressed: busy ? null : () => run(load),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(message, semanticsLabel: message),
                ),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 760) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [create, manage, assignments],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [create, manage],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: assignments),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
