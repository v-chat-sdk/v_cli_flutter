import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'main.dart' show FenceCommand, FenceOperation, FenceResult, requireProbe;

const _databaseName = 'vf1-2.03-fence';
const _storeName = 'records';
const _lockName = 'vf1-2.03-writer';
const _nonceKey = 'vf1-2.03-profile-nonce';

@JS('vfProbe')
external set _bridge(JSFunction callback);

class FenceProbe {
  FenceProbe(this._operation);

  final FenceOperation _operation;
  late final web.IDBDatabase _database;
  Completer<void>? _lease;
  Future<JSAny?>? _lockRequest;
  Future<FenceResult>? _heldRefresh;
  String? _unlocked;
  int? _unlockedGeneration;
  bool _onlineAuthority = false;

  Future<void> start(
    Future<FenceResult> Function(FenceCommand) oracle,
    void Function(String) show,
  ) async {
    final opening = web.window.indexedDB.open(_databaseName, 1);
    opening.onupgradeneeded = ((web.Event _) {
      (opening.result as web.IDBDatabase).createObjectStore(
        _storeName,
        web.IDBObjectStoreParameters(keyPath: 'key'.toJS),
      );
    }).toJS;
    _database = await _request(opening) as web.IDBDatabase;
    final storage = web.window.localStorage;
    if (storage.getItem(_nonceKey) == null) {
      storage.setItem(_nonceKey, web.window.crypto.randomUUID());
    }

    var acquisition = await command('takeover');
    show(_statusLabel(acquisition, 'locked'));
    Future<JSString> invoke(JSString action, JSString data) async {
      try {
        final input = jsonDecode(data.toDart) as Map<String, Object?>;
        final result = await _dispatch(
          action.toDart,
          input,
          oracle,
          acquisition,
          (value) => acquisition = value,
        );
        if (const [
          'unlock',
          'takeover',
          'retireOffline',
        ].contains(action.toDart)) {
          show(
            _statusLabel(
              acquisition,
              _unlocked == null ? 'locked' : 'unlocked',
            ),
          );
        }
        return jsonEncode(result).toJS;
      } catch (error) {
        return jsonEncode({'result': 'probe_error', 'error': '$error'}).toJS;
      }
    }

    _bridge = ((JSString action, JSString data) => invoke(
      action,
      data,
    ).toJS).toJS;
    final serviceWorkers = web.window.navigator.serviceWorker;
    if (serviceWorkers.controller == null) {
      await serviceWorkers
          .register('/probe_service_worker.js?build=fixture-v1'.toJS)
          .toDart;
    }
  }

  String _statusLabel(FenceResult acquisition, String localState) =>
      'VF release shell · ${acquisition['result']} · private $localState';

  Future<FenceResult> command(
    String operation, {
    int? generation,
    int? epoch,
    String? value,
  }) async {
    switch (operation) {
      case 'takeover':
        if (!web.window.navigator.hasProperty('locks'.toJS).toDart) {
          return {'result': 'web_locks_unavailable'};
        }
        if (_lease != null) throw StateError('Writer already acquired');
        final acquired = Completer<bool>();
        final lease = Completer<void>();
        _lockRequest = web.window.navigator.locks
            .request(
              _lockName,
              web.LockOptions(mode: 'exclusive', ifAvailable: true),
              ((web.Lock? lock) {
                acquired.complete(lock != null);
                return lock == null
                    ? null
                    : lease.future.then<JSAny?>((_) => null).toJS;
              }).toJS,
            )
            .toDart;
        if (!await acquired.future) {
          await _lockRequest;
          return {'result': 'session_owner_conflict'};
        }
        _lease = lease;
        return _transact(operation);
      case 'contend':
        final result =
            await web.window.navigator.locks
                    .request(
                      _lockName,
                      web.LockOptions(mode: 'exclusive', ifAvailable: true),
                      ((web.Lock? lock) => (lock == null).toJS).toJS,
                    )
                    .toDart
                as JSBoolean;
        return {
          'result': result.toDart
              ? 'session_owner_conflict'
              : 'unexpected_acquisition',
        };
      case 'release':
        _unlocked = null;
        _unlockedGeneration = null;
        _onlineAuthority = false;
        _lease?.complete();
        await _lockRequest;
        _lease = null;
        return {'result': 'applied'};
      default:
        if (_lease == null) return {'result': 'session_owner_conflict'};
        return _transact(
          operation,
          generation: generation,
          epoch: epoch,
          value: value,
        );
    }
  }

