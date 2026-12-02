import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vm_service/vm_service_io.dart';

import 'package:vf_devtools_app/src/inspection_error.dart';
import 'package:vf_devtools_app/src/vm_service_inspection_gateway.dart';

/// Evidence-only reader for a private, task-owned loopback descriptor.
Future<void> main(List<String> args) async {
  if (args.length != 2) {
    exitCode = 64;
    return;
  }
  var check = 'descriptor';
  try {
    final record = File(args[0]);
    final stat = record.statSync();
    if (FileSystemEntity.typeSync(record.path, followLinks: false) !=
            FileSystemEntityType.file ||
        (stat.mode & 0x1ff) != 0x180 ||
        (record.parent.statSync().mode & 0x1ff) != 0x1c0 ||
        stat.size > 16384) {
      throw const FormatException('Private descriptor checks failed.');
    }
    final input = jsonDecode(record.readAsStringSync()) as Map<String, Object?>;
    final identity = VfDiagnosticIdentity.fromJson(
      input['identity'] as Map<String, Object?>,
    );
    final uri = Uri.parse(input['endpoint'] as String);
    if (input['version'] != 2 ||
        identity.sessionId != args[1] ||
        !identity.isRoleAware ||
        uri.scheme != 'ws' ||
        !const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host) ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        uri.hasQuery ||
        uri.pathSegments.length != 2 ||
        uri.pathSegments.first.length < 6 ||
        uri.pathSegments.last != 'ws') {
      throw const FormatException('Expected an exact local debug session.');
    }
    check = 'connection';
    final service = await vmServiceConnectUri(uri.toString())
        .timeout(const Duration(seconds: 5));
    try {
      final reader = VmServiceInspectionGateway(service);
      check = 'handshake';
      final session = await reader.handshake(
        appId: identity.appId,
        environment: identity.environment,
      );
      if (session.identity != identity) {
        throw const FormatException('Session changed.');
      }
      check = 'snapshot';
      final snapshot = await reader.readSnapshot(
        identity: identity,
        isolateId: session.isolateId,
      );
      check = 'events';
      final page = await reader.readEvents(
        identity: identity,
        isolateId: session.isolateId,
      );
      final evidence = jsonEncode({
        'source': 'devtools-gateway',
        'identity': identity.toJson(),
        'snapshot': snapshot.toJson(),
        'events': page.events.map((event) => event.toJson()).toList(),
        if (page.gap case final gap?)
          'gap': {'first': gap.first, 'last': gap.last},
      });
      if (evidence.contains(uri.pathSegments.first)) {
        throw const FormatException(
          'Private connector material in peer response.',
        );
      }
      stdout.writeln(evidence);
    } finally {
      await service.dispose();
    }
  } on Object catch (error) {
    stderr.writeln(
      'DevTools gateway verification failed at $check '
      '(${error is VfDevtoolsException ? error.code.name : error.runtimeType}).',
    );
    exitCode = 1;
  }
}
