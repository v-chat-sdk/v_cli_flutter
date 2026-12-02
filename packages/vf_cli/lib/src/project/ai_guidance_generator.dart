import 'app_media_guidance.dart';
import 'module_selection.dart';
import 'template_layout.dart';

/// Default and initial supported AI guidance profile identifier.
const String defaultAiGuidanceProfile = 'default';

/// Fixed relative output paths produced by [renderAiGuidance].
const List<String> aiGuidanceCorePaths = <String>[
  'AGENTS.md',
  'docs/vf/usage.md',
  'docs/vf/architecture.md',
  '.agents/skills/vf-project/SKILL.md',
];

/// Optional index file emitted when `llms` is enabled.
const String aiGuidanceLlmsPath = 'llms.txt';

/// Validated, value-safe project facts consumed by [renderAiGuidance].
typedef AiGuidanceInputs = ({
  String projectName,
  String composition,
  String template,
  String profile,
  String featureRoot,
  String defaultEnvironment,
  List<String> targets,
  Map<String, String> environmentRoles,
  Map<String, List<String>> capabilityTargets,
  List<Map<String, Object?>> commandSchema,
  bool llms,
});

typedef _CommandSpec = ({
  List<String> path,
  String access,
  Set<String> machineFormats,
  Set<String> requiredCapabilities,
  Set<String> options,
});

typedef _CapabilityView = ({
  String id,
  bool declared,
  List<String> supportedTargets,
  List<String> unsupportedTargets,
});

typedef _ValidatedInputs = ({
  String projectName,
  String composition,
  String template,
  String profile,
  TemplateLayout layout,
  String defaultEnvironment,
  List<String> targets,
  Map<String, String> environmentRoles,
  Map<String, _CapabilityView> capabilities,
  Map<String, _CommandSpec> commands,
  bool llms,
});

const _canonicalTargets = <String>[
  'android',
  'ios',
  'web',
  'macos',
  'windows',
  'linux',
];
const _validCompositions = <String>{'full', 'minimal', 'custom'};
const _validRoles = <String>{'development', 'staging', 'production'};
const _validAccess = <String>{
  'read_only',
  'project_write',
  'tool_execution',
  'protocol',
};
const _validMachineFormats = <String>{'json', 'jsonl'};

final _projectNamePattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
final _templatePattern = RegExp(
  r'^[a-z][a-z0-9]*(?:[-_][a-z0-9]+)*(?:\.[a-z][a-z0-9]*(?:[-_][a-z0-9]+)*)*$',
);
final _environmentPattern = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,62}$');
final _capabilityPattern = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*$');
final _cliTokenPattern = RegExp(r'^[a-z][a-z0-9_-]{0,40}$');
const _maxSchemaDepth = 2;
const _maxSchemaEntries = 256;

const _allowedCommandOptions = <String, Set<String>>{
  'ai check': {'json'},
  'ai init': {'dry-run', 'json', 'llms', 'profile'},
  'capability disable': {'dry-run', 'exclude', 'json'},
  'capability enable': {'dry-run', 'json', 'provider'},
  'capability list': {'json', 'target'},
  'commands': {'json', 'project'},
  'config show': {'json'},
  'config validate': {'env', 'json', 'target'},
  'devtools': {'json', 'open', 'session'},
  'diagnose': {'json', 'section', 'session'},
  'doctor': {'json', 'target'},
  'env list': {'json'},
  'generate controller': {'bind', 'dry-run', 'feature', 'json'},
  'generate feature': {'dry-run', 'json', 'path'},
  'generate feedback': {'dry-run', 'json'},
  'generate guard': {'attach', 'dry-run', 'json'},
  'generate localization': {'dry-run', 'json', 'typed'},
  'generate model': {'dry-run', 'from', 'json', 'type'},
  'generate module': {'dry-run', 'json'},
  'generate page': {
    'dry-run',
    'feature',
    'json',
    'param',
    'pattern',
    'path',
    'result',
    'standalone',
  },
  'generate repository': {'dry-run', 'feature', 'json', 'source'},
  'generate route': {'dry-run', 'json', 'page', 'param', 'path', 'result'},
  'generate service': {'dry-run', 'feature', 'json', 'provider'},
  'generate test': {'dry-run', 'feature', 'for', 'json', 'kind'},
  'inspect': {
    'after',
    'cursor',
    'events',
    'json',
    'limit',
    'list',
    'overview',
    'scope',
    'session',
  },
  'logs': {'after', 'follow', 'json', 'jsonl', 'limit', 'session'},
  'mcp serve': {'discover', 'env', 'instance', 'project', 'session'},
  'plan apply': {'approve', 'json', 'offline', 'resolve-dependencies'},
  'project impact': {'json', 'new-name'},
  'project recover': {'json', 'resume', 'transaction'},
  'project rename': {'dry-run', 'json'},
  'report': {'json', 'section', 'session'},
  'run': {'debug', 'device', 'jsonl', 'web-port'},
  'test': {'device', 'env', 'integration', 'name', 'tags'},
  'trace': {'after', 'json', 'limit', 'session'},
};

/// Projects live or persisted command schema into a bounded, idempotent shape
/// containing only the finite commands and options consumed by [renderAiGuidance].
List<Map<String, Object?>> projectAiGuidanceCommandSchema(
  List<Map<String, Object?>> commandSchema,
) {
  final specs = _collectCommandSpecs(commandSchema);
  final keys = specs.keys.toList()..sort();
  return List<Map<String, Object?>>.unmodifiable([
    for (final key in keys) _serializeCommandSpec(specs[key]!),
  ]);
}

/// Renders deterministic, composition-aware AI guidance files from validated
/// project facts without accessing the filesystem, environment, or processes.
Map<String, String> renderAiGuidance(
  AiGuidanceInputs inputs, {
  bool includeAppMedia = true,
}) {
  final state = _validateInputs(inputs);
  return Map<String, String>.unmodifiable({
    'AGENTS.md': _renderAgentsMd(state, includeAppMedia: includeAppMedia),
    'docs/vf/usage.md': _renderUsageMd(state, includeAppMedia: includeAppMedia),
    'docs/vf/architecture.md': _renderArchitectureMd(state),
    '.agents/skills/vf-project/SKILL.md': _renderSkillMd(
      state,
      includeAppMedia: includeAppMedia,
    ),
    if (state.llms) aiGuidanceLlmsPath: _renderLlmsTxt(state),
  });
}

Map<String, Object?> _serializeCommandSpec(_CommandSpec spec) {
  final formats = spec.machineFormats.toList()..sort();
  final capabilities = spec.requiredCapabilities.toList()..sort();
  final options = spec.options.toList()..sort();
  return Map<String, Object?>.unmodifiable({
    'path': List<String>.unmodifiable(spec.path),
    'access': spec.access,
    'machineFormats': List<String>.unmodifiable(formats),
    'requiredCapabilities': List<String>.unmodifiable(capabilities),
    'options': List<Map<String, Object?>>.unmodifiable([
      for (final name in options)
        Map<String, Object?>.unmodifiable({'name': name}),
    ]),
  });
}

