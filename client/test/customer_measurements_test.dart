import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/customer_measurements.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/office.dart';

Json fixture({
  bool pending = false,
  bool certified = false,
  String author = 'headoffice',
}) {
  final line = <String, dynamic>{
    'package_id': 7,
    'description': 'Customer cabling',
    'cost_head': 'Material',
    'unit': 'm',
    'quantity_milli': 100000,
    'rate_paise': 8000,
    'gst_basis_points': 1800,
    'source_variation_id': null,
    'source_quotation_id': 10,
    'certified_quantity_milli': certified ? 40000 : 20000,
    'location_certified_quantity_milli': certified ? 30000 : 10000,
  };
  final measured = {
    ...line,
    'id': 2,
    'cumulative_quantity_milli': 30000,
    'quantity_milli': 20000,
    'entitlement_quantity_milli': 100000,
    'amount_paise': 160000,
    'measured_on': '2026-01-02',
    'work_reference': 'MB-1',
    'note': 'Measured jointly',
    'status': certified ? 'Certified' : 'Pending',
    'created_by': author,
    'created_at': '2026-01-02T08:00:00Z',
  };
  return {
    'packages': [
      {'id': 7, 'name': 'Cabling'},
    ],
    'entitlements': [
      line,
      {
        ...line,
        'description': 'Additional customer cabling',
        'quantity_milli': 50000,
        'rate_paise': 9000,
        'source_variation_id': 12,
        'certified_quantity_milli': 0,
        'location_certified_quantity_milli': 0,
      },
    ],
    'measurements': pending || certified ? [measured] : <Json>[],
    'decisions': certified
        ? [
            {
              'id': 3,
              'measurement_id': 2,
              'action': 'Certify',
              'reason': '',
              'created_by': 'pm',
              'created_at': '2026-01-02T09:00:00Z',
            },
          ]
        : <Json>[],
    'certifications': certified
        ? [
            {
              ...measured,
              'id': 4,
              'measurement_id': 2,
              'decision_id': 3,
              'created_by': 'pm',
              'created_at': '2026-01-02T09:00:00Z',
            },
          ]
        : <Json>[],
  };
}

Json fieldFixture({String status = 'Awaiting engineer', bool history = false}) {
  final data = fixture(certified: history);
  data['field_measurements'] = [
    {
      ...Json.from((fixture(pending: true)['measurements'] as List).single),
      'id': 9,
      'status': status,
      'created_by': 'supervisor',
    },
  ];
  data['field_checks'] = status == 'Awaiting engineer'
      ? <Json>[]
      : [
          {
            'id': 10,
            'field_measurement_id': 9,
            'action': 'Submit',
            'reason': 'Checked on site',
            'created_by': 'siteengineer',
            'created_at': '2026-01-02T09:00:00Z',
          },
        ];
  return data;
}

