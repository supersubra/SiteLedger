import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';

class ContractorApi extends LedgerApi {
  ContractorApi() : super(Uri.parse('http://test'));
  String actor = '';
  bool revoked = false, failed = false;
  final calls = <String>[];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    calls.add(path);
    if (path == 'login') {
      actor = body!['account'];
      revoked = false;
      return {
        'token': actor,
        'account': actor,
        'role': 'contractor',
        'locations': <Json>[],
      };
    }
    if (path == 'contractor/packages') {
      if (failed) throw const LedgerApiException(401, 'Sign in again');
      return revoked
          ? <Json>[]
          : <Json>[
              {
                'id': 1,
                'project': 'Hospital',
                'level': 2,
                'name': 'Earthing $actor',
              },
            ];
    }
    throw StateError('Contractor accessed employee route: $path');
  }
}

Future<void> login(WidgetTester tester, String account) async {
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Account'),
    account,
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Password'),
    'password',
  );
  await tester.tap(find.text('Sign in'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'contractor login isolates users and never opens employee queue or routes',
    (tester) async {
      final api = ContractorApi();
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(
            api: api,
            openOutbox: () async =>
                throw StateError('Contractor opened employee outbox'),
          ),
        ),
      );
      await login(tester, 'cabling.one');
      expect(find.text('Earthing cabling.one'), findsOneWidget);
      expect(find.text('Claims'), findsNothing);
      expect(
        find.text('No assigned projects. Contact Head Office.'),
        findsNothing,
      );
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await login(tester, 'cabling.two');
      expect(find.text('Earthing cabling.one'), findsNothing);
      expect(find.text('Earthing cabling.two'), findsOneWidget);
      expect(api.calls, [
        'login',
        'contractor/packages',
        'login',
        'contractor/packages',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('contractor refresh clears revoked and failed cached packages', (
    tester,
  ) async {
    final api = ContractorApi();
    await tester.pumpWidget(MaterialApp(home: LedgerScreen(api: api)));
    await login(tester, 'cabling.one');
    api.revoked = true;
    await tester.tap(find.byTooltip('Refresh packages'));
    await tester.pumpAndSettle();
    expect(find.text('Earthing cabling.one'), findsNothing);
    expect(find.text('No assigned work packages.'), findsOneWidget);
    api.revoked = false;
    await tester.tap(find.byTooltip('Refresh packages'));
    await tester.pumpAndSettle();
    expect(find.text('Earthing cabling.one'), findsOneWidget);
    api.failed = true;
    await tester.tap(find.byTooltip('Refresh packages'));
    await tester.pumpAndSettle();
    expect(find.text('Earthing cabling.one'), findsNothing);
    expect(find.text('Sign in again'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Account sign-in'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
