import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:image_picker/image_picker.dart';

import 'ledger.dart';
import 'office.dart';
import 'contractor.dart';
import 'commercial.dart';
import 'dashboard.dart';
import 'operations.dart';
import 'materials.dart';
import 'tools.dart';
import 'subcontracts.dart';
import 'cost_report.dart';
import 'customer_measurements.dart';

void main() => runApp(
  MaterialApp(
    title: 'SiteLedger',
    theme: ThemeData(colorSchemeSeed: const Color(0xff173d72)),
    home: const LedgerScreen(),
  ),
);

String money(int paise) =>
    '₹${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
String today() => DateTime.now().toIso8601String().substring(0, 10);
const roles = {
  'technician': 'Technician',
  'supervisor': 'Supervisor',
  'siteengineer': 'Site Engineer',
  'pm': 'Project Manager',
  'headoffice': 'Head Office',
  'contractor': 'Contractor',
};

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({
    super.key,
    this.api,
    this.openOutbox,
    this.captureReceipt,
    this.connectivityChanges,
    this.demoLogin = const bool.fromEnvironment(
      'SITELEDGER_DEMO_LOGIN',
      defaultValue: false,
    ),
  });
  final bool demoLogin;
  final LedgerApi? api;
  final Stream<bool>? connectivityChanges;
  final Future<Outbox> Function()? openOutbox;
  final Future<({String name, List<int> bytes})?> Function()? captureReceipt;
  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen>
    with WidgetsBindingObserver {
  late final ReconnectSync reconnect;

  @override
  void initState() {
    super.initState();
    if (widget.demoLogin) {
      account = 'headoffice';
      password = 'local_demo_only';
    }
    WidgetsBinding.instance.addObserver(this);
    reconnect = ReconnectSync(
      connectivity:
          widget.connectivityChanges ??
          (widget.api == null
              ? deviceConnectivityChanges()
              : const Stream<bool>.empty()),
      canSync: () =>
          mounted &&
          !busy &&
          api.token.isNotEmpty &&
          canCreate &&
          pending.isNotEmpty,
      sync: () => run(sync),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) reconnect.request();
  }

  late final api =
      widget.api ??
      LedgerApi(
        Uri.parse(
          const String.fromEnvironment(
            'API_URL',
            defaultValue: 'https://siteledger-backend-ax2b.onrender.com',
          ),
        ),
      );
  late Outbox box;
  String account = '', signedInAccount = '';
  bool customDemoAccount = false;
  static const demoAccounts = [
    'technician',
    'supervisor',
    'siteengineer',
    'pm',
    'headoffice',
  ];
  List<Json> locations = [];
  int selected = 0;
  String get project => locations[selected]['project'];
  String get building => locations[selected]['building'];
  String role = 'technician',
      kind = 'Daily',
      category = 'Allowance',
      message = '',
      password = '',
      filename = '',
      receipt = '';
  final days = TextEditingController(text: '1'),
      rate = TextEditingController(),
      expenseDate = TextEditingController(text: today()),
      description = TextEditingController(),
      vendor = TextEditingController(),
      periodStart = TextEditingController(),
      periodEnd = TextEditingController(),
      toolReference = TextEditingController();
  Json? correction;
  bool get canCreate => ['technician', 'supervisor'].contains(role);
  bool get correctionIsStale {
    if (correction == null || !claimsLoaded) return false;
    final current = claims.where((c) => c['id'] == correction!['id']);
    return current.isEmpty ||
        current.first['version'] != correction!['version'] ||
        current.first['status'] != 'Returned';
  }

  bool get usesPeriod => ['Stay rent', 'Tool rental'].contains(category);
  static const categories = [
    'Allowance',
    'Stay rent',
    'Travel',
    'Tool rental',
    'Petty purchase',
    'Other',
  ];
  bool busy = false;
  List<Json> claims = [], pending = [];
  Json? comparison;
  ClaimView claimView = ClaimView.all;
  bool claimsLoaded = false;
  String get owner => '${api.base}|$signedInAccount';

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    reconnect.dispose();
    for (final field in [
      days,
      rate,
      expenseDate,
      description,
      vendor,
      periodStart,
      periodEnd,
      toolReference,
    ]) {
      field.dispose();
    }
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
    } catch (e) {
      if (api.token.isNotEmpty &&
          e is LedgerApiException &&
          [401, 403, 404, 422].contains(e.statusCode)) {
        claims = [];
        claimsLoaded = false;
        comparison = null;
        try {
          await refresh();
        } catch (_) {
          claims = [];
          claimsLoaded = false;
          comparison = null;
        }
      }
      message = e.toString();
    } finally {
      if (mounted) {
        setState(() => busy = false);
        reconnect.retryPending();
      }
    }
  }

  Future<void> refresh() async {
    pending = await box.pending(owner);
    final oldProject = locations.isEmpty ? null : project;
    final oldBuilding = locations.isEmpty ? null : building;
    // Drop cached server data before checking live assignments, including on errors.
    claims = [];
    claimsLoaded = false;
    comparison = null;
    final session = await api.request('me');
    locations = List<Json>.from(session['locations']);
    selected = locations.indexWhere(
      (l) => l['project'] == oldProject && l['building'] == oldBuilding,
    );
    if (selected < 0) selected = 0;
    if ((locations.isEmpty ? null : project) != oldProject ||
        (locations.isEmpty ? null : building) != oldBuilding) {
      claimView = ClaimView.all;
    }
    claims = List<Json>.from(await api.request('claims'));
    claimsLoaded = true;
    if (correction != null && correctionIsStale) {
      message = 'This returned claim changed on the server. Your form is retained; refresh and reopen the latest returned claim before saving a correction.';
    }
    comparison = locations.isEmpty
        ? null
        : await api.request(
            Uri(
              path: 'comparison',
              queryParameters: {'project': project, 'building': building},
            ).toString(),
          );
  }

  Future<void> sync() async {
    try {
      await box.sync(owner, (data) => submitQueuedClaim(api, data));
    } catch (error) {
      // A rejected claim must stay queued, including after assignment revocation.
      pending = await box.pending(owner);
      try {
        await refresh();
      } catch (_) {
        claims = [];
        claimsLoaded = false;
        comparison = null;
      }
      throw Exception(
        '$error. Unsent claims and receipts remain saved on this device. If project access was removed, contact Head Office to restore it before syncing.',
      );
    }
    await refresh();
    message = 'Saved claims synced.';
  }

  Future<void> manageProjects() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => OfficeScreen(request: api.request)),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageOperations() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OperationsScreen(
          request: api.request,
          role: role,
          account: signedInAccount,
          project: project,
          building: building,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageCustomerMeasurements() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CustomerMeasurementsScreen(
          request: api.request,
          role: role,
          account: signedInAccount,
          project: project,
          building: building,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> openCostReport() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CostReportScreen(
          request: api.request,
          account: signedInAccount,
          project: project,
          building: building,
          onExport: (path, fileName) async {
            final csv = await api.requestText(path);
            await FilePicker.platform.saveFile(
              fileName: fileName,
              bytes: utf8.encode(csv),
            );
          },
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageSubcontracts() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SubcontractsScreen(
          request: api.request,
          role: role,
          account: signedInAccount,
          project: project,
          building: building,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageTools() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ToolsScreen(
          request: api.request,
          role: role,
          account: signedInAccount,
          project: project,
          building: building,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageMaterials() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MaterialsScreen(
          request: api.request,
          role: role,
          account: signedInAccount,
          project: project,
          building: building,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> manageCommercial() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CommercialScreen(
          request: api.request,
          role: role,
          projects: locations
              .map((l) => l['project'] as String)
              .toSet()
              .toList(),
          initialProject: locations.isEmpty ? null : project,
        ),
      ),
    );
    if (!mounted) return;
    await refresh();
  }

  Future<void> login() async {
    final session = await api.request('login', {
      'account': account.trim(),
      'password': password,
    });
    if (session['locations'] == null) {
      throw Exception(
        'This service needs the assigned-project backend update.',
      );
    }
    locations = List<Json>.from(session['locations']);
    selected = 0;
    claimView = ClaimView.all;
    signedInAccount = session['account'];
    role = session['role'];
    api.token = session['token'];
    password = '';
    resetForm();
    claims = [];
    claimsLoaded = false;
    pending = [];
    comparison = null;
    if (role != 'contractor') {
      box = await (widget.openOutbox ?? Outbox.open)();
      await refresh();
      if (widget.api == null || widget.connectivityChanges != null) {
        reconnect.request();
      }
    }
  }

  void signOut() => setState(() {
    api.token = '';
    if (widget.demoLogin) password = 'local_demo_only';
    claimView = ClaimView.all;
    claims = [];
    claimsLoaded = false;
    pending = [];
    locations = [];
    comparison = null;
    message = '';
    resetForm();
  });

  Future<void> pick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'],
    );
    if (result == null) return;
    final file = result.files.single;
    if (file.size > 2097152 || file.path == null) {
      throw Exception('Choose a file up to 2 MiB');
    }
    final bytes = await File(file.path!).readAsBytes();
    attachReceipt(file.name, bytes);
  }

  void attachReceipt(String name, List<int> bytes) {
    if (bytes.length > 2097152) throw Exception('Choose a file up to 2 MiB');
    final header = latin1.decode(bytes.take(8).toList());
    if (!(header.startsWith('%PDF-') ||
        header.startsWith('\xff\xd8\xff') ||
        header.startsWith('\x89PNG\r\n\x1a\n'))) {
      throw Exception('Choose a PDF, JPEG or PNG receipt');
    }
    receipt = base64Encode(bytes);
    filename = name;
  }

  Future<void> capture() async {
    if (widget.captureReceipt != null) {
      final photo = await widget.captureReceipt!();
      if (photo != null) attachReceipt(photo.name, photo.bytes);
      return;
    }
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (photo != null) attachReceipt(photo.name, await photo.readAsBytes());
  }

  void resetForm() {
    correction = null;
    category = 'Allowance';
    kind = 'Daily';
    days.text = '1';
    expenseDate.text = today();
    for (final field in [
      rate,
      description,
      vendor,
      periodStart,
      periodEnd,
      toolReference,
    ]) {
      field.clear();
    }
    receipt = '';
    filename = '';
  }

  Future<void> correct(Json claim) async {
    if (pending.any((p) => p['_resubmit_claim'] == claim['id'])) {
      throw Exception(
        'A correction for this claim is already waiting to sync.',
      );
    }
    final evidence = await api.request("claims/${claim['id']}/receipt");
    correction = Map<String, dynamic>.from(claim);
    category = claim['category'] ?? 'Allowance';
    kind = claim['kind'];
    days.text = '${claim['days']}';
    rate.text = ((claim['rate_paise'] as int) / 100).toStringAsFixed(2);
    expenseDate.text = claim['expense_date'];
    description.text = claim['description'];
    vendor.text = claim['vendor'] ?? '';
    periodStart.text = claim['period_start'] ?? '';
    periodEnd.text = claim['period_end'] ?? '';
    toolReference.text = claim['tool_reference'] ?? '';
    receipt = evidence['receipt'];
    filename = claim['filename'];
    message =
        'Correct the returned claim above, then save it to the offline queue.';
  }

  bool validDate(String text) {
    final value = DateTime.tryParse(text);
    return value != null && value.toIso8601String().substring(0, 10) == text;
  }

  Future<void> save() async {
    final count = int.tryParse(days.text) ?? 0;
    final parts = rate.text.trim().split('.');
    if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(rate.text.trim())) {
      throw Exception('Enter a rate with up to two decimal places');
    }
    final paise =
        int.parse(parts.first) * 100 +
        (parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0);
    final date = DateTime.tryParse(expenseDate.text);
    if (date == null ||
        date.toIso8601String().substring(0, 10) != expenseDate.text) {
      throw Exception('Enter a valid date (YYYY-MM-DD)');
    }
    if (count < 1 ||
        count > 366 ||
        paise < 1 ||
        paise > 100000000 ||
        description.text.trim().isEmpty ||
        receipt.isEmpty) {
      throw Exception(
        'Enter 1–366 days, a positive rate up to ₹1,000,000, particulars and a receipt',
      );
    }
    if (usesPeriod &&
        (!validDate(periodStart.text) ||
            !validDate(periodEnd.text) ||
            periodEnd.text.compareTo(periodStart.text) < 0 ||
            (category == 'Stay rent' && vendor.text.trim().isEmpty))) {
      throw Exception(
        'Enter the vendor or landlord and a valid period in date order.',
      );
    }
    if (category == 'Tool rental' && toolReference.text.trim().isEmpty) {
      throw Exception('Enter the rented tool reference.');
    }
    if (correctionIsStale) {
      throw Exception(
        'This claim changed. Reopen the latest returned claim before saving a correction.',
      );
    }
    if (correction != null &&
        pending.any((p) => p['_resubmit_claim'] == correction!['id'])) {
      throw Exception(
        'A correction for this claim is already waiting to sync.',
      );
    }
    if (correction != null &&
        (correction!['project'] != project ||
            correction!['building'] != building)) {
      throw Exception(
        'Return to the original project/building before saving this correction.',
      );
    }
    if (correction?['hire_charge_id'] != null) {
      final original = correction!;
      if (category != 'Tool rental' ||
          count * paise != original['amount'] ||
          periodStart.text != original['period_start'] ||
          periodEnd.text != original['period_end'] ||
          toolReference.text.trim() != original['tool_reference'] ||
          vendor.text.trim() != (original['vendor'] ?? '')) {
        throw Exception(
          'This claim is linked to a hire charge. Keep its original total, period, tool and vendor; correct particulars or receipt only.',
        );
      }
    }
    await box.save(owner, {
      'client_id': const Uuid().v4(),
      'project': project,
      'building': building,
      'kind': kind,
      'expense_date': expenseDate.text,
      'days': count,
      'rate_paise': paise,
      'description': description.text.trim(),
      'filename': filename,
      'receipt': receipt,
      if (category != 'Allowance') 'category': category,
      if (category != 'Allowance' && vendor.text.trim().isNotEmpty)
        'vendor': vendor.text.trim(),
      if (usesPeriod) 'period_start': periodStart.text,
      if (usesPeriod) 'period_end': periodEnd.text,
      if (category == 'Tool rental')
        'tool_reference': toolReference.text.trim(),
      if (correction?['hire_charge_id'] != null)
        'hire_charge_id': correction!['hire_charge_id'],
      if (correction != null) '_resubmit_claim': correction!['id'],
      if (correction != null) '_resubmit_version': correction!['version'],
    });
    pending = await box.pending(owner);
    resetForm();
    message = 'Saved on this device. Ready to sync.';
  }

  Widget field(String label, TextEditingController controller, {int? limit}) =>
      TextField(
        enabled: !busy,
        controller: controller,
        maxLength: limit,
        decoration: InputDecoration(labelText: label),
      );
  Widget button(String label, Future<void> Function() action) => FilledButton(
    onPressed: busy ? null : () => run(action),
    child: Text(label),
  );

  Future<void> decide(Json claim, String action) async {
    final body = <String, dynamic>{
      'version': claim['version'],
      'action': action,
    };
    if (['Return', 'Reject'].contains(action)) {
      String reason = '';
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: Text('$action claim'),
            content: TextField(
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Reason (required)'),
              onChanged: (value) => update(() => reason = value),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Back'),
              ),
              FilledButton(
                onPressed: reason.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ),
      );
      if (accepted != true) return;
      body['reason'] = reason.trim();
    }
    if (!mounted) return;
    if (action == 'Mark payable' && claim['category'] == 'Other') {
      String? head;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('Choose expense cost head'),
            content: DropdownButton<String>(
              hint: const Text('Cost head'),
              value: head,
              items:
                  [
                        'Site overhead',
                        'Material',
                        'Direct labor',
                        'Subcontract labor',
                      ]
                      .map(
                        (value) =>
                            DropdownMenuItem(value: value, child: Text(value)),
                      )
                      .toList(),
              onChanged: (value) => update(() => head = value),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Back'),
              ),
              FilledButton(
                onPressed: head == null ? null : () => Navigator.pop(ctx, true),
                child: const Text('Mark payable'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true) return;
      body['cost_head'] = head;
    }
    if (!mounted) return;
    if (action == 'Pay') {
      String reference = '', date = today();
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Record payment'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: date,
                onChanged: (v) => date = v,
                decoration: const InputDecoration(
                  labelText: 'Payment date (YYYY-MM-DD)',
                ),
              ),
              TextField(
                onChanged: (v) => reference = v,
                decoration: const InputDecoration(
                  labelText: 'Payment reference',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Record payment'),
            ),
          ],
        ),
      );
      if (accepted != true) return;
      body.addAll({'reference': reference, 'payment_date': date});
    }
    await api.request("claims/${claim['id']}/decision", body);
    if (action == 'Cancel' && correction?['id'] == claim['id']) resetForm();
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = api.token.isNotEmpty;
    if (signedIn && role == 'contractor') {
      return ContractorScreen(
        key: ValueKey('${api.base}|$signedInAccount'),
        account: signedInAccount,
        request: api.request,
        onSignOut: signOut,
      );
    }
    final visibleClaims = claims.where(
      (c) =>
          locations.isNotEmpty &&
          c['project'] == project &&
          c['building'] == building,
    );
    final filteredClaims = filterDashboardClaims(
      visibleClaims,
      role,
      claimView,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('SiteLedger'),
        actions: [
          if (signedIn)
            TextButton(
              onPressed: busy ? null : signOut,
              child: const Text('Sign out'),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (!signedIn) ...[
                const Text('Account sign-in', style: TextStyle(fontSize: 24)),
                if (widget.demoLogin) ...[
                  const Text(
                    'Mac demo testing — choose an account to switch roles.',
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: customDemoAccount ? 'custom' : account,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Demo account',
                    ),
                    items: [
                      for (final value in demoAccounts)
                        DropdownMenuItem(
                          value: value,
                          child: Text('${roles[value]} ($value)'),
                        ),
                      const DropdownMenuItem(
                        value: 'custom',
                        child: Text('Other account'),
                      ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() {
                            customDemoAccount = value == 'custom';
                            account = customDemoAccount ? '' : value!;
                          }),
                  ),
                ],
                if (!widget.demoLogin || customDemoAccount)
                  TextFormField(
                    key: const ValueKey('sign-in-account'),
                    initialValue: account,
                    autocorrect: false,
                    onChanged: (v) => account = v,
                    decoration: const InputDecoration(labelText: 'Account'),
                  ),
                TextFormField(
                  key: const ValueKey('sign-in-password'),
                  initialValue: password,
                  obscureText: true,
                  onChanged: (v) => password = v,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                button('Sign in', login),
              ] else ...[
                Text('$signedInAccount · ${roles[role]}'),
                if (role == 'headoffice')
                  button('Manage projects and assignments', manageProjects),
                if (['headoffice', 'pm'].contains(role) && locations.isNotEmpty)
                  button('Quotations and variations', manageCommercial),
                if ([
                      'headoffice',
                      'pm',
                      'supervisor',
                      'siteengineer',
                    ].contains(role) &&
                    locations.isNotEmpty)
                  button(
                    'Customer measurements and certification',
                    manageCustomerMeasurements,
                  ),
                if (['headoffice', 'pm'].contains(role) && locations.isNotEmpty)
                  button('Actual cost report', openCostReport),
                if (locations.isNotEmpty)
                  button('Attendance and daily notes', manageOperations),
                if (locations.isNotEmpty)
                  button('Material requests and stores', manageMaterials),
                if (locations.isNotEmpty)
                  button('Tools and hire charges', manageTools),
                if (locations.isNotEmpty &&
                    [
                      'supervisor',
                      'siteengineer',
                      'pm',
                      'headoffice',
                    ].contains(role))
                  button('Subcontracts and settlement', manageSubcontracts),
                if (locations.isEmpty)
                  const Text('No assigned projects. Contact Head Office.'),
                if (locations.isNotEmpty)
                  DropdownButton<int>(
                    isExpanded: true,
                    value: selected,
                    items: [
                      for (final (i, location) in locations.indexed)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            "${location['project']} · ${location['building']}",
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (i) {
                            if (i == null || i == selected) return;
                            run(() async {
                              selected = i;
                              claimView = ClaimView.all;
                              comparison = null;
                              await refresh();
                            });
                          },
                  ),
                if (locations.isNotEmpty)
                  EmployeeDashboard(
                    role: role,
                    account: signedInAccount,
                    project: project,
                    building: building,
                    claims: visibleClaims,
                    pending: pending,
                    loaded: claimsLoaded,
                  ),
                if (comparison != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Site overhead · actual cost'),
                    subtitle: Text(
                      'Quoted ${money(comparison!['quoted_paise'])} · ${comparison!['postings']} paid postings',
                    ),
                    trailing: Text(money(comparison!['actual_paise'])),
                  ),
                if (canCreate && locations.isNotEmpty) ...[
                  const Divider(),
                  Text(
                    correction == null
                        ? (category == 'Allowance'
                              ? 'New allowance'
                              : 'New expense')
                        : 'Correct ${correction!['number']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  DropdownButton<String>(
                    key: const ValueKey('expense-category'),
                    isExpanded: true,
                    value: category,
                    items: categories
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: busy
                        ? null
                        : (v) => setState(() => category = v!),
                  ),
                  if (correction != null) ...[
                    Text(
                      'Correction stays in ${correction!['project']} / ${correction!['building']}.',
                    ),
                    TextButton(
                      onPressed: busy ? null : () => setState(resetForm),
                      child: const Text('Discard correction form'),
                    ),
                  ],
                  if (category == 'Allowance')
                    DropdownButton<String>(
                      value: kind,
                      items: ['Daily', 'Food', 'Conveyance']
                          .map(
                            (s) => DropdownMenuItem(value: s, child: Text(s)),
                          )
                          .toList(),
                      onChanged: busy ? null : (v) => setState(() => kind = v!),
                    ),
                  field('Expense date (YYYY-MM-DD)', expenseDate),
                  field(
                    category == 'Allowance' || usesPeriod ? 'Days' : 'Quantity',
                    days,
                  ),
                  field(
                    category == 'Allowance' || usesPeriod
                        ? 'Rate per day (₹)'
                        : 'Rate per unit (₹)',
                    rate,
                  ),
                  if (category != 'Allowance')
                    field(
                      category == 'Stay rent' ? 'Landlord' : 'Vendor',
                      vendor,
                      limit: 240,
                    ),
                  if (usesPeriod) ...[
                    field('Period start (YYYY-MM-DD)', periodStart),
                    field('Period end (YYYY-MM-DD)', periodEnd),
                    const Text(
                      'Enter chargeable days and the agreed rate. No automatic proration is applied.',
                    ),
                  ],
                  if (category == 'Tool rental')
                    field('Tool reference', toolReference, limit: 240),
                  field('Particulars', description, limit: 500),
                  TextButton(
                    onPressed: busy ? null : () => run(pick),
                    child: Text(
                      filename.isEmpty
                          ? 'Attach receipt (PDF or image)'
                          : filename,
                    ),
                  ),
                  if (Platform.isAndroid ||
                      Platform.isIOS ||
                      widget.captureReceipt != null)
                    TextButton(
                      onPressed: busy ? null : () => run(capture),
                      child: const Text('Take receipt photo'),
                    ),
                  button('Save to offline queue', save),
                ],
                if (canCreate) ...[
                  for (final p in pending)
                    ListTile(
                      title: Text(p['description']),
                      subtitle: Text(
                        "Waiting to sync · ${p['project']} · ${p['building']}",
                      ),
                    ),
                  if (pending.isNotEmpty) ...[
                    const Text(
                      'Sync sends all saved claims for this account, across projects.',
                    ),
                    button('Sync saved claims', sync),
                  ],
                ],
                const Divider(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Claims',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: busy ? null : () => run(refresh),
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                ClaimFilterBar(
                  role: role,
                  selected: claimView,
                  onChanged: busy
                      ? null
                      : (view) => setState(() => claimView = view),
                ),
                if (filteredClaims.isEmpty)
                  Text(
                    claimView == ClaimView.all
                        ? 'No submitted claims.'
                        : 'No claims match this filter.',
                  ),
                for (final c in filteredClaims)
                  ExpansionTile(
                    title: Text("${c['number']} · ${money(c['amount'])}"),
                    subtitle: Text(
                      [
                        c['claimant'],
                        c['status'],
                        roles[c['reviewer']],
                      ].whereType<String>().join(' · '),
                    ),
                    children: [
                      if ((c['missing_reviewers'] as List? ?? []).isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            'Head Office must assign ${(c['missing_reviewers'] as List).map((r) => roles[r] ?? r).join(', ')} before review can continue.',
                          ),
                        ),
                      ListTile(
                        title: Text(c['description']),
                        subtitle: Text(
                          "${c['expense_date']} · ${c['category'] ?? 'Allowance'}${(c['category'] ?? 'Allowance') == 'Allowance' ? ' · ${c['kind']}' : ''} · ${c['days']} × ${money(c['rate_paise'])}\n${c['filename']}",
                        ),
                      ),
                      if (c['vendor'] != null ||
                          c['period_start'] != null ||
                          c['tool_reference'] != null)
                        ListTile(
                          subtitle: Text(
                            [
                              c['vendor'],
                              c['tool_reference'],
                              if (c['period_start'] != null)
                                "${c['period_start']} to ${c['period_end']}",
                            ].whereType<String>().join(' · '),
                          ),
                        ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => run(() async {
                                final evidence = await api.request(
                                  "claims/${c['id']}/receipt",
                                );
                                await FilePicker.platform.saveFile(
                                  fileName:
                                      "${c['number']}-receipt.${c['filename'].toString().split('.').last.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}",
                                  bytes: base64Decode(evidence['receipt']),
                                );
                              }),
                        child: const Text('Save receipt'),
                      ),
                      if (c['cost_head'] != null)
                        Text("Cost head: ${c['cost_head']}"),
                      if (c['payment'] != null)
                        ListTile(
                          title: Text("Paid ${c['payment']['paid_on']}"),
                          subtitle: Text(c['payment']['reference']),
                        ),
                      for (final e in c['history'])
                        ListTile(
                          dense: true,
                          title: Text(
                            "${roles[e['actor']] ?? e['actor']} · ${e['action']}",
                          ),
                          subtitle: Text(
                            [
                              "${e['at']} UTC",
                              if (e['cycle'] != null) "Cycle ${e['cycle']}",
                              if ((e['reason'] ?? '').toString().isNotEmpty)
                                e['reason'],
                              if (e['cost_head'] != null)
                                'Cost head: ${e['cost_head']}',
                            ].join(' · '),
                          ),
                        ),
                      for (final submission
                          in (c['submissions'] as List? ?? []))
                        ListTile(
                          dense: true,
                          title: Text(
                            "Submission cycle ${submission['cycle']}",
                          ),
                          subtitle: Text(
                            "${submission['expense_date']} · ${submission['category'] ?? 'Allowance'} · ${submission['description']}\n${submission['days']} × ${money(submission['rate_paise'])} = ${money(submission['amount'])}\n${submission['filename']}",
                          ),
                        ),
                      if (c['claimant'] == signedInAccount &&
                          c['status'] == 'Returned' &&
                          canCreate)
                        if (pending.any((p) => p['_resubmit_claim'] == c['id']))
                          const Text('Correction waiting to sync')
                        else
                          button('Correct and resubmit', () => correct(c)),
                      if (c['claimant'] == signedInAccount &&
                          [
                            'Submitted',
                            'Returned',
                            'Approved',
                            'Payable',
                          ].contains(c['status']))
                        if (pending.any((p) => p['_resubmit_claim'] == c['id']))
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text(
                              'Sync the pending correction before cancelling this claim.',
                            ),
                          )
                        else
                          button('Cancel claim', () => decide(c, 'Cancel')),
                      if (claimNeedsDecision(c, role) &&
                          c['claimant'] != signedInAccount)
                        Builder(
                          builder: (_) {
                            final action = {
                              'Submitted': 'Approve',
                              'Approved': 'Mark payable',
                              'Payable': 'Pay',
                            }[c['status']]!;
                            return Column(
                              children: [
                                button(action, () => decide(c, action)),
                                button('Return', () => decide(c, 'Return')),
                                button('Reject', () => decide(c, 'Reject')),
                              ],
                            );
                          },
                        ),
                    ],
                  ),
              ],
              if (busy) const LinearProgressIndicator(),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(message),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
