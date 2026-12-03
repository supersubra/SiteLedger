import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:uuid/uuid.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native outbox retains a receipt until acknowledged', (_) async {
    final id = const Uuid().v4();
    final owner = 'integration-test/$id';
    final payload = {'client_id': id, 'receipt': 'JVBERi0='};
    var box = await Outbox.open();
    addTearDown(() async {
      if (!box.db.isOpen) box = await Outbox.open();
      await box.db.delete('queue', where: 'owner = ?', whereArgs: [owner]);
      await box.db.close();
    });

    await box.save(owner, payload);
    await box.db.close();
    box = await Outbox.open();
    expect(await box.pending(owner), [payload]);
    await expectLater(
      box.sync(owner, (_) async => {'client_id': id}),
      throwsA(isA<Exception>()),
    );
    expect(await box.pending(owner), [payload]);
    await box.sync(owner, (_) async => {'client_id': id, 'number': 'EXP-test'});
    expect(await box.pending(owner), isEmpty);
  });
}
