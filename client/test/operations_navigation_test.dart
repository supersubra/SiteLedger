import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/operations.dart';

import 'session_assignment_test.dart' as session;

class OperationsNavigationApi extends session.SessionApi {
  final operationReads = <String>[];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path.startsWith('operations?')) {
      operationReads.add(path);
      return {
        'employees': <Json>[],
        'packages': <Json>[],
        'rates': <Json>[],
        'attendance': <Json>[],
        'notes': <Json>[],
      };
    }
    return super.request(path, body);
  }
}

void main() {
  testWidgets(
    'signed-in ledger opens operations for the selected account and location',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = OperationsNavigationApi();
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            api: api,
            openOutbox: () async => session.MemoryQueue(),
          ),
        ),
      );
      expect(find.text('Attendance and daily notes'), findsNothing);
      await session.signIn(tester, 'field.one');
      await tester.tap(find.text('Attendance and daily notes'));
      await tester.pumpAndSettle();
      final screen = tester.widget<OperationsScreen>(
        find.byType(OperationsScreen),
      );
      expect(screen.account, 'field.one');
      expect(screen.role, 'technician');
      expect(screen.project, 'Job field.one');
      expect(screen.building, 'Main');
      expect(api.operationReads, hasLength(1));
      final query = Uri.parse(api.operationReads.single).queryParameters;
      expect(query, {'project': 'Job field.one', 'building': 'Main'});
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(OperationsScreen), findsNothing);
      expect(find.text('Attendance and daily notes'), findsOneWidget);
    },
  );
}
