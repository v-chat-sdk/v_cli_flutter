import 'dart:convert';

/// Version embedded in the installed executable and checked against pubspec.yaml.
const String vfCliVersion = '0.1.0-dev.1';

String renderCliVersion({required bool json}) {
  return json
      ? jsonEncode({'schemaVersion': 1, 'version': vfCliVersion})
      : vfCliVersion;
}
