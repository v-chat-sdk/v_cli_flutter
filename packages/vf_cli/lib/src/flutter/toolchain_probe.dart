import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../command_context.dart';
import '../process_runner.dart';

typedef ToolchainCheck = ({String id, bool passed, String message});

/// Checks tool metadata without starting a browser or a device.
final class ToolchainProbe {
  const ToolchainProbe(this.context);

  final CommandContext context;

  Future<List<ToolchainCheck>> inspect({
    String? project,
    Iterable<String> targets = const [],
    String? flutter,
  }) async {
    final checks = await Future.wait([
      _inspectDart(),
      _inspectFlutter(flutter),
    ]);
    final current = Directory(context.workingDirectory);
    if (project != null || await context.fileExists(_pubspec(current))) {
      final directory = project == null
          ? current
          : Directory(resolveHostPath(project, workingDirectory: current.path));
      final found =
          await context.directoryExists(directory.path) &&
          await context.fileExists(_pubspec(directory));
      checks.add((
        id: 'project',
        passed: found,
        message: found
            ? 'Dart or Flutter project at ${directory.path}.'
            : 'Expected pubspec.yaml in ${directory.path}. Supply the project directory.',
      ));
    }

    for (final target in targets.toSet()) {
      checks.add(switch (target) {
        'android' => await _tool('adb', ['version'], 'Android platform-tools'),
        'ios' => await _tool('xcodebuild', ['-version'], 'Xcode'),
        'web' => await _chrome(),
        'macos' when Platform.isMacOS => await _tool('xcodebuild', [
          '-version',
        ], 'Xcode'),
        'windows' when Platform.isWindows => await _tool('where.exe', [
          'cl.exe',
        ], 'Visual C++ compiler'),
        'linux' when Platform.isLinux => await _tool('cmake', [
          '--version',
        ], 'CMake'),
        _ => (
          id: target,
          passed: false,
          message:
              'Target $target needs its matching desktop host for tool checks.',
        ),
      });
    }
    return checks;
  }

  Future<FlutterToolInvocation> selectFlutter(String? override) =>
      resolveFlutterTool(
        override: override,
        workingDirectory: context.workingDirectory,
        fileExists: context.fileExists,
        windows: Platform.isWindows,
        environment: Platform.environment,
        allowUnresolved: context.runProcess != runProcess,
      );

  /// Selects a native Dart executable, including the cached Dart in a stock SDK.
  Future<String> selectDart() => _resolveDart(
    context.workingDirectory,
    context.fileExists,
    allowUnresolved: context.runProcess != runProcess,
  );

  Future<ToolchainCheck> checkDart(String executable) =>
      _probe('dart', ['--version'], 'Dart', (output) {
        final version = RegExp(r'Dart SDK version: (\S+)')
            .firstMatch('${output.stdout}\n${output.stderr}')
            ?.group(1);
        return _version('dart', 'Dart', version, minimumMinor: 14);
      }, executable: executable);

  Future<ToolchainCheck> _inspectFlutter(String? override) async {
    try {
      return await checkFlutter(await selectFlutter(override));
    } on FormatException catch (error) {
      return (id: 'flutter', passed: false, message: error.message);
    }
  }

  Future<ToolchainCheck> _inspectDart() async {
    try {
      return await checkDart(await selectDart());
    } on FormatException catch (error) {
      return (id: 'dart', passed: false, message: error.message);
    }
  }

  Future<ToolchainCheck> checkFlutter(FlutterToolInvocation tool) async {
    if (tool.sdkRoot case final String root) {
      final version = _cachedFlutterVersion(root);
      return _version('flutter', 'Flutter', version, minimumMinor: 50);
    }
    return _probe(
      'flutter',
      [...tool.prefix, '--no-version-check', '--version', '--machine'],
      'Flutter',
      (output) => _version(
        'flutter',
        'Flutter',
        _flutterVersion(output.stdout),
        minimumMinor: 50,
      ),
      executable: tool.executable,
    );
  }

