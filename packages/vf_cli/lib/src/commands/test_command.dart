import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:yaml/yaml.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../flutter/flutter_launch_environment.dart';
import '../flutter/flutter_launch_plan.dart';
import '../flutter/flutter_process.dart';
import '../flutter/toolchain_probe.dart';

/// Runs one local test selection without resolving packages or selecting a device.
typedef TestWorkflowExecutor = Future<int> Function(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required void Function(String) writeOut,
  required void Function(String) writeError,
});

/// Delegates host tests or an explicitly selected native integration test.
final class TestCommand extends Command<CommandResult> {
  TestCommand(this.context, {TestWorkflowExecutor? execute})
    : _execute = execute ?? runWorkflowProcess {
    argParser
      ..addOption('env', help: 'Selected VF environment.')
      ..addOption('name', help: 'Literal test name regular expression.')
      ..addOption('tags', help: 'Literal test tag expression.')
      ..addFlag(
        'integration',
        negatable: false,
        help: 'Run native integration tests.',
      )
      ..addOption('device', help: 'Exact supported native Flutter device ID.')
      ..addOption('flutter', help: 'Selected Flutter executable.');
  }

  final CommandContext context;
  final TestWorkflowExecutor _execute;

  @override
  String get name => 'test';

  @override
  String get description => 'Run scoped Dart or Flutter tests.';

