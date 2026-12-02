import 'dart:convert';
import 'dart:io';

import 'package:devtools_shared/devtools_extensions.dart';
import 'package:devtools_shared/devtools_extensions_io.dart';
import 'package:yaml/yaml.dart';

const String kDefaultExtensionName = 'vf_devtools_probe';
const String kDefaultExpectedHtmlMarker = 'VF-P3.5-DEVTOOLS-PROBE-v1';
const int kMaxIndexHtmlBytes = 65536;

/// Exception thrown when stock DevTools extension discovery verification fails.
final class DevToolsDiscoveryException implements Exception {
  const DevToolsDiscoveryException(this.message);

  final String message;

  @override
  String toString() => 'DevToolsDiscoveryException: $message';
}

/// Verified DevTools extension discovery summary.
final class DevToolsDiscoveryResult {
  const DevToolsDiscoveryResult({
    required this.projectPath,
    required this.extensionName,
    required this.version,
    required this.issueTrackerLink,
    required this.materialIconCodePoint,
    required this.identifier,
    required this.assetsPath,
    required this.indexHtmlPath,
    required this.markerMatched,
    required this.declaredInDevDependenciesOnly,
    required this.discoveredExtensionCount,
  });

  final String projectPath;
  final String extensionName;
  final String version;
  final String issueTrackerLink;
  final int materialIconCodePoint;
  final String identifier;
  final String assetsPath;
  final String indexHtmlPath;
  final bool markerMatched;
  final bool declaredInDevDependenciesOnly;
  final int discoveredExtensionCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'projectPath': projectPath,
    'extensionName': extensionName,
    'version': version,
    'issueTrackerLink': issueTrackerLink,
    'materialIconCodePoint': '0x${materialIconCodePoint.toRadixString(16)}',
    'identifier': identifier,
    'assetsPath': assetsPath,
    'indexHtmlPath': indexHtmlPath,
    'markerMatched': markerMatched,
    'declaredInDevDependenciesOnly': declaredInDevDependenciesOnly,
    'discoveredExtensionCount': discoveredExtensionCount,
  };
}

/// Verifies stock DevTools discovery for [projectPath] using public
/// `devtools_shared` APIs (`ExtensionsManager.serveAvailableExtensions`).
Future<DevToolsDiscoveryResult> verifyDevToolsDiscovery({
  required String projectPath,
  String extensionName = kDefaultExtensionName,
  String expectedHtmlMarker = kDefaultExpectedHtmlMarker,
  bool requireDevDependencyOnly = true,
}) async {
  final projectDir = Directory(projectPath).absolute;
  if (!projectDir.existsSync()) {
    throw DevToolsDiscoveryException(
      'Project directory does not exist: ${projectDir.path}',
    );
  }
  final packageConfigFile = File.fromUri(
    projectDir.uri.resolve('.dart_tool/package_config.json'),
  );
  if (!packageConfigFile.existsSync()) {
    throw DevToolsDiscoveryException(
      'Missing ${packageConfigFile.path}. Run pub get in the target project first.',
    );
  }
  final devOnly = _checkDevDependenciesOnly(
    projectDir: projectDir,
    extensionName: extensionName,
  );
  if (requireDevDependencyOnly && !devOnly) {
    throw DevToolsDiscoveryException(
      'Package "$extensionName" must be declared under dev_dependencies only '
      'and not under dependencies in ${projectDir.path}/pubspec.yaml.',
    );
  }
  final manager = ExtensionsManager();
  final logs = <String>[];
  await manager.serveAvailableExtensions(projectDir.uri.toString(), logs, null);
  final matches = manager.devtoolsExtensions
      .where((DevToolsExtensionConfig config) => config.name == extensionName)
      .toList(growable: false);
  if (matches.isEmpty) {
    final discoveredNames = manager.devtoolsExtensions
        .map((e) => e.name)
        .toList(growable: false);
    throw DevToolsDiscoveryException(
      'Extension "$extensionName" was not discovered by ExtensionsManager. '
      'Discovered: $discoveredNames.',
    );
  }
  final config = matches.single;
  if (config.issueTrackerLink.trim().isEmpty || config.version.trim().isEmpty) {
    throw DevToolsDiscoveryException(
      'Extension "$extensionName" is missing required metadata fields.',
    );
  }
  final assetsPath = manager.lookupLocationFor(config.identifier);
  if (assetsPath == null || assetsPath.isEmpty) {
    throw DevToolsDiscoveryException(
      'ExtensionsManager.lookupLocationFor("${config.identifier}") returned null.',
    );
  }
  final assetsDir = Directory(assetsPath);
  if (!assetsDir.existsSync()) {
    throw DevToolsDiscoveryException(
      'Discovered extension assets directory does not exist: $assetsPath',
    );
  }
  final indexHtml = File.fromUri(assetsDir.uri.resolve('index.html'));
  if (!indexHtml.existsSync()) {
    throw DevToolsDiscoveryException(
      'Missing static extension entry file: ${indexHtml.path}',
    );
  }
  final htmlBytes = await indexHtml.readAsBytes();
  if (htmlBytes.length > kMaxIndexHtmlBytes) {
    throw DevToolsDiscoveryException(
      'index.html (${htmlBytes.length} bytes) exceeds $kMaxIndexHtmlBytes byte cap.',
    );
  }
  final htmlContent = utf8.decode(htmlBytes);
  final markerMatched = htmlContent.contains(expectedHtmlMarker);
  if (!markerMatched) {
    throw DevToolsDiscoveryException(
      'Static HTML at ${indexHtml.path} did not contain expected marker '
      '"$expectedHtmlMarker".',
    );
  }
  return DevToolsDiscoveryResult(
    projectPath: projectDir.path,
    extensionName: config.name,
    version: config.version,
    issueTrackerLink: config.issueTrackerLink,
    materialIconCodePoint: config.materialIconCodePoint,
    identifier: config.identifier,
    assetsPath: assetsDir.path,
    indexHtmlPath: indexHtml.path,
    markerMatched: markerMatched,
    declaredInDevDependenciesOnly: devOnly,
    discoveredExtensionCount: manager.devtoolsExtensions.length,
  );
}

