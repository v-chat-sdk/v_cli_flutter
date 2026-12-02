import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'environment_manifest.dart';
import 'generated_file_transaction.dart';
import 'template_layout.dart';

/// Adds a Flutter page and a widget test to an existing app.
final class FeatureScaffold {
  FeatureScaffold({required this.project, FileWriteCallback? writeFile})
    : _transaction = GeneratedFileTransaction(
        rootDirectory: project.path,
        writeFile: writeFile,
      );

  final Directory project;
  final GeneratedFileTransaction _transaction;

  static final RegExp _namePattern = RegExp(r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$');

  static bool isValidName(String name) =>
      _namePattern.stringMatch(name) == name;

  Future<TransactionResult> generate(String name, {bool dryRun = false}) async {
    if (!isValidName(name)) {
      throw ArgumentError.value(name, 'name', 'Expected a snake_case name.');
    }
    final packageName = await _readPackageName();
    return _transaction.apply(
      renderStandaloneFeature(packageName, name),
      dryRun: dryRun,
    );
  }

  Future<String> _readPackageName() async {
    final pubspec = File.fromUri(project.uri.resolve('pubspec.yaml'));
    if (await FileSystemEntity.type(pubspec.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FormatException(
        'No regular pubspec.yaml in "${project.path}". '
        'Run vf generate feature from the Flutter project root.',
      );
    }
    final Object? manifest;
    try {
      manifest = loadYaml(await pubspec.readAsString());
    } on YamlException {
      throw const FormatException(
        'Fix the invalid YAML in pubspec.yaml and retry.',
      );
    }
    if (manifest is! YamlMap) {
      throw const FormatException('Expected a mapping in pubspec.yaml.');
    }
    final Object? packageName = manifest['name'];
    if (packageName is! String ||
        packageName != packageName.trim() ||
        EnvironmentManifest.validateProjectName(packageName).isNotEmpty) {
      throw const FormatException(
        'Set a valid Dart package name in pubspec.yaml and retry.',
      );
    }
    final Object? dependencies = manifest['dependencies'];
    if (dependencies is! YamlMap || !_usesFlutterSdk(dependencies, 'flutter')) {
      throw const FormatException(
        'The current pubspec.yaml has no Flutter SDK dependency. '
        'Run vf generate feature from the Flutter project root.',
      );
    }
    if (!dependencies.containsKey('material_ui')) {
      throw const FormatException(
        'Add material_ui to dependencies in pubspec.yaml and retry. '
        'VF starters already include it.',
      );
    }
    if (!_usesFlutterSdk(manifest['dev_dependencies'], 'flutter_test')) {
      throw const FormatException(
        'Add flutter_test from the Flutter SDK to dev_dependencies in '
        'pubspec.yaml and retry.',
      );
    }
    return packageName;
  }
}

/// Renders the existing standalone page and its widget test.
List<PlannedFileWrite> renderStandaloneFeature(
  String packageName,
  String name, {
  TemplateLayout layout = TemplateLayout.standard,
}) {
  final words = [
    for (final word in name.split('_'))
      '${word[0].toUpperCase()}${word.substring(1)}',
  ];
  final pageClass = '${words.join()}Page';
  final title = words.join(' ');
  final pagePath = '${layout.featureRoot}/$name/${name}_page.dart';
  final declaration = _wrap(
    'class $pageClass extends StatelessWidget {',
    'class $pageClass\n    extends StatelessWidget {',
  );
  final constructor = _wrap(
    '  const $pageClass({super.key});',
    '  const $pageClass({\n    super.key,\n  });',
  );

  return [
    PlannedFileWrite(
      relativePath: 'lib/$pagePath',
      content:
          '''import 'package:material_ui/material_ui.dart';

$declaration
$constructor

  @override
  Widget build(BuildContext context) {
${_localConstant('title', "'$title'")}
    return Scaffold(appBar: AppBar(title: const Text(title)));
  }
}
''',
    ),
    PlannedFileWrite(
      relativePath: '${layout.testRoot}/$name/${name}_page_test.dart',
      content:
          '''import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:$packageName/$pagePath';

void main() {
  testWidgets('renders the feature title', (tester) async {
${_localConstant('page', '$pageClass()')}
${_localConstant('title', "'$title'")}
    await tester.pumpWidget(const MaterialApp(home: page));

    expect(find.text(title), findsOneWidget);
  });
}
''',
    ),
  ];
}

String _localConstant(String name, String expression) {
  final prefix = '    const $name =';
  return _wrap('$prefix $expression;', '$prefix\n        $expression;');
}

// Match the default Dart formatter when interpolated identifiers or titles wrap.
String _wrap(String line, String wrapped) => line.length <= 80 ? line : wrapped;

bool _usesFlutterSdk(Object? section, String package) {
  final dependency = section is YamlMap ? section[package] : null;
  return dependency is YamlMap && dependency['sdk'] == 'flutter';
}

/// Location and constructor exported by a checked, generated module declaration.
({String path, String symbol}) companionModuleReference(
  String name, {
  String? parent,
}) => (
  path:
      'lib/modules/${parent == null ? '' : '$parent/'}$name/${name}_module.dart',
  symbol: 'build${_companionType(name)}Module',
);

/// Location and constructor exported by a checked companion root binding.
({String path, String symbol}) companionBindingReference(
  String kind,
  String name, {
  String? feature,
  TemplateLayout layout = TemplateLayout.standard,
}) {
  final folder = switch (kind) {
    'service' => 'services',
    'repository' => 'repositories',
    _ => throw FormatException('Unknown companion binding "$kind".'),
  };
  return (
    path:
        'lib/${_companionFolder(feature, folder, layout)}/${name}_binding.dart',
    symbol: 'build${_companionType(name)}${_companionType(kind)}Module',
  );
}

List<PlannedFileWrite> renderServiceRecipe({
  required String packageName,
  required String name,
  String? feature,
  String? provider,
  String? scope,
  String vfImport = 'framework/vf.dart',
  String testImport = 'package:test/test.dart',
  TemplateLayout layout = TemplateLayout.standard,
}) {
  _verifyCompanionScope(scope);
  final port = _companionPort(provider);
  final folder = _companionFolder(feature, 'services', layout);
  final sourcePath = '$folder/${name}_service.dart';
  final adapterPath = '$folder/${name}_service_provider.dart';
  final service = '${_companionType(name)}Service';
  final serviceKey = '${_companionVariable(name)}ServiceKey';
  final adapter = 'build${service}FromProvider';
  final binding = companionBindingReference(
    'service',
    name,
    feature: feature,
    layout: layout,
  );
  final ownerId = 'service.${feature == null ? '' : '$feature.'}$name';
  return [
    _companionFile('lib/$sourcePath', '''
final class $service {
  const $service(this._read);

  final Future<String?> Function(String id) _read;

  Future<String?> load(String id) async => (await _read(id))?.trim();
}
'''),
    if (port != null)
      _companionFile('lib/$adapterPath', '''
import 'package:$packageName/$vfImport';

import '${name}_service.dart';

$service $adapter(${port.type} client) {
  Future<String?> read(String id) async {
    return ${port.read};
  }

  return $service(read);
}
'''),
    if (scope != null)
      _companionFile(binding.path, '''
import 'package:$packageName/$vfImport';

import '${name}_service.dart';
${port == null ? '' : "import '${name}_service_provider.dart';\n"}
const $serviceKey = VfKey<$service>();
${port == null ? '' : '''
Future<$service> _createService(VfResolution context) async {
  final client = await context.require(${port.capability});
  return $adapter(client);
}
'''}
VfModule ${binding.symbol}() => VfModule(
  '$ownerId',
${port == null ? '' : '  requiredCapabilities: {${port.capability}},\n'}  registrations: [
${port == null ? '''    VfRegistration<$service>.value(
      $serviceKey,
      $service((id) async => id),
      bindingId: '$ownerId',
    ),''' : '''    VfRegistration<$service>.singleton(
      $serviceKey,
      _createService,
      bindingId: '$ownerId',
    ),'''}
  ],
);
'''),
    _companionFile('test/$folder/${name}_service_test.dart', '''
import '$testImport';

import 'package:$packageName/$sourcePath';

void main() {
  test('loads and normalizes a value through its injected reader', () async {
    final service = $service((id) async => '  fixture:\$id  ');

    expect(await service.load('alpha'), 'fixture:alpha');
  });
}
'''),
  ];
}

List<PlannedFileWrite> renderRepositoryRecipe({
  required String packageName,
  required String name,
  String? feature,
  String? source,
  String? scope,
  String vfImport = 'framework/vf.dart',
  String testImport = 'package:test/test.dart',
  TemplateLayout layout = TemplateLayout.standard,
}) {
  _verifyCompanionScope(scope);
  final port = _companionPort(source);
  final folder = _companionFolder(feature, 'repositories', layout);
  final type = _companionType(name);
  final repository = '${type}Repository';
  final sourceType = '${type}Source';
  final adapter = '${type}ProviderSource';
  final memorySource = '${type}MemorySource';
  final repositoryKey = '${_companionVariable(name)}RepositoryKey';
  final sourceKey = '${_companionVariable(name)}SourceKey';
  final binding = companionBindingReference(
    'repository',
    name,
    feature: feature,
    layout: layout,
  );
  final ownerId = 'repository.${feature == null ? '' : '$feature.'}$name';
  return [
    _companionFile('lib/$folder/${name}_repository.dart', '''
abstract interface class $repository {
  Future<String?> find(String id);
}
'''),
    _companionFile('lib/$folder/${name}_source.dart', '''
abstract interface class $sourceType {
  Future<String?> load(String id);
}
'''),
    _companionFile('lib/$folder/default_${name}_repository.dart', '''
import '${name}_repository.dart';
import '${name}_source.dart';

final class Default$repository implements $repository {
  const Default$repository(this._source);

  final $sourceType _source;

  @override
  Future<String?> find(String id) => _source.load(id);
}
'''),
    if (port != null)
      _companionFile('lib/$folder/${name}_provider_source.dart', '''
import 'package:$packageName/$vfImport';

import '${name}_source.dart';

final class $adapter implements $sourceType {
  const $adapter(this._client);

  final ${port.type} _client;

  @override
  Future<String?> load(String id) async {
    final client = _client;
    return ${port.read};
  }
}
'''),
    if (scope != null && port == null)
      _companionFile('lib/$folder/${name}_memory_source.dart', '''
import '${name}_source.dart';

final class $memorySource implements $sourceType {
  const $memorySource(this._values);

  final Map<String, String> _values;

  @override
  Future<String?> load(String id) async => _values[id];
}
'''),
    if (scope != null)
      _companionFile(binding.path, '''
import 'package:$packageName/$vfImport';

import 'default_${name}_repository.dart';
import '${name}_${port == null ? 'memory' : 'provider'}_source.dart';
import '${name}_repository.dart';
import '${name}_source.dart';

const $repositoryKey = VfKey<$repository>();
const $sourceKey = VfKey<$sourceType>();

Future<$repository> _createRepository(VfResolution context) async =>
    Default$repository(await context.resolve($sourceKey));
${port == null ? '' : '''
Future<$sourceType> _createSource(VfResolution context) async {
  final client = await context.require(${port.capability});
  return $adapter(client);
}
'''}
VfModule ${binding.symbol}() => VfModule(
  '$ownerId',
${port == null ? '' : '  requiredCapabilities: {${port.capability}},\n'}  registrations: [
    VfRegistration<$sourceType>.${port == null ? 'value' : 'singleton'}(
      $sourceKey,
      ${port == null ? 'const $memorySource({})' : '_createSource'},
      bindingId: '$ownerId.source',
    ),
    VfRegistration<$repository>.factory(
      $repositoryKey,
      _createRepository,
      bindingId: '$ownerId',
    ),
  ],
);
'''),
    _companionFile('test/$folder/fake_${name}_source.dart', '''
import 'package:$packageName/$folder/${name}_source.dart';

final class Fake$sourceType implements $sourceType {
  const Fake$sourceType(this._values);

  final Map<String, String> _values;

  @override
  Future<String?> load(String id) async => _values[id];
}
'''),
    _companionFile('test/$folder/${name}_repository_test.dart', '''
import '$testImport';

import 'package:$packageName/$folder/default_${name}_repository.dart';
${scope != null && port == null ? "import 'package:$packageName/${binding.path.substring(4)}';\n" : ''}import 'package:$packageName/$folder/${name}_repository.dart';
${scope != null && port == null ? "import 'package:$packageName/$folder/${name}_source.dart';\nimport 'package:$packageName/$vfImport';\n" : ''}
import 'fake_${name}_source.dart';

void main() {
  test('reads from a replaceable data source', () async {
    const $repository repository = Default$repository(
      Fake$sourceType({'alpha': 'fixture'}),
    );

    expect(await repository.find('alpha'), 'fixture');
    expect(await repository.find('missing'), isNull);
  });
${scope != null && port == null ? '''
  test('a child can override the repository source through VF DI', () async {
    final runtime = await VfRuntime.start(
      modules: [${binding.symbol}()],
    );
    addTearDown(runtime.close);
    final child = runtime.root.openChild(
      registrations: const [
        VfRegistration<$sourceType>.value(
          $sourceKey,
          Fake$sourceType({'alpha': 'child fixture'}),
          overrideInherited: true,
        ),
      ],
    );

    final rootRepository = await runtime.root.resolve($repositoryKey);
    final childRepository = await child.resolve($repositoryKey);
    expect(await rootRepository.find('alpha'), isNull);
    expect(await childRepository.find('alpha'), 'child fixture');
  });
''' : ''}}
'''),
  ];
}

/// Renders a canonical app module with optional typed, app-owned capabilities.
List<PlannedFileWrite> renderModuleRecipe({
  required String packageName,
  required String name,
  required String moduleId,
  String? parent,
  Iterable<String> capabilities = const [],
  Iterable<String> dependencies = const [],
  Iterable<String> requiredCapabilities = const [],
  String vfImport = 'framework/vf.dart',
  String testImport = 'package:test/test.dart',
}) {
  final reference = companionModuleReference(name, parent: parent);
  final provides = capabilities.toList()..sort();
  final requirements = requiredCapabilities.toList()..sort();
  final moduleDependencies = dependencies.toList()..sort();
  final sourcePath = reference.path.substring(4);
  final providedEntries = [
    for (final id in provides) "VfCapabilityKey<String>('$id'): _labelKey",
  ];
  const providedPrefix = '  providedCapabilities: ';
  final inlineProviders = '$providedPrefix{${providedEntries.join(', ')}},';
  final args = [
    if (moduleDependencies.isNotEmpty)
      '  dependencies: ${_companionIdSet(moduleDependencies)},',
    if (requirements.isNotEmpty)
      '  requiresCapabilities: ${_companionIdSet(requirements)},',
    if (provides.isNotEmpty) ...[
      if (inlineProviders.length <= 80)
        inlineProviders
      else ...[
        '$providedPrefix{',
        for (final claim in providedEntries) '    $claim,',
        '  },',
      ],
      '  registrations: const [',
      '    VfRegistration<String>.value(',
      '      _labelKey,',
      "      '$moduleId',",
      "      bindingId: '$moduleId.label',",
      '    ),',
      '  ],',
    ],
  ];
  final declaration = args.isEmpty
      ? "VfModule('$moduleId', targets: VfTarget.values.toSet());"
      : '''VfModule(
  '$moduleId',
${args.join('\n')}
);''';
  return [
    _companionFile(reference.path, '''
import 'package:$packageName/$vfImport';

${provides.isEmpty ? '' : "const _labelKey = VfKey<String>(qualifier: '$moduleId.label');\n\n"}VfModule ${reference.symbol}() => $declaration
'''),
    _companionFile('test/${sourcePath.replaceFirst('.dart', '_test.dart')}', '''
import '$testImport';

import 'package:$packageName/$sourcePath';

void main() {
  test('projects the public module declaration', () {
    final module = ${reference.symbol}();
    final descriptor = module.projectDescriptor();

    expect(descriptor.providerId, '$moduleId');
    expect(descriptor.provides.map((item) => item.id), ${_companionIdList(provides)});
    expect(descriptor.moduleDependencies, ${_companionIdList(moduleDependencies)});
    expect(descriptor.requiresCapabilities, ${_companionIdList(requirements)});
  });
}
'''),
  ];
}

/// Deterministic starter module aggregate. The planner verifies every entry.
String renderCompanionModules({
  required String packageName,
  required Iterable<({String path, String symbol})> modules,
  String vfImport = 'framework/vf.dart',
}) {
  final sorted = modules.toList()
    ..sort((left, right) {
      final order = left.path.compareTo(right.path);
      return order == 0 ? left.symbol.compareTo(right.symbol) : order;
    });
  final imports = [
    "import 'package:$packageName/$vfImport';",
    for (final (index, module) in sorted.indexed)
      "import 'package:$packageName/${module.path.substring(4)}' as module$index;",
  ];
  final declarations = [
    for (final (index, module) in sorted.indexed)
      '  module$index.${module.symbol}(),',
  ];
  return '''
${imports.join('\n')}

List<VfModule> vfGeneratedModules() => ${declarations.isEmpty ? '[]' : '[\n${declarations.join('\n')}\n]'};
''';
}

List<PlannedFileWrite> renderTestRecipe({
  required String packageName,
  required String name,
  String kind = 'unit',
  String? feature,
  String? sourceImport,
  String? sourceSymbol,
  bool useVfTesting = false,
  String testImport = 'package:test/test.dart',
  TemplateLayout layout = TemplateLayout.standard,
}) {
  if ((sourceImport == null) != (sourceSymbol == null)) {
    throw const FormatException('Select a checked source import and symbol.');
  }
  final path = switch (kind) {
    'unit' || 'widget' => 'test',
    'integration' => 'integration_test',
    _ => throw FormatException('Unknown test kind "$kind".'),
  };
  final owner = feature == null ? '' : '${layout.featureRoot}/$feature/';
  final checkedImport = sourceImport == null
      ? ''
      : "import 'package:$packageName/$sourceImport' as subject;\n\n";
  final check = sourceSymbol == null
      ? ''
      : '    expect(subject.$sourceSymbol, isNotNull);\n';
  final content = switch (kind) {
    'unit' when useVfTesting =>
      '''
import '$testImport';
import 'package:vf_testing/vf_testing.dart';

${checkedImport}void main() {
  test('$name has an isolated runtime', () async {
    await VfTestRuntime.run((runtime) async {
      expect(runtime.isOpen, isTrue);
${check.isEmpty ? '' : '  $check'}    });
  });
}
''',
    'unit' =>
      '''
import '$testImport';

${checkedImport}void main() {
  test('$name resolves an injected fixture', () async {
    Future<String> load(String id) async => 'fixture:\$id';

    expect(await load('$name'), 'fixture:$name');
$check  });
}
''',
    _ =>
      '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
${kind == 'integration' ? "import 'package:integration_test/integration_test.dart';\n" : ''}
${checkedImport}void main() {
${kind == 'integration' ? '  IntegrationTestWidgetsFlutterBinding.ensureInitialized();\n\n' : ''}  testWidgets('$name renders an injected fixture', (tester) async {
    const label = '$name fixture';
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Text(label),
      ),
    );

    expect(find.text(label), findsOneWidget);
$check  });
}
''',
  };
  return [_companionFile('$path/$owner${name}_test.dart', content)];
}

({String type, String capability, String read})? _companionPort(String? id) =>
    switch (id) {
      null => null,
      'http' => (
        type: 'VfHttpClient',
        capability: 'vfHttpCapability',
        read: "(await client.request('GET', Uri(path: id))).data as String?",
      ),
      'storage.preferences' => (
        type: 'VfStorage',
        capability: 'VfPreferencesModule.capability',
        read: '(await client.read(id)) as String?',
      ),
      'storage.native_secure' => (
        type: 'VfStorage',
        capability: 'VfSecureStorageModule.capability',
        read: '(await client.read(id)) as String?',
      ),
      _ => throw FormatException('Unsupported companion capability "$id".'),
    };

void _verifyCompanionScope(String? scope) {
  if (scope != null && scope != 'root') {
    throw FormatException('Unknown registration scope "$scope". Use root.');
  }
}

PlannedFileWrite _companionFile(String path, String content) =>
    PlannedFileWrite(relativePath: path, content: content);

String _companionType(String name) => name
    .split('_')
    .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
    .join();

String _companionVariable(String name) {
  final type = _companionType(name);
  return '${type[0].toLowerCase()}${type.substring(1)}';
}

String _companionFolder(
  String? feature,
  String directory,
  TemplateLayout layout,
) => feature == null ? directory : '${layout.featureRoot}/$feature/$directory';

String _companionIdSet(Iterable<String> ids) =>
    "{${ids.map((id) => "'$id'").join(', ')}}";

String _companionIdList(Iterable<String> ids) =>
    "[${ids.map((id) => "'$id'").join(', ')}]";

/// Canonicalizes the locale components used by the public catalog.
String normalizeRecipeLocale(String input) {
  final match = _recipeLocalePattern.firstMatch(input);
  if (match == null || match.end != input.length) {
    throw const FormatException(
      'Use a language, optional script and region, such as ar or zh-Hant-TW.',
    );
  }
  final language = match[1]!.toLowerCase();
  final script = match[2]?.toLowerCase();
  final region = match[3]?.toUpperCase();
  return [
    _recipeLegacyLanguages[language] ?? language,
    if (script != null) script[0].toUpperCase() + script.substring(1),
    if (region != null) _recipeLegacyRegions[region] ?? region,
  ].join('-');
}

final _recipeLocalePattern = RegExp(
  r'^([a-zA-Z]{2,8})(?:[-_]([a-zA-Z]{4}))?(?:[-_]([a-zA-Z]{2}|[0-9]{3}))?$',
);

// Match dart:ui Locale's pinned subtag aliases without a Flutter dependency.
const _recipeLegacyLanguages = {
  'in': 'id',
  'iw': 'he',
  'ji': 'yi',
  'jw': 'jv',
  'mo': 'ro',
  'aam': 'aas',
  'adp': 'dz',
  'aue': 'ktz',
  'ayx': 'nun',
  'bgm': 'bcg',
  'bjd': 'drl',
  'ccq': 'rki',
  'cjr': 'mom',
  'cka': 'cmr',
  'cmk': 'xch',
  'coy': 'pij',
  'cqu': 'quh',
  'drh': 'khk',
  'drw': 'prs',
  'gav': 'dev',
  'gfx': 'vaj',
  'ggn': 'gvr',
  'gti': 'nyc',
  'guv': 'duz',
  'hrr': 'jal',
  'ibi': 'opa',
  'ilw': 'gal',
  'jeg': 'oyb',
  'kgc': 'tdf',
  'kgh': 'kml',
  'koj': 'kwv',
  'krm': 'bmf',
  'ktr': 'dtp',
  'kvs': 'gdj',
  'kwq': 'yam',
  'kxe': 'tvd',
  'kzj': 'dtp',
  'kzt': 'dtp',
  'lii': 'raq',
  'lmm': 'rmx',
  'meg': 'cir',
  'mst': 'mry',
  'mwj': 'vaj',
  'myt': 'mry',
  'nad': 'xny',
  'ncp': 'kdz',
  'nnx': 'ngv',
  'nts': 'pij',
  'oun': 'vaj',
  'pcr': 'adx',
  'pmc': 'huw',
  'pmu': 'phr',
  'ppa': 'bfy',
  'ppr': 'lcq',
  'pry': 'prt',
  'puz': 'pub',
  'sca': 'hle',
  'skk': 'oyb',
  'tdu': 'dtp',
  'thc': 'tpo',
  'thx': 'oyb',
  'tie': 'ras',
  'tkk': 'twm',
  'tlw': 'weo',
  'tmp': 'tyj',
  'tne': 'kak',
  'tnf': 'prs',
  'tsf': 'taj',
  'uok': 'ema',
  'xba': 'cax',
  'xia': 'acn',
  'xkh': 'waw',
  'xsj': 'suj',
  'ybd': 'rki',
  'yma': 'lrr',
  'ymt': 'mtm',
  'yos': 'zom',
  'yuu': 'yug',
};

const _recipeLegacyRegions = {
  'BU': 'MM',
  'DD': 'DE',
  'FX': 'FR',
  'TP': 'TL',
  'YD': 'YE',
  'ZR': 'CD',
};

/// Parses a local JSON tree with unique keys and checked plural leaves.
///
/// For a plural, use a leaf object such as
/// `{"plural":{"one":"{count} item","other":"{count} items"}}`.
Map<String, Object?> parseRecipeTranslations(String source) {
  if (utf8.encode(source).length > 128 * 1024) {
    throw const FormatException('Translation JSON exceeds 128 KiB.');
  }

  var offset = 0;
  var fields = 0;

  Never bad(String message) =>
      throw FormatException('Translation JSON at offset $offset: $message');

  void skipSpace() {
    while (offset < source.length &&
        const {9, 10, 13, 32}.contains(source.codeUnitAt(offset))) {
      offset++;
    }
  }

  bool take(String token) {
    skipSpace();
    if (!source.startsWith(token, offset)) return false;
    offset += token.length;
    return true;
  }

  String readString() {
    skipSpace();
    final token = _recipeJsonString.matchAsPrefix(source, offset);
    if (token == null) bad('expected a JSON string.');
    offset = token.end;
    return jsonDecode(token[0]!) as String;
  }

  Map<String, Object?> readObject(int depth) {
    if (depth > 12) bad('use at most 12 nested objects.');
    if (!take('{')) bad('expected an object.');
    final fieldsByKey = <String, Object?>{};
    if (take('}')) return fieldsByKey;
    do {
      final key = readString();
      if (key.length > 80) bad('use key segments of at most 80 characters.');
      if (++fields > 1024) bad('use at most 1024 fields.');
      if (fieldsByKey.containsKey(key)) bad('duplicate key "$key".');
      if (!take(':')) bad('expected ":" after a key.');
      skipSpace();
      fieldsByKey[key] = source.startsWith('{', offset)
          ? readObject(depth + 1)
          : readString();
    } while (take(','));
    if (!take('}')) bad('expected "," or "}".');
    return fieldsByKey;
  }

  final object = readObject(1);
  skipSpace();
  if (offset != source.length) bad('unexpected data after the object.');
  return _checkedRecipeTranslations(object);
}

final _recipeJsonString = RegExp(
  r'"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"',
);
final _recipeLocaleControl = RegExp(r'[\x00-\x1f\x7f]');
const _recipePluralCategories = {'zero', 'one', 'two', 'few', 'many', 'other'};

Map<String, Object?> _checkedRecipeTranslations(
  Map<String, Object?> resource, [
  String prefix = '',
  int depth = 1,
]) {
  if (depth > 12 || (prefix.isNotEmpty && resource.isEmpty)) {
    throw FormatException('Use 1 to 12 populated levels at "$prefix".');
  }
  final checked = <String, Object?>{};
  for (final key in resource.keys.toList()..sort()) {
    if (key.isEmpty ||
        key.length > 80 ||
        key.trim() != key ||
        key.contains('.') ||
        _recipeLocaleControl.hasMatch(key)) {
      throw const FormatException(
        'Use nonempty, trimmed translation key segments of at most 80 '
        'characters, without dots or control characters.',
      );
    }
    final path = prefix.isEmpty ? key : '$prefix.$key';
    final value = resource[key];
    checked[key] = switch (value) {
      String message => _checkedRecipeMessage(path, message),
      (plural: final Map<String, String> forms) => (
        plural: _checkedRecipePlural(path, forms),
      ),
      Map<String, Object?> tree when tree['plural'] is Map =>
        tree.length != 1
            ? throw FormatException(
                'A plural message at "$path" cannot have sibling fields.',
              )
            : (
                plural: _checkedRecipePlural(
                  path,
                  tree['plural']! as Map<String, Object?>,
                ),
              ),
      Map<String, Object?> tree => _checkedRecipeTranslations(
        tree,
        path,
        depth + 1,
      ),
      _ => throw FormatException(
        'Translation "$path" must be a string, object or plural.',
      ),
    };
  }
  return Map.unmodifiable(checked);
}

String _checkedRecipeMessage(String path, String value) {
  if (value.length > 8192) {
    throw FormatException('Translation "$path" exceeds 8192 characters.');
  }
  return value;
}

Map<String, String> _checkedRecipePlural(
  String path,
  Map<String, Object?> forms,
) {
  if (!forms.containsKey('other') ||
      forms.keys.any((form) => !_recipePluralCategories.contains(form))) {
    throw FormatException(
      'Plural "$path" needs an "other" form and accepts only CLDR categories.',
    );
  }
  return Map.unmodifiable({
    for (final key in forms.keys.toList()..sort())
      key: switch (forms[key]) {
        final String message => _checkedRecipeMessage('$path.$key', message),
        _ => throw FormatException('Plural "$path.$key" must be a string.'),
      },
  });
}

/// Locates the literal source for one locale inside a translation namespace.
({String path, String symbol, String namespace}) recipeLocaleReference(
  String locale, {
  String? feature,
}) {
  final namespace = feature ?? 'app';
  if (namespace.length > 40 ||
      _recipeLocaleNamespace.stringMatch(namespace) != namespace) {
    throw const FormatException('Use a snake_case localization namespace.');
  }
  final tag = _recipeLocaleFileTag(locale);
  return (
    path: 'lib/l10n/$namespace/translations_$tag.dart',
    symbol: 'translations',
    namespace: namespace,
  );
}

final _recipeLocaleNamespace = RegExp(r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$');

String _recipeLocaleFileTag(String locale) =>
    normalizeRecipeLocale(locale).toLowerCase().replaceAll('-', '_');

/// Renders deterministic literal sources for a checked localization request.
List<PlannedFileWrite> renderLocalizationRecipe({
  required String locale,
  required Map<String, Object?> resources,
  String? feature,
  bool typed = false,
}) {
  final reference = recipeLocaleReference(locale, feature: feature);
  final tree = _checkedRecipeTranslations(resources);
  final declaration = 'const ${reference.symbol} = <String, Object?>';
  final output = StringBuffer(declaration);
  _writeRecipeResource(output, tree, '', 79 - declaration.length);
  output.writeln(';');

  return [
    PlannedFileWrite(relativePath: reference.path, content: output.toString()),
    if (typed)
      PlannedFileWrite(
        relativePath:
            'lib/l10n/${reference.namespace}/keys_${_recipeLocaleFileTag(locale)}.dart',
        content: _renderRecipeLocaleKeys(reference.namespace, locale, tree),
      ),
  ];
}

String _recipeCompactResource(Map<String, Object?> resource) =>
    _recipeCompactMap([
      for (final MapEntry(:key, :value) in resource.entries)
        '${_recipeLocaleString(key)}: ${_recipeCompactValue(value)}',
    ]);

String _recipeCompactValue(Object? value) => switch (value) {
  final String message => _recipeLocaleString(message),
  (plural: final Map<String, String> forms) =>
    '(plural: ${_recipeCompactResource(forms)})',
  final Map<String, Object?> tree => _recipeCompactResource(tree),
  _ => throw StateError('Unexpected checked translation value.'),
};

String _recipeCompactMap(Iterable<String> entries) => '{${entries.join(', ')}}';

void _writeRecipeResource(
  StringBuffer output,
  Map<String, Object?> resource,
  String indent,
  int available,
) {
  final compact = _recipeCompactResource(resource);
  if (resource.isEmpty ||
      (compact.length <= available &&
          resource.values.every((value) => value is String))) {
    output.write(compact);
    return;
  }
  final inner = '$indent  ';
  output.writeln('{');
  for (final MapEntry(:key, :value) in resource.entries) {
    final prefix = '$inner${_recipeLocaleString(key)}:';
    final literal = _recipeCompactValue(value);
    if (prefix.length + literal.length + 2 <= 80 &&
        (value is! Map<String, Object?> ||
            value.values.every((child) => child is String))) {
      output.writeln('$prefix $literal,');
      continue;
    }
    switch (value) {
      case String():
        final continuation = '$inner    ';
        if (continuation.length + literal.length + 1 <= 80) {
          output.writeln(prefix);
          output.writeln('$continuation$literal,');
        } else {
          output.writeln('$prefix $literal,');
        }
      case (plural: final Map<String, String> forms):
        output.writeln('$prefix (');
        final pluralPrefix = '$inner  plural: ';
        output.write(pluralPrefix);
        _writeRecipeResource(
          output,
          forms,
          '$inner  ',
          79 - pluralPrefix.length,
        );
        output.writeln(',');
        output.writeln('$inner),');
      case final Map<String, Object?> tree:
        output.write('$prefix ');
        _writeRecipeResource(output, tree, inner, 78 - prefix.length);
        output.writeln(',');
    }
  }
  output.write('$indent}');
}

String _renderRecipeLocaleKeys(
  String namespace,
  String locale,
  Map<String, Object?> resource,
) {
  final keys = <String, String>{};
  void collect(String prefix, Map<String, Object?> tree) {
    for (final MapEntry(:key, :value) in tree.entries) {
      final keyPath = prefix.isEmpty ? key : '$prefix.$key';
      if (value is Map<String, Object?>) {
        collect(keyPath, value);
        continue;
      }
      final field = _recipeLocaleField(keyPath);
      final prior = keys[field];
      if (prior != null) {
        throw FormatException(
          'Translation keys "$prior" and "$keyPath" generate the same '
          'Dart name "$field". Rename one key or omit --typed.',
        );
      }
      keys[field] = keyPath;
    }
  }

  collect('', resource);
  final typeName =
      '${_recipeLocaleTitle(namespace)}${_recipeLocaleTitle(locale)}Keys';
  return [
    'abstract final class $typeName {',
    for (final MapEntry(key: field, value: key) in keys.entries)
      '  static const $field = ${_recipeLocaleString('$namespace.$key')};',
    '}',
    '',
  ].join('\n');
}

String _recipeLocaleField(String path) {
  final words = _recipeLocaleWords(path);
  if (words.isEmpty) {
    return 'key${path.runes.map((rune) => rune.toRadixString(16)).join('_')}';
  }
  final name = [
    words.first.toLowerCase(),
    ...words.skip(1).map(_recipeLocaleCapital),
  ].join();
  if (_recipeLocaleDartReserved.contains(name) ||
      !RegExp(r'^[a-z]').hasMatch(name)) {
    return 'key${_recipeLocaleCapital(name)}';
  }
  return name;
}

String _recipeLocaleTitle(String value) =>
    _recipeLocaleWords(value).map(_recipeLocaleCapital).join();

List<String> _recipeLocaleWords(String value) => value
    .replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (match) => '${match[1]} ${match[2]}',
    )
    .split(RegExp(r'[^a-zA-Z0-9]+'))
    .where((word) => word.isNotEmpty)
    .toList();

String _recipeLocaleCapital(String value) =>
    value[0].toUpperCase() + value.substring(1).toLowerCase();

const _recipeLocaleDartReserved = {
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'base',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'covariant',
  'default',
  'deferred',
  'do',
  'dynamic',
  'else',
  'enum',
  'export',
  'extends',
  'extension',
  'external',
  'factory',
  'false',
  'final',
  'finally',
  'for',
  'Function',
  'get',
  'hashCode',
  'hide',
  'if',
  'implements',
  'import',
  'in',
  'interface',
  'is',
  'late',
  'library',
  'mixin',
  'new',
  'noSuchMethod',
  'null',
  'of',
  'on',
  'operator',
  'part',
  'required',
  'rethrow',
  'return',
  'runtimeType',
  'sealed',
  'set',
  'show',
  'static',
  'super',
  'switch',
  'sync',
  'this',
  'throw',
  'toString',
  'true',
  'try',
  'type',
  'typedef',
  'var',
  'void',
  'when',
  'while',
  'with',
  'yield',
};

String _recipeLocaleString(String value) {
  final literal = StringBuffer("'");
  for (final unit in value.codeUnits) {
    literal.write(switch (unit) {
      0x27 => r"\'",
      0x5c => r'\\',
      0x24 => r'\$',
      0x0a => r'\n',
      0x0d => r'\r',
      0x09 => r'\t',
      < 0x20 ||
      0x7f ||
      0x2028 ||
      0x2029 ||
      >= 0xd800 && <= 0xdfff => '\\u${unit.toRadixString(16).padLeft(4, '0')}',
      _ => String.fromCharCode(unit),
    });
  }
  return (literal..write("'")).toString();
}

/// Builds the namespace/locale projection read by TranslationCatalog.modular.
String renderRecipeLocaleAggregate({
  required String packageName,
  required Iterable<({String locale, String? feature})> entries,
}) {
  final sourcesByPath =
      <String, ({String locale, String symbol, String namespace})>{};
  for (final (:locale, :feature) in entries) {
    final normalized = normalizeRecipeLocale(locale);
    final (:path, :symbol, :namespace) = recipeLocaleReference(
      normalized,
      feature: feature,
    );
    if (sourcesByPath.containsKey(path)) {
      throw FormatException(
        'Duplicate translation locale "$normalized" in "$namespace".',
      );
    }
    sourcesByPath[path] = (
      locale: normalized,
      symbol: symbol,
      namespace: namespace,
    );
  }

  final output = StringBuffer();
  final grouped = <String, Map<String, String>>{};
  final paths = sourcesByPath.keys.toList()..sort();
  for (final (index, path) in paths.indexed) {
    final (:locale, :symbol, :namespace) = sourcesByPath[path]!;
    final alias = 'resource$index';
    output.writeln(
      'import ${_recipeLocaleString('package:$packageName/${path.substring(4)}')} as $alias;',
    );
    (grouped[namespace] ??= {})[locale] = '$alias.$symbol';
  }
  if (paths.isNotEmpty) output.writeln();

  output.writeln('''typedef VfGeneratedTranslationModule = ({
  String namespace,
  Map<String, Map<String, Object?>> translations,
});
''');
  const declaration =
      'const vfGeneratedTranslations = <VfGeneratedTranslationModule>';
  if (grouped.isEmpty) {
    output.writeln('$declaration[];');
    return output.toString();
  }
  output.writeln('$declaration[');
  for (final MapEntry(key: namespace, value: translations) in grouped.entries) {
    final namespaceField = 'namespace: ${_recipeLocaleString(namespace)}';
    final translationFields = [
      for (final MapEntry(key: locale, value: expression)
          in translations.entries)
        '${_recipeLocaleString(locale)}: $expression',
    ];
    final compactTranslations = _recipeCompactMap(translationFields);
    final compact = '  ($namespaceField, translations: $compactTranslations),';
    if (compact.length <= 80) {
      output.writeln(compact);
      continue;
    }
    output.writeln('  (');
    output.writeln('    $namespaceField,');
    final mapLine = '    translations: $compactTranslations,';
    if (mapLine.length <= 80) {
      output.writeln(mapLine);
    } else {
      output.writeln('    translations: {');
      for (final field in translationFields) {
        output.writeln('      $field,');
      }
      output.writeln('    },');
    }
    output.writeln('  ),');
  }
  output.writeln('];');
  return output.toString();
}

List<PlannedFileWrite> renderPlainController({
  required String packageName,
  required String feature,
  required String name,
  required String testImport,
  TemplateLayout layout = TemplateLayout.standard,
}) {
  final controller = '${_companionType(name)}Controller';
  final source = '${layout.featureRoot}/$feature/${name}_controller.dart';
  return [
    _companionFile('lib/$source', '''
final class $controller {
  $controller(this._counter);

  final int Function(int) _counter;
  int _count = 0;

  int get count => _count;

  void increment() => _count = _counter(_count);
}
'''),
    _companionFile(
      '${layout.testRoot}/$feature/${name}_controller_test.dart',
      '''
import '$testImport';

import 'package:$packageName/$source';

void main() {
  test('uses its own injected counter and state', () {
    final first = $controller((value) => value + 2);
    final second = $controller((value) => value + 1);

    first.increment();

    expect(first.count, 2);
    expect(second.count, 0);
  });
}
''',
    ),
  ];
}
