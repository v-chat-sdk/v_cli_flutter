import 'dart:convert';
import 'dart:io';

import 'generation_plan.dart' show inspectManagedProjectImpact;

/// Read-only reference and ownership evidence for a managed page or feature.
ProjectReferenceImpact inspectProjectImpact(
  Directory directory, {
  required String kind,
  required String id,
  String? newName,
}) => inspectManagedProjectImpact(
  directory,
  kind: kind,
  id: id,
  newName: newName,
);

typedef ProjectReference = ({String path, String kind});
typedef ProjectReferenceBlocker = ({String path, String reason});

/// Result of the bounded local reference inspection.
final class ProjectReferenceImpact {
  ProjectReferenceImpact({
    required this.kind,
    required this.id,
    this.newName,
    required Iterable<String> ownedPaths,
    required Iterable<String> wiringPaths,
    required Iterable<ProjectReference> references,
    required Iterable<ProjectReferenceBlocker> blockers,
  }) : ownedPaths = List.unmodifiable(ownedPaths.toSet().toList()..sort()),
       _wiringPaths = List.unmodifiable(wiringPaths),
       _references = List.unmodifiable(
         references.toSet().toList()..sort(
           (a, b) => a.path == b.path
               ? a.kind.compareTo(b.kind)
               : a.path.compareTo(b.path),
         ),
       ),
       _blockers = List.unmodifiable(
         blockers.toSet().toList()..sort(
           (a, b) => a.path == b.path
               ? a.reason.compareTo(b.reason)
               : a.path.compareTo(b.path),
         ),
       );

  final String kind;
  final String id;
  final String? newName;
  final List<String> ownedPaths;
  final List<String> _wiringPaths;
  final List<ProjectReference> _references;
  final List<ProjectReferenceBlocker> _blockers;

  bool get canApply => _references.isEmpty && _blockers.isEmpty;

  List<String> get editorPaths => canApply
      ? const []
      : List.unmodifiable(
          {
            ...ownedPaths,
            ..._wiringPaths,
            for (final reference in _references) reference.path,
            for (final blocker in _blockers) blocker.path,
          }.toList()..sort(),
        );

  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    if (newName != null) 'newName': newName,
    'canApply': canApply,
    'ownedPaths': ownedPaths,
    'wiringPaths': List<String>.of(_wiringPaths),
    'editorPaths': editorPaths,
    'references': [
      for (final entry in _references) {'path': entry.path, 'kind': entry.kind},
    ],
    'blockers': [
      for (final entry in _blockers)
        {'path': entry.path, 'reason': entry.reason},
    ],
    'coverage': {
      'sourceRoots': projectReferenceRoots,
      'outsideProject': 'unknown_external',
    },
  };
}

const projectReferenceRoots = [
  'lib',
  'test',
  'integration_test',
  'test_driver',
  'bin',
  'tool',
  'example',
  'web',
];

const _nativeReferenceRoots = ['android/app/src', 'ios/Runner', 'macos/Runner'];

// Native registrations can add external entry points to the Dart router.
const projectReferenceLinkInputs = [
  'android/app/src/main/AndroidManifest.xml',
  'android/app/src/debug/AndroidManifest.xml',
  'android/app/src/profile/AndroidManifest.xml',
  'ios/Runner/Info.plist',
  'ios/Runner/Runner.entitlements',
  'macos/Runner/Info.plist',
  'macos/Runner/DebugProfile.entitlements',
  'macos/Runner/Release.entitlements',
];

final _nativeLinks = RegExp(
  r'android\.intent\.action\.VIEW|android:autoVerify|CFBundleURLTypes|'
  r'com\.apple\.developer\.associated-domains|'
  r'handleOpenURL|continueUserActivity|onNewIntent|FlutterMethodChannel|MethodChannel',
);

typedef ProjectReferenceEntry = ({String name, FileSystemEntityType kind});

