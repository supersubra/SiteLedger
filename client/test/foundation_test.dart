import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/foundation.dart';
import 'package:siteledger/ledger.dart';

class FoundationFixture {
  final customers = <Json>[];
  final contractors = <Json>[];
  final packages = <Json>[];
  final grants = <Json>[];
  bool reject = false;
  Json settings = {
    'project': 'Hospital',
    'customer_id': null,
    'breakdown_depth': 3,
  };

  Future<dynamic> request(String path, [Json? body]) async {
    final route = Uri.parse(path).path;
    if (body != null) {
      if (reject) throw const LedgerApiException(409, 'Name already exists');
      if (route == 'office/customers') {
        customers.add({'id': customers.length + 1, ...body});
      }
      if (route == 'office/contractors') {
        contractors.add({'id': contractors.length + 1, ...body});
      }
      if (route == 'office/project-settings') settings = {...body};
      if (route == 'office/work-packages') {
        final parent = packages
            .where((n) => n['id'] == body['parent_id'])
            .firstOrNull;
        packages.add({
          'id': packages.length + 1,
          ...body,
          'level': parent == null ? 1 : (parent['level'] as int) + 1,
        });
      }
      if (route == 'office/package-assignments') {
        grants.removeWhere(
          (g) =>
              g['account'] == body['account'] &&
              g['package_id'] == body['package_id'],
        );
        if (body['assigned'] == true) {
          grants.add({
            'account': body['account'],
            'package_id': body['package_id'],
          });
        }
      }
      return body;
    }
    return switch (route) {
      'office/customers' => customers,
      'office/contractors' => contractors,
      'office/projects' => <Json>[
        {
          'project': 'Hospital',
          'buildings': ['Main'],
        },
      ],
      'office/contractor-accounts' => <Json>[
        {
          'account': 'cabling.one',
          'contractor_id': 1,
          'contractor_name': 'Cabling Ltd',
        },
      ],
      'office/project-settings' => settings,
      'office/work-packages' => packages,
      'office/package-assignments' => grants,
      _ => throw StateError('Unexpected route: $route'),
    };
  }
}

void main() {
  testWidgets(
    'office links customer, creates nested packages and grants exact access',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = FoundationFixture();
      await tester.pumpWidget(
        MaterialApp(home: FoundationScreen(request: fixture.request)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Customer name'),
        'CityCare',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Customer contact'),
        'Accounts',
      );
      await tester.tap(find.text('Add customer'));
      await tester.pumpAndSettle();
      expect(fixture.customers.single['name'], 'CityCare');
      await tester.enterText(
        find.widgetWithText(TextField, 'Contractor name'),
        'Cabling Ltd',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Contractor trade'),
        'Electrical',
      );
      await tester.tap(find.text('Add contractor'));
      await tester.pumpAndSettle();
      expect(fixture.contractors.single['trade'], 'Electrical');
      await tester.tap(find.text('Work packages'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('customer-Hospital-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CityCare').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Add work package'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Save project settings'));
      await tester.pumpAndSettle();
      expect(fixture.settings['customer_id'], 1);
      await tester.enterText(
        find.widgetWithText(TextField, 'Work package name'),
        'Electrical',
      );
      await tester.tap(find.text('Add work package'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parent-Hospital-0-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Electrical').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Work package name'),
        'Earthing',
      );
      await tester.tap(find.text('Add work package'));
      await tester.pumpAndSettle();
      expect(fixture.packages.last['parent_id'], 1);
      expect(fixture.packages.last['level'], 2);
      await tester.tap(find.text('Access'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('grant-Hospital-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Electrical / Earthing').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grant package access'));
      await tester.pumpAndSettle();
      expect(fixture.grants, [
        {'account': 'cabling.one', 'package_id': 2},
      ]);
      expect(
        find.textContaining(
          'Parent, child and sibling packages need separate grants',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Revoke package access'));
      await tester.pumpAndSettle();
      expect(fixture.grants, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow screen retains failed master entry for correction', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = FoundationFixture()..reject = true;
    await tester.pumpWidget(
      MaterialApp(home: FoundationScreen(request: fixture.request)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Customer name'),
      'Existing',
    );
    await tester.tap(find.text('Add customer'));
    await tester.pumpAndSettle();
    expect(find.text('Name already exists'), findsOneWidget);
    expect(find.text('Existing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
