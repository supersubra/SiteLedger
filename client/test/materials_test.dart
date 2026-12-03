import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/materials.dart';
import 'package:siteledger/office.dart';

Json fixture({String creator = 'technician', bool history = true}) => {
  'packages': [
    {'id': 3, 'name': 'Wiring'},
  ],
  'estimates': [
    {
      'id': 1,
      'item': 'CABLE',
      'package_id': 3,
      'supply': 'Company',
      'unit': 'm',
      'quantity_milli': 100000,
      'amount_paise': 800000,
    },
    {
      'id': 2,
      'item': 'PANEL',
      'package_id': 3,
      'supply': 'Client',
      'unit': 'Nos',
      'quantity_milli': 2000,
      'amount_paise': 0,
    },
  ],
  'route': ['siteengineer', 'pm'],
  'requests': history
      ? [
          {
            'id': 1,
            'number': 'MR-0001',
            'estimate_id': 1,
            'quantity_milli': 110000,
            'purpose': 'Block wiring',
            'status': 'Pending',
            'current_role': 'siteengineer',
            'route': ['siteengineer', 'pm'],
            'created_by': creator,
            'created_at': '2026-12-02T12:00:00Z',
            'decisions': <Json>[],
          },
        ]
      : <Json>[],
  'dispatches': <Json>[],
  'receipts': <Json>[],
  'issues': <Json>[],
  'summary': [
    {
      'estimate_id': 1,
      'dispatched_milli': 110000,
      'received_milli': 60000,
      'issued_milli': 20000,
      'awaiting_receipt_milli': 50000,
      'remaining_estimate_milli': 0,
      'over_estimate_milli': 10000,
      'actual_paise': 905000,
      'variance_paise': 105000,
    },
  ],
};

Widget screen(
  OfficeRequest request, {
  String role = 'technician',
  String project = 'Hospital',
}) => MaterialApp(
  home: MaterialsScreen(
    request: request,
    role: role,
    account: role,
    project: project,
    building: 'Main',
  ),
);
Future<void> setup(
  WidgetTester tester,
  OfficeRequest request, {
  String role = 'technician',
}) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(screen(request, role: role));
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String label, String value) async {
  final finder = find.widgetWithText(TextField, label);
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
}

