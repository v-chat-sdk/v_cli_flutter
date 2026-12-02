import 'dart:async';

/// Typed storage lookup result. A stored null has found set to true.
/// An absent entry has found set to false and a null value.
typedef VfStorageObservation<T> = ({bool found, T? value});

abstract interface class VfStorage {
  FutureOr<Object?> read(String key);
  FutureOr<void> write(String key, Object? value);
  FutureOr<void> remove(String key);
}
