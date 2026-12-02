import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

typedef LinkedCancellation = ({
  VfCancellationSignal token,
  Future<void> Function() detach,
});

LinkedCancellation linkCancellation(Iterable<VfCancellationSignal> sources) {
  final token = VfCancellationSignal();
  final subscriptions = <StreamSubscription<void>>[];

  Future<void> detach() async {
    final closing = [
      for (final subscription in subscriptions) subscription.cancel(),
    ];
    subscriptions.clear();
    await Future.wait(closing);
  }

  void cancel() {
    token.cancel();
    unawaited(detach());
  }

  for (final source in sources) {
    if (source.isCancelled) {
      cancel();
      break;
    }
    subscriptions.add(source.onCancel(cancel));
  }
  return (token: token, detach: detach);
}
