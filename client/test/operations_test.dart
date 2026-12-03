import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/operations.dart';

Json state({bool packages = true, bool history = false}) => {
  'employees': [
    {'account': 'field.one', 'role': 'technician'},
  ],
  'packages': packages
      ? [
          {'id': 3, 'name': 'Lighting'},
        ]
      : <Json>[],
  'rates': <Json>[],
  'attendance': history
      ? [
          {
            'id': 1,
            'account': 'field.one',
            'work_date': '2026-12-01',
            'minutes': 360,
            'amount_paise': 60000,
            'day_rate_paise': 80000,
            'rate_id': 1,
            'package_id': 3,
            'work_area': 'Ward 4',
            'created_by': 'supervisor',
            'created_at': '2026-12-01T18:00:00Z',
          },
        ]
      : <Json>[],
  'notes': history
      ? [
          {
            'id': 1,
            'text': 'Installed ward lighting',
            'work_date': '2026-12-01',
            'package_id': 3,
            'work_area': 'Ward 4',
            'created_by': 'field.one',
            'created_at': '2026-12-01T18:01:00Z',
          },
        ]
      : <Json>[],
};
Future<void> setup(
  WidgetTester tester,
  Future<dynamic> Function(String, [Json?]) request, {
  String role = 'supervisor',
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: OperationsScreen(
        request: request,
        role: role,
        account: role,
        project: 'Hospital',
        building: 'Main',
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> click(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'technician records notes and sees own attendance without office controls',
    (tester) async {
      Json? posted;
      String? postPath;
      await setup(tester, (path, [body]) async {
        if (body != null) {
          posted = body;
          postPath = path;
          return {'id': 1};
        }
        return state(history: true);
      }, role: 'technician');
      expect(find.text('Save attendance'), findsNothing);
      expect(find.text('Save employee rate'), findsNothing);
      expect(find.text('My attendance'), findsOneWidget);
      expect(find.textContaining('360 minutes · ₹600.00'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Daily note'),
        'Ward completed',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Work date (YYYY-MM-DD)'),
        '2026-12-01',
      );
      await click(tester, 'Save daily note');
      expect(postPath, 'operations/notes');
      expect(posted!['text'], 'Ward completed');
      expect(posted!['package_id'], 3);
      expect(posted!['project'], 'Hospital');
      expect(posted!['building'], 'Main');
      expect(posted!.containsKey('created_by'), false);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'lost acknowledgment retry retains UUID and server owns attendance valuation',
    (tester) async {
      final bodies = <Json>[];
      await setup(tester, (path, [body]) async {
        if (body == null) return state();
        bodies.add(Json.from(body));
        if (bodies.length == 1) throw Exception('Lost acknowledgment');
        return {'id': 1};
      });
      await tester.enterText(
        find.widgetWithText(TextField, 'Worked minutes'),
        '360',
      );
      await click(tester, 'Save attendance');
      expect(find.textContaining('Lost acknowledgment'), findsOneWidget);
      await click(tester, 'Save attendance');
      expect(bodies.length, 2);
      expect(jsonEncode(bodies[0]), jsonEncode(bodies[1]));
      expect(bodies[0]['minutes'], 360);
      expect(bodies[0]['account'], 'field.one');
      for (final key in ['amount_paise', 'day_rate_paise', 'rate_id']) {
        expect(bodies[0].containsKey(key), isFalse);
      }
      expect(find.text('Attendance saved.'), findsOneWidget);
    },
  );
  testWidgets('changed failed attendance gets new UUID', (tester) async {
    final bodies = <Json>[];
    await setup(tester, (path, [body]) async {
      if (body == null) return state();
      bodies.add(Json.from(body));
      throw Exception('Network unavailable');
    });
    await click(tester, 'Save attendance');
    await tester.enterText(
      find.widgetWithText(TextField, 'Worked minutes'),
      '360',
    );
    await click(tester, 'Save attendance');
    expect(bodies[0]['client_id'], isNot(bodies[1]['client_id']));
    expect(bodies[1]['minutes'], 360);
  });
  testWidgets('failed refresh clears history and blocks entries', (
    tester,
  ) async {
    bool fail = false;
    await setup(tester, (path, [body]) async {
      if (fail) throw Exception('Access unavailable');
      return state(history: true);
    });
    expect(find.textContaining('Installed ward lighting'), findsOneWidget);
    fail = true;
    await tester.tap(find.byTooltip('Refresh daily records'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Installed ward lighting'), findsNothing);
    expect(find.textContaining('Saved day rate'), findsNothing);
    expect(find.text('Save attendance'), findsNothing);
    expect(
      find.text('Live records unavailable. Refresh to continue.'),
      findsOneWidget,
    );
  });
  testWidgets(
    'successful write followed by failed refresh retains saved feedback',
    (tester) async {
      bool saved = false;
      await setup(tester, (path, [body]) async {
        if (body != null) {
          saved = true;
          return {'id': 1};
        }
        if (saved) throw Exception('Refresh failed');
        return state();
      });
      await click(tester, 'Save attendance');
      expect(
        find.textContaining('Attendance saved. Live records unavailable:'),
        findsOneWidget,
      );
      expect(find.text('Save attendance'), findsNothing);
    },
  );
  testWidgets('Head Office enters exact dated rate in paise', (tester) async {
    Json? posted;
    String? postPath;
    await setup(
      tester,
      (path, [body]) async {
        if (body != null) {
          posted = Json.from(body);
          postPath = path;
          return {'id': 1};
        }
        return state();
      },
      role: 'headoffice',
      width: 1000,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Effective from (YYYY-MM-DD)'),
      '2026-12-01',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Eight-hour day rate (paise)'),
      '80000',
    );
    await click(tester, 'Save employee rate');
    expect(postPath, 'operations/rates');
    expect(posted!['day_rate_paise'], 80000);
    expect(posted!['effective_from'], '2026-12-01');
    expect(posted!['account'], 'field.one');
    expect(find.text('Employee rate saved.'), findsOneWidget);
  });
  testWidgets('empty packages prevent attendance and note entry', (
    tester,
  ) async {
    await setup(tester, (path, [body]) async => state(packages: false));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save attendance'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save daily note'),
          )
          .onPressed,
      isNull,
    );
    expect(find.textContaining('No work items available.'), findsOneWidget);
  });
  testWidgets('busy submission blocks double taps and leaving screen is safe', (
    tester,
  ) async {
    final response = Completer<Json>();
    int writes = 0;
    await setup(tester, (path, [body]) async {
      if (body != null) {
        writes++;
        return response.future;
      }
      return state();
    });
    await tester.ensureVisible(find.text('Save attendance'));
    await tester.tap(find.text('Save attendance'));
    await tester.pump();
    await tester.tap(find.text('Save attendance'));
    await tester.pump();
    expect(writes, 1);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    response.complete({'id': 1});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
