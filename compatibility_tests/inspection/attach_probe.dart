import 'dart:async';
import 'dart:io';

import 'package:vf_cli/inspection_launch.dart';
import 'package:vm_service/vm_service.dart';

import 'probe_capture.dart';
import 'probe_discovery.dart';
import 'probe_failure.dart';
import 'probe_sample.dart';
import 'probe_service.dart';

const _usage =
    'Usage: dart run compatibility_tests/inspection/attach_probe.dart '
    '--target android|ios|web --device <exact-id|web-server> '
    '--project <outside-workspace fixture> --env dev|staging '
    '[--web-port N] [--output-dir <existing scratch dir>] '
    '[--ios-headless true]';
const _cleanupTimeout = Duration(seconds: 5);

Future<void> main(List<String> args) async {
  exitCode = await runAttachProbe(
    args,
    writeOut: stdout.writeln,
    writeError: stderr.writeln,
  );
}

Future<int> runAttachProbe(
  List<String> args, {
  required void Function(String) writeOut,
  required void Function(String) writeError,
  Duration launchTimeout = const Duration(minutes: 3),
  Duration attachmentTimeout = const Duration(seconds: 75),
  Duration eventTimeout = const Duration(seconds: 90),
  Future<Process> Function(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
  })?
  startProcess,
}) async {
  if (args.length == 1 && args.single == '--help') {
    writeOut(_usage);
    return 0;
  }
  try {
    if (!Platform.isMacOS && !Platform.isLinux) {
      throw const ProbeFailure('This host probe requires macOS or Linux.');
    }
    final FlutterLaunchPlan plan;
    final Directory output;
    final String outputLabel;
    final bool headlessIos;
    try {
      final options = _parseArguments(args);
      plan = await _loadPlan(options);
      headlessIos = options['--ios-headless'] == 'true';
      if (options.containsKey('--ios-headless') &&
          (!headlessIos || plan.target != FlutterLaunchTarget.ios)) {
        throw const FormatException(
          'Use --ios-headless true only for an iOS probe.',
        );
      }
      final outputPath = options['--output-dir'];
      output = Directory(outputPath ?? Directory.systemTemp.path);
      outputLabel = outputPath == null
          ? 'the host temporary directory'
          : 'the supplied output directory';
      if (!await output.exists()) {
        throw const FormatException(
          'Use an existing scratch directory for --output-dir.',
        );
      }
    } on FormatException catch (error) {
      writeError(error.message);
      writeError(_usage);
      return 64;
    }

    final discovery = ProbeDiscovery(plan.webOrigin, writeOut);
    final signals = [
      for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm])
        signal.watch().listen(
          (_) => discovery.interrupt('Attachment probe interrupted.'),
        ),
    ];
    FlutterProcess? process;
    VmService? service;
    final ProbeSample event;
    try {
      writeOut(
        'Launching the ${plan.target.name} fixture in ${plan.environment}.',
      );
      // Raw child lines can contain arbitrary values even before discovery.
      void discard(String _) {}
      process = startProcess == null
          ? await FlutterProcess.start(
              plan,
              writeOut: discard,
              writeError: discard,
              onEvent: discovery.onEvent,
            )
          : await FlutterProcess.start(
              plan,
              writeOut: discard,
              writeError: discard,
              onEvent: discovery.onEvent,
              startProcess: startProcess,
            );
      process.exitCode
          .then<void>(
            (_) => discovery.interrupt(
              'Flutter exited before the attachment probe completed.',
            ),
            onError: (Object _) => discovery.interrupt(
              'Flutter machine output ended unexpectedly.',
            ),
          )
          .ignore();

      final web = plan.webOrigin != null;
      if (web) {
        await discovery
            .guard(discovery.page)
            .timeout(
              launchTimeout,
              onTimeout: () => throw const ProbeFailure(
                'BLOCKED: Flutter did not announce the expected Web page.',
              ),
            );
      }
      final endpoint = await discovery
          .guard(discovery.ready)
          .timeout(
            web ? attachmentTimeout : launchTimeout,
            onTimeout: () => throw ProbeFailure(
              web
                  ? 'BLOCKED: No Web attachment became available. Open the announced page in Playwright.'
                  : 'BLOCKED: Flutter did not start the selected app with an authenticated debugger.',
            ),
          );

      service = await _connect(endpoint, discovery);
      event = await captureProbeEvent(
        service,
        plan: plan,
        endpoint: endpoint,
        discovery: discovery,
        attachmentTimeout: attachmentTimeout,
        eventTimeout: eventTimeout,
        writeOut: writeOut,
        emitFromRead: headlessIos,
      );
    } finally {
      try {
        await service?.dispose().timeout(_cleanupTimeout);
      } finally {
        try {
          await process?.stop();
          await process?.exitCode;
        } finally {
          await Future.wait(
            signals.map((subscription) => subscription.cancel()),
          );
        }
      }
    }
    final path = await persistProbeEvent(output, event);
    writeOut('Captured one matching JSONL event at $path under $outputLabel.');
    return 0;
  } on ProbeFailure catch (error) {
    writeError(error.message);
  } on TimeoutException {
    writeError(
      'BLOCKED: The Flutter debugger did not respond before the host timeout.',
    );
  } on ProcessException {
    writeError('Could not run the local Flutter or capture-permission tool.');
  } on FileSystemException {
    writeError('Could not access the fixture or write its private capture.');
  } catch (_) {
    // VM Service, WebSocket and child exceptions can include private URI data.
    writeError('Attachment failed while reading Flutter or debugger data.');
  }
  return 1;
}

