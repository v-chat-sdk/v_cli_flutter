import 'dart:convert';
import 'dart:io';

import 'workspace_check.dart';

typedef _TestCase = ({String name, void Function(Directory tempRoot) body});

void main() {
  final cases = <_TestCase>[
    (name: 'clean baseline workspace passes', body: _testCleanBaseline),
    (name: 'runtime dependency cycle fails', body: _testRuntimeCycle),
    (
      name: 'retired SDK fails even in a transitive host closure',
      body: _testRetiredSdkFails,
    ),
    (
      name: 'missing hosted graph nodes cannot truncate a runtime closure',
      body: _testMissingHostedGraphNode,
    ),
    (
      name: 'upstream Dio federation does not mask VF graph checks',
      body: _testDioFederation,
    ),
    (
      name: 'direct forbidden app-to-host edge fails',
      body: _testDirectForbiddenAppToHostEdge,
    ),
    (
      name: 'transitive forbidden app-to-tool edge fails',
      body: _testTransitiveForbiddenAppToToolEdge,
    ),
    (
      name: 'Melos and Dart MCP stay in host closures',
      body: _testHostedToolRuntimeEdge,
    ),
    (
      name: 'pure-Dart CLI depending on flutter fails',
      body: _testCliFlutterEdgeFails,
    ),
    (
      name: 'provider and pure Dart tooling edges obey the reviewed graph',
      body: _testProviderAndToolingEdges,
    ),
    (
      name:
          'hosted intermediaries cannot pull optional engines into foundation',
      body: _testFoundationEngineLeak,
    ),
    (
      name: 'path dependency metadata in package manifest fails',
      body: _testPathDependencyInManifestFails,
    ),
    (
      name: 'dependency_overrides in package manifest fails',
      body: _testDependencyOverridesInManifestFails,
    ),
    (
      name: 'pubspec_overrides.yaml in package or root fails',
      body: _testPubspecOverridesFileFails,
    ),
    (
      name: 'nested package lock and dart_tool config fail',
      body: _testNestedLockAndConfigFail,
    ),
    (
      name: 'root lock path source and overridden dependency fail',
      body: _testLockPathAndOverrideFail,
    ),
    (
      name: 'direct runtime and dev edge mismatch fails',
      body: _testDirectEdgeMismatchFails,
    ),
    (
      name: 'undeclared workspace package and missing resolution fail',
      body: _testWorkspaceMembershipMismatchFails,
    ),
    (
      name: 'installed test contract violations fail',
      body: _testInstalledTestContractFails,
    ),
    (
      name: 'CLI entrypoint exits 0 on clean and nonzero on failing fixture',
      body: _testCliExitCodes,
    ),
  ];
  var failures = 0;
  for (final testCase in cases) {
    final tempRoot = Directory.systemTemp.createTempSync('vf-ws-check-test-');
    try {
      testCase.body(tempRoot);
      stdout.writeln('PASS: ${testCase.name}');
    } catch (error, stackTrace) {
      failures++;
      stderr.writeln('FAIL: ${testCase.name}\n  $error\n$stackTrace');
    } finally {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    }
  }
  if (failures > 0) {
    stderr.writeln('$failures of ${cases.length} test(s) failed.');
    exitCode = 1;
    return;
  }
  stdout.writeln('All ${cases.length} workspace_check tests passed.');
}

void _testCleanBaseline(Directory root) {
  _writeBaselineFixture(root);
  final result = validateWorkspace(root);
  _expect(
    result.isValid,
    'Expected clean baseline to pass, got: ${result.errors}',
  );
  _expect(
    result.runtimeClosures['vf_core']!.contains('vf_contracts'),
    'Expected vf_core runtime closure to include vf_contracts.',
  );
  _expect(
    result.runtimeClosures['vf_cli']!.contains('args'),
    'Expected vf_cli runtime closure to include args.',
  );
  _expect(
    result.runtimeClosures['vf_cli']!.contains('dart_mcp') &&
        result.runtimeClosures['vf_mcp']!.contains('dart_mcp'),
    'Expected the approved CLI/MCP host chain to reach dart_mcp.',
  );
  _expect(
    !result.runtimeClosures['vf_cli']!.contains('flutter'),
    'Expected vf_cli runtime closure to exclude flutter.',
  );
}

