import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import '../../generator.dart' show isQualifiedGeneratorId;

import '../process_runner.dart';
import 'environment_manifest.dart';
import 'module_selection.dart';

/// The validated inputs shared by interactive, file-based and scripted setup.
final class ProjectCreationOptions {
  ProjectCreationOptions._({
    required this.name,
    required this.displayName,
    required this.organization,
    required this.outputParent,
    required this.targetDirectory,
    required this.platforms,
    required this.selection,
    required this.flutter,
    required this.git,
    required this.appearance,
    required this.templateId,
  });

  static const template = 'vf.feature_first';
  static const defaultPlatforms = ['android', 'ios', 'web'];
  static const acceptedPlatforms = [
    ...defaultPlatforms,
    'macos',
    'windows',
    'linux',
  ];
  static const compositionFields = {
    'composition',
    'minimal',
    'include',
    'exclude',
  };
  static const fields = {
    'name',
    'display-name',
    'org',
    'output',
    'template',
    'platforms',
    'flutter',
    'git',
    'appearance',
    ...compositionFields,
  };

  final String name;
  final String displayName;
  final String organization;
  final String outputParent;
  final String targetDirectory;
  final List<String> platforms;
  final ModuleSelection selection;
  final String? flutter;
  final bool git;
  final bool appearance;
  final String templateId;

  static Future<Map<String, Object?>> readConfig(
    String path, {
    required String workingDirectory,
  }) async {
    final resolved = resolveHostPath(path, workingDirectory: workingDirectory);
    final file = File(resolved);
    try {
      const maxBytes = 64 * 1024;
      if (await file.length() > maxBytes) {
        throw const FormatException('Create config exceeds 64 KiB.');
      }
      final source = await file
          .openRead(0, maxBytes + 1)
          .expand((chunk) => chunk)
          .toList();
      if (source.length > maxBytes) {
        throw const FormatException('Create config exceeds 64 KiB.');
      }
      final config = loadYaml(utf8.decode(source));
      if (config is! YamlMap) {
        throw const FormatException('Create config must be a YAML mapping.');
      }
      final result = <String, Object?>{};
      for (final MapEntry(:key, :value) in config.entries) {
        if (key is! String || !fields.contains(key)) {
          throw FormatException('Unknown create config field "$key".');
        }
        if (key == 'flutter') {
          throw const FormatException(
            'Select a Flutter executable directly with --flutter.',
          );
        }
        _validateValue(key, value);
        result[key] = value;
      }
      return result;
    } on YamlException {
      throw FormatException('Invalid YAML in create config at "$resolved".');
    } on FileSystemException {
      throw FormatException('Cannot read create config at "$resolved".');
    }
  }

  static Map<String, Object?> readOverrides(List<String> assignments) {
    final values = <String, Object?>{};
    for (final assignment in assignments) {
      final separator = assignment.indexOf('=');
      final field = separator < 0 ? '' : assignment.substring(0, separator);
      if (!fields.contains(field) || values.containsKey(field)) {
        throw FormatException(
          'Use --set <field=JSON> with a unique create field. Invalid field "$field".',
        );
      }
      if (field == 'flutter') {
        throw const FormatException(
          'Select a Flutter executable directly with --flutter.',
        );
      }
      final Object? value;
      try {
        value = jsonDecode(assignment.substring(separator + 1));
      } on FormatException {
        throw FormatException('Expected a JSON value for --set $field.');
      }
      _validateValue(field, value);
      values[field] = value;
    }
    return values;
  }

  /// Removes inherited composition choices that a higher level replaces.
  static Map<String, Object?> merge(
    Map<String, Object?> lower,
    Map<String, Object?> higher,
  ) {
    final mode = higher['composition'];
    final replacesSelection =
        mode == 'full' ||
        mode == 'minimal' ||
        higher['minimal'] == true ||
        higher.containsKey('include') ||
        higher.containsKey('exclude');
    return {
      for (final MapEntry(:key, :value) in lower.entries)
        if (!compositionFields.contains(key) ||
            !replacesSelection && (mode != 'custom' || key != 'minimal'))
          key: value,
      ...higher,
    };
  }