Future<VmService> _connect(Uri endpoint, ProbeDiscovery discovery) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  WebSocket? connected;
  var finished = false;
  var transferred = false;
  try {
    final handshake =
        WebSocket.connect(
          endpoint.toString(),
          customClient: client,
          maxPayloadLength: 256 * 1024,
        ).then((socket) async {
          socket.done.ignore();
          if (finished) {
            await socket.close().timeout(_cleanupTimeout);
            throw const ProbeFailure(
              'The debugger handshake finished after shutdown.',
            );
          }
          return connected = socket;
        });
    final socket = await discovery.guard(handshake).timeout(_cleanupTimeout);
    final service = VmService(
      socket.handleError((Object _) {
        discovery.interrupt('The debugger transport failed during the probe.');
      }),
      socket.add,
      disposeHandler: () async {
        await socket.close();
      },
    );
    service.onDone
        .then<void>(
          (_) => discovery.interrupt(
            'The debugger disconnected during the probe.',
          ),
        )
        .ignore();
    transferred = true;
    return service;
  } finally {
    finished = true;
    // An upgraded socket has already been detached from this client.
    client.close(force: true);
    if (!transferred) await connected?.close().timeout(_cleanupTimeout);
  }
}

Map<String, String> _parseArguments(List<String> args) {
  const required = {'--target', '--device', '--project', '--env'};
  const allowed = {...required, '--web-port', '--output-dir', '--ios-headless'};
  final result = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    final option = args[i];
    if (!allowed.contains(option) ||
        result.containsKey(option) ||
        i + 1 >= args.length ||
        args[i + 1].isEmpty ||
        args[i + 1].startsWith('--')) {
      throw const FormatException(
        'Pass each supported option once with a value.',
      );
    }
    result[option] = args[i + 1];
  }
  if (!result.keys.toSet().containsAll(required)) {
    throw const FormatException(
      'Pass --target, --device, --project and --env.',
    );
  }
  return result;
}

Future<FlutterLaunchPlan> _loadPlan(Map<String, String> options) async {
  final target = switch (options['--target']) {
    'android' => FlutterLaunchTarget.android,
    'ios' => FlutterLaunchTarget.ios,
    'web' => FlutterLaunchTarget.web,
    _ => throw const FormatException(
      'Choose android, ios or web for --target.',
    ),
  };
  final environment = options['--env']!;
  if (environment != 'dev' && environment != 'staging') {
    throw const FormatException('Choose dev or staging for the debug fixture.');
  }
  final device = options['--device']!;
  const otherDevices = {'chrome', 'edge', 'macos', 'linux', 'windows'};
  if ((target == FlutterLaunchTarget.web) !=
          (device == FlutterLaunchPlan.webServerDeviceId) ||
      otherDevices.contains(device.toLowerCase())) {
    throw const FormatException(
      'Choose one explicit native device ID, or web-server for the Web target.',
    );
  }
  final portText = options['--web-port'];
  final port = portText == null ? null : int.tryParse(portText, radix: 10);
  if (portText != null &&
      (target != FlutterLaunchTarget.web ||
          port == null ||
          port < 1024 ||
          port > 65535)) {
    throw const FormatException(
      'Use --web-port 1024–65535 with the Web target.',
    );
  }

  const entry = 'lib/inspection_probe.dart';
  final workspace = await Directory.fromUri(Platform.script.resolve('../../'))
      .resolveSymbolicLinks();
  final project = await Directory(options['--project']!).resolveSymbolicLinks();
  if (project == workspace ||
      project.startsWith('$workspace${Platform.pathSeparator}')) {
    throw const FormatException(
      'Choose a disposable fixture outside the workspace.',
    );
  }
  final projectUri = Directory(project).uri;
  final entryFile = File.fromUri(projectUri.resolve(entry));
  if (!await entryFile.exists() ||
      !(await entryFile.resolveSymbolicLinks()).startsWith(
        '$project${Platform.pathSeparator}',
      )) {
    throw const FormatException(
      'Prepare lib/inspection_probe.dart inside the disposable fixture.',
    );
  }

  try {
    final launchEnvironment = await FlutterLaunchEnvironment.load(
      project,
      environment,
    );
    if (launchEnvironment.defines['VF_DEBUG_INSPECTION'] != 'true') {
      throw const ProbeFailure(
        'Enable VF_DEBUG_INSPECTION in the disposable dev or staging fixture.',
      );
    }
    return FlutterLaunchPlan.run(
      workingDirectory: project,
      environment: launchEnvironment,
      target: target,
      deviceId: device,
      targetFile: entry,
      webPort: port,
    );
  } on FormatException {
    throw const FormatException(
      'Check the fixture manifest, public environment settings and selected device ID.',
    );
  }
}
