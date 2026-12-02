import 'dart:async';

/// In-memory command identity carried through GoRouter's public extra channel.
final class NavigationRequest {
  NavigationRequest(this.arguments, {required bool expectsResult})
    : result = expectsResult ? Completer<Object?>() : null;

  final Object? arguments;
  final Completer<void> committed = Completer<void>();
  final Completer<Object?>? result;

  void finish({Object? value}) {
    final pending = result;
    if (pending != null && !pending.isCompleted) pending.complete(value);
  }

  // The command identity and its arbitrary arguments are process-local.
  Object? toJson() => null;
}
