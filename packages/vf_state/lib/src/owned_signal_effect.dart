import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';

/// Observes one signal without refreshing a retired owner's computation.
final class OwnedSignalEffect extends Effect {
  OwnedSignalEffect(
    ReadonlySignal<Object?> signal, {
    required bool Function() isAdmitted,
    required void Function() invalidate,
  }) : _isAdmitted = isAdmitted,
       super(_observe(signal, isAdmitted, invalidate));

  final bool Function() _isAdmitted;
  bool _queued = false;

  static void Function() _observe(
    ReadonlySignal<Object?> signal,
    bool Function() isAdmitted,
    void Function() invalidate,
  ) {
    var subscribed = false;
    return () {
      if (!isAdmitted()) return;
      signal.value;
      if (subscribed && isAdmitted()) invalidate();
      subscribed = true;
    };
  }

  @override
  void notify() {
    // Native subscriptions refresh computed dependencies before entering the
    // effect callback. Fence that refresh before joining a Signals batch.
    if (disposed || !_isAdmitted() || _queued) return;
    _queued = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _queued = false;
    if (disposed || !_isAdmitted()) return;
    batch(super.notify);
  }
}
