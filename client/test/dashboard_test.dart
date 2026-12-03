import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/dashboard.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';

import 'session_assignment_test.dart' as session;

Json claim(
  String status, {
  String? reviewer,
  String account = 'field',
  String project = 'Hospital',
  String building = 'Main',
  int amount = 120000,
}) => {
  'status': status,
  'reviewer': reviewer,
  'claimant': account,
  'project': project,
  'building': building,
  'amount': amount,
};

class RelocatedApi extends session.SessionApi {
  bool moved = false;
  @override
  List<Json> get places => moved
      ? [
          {'project': 'Replacement job', 'building': 'New block'},
        ]
      : super.places;
}

class FailingDashboardApi extends session.SessionApi {
  bool failed = false;
  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (failed && path == 'claims') throw Exception('Service unavailable');
    return super.request(path, body);
  }
}

void main() {
  test('technician totals isolate own selected building and keep device queue separate', () {
    final summary = ClaimDashboardSummary(
      role: 'technician',
      account: 'field',
      project: 'Hospital',
      building: 'Main',
      claims: [
        claim('Submitted', reviewer: 'supervisor'),
        claim('Paid', amount: 30000),
        claim('Payable', account: 'other'),
        claim('Paid', building: 'Other'),
        claim('Paid', project: 'Other'),
      ],
      pending: [
        {'project': 'Hospital', 'building': 'Main'},
        {'project': 'Other', 'building': 'Main'},
      ],
    );
    expect(summary.metrics[0].count, 1);
    expect(summary.metrics[0].amount, BigInt.from(120000));
    expect(summary.metrics[1].count, 1);
    expect(summary.metrics[1].amount, BigInt.from(30000));
    expect(summary.localPending, 1);
  });
  test(
    'decision filters include only the current actionable reviewer and state',
    () {
      final claims = [
        claim('Submitted', reviewer: 'supervisor'),
        claim('Submitted', reviewer: 'siteengineer'),
        claim('Paid', reviewer: 'supervisor'),
        claim('Approved', reviewer: 'headoffice'),
        claim('Payable', reviewer: 'headoffice'),
        claim('Submitted', reviewer: 'pm'),
      ];
      expect(filterDashboardClaims(claims, 'supervisor', ClaimView.decision), [
        claims[0],
      ]);
      expect(
        filterDashboardClaims(claims, 'siteengineer', ClaimView.decision),
        [claims[1]],
      );
      expect(filterDashboardClaims(claims, 'pm', ClaimView.decision), [
        claims[5],
      ]);
      expect(filterDashboardClaims(claims, 'headoffice', ClaimView.decision), [
        claims[3],
        claims[4],
      ]);
      expect(filterDashboardClaims(claims, 'headoffice', ClaimView.payment), [
        claims[4],
      ]);
      expect(
        filterDashboardClaims(claims, 'technician', ClaimView.decision),
        isEmpty,
      );
    },
  );
  test(
    'Head Office separates payment stages and totals use arbitrary precision',
    () {
      final summary = ClaimDashboardSummary(
        role: 'headoffice',
        account: 'office',
        project: 'Hospital',
        building: 'Main',
        claims: [
          claim('Approved', reviewer: 'headoffice', amount: 100),
          claim('Payable', reviewer: 'headoffice', amount: 200),
          claim('Paid', amount: 9000000000000000000),
          claim('Paid', amount: 9000000000000000000),
        ],
        pending: [],
      );
      expect(summary.metrics.map((m) => m.count), [1, 1, 2]);
      expect(summary.metrics[2].amount, BigInt.parse('18000000000000000000'));
      expect(
        summary.metrics[2].text,
        'Paid claims: 2 · ₹180000000000000000.00',
      );
    },
  );
  testWidgets(
    'each employee role gets a compact useful dashboard at phone width',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final titles = {
        'technician': 'My expense overview',
        'supervisor': 'Supervisor review desk',
        'siteengineer': 'Site Engineer review desk',
        'pm': 'Project Manager overview',
        'headoffice': 'Head Office payment desk',
      };
      for (final entry in titles.entries) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EmployeeDashboard(
                role: entry.key,
                account: 'field',
                project: 'Hospital',
                building: 'Main',
                claims: [claim('Submitted', reviewer: entry.key)],
                pending: const [],
              ),
            ),
          ),
        );
        expect(find.text(entry.value), findsOneWidget);
        expect(find.text('For Hospital / Main'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'account switch resets a claim filter and dashboard queue ownership',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = session.SessionApi();
      final box = session.MemoryQueue();
      await box.save('${api.base}|one', {
        'project': 'Job one',
        'building': 'Main',
        'description': 'Saved one',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(api: api, openOutbox: () async => box),
        ),
      );
      await session.signIn(tester, 'one');
      expect(find.text('Waiting to sync: 1 (device only)'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Paid'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'));
      await tester.pumpAndSettle();
      expect(find.text('No claims match this filter.'), findsOneWidget);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await session.signIn(tester, 'two');
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
            .selected,
        isTrue,
      );
      expect(find.text('Waiting to sync: 0 (device only)'), findsOneWidget);
      expect(find.textContaining('EXP-two'), findsOneWidget);
      expect(find.textContaining('EXP-one'), findsNothing);
    },
  );
  testWidgets('live location reassignment resets a stale claim filter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = RelocatedApi();
    final box = session.MemoryQueue();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(api: api, openOutbox: () async => box),
      ),
    );
    await session.signIn(tester, 'one');
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Paid'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'));
    await tester.pumpAndSettle();
    api.moved = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
          .selected,
      isTrue,
    );
    expect(find.text('For Replacement job / New block'), findsOneWidget);
    expect(find.textContaining('EXP-one'), findsNothing);
  });
  testWidgets(
    'failed server refresh never presents zero live totals and retains device count',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FailingDashboardApi();
      final box = session.MemoryQueue();
      await box.save('${api.base}|one', {
        'project': 'Job one',
        'building': 'Main',
        'description': 'Saved one',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(api: api, openOutbox: () async => box),
        ),
      );
      await session.signIn(tester, 'one');
      expect(find.text('Submitted unpaid: 1 · ₹1200.00'), findsOneWidget);
      api.failed = true;
      await tester.ensureVisible(find.byTooltip('Refresh'));
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Refresh to load current claim totals'), findsOneWidget);
      expect(find.text('Submitted unpaid: 0 · ₹0.00'), findsNothing);
      expect(find.text('Waiting to sync: 1 (device only)'), findsOneWidget);
    },
  );
}
