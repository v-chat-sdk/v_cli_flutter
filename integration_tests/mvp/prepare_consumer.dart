import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    stderr.writeln(
      'Usage: dart run integration_tests/mvp/prepare_consumer.dart '
      '<installed-vf-path> <existing-outside-workspace-parent>\n'
      '   or: dart run integration_tests/mvp/prepare_consumer.dart '
      '--add-inspection-probe <outside-workspace-consumer>\n'
      '   or: dart run integration_tests/mvp/prepare_consumer.dart '
      '--add-acceptance-flow <outside-workspace-consumer>',
    );
    exitCode = 64;
    return;
  }

  try {
    exitCode = await switch (arguments[0]) {
      '--add-inspection-probe' => _installOverlay(arguments[1], const {
        'inspection_probe.dart': 'lib/inspection_probe.dart',
      }),
      '--add-acceptance-flow' => _installOverlay(arguments[1], {
        for (final name in const [
          'acceptance_main.dart',
          'acceptance_app.dart',
          'acceptance_flow.dart',
          'acceptance_home.dart',
          'acceptance_detail.dart',
          'acceptance_controller.dart',
        ])
          name: 'lib/$name',
        for (final path in const [
          'test/acceptance_flow_test.dart',
          'test/acceptance_test_actions.dart',
          'test/acceptance_test_transport.dart',
          'integration_test/acceptance_flow_test.dart',
        ])
          path: path,
      }),
      _ => _prepare(arguments[0], arguments[1]),
    };
  } on FileSystemException catch (error) {
    stderr.writeln('Cannot prepare the acceptance consumer: ${error.message}.');
    exitCode = 1;
  } on ProcessException catch (error) {
    stderr.writeln(
      'Cannot launch the installed vf executable: ${error.message}.',
    );
    exitCode = 1;
  }
}

Future<int> _prepare(String executable, String parentPath) async {
  final vf = File(executable).resolveSymbolicLinksSync();
  final parent = _outsideCheckout(parentPath);
  if (parent == null) {
    stderr.writeln('Choose an acceptance parent outside the VF checkout.');
    return 1;
  }

  const name = 'vf_acceptance';
  final project = Directory.fromUri(parent.uri.resolve('$name/'));
  if (await FileSystemEntity.type(project.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    stderr.writeln(
      'The acceptance destination already exists: ${project.path}',
    );
    return 1;
  }

  final child = await Process.start(
    vf,
    ['create', name],
    workingDirectory: parent.path,
    mode: ProcessStartMode.inheritStdio,
  );
  final result = await child.exitCode;
  if (result != 0) return result;
  if (!await File.fromUri(project.uri.resolve('pubspec.yaml')).exists()) {
    stderr.writeln(
      'vf reported success without creating the acceptance project.',
    );
    return 1;
  }

  stdout.writeln('Acceptance consumer: ${project.path}');
  return 0;
}

Directory? _outsideCheckout(String path) {
  final folder = Directory(Directory(path).resolveSymbolicLinksSync());
  final script = File.fromUri(Platform.script);
  final workspace = Directory(
    script.parent.parent.parent.resolveSymbolicLinksSync(),
  );
  return folder.uri.toString().startsWith(workspace.uri.toString())
      ? null
      : folder;
}

Future<int> _installOverlay(String path, Map<String, String> templates) async {
  final project = _outsideCheckout(path);
  if (project == null ||
      !await File.fromUri(project.uri.resolve('vf.yaml')).exists() ||
      !await File.fromUri(project.uri.resolve('lib/main.dart')).exists()) {
    stderr.writeln(
      'Select a generated acceptance consumer outside this checkout.',
    );
    return 1;
  }
  final additions = <(File, String)>[];
  for (final MapEntry(key: source, value: target) in templates.entries) {
    final output = File.fromUri(project.uri.resolve(target));
    final directory = await FileSystemEntity.type(
      output.parent.path,
      followLinks: false,
    );
    if (directory != FileSystemEntityType.directory &&
        directory != FileSystemEntityType.notFound) {
      stderr.writeln('Use a regular project directory for $target.');
      return 1;
    }
    final content = await File.fromUri(
      Platform.script.resolve('$source.template'),
    ).readAsString();
    final type = await FileSystemEntity.type(output.path, followLinks: false);
    if (type == FileSystemEntityType.file &&
        await output.readAsString() == content) {
      continue;
    }
    if (type != FileSystemEntityType.notFound) {
      stderr.writeln(
        'The fixture path already contains other content: $target.',
      );
      return 1;
    }
    additions.add((output, content));
  }

  final created = <File>[];
  try {
    for (final (file, content) in additions) {
      await file.parent.create(recursive: true);
      await file.create(exclusive: true);
      created.add(file);
      await file.writeAsString(content, flush: true);
    }
  } on FileSystemException {
    for (final file in created.reversed) {
      try {
        await file.delete();
      } on FileSystemException {
        stderr.writeln(
          'Could not roll back ${file.path}. Check it before retrying.',
        );
      }
    }
    rethrow;
  }
  stdout.writeln(
    'Installed ${created.length} fixture files in ${project.path}.',
  );
  return 0;
}
