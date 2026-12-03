import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/commercial.dart';
import 'package:siteledger/ledger.dart';

Json line({int quantity = 1000, int rate = 25000, int? source}) => {
  'package_id': 3,
  'description': 'Cable supply',
  'unit': 'm',
  'cost_head': 'Material',
  'quantity_milli': quantity,
  'rate_paise': rate,
  'gst_basis_points': 1800,
  'source_variation_id': source,
};
Json state({
  List<Json> quotes = const [],
  List<Json> changes = const [],
  List<Json> entitlement = const [],
}) => {
  'project': 'Hospital',
  'breakdown_depth': 3,
  'packages': [
    {'id': 3, 'name': 'Cable', 'level': 3, 'parent_id': 2},
  ],
  'quotations': quotes,
  'variations': changes,
  'entitlements': entitlement,
};
Json quote({List<Json>? lines, List<int> incorporated = const []}) => {
  'id': 1,
  'revision': 1,
  'status': 'Approved',
  'description': 'Original',
  'lines': lines ?? [line()],
  'incorporated_variation_ids': incorporated,
  'events': [],
};
Future<void> setup(
  WidgetTester tester,
  Future<dynamic> Function(String, [Json?]) request, {
  String role = 'headoffice',
  double width = 1000,
}) async {
  tester.view.physicalSize = Size(width, 1700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: CommercialScreen(
        request: request,
        role: role,
        projects: const ['Hospital'],
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> addLine(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Add line'));
  await tester.tap(find.text('Add line'));
  await tester.pumpAndSettle();
  for (final entry in {
    'Line description': 'Cable supply',
    'Unit': 'm',
    'Quantity (up to 3 decimals)': '1.250',
    'Rate (₹)': '200.00',
  }.entries) {
    await tester.enterText(
      find.widgetWithText(TextField, entry.key),
      entry.value,
    );
  }
  await tester.ensureVisible(find.text('Save line'));
  await tester.tap(find.text('Save line'));
  await tester.pumpAndSettle();
}

void main() {
  test('fixed point parsing uses exact paise and milliunits', () {
    expect(commercialFixed('0.01', 2), 1);
    expect(commercialFixed('1.250', 3), 1250);
    expect(commercialFixed('18', 2), 1800);
    for (final value in ['1.001', '-2', 'NaN', '1e2', '']) {
      expect(() => commercialFixed(value, 2), throwsFormatException);
    }
  });
  testWidgets(
    'original quotation retry retains frozen UUID and complete line content on phone',
    (tester) async {
      final attempts = <String>[];
      final bodies = <Json>[];
      Future<dynamic> request(String path, [Json? body]) async {
        if (body == null) return state();
        attempts.add(jsonEncode(body));
        bodies.add(body);
        if (attempts.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 1};
      }

      await setup(tester, request, width: 390);
      await tester.enterText(
        find.widgetWithText(TextField, 'Commercial description'),
        'First quote',
      );
      await addLine(tester);
      await tester.ensureVisible(find.text('Save quotation snapshot'));
      await tester.tap(find.text('Save quotation snapshot'));
      await tester.pumpAndSettle();
      expect(
        find.text('Lost acknowledgment', skipOffstage: false),
        findsNothing,
      );
      expect(find.textContaining('Lost acknowledgment'), findsOneWidget);
      await tester.ensureVisible(find.text('Retry saved submission'));
      await tester.tap(find.text('Retry saved submission'));
      await tester.pumpAndSettle();
      expect(attempts.length, 2);
      expect(attempts[0], attempts[1]);
      final payload = bodies.first;
      expect(payload['base_revision_id'], null);
      expect(payload['incorporated_variation_ids'], isEmpty);
      expect((payload['lines'] as List).single['quantity_milli'], 1250);
      expect((payload['lines'] as List).single['rate_paise'], 20000);
      expect(find.text('Quotation snapshot saved.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'revision retains prior variation tranche and incorporates extra quantity once',
    (tester) async {
      Json? posted;
      final existing = line(quantity: 2000, rate: 30000, source: 7);
      final extra = line(quantity: 500, rate: 40000);
      Future<dynamic> request(String path, [Json? body]) async {
        if (body != null) {
          posted = body;
          return {'id': 2};
        }
        return state(
          quotes: [
            quote(lines: [line(), existing], incorporated: [7]),
          ],
          changes: [
            {
              'id': 7,
              'status': 'Approved',
              'description': 'Previous change',
              'lines': [line(quantity: 2000, rate: 30000)],
              'events': [],
            },
            {
              'id': 8,
              'status': 'Approved',
              'description': 'More cable',
              'lines': [extra],
              'events': [],
            },
          ],
        );
      }

      await setup(tester, request);
      await tester.tap(find.text('Prepare revision from approved quotation'));
      await tester.pumpAndSettle();
      final previous = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Variation #7 · Previous change'),
      );
      expect(previous.value, isTrue);
      expect(previous.onChanged, isNull);
      await tester.ensureVisible(find.text('Variation #8 · More cable'));
      await tester.tap(find.text('Variation #8 · More cable'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Commercial description'),
        'Revision with extra cable',
      );
      await tester.ensureVisible(find.text('Save quotation snapshot'));
      await tester.tap(find.text('Save quotation snapshot'));
      await tester.pumpAndSettle();
      expect(posted!['base_revision_id'], 1);
      expect(posted!['incorporated_variation_ids'], [7, 8]);
      final sent = List<Json>.from(posted!['lines']);
      expect(sent.length, 3);
      expect(sent.where((l) => l['source_variation_id'] == 7).single, existing);
      expect(
        sent
            .where((l) => l['source_variation_id'] == 8)
            .single['quantity_milli'],
        500,
      );
    },
  );
  testWidgets(
    'PM proposes extra work and cannot approve Head Office decisions',
    (tester) async {
      String? postedPath;
      Json? posted;
      Future<dynamic> request(String path, [Json? body]) async {
        if (body != null) {
          postedPath = path;
          posted = body;
          return {'id': 1};
        }
        return state(
          changes: [
            {
              'id': 5,
              'status': 'PendingHO',
              'description': 'Earlier extra',
              'lines': [line()],
              'events': [],
            },
          ],
        );
      }

      await setup(tester, request);
      // Rebuild for PM so permission-specific actions have independent coverage.
      await tester.pumpWidget(
        MaterialApp(
          home: CommercialScreen(
            key: const ValueKey('pm'),
            request: request,
            role: 'pm',
            projects: const ['Hospital'],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Commercial description'),
        'Extra cable',
      );
      await addLine(tester);
      await tester.ensureVisible(
        find.text('Approve as PM and send to Head Office'),
      );
      await tester.tap(find.text('Approve as PM and send to Head Office'));
      await tester.pumpAndSettle();
      expect(postedPath, 'commercial/variations');
      expect(posted!.containsKey('base_revision_id'), isFalse);
      expect(
        (posted!['lines'] as List).single.containsKey('source_variation_id'),
        isFalse,
      );
      await tester.ensureVisible(find.text('Variation #5 · PendingHO'));
      await tester.tap(find.text('Variation #5 · PendingHO'));
      await tester.pumpAndSettle();
      expect(find.text('Approve variation #5'), findsNothing);
      expect(find.text('Reject variation #5'), findsNothing);
    },
  );
  testWidgets(
    'failed refresh removes previously visible entitlement and history',
    (tester) async {
      bool fail = false;
      Future<dynamic> request(String path, [Json? body]) async {
        if (fail) throw Exception('Access removed');
        return state(quotes: [quote()], entitlement: [line()]);
      }

      await setup(tester, request);
      expect(find.text('Quotation revision 1 · Approved'), findsOneWidget);
      fail = true;
      await tester.tap(find.byTooltip('Refresh commercial data'));
      await tester.pumpAndSettle();
      expect(find.text('Quotation revision 1 · Approved'), findsNothing);
      expect(find.text('Current approved entitlement'), findsNothing);
      expect(find.textContaining('Access removed'), findsOneWidget);
    },
  );
  testWidgets('leaving the commercial screen during a submission is safe', (
    tester,
  ) async {
    final response = Completer<Json>();
    Future<dynamic> request(String path, [Json? body]) async {
      if (body != null) return response.future;
      return state(quotes: [quote()]);
    }

    await setup(tester, request);
    await tester.tap(find.text('Prepare revision from approved quotation'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Commercial description'),
      'Next revision',
    );
    await tester.ensureVisible(find.text('Save quotation snapshot'));
    await tester.tap(find.text('Save quotation snapshot'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    response.complete({'id': 2});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'revision quantity can be corrected again within approved original and large values are rejected',
    (tester) async {
      Json? posted;
      Future<dynamic> request(String path, [Json? body]) async {
        if (body != null) {
          posted = body;
          return {'id': 2};
        }
        return state(quotes: [quote()]);
      }

      await setup(tester, request);
      await tester.tap(find.text('Prepare revision from approved quotation'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit line 1'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Quantity (up to 3 decimals)'),
        '999999999999',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Rate (₹)'),
        '999999999999',
      );
      await tester.tap(find.text('Save line'));
      await tester.pumpAndSettle();
      // A quotation cannot increase the original quantity, regardless of magnitude.
      expect(find.textContaining('Extra quantity requires'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Quantity (up to 3 decimals)'),
        '0.500',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Rate (₹)'),
        '250.00',
      );
      await tester.tap(find.text('Save line'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit line 1'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Quantity (up to 3 decimals)'),
        '0.750',
      );
      await tester.tap(find.text('Save line'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Commercial description'),
        'Reduce original quantity',
      );
      await tester.ensureVisible(find.text('Save quotation snapshot'));
      await tester.tap(find.text('Save quotation snapshot'));
      await tester.pumpAndSettle();
      expect((posted!['lines'] as List).single['quantity_milli'], 750);
    },
  );
}
