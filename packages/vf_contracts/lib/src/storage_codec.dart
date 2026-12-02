/// Portable codec for bounded ordinary persisted data.
abstract interface class VfStorageCodec {
  String encode(Object? value);
  Object? decode(String source);
}