Widget screen(
  OfficeRequest request, {
  String role = 'headoffice',
  String? account,
  String project = 'Hospital',
  String building = 'Main',
}) => MaterialApp(
  home: CustomerMeasurementsScreen(
    request: request,
    account: account ?? role,
    role: role,
    project: project,
    building: building,
  ),
);
Future<void> setup(
  WidgetTester tester,
  OfficeRequest request, {
  String role = 'headoffice',
}) async {
  tester.view.physicalSize = const Size(800, 2400);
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

Future<void> fillMeasurement(WidgetTester tester) async {
  await fill(tester, 'Cumulative quantity (thousandths of unit)', '30000');
  await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-01-02');
  await fill(tester, 'Work reference', 'MB-1');
}

void main() {
  testWidgets(
    'Supervisor captures quantity with stable source retry and no customer values',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        expect(path, 'customer-measurements/field-measurements');
        bodies.add(Json.from(body));
        if (bodies.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 9};
      }, role: 'supervisor');
      expect(find.textContaining('₹'), findsNothing);
      expect(find.text('Save customer measurement'), findsNothing);
      expect(find.text('Certify customer measurement'), findsNothing);
      await fillMeasurement(tester);
      await click(tester, 'Save field measurement');
      await click(tester, 'Save field measurement');
      expect(bodies, hasLength(2));
      expect(jsonEncode(bodies.first), jsonEncode(bodies.last));
      expect(bodies.first['source_quotation_id'], 10);
      expect(bodies.first['source_variation_id'], isNull);
      expect(bodies.first['cumulative_quantity_milli'], 30000);
      expect(bodies.first.containsKey('rate_paise'), isFalse);
      expect(bodies.first.containsKey('amount_paise'), isFalse);
      expect(
        find.text('Field measurement saved for Engineer check.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Engineer inspects saved quantities, requires rejection reason and retries submission',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fieldFixture();
        expect(path, 'customer-measurements/field-checks');
        bodies.add(Json.from(body));
        throw Exception('Lost acknowledgment');
      }, role: 'siteengineer');
      expect(find.text('Save field measurement'), findsNothing);
      expect(find.text('Save customer measurement'), findsNothing);
      expect(find.textContaining('Cumulative 30.000 m'), findsWidgets);
      expect(find.textContaining('₹'), findsNothing);
      await click(tester, 'Reject field measurement');
      expect(bodies, isEmpty);
      await fill(
        tester,
        'Engineer reason (required for rejection)',
        'Wrong run',
      );
      await click(tester, 'Reject field measurement');
      expect(bodies.single['action'], 'Reject');
      expect(bodies.single['reason'], 'Wrong run');
      await click(tester, 'Submit field measurement to PM');
      await click(tester, 'Submit field measurement to PM');
      expect(bodies, hasLength(3));
      expect(bodies.last['field_measurement_id'], 9);
      expect(bodies.last['action'], 'Submit');
      expect(jsonEncode(bodies[1]), jsonEncode(bodies[2]));
      expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
      expect(bodies.last.containsKey('rate_paise'), isFalse);
    },
  );

  for (final role in ['supervisor', 'siteengineer']) {
    testWidgets('$role histories never render financial fixture fields', (
      tester,
    ) async {
      await setup(
        tester,
        (path, [body]) async =>
            fieldFixture(status: 'Submitted', history: true),
        role: role,
      );
      await visible(tester, find.text('Field measurement #9 · Submitted'));
      expect(find.textContaining('₹'), findsNothing);
      await visible(
        tester,
        find.text('Engineer Submit · Field measurement #9'),
      );
      expect(find.textContaining('₹'), findsNothing);
      await visible(tester, find.text('Certification #4 · 20.000 m'));
      expect(find.textContaining('₹'), findsNothing);
      expect(find.textContaining('Applied 20.000 m at'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'pending field capture blocks direct and Supervisor entries on its tranche',
    (tester) async {
      await setup(
        tester,
        (path, [body]) async => fieldFixture(),
        role: 'supervisor',
      );
      final dropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(dropdown.items, hasLength(1));
      expect(find.text('Engineer check and submission'), findsNothing);
      await tester.pumpWidget(
        screen((path, [body]) async => fieldFixture(), role: 'headoffice'),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<String>>(
              find.byType(DropdownButton<String>),
            )
            .items,
        hasLength(1),
      );
    },
  );

  testWidgets(
    'Engineer acknowledgment remains saved after failed live refresh',
    (tester) async {
      var saved = false;
      await setup(tester, (path, [body]) async {
        if (body != null) {
          saved = true;
          return {'id': 10, 'measurement_id': 2};
        }
        if (saved) throw Exception('Refresh failed');
        return fieldFixture();
      }, role: 'siteengineer');
      await click(tester, 'Submit field measurement to PM');
      expect(
        find.textContaining(
          'Field measurement submitted for independent PM certification. Live records unavailable:',
        ),
        findsOneWidget,
      );
      expect(find.text('Submit field measurement to PM'), findsNothing);
    },
  );

  testWidgets('field role switch ignores late write and clears captured form', (
    tester,
  ) async {
    final stale = Completer<Json>();
    var reads = 0;
    Future<dynamic> request(String path, [Json? body]) async {
      if (body != null) return stale.future;
      reads++;
      return fixture();
    }

    await setup(tester, request, role: 'supervisor');
    await fillMeasurement(tester);
    final target = find.widgetWithText(FilledButton, 'Save field measurement');
    await visible(tester, target);
    await tester.tap(target);
    await tester.pump();
    await tester.pumpWidget(screen(request, role: 'siteengineer'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(screen(request, role: 'supervisor'));
    await tester.pumpAndSettle();
    stale.complete({'id': 9});
    await tester.pumpAndSettle();
    expect(reads, 3);
    expect(
      find.text('Field measurement saved for Engineer check.'),
      findsNothing,
    );
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Work reference'))
          .controller!
          .text,
      isEmpty,
    );
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets(
    'Head Office records customer quantity with immutable source and retry',
    (tester) async {
      final bodies = <Json>[], reads = <String>[];
      await setup(tester, (path, [body]) async {
        if (body == null) {
          reads.add(path);
          return fixture();
        }
        expect(path, 'customer-measurements/measurements');
        bodies.add(Json.from(body));
        if (bodies.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 2};
      });
      await fillMeasurement(tester);
      await fill(tester, 'Measurement note (optional)', 'Measured jointly');
      await click(tester, 'Save customer measurement');
      await click(tester, 'Save customer measurement');
      expect(bodies, hasLength(2));
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      expect(bodies.first, containsPair('source_quotation_id', 10));
      expect(bodies.first, containsPair('source_variation_id', null));
      expect(bodies.first, containsPair('package_id', 7));
      expect(bodies.first, containsPair('cost_head', 'Material'));
      expect(bodies.first, containsPair('cumulative_quantity_milli', 30000));
      expect(bodies.first, containsPair('building', 'Main'));
      expect(bodies.first.containsKey('rate_paise'), isFalse);
      expect(bodies.first.containsKey('amount_paise'), isFalse);
      expect(Uri.parse(reads.first).queryParameters, {
        'project': 'Hospital',
        'building': 'Main',
      });
      expect(find.text('Certify customer measurement'), findsNothing);
      expect(
        find.textContaining('Project certified 20.000 · This building 10.000'),
        findsWidgets,
      );
    },
  );
  testWidgets(
    'variation selection sends independent rate tranche identity on narrow screen',
    (tester) async {
      Json? posted;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        posted = Json.from(body);
        return {'id': 2};
      });
      tester.view.physicalSize = const Size(360, 900);
      await tester.pumpAndSettle();
      final dropdown = find.byType(DropdownButtonFormField<String>);
      await visible(tester, dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .text(
              'Leaf #7 · Additional customer cabling · Material · m · Quotation #10 · Variation #12',
            )
            .last,
      );
      await tester.pumpAndSettle();
      await fillMeasurement(tester);
      await click(tester, 'Save customer measurement');
      expect(posted!['source_variation_id'], 12);
      expect(posted!['source_quotation_id'], 10);
      expect(posted!.containsKey('rate_paise'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'invalid dates and quantities stay local and changed retries get fresh keys',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        bodies.add(Json.from(body));
        throw Exception('Offline');
      });
      await fillMeasurement(tester);
      for (final invalid in ['1.5', '10000', '90001']) {
        await fill(
          tester,
          'Cumulative quantity (thousandths of unit)',
          invalid,
        );
        await click(tester, 'Save customer measurement');
      }
      await fill(tester, 'Cumulative quantity (thousandths of unit)', '30000');
      await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-02-30');
      await click(tester, 'Save customer measurement');
      expect(bodies, isEmpty);
      await fill(tester, 'Measurement date (YYYY-MM-DD)', '2026-01-02');
      await click(tester, 'Save customer measurement');
      await fill(tester, 'Work reference', 'MB-2');
      await click(tester, 'Save customer measurement');
      expect(bodies, hasLength(2));
      expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
      expect(bodies[1]['work_reference'], 'MB-2');
    },
  );
  testWidgets(
    'PM requires rejection reason and retries same immutable decision',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture(pending: true);
        expect(path, 'customer-measurements/decisions');
        bodies.add(Json.from(body));
        throw Exception('Lost acknowledgment');
      }, role: 'pm');
      expect(
        find.textContaining(
          'Proposed 20.000 m at ₹80.00 / m = ₹1600.00 before tax',
        ),
        findsWidgets,
      );
      await click(tester, 'Reject customer measurement');
      expect(bodies, isEmpty);
      await fill(
        tester,
        'Decision reason (required for rejection)',
        'Recheck length',
      );
      await click(tester, 'Reject customer measurement');
      await click(tester, 'Reject customer measurement');
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      expect(bodies.first['measurement_id'], 2);
      expect(bodies.first['action'], 'Reject');
      await click(tester, 'Certify customer measurement');
      expect(bodies.last['action'], 'Certify');
      expect(bodies.last['client_id'], isNot(bodies.first['client_id']));
      expect(bodies.last.containsKey('amount_paise'), isFalse);
    },
  );
  testWidgets('PM cannot decide own measurement', (tester) async {
    await setup(
      tester,
      (path, [body]) async => fixture(pending: true, author: 'pm'),
      role: 'pm',
    );
    for (final label in [
      'Certify customer measurement',
      'Reject customer measurement',
    ]) {
      final target = find.widgetWithText(FilledButton, label);
      await visible(tester, target);
      expect(tester.widget<FilledButton>(target).onPressed, isNull);
    }
  });
  testWidgets('other employees and contractors cannot fetch customer rates', (
    tester,
  ) async {
    var reads = 0;
    Future<dynamic> request(String path, [Json? body]) async {
      reads++;
      return fixture();
    }

    for (final role in ['technician', 'contractor']) {
      await tester.pumpWidget(screen(request, role: role));
      await tester.pumpAndSettle();
      expect(find.text('Save customer measurement'), findsNothing);
      expect(find.textContaining('Customer cabling'), findsNothing);
    }
    expect(reads, 0);
  });
  testWidgets('failed refresh clears customer records and writes', (
    tester,
  ) async {
    var fail = false;
    await setup(tester, (path, [body]) async {
      if (fail) throw const LedgerApiException(403, 'Access revoked');
      return fixture(certified: true);
    });
    expect(find.text('Save customer measurement'), findsOneWidget);
    fail = true;
    await tester.tap(find.byTooltip('Refresh customer measurements'));
    await tester.pumpAndSettle();
    expect(find.text('Save customer measurement'), findsNothing);
    expect(find.textContaining('Customer cabling'), findsNothing);
    expect(find.textContaining('Certification #4'), findsNothing);
    expect(
      find.text('Live records unavailable. Refresh to continue.'),
      findsOneWidget,
    );
  });
  testWidgets('save acknowledgment remains explicit after failed refresh', (
    tester,
  ) async {
    var saved = false;
    await setup(tester, (path, [body]) async {
      if (body != null) {
        saved = true;
        return {'id': 2};
      }
      if (saved) throw Exception('Refresh failed');
      return fixture();
    });
    await fillMeasurement(tester);
    await click(tester, 'Save customer measurement');
    expect(
      find.textContaining(
        'Customer measurement saved for PM certification. Live records unavailable:',
      ),
      findsOneWidget,
    );
    expect(find.text('Save customer measurement'), findsNothing);
  });
  testWidgets(
    'certification history retains exact customer source and applied value',
    (tester) async {
      await setup(tester, (path, [body]) async => fixture(certified: true));
      await visible(tester, find.text('Certification #4 · ₹1600.00'));
      expect(
        find.textContaining('Applied 20.000 m at ₹80.00 / m'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Quotation #10 · Original line'),
        findsWidgets,
      );
      expect(find.textContaining('pm · 2026-01-02T09:00:00Z'), findsWidgets);
      expect(
        find.textContaining('before tax and are not bills'),
        findsOneWidget,
      );
    },
  );
  testWidgets('late read ignored after A to B to A location switch', (
    tester,
  ) async {
    final stale = Completer<Json>();
    var calls = 0;
    Future<dynamic> request(String path, [Json? body]) async {
      if (++calls == 1) return stale.future;
      final data = fixture();
      (data['entitlements'] as List).first['description'] = 'CURRENT';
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
    expect(find.textContaining('CURRENT'), findsWidgets);
    expect(
      find.text(
        'Leaf #7 · Customer cabling · Material · m · Quotation #10 · Original line',
      ),
      findsNothing,
    );
  });
  testWidgets('late write cannot acknowledge or refresh another account', (
    tester,
  ) async {
    final stale = Completer<Json>();
    var reads = 0;
    Future<dynamic> request(String path, [Json? body]) async {
      if (body != null) return stale.future;
      reads++;
      return fixture();
    }

    await setup(tester, request);
    await fillMeasurement(tester);
    final target = find.widgetWithText(
      FilledButton,
      'Save customer measurement',
    );
    await visible(tester, target);
    await tester.tap(target);
    await tester.pump();
    await tester.pumpWidget(screen(request, account: 'another.office'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    stale.complete({'id': 2});
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(
      find.textContaining('Customer measurement saved for PM certification.'),
      findsNothing,
    );
    expect(find.text('Save customer measurement'), findsOneWidget);
  });
}
