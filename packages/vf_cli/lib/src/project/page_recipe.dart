import 'dart:convert';

import '../../generator.dart' show generatorPathParameters;

import 'environment_manifest.dart';
import 'generated_file_transaction.dart';
import 'template_layout.dart';

part 'async_list_page_source.dart';

/// Identifies the authoritative declaration the managed aggregate imports.
({String path, String symbol}) connectedRouteDeclaration({
  required String routeId,
  required String feature,
  TemplateLayout layout = TemplateLayout.standard,
}) => (
  path: '${layout.sourceRoot}/$feature/${routeId}_route.dart',
  symbol: '${_pascalCase(routeId)}Route',
);

/// Renders additive files for the host catalog's typed page and binding.
List<PlannedFileWrite> renderConnectedPage({
  required String packageName,
  required String routeId,
  required String routePath,
  required String feature,
  required String bindingKey,
  TemplateLayout layout = TemplateLayout.standard,
}) {
  final name = _pascalCase(routeId);
  final segments = routePath == '/'
      ? const <String>[]
      : routePath.substring(1).split('/');
  final parameters = _parameterNames(segments);
  final hasParameters = parameters.isNotEmpty;
  final directory = '${layout.featureRoot}/$feature';
  final testDirectory = 'test/$directory';
  final facade = 'package:$packageName/framework/vf.dart';
  final featureImport = 'package:$packageName/$directory';
  final controllerClass = '${name}Controller';
  final controllerFile = '${routeId}_controller.dart';
  final pageClass = '${name}Page';
  final pageFile = '${routeId}_page.dart';
  final route = connectedRouteDeclaration(
    routeId: routeId,
    feature: feature,
    layout: layout,
  );
  final routeFile = '${routeId}_route.dart';
  final title = routeId.split('_').map(_pascalCase).join(' ');

  return [
    PlannedFileWrite(
      relativePath: 'lib/$directory/$controllerFile',
      content: _renderController(facade, controllerClass, hasParameters),
    ),
    PlannedFileWrite(
      relativePath: 'lib/$directory/$pageFile',
      content: _renderPage(
        facade: facade,
        controllerClass: controllerClass,
        controllerFile: controllerFile,
        pageClass: pageClass,
        hasParameters: hasParameters,
        title: title,
      ),
    ),
    PlannedFileWrite(
      relativePath: route.path,
      content: _renderRoute(
        facade: facade,
        routeClass: route.symbol,
        routeId: routeId,
        routePath: routePath,
        segments: segments,
        parameters: parameters,
        bindingKey: bindingKey,
        controllerClass: controllerClass,
        controllerFile: controllerFile,
        pageClass: pageClass,
        pageFile: pageFile,
      ),
    ),
    PlannedFileWrite(
      relativePath: '$testDirectory/${routeId}_controller_test.dart',
      content: _renderControllerTest(
        controllerClass: controllerClass,
        controllerImport: '$featureImport/$controllerFile',
        routeClass: route.symbol,
        routeImport: '$featureImport/$routeFile',
        segments: segments,
        parameters: parameters,
      ),
    ),
    PlannedFileWrite(
      relativePath: '$testDirectory/${routeId}_page_test.dart',
      content: _renderPageTest(
        controllerClass: controllerClass,
        controllerImport: '$featureImport/$controllerFile',
        pageClass: pageClass,
        pageImport: '$featureImport/$pageFile',
        hasParameters: hasParameters,
        title: title,
      ),
    ),
  ];
}

String _renderController(
  String facade,
  String controller,
  bool hasParameters,
) =>
    '''import '$facade';

${_declaration(controller, 'VfController')}
  $controller(${hasParameters ? 'this.pathLabel' : ''}) {
    _count = ownSignal(0.obs);
  }

${hasParameters ? '  final String pathLabel;\n\n' : ''}  late final FlutterSignal<int> _count;
  ReadonlySignal<int> get count => _count;

  void increment() {
    updateIfActive(_count, (value) => value + 1);
  }
}
''';

String _renderPage({
  required String facade,
  required String controllerClass,
  required String controllerFile,
  required String pageClass,
  required bool hasParameters,
  required String title,
}) {
  final constructor = _formatLine(
    '  const $pageClass({super.key, required this.controller});',
    '''  const $pageClass({
    super.key,
    required this.controller,
  });''',
  );
  return '''import 'package:material_ui/material_ui.dart';

import '$facade';

import '$controllerFile';

${_declaration(pageClass, 'StatelessWidget')}
$constructor

  final $controllerClass controller;

  @override
  Widget build(BuildContext context) {
    const title = '$title';
    return Scaffold(
      appBar: AppBar(title: const Text(title)),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
${hasParameters ? '            Text(controller.pathLabel),\n' : ''}            VfWatch(builder: (_) => Text('Count: \${controller.count.value}')),
            ElevatedButton(
              onPressed: controller.increment,
              child: const Text('Increment'),
            ),
          ],
        ),
      ),
    );
  }
}
''';
}

