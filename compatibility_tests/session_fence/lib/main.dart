import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'native_fence_probe.dart'
    if (dart.library.js_interop) 'web_fence_probe.dart';

void main() {
  const starting = 'VF session fence starting';
  final status = ValueNotifier(starting);
  runApp(FenceProbeApp(status: status));
  final probe = FenceProbe(applyFenceOperation);
  unawaited(
    probe.start(runFenceOracle, (message) => status.value = message).catchError(
      (Object error, StackTrace stack) {
        status.value = 'VF session fence blocked';
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      },
    ),
  );
}

class FenceProbeApp extends StatelessWidget {
  const FenceProbeApp({required this.status, super.key});

  final ValueListenable<String> status;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xfffcfcfc),
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: status,
          builder: (context, value, child) => Text(
            value,
            style: const TextStyle(color: Color(0xff141414), fontSize: 20),
          ),
        ),
      ),
    ),
  );
}

typedef FenceResult = Map<String, Object?>;
typedef FenceOperation = FenceResult Function(
  Map<String, String> rows,
  String operation,
  int? generation,
  int? epoch,
  String? value,
);
typedef FenceCommand = Future<FenceResult> Function(
  String operation, {
  int? generation,
  int? epoch,
  String? value,
});

enum FenceDisposition {
  applied('applied'),
  staleEpoch('stale_epoch'),
  staleGeneration('stale_generation'),
  sessionOwnerConflict('session_owner_conflict'),
  cleanupPending('cleanup_pending'),
  reauthorizationRequired('reauthorization_required'),
  corrupt('corrupt');

  const FenceDisposition(this.code);

  final String code;
}

const oracleEvidence = <String, Object?>{
  'atomicWrite': true,
  'contender': 'session_owner_conflict',
  'staleEpoch': 'stale_epoch',
  'cleanupKeys': ['opaque-1'],
  'retiredRows': 0,
  'lateCredential': 'stale_generation',
  'publicPreserved': true,
};

Future<FenceResult> runFenceOracle(FenceCommand command) async {
  final first = (await command('snapshot'))['epoch'] as int;
  await command('seed');
  final write = await command(
    'write',
    generation: 1,
    epoch: first,
    value: 'accepted',
  );
  requireProbe(write['result'] == 'applied', 'initial put');
  final accepted = await command('snapshot');
  requireProbe(
    accepted['journal'] == 'accepted' && accepted['projection'] == 'accepted',
    'atomic journal and projection',
  );
  final contender = (await command('contend'))['result'];
  requireProbe(contender == 'session_owner_conflict', 'live owner conflict');
  await command('release');
  final second = (await command('takeover'))['epoch'] as int;
  requireProbe(second == first + 1, 'fresh writer epoch');
  final stale = await command(
    'write',
    generation: 1,
    epoch: first,
    value: 'late',
  );
  requireProbe(stale['result'] == 'stale_epoch', 'retired writer epoch');
  final retirement = await command('retire', generation: 1, epoch: second);
  requireProbe(retirement['reconnectFence'] == true, 'durable reconnect fence');
  final blocked = await command('activate', generation: 2, epoch: second);
  requireProbe(
    blocked['result'] == 'cleanup_pending',
    'cleanup before activation',
  );
  final keys = (await command('keys', generation: 1, epoch: second))['keys'];
  requireProbe(
    keys is List && keys.length == 1 && keys.single == 'opaque-1',
    'metadata-only keys',
  );
  final purge = await command('purge', generation: 1, epoch: second);
  requireProbe(purge['retiredRows'] == 0, 'physical old-key absence');
  await command('activate', generation: 2, epoch: second);
  await command(
    'credential',
    generation: 2,
    epoch: second,
    value: 'active-receipt',
  );
  final late = await command(
    'credential',
    generation: 1,
    epoch: second,
    value: 'late-receipt',
  );
  requireProbe(
    late['result'] == 'stale_generation',
    'retired credential write',
  );
  final snapshot = await command('snapshot');
  requireProbe(
    snapshot['credentialUnchanged'] == true,
    'replacement credential unchanged',
  );
  requireProbe(snapshot['public'] == 'preserved', 'public rows preserved');
  return {
    'atomicWrite': true,
    'contender': contender,
    'staleEpoch': stale['result'],
    'cleanupKeys': keys,
    'retiredRows': purge['retiredRows'],
    'lateCredential': late['result'],
    'publicPreserved': true,
  };
}

void requireProbe(bool condition, String description) {
  if (!condition) throw StateError('Fence probe failed: $description');
}

