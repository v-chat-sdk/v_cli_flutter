import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if ((args.length != 4 && args.length != 8) ||
      args[0] != '--ide' ||
      args[2] != '--out' ||
      !const {'intellij', 'vscode', 'make'}.contains(args[1]) ||
      (args.length == 8 &&
          (args[4] != '--watch' ||
              args[6] != '--target' ||
              !const {'web', 'ios', 'android', 'macos'}.contains(args[7])))) {
    stderr.writeln(
      'Usage: ide_workflows.dart --ide intellij|vscode|make --out <new-directory> '
      '[--watch <environment> --target <target>]',
    );
    exitCode = 64;
    return;
  }
  final root = Platform.environment['VF_PROJECT'];
  final executable = Platform.environment['VF_BINARY'];
  final out = Directory(args[3]);
  if (out.existsSync()) {
    exitCode = 64;
    return;
  }
  await out.create(recursive: true);
  final entries = switch (args[1]) {
    'vscode' => ['.vscode/launch.json', '.vscode/tasks.json'],
    'intellij' => [
      '.run/Development.run.xml',
      '.run/Staging.run.xml',
      '.run/Production.run.xml',
    ],
    _ => ['Makefile'],
  };
  final available =
      root != null && entries.every((file) => File('$root/$file').existsSync());
  final result = <String, Object?>{
    'schemaVersion': 1,
    'id': 'ide.${args[1]}',
    'runner': Platform.operatingSystem,
    'generatedEntriesPresent': available,
    'entries': entries,
    'status': 'blocked',
    'reason': available
        ? 'Attach the selected IDE or Make launch and supply its observed runtime and shutdown.'
        : 'Supply the independently generated and resolved VF_PROJECT.',
  };
  exitCode = 78;
  if (args.length == 8 &&
      available &&
      executable != null &&
      File(executable).isAbsolute &&
      File(executable).existsSync()) {
    final environment = args[5];
    final target = args[7];
    result.addAll({
      'environment': environment,
      'target': target,
      'mode': 'debug',
    });
    try {
      final registry = Directory.fromUri(
        Directory(root).uri.resolve('.vf/sessions/'),
      );
      final baseline = await _sessionFiles(registry);
      final active = await _selectedSessions(
        executable,
        root,
        environment,
        target,
      );
      if (active.isNotEmpty) {
        result['reason'] =
            'Stop existing matching sessions before observing a new launch.';
      } else {
        stdout.writeln('Launch the selected $environment $target entry now.');
        final session = await _waitFor(const Duration(seconds: 90), () async {
          final rows = await _selectedSessions(
            executable,
            root,
            environment,
            target,
          );
          if (rows.length > 1) {
            throw StateError('More than one matching session appeared.');
          }
          return rows.singleOrNull;
        });
        if (session == null) {
          result['reason'] =
              'The selected launch did not publish an exact session.';
        } else {
          final identity = session['identity'] as Map<String, Object?>;
          final sessionId = identity['sessionId'] as String;
          final retained = await _sessionFiles(registry);
          if (retained.difference(baseline).length != 1) {
            throw StateError('Expected one new host-owned session descriptor.');
          }
          final snapshot = await _json(executable, root, [
            'inspect',
            'vf.router',
            '--session',
            sessionId,
            '--json',
          ]);
          final observed = snapshot['identity'] as Map<String, Object?>;
          if (identity.entries.any(
            (entry) => observed[entry.key] != entry.value,
          )) {
            throw StateError(
              'The live snapshot belongs to a different launch.',
            );
          }
          await File('${out.path}/router.json')
              .writeAsString('${jsonEncode(snapshot)}\n');
          result['identity'] = identity;
          stdout.writeln(
            'Inspected the active session. Stop it from the same launcher.',
          );
          final stopped = await _waitFor(
            const Duration(seconds: 120),
            () async {
              final rows = await _selectedSessions(
                executable,
                root,
                environment,
                target,
              );
              final descriptors = await _sessionFiles(registry);
              return rows.isEmpty &&
                      baseline.length == descriptors.length &&
                      baseline.containsAll(descriptors)
                  ? true
                  : null;
            },
          );
          if (stopped == true) {
            result.remove('reason');
            result.addAll({'status': 'pass', 'liveSessionRemoved': true});
            exitCode = 0;
          } else {
            result['reason'] =
                'The selected launch did not settle and remove its session.';
          }
        }
      }
    } on Object catch (error) {
      result.addAll({'status': 'fail', 'reason': error.toString()});
      exitCode = 1;
    }
  }
  await File('${out.path}/case.json').writeAsString('${jsonEncode(result)}\n');
}

Future<Set<String>> _sessionFiles(Directory registry) async =>
    !await registry.exists()
    ? const {}
    : await registry
          .list(followLinks: false)
          .where((item) => item is File && item.path.endsWith('.json'))
          .map((file) => file.path)
          .toSet();

Future<List<Map<String, Object?>>> _selectedSessions(
  String executable,
  String root,
  String environment,
  String target,
) async {
  final result = await _json(executable, root, [
    'inspect',
    '--list',
    '--env',
    environment,
    '--json',
  ]);
  final sessions = (result['sessions'] as List<Object?>)
      .cast<Map<String, Object?>>();
  return sessions.where((session) {
    final identity = session['identity'] as Map<String, Object?>;
    return session['target'] == target &&
        identity['environment'] == environment &&
        identity['buildMode'] == 'debug';
  }).toList();
}

Future<Map<String, Object?>> _json(
  String executable,
  String root,
  List<String> args,
) async {
  final run = await Process.run(executable, args, workingDirectory: root);
  if (run.exitCode != 0) {
    throw StateError('The selected CLI inspection command failed.');
  }
  return jsonDecode(run.stdout as String) as Map<String, Object?>;
}

Future<T?> _waitFor<T>(Duration budget, Future<T?> Function() read) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < budget) {
    final result = await read();
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return null;
}