Map<String, _CommandSpec> _collectCommandSpecs(
  List<Map<String, Object?>> schema,
) {
  final result = <String, _CommandSpec>{};
  var visited = 0;
  void visit(List<Object?> entries, int depth) {
    if (depth > _maxSchemaDepth) {
      throw const FormatException(
        'Command schema nesting exceeds maximum depth.',
      );
    }
    for (final entry in entries) {
      if (++visited > _maxSchemaEntries) {
        throw const FormatException(
          'Command schema exceeds maximum entry count.',
        );
      }
      if (entry is! Map<Object?, Object?>) {
        throw const FormatException('Each command schema entry must be a map.');
      }
      final path = _parseCommandPath(entry['path']);
      final key = path.join(' ');
      final allowedOptions = _allowedCommandOptions[key];
      final options = _parseCommandOptions(entry['options']);
      if (allowedOptions != null) {
        if (result.containsKey(key)) {
          throw FormatException('Duplicate command schema entry "$key".');
        }
        result[key] = (
          path: path,
          access: _parseAccess(entry['access']),
          machineFormats: _parseMachineFormats(entry['machineFormats']),
          requiredCapabilities: _parseRequiredCapabilities(
            entry['requiredCapabilities'],
          ),
          options: options.intersection(allowedOptions),
        );
      }
      final subcommands = entry['subcommands'];
      if (subcommands != null) {
        if (subcommands is! List<Object?>) {
          throw FormatException('Invalid subcommands list for "$key".');
        }
        visit(subcommands, depth + 1);
      }
    }
  }

  visit(schema, 0);
  return result;
}

List<String> _parseCommandPath(Object? raw) {
  if (raw is! List<Object?> || raw.isEmpty || raw.length > 4) {
    throw const FormatException(
      'Each command schema entry requires a bounded path.',
    );
  }
  final segments = <String>[];
  for (final item in raw) {
    if (item is! String || !_cliTokenPattern.hasMatch(item)) {
      throw const FormatException(
        'Command schema contains an unsafe path segment.',
      );
    }
    segments.add(item);
  }
  return segments;
}

String _parseAccess(Object? raw) {
  if (raw == null) return 'read_only';
  if (raw is! String || !_validAccess.contains(raw)) {
    throw const FormatException(
      'Command schema contains an invalid access value.',
    );
  }
  return raw;
}

Set<String> _parseMachineFormats(Object? raw) {
  if (raw == null) return <String>{};
  if (raw is! List<Object?>) {
    throw const FormatException(
      'Command schema machineFormats must be a list.',
    );
  }
  final formats = <String>{};
  for (final item in raw) {
    if (item is! String || !_validMachineFormats.contains(item)) {
      throw const FormatException(
        'Command schema contains an unsupported machine format.',
      );
    }
    formats.add(item);
  }
  return formats;
}

Set<String> _parseRequiredCapabilities(Object? raw) {
  if (raw == null) return <String>{};
  if (raw is! List<Object?>) {
    throw const FormatException(
      'Command schema requiredCapabilities must be a list.',
    );
  }
  final capabilities = <String>{};
  for (final item in raw) {
    if (item is! String ||
        item.length > 128 ||
        !_capabilityPattern.hasMatch(item)) {
      throw const FormatException(
        'Command schema contains an invalid capability ID.',
      );
    }
    capabilities.add(item);
  }
  return capabilities;
}

Set<String> _parseCommandOptions(Object? raw) {
  if (raw == null) return <String>{};
  if (raw is! List<Object?>) {
    throw const FormatException('Command schema options must be a list.');
  }
  final names = <String>{};
  for (final item in raw) {
    if (item is! Map<Object?, Object?>) {
      throw const FormatException('Each command schema option must be a map.');
    }
    final name = item['name'];
    if (name is! String || !_cliTokenPattern.hasMatch(name)) {
      throw const FormatException(
        'Command schema contains an unsafe option name.',
      );
    }
    names.add(name);
  }
  return names;
}

_ValidatedInputs _validateInputs(AiGuidanceInputs inputs) {
  if (inputs.profile != defaultAiGuidanceProfile) {
    throw FormatException(
      'Unsupported AI guidance profile "${inputs.profile}". Supported profiles: $defaultAiGuidanceProfile.',
    );
  }
  if (!_projectNamePattern.hasMatch(inputs.projectName)) {
    throw const FormatException(
      'Use a valid Dart package name for projectName.',
    );
  }
  if (!_validCompositions.contains(inputs.composition)) {
    throw FormatException(
      'Unsupported composition "${inputs.composition}". Choose full, minimal, or custom.',
    );
  }
  if (inputs.template.isEmpty ||
      inputs.template.length > 100 ||
      !_templatePattern.hasMatch(inputs.template)) {
    throw const FormatException('Use a valid template identifier.');
  }
  final layout = TemplateLayout(featureRoot: inputs.featureRoot);
  final targets = _validateTargets(inputs.targets);
  final environmentRoles = _validateEnvironments(
    inputs.environmentRoles,
    inputs.defaultEnvironment,
  );
  final capabilities = _buildCapabilities(inputs.capabilityTargets, targets);
  final projected = projectAiGuidanceCommandSchema(inputs.commandSchema);
  final commands = _collectCommandSpecs(projected);
  return (
    projectName: inputs.projectName,
    composition: inputs.composition,
    template: inputs.template,
    profile: inputs.profile,
    layout: layout,
    defaultEnvironment: inputs.defaultEnvironment,
    targets: targets,
    environmentRoles: environmentRoles,
    capabilities: capabilities,
    commands: commands,
    llms: inputs.llms,
  );
}

List<String> _validateTargets(List<String> rawTargets) {
  if (rawTargets.isEmpty) {
    throw const FormatException('Declare at least one Flutter target.');
  }
  final seen = <String>{};
  for (final target in rawTargets) {
    if (!_canonicalTargets.contains(target)) {
      throw FormatException(
        'Unknown Flutter target "$target". Choose from: ${_canonicalTargets.join(', ')}.',
      );
    }
    seen.add(target);
  }
  return List<String>.unmodifiable(_canonicalTargets.where(seen.contains));
}