void _testMissingHostedGraphNode(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_core': ['hosted_bridge'],
    },
    externalDeps: {
      'hosted_bridge': ['dio'],
      'dio': [],
    },
  );
  final file = File('${root.path}/.dart_tool/package_graph.json');
  final graph = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  (graph['packages'] as List<Object?>).removeWhere(
    (node) => (node as Map)['name'] == 'hosted_bridge',
  );
  file.writeAsStringSync(jsonEncode(graph));

  _expectErrorContains(
    validateWorkspace(root),
    'Locked package missing from package_graph.json: "hosted_bridge"',
  );
}

void _testRuntimeCycle(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_contracts': ['vf_core'],
    },
  );
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected runtime cycle to fail.');
  _expectErrorContains(result, 'cycle');
}

void _testDioFederation(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_dio': ['dio'],
    },
    externalDeps: {
      'dio': ['dio_web_adapter'],
      'dio_web_adapter': ['dio'],
    },
  );
  var result = validateWorkspace(root);
  _expect(
    result.isValid,
    'Expected upstream federation to pass: ${result.errors}',
  );
  _expect(
    result.runtimeClosures['vf_dio']!.contains('dio_web_adapter'),
    'The upstream edge must remain visible in the resolved closure.',
  );

  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_dio': ['dio'],
    },
    externalDeps: {
      'dio': ['dio_web_adapter'],
      'dio_web_adapter': ['dio', 'vf_dio'],
    },
  );
  result = validateWorkspace(root);
  _expectErrorContains(result, 'dio -> dio_web_adapter -> vf_dio');

  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_dio': ['dio'],
    },
    externalDeps: {
      'dio': ['dio_web_adapter', 'z_bridge'],
      'dio_web_adapter': ['dio'],
      'z_bridge': ['dio_web_adapter'],
    },
  );
  result = validateWorkspace(root);
  _expectErrorContains(result, 'dio -> z_bridge -> dio_web_adapter -> dio');
}

void _testRetiredSdkFails(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_cli': ['hosted_bridge'],
    },
    externalDeps: {
      'hosted_bridge': ['vf_plugin_sdk'],
      'vf_plugin_sdk': [],
    },
  );
  _expectErrorContains(
    validateWorkspace(root),
    'Retired package "vf_plugin_sdk" is present in workspace resolution.',
  );
}

void _testDirectForbiddenAppToHostEdge(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_core': ['vf_cli'],
    },
  );
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected app-to-host edge to fail.');
  _expectErrorContains(result, 'vf_cli');
}

void _testTransitiveForbiddenAppToToolEdge(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_core': ['vf_devtools'],
      'vf_flutter': ['vf_core'],
    },
  );
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected transitive app-to-tool edge to fail.');
  _expectErrorContains(result, 'vf_devtools');
}

void _testHostedToolRuntimeEdge(Directory root) {
  for (final (dependency, tool) in [
    ('hosted_bridge', 'dart_mcp'),
    ('dart_mcp', 'dart_mcp'),
    ('melos', 'melos'),
  ]) {
    _writeBaselineFixture(
      root,
      extraDeps: {
        'vf_core': [dependency],
      },
      externalDeps: {
        'hosted_bridge': ['dart_mcp'],
        'melos': [],
      },
    );
    final result = validateWorkspace(root);
    _expectErrorContains(
      result,
      'Forbidden app-to-host/tool runtime edge: "vf_core" reaches "$tool".',
    );
    _expectErrorContains(
      result,
      'Forbidden app-to-host/tool runtime edge: "vf_flutter" reaches "$tool".',
    );
  }
}

void _testCliFlutterEdgeFails(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_cli': ['flutter'],
    },
  );
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected vf_cli flutter runtime edge to fail.');
  _expectErrorContains(result, 'flutter');
}

void _testProviderAndToolingEdges(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_state': ['vf_flutter'],
      'vf_testing': ['vf_flutter'],
    },
  );
  final result = validateWorkspace(root);
  _expectErrorContains(result, '"vf_state" -> "vf_flutter"');
  _expectErrorContains(result, '"vf_testing" -> "vf_flutter"');
  _expectErrorContains(
    result,
    'Pure-Dart package "vf_testing" has forbidden runtime edge to "flutter"',
  );
}

