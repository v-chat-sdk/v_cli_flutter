import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';

import 'flutter_launch_environment.dart';

enum FlutterLaunchTarget {
  android('apk'),
  ios('ios'),
  web('web'),
  macos('macos'),
  windows('windows'),
  linux('linux');

  const FlutterLaunchTarget(this.buildCommand);

  final String buildCommand;
}

enum FlutterBuildMode { debug, release, profile }

/// Flutter's artifact command and the application target it builds for.
enum FlutterBuildArtifact {
  apk(FlutterLaunchTarget.android),
  appbundle(FlutterLaunchTarget.android),
  ios(FlutterLaunchTarget.ios),
  ipa(FlutterLaunchTarget.ios),
  web(FlutterLaunchTarget.web),
  macos(FlutterLaunchTarget.macos),
  windows(FlutterLaunchTarget.windows),
  linux(FlutterLaunchTarget.linux);

  const FlutterBuildArtifact(this.target);

  final FlutterLaunchTarget target;
}

/// A validated, literal Flutter invocation. Run plans use the machine protocol.
final class FlutterLaunchPlan {
  FlutterLaunchPlan._({
    required this.workingDirectory,
    required this.environment,
    required this.target,
    required this.mode,
    required this.executable,
    required Iterable<String> executablePrefix,
    required Iterable<String> arguments,
    this.artifact,
    this.deviceId,
    this.webOrigin,
    this.usesMachineProtocol = false,
  }) : arguments = List.unmodifiable(arguments),
       executablePrefix = List.unmodifiable(executablePrefix);

  factory FlutterLaunchPlan.run({
    required String workingDirectory,
    required FlutterLaunchEnvironment environment,
    required FlutterLaunchTarget target,
    required String deviceId,
    String? targetFile,
    String? webHostname,
    int? webPort,
    bool runPub = true,
    bool webResourcesCdn = true,
    String executable = 'flutter',
    Iterable<String> executablePrefix = const [],
  }) {
    final web = target == FlutterLaunchTarget.web;
    if (!isExplicitFlutterDeviceId(deviceId) ||
        (web != (deviceId == webServerDeviceId))) {
      throw const FormatException(
        'Select an explicit device ID or use --device web-server.',
      );
    }
    if (!web && (webHostname != null || webPort != null)) {
      throw const FormatException(
        'Web host and port require --device web-server.',
      );
    }
    if (!web && !webResourcesCdn) {
      throw const FormatException(
        '--no-web-resources-cdn requires --device web-server.',
      );
    }
    _validateDeclaredTarget(environment, target);
    final managedWeb = web && environment.managedMapping != null;
    final hostname = managedWeb
        ? _managedWebHostname(environment, webHostname)
        : webHostname ?? environment.webHostname;
    final port = webPort ?? environment.webPort;
    if (web && !managedWeb && !_isHistoricalLoopbackHost(hostname)) {
      throw const FormatException(
        '--web-hostname must be a loopback host (127.0.0.1, localhost, or ::1).',
      );
    }
    if (web && !isLaunchWebPort(port)) {
      throw const FormatException(
        '--web-port must be an integer from 1024 to 65535.',
      );
    }
    if (targetFile != null) _validateTarget(workingDirectory, targetFile);

    final webOrigin = web
        ? Uri(scheme: 'http', host: hostname, port: port)
        : null;
    final nativeFlavor = _nativeFlavor(target, environment);
    return FlutterLaunchPlan._(
      workingDirectory: workingDirectory,
      environment: environment.name,
      target: target,
      mode: FlutterBuildMode.debug,
      executable: executable,
      executablePrefix: executablePrefix,
      usesMachineProtocol: true,
      deviceId: deviceId,
      webOrigin: webOrigin,
      arguments: [
        'run',
        '--machine',
        '-d',
        deviceId,
        '--debug',
        if (!runPub) '--no-pub',
        if (!webResourcesCdn) '--no-web-resources-cdn',
        if (nativeFlavor != null) ...['--flavor', nativeFlavor],
        if (web) ...['--web-hostname=$hostname', '--web-port=$port'],
        if (targetFile != null) ...['--target', targetFile],
        ..._defineArguments({
          ...environment.defines,
          if (webOrigin != null) 'VF_WEB_ORIGIN': webOrigin.toString(),
          'VF_NATIVE_FLAVOR': ?nativeFlavor,
        }),
      ],
    );
  }

