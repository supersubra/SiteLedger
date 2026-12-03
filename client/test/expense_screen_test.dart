import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/dashboard.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';

import 'session_assignment_test.dart' as session;

class ExpenseApi extends LedgerApi {
  ExpenseApi({this.role = 'technician', this.rows = const []})
    : super(Uri.parse('http://expense-test'));
  final String role;
  List<Json> rows;
  final writes = <Json>[];
  final locations = <Json>[
    {'project': 'Hospital', 'building': 'Main'},
    {'project': 'Hospital', 'building': 'Other'},
  ];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path == 'login') {
      return {
        'token': 'test',
        'account': 'field',
        'role': role,
        'locations': locations,
      };
    }
    if (path == 'me') {
      return {'account': 'field', 'role': role, 'locations': locations};
    }
    if (path == 'claims' && body == null) return rows;
    if (path.startsWith('comparison')) {
      return {'quoted_paise': 0, 'postings': 0, 'actual_paise': 0};
    }
    if (path.endsWith('/receipt')) {
      return {'receipt': base64Encode(utf8.encode('%PDF-test'))};
    }
    if (body != null) {
      writes.add({'path': path, ...body});
      return {
        'client_id': body['client_id'] ?? body['claim']?['client_id'],
        'number': 'EXP-0001',
      };
    }
    throw StateError('Unexpected $path');
  }
}

Json returnedClaim() => {
  'id': 1,
  'number': 'EXP-0001',
  'amount': 120000,
  'project': 'Hospital',
  'building': 'Main',
  'claimant': 'field',
  'missing_reviewers': ['siteengineer'],
  'status': 'Returned',
  'reviewer': null,
  'version': 3,
  'description': 'Original allowance',
  'expense_date': '2026-12-01',
  'kind': 'Daily',
  'days': 3,
  'rate_paise': 40000,
  'filename': 'original.pdf',
  'payment': null,
  'history': <Json>[
    {
      'actor': 'lead',
      'action': 'Return',
      'at': '2026-12-02',
      'reason': 'Correct day count',
      'cycle': 1,
    },
  ],
  'submissions': <Json>[
    {
      'cycle': 1,
      'expense_date': '2026-12-01',
      'description': 'Original allowance',
      'days': 3,
      'rate_paise': 40000,
      'amount': 120000,
      'filename': 'original.pdf',
    },
  ],
};

Future<void> start(
  WidgetTester tester,
  ExpenseApi api,
  session.MemoryQueue box, {
  Stream<bool>? events,
}) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: LedgerScreen(
        api: api,
        openOutbox: () async => box,
        connectivityChanges: events,
        captureReceipt: () async =>
            (name: 'camera.jpg', bytes: [255, 216, 255, 1, 2]),
      ),
    ),
  );
  await session.signIn(tester, 'field');
}