void _testFoundationEngineLeak(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_core': ['hosted_bridge'],
    },
    externalDeps: {
      'hosted_bridge': ['dio'],
      'dio': [],
    },
  );
  final result = validateWorkspace(root);
  _expectErrorContains(result, '"vf_core" reaches "dio"');
  _expectErrorContains(result, '"vf_flutter" reaches "dio"');
}

void _testPathDependencyInManifestFails(Directory root) {
  _writeBaselineFixture(root);
  final corePubspec = File('${root.path}/packages/vf_core/pubspec.yaml');
  corePubspec.writeAsStringSync('''
name: vf_core
version: 0.0.1
resolution: workspace

environment:
  sdk: '>=3.14.0 <4.0.0'

dependencies:
  vf_contracts:
    path: ../vf_contracts

dev_dependencies:
  lints: 6.1.0
''');
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected path dependency in manifest to fail.');
  _expectErrorContains(result, 'path');
}

void _testDependencyOverridesInManifestFails(Directory root) {
  _writeBaselineFixture(root);
  final corePubspec = File('${root.path}/packages/vf_core/pubspec.yaml');
  corePubspec.writeAsStringSync('''
name: vf_core
version: 0.0.1
resolution: workspace

environment:
  sdk: '>=3.14.0 <4.0.0'

dependencies:
  vf_contracts: ^0.0.1

dev_dependencies:
  lints: 6.1.0

dependency_overrides:
  args: 2.7.0
''');
  final result = validateWorkspace(root);
  _expect(
    !result.isValid,
    'Expected dependency_overrides in manifest to fail.',
  );
  _expectErrorContains(result, 'dependency_overrides');
}

void _testPubspecOverridesFileFails(Directory root) {
  _writeBaselineFixture(root);
  File('${root.path}/pubspec_overrides.yaml')
      .writeAsStringSync('dependency_overrides:\n  args: 2.7.0\n');
  File('${root.path}/packages/vf_core/pubspec_overrides.yaml')
      .writeAsStringSync('dependency_overrides:\n  args: 2.7.0\n');
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected pubspec_overrides.yaml to fail.');
  _expectErrorContains(result, 'pubspec_overrides.yaml');
}

void _testNestedLockAndConfigFail(Directory root) {
  _writeBaselineFixture(root);
  File('${root.path}/packages/vf_core/pubspec.lock')
      .writeAsStringSync('packages: {}\n');
  Directory('${root.path}/packages/vf_cli/.dart_tool')
      .createSync(recursive: true);
  File('${root.path}/packages/vf_cli/.dart_tool/package_config.json')
      .writeAsStringSync('{"configVersion": 2, "packages": []}\n');
  File('${root.path}/packages/vf_cli/.dart_tool/package_graph.json')
      .writeAsStringSync('{"roots": [], "packages": []}\n');
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected nested lock and config files to fail.');
  _expectErrorContains(result, 'pubspec.lock');
  _expectErrorContains(result, 'package_config.json');
  _expectErrorContains(result, 'package_graph.json');
}

void _testLockPathAndOverrideFail(Directory root) {
  _writeBaselineFixture(root);
  final lockFile = File('${root.path}/pubspec.lock');
  final content = lockFile
      .readAsStringSync()
      .replaceFirst('source: hosted', 'source: path')
      .replaceFirst(
        'dependency: "direct dev"',
        'dependency: "direct overridden"',
      );
  lockFile.writeAsStringSync(content);
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected path/overridden lock entries to fail.');
  _expectErrorContains(result, 'source: path');
  _expectErrorContains(result, 'overridden');
}

void _testDirectEdgeMismatchFails(Directory root) {
  _writeBaselineFixture(root);
  final graphFile = File('${root.path}/.dart_tool/package_graph.json');
  final graph =
      jsonDecode(graphFile.readAsStringSync()) as Map<String, Object?>;
  final packages = (graph['packages'] as List<Object?>)
      .cast<Map<String, Object?>>();
  for (final pkg in packages) {
    if (pkg['name'] == 'vf_cli') {
      pkg['dependencies'] = <String>[];
      pkg['devDependencies'] = <String>['lints'];
    }
  }
  graphFile.writeAsStringSync(jsonEncode(graph));
  final result = validateWorkspace(root);
  _expect(
    !result.isValid,
    'Expected direct runtime/dev edge mismatch to fail.',
  );
  _expectErrorContains(result, 'vf_cli');
}

