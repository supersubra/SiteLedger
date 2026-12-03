import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/cost_report.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/office.dart';

import 'session_assignment_test.dart' as session;

Json _report({String reference = 'DC-17', int postingCount = 1}) => {
  'actual_paise': 145000,
  'posting_count': postingCount,
  'page_size': 50,
  'packages': [
    {'id': 7, 'name': 'Cabling'},
  ],
  'heads': [
    {'cost_head': 'Material', 'actual_paise': 145000, 'posting_count': 1},
  ],
  'quotation': {
    'original_paise': 2000000,
    'approved_paise': 2000000,
    'entitled_paise': 2350000,
  },
  'rows': [
    {
      'source': 'dispatch',
      'source_id': 5,
      'cost_head': 'Material',
      'amount_paise': 145000,
      'posted_on': '2026-12-01',
      'package_id': 7,
      'package_name': 'Cabling',
      'reference': reference,
      'description': 'Approved dispatch',
    },
  ],
};

Widget _screen(
  OfficeRequest request, {
  String account = 'pm',
  String building = 'North',
}) => MaterialApp(
  home: CostReportScreen(
    request: request,
    account: account,
    project: 'Hospital',
    building: building,
  ),
);

void main() {
  testWidgets(
    'exports the CSV with the applied filters and no page parameter',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final exports = <(String, String)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: CostReportScreen(
            request: (path, [body]) async => _report(),
            account: 'pm',
            project: 'Hospital',
            building: 'North',
            onExport: (path, fileName) async => exports.add((path, fileName)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'From date'),
        '2026-12-01',
      );
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Export CSV with applied filters'));
      await tester.pumpAndSettle();
      expect(exports, hasLength(1));
      final uri = Uri.parse(exports.single.$1);
      expect(uri.path, 'cost-report.csv');
      expect(uri.queryParameters, {
        'project': 'Hospital',
        'building': 'North',
        'from_date': '2026-12-01',
      });
      expect(exports.single.$2, 'cost-report-Hospital-North.csv');
    },
  );

  testWidgets('hides the export action when no export handler is provided', (
    tester,
  ) async {
    await tester.pumpWidget(_screen((path, [body]) async => _report()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Export CSV with applied filters'), findsNothing);
  });

  testWidgets(
    'applies date, head, source and package filters and pages with them',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final calls = <Map<String, String>>[];
      await tester.pumpWidget(
        _screen((path, [body]) async {
          expect(body, isNull);
          final uri = Uri.parse(path);
          expect(uri.path, 'cost-report');
          calls.add(uri.queryParameters);
          return _report(postingCount: 51);
        }),
      );
      await tester.pumpAndSettle();
      expect(calls.single, {
        'project': 'Hospital',
        'building': 'North',
        'page': '1',
      });
      final dropdowns = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButtonFormField<String> ||
            widget is DropdownButtonFormField<int>,
      );
      const selections = ['Material', 'Material dispatch', '#7 · Cabling'];
      for (final (index, value) in selections.indexed) {
        await tester.tap(dropdowns.at(index));
        await tester.pumpAndSettle();
        await tester.tap(find.text(value).last);
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.widgetWithText(TextFormField, 'From date'),
        '2026-12-01',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'To date'),
        '2026-12-02',
      );
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      final filters = {
        'project': 'Hospital',
        'building': 'North',
        'page': '1',
        'cost_head': 'Material',
        'source': 'dispatch',
        'package_id': '7',
        'from_date': '2026-12-01',
        'to_date': '2026-12-02',
      };
      expect(calls.last, filters);
      expect(find.text('Total actual cost · ₹1450.00'), findsOneWidget);
      expect(
        find.text('Including approved variations · ₹23500.00'),
        findsOneWidget,
      );
      await tester.tap(find.text('Material dispatch #5'));
      await tester.pumpAndSettle();
      expect(find.text('Reference · DC-17'), findsOneWidget);
      await tester.ensureVisible(find.text('Next page'));
      await tester.tap(find.text('Next page'));
      await tester.pumpAndSettle();
      expect(calls.last, {...filters, 'page': '2'});
    },
  );

  testWidgets(
    'failed refresh clears report, quotation and work package details',
    (tester) async {
      var revoked = false;
      await tester.pumpWidget(
        _screen((path, [body]) async {
          if (revoked) throw const LedgerApiException(403, 'Access revoked');
          return _report();
        }),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Material dispatch #5'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Material dispatch #5'), findsOneWidget);
      revoked = true;
      await tester.tap(find.byTooltip('Refresh cost report'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Report unavailable.'), findsOneWidget);
      expect(find.text('Material dispatch #5'), findsNothing);
      expect(find.text('Project-wide quotation'), findsNothing);
      expect(find.text('#7 · Cabling'), findsNothing);
    },
  );

  testWidgets('ignores an earlier response after account and building change', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final first = Completer<Json>();
    Future<dynamic> request(String path, [Json? body]) async {
      if (Uri.parse(path).queryParameters['building'] == 'North') {
        return first.future;
      }
      return _report(reference: 'SOUTH-5');
    }

    await tester.pumpWidget(_screen(request));
    await tester.pumpWidget(
      _screen(request, account: 'other.pm', building: 'South'),
    );
    await tester.pumpAndSettle();
    first.complete(_report());
    await tester.pumpAndSettle();
    expect(find.text('Hospital · South'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Material dispatch #5'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Material dispatch #5'));
    await tester.pumpAndSettle();
    expect(find.text('Reference · SOUTH-5'), findsOneWidget);
    expect(find.text('Reference · DC-17'), findsNothing);
  });

  testWidgets('assigned PM can open the report for the selected location', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _ReportApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          api: api,
          openOutbox: () async => session.MemoryQueue(),
        ),
      ),
    );
    await session.signIn(tester, 'pm.one');
    await tester.tap(find.text('Actual cost report'));
    await tester.pumpAndSettle();
    expect(find.byType(CostReportScreen), findsOneWidget);
    expect(api.reportQuery, {
      'project': 'Job pm.one',
      'building': 'Main',
      'page': '1',
    });
  });
}

class _ReportApi extends session.SessionApi {
  Map<String, String>? reportQuery;

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    final uri = Uri.parse(path);
    if (uri.path == 'cost-report') {
      reportQuery = uri.queryParameters;
      return _report();
    }
    final response = await super.request(path, body);
    if (path == 'login' || path == 'me') {
      return {...response as Json, 'role': 'pm'};
    }
    return response;
  }
}
