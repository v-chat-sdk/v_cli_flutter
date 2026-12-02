import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:vf_cli_demo/features/products/products_controller.dart';
import 'package:vf_cli_demo/framework/vf.dart';

void main() {
  test('retries a failed load and ignores a superseded result', () async {
    final slow = Completer<List<String>>();
    late VfCancellationSignal slowCancellation;
    var shouldFail = true;
    final controller = ProductsController(
      loader: (query, cancellation) async {
        if (shouldFail) throw StateError('Load failed.');
        if (query == 'old') {
          slowCancellation = cancellation;
          return slow.future;
        }
        return [query.isEmpty ? 'Current' : query];
      },
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(await controller.refresh(), isFalse);
    expect(controller.results.value.hasError, isTrue);

    shouldFail = false;
    expect(await controller.retry(), isTrue);
    expect(controller.results.value.value, ['Current']);

    final previous = controller.search('old');
    expect(controller.results.value.isRefreshing, isTrue);
    expect(controller.results.value.value, ['Current']);

    expect(await controller.search('  new  '), isTrue);
    expect(slowCancellation.isCancelled, isTrue);
    expect(await previous, isFalse);
    slow.complete(['old']);
    await pumpEventQueue(times: 1);
    expect(controller.results.value.value, ['new']);
  });
}