  factory FlutterLaunchPlan.build({
    required String workingDirectory,
    required FlutterLaunchEnvironment environment,
    FlutterLaunchTarget? target,
    FlutterBuildArtifact? artifact,
    required FlutterBuildMode mode,
    String? targetFile,
    bool simulator = false,
    bool noCodesign = false,
    String executable = 'flutter',
    Iterable<String> executablePrefix = const [],
  }) {
    final selectedTarget = artifact?.target ?? target;
    if (selectedTarget == null) {
      throw const FormatException('Select a Flutter build artifact or target.');
    }
    if (target != null && target != selectedTarget) {
      throw const FormatException('The build artifact must match its target.');
    }
    final selectedArtifact =
        artifact ??
        FlutterBuildArtifact.values.byName(selectedTarget.buildCommand);
    if (selectedArtifact == FlutterBuildArtifact.ipa && noCodesign) {
      throw const FormatException(
        'An unsigned iOS archive does not export an IPA. Use build ios for an unsigned app.',
      );
    }
    if (selectedArtifact != FlutterBuildArtifact.ios &&
        (simulator || noCodesign)) {
      throw const FormatException(
        '--simulator and --no-codesign are iOS build options for build ios.',
      );
    }
    if (simulator && mode != FlutterBuildMode.debug) {
      throw const FormatException('--simulator requires an iOS --debug build.');
    }
    if (noCodesign &&
        artifact == null &&
        (simulator || mode != FlutterBuildMode.release)) {
      throw const FormatException(
        '--no-codesign requires an iOS --release device build.',
      );
    }
    if (noCodesign && simulator) {
      throw const FormatException(
        '--no-codesign is available only for iOS device builds.',
      );
    }
    _validateDeclaredTarget(environment, selectedTarget);
    if (targetFile != null) _validateTarget(workingDirectory, targetFile);
    final nativeFlavor = _nativeFlavor(selectedTarget, environment);
    return FlutterLaunchPlan._(
      workingDirectory: workingDirectory,
      environment: environment.name,
      target: selectedTarget,
      mode: mode,
      executable: executable,
      executablePrefix: executablePrefix,
      artifact: selectedArtifact,
      arguments: [
        'build',
        selectedArtifact.name,
        '--${mode.name}',
        if (nativeFlavor != null) ...['--flavor', nativeFlavor],
        if (simulator) '--simulator',
        if (noCodesign) '--no-codesign',
        if (targetFile != null) ...['--target', targetFile],
        ..._defineArguments({
          ...environment.defines,
          'VF_NATIVE_FLAVOR': ?nativeFlavor,
        }),
      ],
    );
  }

  static const webServerDeviceId = 'web-server';

  final String workingDirectory;
  final String environment;
  final FlutterLaunchTarget target;
  final FlutterBuildMode mode;
  final String executable;
  final List<String> executablePrefix;

  /// Logical Flutter arguments, excluding any executable prefix.
  final List<String> arguments;
  final FlutterBuildArtifact? artifact;
  final String? deviceId;
  final Uri? webOrigin;
  final bool usesMachineProtocol;

  /// Literal arguments for the selected executable.
  List<String> get invocationArguments =>
      List.unmodifiable([...executablePrefix, ...arguments]);
}

final _nonAddressCharacter = RegExp(r'[^0-9a-fA-F:.]');

/// Validates loopback host syntax locally without DNS resolution.
bool isLoopbackHost(String host) {
  if (_isHistoricalLoopbackHost(host)) return true;
  if (_nonAddressCharacter.hasMatch(host)) return false;
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  if (address.isLoopback) return true;
  final bytes = address.rawAddress;
  return address.type == InternetAddressType.IPv6 &&
      bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 255 &&
      bytes[11] == 255 &&
      bytes[12] == 127;
}

bool _isHistoricalLoopbackHost(String host) =>
    const {'127.0.0.1', 'localhost', '::1'}.contains(host.toLowerCase());

bool isExplicitFlutterDeviceId(String id) =>
    id != 'all' && RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:%-]*$').hasMatch(id);

void _validateDeclaredTarget(
  FlutterLaunchEnvironment environment,
  FlutterLaunchTarget target,
) {
  final declared = environment.declaredTargets;
  if (declared != null && !declared.contains(VfTarget.tryParse(target.name))) {
    throw FormatException(
      'Declare ${target.name} in app.platforms before running or building it.',
    );
  }
}

String _managedWebHostname(
  FlutterLaunchEnvironment environment,
  String? requested,
) {
  final declared = environment.webHostname;
  if (!isLoopbackHost(declared) ||
      (requested != null && !isLoopbackHost(requested))) {
    throw const FormatException(
      '--web-hostname must be localhost or an unbracketed loopback IP address.',
    );
  }
  if (requested == null || requested == declared) return declared;
  final address = InternetAddress.tryParse(declared);
  if (address == null || address != InternetAddress.tryParse(requested)) {
    throw FormatException(
      'Use the declared environments.${environment.name}.web_hostname for this managed Web launch.',
    );
  }
  return declared;
}

String? _nativeFlavor(
  FlutterLaunchTarget target,
  FlutterLaunchEnvironment environment,
) => switch (target) {
  FlutterLaunchTarget.android => environment.androidFlavor,
  FlutterLaunchTarget.ios => environment.iosScheme,
  FlutterLaunchTarget.web ||
  FlutterLaunchTarget.macos ||
  FlutterLaunchTarget.windows ||
  FlutterLaunchTarget.linux => null,
};

Iterable<String> _defineArguments(Map<String, String> defines) =>
    defines.entries.map((entry) => '--dart-define=${entry.key}=${entry.value}');

void _validateTarget(String project, String target) {
  if (target.startsWith('-') ||
      !target.endsWith('.dart') ||
      target.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw const FormatException(
      '--target must be a path to a Dart entry point.',
    );
  }
  final uri = File(target).uri;
  final file = uri.isAbsolute
      ? File(target)
      : File.fromUri(Directory(project).absolute.uri.resolveUri(uri));
  if (!file.existsSync()) {
    throw const FormatException(
      '--target did not resolve to an existing Dart file in this invocation.',
    );
  }
}