Map<String, String> _validateEnvironments(
  Map<String, String> rawRoles,
  String defaultEnvironment,
) {
  if (rawRoles.isEmpty) {
    throw const FormatException('Declare at least one environment role.');
  }
  if (!_environmentPattern.hasMatch(defaultEnvironment) ||
      !rawRoles.containsKey(defaultEnvironment)) {
    throw FormatException(
      'Default environment "$defaultEnvironment" must be declared in environmentRoles.',
    );
  }
  final sortedKeys = rawRoles.keys.toList()..sort();
  final normalized = <String, String>{};
  for (final env in sortedKeys) {
    final role = rawRoles[env]!;
    if (!_environmentPattern.hasMatch(env)) {
      throw FormatException('Invalid environment identifier "$env".');
    }
    if (!_validRoles.contains(role)) {
      throw FormatException(
        'Unsupported role "$role" for environment "$env". Choose development, staging, or production.',
      );
    }
    normalized[env] = role;
  }
  return Map<String, String>.unmodifiable(normalized);
}

Map<String, _CapabilityView> _buildCapabilities(
  Map<String, List<String>> rawCapabilities,
  List<String> declaredTargets,
) {
  final targetSet = declaredTargets.toSet();
  final validated = <String, Set<String>>{};
  for (final MapEntry(:key, :value) in rawCapabilities.entries) {
    if (key.length > 128 || !_capabilityPattern.hasMatch(key)) {
      throw FormatException('Invalid capability identifier "$key".');
    }
    final supported = <String>{};
    for (final target in value) {
      if (!_canonicalTargets.contains(target)) {
        throw FormatException(
          'Unknown target "$target" for capability "$key".',
        );
      }
      if (targetSet.contains(target)) supported.add(target);
    }
    validated[key] = supported;
  }
  final extraKeys =
      validated.keys
          .where((id) => !ModuleSelection.officialCapabilities.contains(id))
          .toList()
        ..sort();
  final orderedKeys = [...ModuleSelection.officialCapabilities, ...extraKeys];
  return Map<String, _CapabilityView>.unmodifiable({
    for (final id in orderedKeys)
      id: (
        id: id,
        declared: validated.containsKey(id),
        supportedTargets: List<String>.unmodifiable(
          declaredTargets.where((t) => validated[id]?.contains(t) ?? false),
        ),
        unsupportedTargets: List<String>.unmodifiable(
          declaredTargets.where((t) => !(validated[id]?.contains(t) ?? false)),
        ),
      ),
  });
}

bool _hasCommand(_ValidatedInputs state, String path) =>
    state.commands.containsKey(path);

bool _hasOption(_ValidatedInputs state, String path, String option) {
  final spec = state.commands[path];
  if (spec == null) return false;
  if (spec.options.contains(option)) return true;
  if (option == 'json' || option == 'jsonl') {
    return spec.machineFormats.contains(option);
  }
  return false;
}

bool _isCapabilityAvailable(_ValidatedInputs state, String id) =>
    state.capabilities[id]?.supportedTargets.isNotEmpty ?? false;

bool _supportsConnectedFeature(_ValidatedInputs state) =>
    _isCapabilityAvailable(state, 'navigation') &&
    _isCapabilityAvailable(state, 'navigation.flutter_mount') &&
    _isCapabilityAvailable(state, 'state');

bool _supportsNavigation(_ValidatedInputs state) =>
    _isCapabilityAvailable(state, 'navigation') &&
    _isCapabilityAvailable(state, 'navigation.flutter_mount');

bool _hasWebTarget(_ValidatedInputs state) => state.targets.contains('web');

List<String> _nativeTargets(_ValidatedInputs state) =>
    state.targets.where((target) => target != 'web').toList(growable: false);

String _sampleFeature(_ValidatedInputs state) =>
    _supportsConnectedFeature(state) ? 'orders' : 'order_detail';

String _sampleTestPath(_ValidatedInputs state) =>
    _supportsConnectedFeature(state)
    ? '${state.layout.testRoot}/orders/order_counter_controller_test.dart'
    : '${state.layout.testRoot}/order_detail/order_detail_page_test.dart';

String _preferredDebugEnv(_ValidatedInputs state) {
  if (state.environmentRoles[state.defaultEnvironment] != 'production') {
    return state.defaultEnvironment;
  }
  for (final entry in state.environmentRoles.entries) {
    if (entry.value == 'development') return entry.key;
  }
  for (final entry in state.environmentRoles.entries) {
    if (entry.value == 'staging') return entry.key;
  }
  return state.defaultEnvironment;
}

String _capabilityStatusLabel(_CapabilityView view) {
  if (!view.declared) return 'absent';
  if (view.supportedTargets.isEmpty) return 'unsupported';
  if (view.unsupportedTargets.isNotEmpty) return 'partial';
  return 'available';
}

String _capabilityRemedy(_ValidatedInputs state, _CapabilityView view) {
  final enableCmd = _hasCommand(state, 'capability enable')
      ? _formatEnableCapability(state, view.id)
      : 'enable capability `${view.id}` via the VF CLI';
  if (!view.declared) {
    return 'Not declared in `${state.composition}`; use foundation/Flutter primitives or preview `$enableCmd`.';
  }
  if (view.supportedTargets.isEmpty) {
    return 'Declared but unsupported on ${view.unsupportedTargets.join(', ')}; use a target-supported fallback or check declared providers.';
  }
  if (view.unsupportedTargets.isNotEmpty) {
    return 'Unsupported on ${view.unsupportedTargets.join(', ')}; guard target usage and verify provider readiness.';
  }
  return 'Verify local Pub resolution before assuming runtime readiness.';
}

String _formatEnableCapability(_ValidatedInputs state, String capabilityId) {
  final parts = <String>['vf capability enable', capabilityId];
  if (_hasOption(state, 'capability enable', 'dry-run')) parts.add('--dry-run');
  if (_hasOption(state, 'capability enable', 'json')) parts.add('--json');
  return parts.join(' ');
}

String _formatPlanApply(_ValidatedInputs state, {bool resolve = false}) {
  final parts = <String>['vf plan apply <plan.json>'];
  if (_hasOption(state, 'plan apply', 'approve')) {
    parts.add('--approve <plan-id>');
  }
  if (resolve && _hasOption(state, 'plan apply', 'resolve-dependencies')) {
    parts.add('--resolve-dependencies');
  }
  if (resolve && _hasOption(state, 'plan apply', 'offline')) {
    parts.add('--offline');
  }
  if (_hasOption(state, 'plan apply', 'json')) parts.add('--json');
  return parts.join(' ');
}

String _formatFlaggedCommand(
  _ValidatedInputs state,
  String commandPath,
  List<String> baseArgs,
  List<String> optionalFlags,
) {
  final parts = <String>['vf', commandPath, ...baseArgs];
  for (final flag in optionalFlags) {
    final name = flag.split(' ').first.replaceFirst('--', '');
    if (_hasOption(state, commandPath, name)) parts.add(flag);
  }
  return parts.join(' ');
}

