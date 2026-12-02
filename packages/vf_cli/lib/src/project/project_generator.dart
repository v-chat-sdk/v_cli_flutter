import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dart_style/dart_style.dart';
import 'package:yaml/yaml.dart';

import '../command_context.dart';
import '../flutter/toolchain_probe.dart';
import '../process_runner.dart';
import 'app_media_guidance.dart';
import 'environment_manifest.dart';
import 'extension_bundle.dart';
import 'generated_file_transaction.dart';
import 'managed_environment_manifest.dart' show ManagedEnvironmentManifest;
import 'module_selection.dart';
import 'project_creation_options.dart';

part 'native_project_patcher.dart';
part 'project_create_request.dart';
part 'project_generation_exception.dart';
part 'project_generation_result.dart';
part 'resolved_starter_source.dart';
part 'starter_appearance_source.dart';

const starterSelectionPath = 'vf.selection.json';
const starterSourceVersionKey = 'starterSourceVersion';
const _starterAppearanceKey = 'starterAppearance';
const environmentProjectionVersionKey = 'environmentProjectionVersion';
const managedEnvironmentProjectionVersion = 1;

const _starterConfigPath = 'lib/framework/starter_config.dart';
const _starterSmokeTestPath = 'test/widget_test.dart';
const managedRoutesPath = 'lib/framework/generated_routes.dart';
const generatedModulesPath = 'lib/framework/generated_modules.dart';
const generatedLocalizationPath = 'lib/framework/generated_localization.dart';
const officialStarterExtensionsKey = 'officialRecipeExtensions';

enum StarterSourceVersion {
  legacy(1),
  resolved(2),
  appearance(3),
  developerHelpers(4),
  observability(5),
  observabilityWithoutAppearance(5);

  const StarterSourceVersion(this.wireValue);

  final int wireValue;

  bool get usesResolvedStartup => this != legacy;
  bool get usesAppearance => this == appearance || usesDeveloperHelpers;
  bool get usesDeveloperHelpers =>
      this == developerHelpers || this == observability;
  bool get usesObservability =>
      this == observability || this == observabilityWithoutAppearance;

  static StarterSourceVersion read(Map<String, Object?> selection) {
    if (!selection.containsKey(starterSourceVersionKey)) return legacy;
    final value = selection[starterSourceVersionKey];
    if (value is int && value == resolved.wireValue) return resolved;
    if (value is int && value == appearance.wireValue) return appearance;
    if (value is int && value == developerHelpers.wireValue) {
      return developerHelpers;
    }
    if (value is int && value == observability.wireValue) {
      if (!selection.containsKey(_starterAppearanceKey)) return observability;
      if (selection[_starterAppearanceKey] == false) {
        return observabilityWithoutAppearance;
      }
    }
    throw const FormatException(
      'Unsupported generated starter source version.',
    );
  }
}

const _officialStarterExtensions = {
  'guards',
  'localization',
  'modules',
  'typedRoutes',
};

/// Reads the explicit opt-ins that affect a starter's canonical source.
Set<String> readOfficialStarterExtensions(Object? data) {
  if (data == null) return const {};
  if (data is! List ||
      data.isEmpty ||
      data.length > _officialStarterExtensions.length) {
    throw const FormatException('Invalid official recipe starter extensions.');
  }
  final extensions = <String>{};
  for (final Object? item in data) {
    if (item is! String ||
        !_officialStarterExtensions.contains(item) ||
        !extensions.add(item)) {
      throw const FormatException('Invalid official recipe starter extension.');
    }
  }
  return Set.unmodifiable(extensions);
}

typedef ManagedRouteEntry = ({
  String sourcePath,
  String symbol,
  String id,
  String path,
  String codec,
  String feature,
  String bindingKey,
  String declarationSha256,
});

typedef ManagedGuardEntry = ({
  String sourcePath,
  String symbol,
  String sourceSha256,
});

const _routeEntryPrefix = '  // vf-route-v1 ';
const _routeDetailPrefix = '  // vf-route-v2 ';
const _guardEntryPrefix = '  // vf-guard-v1 ';
final _managedSourceHash = RegExp(r'^[a-f0-9]{64}$');
final _routeSourcePattern = RegExp(
  r'lib/(?:[a-zA-Z0-9_]+/)*[a-zA-Z0-9_]+\.dart',
);
final _routeSymbolPattern = RegExp(r'[a-zA-Z][a-zA-Z0-9_]*');

/// Canonical import and declaration list used by the proved starter.
String renderManagedRoutes(
  ModuleSelection selection,
  Iterable<ManagedRouteEntry> routes, {
  Map<String, Map<String, Object?>> routeDetails = const {},
  Map<String, ManagedGuardEntry> guards = const {},
}) {
  if (!selection.hasRouter) {
    throw const FormatException('The starter has no selected router.');
  }
  final library = selection.full
      ? 'v_cli_flutter/v_cli_flutter.dart'
      : 'vf_router/vf_router.dart';
  final entries = routes.toList();
  final paths = {'home': '/', for (final item in entries) item.id: item.path};
  final owners = entries.map((entry) => entry.id).toSet();
  if (!owners.containsAll(routeDetails.keys) ||
      !owners.containsAll(guards.keys)) {
    throw const FormatException('A route effect requires a declared route.');
  }
  final presentations = {
    for (final route in entries)
      if (routeDetails[route.id] case final detail?)
        route.id: _routePresentation(route, detail, paths),
  };
  final imports = [
    if (guards.isNotEmpty) ...['VfGuardAction', 'VfRoute'],
    'VfRouteDefinition',
    if (presentations.values.any(
      (value) => value.contains('VfRouteTransition.'),
    ))
      'VfRouteTransition',
  ];
  final content = StringBuffer();
  if (guards.isNotEmpty) {
    content
      ..writeln("import 'dart:async';")
      ..writeln();
  }
  content
    ..writeln("import 'package:$library' show ${imports.join(', ')};")
    ..writeln();
  if (entries.isEmpty) {
    return (content
          ..writeln('List<VfRouteDefinition> vfGeneratedRoutes() => [];'))
        .toString();
  }
  for (final (index, route) in entries.indexed) {
    if (_routeSourcePattern.stringMatch(route.sourcePath) != route.sourcePath ||
        _routeSymbolPattern.stringMatch(route.symbol) != route.symbol) {
      throw const FormatException('Invalid generated route source or symbol.');
    }
    content.writeln(
      "import '../${route.sourcePath.substring('lib/'.length)}' as route$index;",
    );
  }
  final guardedOwners = [
    for (final route in entries)
      if (guards.containsKey(route.id)) route.id,
  ];
  for (final (index, owner) in guardedOwners.indexed) {
    final guard = guards[owner]!;
    _validateGuardEntry(guard);
    content.writeln(
      "import '../${guard.sourcePath.substring('lib/'.length)}' as guard$index;",
    );
  }
  content
    ..writeln()
    ..writeln('List<VfRouteDefinition> vfGeneratedRoutes() => [');
  for (final (index, route) in entries.indexed) {
    final entry = jsonEncode({
      'sourcePath': route.sourcePath,
      'symbol': route.symbol,
      'id': route.id,
      'path': route.path,
      'codec': route.codec,
      'feature': route.feature,
      'bindingKey': route.bindingKey,
      'declarationSha256': route.declarationSha256,
    });
    content.writeln('$_routeEntryPrefix$entry');
    final detail = routeDetails[route.id];
    if (detail != null) {
      final proof = jsonEncode({
        'id': route.id,
        'details': _canonicalRouteDetails(detail),
      });
      content.writeln('$_routeDetailPrefix$proof');
    }
    final presentation = presentations[route.id] ?? '';
    content.writeln('  route$index.${route.symbol}.definition$presentation,');
  }
  content.writeln('];');
  if (guards.isNotEmpty) {
    content
      ..writeln()
      ..writeln(
        'FutureOr<({VfGuardAction action, VfRoute? to})> vfGeneratedGuard(',
      )
      ..writeln('  VfRoute request,')
      ..writeln(') => switch (request.name) {');
    for (final (index, owner) in guardedOwners.indexed) {
      final guard = guards[owner]!;
      final proof = jsonEncode({
        'owner': owner,
        'sourcePath': guard.sourcePath,
        'symbol': guard.symbol,
        'sourceSha256': guard.sourceSha256,
      });
      content
        ..writeln('$_guardEntryPrefix$proof')
        ..writeln(
          '  ${_dartString(owner)} => guard$index.${guard.symbol}(request),',
        );
    }
    content
      ..writeln('  _ => (action: VfGuardAction.allow, to: null),')
      ..writeln('};');
  }
  return content.toString();
}

String _routePresentation(
  ManagedRouteEntry route,
  Map<String, Object?> detail,
  Map<String, String> paths,
) {
  final parent = detail['parent'];
  if (parent != null) {
    final parentPath = paths[parent];
    if (parent is! String ||
        parent == route.id ||
        parentPath == null ||
        route.path == parentPath ||
        !route.path.startsWith(parentPath == '/' ? '/' : '$parentPath/')) {
      throw FormatException(
        'Choose a declared parent for route "${route.id}".',
      );
    }
  }
  final transition = detail['transition'];
  if (transition != null &&
      !const {'platform', 'fade', 'none'}.contains(transition)) {
    throw FormatException(
      'Choose platform, fade or none for route "${route.id}".',
    );
  }
  final options = [
    if (parent is String) 'parentName: ${_dartString(parent)}',
    if (transition == 'fade' || transition == 'none')
      'transition: VfRouteTransition.$transition',
  ];
  return options.isEmpty ? '' : '.withPresentation(${options.join(', ')})';
}

Object? _canonicalRouteDetails(Object? value, [int depth = 0]) {
  if (depth > 8) {
    throw const FormatException('Managed route details are nested too deeply.');
  }
  return switch (value) {
    final Map<String, Object?> mapping when mapping.length <= 32 => {
      for (final key in mapping.keys.toList()..sort())
        key: _canonicalRouteDetails(mapping[key], depth + 1),
    },
    final List<Object?> items when items.length <= 32 => [
      for (final item in items) _canonicalRouteDetails(item, depth + 1),
    ],
    null || String() || bool() || num() => value,
    _ => throw const FormatException('Invalid route detail value.'),
  };
}

