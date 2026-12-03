import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/subcontracts.dart';

import 'session_assignment_test.dart' as session;
import 'contractor_screen_test.dart' as contractor;

Json emptyRecords() => {
  'contractors': <Json>[],
  'packages': <Json>[],
  'agreements': <Json>[],
  'measurements': <Json>[],
  'decisions': <Json>[],
  'certifications': <Json>[],
  'invoices': <Json>[],
  'settlements': <Json>[],
};

class SubcontractNavigationApi extends session.SessionApi {
  final reads = <String>[];
  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path.startsWith('subcontracts?')) {
      reads.add(path);
      return emptyRecords();
    }
    final result = await super.request(path, body);
    if (path == 'login' || path == 'me') {
      return {...Json.from(result), 'role': 'supervisor'};
    }
    return result;
  }
}

class PackageFinancialApi extends contractor.ContractorApi {
  final reads = <String>[];
  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path == 'contractor/packages/1/subcontracts') {
      reads.add(path);
      return emptyRecords();
    }
    return super.request(path, body);
  }
}

void main() {
  testWidgets('staff opens subcontracts at selected location', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = SubcontractNavigationApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          api: api,
          openOutbox: () async => session.MemoryQueue(),
        ),
      ),
    );
    await session.signIn(tester, 'site.lead');
    await tester.ensureVisible(find.text('Subcontracts and settlement'));
    await tester.tap(find.text('Subcontracts and settlement'));
    await tester.pumpAndSettle();
    final screen = tester.widget<SubcontractsScreen>(
      find.byType(SubcontractsScreen),
    );
    expect(screen.account, 'site.lead');
    expect(screen.role, 'supervisor');
    expect(screen.project, 'Job site.lead');
    expect(screen.building, 'Main');
    expect(Uri.parse(api.reads.single).queryParameters, {
      'project': 'Job site.lead',
      'building': 'Main',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('technician has no subcontract financial navigation', (
    tester,
  ) async {
    final api = session.SessionApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          api: api,
          openOutbox: () async => session.MemoryQueue(),
        ),
      ),
    );
    await session.signIn(tester, 'field.one');
    expect(find.text('Subcontracts and settlement'), findsNothing);
  });

  testWidgets(
    'contractor opens only the selected exact package financial route',
    (tester) async {
      final api = PackageFinancialApi();
      await tester.pumpWidget(MaterialApp(home: LedgerScreen(api: api)));
      await contractor.login(tester, 'cabling.one');
      await tester.tap(find.text('Earthing cabling.one'));
      await tester.pumpAndSettle();
      expect(find.byType(ContractorSubcontractsScreen), findsOneWidget);
      expect(api.reads, ['contractor/packages/1/subcontracts']);
      expect(api.calls, ['login', 'contractor/packages']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(api.calls.last, 'contractor/packages');
      expect(tester.takeException(), isNull);
    },
  );
}