String _renderAgentsMd(
  _ValidatedInputs state, {
  required bool includeAppMedia,
}) {
  final envSummary = [
    for (final entry in state.environmentRoles.entries)
      entry.key == state.defaultEnvironment
          ? '`${entry.key}` (${entry.value}, default)'
          : '`${entry.key}` (${entry.value})',
  ].join(', ');
  final lines = <String>[
    '# ${state.projectName} — VF Agent Guide',
    '',
    'Generated for profile `${state.profile}` from validated project facts and public CLI grammar.',
    '',
    '## Project facts',
    '',
    '- Project: `${state.projectName}`',
    '- Composition: `${state.composition}`',
    '- Template: `${state.template}`',
    '- Feature root: `${state.layout.sourceRoot}` (tests: `${state.layout.testRoot}`)',
    '- Declared targets: ${state.targets.map((t) => '`$t`').join(', ')}',
    '- Environments: $envSummary',
    '',
    '## Core rules',
    '',
    '- Bootstrap and import VF through `lib/framework/vf.dart` (`startVf`) and `lib/main.dart`; never import another package `lib/src/` internal.',
    '- Bind controllers, subscriptions, timers, and requests to an explicit VF scope owner; clean up user-scoped owners on sign-out or account reset.',
    '- Prefer constructor injection and scoped lookup; do not rely on hidden global mutable state.',
    '- Never infer Pub resolution or runtime target readiness from declarations alone; verify with CLI readiness checks.',
    '- Preview project writes before applying reviewed plans, and preserve hand-edited files.',
    '- Pass an explicit `--device` when running the app, keep runtime MCP read-only, and never emit dotenv values, secrets, credentials, or raw debugger endpoints.',
    if (includeAppMedia) appMediaRule,
    '',
    '## Capability summary',
    '',
    '| Capability | Status | Supported targets | Reason / Remedy |',
    '| --- | --- | --- | --- |',
    for (final view in state.capabilities.values)
      '| `${view.id}` | ${_capabilityStatusLabel(view)} | ${view.supportedTargets.isEmpty ? 'none' : view.supportedTargets.join(', ')} | ${_capabilityRemedy(state, view)} |',
    '',
    '## Quick workflow',
    '',
    ..._quickWorkflowBullets(state),
    '',
    '## Local documentation',
    '',
    '- [docs/vf/usage.md](docs/vf/usage.md): Discovered CLI workflows, testing, inspection, and outcome remedies.',
    '- [docs/vf/architecture.md](docs/vf/architecture.md): Composition layout, ownership boundaries, and capability/target matrix.',
    '- [.agents/skills/vf-project/SKILL.md](.agents/skills/vf-project/SKILL.md): Concise operational skill for agents.',
    if (state.llms)
      '- [llms.txt](llms.txt): Deterministic local documentation index.',
  ];
  return '${lines.join('\n')}\n';
}

List<String> _quickWorkflowBullets(_ValidatedInputs state) {
  final bullets = <String>[];
  final discover = <String>[
    if (_hasCommand(state, 'commands'))
      _formatFlaggedCommand(state, 'commands', const [], const ['--json']),
    if (_hasCommand(state, 'capability list'))
      _formatFlaggedCommand(state, 'capability list', const [], const [
        '--json',
      ]),
    if (_hasCommand(state, 'config validate'))
      _formatFlaggedCommand(state, 'config validate', const [], const [
        '--json',
      ]),
  ];
  if (discover.isNotEmpty) {
    bullets.add(
      '- Discover & verify: ${discover.map((c) => '`$c`').join(', ')}.',
    );
  }
  if (_supportsConnectedFeature(state) && _hasCommand(state, 'generate page')) {
    final cmd = _formatFlaggedCommand(
      state,
      'generate page',
      const ['order_detail'],
      const [
        '--feature orders',
        '--path /orders/:id',
        '--param path:id:int',
        '--dry-run',
        '--json',
      ],
    );
    bullets.add('- Connected page preview: `$cmd`.');
  } else if (_hasCommand(state, 'generate page') &&
      _hasOption(state, 'generate page', 'standalone')) {
    final cmd = _formatFlaggedCommand(
      state,
      'generate page',
      const ['order_detail'],
      const ['--standalone', '--dry-run', '--json'],
    );
    bullets.add(
      '- Standalone page preview (connected routing/state absent): `$cmd`.',
    );
  }
  if (_hasCommand(state, 'plan apply')) {
    bullets.add('- Reviewed apply: `${_formatPlanApply(state)}`.');
  }
  if (_hasCommand(state, 'run')) {
    final debugEnv = _preferredDebugEnv(state);
    final runExample = _hasWebTarget(state)
        ? _formatFlaggedCommand(
            state,
            'run',
            [debugEnv],
            const ['--device web-server', '--jsonl'],
          )
        : _formatFlaggedCommand(
            state,
            'run',
            [debugEnv],
            const ['--device <exact-device-id>', '--debug'],
          );
    bullets.add('- Explicit device run: `$runExample`.');
  }
  if (_hasCommand(state, 'test')) {
    final testNote = _supportsConnectedFeature(state)
        ? 'no device; tests the controller added by the reviewed change'
        : 'no device; tests the generated standalone page';
    bullets.add(
      '- Host tests ($testNote): `${_formatFlaggedCommand(state, 'test', [_sampleTestPath(state)], const ['--json'])}`.',
    );
  }
  if (_hasCommand(state, 'inspect')) {
    bullets.add(
      '- Role-aware inspection: `${_formatFlaggedCommand(state, 'inspect', const [], const ['--list', '--json'])}`.',
    );
  }
  if (_hasCommand(state, 'mcp serve')) {
    final mcpModes = <String>[
      if (_hasOption(state, 'mcp serve', 'session'))
        '`vf mcp serve --session <id>`',
      if (_hasOption(state, 'mcp serve', 'discover'))
        '`vf mcp serve --discover`',
    ];
    final mcpText = mcpModes.isEmpty ? '`vf mcp serve`' : mcpModes.join(' or ');
    bullets.add(
      '- Read-only VF MCP (STDIO, alongside official Dart/Flutter MCP): $mcpText.',
    );
  }
  if (_hasCommand(state, 'ai check')) {
    bullets.add(
      '- Guidance drift check: `${_formatFlaggedCommand(state, 'ai check', const [], const ['--json'])}`.',
    );
  }
  if (bullets.isEmpty) {
    bullets.add(
      '- No matching CLI commands were provided in the discovered schema; inspect the installed `vf` binary directly.',
    );
  }
  return bullets;
}

