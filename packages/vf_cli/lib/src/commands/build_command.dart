import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../flutter/flutter_launch_environment.dart';
import '../flutter/flutter_launch_plan.dart';
import '../flutter/flutter_process.dart';
import '../flutter/toolchain_probe.dart';

/// Builds one Flutter artifact for the selected VF environment and mode.
final class BuildCommand extends Command<CommandResult> {
  BuildCommand(this.context, {this._execute}) {
    argParser
      ..addOption(
        'env',
        help: 'Environment declared in vf.yaml (project default).',
      )
      ..addOption('flutter', help: 'Selected installed Flutter SDK executable.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.')
      ..addOption('target', abbr: 't', help: 'Dart entry point.')
      ..addFlag('debug', negatable: false, help: 'Build in debug mode.')
      ..addFlag('profile', negatable: false, help: 'Build in profile mode.')
      ..addFlag(
        'release',
        negatable: false,
        help: 'Build in release mode (default).',
      )
      ..addFlag(
        'simulator',
        negatable: false,
        help: 'Build an iOS debug simulator app.',
      )
      ..addFlag(
        'no-codesign',
        negatable: false,
        help: 'Build an unsigned iOS device app.',
      );
  }

  static const mutuallyExclusiveOptions = [
    ['debug', 'profile', 'release'],
  ];

  final CommandContext context;
  final FlutterExecutor? _execute;

  @override
  String get name => 'build';

  @override
  String get description => 'Build one Flutter artifact for a VF environment.';

  @override
  String get invocation =>
      'vf build <apk|appbundle|ios|ipa|web|macos|windows|linux> '
      '[--env <env>] [--debug|--profile|--release]';

  @override
  Future<CommandResult> run() async {
    final arguments = argResults!;
    final machine = context.machineOutput || arguments.flag('json');
    final artifactName = arguments.rest.singleOrNull;
    final artifact = FlutterBuildArtifact.values
        .where((value) => value.name == artifactName)
        .singleOrNull;
    if (artifact == null) {
      return CommandResult.usageError(
        'Choose one artifact. Usage: $invocation',
      );
    }
    final selectedModes = mutuallyExclusiveOptions.single
        .where(arguments.flag)
        .toList();
    if (selectedModes.length > 1) {
      return const CommandResult.usageError(
        'Pass only one of --debug, --profile or --release.',
      );
    }
    final mode = FlutterBuildMode.values.byName(
      selectedModes.singleOrNull ?? 'release',
    );
    if ((artifact == FlutterBuildArtifact.ios ||
                artifact == FlutterBuildArtifact.ipa ||
                artifact == FlutterBuildArtifact.macos) &&
            !Platform.isMacOS ||
        artifact == FlutterBuildArtifact.windows && !Platform.isWindows ||
        artifact == FlutterBuildArtifact.linux && !Platform.isLinux) {
      return CommandResult.failure(
        'The ${artifact.name} artifact requires its matching host platform.',
      );
    }

    try {
      final environment = await FlutterLaunchEnvironment.load(
        context.workingDirectory,
        arguments.option('env'),
      );
      // Preserve existing injected executors as dispatch-only test seams.
      final execute = _execute;
      String executable = 'flutter';
      Iterable<String> prefix = const [];
      if (execute == null) {
        final probe = ToolchainProbe(context);
        final tool = await probe.selectFlutter(arguments.option('flutter'));
        final check = await probe.checkFlutter(tool);
        if (!check.passed) return CommandResult.failure(check.message);
        executable = tool.executable;
        prefix = [
          ...tool.prefix,
          if (tool.sdkRoot != null) '--no-version-check',
        ];
      }
      final plan = FlutterLaunchPlan.build(
        workingDirectory: context.workingDirectory,
        environment: environment,
        artifact: artifact,
        mode: mode,
        targetFile: arguments.option('target'),
        simulator: arguments.flag('simulator'),
        noCodesign: arguments.flag('no-codesign'),
        executable: executable,
        executablePrefix: prefix,
      );
      final before = _artifactSnapshot(
        context.workingDirectory,
        artifact,
        environment,
        mode,
        arguments.flag('simulator'),
      );
      final childExitCode = await (execute ?? runFlutterProcess)(
        plan,
        writeOut: machine ? (_) {} : context.writeOut,
        writeError: machine ? (_) {} : context.writeError,
      );
      final after = _artifactSnapshot(
        context.workingDirectory,
        artifact,
        environment,
        mode,
        arguments.flag('simulator'),
      );
      final fresh =
          after.entries
              .where((entry) => before[entry.key] != entry.value)
              .map((entry) => entry.key)
              .toList()
            ..sort();
      final artifactStatus = execute != null
          ? 'unverified'
          : childExitCode != 0
          ? 'not_checked'
          : !_hasCompleteArtifact(artifact, after)
          ? 'missing'
          : fresh.isNotEmpty
          ? 'changed'
          : 'unchanged';
      final exit = childExitCode == 0 && artifactStatus == 'missing'
          ? 1
          : childExitCode;
      final message = switch (artifactStatus) {
        'missing' => 'Flutter exited successfully but the expected artifact was not found. Check Flutter output and project build settings.',
        'unchanged' => 'Flutter completed; the expected artifact was unchanged, so a fresh output is not verified.',
        'unverified' => 'Injected execution verifies dispatch only; artifact output is unverified.',
        _ when childExitCode != 0 => 'Flutter build failed. Check the selected toolchain and Flutter output.',
        _ => 'Build completed; changed artifact evidence was observed.',
      };
      if (machine) {
        return CommandResult(
          exitCode: exit,
          stdout: jsonEncode({
            'schemaVersion': 1,
            'status': exit == 0 ? 'ok' : 'error',
            'operation': 'build',
            'artifact': artifact.name,
            'environment': environment.name,
            'mode': mode.name,
            'exitCode': exit,
            'childExitCode': childExitCode,
            'artifactStatus': artifactStatus,
            'artifactPaths': artifactStatus == 'changed' ? fresh : <String>[],
            if (exit != 0) 'message': message,
          }),
          stderr: exit != 0 ? message : null,
        );
      }
      if (exit == 0) context.writeOut(message);
      return CommandResult(exitCode: exit, stderr: exit == 0 ? null : message);
    } on FormatException catch (error) {
      return CommandResult.usageError(error.message);
    } on FileSystemException {
      return const CommandResult.failure(
        'Run VF from an accessible generated project directory.',
      );
    } on ProcessException {
      return const CommandResult.failure(
        'Could not start Flutter. Check that the selected Flutter tool is installed and executable.',
      );
    } on TimeoutException {
      return const CommandResult.failure(
        'Flutter timed out. Check that the selected tool is responsive.',
      );
    }
  }
}

