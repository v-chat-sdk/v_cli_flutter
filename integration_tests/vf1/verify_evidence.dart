import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Future<void> main(List<String> args) async {
  final options = args.where((value) => value != '--release-gate').toList();
  if (options.length != 4 ||
      options[0] != '--cases' ||
      options[2] != '--evidence') {
    stderr.writeln(
      'Usage: verify_evidence.dart --cases <manifest> --evidence <root> --release-gate',
    );
    exitCode = 64;
    return;
  }
  try {
    final result = verifyVfReleaseEvidence(
      File(options[1]),
      Directory(options[3]),
    );
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result));
    if (result['status'] != 'pass') exitCode = 78;
  } on Object catch (error) {
    stderr.writeln('Evidence could not be verified. ${error.runtimeType}');
    exitCode = 1;
  }
}

Map<String, Object?> verifyVfReleaseEvidence(
  File manifest,
  Directory evidence,
) {
  final source = _load(manifest);
  final rows = source['cases'];
  if (source['schemaVersion'] != 1 || rows is! List<Object?> || rows.isEmpty) {
    throw const FormatException('Invalid case catalog.');
  }
  if (!evidence.existsSync()) {
    return {'status': 'blocked', 'reason': 'Evidence root missing.'};
  }
  final root = Directory(evidence.resolveSymbolicLinksSync());
  final pin = _checked(root, 'candidate.json');
  final sourceDigest = pin == null ? null : _load(pin)['sourceSha256'];
  final candidate = sourceDigest is String && _digest.hasMatch(sourceDigest)
      ? sourceDigest
      : null;
  final counters = {'pass': 0, 'accepted': 0, 'blocked': 0, 'fail': 0};
  final result = <Map<String, Object?>>[];
  final seen = <String>{};
  for (final row in rows.cast<Map<String, Object?>>()) {
    final id = row['id'];
    final priority = row['priority'];
    if (id is! String ||
        !_name.hasMatch(id) ||
        !seen.add(id) ||
        !const {'P0', 'P1', 'P2', 'required'}.contains(priority)) {
      throw const FormatException('Invalid case identity.');
    }
    final receipt = _checked(root, 'cases/$id.json');
    var status = 'blocked';
    var reason = 'Required case receipt missing.';
    if (receipt != null) {
      try {
        final observed = _load(receipt);
        final declared = observed['status'];
        if (declared == 'blocked' || declared == 'fail') {
          status = declared as String;
          reason = 'The receipt records an unmet case.';
        } else if (observed['schemaVersion'] == 1 &&
            observed['id'] == id &&
            candidate != null &&
            observed['sourceSha256'] == candidate &&
            observed['runner'] is String &&
            observed['sdk'] is String &&
            _matchesArtifacts(root, observed['artifacts']) &&
            (declared == 'pass' ||
                (declared == 'accepted' &&
                    priority == 'P1' &&
                    _matchesArtifacts(root, [observed['ownerDecision']])))) {
          status = declared as String;
          reason = 'Candidate and evidence digests matched.';
        } else {
          reason = 'Receipt does not establish the exact candidate or required artifacts.';
        }
      } on Object {
        status = 'fail';
        reason = 'Unreadable receipt.';
      }
    }
    counters[status] = counters[status]! + 1;
    result.add({
      'id': id,
      'priority': priority,
      'status': status,
      'reason': reason,
    });
  }
  // P2 rows stay visible. Required targets and all P0/P1 rows gate release.
  final release =
      candidate != null &&
      result.every(
        (row) =>
            row['priority'] == 'P2' ||
            row['status'] == 'pass' ||
            row['status'] == 'accepted',
      );
  return {
    'schemaVersion': 1,
    'status': release ? 'pass' : 'blocked',
    'candidateSourceSha256': candidate,
    'counts': counters,
    'cases': result,
  };
}

bool _matchesArtifacts(Directory root, Object? value) {
  if (value is! List<Object?> || value.isEmpty || value.length > 64) {
    return false;
  }
  for (final artifact in value) {
    if (artifact is! Map<String, Object?>) return false;
    final path = artifact['path'];
    final digest = artifact['sha256'];
    if (path is! String || digest is! String || !_digest.hasMatch(digest)) {
      return false;
    }
    final file = _checked(root, path);
    if (file == null ||
        file.lengthSync() > 128 * 1024 * 1024 ||
        sha256.convert(file.readAsBytesSync()).toString() != digest) {
      return false;
    }
  }
  return true;
}

Map<String, Object?> _load(File file) {
  if (file.lengthSync() > 1024 * 1024) {
    throw const FormatException('Evidence JSON exceeds maximum size.');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

File? _checked(Directory root, String relative) {
  final components = relative.split('/');
  if (components.isEmpty ||
      components.length > 12 ||
      components.any(
        (part) => part == '.' || part == '..' || !_name.hasMatch(part),
      )) {
    return null;
  }
  var path = root.path;
  for (var index = 0; index < components.length; index++) {
    path += Platform.pathSeparator + components[index];
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type !=
        (index == components.length - 1
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory)) {
      return null;
    }
  }
  return File(path);
}

final _name = RegExp(r'^[A-Za-z0-9._-]{1,128}$');
final _digest = RegExp(r'^[0-9a-f]{64}$');