String _renderRoute({
  required String facade,
  required String routeClass,
  required String routeId,
  required String routePath,
  required List<String> segments,
  required Map<int, String> parameters,
  required String bindingKey,
  required String controllerClass,
  required String controllerFile,
  required String pageClass,
  required String pageFile,
}) {
  final hasParameters = parameters.isNotEmpty;
  final names = parameters.values;
  final urlRecord = '({${names.map((name) => 'String $name').join(', ')}})';
  final urlType = hasParameters ? '_RouteUrl' : 'Null';
  final declaringType = hasParameters
      ? '${_formatLine('typedef _RouteUrl = $urlRecord;', '''
typedef _RouteUrl = ({
${names.map((name) => '  String $name,').join('\n')}
});''')}\n\n'
      : '';
  final constructor = hasParameters
      ? _renderParameterizedConstructor(routeClass, names)
      : '  const $routeClass() : super(name: routeName);';
  final pathDeclaration = _formatLine(
    "  static const routePath = '$routePath';",
    "  static const routePath =\n      '$routePath';",
  );
  final keyStart = '  static const controllerKey = VfKey<$controllerClass>(';
  final controllerKey = _formatLine(
    "${keyStart}qualifier: '$bindingKey');",
    keyStart.length <= 80
        ? '''$keyStart
    qualifier: '$bindingKey',
  );'''
        : '''  static const controllerKey =
      VfKey<$controllerClass>(
        qualifier: '$bindingKey',
      );''',
  );
  final constructorCall = parameters.length == 1
      ? 'url.${names.single}'
      : "[${names.map((name) => 'url.$name').join(', ')}].join(' / ')";
  final controllerFactory = _formatLine(
    '        (_) => $controllerClass(${hasParameters ? constructorCall : ''}),',
    hasParameters && parameters.length > 1
        ? '''        (_) => $controllerClass(
          [
${names.map((name) => '            url.$name,').join('\n')}
          ].join(' / '),
        ),'''
        : '''        (_) => $controllerClass(
${hasParameters ? '          $constructorCall,\n' : ''}        ),''',
  );
  final pageBuilder = _formatLine(
    '      builder: (_, controller) => $pageClass(controller: controller),',
    '      builder: (_, controller) =>\n'
        '          $pageClass(controller: controller),',
  );
  return '''import 'package:material_ui/material_ui.dart';

import '$facade';

import '$controllerFile';
import '$pageFile';

$declaringType/// The typed destination for [$pageClass].
${_declaration(routeClass, 'VfRoute<void>')}
$constructor

  static const routeName = '$routeId';
$pathDeclaration
$controllerKey
${hasParameters ? '\n  final _RouteUrl _url;\n' : ''}
  @override
  Uri get uri => _encode(${hasParameters ? '_url' : 'null'});

  static final definition = VfRouteDefinition.typed<$urlType, Null, void>(
    path: routePath,
    name: routeName,
    urlCodec: (encode: _encode, decode: _decode),
    memoryCodec: (
      encode: (_) => null,
      decode: _decodeMemory,
      fromUrl: () => null,
    ),
    decodeResult: (_) => throw const FormatException('Expected no result.'),
    registrations: (${hasParameters ? 'url' : '_'}, _) => [
${_formatLine('      VfController.registration<$controllerClass>(', '''      VfController.registration<
        $controllerClass
      >(''')}
        controllerKey,
$controllerFactory
        bindingId: '$bindingKey',
      ),
    ],
    builder: (context, scope, _, _, _) => _buildPage(context, scope),
  );

  static Widget _buildPage(BuildContext context, VfScope scope) {
    return VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
$pageBuilder
    );
  }

