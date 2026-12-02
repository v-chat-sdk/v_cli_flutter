import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

final class _CounterController extends VfController {
  _CounterController({super.scope});

  late final FlutterSignal<int> count = ownSignal(0.obs);
  late final FlutterSignal<String> label = ownSignal('ready'.obs);
  late final FlutterComputed<bool> isHigh = ownComputed(
    vfComputed(() => count.value >= 10),
  );
}

void main() {
  group('VfWatch narrow rebuilds and dynamic tracking', () {
    testWidgets('rebuilds only the VfWatch subtree whose read signal changed', (
      tester,
    ) async {
      final a = 0.obs;
      final b = 'alpha'.obs;
      var parentBuilds = 0;
      var watchABuilds = 0;
      var watchBBuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              parentBuilds++;
              return Column(
                children: [
                  VfWatch(
                    builder: (_) {
                      watchABuilds++;
                      return Text('A:${a.value}');
                    },
                  ),
                  VfWatch(
                    builder: (_) {
                      watchBBuilds++;
                      return Text('B:${b.value}');
                    },
                  ),
                ],
              );
            },
          ),
        ),
      );
      expect(parentBuilds, 1);
      expect(watchABuilds, 1);
      expect(watchBBuilds, 1);
      expect(find.text('A:0'), findsOneWidget);
      expect(find.text('B:alpha'), findsOneWidget);
      a.value = 1;
      await tester.pump();
      expect(parentBuilds, 1);
      expect(watchABuilds, 2);
      expect(watchBBuilds, 1);
      expect(find.text('A:1'), findsOneWidget);
      b.value = 'beta';
      await tester.pump();
      expect(parentBuilds, 1);
      expect(watchABuilds, 2);
      expect(watchBBuilds, 2);
      expect(find.text('B:beta'), findsOneWidget);
      a.dispose();
      b.dispose();
    });

    testWidgets(
      'rebuilds on computed change only and coalesces batched writes',
      (tester) async {
        final controller = _CounterController();
        await controller.initialize();
        // Prime lazy computed before mount so SignalElement tracks only `isHigh`
        // rather than its inner dependency during initial lazy evaluation.
        expect(controller.isHigh.value, isFalse);
        var highBuilds = 0;
        var combinedBuilds = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                VfWatch(
                  builder: (_) {
                    highBuilds++;
                    return Text('high:${controller.isHigh.value}');
                  },
                ),
                VfWatch(
                  builder: (_) {
                    combinedBuilds++;
                    return Text(
                      '${controller.count.value}:${controller.label.value}',
                    );
                  },
                ),
              ],
            ),
          ),
        );
        expect(highBuilds, 1);
        expect(combinedBuilds, 1);
        controller.count.value = 5;
        await tester.pump();
        expect(highBuilds, 1);
        expect(combinedBuilds, 2);
        batch(() {
          controller.count.value = 12;
          controller.label.value = 'peak';
        });
        await tester.pump();
        expect(highBuilds, 2);
        expect(combinedBuilds, 3);
        expect(find.text('high:true'), findsOneWidget);
        expect(find.text('12:peak'), findsOneWidget);
        await controller.dispose();
      },
    );

    testWidgets('dynamic branching unsubscribes from unread signals', (
      tester,
    ) async {
      final showSecondary = true.obs;
      final secondary = 0.obs;
      var builds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: VfWatch(
            builder: (_) {
              builds++;
              final text = showSecondary.value
                  ? 'sec:${secondary.value}'
                  : 'hidden';
              return Text(text);
            },
          ),
        ),
      );
      expect(builds, 1);
      secondary.value = 1;
      await tester.pump();
      expect(builds, 2);
      showSecondary.value = false;
      await tester.pump();
      expect(builds, 3);
      secondary.value = 2;
      await tester.pump();
      expect(builds, 3);
      expect(find.text('hidden'), findsOneWidget);
      showSecondary.dispose();
      secondary.dispose();
    });

    testWidgets('explicit dependencies trigger rebuild without direct read', (
      tester,
    ) async {
      final tick = 0.obs;
      var builds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: VfWatch(
            dependencies: [tick],
            builder: (_) {
              builds++;
              return Text('builds:$builds');
            },
          ),
        ),
      );
      expect(builds, 1);
      tick.value = 1;
      await tester.pump();
      expect(builds, 2);
      tick.dispose();
    });
  });

  group('VfWatch unmount cleanup and independent controllers', () {
    testWidgets('unmount and rapid remount clean up signal subscriptions', (
      tester,
    ) async {
      var watchedCount = 0;
      var unwatchedCount = 0;
      final counter = signal<int>(
        0,
        options: SignalOptions<int>(
          watched: () => watchedCount++,
          unwatched: () => unwatchedCount++,
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VfWatch(builder: (_) => Text('${counter.value}')),
          ),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
      expect(watchedCount, 3);
      expect(unwatchedCount, 3);
      counter.value = 42;
      await tester.pump();
      counter.dispose();
    });

    testWidgets(
      'independent scoped controllers isolate rebuilds and suppress stale writes after unmount',
      (tester) async {
        final runtime = await VfRuntime.start();
        final scopeA = runtime.root.openChild();
        final scopeB = runtime.root.openChild();
        final controllerA = _CounterController(scope: scopeA);
        final controllerB = _CounterController(scope: scopeB);
        await controllerA.initialize();
        await controllerB.initialize();
        var buildsA = 0;
        var buildsB = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                VfWatch(
                  builder: (_) {
                    buildsA++;
                    return Text('A:${controllerA.count.value}');
                  },
                ),
                VfWatch(
                  builder: (_) {
                    buildsB++;
                    return Text('B:${controllerB.count.value}');
                  },
                ),
              ],
            ),
          ),
        );
        final lateWrite = Completer<int>();
        final guarded = controllerA.runGuarded<int>(
          task: (_) => lateWrite.future,
          onValue: (value) =>
              controllerA.writeIfActive(controllerA.count, value),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VfWatch(
              builder: (_) {
                buildsB++;
                return Text('B:${controllerB.count.value}');
              },
            ),
          ),
        );
        await scopeA.close();
        lateWrite.complete(77);
        expect(await guarded, isFalse);
        expect(controllerA.isDisposed, isTrue);
        controllerB.count.value = 9;
        await tester.pump();
        expect(buildsA, 1);
        expect(buildsB, 3);
        expect(find.text('B:9'), findsOneWidget);
        await runtime.close();
      },
    );
  });
}