  Future<FenceResult> _transact(
    String operation, {
    int? generation,
    int? epoch,
    String? value,
    void Function()? onCrashBarrier,
  }) {
    final completed = Completer<FenceResult>();
    final transaction = _database.transaction(
      _storeName.toJS,
      'readwrite',
      web.IDBTransactionOptions(durability: 'strict'),
    );
    final store = transaction.objectStore(_storeName);
    FenceResult? result;
    Object? failure;
    transaction.oncomplete = ((web.Event _) => completed.complete(
      result!,
    )).toJS;
    transaction.onabort = ((web.Event _) {
      completed.completeError(
        failure ?? StateError('IndexedDB transaction aborted'),
      );
    }).toJS;
    void apply(Map<String, String> before) {
      try {
        final after = Map.of(before);
        result = _operation(after, operation, generation, epoch, value);
        // Browser credentials are HTTP-only cookies. The shared oracle's
        // synthetic native credential row has no Web backing record.
        if (operation == 'seed') {
          after.remove('generation:1:credential:opaque-1');
        }
        for (final key in before.keys.where((key) => !after.containsKey(key))) {
          store.delete(key.toJS);
        }
        for (final entry in after.entries.where(
          (entry) => before[entry.key] != entry.value,
        )) {
          store.put({'key': entry.key, 'value': entry.value}.jsify());
        }
        if (onCrashBarrier != null) {
          // A queued request keeps the transaction active. Abort at the
          // deadline if the driver does not close the tab.
          final deadline = DateTime.now().add(const Duration(seconds: 15));
          void keepPending(web.Event _) {
            if (DateTime.now().isAfter(deadline)) {
              transaction.abort();
              return;
            }
            store.count().onsuccess = keepPending.toJS;
          }

          store.count().onsuccess = ((web.Event event) {
            onCrashBarrier();
            keepPending(event);
          }).toJS;
        }
      } catch (error) {
        failure = error;
        transaction.abort();
      }
    }

    if (operation == 'keys' || operation == 'purge') {
      _readCleanupMetadata(store, apply);
    } else {
      final read = store.getAll();
      read.onsuccess = ((web.Event _) {
        apply({
          for (final row in (read.result as JSArray<JSObject>).toDart)
            row.getProperty<JSString>('key'.toJS).toDart: row
                .getProperty<JSString>('value'.toJS)
                .toDart,
        });
      }).toJS;
    }
    return completed.future;
  }