${_renderUrlCodec(segments, parameters)}
  static Null _decodeMemory(Object? value) {
    if (value != null) {
      throw const FormatException('Expected no route argument.');
    }
    return null;
  }
}
''';
}

String _renderParameterizedConstructor(
  String routeClass,
  Iterable<String> names,
) {
  final inputs = names.map((name) => 'required String $name');
  final parameterList = inputs.join(', ');
  final recordValue = names.map((name) => '$name: $name').join(', ');
  final signature = '  const $routeClass({$parameterList})';
  final superCall = 'super(name: $routeClass.routeName);';
  if (signature.length <= 80) {
    final oneLine = '$signature : _url = ($recordValue), $superCall';
    if (oneLine.length <= 80) return oneLine;
    return '''$signature
    : ${_renderUrlInitializer(names, indent: '      ')}
      $superCall''';
  }
  return '''  const $routeClass({
${inputs.map((input) => '    $input,').join('\n')}
  }) : ${_renderUrlInitializer(names, indent: '       ')}
       $superCall''';
}

String _renderUrlInitializer(Iterable<String> names, {required String indent}) {
  final recordValue = names.map((name) => '$name: $name').join(', ');
  final fields = names.map(
    (name) => _formatLine(
      '$indent  $name: $name,',
      '$indent  $name:\n$indent      $name,',
    ),
  );
  return _formatLine(
    '_url = ($recordValue),',
    '_url = (\n${fields.join('\n')}\n$indent),',
    column: indent.length,
  );
}

String _renderUrlCodec(List<String> segments, Map<int, String> parameters) {
  if (parameters.isEmpty) {
    return '''  static Uri _encode(Null _) => Uri(path: routePath);

  static Null _decode(Uri uri) {
    if (uri.path != routePath || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('Expected the declared route path.');
    }
    return null;
  }
''';
  }
  final encoded = [
    "''",
    for (final (index, segment) in segments.indexed)
      if (parameters[index] case final parameter?)
        '_pathValue(url.$parameter)'
      else
        "'$segment'",
  ];
  final validation = [
    'uri.hasQuery',
    'uri.hasFragment',
    'segments.length != ${segments.length}',
    for (final (index, segment) in segments.indexed)
      if (!parameters.containsKey(index)) "segments[$index] != '$segment'",
  ];
  final decoded = [
    for (final entry in parameters.entries)
      '${entry.value}: _pathValue(segments[${entry.key}])',
  ];
  return '''${_formatLine('  static Uri _encode(_RouteUrl url) => Uri(pathSegments: [${encoded.join(', ')}]);', '''  static Uri _encode(_RouteUrl url) =>
      Uri(pathSegments: [${encoded.join(', ')}]);''', fallback: '''  static Uri _encode(_RouteUrl url) => Uri(
    pathSegments: [
${encoded.map((part) => '      $part,').join('\n')}
    ],
  );''')}

  static _RouteUrl _decode(Uri uri) {
    final segments = uri.pathSegments;
${_formatLine("    if (${validation.join(' || ')}) {", "    if (${validation.join(' ||\n        ')}) {")}
      throw const FormatException('Expected the declared route path.');
    }
${_formatLine('    return (${decoded.join(', ')});', '''    return (
${decoded.map((field) => '      $field,').join('\n')}
    );''')}
  }

  static String _pathValue(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      throw const FormatException('Expected a nonempty route parameter.');
    }
    return value;
  }
''';
}

String _renderControllerTest({
  required String controllerClass,
  required String controllerImport,
  required String routeClass,
  required String routeImport,
  required List<String> segments,
  required Map<int, String> parameters,
}) {
  final hasParameters = parameters.isNotEmpty;
  final sampleValue = hasParameters ? "'Example'" : '';
  final samplePath = [
    for (final (index, segment) in segments.indexed)
      parameters.containsKey(index) ? 'a%2Fb' : segment,
  ].join('/');
  final routeArgs = parameters.values.map((name) => "$name: 'a/b'");
  final routeCall = _formatLine(
    "    const route = $routeClass(${routeArgs.join(', ')});",
    '''    const route = $routeClass(
${routeArgs.map((arg) => '      $arg,').join('\n')}
    );''',
  );
  return '''import 'package:flutter_test/flutter_test.dart';

import '$controllerImport';
import '$routeImport';

void main() {
  test('keeps counter state separate for each controller', () async {
${_localAssignment('first', controllerClass, sampleValue)}
${_localAssignment('second', controllerClass, sampleValue)}
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.initialize();
    await second.initialize();

    first.increment();

    expect(first.count.value, 1);
    expect(second.count.value, 0);
  });

  test('the typed destination and URL codec agree', () {
$routeCall
${_formatLine("    expect(route.uri.toString(), '/$samplePath');", "    expect(\n      route.uri.toString(),\n      '/$samplePath',\n    );")}
    final definition = $routeClass.definition;
    final prepared = definition.prepare(route, fromUrl: true);

    expect(prepared.route.uri, route.uri);
  });
}
''';
}

String _renderPageTest({
  required String controllerClass,
  required String controllerImport,
  required String pageClass,
  required String pageImport,
  required bool hasParameters,
  required String title,
  String? controllerArguments,
}) {
  final titleFinder = controllerArguments == null
      ? 'find.text(title)'
      : 'find.widgetWithText(AppBar, title)';
  final incrementFinder = controllerArguments == null
      ? "find.text('Increment')"
      : "find.widgetWithText(ElevatedButton, 'Increment')";
  return '''import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '$controllerImport';