bool _checkDevDependenciesOnly({
  required Directory projectDir,
  required String extensionName,
}) {
  final pubspecFile = File.fromUri(projectDir.uri.resolve('pubspec.yaml'));
  if (!pubspecFile.existsSync()) {
    throw DevToolsDiscoveryException(
      'Missing pubspec.yaml in ${projectDir.path}.',
    );
  }
  final parsed = loadYaml(pubspecFile.readAsStringSync());
  if (parsed is! YamlMap) {
    throw DevToolsDiscoveryException(
      'Expected YAML map in ${pubspecFile.path}.',
    );
  }
  final dependencies = parsed['dependencies'];
  final devDependencies = parsed['dev_dependencies'];
  final inRuntimeDeps =
      dependencies is YamlMap && dependencies.containsKey(extensionName);
  final inDevDeps =
      devDependencies is YamlMap && devDependencies.containsKey(extensionName);
  return inDevDeps && !inRuntimeDeps;
}

Future<void> main(List<String> args) async {
  final parsed = _parseArgs(args);
  if (parsed.showHelp) {
    stdout.writeln(_usage);
    return;
  }
  try {
    final result = await verifyDevToolsDiscovery(
      projectPath: parsed.projectPath,
      extensionName: parsed.extensionName,
      expectedHtmlMarker: parsed.expectedMarker,
    );
    if (parsed.jsonOutput) {
      stdout.writeln(jsonEncode(result.toJson()));
    } else {
      stdout.writeln(
        'DevTools discovery passed: extension=${result.extensionName}@'
        '${result.version}, identifier=${result.identifier}, '
        'devOnly=${result.declaredInDevDependenciesOnly}, '
        'markerMatched=${result.markerMatched}',
      );
      stdout.writeln('Assets: ${result.assetsPath}');
    }
  } on DevToolsDiscoveryException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

const String _usage =
    '''
Usage: dart run compatibility_tests/inspection/verify_devtools_discovery.dart --project <path> [options]

Options:
  --project <path>           Explicit path to a Dart/Flutter consumer project (required).
  --extension <name>         Expected DevTools extension name (default: $kDefaultExtensionName).
  --expected-marker <text>   Expected marker inside extension index.html (default: $kDefaultExpectedHtmlMarker).
  --json                     Print structured JSON output.
  --help                     Show this usage message.
''';

({
  String projectPath,
  String extensionName,
  String expectedMarker,
  bool jsonOutput,
  bool showHelp,
})
_parseArgs(List<String> args) {
  String? projectPath;
  var extensionName = kDefaultExtensionName;
  var expectedMarker = kDefaultExpectedHtmlMarker;
  var jsonOutput = false;
  var showHelp = false;
  for (var index = 0; index < args.length; index++) {
    final arg = args[index];
    if (arg == '--help' || arg == '-h') {
      showHelp = true;
    } else if (arg == '--json') {
      jsonOutput = true;
    } else if (arg == '--project') {
      projectPath = _nextValue(args, ++index, '--project');
    } else if (arg.startsWith('--project=')) {
      projectPath = arg.substring('--project='.length);
    } else if (arg == '--extension') {
      extensionName = _nextValue(args, ++index, '--extension');
    } else if (arg.startsWith('--extension=')) {
      extensionName = arg.substring('--extension='.length);
    } else if (arg == '--expected-marker') {
      expectedMarker = _nextValue(args, ++index, '--expected-marker');
    } else if (arg.startsWith('--expected-marker=')) {
      expectedMarker = arg.substring('--expected-marker='.length);
    } else {
      stderr.writeln('Unsupported argument: $arg');
      exit(64);
    }
  }
  if (!showHelp && (projectPath == null || projectPath.trim().isEmpty)) {
    stderr.writeln('Missing required --project <path> argument.');
    exit(64);
  }
  return (
    projectPath: projectPath ?? '',
    extensionName: extensionName,
    expectedMarker: expectedMarker,
    jsonOutput: jsonOutput,
    showHelp: showHelp,
  );
}

String _nextValue(List<String> args, int index, String flag) {
  if (index >= args.length) {
    stderr.writeln('Missing value for $flag.');
    exit(64);
  }
  return args[index];
}