  /// Refuses incomplete stock creation caches before the tool can update them.
  Future<void> requireCreateCache(FlutterToolInvocation tool) async {
    final root = tool.sdkRoot;
    if (root == null) return;
    final sdk = Directory(root).uri;
    final engine = _readSdkFile(sdk, 'bin/cache/engine.stamp');
    for (final name in ['flutter_sdk', 'font-subset']) {
      if (_readSdkFile(sdk, 'bin/cache/$name.stamp') != engine) {
        throw _incompleteCache(root, '$name is stale');
      }
    }
    final artifactNames = [
      'material_fonts',
      'gradle_wrapper',
      if (Platform.isMacOS) ...[
        'libimobiledevice',
        'libusbmuxd',
        'libplist',
        'openssl',
        'libimobiledeviceglue',
        'ios-deploy',
      ],
    ];
    for (final name in artifactNames) {
      if (_readSdkFile(sdk, 'bin/cache/$name.stamp') !=
          _readSdkFile(sdk, 'bin/internal/$name.version')) {
        throw _incompleteCache(root, '$name is stale');
      }
    }
    final arch = switch (Abi.current()) {
      Abi.macosArm64 || Abi.linuxArm64 || Abi.windowsArm64 => 'arm64',
      _ => 'x64',
    };
    final host = Platform.isMacOS
        ? 'darwin-x64'
        : '${Platform.operatingSystem}-$arch';
    for (final directory in [
      'bin/cache/pkg/sky_engine',
      'bin/cache/pkg/flutter_gpu',
      'bin/cache/artifacts/engine/common',
      'bin/cache/artifacts/engine/$host',
      for (final name in artifactNames) 'bin/cache/artifacts/$name',
    ]) {
      if (!Directory.fromUri(sdk.resolve(directory)).existsSync()) {
        throw _incompleteCache(root, 'missing $directory');
      }
    }
    for (final path in [
      'gradle_wrapper/gradlew',
      'gradle_wrapper/gradlew.bat',
      'gradle_wrapper/gradle/wrapper/gradle-wrapper.jar',
      if (Platform.isMacOS) ...[
        'libimobiledevice/idevicesyslog',
        'libusbmuxd/iproxy',
      ],
    ]) {
      if (!File.fromUri(sdk.resolve('bin/cache/artifacts/$path'))
          .existsSync()) {
        throw _incompleteCache(root, 'missing $path');
      }
    }
    _verifyToolPackages(sdk);
  }

  Future<ToolchainCheck> _tool(
    String command,
    List<String> args,
    String label,
  ) => _probe(
    command,
    args,
    label,
    (_) => (id: command, passed: true, message: '$label is available.'),
  );

  Future<ToolchainCheck> _probe(
    String command,
    List<String> args,
    String label,
    ToolchainCheck Function(ProcessOutput) onSuccess, {
    String? executable,
  }) async {
    String failure;
    try {
      final result = await runSetupProcess(
        context.runProcess,
        executable ?? command,
        args,
        workingDirectory: context.workingDirectory,
        timeout: const Duration(seconds: 10),
      );
      if (result.exitCode == 0) return onSuccess(result);
      failure = 'returned exit code ${result.exitCode}';
    } on ProcessException {
      failure = 'was unavailable';
    } on TimeoutException {
      failure = 'timed out';
    }
    return (
      id: command,
      passed: false,
      message:
          '$label $failure. Check "${executable ?? command}" and the installed tool or PATH.',
    );
  }

  Future<ToolchainCheck> _chrome() async {
    final environment = Platform.environment;
    final directories = (environment['PATH'] ?? '').split(
      Platform.isWindows ? ';' : ':',
    );
    final binary = Platform.isWindows ? 'chrome.exe' : 'google-chrome';
    final candidates = <String>[
      ?environment['CHROME_EXECUTABLE'],
      if (Platform.isMacOS)
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
      if (Platform.isWindows && environment['PROGRAMFILES'] != null)
        '${environment['PROGRAMFILES']}\\Google\\Chrome\\Application\\chrome.exe',
      for (final directory in directories)
        if (directory.isNotEmpty) '$directory${Platform.pathSeparator}$binary',
    ];
    for (final candidate in candidates) {
      if (await context.fileExists(candidate)) {
        return (id: 'chrome', passed: true, message: 'Chrome is available.');
      }
    }
    return (
      id: 'chrome',
      passed: false,
      message: 'Chrome was unavailable. Set CHROME_EXECUTABLE to its installed binary.',
    );
  }
}

