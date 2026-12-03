import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/tools.dart';

import 'session_assignment_test.dart' as session;

class ToolsNavigationApi extends session.SessionApi {
  final toolReads = <String>[];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path.startsWith('tools?')) {
      toolReads.add(path);
      return {
        'tools': <Json>[],
        'employees': <Json>[],
        'issues': <Json>[],
        'returns': <Json>[],
        'charges': <Json>[],
      };
    }
    return super.request(path, body);
  }
}

void main() {
  testWidgets('ledger opens tools for the selected account and location', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = ToolsNavigationApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          api: api,
          openOutbox: () async => session.MemoryQueue(),
        ),
      ),
    );
    expect(find.text('Tools and hire charges'), findsNothing);
    await session.signIn(tester, 'field.one');
    await tester.ensureVisible(find.text('Tools and hire charges'));
    await tester.tap(find.text('Tools and hire charges'));
    await tester.pumpAndSettle();
    final screen = tester.widget<ToolsScreen>(find.byType(ToolsScreen));
    expect(screen.account, 'field.one');
    expect(screen.role, 'technician');
    expect(screen.project, 'Job field.one');
    expect(screen.building, 'Main');
    expect(api.toolReads, hasLength(1));
    expect(Uri.parse(api.toolReads.single).queryParameters, {
      'project': 'Job field.one',
      'building': 'Main',
    });
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ToolsScreen), findsNothing);
    expect(find.text('Tools and hire charges'), findsOneWidget);
  });
}