void _testWorkspaceMembershipMismatchFails(Directory root) {
  _writeBaselineFixture(root);
  Directory('${root.path}/packages/vf_stray').createSync(recursive: true);
  File('${root.path}/packages/vf_stray/pubspec.yaml').writeAsStringSync('''
name: vf_stray
version: 0.0.1
environment:
  sdk: '>=3.14.0 <4.0.0'
''');
  final result = validateWorkspace(root);
  _expect(!result.isValid, 'Expected undeclared workspace member to fail.');
  _expectErrorContains(result, 'vf_stray');
}

void _testInstalledTestContractFails(Directory root) {
  _writeBaselineFixture(
    root,
    extraDeps: {
      'vf_core': ['test', 'flutter_lints'],
    },
    externalDeps: {
      'flutter_lints': ['lints'],
    },
  );
  final result = validateWorkspace(root);
  _expect(
    !result.isValid,
    'Expected runtime dependency on test package in app package to fail.',
  );
  _expectErrorContains(result, 'runtime dependency on "test"');
  _expectErrorContains(result, 'runtime dependency on "flutter_lints"');
}

void _testCliExitCodes(Directory root) {
  final cleanDir = Directory('${root.path}/clean')..createSync();
  _writeBaselineFixture(cleanDir);
  final cleanRun = Process.runSync(Platform.resolvedExecutable, [
    'run',
    'tool/workspace_check.dart',
    '--root',
    cleanDir.path,
  ]);
  _expect(
    cleanRun.exitCode == 0,
    'Expected CLI to exit 0 on clean fixture, got ${cleanRun.exitCode}: '
    '${cleanRun.stderr}',
  );
  final brokenDir = Directory('${root.path}/broken')..createSync();
  _writeBaselineFixture(
    brokenDir,
    extraDeps: {
      'vf_core': ['vf_cli'],
    },
  );
  final brokenRun = Process.runSync(Platform.resolvedExecutable, [
    'run',
    'tool/workspace_check.dart',
    '--root',
    brokenDir.path,
  ]);
  _expect(
    brokenRun.exitCode != 0,
    'Expected CLI to exit nonzero on failing fixture.',
  );
}