String _renderUsageMd(_ValidatedInputs state, {required bool includeAppMedia}) {
  final lines = <String>[
    '# ${state.projectName} — VF CLI Usage',
    '',
    'All command examples below are conditioned on the discovered public CLI schema, declared targets, and active capabilities.',
    '',
    '## 1. Discover grammar and verify readiness',
    '',
    'Declarations in `vf.yaml` do not establish resolved Pub packages or runnable target toolchains. Verify readiness before generating or running:',
    '',
    ..._renderDiscoverBlock(state),
    '',
    '## 2. Preview, review, and apply generation',
    '',
    'Write commands preview a deterministic plan first. Review paths, preimages, and dependency effects before applying with the exact `planId`. When a plan changes packages, opt into `--resolve-dependencies` (with optional `--offline` for cached packages) on the initial approved apply; guidance generation itself installs no dependencies. Generated features live under `${state.layout.sourceRoot}` and `${state.layout.testRoot}`.',
    '',
    ..._renderGenerationSection(state),
    '',
    '## 3. Run and test with explicit targets',
    '',
    ..._renderRunAndTestSection(state),
    '',
    '## 4. Role-aware inspection, logs, and read-only MCP',
    '',
    ..._renderInspectionSection(state),
    '',
    '## 5. Failure outcomes and remedies',
    '',
    '| Outcome | Meaning | Remedy |',
    '| --- | --- | --- |',
    '| `pending_dependency_resolution` | Reviewed files committed, Pub resolution still pending | Do not replay the committed stale plan. Run the locally supported separate Flutter dependency resolution step (for example `flutter pub get` or `flutter pub get --offline` for cached packages), then verify provider readiness. Select `--resolve-dependencies` only on the initial approved `vf plan apply` for package-changing plans (guidance generation installs no dependencies). |',
    '| Edited or conflicting file | Existing path bytes do not match managed provenance | Inspect the reported path; preserve hand edits or create a fresh reviewed preview. |',
    '| `recovery_pending` | Previous reviewed write transaction was interrupted | Inspect and settle recovery explicitly before starting new mutations. |',
    '| Absent capability or unsupported target | Recipe requires a capability not active on declared targets | Use standalone/foundation primitives or preview enabling the capability. |',
    '| Ambiguous session | Multiple local debug sessions matched | List sessions and pass the exact `--session <id>`. |',
    '| Stale cursor or retention gap | Snapshot/event cursor or retained segment window advanced | Restart paging from the reported sequence or narrow `--scope` / `--limit`. |',
    '| `inspector_timeout` | A diagnostic provider timed out within its budget | Narrow the section/scope query and retry inspection. |',
    '| `auth_revalidation_required` | Runtime session requires fresh authentication | Revalidate authentication and retry the operation. |',
    '| Production or non-debug denied | Production roles deny MCP and default inspection; profile/release omit endpoints | Run an authorized debug development or staging environment. |',
    '| DevTools launcher unavailable | No private host launcher is configured | Open Flutter DevTools from the local IDE using its authorized session connection. |',
    if (includeAppMedia) ...[
      '',
      '## 6. Files and images',
      '',
      'New starters declare `$appMediaPackage: $appMediaConstraint` directly in `pubspec.yaml`. Add that dependency to older apps that use files or images.',
      '',
      appMediaRule,
      '- For a browser-picked file, wrap its bytes with `VPlatformFile.fromBytes(name: name, bytes: bytes)`. For an available native path, use `VPlatformFile.fromPath(fileLocalPath: path)`. Use `VPlatformFile.fromAssets(assetsPath: path)` for bundled assets and `VPlatformFile.fromUrl(networkUrl: url)` for remote media. Resolve relative media URLs against the app’s configured base before creating the file.',
      '- Use `VPlatformAvatarImage` for profile images and `VPlatformFilePreview` for attachment previews. For `DecorationImage` or another API that requires an `ImageProvider`, use `VPlatformImageProviderResolver`.',
      '- Set a semantic label on meaningful images and supply loading and error UI as appropriate. Mark private URLs with `isProtected: true` or use `protectedResolver` to obtain fresh access. Keep persistent caching disabled for protected images by default.',
    ],
  ];
  return '${lines.join('\n')}\n';
}

List<String> _renderDiscoverBlock(_ValidatedInputs state) {
  final cmds = <String>[
    if (_hasCommand(state, 'commands'))
      _formatFlaggedCommand(state, 'commands', const [], const ['--json']),
    if (_hasCommand(state, 'config show'))
      _formatFlaggedCommand(state, 'config show', const [], const ['--json']),
    if (_hasCommand(state, 'config validate'))
      _formatFlaggedCommand(state, 'config validate', const [], [
        '--env ${state.defaultEnvironment}',
        '--target ${state.targets.first}',
        '--json',
      ]),
    if (_hasCommand(state, 'capability list'))
      _formatFlaggedCommand(state, 'capability list', const [], const [
        '--json',
      ]),
    if (_hasCommand(state, 'env list'))
      _formatFlaggedCommand(state, 'env list', const [], const ['--json']),
    if (_hasCommand(state, 'doctor'))
      _formatFlaggedCommand(state, 'doctor', const [], [
        '--target ${state.targets.first}',
        '--json',
      ]),
  ];
  if (cmds.isEmpty) {
    return const [
      'No discovery commands were present in the supplied command schema.',
    ];
  }
  return ['```sh', ...cmds, '```'];
}