String _pubspec(Directory directory) =>
    File.fromUri(directory.uri.resolve('pubspec.yaml')).path;

String? _flutterVersion(String stdout) {
  try {
    final value = jsonDecode(stdout);
    if (value is Map && value['frameworkVersion'] is String) {
      return value['frameworkVersion'] as String;
    }
  } on FormatException {
    return null;
  }
  return null;
}

ToolchainCheck _version(
  String id,
  String label,
  String? version, {
  required int minimumMinor,
}) {
  final match = version == null
      ? null
      : RegExp(r'^(\d+)\.(\d+)\.(\d+)(-[-\w.]+)?(?:\+[-\w.]+)?$')
            .firstMatch(version);
  final major = int.tryParse(match?[1] ?? '');
  final minor = int.tryParse(match?[2] ?? '');
  final patch = int.tryParse(match?[3] ?? '');
  if (major == null || minor == null || patch == null) {
    return (
      id: id,
      passed: false,
      message:
          'Could not read a valid $label version. Check the executable on PATH.',
    );
  }
  final atMinimum = major == 3 && minor == minimumMinor && patch == 0;
  final meetsFloor = major > 3 || (major == 3 && minor >= minimumMinor);
  final passed =
      meetsFloor &&
      !(atMinimum && match?[4] != null) &&
      (id != 'dart' || major == 3);
  final minimum = '3.$minimumMinor.0';
  final range = id == 'dart' ? '$minimum to 3.x' : '$minimum or newer';
  return (
    id: id,
    passed: passed,
    message: passed
        ? '$label $version.'
        : '$label $version is unsupported. Use $range.',
  );
}

typedef FlutterToolInvocation = ({
  String executable,
  String launcher,
  List<String> prefix,
  String? sdkRoot,
});