void _writeBaselineFixture(
  Directory root, {
  Map<String, List<String>> extraDeps = const {},
  Map<String, List<String>> externalDeps = const {},
}) {
  final members =
      <String, ({List<String> deps, List<String> devDeps, bool isFlutter})>{
        'vf_contracts': (deps: [], devDeps: ['lints'], isFlutter: false),
        'vf_core': (
          deps: ['vf_contracts'],
          devDeps: ['lints'],
          isFlutter: false,
        ),
        'vf_flutter': (
          deps: ['flutter', 'vf_core'],
          devDeps: ['lints', 'flutter_test'],
          isFlutter: true,
        ),
        'vf_mcp': (
          deps: ['vf_contracts', 'dart_mcp'],
          devDeps: ['lints'],
          isFlutter: false,
        ),
        'vf_cli': (
          deps: ['args', 'vf_mcp'],
          devDeps: ['lints', 'test'],
          isFlutter: false,
        ),
        'vf_state': (
          deps: ['vf_core', 'vf_contracts'],
          devDeps: ['lints'],
          isFlutter: true,
        ),
        'vf_dio': (
          deps: ['vf_core', 'vf_contracts'],
          devDeps: ['lints'],
          isFlutter: false,
        ),
        'vf_testing': (
          deps: ['vf_core', 'vf_contracts'],
          devDeps: ['lints', 'test'],
          isFlutter: false,
        ),
        'vf_devtools': (deps: [], devDeps: ['lints'], isFlutter: false),
      };
  final effectiveDeps = <String, List<String>>{};
  for (final entry in members.entries) {
    effectiveDeps[entry.key] = [...entry.value.deps, ...?extraDeps[entry.key]];
  }
  final memberLines = members.keys
      .map((name) => '  - packages/$name')
      .join('\n');
  File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: test_workspace
publish_to: none

environment:
  sdk: '>=3.14.0 <4.0.0'

dev_dependencies:
  yaml: 3.1.4

workspace:
$memberLines
''');
  for (final entry in members.entries) {
    final name = entry.key;
    final dir = Directory('${root.path}/packages/$name')
      ..createSync(recursive: true);
    final deps = effectiveDeps[name]!;
    final devDeps = entry.value.devDeps;
    final buffer = StringBuffer()
      ..writeln('name: $name')
      ..writeln('version: 0.0.1')
      ..writeln('resolution: workspace')
      ..writeln('')
      ..writeln('environment:')
      ..writeln("  sdk: '>=3.14.0 <4.0.0'");
    if (entry.value.isFlutter) {
      buffer.writeln("  flutter: '>=3.50.0'");
    }
    if (deps.isNotEmpty) {
      buffer.writeln('');
      buffer.writeln('dependencies:');
      for (final dep in deps) {
        if (dep == 'flutter') {
          buffer.writeln('  flutter:');
          buffer.writeln('    sdk: flutter');
        } else {
          buffer.writeln('  $dep: ^0.0.1');
        }
      }
    }
    if (devDeps.isNotEmpty) {
      buffer.writeln('');
      buffer.writeln('dev_dependencies:');
      for (final dep in devDeps) {
        if (dep == 'flutter_test') {
          buffer.writeln('  flutter_test:');
          buffer.writeln('    sdk: flutter');
        } else {
          buffer.writeln('  $dep: ^1.0.0');
        }
      }
    }
    File('${dir.path}/pubspec.yaml').writeAsStringSync(buffer.toString());
  }
  File('${root.path}/pubspec.lock').writeAsStringSync('''
packages:
  args:
    dependency: transitive
    source: hosted
    version: "2.7.0"
  dart_mcp:
    dependency: transitive
    source: hosted
    version: "1.0.0"
  flutter:
    dependency: transitive
    description: flutter
    source: sdk
    version: "0.0.0"
  flutter_test:
    dependency: transitive
    description: flutter
    source: sdk
    version: "0.0.0"
  lints:
    dependency: transitive
    source: hosted
    version: "6.1.0"
  test:
    dependency: transitive
    source: hosted
    version: "1.32.0"
  yaml:
    dependency: "direct dev"
    source: hosted
    version: "3.1.4"
${externalDeps.keys.map((name) => '  $name:\n    dependency: transitive\n    source: hosted\n    version: "1.0.0"').join('\n')}
sdks:
  dart: ">=3.14.0 <4.0.0"
  flutter: ">=3.50.0"
''');
  final dartToolDir = Directory('${root.path}/.dart_tool')..createSync();
  final externalNames = [
    'args',
    'dart_mcp',
    'flutter',
    'flutter_test',
    'lints',
    'test',
    'yaml',
    ...externalDeps.keys,
  ];
  final configPackages = <Map<String, Object>>[
    {
      'name': 'test_workspace',
      'rootUri': '../',
      'packageUri': 'lib/',
      'languageVersion': '3.14',
    },
    for (final name in members.keys)
      {
        'name': name,
        'rootUri': '../packages/$name',
        'packageUri': 'lib/',
        'languageVersion': '3.14',
      },
    for (final name in externalNames)
      {
        'name': name,
        'rootUri': 'file:///cache/$name',
        'packageUri': 'lib/',
        'languageVersion': '3.14',
      },
  ];
  File('${dartToolDir.path}/package_config.json').writeAsStringSync(
    jsonEncode({'configVersion': 2, 'packages': configPackages}),
  );
  final graphPackages = <Map<String, Object>>[
    {
      'name': 'test_workspace',
      'version': '0.0.0',
      'dependencies': <String>[],
      'devDependencies': ['yaml'],
    },
    for (final entry in members.entries)
      {
        'name': entry.key,
        'version': '0.0.1',
        'dependencies': effectiveDeps[entry.key]!,
        'devDependencies': entry.value.devDeps,
      },
    for (final name in externalNames)
      {
        'name': name,
        'version': '1.0.0',
        'dependencies': externalDeps[name] ?? <String>[],
        'devDependencies': <String>[],
      },
  ];
  File('${dartToolDir.path}/package_graph.json').writeAsStringSync(
    jsonEncode({
      'roots': ['test_workspace', ...members.keys],
      'packages': graphPackages,
    }),
  );
}

void _expect(bool condition, String message) {
  if (!condition) {
    throw StateError(message);
  }
}

void _expectErrorContains(WorkspaceCheckResult result, String needle) {
  final lower = needle.toLowerCase();
  final matched = result.errors.any((e) => e.toLowerCase().contains(lower));
  if (!matched) {
    throw StateError(
      'Expected an error containing "$needle", got: ${result.errors}',
    );
  }
}