/// Reads typed replay facts associated with canonical generated routes.
Map<String, Map<String, Object?>> readManagedRouteDetails(String source) {
  final details = <String, Map<String, Object?>>{};
  for (final line in const LineSplitter().convert(source)) {
    if (!line.startsWith(_routeDetailPrefix)) continue;
    if (line.length > 16384) {
      throw const FormatException('Managed route details are too large.');
    }
    final Object? record = jsonDecode(
      line.substring(_routeDetailPrefix.length),
    );
    if (record
        case {
          'id': final String id,
          'details': final Map<String, Object?> fields,
        }
        when record.length == 2 &&
            fields.isNotEmpty &&
            !details.containsKey(id)) {
      details[id] = Map.unmodifiable(
        _canonicalRouteDetails(fields) as Map<String, Object?>,
      );
    } else {
      throw const FormatException('Invalid managed route detail.');
    }
  }
  return Map.unmodifiable(details);
}

/// Reads guard bindings for checked source and hash verification by the planner.
Map<String, ManagedGuardEntry> readManagedGuardEntries(String source) {
  final entries = <String, ManagedGuardEntry>{};
  for (final line in const LineSplitter().convert(source)) {
    if (!line.startsWith(_guardEntryPrefix)) continue;
    final Object? record = jsonDecode(line.substring(_guardEntryPrefix.length));
    if (record
        case {
          'owner': final String owner,
          'sourcePath': final String sourcePath,
          'symbol': final String symbol,
          'sourceSha256': final String sourceSha256,
        }
        when record.length == 4 && !entries.containsKey(owner)) {
      final entry = (
        sourcePath: sourcePath,
        symbol: symbol,
        sourceSha256: sourceSha256,
      );
      _validateGuardEntry(entry);
      entries[owner] = entry;
    } else {
      throw const FormatException('Invalid managed route guard.');
    }
  }
  return Map.unmodifiable(entries);
}

void _validateGuardEntry(ManagedGuardEntry guard) {
  if (_routeSourcePattern.stringMatch(guard.sourcePath) != guard.sourcePath ||
      _routeSymbolPattern.stringMatch(guard.symbol) != guard.symbol ||
      !_managedSourceHash.hasMatch(guard.sourceSha256)) {
    throw const FormatException('Invalid generated guard source or symbol.');
  }
}

/// Decodes entry facts for a caller to verify against canonical source bytes.
List<ManagedRouteEntry> readManagedRouteEntries(String source) {
  final entries = <ManagedRouteEntry>[];
  for (final line in const LineSplitter().convert(source)) {
    if (!line.startsWith(_routeEntryPrefix)) continue;
    final Object? record = jsonDecode(line.substring(_routeEntryPrefix.length));
    if (record
        case {
          'sourcePath': final String sourcePath,
          'symbol': final String symbol,
          'id': final String id,
          'path': final String path,
          'codec': final String codec,
          'feature': final String feature,
          'bindingKey': final String bindingKey,
          'declarationSha256': final String declarationSha256,
        }
        when record.length == 8) {
      entries.add((
        sourcePath: sourcePath,
        symbol: symbol,
        id: id,
        path: path,
        codec: codec,
        feature: feature,
        bindingKey: bindingKey,
        declarationSha256: declarationSha256,
      ));
    } else {
      throw const FormatException('Invalid managed route entry.');
    }
  }
  return List.unmodifiable(entries);
}

/// Rebuilds the canonical starter environment and its display-name overrides.
EnvironmentManifest buildStarterManifest({
  required String projectName,
  required String organization,
  required bool minimal,
  String? displayName,
  bool declareEnvironmentRoles = false,
}) {
  final defaults = EnvironmentManifest.defaults(
    projectName: projectName,
    organization: organization,
    minimal: minimal,
  );
  if (!declareEnvironmentRoles &&
      (displayName == null || displayName == defaults.displayName)) {
    return defaults;
  }
  final baseName = displayName ?? defaults.displayName;
  return EnvironmentManifest(
    projectName: projectName,
    organization: organization,
    displayName: baseName,
    minimal: minimal,
    environments: [
      for (final env in defaults.environments)
        EnvironmentSpec(
          name: env.name,
          role: declareEnvironmentRoles ? env.resolvedRole : env.role,
          flavor: env.flavor,
          iosScheme: env.iosScheme,
          androidApplicationId: env.androidApplicationId,
          iosBundleId: env.iosBundleId,
          displayName:
              '$baseName${env.displayName.substring(defaults.displayName.length)}',
          envFile: env.envFile,
          apiUrl: env.apiUrl,
          webOrigin: env.webOrigin,
          webPort: env.webPort,
          storageNamespace: env.storageNamespace,
          logLevel: env.logLevel,
          logConsole: env.logConsole,
          logExport: env.logExport,
          debugInspectionEnabled: env.debugInspectionEnabled,
          mcpEnabled: env.mcpEnabled,
        ),
    ],
  );
}

/// Source owned by the starter template. Routes use their own managed file.
Map<String, String> renderStarterSources(
  EnvironmentManifest manifest,
  ModuleSelection selection, {
  Set<String> extensions = const {},
  ExtensionBundle? template,
  bool generatedExtensions = false,
  StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
}) => _renderStarterSources(
  manifest,
  selection,
  extensions: extensions,
  template: template,
  generatedExtensions: generatedExtensions,
  sourceVersion: sourceVersion,
);

Map<String, String> _renderStarterSources(
  EnvironmentManifest manifest,
  ModuleSelection selection, {
  bool managed = false,
  Map<String, String> nativeFlavors = const {},
  Set<String> extensions = const {},
  ExtensionBundle? template,
  bool generatedExtensions = false,
  required StarterSourceVersion sourceVersion,
}) {
  if (!_officialStarterExtensions.containsAll(extensions) ||
      ((extensions.contains('guards') || extensions.contains('typedRoutes')) &&
          !selection.hasActiveRouter) ||
      (extensions.contains('localization') && !selection.hasActiveI18n)) {
    throw const FormatException(
      'Select the capabilities required by the official recipe starter extensions.',
    );
  }
  final generatedLocalization = extensions.contains('localization');
  final resolved = sourceVersion.usesResolvedStartup;
  final appearance = sourceVersion.usesAppearance;
  final helpers = sourceVersion.usesDeveloperHelpers;
  final observability = sourceVersion.usesObservability;
  final formatMain =
      resolved ||
      generatedLocalization ||
      selection.isModuleDisabled('router') ||
      selection.isModuleDisabled('i18n') ||
      template != null;
  final formatFacade =
      resolved ||
      extensions.isNotEmpty ||
      selection.disabledModules.isNotEmpty ||
      template != null ||
      generatedExtensions;
  final mainSource = resolved
      ? _renderResolvedMain(
          manifest,
          selection,
          generatedLocalization: generatedLocalization,
          template: template,
          appearance: appearance,
          helpers: helpers,
          observability: observability,
        )
      : _renderMainDart(
          manifest,
          selection,
          generatedLocalization: generatedLocalization,
          template: template,
        );
  final facade = _renderVfFacade(
    selection,
    extensions,
    template: template,
    generatedExtensions: generatedExtensions,
    resolved: resolved,
    appearance: appearance,
    helpers: helpers,
    observability: observability,
  );
  final config = _renderStarterConfig(
    manifest,
    managed: managed,
    nativeFlavors: nativeFlavors,
    resolved: resolved,
    observability: observability,
  );
  return {
    if (template != null) ...template.files,
    'lib/main.dart': formatMain
        ? _starterDartFormatter.format(mainSource)
        : mainSource,
    'lib/framework/vf.dart': formatFacade
        ? _starterDartFormatter.format(facade)
        : facade,
    _starterConfigPath: resolved
        ? _starterDartFormatter.format(config)
        : config,
    if (appearance)
      starterPreferencesSupportPath: _renderStarterPreferencesSupport(
        selection,
      ),
  };
}

final _starterDartFormatter = DartFormatter(
  languageVersion: DartFormatter.latestLanguageVersion,
);

/// Editable files copied during creation and recognized by exact stock bytes.
Map<String, String> starterUtilities(
  StarterSourceVersion version,
  String projectName,
) => switch (version) {
  StarterSourceVersion.appearance => starterAppearanceFiles,
  StarterSourceVersion.developerHelpers ||
  StarterSourceVersion.observability => {
    ...starterPersistentAppearanceFiles,
    starterTestHarnessPath: renderStarterTestHarness(projectName),
  },
  _ => const {},
};

/// Projects the starter and launcher files owned by the environment catalog.
///
/// Managed projects support declared Android, iOS and Web targets. Android
/// and iOS must agree on the flavor for each shared Native debug profile.
/// [legacyStarter] reconstructs the original markerless starter for preimage
/// verification, including projects edited after creation.
Map<String, String> renderManagedEnvironmentArtifacts(
  ManagedEnvironmentManifest catalog,
  ModuleSelection selection, {
  bool legacyStarter = false,
  Set<String> extensions = const {},
  ExtensionBundle? template,
  bool generatedExtensions = false,
  StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
}) {
  final current = catalog.manifest;
  if (current.template != 'modular' ||
      current.composition != selection.composition) {
    throw const FormatException(
      'Use the documented VF starter template and its declared composition.',
    );
  }
  final managed = !legacyStarter;
  final nativeFlavors = managed
      ? _managedNativeFlavors(current)
      : const <String, String>{};
  final manifest = legacyStarter
      ? buildStarterManifest(
          projectName: current.projectName,
          organization: current.organization,
          displayName: current.displayName,
          minimal: current.minimal,
        )
      : current;
  return _renderEnvironmentArtifacts(
    manifest,
    selection,
    current.platforms,
    _renderStarterSources(
      manifest,
      selection,
      managed: managed,
      nativeFlavors: nativeFlavors,
      extensions: extensions,
      template: template,
      generatedExtensions: generatedExtensions,
      sourceVersion: sourceVersion,
    ),
    managed: managed,
    nativeFlavors: nativeFlavors,
    extensions: extensions,
    template: template,
    sourceVersion: sourceVersion,
  );
}

