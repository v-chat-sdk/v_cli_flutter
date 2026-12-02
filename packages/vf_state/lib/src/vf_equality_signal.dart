import 'package:signals_flutter/signals_flutter.dart';

/// A [FlutterSignal] that applies a custom equality predicate before notifying.
final class VfEqualitySignal<T> extends FlutterSignal<T> {
  /// Creates a [FlutterSignal] using [_equals] to suppress equal writes.
  VfEqualitySignal(
    super.internalValue, {
    required this._equals,
    super.options,
    super.runCallbackOnListen,
  });

  final bool Function(T previous, T next) _equals;

  @override
  bool set(T val, {bool force = false}) {
    if (disposed) {
      throw SignalsWriteAfterDisposeError(this);
    }
    if (!force && isInitialized && _equals(peek(), val)) {
      return false;
    }
    return super.set(val, force: true);
  }
}
