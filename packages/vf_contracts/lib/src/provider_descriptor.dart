import 'capability.dart';
import 'vf_failure.dart';

/// Connects a capability ID to the stable ID of its compiled DI binding.
///
/// The compiled declaration pairs a typed capability key with the binding.
/// The projection stores only the IDs needed by host preflight.
typedef VfProvidedCapability = ({String id, String bindingId});

/// Immutable version 1 data projection of one provider declaration.
///
/// IDs are exact, nonempty tokens without whitespace or control characters.
/// Collections are sorted by ID and reject duplicates. Supply each supported
/// target explicitly. Several distinct capabilities may share one binding.
final class VfProviderDescriptor {
  VfProviderDescriptor({
    required String providerId,
    required Iterable<VfTarget> targets,
    Iterable<VfProvidedCapability> provides = const [],
    Iterable<String> requiresCapabilities = const [],
    Iterable<String> moduleDependencies = const [],
    Iterable<String> routeIds = const [],
    Iterable<String> bindingIds = const [],
  }) : providerId = _readId(providerId, 'providerId'),
       targets = _uniqueSorted(targets, (target) => target.id, 'targets'),
       provides = _uniqueSorted(provides, (claim) => claim.id, 'provides'),
       requiresCapabilities = _idList(
         requiresCapabilities,
         'requiresCapabilities',
       ),
       moduleDependencies = _idList(moduleDependencies, 'moduleDependencies'),
       routeIds = _idList(routeIds, 'routeIds'),
       bindingIds = _idList(bindingIds, 'bindingIds') {
    if (this.targets.isEmpty) {
      _invalid('targets', 'Declare at least one supported target.');
    }
    final bindings = this.bindingIds.toSet();
    for (final claim in this.provides) {
      if (!bindings.contains(claim.bindingId)) {
        _invalid(
          'provides.bindingId',
          'Reference an ID declared in bindingIds.',
        );
      }
    }
  }

  /// Reads a decoded JSON object using the exact version 1 field set.
  factory VfProviderDescriptor.fromJson(Object? json) {
    final object = _readObject(json, _descriptorFields, 'descriptor');
    final version = object['schemaVersion'];
    if (version is! int || version != currentSchemaVersion) {
      _invalid('schemaVersion', 'Use provider descriptor schema version 1.');
    }
    return VfProviderDescriptor(
      providerId: _readId(object['providerId'], 'providerId'),
      targets: _readList(object, 'targets').map(_readTarget),
      provides: _readList(object, 'provides').map(_readClaim),
      requiresCapabilities: _readIds(object, 'requiresCapabilities'),
      moduleDependencies: _readIds(object, 'moduleDependencies'),
      routeIds: _readIds(object, 'routeIds'),
      bindingIds: _readIds(object, 'bindingIds'),
    );
  }

  static const currentSchemaVersion = 1;

  int get schemaVersion => currentSchemaVersion;
  final String providerId;
  final List<VfTarget> targets;
  final List<VfProvidedCapability> provides;
  final List<String> requiresCapabilities;
  final List<String> moduleDependencies;
  final List<String> routeIds;
  final List<String> bindingIds;

  bool supports(VfTarget target) => targets.contains(target);

  /// Returns an independent JSON projection in canonical order.
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'providerId': providerId,
    'targets': targets.map((target) => target.id).toList(),
    'provides': [
      for (final claim in provides)
        {'id': claim.id, 'bindingId': claim.bindingId},
    ],
    'requiresCapabilities': requiresCapabilities.toList(),
    'moduleDependencies': moduleDependencies.toList(),
    'routeIds': routeIds.toList(),
    'bindingIds': bindingIds.toList(),
  };
}

const _descriptorFields = {
  'schemaVersion',
  'providerId',
  'targets',
  'provides',
  'requiresCapabilities',
  'moduleDependencies',
  'routeIds',
  'bindingIds',
};

final _invalidIdCharacter = RegExp(r'[\s\x00-\x1f\x7f-\x9f]');

Map<String, Object?> _readObject(
  Object? value,
  Set<String> fields,
  String field,
) {
  if (value is! Map<String, Object?> ||
      value.length != fields.length ||
      !value.keys.every(fields.contains)) {
    _invalid(field, 'Supply an object containing exactly the schema fields.');
  }
  return value;
}

List<Object?> _readList(Map<String, Object?> object, String field) {
  final value = object[field];
  if (value is! List<Object?>) {
    _invalid(field, 'Supply a list.');
  }
  return value;
}

Iterable<String> _readIds(Map<String, Object?> object, String field) =>
    _readList(object, field).map((id) => _readId(id, field));

VfTarget _readTarget(Object? value) {
  final target = value is String ? VfTarget.tryParse(value) : null;
  if (target == null) {
    _invalid('targets', 'Use a canonical lowercase application target ID.');
  }
  return target;
}

VfProvidedCapability _readClaim(Object? value) {
  final claim = _readObject(value, const {'id', 'bindingId'}, 'provides');
  return (
    id: _readId(claim['id'], 'provides.id'),
    bindingId: _readId(claim['bindingId'], 'provides.bindingId'),
  );
}

String _readId(Object? value, String field) {
  if (value is! String ||
      value.isEmpty ||
      _invalidIdCharacter.hasMatch(value)) {
    _invalid(
      field,
      'Use a nonempty ID without whitespace or control characters.',
    );
  }
  return value;
}

List<String> _idList(Iterable<String> values, String field) =>
    _uniqueSorted(values, (id) => id, field);

List<T> _uniqueSorted<T>(
  Iterable<T> values,
  String Function(T) idOf,
  String field,
) {
  final byId = <String, T>{};
  for (final value in values) {
    final id = _readId(idOf(value), field);
    if (byId.containsKey(id)) {
      _invalid(field, 'Declare each ID only once.');
    }
    byId[id] = value;
  }
  final ids = byId.keys.toList()..sort();
  return List.unmodifiable(ids.map((id) => byId[id]!));
}

Never _invalid(String field, String message) => throw VfFailure(
  code: VfProviderErrorCode.providerDescriptorInvalid.code,
  operation: 'provider_descriptor.validate',
  message: message,
  context: {'field': field},
);