  Future<FenceResult> _dispatch(
    String action,
    Map<String, Object?> input,
    Future<FenceResult> Function(FenceCommand) oracle,
    FenceResult acquisition,
    void Function(FenceResult) reportAcquisition,
  ) async {
    switch (action) {
      case 'status':
        return {
          'owner': acquisition['result'],
          'nonce': web.window.localStorage.getItem(_nonceKey),
          'workerControls':
              web.window.navigator.serviceWorker.controller != null,
          'private': _unlocked == null ? 'locked' : 'unlocked',
          'onlineAuthority': _onlineAuthority,
        };
      case 'takeover':
        final result = await command('takeover');
        reportAcquisition(result);
        return result;
      case 'oracle':
        return oracle(command);
      case 'prime':
        return _fetchIdentity('/auth/1/prime');
      case 'holdRefresh':
        final captured = await command('snapshot');
        _heldRefresh = _completeHeldRefresh(captured['epoch'] as int);
        return {'result': 'waiting'};
      case 'finishRefresh':
        return await _heldRefresh!;
    }

    final snapshot = await command('snapshot');
    if (snapshot['result'] != 'applied') return snapshot;
    final generation = snapshot['generation'] as int;
    final epoch = snapshot['epoch'] as int;
    switch (action) {
      case 'snapshot':
        return snapshot;
      case 'seal':
        final sealed = await _seal(input['password'] as String, generation);
        return command(
          'seal',
          generation: generation,
          epoch: epoch,
          value: sealed,
        );
      case 'unlock':
        _unlocked = null;
        _unlockedGeneration = null;
        final stored = await command(
          'sealed',
          generation: generation,
          epoch: epoch,
        );
        final envelope = stored['sealed'] as String?;
        if (envelope != null) {
          final cleartext = await _unlock(
            envelope,
            input['password'] as String,
            generation,
          );
          final confirmed = await command('snapshot');
          if (confirmed['epoch'] == epoch &&
              confirmed['generation'] == generation) {
            _unlocked = cleartext;
            _unlockedGeneration = cleartext == null ? null : generation;
          }
        }
        return {
          'result': _unlocked == null
              ? 'local_proof_rejected'
              : 'local_proof_accepted',
        };
      case 'private':
        return {
          'visible': _unlocked != null && _unlockedGeneration == generation,
          'generation': _unlockedGeneration == generation
              ? _unlockedGeneration
              : null,
        };
      case 'startTabCrash':
        final submitted = Completer<void>();
        unawaited(
          _transact(
            'write',
            generation: generation,
            epoch: epoch,
            value: 'uncommitted-tab-value',
            onCrashBarrier: submitted.complete,
          ).then<void>(
            (_) {
              if (!submitted.isCompleted) {
                submitted.completeError(StateError('write did not hold'));
              }
            },
            onError: (Object error, StackTrace stack) {
              if (!submitted.isCompleted) submitted.completeError(error, stack);
            },
          ),
        );
        await submitted.future;
        return {'result': 'write_submitted', 'epoch': epoch};
      case 'retireOffline':
        _onlineAuthority = false;
        _unlocked = null;
        _unlockedGeneration = null;
        final retirement = await command(
          'retire',
          generation: generation,
          epoch: epoch,
        );
        requireProbe(
          retirement['reconnectFence'] == true,
          'offline retirement committed',
        );
        final purge = await command(
          'purge',
          generation: generation,
          epoch: epoch,
        );
        requireProbe(
          purge['retiredRows'] == 0,
          'offline retirement purged old generation',
        );
        await command('activate', generation: generation + 1, epoch: epoch);
        final replacement = await command('snapshot');
        return {
          'result': 'applied',
          'retiredGeneration': generation,
          'generation': replacement['generation'],
          'reconnectFence': replacement['reconnectFence'],
        };
      case 'revalidateStale':
      case 'revalidateActive':
        _onlineAuthority = false;
        final channel = action == 'revalidateStale'
            ? generation - 1
            : generation;
        final endpoint = action == 'revalidateStale' ? 'revalidate' : 'confirm';
        final identity = await _fetchIdentity('/auth/$channel/$endpoint');
        final verified = await command(
          'revalidate',
          generation: generation,
          epoch: epoch,
          value: identity['status'] == 200 ? '${identity['generation']}' : null,
        );
        _onlineAuthority = verified['result'] == 'applied';
        return {
          ...verified,
          'serverGeneration': identity['generation'],
          'serverHadCredential': identity['hadCredential'],
        };
      case 'protected':
      case 'replay':
        if (!_onlineAuthority || snapshot['reconnectFence'] == true) {
          return {'result': 'reauthorization_required'};
        }
        return _fetchIdentity('/auth/$generation/$action');
      default:
        throw ArgumentError.value(action);
    }
  }

  Future<FenceResult> _completeHeldRefresh(int epoch) async {
    final late = await _fetchIdentity('/auth/1/held-refresh');
    final result = await command(
      'credential',
      generation: 1,
      epoch: epoch,
      value: 'late-receipt',
    );
    final oldChannel = await _fetchIdentity('/auth/1/observe');
    return {
      ...result,
      'lateHttpStatus': late['status'],
      'oldChannelUpdated': oldChannel['credential'] == 'retired-late',
    };
  }
}