/// Uses the planner's checked directory and file readers for the whole scan.
({
  Map<String, String> sources,
  List<ProjectReferenceBlocker> blockers,
  List<ProjectReference> external,
})
scanProjectReferenceScope({
  required List<ProjectReferenceEntry> Function(String relative, bool optional)
  list,
  required String? Function(String relative) read,
  required Set<String> featureFolders,
}) {
  const maxEntries = 1024;
  const maxFiles = 128;
  const maxBytes = 8 * 1024 * 1024;
  const maxDepth = 32;
  final sources = <String, String>{};
  final blockers = <ProjectReferenceBlocker>[];
  final external = <ProjectReference>[];
  var visited = 0;
  var measuredBytes = 0;
  var readFiles = 0;
  var exhausted = false;
  final inspected = <String>{};

  void inspect(String path, {bool optional = false, bool native = false}) {
    if (exhausted || !inspected.add(path)) return;
    if (++readFiles > maxFiles) {
      blockers.add((
        path: path,
        reason: 'Reference scan exceeds the file limit.',
      ));
      exhausted = true;
      return;
    }
    final String? source;
    try {
      source = read(path);
    } on FormatException {
      blockers.add((
        path: path,
        reason: 'Cannot read a bounded, regular project file.',
      ));
      return;
    } on FileSystemException {
      blockers.add((
        path: path,
        reason: 'Cannot read a bounded, regular project file.',
      ));
      return;
    }
    if (source == null) {
      if (!optional) {
        blockers.add((
          path: path,
          reason: 'Source membership changed during inspection.',
        ));
      }
      return;
    }
    measuredBytes += utf8.encode(source).length;
    if (measuredBytes > maxBytes) {
      blockers.add((
        path: path,
        reason: 'Reference scan exceeds the byte limit.',
      ));
      exhausted = true;
      return;
    }
    if (native) {
      if (_nativeLinks.hasMatch(source)) {
        external.add((path: path, kind: 'unknown_external'));
      }
    } else {
      sources[path] = source;
    }
  }

  final pending = [
    for (final path in _nativeReferenceRoots)
      (path: path, depth: 0, optional: true),
    (path: '', depth: 0, optional: false),
  ];
  while (pending.isNotEmpty && !exhausted) {
    final (path: directory, :depth, :optional) = pending.removeLast();
    final native = _nativeReferenceRoots.any(
      (root) => directory == root || directory.startsWith('$root/'),
    );
    final List<ProjectReferenceEntry> entries;
    try {
      entries = list(directory, optional);
    } on FormatException {
      blockers.add((
        path: directory,
        reason: 'Cannot verify a regular source directory.',
      ));
      continue;
    } on FileSystemException {
      blockers.add((
        path: directory,
        reason: 'Cannot list the source directory.',
      ));
      continue;
    }
    visited += entries.length;
    if (visited > maxEntries || depth > maxDepth) {
      blockers.add((
        path: directory.isEmpty ? '.' : directory,
        reason: 'Reference scan exceeds the directory limit.',
      ));
      break;
    }
    final names = <String, String>{};
    for (final entry in entries) {
      final name = entry.name;
      final path = directory.isEmpty ? name : '$directory/$name';
      final extension = name.toLowerCase();
      if (directory.isEmpty &&
          !projectReferenceRoots.contains(extension) &&
          !extension.endsWith('.dart')) {
        continue;
      }
      final prior = names.putIfAbsent(extension, () => name);
      if (prior != name) {
        blockers.add((path: path, reason: 'Source path has a case alias.'));
        continue;
      }
      if (projectReferenceRoots.contains(extension) &&
          directory.isEmpty &&
          (name != extension || entry.kind != FileSystemEntityType.directory)) {
        blockers.add((
          path: path,
          reason: 'Expected the regular project source directory.',
        ));
        continue;
      }
      if (entry.kind == FileSystemEntityType.directory) {
        pending.add((path: path, depth: depth + 1, optional: false));
      } else if (entry.kind != FileSystemEntityType.file) {
        blockers.add((
          path: path,
          reason: 'Source scope contains a link or special file.',
        ));
        external.add((path: path, kind: 'unknown_external'));
      } else if (native) {
        if (name == 'AndroidManifest.xml' ||
            const [
              '.plist',
              '.entitlements',
              '.swift',
              '.java',
              '.kt',
              '.m',
              '.mm',
            ].any(extension.endsWith)) {
          inspect(path, native: true);
        }
      } else if (extension.endsWith('.dart') ||
          path.startsWith('web/') &&
              (const [
                    'apple-app-site-association',
                    '_redirects',
                    '_headers',
                    '.htaccess',
                  ].contains(name) ||
                  const [
                    '.htm',
                    '.html',
                    '.js',
                    '.mjs',
                    '.json',
                    '.webmanifest',
                  ].any(extension.endsWith))) {
        inspect(path);
      } else if (featureFolders.any((folder) => path.startsWith('$folder/'))) {
        blockers.add((
          path: path,
          reason: 'Feature contains a file with unproved ownership.',
        ));
      }
    }
  }

  for (final path in projectReferenceLinkInputs) {
    inspect(path, optional: true, native: true);
  }
  return (sources: sources, blockers: blockers, external: external);
}

