import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/office.dart';
import 'package:siteledger/tools.dart';

Json fixture({
  bool history = true,
  bool returned = false,
  bool charged = false,
}) => {
  'tools': [
    {
      'id': 1,
      'code': 'SCAF-1',
      'name': 'Scaffolding',
      'ownership': 'Rented',
      'vendor': 'Reliable Hire',
      'rate_basis': 'Daily',
      'rate_paise': 50000,
      'condition': 'Good',
    },
    {
      'id': 2,
      'code': 'MEG-1',
      'name': 'Megger',
      'ownership': 'Owned',
      'vendor': '',
      'rate_basis': 'None',
      'rate_paise': 0,
      'condition': 'Good',
    },
  ],
  'employees': [
    {'account': 'technician', 'role': 'technician'},
    {'account': 'supervisor', 'role': 'supervisor'},
  ],
  'issues': history
      ? [
          {
            'id': 1,
            'tool_id': 1,
            'holder': 'technician',
            'issued_on': '2026-12-01',
            'condition': 'Good',
            'created_by': 'supervisor',
            'created_at': '2026-12-01T10:00:00Z',
          },
        ]
      : <Json>[],
  'returns': returned
      ? [
          {
            'id': 1,
            'issue_id': 1,
            'returned_on': '2026-12-02',
            'condition': 'Good',
            'note': 'Returned to stores',
            'created_by': 'supervisor',
            'created_at': '2026-12-02T10:00:00Z',
          },
        ]
      : <Json>[],
  'charges': charged
      ? [
          {
            'id': 1,
            'issue_id': 1,
            'period_start': '2026-12-01',
            'period_end': '2026-12-02',
            'amount_paise': 75000,
            'basis_note': 'Negotiated fixed hire charge',
            'claim_id': null,
            'created_by': 'supervisor',
            'created_at': '2026-12-02T10:05:00Z',
          },
        ]
      : <Json>[],
};

Widget screen(
  OfficeRequest request, {
  String role = 'supervisor',
  String account = 'supervisor',
  String project = 'Hospital',
  Future<({String name, List<int> bytes})?> Function()? pickReceipt,
}) => MaterialApp(
  home: ToolsScreen(
    request: request,
    role: role,
    account: account,
    project: project,
    building: 'Main',
    pickReceipt: pickReceipt,
  ),
);

Future<void> setup(
  WidgetTester tester,
  OfficeRequest request, {
  String role = 'supervisor',
  Future<({String name, List<int> bytes})?> Function()? pickReceipt,
}) async {
  tester.view.physicalSize = const Size(390, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    screen(request, role: role, account: role, pickReceipt: pickReceipt),
  );
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String label, String value) async {
  final finder = find.widgetWithText(TextField, label);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      400,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
}

