import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/office.dart';
import 'package:siteledger/subcontracts.dart';

Json fixture({
  bool pending = false,
  bool certified = false,
  bool invoiced = false,
  bool settled = false,
}) => {
  'contractors': [
    {'id': 3, 'name': 'MNO Electrical'},
  ],
  'packages': [
    {'id': 7, 'name': 'Cabling'},
  ],
  'agreements': [
    {
      'id': 1,
      'project': 'Hospital',
      'building': 'Main',
      'contractor_id': 3,
      'package_id': 7,
      'quantity_milli': 100000,
      'rate_paise': 8000,
      'unit': 'm',
      'reference': 'SUB-1',
      'basis_note': 'Agreed cabling cost',
      'created_by': 'headoffice',
      'created_at': '2026-12-01T08:00:00Z',
    },
  ],
  'measurements': pending || certified
      ? [
          {
            'id': 2,
            'agreement_id': 1,
            'cumulative_quantity_milli': 60000,
            'measured_on': '2026-12-01',
            'work_reference': 'Cable run A',
            'note': 'Measured jointly',
            'status': certified ? 'Certified' : 'Pending',
            'created_by': 'supervisor',
            'created_at': '2026-12-01T09:00:00Z',
          },
        ]
      : <Json>[],
  'decisions': certified
      ? [
          {
            'id': 3,
            'measurement_id': 2,
            'action': 'Certify',
            'reason': '',
            'created_by': 'pm',
            'created_at': '2026-12-01T10:00:00Z',
          },
        ]
      : <Json>[],
  'certifications': certified
      ? [
          {
            'id': 4,
            'measurement_id': 2,
            'agreement_id': 1,
            'quantity_milli': 60000,
            'cumulative_quantity_milli': 60000,
            'rate_paise': 8000,
            'amount_paise': 480000,
            'unit': 'm',
            'created_by': 'pm',
            'created_at': '2026-12-01T10:00:00Z',
          },
        ]
      : <Json>[],
  'invoices': invoiced
      ? [
          {
            'id': 5,
            'certification_id': 4,
            'invoice_reference': 'INV-9',
            'invoiced_on': '2026-12-01',
            'amount_paise': 480000,
            'created_by': 'headoffice',
            'created_at': '2026-12-01T11:00:00Z',
          },
        ]
      : <Json>[],
  'settlements': settled
      ? [
          {
            'id': 6,
            'invoice_id': 5,
            'paid_on': '2026-12-02',
            'reference': 'BANK-9',
            'amount_paise': 480000,
            'created_by': 'headoffice',
            'created_at': '2026-12-02T08:00:00Z',
          },
        ]
      : <Json>[],
};

Widget screen(
  OfficeRequest request, {
  String role = 'supervisor',
  String? account,
  String project = 'Hospital',
}) => MaterialApp(
  home: SubcontractsScreen(
    request: request,
    role: role,
    account: account ?? role,
    project: project,
    building: 'Main',
  ),
);

