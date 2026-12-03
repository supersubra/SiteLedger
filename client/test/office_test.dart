import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/office.dart';

void main() {
  testWidgets(
    'office creates buildings, assigns employees and revokes access',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final projects = <Json>[];
      final employees = <Json>[
        {'account': 'field.one', 'role': 'technician', 'projects': <String>[]},
        {'account': 'field.two', 'role': 'technician', 'projects': <String>[]},
        {'account': 'office', 'role': 'headoffice', 'projects': <String>[]},
      ];
      final requests = <Json>[];
      Future<dynamic> request(String path, [Json? body]) async {
        if (body == null) {
          return path == 'office/projects' ? projects : employees;
        }
        requests.add({'path': path, ...body});
        if (path == 'office/projects') {
          projects.add({
            'project': body['project'],
            'buildings': List<String>.from(body['buildings']),
          });
        } else if (path == 'office/buildings') {
          final p = projects.singleWhere(
            (p) => p['project'] == body['project'],
          );
          (p['buildings'] as List).add(body['building']);
        } else if (path == 'office/assignments') {
          final e = employees.singleWhere(
            (e) => e['account'] == body['account'],
          );
          final assignments = e['projects'] as List;
          if (body['assigned'] == true) {
            assignments.add(body['project']);
          } else {
            assignments.remove(body['project']);
          }
        }
        return body;
      }

      await tester.pumpWidget(
        MaterialApp(home: OfficeScreen(request: request)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Project name'),
        'Hospital',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Buildings (one per line)'),
        'East\nWest',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create project'));
      await tester.pumpAndSettle();
      expect(projects.single['buildings'], ['East', 'West']);
      expect(find.text('Buildings: East, West'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'New building name'),
        'Stores',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add building'));
      await tester.pumpAndSettle();
      expect(projects.single['buildings'], ['East', 'West', 'Stores']);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Assign selected project'),
      );
      await tester.pumpAndSettle();
      expect(employees.first['projects'], ['Hospital']);
      expect(requests.last, {
        'path': 'office/assignments',
        'account': 'field.one',
        'project': 'Hospital',
        'assigned': true,
      });
      await tester.tap(find.widgetWithText(TextButton, 'Revoke access'));
      await tester.pumpAndSettle();
      expect(employees.first['projects'], isEmpty);
      expect(
        find.textContaining('Saved claims stay on their device'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('office retains entered project when API rejects creation', (
    tester,
  ) async {
    Future<dynamic> request(String path, [Json? body]) async {
      if (body != null) throw Exception('Project already exists');
      return <Json>[];
    }

    await tester.pumpWidget(MaterialApp(home: OfficeScreen(request: request)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Project name'),
      'Existing project',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Buildings (one per line)'),
      'Main',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create project'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Project already exists'), findsOneWidget);
    expect(find.text('Existing project'), findsOneWidget);
    expect(find.text('Main'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