void _readCleanupMetadata(
  web.IDBObjectStore store,
  void Function(Map<String, String>) read,
) {
  final request = store.getAllKeys();
  request.onsuccess = ((web.Event _) {
    final keys = (request.result as JSArray<JSString>).toDart.map(
      (key) => key.toDart,
    );
    final rows = {for (final key in keys) key: ''};
    final metadata = rows.keys
        .where(
          (key) =>
              key.startsWith('control:') ||
              (key.startsWith('generation:') && key.endsWith(':manifest')),
        )
        .toList();
    var remaining = metadata.length;
    if (remaining == 0) {
      read(rows);
      return;
    }
    for (final key in metadata) {
      final valueRequest = store.get(key.toJS);
      valueRequest.onsuccess = ((web.Event _) {
        final value = valueRequest.result as JSObject;
        rows[key] = value.getProperty<JSString>('value'.toJS).toDart;
        if (--remaining == 0) read(rows);
      }).toJS;
    }
  }).toJS;
}

Future<JSAny?> _request(web.IDBRequest request) {
  final done = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => done.complete(request.result)).toJS;
  request.onerror = ((web.Event _) => done.completeError(
    StateError('IndexedDB request failed'),
  )).toJS;
  return done.future;
}

Future<FenceResult> _fetchIdentity(String path) async {
  try {
    final response = await web.window
        .fetch(
          path.toJS,
          web.RequestInit(cache: 'no-store', credentials: 'same-origin'),
        )
        .toDart;
    final body =
        jsonDecode((await response.text().toDart).toDart) as FenceResult;
    return {...body, 'status': response.status};
  } catch (_) {
    return {'result': 'origin_unavailable'};
  }
}

final _crypto = web.window.crypto;

Uint8List _randomBytes(int length) {
  final bytes = Uint8List(length).toJS;
  return (_crypto.getRandomValues(bytes) as JSUint8Array).toDart;
}

JSUint8Array _bytes(String value) =>
    Uint8List.fromList(utf8.encode(value)).toJS;

Future<web.CryptoKey> _key(String password, Uint8List salt) async {
  final imported = await _crypto.subtle
      .importKey(
        'raw',
        _bytes(password),
        'PBKDF2'.toJS,
        false,
        ['deriveKey'.toJS].toJS,
      )
      .toDart;
  return await _crypto.subtle
          .deriveKey(
            {
              'name': 'PBKDF2',
              'salt': salt.toJS,
              'iterations': 210000,
              'hash': 'SHA-256',
            }.jsify()!,
            imported,
            {'name': 'AES-GCM', 'length': 256}.jsify()!,
            false,
            ['encrypt'.toJS, 'decrypt'.toJS].toJS,
          )
          .toDart
      as web.CryptoKey;
}

JSAny _algorithm(Uint8List iv, int generation) => {
  'name': 'AES-GCM',
  'iv': iv.toJS,
  'additionalData': _bytes('vf1-2.03-generation:$generation'),
}.jsify()!;

Future<String> _seal(String password, int generation) async {
  requireProbe(password.isNotEmpty, 'user secret supplied');
  final salt = _randomBytes(16);
  final iv = _randomBytes(12);
  final key = await _key(password, salt);
  final data =
      await _crypto.subtle
              .encrypt(
                _algorithm(iv, generation),
                key,
                _bytes('fixture-private-generation-$generation'),
              )
              .toDart
          as JSArrayBuffer;
  return jsonEncode({
    'salt': base64Encode(salt),
    'iv': base64Encode(iv),
    'ciphertext': base64Encode(data.toDart.asUint8List()),
  });
}

Future<String?> _unlock(
  String envelope,
  String password,
  int generation,
) async {
  try {
    final data = jsonDecode(envelope) as Map<String, Object?>;
    final salt = base64Decode(data['salt'] as String);
    final iv = base64Decode(data['iv'] as String);
    final ciphertext = base64Decode(data['ciphertext'] as String);
    final key = await _key(password, salt);
    final cleartext =
        await _crypto.subtle
                .decrypt(_algorithm(iv, generation), key, ciphertext.toJS)
                .toDart
            as JSArrayBuffer;
    return utf8.decode(cleartext.toDart.asUint8List());
  } catch (_) {
    return null;
  }
}
