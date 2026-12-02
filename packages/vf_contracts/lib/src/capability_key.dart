/// Identifies a portable capability and the Dart type its provider must bind.
final class VfCapabilityKey<T extends Object> {
  const VfCapabilityKey(this.id);

  final String id;
  Type get type => T;

  @override
  bool operator ==(Object other) =>
      other is VfCapabilityKey && type == other.type && id == other.id;

  @override
  int get hashCode => Object.hash(type, id);
}
