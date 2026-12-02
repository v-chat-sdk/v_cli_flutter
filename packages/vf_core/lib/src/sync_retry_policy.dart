/// Bounded foreground retry policy. Persist attempts and eligibility in the
/// journal before returning control to the application.
final class VfSyncRetryPolicy {
  VfSyncRetryPolicy({
    this.maxAttempts = 4,
    this.firstDelay = const Duration(seconds: 1),
    this.maxDelay = const Duration(seconds: 30),
    this.maxAge = const Duration(days: 1),
    this._jitter,
  }) {
    if (maxAttempts < 1 ||
        maxAttempts > 32 ||
        firstDelay.inMilliseconds < 1 ||
        maxDelay < firstDelay ||
        maxAge < maxDelay) {
      throw ArgumentError('Invalid bounded sync retry policy.');
    }
  }

  final int maxAttempts;
  final Duration firstDelay;
  final Duration maxDelay;
  final Duration maxAge;
  final int Function(int)? _jitter;

  Duration after(int attempts) {
    var milliseconds = firstDelay.inMilliseconds;
    final cap = maxDelay.inMilliseconds;
    for (var index = 1; index < attempts && milliseconds < cap; index++) {
      milliseconds = (milliseconds * 2).clamp(1, cap);
    }
    final room = (milliseconds ~/ 4).clamp(0, cap - milliseconds);
    return Duration(
      milliseconds: milliseconds + (_jitter?.call(room) ?? 0).clamp(0, room),
    );
  }
}
