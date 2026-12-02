import 'dart:convert';
import 'dart:io';

import 'probe_failure.dart';
import 'probe_sample.dart';

/// Flush a single allowlisted JSONL row beneath a new private directory.
Future<String> persistProbeEvent(Directory parent, ProbeSample event) async {
  final capture = await parent.createTemp('vf-attach-');
  try {
    final directoryMode = (await capture.stat()).mode & 0x1ff;
    if (directoryMode != 0x1c0) {
      throw const ProbeFailure(
        'Could not create a mode 0700 capture directory.',
      );
    }
    final file = File.fromUri(capture.uri.resolve('event.jsonl'));
    await file.create(exclusive: true);

    // Dart File does not expose chmod. Set mode before writing any data.
    final permissions = await Process.run('/bin/chmod', ['600', file.path]);
    if (permissions.exitCode != 0 ||
        (await file.stat()).mode & 0x1ff != 0x180) {
      throw const ProbeFailure(
        'Could not set mode 0600 on the capture record.',
      );
    }
    await file.writeAsString('${jsonEncode(event.toJson())}\n', flush: true);
    // Print only the script-owned names, never a user-supplied parent path.
    return '${capture.uri.pathSegments.where((segment) => segment.isNotEmpty).last}/event.jsonl';
  } catch (_) {
    await capture.delete(recursive: true);
    rethrow;
  }
}