// Diagnostics recognize ordinary source tokens. A file with no provable
// renderer ownership still blocks publication when these hints find nothing.
final _sourceToken = RegExp(
  r'''//[^\r\n]*|/\*[\s\S]*?\*/|r?"""[\s\S]*?"""|r?\x27\x27\x27[\s\S]*?\x27\x27\x27|r?"(?:\\.|[^"\\])*"|r?'(?:\\.|[^'\\])*'|[a-zA-Z_$][a-zA-Z0-9_$]*|[^\s]''',
);

const _navigationCalls = {
  'go',
  'goNamed',
  'push',
  'pushTyped',
  'pushOutcome',
  'pushNamed',
  'pushReplacementNamed',
  'pushNamedAndRemoveUntil',
  'replace',
  'replaceNamed',
  'navigate',
  'navigateNamed',
  'namedLocation',
  'open',
  'openNamed',
  'openUri',
  'RouteInformation',
  'parse',
  'tryParse',
};

bool _isString(String token) =>
    token.startsWith('"') ||
    token.startsWith("'") ||
    token.startsWith('r"') ||
    token.startsWith("r'");

String _stringValue(String token) {
  final raw = token.startsWith('r') ? token.substring(1) : token;
  final quoteWidth = raw.startsWith('"""') || raw.startsWith("'''") ? 3 : 1;
  return raw.length < quoteWidth * 2
      ? ''
      : raw.substring(quoteWidth, raw.length - quoteWidth);
}

Set<String> reportProjectReferenceKinds(
  String source, {
  required Set<String> symbols,
  required Set<String> literals,
  required Set<String> routePaths,
  required Set<String> ownedPaths,
}) {
  final tokens = [
    for (final match in _sourceToken.allMatches(source))
      if (!match[0]!.startsWith('//') && !match[0]!.startsWith('/*')) match[0]!,
  ];
  final hits = <String>{};
  for (final (index, token) in tokens.indexed) {
    if (_isString(token)) {
      final value = _stringValue(token);
      if (literals.contains(value) ||
          routePaths.any((path) => _matchesRouteLiteral(path, value))) {
        hits.add('literal');
      }
      if (ownedPaths.any(
        (path) =>
            value.endsWith('/${path.split('/').last}') ||
            value == path.split('/').last,
      )) {
        hits.add('direct_typed');
      }
    } else if (symbols.contains(token)) {
      hits.add('direct_typed');
    }
    if (!_navigationCalls.contains(token)) continue;
    final argumentIndex = _navigationArgument(tokens, index);
    if (argumentIndex == null) continue;
    final argument = tokens[argumentIndex];
    final nextIndex = argumentIndex + 1;
    final literal = _isString(argument);
    final matched =
        symbols.contains(argument) ||
        argument == 'const' &&
            nextIndex < tokens.length &&
            symbols.contains(tokens[nextIndex]);
    if (!matched &&
        (!literal ||
            argument.contains(r'$') && !argument.startsWith('r') ||
            nextIndex < tokens.length && tokens[nextIndex] == '+')) {
      hits.add('dynamic');
    }
  }
  return hits;
}

int? _navigationArgument(List<String> tokens, int method) {
  var index = method + 1;
  if (index >= tokens.length) return null;
  if (tokens[index] == '<') {
    var depth = 0;
    do {
      if (tokens[index] == '<') depth++;
      if (tokens[index] == '>') depth--;
      index++;
    } while (depth > 0 && index < tokens.length && tokens[index] != '(');
  }
  if (index + 1 >= tokens.length || tokens[index] != '(') return null;
  index++;
  if (method >= 2 &&
      tokens[method - 1] == '.' &&
      tokens[method - 2] == 'Navigator') {
    // Static Navigator methods receive BuildContext before the destination.
    var depth = 0;
    while (index < tokens.length) {
      final token = tokens[index++];
      if (depth == 0 && token == ',') break;
      if (depth == 0 && token == ')') return null;
      if (const ['(', '[', '{'].contains(token)) depth++;
      if (const [')', ']', '}'].contains(token)) depth--;
    }
  }
  return index < tokens.length && tokens[index] != ')' ? index : null;
}

bool _matchesRouteLiteral(String path, String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || !uri.path.startsWith('/')) return false;
  final expected = path.split('/');
  final actual = uri.path.split('/');
  return expected.length == actual.length &&
      expected.indexed.every(
        (segment) =>
            segment.$2 == actual[segment.$1] ||
            segment.$2.startsWith(':') && actual[segment.$1].isNotEmpty,
      );
}