import '$pageImport';

void main() {
  testWidgets('renders and increments the counter', (tester) async {
${_localAssignment('controller', controllerClass, controllerArguments ?? (hasParameters ? "'Example'" : ''))}
    addTearDown(controller.dispose);
    await controller.initialize();

${_localAssignment('page', pageClass, 'controller: controller')}
    await tester.pumpWidget(MaterialApp(home: page));

    const title = '$title';
    expect($titleFinder, findsOneWidget);
${hasParameters ? "    expect(find.text('Example'), findsOneWidget);\n" : ''}    expect(find.text('Count: 0'), findsOneWidget);
    await tester.tap($incrementFinder);
    await tester.pump();

    expect(find.text('Count: 1'), findsOneWidget);
  });
}
''';
}

Map<int, String> _parameterNames(List<String> segments) {
  final result = <int, String>{};
  final used = <String>{};
  for (final (index, segment) in segments.indexed) {
    if (!segment.startsWith(':')) continue;
    final pascal = _pascalCase(segment.substring(1));
    final camel = '${pascal[0].toLowerCase()}${pascal.substring(1)}';
    final base =
        EnvironmentManifest.validateProjectName(camel.toLowerCase()).isEmpty &&
            !_recordMembers.contains(camel)
        ? camel
        : 'param$pascal';
    var name = base;
    var suffix = 1;
    while (!used.add(name)) {
      name = '$base${++suffix}';
    }
    result[index] = name;
  }
  return result;
}

const _recordMembers = {'hashCode', 'runtimeType', 'noSuchMethod', 'toString'};

String _pascalCase(String name) => name
    .split('_')
    .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
    .join();

String _declaration(String name, String superclass) => _formatLine(
  'final class $name extends $superclass {',
  'final class $name\n    extends $superclass {',
);

String _localAssignment(String name, String constructor, String argument) =>
    _formatLine(
      '    final $name = $constructor($argument);',
      '    final $name = $constructor(\n      $argument,\n    );',
    );

String _formatLine(
  String line,
  String wrapped, {
  int column = 0,
  String? fallback,
}) {
  if (line.length + column <= 80) return line;
  if (fallback != null && wrapped.split('\n').any((line) => line.length > 80)) {
    return fallback;
  }
  return wrapped;
}

/// A source declaration already verified by the planner.
typedef SourceRef = ({String relativePath, String symbol});

enum RouteParamLocation { path, query, local }

enum RouteScalar { string, intValue, boolValue, doubleValue, numValue }

typedef RouteParameter = ({
  RouteParamLocation location,
  String name,
  RouteScalar type,
  bool nullable,
});

typedef RouteRegistration = ({
  String id,
  String path,
  String feature,
  List<RouteParameter> parameters,
  RouteScalar? result,
  SourceRef? existingPage,
});

enum ExistingControllerConstructor {
  noArguments,
  legacyPathLabel,
  typedParameters,
}

/// Exact controller and widget test destinations for a generated typed page.
({String controller, String page}) typedRouteTestPaths(
  RouteRegistration route,
  TemplateLayout layout,
) {
  final base = '${layout.testRoot}/${route.feature}/${route.id}';
  return (
    controller: '${base}_controller_test.dart',
    page: '${base}_page_test.dart',
  );
}

/// Renders a checked route without reading or changing the project.
List<PlannedFileWrite> renderTypedRoute({
  required String packageName,
  required RouteRegistration route,
  required String bindingKey,
  SourceRef? primaryController,
  String? pageControllerParameter,
  ExistingControllerConstructor? existingControllerConstructor,
  Iterable<({String key, SourceRef controller})> auxiliaryControllers =
      const [],
  TemplateLayout layout = TemplateLayout.standard,
  bool generateTests = false,
}) {
  _validateTypedRoute(route);
  final existing = route.existingPage;
  if (existing != null && generateTests) {
    throw ArgumentError('Tests are generated only for new typed pages.');
  }
  if (existing != null &&
      (primaryController == null ||
          pageControllerParameter == null ||
          existingControllerConstructor == null)) {
    throw ArgumentError('An existing page needs checked controller facts.');
  }
  if (existing == null &&
      (primaryController != null ||
          pageControllerParameter != null ||
          existingControllerConstructor != null)) {
    throw ArgumentError('Controller facts apply only to an existing page.');
  }
  final name = _pascalCase(route.id);
  final directory = '${layout.featureRoot}/${route.feature}';
  final title = route.id.split('_').map(_pascalCase).join(' ');
  final facade = 'package:$packageName/framework/vf.dart';
  final controller =
      primaryController ??
      (
        relativePath: 'lib/$directory/${route.id}_controller.dart',
        symbol: '${name}Controller',
      );
  final page =
      existing ??
      (
        relativePath: 'lib/$directory/${route.id}_page.dart',
        symbol: '${name}Page',
      );
  final auxiliaries = auxiliaryControllers.toList(growable: false);
  final writes = <PlannedFileWrite>[];
  if (existing == null) {
    writes.add(
      PlannedFileWrite(
        relativePath: controller.relativePath,
        content: _typedController(facade, controller.symbol, route.parameters),
      ),
    );
    writes.add(
      PlannedFileWrite(
        relativePath: page.relativePath,
        content: _renderPage(
          facade: facade,
          controllerClass: controller.symbol,
          controllerFile: '${route.id}_controller.dart',
          pageClass: page.symbol,
          hasParameters: false,
          title: title,
        ),
      ),
    );
  }
  writes.add(
    PlannedFileWrite(
      relativePath: 'lib/$directory/${route.id}_route.dart',
      content: _typedRouteSource(
        packageName: packageName,
        facade: facade,
        route: route,
        bindingKey: bindingKey,
        controller: controller,
        page: page,
        pageControllerParameter: pageControllerParameter ?? 'controller',
        existingConstructor: existingControllerConstructor,
        auxiliaries: auxiliaries,
      ),
    ),
  );
  if (generateTests) {
    final tests = typedRouteTestPaths(route, layout);
    final controllerImport =
        'package:$packageName/$directory/${route.id}_controller.dart';
    final pageImport = 'package:$packageName/$directory/${route.id}_page.dart';
    final arguments = [
      for (final parameter in route.parameters)
        '${parameter.name}: ${_typedTestSample(parameter)}',
    ].join(', ');
    writes.addAll([
      PlannedFileWrite(
        relativePath: tests.controller,
        content: _renderTypedControllerTest(
          controllerClass: controller.symbol,
          controllerImport: controllerImport,
          arguments: arguments,
          parameters: route.parameters,
        ),
      ),
      PlannedFileWrite(
        relativePath: tests.page,
        content: _renderPageTest(
          controllerClass: controller.symbol,
          controllerImport: controllerImport,
          pageClass: page.symbol,
          pageImport: pageImport,
          hasParameters: false,
          title: title,
          controllerArguments: arguments,
        ),
      ),
    ]);
  }
  return writes;
}

String _typedTestSample(RouteParameter parameter) => parameter.nullable
    ? 'null'
    : switch (parameter.type) {
        RouteScalar.string => "'example'",
        RouteScalar.intValue => '7',
        RouteScalar.boolValue => 'true',
        RouteScalar.doubleValue => '1.5',
        RouteScalar.numValue => '2.5',
      };

String _renderTypedControllerTest({
  required String controllerClass,
  required String controllerImport,
  required String arguments,
  required List<RouteParameter> parameters,
}) {
  final fieldChecks = [
    for (final parameter in parameters)
      '    expect(first.${parameter.name}, ${_typedTestSample(parameter)});',
  ].join('\n');
  return '''import 'package:flutter_test/flutter_test.dart';

