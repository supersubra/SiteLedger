import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

typedef Json = Map<String, dynamic>;

class LedgerApiException implements Exception {
  const LedgerApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class LedgerApi {
  LedgerApi(this.base);
  final Uri base;
  String token = '';
  Future<dynamic> request(String path, [Json? body]) async {
    final text = await _send(path, body);
    return jsonDecode(text);
  }

  /// Returns a raw text response, such as a CSV export. Errors are decoded
  /// from the JSON `detail` field when the server provides one.
  Future<String> requestText(String path) => _send(path, null);

  Future<String> _send(String path, Json? body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.openUrl(
        body == null ? 'GET' : 'POST',
        base.resolve('/v1/$path'),
      );
      if (token.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer $token');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        dynamic data;
        try {
          data = jsonDecode(text);
        } on FormatException {
          data = null;
        }
        throw LedgerApiException(
          response.statusCode,
          data is Map && data['detail'] is String
              ? data['detail']
              : 'Invalid field or attachment',
        );
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }
}

class Outbox {
  Outbox(this.db);
  final Database db;
  static Future<Outbox> open() async {
    final dir = await getApplicationSupportDirectory();
    final factory = Platform.isWindows ? databaseFactoryFfi : databaseFactory;
    if (Platform.isWindows) sqfliteFfiInit();
    final db = await factory.openDatabase(
      '${dir.path}/claims.sqlite',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE queue (id TEXT PRIMARY KEY, owner TEXT NOT NULL, payload TEXT NOT NULL)',
          );
        },
      ),
    );
    return Outbox(db);
  }

  Future<void> save(String owner, Json data) async {
    await db.insert('queue', {
      'id': data['client_id'],
      'owner': owner,
      'payload': jsonEncode(data),
    });
  }

  Future<List<Json>> pending(String owner) async {
    final rows = await db.query(
      'queue',
      where: 'owner = ?',
      whereArgs: [owner],
      orderBy: 'rowid',
    );
    return [
      for (final row in rows) jsonDecode(row['payload'] as String) as Json,
    ];
  }

  Future<void> sync(String owner, Future<dynamic> Function(Json) submit) async {
    Object? firstError;
    StackTrace? firstStack;
    for (final data in await pending(owner)) {
      try {
        final ack = await submit(data);
        if (ack['client_id'] != data['client_id'] || ack['number'] == null) {
          throw Exception('Missing claim acknowledgment');
        }
        await db.delete(
          'queue',
          where: 'owner = ? AND id = ?',
          whereArgs: [owner, data['client_id']],
        );
      } catch (error, stack) {
        // An invalid/stale claim must not block unrelated valid claims. Transport
        // or authentication failures apply to the whole batch; retry them later.
        if (error is! LedgerApiException ||
            ![403, 404, 409, 422].contains(error.statusCode)) {
          rethrow;
        }
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }
}

// Queue metadata remains local; server payloads retain their original shape.
Future<dynamic> submitQueuedClaim(LedgerApi api, Json queued) {
  final payload = Map<String, dynamic>.from(queued);
  final claim = payload.remove('_resubmit_claim');
  final version = payload.remove('_resubmit_version');
  if (claim != null) {
    return api.request('claims/$claim/resubmit', {
      'version': version,
      'claim': payload,
    });
  }
  return api.request('claims', payload);
}

Stream<bool> deviceConnectivityChanges() =>
    Connectivity().onConnectivityChanged.map(
      (results) => results.any((result) => result != ConnectivityResult.none),
    );

/// Serializes reconnect/resume requests and remembers events during UI work.
/// Transport failures leave the durable outbox untouched for the next trigger.
class ReconnectSync {
  ReconnectSync({
    required Stream<bool> connectivity,
    required this.canSync,
    required this.sync,
    this.onError,
  }) {
    _subscription = connectivity.listen((online) {
      if (online) request();
    }, onError: (Object error) => onError?.call(error));
  }

  final bool Function() canSync;
  final Future<void> Function() sync;
  final void Function(Object error)? onError;
  late final StreamSubscription<bool> _subscription;
  bool _requested = false, _running = false, _disposed = false;

  void request() {
    if (_disposed) return;
    _requested = true;
    retryPending();
  }

  void retryPending() {
    if (_disposed || _running || !_requested || !canSync()) return;
    _requested = false;
    _running = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      await sync();
    } catch (error) {
      if (!_disposed) onError?.call(error);
    } finally {
      _running = false;
      if (!_disposed) retryPending();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _requested = false;
    await _subscription.cancel();
  }
}