// A bounded set of expected output files is compared before and after the child.
// Identical metadata is treated conservatively as unchanged, never fresh.
Map<String, (int, DateTime)> _artifactSnapshot(
  String root,
  FlutterBuildArtifact artifact,
  FlutterLaunchEnvironment environment,
  FlutterBuildMode mode,
  bool simulator,
) {
  final base = switch (artifact) {
    FlutterBuildArtifact.apk => 'build/app/outputs/flutter-apk',
    FlutterBuildArtifact.appbundle => 'build/app/outputs/bundle',
    FlutterBuildArtifact.ios =>
      'build/ios/${simulator ? 'iphonesimulator' : 'iphoneos'}',
    FlutterBuildArtifact.ipa => 'build/ios/ipa',
    FlutterBuildArtifact.web => 'build/web',
    FlutterBuildArtifact.macos => 'build/macos/Build/Products',
    FlutterBuildArtifact.windows => 'build/windows',
    FlutterBuildArtifact.linux => 'build/linux',
  };
  final project = Directory(root).absolute;
  var currentPath = project.path;
  for (final component in base.split('/')) {
    currentPath = '$currentPath${Platform.pathSeparator}$component';
    if (FileSystemEntity.typeSync(currentPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      return {};
    }
  }
  final directory = Directory(currentPath);
  final rootPath = Directory(root).resolveSymbolicLinksSync();
  final canonical = directory.resolveSymbolicLinksSync();
  if (!canonical.startsWith('$rootPath${Platform.pathSeparator}')) return {};
  final result = <String, (int, DateTime)>{};
  final pending = <Directory>[directory];
  var visited = 0;
  while (pending.isNotEmpty && visited < 5000) {
    final current = pending.removeLast();
    for (final entity in current.listSync(followLinks: false)) {
      if (++visited > 5000) break;
      if (entity is Directory) {
        pending.add(entity);
      } else if (entity is File) {
        final relative = entity.absolute.path
            .substring(Directory(root).absolute.path.length + 1)
            .replaceAll(Platform.pathSeparator, '/');
        if (!_isArtifactEvidence(
          relative,
          artifact,
          environment,
          mode,
          simulator,
        )) {
          continue;
        }
        if (FileSystemEntity.typeSync(entity.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final stat = entity.statSync();
        if (stat.type == FileSystemEntityType.file && stat.size > 0) {
          result[relative] = (stat.size, stat.modified);
        }
      }
    }
  }
  if (visited > 5000 || pending.isNotEmpty) {
    throw const FormatException(
      'Artifact evidence exceeds the scan limit. Check the build output directory.',
    );
  }
  return result;
}

bool _hasCompleteArtifact(
  FlutterBuildArtifact artifact,
  Map<String, (int, DateTime)> files,
) {
  if (artifact == FlutterBuildArtifact.web) {
    return files.containsKey('build/web/index.html') &&
        files.containsKey('build/web/main.dart.js');
  }
  return files.isNotEmpty;
}

bool _isArtifactEvidence(
  String path,
  FlutterBuildArtifact artifact,
  FlutterLaunchEnvironment environment,
  FlutterBuildMode mode,
  bool simulator,
) {
  final parts = path.split('/');
  final filename = parts.last;
  final flavor = environment.androidFlavor.toLowerCase();
  return switch (artifact) {
    FlutterBuildArtifact.apk => filename == 'app-$flavor-${mode.name}.apk',
    FlutterBuildArtifact.appbundle =>
      parts.length >= 2 &&
          parts[parts.length - 2].toLowerCase() == '$flavor${mode.name}' &&
          filename.endsWith('-${mode.name}.aab'),
    FlutterBuildArtifact.ios => path.endsWith('/Runner.app/Info.plist'),
    FlutterBuildArtifact.ipa => parts.length == 4 && filename.endsWith('.ipa'),
    FlutterBuildArtifact.web =>
      path == 'build/web/index.html' || path == 'build/web/main.dart.js',
    FlutterBuildArtifact.macos =>
      path.contains(
            '/${mode.name[0].toUpperCase()}${mode.name.substring(1)}/',
          ) &&
          path.endsWith('.app/Contents/Info.plist'),
    FlutterBuildArtifact.windows =>
      path.contains(
            '/runner/${mode.name[0].toUpperCase()}${mode.name.substring(1)}/',
          ) &&
          filename.toLowerCase().endsWith('.exe'),
    FlutterBuildArtifact.linux =>
      path.contains('/${mode.name}/bundle/') &&
          parts.length >= 2 &&
          parts[parts.length - 2] == 'bundle' &&
          !filename.contains('.'),
  };
}
