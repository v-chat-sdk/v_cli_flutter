import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_router/vf_router.dart';

Future<T> completeWithFrames<T>(WidgetTester tester, Future<T> future) async {
  var complete = false;
  unawaited(
    future.then<void>(
      (_) => complete = true,
      onError: (Object _, StackTrace _) => complete = true,
    ),
  );
  for (var frame = 0; frame < 60 && !complete; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
    // Let the host microtask queue progress alongside Flutter's fake frames.
    await tester.runAsync(() async {});
  }
  expect(
    complete,
    isTrue,
    reason: 'Navigation work did not settle in 60 frames.',
  );
  return future;
}

Future<void> disposeRouter(
  WidgetTester tester,
  VfGoRouterAdapter adapter,
  VfRuntime runtime,
) async {
  await tester.pumpAndSettle();
  await tester.pumpWidget(const SizedBox.shrink());
  await completeWithFrames(tester, adapter.dispose());
  await completeWithFrames(tester, runtime.close());
}