/// Discovers a conventional SDK on PATH and uses its cached Dart tool.
/// An explicitly selected custom executable uses the literal process boundary.
Future<FlutterToolInvocation> resolveFlutterTool({
  required String? override,
  required String workingDirectory,
  required Future<bool> Function(String) fileExists,
  required bool windows,
  required Map<String, String> environment,
  bool allowUnresolved = false,
  Future<bool> Function(String) isNativeExecutable = _isNativeExecutable,
}) async {
  String path(String value) => resolveHostPath(
    value,
    workingDirectory: workingDirectory,
    windows: windows,
  );
  final flutterRoot = _environmentValue(environment, 'FLUTTER_ROOT', windows);
  final entries = (_environmentValue(environment, 'PATH', windows) ?? '').split(
    windows ? ';' : ':',
  );
  final separator = windows ? r'\' : '/';
  final candidates = override == null
      ? [
          if (windows && flutterRoot != null && flutterRoot.isNotEmpty)
            '$flutterRoot\\bin\\flutter.bat',
          for (final entry in entries)
            ..._pathCandidates(entry, 'flutter', windows),
        ]
      : [override];
  for (final candidate in candidates) {
    final String supplied;
    try {
      supplied = path(candidate);
    } on FormatException {
      if (override != null) rethrow;
      continue;
    }
    if (!await fileExists(supplied)) {
      if (!windows && override != null && allowUnresolved) {
        return _directFlutter(supplied);
      }
      continue;
    }
    if (override == null && !windows && !await _isRunnablePosixFile(supplied)) {
      continue;
    }
    final selected = windows ? supplied : await _realFilePath(supplied);
    final lower = selected.toLowerCase();
    final suffix = _stockLauncherSuffix('flutter', windows);
    final root = (windows ? lower : selected).endsWith(suffix)
        ? selected.substring(0, selected.length - suffix.length)
        : null;
    if (root == null ||
        !await fileExists(
          [root, 'bin', 'internal', _stockSharedFile(windows)].join(separator),
        )) {
      if (override == null) throw _unclassifiedFlutter(supplied);
      if (windows && !lower.endsWith('.exe')) {
        throw const FormatException(
          'Select a native Flutter executable or the installed SDK bin\\flutter.bat.',
        );
      }
      return _directFlutter(selected);
    }
    String under(List<String> parts) => [root, ...parts].join(separator);
    if (flutterRoot != null && flutterRoot.isNotEmpty) {
      final configured = path(flutterRoot);
      final same = windows
          ? configured.replaceFirst(RegExp(r'\\+$'), '').toLowerCase() ==
                root.toLowerCase()
          : await _realDirectoryPath(configured) == root;
      if (!same) {
        throw const FormatException(
          'FLUTTER_ROOT selects a different SDK. Unset it or choose the matching Flutter executable.',
        );
      }
    }
    final dart = under([
      'bin',
      'cache',
      'dart-sdk',
      'bin',
      windows ? 'dart.exe' : 'dart',
    ]);
    final snapshot = under(['bin', 'cache', 'flutter_tools.snapshot']);
    final packages = under([
      'packages',
      'flutter_tools',
      '.dart_tool',
      'package_config.json',
    ]);
    if (!await fileExists(dart) ||
        !await fileExists(snapshot) ||
        !await fileExists(packages)) {
      throw _incompleteCache(
        root,
        'missing cached Dart, Flutter snapshot or package configuration',
      );
    }
    if ((windows || override == null) && !await isNativeExecutable(dart)) {
      throw _incompleteCache(root, 'cached Dart must be a native executable');
    }
    return (
      launcher: supplied,
      executable: dart,
      prefix: ['--packages=$packages', snapshot],
      sdkRoot: root,
    );
  }
  if (!windows && override == null && allowUnresolved) {
    return _directFlutter('flutter');
  }
  throw const FormatException(
    'Flutter was unavailable. Select an installed SDK executable with --flutter.',
  );
}

FlutterToolInvocation _directFlutter(String executable) => (
  launcher: executable,
  executable: executable,
  prefix: const <String>[],
  sdkRoot: null,
);

Future<String> _resolveDart(
  String workingDirectory,
  Future<bool> Function(String) fileExists, {
  required bool allowUnresolved,
}) async {
  final windows = Platform.isWindows;
  final entries =
      (_environmentValue(Platform.environment, 'PATH', windows) ?? '').split(
        windows ? ';' : ':',
      );
  for (final entry in entries) {
    for (final candidate in _pathCandidates(entry, 'dart', windows)) {
      final String absolute;
      try {
        absolute = resolveHostPath(
          candidate,
          workingDirectory: workingDirectory,
        );
      } on FormatException {
        continue;
      }
      if (!await fileExists(absolute)) continue;
      if (!windows && !await _isRunnablePosixFile(absolute)) continue;
      final actual = await _realFilePath(absolute);
      final canonical = windows ? actual.toLowerCase() : actual;
      final bin = File(actual).parent;
      String inBin(String path) => File.fromUri(bin.uri.resolve(path)).path;
      if (canonical.endsWith(_stockLauncherSuffix('dart', windows)) &&
          await fileExists(inBin('internal/${_stockSharedFile(windows)}'))) {
        final cached = inBin(
          windows ? 'cache/dart-sdk/bin/dart.exe' : 'cache/dart-sdk/bin/dart',
        );
        if (await fileExists(cached) && await _isNativeExecutable(cached)) {
          return cached;
        }
        throw _incompleteCache(
          bin.parent.path,
          'missing or non-native cached Dart executable',
        );
      }
      final sdk = bin.parent.uri;
      if (canonical.endsWith(windows ? r'\bin\dart.exe' : '/bin/dart') &&
          await fileExists(File.fromUri(sdk.resolve('version')).path) &&
          await fileExists(
            File.fromUri(sdk.resolve('lib/core/core.dart')).path,
          ) &&
          await _isNativeExecutable(actual)) {
        return actual;
      }
      throw FormatException(
        'Unrecognized Dart executable on PATH "$absolute". '
        'Put the bin directory of an already initialized Dart or Flutter SDK first on PATH.',
      );
    }
  }
  if (allowUnresolved && !windows) return 'dart';
  throw const FormatException(
    'Dart was unavailable. Choose an installed native Dart on PATH.',
  );
}

