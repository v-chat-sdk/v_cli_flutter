import 'dart:convert';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';

enum OfficialInputKind { text, flag, list }

typedef OfficialInput = ({
  String name,
  String help,
  OfficialInputKind kind,
  String? valueName,
  List<String>? allowed,
  String? defaultValue,
  bool required,
});

/// Trusted grammar and content version for a VF-owned recipe.
final class OfficialRecipeDescriptor {
  const OfficialRecipeDescriptor(
    this.command,
    this.description, {
    this.positional = 'name',
    this.optionalPositional = false,
    this.options = const [],
    this.requiredCapabilities = const [],
    this.contentVersion = 1,
  });

  final String command;
  final String description;
  final String positional;
  final bool optionalPositional;
  final List<OfficialInput> options;
  final List<String> requiredCapabilities;
  final int contentVersion;

  String get id => 'vf.$command';

  List<OfficialInput> get _inputs => [
    _option(positional, description, required: !optionalPositional),
    ...options,
  ];

  Map<String, Object?> toJson() => {
    'schemaVersion': 2,
    'contentVersion': contentVersion,
    'id': id,
    'description': description,
    'positional': {'name': positional, 'required': !optionalPositional},
    'options': [
      for (final input in options)
        {
          'name': input.name,
          'description': input.help,
          'type': input.kind.name,
          'required': input.required,
          if (input.defaultValue != null) 'default': input.defaultValue,
          if (input.allowed != null) 'allowed': input.allowed,
        },
    ],
    'requiredCapabilities': requiredCapabilities,
  };

  String get sha256Digest =>
      sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();

  String get invocation => [
    'vf generate $command',
    optionalPositional ? '[<$positional>]' : '<$positional>',
    for (final input in options)
      if (input.kind == OfficialInputKind.flag)
        '[--${input.name}]'
      else
        _optionSyntax(input),
    '[--dry-run]',
    '[--json]',
  ].join(' ');

  void register(ArgParser parser) {
    for (final input in options) {
      switch (input.kind) {
        case OfficialInputKind.text:
          parser.addOption(
            input.name,
            help: input.help,
            valueHelp: input.valueName,
            allowed: input.allowed,
            defaultsTo: input.defaultValue,
          );
        case OfficialInputKind.flag:
          parser.addFlag(input.name, help: input.help, negatable: false);
        case OfficialInputKind.list:
          parser.addMultiOption(
            input.name,
            help: input.help,
            valueHelp: input.valueName,
            splitCommas: false,
          );
      }
    }
  }

  Map<String, List<String>> tokens(ArgResults args) {
    final optionsByName = {for (final option in options) option.name: option};
    final seen = <String>{};
    final arguments = args.arguments.iterator;
    while (arguments.moveNext()) {
      final token = arguments.current;
      if (token == '--') break;
      if (!token.startsWith('--')) continue;
      final equals = token.indexOf('=');
      final name = token.substring(2, equals == -1 ? token.length : equals);
      final option = optionsByName[name];
      if (option == null) continue;
      if (option.kind != OfficialInputKind.list && !seen.add(name)) {
        throw FormatException('Supply "--$name" only once.');
      }
      if (equals == -1 && option.kind != OfficialInputKind.flag) {
        arguments.moveNext();
      }
    }
    return {
      if (args.rest.isNotEmpty) positional: [args.rest.single],
      for (final input in options)
        if (args.wasParsed(input.name))
          input.name: switch (input.kind) {
            OfficialInputKind.text => [args.option(input.name)!],
            OfficialInputKind.flag => [args.flag(input.name).toString()],
            OfficialInputKind.list => args.multiOption(input.name),
          },
    };
  }

  Map<String, Object> normalize(Map<String, List<String>> tokens) {
    final declarations = {for (final input in _inputs) input.name: input};
    for (final field in tokens.keys) {
      if (!declarations.containsKey(field)) {
        throw FormatException('Unknown input "$field" for "$id".');
      }
    }
    final normalized = <String, Object>{};
    for (final input in _inputs) {
      if (tokens[input.name] case final value?) {
        normalized[input.name] = _parse(input, value);
      } else if (input.defaultValue case final value?) {
        normalized[input.name] = value;
      } else if (input.required) {
        throw FormatException('Provide "${input.name}" for "$id".');
      }
    }
    return Map.unmodifiable(normalized);
  }

  Map<String, List<String>> replayTokens(Map<String, Object?> values) {
    final declarations = {for (final input in _inputs) input.name: input};
    return {
      for (final MapEntry(:key, :value) in values.entries)
        key: switch ((declarations[key]?.kind, value)) {
          (OfficialInputKind.text, final String text) => [text],
          (OfficialInputKind.flag, true) => ['true'],
          (OfficialInputKind.list, final List<Object?> list)
              when list.every((item) => item is String) =>
            list.cast<String>(),
          _ => throw FormatException(
            'Invalid reviewed input "$key" for "$id".',
          ),
        },
    };
  }
}