import '$controllerImport';

void main() {
  test('keeps controller state independent and accepts typed inputs', () async {
${_localAssignment('first', controllerClass, arguments)}
${_localAssignment('second', controllerClass, arguments)}
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.initialize();
    await second.initialize();

${fieldChecks.isEmpty ? '' : '$fieldChecks\n'}    first.increment();
    expect(first.count.value, 1);
    expect(second.count.value, 0);
  });
}
''';
}

List<PlannedFileWrite> renderStandaloneController({
  required String packageName,
  required String feature,
  required String name,
  TemplateLayout layout = TemplateLayout.standard,
}) {
  final type = '${_pascalCase(name)}Controller';
  final directory = '${layout.featureRoot}/$feature';
  return [
    PlannedFileWrite(
      relativePath: 'lib/$directory/${name}_controller.dart',
      content: _typedController(
        'package:$packageName/framework/vf.dart',
        type,
        const [],
      ),
    ),
    PlannedFileWrite(
      relativePath: 'test/$directory/${name}_controller_test.dart',
      content:
          '''import 'package:flutter_test/flutter_test.dart';

import 'package:$packageName/$directory/${name}_controller.dart';

void main() {
  test('keeps controller state independent', () async {
    final first = $type();
    final second = $type();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.initialize();
    await second.initialize();
    first.increment();
    expect(first.count.value, 1);
    expect(second.count.value, 0);
  });
}
''',
    ),
  ];
}

List<PlannedFileWrite> renderStandaloneGuard({
  required String packageName,
  required String feature,
  required String name,
  bool asynchronous = false,
  TemplateLayout layout = TemplateLayout.standard,
}) => [
  PlannedFileWrite(
    relativePath: '${layout.sourceRoot}/$feature/${name}_guard.dart',
    content:
        '''${asynchronous ? '' : "import 'dart:async';\n\n"}import 'package:$packageName/framework/vf.dart';

