import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:siteledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'reconnect waits for UI work and serializes overlapping triggers',
    () async {
      final events = StreamController<bool>(sync: true);
      var available = false, calls = 0, active = 0, maximum = 0;
      final completions = <Completer<void>>[];
      final coordinator = ReconnectSync(
        connectivity: events.stream,
        canSync: () => available,
        sync: () async {
          calls++;
          active++;
          if (active > maximum) maximum = active;
          final done = Completer<void>();
          completions.add(done);
          await done.future;
          active--;
        },
      );
      events.add(false);
      events.add(true);
      expect(calls, 0);
      available = true;
      coordinator.retryPending();
      expect(calls, 1);
      events.add(true);
      coordinator.request();
      expect(calls, 1);
      completions[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      expect(maximum, 1);
      completions[1].complete();
      await Future<void>.delayed(Duration.zero);
      await coordinator.dispose();
      events.add(true);
      coordinator.request();
      expect(calls, 2);
      await events.close();
    },
  );

  test(
    'failed reconnect reports error and retries only on another trigger',
    () async {
      final events = StreamController<bool>(sync: true);
      var calls = 0;
      final errors = <Object>[];
      final coordinator = ReconnectSync(
        connectivity: events.stream,
        canSync: () => true,
        sync: () async {
          calls++;
          throw const SocketException('offline');
        },
        onError: errors.add,
      );
      events.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(errors.single, isA<SocketException>());
      coordinator.retryPending();
      expect(calls, 1);
      events.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      await coordinator.dispose();
      await events.close();
    },
  );

  test(
    'stale correction stays queued without blocking an independent claim',
    () async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.execute(
        'CREATE TABLE queue(id TEXT PRIMARY KEY,owner TEXT NOT NULL,payload TEXT NOT NULL)',
      );
      final box = Outbox(db);
      await box.save('owner', {'client_id': 'stale', '_resubmit_claim': 1});
      await box.save('owner', {'client_id': 'valid'});
      final attempted = <String>[];
      await expectLater(
        box.sync('owner', (payload) async {
          attempted.add(payload['client_id'] as String);
          if (payload['client_id'] == 'stale') {
            throw const LedgerApiException(409, 'Claim changed');
          }
          return {'client_id': payload['client_id'], 'number': 'EXP-0002'};
        }),
        throwsA(isA<LedgerApiException>()),
      );
      expect(attempted, ['stale', 'valid']);
      expect((await box.pending('owner')).map((p) => p['client_id']), [
        'stale',
      ]);
      await db.close();
    },
  );

  test(
    'legacy and corrected payloads survive lost acknowledgments and reopen',
    () async {
      sqfliteFfiInit();
      final folder = await Directory.systemTemp.createTemp('expense-reconnect');
      addTearDown(() => folder.delete(recursive: true));
      Future<Outbox> open() async => Outbox(
        await databaseFactoryFfi.openDatabase(
          '${folder.path}/claims.sqlite',
          options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) => db.execute(
              'CREATE TABLE queue(id TEXT PRIMARY KEY,owner TEXT NOT NULL,payload TEXT NOT NULL)',
            ),
          ),
        ),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <({String path, Json body})>[];
      var acknowledge = false;
      server.listen((request) async {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join()) as Json;
        requests.add((path: request.uri.path, body: body));
        final claim = body['claim'] as Json? ?? body;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'client_id': acknowledge ? claim['client_id'] : 'wrong-ack',
            'number': 'EXP-0001',
          }),
        );
        await request.response.close();
      });
      final api = LedgerApi(Uri.parse('http://127.0.0.1:${server.port}'))
        ..token = 'session';
      final owner = '${api.base}|supervisor.one';
      final legacy = <String, dynamic>{
        'client_id': 'legacy-uuid',
        'project': 'Job',
        'building': 'A',
        'kind': 'Daily',
        'days': 3,
        'rate_paise': 40000,
        'receipt': 'JVBERi1vcmlnaW5hbA==',
      };
      final corrected = <String, dynamic>{
        ...legacy,
        'client_id': 'corrected-uuid',
        'category': 'Tool rental',
        'tool_reference': 'Scaffold 42',
        '_resubmit_claim': 1,
        '_resubmit_version': 3,
      };
      var box = await open();
      await box.save(owner, legacy);
      await box.save(owner, corrected);
      await expectLater(
        box.sync(owner, (data) => submitQueuedClaim(api, data)),
        throwsException,
      );
      expect(await box.pending(owner), [legacy, corrected]);
      await box.db.close();
      box = await open();
      expect(await box.pending(owner), [legacy, corrected]);
      expect(await box.pending('${api.base}|another'), isEmpty);
      acknowledge = true;
      await box.sync(owner, (data) => submitQueuedClaim(api, data));
      expect(await box.pending(owner), isEmpty);
      expect(requests[0].path, '/v1/claims');
      expect(requests[0].body, legacy);
      expect(requests[1].path, '/v1/claims');
      expect(requests[1].body, legacy);
      final body = Map<String, dynamic>.from(corrected)
        ..remove('_resubmit_claim')
        ..remove('_resubmit_version');
      expect(requests[2].path, '/v1/claims/1/resubmit');
      expect(requests[2].body, {'version': 3, 'claim': body});
      await box.db.close();
    },
  );
}