String _optionSyntax(OfficialInput input) {
  final option = '--${input.name} <${input.valueName ?? input.name}>';
  return input.required ? option : '[$option]';
}

Object _parse(OfficialInput input, List<String> values) {
  final name = input.name;
  if (values.isEmpty ||
      values.length > 32 ||
      values.any(
        (value) => value.trim().isEmpty || utf8.encode(value).length > 256,
      )) {
    throw FormatException('Supply bounded, nonempty values for "$name".');
  }
  if (input.kind == OfficialInputKind.list) {
    return List<String>.unmodifiable(values.toList()..sort());
  }
  if (values.length != 1) {
    throw FormatException('Supply "$name" only once.');
  }
  final value = values.single;
  if (input.kind == OfficialInputKind.flag) {
    if (value != 'true') throw FormatException('Invalid flag "$name".');
    return true;
  }
  if (input.allowed case final allowed? when !allowed.contains(value)) {
    throw FormatException('Use one of ${allowed.join(', ')} for "$name".');
  }
  return value;
}

OfficialInput _option(
  String name,
  String help, {
  String? valueName,
  List<String>? allowed,
  String? defaultValue,
  bool required = false,
}) => (
  name: name,
  help: help,
  kind: OfficialInputKind.text,
  valueName: valueName,
  allowed: allowed,
  defaultValue: defaultValue,
  required: required,
);

const _feature = (
  name: 'feature',
  help: 'Use this feature directory.',
  kind: OfficialInputKind.text,
  valueName: 'name',
  allowed: null,
  defaultValue: null,
  required: false,
);
const _module = (
  name: 'module',
  help: 'Use this managed owner module.',
  kind: OfficialInputKind.text,
  valueName: 'id',
  allowed: null,
  defaultValue: null,
  required: false,
);

OfficialInput _flag(String name, String help) => (
  name: name,
  help: help,
  kind: OfficialInputKind.flag,
  valueName: null,
  allowed: null,
  defaultValue: null,
  required: false,
);

OfficialInput _list(String name, String help, String valueName) => (
  name: name,
  help: help,
  kind: OfficialInputKind.list,
  valueName: valueName,
  allowed: null,
  defaultValue: null,
  required: false,
);

final _routeOptions = [
  _option(
    'path',
    'App route pattern, such as /products/:id.',
    valueName: 'pattern',
  ),
  _list(
    'param',
    'Declare a URL or local argument.',
    'path|query|local:name:Type',
  ),
  _option('result', 'Declare a typed result.', valueName: 'type'),
  _option('parent', 'Existing parent route.', valueName: 'route'),
  _option('guard', 'Use a proved generated guard.', valueName: 'name'),
  _option(
    'transition',
    'Use a compatible route transition.',
    valueName: 'id',
    allowed: const ['platform', 'fade', 'none'],
  ),
];

const _navigation = ['navigation', 'navigation.flutter_mount'];
const _connected = [..._navigation, 'state'];

const _authorNamespace = (
  name: 'namespace',
  help: 'Use this extension author namespace.',
  kind: OfficialInputKind.text,
  valueName: 'id',
  allowed: null,
  defaultValue: null,
  required: false,
);

final _authorTarget = _list('target', 'Declare a supported target.', 'target');

OfficialRecipeDescriptor _pageDescriptor({required int contentVersion}) =>
    OfficialRecipeDescriptor(
      'page',
      'Generate a connected Flutter page, typed route and controller.',
      contentVersion: contentVersion,
      options: [
        _feature,
        _module,
        _option(
          'route-name',
          'Name the registered destination.',
          valueName: 'name',
        ),
        ..._routeOptions,
        _flag('standalone', 'Generate a page and test without a VF router.'),
        if (contentVersion >= 3)
          _option(
            'pattern',
            'Select an opt-in page pattern.',
            allowed: const ['async-list'],
          ),
      ],
      requiredCapabilities: _connected,
    );

/// Published pre-test content identity, accepted only by reviewed v2 replay.
const previousOfficialPageDigest =
    'a90a886415f64e563f3da278cc4504ce8295b65618c88e5417540d8c100a92d3';
final previousOfficialPageRecipe = _pageDescriptor(contentVersion: 1);
final counterOfficialPageRecipe = _pageDescriptor(contentVersion: 2);