List<String> _pathCandidates(String entry, String name, bool windows) => windows
    ? [
        if (entry.isNotEmpty)
          for (final extension in ['com', 'exe', 'bat', 'cmd'])
            '$entry\\$name.$extension',
      ]
    : [entry.isEmpty ? name : '$entry/$name'];

String _stockLauncherSuffix(String name, bool windows) =>
    windows ? '\\bin\\$name.bat' : '/bin/$name';

String _stockSharedFile(bool windows) => windows ? 'shared.bat' : 'shared.sh';

final _faccessat = DynamicLibrary.process()
    .lookupFunction<
      Int Function(Int, Pointer<Utf8>, Int, Int),
      int Function(int, Pointer<Utf8>, int, int)
    >('faccessat');

Future<bool> _isRunnablePosixFile(String path) async {
  final stat = await File(path).stat();
  const executeBits = 0x49; // Owner, group and other execute bits.
  if (stat.type != FileSystemEntityType.file || stat.mode & executeBits == 0) {
    return false;
  }
  if (!Platform.isMacOS && !Platform.isLinux) return true;

  // Check the original pathname and the process's effective credentials.
  final atCurrentDirectory = Platform.isMacOS ? -2 : -100; // AT_FDCWD
  final atEffectiveAccess = Platform.isMacOS ? 0x10 : 0x200; // AT_EACCESS
  const executeAccess = 1; // X_OK
  final nativePath = path.toNativeUtf8(allocator: calloc);
  try {
    return _faccessat(
          atCurrentDirectory,
          nativePath,
          executeAccess,
          atEffectiveAccess,
        ) ==
        0;
  } finally {
    calloc.free(nativePath);
  }
}

FormatException _unclassifiedFlutter(String path) => FormatException(
  'Unrecognized Flutter executable on PATH "$path". '
  'Use --flutter with an initialized SDK launcher or an explicitly trusted executable.',
);

/// Identifies host binaries without executing a launcher to inspect it.
Future<bool> _isNativeExecutable(String path) async {
  try {
    final file = await File(path).open();
    try {
      final header = await file.read(64);
      if (header.length < 4) return false;
      final bytes = ByteData.sublistView(header);
      final magic = bytes.getUint32(0);
      if (Platform.isMacOS) {
        return const {
          0xfeedface,
          0xcefaedfe,
          0xfeedfacf,
          0xcffaedfe,
          0xcafebabe,
          0xbebafeca,
          0xcafebabf,
          0xbfbafeca,
        }.contains(magic);
      }
      if (Platform.isLinux) return magic == 0x7f454c46;
      if (Platform.isWindows &&
          header.length == 64 &&
          bytes.getUint16(0) == 0x4d5a) {
        final peOffset = bytes.getUint32(0x3c, Endian.little);
        if (peOffset < header.length) return false;
        await file.setPosition(peOffset);
        final signature = await file.read(4);
        return signature.length == 4 &&
            ByteData.sublistView(signature).getUint32(0) == 0x50450000;
      }
      return false;
    } finally {
      await file.close();
    }
  } on FileSystemException {
    return false;
  }
}

String? _environmentValue(
  Map<String, String> environment,
  String key,
  bool windows,
) => windows
    ? environment.entries
          .where((entry) => entry.key.toUpperCase() == key)
          .firstOrNull
          ?.value
    : environment[key];

