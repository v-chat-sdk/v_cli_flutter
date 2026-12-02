import 'package:signals_flutter/signals_flutter.dart';

import 'vf_equality_signal.dart';

/// Equality predicate used to decide whether two signal values are equal.
typedef VfSignalEquals<T> = bool Function(T previous, T next);

/// Creates a [FlutterSignal] with optional [name], [equals], and [autoDispose].
FlutterSignal<T> vfSignal<T>(
  T value, {
  String? name,
  VfSignalEquals<T>? equals,
  bool autoDispose = false,
}) {
  final options = SignalOptions<T>(name: name, autoDispose: autoDispose);
  if (equals != null) {
    return VfEqualitySignal<T>(value, equals: equals, options: options);
  }
  return signal<T>(value, options: options);
}

/// Creates a [FlutterComputed] with optional [name] and [autoDispose].
FlutterComputed<T> vfComputed<T>(
  T Function() compute, {
  String? name,
  bool autoDispose = false,
}) => computed<T>(
  compute,
  options: ComputedOptions<T>(name: name, autoDispose: autoDispose),
);

/// MVP reactive shorthand converting a value into a native [FlutterSignal].
extension VfObsExtension<T> on T {
  /// Wraps this value in a [FlutterSignal] using standard equality.
  FlutterSignal<T> get obs => signal<T>(this);
}

/// Explicit update and in-place collection mutation helpers on native [Signal]s.
extension VfSignalUpdateExtension<T> on Signal<T> {
  /// Transforms the current value non-reactively and writes the next value.
  bool update(T Function(T current) transform, {bool force = false}) {
    if (disposed) {
      throw SignalsWriteAfterDisposeError(this);
    }
    return set(transform(peek()), force: force);
  }

  /// Mutates a mutable value such as a collection in place and forces notification.
  void mutate(void Function(T current) mutator) {
    if (disposed) {
      throw SignalsWriteAfterDisposeError(this);
    }
    final current = peek();
    mutator(current);
    set(current, force: true);
  }
}

/// Snapshot-safe replacement for native list signals and list-valued signals.
extension VfListReplacement<E> on Signal<List<E>> {
  /// Copies finite [items] before publishing one batched update. The previous
  /// value remains intact if iteration throws.
  void replaceAll(Iterable<E> items) =>
      _replaceCollection(this, () => List<E>.of(items));
}

/// Snapshot-safe replacement for native set signals and set-valued signals.
extension VfSetReplacement<E> on Signal<Set<E>> {
  /// Copies finite [items] into a standard Dart set before publishing one
  /// batched update. The previous value remains intact if iteration throws.
  void replaceAll(Iterable<E> items) =>
      _replaceCollection(this, () => Set<E>.of(items));
}

/// Snapshot-safe replacement for native map signals and map-valued signals.
extension VfMapReplacement<K, V> on Signal<Map<K, V>> {
  /// Copies finite [entries] into a standard Dart map before publishing one
  /// batched update. The previous value remains intact if iteration throws.
  void replaceAll(Iterable<MapEntry<K, V>> entries) =>
      _replaceCollection(this, () => Map<K, V>.fromEntries(entries));
}

void _replaceCollection<T>(Signal<T> target, T Function() snapshot) {
  if (target.disposed) throw SignalsWriteAfterDisposeError(target);
  final next = snapshot();
  batch(() => target.set(next));
}