Future<void> setup(
  WidgetTester tester,
  OfficeRequest request, {
  String role = 'supervisor',
}) async {
  tester.view.physicalSize = const Size(700, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(screen(request, role: role));
  await tester.pumpAndSettle();
}

Future<void> visible(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      400,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String label, String value) async {
  final target = find.widgetWithText(TextField, label);
  await visible(tester, target);
  await tester.enterText(target, value);
}

Future<void> click(WidgetTester tester, String label) async {
  final target = find.widgetWithText(FilledButton, label);
  await visible(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'supervisor records cumulative measurement with immutable retry identity',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        expect(path, 'subcontracts/measurements');
        bodies.add(Json.from(body));
        if (bodies.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 2};
      });
      await fill(tester, 'Cumulative quantity (thousandths of unit)', '60000');
      await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-12-01');
      await fill(tester, 'Work reference', 'Cable run A');
      await fill(tester, 'Measurement note (optional)', 'Measured jointly');
      await click(tester, 'Save measurement');
      await click(tester, 'Save measurement');
      expect(bodies, hasLength(2));
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      expect(bodies[0]['agreement_id'], 1);
      expect(bodies[0]['cumulative_quantity_milli'], 60000);
      expect(bodies[0]['project'], 'Hospital');
      expect(bodies[0]['building'], 'Main');
      expect(bodies[0]['measured_on'], '2026-12-01');
      expect(bodies[0].containsKey('rate_paise'), isFalse);
      expect(find.text('Save subcontract agreement'), findsNothing);
      expect(find.text('Certify measurement'), findsNothing);
    },
  );

  testWidgets(
    'changed failed measurement receives fresh key and invalid values stay local',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        bodies.add(Json.from(body));
        throw Exception('Offline');
      });
      await fill(tester, 'Cumulative quantity (thousandths of unit)', '1.5');
      await fill(tester, 'Work reference', 'Cable A');
      await click(tester, 'Save measurement');
      expect(bodies, isEmpty);
      await fill(tester, 'Cumulative quantity (thousandths of unit)', '60000');
      await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-02-30');
      await click(tester, 'Save measurement');
      expect(bodies, isEmpty);
      await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-12-01');
      await click(tester, 'Save measurement');
      await fill(tester, 'Work reference', 'Cable B');
      await click(tester, 'Save measurement');
      expect(bodies, hasLength(2));
      expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
      expect(bodies[1]['work_reference'], 'Cable B');
    },
  );

  testWidgets(
    'large agreement measurement accepts backend quantity range and optional note',
    (tester) async {
      Json? posted;
      await setup(tester, (path, [body]) async {
        if (body != null) {
          posted = Json.from(body);
          return {'id': 2};
        }
        final data = fixture();
        (data['agreements'] as List).single['quantity_milli'] = 1000000000;
        return data;
      });
      await fill(
        tester,
        'Cumulative quantity (thousandths of unit)',
        '600000000',
      );
      await fill(tester, 'Work reference', 'Long cable run');
      await click(tester, 'Save measurement');
      expect(posted!['cumulative_quantity_milli'], 600000000);
      expect(posted!['note'], '');
    },
  );

  testWidgets(
    'Head Office agreement captures separate subcontract rate and exact leaf',
    (tester) async {
      Json? posted;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        expect(path, 'subcontracts/agreements');
        posted = Json.from(body);
        return {'id': 1};
      }, role: 'headoffice');
      await fill(tester, 'Agreed quantity (thousandths of unit)', '1000000000');
      await fill(tester, 'Rate (paise per unit)', '8000');
      await fill(tester, 'Unit', 'm');
      await fill(tester, 'Agreement reference', 'SUB-1');
      await fill(tester, 'Agreement basis note', 'Agreed cabling cost');
      await click(tester, 'Save subcontract agreement');
      expect(posted!['contractor_id'], 3);
      expect(posted!['package_id'], 7);
      expect(posted!['quantity_milli'], 1000000000);
      expect(posted!['rate_paise'], 8000);
      expect(posted!['unit'], 'm');
      expect(posted!.containsKey('gst_basis_points'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PM certification and rejection send decision against selected pending measurement',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture(pending: true);
        expect(path, 'subcontracts/decisions');
        bodies.add(Json.from(body));
        throw Exception('Lost acknowledgment');
      }, role: 'pm');
      await click(tester, 'Reject measurement');
      expect(bodies, isEmpty);
      await fill(
        tester,
        'Decision reason (required for rejection)',
        'Check cable run',
      );
      await click(tester, 'Reject measurement');
      expect(bodies.single['measurement_id'], 2);
      expect(bodies.single['action'], 'Reject');
      expect(bodies.single['reason'], 'Check cable run');
      await click(tester, 'Certify measurement');
      expect(bodies.last['action'], 'Certify');
      expect(bodies.last.containsKey('amount_paise'), isFalse);
      expect(bodies.first['client_id'], isNot(bodies.last['client_id']));
    },
  );

  testWidgets(
    'PM cannot certify own measurement and supervisor cannot decide',
    (tester) async {
      await setup(tester, (path, [body]) async {
        final data = fixture(pending: true);
        (data['measurements'] as List).single['created_by'] = 'pm';
        return data;
      }, role: 'pm');
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Certify measurement'),
      );
      expect(button.onPressed, isNull);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Reject measurement'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(
        screen((path, [body]) async => fixture(pending: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Certify measurement'), findsNothing);
      expect(find.text('Save measurement'), findsNothing);
    },
  );

  testWidgets(
    'invoice matches certified exact value and settlement sends exact invoice value',
    (tester) async {
      final bodies = <Json>[];
      var invoiced = false;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture(certified: true, invoiced: invoiced);
        bodies.add(Json.from(body));
        if (path == 'subcontracts/invoices') invoiced = true;
        return {'id': invoiced ? 5 : 6};
      }, role: 'headoffice');
      await fill(tester, 'Invoice reference', 'INV-9');
      await fill(tester, 'Invoice date (YYYY-MM-DD)', '2026-12-01');
      await click(tester, 'Register subcontract invoice');
      expect(bodies.single['certification_id'], 4);
      expect(bodies.single['amount_paise'], 480000);
      expect(bodies.single['invoice_reference'], 'INV-9');
      await fill(tester, 'Payment date (YYYY-MM-DD)', '2026-12-02');
      await fill(tester, 'Payment reference', 'BANK-9');
      await click(tester, 'Save full settlement');
      expect(bodies.last['invoice_id'], 5);
      expect(bodies.last['amount_paise'], 480000);
      expect(bodies.last['reference'], 'BANK-9');
      expect(bodies.last['paid_on'], '2026-12-02');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed refresh removes financial records and all write controls',
    (tester) async {
      var fail = false;
      await setup(tester, (path, [body]) async {
        if (fail) throw const LedgerApiException(403, 'Access revoked');
        return fixture();
      });
      expect(find.text('Save measurement'), findsOneWidget);
      fail = true;
      await tester.tap(find.byTooltip('Refresh subcontracts'));
      await tester.pumpAndSettle();
      expect(find.text('Save measurement'), findsNothing);
      expect(find.textContaining('SUB-1'), findsNothing);
      expect(
        find.text('Live records unavailable. Refresh to continue.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'saved acknowledgment remains explicit when subsequent refresh fails',
    (tester) async {
      var saved = false;
      await setup(tester, (path, [body]) async {
        if (body != null) {
          saved = true;
          return {'id': 2};
        }
        if (saved) throw Exception('Refresh failed');
        return fixture();
      });
      await fill(tester, 'Cumulative quantity (thousandths of unit)', '60000');
      await fill(tester, 'Work reference', 'Run A');
      await click(tester, 'Save measurement');
      expect(
        find.textContaining(
          'Measurement saved for PM certification. Live records unavailable:',
        ),
        findsOneWidget,
      );
      expect(find.text('Save measurement'), findsNothing);
    },
  );

  testWidgets(
    'contractor exact-package view is read only and clears revoked history',
    (tester) async {
      var revoked = false;
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ContractorSubcontractsScreen(
            request: (path, [body]) async {
              calls.add(path);
              expect(body, isNull);
              if (revoked) {
                throw const LedgerApiException(404, 'Package unavailable');
              }
              return fixture(certified: true, invoiced: true, settled: true);
            },
            account: 'mno.one',
            packageId: 7,
            packageName: 'Cabling',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await visible(tester, find.textContaining('SUB-1'));
      expect(find.text('Save measurement'), findsNothing);
      expect(find.text('Save subcontract agreement'), findsNothing);
      expect(find.text('Certify measurement'), findsNothing);
      expect(find.text('Register subcontract invoice'), findsNothing);
      expect(find.text('Save full settlement'), findsNothing);
      expect(calls, ['contractor/packages/7/subcontracts']);
      revoked = true;
      await tester.tap(find.byTooltip('Refresh subcontracts'));
      await tester.pumpAndSettle();
      expect(find.textContaining('SUB-1'), findsNothing);
      expect(find.textContaining('4800.00'), findsNothing);
      expect(
        find.text('Live records unavailable. Refresh to continue.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'generation counter ignores late financial response after A to B to A switch',
    (tester) async {
      final stale = Completer<Json>();
      var calls = 0;
      Future<dynamic> request(String path, [Json? body]) async {
        calls++;
        if (calls == 1) return stale.future;
        final data = fixture();
        (data['agreements'] as List).single['reference'] = 'CURRENT';
        return data;
      }

      await tester.pumpWidget(screen(request, project: 'A'));
      await tester.pump();
      await tester.pumpWidget(screen(request, project: 'B'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(screen(request, project: 'A'));
      await tester.pumpAndSettle();
      stale.complete(fixture());
      await tester.pumpAndSettle();
      expect(find.text('A · Main'), findsOneWidget);
      await visible(tester, find.textContaining('CURRENT'));
      expect(find.textContaining('SUB-1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