Future<String> _realFilePath(String path) async {
  try {
    return await File(path).resolveSymbolicLinks();
  } on FileSystemException {
    throw FormatException('Cannot resolve the selected executable "$path".');
  }
}

Future<String> _realDirectoryPath(String path) async {
  try {
    return await Directory(path).resolveSymbolicLinks();
  } on FileSystemException {
    throw const FormatException(
      'FLUTTER_ROOT does not resolve to an installed SDK.',
    );
  }
}

String _cachedFlutterVersion(String root) {
  final sdk = Directory(root).uri;
  final Object? manifest;
  try {
    manifest = jsonDecode(_readSdkFile(sdk, 'bin/cache/flutter.version.json'));
  } on FormatException {
    throw _incompleteCache(root, 'missing or invalid Flutter version metadata');
  }
  if (manifest
      case {
        'channel': 'stable',
        'frameworkVersion': final String version,
        'frameworkRevision': final String revision,
        'engineRevision': final String engine,
      }
      when revision.isNotEmpty && engine.isNotEmpty) {
    final trackedEngine = _readSdkFile(sdk, 'bin/internal/engine.version');
    if (trackedEngine == engine &&
        _readSdkFile(sdk, 'bin/cache/engine.stamp') == engine &&
        _readSdkFile(sdk, 'bin/cache/engine_stamp.stamp') == engine &&
        _readSdkFile(sdk, 'bin/cache/engine-dart-sdk.stamp') == engine &&
        _readSdkFile(sdk, 'bin/cache/flutter_tools.stamp') == '$revision:' &&
        File.fromUri(sdk.resolve('bin/cache/engine_stamp.json')).existsSync()) {
      return version;
    }
  }
  throw _incompleteCache(
    root,
    'stable cached version and tool stamps do not match',
  );
}

void _verifyToolPackages(Uri sdk) {
  const config = 'packages/flutter_tools/.dart_tool/package_config.json';
  final configUri = sdk.resolve(config);
  try {
    final document = jsonDecode(_readSdkFile(sdk, config));
    final dependencies = document is Map ? document['packages'] : null;
    if (dependencies is! List || dependencies.isEmpty) {
      throw const FormatException('Missing Flutter tool packages.');
    }
    for (final entry in dependencies) {
      final root = entry is Map ? entry['rootUri'] : null;
      if (root is! String) {
        throw const FormatException('Invalid Flutter tool package.');
      }
      final package = configUri.resolve(root);
      if (package.scheme != 'file' ||
          !File.fromUri(
            Uri.directory(package.toFilePath()).resolve('pubspec.yaml'),
          ).existsSync()) {
        throw const FormatException('Missing Flutter tool package.');
      }
    }
  } on FormatException {
    throw _incompleteCache(
      sdk.toFilePath(),
      'incomplete Flutter tool packages',
    );
  }
  final pubspec = File.fromUri(
    sdk.resolve('packages/flutter_tools/pubspec.yaml'),
  );
  final lock = File.fromUri(sdk.resolve('packages/flutter_tools/pubspec.lock'));
  if (!lock.existsSync() ||
      pubspec.lastModifiedSync().isAfter(lock.lastModifiedSync())) {
    throw _incompleteCache(
      sdk.toFilePath(),
      'Flutter tool package lock is missing or stale',
    );
  }
}

String _readSdkFile(Uri sdk, String path) {
  final file = File.fromUri(sdk.resolve(path));
  try {
    if (file.lengthSync() <= 256 * 1024) {
      final content = file.readAsStringSync().trim();
      if (content.isNotEmpty) return content;
    }
  } on FileSystemException {
    // Match the missing and unreadable cache cases with one actionable error.
  }
  throw _incompleteCache(sdk.toFilePath(), 'missing or unreadable $path');
}

FormatException _incompleteCache(String root, String detail) => FormatException(
  'Selected Flutter SDK "$root" does not have a complete cached tool ($detail). '
  'Choose an already initialized stable SDK with --flutter.',
);
