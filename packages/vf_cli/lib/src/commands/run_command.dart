import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../flutter/flutter_launch_environment.dart';
import '../flutter/flutter_launch_plan.dart';
import '../flutter/flutter_machine_event.dart';
import '../flutter/toolchain_probe.dart';
import '../flutter/flutter_process.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_protocol.dart';
import '../inspection/session_publisher.dart';
import '../inspection/session_store.dart';
import 'run_log_capture.dart';

/// Runs one selected device using the requested VF environment.
final class RunCommand extends Command<CommandResult> {
  RunCommand(this.context, {this._execute}) {
    argParser
      ..addFlag(
        'jsonl',
        negatable: false,
        help: 'Stream structured run events as JSON Lines.',
      )
      ..addOption(
        'flutter',
        help: 'Path to the Flutter executable or SDK root.',
      )
      ..addOption(
        'device',
        abbr: 'd',
        help: 'Exact ID from flutter devices --machine, or web-server.',
      )
      ..addFlag(
        'debug',
        negatable: false,
        help: 'Run in debug mode (the default).',
      )
      ..addFlag(
        'pub',
        defaultsTo: true,
        help: 'Resolve Flutter dependencies before launch.',
      )
      ..addFlag(
        'web-resources-cdn',
        defaultsTo: true,
        help: 'Allow Flutter to use Web engine resources from its CDN.',
      )
      ..addOption(
        'target',
        abbr: 't',
        help: 'Dart entry point. Flutter defaults to lib/main.dart.',
      )
      ..addOption(
        'web-hostname',
        help: 'Loopback Web host. Defaults to 127.0.0.1.',
      )
      ..addOption(
        'web-port',
        help: 'Local Web port. Defaults to the environment port.',
      );
  }

  final CommandContext context;
  final FlutterExecutor? _execute;

  @override
  String get name => 'run';

  @override
  String get description =>
      'Run a VF environment on one discovered device or local Web origin.';

  @override
  String get invocation => 'vf run [<env>] --device <id|web-server> [--debug]';

  @override
  Future<CommandResult> run() async {
    final arguments = argResults!;
    final device = arguments.option('device');
    if (arguments.rest.length > 1) {
      return CommandResult.usageError(
        'Expected at most one environment. Usage: $invocation',
      );
    }
    if (device == null || !isExplicitFlutterDeviceId(device)) {
      return const CommandResult.usageError(
        'Pass --device with one exact ID from flutter devices --machine, or use --device web-server.',
      );
    }
    final web = device == FlutterLaunchPlan.webServerDeviceId;
    final webResourcesCdn = arguments.flag('web-resources-cdn');
    if (!web && !webResourcesCdn) {
      return const CommandResult.usageError(
        '--no-web-resources-cdn requires --device web-server.',
      );
    }
    final hostname = arguments.option('web-hostname');
    final portText = arguments.option('web-port');
    final port = portText == null ? null : int.tryParse(portText, radix: 10);
    if (!web && (hostname != null || portText != null)) {
      return const CommandResult.usageError(
        'Web host and port require --device web-server.',
      );
    }
    if (portText != null && port == null) {
      return const CommandResult.usageError(
        '--web-port must be an integer from 1024 to 65535.',
      );
    }

    try {
      final environment = await FlutterLaunchEnvironment.load(
        context.workingDirectory,
        arguments.rest.isEmpty ? null : arguments.rest.single,
      );
      final probe = ToolchainProbe(context);
      final tool = await probe.selectFlutter(arguments.option('flutter'));
      final check = await probe.checkFlutter(tool);
      if (!check.passed) return CommandResult.failure(check.message);
      final prefix = [...tool.prefix, '--no-version-check'];
      final FlutterLaunchTarget target;
      if (web) {
        target = FlutterLaunchTarget.web;
      } else {
        final devices = await context.runProcess(
          tool.executable,
          [...prefix, 'devices', '--machine'],
          workingDirectory: context.workingDirectory,
          timeout: const Duration(seconds: 30),
        );
        if (devices.exitCode != 0) {
          return CommandResult(
            exitCode: devices.exitCode,
            stderr: 'Flutter device discovery failed. Run flutter doctor and check the device connection.',
          );
        }
        target = _nativeTarget(devices.stdout, device);
      }

      final plan = FlutterLaunchPlan.run(
        workingDirectory: context.workingDirectory,
        environment: environment,
        target: target,
        deviceId: device,
        targetFile: arguments.option('target'),
        webHostname: hostname,
        webPort: port,
        runPub: arguments.flag('pub'),
        webResourcesCdn: webResourcesCdn,
        executable: tool.executable,
        executablePrefix: prefix,
      );
      final result = await _launch(plan, environment);
      return CommandResult(
        exitCode: result,
        stdout: context.machineOutput
            ? jsonEncode({
                'deviceId': device,
                'environment': environment.name,
                'mode': 'debug',
                'exitCode': result,
              })
            : null,
      );
    } on FormatException catch (error) {
      return CommandResult.usageError(error.message);
    } on FileSystemException {
      return const CommandResult.failure(
        'Run VF from an accessible generated project directory.',
      );
    } on ProcessException {
      return const CommandResult.failure(
        'Could not start Flutter. Check that flutter is on PATH and executable.',
      );
    } on TimeoutException {
      return const CommandResult.failure(
        'Flutter timed out. Check that Flutter and the selected device are responsive.',
      );
    }
  }