List<String> _renderGenerationSection(_ValidatedInputs state) {
  final lines = <String>[];
  final cmds = <String>[];
  final feature = _sampleFeature(state);
  if (_supportsConnectedFeature(state)) {
    if (_hasCommand(state, 'generate page')) {
      cmds.add(
        _formatFlaggedCommand(
          state,
          'generate page',
          const ['order_detail'],
          const [
            '--feature orders',
            '--path /orders/:id',
            '--param path:id:int',
            "--param 'query:tab:String?'",
            '--dry-run',
            '--json',
          ],
        ),
      );
    }
    if (_hasCommand(state, 'generate feature')) {
      cmds.add(
        _formatFlaggedCommand(
          state,
          'generate feature',
          const ['catalog'],
          const ['--path /catalog', '--dry-run', '--json'],
        ),
      );
    }
  } else {
    lines.add(
      'Connected feature and typed page routing require `navigation`, `navigation.flutter_mount`, and `state`. Because at least one is absent on declared targets, use standalone pages (without connected route options) and foundation components:',
    );
    lines.add('');
    if (_hasCommand(state, 'generate page') &&
        _hasOption(state, 'generate page', 'standalone')) {
      cmds.add(
        _formatFlaggedCommand(
          state,
          'generate page',
          const ['order_detail'],
          const ['--standalone', '--dry-run', '--json'],
        ),
      );
    }
  }
  if (_hasCommand(state, 'generate controller')) {
    cmds.add(
      _formatFlaggedCommand(
        state,
        'generate controller',
        const ['order_counter'],
        ['--feature $feature', '--dry-run', '--json'],
      ),
    );
  }
  if (_hasCommand(state, 'generate service')) {
    final serviceFlags = <String>[
      '--feature $feature',
      if (_isCapabilityAvailable(state, 'http')) '--provider http',
      '--dry-run',
      '--json',
    ];
    cmds.add(
      _formatFlaggedCommand(state, 'generate service', [feature], serviceFlags),
    );
  }
  if (_hasCommand(state, 'generate repository')) {
    final repoFlags = <String>[
      '--feature $feature',
      if (_isCapabilityAvailable(state, 'http')) '--source http',
      '--dry-run',
      '--json',
    ];
    cmds.add(
      _formatFlaggedCommand(state, 'generate repository', [feature], repoFlags),
    );
  }
  if (_isCapabilityAvailable(state, 'localization') &&
      _hasCommand(state, 'generate localization')) {
    cmds.add(
      _formatFlaggedCommand(
        state,
        'generate localization',
        const ['en'],
        const ['--typed', '--dry-run', '--json'],
      ),
    );
  }
  if (_hasCommand(state, 'generate test')) {
    cmds.add(
      _formatFlaggedCommand(
        state,
        'generate test',
        [feature],
        ['--feature $feature', '--kind unit', '--dry-run', '--json'],
      ),
    );
  }
  if (_hasCommand(state, 'plan apply')) {
    cmds.add(_formatPlanApply(state));
  }
  if (cmds.isNotEmpty) {
    lines.addAll(['```sh', ...cmds, '```']);
  } else {
    lines.add(
      'No generation commands were present in the supplied command schema.',
    );
  }
  if (_supportsNavigation(state) &&
      (_hasCommand(state, 'generate route') ||
          _hasCommand(state, 'generate guard'))) {
    final navRecipes = <String>[
      if (_hasCommand(state, 'generate route')) '`vf generate route`',
      if (_hasCommand(state, 'generate guard')) '`vf generate guard`',
    ].join(' and ');
    lines.addAll([
      '',
      'After applying a proved page, $navRecipes can register an additional distinct route (with its own route name, path, and typed `--param`) or attach a guard to an existing proved route.',
    ]);
  }
  if (_hasCommand(state, 'plan apply') &&
      _hasOption(state, 'plan apply', 'resolve-dependencies')) {
    lines.addAll([
      '',
      'For package-changing plans only, pass `${_formatPlanApply(state, resolve: true)}` on the initial approved apply; never replay a committed stale plan.',
    ]);
  }
  final showConnectedMaintenance =
      _supportsConnectedFeature(state) &&
      (_hasCommand(state, 'project impact') ||
          _hasCommand(state, 'project rename'));
  final maintenance = <String>[
    if (_supportsConnectedFeature(state) &&
        _hasCommand(state, 'project impact'))
      _formatFlaggedCommand(
        state,
        'project impact',
        const ['page', 'order_detail'],
        const ['--new-name checkout_detail', '--json'],
      ),
    if (_supportsConnectedFeature(state) &&
        _hasCommand(state, 'project rename'))
      _formatFlaggedCommand(
        state,
        'project rename',
        const ['page', 'order_detail', 'checkout_detail'],
        const ['--dry-run', '--json'],
      ),
    if (_hasCommand(state, 'project recover'))
      _formatFlaggedCommand(state, 'project recover', const [], const [
        '--json',
      ]),
    if (_hasCommand(state, 'capability enable'))
      _formatEnableCapability(state, '<capability-id>'),
    if (_hasCommand(state, 'capability disable'))
      _formatFlaggedCommand(
        state,
        'capability disable',
        const ['<capability-id>'],
        const ['--dry-run', '--json'],
      ),
    if (_hasCommand(state, 'ai check'))
      _formatFlaggedCommand(state, 'ai check', const [], const ['--json']),
    if (_hasCommand(state, 'ai init'))
      _formatFlaggedCommand(state, 'ai init', const [], [
        '--profile ${state.profile}',
        if (state.llms) '--llms',
        '--dry-run',
        '--json',
      ]),
  ];
  if (maintenance.isNotEmpty) {
    final intro = showConnectedMaintenance
        ? 'Maintenance, capability composition, and guidance drift (`project impact` and `project rename` apply after applying an intact stock connected page):'
        : 'Maintenance, capability composition, and guidance drift:';
    lines.addAll(['', intro, '', '```sh', ...maintenance, '```']);
  }
  return lines;
}

List<String> _renderRunAndTestSection(_ValidatedInputs state) {
  final debugEnv = _preferredDebugEnv(state);
  final native = _nativeTargets(state);
  final lines = <String>[
    'Never rely on implicit device selection. Only launch declared targets (${state.targets.join(', ')}); unsupported run lanes are not claimed by this guide.',
    '',
  ];
  final cmds = <String>[];
  if (_hasCommand(state, 'run')) {
    if (_hasWebTarget(state)) {
      cmds.add(
        _formatFlaggedCommand(
          state,
          'run',
          [debugEnv],
          const ['--device web-server', '--jsonl'],
        ),
      );
    }
    if (native.isNotEmpty) {
      cmds.add(
        '# Discover an exact device ID for ${native.join(', ')}: flutter devices --machine',
      );
      cmds.add(
        _formatFlaggedCommand(
          state,
          'run',
          [debugEnv],
          const ['--device <exact-device-id>', '--debug'],
        ),
      );
    }
  }
  if (_hasCommand(state, 'test')) {
    cmds.add(_formatFlaggedCommand(state, 'test', const [], const ['--json']));
    cmds.add(
      _formatFlaggedCommand(
        state,
        'test',
        [_sampleTestPath(state)],
        ['--env $debugEnv', '--json'],
      ),
    );
  }
  if (cmds.isEmpty) {
    lines.add(
      'No run or test commands were present in the supplied command schema.',
    );
  } else {
    if (_hasCommand(state, 'test')) {
      final hasPage = _hasCommand(state, 'generate page');
      final hasStandalone =
          hasPage && _hasOption(state, 'generate page', 'standalone');
      final hasController = _hasCommand(state, 'generate controller');
      final note = _supportsConnectedFeature(state)
          ? (hasPage && hasController
                ? 'In the connected workflow, `vf generate page` adds the interactive counter page and `vf generate controller order_counter --feature orders` adds `${_sampleTestPath(state)}`; run it without a name filter.'
                : 'In the connected workflow, run `${_sampleTestPath(state)}` (the controller test added by the reviewed change) without a name filter.')
          : (hasStandalone
                ? 'In the standalone workflow, `vf generate page order_detail --standalone` adds `${_sampleTestPath(state)}`; run it without a name filter.'
                : 'In the standalone workflow, run `${_sampleTestPath(state)}` without a name filter.');
      lines.add(note);
      lines.add('');
    }
    lines.addAll(['```sh', ...cmds, '```']);
  }
  if (_hasCommand(state, 'test') &&
      native.isNotEmpty &&
      _hasOption(state, 'test', 'integration') &&
      _hasOption(state, 'test', 'device')) {
    lines.addAll([
      '',
      'Native integration tests on ${native.join(', ')} require the Flutter SDK `integration_test` dev dependency and an existing test file under `integration_test/`, run with `vf test <existing-integration-test-path> --integration --device <exact-native-id>`.',
    ]);
  }
  return lines;
}