  @override
  String get invocation =>
      'vf test [<path>] [--env <id>] [--name <pattern> | --tags <expr>] [--integration --device <id>]';

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final integration = args.flag('integration');
    final device = args.option('device');
    final filter = args.option('name');
    final tags = args.option('tags');
    if (args.rest.length > 1 || (filter != null && tags != null)) {
      return CommandResult.usageError(
        'Supply at most one test path and either --name or --tags. Usage: $invocation',
      );
    }
    if ((filter != null && filter.isEmpty) || (tags != null && tags.isEmpty)) {
      return const CommandResult.usageError('Test filters cannot be empty.');
    }
    if (integration != (device != null) ||
        (device != null && !isExplicitFlutterDeviceId(device))) {
      return const CommandResult.usageError(
        'Use --integration with one exact native --device ID; host tests do not select a device.',
      );
    }
    try {
      final root = await Directory(context.workingDirectory)
          .resolveSymbolicLinks();
      final pubspec = await _readPubspec(root);
      final flutter = _usesFlutter(pubspec);
      if (!flutter && (integration || args.option('flutter') != null)) {
        throw const FormatException(
          'This is a Dart project. --integration and --flutter require a Flutter project.',
        );
      }
      if (!flutter && args.option('env') != null) {
        throw const FormatException(
          '--env is not supported for pure Dart tests.',
        );
      }
      if (integration &&
          !_hasFlutterSdkDependency(pubspec, 'integration_test')) {
        throw const FormatException(
          'Declare integration_test with sdk: flutter before running native integration tests.',
        );
      }
      final target = args.rest.isEmpty
          ? (integration ? 'integration_test' : 'test')
          : args.rest.single;
      await _validateTestTarget(root, target, integration: integration);
      final configuration = await _packageConfiguration(root, pubspec['name']);
      FlutterLaunchEnvironment? environment;
      if (flutter &&
          (args.option('env') != null ||
              await File('$root${Platform.pathSeparator}vf.yaml').exists())) {
        environment = await FlutterLaunchEnvironment.load(
          root,
          args.option('env'),
        );
      }
      final toolchain = ToolchainProbe(context);
      final String executable;
      final List<String> command;
      String? nativeFlavor;
      if (flutter) {
        final tool = await toolchain.selectFlutter(args.option('flutter'));
        final check = await toolchain.checkFlutter(tool);
        if (!check.passed) return CommandResult.failure(check.message);
        executable = tool.executable;
        command = [
          ...tool.prefix,
          if (tool.sdkRoot != null) '--no-version-check',
          'test',
          '--no-pub',
        ];
        if (integration) {
          final discovery = await context.runProcess(
            executable,
            [
              ...tool.prefix,
              if (tool.sdkRoot != null) '--no-version-check',
              'devices',
              '--machine',
            ],
            workingDirectory: root,
            timeout: const Duration(seconds: 30),
          );
          if (discovery.exitCode != 0) {
            return CommandResult(
              exitCode: discovery.exitCode,
              stderr: 'Flutter device discovery failed. Check the selected device and Flutter SDK.',
            );
          }
          final targetPlatform = _nativePlatform(discovery.stdout, device!);
          if (environment != null) {
            final targetId = VfTarget.tryParse(targetPlatform);
            if (environment.declaredTargets != null &&
                !environment.declaredTargets!.contains(targetId)) {
              throw FormatException(
                'Declare $targetPlatform in app.platforms before running integration tests.',
              );
            }
            final flavor = targetPlatform == 'android'
                ? environment.androidFlavor
                : environment.iosScheme;
            if (flavor.isNotEmpty) {
              nativeFlavor = flavor;
              command.addAll(['--flavor', flavor]);
            }
          }
          command.addAll(['--device-id', device]);
        }
        if (environment != null) {
          command.addAll(
            {...environment.defines, 'VF_NATIVE_FLAVOR': ?nativeFlavor}.entries
                .map((entry) => '--dart-define=${entry.key}=${entry.value}'),
          );
        }
      } else {
        executable = await toolchain.selectDart();
        final check = await toolchain.checkDart(executable);
        if (!check.passed) return CommandResult.failure(check.message);
        final testScript = await _dartTestScript(configuration);
        command = [
          '--packages=${configuration.path}',
          testScript,
          '--platform',
          'vm',
        ];
      }
      if (filter != null) command.add('--name=$filter');
      if (tags != null) command.add('--tags=$tags');
      if (context.machineOutput) command.addAll(['--reporter', 'json']);
      command.add(target);

      // Counts are accepted only from a complete, bounded stock JSON stream.
      var valid = true;
      var finished = false;
      var reporterStarted = false;
      var allSuites = false;
      bool? success;
      final started = <int>{};
      final results =
          <int, ({String result, bool hidden, bool skipped, bool lateError})>{};
      void onOutput(String line) {
        if (!context.machineOutput) {
          context.writeOut(line);
          return;
        }
        context.writeError(line);
        try {
          final event = jsonDecode(line);
          if (event is! Map<String, dynamic>) {
            valid = false;
            return;
          }
          if (finished ||
              event['type'] is! String ||
              event['time'] is! int ||
              (event['time'] as int) < 0 ||
              (!reporterStarted && event['type'] != 'start')) {
            valid = false;
            return;
          }
          switch (event['type']) {
            case 'start':
              final runner = event['runnerVersion'];
              if (reporterStarted ||
                  event['protocolVersion'] != '0.1.1' ||
                  event['pid'] is! int ||
                  (event['pid'] as int) <= 0 ||
                  (!event.containsKey('runnerVersion') ||
                      (runner != null && runner is! String))) {
                valid = false;
                return;
              }
              reporterStarted = true;
            case 'allSuites':
              if (allSuites ||
                  event['count'] is! int ||
                  (event['count'] as int) < 0) {
                valid = false;
                return;
              }
              allSuites = true;
            case 'testStart':
              final test = event['test'];
              final id = test is Map ? test['id'] : null;
              if (id is! int || started.length >= 10000 || !started.add(id)) {
                valid = false;
              }
            case 'testDone':
              final id = event['testID'];
              final result = event['result'];
              final hidden = event['hidden'];
              final skipped = event['skipped'];
              if (id is! int ||
                  result is! String ||
                  !{'success', 'failure', 'error'}.contains(result) ||
                  !started.contains(id) ||
                  hidden is! bool ||
                  skipped is! bool ||
                  results.containsKey(id) ||
                  results.length >= 10000) {
                valid = false;
                return;
              }
              results[id] = (
                result: result,
                hidden: hidden,
                skipped: skipped,
                lateError: false,
              );
            case 'error':
              final id = event['testID'];
              if (id is! int || !started.contains(id)) {
                valid = false;
                return;
              }
              final prior = results[id];
              if (prior != null) {
                results[id] = (
                  result: prior.result,
                  hidden: prior.hidden,
                  skipped: prior.skipped,
                  lateError: true,
                );
              }
            case 'done':
              if (finished || event['success'] is! bool) {
                valid = false;
                return;
              }
              finished = true;
              success = event['success'] as bool;
          }
        } on FormatException {
          valid = false;
        }
      }

      final exitCode = await _execute(
        executable,
        command,
        workingDirectory: root,
        writeOut: onOutput,
        writeError: context.writeError,
      );
      if (!context.machineOutput) return CommandResult(exitCode: exitCode);
      final countsAvailable =
          valid &&
          reporterStarted &&
          allSuites &&
          exitCode != 130 &&
          exitCode != -2 &&
          finished &&
          started.length == results.length &&
          success == (exitCode == 0);
      final visible = results.values.where(
        (result) => !result.hidden || result.lateError,
      );
      final counts = countsAvailable
          ? {
              'passed': visible
                  .where(
                    (r) => !r.skipped && !r.lateError && r.result == 'success',
                  )
                  .length,
              'failed': visible
                  .where((r) => r.lateError || r.result != 'success')
                  .length,
              'skipped': visible
                  .where(
                    (r) => r.skipped && !r.lateError && r.result == 'success',
                  )
                  .length,
            }
          : null;
      return CommandResult(
        exitCode: exitCode,
        stdout: jsonEncode({
          'schemaVersion': 1,
          'status': exitCode == 0
              ? 'ok'
              : (exitCode == 130 || exitCode == -2 ? 'cancelled' : 'error'),
          'operation': 'test',
          'tool': flutter ? 'flutter' : 'dart',
          'kind': integration ? 'integration' : 'unit_widget',
          'exitCode': exitCode,
          'path': target,
          if (environment != null) 'environment': environment.name,
          'deviceId': ?device,
          'countEvidence': countsAvailable
              ? 'stock_json_reporter'
              : 'unavailable',
          'counts': ?counts,
        }),
      );
    } on FormatException catch (error) {
      return CommandResult.usageError(error.message);
    } on FileSystemException {
      return const CommandResult.failure(
        'Cannot read the project or selected test target. Check permissions and resolve dependencies offline.',
      );
    } on ProcessException {
      return const CommandResult.failure(
        'Could not start the selected test tool. Check the installed SDK.',
      );
    } on TimeoutException {
      return const CommandResult.failure('Tool or device discovery timed out.');
    }
  }
}

