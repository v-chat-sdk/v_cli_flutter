import 'dart:async';

typedef VfResourceDisposer<T> = FutureOr<void> Function(T value);