Map<String, String> _managedNativeFlavors(EnvironmentManifest manifest) {
  final platforms = manifest.platforms;
  if (platforms.any(
    (platform) => !EnvironmentManifest.defaultPlatforms.contains(platform),
  )) {
    throw const FormatException(
      'Managed environment artifacts support Android, iOS and Web. '
      'Projects declaring desktop targets require a separate workflow.',
    );
  }
  final android = platforms.contains('android');
  final ios = platforms.contains('ios');
  final flavors = <String, String>{};
  if (!android && !ios) return flavors;

  for (final env in manifest.environments) {
    if (android && ios && env.flavor != env.iosScheme) {
      throw FormatException(
        'In vf.yaml, set environments.${env.name}.flavor and '
        'environments.${env.name}.ios_scheme to the same value '
        'for the shared Native debug configuration.',
      );
    }
    flavors[env.name] = android ? env.flavor : env.iosScheme;
  }
  return flavors;
}

Map<String, String> _renderEnvironmentArtifacts(
  EnvironmentManifest manifest,
  ModuleSelection selection,
  List<String> platforms,
  Map<String, String> starterSources, {
  bool managed = false,
  Map<String, String> nativeFlavors = const {},
  Set<String> extensions = const {},
  ExtensionBundle? template,
  required StarterSourceVersion sourceVersion,
}) => {
  _starterConfigPath: starterSources[_starterConfigPath]!,
  starterSelectionPath: _renderStarterSelection(
    manifest,
    selection,
    starterSources,
    platforms,
    managed: managed,
    extensions: extensions,
    template: template,
    sourceVersion: sourceVersion,
  ),
  '.vscode/launch.json': _renderVsCodeLaunch(
    manifest,
    platforms,
    managed: managed,
    nativeFlavors: nativeFlavors,
  ),
  '.vscode/tasks.json': _renderVsCodeTasks(
    manifest,
    platforms,
    managed: managed,
  ),
  for (final env in manifest.environments)
    _intellijEnvironmentPath(env.name): _renderIntellijRunConfig(
      _environmentWorkflowLabel(env.name),
      env,
      platforms,
      nativeFlavor: nativeFlavors[env.name] ?? env.flavor,
    ),
  'Makefile': _renderMakefile(manifest, platforms, managed: managed),
};

/// Inert startup proof. A reader must regenerate it and check live source bytes.
String renderStarterSelection(
  EnvironmentManifest manifest,
  ModuleSelection selection, {
  List<String> platforms = ProjectGenerator.requiredPlatforms,
  Set<String> extensions = const {},
  ExtensionBundle? template,
  bool generatedExtensions = false,
  StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
}) => _renderStarterSelection(
  manifest,
  selection,
  renderStarterSources(
    manifest,
    selection,
    extensions: extensions,
    template: template,
    generatedExtensions: generatedExtensions,
    sourceVersion: sourceVersion,
  ),
  platforms,
  extensions: extensions,
  template: template,
  sourceVersion: sourceVersion,
);

String _renderStarterSelection(
  EnvironmentManifest manifest,
  ModuleSelection selection,
  Map<String, String> starterSources,
  List<String> platforms, {
  bool managed = false,
  Set<String> extensions = const {},
  ExtensionBundle? template,
  required StarterSourceVersion sourceVersion,
}) =>
    '${const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': 1,
      if (sourceVersion != StarterSourceVersion.legacy) starterSourceVersionKey: sourceVersion.wireValue,
      if (sourceVersion == StarterSourceVersion.observabilityWithoutAppearance) _starterAppearanceKey: false,
      if (managed) environmentProjectionVersionKey: managedEnvironmentProjectionVersion,
      if (extensions.isNotEmpty) officialStarterExtensionsKey: extensions.toList()..sort(),
      'template': ProjectCreationOptions.template,
      if (template != null) 'templateSnapshot': {'id': template.id, 'sha256': _hash(utf8.encode(template.canonicalText))},
      'projectName': manifest.projectName,
      if (manifest.displayName != EnvironmentManifest.defaults(projectName: manifest.projectName).displayName) 'displayName': manifest.displayName,
      'organization': manifest.organization,
      'composition': selection.composition,
      'modules': selection.modules,
      if (selection.disabledModules.isNotEmpty) 'disabledModules': selection.disabledModules,
      'providers': selection.planningProviders,
      'targets': platforms,
      'starterSha256': {for (final MapEntry(:key, :value) in starterSources.entries) key: sha256.convert(utf8.encode(value)).toString()},
    })}\n';

/// Creates a deterministic Flutter app with VF environment shells and tooling.
final class ProjectGenerator {
  ProjectGenerator(
    this.context, {
    this._flutterTimeout = const Duration(minutes: 3),
  });

  static const requiredPlatforms = ProjectCreationOptions.defaultPlatforms;
  static const acceptedPlatforms = ProjectCreationOptions.acceptedPlatforms;
  static const _androidGradlePath = 'android/app/build.gradle.kts';
  static const _androidManifestPath =
      'android/app/src/main/AndroidManifest.xml';
  static const _iosInfoPlistPath = 'ios/Runner/Info.plist';
  static const _iosProfileXcconfigPath = 'ios/Flutter/Profile.xcconfig';
  static const _iosPbxprojPath = 'ios/Runner.xcodeproj/project.pbxproj';

  final CommandContext context;
  final Duration _flutterTimeout;

  /// Builds the literal argv passed to the installed `flutter` binary.
  List<String> buildFlutterCreateArguments(
    ProjectCreateRequest request, {
    List<String> platforms = requiredPlatforms,
    String? scaffoldDirectory,
  }) => [
    '--no-version-check',
    'create',
    '--no-pub',
    '--offline',
    '--platforms=${platforms.join(',')}',
    '--org',
    request.organization,
    '--project-name',
    request.projectName,
    scaffoldDirectory ?? request.targetDirectory,
  ];

  /// Lists the deterministic thin overlay and targeted patch paths for dry-run.
  List<String> planDryRunFiles(
    EnvironmentManifest manifest, {
    ModuleSelection? selection,
    List<String> platforms = requiredPlatforms,
    ExtensionBundle? template,
    StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
  }) => [
    'pubspec.yaml',
    'lib/main.dart',
    'lib/framework/vf.dart',
    'lib/framework/starter_config.dart',
    if (selection?.hasRouter ?? !manifest.minimal) managedRoutesPath,
    starterSelectionPath,
    if (template != null) ...['vf.template.json', ...template.files.keys],
    if (sourceVersion.usesResolvedStartup) _starterSmokeTestPath,
    if (sourceVersion.usesAppearance) starterPreferencesSupportPath,
    ...starterUtilities(sourceVersion, manifest.projectName).keys,
    'vf.yaml',
    for (final env in manifest.environments) env.envFile,
    'config/.env.example',
    if (platforms.contains('android')) ...[
      _androidGradlePath,
      _androidManifestPath,
    ],
    if (platforms.contains('ios')) ...[
      _iosInfoPlistPath,
      _iosProfileXcconfigPath,
      for (final env in manifest.environments)
        for (final mode in const ['Debug', 'Profile', 'Release'])
          'ios/Flutter/$mode-${env.iosScheme}.xcconfig',
      for (final env in manifest.environments)
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/${env.iosScheme}.xcscheme',
      _iosPbxprojPath,
    ],
    '.vscode/launch.json',
    '.vscode/tasks.json',
    for (final env in manifest.environments) _intellijEnvironmentPath(env.name),
    'Makefile',
    'AGENTS.md',
    '.gitignore',
  ];

  /// Plans the thin VF-specific overlay and targeted patches over Flutter's scaffold.
  List<PlannedFileWrite> buildOverlayWrites(
    EnvironmentManifest manifest, {
    required ModuleSelection selection,
    String? existingPubspec,
    String? existingAndroidGradle,
    String? existingAndroidManifest,
    String? existingIosInfoPlist,
    String? existingPbxproj,
    bool hasExistingProfileXcconfig = false,
    List<String> platforms = requiredPlatforms,
    String? existingGitignore,
    bool includeScaffoldPatches = true,
    bool includeAppMedia = false,
    ExtensionBundle? template,
    StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
  }) {
    final includeProfileXcconfig =
        includeScaffoldPatches && !hasExistingProfileXcconfig;
    final starterSources = renderStarterSources(
      manifest,
      selection,
      template: template,
      sourceVersion: sourceVersion,
    );
    final environmentArtifacts = _renderEnvironmentArtifacts(
      manifest,
      selection,
      platforms,
      starterSources,
      template: template,
      sourceVersion: sourceVersion,
    );
    return <PlannedFileWrite>[
      if (template != null) ...[
        PlannedFileWrite(
          relativePath: 'vf.template.json',
          content: template.canonicalText,
        ),
      ],
      if (includeScaffoldPatches)
        PlannedFileWrite(
          relativePath: 'pubspec.yaml',
          content: _addDependencies(
            existingPubspec!,
            selection,
            includeStarterFont: platforms.contains('web'),
            includeAppMedia: includeAppMedia,
          ),
          allowOverwrite: true,
        ),
      PlannedFileWrite(
        relativePath: 'lib/main.dart',
        content: starterSources['lib/main.dart']!,
        allowOverwrite: true,
      ),
      for (final MapEntry(:key, :value) in starterSources.entries)
        if (key != 'lib/main.dart')
          PlannedFileWrite(relativePath: key, content: value),
      if (sourceVersion.usesResolvedStartup)
        PlannedFileWrite(
          relativePath: _starterSmokeTestPath,
          content: renderResolvedStarterSmokeTest(
            manifest.projectName,
            template,
            helpers: sourceVersion.usesDeveloperHelpers,
          ),
          allowOverwrite: true,
        ),
      for (final MapEntry(:key, :value) in starterUtilities(
        sourceVersion,
        manifest.projectName,
      ).entries)
        PlannedFileWrite(relativePath: key, content: value),
      if (selection.hasRouter)
        PlannedFileWrite(
          relativePath: managedRoutesPath,
          content: renderManagedRoutes(selection, const []),
        ),
      PlannedFileWrite(
        relativePath: starterSelectionPath,
        content: environmentArtifacts[starterSelectionPath]!,
      ),
      PlannedFileWrite(
        relativePath: 'vf.yaml',
        content: manifest
            .renderVfYaml()
            .replaceFirst(
              RegExp(r'^  composition: (full|minimal)$', multiLine: true),
              '  composition: ${selection.composition}\n  modules: [${selection.modules.join(', ')}]',
            )
            .replaceFirst(
              '    - android\n    - ios\n    - web\n',
              platforms.map((target) => '    - $target\n').join(),
            ),
        allowOverwrite: false,
      ),
      for (final env in manifest.environments)
        PlannedFileWrite(
          relativePath: env.envFile,
          content: manifest.renderEnvFile(env),
          allowOverwrite: false,
        ),
      PlannedFileWrite(
        relativePath: 'config/.env.example',
        content: manifest.renderEnvExample(),
        allowOverwrite: false,
      ),
      if (includeScaffoldPatches && platforms.contains('android')) ...[
        PlannedFileWrite(
          relativePath: _androidGradlePath,
          content: patchAndroidGradleKts(existingAndroidGradle!, manifest),
          allowOverwrite: true,
        ),
        PlannedFileWrite(
          relativePath: _androidManifestPath,
          content: patchAndroidManifest(
            existingAndroidManifest!,
            http: selection.modules.contains('http'),
          ),
          allowOverwrite: true,
        ),
      ],
      if (platforms.contains('ios')) ...[
        if (includeScaffoldPatches)
          PlannedFileWrite(
            relativePath: _iosInfoPlistPath,
            content: patchIosInfoPlist(existingIosInfoPlist!),
            allowOverwrite: true,
          ),
        if (includeProfileXcconfig)
          const PlannedFileWrite(
            relativePath: _iosProfileXcconfigPath,
            content: '#include "Generated.xcconfig"\n',
            allowOverwrite: false,
          ),
        for (final env in manifest.environments)
          for (final mode in const ['Debug', 'Profile', 'Release'])
            PlannedFileWrite(
              relativePath: 'ios/Flutter/$mode-${env.iosScheme}.xcconfig',
              content: _renderIosEnvXcconfig(mode, env),
              allowOverwrite: false,
            ),
        for (final env in manifest.environments)
          PlannedFileWrite(
            relativePath:
                'ios/Runner.xcodeproj/xcshareddata/xcschemes/${env.iosScheme}.xcscheme',
            content: _renderIosScheme(env),
            allowOverwrite: false,
          ),
        if (includeScaffoldPatches)
          PlannedFileWrite(
            relativePath: _iosPbxprojPath,
            content: patchIosPbxproj(
              existingPbxproj!,
              manifest,
              includeProfileXcconfigRef: includeProfileXcconfig,
            ),
            allowOverwrite: true,
          ),
      ],
      for (final MapEntry(:key, :value) in environmentArtifacts.entries)
        if (key != _starterConfigPath && key != starterSelectionPath)
          PlannedFileWrite(relativePath: key, content: value),
      PlannedFileWrite(
        relativePath: 'AGENTS.md',
        content: renderStockStarterAgents(
          manifest,
          platforms,
          helpers: sourceVersion.usesDeveloperHelpers,
          includeAppMedia: includeAppMedia,
        ),
        allowOverwrite: false,
      ),
      if (includeScaffoldPatches)
        PlannedFileWrite(
          relativePath: '.gitignore',
          content: _renderGitignore(existingGitignore),
          allowOverwrite: true,
        ),
    ];
  }

