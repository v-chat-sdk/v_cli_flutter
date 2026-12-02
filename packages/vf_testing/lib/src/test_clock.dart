import 'dart:async';

typedef _ScheduledEntry = ({
  DateTime due,
  int sequence,
  void Function() trigger,
});

/// Deterministic fake clock with manually advanced time and scheduled actions.
final class TestClock {
  TestClock([DateTime? initial]) : _now = initial ?? DateTime.utc(2026, 1, 1);

  DateTime _now;
  int _nextSequence = 0;
  final List<_ScheduledEntry> _entries = <_ScheduledEntry>[];

  DateTime get now => _now;
  int get pendingCount => _entries.length;

  /// Returns [now] so the clock can be passed directly as a callback.
  DateTime call() => _now;

  /// Advances the clock by [delta] and triggers due scheduled actions in order.
  DateTime advance(Duration delta) {
    if (delta.isNegative) {
      throw ArgumentError.value(
        delta,
        'delta',
        'Duration must not be negative.',
      );
    }
    final target = _now.add(delta);
    while (true) {
      _ScheduledEntry? next;
      var nextIndex = -1;
      for (var i = 0; i < _entries.length; i++) {
        final candidate = _entries[i];
        if (candidate.due.isAfter(target)) continue;
        if (next == null ||
            candidate.due.isBefore(next.due) ||
            (candidate.due.isAtSameMomentAs(next.due) &&
                candidate.sequence < next.sequence)) {
          next = candidate;
          nextIndex = i;
        }
      }
      if (next == null) break;
      _entries.removeAt(nextIndex);
      if (next.due.isAfter(_now)) {
        _now = next.due;
      }
      next.trigger();
    }
    _now = target;
    return _now;
  }

  /// Advances the clock forward to [target].
  DateTime set(DateTime target) {
    if (target.isBefore(_now)) {
      throw ArgumentError.value(
        target,
        'target',
        'Target time must not be earlier than current clock time.',
      );
    }
    return advance(target.difference(_now));
  }

  /// Completes when the clock advances by [duration].
  Future<void> delay(Duration duration) => schedule<void>(duration, () {});

  /// Runs [action] when the clock reaches `now + delay`.
  Future<T> schedule<T>(Duration delay, FutureOr<T> Function() action) {
    if (delay.isNegative) {
      throw ArgumentError.value(delay, 'delay', 'Delay must not be negative.');
    }
    final completer = Completer<T>();
    final due = _now.add(delay);
    _entries.add((
      due: due,
      sequence: _nextSequence++,
      trigger: () {
        try {
          completer.complete(action());
        } catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
        }
      },
    ));
    return completer.future;
  }
}