${asynchronous ? 'Future' : 'FutureOr'}<({VfGuardAction action, VfRoute? to})> ${_camelCase(name)}Guard(
  VfRoute request,
) ${asynchronous ? 'async ' : ''}=> (action: VfGuardAction.allow, to: null);
''',
  ),
];

String _camelCase(String value) {
  final pascal = _pascalCase(value);
  return '${pascal[0].toLowerCase()}${pascal.substring(1)}';
}

String _scalarType(RouteScalar scalar) => switch (scalar) {
  RouteScalar.string => 'String',
  RouteScalar.intValue => 'int',
  RouteScalar.boolValue => 'bool',
  RouteScalar.doubleValue => 'double',
  RouteScalar.numValue => 'num',
};

String _fieldType(RouteParameter p) =>
    '${_scalarType(p.type)}${p.nullable ? '?' : ''}';

void _validateTypedRoute(RouteRegistration route) {
  if (route.path.length > 180) {
    throw const FormatException('Use a canonical route path.');
  }
  // Validate the host's path shape without narrowing typed camelCase fields.
  final hostPath = route.path
      .split('/')
      .map((segment) => segment.startsWith(':') ? 'p' : segment)
      .join('/');
  generatorPathParameters(hostPath);
  final names = <String>{};
  final segments = route.path.startsWith('/')
      ? route.path.substring(1).split('/')
      : <String>[];
  final pathNames = segments
      .where((s) => s.startsWith(':'))
      .map((s) => s.substring(1))
      .toList();
  for (final p in route.parameters) {
    if (!RegExp(r'^[a-z][a-zA-Z0-9]*$').hasMatch(p.name) ||
        _recordMembers.contains(p.name) ||
        _controllerMembers.contains(p.name) ||
        (p.name != 'show' &&
            p.name == p.name.toLowerCase() &&
            EnvironmentManifest.validateProjectName(p.name).isNotEmpty) ||
        !names.add(p.name)) {
      throw ArgumentError('Invalid or duplicate route parameter: ${p.name}.');
    }
    if (p.location == RouteParamLocation.local && !p.nullable) {
      throw ArgumentError('Required local input has no URL fallback.');
    }
    if (p.location == RouteParamLocation.path && p.nullable) {
      throw ArgumentError('Path parameters cannot be nullable.');
    }
  }
  final declared = route.parameters
      .where((p) => p.location == RouteParamLocation.path)
      .map((p) => p.name)
      .toSet();
  if (!route.path.startsWith('/') ||
      pathNames.length != pathNames.toSet().length ||
      declared.length != pathNames.length ||
      !declared.containsAll(pathNames)) {
    throw ArgumentError('Path parameters must match the declared path.');
  }
}

const _controllerMembers = {
  'count',
  'increment',
  'lifecycle',
  'scope',
  'cancellation',
  'isInitialized',
  'isDisposed',
  'isActive',
  'initialize',
  'scheduleReady',
  'onReady',
  'onInit',
  'onDispose',
  'ownSignal',
  'ownComputed',
  'ownSubscription',
  'ownDisposer',
  'writeIfActive',
  'updateIfActive',
  'mutateIfActive',
  'runGuarded',
  'dispose',
  'registerReactionCleanup',
  'debugDisposerCount',
};

String _typedController(
  String facade,
  String type,
  List<RouteParameter> parameters,
) {
  final fields = parameters
      .map((p) => '  final ${_fieldType(p)} ${p.name};')
      .join('\n');
  final args = parameters.map((p) => '    required this.${p.name},').join('\n');
  final ctor = parameters.isEmpty ? '  $type() {' : '  $type({\n$args\n  }) {';
  return '''import '$facade';

final class $type extends VfController {
$ctor
    _count = ownSignal(0.obs);
  }