  /// Creates or previews the canonical command options through one executor.
  Future<ProjectGenerationResult> create(
    ProjectCreationOptions options, {
    required bool dryRun,
    void Function(Map<String, Object?>)? reportIntent,
    ExtensionBundle? template,
    Future<void> Function()? verifyTemplate,
  }) => _generate(
    ProjectCreateRequest(
      projectName: options.name,
      targetDirectory: options.targetDirectory,
      organization: options.organization,
      minimal: options.selection.composition == 'minimal',
      dryRun: dryRun,
    ),
    selection: options.selection,
    displayName: options.displayName,
    platforms: options.platforms,
    flutter: options.flutter,
    git: options.git,
    reportIntent: reportIntent,
    replayArguments: options.replayArguments,
    template: template,
    verifyTemplate: verifyTemplate,
    sourceVersion: options.appearance
        ? StarterSourceVersion.observability
        : StarterSourceVersion.observabilityWithoutAppearance,
  );

  /// Retains the programmatic starter with the original default targets.
  Future<ProjectGenerationResult> generate(
    ProjectCreateRequest request, {
    ModuleSelection? selection,
  }) => _generate(
    request,
    selection: selection ?? ModuleSelection(minimal: request.minimal),
  );

  Future<ProjectGenerationResult> _generate(
    ProjectCreateRequest request, {
    required ModuleSelection selection,
    String? displayName,
    List<String> platforms = requiredPlatforms,
    String? flutter,
    bool git = false,
    void Function(Map<String, Object?>)? reportIntent,
    List<String> replayArguments = const [],
    ExtensionBundle? template,
    Future<void> Function()? verifyTemplate,
    StarterSourceVersion sourceVersion = StarterSourceVersion.observability,
  }) async {
    final manifest = buildStarterManifest(
      projectName: request.projectName,
      organization: request.organization,
      minimal: selection.composition == 'minimal',
      displayName: displayName,
      declareEnvironmentRoles: true,
    );
    final issues = manifest.validate();
    if (issues.isNotEmpty ||
        request.projectName != request.projectName.trim()) {
      throw ProjectGenerationException(
        issues.isEmpty
            ? 'Supply an unpadded Dart package name.'
            : issues.join('\n'),
        exitCode: 64,
      );
    }

    final target = Directory(request.targetDirectory);
    final destinationSegments = target.absolute.uri.pathSegments.where(
      (segment) => segment.isNotEmpty,
    );
    if (destinationSegments.isEmpty) {
      throw const ProjectGenerationException('Choose a new project directory.');
    }
    final destinationName = destinationSegments.last;
    final parent = target.parent;
    if (!await parent.exists()) {
      throw ProjectGenerationException(
        'Output parent "${parent.path}" must already exist. Choose an existing parent with --output.',
      );
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw ProjectGenerationException(
        'Target path "${target.path}" already exists. Choose a new project name or output parent.',
      );
    }

    final plannedPaths = planDryRunFiles(
      manifest,
      selection: selection,
      platforms: platforms,
      template: template,
      sourceVersion: sourceVersion,
    );
    final knownWrites = buildOverlayWrites(
      manifest,
      selection: selection,
      platforms: platforms,
      includeScaffoldPatches: false,
      includeAppMedia: true,
      template: template,
      sourceVersion: sourceVersion,
    );
    final known = {
      for (final write in knownWrites)
        write.relativePath: _hash(utf8.encode(write.content)),
    };
    final requiredAnchors = [
      'pubspec.yaml',
      'lib/main.dart',
      if (platforms.contains('android')) ...[
        _androidGradlePath,
        _androidManifestPath,
      ],
      if (platforms.contains('ios')) ...[_iosInfoPlistPath, _iosPbxprojPath],
      if (platforms.contains('web')) 'web/index.html',
      if (platforms.contains('macos')) 'macos/Runner.xcodeproj/project.pbxproj',
      if (platforms.contains('windows')) 'windows/CMakeLists.txt',
      if (platforms.contains('linux')) 'linux/CMakeLists.txt',
    ];
    final flutterArgs = buildFlutterCreateArguments(
      request,
      platforms: platforms,
      scaffoldDirectory: '<private-stage>/${request.projectName}',
    );
    final intent = <String, Object?>{
      'schemaVersion': 1,
      'recipe': 'vf.create',
      'template': template?.id ?? ProjectCreationOptions.template,
      if (template != null)
        'templateSha256': _hash(utf8.encode(template.canonicalText)),
      'destination': target.absolute.path,
      'destinationPreimage': 'absent',
      'platforms': platforms,
      'composition': selection.composition,
      'providers': selection.planningProviders,
      'dependencyIntents': _starterDependencies(
        selection,
        includeAppMedia: true,
      ),
      'knownOverlaySha256': known,
      'scaffoldDerivedOverlayPaths': plannedPaths
          .where((path) => !known.containsKey(path))
          .toList(),
      'requiredScaffoldAnchors': requiredAnchors,
      'transactionMetadata': '.vf/retained-transaction-*',
      'toolSteps': [
        {
          'tool': flutter ?? 'flutter (PATH)',
          'arguments': flutterArgs,
          'scope': 'private-stage',
          'effect': 'Flutter platform scaffold',
        },
        if (git)
          {
            'tool': 'git',
            'arguments': _gitInitArguments,
            'scope': 'private-stage',
            'effect': 'Local repository initialization',
          },
      ],
    };
    final intentId = _hash(utf8.encode(jsonEncode(intent)));
    final commonReport = <String, Object?>{
      'planId': intentId,
      'plan': intent,
      'replayArguments': replayArguments,
    };

    ProjectGenerationResult result(List<String> files) =>
        ProjectGenerationResult(
          projectName: request.projectName,
          projectDirectory: request.targetDirectory,
          minimal: selection.composition == 'minimal',
          dryRun: request.dryRun,
          flutterArguments: flutterArgs,
          generatedFiles: files,
          environments: [for (final env in manifest.environments) env.name],
        );

    if (request.dryRun) {
      reportIntent?.call({
        ...commonReport,
        'fileOutcome': 'planned',
        'dependencyOutcome': 'not_requested',
      });
      return result(plannedPaths);
    }

    final probe = ToolchainProbe(context);
    late final FlutterToolInvocation tool;
    try {
      final published = await GeneratedFileTransaction.publishNewProject(
        parent: parent.path,
        name: destinationName,
        preflight: () async {
          await verifyTemplate?.call();
          try {
            tool = await probe.selectFlutter(flutter);
            final check = await probe.checkFlutter(tool);
            if (!check.passed) throw ProjectGenerationException(check.message);
            await probe.requireCreateCache(tool);
          } on FormatException catch (error) {
            throw ProjectGenerationException(error.message);
          }
        },
        materialize: (stage) async {
          final arguments = buildFlutterCreateArguments(
            request,
            platforms: platforms,
            scaffoldDirectory: stage,
          );
          await _runCreationStep(
            tool.executable,
            [...tool.prefix, ...arguments],
            'flutter create',
            workingDirectory: context.workingDirectory,
          );
          for (final path in [
            '.git',
            '.dart_tool/package_config.json',
            '.dart_tool/package_graph.json',
            for (final target in acceptedPlatforms)
              if (!platforms.contains(target)) target,
          ]) {
            if (await FileSystemEntity.type(
                  '$stage/$path',
                  followLinks: false,
                ) !=
                FileSystemEntityType.notFound) {
              throw ProjectGenerationException(
                'Unexpected scaffold effect at "$path". Check the selected Flutter tool and retry.',
              );
            }
          }
          final transaction = GeneratedFileTransaction(rootDirectory: stage);
          final anchors = await transaction.readNewProjectAnchors(
            {...plannedPaths, ...requiredAnchors}.toList(),
          );
          for (final path in requiredAnchors) {
            if (anchors[path] == null) {
              throw ProjectGenerationException(
                'Missing expected Flutter scaffold file "$path".',
              );
            }
          }
          String? source(String path) =>
              anchors[path] == null ? null : utf8.decode(anchors[path]!);
          final pubspec = source('pubspec.yaml')!;
          final Object? scaffoldManifest = loadYaml(pubspec);
          if (scaffoldManifest is! YamlMap ||
              scaffoldManifest['name'] != request.projectName) {
            throw const ProjectGenerationException(
              'The Flutter scaffold pubspec does not declare the requested project name.',
            );
          }
          final writes = buildOverlayWrites(
            manifest,
            selection: selection,
            platforms: platforms,
            existingPubspec: pubspec,
            existingAndroidGradle: source(_androidGradlePath),
            existingAndroidManifest: source(_androidManifestPath),
            existingIosInfoPlist: source(_iosInfoPlistPath),
            existingPbxproj: source(_iosPbxprojPath),
            hasExistingProfileXcconfig:
                anchors[_iosProfileXcconfigPath] != null,
            existingGitignore: source('.gitignore'),
            includeAppMedia: true,
            template: template,
            sourceVersion: sourceVersion,
          );
          final overlay = await transaction.applyReviewed(
            writes,
            transactionId: intentId,
            expectedSha256: {
              for (final write in writes)
                write.relativePath: switch (anchors[write.relativePath]) {
                  final image? => _hash(image),
                  null => null,
                },
            },
          );
          if (git) {
            await _runCreationStep(
              'git',
              _gitInitArguments,
              'git init',
              workingDirectory: stage,
            );
            if (await FileSystemEntity.type(
                  '$stage/.git',
                  followLinks: false,
                ) !=
                FileSystemEntityType.directory) {
              throw const ProjectGenerationException(
                'Git did not initialize in private staging. Check Git configuration and retry.',
              );
            }
          }
          await verifyTemplate?.call();
          return overlay.writtenPaths;
        },
      );
      reportIntent?.call({
        ...commonReport,
        'selectedFlutter': tool.launcher,
        'flutterProcessExecutable': tool.executable,
        'realizedSha256': published.realizedSha256,
        if (published.cleanupWarning case final String warning)
          'cleanupWarning': warning,
        'fileOutcome': 'committed',
        'dependencyOutcome': 'not_requested',
        if (git) 'gitOutcome': 'initialized',
      });
      return result(published.result);
    } on TransactionException catch (error) {
      throw ProjectGenerationException(
        error.message,
        conflicts: error.conflicts,
      );
    } on FileSystemException catch (error) {
      throw ProjectGenerationException(error.toString());
    } on YamlException {
      throw const ProjectGenerationException(
        'Flutter generated an invalid pubspec.yaml.',
      );
    }
  }