  factory ProjectCreationOptions.normalize(
    Map<String, Object?> values, {
    required String workingDirectory,
  }) {
    for (final MapEntry(:key, :value) in values.entries) {
      _validateValue(key, value);
    }
    final name = (values['name'] as String?)?.trim() ?? '';
    final org =
        (values['org'] as String?)?.trim() ??
        EnvironmentManifest.defaultOrganization;
    final issues = [
      ...EnvironmentManifest.validateProjectName(name),
      ...EnvironmentManifest.validateOrganization(org),
    ];
    if (issues.isNotEmpty) {
      throw FormatException(issues.join('\n'));
    }
    final defaults = EnvironmentManifest.defaults(projectName: name);
    final displayName =
        (values['display-name'] as String?)?.trim() ?? defaults.displayName;
    if (displayName.isEmpty || RegExp(r'["$\\/#]').hasMatch(displayName)) {
      throw const FormatException(
        'Use a display name without double quotes, dollar signs, slashes, or #.',
      );
    }
    final selectedTemplate = values['template'] ?? template;
    if (selectedTemplate is! String ||
        !isQualifiedGeneratorId(selectedTemplate) ||
        (selectedTemplate.startsWith('vf.') && selectedTemplate != template)) {
      throw const FormatException('Select a valid installed template ID.');
    }
    final platforms = _list(values['platforms'] ?? defaultPlatforms);
    final distinct = platforms.toSet();
    if (distinct.isEmpty ||
        distinct.length != platforms.length ||
        !distinct.every(acceptedPlatforms.contains)) {
      throw FormatException(
        'Choose distinct platforms from ${acceptedPlatforms.join(', ')}.',
      );
    }

    final includes = _list(values['include'] ?? const <String>[]);
    final excludes = _list(values['exclude'] ?? const <String>[]);
    final composition = values['composition'] as String?;
    final minimal = values['minimal'] as bool? ?? false;
    if ((composition != null &&
            !const {'full', 'minimal', 'custom'}.contains(composition)) ||
        (minimal && composition != null && composition != 'minimal') ||
        (composition == 'full' &&
            (includes.isNotEmpty || excludes.isNotEmpty)) ||
        (composition == 'minimal' &&
            (includes.isNotEmpty || excludes.isNotEmpty)) ||
        (composition == 'custom' && includes.isEmpty && excludes.isEmpty)) {
      throw const FormatException(
        'Choose full, minimal, or custom composition. Custom requires --include or --exclude.',
      );
    }
    final selection = ModuleSelection(
      minimal: minimal || composition == 'minimal',
      include: includes,
      exclude: excludes,
    );
    final output = values['output'] as String?;
    final outputParent = resolveHostPath(
      output ?? workingDirectory,
      workingDirectory: workingDirectory,
    );
    return ProjectCreationOptions._(
      name: name,
      displayName: displayName,
      organization: org,
      outputParent: outputParent,
      targetDirectory: resolveHostPath(name, workingDirectory: outputParent),
      platforms: List.unmodifiable(acceptedPlatforms.where(distinct.contains)),
      selection: selection,
      flutter: switch (values['flutter']) {
        final String path => resolveHostPath(
          path,
          workingDirectory: workingDirectory,
        ),
        _ => null,
      },
      git: values['git'] as bool? ?? false,
      appearance: values['appearance'] as bool? ?? true,
      templateId: selectedTemplate,
    );
  }

  Map<String, Object?> toJson() => {
    'projectName': name,
    'displayName': displayName,
    'organization': organization,
    'projectDirectory': targetDirectory,
    'template': templateId,
    'composition': selection.composition,
    'minimal': selection.composition == 'minimal',
    'modules': selection.modules,
    'platforms': platforms,
    'flutter': flutter ?? 'flutter (PATH)',
    'git': git,
    'appearance': appearance,
  };

  List<String> get replayArguments => [
    'create',
    name,
    '--non-interactive',
    '--display-name=$displayName',
    '--org=$organization',
    '--output=$outputParent',
    '--template=$templateId',
    '--platforms=${platforms.join(',')}',
    '--composition=${selection.composition}',
    if (selection.composition == 'custom')
      if (selection.modules.isNotEmpty)
        '--include=${selection.modules.join(',')}'
      else
        '--exclude=${ModuleSelection.official.join(',')}',
    if (flutter != null) '--flutter=$flutter',
    if (git) '--git',
    if (!appearance) '--no-appearance',
  ];
}

List<String> _list(Object value) => [
  for (final item
      in value is String ? value.split(',') : (value as List).cast<String>())
    item.trim(),
];

void _validateValue(String key, Object? value) {
  final valid = switch (key) {
    'git' || 'minimal' || 'appearance' => value is bool,
    'platforms' || 'include' || 'exclude' =>
      value is String || value is List && value.every((item) => item is String),
    _ =>
      value is String &&
          value.trim().isNotEmpty &&
          !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value),
  };
  if (!valid) {
    throw FormatException(
      'Invalid value for create field "$key". Check its type and value.',
    );
  }
}
