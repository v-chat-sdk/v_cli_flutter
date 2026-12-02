import 'dart:io';

import 'package:vf_devtools/vf_devtools.dart';

void main() {
  final configFile = File(vfDevtoolsExtensionMetadata.configRelativePath);
  if (!configFile.existsSync()) {
    throw StateError('Missing ${configFile.path}.');
  }
  final lines = configFile
      .readAsLinesSync()
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('#'))
      .toList(growable: false);
  final values = <String, String>{};
  for (final line in lines) {
    final separator = line.indexOf(':');
    if (separator <= 0) {
      throw StateError('Malformed config.yaml line: $line');
    }
    final key = line.substring(0, separator).trim();
    var value = line.substring(separator + 1).trim();
    if ((value.startsWith("'") && value.endsWith("'")) ||
        (value.startsWith('"') && value.endsWith('"'))) {
      value = value.substring(1, value.length - 1);
    }
    values[key] = value;
  }
  _expectEqual(values['name'], vfDevtoolsExtensionMetadata.name, 'name');
  _expectEqual(
    values['version'],
    vfDevtoolsExtensionMetadata.version,
    'version',
  );
  _expectEqual(
    values['issueTracker'],
    vfDevtoolsExtensionMetadata.issueTracker,
    'issueTracker',
  );
  _expectEqual(
    int.tryParse(values['materialIconCodePoint'] ?? ''),
    vfDevtoolsExtensionMetadata.materialIconCodePoint,
    'materialIconCodePoint',
  );
  _expectEqual(
    values['requiresConnection'],
    vfDevtoolsExtensionMetadata.requiresConnection.toString(),
    'requiresConnection',
  );
  stdout.writeln(
    'vf_devtools config smoke check passed: '
    '${vfDevtoolsExtensionMetadata.identifier}',
  );
}

void _expectEqual(Object? actual, Object? expected, String field) {
  if (actual != expected) {
    throw StateError('Expected $field=$expected, got $actual.');
  }
}