  Future<void> _runCreationStep(
    String executable,
    List<String> arguments,
    String label, {
    required String workingDirectory,
  }) async {
    try {
      final result = await runSetupProcess(
        context.runProcess,
        executable,
        arguments,
        workingDirectory: workingDirectory,
        timeout: _flutterTimeout,
      );
      if (result.exitCode != 0) {
        final detail = result.stderr.trim().isNotEmpty
            ? result.stderr.trim()
            : result.stdout.trim();
        throw ProjectGenerationException(
          '$label failed with exit code ${result.exitCode}.'
          '${detail.isEmpty ? '' : '\n$detail'}',
        );
      }
    } on ProcessException {
      throw ProjectGenerationException(
        'Could not start $label. Check "$executable" and the installed toolchain.',
      );
    } on TimeoutException {
      throw ProjectGenerationException(
        '$label timed out. Check the selected tool before retrying.',
      );
    }
  }
}

const _gitInitArguments = ['init', '--quiet', '--template='];
String _hash(List<int> bytes) => sha256.convert(bytes).toString();

Map<String, String> _starterDependencies(
  ModuleSelection selection, {
  required bool includeAppMedia,
}) => {
  for (final package in selection.packages)
    package: ModuleSelection.packageConstraint,
  if (includeAppMedia) appMediaPackage: appMediaConstraint,
};

String _addDependencies(
  String source,
  ModuleSelection selection, {
  required bool includeStarterFont,
  required bool includeAppMedia,
}) {
  final Object? document;
  try {
    document = loadYaml(source);
  } on YamlException {
    throw const ProjectGenerationException(
      'Invalid YAML in the Flutter-generated pubspec.yaml.',
    );
  }
  final dependencies = document is YamlMap ? document['dependencies'] : null;
  if (dependencies is! YamlMap || !dependencies.containsKey('flutter')) {
    throw const ProjectGenerationException(
      'Expected a Flutter dependency in the scaffold pubspec.yaml.',
    );
  }
  final key = dependencies.nodes.keys.whereType<YamlNode>().first;
  final indent = key.span.start.column;
  final offset = key.span.start.offset - indent;
  if (indent == 0 ||
      !RegExp(r'^ +$')
          .hasMatch(source.substring(offset, key.span.start.offset))) {
    throw const ProjectGenerationException(
      'Expected an indented dependency block in the Flutter pubspec.yaml.',
    );
  }
  final newline = source.contains('\r\n') ? '\r\n' : '\n';
  final additions = StringBuffer();
  for (final MapEntry(key: package, value: constraint) in _starterDependencies(
    selection,
    includeAppMedia: includeAppMedia,
  ).entries) {
    if (!dependencies.containsKey(package)) {
      additions.write("${' ' * indent}$package: $constraint$newline");
    } else if (dependencies[package] != constraint) {
      throw ProjectGenerationException(
        'The scaffold already declares a different $package dependency.',
      );
    }
  }
  final patched = source.replaceRange(offset, offset, additions.toString());
  return includeStarterFont ? _addStarterFont(patched, newline) : patched;
}

String _addStarterFont(String source, String newline) {
  final document = loadYaml(source) as YamlMap;
  final configuration = document['flutter'];
  const fonts = [
    '  fonts:',
    '    - family: Roboto',
    '      fonts:',
    '        - asset: packages/vf_flutter/starter_fonts/Roboto-Regular.ttf',
    '        - asset: packages/vf_flutter/starter_fonts/Roboto-Bold.ttf',
    '          weight: 700',
  ];
  if (configuration is YamlMap) {
    // Preserve an explicitly authored font declaration in a custom scaffold.
    if (configuration.containsKey('fonts')) return source;
    final key = configuration.nodes.keys.whereType<YamlNode>().firstOrNull;
    if (key != null && key.span.start.column == 2) {
      final offset = key.span.start.offset - 2;
      return source.replaceRange(
        offset,
        offset,
        '${fonts.join(newline)}$newline',
      );
    }
  } else if (configuration == null && !document.containsKey('flutter')) {
    final suffix = source.endsWith(newline) ? '' : newline;
    return '$source${suffix}flutter:$newline${fonts.join(newline)}$newline';
  }
  throw const ProjectGenerationException(
    'Expected a block-style Flutter configuration in the scaffold pubspec.yaml.',
  );
}

String _renderMainDart(
  EnvironmentManifest manifest,
  ModuleSelection selection, {
  bool generatedLocalization = false,
  ExtensionBundle? template,
}) {
  final router = selection.hasActiveRouter;
  final i18n = selection.hasActiveI18n;
  final home =
      template != null &&
      template.files.containsKey(
        'lib/${template.templateLayout!.featureRoot}/home/home_page.dart',
      );
  final setup = <String>[
    if (router)
      '        final mount = await app.runtime.require(\n'
          '          VfFlutterCapabilities.routerMount,\n'
          '        );\n'
          '        router = mount.routerConfig;',
    if (i18n)
      '        localization = await app.runtime.require(\n'
          '          VfLocalizationModule.capability,\n'
          '        );\n'
          '        final root = app.runtime.root;\n'
          '        if (root.isRegistered(VfLocalizationModule.catalogKey)) {\n'
          '          catalog = await root.findAsync(VfLocalizationModule.catalogKey);\n'
          '        }',
  ].join('\n');
  final start = setup.isEmpty
      ? '() =>\n'
            '        startVf(settings: config, additionalModules: additionalModules)'
      : '''() async {
      final app = await startVf(
        settings: config,
        additionalModules: additionalModules,
      );
      try {
$setup
        return app;
      } catch (_) {
        await app.close();
        rethrow;
      }
    }''';
  final declarations = [
    if (router) '  late RouterConfig<Object> router;',
    if (i18n) ...[
      '  TranslationCatalog? catalog;',
      '  late VfLocalization localization;',
    ],
  ];
  final builder = switch ((router, i18n)) {
    (true, true) =>
      '''(_) => MyApp(
      config: config,
      router: router,
      catalog: catalog,
      localization: localization,
    )''',
    (false, true) =>
      '(_) =>\n'
          '        MyApp(config: config, catalog: catalog, localization: localization)',
    _ => '(_) => MyApp(config: config${router ? ', router: router' : ''})',
  };
  final options = switch ((router, i18n)) {
    (true, true) =>
      '''

    super.key,
    this.config,
    this.router,
    this.catalog,
    this.localization,
  ''',
    (false, true) => 'super.key, this.config, this.catalog, this.localization',
    _ => 'super.key, this.config${router ? ', this.router' : ''}',
  };
  final catalogOptions =
      '''
      localizationsDelegates: [
${generatedLocalization ? '        KeyedLocalization.widgetsDirectionDelegate(),\n' : ''}        if (catalog case final catalog?)
          catalog.delegate
        else if (localization case final localization?)
          _StarterLocalizationDelegate(localization),
      ],
      supportedLocales: catalog?.supportedLocales ?? const [Locale('en')],
      localeListResolutionCallback: catalog?.localeListResolutionCallback,''';
  return '''
${i18n ? "import 'package:flutter/foundation.dart' show SynchronousFuture;\n" : ''}import 'package:material_ui/material_ui.dart';

import 'framework/vf.dart';
${home ? "import '${template.templateLayout!.featureRoot}/home/home_page.dart';\n" : ''}
void main() => runApp(createApp());

/// Creates the starter widget with optional application modules.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
${declarations.isEmpty ? '' : '${declarations.join('\n')}\n'}  return VfApp(
    start: $start,
    builder: $builder,
  );
}

/// Root widget for the generated ${manifest.displayName} starter application.
class MyApp extends StatelessWidget {
  const MyApp({$options});

  final VfStarterConfig? config;
${router ? '  final RouterConfig<Object>? router;\n' : ''}${i18n ? '  final TranslationCatalog? catalog;\n  final VfLocalization? localization;\n' : ''}
  @override
  Widget build(BuildContext context) {
    final settings = config ?? VfStarterConfig.fromEnvironment();
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
    );
${router ? '''    if (router != null) {
      return MaterialApp.router(
        title: settings.appName,
        theme: theme,
        routerConfig: router,
${i18n ? '${catalogOptions.split('\n').map((l) => '  $l').join('\n')}\n' : ''}      );
    }
''' : ''}    return MaterialApp(
      title: settings.appName,
      theme: theme,
${i18n ? '$catalogOptions\n' : ''}      home: ${home ? 'vfTemplateHome()' : 'VfStarterApp(config: settings)'},
    );
  }
}
${i18n ? '''

/// Makes the selected portable lookup available to this starter's widgets.
final class _StarterLocalizationDelegate
    extends LocalizationsDelegate<VfLocalization> {
  const _StarterLocalizationDelegate(this.localization);

  final VfLocalization localization;

  @override
  bool isSupported(Locale locale) => locale == const Locale('en');

  @override
  Future<VfLocalization> load(Locale locale) => SynchronousFuture(localization);

  @override
  bool shouldReload(_StarterLocalizationDelegate old) =>
      !identical(old.localization, localization);
}
''' : ''}''';
}

