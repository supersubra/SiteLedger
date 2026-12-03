import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:siteledger/main.dart';

class SessionApi extends LedgerApi {
  SessionApi() : super(Uri.parse('http://test'));
  String actor = '';
  bool revoked = false;
  List<Json> get places => revoked
      ? []
      : [
          {'project': 'Job $actor', 'building': 'Main'},
        ];

  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (path == 'login') {
      actor = body!['account'];
      revoked = false;
      return {
        'token': actor,
        'account': actor,
        'role': 'technician',
        'locations': places,
      };
    }
    if (path == 'me') {
      return {'account': actor, 'role': 'technician', 'locations': places};
    }
    if (path == 'claims' && body != null) {
      throw const LedgerApiException(422, 'Project no longer assigned');
    }
    if (path == 'claims') {
      return revoked
          ? <Json>[]
          : <Json>[
              {
                'id': 1,
                'number': 'EXP-$actor',
                'amount': 120000,
                'project': 'Job $actor',
                'building': 'Main',
                'claimant': actor,
                'status': 'Submitted',
                'reviewer': 'supervisor',
                'version': 1,
                'description': 'Submitted $actor',
                'expense_date': '2026-12-01',
                'kind': 'Daily',
                'days': 3,
                'rate_paise': 40000,
                'filename': 'receipt.pdf',
                'payment': null,
                'history': <Json>[],
              },
            ];
    }
    if (path.startsWith('comparison')) {
      return {'quoted_paise': 0, 'postings': 0, 'actual_paise': 0};
    }
    throw StateError('Unexpected request: $path');
  }
}

class MemoryQueue implements Outbox {
  final data = <String, List<Json>>{};
  @override
  Future<List<Json>> pending(String owner) async => data[owner] ?? [];
  @override
  Future<void> save(String owner, Json payload) async =>
      data.putIfAbsent(owner, () => []).add(payload);
  @override
  Future<void> sync(String owner, Future<dynamic> Function(Json) submit) async {
    for (final item in [...await pending(owner)]) {
      await submit(item);
      data[owner]!.remove(item);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> signIn(WidgetTester tester, String account) async {
  await tester.enterText(find.byType(TextFormField).first, account);
  await tester.enterText(find.byType(TextFormField).last, 'password');
  await tester.tap(find.text('Sign in'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'live revocation removes remote data and keeps saved claims syncable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = SessionApi();
      final box = MemoryQueue();
      await box.save('${api.base}|one', {
        'client_id': 'saved',
        'description': 'Unsent one',
        'project': 'Job one',
        'building': 'Main',
        'receipt': 'original',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: LedgerScreen(api: api, openOutbox: () async => box),
        ),
      );
      await signIn(tester, 'one');
      expect(find.textContaining('EXP-one'), findsOneWidget);
      api.revoked = true;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(
        find.text('No assigned projects. Contact Head Office.'),
        findsOneWidget,
      );
      expect(find.textContaining('EXP-one'), findsNothing);
      expect(find.text('Unsent one'), findsOneWidget);
      expect(find.text('Site overhead · actual cost'), findsNothing);
      await tester.tap(find.text('Sync saved claims'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unsent claims and receipts remain saved'),
        findsOneWidget,
      );
      expect(
        (await box.pending('${api.base}|one')).single['receipt'],
        'original',
      );
    },
  );

  testWidgets('switching same-role accounts isolates queues and locations', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = SessionApi();
    final box = MemoryQueue();
    for (final account in ['one', 'two']) {
      await box.save('${api.base}|$account', {
        'client_id': account,
        'description': 'Unsent $account',
        'project': 'Job $account',
        'building': 'Main',
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        home: LedgerScreen(api: api, openOutbox: () async => box),
      ),
    );
    await signIn(tester, 'one');
    expect(find.text('Unsent one'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await signIn(tester, 'two');
    expect(find.text('Unsent one'), findsNothing);
    expect(find.textContaining('EXP-one'), findsNothing);
    expect(find.text('Unsent two'), findsOneWidget);
    expect(find.text('Job two · Main'), findsOneWidget);
    expect(find.textContaining('EXP-two'), findsOneWidget);
    expect(await box.pending('${api.base}|one'), hasLength(1));
  });
}