List<String> _renderInspectionSection(_ValidatedInputs state) {
  final lines = <String>[
    'Live inspection uses the role-aware v2 handshake on an authorized local debug session. Production-role environments disable debug inspection by default and deny MCP and automatic host capture. Profile and release builds omit VF inspection endpoints. Never print or store raw debugger endpoints, tokens, or private user payloads.',
    '',
  ];
  final cmds = <String>[
    if (_hasCommand(state, 'inspect')) ...[
      _formatFlaggedCommand(state, 'inspect', const [], const [
        '--list',
        '--json',
      ]),
      _formatFlaggedCommand(state, 'inspect', const [], const [
        '--overview',
        '--session <id>',
        '--json',
      ]),
      _formatFlaggedCommand(
        state,
        'inspect',
        const ['vf.scopes'],
        const ['--session <id>', '--scope <owner-id>', '--limit 25', '--json'],
      ),
      _formatFlaggedCommand(state, 'inspect', const [], const [
        '--events',
        '--session <id>',
        '--after 0',
        '--limit 25',
        '--json',
      ]),
    ],
    if (_hasCommand(state, 'trace'))
      _formatFlaggedCommand(
        state,
        'trace',
        const ['<operation-id>'],
        const ['--session <id>', '--json'],
      ),
    if (_hasCommand(state, 'diagnose'))
      _formatFlaggedCommand(state, 'diagnose', const [], const [
        '--section vf.scopes',
        '--session <id>',
        '--json',
      ]),
    if (_hasCommand(state, 'report'))
      _formatFlaggedCommand(state, 'report', const [], const [
        '--session <id>',
        '--json',
      ]),
    if (_hasCommand(state, 'logs')) ...[
      _formatFlaggedCommand(state, 'logs', const [], const [
        '--session <id>',
        '--after 0',
        '--limit 25',
        '--json',
      ]),
      if (_hasOption(state, 'logs', 'follow') &&
          _hasOption(state, 'logs', 'jsonl'))
        _formatFlaggedCommand(state, 'logs', const [], const [
          '--session <id>',
          '--follow',
          '--jsonl',
        ]),
    ],
    if (_hasCommand(state, 'devtools'))
      _formatFlaggedCommand(state, 'devtools', const [], const [
        '--session <id>',
        '--json',
      ]),
  ];
  if (cmds.isNotEmpty) {
    lines.addAll(['```sh', ...cmds, '```']);
  }
  if (_hasCommand(state, 'mcp serve')) {
    final mcpCmds = <String>[
      if (_hasOption(state, 'mcp serve', 'session'))
        'vf mcp serve --session <id>',
      if (_hasOption(state, 'mcp serve', 'discover')) 'vf mcp serve --discover',
    ];
    lines.addAll([
      '',
      'Read-only VF MCP runs over STDIO (omit `--json`/`--jsonl`) and complements the official Dart/Flutter MCP (SDK analysis/formatting) with framework ownership and diagnostic reads (`vf_snapshot`, `vf_events`, and `vf_sessions` when `--discover` is passed). MCP exposes no eval, shell execution, mutation, raw filesystem, or raw debugger access.',
      if (mcpCmds.isNotEmpty) ...['', '```sh', ...mcpCmds, '```'],
    ]);
  }
  return lines;
}

String _renderArchitectureMd(_ValidatedInputs state) {
  final lines = <String>[
    '# ${state.projectName} — VF Architecture',
    '',
    '## Composition and layout',
    '',
    '- Composition: `${state.composition}` (template `${state.template}`)',
    '- App facade and bootstrap: `lib/framework/vf.dart` (`startVf`) mounted from `lib/main.dart`',
    '- Editable app helpers belong in `lib/utils/`. Keep Flutter test helpers under `test/support/`.',
    '- Managed feature root: `${state.layout.sourceRoot}` and `${state.layout.testRoot}`',
    '- Environment configuration: `vf.yaml` and `config/.env.*` (public keys only; never commit secrets or credentials)',
    '- Ignored host-local runtime artifacts: `.vf/sessions/` and `.vf/logs/<session>/`',
    '- Guidance provenance record: `docs/vf/guide-manifest.json` (managed outside hand-edited docs)',
    '',
    '## Mandatory foundation and ownership',
    '',
    '- Every runtime resource, controller, timer, subscription, and request registered through VF belongs to an explicit scope owner and disposes deterministically when that scope closes.',
    '- Use constructor injection and scoped access through public contracts (`lib/framework/vf.dart` or public package entry points); never import another package `lib/src/` internals or assume arbitrary private-state reflection.',
    '- On sign-out or account switch, dispose user-scoped owners, cancel in-flight user work, and reset user-scoped caches or storage namespaces.',
    '',
    '## Capability and target matrix',
    '',
    '| Capability | Status | Supported targets | Unsupported targets | Guidance / Remedy |',
    '| --- | --- | --- | --- | --- |',
    for (final view in state.capabilities.values)
      '| `${view.id}` | ${_capabilityStatusLabel(view)} | ${view.supportedTargets.isEmpty ? 'none' : view.supportedTargets.join(', ')} | ${view.unsupportedTargets.isEmpty ? 'none' : view.unsupportedTargets.join(', ')} | ${_capabilityRemedy(state, view)} |',
    '',
    '## Conditional subsystem guidance',
    '',
    '- **State and reactive UI**: ${_isCapabilityAvailable(state, 'state') ? 'Use VF owned controllers and narrow reactive bindings through `lib/framework/vf.dart`.' : 'VF `state` is absent; use Flutter built-in `ValueNotifier` / `ValueListenableBuilder` or `ChangeNotifier` with disposal registered in a VF scope owner.'}',
    '- **Typed navigation**: ${_supportsNavigation(state) ? 'Define typed routes separating URL `path`/`query` parameters from process-local `local` arguments and typed `result` values, with route-instance scopes and optional guards.' : 'VF typed routing (`navigation` / `navigation.flutter_mount`) is absent; build standalone pages with explicit Flutter `Navigator` transitions and explicit controller scope disposal.'}',
    '- **HTTP and data**: ${_isCapabilityAvailable(state, 'http') ? 'Use scoped VF HTTP clients with cancellation on scope teardown, typed errors, and single-flight refresh.' : 'VF `http` is absent; inject an application-owned client and bind cancellation to VF scope disposal.'}',
    '- **Storage and cache**: ${_storageArchitectureNote(state)}',
    '- **Localization**: ${_isCapabilityAvailable(state, 'localization') ? 'Register modular translation namespaces and typed keys via VF localization.' : 'VF `localization` is absent; use Flutter localization delegates or enable `localization` when needed.'}',
    '',
    '## Environment roles and observability boundary',
    '',
    '| Environment | Role | Debug inspection | VF MCP & automatic host capture |',
    '| --- | --- | --- | --- |',
    for (final entry in state.environmentRoles.entries)
      '| `${entry.key}`${entry.key == state.defaultEnvironment ? ' (default)' : ''} | `${entry.value}` | ${entry.value == 'production' ? 'Off by default (explicit local opt-in only)' : 'Allowed in verified local debug runs'} | ${entry.value == 'production' ? 'Denied' : 'Allowed in verified local debug runs'} |',
    '',
    'Profile and release builds omit VF inspection endpoints. Diagnostic reads leave lazy bindings uninitialized and omit credentials, secrets, private user payloads, and raw debugger locators.',
  ];
  return '${lines.join('\n')}\n';
}