String _renderStarterConfig(
  EnvironmentManifest manifest, {
  required bool managed,
  required Map<String, String> nativeFlavors,
  required bool resolved,
  required bool observability,
}) {
  // Markerless projects use the historical literal bytes in their proof.
  String literal(String value, {bool displayName = false}) => managed
      ? _dartString(value)
      : "'${displayName ? value.replaceAll("'", r"\'") : value}'";

  final defaults = manifest.environments
      .map(
        (env) =>
            '''
    ${literal(env.name)}: VfStarterConfig(
      environment: ${literal(env.name)},
      role: VfEnvironmentRole.${env.resolvedRole.name},
      appName: ${literal(env.displayName, displayName: true)},
      apiUrl: ${literal(env.apiUrl)},
      webOrigin: ${literal(env.webOrigin)},
      storageNamespace: ${literal(env.storageNamespace)},
      logLevel: ${literal(env.logLevel)},
      inspectionEnabled: ${env.debugInspectionEnabled},
      mcpEnabled: ${env.mcpEnabled},
${observability && env.logConsole != null ? '      consoleLogging: ${env.logConsole},\n' : ''}${observability && env.logExport != null ? '      eventExportEnabled: ${env.logExport},\n' : ''}    ),''',
      )
      .join('\n');
  final defaultEnvironment = literal(manifest.defaultEnvironment);
  final environmentDefine = managed
      ? '''
    const environment = String.fromEnvironment(
      'VF_ENV',
      defaultValue: $defaultEnvironment,
    );'''
      : "    const environment = String.fromEnvironment('VF_ENV', defaultValue: $defaultEnvironment);";
  final nativeFlavorDeclaration = nativeFlavors.isEmpty
      ? ''
      : '''

  static const _nativeFlavors = {
${nativeFlavors.entries.map((entry) => '    ${literal(entry.key)}: ${literal(entry.value)},').join('\n')}
  };''';
  final flavorInputs = resolved
      ? '''    const hasLaunchFlavor = bool.hasEnvironment('VF_NATIVE_FLAVOR');
    const launchFlavor = String.fromEnvironment('VF_NATIVE_FLAVOR');'''
      : '''    const launchFlavor = bool.hasEnvironment('VF_NATIVE_FLAVOR')
        ? String.fromEnvironment('VF_NATIVE_FLAVOR')
        : null;''';
  final flavorValidation = switch ((resolved, nativeFlavors.isEmpty)) {
    (true, true) =>
      '''
    final expectedFlavor = hasLaunchFlavor ? launchFlavor : environment;
    if (!kIsWeb &&
        (hasLaunchFlavor || appFlavor != null) &&
        appFlavor != expectedFlavor) {''',
    (true, false) =>
      '''
    final expectedFlavor = _nativeFlavors[environment];
    if (!kIsWeb &&
        (expectedFlavor == null ||
            appFlavor != expectedFlavor ||
            (hasLaunchFlavor && launchFlavor != expectedFlavor))) {''',
    (false, true) =>
      '''
    final expectedFlavor =
        launchFlavor ?? (appFlavor == null ? null : environment);
    if (!kIsWeb && appFlavor != expectedFlavor) {''',
    (false, false) =>
      '''
    final expectedFlavor = _nativeFlavors[environment];
    if (!kIsWeb &&
        (expectedFlavor == null ||
            appFlavor != expectedFlavor ||
            (launchFlavor != null && launchFlavor != expectedFlavor))) {''',
  };
  return '''
part of 'vf.dart';

/// Public settings for the selected environment.
final class VfStarterConfig {
  const VfStarterConfig({
    required this.environment,
    required this.appName,
    required this.apiUrl,
    required this.webOrigin,
    required this.storageNamespace,
    required this.logLevel,
    ${resolved ? 'required this.role' : 'this.role'},
    ${resolved ? 'required this.inspectionEnabled' : 'this.inspectionEnabled'},
    this.mcpEnabled = false,
${observability ? '''    bool? consoleLogging,
    this.eventExportEnabled = false,
  }) : consoleLogging = consoleLogging ?? role != VfEnvironmentRole.production;''' : '  });'}

  static const _defaults = {
$defaults
  };$nativeFlavorDeclaration

  factory VfStarterConfig.fromEnvironment() {
$environmentDefine
    final defaults = _defaults[environment];
    if (defaults == null) {
      throw const VfFailure(
        code: VfConfigErrorCodes.unknownEnvironment,
        operation: 'starter.config',
        message: 'Select a declared VF environment.',
      );
    }
    return VfStarterConfig(
      environment: environment,
      role: defaults.role,
      appName: const bool.hasEnvironment('VF_APP_NAME')
          ? const String.fromEnvironment('VF_APP_NAME')
          : defaults.appName,
      apiUrl: const bool.hasEnvironment('VF_API_URL')
          ? const String.fromEnvironment('VF_API_URL')
          : defaults.apiUrl,
      webOrigin: const bool.hasEnvironment('VF_WEB_ORIGIN')
          ? const String.fromEnvironment('VF_WEB_ORIGIN')
          : defaults.webOrigin,
      storageNamespace: const bool.hasEnvironment('VF_STORAGE_NAMESPACE')
          ? const String.fromEnvironment('VF_STORAGE_NAMESPACE')
          : defaults.storageNamespace,
      logLevel: const bool.hasEnvironment('VF_LOG_LEVEL')
          ? const String.fromEnvironment('VF_LOG_LEVEL')
          : defaults.logLevel,
      inspectionEnabled: const bool.hasEnvironment('VF_DEBUG_INSPECTION')
          ? const bool.fromEnvironment('VF_DEBUG_INSPECTION')
          : defaults.inspectionEnabled,
      mcpEnabled: const bool.hasEnvironment('VF_MCP_ENABLED')
          ? const bool.fromEnvironment('VF_MCP_ENABLED')
          : defaults.mcpEnabled,
${observability ? '''      consoleLogging: const bool.hasEnvironment('VF_LOG_CONSOLE')
          ? const bool.fromEnvironment('VF_LOG_CONSOLE')
          : defaults.consoleLogging,
      eventExportEnabled: const bool.hasEnvironment('VF_LOG_EXPORT')
          ? const bool.fromEnvironment('VF_LOG_EXPORT')
          : defaults.eventExportEnabled,
''' : ''}    );
  }

  final String environment;
  final VfEnvironmentRole${resolved ? '' : '?'} role;
  final String appName;
  final String apiUrl;
  final String webOrigin;
  final String storageNamespace;
  final String logLevel;
  final bool${resolved ? '' : '?'} inspectionEnabled;
  final bool mcpEnabled;
${observability ? '  final bool consoleLogging;\n  final bool eventExportEnabled;\n' : ''}
  VfAppConfig toAppConfig() {
$flavorInputs
$flavorValidation
      throw const VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: 'starter.config',
        message: 'Run with vf or select the native flavor configured for this environment.',
      );
    }
    return VfAppConfig(
      appId: ${literal('${manifest.organization}.${manifest.projectName}')},
      selectedEnvironment: environment,
      actualPlatformIdentity: kIsWeb
          ? VfPlatformIdentity(
              target: VfPlatformTarget.web,
              webOrigin: Uri.base,
            )
          : null,
      environments: {
        for (final entry in _defaults.entries)
          entry.key: (entry.key == environment ? this : entry.value)._typed(),
      },
    );
  }

  VfEnvironmentConfig _typed() => VfEnvironmentConfig(
    name: environment,
    role: ${resolved ? 'role' : 'role ?? _defaults[environment]?.role'},
    apiBaseUrl: Uri.tryParse(apiUrl),
    storageNamespace: storageNamespace,
    inspectionEnabled: inspectionEnabled,
    mcpEnabled: mcpEnabled,
    platformIdentity: kIsWeb
        ? VfPlatformIdentity(
            target: VfPlatformTarget.web,
            webOrigin: Uri.tryParse(webOrigin),
          )
        : null,
    values: {'appName': appName, 'logLevel': logLevel},
  );
}
''';
}

final _dartStringEscape = RegExp(r'''['\\$\x00-\x1f\x7f\u2028\u2029]''');

String _dartString(String value) =>
    "'${value.replaceAllMapped(_dartStringEscape, (match) {
      final character = match[0]!;
      return switch (character) {
        "'" || r'\' || r'$' => '\\$character',
        _ => '\\u${character.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
      };
    })}'";