Future<void> click(WidgetTester tester, String label) async {
  final target = find.widgetWithText(FilledButton, label);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      400,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'technician sees personal custody without master or custody controls',
    (tester) async {
      await setup(
        tester,
        (path, [body]) async => fixture(),
        role: 'technician',
      );
      expect(find.text('My tool custody'), findsOneWidget);
      expect(find.text('Save tool issue'), findsNothing);
      expect(find.text('Save tool return'), findsNothing);
      expect(find.text('Register tool'), findsNothing);
      expect(find.textContaining('Still out'), findsOneWidget);
      expect(find.textContaining('Scaffolding'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('lost issue acknowledgment reuses exact UUID and content', (
    tester,
  ) async {
    final bodies = <Json>[];
    await setup(tester, (path, [body]) async {
      if (body == null) return fixture(history: false);
      bodies.add(Json.from(body));
      if (bodies.length == 1) throw Exception('Lost acknowledgment');
      return {'id': 1};
    });
    await fill(tester, 'Issue date (YYYY-MM-DD)', '2026-12-01');
    await click(tester, 'Save tool issue');
    await click(tester, 'Save tool issue');
    expect(bodies, hasLength(2));
    expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
    expect(bodies[0]['tool_id'], 1);
    expect(bodies[0]['holder'], 'technician');
    expect(bodies[0]['project'], 'Hospital');
    expect(bodies[0]['building'], 'Main');
    expect(bodies[0]['issued_on'], '2026-12-01');
    expect(bodies[0].containsKey('rate_paise'), isFalse);
  });

  testWidgets('changed failed issue receives a fresh submission key', (
    tester,
  ) async {
    final bodies = <Json>[];
    await setup(tester, (path, [body]) async {
      if (body == null) return fixture(history: false);
      bodies.add(Json.from(body));
      throw Exception('Network unavailable');
    });
    await click(tester, 'Save tool issue');
    await fill(tester, 'Issue condition', 'Scratched');
    await click(tester, 'Save tool issue');
    expect(bodies, hasLength(2));
    expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
    expect(bodies[1]['condition'], 'Scratched');
  });

  testWidgets(
    'hire draft uses explicit agreed total without calculating daily rent',
    (tester) async {
      Json? posted;
      String? postedPath;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture(returned: true);
        posted = Json.from(body);
        postedPath = path;
        return {'id': 1};
      });
      await fill(tester, 'Hire period start (YYYY-MM-DD)', '2026-12-01');
      await fill(tester, 'Hire period end (YYYY-MM-DD)', '2026-12-02');
      await fill(tester, 'Agreed total (paise)', '75000');
      await fill(tester, 'Charge basis note', 'Negotiated fixed hire charge');
      await click(tester, 'Save hire charge draft');
      expect(postedPath, 'tools/charges');
      expect(posted!['amount_paise'], 75000);
      expect(posted!['period_start'], '2026-12-01');
      expect(posted!['period_end'], '2026-12-02');
      expect(posted!['issue_id'], 1);
      expect(posted!['basis_note'], 'Negotiated fixed hire charge');
      expect(posted!.containsKey('days'), isFalse);
    },
  );

  testWidgets(
    'invalid dates and fractional paise cannot create charge drafts',
    (tester) async {
      int writes = 0;
      await setup(tester, (path, [body]) async {
        if (body != null) writes++;
        return fixture(returned: true);
      });
      await fill(tester, 'Hire period start (YYYY-MM-DD)', '2026-02-30');
      await fill(tester, 'Agreed total (paise)', '75000');
      await click(tester, 'Save hire charge draft');
      expect(writes, 0);
      await fill(tester, 'Hire period start (YYYY-MM-DD)', '2026-12-01');
      await fill(tester, 'Agreed total (paise)', '75000.5');
      await click(tester, 'Save hire charge draft');
      expect(writes, 0);
    },
  );

  testWidgets('failed refresh clears live custody and blocks actions', (
    tester,
  ) async {
    bool fail = false;
    await setup(tester, (path, [body]) async {
      if (fail) throw Exception('Access unavailable');
      return fixture();
    });
    expect(find.textContaining('Still out'), findsOneWidget);
    fail = true;
    await tester.tap(find.byTooltip('Refresh tools'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Still out'), findsNothing);
    expect(find.textContaining('SCAF-1'), findsNothing);
    expect(find.text('Save tool issue'), findsNothing);
    expect(
      find.text('Live records unavailable. Refresh to continue.'),
      findsOneWidget,
    );
  });

  testWidgets('acknowledged issue retains saved result when refresh fails', (
    tester,
  ) async {
    bool saved = false;
    await setup(tester, (path, [body]) async {
      if (body != null) {
        saved = true;
        return {'id': 1};
      }
      if (saved) throw Exception('Refresh failed');
      return fixture(history: false);
    });
    await click(tester, 'Save tool issue');
    expect(
      find.textContaining('Tool issue saved. Live records unavailable:'),
      findsOneWidget,
    );
    expect(find.text('Save tool issue'), findsNothing);
  });

  testWidgets(
    'linked claim preserves charge coverage and agreed amount on retry',
    (tester) async {
      final bodies = <Json>[];
      await setup(
        tester,
        (path, [body]) async {
          if (body == null) return fixture(returned: true, charged: true);
          expect(path, 'claims');
          bodies.add(Json.from(body));
          throw Exception('Lost claim acknowledgment');
        },
        pickReceipt: () async =>
            (name: 'hire.pdf', bytes: utf8.encode('%PDF-rental')),
      );
      await fill(tester, 'Rental particulars', 'Scaffolding agreed period');
      await fill(tester, 'Expense date (YYYY-MM-DD)', '2026-12-02');
      await click(tester, 'Select rental receipt');
      await click(tester, 'Submit linked rental claim');
      await click(tester, 'Submit linked rental claim');
      expect(bodies, hasLength(2));
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      final body = bodies[0];
      expect(body['hire_charge_id'], 1);
      expect(body['category'], 'Tool rental');
      expect(body['tool_reference'], 'SCAF-1');
      expect(body['vendor'], 'Reliable Hire');
      expect(body['period_start'], '2026-12-01');
      expect(body['period_end'], '2026-12-02');
      expect(body['days'] * body['rate_paise'], 75000);
      expect(body['filename'], 'hire.pdf');
      expect(utf8.decode(base64Decode(body['receipt'])), '%PDF-rental');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('engineer can record custody but cannot prepare rental claims', (
    tester,
  ) async {
    await setup(
      tester,
      (path, [body]) async => fixture(charged: true),
      role: 'siteengineer',
    );
    expect(find.text('Save tool issue'), findsOneWidget);
    expect(find.text('Save tool return'), findsOneWidget);
    expect(find.text('Register tool'), findsNothing);
    expect(find.text('Save hire charge draft'), findsNothing);
    expect(find.text('Submit linked rental claim'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'late response from previous account cannot restore old records',
    (tester) async {
      final oldResponse = Completer<Json>();
      Future<dynamic> request(String path, [Json? body]) async {
        if (Uri.parse(path).queryParameters['project'] == 'Old site') {
          return oldResponse.future;
        }
        final result = fixture(history: false);
        (result['tools'] as List)[0]['code'] = 'NEW-SITE';
        return result;
      }

      await tester.pumpWidget(
        screen(request, account: 'old', project: 'Old site'),
      );
      await tester.pump();
      await tester.pumpWidget(
        screen(request, account: 'new', project: 'New site'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('NEW-SITE'), findsWidgets);
      oldResponse.complete(fixture());
      await tester.pumpAndSettle();
      expect(find.textContaining('NEW-SITE'), findsWidgets);
      expect(find.textContaining('SCAF-1'), findsNothing);
      expect(find.text('New site · Main'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Head Office registers identity and owned tools without invented rental cost',
    (tester) async {
      Json? posted;
      String? postedPath;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture(history: false);
        posted = Json.from(body);
        postedPath = path;
        return {'id': 3};
      }, role: 'headoffice');
      await fill(tester, 'Tool code', 'DRILL-1');
      await fill(tester, 'Tool name', 'Hammer drill');
      await click(tester, 'Register tool');
      expect(postedPath, 'tools/catalog');
      expect(posted!['code'], 'DRILL-1');
      expect(posted!['name'], 'Hammer drill');
      expect(posted!['ownership'], 'Owned');
      expect(posted!['rate_basis'], 'None');
      expect(posted!['rate_paise'], 0);
      expect(posted!['condition'], 'Good');
    },
  );

  testWidgets(
    'tool return preserves selected custody, date, condition and damage note',
    (tester) async {
      Json? posted;
      String? postedPath;
      await setup(tester, (path, [body]) async {
        if (body == null) return fixture();
        posted = Json.from(body);
        postedPath = path;
        return {'id': 1};
      });
      await fill(tester, 'Return date (YYYY-MM-DD)', '2026-12-02');
      final condition = find.widgetWithText(
        DropdownButtonFormField<String>,
        'Return condition',
      );
      await tester.ensureVisible(condition);
      await tester.tap(condition);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Damaged').last);
      await tester.pumpAndSettle();
      await fill(
        tester,
        'Damage/loss note (required for damaged/lost owned tools)',
        'Bent frame recorded for repair',
      );
      await click(tester, 'Save tool return');
      expect(postedPath, 'tools/returns');
      expect(posted!['issue_id'], 1);
      expect(posted!['returned_on'], '2026-12-02');
      expect(posted!['condition'], 'Damaged');
      expect(posted!['note'], 'Bent frame recorded for repair');
      expect(posted!.containsKey('amount_paise'), isFalse);
    },
  );

  testWidgets('invalid receipt cannot submit linked rental claim', (
    tester,
  ) async {
    int writes = 0;
    await setup(
      tester,
      (path, [body]) async {
        if (body != null) writes++;
        return fixture(returned: true, charged: true);
      },
      pickReceipt: () async =>
          (name: 'hire.pdf', bytes: utf8.encode('not a PDF')),
    );
    await fill(tester, 'Rental particulars', 'Scaffolding hire');
    await click(tester, 'Select rental receipt');
    await click(tester, 'Submit linked rental claim');
    expect(writes, 0);
    expect(find.text('hire.pdf'), findsNothing);
  });
}
