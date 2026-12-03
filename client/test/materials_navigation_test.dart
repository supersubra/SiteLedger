import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/materials.dart';

import 'session_assignment_test.dart' as session;

class MaterialsNavigationApi extends session.SessionApi {
  final materialReads = <String>[];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path.startsWith('materials?')) {
      materialReads.add(path);
      return {
        'estimates': <Json>[],
        'route': <String>[],
        'requests': <Json>[],
        'dispatches': <Json>[],
        'receipts': <Json>[],
        'issues': <Json>[],
        'summary': <Json>[],
        'packages': <Json>[],
      };
    }
    return super.request(path, body);
  }
}

void main() {
  testWidgets(
    'signed-in ledger opens materials for the selected account and location',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = MaterialsNavigationApi();
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            api: api,
            openOutbox: () async => session.MemoryQueue(),
          ),
        ),
      );
      expect(find.text('Material requests and stores'), findsNothing);
      await session.signIn(tester, 'field.one');
      await tester.tap(find.text('Material requests and stores'));
      await tester.pumpAndSettle();
      final screen = tester.widget<MaterialsScreen>(
        find.byType(MaterialsScreen),
      );
      expect(screen.account, 'field.one');
      expect(screen.role, 'technician');
      expect(screen.project, 'Job field.one');
      expect(screen.building, 'Main');
      expect(api.materialReads, hasLength(1));
      final query = Uri.parse(api.materialReads.single).queryParameters;
      expect(query, {'project': 'Job field.one', 'building': 'Main'});
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MaterialsScreen), findsNothing);
      expect(find.text('Material requests and stores'), findsOneWidget);
    },
  );
}