  Future<int> _launch(
    FlutterLaunchPlan plan,
    FlutterLaunchEnvironment environment,
  ) async {
    final execute = _execute;
    final machine = context.machineOutput;
    void discard(String _) {}
    final childOut = machine ? discard : context.writeOut;
    final childError = machine ? discard : context.writeError;
    var appStarted = false;
    var readyEmitted = false;
    Uri? webUrl;

    void emit(String event, {Uri? origin}) {
      if (!machine) return;
      context.writeOut(
        jsonEncode({
          'schemaVersion': 1,
          'type': 'event',
          'operation': 'run',
          'event': event,
          'deviceId': plan.deviceId,
          'environment': environment.name,
          'target': plan.target.name,
          if (origin != null) 'webOrigin': origin.toString(),
        }),
      );
    }

    void publicEvent(FlutterMachineEvent event) {
      switch (event.kind) {
        case FlutterMachineEventKind.start:
          emit('started');
        case FlutterMachineEventKind.started:
          appStarted = true;
        case FlutterMachineEventKind.webLaunchUrl:
          webUrl = event.webUrl;
        case FlutterMachineEventKind.stop:
          emit('stopped');
        case FlutterMachineEventKind.debugPort:
          break;
      }
      if (!readyEmitted &&
          appStarted &&
          (plan.webOrigin == null || webUrl != null)) {
        readyEmitted = true;
        emit('ready', origin: webUrl);
      }
    }

    final inspectionRequested =
        switch (environment.defines['VF_DEBUG_INSPECTION']) {
          'true' => true,
          'false' => false,
          _ => environment.name == 'dev' || environment.name == 'staging',
        };
    if (execute != null) {
      return execute(plan, writeOut: childOut, writeError: childError);
    }
    if (!inspectionRequested) {
      return runFlutterProcess(
        plan,
        writeOut: childOut,
        writeError: childError,
        onEvent: publicEvent,
      );
    }

    final String appId;
    try {
      appId = await loadProjectAppId(plan.workingDirectory);
    } on InspectionException catch (error) {
      if (!machine) _reportInspectionError(error);
      return runFlutterProcess(
        plan,
        writeOut: childOut,
        writeError: childError,
        onEvent: publicEvent,
      );
    }

    final store = SessionStore(projectRoot: plan.workingDirectory);
    final capture = RunLogCapture(store: store, writeStatus: childOut);
    final publisher = SessionPublisher(
      plan: plan,
      appId: appId,
      store: store,
      attachmentTimeout: const Duration(seconds: 75),
      onError: machine ? (_) {} : _reportInspectionError,
      onPublished: capture.attach,
    );
    childOut(
      'VF logs disconnected for $appId (${environment.name}). '
      'Waiting for an authorized runtime.',
    );

    var interrupted = true;
    try {
      final result = await runFlutterProcess(
        plan,
        writeOut: childOut,
        writeError: childError,
        onEvent: (event) {
          publisher.onMachineEvent(event);
          publicEvent(event);
        },
      );
      interrupted = result != 0 && result != -2 && result != 130;
      return result;
    } finally {
      try {
        await capture.close(interrupted: interrupted);
      } finally {
        await _closePublisher(publisher, machine: machine);
      }
    }
  }

  Future<void> _closePublisher(
    SessionPublisher publisher, {
    required bool machine,
  }) async {
    try {
      await publisher.close();
    } on InspectionException catch (error) {
      if (!machine) _reportInspectionError(error);
    } on FileSystemException {
      if (!machine) {
        context.writeError('VF inspection could not remove its local session.');
      }
    }
  }

  void _reportInspectionError(InspectionException error) {
    context.writeError('VF inspection: ${error.message}');
  }
}

FlutterLaunchTarget _nativeTarget(String output, String id) {
  final Object? decoded;
  try {
    decoded = jsonDecode(output);
  } on FormatException {
    throw const FormatException(
      'Flutter returned an unreadable device list. Run flutter devices --machine.',
    );
  }
  if (decoded is! List<Object?>) {
    throw const FormatException(
      'Flutter returned an unreadable device list. Run flutter devices --machine.',
    );
  }

  final devices = decoded.whereType<Map<String, Object?>>().where(
    (device) => device['id'] == id,
  );
  if (devices.length != 1) {
    throw const FormatException(
      'Choose one exact device ID from flutter devices --machine.',
    );
  }
  final device = devices.single;
  final platform = device['targetPlatform'];
  if (device['isSupported'] != true) {
    throw const FormatException('Select a supported Flutter device.');
  }
  if (platform is String &&
      (platform == 'android' || platform.startsWith('android-'))) {
    return FlutterLaunchTarget.android;
  }
  if (platform == 'ios') return FlutterLaunchTarget.ios;
  // Pinned Flutter serializes desktop targets using these platform names and
  // reserves these IDs for its local desktop devices. Reject custom/remote
  // devices even if their metadata advertises a matching platform.
  if (id == 'macos' && platform == 'darwin' && Platform.isMacOS) {
    return FlutterLaunchTarget.macos;
  }
  if (id == 'windows' &&
      (platform == 'windows-x64' || platform == 'windows-arm64') &&
      Platform.isWindows) {
    return FlutterLaunchTarget.windows;
  }
  if (id == 'linux' &&
      (platform == 'linux-x64' ||
          platform == 'linux-arm64' ||
          platform == 'linux-riscv64') &&
      Platform.isLinux) {
    return FlutterLaunchTarget.linux;
  }
  throw const FormatException(
    'Select a supported local device on this host, or use --device web-server.',
  );
}
