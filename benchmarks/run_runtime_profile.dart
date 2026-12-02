import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

const _value = VfKey<int>(qualifier: 'value');
const _lazy = VfKey<int>(qualifier: 'lazy');
const _async = VfKey<int>(qualifier: 'async');
const _capability = VfCapabilityKey<int>('bench.value');
const _trials = 30;
const _warmups = 10;

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args.length != 2 || args.first != '--profile')) {
    stderr.writeln('Usage: run_runtime_profile.dart [--profile <case>]');
    exitCode = 64;
    return;
  }
  final profiler = args.isEmpty ? null : await _openProfiler();
  final registry = VfDiagnosticRegistry(
    identity: const VfDiagnosticIdentity(
      appId: 'bench',
      environment: 'dev',
      instanceId: 'bench-instance',
      sessionId: 'bench-session',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    ),
  );
  final known = [
    VfRegistration<int>.value(_value, 7),
    VfRegistration<int>.lazy(_lazy, (_) => 7),
    VfRegistration<int>.lazyAsync(_async, (_) async => 7),
  ];
  final plain = await VfRuntime.start(registrations: known);
  final observed = await VfRuntime.start(
    registrations: known,
    diagnostics: registry,
    snapshotLimit: 8,
  );
  final child = plain.root.openChild();
  final observedChild = observed.root.openChild();
  final provider = VfModule(
    'bench.provider',
    providedCapabilities: {_capability: _value},
    registrations: [
      VfRegistration<int>.value(_value, 7, bindingId: 'bench.value'),
    ],
  );
  final capability = await VfRuntime.start(modules: [provider], target: 'web');
  final modules = [
    provider,
    for (var i = 0; i < 192; i++)
      VfModule('bench.module.$i', requiredCapabilities: {_capability}),
  ];
  child.find(_lazy);
  await child.findAsync(_async);
  Future<void> measureScopes(int count) async {
    for (var i = 0; i < count; i++) {
      await plain.root.openChild().close();
    }
  }

  Future<void> start(int count, {bool composition = false}) async {
    for (var i = 0; i < count; i++) {
      final runtime = composition
          ? await VfRuntime.start(modules: modules, target: 'web')
          : await VfRuntime.start();
      await runtime.close();
    }
  }

  final cases = <String, (int, Future<void> Function(int))>{
    'start-close': (300, start),
    'composition-start-close': (30, (n) => start(n, composition: true)),
    'scope-open-close': (1000, measureScopes),
    'lookup-sync': (
      100000,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          total += child.find(i.isEven ? _value : _lazy);
        }
        _check(total, n);
      },
    ),
    'lookup-sync-observed': (
      5000,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          total += observedChild.find(i.isEven ? _value : _lazy);
        }
        _check(total, n);
      },
    ),
    'lookup-future': (
      5000,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          total += await child.resolve(_value);
        }
        _check(total, n);
      },
    ),
    'lookup-async-warm': (
      5000,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          total += await child.findAsync(_async);
        }
        _check(total, n);
      },
    ),
    'lookup-async-cold': (
      500,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          final scope = plain.root.openChild(
            registrations: [
              VfRegistration<int>.lazyAsync(
                _async,
                (_) async => 7,
                overrideInherited: true,
              ),
            ],
          );
          total += await scope.findAsync(_async);
          await scope.close();
        }
        _check(total, n);
      },
    ),
    'capability': (
      5000,
      (n) async {
        var total = 0;
        for (var i = 0; i < n; i++) {
          total += await capability.require(_capability);
        }
        _check(total, n);
      },
    ),
  };
  final results = <String, Object?>{};
  try {
    if (profiler != null) {
      final (count, work) =
          cases[args.last] ??
          (throw ArgumentError.value(args.last, 'case', 'Unknown workload'));
      results[args.last] = await _profile(profiler, count, work);
    } else {
      // Rotate workload order within each trial so every case samples both hot
      // and cool intervals. All timing uses elapsed ticks per equivalent unit.
      final rows = {for (final name in cases.keys) name: <int>[]};
      final names = cases.keys.toList();
      for (var trial = 0; trial < _warmups + _trials; trial++) {
        for (var offset = 0; offset < names.length; offset++) {
          final name = names[(offset + trial) % names.length];
          final (count, work) = cases[name]!;
          final watch = Stopwatch()..start();
          await work(count);
          watch.stop();
          if (trial >= _warmups) rows[name]!.add(watch.elapsedTicks);
        }
      }
      for (final name in names) {
        final samples = rows[name]!;
        final count = cases[name]!.$1;
        final sorted =
            samples
                .map((ticks) => ticks * 1e6 / Stopwatch().frequency / count)
                .toList()
              ..sort();
        results[name] = {
          'operations': count,
          'ticks': samples,
          'p50Microseconds': (sorted[14] + sorted[15]) / 2,
          'p95Microseconds': sorted[28],
        };
      }
    }
  } finally {
    await plain.close();
    await observed.close();
    await capability.close();
  }
  for (final runtime in [plain, observed, capability]) {
    final closed = runtime.root.snapshot();
    if (closed.state != 'closed' || closed.activeResourceCount != 0) {
      throw StateError('A measured runtime retained a live owner.');
    }
  }
  stdout.writeln(
    jsonEncode({
      'sdk': Platform.version,
      'host': Platform.operatingSystem,
      'stopwatchFrequencyHz': Stopwatch().frequency,
      'warmups': _warmups,
      'trials': _trials,
      'cases': results,
      'closedWithoutResources': true,
    }),
  );
}

void _check(int total, int count) {
  if (total != count * 7) throw StateError('Wrong dependency result.');
}

Future<Uri> _openProfiler() async {
  final uri = (await developer.Service.getInfo()).serverUri;
  if (uri == null || uri.host != '127.0.0.1') {
    throw StateError('Start Dart with --enable-vm-service=0 on loopback.');
  }
  return uri;
}

Future<Map<String, Object?>> _profile(
  Uri uri,
  int count,
  Future<void> Function(int) work,
) async {
  final client = HttpClient();
  try {
    Future<Map<String, dynamic>> rpc(
      String method, [
      Map<String, String> params = const {},
    ]) async {
      final request = await client.getUrl(
        uri.resolve(method).replace(queryParameters: params),
      );
      final response = await request.close();
      final rpc = jsonDecode(
        await response.transform(utf8.decoder).join(),
      ) as Map<String, dynamic>;
      final result = rpc['result'];
      if (result is! Map<String, dynamic>) {
        throw StateError('VM Service did not return a result for $method.');
      }
      return result;
    }

    final isolateId = developer.Service.getIsolateId(Isolate.current)!;
    for (var i = 0; i < _warmups; i++) {
      await work(count);
    }
    await rpc('getAllocationProfile', {
      'isolateId': isolateId,
      'reset': 'true',
    });
    final start = developer.Timeline.now;
    final watch = Stopwatch()..start();
    var operations = 0;
    while (watch.elapsedMilliseconds < 1200) {
      await work(count);
      operations += count;
    }
    final end = developer.Timeline.now;
    final profile = await rpc('getCpuSamples', {
      'isolateId': isolateId,
      'timeOriginMicros': '$start',
      'timeExtentMicros': '${end - start}',
    });
    final allocation = await rpc('getAllocationProfile', {
      'isolateId': isolateId,
      'gc': 'true',
    });
    return {'operations': operations, 'cpu': profile, 'allocation': allocation};
  } finally {
    client.close(force: true);
  }
}
