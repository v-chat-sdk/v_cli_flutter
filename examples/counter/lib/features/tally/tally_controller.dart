import 'dart:async';

import '../../framework/vf.dart';

final class TallyController extends VfController {
  TallyController() {
    _count = ownSignal(0.obs);
  }

  late final FlutterSignal<int> _count;
  ReadonlySignal<int> get count => _count;

  void increment() => _change('tally.increment', (value) => value + 1);

  void decrement() => _change('tally.decrement', (value) => value - 1);

  void reset() => _change('tally.reset', (_) => 0);

  void _change(String operation, int Function(int) update) {
    if (!updateIfActive(_count, update)) return;
    final owner = scope;
    if (owner == null) return;
    final logger = owner.find(const VfKey<VfLogger>());
    unawaited(
      logger.log(
        VfLogLevel.info,
        'counter',
        'log',
        ownerId: owner.id,
        operationId: operation,
      ),
    );
  }
}
