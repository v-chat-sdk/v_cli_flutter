import 'dart:async';

import 'package:vf_cli/inspection_launch.dart';
import 'package:vm_service/vm_service.dart';

import 'probe_discovery.dart';
import 'probe_failure.dart';
import 'probe_sample.dart';

const _rpcTimeout = Duration(seconds: 8);
const _isolatePoll = Duration(milliseconds: 250);

Future<ProbeSample> captureProbeEvent(
  VmService service, {
  required FlutterLaunchPlan plan,
  required Uri endpoint,
  required ProbeDiscovery discovery,
  required Duration attachmentTimeout,
  required Duration eventTimeout,
  required void Function(String) writeOut,
  bool emitFromRead = false,
}) async {
  final isolate = await _findProbeIsolate(
    service,
    plan.target,
    discovery,
    attachmentTimeout,
  );
  Future<Response> read([Map<String, String>? selection]) => discovery
      .guard(
        service.callServiceExtension(
          probeSnapshotMethod,
          isolateId: isolate,
          args: selection,
        ),
      )
      .timeout(_rpcTimeout);
  ProbeSample parse(Map<String, Object?>? json) => ProbeSample.parse(
    json,
    environment: plan.environment,
    privateToken: endpoint.pathSegments.first,
  );

  final initial = parse((await read()).json);
  if (initial.sequence != 0) {
    throw const ProbeFailure(
      'Start with a fresh fixture before emitting a marker.',
    );
  }
  await _expectDenial(
    read({
      ...initial.selection,
      'expectedInstance': _differentLabel(
        initial.instanceId,
        'vf-wrong-instance',
      ),
    }),
    'The fixture accepted a wrong instance.',
  );
  await _expectDenial(
    read({
      ...initial.selection,
      'expectedSession': _differentLabel(initial.sessionId, 'vf-stale-session'),
    }),
    'The fixture accepted a stale session.',
  );
  writeOut('Wrong-instance and stale-session reads were rejected.');

  // Install the local subscription before activating the remote stream.
  final events = StreamIterator(
    service.onExtensionEvent.where(
      (event) =>
          event.kind == EventKind.kExtension &&
          event.extensionKind == probeEventKind &&
          event.isolate?.id == isolate &&
          initial.matchesIdentity(event.extensionData?.data),
    ),
  );
  final nextEvent = events.moveNext();
  nextEvent.ignore();
  try {
    await discovery
        .guard(service.streamListen(EventStreams.kExtension))
        .timeout(_rpcTimeout);
    writeOut('Snapshot ready. Marker: ${initial.marker}');
    writeOut(
      emitFromRead
          ? 'The authorized iOS fixture read will emit its test event.'
          : 'Ready for Emit marker. Click the fixture button once.',
    );

    // Keep a guarded snapshot in flight while waiting for the live event.
    final results = await Future.wait<Object>([
      read({...initial.selection, if (emitFromRead) 'emitFixtureEvent': 'true'})
          .then((response) => parse(response.json)),
      discovery
          .guard(nextEvent)
          .timeout(
            eventTimeout,
            onTimeout: () => throw const ProbeFailure(
              'BLOCKED: No matching live event arrived. Click Emit marker after the readiness message.',
            ),
          ),
    ], eagerError: true);
    if (!(results.last as bool)) {
      throw const ProbeFailure('The probe event stream closed before capture.');
    }
    final guarded = results.first as ProbeSample;
    final event = parse(events.current.extensionData?.data);
    if (!initial.matches(guarded) ||
        !initial.matches(event) ||
        event.sequence != initial.sequence + 1 ||
        guarded.sequence > event.sequence) {
      throw const ProbeFailure(
        'The snapshot and first event did not match the original fixture identity, marker and sequence.',
      );
    }
    return event;
  } finally {
    await events.cancel();
  }
}

Future<String> _findProbeIsolate(
  VmService service,
  FlutterLaunchTarget target,
  ProbeDiscovery discovery,
  Duration timeout,
) async {
  final elapsed = Stopwatch()..start();
  while (elapsed.elapsed < timeout) {
    final vm = await discovery.guard(service.getVM()).timeout(_rpcTimeout);
    final web = vm.targetCPU == 'Web' && vm.hostCPU == 'DWDS';
    final platformMatches = target == FlutterLaunchTarget.web
        ? web
        : !web && vm.operatingSystem == target.name;
    if (!platformMatches) {
      throw const ProbeFailure(
        'The debugger reported a different target platform.',
      );
    }

    final isolates = vm.isolates ?? const [];
    if (isolates.length > 32) {
      throw const ProbeFailure(
        'The probe isolate discovery limit was exceeded.',
      );
    }
    final candidates = <String>[];
    for (final isolate in isolates) {
      if (elapsed.elapsed >= timeout) {
        throw const ProbeFailure(
          'BLOCKED: The probe isolate search timed out.',
        );
      }
      final id = isolate.id;
      if (id == null) continue;
      try {
        final details = await discovery
            .guard(service.getIsolate(id))
            .timeout(_rpcTimeout);
        if (details.id == id &&
            (details.extensionRPCs?.contains(probeSnapshotMethod) ?? false)) {
          candidates.add(id);
        }
      } on SentinelException {
        // Isolates can exit between getVM and getIsolate.
        continue;
      }
    }
    if (candidates.length > 1) {
      throw const ProbeFailure(
        'More than one isolate registered the fixture extension.',
      );
    }
    if (candidates.isNotEmpty) return candidates.single;
    await discovery.guard(Future<void>.delayed(_isolatePoll));
  }
  throw const ProbeFailure(
    'BLOCKED: The selected VM did not register the fixture inspection extension.',
  );
}

Future<void> _expectDenial(
  Future<Response> pending,
  String acceptedMessage,
) async {
  try {
    final response = await pending;
    final data = response.json;
    // Pinned WebSocket DWDS can return the DDC error object as a result.
    // The native and Chrome proxies surface the rejection as RPCError.
    final denied =
        data?['error'] == 'IDENTITY_MISMATCH' ||
        (data?['code'] == RPCErrorKind.kInvalidParams.code &&
            data?['message'] == 'Invalid params');
    if (denied &&
        !data!.containsKey('instanceId') &&
        !data.containsKey('sessionId') &&
        !data.containsKey('marker')) {
      return;
    }
  } on RPCError catch (error) {
    if (error.code == RPCErrorKind.kInvalidParams.code) return;
    rethrow;
  }
  throw ProbeFailure(acceptedMessage);
}

String _differentLabel(String actual, String label) =>
    actual == label ? '$label-other' : label;