Future<void> enter(WidgetTester tester, String label, String text) async {
  final finder = find.widgetWithText(TextField, label);
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> tap(WidgetTester tester, String label) async {
  final finder = find.text(label).last;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'supervisor captures rental evidence and queues exact money and period',
    (tester) async {
      final api = ExpenseApi(role: 'supervisor');
      final box = session.MemoryQueue();
      await start(tester, api, box);
      await tester.tap(find.byKey(const ValueKey('expense-category')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tool rental').last);
      await tester.pumpAndSettle();
      await enter(tester, 'Days', '2');
      await enter(tester, 'Rate per day (₹)', '250.01');
      await enter(tester, 'Vendor', 'Tool shop');
      await enter(tester, 'Period start (YYYY-MM-DD)', '2026-12-01');
      await enter(tester, 'Period end (YYYY-MM-DD)', '2026-12-02');
      await enter(tester, 'Tool reference', 'SC-1');
      await enter(tester, 'Particulars', 'Scaffolding hire');
      await tap(tester, 'Take receipt photo');
      await tap(tester, 'Save to offline queue');
      final queued = (await box.pending('${api.base}|field')).single;
      expect(queued['category'], 'Tool rental');
      expect(queued['days'], 2);
      expect(queued['rate_paise'], 25001);
      expect(queued['tool_reference'], 'SC-1');
      expect(queued['period_end'], '2026-12-02');
      expect(base64Decode(queued['receipt']), [255, 216, 255, 1, 2]);
      expect(api.writes, isEmpty);
      expect(find.text('Waiting to sync: 1 (device only)'), findsOneWidget);
    },
  );

  testWidgets(
    'returned claim retains history and saves correction with original location and version',
    (tester) async {
      final api = ExpenseApi(rows: [returnedClaim()]);
      final box = session.MemoryQueue();
      await start(tester, api, box);
      await tap(tester, 'EXP-0001 · ₹1200.00');
      expect(find.textContaining('Correct day count'), findsOneWidget);
      expect(find.text('Submission cycle 1'), findsOneWidget);
      expect(
        find.text(
          'Head Office must assign Site Engineer before review can continue.',
        ),
        findsOneWidget,
      );
      await tap(tester, 'Correct and resubmit');
      await enter(tester, 'Days', '2');
      await enter(tester, 'Particulars', 'Corrected allowance');
      await tap(tester, 'Save to offline queue');
      final queued = (await box.pending('${api.base}|field')).single;
      expect(queued['_resubmit_claim'], 1);
      expect(queued['_resubmit_version'], 3);
      expect(queued['project'], 'Hospital');
      expect(queued['building'], 'Main');
      expect(queued['days'], 2);
      expect(queued['filename'], 'original.pdf');
      await tap(tester, 'EXP-0001 · ₹1200.00');
      expect(find.text('Cancel claim'), findsNothing);
      expect(
        find.text('Sync the pending correction before cancelling this claim.'),
        findsOneWidget,
      );
      await tap(tester, 'Sync saved claims');
      final sent = api.writes.single;
      expect(sent['path'], 'claims/1/resubmit');
      expect(sent['version'], 3);
      expect(sent['claim']['description'], 'Corrected allowance');
      expect(sent['claim'].containsKey('_resubmit_claim'), isFalse);
      expect(await box.pending('${api.base}|field'), isEmpty);
    },
  );

  testWidgets(
    'linked hire correction retains charge link and refuses changed financial facts before queueing',
    (tester) async {
      final linked = returnedClaim()
        ..addAll({
          'category': 'Tool rental',
          'hire_charge_id': 7,
          'tool_reference': 'SC-1',
          'vendor': 'Tool shop',
          'period_start': '2026-12-01',
          'period_end': '2026-12-02',
        });
      final api = ExpenseApi(rows: [linked]);
      final box = session.MemoryQueue();
      await start(tester, api, box);
      await tap(tester, 'EXP-0001 · ₹1200.00');
      await tap(tester, 'Correct and resubmit');
      await enter(tester, 'Days', '2');
      await tap(tester, 'Save to offline queue');
      expect(await box.pending('${api.base}|field'), isEmpty);
      expect(find.textContaining('Keep its original total'), findsOneWidget);
      await enter(tester, 'Days', '3');
      await enter(tester, 'Particulars', 'Clearer rental explanation');
      await tap(tester, 'Save to offline queue');
      final queued = (await box.pending('${api.base}|field')).single;
      expect(queued['hire_charge_id'], 7);
      expect(queued['description'], 'Clearer rental explanation');
      expect(queued['period_end'], '2026-12-02');
      await tap(tester, 'Sync saved claims');
      expect(api.writes.single['claim']['hire_charge_id'], 7);
      expect(await box.pending('${api.base}|field'), isEmpty);
    },
  );

  testWidgets('return requires a reason and own claims cannot be reviewed', (
    tester,
  ) async {
    final own = returnedClaim()
      ..addAll({'status': 'Submitted', 'reviewer': 'supervisor'});
    final other = {...own, 'id': 2, 'number': 'EXP-0002', 'claimant': 'other'};
    final api = ExpenseApi(role: 'supervisor', rows: [own, other]);
    await start(tester, api, session.MemoryQueue());
    await tap(tester, 'EXP-0001 · ₹1200.00');
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Cancel claim'), findsOneWidget);
    await tap(tester, 'EXP-0002 · ₹1200.00');
    await tester.ensureVisible(find.text('Return'));
    await tester.tap(find.text('Return'));
    await tester.pump(const Duration(milliseconds: 300));
    final confirm = find.widgetWithText(FilledButton, 'Return').last;
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await enter(tester, 'Reason (required)', 'Please attach clearer proof');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(api.writes.single['action'], 'Return');
    expect(api.writes.single['reason'], 'Please attach clearer proof');
    expect(api.writes.single['version'], 3);
  });

  testWidgets(
    'reconnect syncs a durable claim once for the signed-in account',
    (tester) async {
      final api = ExpenseApi();
      final box = session.MemoryQueue();
      final events = StreamController<bool>();
      addTearDown(events.close);
      await start(tester, api, box, events: events.stream);
      await enter(tester, 'Rate per day (₹)', '400');
      await enter(tester, 'Particulars', 'Reconnect allowance');
      await tap(tester, 'Take receipt photo');
      await tap(tester, 'Save to offline queue');
      // A login sync request with no queued data may already be held. Either a
      // pending online request or the next reconnect sends the same UUID once.
      events.add(true);
      events.add(true);
      await tester.pumpAndSettle();
      expect(api.writes, hasLength(1));
      expect(await box.pending('${api.base}|field'), isEmpty);
    },
  );

  testWidgets(
    'Head Office must choose Other expense cost head before marking payable',
    (tester) async {
      final claim = {
        ...returnedClaim(),
        'claimant': 'other',
        'category': 'Other',
        'status': 'Approved',
        'reviewer': 'headoffice',
        'cost_head': null,
      };
      final api = ExpenseApi(role: 'headoffice', rows: [claim]);
      await start(tester, api, session.MemoryQueue());
      await tap(tester, 'EXP-0001 · ₹1200.00');
      await tester.ensureVisible(find.text('Mark payable'));
      await tester.tap(find.text('Mark payable'));
      await tester.pump(const Duration(milliseconds: 300));
      final confirm = find.widgetWithText(FilledButton, 'Mark payable').last;
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Material').last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(api.writes.single['action'], 'Mark payable');
      expect(api.writes.single['cost_head'], 'Material');
    },
  );

  test(
    'terminal rejected and cancelled claims are excluded from unpaid totals',
    () {
      final rows = [
        {...returnedClaim(), 'status': 'Cancelled'},
        {...returnedClaim(), 'status': 'Rejected'},
        {...returnedClaim(), 'status': 'Returned'},
        {...returnedClaim(), 'status': 'Paid'},
      ];
      final summary = ClaimDashboardSummary(
        role: 'technician',
        account: 'field',
        project: 'Hospital',
        building: 'Main',
        claims: rows,
        pending: [],
      );
      expect(summary.metrics.first.count, 1);
      expect(
        filterDashboardClaims(rows, 'technician', ClaimView.unpaid).length,
        1,
      );
    },
  );
}
