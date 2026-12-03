import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/customer_measurements.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';

import 'session_assignment_test.dart' as session;
import 'contractor_screen_test.dart' as contractor;

class CustomerNavigationApi extends session.SessionApi {
  CustomerNavigationApi(this.role);
  final String role;
  final reads = <String>[];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path.startsWith('customer-measurements?')) {
      reads.add(path);
      return {
        'entitlements': <Json>[],
        'packages': <Json>[],
        'measurements': <Json>[],
        'decisions': <Json>[],
        'certifications': <Json>[],
      };
    }
    final result = await super.request(path, body);
    if (path == 'login' || path == 'me') {
      return {...Json.from(result), 'role': role};
    }
    return result;
  }
}

void main() {
  for (final role in ['pm', 'headoffice', 'supervisor', 'siteengineer']) {
    testWidgets('$role opens customer measurements at selected location', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = CustomerNavigationApi(role);
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            api: api,
            openOutbox: () async => session.MemoryQueue(),
          ),
        ),
      );
      await session.signIn(tester, 'commercial.one');
      final button = find.text('Customer measurements and certification');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final screen = tester.widget<CustomerMeasurementsScreen>(
        find.byType(CustomerMeasurementsScreen),
      );
      expect(screen.account, 'commercial.one');
      expect(screen.role, role);
      expect(screen.project, 'Job commercial.one');
      expect(screen.building, 'Main');
      expect(Uri.parse(api.reads.single).queryParameters, {
        'project': 'Job commercial.one',
        'building': 'Main',
      });
      expect(tester.takeException(), isNull);
    });
  }

  for (final role in ['technician']) {
    testWidgets('$role has no customer commercial navigation', (tester) async {
      final api = CustomerNavigationApi(role);
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            api: api,
            openOutbox: () async => session.MemoryQueue(),
          ),
        ),
      );
      await session.signIn(tester, 'field.one');
      expect(
        find.text('Customer measurements and certification'),
        findsNothing,
      );
      expect(api.reads, isEmpty);
    });
  }

  testWidgets('contractor remains on exact-package navigation', (tester) async {
    final api = contractor.ContractorApi();
    await tester.pumpWidget(MaterialApp(home: LedgerScreen(api: api)));
    await contractor.login(tester, 'cabling.one');
    expect(find.text('Customer measurements and certification'), findsNothing);
    expect(api.calls, ['login', 'contractor/packages']);
  });
}