Future<void> click(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String mode) async {
  await Scrollable.ensureVisible(
    tester.element(
      find.widgetWithText(DropdownButtonFormField<String>, 'Action'),
    ),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.widgetWithText(DropdownButtonFormField<String>, 'Action'),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(mode).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'technician request uses exact quantity and preserves retry identity',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        expect(path, 'materials/requests');
        bodies.add(Json.from(body));
        if (bodies.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 1};
      });
      expect(find.text('My material requests'), findsOneWidget);
      expect(find.text('Save estimate'), findsNothing);
      await fill(tester, 'Request quantity', '110.125');
      await fill(tester, 'Request purpose', 'Block A wiring');
      await click(tester, 'Save request');
      await click(tester, 'Save request');
      expect(bodies.length, 2);
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      expect(bodies[0]['quantity_milli'], 110125);
      expect(bodies[0]['estimate_id'], 1);
      expect(bodies[0]['project'], 'Hospital');
      expect(find.text('Material record saved.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'fractional precision is rejected and changed retry gets a new identity',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        bodies.add(Json.from(body));
        throw Exception('Offline');
      });
      await fill(tester, 'Request quantity', '1.0001');
      await fill(tester, 'Request purpose', 'Wiring');
      await click(tester, 'Save request');
      expect(bodies, isEmpty);
      expect(find.textContaining('at most 3 decimal places'), findsOneWidget);
      await fill(tester, 'Request quantity', '1.001');
      await click(tester, 'Save request');
      await fill(tester, 'Request quantity', '2');
      await click(tester, 'Save request');
      expect(bodies.length, 2);
      expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
      expect(bodies[1]['quantity_milli'], 2000);
    },
  );

  testWidgets('review controls require current role and deny self approval', (
    tester,
  ) async {
    bool own = false;
    Json? decision;
    await setup(tester, (path, [body]) async {
      if (body != null) {
        decision = body;
        return {'id': 4};
      }
      return fixture(creator: own ? 'siteengineer' : 'technician');
    }, role: 'siteengineer');
    expect(find.text('Approve MR-0001'), findsOneWidget);
    await click(tester, 'Reject MR-0001');
    expect(decision, isNull);
    await fill(tester, 'Decision reason #1', 'Wrong item');
    await click(tester, 'Reject MR-0001');
    expect(decision!['decision'], 'Reject');
    expect(decision!['reason'], 'Wrong item');
    own = true;
    await tester.tap(find.byTooltip('Refresh materials'));
    await tester.pumpAndSettle();
    expect(find.text('Approve MR-0001'), findsNothing);
    expect(find.text('Reject MR-0001'), findsNothing);
  });

  testWidgets('failed refresh hides all live history and entry actions', (
    tester,
  ) async {
    bool fail = false;
    await setup(tester, (path, [body]) async {
      if (fail) throw Exception('Unavailable');
      return fixture();
    });
    expect(find.textContaining('MR-0001 ·'), findsOneWidget);
    fail = true;
    await tester.tap(find.byTooltip('Refresh materials'));
    await tester.pumpAndSettle();
    expect(find.textContaining('MR-0001 ·'), findsNothing);
    expect(find.text('Save request'), findsNothing);
    expect(
      find.text('Live materials unavailable. Refresh to continue.'),
      findsOneWidget,
    );
  });

  testWidgets('acknowledged write remains saved after failed refresh', (
    tester,
  ) async {
    bool saved = false;
    await setup(tester, (path, [body]) async {
      if (body != null) {
        saved = true;
        return {'id': 1};
      }
      if (saved) throw Exception('Refresh failed');
      return fixture();
    });
    await fill(tester, 'Request quantity', '110');
    await fill(tester, 'Request purpose', 'Wiring');
    await click(tester, 'Save request');
    expect(
      find.textContaining('Material record saved. Live records unavailable:'),
      findsOneWidget,
    );
    expect(find.text('Save request'), findsNothing);
  });

  testWidgets('late result cannot repopulate a changed project', (
    tester,
  ) async {
    final previous = Completer<Json>();
    Future<dynamic> request(String path, [Json? body]) async {
      if (path.contains('Hospital')) return previous.future;
      return {
        ...fixture(history: false),
        'estimates': <Json>[],
        'summary': <Json>[],
      };
    }

    await tester.pumpWidget(screen(request));
    await tester.pump();
    await tester.pumpWidget(screen(request, project: 'Other'));
    await tester.pumpAndSettle();
    previous.complete(fixture());
    await tester.pumpAndSettle();
    expect(find.textContaining('MR-0001 ·'), findsNothing);
    expect(find.textContaining('CABLE · Company'), findsNothing);
    expect(find.text('Other · Main'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Head Office configures route and exact immutable estimate', (
    tester,
  ) async {
    final writes = <String, Json>{};
    await setup(tester, (path, [body]) async {
      if (body != null) {
        writes[path] = body;
        return {'id': 3};
      }
      return fixture();
    }, role: 'headoffice');
    await choose(tester, 'Estimate');
    await fill(tester, 'Item code / description', 'WIRE');
    await fill(tester, 'Unit', 'm');
    await fill(tester, 'Estimated quantity', '100.125');
    await fill(tester, 'Estimated amount (rupees)', '8000.50');
    await click(tester, 'Save estimate');
    expect(writes['materials/estimates']!['quantity_milli'], 100125);
    expect(writes['materials/estimates']!['amount_paise'], 800050);
    await choose(tester, 'Route');
    await click(tester, 'Save route');
    expect(writes['materials/routes']!['roles'], ['siteengineer', 'pm']);
    expect(
      find.textContaining('Material actual ₹9050.00 · variance ₹1050.00'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('zero-cost dispatch and selected route order remain exact', (
    tester,
  ) async {
    final writes = <String, Json>{};
    await setup(tester, (path, [body]) async {
      if (body != null) {
        writes[path] = Json.from(body);
        return {'id': 3};
      }
      final data = fixture();
      (data['requests'] as List).first['status'] = 'Approved';
      return data;
    }, role: 'headoffice');
    await choose(tester, 'Dispatch');
    await fill(tester, 'Unique source line key', 'ZERO-1');
    await fill(tester, 'Dispatch quantity', '1.001');
    await fill(tester, 'Dispatch cost (rupees)', '0');
    await fill(tester, 'Dispatch date', '2026-12-02');
    await click(tester, 'Register external dispatch');
    expect(writes['materials/dispatches']!['amount_paise'], 0);
    expect(writes['materials/dispatches']!['quantity_milli'], 1001);
    await choose(tester, 'Route');
    final move = find.byTooltip('Move pm earlier');
    await tester.ensureVisible(move);
    await tester.tap(move);
    await tester.pumpAndSettle();
    await click(tester, 'Save route');
    expect(writes['materials/routes']!['roles'], ['pm', 'siteengineer']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated material codes show distinct allocation leaves', (
    tester,
  ) async {
    await setup(tester, (path, [body]) async {
      final data = fixture();
      (data['packages'] as List).add({'id': 4, 'name': 'Earthing'});
      (data['estimates'] as List).add({
        'id': 5,
        'item': 'CABLE',
        'package_id': 4,
        'supply': 'Company',
        'unit': 'm',
        'quantity_milli': 1000,
        'amount_paise': 0,
      });
      return data;
    });
    final selector = find.widgetWithText(
      DropdownButtonFormField<int>,
      'Company material',
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.text('CABLE · Wiring · m'), findsWidgets);
    expect(find.text('CABLE · Earthing · m'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'site receipts and issues link to their saved dispatch allocation',
    (tester) async {
      final writes = <String, Json>{};
      await setup(tester, (path, [body]) async {
        if (body != null) {
          writes[path] = Json.from(body);
          return {'id': 3};
        }
        final data = fixture();
        data['dispatches'] = [
          {
            'id': 7,
            'request_id': 1,
            'source_key': 'DC-1',
            'quantity_milli': 60000,
            'amount_paise': 480000,
            'dispatch_date': '2026-12-02',
            'purchase_reference': 'PO-1',
            'created_by': 'headoffice',
            'created_at': '2026-12-02T12:00:00Z',
          },
        ];
        return data;
      }, role: 'supervisor');
      await choose(tester, 'Receipt');
      await fill(tester, 'Received quantity', '60');
      await fill(tester, 'Receipt date', '2026-12-03');
      await fill(tester, 'Receipt evidence / reference', 'Signed delivery R1');
      await click(tester, 'Save receipt');
      expect(writes['materials/receipts']!['dispatch_id'], 7);
      expect(writes['materials/receipts']!['quantity_milli'], 60000);
      expect(writes['materials/receipts']!['evidence'], 'Signed delivery R1');
      await choose(tester, 'Issue');
      await fill(tester, 'Issued quantity', '12.125');
      await fill(tester, 'Issue date', '2026-12-03');
      await fill(tester, 'Issue work area / unit', 'Floor 1');
      await fill(tester, 'Issue purpose', 'Wiring');
      await click(tester, 'Save issue');
      expect(writes['materials/issues']!['dispatch_id'], 7);
      expect(writes['materials/issues']!['quantity_milli'], 12125);
      expect(writes['materials/issues']!.containsKey('amount_paise'), isFalse);
      expect(
        find.textContaining('Work item: Wiring · dispatched'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