${fields.isEmpty ? '' : '$fields\n\n'}  late final FlutterSignal<int> _count;
  ReadonlySignal<int> get count => _count;

  void increment() {
    updateIfActive(_count, (value) => value + 1);
  }
}
''';
}

String _typedRouteSource({
  required String packageName,
  required String facade,
  required RouteRegistration route,
  required String bindingKey,
  required SourceRef controller,
  required SourceRef page,
  required String pageControllerParameter,
  required ExistingControllerConstructor? existingConstructor,
  required List<({String key, SourceRef controller})> auxiliaries,
}) {
  final url = route.parameters
      .where((p) => p.location != RouteParamLocation.local)
      .toList();
  final local = route.parameters
      .where((p) => p.location == RouteParamLocation.local)
      .toList();
  final pathParams = route.parameters
      .where((p) => p.location == RouteParamLocation.path)
      .toList();
  final query = route.parameters
      .where((p) => p.location == RouteParamLocation.query)
      .toList();
  final segments = route.path == '/'
      ? <String>[]
      : route.path.substring(1).split('/');
  final result = route.result == null ? 'void' : _scalarType(route.result!);
  final urlType = url.isEmpty ? 'Null' : '_RouteUrl';
  final memoryType = local.isEmpty ? 'Null' : '_RouteMemory';
  String recordType(String type, List<RouteParameter> fields) => fields.isEmpty
      ? ''
      : 'typedef $type = ({\n${fields.map((p) => '  ${_fieldType(p)} ${p.name},').join('\n')}\n});\n\n';
  String recordValue(List<RouteParameter> fields) => fields.isEmpty
      ? 'null'
      : '(${fields.map((p) => '${p.name}: ${p.name}').join(', ')},)';
  final constructor = route.parameters.isEmpty
      ? '  const ${_pascalCase(route.id)}Route() : super(name: routeName);'
      : '''  const ${_pascalCase(route.id)}Route({
${route.parameters.map((p) => '    ${p.nullable ? '' : 'required '}${_fieldType(p)} ${p.name},').join('\n')}
  }) : ${url.isEmpty ? '' : '_url = ${recordValue(url)},\n       '}super(name: routeName${local.isEmpty ? '' : ', arguments: ${recordValue(local)}'});''';
  final imports = <String>{
    controller.relativePath,
    page.relativePath,
    for (final a in auxiliaries) a.controller.relativePath,
  };
  String sourceImport(String path) {
    if (!path.startsWith('lib/') || path.contains('..') || path.contains("'")) {
      throw ArgumentError('Expected a checked lib source path.');
    }
    return "import 'package:$packageName/${path.substring(4)}';";
  }

  final encodedSegments = <String>['\'\''];
  for (final segment in segments) {
    if (segment.startsWith(':')) {
      encodedSegments.add('_pathValue(url.${segment.substring(1)}.toString())');
    } else {
      encodedSegments.add(jsonEncode(segment));
    }
  }
  final checks = <String>[
    'uri.hasFragment',
    'segments.length != ${segments.length}',
    for (final (index, segment) in segments.indexed)
      if (!segment.startsWith(':'))
        'segments[$index] != ${jsonEncode(segment)}',
    if (query.isEmpty)
      'uri.hasQuery'
    else
      'uri.queryParametersAll.keys.any((key) => !const {${query.map((p) => jsonEncode(p.name)).join(', ')}}.contains(key))',
    for (final p in query)
      '(uri.queryParametersAll[${jsonEncode(p.name)}]?.length ?? 0) ${p.nullable ? '>' : '!='} 1',
  ];
  String parse(RouteParameter p, String value) => switch (p.type) {
    RouteScalar.string => value,
    RouteScalar.intValue => 'int.parse($value)',
    RouteScalar.boolValue => '_parseBool($value)',
    RouteScalar.doubleValue => 'double.parse($value)',
    RouteScalar.numValue => 'num.parse($value)',
  };
  final fields = <String>[];
  for (final p in url) {
    if (p.location == RouteParamLocation.path) {
      final index = segments.indexOf(':${p.name}');
      fields.add('${p.name}: ${parse(p, '_pathValue(segments[$index])')},');
    } else {
      final value = 'uri.queryParameters[${jsonEncode(p.name)}]';
      fields.add(
        '${p.name}: ${p.nullable ? '$value == null ? null : ' : ''}${parse(p, '$value!')},',
      );
    }
  }
  final urlCodec = url.isEmpty
      ? '''  static Uri _encode(Null _) => Uri(path: routePath);

  static Null _decode(Uri uri) {
    if (uri.path != routePath || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('Expected the declared route path.');
    }
    return null;
  }
'''
      : '''  static Uri _encode(_RouteUrl url) => Uri(
    ${segments.isEmpty ? "path: '/'," : "pathSegments: [${encodedSegments.join(', ')}],"}
${query.isEmpty ? '' : '''    queryParameters: {
${query.map((p) => p.nullable ? '      if (url.${p.name} != null) ${jsonEncode(p.name)}: url.${p.name}.toString(),' : '      ${jsonEncode(p.name)}: url.${p.name}.toString(),').join('\n')}
    },
'''}  );

  static _RouteUrl _decode(Uri uri) {
    final segments = uri.pathSegments;
    if (${checks.join(' ||\n        ')}) {
      throw const FormatException('Expected the declared route path and query.');
    }
    return (
${fields.map((field) => '      $field').join('\n')}
    );
  }