/// VF-owned recipes available to the registered generator commands.
final officialRecipeCatalog =
    Map<String, OfficialRecipeDescriptor>.unmodifiable({
      for (final recipe in [
        OfficialRecipeDescriptor(
          'feature',
          'Generate a feature with a connected page and owned controller.',
          options: [
            _option('path', 'App route pattern.', valueName: 'pattern'),
            _option('parent', 'Existing parent module.', valueName: 'module'),
            _option(
              'recipe',
              'Select the connected feature recipe.',
              allowed: const ['connected'],
            ),
          ],
          requiredCapabilities: _connected,
        ),
        _pageDescriptor(contentVersion: 3),
        const OfficialRecipeDescriptor(
          'feedback',
          'Generate an editable utility for scoped messages and dialogs.',
          optionalPositional: true,
        ),
        OfficialRecipeDescriptor(
          'controller',
          'Generate a controller and lifecycle test.',
          options: [
            _feature,
            _module,
            _option(
              'bind',
              'Bind to a proved route or unique route owner.',
              valueName: 'owner',
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'service',
          'Generate a constructor-injected service and test.',
          options: [
            _feature,
            _module,
            _option(
              'provider',
              'Require a selected provider capability.',
              valueName: 'capability',
            ),
            _option(
              'scope',
              'Register the service in the selected scope.',
              allowed: const ['root'],
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'repository',
          'Generate a repository, data source contract and fake test.',
          options: [
            _feature,
            _module,
            _option(
              'source',
              'Require a selected data source capability.',
              valueName: 'capability',
            ),
            _option(
              'scope',
              'Register the repository in the selected scope.',
              allowed: const ['root'],
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'model',
          'Generate an immutable Dart model from a local JSON sample.',
          options: [
            _option(
              'from',
              'Path to a JSON sample inside the project.',
              valueName: 'json-file',
              required: true,
            ),
            _list('type', 'Override an ambiguous field type.', 'field=Type'),
          ],
        ),
        OfficialRecipeDescriptor(
          'module',
          'Generate and register an application module.',
          options: [
            _option('parent', 'Existing parent module.', valueName: 'module'),
            _list(
              'provides',
              'Declare a capability owned by the module.',
              'capability',
            ),
            _list(
              'requires',
              'Require a capability from the project.',
              'capability',
            ),
            _list('depends-on', 'Require a registered module.', 'module'),
          ],
        ),
        OfficialRecipeDescriptor(
          'route',
          'Register a typed route for a proved generated page.',
          options: [
            _option(
              'page',
              'Existing generated page symbol.',
              valueName: 'symbol',
              required: true,
            ),
            _feature,
            _module,
            ..._routeOptions,
          ],
          requiredCapabilities: _navigation,
        ),
        OfficialRecipeDescriptor(
          'guard',
          'Generate a guard and optionally attach it to a route.',
          options: [
            _feature,
            _module,
            _option('attach', 'Attach to a proved route.', valueName: 'route'),
            _flag('async', 'Generate an asynchronous readiness example.'),
          ],
          requiredCapabilities: _navigation,
        ),
        OfficialRecipeDescriptor(
          'localization',
          'Generate translations for a locale and register their namespace.',
          positional: 'locale',
          optionalPositional: true,
          options: [
            _feature,
            _module,
            _option(
              'from',
              'Path to a JSON resource inside the project.',
              valueName: 'json-file',
            ),
            _flag('typed', 'Generate typed translation keys.'),
          ],
          requiredCapabilities: const ['localization'],
        ),
        OfficialRecipeDescriptor(
          'test',
          'Generate a unit, widget or integration test.',
          options: [
            _feature,
            _module,
            _option(
              'kind',
              'Test harness.',
              allowed: const ['unit', 'widget', 'integration'],
              defaultValue: 'unit',
            ),
            _option(
              'for',
              'Public generated symbol exercised by the test.',
              valueName: 'symbol',
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'adapter',
          'Generate an independent runtime adapter kit.',
          options: [
            _authorNamespace,
            _option(
              'for',
              'Select the public port implemented by the adapter.',
              valueName: 'capability',
              allowed: const ['cache', 'http'],
              required: true,
            ),
            _authorTarget,
            _option(
              'engine',
              'Use memory for cache or http for HTTP. Defaults to the selected capability’s engine.',
              valueName: 'id',
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'generator',
          'Generate a standalone declarative generator kit.',
          options: [
            _authorNamespace,
            _list('input', 'Declare a typed recipe input.', 'name=kind'),
          ],
        ),
        OfficialRecipeDescriptor(
          'template',
          'Generate a standalone application template kit.',
          options: [
            _authorNamespace,
            _option(
              'architecture',
              'Select a supported layout architecture.',
              valueName: 'id',
            ),
            _option(
              'feature-root',
              'Set the path mirrored under lib and test.',
              valueName: 'path',
            ),
            _list('requires', 'Declare a required capability.', 'id'),
            _authorTarget,
          ],
        ),
        OfficialRecipeDescriptor(
          'recipe',
          'Generate a standalone integration recipe kit.',
          options: [
            _authorNamespace,
            _option(
              'generator',
              'Identify a related generator.',
              valueName: 'id',
            ),
            _list(
              'depends-on',
              'Declare a hosted dependency proposal.',
              'package=constraint',
            ),
          ],
        ),
        OfficialRecipeDescriptor(
          'inspector',
          'Generate an owned diagnostic inspector kit.',
          options: [
            _authorNamespace,
            _option('owner', 'Select the ownership scope.', valueName: 'id'),
            _option(
              'capability',
              'Declare the diagnostic capability.',
              valueName: 'id',
            ),
            _authorTarget,
          ],
        ),
      ])
        recipe.id: recipe,
    });