String _renderVfFacade(
  ModuleSelection selection,
  Set<String> extensions, {
  ExtensionBundle? template,
  bool generatedExtensions = false,
  required bool resolved,
  required bool appearance,
  required bool helpers,
  required bool observability,
}) {
  final home =
      template != null &&
      template.files.containsKey(
        'lib/${template.templateLayout!.featureRoot}/home/home_page.dart',
      );
  final router = selection.hasActiveRouter;
  final i18n = selection.hasActiveI18n;
  final guarded = extensions.contains('guards');
  final additionalTranslations = extensions.contains('localization');
  final additionalDeclarations = extensions.contains('modules');
  final moduleInput = additionalDeclarations || generatedExtensions
      ? 'startupModules'
      : 'additionalModules';
  final customStorage = !selection.full && selection.hasActiveStorage;
  final disabled = selection.disabledModules.isEmpty
      ? ''
      : '    disabledModules: const {${selection.disabledModules.map(_dartString).join(', ')}},\n';
  final officialOptions = [
    if (router) 'routes: _routes(config)',
    if (i18n) 'catalog: _catalog()',
    if (guarded) 'guard: vfGeneratedGuard',
  ];
  final officialModules = guarded
      ? '''VfOfficialModuleSet(
          ${officialOptions.join(',\n          ')},
        )'''
      : 'VfOfficialModuleSet(${officialOptions.join(', ')})';
  final declarations =
      (guarded ? selection.declarationsWithGuard() : selection.declarations)
          .map(
            (declaration) =>
                declaration.split('\n').map((line) => '      $line').join('\n'),
          )
          .join(',\n');
  final localizationMountExport = resolved && i18n && !selection.full
      ? "\nexport 'package:vf_i18n/vf_i18n.dart' show VfLocalizationMount;"
      : '';
  final logOptions = observability
      ? '''    logSinks: config.consoleLogging ? const [VfConsoleLogSink()] : const [],
    eventSinks: config.eventExportEnabled ? eventSinks : const [],
'''
      : '';
  return '''
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;
import 'package:material_ui/material_ui.dart';
${selection.directives(exporting: false).join('\n')}

${appearance ? "import '../utils/app_preferences_menu.dart';\nimport '../utils/app_translations.dart';\n" : ''}${home && router ? "import '../${template.templateLayout!.featureRoot}/home/home_page.dart';\n" : ''}${generatedExtensions ? "import 'generated_extensions.dart';\n" : ''}${additionalTranslations ? "import 'generated_localization.dart';\n" : ''}${additionalDeclarations ? "import 'generated_modules.dart';\n" : ''}${router ? "import 'generated_routes.dart';\n" : ''}${router || additionalTranslations || additionalDeclarations || appearance ? '\n' : ''}${selection.directives(exporting: true, includeTypedNavigation: extensions.isNotEmpty, includeStateHelpers: helpers).join('\n')}$localizationMountExport

part 'starter_config.dart';

/// Starts one independent runtime. Mount it with VfApp or close it explicitly.
Future<VfFlutterBootstrap> startVf({
  VfStarterConfig? settings,
${selection.full ? '  VfOfficialModuleSet? modules,\n' : ''}  Iterable<VfModule> additionalModules = const [],
${observability ? '  Iterable<VfEventSink> eventSinks = const [],\n' : ''}}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
${additionalDeclarations || generatedExtensions ? '''  final startupModules = <VfModule>[
${additionalDeclarations ? '    ...vfGeneratedModules(),\n' : ''}${generatedExtensions ? '    ...vfGeneratedExtensions(),\n' : ''}    ...additionalModules,
  ];
''' : ''}${customStorage ? '  final extensions = List<VfModule>.unmodifiable($moduleInput);\n' : ''}${selection.full ? '''  return VfFullApp.start(
    config: config.toAppConfig(),
    modules:
        modules ??
        $officialModules,
    additionalModules: $moduleInput,
$logOptions$disabled${router ? '    requireRouterMount: true,\n' : ''}  );''' : '''  return VfFlutterBootstrap.start(
    config: config.toAppConfig(),
$logOptions${selection.modules.isEmpty ? '    modules: $moduleInput,' : '''    declareModules: (validated, diagnostics, policy) => [
$declarations,
      ...${customStorage ? 'extensions' : moduleInput},
    ],'''}${disabled.isEmpty ? '' : '\n${disabled.trimRight()}'}${router ? '\n    requireRouterMount: true,' : ''}
  );'''}
}
${customStorage ? '''

VfStorageNamespace _storageNamespace(
  VfValidatedConfig config,
  List<VfModule> extensions,
  String providerId,
  VfCapabilityKey<Object> capability, {
  bool supported = true,
}) {
  final displaced = extensions.any(
    (extension) =>
        extension.replaces[capability.id] == providerId &&
        extension.providedCapabilities.containsKey(capability),
  );
  // Keep the provider's declaration for preflight even when it cannot activate.
  return supported && !displaced
      ? VfStorageNamespace.fromConfig(config)
      : VfStorageNamespace(appId: 'vf', environment: 'inactive');
}
''' : ''}${router ? '''

List<VfRouteDefinition> _routes(VfStarterConfig config) => [
  VfRouteDefinition(
    path: '/',
    name: 'home',
    builder: (_, _) => ${home ? 'vfTemplateHome()' : 'VfStarterApp(config: config)'},
  ),
  ...vfGeneratedRoutes(),
];
''' : ''}${i18n ? '''

TranslationCatalog _catalog() => TranslationCatalog${additionalTranslations ? '.modular' : ''}(
  fallbackLocale: 'en',
${additionalTranslations ? '  modules: vfGeneratedTranslations,\n' : ''}${appearance ? '  translations: appTranslations,' : '''  translations: const {
    'en': {'increment': 'Increment'},
  },'''}
);
''' : ''}
class VfStarterApp extends StatefulWidget {
  const VfStarterApp({super.key, required this.config});

  final VfStarterConfig config;

  @override
  State<VfStarterApp> createState() => _VfStarterAppState();
}

class _VfStarterAppState extends State<VfStarterApp> {
  int _counter = 0;

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
${i18n ? '''    final localization = Localizations.of<VfLocalization>(
      context,
      VfLocalization,
    );
''' : ''}${appearance ? (i18n ? '''    String label(String key) {
      final translated = localization?.translate(key);
      return translated == null || translated == key ? appDefaultLabel(key) : translated;
    }
''' : '''    final label = appDefaultLabel;
''') : ''}    return Scaffold(
      appBar: AppBar(${appearance ? '''
        title: Text(config.appName),
        actions: ${helpers && i18n ? '[AppPreferencesMenu(label: label)]' : 'const [AppPreferencesMenu()]'},
      ''' : 'title: Text(config.appName)'}),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${appearance ? "\${label('starter.environment')}" : 'Environment'}: \${config.environment}'),
            Text('API: \${config.apiUrl}'),
            Text('${appearance ? "\${label('starter.storageNamespace')}" : 'Namespace'}: \${config.storageNamespace}'),
            const SizedBox(height: 16),
            Text(
              '\$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _counter++),
        tooltip: ${appearance
      ? "label('increment')"
      : i18n
      ? "localization?.translate('increment') ?? 'Increment'"
      : "'Increment'"},
        child: const Icon(Icons.add),
      ),
    );
  }
}
''';
}

String _renderIosEnvXcconfig(String mode, EnvironmentSpec env) =>
    '''
#include "$mode.xcconfig"
PRODUCT_BUNDLE_IDENTIFIER = ${env.iosBundleId}
APP_DISPLAY_NAME = ${env.displayName}
INFOPLIST_KEY_CFBundleDisplayName = ${env.displayName}
''';

String _renderIosScheme(EnvironmentSpec env) {
  final scheme = env.iosScheme;
  return '''
<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1510"
   version = "1.3">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <PreActions>
         <ExecutionAction
            ActionType = "Xcode.IDEStandardExecutionActionsCore.ExecutionActionType.ShellScriptAction">
            <ActionContent
               title = "Run Prepare Flutter Framework Script"
               scriptText = "/bin/sh &quot;\$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh&quot; prepare&#10;">
               <EnvironmentBuildable>
                  <BuildableReference
                     BuildableIdentifier = "primary"
                     BlueprintIdentifier = "97C146ED1CF9000F007C117D"
                     BuildableName = "Runner.app"
                     BlueprintName = "Runner"
                     ReferencedContainer = "container:Runner.xcodeproj">
                  </BuildableReference>
               </EnvironmentBuildable>
            </ActionContent>
         </ExecutionAction>
      </PreActions>
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "97C146ED1CF9000F007C117D"
               BuildableName = "Runner.app"
               BlueprintName = "Runner"
               ReferencedContainer = "container:Runner.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug-$scheme"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      customLLDBInitFile = "\$(SRCROOT)/Flutter/ephemeral/flutter_lldbinit"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <MacroExpansion>
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "97C146ED1CF9000F007C117D"
            BuildableName = "Runner.app"
            BlueprintName = "Runner"
            ReferencedContainer = "container:Runner.xcodeproj">
         </BuildableReference>
      </MacroExpansion>
      <Testables>
         <TestableReference
            skipped = "NO"
            parallelizable = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "331C8080294A63A400263BE5"
               BuildableName = "RunnerTests.xctest"
               BlueprintName = "RunnerTests"
               ReferencedContainer = "container:Runner.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug-$scheme"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      customLLDBInitFile = "\$(SRCROOT)/Flutter/ephemeral/flutter_lldbinit"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      enableGPUValidationMode = "1"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "97C146ED1CF9000F007C117D"
            BuildableName = "Runner.app"
            BlueprintName = "Runner"
            ReferencedContainer = "container:Runner.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Profile-$scheme"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "97C146ED1CF9000F007C117D"
            BuildableName = "Runner.app"
            BlueprintName = "Runner"
            ReferencedContainer = "container:Runner.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug-$scheme">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release-$scheme"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
''';
}

String _renderVsCodeLaunch(
  EnvironmentManifest manifest,
  List<String> platforms, {
  required bool managed,
  required Map<String, String> nativeFlavors,
}) {
  const encoder = JsonEncoder.withIndent('  ');
  final configurations = [
    for (final env in manifest.environments)
      for (final target in _workflowLaunchTargets(platforms))
        {
          'name':
              '${manifest.displayName} (${_environmentWorkflowLabel(env.name)} — ${_workflowTargetLabel(target)})',
          'request': 'launch',
          'type': 'dart',
          'cwd': r'${workspaceFolder}',
          'program': r'${workspaceFolder}/lib/main.dart',
          if (managed && target == 'web') 'deviceId': 'chrome',
          'toolArgs': switch (target) {
            'web' => _webWorkflowArgs(env),
            'mobile' => _nativeWorkflowArgs(
              env,
              nativeFlavors[env.name] ?? env.flavor,
            ),
            _ => ['-d', target, _workflowDefineFile(env)],
          },
        },
  ];
  return '${encoder.convert({'version': '0.2.0', 'configurations': configurations})}\n';
}