${pathParams.isEmpty ? '' : '''
  static String _pathValue(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      throw const FormatException('Expected a nonempty route parameter.');
    }
    return value;
  }
'''}${url.any((p) => p.type == RouteScalar.boolValue) ? '''
  static bool _parseBool(String value) => switch (value) {
    'true' => true,
    'false' => false,
    _ => throw const FormatException('Expected true or false.'),
  };
''' : ''}''';
  final memoryCodec = local.isEmpty
      ? '''      encode: (_) => null,
      decode: _decodeMemory,
      fromUrl: () => null,'''
      : '''      encode: (value) => value,
      decode: (value) => value as _RouteMemory,
      fromUrl: () => (${local.map((p) => '${p.name}: null').join(', ')},),''';
  final memoryDecoder = local.isEmpty
      ? '''
  static Null _decodeMemory(Object? value) {
    if (value != null) {
      throw const FormatException('Expected no route argument.');
    }
    return null;
  }
'''
      : '';
  final factoryArgs =
      existingConstructor == ExistingControllerConstructor.noArguments
      ? ''
      : existingConstructor == ExistingControllerConstructor.legacyPathLabel
      ? pathParams.isEmpty
            ? throw ArgumentError('Legacy path label needs a path parameter.')
            : pathParams.map((p) => 'url.${p.name}.toString()').length == 1
            ? 'url.${pathParams.first.name}.toString()'
            : '[${pathParams.map((p) => 'url.${p.name}.toString()').join(', ')}].join(\' / \')'
      : route.parameters
            .map(
              (p) =>
                  '${p.name}: ${p.location == RouteParamLocation.local ? 'memory' : 'url'}.${p.name}',
            )
            .join(', ');
  final auxiliaryKeys = [
    for (var i = 0; i < auxiliaries.length; i++)
      '''  static const auxiliaryKey$i = VfKey<${auxiliaries[i].controller.symbol}>(
    qualifier: ${jsonEncode(auxiliaries[i].key)},
  );''',
  ].join('\n');
  final auxiliaryRegistrations = [
    for (var i = 0; i < auxiliaries.length; i++)
      '''      VfController.registration<${auxiliaries[i].controller.symbol}>(
        auxiliaryKey$i,
        (_) => ${auxiliaries[i].controller.symbol}(),
        bindingId: ${jsonEncode(auxiliaries[i].key)},
      ),''',
  ].join('\n');
  final needsUrl = factoryArgs.contains('url.');
  final needsMemory = factoryArgs.contains('memory.');
  return '''import 'package:material_ui/material_ui.dart';

import '$facade';

${imports.map(sourceImport).join('\n')}

${recordType('_RouteUrl', url)}${recordType('_RouteMemory', local)}final class ${_pascalCase(route.id)}Route extends VfRoute<$result> {
$constructor

  static const routeName = ${jsonEncode(route.id)};
  static const routePath = ${jsonEncode(route.path)};
  static const controllerKey = VfKey<${controller.symbol}>(
    qualifier: ${jsonEncode(bindingKey)},
  );
${auxiliaryKeys.isEmpty ? '' : '$auxiliaryKeys\n'}${url.isEmpty ? '' : '\n  final _RouteUrl _url;\n'}
  @override
  Uri get uri => _encode(${url.isEmpty ? 'null' : '_url'});

  static final definition = VfRouteDefinition.typed<$urlType, $memoryType, $result>(
    path: routePath,
    name: routeName,
    urlCodec: (encode: _encode, decode: _decode),
    memoryCodec: (
$memoryCodec
    ),
    decodeResult: ${route.result == null ? "(_) => throw const FormatException('Expected no result.')" : '(value) => value as $result'},
    registrations: (${needsUrl ? 'url' : '_'}, ${needsMemory ? 'memory' : '_'}) => [
      VfController.registration<${controller.symbol}>(
        controllerKey,
        (_) => ${controller.symbol}($factoryArgs),
        bindingId: ${jsonEncode(bindingKey)},
      ),
${auxiliaryRegistrations.isEmpty ? '' : '$auxiliaryRegistrations\n'}    ],
    builder: (context, scope, _, _, _) => VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
      builder: (_, controller) => ${page.symbol}($pageControllerParameter: controller),
    ),
  );

$urlCodec$memoryDecoder}
''';
}
