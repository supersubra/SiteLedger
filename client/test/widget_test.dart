import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:siteledger/main.dart';
import 'package:siteledger/ledger.dart';

import 'session_assignment_test.dart' as session;

class DemoLoginApi extends session.SessionApi {
  final logins = <Json>[];

  @override
  Future<dynamic> request(String path, [Json? body]) {
    if (path == 'login') logins.add(Json.from(body!));
    return super.request(path, body);
  }
}

void main() {
  testWidgets('starts with account sign-in', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LedgerScreen()));
    expect(find.text('Account sign-in'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    final field = find.byType(EditableText).last;
    expect(tester.widget<EditableText>(field).controller.text, '');
    await tester.enterText(field, 'another-password');
    expect(
      tester.widget<EditableText>(field).controller.text,
      'another-password',
    );
  });
  testWidgets('demo roles sign in without typing and refill after sign out', (
    tester,
  ) async {
    final api = DemoLoginApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(
          api: api,
          demoLogin: true,
          openOutbox: () async => session.MemoryQueue(),
        ),
      ),
    );
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).last)
          .controller
          .text,
      'local_demo_only',
    );
    for (final account in [
      'headoffice',
      'technician',
      'supervisor',
      'siteengineer',
      'pm',
    ]) {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      final label = '${roles[account]} ($account)';
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(api.logins.last, {
        'account': account,
        'password': 'local_demo_only',
      });
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        'local_demo_only',
      );
    }
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other account').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'contractor.one');
    await tester.enterText(find.byType(TextFormField).last, 'custom-password');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(api.logins.last, {
      'account': 'contractor.one',
      'password': 'custom-password',
    });
  });
}