String _renderVsCodeTasks(
  EnvironmentManifest manifest,
  List<String> platforms, {
  required bool managed,
}) {
  const encoder = JsonEncoder.withIndent('  ');
  const options = {'cwd': r'${workspaceFolder}'};
  final hasWeb = platforms.contains('web');
  final buildEnvironment = managed ? manifest.defaultEnvironment : 'prod';
  final tasks = [
    for (final env in manifest.environments)
      {
        'label': 'vf: run ${env.name}',
        'type': 'process',
        'command': 'vf',
        'args': ['run', env.name, r'--device=${input:vfDevice}'],
        'options': options,
        'problemMatcher': <String>[],
      },
    for (final target in _workflowBuildTargets(platforms))
      {
        'label': 'vf: build $target ($buildEnvironment)',
        'type': 'process',
        'command': 'vf',
        'args': ['build', target, '--env=$buildEnvironment'],
        'options': options,
        'problemMatcher': <String>[],
      },
  ];
  final document = {
    'version': '2.0.0',
    'tasks': tasks,
    'inputs': [
      {
        'id': 'vfDevice',
        'type': 'promptString',
        if (managed && hasWeb) 'default': 'web-server',
        'description': !managed || (hasWeb && _hasMobileTargets(platforms))
            ? 'Exact ID from flutter devices --machine, or web-server'
            : hasWeb
            ? 'Web device ID supported by vf run'
            : 'Exact ID from flutter devices --machine',
      },
    ],
  };
  return '${encoder.convert(document)}\n';
}

String _workflowDefineFile(EnvironmentSpec env) =>
    '--dart-define-from-file=${env.envFile}';

List<String> _nativeWorkflowArgs(EnvironmentSpec env, String flavor) => [
  '--flavor',
  flavor,
  ..._nativeWorkflowDefines(env, flavor),
];

List<String> _nativeWorkflowDefines(EnvironmentSpec env, String flavor) => [
  _workflowDefineFile(env),
  '--dart-define=VF_NATIVE_FLAVOR=$flavor',
];

List<String> _webWorkflowArgs(EnvironmentSpec env) {
  final host = env.webLoopbackHost;
  final origin = Uri(scheme: 'http', host: host, port: env.webPort);
  return [
    _workflowDefineFile(env),
    '--web-hostname=$host',
    '--web-port=${env.webPort}',
    '--dart-define=VF_WEB_ORIGIN=$origin',
  ];
}

const _builtInEnvironmentLabels = {
  'dev': 'Development',
  'staging': 'Staging',
  'prod': 'Production',
};

String _environmentWorkflowLabel(String name) =>
    _builtInEnvironmentLabels[name] ?? 'Environment $name';

String _intellijEnvironmentPath(String name) =>
    '.run/${_builtInEnvironmentLabels[name] ?? 'vf-env-$name'}.run.xml';

String _renderIntellijRunConfig(
  String label,
  EnvironmentSpec env,
  List<String> platforms, {
  required String nativeFlavor,
}) {
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final profileLabel = escape.convert(label);
  final nativeArgs = escape.convert(
    _nativeWorkflowDefines(env, nativeFlavor).join(' '),
  );
  final webCommand = escape.convert('vf run ${env.name} --device web-server');
  final native =
      '''
  <configuration default="false" name="$profileLabel (Native)" type="FlutterRunConfigurationType" factoryName="Flutter">
    <option name="additionalArgs" value="$nativeArgs" />
    <option name="buildFlavor" value="${escape.convert(nativeFlavor)}" />
    <option name="filePath" value="\$PROJECT_DIR\$/lib/main.dart" />
    <method v="2" />
  </configuration>
''';
  final web =
      '''
  <configuration default="false" name="$profileLabel (Web)" type="ShConfigurationType">
    <option name="SCRIPT_TEXT" value="$webCommand" />
    <option name="SCRIPT_WORKING_DIRECTORY" value="\$PROJECT_DIR\$" />
    <option name="EXECUTE_IN_TERMINAL" value="true" />
    <option name="EXECUTE_SCRIPT_FILE" value="false" />
    <method v="2" />
  </configuration>
''';
  final desktop = [
    for (final target in platforms.where(_isDesktopTarget))
      '''
  <configuration default="false" name="$profileLabel (${_workflowTargetLabel(target)})" type="ShConfigurationType">
    <option name="SCRIPT_TEXT" value="flutter run -d $target ${_workflowDefineFile(env)}" />
    <option name="SCRIPT_WORKING_DIRECTORY" value="\$PROJECT_DIR\$" />
    <option name="EXECUTE_IN_TERMINAL" value="true" />
    <option name="EXECUTE_SCRIPT_FILE" value="false" />
    <method v="2" />
  </configuration>
''',
  ].join();
  return '''
<component name="ProjectRunConfigurationManager">
  <!-- Select one device matching the configuration's platform in the Flutter toolbar. -->
${_hasMobileTargets(platforms) ? native : ''}${platforms.contains('web') ? web : ''}$desktop</component>
''';
}

bool _hasMobileTargets(List<String> platforms) =>
    platforms.contains('android') || platforms.contains('ios');

bool _isDesktopTarget(String target) =>
    const {'macos', 'windows', 'linux'}.contains(target);

Iterable<String> _workflowLaunchTargets(List<String> platforms) sync* {
  if (_hasMobileTargets(platforms)) yield 'mobile';
  if (platforms.contains('web')) yield 'web';
  yield* platforms.where(_isDesktopTarget);
}

String _workflowTargetLabel(String target) => switch (target) {
  'mobile' => 'Native',
  'android' => 'Android',
  'ios' => 'iOS',
  'web' => 'Web',
  'macos' => 'macOS',
  'windows' => 'Windows',
  'linux' => 'Linux',
  _ => target,
};

Iterable<String> _workflowBuildTargets(List<String> platforms) => platforms
    .where((target) => !_isDesktopTarget(target))
    .map((target) => target == 'android' ? 'apk' : target);

String _renderMakefile(
  EnvironmentManifest manifest,
  List<String> platforms, {
  required bool managed,
}) {
  final runTargets = manifest.environments.map((env) => 'run-${env.name}');
  final buildTargets = [
    for (final target in _workflowBuildTargets(platforms))
      for (final env in manifest.environments) (target, env.name),
  ];
  final buffer = StringBuffer();
  final offersWeb = !managed || platforms.contains('web');
  if (managed) {
    buffer.writeln('.DEFAULT_GOAL := run-${manifest.defaultEnvironment}');
    if (offersWeb) buffer.writeln('DEVICE ?= web-server');
    buffer.writeln();
  }
  final runDefault = managed ? manifest.defaultEnvironment : 'dev';
  final webHint = offersWeb ? ' or make run-$runDefault DEVICE=web-server' : '';
  final webRemedy = offersWeb ? ', or use DEVICE=web-server' : '';
  buffer
    ..writeln('# Use make run-$runDefault DEVICE=<id>$webHint.')
    ..writeln(
      '# Export the literal value; expanding it in a recipe would parse it as code.',
    )
    ..writeln(r'override DEVICE := $(value DEVICE)')
    ..writeln('export DEVICE')
    ..writeln()
    ..writeln(
      '.PHONY: ${[...runTargets, for (final (target, env) in buildTargets) 'build-$target-$env'].join(' ')}',
    )
    ..writeln()
    ..writeln('${runTargets.join(' ')}:')
    ..writeln(
      '\t'
      r'@if [ -z "$$DEVICE" ]; then \',
    )
    ..writeln(
      "\t  printf '%s\\n' 'Set DEVICE to one exact ID from flutter devices --machine$webRemedy.' >&2; \\",
    )
    ..writeln('\t  exit 64; \\')
    ..writeln('\tfi')
    ..writeln(
      '\t'
      r'vf run $(@:run-%=%) --device="$$DEVICE"',
    );
  for (final (target, env) in buildTargets) {
    buffer
      ..writeln()
      ..writeln('build-$target-$env:')
      ..writeln('\tvf build $target --env=$env');
  }
  return buffer.toString();
}

/// Exact root guidance produced by the starter, also used to prove adoption.
String renderStockStarterAgents(
  EnvironmentManifest manifest,
  List<String> platforms, {
  bool helpers = false,
  bool includeAppMedia = true,
}) =>
    '''
# ${manifest.displayName} — Agent Guide

Generated by `vf create` for ${platforms.map(_workflowTargetLabel).join(', ')}.

## Project structure

- `vf.yaml`: environment-to-platform mapping (`dev`, `staging`, `prod`).
- `config/.env.{dev,staging,prod,example}`: public runtime settings only. Never commit secrets or backend credentials.
- `lib/framework/vf.dart`: app-local facade and the startVf bootstrap for this composition.
- `lib/main.dart`: mounts the selected VF runtime using `lib/framework/vf.dart`.
${helpers ? '''- `lib/utils/`: editable app themes, translations, and preferences.
- `test/support/app_test_harness.dart`: mount the real starter with explicit test modules.
''' : ''}- `.vscode/`, `.run/`, `Makefile`: entry points delegating to the same validated environments.
${includeAppMedia ? '\n## Files and images\n\n$appMediaRule\n- Use `VPlatformFile.fromBytes` for files picked in a browser. Use `VPlatformFile.fromPath` when a native file path is available.\n' : ''}
## Common commands

```sh
vf run dev
vf run staging
vf run prod
${[for (final target in _workflowBuildTargets(platforms)) 'vf build $target --env=prod', for (final target in platforms.where(_isDesktopTarget)) 'flutter run -d $target --dart-define-from-file=config/.env.dev'].join('\n')}
```
''';

String _renderGitignore(String? existingGitignore) {
  final base = (existingGitignore ?? '.dart_tool/\n/build/\n').trimRight();
  final buffer = StringBuffer(base)..writeln();
  if (!base.contains('.vf/')) {
    buffer
      ..writeln()
      ..writeln('# VF CLI local sessions and logs')
      ..writeln('.vf/')
      ..writeln('config/.env.local');
  }
  return buffer.toString();
}