// The candidate adapters call this oracle inside their actual write
// transactions. Keys under a generation represent distinct backing-store rows.
FenceResult applyFenceOperation(
  Map<String, String> rows,
  String operation,
  int? generation,
  int? epoch,
  String? value,
) {
  final storedEpoch = _metadataInt(rows, 'control:epoch', 0);
  final active = _metadataInt(rows, 'control:active', 0);
  final retired = _metadataInt(rows, 'control:retired', 0);
  if (storedEpoch == null || active == null || retired == null) {
    return _disposition(FenceDisposition.corrupt);
  }
  String record(int generation, String name) => 'generation:$generation:$name';
  bool matches(String key, int owner) => key.startsWith('generation:$owner:');
  switch (operation) {
    case 'takeover':
      rows['control:epoch'] = '${storedEpoch + 1}';
      return {
        ..._disposition(FenceDisposition.applied),
        'epoch': storedEpoch + 1,
      };
    case 'snapshot':
      final visible = active == 0 ? retired : active;
      return {
        ..._disposition(FenceDisposition.applied),
        'epoch': storedEpoch,
        'generation': active,
        'retired': retired,
        'reconnectFence': rows['control:reconnect'] == 'closed',
        'journal': rows[record(visible, 'journal')],
        'projection': rows[record(visible, 'projection')],
        'credentialUnchanged':
            rows[record(visible, 'receipt')] == 'active-receipt',
        'retiredRows': retired == 0
            ? 0
            : rows.keys.where((key) => matches(key, retired)).length,
        'public': rows['public:sentinel'],
      };
    case 'seed':
      if (storedEpoch == 0 ||
          active != 0 ||
          retired != 0 ||
          rows.containsKey('control:lastGeneration')) {
        return _disposition(FenceDisposition.staleGeneration);
      }
      rows.addAll({
        'control:active': '1',
        'control:lastGeneration': '1',
        'public:sentinel': 'preserved',
        record(1, 'journal'): 'initial',
        record(1, 'projection'): 'initial',
        record(1, 'manifest'): 'opaque-1',
        record(1, 'credential:opaque-1'): 'synthetic-native-value',
      });
      return _disposition(FenceDisposition.applied);
  }
  if (epoch == null || epoch != storedEpoch) {
    return _disposition(FenceDisposition.staleEpoch);
  }
  if (operation == 'activate') {
    if (retired != 0) return _disposition(FenceDisposition.cleanupPending);
    final last = _metadataInt(rows, 'control:lastGeneration', 0);
    if (last == null) return _disposition(FenceDisposition.corrupt);
    if (active != 0 || generation != last + 1) {
      return _disposition(FenceDisposition.staleGeneration);
    }
    rows['control:lastGeneration'] = '$generation';
    rows['control:active'] = '$generation';
    rows[record(generation!, 'manifest')] = 'opaque-$generation';
    return _disposition(FenceDisposition.applied);
  }
  if (operation == 'keys' || operation == 'purge') {
    if (retired == 0 || retired != generation) {
      return _disposition(FenceDisposition.staleGeneration);
    }
    final key = rows[record(retired, 'manifest')];
    if (key == null) return _disposition(FenceDisposition.cleanupPending);
    if (operation == 'keys') {
      return {
        'keys': [key],
      };
    }
    rows.remove(record(retired, 'credential:$key'));
    rows.removeWhere((key, _) => matches(key, retired));
    rows.remove('control:retired');
    return {
      'retiredRows': rows.keys.where((key) => matches(key, retired)).length,
    };
  }
  if (active == 0 || active != generation) {
    return _disposition(FenceDisposition.staleGeneration);
  }
  switch (operation) {
    case 'write':
      rows[record(active, 'journal')] = value!;
      rows[record(active, 'projection')] = value;
    case 'credential':
      rows[record(active, 'receipt')] = value!;
    case 'retire':
      rows.remove('control:active');
      rows['control:retired'] = '$active';
      rows['control:reconnect'] = 'closed';
      return {
        ..._disposition(FenceDisposition.applied),
        'reconnectFence': true,
      };
    case 'seal':
      rows[record(active, 'sealed')] = value!;
    case 'sealed':
      return {'sealed': rows[record(active, 'sealed')]};
    case 'revalidate':
      if (value != '$active') {
        return _disposition(FenceDisposition.reauthorizationRequired);
      }
      rows.remove('control:reconnect');
    default:
      throw ArgumentError.value(operation, 'operation');
  }
  return _disposition(FenceDisposition.applied);
}

int? _metadataInt(Map<String, String> rows, String key, int fallback) {
  final raw = rows[key];
  if (raw == null) return fallback;
  final value = int.tryParse(raw);
  return value != null && value > 0 ? value : null;
}

FenceResult _disposition(FenceDisposition result) => {'result': result.code};
