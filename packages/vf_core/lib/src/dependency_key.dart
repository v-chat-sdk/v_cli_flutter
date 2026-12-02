part of '../vf_core.dart';

/// A binding is addressed by its registered Dart type and exact qualifier.
final class VfKey<T extends Object> {
  const VfKey({this.qualifier});

  final String? qualifier;
  Type get type => T;

  bool _accepts(Object value) => value is T;

  Map<String, Object?> get _metadata => {
    'type': type.toString(),
    'qualified': qualifier != null,
  };

  @override
  bool operator ==(Object other) =>
      other is VfKey && type == other.type && qualifier == other.qualifier;

  @override
  int get hashCode => Object.hash(type, qualifier);
}
