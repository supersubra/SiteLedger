import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:siteledger/ledger.dart';

void main() {
  test('HTTP revocation retains receipt and owner across reopening', () async {
    sqfliteFfiInit();
    final folder = await Directory.systemTemp.createTemp('ledger-revoked');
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
    var allowed = false;
    final submitted = <Json>[];
    server.listen((request) async {
      expect(request.uri.path, '/v1/claims');
      expect(request.headers.value('Authorization'), 'Bearer active-session');
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Json;
      submitted.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.statusCode = allowed ? 200 : 422;
      request.response.write(
        jsonEncode(
          allowed
              ? {'client_id': body['client_id'], 'number': 'EXP-0001'}
              : {
                  'detail': 'Project access was revoked. Saved claims remain on this device.',
                },
        ),
      );
      await request.response.close();
    });
    final api = LedgerApi(Uri.parse('http://127.0.0.1:${server.port}'))
      ..token = 'active-session';
    final owner = '${api.base}|field.one';
    final payload = <String, dynamic>{
      'client_id': 'original-uuid',
      'project': 'Revoked job',
      'building': 'Block A',
      'receipt': 'JVBERi1vcmlnaW5hbA==',
    };
    var box = await open();
    await box.save(owner, payload);
    await expectLater(
      box.sync(owner, (data) => api.request('claims', data)),
      throwsA(
        isA<LedgerApiException>()
            .having((e) => e.statusCode, 'status', 422)
            .having((e) => e.message, 'message', contains('revoked')),
      ),
    );
    await box.db.close();
    box = await open();
    expect(await box.pending(owner), [payload]);
    expect(await box.pending('${api.base}|field.two'), isEmpty);
    allowed = true;
    await box.sync(owner, (data) => api.request('claims', data));
    expect(submitted, [payload, payload]);
    expect(await box.pending(owner), isEmpty);
    await box.db.close();
  });
}