Future<YamlMap> _readPubspec(String root) async {
  final source = await File('$root${Platform.pathSeparator}pubspec.yaml')
      .readAsString();
  final Object? doc;
  try {
    doc = loadYaml(source);
  } on YamlException {
    throw const FormatException('Correct pubspec.yaml before running tests.');
  }
  if (doc is! YamlMap || doc['name'] is! String) {
    throw const FormatException(
      'Run tests from a Dart or Flutter package root with a valid pubspec.yaml.',
    );
  }
  return doc;
}

bool _hasFlutterSdkDependency(YamlMap spec, String dependency) =>
    ['dependencies', 'dev_dependencies'].any((section) {
      final dependencies = spec[section];
      final value = dependencies is YamlMap ? dependencies[dependency] : null;
      return value is YamlMap && value['sdk'] == 'flutter';
    });

bool _usesFlutter(YamlMap spec) =>
    ['dependencies', 'dev_dependencies'].any((section) {
      final dependencies = spec[section];
      return dependencies is YamlMap &&
          dependencies.values.any(
            (value) => value is YamlMap && value['sdk'] == 'flutter',
          );
    });

Future<void> _validateTestTarget(
  String root,
  String target, {
  required bool integration,
}) async {
  final parts = target.split('/');
  final scope = integration ? 'integration_test' : 'test';
  if (parts.isEmpty ||
      parts.first != scope ||
      parts.any(
        (part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.startsWith('-') ||
            part.contains('\\') ||
            RegExp(r'[?#%]').hasMatch(part) ||
            (Platform.isWindows && _ambiguousWindowsTestSegment(part)) ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(part),
      )) {
    throw FormatException(
      'Use a direct relative path under $scope/ without aliases or links.',
    );
  }
  var path = root;
  for (final part in parts) {
    final directory = Directory(path);
    var exact = false;
    await for (final entry in directory.list(followLinks: false)) {
      final name = entry.path.substring(
        entry.path.lastIndexOf(Platform.pathSeparator) + 1,
      );
      if (name == part) {
        exact = true;
        break;
      }
    }
    if (!exact) {
      throw const FormatException(
        'Use the exact on-disk spelling of every test path component.',
      );
    }
    path = '$path${Platform.pathSeparator}$part';
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link ||
        type == FileSystemEntityType.notFound) {
      throw FormatException(
        'The test path must exist without symbolic links under $scope/.',
      );
    }
  }
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.file) {
    if (!path.endsWith('_test.dart')) {
      throw const FormatException(
        'Select a Dart test file ending in _test.dart.',
      );
    }
    await File(path).openRead(0, 1).drain<void>();
  } else if (type == FileSystemEntityType.directory) {
    await for (final entity in Directory(
      path,
    ).list(recursive: true, followLinks: false)) {
      if (await FileSystemEntity.type(entity.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FormatException(
          'Remove symbolic links from the selected test directory.',
        );
      }
    }
  } else {
    throw const FormatException('Select a readable test file or directory.');
  }
}