String _storageArchitectureNote(_ValidatedInputs state) {
  final prefs = state.capabilities['storage.preferences']!;
  final secure = state.capabilities['storage.native_secure']!;
  final cache = state.capabilities['cache']!;
  final parts = <String>[
    prefs.supportedTargets.isNotEmpty
        ? '`storage.preferences` available on ${prefs.supportedTargets.join(', ')}'
        : '`storage.preferences` absent',
    if (secure.declared && secure.supportedTargets.isEmpty)
      '`storage.native_secure` declared but unsupported on ${secure.unsupportedTargets.join(', ')} (do not assume secure native storage on unsupported targets)'
    else if (secure.supportedTargets.isNotEmpty &&
        secure.unsupportedTargets.isNotEmpty)
      '`storage.native_secure` available on ${secure.supportedTargets.join(', ')} only (unsupported on ${secure.unsupportedTargets.join(', ')})'
    else if (secure.supportedTargets.isNotEmpty)
      '`storage.native_secure` available on ${secure.supportedTargets.join(', ')}'
    else
      '`storage.native_secure` absent',
    cache.supportedTargets.isNotEmpty
        ? '`cache` available on ${cache.supportedTargets.join(', ')}'
        : '`cache` absent',
  ];
  return '${parts.join('; ')}. Keep secret storage values out of logs and diagnostics.';
}

String _renderSkillMd(_ValidatedInputs state, {required bool includeAppMedia}) {
  final commandLines = <String>[
    for (final spec in state.commands.values)
      '- `vf ${spec.path.join(' ')}` (`${spec.access}`)',
  ];
  final lines = <String>[
    '---',
    'name: vf-project',
    'description: Composition-aware VF workflow for ${state.projectName} (${state.composition}, ${state.targets.join(', ')}). Covers preview/apply generation, testing, explicit device runs, role-aware inspection, and read-only MCP.',
    '---',
    '',
    '# ${state.projectName} VF Project Skill',
    '',
    '## Procedure',
    '',
    '1. Read `AGENTS.md` and verify readiness before writing code; never treat declarations in `vf.yaml` as proof of resolved Pub dependencies or runnable targets.',
    '2. Keep all runtime wiring on `lib/framework/vf.dart` (`startVf`), public package APIs, explicit VF scope owners, and `${state.layout.sourceRoot}` / `${state.layout.testRoot}`.',
    '3. Preview every CLI write (`--dry-run --json`), inspect planned files and dependency effects, and apply only through reviewed plan approval. Preserve hand-edited files.',
    '4. Respect active capabilities: ${_supportsConnectedFeature(state) ? 'use connected feature/page generation and typed routes' : 'use standalone pages and foundation controllers/services until navigation and state are enabled'}.',
    '5. Run host tests without `--device`, launch app runs with an explicit `--device` matching declared targets (${state.targets.join(', ')}), and keep production roles free of MCP and automatic capture.',
    _hasCommand(state, 'mcp serve')
        ? '6. Diagnose with role-aware CLI inspection or read-only `vf mcp serve` alongside official Dart/Flutter MCP. Act on bounded reason/remedy fields and never emit credentials, dotenv values, or raw debugger endpoints.'
        : '6. Diagnose with role-aware CLI inspection alongside official Dart/Flutter tools. Act on bounded reason/remedy fields and never emit credentials, dotenv values, or raw debugger endpoints.',
    if (includeAppMedia) ...[
      '',
      '## Files and images',
      '',
      appMediaRule,
      '- Convert browser-picked files from bytes. Use the examples in `docs/vf/usage.md` for avatars, previews, and protected network images.',
    ],
    '',
    '## Discovered public CLI commands',
    '',
    if (commandLines.isEmpty)
      '- No allowlisted CLI commands were supplied in the command schema.'
    else
      ...commandLines,
  ];
  return '${lines.join('\n')}\n';
}

String _renderLlmsTxt(_ValidatedInputs state) {
  final available = state.capabilities.values
      .where((c) => c.supportedTargets.isNotEmpty)
      .map((c) => '${c.id} (${c.supportedTargets.join(', ')})')
      .toList(growable: false);
  final unavailable = state.capabilities.values
      .where((c) => c.supportedTargets.isEmpty)
      .map((c) => '${c.id} (${_capabilityStatusLabel(c)})')
      .toList(growable: false);
  final groups = state.commands.values.map((s) => s.path.first).toSet().toList()
    ..sort();
  final lines = <String>[
    '# ${state.projectName}',
    '',
    '> VF Flutter project (${state.composition} composition, template ${state.template}, targets: ${state.targets.join(', ')}, default environment: ${state.defaultEnvironment}).',
    '',
    '## Guidance',
    '',
    '- [AGENTS.md](AGENTS.md): Project facts, foundation rules, capability summary, and quick workflow.',
    '- [docs/vf/usage.md](docs/vf/usage.md): Discovered CLI recipes, preview/apply flow, testing, inspection, and outcome remedies.',
    '- [docs/vf/architecture.md](docs/vf/architecture.md): Layout, ownership boundaries, capability/target matrix, and authorization roles.',
    '- [.agents/skills/vf-project/SKILL.md](.agents/skills/vf-project/SKILL.md): Concise agent procedure and discovered CLI surface.',
    '',
    '## Project facts',
    '',
    '- Feature root: `${state.layout.sourceRoot}` (tests: `${state.layout.testRoot}`)',
    '- Environments: ${state.environmentRoles.entries.map((e) => '${e.key} (${e.value})').join(', ')}',
    '- Available capabilities: ${available.isEmpty ? 'none (foundation only)' : available.join('; ')}',
    '- Absent or unsupported capabilities: ${unavailable.isEmpty ? 'none' : unavailable.join('; ')}',
    '- Discovered CLI groups: ${groups.isEmpty ? 'none' : groups.join(', ')}',
  ];
  return '${lines.join('\n')}\n';
}
