import 'dart:convert';
import 'dart:io';

typedef GraphFixture = ({
  List<String> flags,
  List<String> modules,
  String? replacement,
});

/// The legacy three-fixture entry point used by both approved task cards.
void main(List<String> arguments) {
  if (arguments.length != 3) {
    stderr.writeln(
      'Usage: dart run compatibility_tests/composition/verify_consumer_graphs.dart '
      '<full-app-or-graph> <minimal-app-or-graph> <custom-no-http-router-app-or-graph>',
    );
    exitCode = 64;
    return;
  }
  try {
    final policy = ConsumerGraphPolicy.load();
    const ids = ['full', 'minimal', 'custom-no-http-router'];
    for (final (index, id) in ids.indexed) {
      stdout.writeln(policy.verify(id, arguments[index]));
    }
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

const _developmentOnly = {
  'vf_cli',
  'vf_mcp',
  'vf_devtools',
  'vf_testing',
  'dart_mcp',
  'test',
  'flutter_test',
  'flutter_lints',
  'lints',
  'get',
};

/// Shared dependency expectations for generated apps and saved Pub graphs.
final class ConsumerGraphPolicy {
  ConsumerGraphPolicy._(this._document, this.fixtures);

  factory ConsumerGraphPolicy.load() {
    final file = File.fromUri(
      Platform.script.resolve('graph_fixture_expectations.json'),
    );
    final document =
        jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    if (document['schemaVersion'] != 1) {
      throw FormatException('Unsupported graph policy schema in ${file.path}.');
    }
    final definitions = document['fixtures'] as Map<String, Object?>;
    return ConsumerGraphPolicy._(document, {
      for (final entry in definitions.entries)
        entry.key: (
          flags: _strings((entry.value as Map)['flags']),
          modules: _strings((entry.value as Map)['modules']),
          replacement: (entry.value as Map)['replacement'] as String?,
        ),
    });
  }

  final Map<String, Object?> _document;
  final Map<String, GraphFixture> fixtures;

  String verify(String id, String path) {
    final fixture = fixtures[id];
    if (fixture == null) throw FormatException('Unknown graph fixture "$id".');
    final (root, packages) = _readGraph(path);
    final runtime = _reachableFrom(root, packages, path);
    final documentFeatures = _document['features'] as Map<String, Object?>;
    final retainedFeatures = fixture.modules
        .map((selection) => selection.split('.').first)
        .toSet();
    final excluded = <String>{
      'vf_plugin_sdk',
      if (id != 'full') 'v_cli_flutter',
    };
    final excludedFamilies = <String>{};
    final expectedDirect = <String>{
      if (id == 'full') 'v_cli_flutter' else 'vf_flutter',
      if (fixture.replacement case final String replacement) replacement,
    };
    final edges = <String, Set<String>>{};

    void requireEdges(Object? rawEdges) {
      for (final entry in (rawEdges as Map<String, Object?>).entries) {
        edges.putIfAbsent(entry.key, () => {}).addAll(_strings(entry.value));
      }
    }

    requireEdges(_document['foundationEdges']);
    if (id == 'full') {
      requireEdges(_document['umbrellaEdges']);
    }
    for (final entry in documentFeatures.entries) {
      final feature = entry.value as Map<String, Object?>;
      final package = feature['package'] as String;
      if (retainedFeatures.contains(entry.key)) {
        if (id == 'full') {
          edges.putIfAbsent('v_cli_flutter', () => {}).add(package);
        } else {
          expectedDirect.add(package);
        }
        requireEdges(feature['edges']);
      } else {
        excluded.add(package);
        excludedFamilies.addAll(_strings(feature['excludedFamilies']));
      }
    }
    if (fixture.replacement case final String replacement) {
      requireEdges((_document['replacements'] as Map)[replacement]);
    }

    final direct = packages[root]!
        .where(
          (p) =>
              p.startsWith('vf_') ||
              p == 'v_cli_flutter' ||
              (_document['replacements'] as Map).containsKey(p),
        )
        .toSet();
    if (id != 'full' &&
        (retainedFeatures.contains('storage') ||
            retainedFeatures.contains('cache'))) {
      expectedDirect.add('vf_contracts');
    }
    final missingDirect = expectedDirect.difference(direct);
    final unexpectedDirect = direct.difference(expectedDirect);
    final missingEdges = [
      for (final entry in edges.entries)
        for (final dependency in entry.value)
          if (!runtime.contains(entry.key) ||
              packages[entry.key]?.contains(dependency) != true)
            '${entry.key} -> $dependency',
    ];
    final leaked =
        packages.keys
            .where(
              (name) =>
                  excluded.contains(name) ||
                  excludedFamilies.any(
                    (family) => name == family || name.startsWith('${family}_'),
                  ),
            )
            .toList()
          ..sort();
    final forbidden = _developmentOnly.intersection(runtime).toList()..sort();
    if (missingDirect.isNotEmpty ||
        unexpectedDirect.isNotEmpty ||
        missingEdges.isNotEmpty ||
        leaked.isNotEmpty ||
        forbidden.isNotEmpty) {
      throw FormatException(
        '$id ($root): missing direct packages $missingDirect, unexpected direct '
        'packages $unexpectedDirect, missing retained edges $missingEdges, '
        'excluded packages present $leaked, forbidden runtime packages $forbidden.',
      );
    }
    final retained = {
      for (final owner in edges.keys.toList()..sort())
        owner: edges[owner]!.toList()..sort(),
    };
    final shared = {
      for (final dependency in ['intl', 'http', 'web', 'vf_contracts'])
        if (runtime.contains(dependency))
          dependency: [
            for (final owner in runtime.toList()..sort())
              if (packages[owner]!.contains(dependency)) owner,
          ],
    };
    return '$id ($root): ${runtime.length} runtime packages; '
        'direct ${direct.toList()..sort()}; '
        'retained edges ${jsonEncode(retained)}; shared edges ${jsonEncode(shared)}';
  }
}

List<String> _strings(Object? raw) => (raw as List<Object?>).cast<String>();

(String, Map<String, Set<String>>) _readGraph(String path) {
  final file = Directory(path).existsSync()
      ? File.fromUri(
          Directory(path).uri.resolve('.dart_tool/package_graph.json'),
        )
      : File(path);
  final graph = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final roots = graph['roots'] ?? [graph['root']];
  if (roots is! List || roots.length != 1 || roots.single is! String) {
    throw FormatException(
      'Expected one independently resolved app root in $path.',
    );
  }
  final root = roots.single as String;
  final packages = <String, Set<String>>{};
  for (final node in (graph['packages'] as List).cast<Map>()) {
    final name = node['name'] as String;
    if (packages.containsKey(name)) {
      throw FormatException('Duplicate package $name in $path.');
    }
    final dependencies = _strings(
      node['directDependencies'] ?? node['dependencies'],
    ).toSet();
    // Pub deps JSON may include root dev dependencies in dependencies.
    // The generated package graph has separate runtime and dev edges.
    if (graph.containsKey('root') &&
        name == root &&
        node['directDependencies'] == null) {
      final dev = node['devDependencies'];
      if (dev != null) dependencies.removeAll(_strings(dev));
    }
    packages[name] = dependencies;
  }
  return (root, packages);
}

Set<String> _reachableFrom(
  String root,
  Map<String, Set<String>> packages,
  String path,
) {
  final visited = <String>{};
  final pending = [root];
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (!visited.add(name)) continue;
    final edges = packages[name];
    if (edges == null) throw FormatException('Missing $name in $path.');
    pending.addAll(edges);
  }
  return visited;
}