bool _ambiguousWindowsTestSegment(String part) {
  if (part.endsWith('.') ||
      part.endsWith(' ') ||
      RegExp(r'[<>:"|?*]').hasMatch(part)) {
    return true;
  }
  final base = part.split('.').first.toUpperCase();
  return RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$').hasMatch(base);
}

Future<File> _packageConfiguration(String root, Object? name) async {
  var dir = Directory(root);
  while (true) {
    final file = File.fromUri(
      dir.uri.resolve('.dart_tool/package_config.json'),
    );
    if (await file.exists()) {
      final doc = jsonDecode(await file.readAsString());
      if (doc is Map && doc['packages'] is List) {
        for (final row in doc['packages'] as List) {
          if (row is Map && row['name'] == name && row['rootUri'] is String) {
            final uri = file.uri.resolve(row['rootUri'] as String);
            if (uri.scheme == 'file' &&
                await Directory.fromUri(uri).resolveSymbolicLinks() == root) {
              return file;
            }
          }
        }
      }
    }
    if (dir.parent.path == dir.path) break;
    dir = dir.parent;
  }
  throw const FormatException(
    'No resolved package configuration for this project. Resolve dependencies before running tests.',
  );
}

Future<String> _dartTestScript(File configuration) async {
  final doc = jsonDecode(await configuration.readAsString()) as Map;
  for (final row in doc['packages'] as List) {
    if (row is Map && row['name'] == 'test' && row['rootUri'] is String) {
      final rootUri = configuration.uri.resolve(row['rootUri'] as String);
      if (rootUri.scheme == 'file') {
        final script = File.fromUri(
          Directory.fromUri(rootUri).uri.resolve('bin/test.dart'),
        );
        if (await script.exists()) return script.path;
      }
    }
  }
  throw const FormatException(
    'Add package:test and resolve dependencies before running Dart tests.',
  );
}

String _nativePlatform(String output, String id) {
  final Object? doc;
  try {
    doc = jsonDecode(output);
  } on FormatException {
    throw const FormatException('Flutter returned an unreadable device list.');
  }
  if (doc is! List) {
    throw const FormatException('Flutter returned an unreadable device list.');
  }
  final matches = doc
      .whereType<Map>()
      .where((device) => device['id'] == id)
      .toList();
  if (matches.length != 1 ||
      matches.single['isSupported'] != true ||
      matches.single['emulator'] != false) {
    throw const FormatException(
      'Select one exact supported physical native device from flutter devices --machine.',
    );
  }
  final platform = matches.single['targetPlatform'];
  if (platform is String &&
      (platform == 'android' || platform.startsWith('android-'))) {
    return 'android';
  }
  if (platform == 'ios') return 'ios';
  throw const FormatException(
    'Integration tests require a supported Android or iOS device.',
  );
}
